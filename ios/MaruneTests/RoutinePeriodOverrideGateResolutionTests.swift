import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Routine period override resolution")
struct RoutinePeriodOverrideGateResolutionTests {
    private let routineID = Phase6BTestSupport.routineID

    @Test("Absent Intent keeps the Routine fallback quantity and direction")
    func absentIntentUsesFallback() throws {
        let value = try routine(from: Phase6BTestSupport.snapshot(intents: []))

        #expect(value.policy.strength == .intended)
        #expect(value.policy.role == .maintain)
        #expect(value.policy.allocationTarget.minimum == nil)
        #expect(value.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(3)
        ))
    }

    @Test("Bounded quantity overlays the explicit persistent Routine direction")
    func boundedQuantityPreservesPersistentDirection() throws {
        let source = CommitmentSource.routine(routineID: routineID)
        let persistent = try Phase6BTestSupport.intent(
            source: source,
            strength: .optional,
            role: .focus,
            target: .desired(try .occurrences(5))
        )
        let bounded = try Phase6BTestSupport.intent(
            source: source,
            strength: .intended,
            role: .unspecified,
            target: .desired(.occurrences(.zero)),
            provenance: .horizonOverride,
            scope: .horizonOverride(Phase6BTestSupport.horizon)
        )

        let value = try routine(from: Phase6BTestSupport.snapshot(
            source: sourceWithRoutine(duration: 45),
            intents: [persistent, bounded]
        ))

        #expect(value.policy.strength == .optional)
        #expect(value.policy.role == .focus)
        #expect(value.policy.horizon == .weekly)
        #expect(value.policy.allocationTarget.minimum == nil)
        #expect(value.policy.allocationTarget.desired == .occurrences(.zero))
        #expect(value.intentSource == .horizonOverride)
        #expect(value.coverage.desiredDeficit == .occurrences(.zero))
    }

    @Test("Bounded zero resolves through Routine fallback when duration is unknown")
    func zeroWithUnknownDurationUsesFallbackDirection() throws {
        let source = CommitmentSource.routine(routineID: routineID)
        let bounded = try Phase6BTestSupport.intent(
            source: source,
            role: .unspecified,
            target: .desired(.occurrences(.zero)),
            provenance: .horizonOverride,
            scope: .horizonOverride(Phase6BTestSupport.horizon)
        )

        let value = try routine(from: Phase6BTestSupport.snapshot(
            source: sourceWithRoutine(duration: nil),
            intents: [bounded]
        ))

        #expect(value.policy.role == .maintain)
        #expect(value.policy.allocationTarget.desired == .occurrences(.zero))
        #expect(value.coverage.desiredDeficit == .occurrences(.zero))
    }

    /// Until step 1 the Area's direction was the routine's here (2026-08-29). A routine's own pace
    /// is its direction now (call 4), and a 최소 of 0 is none.
    @Test("An Area direction gives a Routine no direction, and its bounded count still plans")
    func areaDirectionSuppliesDirection() throws {
        let areaID = UUID(uuidString: "00000000-0000-0000-0000-00000000b101")!
        let source = CommitmentSource.routine(routineID: routineID)
        let area = try ConfirmedCommitmentIntent(
            commitmentSource: .lifeArea(lifeAreaID: areaID),
            policy: CommitmentPolicy(
                strength: .optional,
                role: .maintain,
                horizon: .weekly,
                allocationTarget: .none
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        )
        let bounded = try Phase6BTestSupport.intent(
            source: source,
            role: .unspecified,
            target: .band(try AllocationTargetBand(
                minimum: .occurrences(.zero),
                desired: .occurrences(try PlanningOccurrenceCount(2))
            )),
            provenance: .horizonOverride,
            scope: .horizonOverride(Phase6BTestSupport.horizon)
        )
        var routine = Phase6BTestSupport.routine()
        routine = PlanningSnapshotRoutine(
            id: routine.id,
            pace: routine.pace,
            normalMinutes: routine.normalMinutes,
            reducedMinutes: routine.reducedMinutes,
            minimumMinutes: routine.minimumMinutes,
            targetOccurrencesPerWeek: routine.targetOccurrencesPerWeek,
            sortOrder: routine.sortOrder,
            lifeAreaID: areaID,
            activityCategoryID: routine.activityCategoryID,
            createdAt: routine.createdAt
        )
        let base = Phase6BTestSupport.source()
        let snapshotSource = PlanningSnapshotSource(
            lifeAreas: [PlanningSnapshotLifeArea(id: areaID, sortOrder: 0)],
            projects: base.projects,
            projectSteps: base.projectSteps,
            routines: [routine],
            scheduledBlocks: [],
            executions: [],
            externalEvents: []
        )

        let snapshot = PlanningSnapshot(
            capturedAt: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon,
            revision: PlanningRevision(fingerprint: "fixture"),
            lifeAreas: snapshotSource.lifeAreas,
            projects: snapshotSource.projects,
            projectSteps: snapshotSource.projectSteps,
            routines: snapshotSource.routines,
            scheduledBlocks: snapshotSource.scheduledBlocks,
            executions: snapshotSource.executions,
            externalEvents: snapshotSource.externalEvents,
            intentInputs: [area, bounded]
        )
        let value = try self.routine(from: snapshot)

        #expect(value.policy.strength == .intended)
        #expect(value.policy.role == .maintain)
        #expect(value.policy.allocationTarget.minimum == nil)
        #expect(value.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(2)
        ))
        #expect(value.intentSource == .horizonOverride)
    }

    @Test("The bounded scope is half-open at its exact end")
    func boundedScopeEndIsExclusive() throws {
        let source = CommitmentSource.routine(routineID: routineID)
        let end = Phase6BTestSupport.now
        let bounded = try Phase6BTestSupport.intent(
            source: source,
            role: .unspecified,
            target: .desired(.occurrences(.zero)),
            provenance: .horizonOverride,
            scope: .horizonOverride(DateInterval(
                start: end.addingTimeInterval(-3_600),
                end: end
            ))
        )

        let value = try routine(from: Phase6BTestSupport.snapshot(intents: [bounded]))

        #expect(value.intentSource == .routineTarget)
        #expect(value.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(3)
        ))
    }

    @Test("Overlapping current bounded overrides remain ambiguous")
    func overlappingOverridesAreAmbiguous() throws {
        let source = CommitmentSource.routine(routineID: routineID)
        let first = try Phase6BTestSupport.intent(
            source: source,
            role: .unspecified,
            target: .desired(.occurrences(.zero)),
            provenance: .horizonOverride,
            scope: .horizonOverride(Phase6BTestSupport.horizon)
        )
        let second = try Phase6BTestSupport.intent(
            source: source,
            role: .unspecified,
            target: .desired(try .occurrences(1)),
            provenance: .horizonOverride,
            scope: .horizonOverride(DateInterval(
                start: Phase6BTestSupport.now.addingTimeInterval(-3_600),
                end: Phase6BTestSupport.horizon.end.addingTimeInterval(3_600)
            ))
        )

        #expect(throws: PlanningError.ambiguousCommitmentIntent(source)) {
            _ = try resolve(Phase6BTestSupport.snapshot(intents: [first, second]))
        }
    }

    @Test("Calendar-derived week bounds preserve the DST-short week")
    func dstDerivedWeek() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        let now = calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: 2026,
            month: 3,
            day: 8,
            hour: 12
        ))!
        let week = MaruneWeekSemantics.interval(containing: now, calendar: calendar)

        #expect(week.duration == 167 * 3_600)
        #expect(week.contains(now))
    }

    @MainActor
    @Test("A current malformed Intent for an archived Routine remains inert and preserved")
    func malformedCurrentIntentForArchivedRoutineIsInert() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        context.insert(Routine(
            id: routineID,
            title: "Archived Routine",
            paceState: .maintenance,
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            createdAt: Phase6BTestSupport.now.addingTimeInterval(-86_400),
            archivedAt: Phase6BTestSupport.now.addingTimeInterval(-60)
        ))
        context.insert(malformedPersistentIntentRow(sourceID: routineID))
        try context.save()

        let snapshot = try await PlanningSnapshotService(
            sourceReader: persistence.planningOwner,
            calendar: Phase6BTestSupport.calendar()
        ).makeSnapshot(now: Phase6BTestSupport.now, horizon: Phase6BTestSupport.horizon)

        #expect(snapshot.intentInputs.isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 1)
    }

    @MainActor
    @Test("A current malformed Intent for a missing Routine remains inert and preserved")
    func malformedCurrentIntentForMissingRoutineIsInert() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let missingRoutineID = UUID(
            uuidString: "00000000-0000-0000-0000-00000000b102"
        )!
        context.insert(malformedPersistentIntentRow(sourceID: missingRoutineID))
        try context.save()

        let snapshot = try await PlanningSnapshotService(
            sourceReader: persistence.planningOwner,
            calendar: Phase6BTestSupport.calendar()
        ).makeSnapshot(now: Phase6BTestSupport.now, horizon: Phase6BTestSupport.horizon)

        #expect(snapshot.intentInputs.isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 1)
    }

    @MainActor
    @Test("Bounded zero and explicit minimum persist exactly through relaunch and restore")
    func boundedZeroPersistenceLifecycle() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "Marune-Routine-Override-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = root.appendingPathComponent("Marune.store")
        let restoredURL = root.appendingPathComponent("Restored.store")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let scope = CommitmentIntentScope.horizonOverride(
            MaruneWeekSemantics.interval(
                containing: Phase6BTestSupport.now,
                calendar: Phase6BTestSupport.calendar()
            )
        )
        var captured: OperationalRealitySnapshot?
        do {
            let persistence = try PersistenceController.temporaryDisk(at: storeURL)
            let context = persistence.container.mainContext
            let area = LifeArea(name: "Synthetic Area", createdAt: Phase6BTestSupport.now)
            let routine = Routine(
                id: routineID,
                title: "Synthetic Routine",
                paceState: .maintenance,
                normalMinutes: nil,
                reducedMinutes: nil,
                minimumMinutes: nil,
                targetOccurrencesPerWeek: 3,
                lifeArea: area,
                createdAt: Phase6BTestSupport.now.addingTimeInterval(-86_400)
            )
            context.insert(area)
            context.insert(routine)
            try context.save()

            let snapshotService = PlanningSnapshotService(
                sourceReader: persistence.planningOwner,
                calendar: Phase6BTestSupport.calendar()
            )
            let revisionScope = try snapshotService.makeRevisionScope(
                now: Phase6BTestSupport.now,
                horizon: Phase6BTestSupport.horizon
            )
            let boundedIntent = try ConfirmedCommitmentIntent(
                commitmentSource: .routine(routineID: routineID),
                policy: CommitmentPolicy(
                    strength: .intended,
                    role: .unspecified,
                    horizon: .weekly,
                    allocationTarget: .desired(.occurrences(.zero))
                ),
                intentSource: .horizonOverride,
                scope: scope
            )
            let persistentBandIntent = try ConfirmedCommitmentIntent(
                commitmentSource: .routine(routineID: routineID),
                policy: CommitmentPolicy(
                    strength: .intended,
                    role: .unspecified,
                    horizon: .weekly,
                    allocationTarget: .band(try AllocationTargetBand(
                        minimum: .occurrences(.zero),
                        desired: .occurrences(try PlanningOccurrenceCount(2))
                    ))
                ),
                intentSource: .explicitPersistent,
                scope: .persistent
            )
            let service = IntentConfirmationService(store: persistence.planningOwner)
            let firstRevision = try await snapshotService.makeSnapshot(
                scope: revisionScope
            ).revision
            let first = try await service.confirm(draft: ConfirmedIntentConfirmationDraft(
                intents: [boundedIntent, persistentBandIntent],
                origin: .structuredUI,
                confirmedAt: Phase6BTestSupport.now,
                basedOnRevision: firstRevision,
                revisionScope: revisionScope
            ))
            #expect(first.inserted == 2)

            let secondRevision = try await snapshotService.makeSnapshot(
                scope: revisionScope
            ).revision
            let second = try await service.confirm(draft: ConfirmedIntentConfirmationDraft(
                intents: [boundedIntent, persistentBandIntent],
                origin: .structuredUI,
                confirmedAt: Phase6BTestSupport.now.addingTimeInterval(60),
                basedOnRevision: secondRevision,
                revisionScope: revisionScope
            ))
            #expect(second.unchanged == 2)
            #expect(!second.semanticChangeOccurred)

            let verification = ModelContext(persistence.container)
            #expect(try verification.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 2)
            #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
            #expect(try verification.fetchCount(FetchDescriptor<RoutineOccurrence>()) == 0)
            #expect(try verification.fetchCount(FetchDescriptor<ExecutionRecord>()) == 0)
            #expect(try verification.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == 1)
            captured = try await persistence.planningOwner.captureOperationalReality(
                at: Phase6BTestSupport.now
            )
        }

        let reopened = try PersistenceController.temporaryDisk(at: storeURL)
        let reopenedSnapshot = try await PlanningSnapshotService(
            sourceReader: reopened.planningOwner,
            calendar: Phase6BTestSupport.calendar()
        ).makeSnapshot(now: Phase6BTestSupport.now, horizon: Phase6BTestSupport.horizon)
        let reopenedPersistent = try #require(reopenedSnapshot.intentInputs.first {
            $0.scope == .persistent
        })
        let reopenedBounded = try #require(reopenedSnapshot.intentInputs.first {
            $0.scope == scope
        })
        #expect(reopenedPersistent.policy.allocationTarget.minimum == .occurrences(.zero))
        #expect(reopenedPersistent.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(2)
        ))
        #expect(reopenedBounded.policy.allocationTarget.minimum == nil)
        #expect(reopenedBounded.policy.allocationTarget.desired == .occurrences(.zero))

        let source = try #require(captured)
        let persistentBackup = try #require(source.records(.confirmedPlanningIntent).first {
            $0.payload["scopeRaw"]?.stringValue
                == ConfirmedPlanningIntentScopeKind.persistent.rawValue
        })
        #expect(persistentBackup.payload["minimumValue"] == .integer("0"))
        #expect(persistentBackup.payload["desiredValue"] == .integer("2"))
        try OperationalSnapshotImporter().importSnapshot(source, to: restoredURL)
        let restored = try PersistenceController.temporaryDisk(at: restoredURL)
        let restoredSnapshot = try await PlanningSnapshotService(
            sourceReader: restored.planningOwner,
            calendar: Phase6BTestSupport.calendar()
        ).makeSnapshot(now: Phase6BTestSupport.now, horizon: Phase6BTestSupport.horizon)
        let restoredPersistent = try #require(restoredSnapshot.intentInputs.first {
            $0.scope == .persistent
        })
        let restoredBounded = try #require(restoredSnapshot.intentInputs.first {
            $0.scope == scope
        })
        #expect(restoredPersistent.policy.allocationTarget.minimum == .occurrences(.zero))
        #expect(restoredPersistent.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(2)
        ))
        #expect(restoredBounded.policy.allocationTarget.minimum == nil)
        #expect(restoredBounded.policy.allocationTarget.desired == .occurrences(.zero))
    }

    private func sourceWithRoutine(duration: Int?) -> PlanningSnapshotSource {
        let source = Phase6BTestSupport.source(
            blocks: [],
            executions: [],
            externalEvents: []
        )
        let routine = PlanningSnapshotRoutine(
            id: routineID,
            pace: .maintenance,
            normalMinutes: duration,
            reducedMinutes: duration,
            minimumMinutes: duration,
            targetOccurrencesPerWeek: 3,
            sortOrder: 0,
            lifeAreaID: nil,
            activityCategoryID: nil,
            createdAt: Phase6BTestSupport.now.addingTimeInterval(-86_400)
        )
        return PlanningSnapshotSource(
            lifeAreas: source.lifeAreas,
            projects: source.projects,
            projectSteps: source.projectSteps,
            routines: [routine],
            scheduledBlocks: [],
            executions: [],
            externalEvents: []
        )
    }

    private func malformedPersistentIntentRow(
        sourceID: UUID
    ) -> ConfirmedPlanningIntent {
        ConfirmedPlanningIntent(
            sourceKindRaw: ConfirmedPlanningIntentSourceKind.routine.rawValue,
            sourceStableID: sourceID,
            scopeRaw: ConfirmedPlanningIntentScopeKind.persistent.rawValue,
            strengthRaw: CommitmentStrength.intended.rawValue,
            roleRaw: CommitmentRole.maintain.rawValue,
            targetModeRaw: "malformed-policy",
            targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue,
            confirmationOriginRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue,
            confirmedAt: Phase6BTestSupport.now,
            createdAt: Phase6BTestSupport.now
        )
    }

    private func routine(from snapshot: PlanningSnapshot) throws -> ResolvedCommitment {
        try #require(resolve(snapshot).first {
            $0.source == .routine(routineID: routineID)
        })
    }

    private func resolve(_ snapshot: PlanningSnapshot) throws -> [ResolvedCommitment] {
        try CommitmentResolver(calendar: Phase6BTestSupport.calendar()).resolve(snapshot: snapshot)
    }
}
