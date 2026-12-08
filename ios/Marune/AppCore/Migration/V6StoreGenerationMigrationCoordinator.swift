import Foundation
import SwiftData

enum StoreGenerationSchemaVersion: String, Codable, Equatable, Sendable {
    case v5 = "MaruneSchemaV5"
    case v6 = "MaruneSchemaV6"
    case v7 = "MaruneSchemaV7"
    case v8 = "MaruneSchemaV8"
    case v9 = "MaruneSchemaV9"
    case v10 = "MaruneSchemaV10"
    /// V11 as U1 changed it in place (2026-12-05, `docs/USUAL_WEEK_PLAN.md` §1.7): a build older than U1
    /// meets this marker as unknown and opens nothing.
    case v11 = "MaruneSchemaV11r2"
    /// V11 as builds before U1 wrote it. Retired: this build never opens or migrates such a store.
    case v11BeforeU1 = "MaruneSchemaV11"
}

private struct StoreGenerationSchemaMarker: Codable, Equatable, Sendable {
    static let version = "store-schema-v1"

    let version: String
    let generationID: UUID
    let schemaVersion: StoreGenerationSchemaVersion
}

struct V6StoreGenerationMigrationResult: Equatable, Sendable {
    let activeGeneration: StoreGenerationDescriptor
    let didMigrate: Bool
    let readiness: UnifiedWorkItemV6Readiness
}

enum V6StoreGenerationMigrationError: Error, Equatable, Sendable {
    case sourceGenerationUnavailable
    case sourceSchemaUnsupported
    case lifeAreaReadinessRequired
    case candidateValidationFailed
}

private struct V6MigrationExpectedState {
    let snapshot: OperationalRealitySnapshot
    let digests: OperationalRealityDigests
}

extension StoreGenerationBootstrap {
    func schemaMarkerURL(_ descriptor: StoreGenerationDescriptor) throws -> URL {
        switch descriptor.locationKind {
        case .managedGeneration:
            return generationDirectory(descriptor.generationID)
                .appendingPathComponent("store-schema-v1.json")
        case .legacyDefault:
            return persistenceRoot.appendingPathComponent(
                "legacy-store-schema-v1.json"
            )
        }
    }

    func schemaVersion(
        _ descriptor: StoreGenerationDescriptor
    ) throws -> StoreGenerationSchemaVersion? {
        let url = try schemaMarkerURL(descriptor)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let marker = try JSONDecoder().decode(
            StoreGenerationSchemaMarker.self,
            from: Data(contentsOf: url)
        )
        guard marker.version == StoreGenerationSchemaMarker.version,
              marker.generationID == descriptor.generationID else {
            throw V6StoreGenerationMigrationError.sourceSchemaUnsupported
        }
        return marker.schemaVersion
    }

    func writeSchemaVersion(
        _ schemaVersion: StoreGenerationSchemaVersion,
        for descriptor: StoreGenerationDescriptor
    ) throws {
        let marker = StoreGenerationSchemaMarker(
            version: StoreGenerationSchemaMarker.version,
            generationID: descriptor.generationID,
            schemaVersion: schemaVersion
        )
        let url = try schemaMarkerURL(descriptor)
        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try MaruneBackupCodec.canonicalEncode(marker).write(to: url, options: .atomic)
    }
}

/// The active source is never opened as V6 and is never migrated in place.
/// SwiftData may need to write migration/history metadata even when producing
/// a V5 read snapshot, so an exact temporary copy is opened through the V5
/// stack. V6 is created at another URL and activated only after validation.
/// Since V7 the current stack is V7, so this step reads and checks its V6
/// candidate with the V6 stack and the frozen V6 mapping only.
@MainActor
struct V6StoreGenerationMigrationCoordinator {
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
    ) throws -> V6StoreGenerationMigrationResult {
        guard try bootstrap.readPointer().activeGeneration == source else {
            throw V6StoreGenerationMigrationError.sourceGenerationUnavailable
        }
        let sourceSchemaVersion = try bootstrap.schemaVersion(source)
        let sourceSealSchemaVersion: StoreGenerationSchemaVersion?
        if bootstrap.fileManager.fileExists(
            atPath: bootstrap.sealURL(source.generationID).path
        ) {
            sourceSealSchemaVersion = try bootstrap.readSeal(
                source.generationID
            ).schemaVersion
        } else {
            sourceSealSchemaVersion = nil
        }
        // A V7, V8, V9, V10, or V11 generation is never handed to the V5 reader or the V6 fast path.
        let laterSchemas: Set<StoreGenerationSchemaVersion> = [.v7, .v8, .v9, .v10, .v11, .v11BeforeU1]
        if sourceSchemaVersion.map(laterSchemas.contains) == true
            || sourceSealSchemaVersion.map(laterSchemas.contains) == true {
            throw V6StoreGenerationMigrationError.sourceSchemaUnsupported
        }
        if sourceSchemaVersion == .v6 {
            guard sourceSealSchemaVersion == .v6 else {
                throw V6StoreGenerationMigrationError.sourceSchemaUnsupported
            }
            // A migration seal proves the immutable candidate that was
            // validated before activation. It is not a permanent checksum for
            // the mutable active store: normal authoritative writes must be
            // allowed to change content, planning, Trust, and model-count
            // digests after cutover. Operational integrity/recovery owns any
            // later active-store diagnosis and must never delete user data
            // merely because it differs from the import seal.
            return V6StoreGenerationMigrationResult(
                activeGeneration: source,
                didMigrate: false,
                readiness: UnifiedWorkItemV6Readiness(
                    unresolvedProjectCount: 0,
                    unresolvedRoutineCount: 0,
                    brokenReferenceCount: 0
                )
            )
        }
        // A valid V6 seal is durable evidence that this generation must never
        // be passed to the V5 preflight reader, regardless of a missing or
        // corrupted marker.
        if sourceSealSchemaVersion == .v6 {
            throw V6StoreGenerationMigrationError.sourceSchemaUnsupported
        }
        if sourceSchemaVersion == nil,
           source.origin == .schemaMigration {
            // No legacy V5 build produced schema-migration generations. Missing
            // schema evidence here is corrupt/ambiguous and must not fall
            // through to the V5 reader.
            throw V6StoreGenerationMigrationError.sourceSchemaUnsupported
        }
        if sourceSchemaVersion == nil,
           source.origin == .restoredBackup {
            // Legacy V5 restore generations predate store-schema-v1 markers.
            // New V6 restores also bind their schema into the immutable seal,
            // so marker deletion cannot make a V6 store look like V5.
            guard sourceSealSchemaVersion == nil || sourceSealSchemaVersion == .v5 else {
                throw V6StoreGenerationMigrationError.sourceSchemaUnsupported
            }
        }

        let sourceURL = try bootstrap.storeURL(source)
        let preflightSource = storeArtifactExists(sourceURL)
            ? try makePreflightSourceCopy(from: sourceURL)
            : try makeEmptyPreflightSource()
        defer { try? bootstrap.fileManager.removeItem(at: preflightSource.directory) }
        let sourceContainer = try makeV5Container(at: preflightSource.storeURL)
        let readinessStatus = try v5Readiness(sourceContainer.mainContext, at: date)
        guard readinessStatus.readiness.readyForUnifiedWorkItemV6 else {
            throw V6StoreGenerationMigrationError.lifeAreaReadinessRequired
        }

        let candidate = candidateDescriptor(at: date)
        let candidateDirectory = bootstrap.generationDirectory(candidate.generationID)
        do {
            try bootstrap.fileManager.createDirectory(
                at: candidateDirectory,
                withIntermediateDirectories: true
            )
            let expectedState: V6MigrationExpectedState
            do {
                let candidateContainer = try makeV6Container(
                    at: bootstrap.storeURL(candidate)
                )
                expectedState = try migrate(
                    source: sourceContainer.mainContext,
                    destination: candidateContainer.mainContext,
                    capturedAt: date
                )
                try afterCandidateMigration(candidateContainer.mainContext)
                try validate(candidateContainer.mainContext, expectedState: expectedState)
            }
            try bootstrap.writeSchemaVersion(.v6, for: candidate)
            // The current stack would migrate a V6 store it opens, so the reopen
            // stays on the V6 stack.
            let reopened = try makeV6Container(at: bootstrap.storeURL(candidate))
            try validate(reopened.mainContext, expectedState: expectedState)
            let snapshot = try v6Snapshot(reopened.mainContext, capturedAt: date)
            let actualDigests = try MaruneBackupCodec.realityDigests(snapshot: snapshot)
            guard snapshot == expectedState.snapshot,
                  actualDigests == expectedState.digests else {
                throw V6StoreGenerationMigrationError.candidateValidationFailed
            }
            let report = try OperationalIntegrityEvaluator().evaluate(
                snapshot: snapshot,
                generationID: candidate.generationID,
                asOf: date
            )
            guard report.level != .blocking,
                  !report.issues.contains(where: {
                    $0.code == "invalid-trust-payload"
                        || $0.code == "multiple-trust-ledger-epochs"
                        || $0.code == "duplicate-trust-ordinal"
                        || $0.code == "invalid-trust-ordinal"
                  }) else {
                throw V6StoreGenerationMigrationError.candidateValidationFailed
            }
            let digests = expectedState.digests
            let seal = try bootstrap.writeSeal(StoreGenerationSeal(
                version: StoreGenerationSeal.version,
                generationID: candidate.generationID,
                origin: .schemaMigration,
                createdAt: MaruneBackupCodec.exactDate(date),
                backupID: candidate.generationID,
                backupPackageRootDigest: digests.contentRootDigest,
                importedBaseContentDigest: digests.contentRootDigest,
                importedPlanningSemanticDigest: digests.planningSemanticDigest,
                importedTrustLedgerDigest: digests.trustLedgerDigest,
                modelCounts: BackupModelCount.canonical(snapshot.modelCounts),
                schemaVersion: .v6,
                sealFingerprint: ""
            ))
            guard try bootstrap.readSeal(candidate.generationID) == seal else {
                throw V6StoreGenerationMigrationError.candidateValidationFailed
            }
            try bootstrap.writePointer(candidate)
            return V6StoreGenerationMigrationResult(
                activeGeneration: candidate,
                didMigrate: true,
                readiness: readinessStatus.readiness
            )
        } catch {
            do {
                let active = try bootstrap.readPointer().activeGeneration
                if active == candidate {
                    try bootstrap.writePointer(source)
                    // The second write normalizes the backup pointer to the
                    // source as well; the first backup captured the candidate.
                    try bootstrap.writePointer(source)
                }
                guard try bootstrap.readPointer().activeGeneration == source else {
                    throw V6StoreGenerationMigrationError.candidateValidationFailed
                }
                try? bootstrap.fileManager.removeItem(at: candidateDirectory)
            } catch {
                // Never remove a candidate while the pointer might still name
                // it. A later bootstrap must have enough state to recover.
                throw V6StoreGenerationMigrationError.candidateValidationFailed
            }
            if let migrationError = error as? V6StoreGenerationMigrationError {
                throw migrationError
            }
            throw V6StoreGenerationMigrationError.candidateValidationFailed
        }
    }

    private func makeV5Container(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: MaruneSchemaV5.self)
        let configuration = ModelConfiguration(
            "MaruneV5MigrationSource",
            schema: schema,
            url: url,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(
            for: schema,
            migrationPlan: MaruneMigrationPlan.self,
            configurations: [configuration]
        )
    }

    private func makePreflightSourceCopy(
        from sourceURL: URL
    ) throws -> (directory: URL, storeURL: URL) {
        guard bootstrap.fileManager.fileExists(atPath: sourceURL.path) else {
            throw V6StoreGenerationMigrationError.sourceGenerationUnavailable
        }
        let directory = bootstrap.persistenceRoot
            .appendingPathComponent("v6-preflight", isDirectory: true)
            .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        try bootstrap.fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let destinationURL = directory.appendingPathComponent("Marune.store")
        do {
            for suffix in ["", "-wal", "-shm"] {
                let sourceArtifact = URL(fileURLWithPath: sourceURL.path + suffix)
                guard bootstrap.fileManager.fileExists(atPath: sourceArtifact.path) else {
                    continue
                }
                let destinationArtifact = URL(
                    fileURLWithPath: destinationURL.path + suffix
                )
                try bootstrap.fileManager.copyItem(
                    at: sourceArtifact,
                    to: destinationArtifact
                )
            }
            return (directory, destinationURL)
        } catch {
            try? bootstrap.fileManager.removeItem(at: directory)
            throw error
        }
    }

    private func makeEmptyPreflightSource() throws -> (directory: URL, storeURL: URL) {
        let directory = bootstrap.persistenceRoot
            .appendingPathComponent("v6-preflight", isDirectory: true)
            .appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        try bootstrap.fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        return (directory, directory.appendingPathComponent("Marune.store"))
    }

    private func makeV6Container(at url: URL) throws -> ModelContainer {
        let schema = Schema(versionedSchema: MaruneSchemaV6.self)
        let configuration = ModelConfiguration(
            "MaruneV6MigrationCandidate",
            schema: schema,
            url: url,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func v5Readiness(
        _ context: ModelContext,
        at date: Date
    ) throws -> LifeAreaInvariantStatus {
        let areas = try context.fetch(FetchDescriptor<MaruneSchemaV5.LifeArea>())
        let projects = try context.fetch(FetchDescriptor<MaruneSchemaV5.Project>())
        let routines = try context.fetch(FetchDescriptor<MaruneSchemaV5.Routine>())
        let records: [BackupModelKind: [OperationalBackupRecord]] = [
            .lifeArea: areas.map {
                OperationalBackupRecord(modelKind: .lifeArea, id: $0.id, payload: [:])
            },
            .project: projects.map {
                OperationalBackupRecord(
                    modelKind: .project,
                    id: $0.id,
                    payload: [
                        "lifeAreaID": .uuid($0.lifeArea?.id),
                        "archivedAt": .date($0.archivedAt),
                    ]
                )
            },
            .routine: routines.map {
                OperationalBackupRecord(
                    modelKind: .routine,
                    id: $0.id,
                    payload: [
                        "lifeAreaID": .uuid($0.lifeArea?.id),
                        "archivedAt": .date($0.archivedAt),
                    ]
                )
            },
        ]
        return LifeAreaInvariantEvaluator.evaluate(OperationalRealitySnapshot(
            capturedAt: date,
            sourceSchemaVersion: StoreGenerationSchemaVersion.v5.rawValue,
            recordsByModel: records
        ))
    }

    private func migrate(
        source: ModelContext,
        destination: ModelContext,
        capturedAt: Date
    ) throws -> V6MigrationExpectedState {
        let sourceAreas = try source.fetch(FetchDescriptor<MaruneSchemaV5.LifeArea>())
        let sourceCategories = try source.fetch(FetchDescriptor<MaruneSchemaV5.ActivityCategory>())
        let sourceProjects = try source.fetch(FetchDescriptor<MaruneSchemaV5.Project>())
        let sourceSteps = try source.fetch(FetchDescriptor<MaruneSchemaV5.ProjectStep>())
        let sourceRoutines = try source.fetch(FetchDescriptor<MaruneSchemaV5.Routine>())
        let sourceBlocks = try source.fetch(FetchDescriptor<MaruneSchemaV5.ScheduledBlock>())
        let sourceExternalLinks = try source.fetch(FetchDescriptor<MaruneSchemaV5.ExternalEventLink>())
        let sourceRoutineOccurrences = try source.fetch(FetchDescriptor<MaruneSchemaV5.RoutineOccurrence>())
        let sourceProjectWorkBlocks = try source.fetch(FetchDescriptor<MaruneSchemaV5.ProjectWorkBlock>())
        let sourceExecutionRecords = try source.fetch(FetchDescriptor<MaruneSchemaV5.ExecutionRecord>())
        let sourceExecutionSessions = try source.fetch(FetchDescriptor<MaruneSchemaV5.ExecutionSession>())
        let sourceIntents = try source.fetch(FetchDescriptor<MaruneSchemaV5.ConfirmedPlanningIntent>())
        let sourceTrustEvents = try source.fetch(FetchDescriptor<MaruneSchemaV5.PlanningTrustEvent>())
        let sourceRecurringPatterns = try source.fetch(FetchDescriptor<MaruneSchemaV5.RecurringTimePattern>())

        guard sourceProjects.allSatisfy({
            ProjectStatus(rawValue: $0.statusRaw) != nil
                && PaceState(rawValue: $0.paceStateRaw) != nil
        }), sourceSteps.allSatisfy({ step in
            guard let status = WorkItemStatus(rawValue: step.statusRaw) else {
                return false
            }
            return step.estimatedMinutes >= 0
                && step.sortOrder >= 0
                && ((status == .completed) == (step.completedAt != nil))
        }),
        sourceRoutines.allSatisfy({ PaceState(rawValue: $0.paceStateRaw) != nil }),
        sourceBlocks.allSatisfy({
            ScheduledBlockKind(rawValue: $0.kindRaw) != nil
                && ScheduledPlanState(rawValue: $0.planStateRaw) != nil
                && ScheduleConstraint(rawValue: $0.constraintRaw) != nil
                && ScheduleTimeSemantics(rawValue: $0.timeSemanticsRaw) != nil
                && ScheduleAvailability(rawValue: $0.availabilityRaw) != nil
                && ScheduleApprovalSource(rawValue: $0.approvalSourceRaw) != nil
        }), sourceExternalLinks.allSatisfy({ ExternalEventProvider(rawValue: $0.providerRaw) != nil }),
        sourceRoutineOccurrences.allSatisfy({
            RoutineDurationVariant(rawValue: $0.durationVariantRaw) != nil
        }), sourceExecutionRecords.allSatisfy({
            ExecutionState(rawValue: $0.executionStateRaw) != nil
                && ExecutionSource(rawValue: $0.sourceRaw) != nil
                && ScheduledBlockKind(rawValue: $0.originKindRaw) != nil
        }), sourceExecutionSessions.allSatisfy({ ExecutionSource(rawValue: $0.sourceRaw) != nil }),
        sourceRecurringPatterns.allSatisfy({
            RecurringTimePatternKind(rawValue: $0.kindRaw) != nil
                && RecurringTimeShapeKind(rawValue: $0.timeShapeRaw) != nil
                && RecurringTimePatternTreatment(rawValue: $0.treatmentRaw) != nil
                && RecurringTimePatternOrigin(rawValue: $0.originRaw) != nil
        }), allIDsAreUnique([
            sourceAreas.map(\.id),
            sourceCategories.map(\.id),
            sourceProjects.map(\.id),
            sourceSteps.map(\.id),
            sourceRoutines.map(\.id),
            sourceBlocks.map(\.id),
            sourceExternalLinks.map(\.id),
            sourceRoutineOccurrences.map(\.id),
            sourceProjectWorkBlocks.map(\.id),
            sourceExecutionRecords.map(\.id),
            sourceExecutionSessions.map(\.id),
            sourceIntents.map(\.id),
            sourceTrustEvents.map(\.id),
            sourceRecurringPatterns.map(\.id),
        ]) else {
            throw V6StoreGenerationMigrationError.candidateValidationFailed
        }

        var areas: [UUID: MaruneSchemaV6.LifeArea] = [:]
        for value in sourceAreas {
            let migrated = MaruneSchemaV6.LifeArea(
                id: value.id,
                name: value.name,
                sortOrder: value.sortOrder,
                symbolName: value.symbolName,
                createdAt: value.createdAt,
                updatedAt: value.updatedAt,
                archivedAt: value.archivedAt
            )
            destination.insert(migrated)
            areas[value.id] = migrated
        }

        var categories: [UUID: MaruneSchemaV6.ActivityCategory] = [:]
        for value in sourceCategories {
            let migrated = MaruneSchemaV6.ActivityCategory(
                id: value.id,
                name: value.name,
                sortOrder: value.sortOrder,
                lifeArea: value.lifeArea.flatMap { areas[$0.id] },
                createdAt: value.createdAt,
                updatedAt: value.updatedAt,
                archivedAt: value.archivedAt
            )
            destination.insert(migrated)
            categories[value.id] = migrated
        }

        var projects: [UUID: MaruneSchemaV6.Project] = [:]
        for value in sourceProjects {
            guard let areaID = value.lifeArea?.id,
                  let area = areas[areaID] else {
                throw V6StoreGenerationMigrationError.lifeAreaReadinessRequired
            }
            let migrated = MaruneSchemaV6.Project(
                id: value.id,
                title: value.title,
                notes: value.notes,
                outcome: value.outcome,
                completionCriteria: value.completionCriteria,
                deadline: value.deadline,
                status: value.status,
                paceState: value.paceState,
                sortOrder: value.sortOrder,
                lifeArea: area,
                createdAt: value.createdAt,
                updatedAt: value.updatedAt,
                archivedAt: value.archivedAt
            )
            destination.insert(migrated)
            projects[value.id] = migrated
        }

        var workItems: [UUID: MaruneSchemaV6.WorkItem] = [:]
        for value in sourceSteps {
            guard let projectID = value.project?.id,
                  let project = projects[projectID] else {
                throw V6StoreGenerationMigrationError.candidateValidationFailed
            }
            let migrated = MaruneSchemaV6.WorkItem(
                id: value.id,
                title: value.title,
                notes: value.notes,
                status: WorkItemStatus(rawValue: value.statusRaw) ?? .fallback,
                estimatedMinutes: value.estimatedMinutes == 0
                    ? nil : value.estimatedMinutes,
                isCritical: value.isCritical,
                sortOrder: value.sortOrder,
                completedAt: value.completedAt,
                project: project,
                createdAt: value.createdAt,
                updatedAt: value.updatedAt
            )
            destination.insert(migrated)
            workItems[value.id] = migrated
        }

        var routines: [UUID: MaruneSchemaV6.Routine] = [:]
        for value in sourceRoutines {
            guard let areaID = value.lifeArea?.id,
                  let area = areas[areaID] else {
                throw V6StoreGenerationMigrationError.lifeAreaReadinessRequired
            }
            let migrated = MaruneSchemaV6.Routine(
                id: value.id,
                title: value.title,
                notes: value.notes,
                paceState: value.paceState,
                normalMinutes: value.normalMinutes,
                reducedMinutes: value.reducedMinutes,
                minimumMinutes: value.minimumMinutes,
                targetOccurrencesPerWeek: value.targetOccurrencesPerWeek,
                sortOrder: value.sortOrder,
                lifeArea: area,
                activityCategory: value.activityCategory.flatMap { categories[$0.id] },
                createdAt: value.createdAt,
                updatedAt: value.updatedAt,
                archivedAt: value.archivedAt
            )
            destination.insert(migrated)
            routines[value.id] = migrated
        }

        var blocks: [UUID: MaruneSchemaV6.ScheduledBlock] = [:]
        for value in sourceBlocks {
            let migrated = MaruneSchemaV6.ScheduledBlock(
                id: value.id,
                title: value.title,
                notes: value.notes,
                location: value.location,
                kind: value.kind,
                planState: value.planState,
                constraint: value.constraint,
                timeSemantics: value.timeSemantics,
                availability: value.availability,
                approvalSource: value.approvalSource,
                plannedStart: value.plannedStart,
                plannedEnd: value.plannedEnd,
                estimatedMinutes: value.estimatedMinutes,
                timeZoneIdentifier: value.timeZoneIdentifier,
                isAllDay: value.isAllDay,
                allDayStartDateKey: value.allDayStartDateKey,
                allDayEndDateKey: value.allDayEndDateKey,
                deadline: value.deadline,
                earliestStart: value.earliestStart,
                latestEnd: value.latestEnd,
                isUserLocked: value.isUserLocked,
                blocksPlanning: value.blocksPlanning,
                approvedAt: value.approvedAt,
                cancelledAt: value.cancelledAt,
                supersededAt: value.supersededAt,
                supersededByBlockID: value.supersededByBlockID,
                lifeArea: value.lifeArea.flatMap { areas[$0.id] },
                activityCategory: value.activityCategory.flatMap { categories[$0.id] },
                createdAt: value.createdAt,
                updatedAt: value.updatedAt
            )
            destination.insert(migrated)
            blocks[value.id] = migrated
        }

        for value in sourceExternalLinks {
            destination.insert(MaruneSchemaV6.ExternalEventLink(
                id: value.id,
                provider: value.provider,
                externalIdentifier: value.externalIdentifier,
                seriesKey: value.seriesKey,
                originalOccurrenceDate: value.originalOccurrenceDate,
                originalOccurrenceLocalDateKey: value.originalOccurrenceLocalDateKey,
                isDetachedOccurrence: value.isDetachedOccurrence,
                acceptedContentHash: value.acceptedContentHash,
                sourceFingerprint: value.sourceFingerprint,
                calendarFingerprint: value.calendarFingerprint,
                calendarTitleSnapshot: value.calendarTitleSnapshot,
                sourceTitleSnapshot: value.sourceTitleSnapshot,
                lastSeenAt: value.lastSeenAt,
                sourceMissingAt: value.sourceMissingAt,
                detachedAt: value.detachedAt,
                ignoredRemovalHash: value.ignoredRemovalHash,
                scheduledBlock: value.scheduledBlock.flatMap { blocks[$0.id] },
                createdAt: value.createdAt,
                updatedAt: value.updatedAt
            ))
        }

        for value in sourceRoutineOccurrences {
            destination.insert(MaruneSchemaV6.RoutineOccurrence(
                id: value.id,
                routineIDSnapshot: value.routineIDSnapshot,
                titleSnapshot: value.titleSnapshot,
                durationVariant: value.durationVariant,
                plannedMinutesSnapshot: value.plannedMinutesSnapshot,
                generationKey: value.generationKey,
                routine: value.routine.flatMap { routines[$0.id] },
                scheduledBlock: value.scheduledBlock.flatMap { blocks[$0.id] },
                createdAt: value.createdAt
            ))
        }

        for value in sourceProjectWorkBlocks {
            destination.insert(MaruneSchemaV6.ProjectWorkBlock(
                id: value.id,
                projectIDSnapshot: value.projectIDSnapshot,
                workItemIDSnapshot: value.projectStepIDSnapshot,
                projectTitleSnapshot: value.projectTitleSnapshot,
                workItemTitleSnapshot: value.stepTitleSnapshot,
                estimatedMinutesSnapshot: value.estimatedMinutesSnapshot,
                workItem: value.projectStep.flatMap { workItems[$0.id] },
                scheduledBlock: value.scheduledBlock.flatMap { blocks[$0.id] },
                createdAt: value.createdAt
            ))
        }

        var executionRecords: [UUID: MaruneSchemaV6.ExecutionRecord] = [:]
        for value in sourceExecutionRecords {
            let migrated = MaruneSchemaV6.ExecutionRecord(
                id: value.id,
                executionState: value.executionState,
                source: value.source,
                scheduledBlockIDSnapshot: value.scheduledBlockIDSnapshot,
                actualStart: value.actualStart,
                actualEnd: value.actualEnd,
                actualDurationSeconds: value.actualDurationSeconds,
                plannedPercentage: value.plannedPercentage,
                titleSnapshot: value.titleSnapshot,
                originKind: value.originKind,
                routineIDSnapshot: value.routineIDSnapshot,
                projectStepIDSnapshot: value.projectStepIDSnapshot,
                lifeAreaIDSnapshot: value.lifeAreaIDSnapshot,
                categoryIDSnapshot: value.categoryIDSnapshot,
                plannedStartSnapshot: value.plannedStartSnapshot,
                plannedEndSnapshot: value.plannedEndSnapshot,
                durationVariant: value.durationVariant,
                finalizedAt: value.finalizedAt,
                voidedAt: value.voidedAt,
                supersedesRecordID: value.supersedesRecordID,
                scheduledBlock: value.scheduledBlock.flatMap { blocks[$0.id] },
                createdAt: value.createdAt,
                updatedAt: value.updatedAt
            )
            destination.insert(migrated)
            executionRecords[value.id] = migrated
        }

        for value in sourceExecutionSessions {
            destination.insert(MaruneSchemaV6.ExecutionSession(
                id: value.id,
                startedAt: value.startedAt,
                endedAt: value.endedAt,
                durationSeconds: value.durationSeconds,
                source: value.source,
                deviceID: value.deviceID,
                record: value.record.flatMap { executionRecords[$0.id] },
                createdAt: value.createdAt,
                updatedAt: value.updatedAt
            ))
        }

        for value in sourceIntents {
            let migratedSourceKind = value.sourceKindRaw
                == ConfirmedPlanningIntentSourceKind.projectStep.rawValue
                ? ConfirmedPlanningIntentSourceKind.workItem.rawValue
                : value.sourceKindRaw
            destination.insert(MaruneSchemaV6.ConfirmedPlanningIntent(
                id: value.id,
                sourceKindRaw: migratedSourceKind,
                sourceStableID: value.sourceStableID,
                scopeRaw: value.scopeRaw,
                effectiveStart: value.effectiveStart,
                effectiveEnd: value.effectiveEnd,
                strengthRaw: value.strengthRaw,
                roleRaw: value.roleRaw,
                targetModeRaw: value.targetModeRaw,
                targetUnitRaw: value.targetUnitRaw,
                minimumValue: value.minimumValue,
                desiredValue: value.desiredValue,
                targetHorizonRaw: value.targetHorizonRaw,
                targetUntil: value.targetUntil,
                confirmationOriginRaw: value.confirmationOriginRaw,
                confirmedAt: value.confirmedAt,
                createdAt: value.createdAt,
                updatedAt: value.updatedAt
            ))
        }

        for value in sourceTrustEvents {
            destination.insert(MaruneSchemaV6.PlanningTrustEvent(
                id: value.id,
                ledgerEpochID: value.ledgerEpochID,
                localOrdinal: value.localOrdinal,
                eventKindRaw: value.eventKindRaw,
                consentBoundaryRaw: value.consentBoundaryRaw,
                occurredAt: value.occurredAt,
                revisionScopeVersion: value.revisionScopeVersion,
                revisionScopeData: value.revisionScopeData,
                beforePlanningRevision: value.beforePlanningRevision,
                afterPlanningRevision: value.afterPlanningRevision,
                correlationKindRaw: value.correlationKindRaw,
                correlationIDRaw: value.correlationIDRaw,
                payloadVersion: value.payloadVersion,
                payloadData: value.payloadData,
                payloadFingerprint: value.payloadFingerprint,
                createdAt: value.createdAt
            ))
        }

        for value in sourceRecurringPatterns {
            destination.insert(MaruneSchemaV6.RecurringTimePattern(try value.value()))
        }
        try destination.save()
        let snapshot = expectedV6Snapshot(
            capturedAt: capturedAt,
            areas: sourceAreas,
            categories: sourceCategories,
            projects: sourceProjects,
            steps: sourceSteps,
            routines: sourceRoutines,
            blocks: sourceBlocks,
            externalLinks: sourceExternalLinks,
            occurrences: sourceRoutineOccurrences,
            workBlocks: sourceProjectWorkBlocks,
            executionRecords: sourceExecutionRecords,
            executionSessions: sourceExecutionSessions,
            intents: sourceIntents,
            trustEvents: sourceTrustEvents,
            recurringPatterns: sourceRecurringPatterns
        )
        return V6MigrationExpectedState(
            snapshot: snapshot,
            digests: try MaruneBackupCodec.realityDigests(snapshot: snapshot)
        )
    }

    private func validate(
        _ context: ModelContext,
        expectedState: V6MigrationExpectedState
    ) throws {
        let actual = try v6Snapshot(
            context,
            capturedAt: expectedState.snapshot.capturedAt
        )
        guard actual == expectedState.snapshot,
              try MaruneBackupCodec.realityDigests(snapshot: actual) == expectedState.digests else {
            throw V6StoreGenerationMigrationError.candidateValidationFailed
        }
    }

    /// Builds the expected V6 semantic image directly from the immutable V5
    /// read copy. This is intentionally independent from the candidate store:
    /// the reopened candidate must equal every scalar and relationship here,
    /// not merely its own counts or self-derived seal.
    private func expectedV6Snapshot(
        capturedAt: Date,
        areas: [MaruneSchemaV5.LifeArea],
        categories: [MaruneSchemaV5.ActivityCategory],
        projects: [MaruneSchemaV5.Project],
        steps: [MaruneSchemaV5.ProjectStep],
        routines: [MaruneSchemaV5.Routine],
        blocks: [MaruneSchemaV5.ScheduledBlock],
        externalLinks: [MaruneSchemaV5.ExternalEventLink],
        occurrences: [MaruneSchemaV5.RoutineOccurrence],
        workBlocks: [MaruneSchemaV5.ProjectWorkBlock],
        executionRecords: [MaruneSchemaV5.ExecutionRecord],
        executionSessions: [MaruneSchemaV5.ExecutionSession],
        intents: [MaruneSchemaV5.ConfirmedPlanningIntent],
        trustEvents: [MaruneSchemaV5.PlanningTrustEvent],
        recurringPatterns: [MaruneSchemaV5.RecurringTimePattern]
    ) -> OperationalRealitySnapshot {
        OperationalRealitySnapshot(
            capturedAt: capturedAt,
            sourceSchemaVersion: MaruneSchemaV6Records.schemaVersion,
            recordsByModel: [
                .lifeArea: areas.map { value in
                    OperationalBackupRecord(modelKind: .lifeArea, id: value.id, payload: [
                        "name": .string(value.name), "sortOrder": .int(value.sortOrder),
                        "symbolName": .string(value.symbolName), "createdAt": .date(value.createdAt),
                        "updatedAt": .date(value.updatedAt), "archivedAt": .date(value.archivedAt),
                    ])
                },
                .activityCategory: categories.map { value in
                    OperationalBackupRecord(modelKind: .activityCategory, id: value.id, payload: [
                        "name": .string(value.name), "sortOrder": .int(value.sortOrder),
                        "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
                        "archivedAt": .date(value.archivedAt), "lifeAreaID": .uuid(value.lifeArea?.id),
                    ])
                },
                .project: projects.map { value in
                    OperationalBackupRecord(modelKind: .project, id: value.id, payload: [
                        "title": .string(value.title), "notes": .string(value.notes),
                        "outcome": .string(value.outcome),
                        "completionCriteria": .string(value.completionCriteria),
                        "deadline": .date(value.deadline), "statusRaw": .string(value.statusRaw),
                        "paceStateRaw": .string(value.paceStateRaw), "sortOrder": .int(value.sortOrder),
                        "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
                        "archivedAt": .date(value.archivedAt), "lifeAreaID": .uuid(value.lifeArea?.id),
                    ])
                },
                .workItem: steps.map { value in
                    OperationalBackupRecord(modelKind: .workItem, id: value.id, payload: [
                        "title": .string(value.title), "notes": .string(value.notes),
                        "statusRaw": .string(value.statusRaw),
                        "estimatedMinutes": .int(value.estimatedMinutes == 0 ? nil : value.estimatedMinutes),
                        "isCritical": .boolean(value.isCritical), "sortOrder": .int(value.sortOrder),
                        "completedAt": .date(value.completedAt), "createdAt": .date(value.createdAt),
                        "updatedAt": .date(value.updatedAt), "projectID": .uuid(value.project?.id),
                        "standaloneLifeAreaID": .null,
                        "deadlineKindRaw": .string(WorkItemDeadlineKind.none.rawValue),
                        "deadlineLocalDateKey": .null, "deadlineTimeZoneIdentifier": .null,
                        "deadlineExactDate": .null,
                    ])
                },
                .routine: routines.map { value in
                    OperationalBackupRecord(modelKind: .routine, id: value.id, payload: [
                        "title": .string(value.title), "notes": .string(value.notes),
                        "paceStateRaw": .string(value.paceStateRaw),
                        "normalMinutes": .int(value.normalMinutes),
                        "reducedMinutes": .int(value.reducedMinutes),
                        "minimumMinutes": .int(value.minimumMinutes),
                        "targetOccurrencesPerWeek": .int(value.targetOccurrencesPerWeek),
                        "sortOrder": .int(value.sortOrder), "createdAt": .date(value.createdAt),
                        "updatedAt": .date(value.updatedAt), "archivedAt": .date(value.archivedAt),
                        "lifeAreaID": .uuid(value.lifeArea?.id),
                        "activityCategoryID": .uuid(value.activityCategory?.id),
                    ])
                },
                .scheduledBlock: blocks.map { value in
                    OperationalBackupRecord(modelKind: .scheduledBlock, id: value.id, payload: [
                        "title": .string(value.title), "notes": .string(value.notes),
                        "location": .string(value.location), "kindRaw": .string(value.kindRaw),
                        "planStateRaw": .string(value.planStateRaw),
                        "constraintRaw": .string(value.constraintRaw),
                        "timeSemanticsRaw": .string(value.timeSemanticsRaw),
                        "availabilityRaw": .string(value.availabilityRaw),
                        "approvalSourceRaw": .string(value.approvalSourceRaw),
                        "plannedStart": .date(value.plannedStart), "plannedEnd": .date(value.plannedEnd),
                        "estimatedMinutes": .int(value.estimatedMinutes),
                        "timeZoneIdentifier": .string(value.timeZoneIdentifier),
                        "isAllDay": .boolean(value.isAllDay),
                        "allDayStartDateKey": .string(value.allDayStartDateKey),
                        "allDayEndDateKey": .string(value.allDayEndDateKey),
                        "deadline": .date(value.deadline), "earliestStart": .date(value.earliestStart),
                        "latestEnd": .date(value.latestEnd), "isUserLocked": .boolean(value.isUserLocked),
                        "blocksPlanning": .boolean(value.blocksPlanning),
                        "approvedAt": .date(value.approvedAt), "cancelledAt": .date(value.cancelledAt),
                        "supersededAt": .date(value.supersededAt),
                        "supersededByBlockID": .uuid(value.supersededByBlockID),
                        "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
                        "lifeAreaID": .uuid(value.lifeArea?.id),
                        "activityCategoryID": .uuid(value.activityCategory?.id),
                    ])
                },
                .projectWorkBlock: workBlocks.map { value in
                    OperationalBackupRecord(modelKind: .projectWorkBlock, id: value.id, payload: [
                        "projectIDSnapshot": .uuid(value.projectIDSnapshot),
                        "workItemIDSnapshot": .uuid(value.projectStepIDSnapshot),
                        "projectTitleSnapshot": .string(value.projectTitleSnapshot),
                        "workItemTitleSnapshot": .string(value.stepTitleSnapshot),
                        "estimatedMinutesSnapshot": .int(value.estimatedMinutesSnapshot),
                        "createdAt": .date(value.createdAt),
                        "workItemID": .uuid(value.projectStep?.id),
                        "scheduledBlockID": .uuid(value.scheduledBlock?.id),
                    ])
                },
                .routineOccurrence: occurrences.map { value in
                    OperationalBackupRecord(modelKind: .routineOccurrence, id: value.id, payload: [
                        "routineIDSnapshot": .uuid(value.routineIDSnapshot),
                        "titleSnapshot": .string(value.titleSnapshot),
                        "durationVariantRaw": .string(value.durationVariantRaw),
                        "plannedMinutesSnapshot": .int(value.plannedMinutesSnapshot),
                        "generationKey": .string(value.generationKey), "createdAt": .date(value.createdAt),
                        "routineID": .uuid(value.routine?.id),
                        "scheduledBlockID": .uuid(value.scheduledBlock?.id),
                    ])
                },
                .executionRecord: executionRecords.map { value in
                    OperationalBackupRecord(modelKind: .executionRecord, id: value.id, payload: [
                        "executionStateRaw": .string(value.executionStateRaw),
                        "sourceRaw": .string(value.sourceRaw),
                        "scheduledBlockIDSnapshot": .uuid(value.scheduledBlockIDSnapshot),
                        "actualStart": .date(value.actualStart), "actualEnd": .date(value.actualEnd),
                        "actualDurationSeconds": .int(value.actualDurationSeconds),
                        "plannedPercentage": .double(value.plannedPercentage),
                        "titleSnapshot": .string(value.titleSnapshot),
                        "originKindRaw": .string(value.originKindRaw),
                        "routineIDSnapshot": .uuid(value.routineIDSnapshot),
                        "workItemIDSnapshot": .uuid(value.projectStepIDSnapshot),
                        "lifeAreaIDSnapshot": .uuid(value.lifeAreaIDSnapshot),
                        "categoryIDSnapshot": .uuid(value.categoryIDSnapshot),
                        "plannedStartSnapshot": .date(value.plannedStartSnapshot),
                        "plannedEndSnapshot": .date(value.plannedEndSnapshot),
                        "durationVariantSnapshot": .string(value.durationVariantSnapshot),
                        "finalizedAt": .date(value.finalizedAt), "voidedAt": .date(value.voidedAt),
                        "supersedesRecordID": .uuid(value.supersedesRecordID),
                        "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
                        "scheduledBlockID": .uuid(value.scheduledBlock?.id),
                    ])
                },
                .executionSession: executionSessions.map { value in
                    OperationalBackupRecord(modelKind: .executionSession, id: value.id, payload: [
                        "startedAt": .date(value.startedAt), "endedAt": .date(value.endedAt),
                        "durationSeconds": .int(value.durationSeconds),
                        "sourceRaw": .string(value.sourceRaw), "deviceID": .string(value.deviceID),
                        "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
                        "recordID": .uuid(value.record?.id),
                    ])
                },
                .externalEventLink: externalLinks.map { value in
                    OperationalBackupRecord(modelKind: .externalEventLink, id: value.id, payload: [
                        "providerRaw": .string(value.providerRaw),
                        "externalIdentifier": .string(value.externalIdentifier),
                        "seriesKey": .string(value.seriesKey),
                        "originalOccurrenceDate": .date(value.originalOccurrenceDate),
                        "originalOccurrenceLocalDateKey": .string(value.originalOccurrenceLocalDateKey),
                        "isDetachedOccurrence": .boolean(value.isDetachedOccurrence),
                        "acceptedContentHash": .string(value.acceptedContentHash),
                        "sourceFingerprint": .string(value.sourceFingerprint),
                        "calendarFingerprint": .string(value.calendarFingerprint),
                        "calendarTitleSnapshot": .string(value.calendarTitleSnapshot),
                        "sourceTitleSnapshot": .string(value.sourceTitleSnapshot),
                        "lastSeenAt": .date(value.lastSeenAt),
                        "sourceMissingAt": .date(value.sourceMissingAt),
                        "detachedAt": .date(value.detachedAt),
                        "ignoredRemovalHash": .string(value.ignoredRemovalHash),
                        "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
                        "scheduledBlockID": .uuid(value.scheduledBlock?.id),
                    ])
                },
                .confirmedPlanningIntent: intents.map { value in
                    let sourceKind = value.sourceKindRaw
                        == ConfirmedPlanningIntentSourceKind.projectStep.rawValue
                        ? ConfirmedPlanningIntentSourceKind.workItem.rawValue
                        : value.sourceKindRaw
                    return OperationalBackupRecord(
                        modelKind: .confirmedPlanningIntent,
                        id: value.id,
                        payload: [
                            "sourceKindRaw": .string(sourceKind),
                            "sourceStableID": .uuid(value.sourceStableID),
                            "scopeRaw": .string(value.scopeRaw),
                            "effectiveStart": .date(value.effectiveStart),
                            "effectiveEnd": .date(value.effectiveEnd),
                            "strengthRaw": .string(value.strengthRaw),
                            "roleRaw": .string(value.roleRaw),
                            "targetModeRaw": .string(value.targetModeRaw),
                            "targetUnitRaw": .string(value.targetUnitRaw),
                            "minimumValue": .int(value.minimumValue),
                            "desiredValue": .int(value.desiredValue),
                            "targetHorizonRaw": .string(value.targetHorizonRaw),
                            "targetUntil": .date(value.targetUntil),
                            "confirmationOriginRaw": .string(value.confirmationOriginRaw),
                            "confirmedAt": .date(value.confirmedAt),
                            "createdAt": .date(value.createdAt),
                            "updatedAt": .date(value.updatedAt),
                        ]
                    )
                },
                .planningTrustEvent: trustEvents.map { value in
                    OperationalBackupRecord(modelKind: .planningTrustEvent, id: value.id, payload: [
                        "ledgerEpochID": .uuid(value.ledgerEpochID),
                        "localOrdinal": .int64(value.localOrdinal),
                        "eventKindRaw": .string(value.eventKindRaw),
                        "consentBoundaryRaw": .string(value.consentBoundaryRaw),
                        "occurredAt": .date(value.occurredAt),
                        "revisionScopeVersion": .string(value.revisionScopeVersion),
                        "revisionScopeData": .data(value.revisionScopeData),
                        "beforePlanningRevision": .string(value.beforePlanningRevision),
                        "afterPlanningRevision": .string(value.afterPlanningRevision),
                        "correlationKindRaw": .string(value.correlationKindRaw),
                        "correlationIDRaw": .string(value.correlationIDRaw),
                        "payloadVersion": .string(value.payloadVersion),
                        "payloadData": .data(value.payloadData),
                        "payloadFingerprint": .string(value.payloadFingerprint),
                        "createdAt": .date(value.createdAt),
                    ])
                },
                .recurringTimePattern: recurringPatterns.map { value in
                    OperationalBackupRecord(modelKind: .recurringTimePattern, id: value.id, payload: [
                        "label": .string(value.label), "kindRaw": .string(value.kindRaw),
                        "weekdayMask": .int(value.weekdayMask),
                        "timeShapeRaw": .string(value.timeShapeRaw),
                        "startMinute": .int(value.startMinute),
                        "durationMinutes": .int(value.durationMinutes),
                        "windowLengthMinutes": .int(value.windowLengthMinutes),
                        "requiredProtectedMinutes": .int(value.requiredProtectedMinutes),
                        "treatmentRaw": .string(value.treatmentRaw),
                        "activeStartDateKey": .string(value.activeStartDateKey),
                        "activeEndDateKey": .string(value.activeEndDateKey),
                        "travelBeforeMinutes": .int(value.travelBeforeMinutes),
                        "travelAfterMinutes": .int(value.travelAfterMinutes),
                        "originRaw": .string(value.originRaw),
                        "provenanceProviderRaw": .string(value.provenanceProviderRaw),
                        "provenanceCalendarIdentifier": .string(value.provenanceCalendarIdentifier),
                        "provenanceEventIdentifier": .string(value.provenanceEventIdentifier),
                        "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
                    ])
                },
            ]
        )
    }

    private func v6Snapshot(
        _ context: ModelContext,
        capturedAt: Date
    ) throws -> OperationalRealitySnapshot {
        try MaruneSchemaV6Records.snapshot(context, capturedAt: capturedAt)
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

    private func storeArtifactExists(_ url: URL) -> Bool {
        bootstrap.fileManager.fileExists(atPath: url.path)
            || bootstrap.fileManager.fileExists(atPath: url.path + "-wal")
            || bootstrap.fileManager.fileExists(atPath: url.path + "-shm")
    }

    private func allIDsAreUnique(_ groups: [[UUID]]) -> Bool {
        groups.allSatisfy { Set($0).count == $0.count }
    }
}
