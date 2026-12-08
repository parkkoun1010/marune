import Foundation
import SwiftData

struct V11StoreGenerationMigrationResult: Equatable, Sendable {
    let activeGeneration: StoreGenerationDescriptor
    let didMigrate: Bool
}

enum V11StoreGenerationMigrationError: Error, Equatable, Sendable {
    case sourceGenerationUnavailable
    case sourceSchemaUnsupported
    case candidateValidationFailed
}

/// V11 adds the import origins (2026-12-01) and, as U1 changed it in place (2026-12-05), the week
/// targets and new columns that a V10 store holds none of. As for V10, the active store is never opened
/// by the new stack and never migrated in place: an exact copy of the closed V10 files is read through
/// the V10 stack, every object is copied into a fresh V11 generation, and that generation is activated
/// only when its records equal the V10 records brought to V11 (the new tables empty, the new columns
/// null) before and after a reopen, and its integrity check finds exactly the V10 store's issues. A
/// failure leaves the V10 generation and the pointer as they were. Older generations go through each
/// earlier step first. A V11 store written before U1 has another shape and is not opened at all.
@MainActor
struct V11StoreGenerationMigrationCoordinator {
    let bootstrap: StoreGenerationBootstrap
    let afterCandidateMigration: @MainActor (ModelContext) throws -> Void

    init(
        bootstrap: StoreGenerationBootstrap,
        afterCandidateMigration: @escaping @MainActor (ModelContext) throws -> Void = { _ in }
    ) {
        self.bootstrap = bootstrap
        self.afterCandidateMigration = afterCandidateMigration
    }

    /// The code of the refusal of a V11 store written before U1.
    nonisolated static let storeWrittenBeforeU1 = "store-written-before-u1"

    func prepareActiveGeneration(
        _ source: StoreGenerationDescriptor,
        at date: Date = Date()
    ) throws -> V11StoreGenerationMigrationResult {
        guard try bootstrap.readPointer().activeGeneration == source else {
            throw V11StoreGenerationMigrationError.sourceGenerationUnavailable
        }
        let marker = try bootstrap.schemaVersion(source)
        // Refused before its seal is read: that seal names tables this build no longer knows.
        if marker == .v11BeforeU1 {
            throw PersistenceBootstrapFailure(report: BootstrapIntegrityReport(
                level: .blocking,
                issues: [BootstrapIntegrityIssue(code: Self.storeWrittenBeforeU1)]
            ))
        }
        let seal = try sealSchemaVersion(source)
        if marker == .v11 || seal == .v11 {
            // The seal proves the candidate that was checked before activation; a missing or
            // different marker beside it is corrupt or ambiguous evidence.
            guard marker == .v11, seal == .v11 else {
                throw V11StoreGenerationMigrationError.sourceSchemaUnsupported
            }
            return V11StoreGenerationMigrationResult(activeGeneration: source, didMigrate: false)
        }
        // V10 returns as it is; V9, V8, V7, V6, V5, a legacy store, or a fresh install becomes a V10
        // generation first. If the V11 step then fails, the pointer stays on that V10 generation.
        let v10 = try V10StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(source, at: date)
            .activeGeneration
        return try migrate(v10, at: date)
    }

    private func migrate(
        _ source: StoreGenerationDescriptor,
        at date: Date
    ) throws -> V11StoreGenerationMigrationResult {
        guard try bootstrap.readPointer().activeGeneration == source,
              try bootstrap.schemaVersion(source) == .v10,
              try sealSchemaVersion(source) == .v10 else {
            throw V11StoreGenerationMigrationError.sourceSchemaUnsupported
        }
        let preflight = try makePreflightCopy(of: bootstrap.storeURL(source))
        defer { try? bootstrap.fileManager.removeItem(at: preflight.directory) }
        let sourceContainer = try makeContainer(
            Schema(versionedSchema: MaruneSchemaV10.self),
            name: "MaruneV11MigrationSource",
            at: preflight.storeURL
        )
        let expected = try OperationalSnapshotTranslation.toCurrent(
            MaruneSchemaV10Records.snapshot(sourceContainer.mainContext, capturedAt: date)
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
                    Schema(versionedSchema: MaruneSchemaV11.self),
                    name: "MaruneV11MigrationCandidate",
                    at: bootstrap.storeURL(candidate)
                )
                try copy(source: sourceContainer.mainContext, destination: candidateContainer.mainContext)
                try afterCandidateMigration(candidateContainer.mainContext)
                try requireEqual(
                    ScheduleStoreActor.operationalSnapshot(
                        of: candidateContainer.mainContext,
                        capturedAt: date
                    ),
                    expected,
                    expectedDigests
                )
            }
            try bootstrap.writeSchemaVersion(.v11, for: candidate)
            let reopened = try PersistenceController.temporaryDisk(at: bootstrap.storeURL(candidate))
            let actual = try captureOperationalReality(reopened.planningOwner, at: date)
            try requireEqual(actual, expected, expectedDigests)
            let report = try OperationalIntegrityEvaluator().evaluate(
                snapshot: actual,
                generationID: candidate.generationID,
                asOf: date
            )
            guard report.issues == expectedIssues else {
                throw V11StoreGenerationMigrationError.candidateValidationFailed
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
                schemaVersion: .v11,
                sealFingerprint: ""
            ))
            guard try bootstrap.readSeal(candidate.generationID) == seal else {
                throw V11StoreGenerationMigrationError.candidateValidationFailed
            }
            try bootstrap.writePointer(candidate)
            return V11StoreGenerationMigrationResult(activeGeneration: candidate, didMigrate: true)
        } catch {
            do {
                if try bootstrap.readPointer().activeGeneration == candidate {
                    try bootstrap.writePointer(source)
                    // The second write points the backup pointer at the source as well; the
                    // first one saved the candidate there.
                    try bootstrap.writePointer(source)
                }
                guard try bootstrap.readPointer().activeGeneration == source else {
                    throw V11StoreGenerationMigrationError.candidateValidationFailed
                }
                try? bootstrap.fileManager.removeItem(at: candidateDirectory)
            } catch {
                // Never remove a candidate while the pointer might still name it.
                throw V11StoreGenerationMigrationError.candidateValidationFailed
            }
            if let migrationError = error as? V11StoreGenerationMigrationError {
                throw migrationError
            }
            throw V11StoreGenerationMigrationError.candidateValidationFailed
        }
    }

    private func requireEqual(
        _ actual: OperationalRealitySnapshot,
        _ expected: OperationalRealitySnapshot,
        _ expectedDigests: OperationalRealityDigests
    ) throws {
        guard actual == expected,
              try MaruneBackupCodec.realityDigests(snapshot: actual) == expectedDigests else {
            throw V11StoreGenerationMigrationError.candidateValidationFailed
        }
    }

    /// Copies every object as it is stored: the same UUIDs, scalars, raw values, and links, even a
    /// value the domain would refuse today, so the check above compares like with like. Twelve classes
    /// become V11's own; the intent and the Trust event are the classes V11 shares, copied into new
    /// objects of the same class. The import origins and week targets stay empty, and every column V11
    /// added stays nil.
    private func copy(source: ModelContext, destination: ModelContext) throws {
        var areas: [UUID: MaruneSchemaV11.LifeArea] = [:]
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV10.LifeArea>()) {
            let copy = MaruneSchemaV11.LifeArea(
                id: value.id, name: value.name, sortOrder: value.sortOrder,
                symbolName: value.symbolName, createdAt: value.createdAt,
                updatedAt: value.updatedAt, archivedAt: value.archivedAt,
                colorHex: value.colorHex
            )
            destination.insert(copy)
            areas[value.id] = copy
        }
        var categories: [UUID: MaruneSchemaV11.ActivityCategory] = [:]
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV10.ActivityCategory>()) {
            let copy = MaruneSchemaV11.ActivityCategory(
                id: value.id, name: value.name, sortOrder: value.sortOrder,
                lifeArea: value.lifeArea.flatMap { areas[$0.id] }, createdAt: value.createdAt,
                updatedAt: value.updatedAt, archivedAt: value.archivedAt
            )
            destination.insert(copy)
            categories[value.id] = copy
        }
        var projects: [UUID: MaruneSchemaV11.Project] = [:]
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV10.Project>()) {
            let copy = MaruneSchemaV11.Project(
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
        var workItems: [UUID: MaruneSchemaV11.WorkItem] = [:]
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV10.WorkItem>()) {
            let copy = MaruneSchemaV11.WorkItem(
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
        var routines: [UUID: MaruneSchemaV11.Routine] = [:]
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV10.Routine>()) {
            let copy = MaruneSchemaV11.Routine(
                id: value.id, title: value.title, notes: value.notes,
                normalMinutes: value.normalMinutes, reducedMinutes: value.reducedMinutes,
                minimumMinutes: value.minimumMinutes,
                targetOccurrencesPerWeek: value.targetOccurrencesPerWeek,
                sortOrder: value.sortOrder, lifeArea: value.lifeArea.flatMap { areas[$0.id] },
                activityCategory: value.activityCategory.flatMap { categories[$0.id] },
                projectID: value.projectID,
                createdAt: value.createdAt, updatedAt: value.updatedAt,
                archivedAt: value.archivedAt
            )
            copy.paceStateRaw = value.paceStateRaw
            destination.insert(copy)
            routines[value.id] = copy
        }
        var blocks: [UUID: MaruneSchemaV11.ScheduledBlock] = [:]
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV10.ScheduledBlock>()) {
            let copy = MaruneSchemaV11.ScheduledBlock(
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
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV10.ExternalEventLink>()) {
            let copy = MaruneSchemaV11.ExternalEventLink(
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
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV10.RoutineOccurrence>()) {
            let copy = MaruneSchemaV11.RoutineOccurrence(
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
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV10.ProjectWorkBlock>()) {
            destination.insert(MaruneSchemaV11.ProjectWorkBlock(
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
        var records: [UUID: MaruneSchemaV11.ExecutionRecord] = [:]
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV10.ExecutionRecord>()) {
            let copy = MaruneSchemaV11.ExecutionRecord(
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
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV10.ExecutionSession>()) {
            let copy = MaruneSchemaV11.ExecutionSession(
                id: value.id, startedAt: value.startedAt, endedAt: value.endedAt,
                durationSeconds: value.durationSeconds, deviceID: value.deviceID,
                record: value.record.flatMap { records[$0.id] },
                createdAt: value.createdAt, updatedAt: value.updatedAt
            )
            copy.sourceRaw = value.sourceRaw
            destination.insert(copy)
        }
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV10.ConfirmedPlanningIntent>()) {
            destination.insert(MaruneSchemaV11.ConfirmedPlanningIntent(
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
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV10.PlanningTrustEvent>()) {
            destination.insert(MaruneSchemaV11.PlanningTrustEvent(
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
        for value in try source.fetch(FetchDescriptor<MaruneSchemaV10.RecurringTimePattern>()) {
            destination.insert(try copyPattern(value))
        }
        try destination.save()
    }

    /// The pattern class only takes a validated value, so a placeholder makes the object and every
    /// stored field, the 카테고리 and the project too, is then copied as it is.
    private func copyPattern(
        _ value: MaruneSchemaV10.RecurringTimePattern
    ) throws -> MaruneSchemaV11.RecurringTimePattern {
        let copy = MaruneSchemaV11.RecurringTimePattern(try RecurringTimePatternValue(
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
        copy.lifeAreaID = value.lifeAreaID
        copy.projectID = value.projectID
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
            throw V11StoreGenerationMigrationError.sourceGenerationUnavailable
        }
        let directory = bootstrap.persistenceRoot
            .appendingPathComponent("v11-preflight", isDirectory: true)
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

    private func captureOperationalReality(
        _ actor: ScheduleStoreActor,
        at capturedAt: Date
    ) throws -> OperationalRealitySnapshot {
        let semaphore = DispatchSemaphore(value: 0)
        let box = V11MigrationResultBox<OperationalRealitySnapshot>()
        Task.detached {
            do {
                box.store(.success(try await actor.captureOperationalReality(at: capturedAt)))
            } catch {
                box.store(.failure(error))
            }
            semaphore.signal()
        }
        semaphore.wait()
        return try box.result.get()
    }
}

private final class V11MigrationResultBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<Value, Error>?

    func store(_ result: Result<Value, Error>) {
        lock.lock()
        stored = result
        lock.unlock()
    }

    var result: Result<Value, Error> {
        lock.lock()
        defer { lock.unlock() }
        return stored ?? .failure(V11StoreGenerationMigrationError.candidateValidationFailed)
    }
}
