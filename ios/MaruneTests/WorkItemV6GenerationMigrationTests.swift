import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("V5 to V6 generation-staged WorkItem migration")
struct WorkItemV6GenerationMigrationTests {
    @Test("Empty V5 still cuts over to a separate sealed V6 generation and relaunch is idempotent")
    func emptyV5AndRelaunch() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.bootstrapV5()

        let first = try V6StoreGenerationMigrationCoordinator(
            bootstrap: fixture.bootstrap
        ).prepareActiveGeneration(source, at: fixture.now)
        #expect(first.didMigrate)
        #expect(first.activeGeneration.generationID != source.generationID)
        #expect(try fixture.bootstrap.readSeal(first.activeGeneration.generationID).origin
            == .schemaMigration)

        let second = try V6StoreGenerationMigrationCoordinator(
            bootstrap: fixture.bootstrap
        ).prepareActiveGeneration(first.activeGeneration, at: fixture.now)
        #expect(!second.didMigrate)
        #expect(second.activeGeneration == first.activeGeneration)
        let reopened = try fixture.openV6(second.activeGeneration)
        let workItemCount = try reopened.mainContext.fetchCount(FetchDescriptor<MaruneSchemaV6.WorkItem>())
        #expect(workItemCount == 0)
    }

    @Test("Ready V5 migrates into a separate validated generation with stable IDs")
    func readyV5Migration() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.bootstrapV5()
        let ids = try fixture.seedReadyV5(at: source)
        let beforePointer = try fixture.bootstrap.readPointer()

        let result = try V6StoreGenerationMigrationCoordinator(
            bootstrap: fixture.bootstrap
        ).prepareActiveGeneration(source, at: fixture.now)

        #expect(result.didMigrate)
        #expect(result.activeGeneration.generationID != source.generationID)
        #expect(try fixture.bootstrap.readPointer().activeGeneration == result.activeGeneration)
        #expect(beforePointer.activeGeneration == source)
        #expect(try fixture.bootstrap.schemaVersion(result.activeGeneration) == .v6)

        let container = try fixture.openV6(result.activeGeneration)
        let context = container.mainContext
        #expect(MaruneSchemaV6.models.count == 14)
        let areas = try context.fetch(FetchDescriptor<MaruneSchemaV6.LifeArea>())
        let categories = try context.fetch(FetchDescriptor<MaruneSchemaV6.ActivityCategory>())
        let projects = try context.fetch(FetchDescriptor<MaruneSchemaV6.Project>())
        let workItems = try context.fetch(FetchDescriptor<MaruneSchemaV6.WorkItem>())
        let migrated = try #require(workItems.first { $0.id == ids.stepID })
        #expect(Set(areas.map(\.id)) == ids.areaIDs)
        #expect(Set(categories.map(\.id)) == [ids.categoryID])
        #expect(Set(projects.map(\.id)) == ids.projectIDs)
        #expect(Set(workItems.map(\.id)) == ids.stepIDs)
        #expect(migrated.project?.id == ids.projectID)
        #expect(migrated.standaloneLifeArea == nil)
        #expect(migrated.sortOrder == 3)
        #expect(migrated.status == .completed)
        #expect(migrated.estimatedMinutes == 75)
        #expect(migrated.completedAt == fixture.now.addingTimeInterval(-60))
        #expect(migrated.deadline == .none)
        let unknownEffort = try #require(workItems.first { $0.id == ids.unknownEffortStepID })
        #expect(unknownEffort.estimatedMinutes == nil)
        #expect(unknownEffort.project?.id == ids.projectID)
        #expect(workItems.allSatisfy {
            $0.project != nil && $0.standaloneLifeArea == nil
        })

        let routines = try context.fetch(FetchDescriptor<MaruneSchemaV6.Routine>())
        let routine = try #require(routines.first { $0.id == ids.routineID })
        #expect(routine.lifeArea?.id == ids.activeAreaID)
        #expect(routine.activityCategory?.id == ids.categoryID)

        let blocks = try context.fetch(FetchDescriptor<MaruneSchemaV6.ScheduledBlock>())
        #expect(Set(blocks.map(\.id)) == ids.blockIDs)
        let workDetails = try context.fetch(FetchDescriptor<MaruneSchemaV6.ProjectWorkBlock>())
        let workDetail = try #require(workDetails.first { $0.id == ids.projectWorkBlockID })
        #expect(workDetail.workItemIDSnapshot == ids.stepID)
        #expect(workDetail.workItem?.id == ids.stepID)
        #expect(workDetail.scheduledBlock?.id == ids.projectBlockID)
        let occurrences = try context.fetch(FetchDescriptor<MaruneSchemaV6.RoutineOccurrence>())
        let occurrence = try #require(occurrences.first { $0.id == ids.routineOccurrenceID })
        #expect(occurrence.routine?.id == ids.routineID)
        #expect(occurrence.scheduledBlock?.id == ids.routineBlockID)
        let links = try context.fetch(FetchDescriptor<MaruneSchemaV6.ExternalEventLink>())
        #expect(links.first?.id == ids.externalEventLinkID)
        #expect(links.first?.scheduledBlock?.id == ids.externalBlockID)

        let records = try context.fetch(FetchDescriptor<MaruneSchemaV6.ExecutionRecord>())
        let record = try #require(records.first { $0.id == ids.executionRecordID })
        #expect(record.workItemIDSnapshot == ids.stepID)
        #expect(record.scheduledBlock?.id == ids.projectBlockID)
        let sessions = try context.fetch(FetchDescriptor<MaruneSchemaV6.ExecutionSession>())
        #expect(sessions.first?.id == ids.executionSessionID)
        #expect(sessions.first?.record?.id == ids.executionRecordID)

        let intents = try context.fetch(FetchDescriptor<MaruneSchemaV6.ConfirmedPlanningIntent>())
        #expect(intents.map(\.id) == [ids.intentID])
        #expect(intents.first?.sourceKindRaw == ConfirmedPlanningIntentSourceKind.workItem.rawValue)
        #expect(intents.first?.sourceStableID == ids.stepID)
        let trust = try context.fetch(FetchDescriptor<MaruneSchemaV6.PlanningTrustEvent>())
        #expect(trust.map(\.id) == [ids.trustEventID])
        #expect(trust.first?.payloadData == ids.trustPayload)
        let patterns = try context.fetch(FetchDescriptor<MaruneSchemaV6.RecurringTimePattern>())
        #expect(patterns.map(\.id) == [ids.recurringPatternID])
        #expect(try patterns.first?.value().travelBeforeMinutes == 15)

        // The V6 mapping, as the V6 build's actor captured it.
        let firstSnapshot = try MaruneSchemaV6Records.snapshot(
            container.mainContext,
            capturedAt: fixture.now
        )
        let relaunched = try V6StoreGenerationMigrationCoordinator(
            bootstrap: fixture.bootstrap
        ).prepareActiveGeneration(result.activeGeneration, at: fixture.now.addingTimeInterval(1))
        #expect(!relaunched.didMigrate)
        let reopened = try fixture.openV6(relaunched.activeGeneration)
        let relaunchedSnapshot = try MaruneSchemaV6Records.snapshot(
            reopened.mainContext,
            capturedAt: fixture.now
        )
        #expect(relaunchedSnapshot == firstSnapshot)
    }

    @Test("Unready V5 fails closed and preserves the active pointer and all source rows")
    func unreadyV5Migration() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.bootstrapV5()
        let ids = try fixture.seedUnreadyV5(at: source)
        let pointerBefore = try fixture.bootstrap.readPointer()

        #expect(throws: V6StoreGenerationMigrationError.lifeAreaReadinessRequired) {
            try V6StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap
            ).prepareActiveGeneration(source, at: fixture.now)
        }

        #expect(try fixture.bootstrap.readPointer() == pointerBefore)
        #expect(try fixture.bootstrap.schemaVersion(source) == .v5)
        let container = try fixture.openV5(source)
        let context = container.mainContext
        #expect(try context.fetchCount(FetchDescriptor<MaruneSchemaV5.Project>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<MaruneSchemaV5.Routine>()) == 1)
        let steps = try context.fetch(FetchDescriptor<MaruneSchemaV5.ProjectStep>())
        #expect(steps.map(\.id) == [ids.stepID])
        #expect(try context.fetchCount(FetchDescriptor<MaruneSchemaV5.LifeArea>()) == 0)
    }

    @Test("Archived unresolved V5 rows block V6 readiness just like active rows")
    func archivedUnresolvedV5Migration() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.bootstrapV5()
        try fixture.seedArchivedUnreadyV5(at: source)
        let pointerBytes = try Data(contentsOf: fixture.bootstrap.activePointerURL)
        let sourceURL = try fixture.bootstrap.storeURL(source)
        let sourceBytes = try fixture.storeArtifactBytes(sourceURL)

        #expect(throws: V6StoreGenerationMigrationError.lifeAreaReadinessRequired) {
            try V6StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap
            ).prepareActiveGeneration(source, at: fixture.now)
        }
        #expect(try Data(contentsOf: fixture.bootstrap.activePointerURL) == pointerBytes)
        #expect(try fixture.storeArtifactBytes(sourceURL) == sourceBytes)
        let reopened = try fixture.openV5(source)
        #expect(try reopened.mainContext.fetch(FetchDescriptor<MaruneSchemaV5.Project>())
            .allSatisfy { $0.archivedAt != nil && $0.lifeArea == nil })
        #expect(try reopened.mainContext.fetch(FetchDescriptor<MaruneSchemaV5.Routine>())
            .allSatisfy { $0.archivedAt != nil && $0.lifeArea == nil })
    }

    @Test("Scale V5 store migrates one-for-one without changing WorkItem UUIDs")
    func scaleV5Migration() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.bootstrapV5()
        let expectedIDs = try fixture.seedScaleReadyV5(at: source, count: 500)

        let migrated = try V6StoreGenerationMigrationCoordinator(
            bootstrap: fixture.bootstrap
        ).prepareActiveGeneration(source, at: fixture.now)
        let reopened = try fixture.openV6(migrated.activeGeneration)
        let actualIDs = Set(try reopened.mainContext.fetch(
            FetchDescriptor<MaruneSchemaV6.WorkItem>()
        ).map(\.id))
        #expect(actualIDs == expectedIDs)
        #expect(actualIDs.count == 500)
    }

    @Test("Post-commit activation failure restores V5 pointer before removing candidate")
    func pointerCommitFailureRollsBackToV5() throws {
        let fixture = try Fixture(afterPointerCommit: { descriptor in
            if descriptor.origin == .schemaMigration {
                throw InjectedPointerCommitFailure()
            }
        })
        defer { fixture.remove() }
        let source = try fixture.bootstrapV5()
        _ = try fixture.seedReadyV5(at: source)
        let sourceURL = try fixture.bootstrap.storeURL(source)
        let sourceBytes = try ["", "-wal", "-shm"].reduce(
            into: [String: Data](),
            { result, suffix in
                let url = URL(fileURLWithPath: sourceURL.path + suffix)
                if FileManager.default.fileExists(atPath: url.path) {
                    result[suffix] = try Data(contentsOf: url)
                }
            }
        )

        #expect(throws: V6StoreGenerationMigrationError.candidateValidationFailed) {
            try V6StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap
            ).prepareActiveGeneration(source, at: fixture.now)
        }

        #expect(try fixture.bootstrap.readPointer().activeGeneration == source)
        #expect(try fixture.bootstrap.schemaVersion(source) == .v5)
        for (suffix, expected) in sourceBytes {
            #expect(try Data(contentsOf: URL(fileURLWithPath: sourceURL.path + suffix))
                == expected)
        }
        let generations = try FileManager.default.contentsOfDirectory(
            at: fixture.bootstrap.generationsRoot,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ).filter { $0.hasDirectoryPath }
        #expect(generations.map(\.lastPathComponent) == [source.generationID.uuidString.lowercased()])
    }

    @Test("Invalid V5 raw value fails closed before candidate activation")
    func invalidRawValuePreservesV5() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.bootstrapV5()
        let ids = try fixture.seedReadyV5(at: source)
        let pointerBefore = try fixture.bootstrap.readPointer()
        let sourceStore = try fixture.openV5(source)
        let step = try #require(sourceStore.mainContext.fetch(
            FetchDescriptor<MaruneSchemaV5.ProjectStep>()
        ).first { $0.id == ids.stepID })
        step.statusRaw = "invalid-status-that-must-not-coerce"
        try sourceStore.mainContext.save()

        #expect(throws: V6StoreGenerationMigrationError.candidateValidationFailed) {
            try V6StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap
            ).prepareActiveGeneration(source, at: fixture.now)
        }
        #expect(try fixture.bootstrap.readPointer() == pointerBefore)
        #expect(try fixture.bootstrap.schemaVersion(source) == .v5)
        let reopened = try fixture.openV5(source)
        #expect(try reopened.mainContext.fetch(
            FetchDescriptor<MaruneSchemaV5.ProjectStep>()
        ).first { $0.id == ids.stepID }?.statusRaw == "invalid-status-that-must-not-coerce")
    }

    @Test("Negative effort and inconsistent completion preserve V5 with pointer zero-write")
    func invalidLegacyStepShapePreservesV5() throws {
        for corruption in ["negative-effort", "completion-mismatch"] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let source = try fixture.bootstrapV5()
            let ids = try fixture.seedReadyV5(at: source)
            let pointerBefore = try fixture.bootstrap.readPointer()
            let sourceStore = try fixture.openV5(source)
            let step = try #require(sourceStore.mainContext.fetch(
                FetchDescriptor<MaruneSchemaV5.ProjectStep>()
            ).first { $0.id == ids.stepID })
            if corruption == "negative-effort" {
                step.estimatedMinutes = -15
            } else {
                step.completedAt = nil
            }
            try sourceStore.mainContext.save()

            #expect(throws: V6StoreGenerationMigrationError.candidateValidationFailed) {
                try V6StoreGenerationMigrationCoordinator(
                    bootstrap: fixture.bootstrap
                ).prepareActiveGeneration(source, at: fixture.now)
            }
            #expect(try fixture.bootstrap.readPointer() == pointerBefore)
            #expect(try fixture.bootstrap.schemaVersion(source) == .v5)
            let reopened = try fixture.openV5(source)
            let preserved = try #require(reopened.mainContext.fetch(
                FetchDescriptor<MaruneSchemaV5.ProjectStep>()
            ).first { $0.id == ids.stepID })
            if corruption == "negative-effort" {
                #expect(preserved.estimatedMinutes == -15)
            } else {
                #expect(preserved.completedAt == nil)
                #expect(preserved.statusRaw == ProjectStepStatus.completed.rawValue)
            }
        }
    }

    @Test("Candidate scalar corruption fails validation before active pointer cutover")
    func candidateCorruptionPreservesV5() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.bootstrapV5()
        let ids = try fixture.seedReadyV5(at: source)
        let pointerBefore = try fixture.bootstrap.readPointer()
        let sourceStoreURL = try fixture.bootstrap.storeURL(source)
        let sourceBytesBefore = try fixture.storeArtifactBytes(sourceStoreURL)

        #expect(throws: V6StoreGenerationMigrationError.candidateValidationFailed) {
            try V6StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap,
                afterCandidateMigration: { context in
                    let item = try #require(try context.fetch(
                        FetchDescriptor<MaruneSchemaV6.WorkItem>()
                    ).first { $0.id == ids.stepID })
                    item.title = "주입된 후보 손상"
                    try context.save()
                }
            ).prepareActiveGeneration(source, at: fixture.now)
        }

        #expect(try fixture.bootstrap.readPointer() == pointerBefore)
        #expect(try fixture.bootstrap.schemaVersion(source) == .v5)
        #expect(try fixture.storeArtifactBytes(sourceStoreURL) == sourceBytesBefore)
        let generationDirectories = try FileManager.default.contentsOfDirectory(
            at: fixture.bootstrap.generationsRoot,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ).filter(\.hasDirectoryPath)
        #expect(generationDirectories.map(\.lastPathComponent) == [
            source.generationID.uuidString.lowercased(),
        ])
    }

    @Test("Legitimate post-migration WorkItem and Trust writes survive relaunch")
    func legitimateV6WritesSurviveRelaunch() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.bootstrapV5()
        let ids = try fixture.seedReadyV5(at: source)
        // V5 becomes V6, V7, V8, V9, V10, and then the current V11 generation, where the app writes.
        let migrated = try V11StoreGenerationMigrationCoordinator(
            bootstrap: fixture.bootstrap
        ).prepareActiveGeneration(source, at: fixture.now)
        let v6Generation = try #require(try fixture.retainedGeneration(
            schema: .v6,
            excluding: [source, migrated.activeGeneration]
        ))

        let activeStore = try fixture.openCurrent(migrated.activeGeneration)
        let item = try #require(try activeStore.mainContext.fetch(
            FetchDescriptor<WorkItem>()
        ).first { $0.id == ids.stepID })
        let owner = PlanningPersistenceOwner(modelContainer: activeStore)
        _ = try await owner.updateWorkItem(
            id: item.id,
            expectedUpdatedAt: item.updatedAt,
            values: WorkItemWriteValues(
                title: "정상적으로 수정한 발표",
                notes: item.notes,
                status: item.status,
                estimatedMinutes: item.estimatedMinutes,
                isCritical: item.isCritical,
                deadline: item.deadline,
                placement: .project(projectID: ids.projectID)
            ),
            at: fixture.now.addingTimeInterval(120)
        )

        let relaunched = try V11StoreGenerationMigrationCoordinator(
            bootstrap: fixture.bootstrap
        ).prepareActiveGeneration(migrated.activeGeneration, at: fixture.now.addingTimeInterval(180))

        #expect(!relaunched.didMigrate)
        #expect(relaunched.activeGeneration == migrated.activeGeneration)
        #expect(try fixture.bootstrap.readPointer().activeGeneration == migrated.activeGeneration)
        let reopened = try fixture.openCurrent(relaunched.activeGeneration)
        #expect(try reopened.mainContext.fetch(FetchDescriptor<WorkItem>())
            .first { $0.id == ids.stepID }?.title == "정상적으로 수정한 발표")
        #expect(try reopened.mainContext.fetchCount(
            FetchDescriptor<PlanningTrustEvent>()
        ) == 2)
        #expect(FileManager.default.fileExists(
            atPath: fixture.bootstrap.generationDirectory(
                migrated.activeGeneration.generationID
            ).path
        ))
        // The retained V5 and V6 generations remain present, but this test
        // deliberately does not reopen those older stores after cutover.
        #expect(FileManager.default.fileExists(
            atPath: fixture.bootstrap.generationDirectory(source.generationID).path
        ))
        #expect(FileManager.default.fileExists(
            atPath: fixture.bootstrap.generationDirectory(v6Generation.generationID).path
        ))
    }

    @Test("V6 marker and seal disagreement fails closed without touching store or pointer")
    func markerlessV6FailsClosed() throws {
        for origin in [StoreGenerationOrigin.schemaMigration, .restoredBackup] {
            for badMarker in [Optional<StoreGenerationSchemaVersion>.none, .v5] {
                let fixture = try Fixture()
                defer { fixture.remove() }
                let source = try fixture.bootstrapV5()
                _ = try fixture.seedReadyV5(at: source)
                let migrated = try V6StoreGenerationMigrationCoordinator(
                    bootstrap: fixture.bootstrap
                ).prepareActiveGeneration(source, at: fixture.now)
                let active = StoreGenerationDescriptor(
                    version: migrated.activeGeneration.version,
                    generationID: migrated.activeGeneration.generationID,
                    locationKind: migrated.activeGeneration.locationKind,
                    relativeStorePath: migrated.activeGeneration.relativeStorePath,
                    createdAt: migrated.activeGeneration.createdAt,
                    origin: origin
                )
                if origin == .restoredBackup {
                    try fixture.bootstrap.writePointer(active)
                }
                let markerURL = try fixture.bootstrap.schemaMarkerURL(active)
                try FileManager.default.removeItem(at: markerURL)
                if let badMarker {
                    try fixture.bootstrap.writeSchemaVersion(badMarker, for: active)
                }
                let storeURL = try fixture.bootstrap.storeURL(active)
                let beforeArtifacts = try fixture.storeArtifactBytes(storeURL)
                let pointerBytes = try Data(contentsOf: fixture.bootstrap.activePointerURL)
                let markerBytes = try? Data(contentsOf: markerURL)
                let sealBytes = try Data(contentsOf: fixture.bootstrap.sealURL(active.generationID))

                #expect(throws: V6StoreGenerationMigrationError.sourceSchemaUnsupported) {
                    try V6StoreGenerationMigrationCoordinator(
                        bootstrap: fixture.bootstrap
                    ).prepareActiveGeneration(active, at: fixture.now.addingTimeInterval(1))
                }

                #expect(try fixture.storeArtifactBytes(storeURL) == beforeArtifacts)
                #expect(try Data(contentsOf: fixture.bootstrap.activePointerURL) == pointerBytes)
                #expect((try? Data(contentsOf: markerURL)) == markerBytes)
                #expect(try Data(contentsOf: fixture.bootstrap.sealURL(active.generationID)) == sealBytes)
            }
        }
    }

    @Test("Forged V6 marker on an actual V5 store never reaches the V6 fast path")
    func forgedV6MarkerOnV5FailsClosed() throws {
        for hasLegacySeal in [false, true] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let source = try fixture.bootstrapV5()
            _ = try fixture.seedReadyV5(at: source)
            if hasLegacySeal { try fixture.writeLegacyV5Seal(for: source) }
            try fixture.bootstrap.writeSchemaVersion(.v6, for: source)
            let storeURL = try fixture.bootstrap.storeURL(source)
            let storeBytes = try fixture.storeArtifactBytes(storeURL)
            let pointerBytes = try Data(contentsOf: fixture.bootstrap.activePointerURL)
            let markerBytes = try Data(contentsOf: fixture.bootstrap.schemaMarkerURL(source))
            let sealBytes = try? Data(contentsOf: fixture.bootstrap.sealURL(source.generationID))

            #expect(throws: V6StoreGenerationMigrationError.sourceSchemaUnsupported) {
                try V6StoreGenerationMigrationCoordinator(
                    bootstrap: fixture.bootstrap
                ).prepareActiveGeneration(source, at: fixture.now.addingTimeInterval(1))
            }
            #expect(try fixture.storeArtifactBytes(storeURL) == storeBytes)
            #expect(try Data(contentsOf: fixture.bootstrap.activePointerURL) == pointerBytes)
            #expect(try Data(contentsOf: fixture.bootstrap.schemaMarkerURL(source)) == markerBytes)
            #expect((try? Data(contentsOf: fixture.bootstrap.sealURL(source.generationID))) == sealBytes)
        }
    }

    @Test("Committed V5 restore journal settles only when bound to its seal")
    func committedV5RestoreJournalSealBinding() throws {
        for sealMatches in [true, false] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let source = try fixture.bootstrapV5()
            let installed = try fixture.installCommittedV5Restore(
                previous: source,
                sealMatches: sealMatches
            )

            if sealMatches {
                let outcome = try fixture.bootstrap.bootstrap(
                    at: fixture.now.addingTimeInterval(1)
                )
                guard case .active(
                    let active,
                    notice: .some(.succeeded(let summary))
                ) = outcome else {
                    Issue.record("Expected sealed V5 restore completion notice")
                    continue
                }
                #expect(active == installed.candidate)
                #expect(summary.integrityLevel == .warning)
                #expect(summary.previousGenerationRetained)
                #expect(!FileManager.default.fileExists(
                    atPath: fixture.bootstrap.pendingJournalURL.path
                ))
                #expect(try fixture.bootstrap.schemaVersion(installed.candidate) == .v5)
                let migrated = try V6StoreGenerationMigrationCoordinator(
                    bootstrap: fixture.bootstrap
                ).prepareActiveGeneration(active, at: fixture.now.addingTimeInterval(2))
                #expect(migrated.didMigrate)
                #expect(migrated.activeGeneration.generationID != active.generationID)
            } else {
                #expect(throws: OperationalRecoveryError.bootstrapRecoveryRequired) {
                    try fixture.bootstrap.bootstrap(at: fixture.now.addingTimeInterval(1))
                }
                #expect(try fixture.bootstrap.readPointer().activeGeneration
                    == installed.candidate)
                #expect(FileManager.default.fileExists(
                    atPath: fixture.bootstrap.pendingJournalURL.path
                ))
                #expect(FileManager.default.fileExists(
                    atPath: try fixture.bootstrap.storeURL(installed.candidate).path
                ))
            }
        }
    }

    @Test("Markerless legacy V5 restore crash states fail closed before any V6 store open")
    func markerlessV5PendingRestoreFailsClosed() throws {
        for state in [
            PendingRestoreState.readyForActivation,
            .candidatePrepared,
            .pointerCommitted,
        ] {
            for forgedV6Marker in [false, true] {
                let fixture = try Fixture()
                defer { fixture.remove() }
                let previous = try fixture.bootstrapV5()
                let candidate = try fixture.installPendingMarkerlessV5Restore(
                    previous: previous,
                    state: state
                )
                if forgedV6Marker {
                    try fixture.bootstrap.writeSchemaVersion(.v6, for: candidate)
                }
                let previousURL = try fixture.bootstrap.storeURL(previous)
                let candidateURL = try fixture.bootstrap.storeURL(candidate)
                let previousBytes = try fixture.storeArtifactBytes(previousURL)
                let candidateBytes = try fixture.storeArtifactBytes(candidateURL)
                let pointerBytes = try Data(contentsOf: fixture.bootstrap.activePointerURL)
                let journalBytes = try Data(contentsOf: fixture.bootstrap.pendingJournalURL)
                let markerBytes = try? Data(contentsOf: fixture.bootstrap.schemaMarkerURL(candidate))
                let sealBytes = try Data(contentsOf: fixture.bootstrap.sealURL(candidate.generationID))

                let outcome = try fixture.bootstrap.bootstrap(at: fixture.now.addingTimeInterval(1))
                guard case .recoveryRequired = outcome else {
                    Issue.record("V5 pending restore must require legacy-aware recovery")
                    continue
                }
                #expect(try fixture.storeArtifactBytes(previousURL) == previousBytes)
                #expect(try fixture.storeArtifactBytes(candidateURL) == candidateBytes)
                #expect(try Data(contentsOf: fixture.bootstrap.activePointerURL) == pointerBytes)
                #expect(try Data(contentsOf: fixture.bootstrap.pendingJournalURL) == journalBytes)
                #expect((try? Data(contentsOf: fixture.bootstrap.schemaMarkerURL(candidate))) == markerBytes)
                #expect(try Data(contentsOf: fixture.bootstrap.sealURL(candidate.generationID)) == sealBytes)
            }
        }
    }

    @Test("Committed V6 restore with a missing marker fails closed without relabeling")
    func committedV6RestoreMarkerMismatchFailsClosed() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let previous = try fixture.bootstrapV5()
        let candidate = try fixture.installCommittedV6Restore(previous: previous)
        let storeURL = try fixture.bootstrap.storeURL(candidate)
        let storeBytes = try fixture.storeArtifactBytes(storeURL)
        let pointerBytes = try Data(contentsOf: fixture.bootstrap.activePointerURL)
        let journalBytes = try Data(contentsOf: fixture.bootstrap.pendingJournalURL)
        try FileManager.default.removeItem(at: fixture.bootstrap.schemaMarkerURL(candidate))

        let outcome = try fixture.bootstrap.bootstrap(at: fixture.now.addingTimeInterval(1))
        guard case .recoveryRequired = outcome else {
            Issue.record("Marker/seal schema mismatch must fail closed")
            return
        }
        #expect(try fixture.storeArtifactBytes(storeURL) == storeBytes)
        #expect(try Data(contentsOf: fixture.bootstrap.activePointerURL) == pointerBytes)
        #expect(try Data(contentsOf: fixture.bootstrap.pendingJournalURL) == journalBytes)
        #expect(try fixture.bootstrap.schemaVersion(candidate) == nil)
        #expect(try fixture.bootstrap.readSeal(candidate.generationID).schemaVersion == .v6)
    }

    @Test("Corrupt primary pointer never rolls a mutated V6 store back to retained V5")
    func corruptPrimaryPointerFailsClosed() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = try fixture.bootstrapV5()
        let ids = try fixture.seedReadyV5(at: source)
        // The mutated store is the current V11 generation the chain ends in.
        let migrated = try V11StoreGenerationMigrationCoordinator(
            bootstrap: fixture.bootstrap
        ).prepareActiveGeneration(source, at: fixture.now)
        let activeStore = try fixture.openCurrent(migrated.activeGeneration)
        let item = try #require(try activeStore.mainContext.fetch(
            FetchDescriptor<WorkItem>()
        ).first { $0.id == ids.stepID })
        _ = try await PlanningPersistenceOwner(modelContainer: activeStore).updateWorkItem(
            id: item.id,
            expectedUpdatedAt: item.updatedAt,
            values: WorkItemWriteValues(
                title: "포인터 손상 뒤에도 보존",
                notes: item.notes,
                status: item.status,
                estimatedMinutes: item.estimatedMinutes,
                isCritical: item.isCritical,
                deadline: item.deadline,
                placement: .project(projectID: ids.projectID)
            ),
            at: fixture.now.addingTimeInterval(120)
        )
        let activeURL = try fixture.bootstrap.storeURL(migrated.activeGeneration)
        let activeBytes = try fixture.storeArtifactBytes(activeURL)
        let backupBytes = try Data(contentsOf: fixture.bootstrap.activePointerBackupURL)
        try Data("corrupt-primary".utf8).write(
            to: fixture.bootstrap.activePointerURL,
            options: .atomic
        )
        let corruptPointerBytes = try Data(contentsOf: fixture.bootstrap.activePointerURL)

        guard case .recoveryRequired = try fixture.bootstrap.bootstrap(at: fixture.now) else {
            Issue.record("Corrupt primary pointer must require controlled recovery")
            return
        }
        #expect(try Data(contentsOf: fixture.bootstrap.activePointerURL) == corruptPointerBytes)
        #expect(try Data(contentsOf: fixture.bootstrap.activePointerBackupURL) == backupBytes)
        #expect(try fixture.storeArtifactBytes(activeURL) == activeBytes)
        #expect(FileManager.default.fileExists(
            atPath: fixture.bootstrap.generationDirectory(source.generationID).path
        ))
    }
}

@MainActor
private final class Fixture {
    struct IDs {
        let activeAreaID: UUID
        let archivedAreaID: UUID
        let categoryID: UUID
        let projectID: UUID
        let archivedProjectID: UUID
        let stepID: UUID
        let unknownEffortStepID: UUID
        let archivedProjectStepID: UUID
        let routineID: UUID
        let projectBlockID: UUID
        let routineBlockID: UUID
        let externalBlockID: UUID
        let projectWorkBlockID: UUID
        let routineOccurrenceID: UUID
        let externalEventLinkID: UUID
        let executionRecordID: UUID
        let executionSessionID: UUID
        let intentID: UUID
        let trustEventID: UUID
        let recurringPatternID: UUID
        let trustPayload: Data

        var areaIDs: Set<UUID> { [activeAreaID, archivedAreaID] }
        var projectIDs: Set<UUID> { [projectID, archivedProjectID] }
        var stepIDs: Set<UUID> {
            [stepID, unknownEffortStepID, archivedProjectStepID]
        }
        var blockIDs: Set<UUID> {
            [projectBlockID, routineBlockID, externalBlockID]
        }
    }

    let root: URL
    let bootstrap: StoreGenerationBootstrap
    let now = Date(timeIntervalSince1970: 1_788_000_000)

    init(
        afterPointerCommit: (@Sendable (StoreGenerationDescriptor) throws -> Void)? = nil
    ) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("marune-workitem-v6-\(UUID().uuidString)", isDirectory: true)
        bootstrap = StoreGenerationBootstrap(
            maruneRoot: root,
            afterPointerCommit: afterPointerCommit
        )
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    func bootstrapV5() throws -> StoreGenerationDescriptor {
        guard case .active(let descriptor, _) = try bootstrap.bootstrap(at: now) else {
            throw V6StoreGenerationMigrationError.sourceGenerationUnavailable
        }
        _ = try openV5(descriptor)
        try bootstrap.writeSchemaVersion(.v5, for: descriptor)
        return descriptor
    }

    func seedReadyV5(at descriptor: StoreGenerationDescriptor) throws -> IDs {
        let container = try openV5(descriptor)
        let context = container.mainContext
        let activeArea = MaruneSchemaV5.LifeArea(
            id: uuid(101),
            name: "학업",
            sortOrder: 1,
            symbolName: "book",
            createdAt: now
        )
        let archivedArea = MaruneSchemaV5.LifeArea(
            id: uuid(102),
            name: "완료한 영역",
            sortOrder: 2,
            createdAt: now,
            archivedAt: now.addingTimeInterval(-10)
        )
        let category = MaruneSchemaV5.ActivityCategory(
            id: uuid(103),
            name: "집중",
            sortOrder: 2,
            lifeArea: activeArea,
            createdAt: now
        )
        let project = MaruneSchemaV5.Project(
            id: uuid(104),
            title: "졸업",
            notes: "대표 프로젝트",
            outcome: "졸업",
            completionCriteria: "발표 완료",
            deadline: now.addingTimeInterval(86_400),
            status: .active,
            paceState: .frontline,
            sortOrder: 4,
            lifeArea: activeArea,
            createdAt: now
        )
        let archivedProject = MaruneSchemaV5.Project(
            id: uuid(105),
            title: "지난 목표",
            status: .completed,
            paceState: .maintenance,
            sortOrder: 5,
            lifeArea: archivedArea,
            createdAt: now,
            archivedAt: now.addingTimeInterval(-5)
        )
        let step = MaruneSchemaV5.ProjectStep(
            id: uuid(106),
            title: "발표",
            status: .completed,
            estimatedMinutes: 75,
            isCritical: true,
            sortOrder: 3,
            completedAt: now.addingTimeInterval(-60),
            project: project,
            createdAt: now
        )
        let unknownEffortStep = MaruneSchemaV5.ProjectStep(
            id: uuid(107),
            title: "시간 미정 단계",
            estimatedMinutes: 0,
            sortOrder: 4,
            project: project,
            createdAt: now
        )
        let archivedProjectStep = MaruneSchemaV5.ProjectStep(
            id: uuid(108),
            title: "지난 단계",
            status: .completed,
            estimatedMinutes: 30,
            sortOrder: 1,
            completedAt: now.addingTimeInterval(-120),
            project: archivedProject,
            createdAt: now
        )
        let routine = MaruneSchemaV5.Routine(
            id: uuid(109),
            title: "독서",
            paceState: .maintenance,
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 2,
            sortOrder: 6,
            lifeArea: activeArea,
            activityCategory: category,
            createdAt: now
        )
        let projectBlock = MaruneSchemaV5.ScheduledBlock(
            id: uuid(110),
            title: "발표 블록",
            kind: .projectStepWork,
            planState: .planned,
            constraint: .hard,
            approvalSource: .planningProposal,
            plannedStart: now,
            plannedEnd: now.addingTimeInterval(4_500),
            estimatedMinutes: 75,
            lifeArea: activeArea,
            activityCategory: category,
            createdAt: now
        )
        let routineBlock = MaruneSchemaV5.ScheduledBlock(
            id: uuid(111),
            title: "독서 블록",
            kind: .routineOccurrence,
            planState: .planned,
            constraint: .flexible,
            plannedStart: now.addingTimeInterval(7_200),
            plannedEnd: now.addingTimeInterval(9_000),
            estimatedMinutes: 30,
            lifeArea: activeArea,
            activityCategory: category,
            createdAt: now
        )
        let externalBlock = MaruneSchemaV5.ScheduledBlock(
            id: uuid(112),
            title: "외부 일정",
            kind: .appleFixed,
            planState: .planned,
            constraint: .hard,
            plannedStart: now.addingTimeInterval(10_800),
            plannedEnd: now.addingTimeInterval(12_600),
            createdAt: now
        )
        let projectDetail = MaruneSchemaV5.ProjectWorkBlock(
            id: uuid(113),
            projectIDSnapshot: project.id,
            projectStepIDSnapshot: step.id,
            projectTitleSnapshot: project.title,
            stepTitleSnapshot: step.title,
            estimatedMinutesSnapshot: 75,
            projectStep: step,
            scheduledBlock: projectBlock,
            createdAt: now
        )
        let occurrence = MaruneSchemaV5.RoutineOccurrence(
            id: uuid(114),
            routineIDSnapshot: routine.id,
            titleSnapshot: routine.title,
            durationVariant: .normal,
            plannedMinutesSnapshot: 30,
            generationKey: "migration-fixture",
            routine: routine,
            scheduledBlock: routineBlock,
            createdAt: now
        )
        let externalLink = MaruneSchemaV5.ExternalEventLink(
            id: uuid(115),
            provider: .appleCalendar,
            externalIdentifier: "synthetic-v5-event",
            acceptedContentHash: "content-hash",
            sourceFingerprint: "source-hash",
            calendarFingerprint: "calendar-hash",
            scheduledBlock: externalBlock,
            createdAt: now
        )
        let execution = MaruneSchemaV5.ExecutionRecord(
            id: uuid(116),
            executionState: .completed,
            source: .manualDuration,
            scheduledBlockIDSnapshot: projectBlock.id,
            actualStart: now,
            actualEnd: now.addingTimeInterval(4_200),
            actualDurationSeconds: 4_200,
            titleSnapshot: step.title,
            originKind: .projectStepWork,
            projectStepIDSnapshot: step.id,
            lifeAreaIDSnapshot: activeArea.id,
            categoryIDSnapshot: category.id,
            finalizedAt: now.addingTimeInterval(4_200),
            scheduledBlock: projectBlock,
            createdAt: now
        )
        let session = MaruneSchemaV5.ExecutionSession(
            id: uuid(117),
            startedAt: now,
            endedAt: now.addingTimeInterval(4_200),
            durationSeconds: 4_200,
            source: .manualDuration,
            record: execution,
            createdAt: now
        )
        let intent = MaruneSchemaV5.ConfirmedPlanningIntent(
            id: uuid(118),
            sourceKindRaw: ConfirmedPlanningIntentSourceKind.projectStep.rawValue,
            sourceStableID: step.id,
            scopeRaw: ConfirmedPlanningIntentScopeKind.persistent.rawValue,
            strengthRaw: "intended",
            roleRaw: "focus",
            targetModeRaw: ConfirmedPlanningIntentTargetMode.none.rawValue,
            targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue,
            confirmationOriginRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue,
            confirmedAt: now,
            createdAt: now
        )
        let encodedTrust = try PlanningTrustCodec.encode(.intentBatch(
            PlanningTrustIntentBatchPayload(
                originRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue,
                batchFingerprint: "synthetic-migration-fixture",
                mutations: []
            )
        ))
        let trustPayload = encodedTrust.data
        let trust = MaruneSchemaV5.PlanningTrustEvent(
            id: uuid(119),
            ledgerEpochID: uuid(199),
            localOrdinal: 1,
            eventKindRaw: PlanningTrustEventKind.confirmedIntentBatchApplied.rawValue,
            consentBoundaryRaw: PlanningTrustConsentBoundary.intentConfirmation.rawValue,
            occurredAt: now,
            revisionScopeVersion: nil,
            revisionScopeData: nil,
            beforePlanningRevision: "before",
            afterPlanningRevision: "after",
            correlationKindRaw: PlanningTrustCorrelationKind.intentBatch.rawValue,
            correlationIDRaw: intent.id.uuidString,
            payloadVersion: encodedTrust.version,
            payloadData: trustPayload,
            payloadFingerprint: encodedTrust.fingerprint,
            createdAt: now
        )
        let recurring = MaruneSchemaV5.RecurringTimePattern(
            try RecurringTimePatternValue(
                id: uuid(120),
                label: "통학",
                kind: .fixedCommitment,
                weekdays: try RecurringWeekdaySet(bitmask: 0b0010100),
                timeShape: .fixed(startMinute: 9 * 60, durationMinutes: 120),
                treatment: .unavailable,
                travelBeforeMinutes: 15,
                travelAfterMinutes: 20,
                origin: .manual,
                createdAt: now,
                updatedAt: now
            )
        )
        context.insert(activeArea)
        context.insert(archivedArea)
        context.insert(category)
        context.insert(project)
        context.insert(archivedProject)
        context.insert(step)
        context.insert(unknownEffortStep)
        context.insert(archivedProjectStep)
        context.insert(routine)
        context.insert(projectBlock)
        context.insert(routineBlock)
        context.insert(externalBlock)
        context.insert(projectDetail)
        context.insert(occurrence)
        context.insert(externalLink)
        context.insert(execution)
        context.insert(session)
        context.insert(intent)
        context.insert(trust)
        context.insert(recurring)
        try context.save()
        return IDs(
            activeAreaID: activeArea.id,
            archivedAreaID: archivedArea.id,
            categoryID: category.id,
            projectID: project.id,
            archivedProjectID: archivedProject.id,
            stepID: step.id,
            unknownEffortStepID: unknownEffortStep.id,
            archivedProjectStepID: archivedProjectStep.id,
            routineID: routine.id,
            projectBlockID: projectBlock.id,
            routineBlockID: routineBlock.id,
            externalBlockID: externalBlock.id,
            projectWorkBlockID: projectDetail.id,
            routineOccurrenceID: occurrence.id,
            externalEventLinkID: externalLink.id,
            executionRecordID: execution.id,
            executionSessionID: session.id,
            intentID: intent.id,
            trustEventID: trust.id,
            recurringPatternID: recurring.id,
            trustPayload: trustPayload
        )
    }

    func seedUnreadyV5(at descriptor: StoreGenerationDescriptor) throws -> IDs {
        let container = try openV5(descriptor)
        let context = container.mainContext
        let project = MaruneSchemaV5.Project(title: "미해결", createdAt: now)
        let step = MaruneSchemaV5.ProjectStep(
            title: "보존할 단계",
            estimatedMinutes: 45,
            project: project,
            createdAt: now
        )
        let routine = MaruneSchemaV5.Routine(
            title: "미해결 루틴",
            normalMinutes: nil,
            reducedMinutes: nil,
            minimumMinutes: nil,
            targetOccurrencesPerWeek: 1,
            createdAt: now
        )
        context.insert(project)
        context.insert(step)
        context.insert(routine)
        try context.save()
        return IDs(
            activeAreaID: uuid(201),
            archivedAreaID: uuid(202),
            categoryID: uuid(203),
            projectID: project.id,
            archivedProjectID: uuid(205),
            stepID: step.id,
            unknownEffortStepID: uuid(207),
            archivedProjectStepID: uuid(208),
            routineID: routine.id,
            projectBlockID: uuid(210),
            routineBlockID: uuid(211),
            externalBlockID: uuid(212),
            projectWorkBlockID: uuid(213),
            routineOccurrenceID: uuid(214),
            externalEventLinkID: uuid(215),
            executionRecordID: uuid(216),
            executionSessionID: uuid(217),
            intentID: uuid(218),
            trustEventID: uuid(219),
            recurringPatternID: uuid(220),
            trustPayload: Data()
        )
    }

    func seedArchivedUnreadyV5(
        at descriptor: StoreGenerationDescriptor
    ) throws {
        let container = try openV5(descriptor)
        let context = container.mainContext
        context.insert(MaruneSchemaV5.Project(
            title: "보관된 미해결 프로젝트",
            archivedAt: now
        ))
        context.insert(MaruneSchemaV5.Routine(
            title: "보관된 미해결 루틴",
            normalMinutes: nil,
            reducedMinutes: nil,
            minimumMinutes: nil,
            targetOccurrencesPerWeek: 1,
            archivedAt: now
        ))
        try context.save()
    }

    func seedScaleReadyV5(
        at descriptor: StoreGenerationDescriptor,
        count: Int
    ) throws -> Set<UUID> {
        let container = try openV5(descriptor)
        let context = container.mainContext
        let area = MaruneSchemaV5.LifeArea(
            id: uuid(300),
            name: "대규모 이관",
            createdAt: now
        )
        let project = MaruneSchemaV5.Project(
            id: uuid(301),
            title: "대규모 프로젝트",
            status: .active,
            lifeArea: area,
            createdAt: now
        )
        context.insert(area)
        context.insert(project)
        var ids: Set<UUID> = []
        for index in 0..<count {
            let id = UUID(uuidString: String(
                format: "10000000-0000-0000-0000-%012d",
                index
            ))!
            ids.insert(id)
            context.insert(MaruneSchemaV5.ProjectStep(
                id: id,
                title: "단계 \(index)",
                estimatedMinutes: index.isMultiple(of: 7) ? 0 : 30 + index % 90,
                sortOrder: index,
                project: project,
                createdAt: now
            ))
        }
        try context.save()
        return ids
    }

    private func uuid(_ suffix: Int) -> UUID {
        UUID(uuidString: String(
            format: "00000000-0000-0000-0000-%012d",
            suffix
        ))!
    }

    func openV5(_ descriptor: StoreGenerationDescriptor) throws -> ModelContainer {
        let schema = Schema(versionedSchema: MaruneSchemaV5.self)
        let configuration = ModelConfiguration(
            "MaruneV5Fixture",
            schema: schema,
            url: try bootstrap.storeURL(descriptor),
            allowsSave: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(
            for: schema,
            migrationPlan: MaruneMigrationPlan.self,
            configurations: [configuration]
        )
    }

    func openCurrent(_ descriptor: StoreGenerationDescriptor) throws -> ModelContainer {
        let schema = Schema(versionedSchema: MaruneSchemaV11.self)
        let configuration = ModelConfiguration(
            "MaruneV11Fixture",
            schema: schema,
            url: try bootstrap.storeURL(descriptor),
            allowsSave: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// A generation other than `excluding` whose schema marker is `schema`.
    func retainedGeneration(
        schema: StoreGenerationSchemaVersion,
        excluding: [StoreGenerationDescriptor]
    ) throws -> StoreGenerationDescriptor? {
        let excluded = Set(excluding.map(\.generationID))
        let directories = try FileManager.default.contentsOfDirectory(
            at: bootstrap.generationsRoot,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        for directory in directories {
            guard let id = UUID(uuidString: directory.lastPathComponent),
                  !excluded.contains(id) else { continue }
            let descriptor = StoreGenerationDescriptor(
                version: StoreGenerationDescriptor.version,
                generationID: id,
                locationKind: .managedGeneration,
                relativeStorePath: "generations/\(id.uuidString.lowercased())/Marune.store",
                createdAt: MaruneBackupCodec.exactDate(now),
                origin: .schemaMigration
            )
            if try bootstrap.schemaVersion(descriptor) == schema { return descriptor }
        }
        return nil
    }

    func openV6(_ descriptor: StoreGenerationDescriptor) throws -> ModelContainer {
        let schema = Schema(versionedSchema: MaruneSchemaV6.self)
        let configuration = ModelConfiguration(
            "MaruneV6Fixture",
            schema: schema,
            url: try bootstrap.storeURL(descriptor),
            allowsSave: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    func storeArtifactBytes(_ storeURL: URL) throws -> [String: Data] {
        try ["", "-wal", "-shm"].reduce(into: [:]) { result, suffix in
            let url = URL(fileURLWithPath: storeURL.path + suffix)
            if FileManager.default.fileExists(atPath: url.path) {
                result[suffix] = try Data(contentsOf: url)
            }
        }
    }

    func writeLegacyV5Seal(
        for descriptor: StoreGenerationDescriptor
    ) throws {
        _ = try bootstrap.writeSeal(StoreGenerationSeal(
            version: StoreGenerationSeal.version,
            generationID: descriptor.generationID,
            origin: descriptor.origin,
            createdAt: descriptor.createdAt,
            backupID: UUID(),
            backupPackageRootDigest: "legacy-v5-package",
            importedBaseContentDigest: "legacy-v5-content",
            importedPlanningSemanticDigest: "legacy-v5-planning",
            importedTrustLedgerDigest: "legacy-v5-trust",
            modelCounts: [],
            schemaVersion: nil,
            sealFingerprint: ""
        ))
    }

    func installCommittedV5Restore(
        previous: StoreGenerationDescriptor,
        sealMatches: Bool
    ) throws -> (candidate: StoreGenerationDescriptor, seal: StoreGenerationSeal) {
        let candidateID = UUID()
        let candidate = StoreGenerationDescriptor(
            version: StoreGenerationDescriptor.version,
            generationID: candidateID,
            locationKind: .managedGeneration,
            relativeStorePath: "generations/\(candidateID.uuidString.lowercased())/Marune.store",
            createdAt: MaruneBackupCodec.exactDate(now),
            origin: .restoredBackup
        )
        let candidateDirectory = bootstrap.generationDirectory(candidateID)
        try FileManager.default.createDirectory(
            at: candidateDirectory,
            withIntermediateDirectories: true
        )
        _ = try openV5(candidate)
        let backupID = UUID()
        let packageDigest = "synthetic-v5-package"
        let seal = try bootstrap.writeSeal(StoreGenerationSeal(
            version: StoreGenerationSeal.version,
            generationID: candidateID,
            origin: .restoredBackup,
            createdAt: MaruneBackupCodec.exactDate(now),
            backupID: backupID,
            backupPackageRootDigest: packageDigest,
            importedBaseContentDigest: "v5-content-deferred",
            importedPlanningSemanticDigest: "v5-planning-deferred",
            importedTrustLedgerDigest: "v5-trust-deferred",
            modelCounts: [],
            schemaVersion: nil,
            sealFingerprint: ""
        ))
        try bootstrap.writePointer(candidate)
        try bootstrap.writeJournal(PendingRestoreJournal(
            version: PendingRestoreJournal.version,
            operationID: UUID(),
            previousGeneration: previous,
            previousPointerFingerprint: try bootstrap.pointerFingerprint(previous),
            candidateGeneration: candidate,
            candidateSealFingerprint: sealMatches ? seal.sealFingerprint : "mismatched-seal",
            backupID: backupID,
            backupCreatedAt: MaruneBackupCodec.exactDate(now),
            restoreCandidateFingerprint: "synthetic-v5-candidate",
            backupPackageRootDigest: packageDigest,
            approvedCurrentOperationalRealityDigest: "previous-reality",
            preservationArtifact: RestorePreservationArtifact(
                backupID: UUID(),
                relativePackagePath: "checkpoints/synthetic.marune-backup",
                packageRootDigest: "preservation"
            ),
            state: .activationCommitted,
            approvedAt: MaruneBackupCodec.exactDate(now),
            candidatePreparedDigest: "prepared-v5-candidate",
            restoreEventFingerprint: "restore-event",
            journalFingerprint: ""
        ))
        return (candidate, seal)
    }

    func installPendingMarkerlessV5Restore(
        previous: StoreGenerationDescriptor,
        state: PendingRestoreState
    ) throws -> StoreGenerationDescriptor {
        let candidateID = UUID()
        let candidate = StoreGenerationDescriptor(
            version: StoreGenerationDescriptor.version,
            generationID: candidateID,
            locationKind: .managedGeneration,
            relativeStorePath: "generations/\(candidateID.uuidString.lowercased())/Marune.store",
            createdAt: MaruneBackupCodec.exactDate(now),
            origin: .restoredBackup
        )
        try FileManager.default.createDirectory(
            at: bootstrap.generationDirectory(candidateID),
            withIntermediateDirectories: true
        )
        _ = try openV5(candidate)
        let backupID = UUID()
        let packageDigest = "legacy-v5-package"
        let seal = try bootstrap.writeSeal(StoreGenerationSeal(
            version: StoreGenerationSeal.version,
            generationID: candidateID,
            origin: .restoredBackup,
            createdAt: MaruneBackupCodec.exactDate(now),
            backupID: backupID,
            backupPackageRootDigest: packageDigest,
            importedBaseContentDigest: "legacy-v5-content",
            importedPlanningSemanticDigest: "legacy-v5-planning",
            importedTrustLedgerDigest: "legacy-v5-trust",
            modelCounts: [],
            schemaVersion: nil,
            sealFingerprint: ""
        ))
        let pointerTarget = state == .pointerCommitted ? candidate : previous
        try bootstrap.writePointer(pointerTarget)
        try bootstrap.writeJournal(PendingRestoreJournal(
            version: PendingRestoreJournal.version,
            operationID: UUID(),
            previousGeneration: previous,
            previousPointerFingerprint: try bootstrap.pointerFingerprint(previous),
            candidateGeneration: candidate,
            candidateSealFingerprint: seal.sealFingerprint,
            backupID: backupID,
            backupCreatedAt: MaruneBackupCodec.exactDate(now),
            restoreCandidateFingerprint: "legacy-v5-candidate",
            backupPackageRootDigest: packageDigest,
            approvedCurrentOperationalRealityDigest: "legacy-v5-previous",
            preservationArtifact: RestorePreservationArtifact(
                backupID: UUID(),
                relativePackagePath: "checkpoints/legacy-v5.marune-backup",
                packageRootDigest: "legacy-preservation"
            ),
            state: state,
            approvedAt: MaruneBackupCodec.exactDate(now),
            candidatePreparedDigest: state == .readyForActivation ? nil : "legacy-v5-prepared",
            restoreEventFingerprint: state == .readyForActivation ? nil : "legacy-v5-event",
            journalFingerprint: ""
        ))
        return candidate
    }

    func installCommittedV6Restore(
        previous: StoreGenerationDescriptor
    ) throws -> StoreGenerationDescriptor {
        let candidateID = UUID()
        let candidate = StoreGenerationDescriptor(
            version: StoreGenerationDescriptor.version,
            generationID: candidateID,
            locationKind: .managedGeneration,
            relativeStorePath: "generations/\(candidateID.uuidString.lowercased())/Marune.store",
            createdAt: MaruneBackupCodec.exactDate(now),
            origin: .restoredBackup
        )
        try FileManager.default.createDirectory(
            at: bootstrap.generationDirectory(candidateID),
            withIntermediateDirectories: true
        )
        _ = try openV6(candidate)
        try bootstrap.writeSchemaVersion(.v6, for: candidate)
        let backupID = UUID()
        let packageDigest = "v6-package"
        let seal = try bootstrap.writeSeal(StoreGenerationSeal(
            version: StoreGenerationSeal.version,
            generationID: candidateID,
            origin: .restoredBackup,
            createdAt: MaruneBackupCodec.exactDate(now),
            backupID: backupID,
            backupPackageRootDigest: packageDigest,
            importedBaseContentDigest: "v6-content",
            importedPlanningSemanticDigest: "v6-planning",
            importedTrustLedgerDigest: "v6-trust",
            modelCounts: [],
            schemaVersion: .v6,
            sealFingerprint: ""
        ))
        try bootstrap.writePointer(candidate)
        try bootstrap.writeJournal(PendingRestoreJournal(
            version: PendingRestoreJournal.version,
            operationID: UUID(),
            previousGeneration: previous,
            previousPointerFingerprint: try bootstrap.pointerFingerprint(previous),
            candidateGeneration: candidate,
            candidateSealFingerprint: seal.sealFingerprint,
            backupID: backupID,
            backupCreatedAt: MaruneBackupCodec.exactDate(now),
            restoreCandidateFingerprint: "v6-candidate",
            backupPackageRootDigest: packageDigest,
            approvedCurrentOperationalRealityDigest: "v5-previous",
            preservationArtifact: RestorePreservationArtifact(
                backupID: UUID(),
                relativePackagePath: "checkpoints/v6.marune-backup",
                packageRootDigest: "v6-preservation"
            ),
            state: .activationCommitted,
            approvedAt: MaruneBackupCodec.exactDate(now),
            candidatePreparedDigest: "v6-prepared",
            restoreEventFingerprint: "v6-event",
            journalFingerprint: ""
        ))
        return candidate
    }
}

private struct InjectedPointerCommitFailure: Error {}
