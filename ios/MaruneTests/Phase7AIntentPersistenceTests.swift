import Foundation
import SwiftData
import Testing
@testable import Marune

private final class Phase7ALockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = 0

    func increment() {
        lock.lock()
        storage += 1
        lock.unlock()
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

private struct Phase7AInjectedFailure: Error, Sendable {}

@MainActor
@Suite("Phase 7A confirmed intent persistence")
struct Phase7AIntentPersistenceTests {
    private static let now = Phase6BTestSupport.date(
        year: 2026,
        month: 8,
        day: 24,
        hour: 9
    )
    private static let horizon = DateInterval(
        start: now,
        end: now.addingTimeInterval(7 * 86_400)
    )

    @MainActor
    private struct Fixture {
        let persistence: PersistenceController
        let store: ScheduleStoreActor
        let projectID: UUID
        let stepID: UUID
        let routineID: UUID

        func context() -> ModelContext {
            let context = ModelContext(persistence.container)
            context.autosaveEnabled = false
            return context
        }
    }

    @Test("A5-A8 desired, band, none persist without fabricating a minimum")
    func targetShapesRoundTrip() async throws {
        let fixture = try makeFixture()
        let override = DateInterval(
            start: Self.now,
            end: Self.now.addingTimeInterval(4 * 86_400)
        )
        let values = [
            try intent(
                source: .project(projectID: fixture.projectID),
                target: .desired(.duration(try PlanningDuration(minutes: 480)))
            ),
            try intent(
                source: .routine(routineID: fixture.routineID),
                scope: .horizonOverride(override),
                target: .band(try AllocationTargetBand(
                    minimum: .occurrences(try PlanningOccurrenceCount(2)),
                    desired: .occurrences(try PlanningOccurrenceCount(3))
                ))
            ),
            try intent(
                source: .projectStep(projectStepID: fixture.stepID),
                target: .none
            ),
        ]
        let result = try await fixture.store.apply(batch: try batch(values))
        #expect(result.inserted == 3)
        #expect(result.semanticChangeOccurred)

        let snapshot = try await makeSnapshot(fixture)
        let desired = try #require(snapshot.intentInputs.first {
            $0.commitmentSource == .project(projectID: fixture.projectID)
        })
        #expect(desired.policy.allocationTarget.minimum == nil)
        #expect(desired.policy.allocationTarget.desired == .duration(
            try PlanningDuration(minutes: 480)
        ))
        #expect(snapshot.intentInputs.contains {
            $0.commitmentSource == .routine(routineID: fixture.routineID)
                && $0.policy.allocationTarget.minimum == .occurrences(
                    try! PlanningOccurrenceCount(2)
                )
                && $0.policy.allocationTarget.desired == .occurrences(
                    try! PlanningOccurrenceCount(3)
                )
        })
        #expect(snapshot.intentInputs.contains {
            $0.commitmentSource == .workItem(workItemID: fixture.stepID)
                && $0.policy.allocationTarget == .none
        })
    }

    /// Two row shapes step 1 adds (plan §1.5): a task's 남은 시간 as a week value with no level of its
    /// own, and 쉼 for this week as a zero of a project or a task.
    @Test("A week's 남은 시간 of a task and a week's 0 of a project or task persist; a 0 of a 카테고리 or of a default does not")
    func stepOneWeekRowShapes() async throws {
        let fixture = try makeFixture()
        let remaining = try intent(
            source: .workItem(workItemID: fixture.stepID),
            scope: .horizonOverride(Self.horizon),
            target: .desired(.duration(try PlanningDuration(minutes: 120))),
            role: .unspecified
        )
        let projectRests = try intent(
            source: .project(projectID: fixture.projectID),
            scope: .horizonOverride(Self.horizon),
            target: .desired(.duration(.zero))
        )
        _ = try await fixture.store.apply(batch: try batch([remaining, projectRests]))

        let snapshot = try await makeSnapshot(fixture)
        #expect(snapshot.intentInputs.contains(remaining.intent))
        #expect(snapshot.intentInputs.contains(projectRests.intent))
        _ = try intent(
            source: .workItem(workItemID: UUID()),
            scope: .horizonOverride(Self.horizon),
            target: .desired(.duration(.zero))
        )

        #expect(throws: PlanningError.self) {
            _ = try intent(
                source: .lifeArea(lifeAreaID: UUID()),
                scope: .horizonOverride(Self.horizon),
                target: .desired(.duration(.zero))
            )
        }
        #expect(throws: PlanningError.self) {
            _ = try intent(source: .project(projectID: fixture.projectID), target: .desired(.duration(.zero)))
        }
        #expect(throws: PlanningError.self) {
            _ = try intent(
                source: .workItem(workItemID: fixture.stepID),
                target: .desired(.duration(try PlanningDuration(minutes: 120))),
                role: .unspecified
            )
        }
    }

    @Test("A9-A12 persistent and bounded intents round-trip with bounded precedence and fallback")
    func scopePrecedenceAndFallback() async throws {
        let fixture = try makeFixture()
        let bounded = DateInterval(
            start: Self.now,
            end: Self.now.addingTimeInterval(2 * 86_400)
        )
        let persistent = try intent(
            source: .routine(routineID: fixture.routineID),
            target: .desired(try .occurrences(3))
        )
        let currentOverride = try intent(
            source: .routine(routineID: fixture.routineID),
            scope: .horizonOverride(bounded),
            target: .desired(try .occurrences(2))
        )
        _ = try await fixture.store.apply(batch: try batch([
            persistent,
            currentOverride,
        ]))

        let current = try await makeSnapshot(fixture)
        #expect(current.intentInputs.count == 2)
        let currentResolved = try CommitmentResolver(
            calendar: Phase6BTestSupport.calendar()
        ).resolve(snapshot: current)
        let currentRoutine = try #require(currentResolved.first {
            $0.source == .routine(routineID: fixture.routineID)
        })
        #expect(currentRoutine.intentSource == .horizonOverride)
        #expect(currentRoutine.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(2)
        ))

        let nextNow = bounded.end.addingTimeInterval(60)
        let nextHorizon = DateInterval(
            start: nextNow,
            end: nextNow.addingTimeInterval(7 * 86_400)
        )
        let next = try await makeSnapshot(
            fixture,
            now: nextNow,
            horizon: nextHorizon
        )
        #expect(next.intentInputs == [persistent.intent])
        let nextResolved = try CommitmentResolver(
            calendar: Phase6BTestSupport.calendar()
        ).resolve(snapshot: next)
        let nextRoutine = try #require(nextResolved.first {
            $0.source == .routine(routineID: fixture.routineID)
        })
        #expect(nextRoutine.intentSource == .explicitPersistent)
        // The stored default gives the level; the amount is the routine's own weekly target (step 1).
        #expect(nextRoutine.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(4)
        ))
    }

    @Test("A13 expired malformed target is ignored without deletion")
    func expiredOverrideIsInert() async throws {
        let fixture = try makeFixture()
        let context = fixture.context()
        context.insert(rawRow(
            source: .routine(routineID: fixture.routineID),
            scope: .bounded(
                start: Self.now.addingTimeInterval(-4 * 86_400),
                end: Self.now.addingTimeInterval(-86_400)
            ),
            targetMode: "corrupt"
        ))
        try context.save()

        let snapshot = try await makeSnapshot(fixture)
        #expect(snapshot.intentInputs.isEmpty)
        #expect(try fixture.context().fetchCount(
            FetchDescriptor<ConfirmedPlanningIntent>()
        ) == 1)
    }

    @Test("A14 archived source intent is inert and preserved")
    func archivedSourceIsInert() async throws {
        let fixture = try makeFixture(archiveRoutine: true)
        let context = fixture.context()
        context.insert(rawRow(source: .routine(routineID: fixture.routineID)))
        try context.save()

        let snapshot = try await makeSnapshot(fixture)
        #expect(snapshot.intentInputs.isEmpty)
        #expect(try fixture.context().fetchCount(
            FetchDescriptor<ConfirmedPlanningIntent>()
        ) == 1)
    }

    @Test("A15 missing-source intent is inert and preserved")
    func missingSourceIsInert() async throws {
        let fixture = try makeFixture()
        let context = fixture.context()
        context.insert(rawRow(source: .routine(routineID: UUID())))
        try context.save()

        let snapshot = try await makeSnapshot(fixture)
        #expect(snapshot.intentInputs.isEmpty)
        #expect(try fixture.context().fetchCount(
            FetchDescriptor<ConfirmedPlanningIntent>()
        ) == 1)
    }

    @Test("A16-A18 logical-key upsert is idempotent and semantic no-op performs save zero")
    func upsertAndNoOp() async throws {
        let counter = Phase7ALockedCounter()
        let fixture = try makeFixture(beforeSave: { counter.increment() })
        let first = try intent(
            source: .routine(routineID: fixture.routineID),
            target: .desired(try .occurrences(2)),
            confirmedAt: Self.now
        )
        let firstResult = try await fixture.store.apply(batch: try batch([first]))
        #expect(firstResult.inserted == 1)
        #expect(counter.value == 1)

        let second = try intent(
            source: .routine(routineID: fixture.routineID),
            target: .desired(try .occurrences(3)),
            confirmedAt: Self.now.addingTimeInterval(60)
        )
        let secondResult = try await fixture.store.apply(batch: try batch([second]))
        #expect(secondResult.updated == 1)
        #expect(counter.value == 2)
        let rowAfterUpdate = try #require(fixture.context().fetch(
            FetchDescriptor<ConfirmedPlanningIntent>()
        ).first)
        let updatedAt = rowAfterUpdate.updatedAt

        let sameSemanticDifferentAudit = try intent(
            source: .routine(routineID: fixture.routineID),
            target: .desired(try .occurrences(3)),
            origin: .structuredUI,
            confirmedAt: Self.now.addingTimeInterval(120)
        )
        let noOp = try await fixture.store.apply(
            batch: try batch([sameSemanticDifferentAudit])
        )
        #expect(noOp.unchanged == 1)
        #expect(!noOp.semanticChangeOccurred)
        #expect(counter.value == 2)
        #expect(try fixture.context().fetchCount(
            FetchDescriptor<ConfirmedPlanningIntent>()
        ) == 1)
        #expect(try fixture.context().fetch(
            FetchDescriptor<ConfirmedPlanningIntent>()
        ).first?.updatedAt == updatedAt)
    }

    @Test("A25 confirmation changes intent only and creates no schedule record")
    func confirmationHasNoScheduleWrite() async throws {
        let fixture = try makeFixture()
        let service = IntentConfirmationService(store: fixture.store)
        let snapshotService = PlanningSnapshotService(
            sourceReader: fixture.store,
            calendar: Phase6BTestSupport.calendar()
        )
        let scope = try snapshotService.makeRevisionScope(
            now: Self.now,
            horizon: Self.horizon
        )
        let revision = try await snapshotService.makeSnapshot(scope: scope).revision
        let draft = try ConfirmedIntentConfirmationDraft(
            intents: [try intent(
                source: .project(projectID: fixture.projectID),
                target: .desired(.duration(try PlanningDuration(minutes: 120)))
            ).intent],
            origin: .iruConfirmed,
            confirmedAt: Self.now,
            basedOnRevision: revision,
            revisionScope: scope
        )
        _ = try await service.confirm(draft: draft)
        let context = fixture.context()
        #expect(try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<RoutineOccurrence>()) == 0)
    }

    @Test("Explicit clear deletes only its exact key and absent clear is save-zero")
    func exactClear() async throws {
        let counter = Phase7ALockedCounter()
        let fixture = try makeFixture(beforeSave: { counter.increment() })
        let boundedRange = DateInterval(
            start: Self.now,
            end: Self.now.addingTimeInterval(2 * 86_400)
        )
        let persistent = try intent(
            source: .routine(routineID: fixture.routineID)
        )
        let bounded = try intent(
            source: .routine(routineID: fixture.routineID),
            scope: .horizonOverride(boundedRange)
        )
        _ = try await fixture.store.apply(batch: try batch([persistent, bounded]))
        #expect(counter.value == 1)

        let deletion = try await fixture.store.apply(batch: ConfirmedIntentMutationBatch(
            mutations: [.clear(bounded.logicalKey)]
        ))
        #expect(deletion.deleted == 1)
        #expect(counter.value == 2)
        #expect(try fixture.context().fetchCount(
            FetchDescriptor<ConfirmedPlanningIntent>()
        ) == 1)

        let absent = try await fixture.store.apply(batch: ConfirmedIntentMutationBatch(
            mutations: [.clear(bounded.logicalKey)]
        ))
        #expect(absent.unchanged == 1)
        #expect(!absent.semanticChangeOccurred)
        #expect(counter.value == 2)
    }

    @Test("A29 atomic batch writes all valid intents in one save")
    func atomicBatchSuccess() async throws {
        let counter = Phase7ALockedCounter()
        let fixture = try makeFixture(beforeSave: { counter.increment() })
        let result = try await fixture.store.apply(batch: try batch([
            try intent(source: .project(projectID: fixture.projectID)),
            try intent(source: .routine(routineID: fixture.routineID)),
        ]))
        #expect(result.inserted == 2)
        #expect(counter.value == 1)
        #expect(try fixture.context().fetchCount(
            FetchDescriptor<ConfirmedPlanningIntent>()
        ) == 2)
    }

    @Test("A30 duplicate logical key in one batch is rejected")
    func duplicateMutationKeyRejected() throws {
        let source = CommitmentSource.routine(routineID: UUID())
        let first = try intent(source: source, target: .desired(try .occurrences(2)))
        let second = try intent(source: source, target: .desired(try .occurrences(3)))
        #expect(throws: ConfirmedIntentStoreError.duplicateMutationKey) {
            _ = try batch([first, second])
        }
    }

    @Test("A31 injected batch failure rolls back every staged intent")
    func batchFailureRollsBack() async throws {
        let fixture = try makeFixture(beforeSave: { throw Phase7AInjectedFailure() })
        let value = try batch([
            try intent(source: .project(projectID: fixture.projectID)),
            try intent(source: .routine(routineID: fixture.routineID)),
        ])
        await #expect(throws: ConfirmedIntentStoreError.atomicWriteFailed) {
            _ = try await fixture.store.apply(batch: value)
        }
        #expect(try fixture.context().fetchCount(
            FetchDescriptor<ConfirmedPlanningIntent>()
        ) == 0)
    }

    @Test("Source validation rejects an entire mixed batch before any write")
    func unavailableSourceRejectsWholeBatch() async throws {
        let fixture = try makeFixture()
        let valid = try intent(source: .routine(routineID: fixture.routineID))
        let missing = try intent(source: .project(projectID: UUID()))
        let value = try batch([valid, missing])
        await #expect(throws: ConfirmedIntentStoreError.self) {
            _ = try await fixture.store.apply(batch: value)
        }
        #expect(try fixture.context().fetchCount(
            FetchDescriptor<ConfirmedPlanningIntent>()
        ) == 0)
    }

    @Test("A32 applicable corrupt intent fails closed")
    func currentCorruptIntentFailsClosed() async throws {
        let fixture = try makeFixture()
        let context = fixture.context()
        context.insert(rawRow(
            source: .routine(routineID: fixture.routineID),
            targetMode: "unknown"
        ))
        try context.save()
        await #expect(throws: ConfirmedIntentStoreError.self) {
            _ = try await makeSnapshot(fixture)
        }
    }

    @Test("A33 duplicate applicable persisted intents fail closed")
    func duplicatePersistedIntentFailsClosed() async throws {
        let fixture = try makeFixture()
        let context = fixture.context()
        context.insert(rawRow(source: .routine(routineID: fixture.routineID)))
        context.insert(rawRow(source: .routine(routineID: fixture.routineID)))
        try context.save()
        await #expect(throws: ConfirmedIntentStoreError.self) {
            _ = try await makeSnapshot(fixture)
        }
    }

    private func makeFixture(
        archiveRoutine: Bool = false,
        beforeSave: ScheduleStoreActor.BeforeSaveHook? = nil
    ) throws -> Fixture {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let project = Project(
            title: "Phase 7A Project",
            deadline: Self.horizon.end,
            status: .active,
            paceState: .frontline,
            createdAt: Self.now.addingTimeInterval(-86_400)
        )
        let step = ProjectStep(
            title: "Phase 7A Step",
            status: .notStarted,
            estimatedMinutes: 90,
            project: project,
            createdAt: Self.now.addingTimeInterval(-86_400)
        )
        let routine = Routine(
            title: "Phase 7A Routine",
            paceState: .maintenance,
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 4,
            createdAt: Self.now.addingTimeInterval(-86_400),
            archivedAt: archiveRoutine ? Self.now.addingTimeInterval(-60) : nil
        )
        context.insert(project)
        context.insert(step)
        context.insert(routine)
        try context.save()
        let store = beforeSave.map {
            ScheduleStoreActor(modelContainer: persistence.container, beforeSave: $0)
        } ?? persistence.planningOwner
        return Fixture(
            persistence: persistence,
            store: store,
            projectID: project.id,
            stepID: step.id,
            routineID: routine.id
        )
    }

    private func intent(
        source: CommitmentSource,
        scope: CommitmentIntentScope = .persistent,
        target: AllocationTargetIntent = .none,
        strength: CommitmentStrength = .intended,
        role: CommitmentRole = .maintain,
        horizon: CommitmentHorizon = .weekly,
        origin: ConfirmedPlanningIntentOrigin = .iruConfirmed,
        confirmedAt: Date = Self.now
    ) throws -> ValidatedConfirmedIntent {
        let sourceKind: CommitmentIntentSource = scope == .persistent
            ? .explicitPersistent : .horizonOverride
        return try ValidatedConfirmedIntent(
            intent: ConfirmedCommitmentIntent(
                commitmentSource: source,
                policy: CommitmentPolicy(
                    strength: strength,
                    role: role,
                    horizon: horizon,
                    allocationTarget: target
                ),
                intentSource: sourceKind,
                scope: scope
            ),
            confirmationOrigin: origin,
            confirmedAt: confirmedAt
        )
    }

    private func batch(
        _ values: [ValidatedConfirmedIntent]
    ) throws -> ConfirmedIntentMutationBatch {
        try ConfirmedIntentMutationBatch(mutations: values.map {
            .upsert($0)
        })
    }

    private func makeSnapshot(
        _ fixture: Fixture,
        now: Date = Self.now,
        horizon: DateInterval = Self.horizon
    ) async throws -> PlanningSnapshot {
        try await PlanningSnapshotService(
            sourceReader: fixture.store,
            calendar: Phase6BTestSupport.calendar()
        ).makeSnapshot(now: now, horizon: horizon)
    }

    private func rawRow(
        source: CommitmentSource,
        scope: PlanningIntentScopeKey = .persistent,
        targetMode: String = ConfirmedPlanningIntentTargetMode.none.rawValue
    ) -> ConfirmedPlanningIntent {
        let sourceKind: ConfirmedPlanningIntentSourceKind
        let sourceID: UUID
        switch source {
        case .lifeArea(let id):
            sourceKind = .lifeArea
            sourceID = id
        case .project(let id):
            sourceKind = .project
            sourceID = id
        case .projectStep(let id):
            sourceKind = .projectStep
            sourceID = id
        case .workItem(let id):
            sourceKind = .workItem
            sourceID = id
        case .routine(let id):
            sourceKind = .routine
            sourceID = id
        case .explicit(let id):
            sourceKind = .project
            sourceID = id
        }
        let scopeRaw: String
        let start: Date?
        let end: Date?
        switch scope {
        case .persistent:
            scopeRaw = ConfirmedPlanningIntentScopeKind.persistent.rawValue
            start = nil
            end = nil
        case .bounded(let valueStart, let valueEnd):
            scopeRaw = ConfirmedPlanningIntentScopeKind.boundedOverride.rawValue
            start = valueStart
            end = valueEnd
        }
        return ConfirmedPlanningIntent(
            sourceKindRaw: sourceKind.rawValue,
            sourceStableID: sourceID,
            scopeRaw: scopeRaw,
            effectiveStart: start,
            effectiveEnd: end,
            strengthRaw: CommitmentStrength.intended.rawValue,
            roleRaw: CommitmentRole.maintain.rawValue,
            targetModeRaw: targetMode,
            targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue,
            confirmationOriginRaw: ConfirmedPlanningIntentOrigin.iruConfirmed.rawValue,
            confirmedAt: Self.now,
            createdAt: Self.now
        )
    }
}
