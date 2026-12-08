import Foundation
import SwiftData

struct V8StoreGenerationMigrationResult: Equatable, Sendable {
    let activeGeneration: StoreGenerationDescriptor
    let didMigrate: Bool
}

enum V8StoreGenerationMigrationError: Error, Equatable, Sendable {
    case sourceGenerationUnavailable
    case sourceSchemaUnsupported
    case candidateValidationFailed
}

/// V8 adds an optional 카테고리 to 보호 일정 items and changes nothing else (2026-11-20). As for V7,
/// the active store is never opened by the new stack and never migrated in place: an exact copy of
/// the closed V7 files is read through the V7 stack, every object is copied into a fresh V8
/// generation, and that generation is activated only when its records equal the V7 records (the
/// new key empty) before and after a reopen, and its integrity check finds exactly the V7 store's
/// issues. A failure leaves the V7 generation and the pointer as they were. Older generations go
/// through each earlier step first.
/// Since V9 the current stack is V9, so this step reads and checks its V8 candidate with the V8
/// stack and the V8 mapping (`MaruneSchemaV8Records`) only; V9 then copies it once more.
@MainActor
struct V8StoreGenerationMigrationCoordinator {
    let bootstrap: StoreGenerationBootstrap
    let afterCandidateMigration: @MainActor (ModelContext) throws -> Void

    init(
        bootstrap: StoreGenerationBootstrap,
        afterCandidateMigration: @escaping @MainActor (ModelContext) throws -> Void = { _ in }
    ) {
        self.bootstrap = bootstrap
        self.afterCandidateMigration = afterCandidateMigration
    }

    func prepareActiveGeneration(
        _ source: StoreGenerationDescriptor,
        at date: Date = Date()
    ) throws -> V8StoreGenerationMigrationResult {
        guard try bootstrap.readPointer().activeGeneration == source else {
            throw V8StoreGenerationMigrationError.sourceGenerationUnavailable
        }
        let marker = try bootstrap.schemaVersion(source)
        let seal = try sealSchemaVersion(source)
        // A V9, V10, or V11 generation is never read as V8 or handed to the earlier steps.
        let laterSchemas: Set<StoreGenerationSchemaVersion> = [.v9, .v10, .v11, .v11BeforeU1]
        if marker.map(laterSchemas.contains) == true || seal.map(laterSchemas.contains) == true {
            throw V8StoreGenerationMigrationError.sourceSchemaUnsupported
        }
        if marker == .v8 || seal == .v8 {
            // The seal proves the candidate that was checked before activation; a missing or
            // different marker beside it is corrupt or ambiguous evidence.
            guard marker == .v8, seal == .v8 else {
                throw V8StoreGenerationMigrationError.sourceSchemaUnsupported
            }
            return V8StoreGenerationMigrationResult(activeGeneration: source, didMigrate: false)
        }
        // V7 returns as it is; V6, V5, a legacy store, or a fresh install becomes a V7 generation
        // first. If the V8 step then fails, the pointer stays on that V7 generation.
        let v7 = try V7StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(source, at: date)
            .activeGeneration
        return try migrate(v7, at: date)
    }

    private func migrate(
        _ source: StoreGenerationDescriptor,
        at date: Date
    ) throws -> V8StoreGenerationMigrationResult {
        guard try bootstrap.readPointer().activeGeneration == source,
              try bootstrap.schemaVersion(source) == .v7,
              try sealSchemaVersion(source) == .v7 else {
            throw V8StoreGenerationMigrationError.sourceSchemaUnsupported
        }
        let preflight = try makePreflightCopy(of: bootstrap.storeURL(source))
        defer { try? bootstrap.fileManager.removeItem(at: preflight.directory) }
        let sourceContainer = try makeContainer(
            Schema(versionedSchema: MaruneSchemaV7.self),
            name: "MaruneV8MigrationSource",
            at: preflight.storeURL
        )
        let expected = try OperationalSnapshotTranslation.toV8(
            MaruneSchemaV7Records.snapshot(sourceContainer.mainContext, capturedAt: date)
        )
        let expectedDigests = try MaruneBackupCodec.realityDigests(snapshot: expected)
        let expectedIssues = try OperationalIntegrityEvaluator()
            .evaluate(snapshot: expected, asOf: date)
            .issues

        let candidate = candidateDescriptor(at: date)
        let candidateDirectory = bootstrap.generationDirectory(candidate.generationID)
        do {
            try bootstrap.fileManager.createDirectory(
                at: candidateDirectory,
                withIntermediateDirectories: true
            )
            do {
                let candidateContainer = try makeContainer(
                    Schema(versionedSchema: MaruneSchemaV8.self),
                    name: "MaruneV8MigrationCandidate",
                    at: bootstrap.storeURL(candidate)
                )
                try copy(source: sourceContainer.mainContext, destination: candidateContainer.mainContext)
                try afterCandidateMigration(candidateContainer.mainContext)
                try requireEqual(
                    MaruneSchemaV8Records.snapshot(candidateContainer.mainContext, capturedAt: date),
                    expected,
                    expectedDigests
                )
            }
            try bootstrap.writeSchemaVersion(.v8, for: candidate)
            // The current stack would migrate a V8 store it opens, so the reopen stays on V8.
            let actual: OperationalRealitySnapshot
            do {
                let reopened = try makeContainer(
                    Schema(versionedSchema: MaruneSchemaV8.self),
                    name: "MaruneV8MigrationReopen",
                    at: bootstrap.storeURL(candidate)
                )
                actual = try MaruneSchemaV8Records.snapshot(reopened.mainContext, capturedAt: date)
            }
            try requireEqual(actual, expected, expectedDigests)
            let report = try OperationalIntegrityEvaluator().evaluate(
                snapshot: actual,
                generationID: candidate.generationID,
                asOf: date
            )
            guard report.issues == expectedIssues else {
                throw V8StoreGenerationMigrationError.candidateValidationFailed
            }
            let seal = try bootstrap.writeSeal(StoreGenerationSeal(
                version: StoreGenerationSeal.version,
                generationID: candidate.generationID,
                origin: .schemaMigration,
                createdAt: MaruneBackupCodec.exactDate(date),
                backupID: candidate.generationID,
                backupPackageRootDigest: expectedDigests.contentRootDigest,
                importedBaseContentDigest: expectedDigests.contentRootDigest,
                importedPlanningSemanticDigest: expectedDigests.planningSemanticDigest,
                importedTrustLedgerDigest: expectedDigests.trustLedgerDigest,
                modelCounts: BackupModelCount.canonical(actual.modelCounts),
                schemaVersion: .v8,
                sealFingerprint: ""
            ))
            guard try bootstrap.readSeal(candidate.generationID) == seal else {
                throw V8StoreGenerationMigrationError.candidateValidationFailed
            }
            try bootstrap.writePointer(candidate)
            return V8StoreGenerationMigrationResult(activeGeneration: candidate, didMigrate: true)
        } catch {
            do {
                if try bootstrap.readPointer().activeGeneration == candidate {
                    try bootstrap.writePointer(source)
                    // The second write points the backup pointer at the source as well; the
                    // first one saved the candidate there.
                    try bootstrap.writePointer(source)
                }
                guard try bootstrap.readPointer().activeGeneration == source else {
                    throw V8StoreGenerationMigrationError.candidateValidationFailed
                }
                try? bootstrap.fileManager.removeItem(at: candidateDirectory)
            } catch {
                // Never remove a candidate while the pointer might still name it.
                throw V8StoreGenerationMigrationError.candidateValidationFailed
            }
            if let migrationError = error as? V8StoreGenerationMigrationError {
                throw migrationError
            }
            throw V8StoreGenerationMigrationError.candidateValidationFailed
        }
    }

    private func requireEqual(
        _ actual: OperationalRealitySnapshot,
        _ expected: OperationalRealitySnapshot,
        _ expectedDigests: OperationalRealityDigests
    ) throws {
        guard actual == expected,
              try MaruneBackupCodec.realityDigests(snapshot: actual) == expectedDigests else {
            throw V8StoreGenerationMigrationError.candidateValidationFailed
        }
    }

    /// Copies every object as it is stored: the same UUIDs, scalars, raw values, and links, even a
    /// value the domain would refuse today, so the check above compares like with like. Thirteen
    /// classes are V7's own, so each object is copied into a new one of the same class; patterns
    /// become V8 patterns with no 카테고리.
    private func copy(source: ModelContext, destination: ModelContext) throws {
        var areas: [UUID: MaruneSchemaV7.LifeArea] = [:]
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV7.LifeArea>()) {
            let copy = MaruneSchemaV7.LifeArea(
                id: value.id, name: value.name, sortOrder: value.sortOrder,
                symbolName: value.symbolName, createdAt: value.createdAt,
                updatedAt: value.updatedAt, archivedAt: value.archivedAt
            )
            destination.insert(copy)
            areas[value.id] = copy
        }
        var categories: [UUID: MaruneSchemaV7.ActivityCategory] = [:]
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV7.ActivityCategory>()) {
            let copy = MaruneSchemaV7.ActivityCategory(
                id: value.id, name: value.name, sortOrder: value.sortOrder,
                lifeArea: value.lifeArea.flatMap { areas[$0.id] }, createdAt: value.createdAt,
                updatedAt: value.updatedAt, archivedAt: value.archivedAt
            )
            destination.insert(copy)
            categories[value.id] = copy
        }
        var projects: [UUID: MaruneSchemaV7.Project] = [:]
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV7.Project>()) {
            let copy = MaruneSchemaV7.Project(
                id: value.id, title: value.title, notes: value.notes, outcome: value.outcome,
                completionCriteria: value.completionCriteria, deadline: value.deadline,
                sortOrder: value.sortOrder, lifeArea: value.lifeArea.flatMap { areas[$0.id] },
                activityCategory: value.activityCategory.flatMap { categories[$0.id] },
                createdAt: value.createdAt, updatedAt: value.updatedAt,
                archivedAt: value.archivedAt
            )
            copy.statusRaw = value.statusRaw
            copy.paceStateRaw = value.paceStateRaw
            destination.insert(copy)
            projects[value.id] = copy
        }
        var workItems: [UUID: MaruneSchemaV7.WorkItem] = [:]
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV7.WorkItem>()) {
            let copy = MaruneSchemaV7.WorkItem(
                id: value.id, title: value.title, notes: value.notes,
                estimatedMinutes: value.estimatedMinutes, isCritical: value.isCritical,
                sortOrder: value.sortOrder, completedAt: value.completedAt,
                project: value.project.flatMap { projects[$0.id] },
                standaloneLifeArea: value.standaloneLifeArea.flatMap { areas[$0.id] },
                standaloneActivityCategory: value.standaloneActivityCategory.flatMap { categories[$0.id] },
                createdAt: value.createdAt, updatedAt: value.updatedAt
            )
            copy.statusRaw = value.statusRaw
            copy.deadlineKindRaw = value.deadlineKindRaw
            copy.deadlineLocalDateKey = value.deadlineLocalDateKey
            copy.deadlineTimeZoneIdentifier = value.deadlineTimeZoneIdentifier
            copy.deadlineExactDate = value.deadlineExactDate
            destination.insert(copy)
            workItems[value.id] = copy
        }
        var routines: [UUID: MaruneSchemaV7.Routine] = [:]
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV7.Routine>()) {
            let copy = MaruneSchemaV7.Routine(
                id: value.id, title: value.title, notes: value.notes,
                normalMinutes: value.normalMinutes, reducedMinutes: value.reducedMinutes,
                minimumMinutes: value.minimumMinutes,
                targetOccurrencesPerWeek: value.targetOccurrencesPerWeek,
                sortOrder: value.sortOrder, lifeArea: value.lifeArea.flatMap { areas[$0.id] },
                activityCategory: value.activityCategory.flatMap { categories[$0.id] },
                createdAt: value.createdAt, updatedAt: value.updatedAt,
                archivedAt: value.archivedAt
            )
            copy.paceStateRaw = value.paceStateRaw
            destination.insert(copy)
            routines[value.id] = copy
        }
        var blocks: [UUID: MaruneSchemaV7.ScheduledBlock] = [:]
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV7.ScheduledBlock>()) {
            let copy = MaruneSchemaV7.ScheduledBlock(
                id: value.id, title: value.title, notes: value.notes, location: value.location,
                plannedStart: value.plannedStart, plannedEnd: value.plannedEnd,
                estimatedMinutes: value.estimatedMinutes,
                timeZoneIdentifier: value.timeZoneIdentifier, isAllDay: value.isAllDay,
                allDayStartDateKey: value.allDayStartDateKey,
                allDayEndDateKey: value.allDayEndDateKey, deadline: value.deadline,
                earliestStart: value.earliestStart, latestEnd: value.latestEnd,
                isUserLocked: value.isUserLocked, blocksPlanning: value.blocksPlanning,
                approvedAt: value.approvedAt, cancelledAt: value.cancelledAt,
                supersededAt: value.supersededAt, supersededByBlockID: value.supersededByBlockID,
                lifeArea: value.lifeArea.flatMap { areas[$0.id] },
                activityCategory: value.activityCategory.flatMap { categories[$0.id] },
                createdAt: value.createdAt, updatedAt: value.updatedAt
            )
            copy.kindRaw = value.kindRaw
            copy.planStateRaw = value.planStateRaw
            copy.constraintRaw = value.constraintRaw
            copy.timeSemanticsRaw = value.timeSemanticsRaw
            copy.availabilityRaw = value.availabilityRaw
            copy.approvalSourceRaw = value.approvalSourceRaw
            destination.insert(copy)
            blocks[value.id] = copy
        }
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV7.ExternalEventLink>()) {
            let copy = MaruneSchemaV7.ExternalEventLink(
                id: value.id, externalIdentifier: value.externalIdentifier,
                seriesKey: value.seriesKey, originalOccurrenceDate: value.originalOccurrenceDate,
                originalOccurrenceLocalDateKey: value.originalOccurrenceLocalDateKey,
                isDetachedOccurrence: value.isDetachedOccurrence,
                acceptedContentHash: value.acceptedContentHash,
                sourceFingerprint: value.sourceFingerprint,
                calendarFingerprint: value.calendarFingerprint,
                calendarTitleSnapshot: value.calendarTitleSnapshot,
                sourceTitleSnapshot: value.sourceTitleSnapshot, lastSeenAt: value.lastSeenAt,
                sourceMissingAt: value.sourceMissingAt, detachedAt: value.detachedAt,
                ignoredRemovalHash: value.ignoredRemovalHash,
                scheduledBlock: value.scheduledBlock.flatMap { blocks[$0.id] },
                createdAt: value.createdAt, updatedAt: value.updatedAt
            )
            copy.providerRaw = value.providerRaw
            destination.insert(copy)
        }
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV7.RoutineOccurrence>()) {
            let copy = MaruneSchemaV7.RoutineOccurrence(
                id: value.id, routineIDSnapshot: value.routineIDSnapshot,
                titleSnapshot: value.titleSnapshot,
                plannedMinutesSnapshot: value.plannedMinutesSnapshot,
                generationKey: value.generationKey,
                routine: value.routine.flatMap { routines[$0.id] },
                scheduledBlock: value.scheduledBlock.flatMap { blocks[$0.id] },
                createdAt: value.createdAt
            )
            copy.durationVariantRaw = value.durationVariantRaw
            destination.insert(copy)
        }
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV7.ProjectWorkBlock>()) {
            destination.insert(MaruneSchemaV7.ProjectWorkBlock(
                id: value.id, projectIDSnapshot: value.projectIDSnapshot,
                workItemIDSnapshot: value.workItemIDSnapshot,
                projectTitleSnapshot: value.projectTitleSnapshot,
                workItemTitleSnapshot: value.workItemTitleSnapshot,
                estimatedMinutesSnapshot: value.estimatedMinutesSnapshot,
                workItem: value.workItem.flatMap { workItems[$0.id] },
                scheduledBlock: value.scheduledBlock.flatMap { blocks[$0.id] },
                createdAt: value.createdAt
            ))
        }
        var records: [UUID: MaruneSchemaV7.ExecutionRecord] = [:]
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV7.ExecutionRecord>()) {
            let copy = MaruneSchemaV7.ExecutionRecord(
                id: value.id, scheduledBlockIDSnapshot: value.scheduledBlockIDSnapshot,
                actualStart: value.actualStart, actualEnd: value.actualEnd,
                actualDurationSeconds: value.actualDurationSeconds,
                plannedPercentage: value.plannedPercentage, titleSnapshot: value.titleSnapshot,
                routineIDSnapshot: value.routineIDSnapshot,
                projectStepIDSnapshot: value.workItemIDSnapshot,
                lifeAreaIDSnapshot: value.lifeAreaIDSnapshot,
                categoryIDSnapshot: value.categoryIDSnapshot,
                plannedStartSnapshot: value.plannedStartSnapshot,
                plannedEndSnapshot: value.plannedEndSnapshot,
                finalizedAt: value.finalizedAt, voidedAt: value.voidedAt,
                supersedesRecordID: value.supersedesRecordID,
                scheduledBlock: value.scheduledBlock.flatMap { blocks[$0.id] },
                createdAt: value.createdAt, updatedAt: value.updatedAt
            )
            copy.executionStateRaw = value.executionStateRaw
            copy.sourceRaw = value.sourceRaw
            copy.originKindRaw = value.originKindRaw
            copy.durationVariantSnapshot = value.durationVariantSnapshot
            destination.insert(copy)
            records[value.id] = copy
        }
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV7.ExecutionSession>()) {
            let copy = MaruneSchemaV7.ExecutionSession(
                id: value.id, startedAt: value.startedAt, endedAt: value.endedAt,
                durationSeconds: value.durationSeconds, deviceID: value.deviceID,
                record: value.record.flatMap { records[$0.id] },
                createdAt: value.createdAt, updatedAt: value.updatedAt
            )
            copy.sourceRaw = value.sourceRaw
            destination.insert(copy)
        }
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV7.ConfirmedPlanningIntent>()) {
            destination.insert(MaruneSchemaV7.ConfirmedPlanningIntent(
                id: value.id, sourceKindRaw: value.sourceKindRaw,
                sourceStableID: value.sourceStableID, scopeRaw: value.scopeRaw,
                effectiveStart: value.effectiveStart, effectiveEnd: value.effectiveEnd,
                strengthRaw: value.strengthRaw, roleRaw: value.roleRaw,
                targetModeRaw: value.targetModeRaw, targetUnitRaw: value.targetUnitRaw,
                minimumValue: value.minimumValue, desiredValue: value.desiredValue,
                targetHorizonRaw: value.targetHorizonRaw, targetUntil: value.targetUntil,
                confirmationOriginRaw: value.confirmationOriginRaw,
                confirmedAt: value.confirmedAt, createdAt: value.createdAt,
                updatedAt: value.updatedAt
            ))
        }
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV7.PlanningTrustEvent>()) {
            destination.insert(MaruneSchemaV7.PlanningTrustEvent(
                id: value.id, ledgerEpochID: value.ledgerEpochID,
                localOrdinal: value.localOrdinal, eventKindRaw: value.eventKindRaw,
                consentBoundaryRaw: value.consentBoundaryRaw, occurredAt: value.occurredAt,
                revisionScopeVersion: value.revisionScopeVersion,
                revisionScopeData: value.revisionScopeData,
                beforePlanningRevision: value.beforePlanningRevision,
                afterPlanningRevision: value.afterPlanningRevision,
                correlationKindRaw: value.correlationKindRaw,
                correlationIDRaw: value.correlationIDRaw, payloadVersion: value.payloadVersion,
                payloadData: value.payloadData, payloadFingerprint: value.payloadFingerprint,
                createdAt: value.createdAt
            ))
        }
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV7.RecurringTimePattern>()) {
            destination.insert(try copyPattern(value))
        }
        try destination.save()
    }

    /// The pattern class only takes a validated value, so a placeholder makes the object and every
    /// stored field is then copied as it is. The 카테고리 starts empty.
    private func copyPattern(
        _ value: MaruneSchemaV7.RecurringTimePattern
    ) throws -> MaruneSchemaV8.RecurringTimePattern {
        let copy = MaruneSchemaV8.RecurringTimePattern(try RecurringTimePatternValue(
            id: value.id,
            label: "copy",
            kind: .custom,
            weekdays: RecurringWeekdaySet(bitmask: 1),
            timeShape: .fixed(startMinute: 0, durationMinutes: 1),
            treatment: .unavailable,
            origin: .manual
        ))
        copy.id = value.id
        copy.label = value.label
        copy.kindRaw = value.kindRaw
        copy.weekdayMask = value.weekdayMask
        copy.timeShapeRaw = value.timeShapeRaw
        copy.startMinute = value.startMinute
        copy.durationMinutes = value.durationMinutes
        copy.windowLengthMinutes = value.windowLengthMinutes
        copy.requiredProtectedMinutes = value.requiredProtectedMinutes
        copy.treatmentRaw = value.treatmentRaw
        copy.activeStartDateKey = value.activeStartDateKey
        copy.activeEndDateKey = value.activeEndDateKey
        copy.travelBeforeMinutes = value.travelBeforeMinutes
        copy.travelAfterMinutes = value.travelAfterMinutes
        copy.originRaw = value.originRaw
        copy.provenanceProviderRaw = value.provenanceProviderRaw
        copy.provenanceCalendarIdentifier = value.provenanceCalendarIdentifier
        copy.provenanceEventIdentifier = value.provenanceEventIdentifier
        copy.lifeAreaID = nil
        copy.createdAt = value.createdAt
        copy.updatedAt = value.updatedAt
        return copy
    }

    private func sealSchemaVersion(
        _ descriptor: StoreGenerationDescriptor
    ) throws -> StoreGenerationSchemaVersion? {
        guard bootstrap.fileManager.fileExists(
            atPath: bootstrap.sealURL(descriptor.generationID).path
        ) else { return nil }
        return try bootstrap.readSeal(descriptor.generationID).schemaVersion
    }

    /// An exact copy of the closed store files. SwiftData may write metadata to any store it opens,
    /// so only the copy is opened.
    private func makePreflightCopy(of sourceURL: URL) throws -> (directory: URL, storeURL: URL) {
        let fileManager = bootstrap.fileManager
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw V8StoreGenerationMigrationError.sourceGenerationUnavailable
        }
        let directory = bootstrap.persistenceRoot
            .appendingPathComponent("v8-preflight", isDirectory: true)
            .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let storeURL = directory.appendingPathComponent("Marune.store")
        do {
            for suffix in ["", "-wal", "-shm"] {
                let artifact = URL(fileURLWithPath: sourceURL.path + suffix)
                guard fileManager.fileExists(atPath: artifact.path) else { continue }
                try fileManager.copyItem(
                    at: artifact,
                    to: URL(fileURLWithPath: storeURL.path + suffix)
                )
            }
            return (directory, storeURL)
        } catch {
            try? fileManager.removeItem(at: directory)
            throw error
        }
    }

    private func makeContainer(_ schema: Schema, name: String, at url: URL) throws -> ModelContainer {
        let configuration = ModelConfiguration(
            name,
            schema: schema,
            url: url,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func candidateDescriptor(at date: Date) -> StoreGenerationDescriptor {
        let id = UUID()
        return StoreGenerationDescriptor(
            version: StoreGenerationDescriptor.version,
            generationID: id,
            locationKind: .managedGeneration,
            relativeStorePath: "generations/\(id.uuidString.lowercased())/Marune.store",
            createdAt: MaruneBackupCodec.exactDate(date),
            origin: .schemaMigration
        )
    }
}
