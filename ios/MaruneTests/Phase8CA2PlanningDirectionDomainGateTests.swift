import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Phase 8C-A.2 LifeArea planning direction domain gate")
struct Phase8CA2PlanningDirectionDomainGateTests {
    private static let now = Phase6BTestSupport.date(
        year: 2026,
        month: 8,
        day: 29,
        hour: 9
    )
    private static let horizon = DateInterval(
        start: now,
        end: now.addingTimeInterval(7 * 86_400)
    )
    private static let areaID = UUID(
        uuidString: "00000000-0000-0000-0000-000000008ca2"
    )!
    private static let projectID = UUID(
        uuidString: "00000000-0000-0000-0000-000000008ca3"
    )!
    private static let routineID = UUID(
        uuidString: "00000000-0000-0000-0000-000000008ca4"
    )!

    @Test("LifeArea direction is a direct target with no allocation quantity")
    func lifeAreaDirectionShape() throws {
        let value = try Self.direction(
            source: .lifeArea(lifeAreaID: Self.areaID),
            strength: .intended,
            role: .focus
        )

        #expect(value.commitmentSource == .lifeArea(lifeAreaID: Self.areaID))
        #expect(value.policy.allocationTarget == .none)
        #expect(value.policy.horizon == .weekly)

        #expect(throws: PlanningError.self) {
            _ = try Self.intent(
                source: .lifeArea(lifeAreaID: Self.areaID),
                role: .focus,
                target: .desired(try .occurrences(2))
            )
        }
        #expect(throws: PlanningError.self) {
            _ = try Self.direction(
                source: .lifeArea(lifeAreaID: Self.areaID),
                strength: .required,
                role: .focus
            )
        }
        #expect(throws: PlanningError.self) {
            _ = try Self.direction(
                source: .lifeArea(lifeAreaID: Self.areaID),
                strength: .optional,
                role: .focus
            )
        }
    }

    @Test("Routine quantity may exist without inventing allocation direction")
    func quantityOnlyRoutineShape() throws {
        let quantity = try Self.intent(
            source: .routine(routineID: Self.routineID),
            role: .unspecified,
            target: .band(try AllocationTargetBand(
                minimum: .occurrences(try PlanningOccurrenceCount(3)),
                desired: .occurrences(try PlanningOccurrenceCount(4))
            ))
        )
        #expect(quantity.policy.role == .unspecified)
        #expect(quantity.policy.allocationTarget.minimum == .occurrences(
            try PlanningOccurrenceCount(3)
        ))
        #expect(quantity.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(4)
        ))

        #expect(throws: PlanningError.self) {
            _ = try Self.intent(
                source: .routine(routineID: Self.routineID),
                role: .unspecified,
                target: .none
            )
        }
        #expect(throws: PlanningError.self) {
            _ = try Self.intent(
                source: .project(projectID: Self.projectID),
                role: .unspecified,
                target: .desired(try .occurrences(2))
            )
        }
    }

    /// Until step 1 an Area direction composed into its routines' and projects' fallbacks
    /// (2026-08-29). Their own pace and 분류 are their direction now (call 4).
    @Test("Area direction is no routine's or project's direction, and becomes no commitment")
    func areaDirectionComposesAtReadTime() throws {
        let source = Self.source()
        let snapshot = Self.snapshot(
            source: source,
            intents: [try Self.direction(
                source: .lifeArea(lifeAreaID: Self.areaID),
                strength: .intended,
                role: .focus
            )]
        )

        let values = try Self.resolve(snapshot)
        #expect(!values.contains { $0.source == .lifeArea(lifeAreaID: Self.areaID) })
        // A project's deadline alone is no commitment either since step 1 (S3), and this one has
        // no task that joins the week.
        #expect(!values.contains { $0.source == .project(projectID: Self.projectID) })
        #expect(values.count == 1)

        let routine = try #require(values.first {
            $0.source == .routine(routineID: Self.routineID)
        })
        #expect(routine.policy.strength == .intended)
        #expect(routine.policy.role == .maintain)
        #expect(routine.policy.horizon == .weekly)
        #expect(routine.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(4)
        ))
        #expect(routine.policy.allocationTarget.minimum == nil)
        #expect(routine.intentSource == .routineTarget)
    }

    @Test("Explicit child direction wins over broad Area direction")
    func explicitChildDirectionWins() throws {
        let area = try Self.direction(
            source: .lifeArea(lifeAreaID: Self.areaID),
            strength: .intended,
            role: .focus
        )
        let child = try Self.intent(
            source: .routine(routineID: Self.routineID),
            strength: .optional,
            role: .maintain,
            target: .desired(try .occurrences(2))
        )
        let routine = try #require(Self.resolve(Self.snapshot(
            source: Self.source(),
            intents: [area, child]
        )).first { $0.source == .routine(routineID: Self.routineID) })

        // The child's direction wins; its amount is the routine's own weekly target (step 1).
        #expect(routine.policy.strength == child.policy.strength)
        #expect(routine.policy.role == child.policy.role)
        #expect(routine.policy.allocationTarget == .desired(try .occurrences(4)))
        #expect(routine.intentSource == .explicitPersistent)
    }

    /// Until step 1 an Area direction surfaced such a project as a commitment with no target.
    @Test("Area direction does not surface an active Project without a deadline")
    func areaDirectionCreatesProjectPolicyWithoutDeadlineFallback() throws {
        let base = Self.source()
        let project = PlanningSnapshotProject(
            id: Self.projectID,
            status: .active,
            pace: .maintenance,
            sortOrder: 0,
            deadline: nil,
            lifeAreaID: Self.areaID
        )
        let source = PlanningSnapshotSource(
            lifeAreas: base.lifeAreas,
            projects: [project],
            projectSteps: [],
            routines: [],
            scheduledBlocks: [],
            executions: [],
            externalEvents: []
        )
        let area = try Self.direction(
            source: .lifeArea(lifeAreaID: Self.areaID),
            strength: .intended,
            role: .focus
        )

        #expect(try Self.resolve(Self.snapshot(source: source, intents: [area])).isEmpty)
    }

    @Test("Quantity-only Routine keeps its 최소 and its own direction, not the Area's")
    func quantityAndDirectionRemainOrthogonal() throws {
        let area = try Self.direction(
            source: .lifeArea(lifeAreaID: Self.areaID),
            strength: .optional,
            role: .maintain
        )
        let quantity = try Self.intent(
            source: .routine(routineID: Self.routineID),
            role: .unspecified,
            target: .band(try AllocationTargetBand(
                minimum: .occurrences(try PlanningOccurrenceCount(3)),
                desired: .occurrences(try PlanningOccurrenceCount(4))
            ))
        )
        let routine = try #require(Self.resolve(Self.snapshot(
            source: Self.source(),
            intents: [quantity, area]
        )).first { $0.source == .routine(routineID: Self.routineID) })

        #expect(routine.policy.strength == .intended)
        #expect(routine.policy.role == .maintain)
        #expect(routine.policy.allocationTarget == quantity.policy.allocationTarget)
        #expect(routine.intentSource == .explicitPersistent)
    }

    /// A stored count no longer sets a routine's amount; its 최소 would stay (step 1).
    @Test("Quantity-only Routine without a 최소 keeps its own direction and weekly target")
    func quantityWithoutAreaUsesRoutineFallbackDirection() throws {
        let quantity = try Self.intent(
            source: .routine(routineID: Self.routineID),
            role: .unspecified,
            target: .desired(try .occurrences(5))
        )
        let routine = try #require(Self.resolve(Self.snapshot(
            source: Self.source(),
            intents: [quantity]
        )).first { $0.source == .routine(routineID: Self.routineID) })

        #expect(routine.policy.strength == .intended)
        #expect(routine.policy.role == .maintain)
        #expect(routine.policy.allocationTarget == .desired(try .occurrences(4)))
        #expect(routine.intentSource == .explicitPersistent)
    }

    @MainActor
    @Test("Direct Area confirmation persists one row, advances revision, and writes one Trust event")
    func areaPersistenceRevisionAndTrust() async throws {
        let fixture = try Fixture(includeChildren: true)
        let service = PlanningSnapshotService(
            sourceReader: fixture.store,
            calendar: Phase6BTestSupport.calendar()
        )
        let scope = try service.makeRevisionScope(now: Self.now, horizon: Self.horizon)
        let before = try await service.makeSnapshot(scope: scope)
        let areaIntent = try Self.direction(
            source: .lifeArea(lifeAreaID: fixture.areaID),
            strength: .intended,
            role: .focus
        )

        let result = try await IntentConfirmationService(store: fixture.store).confirm(
            draft: ConfirmedIntentConfirmationDraft(
                intents: [areaIntent],
                origin: .iruConfirmed,
                confirmedAt: Self.now,
                basedOnRevision: before.revision,
                revisionScope: scope
            )
        )
        #expect(result.inserted == 1)

        let after = try await service.makeSnapshot(scope: scope)
        #expect(after.revision != before.revision)
        #expect(after.intentInputs == [areaIntent])

        let context = fixture.context()
        let rows = try context.fetch(FetchDescriptor<ConfirmedPlanningIntent>())
        #expect(rows.count == 1)
        #expect(rows.first?.sourceKindRaw == ConfirmedPlanningIntentSourceKind.lifeArea.rawValue)
        #expect(rows.first?.sourceStableID == fixture.areaID)
        #expect(!rows.contains {
            $0.sourceKindRaw == ConfirmedPlanningIntentSourceKind.project.rawValue
                || $0.sourceKindRaw == ConfirmedPlanningIntentSourceKind.routine.rawValue
        })

        let resolved = try Self.resolve(after)
        // The Area's direction is stored and gives the routine none (step 1, call 4).
        #expect(resolved.contains {
            $0.source == .routine(routineID: fixture.routineID)
                && $0.policy.role == .maintain
        })
        #expect(!resolved.contains { $0.source == .lifeArea(lifeAreaID: fixture.areaID) })

        let page = try await fixture.store.fetchPlanningTrustEvents(limit: 10)
        #expect(page.events.count == 1)
        guard case .valid(.intentBatch(let payload)) = page.events.first?.decoded else {
            Issue.record("expected one intent Trust payload")
            return
        }
        #expect(payload.mutations.count == 1)
        #expect(payload.mutations.first?.source == PlanningTrustSourceIdentity(
            kind: .lifeArea,
            id: fixture.areaID
        ))

        let noOpScope = try service.makeRevisionScope(now: Self.now, horizon: Self.horizon)
        let noOpRevision = try await service.makeSnapshot(scope: noOpScope).revision
        let noOp = try await IntentConfirmationService(store: fixture.store).confirm(
            draft: ConfirmedIntentConfirmationDraft(
                intents: [areaIntent],
                origin: .structuredUI,
                confirmedAt: Self.now.addingTimeInterval(60),
                basedOnRevision: noOpRevision,
                revisionScope: noOpScope
            )
        )
        #expect(noOp.unchanged == 1)
        #expect(try await fixture.store.fetchPlanningTrustEvents(limit: 10).events.count == 1)
    }

    @MainActor
    @Test("Archived LifeArea intent remains stored but is inert")
    func archivedAreaIntentIsInert() async throws {
        let fixture = try Fixture(includeChildren: false)
        let value = try Self.direction(
            source: .lifeArea(lifeAreaID: fixture.areaID),
            strength: .intended,
            role: .focus
        )
        _ = try await fixture.store.apply(batch: ConfirmedIntentMutationBatch(
            mutations: [.upsert(try ValidatedConfirmedIntent(
                intent: value,
                confirmationOrigin: .structuredUI,
                confirmedAt: Self.now
            ))]
        ))

        let context = fixture.context()
        let area = try #require(context.fetch(FetchDescriptor<LifeArea>()).first)
        area.archivedAt = Self.now.addingTimeInterval(60)
        try context.save()

        let snapshot = try await PlanningSnapshotService(
            sourceReader: fixture.store,
            calendar: Phase6BTestSupport.calendar()
        ).makeSnapshot(now: Self.now.addingTimeInterval(120), horizon: DateInterval(
            start: Self.now.addingTimeInterval(120),
            end: Self.horizon.end
        ))
        #expect(snapshot.intentInputs.isEmpty)
        #expect(try fixture.context().fetchCount(
            FetchDescriptor<ConfirmedPlanningIntent>()
        ) == 1)
    }

    @MainActor
    @Test("Missing LifeArea is rejected before any intent write")
    func missingAreaWriteIsRejected() async throws {
        let fixture = try Fixture(includeChildren: false)
        let missingSource = CommitmentSource.lifeArea(lifeAreaID: UUID())
        let value = try Self.direction(
            source: missingSource,
            strength: .intended,
            role: .focus
        )
        await #expect(throws: ConfirmedIntentStoreError.sourceUnavailable(missingSource)) {
            _ = try await fixture.store.apply(batch: ConfirmedIntentMutationBatch(
                mutations: [.upsert(try ValidatedConfirmedIntent(
                    intent: value,
                    confirmationOrigin: .structuredUI,
                    confirmedAt: Self.now
                ))]
            ))
        }
        #expect(try fixture.context().fetchCount(
            FetchDescriptor<ConfirmedPlanningIntent>()
        ) == 0)
    }

    private static func direction(
        source: CommitmentSource,
        strength: CommitmentStrength,
        role: CommitmentRole
    ) throws -> ConfirmedCommitmentIntent {
        try intent(
            source: source,
            strength: strength,
            role: role,
            target: .none
        )
    }

    private static func intent(
        source: CommitmentSource,
        strength: CommitmentStrength = .intended,
        role: CommitmentRole,
        target: AllocationTargetIntent
    ) throws -> ConfirmedCommitmentIntent {
        try ConfirmedCommitmentIntent(
            commitmentSource: source,
            policy: CommitmentPolicy(
                strength: strength,
                role: role,
                horizon: .weekly,
                allocationTarget: target
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        )
    }

    private static func source() -> PlanningSnapshotSource {
        PlanningSnapshotSource(
            lifeAreas: [PlanningSnapshotLifeArea(id: areaID, sortOrder: 0)],
            projects: [PlanningSnapshotProject(
                id: projectID,
                status: .active,
                pace: .maintenance,
                sortOrder: 0,
                deadline: horizon.end,
                lifeAreaID: areaID
            )],
            projectSteps: [],
            routines: [PlanningSnapshotRoutine(
                id: routineID,
                pace: .maintenance,
                normalMinutes: 30,
                reducedMinutes: 20,
                minimumMinutes: 10,
                targetOccurrencesPerWeek: 4,
                sortOrder: 0,
                lifeAreaID: areaID,
                activityCategoryID: nil,
                createdAt: now.addingTimeInterval(-86_400)
            )],
            scheduledBlocks: [],
            executions: [],
            externalEvents: []
        )
    }

    private static func snapshot(
        source: PlanningSnapshotSource,
        intents: [ConfirmedCommitmentIntent]
    ) -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: now,
            horizon: horizon,
            revision: PlanningRevision(fingerprint: "life-area-direction-fixture"),
            lifeAreas: source.lifeAreas,
            projects: source.projects,
            projectSteps: source.projectSteps,
            routines: source.routines,
            scheduledBlocks: source.scheduledBlocks,
            executions: source.executions,
            externalEvents: source.externalEvents,
            intentInputs: intents
        )
    }

    private static func resolve(
        _ snapshot: PlanningSnapshot
    ) throws -> [ResolvedCommitment] {
        try CommitmentResolver(
            calendar: Phase6BTestSupport.calendar()
        ).resolve(snapshot: snapshot)
    }

    @MainActor
    private struct Fixture {
        let persistence: PersistenceController
        let store: ScheduleStoreActor
        let areaID: UUID
        let projectID: UUID
        let routineID: UUID

        init(includeChildren: Bool) throws {
            persistence = try PersistenceController.preview()
            store = persistence.planningOwner
            let context = persistence.container.mainContext
            let area = LifeArea(
                id: SelfTest.areaID,
                name: "일·커리어",
                createdAt: SelfTest.now.addingTimeInterval(-86_400)
            )
            context.insert(area)
            if includeChildren {
                context.insert(Project(
                    id: SelfTest.projectID,
                    title: "포트폴리오 완성",
                    deadline: SelfTest.horizon.end,
                    status: .active,
                    paceState: .maintenance,
                    lifeArea: area,
                    createdAt: SelfTest.now.addingTimeInterval(-86_400)
                ))
                context.insert(Routine(
                    id: SelfTest.routineID,
                    title: "운동",
                    paceState: .maintenance,
                    normalMinutes: 30,
                    reducedMinutes: 20,
                    minimumMinutes: 10,
                    targetOccurrencesPerWeek: 4,
                    lifeArea: area,
                    createdAt: SelfTest.now.addingTimeInterval(-86_400)
                ))
            }
            try context.save()
            areaID = area.id
            projectID = SelfTest.projectID
            routineID = SelfTest.routineID
        }

        func context() -> ModelContext {
            let value = ModelContext(persistence.container)
            value.autosaveEnabled = false
            return value
        }
    }

    private enum SelfTest {
        static let now = Phase8CA2PlanningDirectionDomainGateTests.now
        static let horizon = Phase8CA2PlanningDirectionDomainGateTests.horizon
        static let areaID = Phase8CA2PlanningDirectionDomainGateTests.areaID
        static let projectID = Phase8CA2PlanningDirectionDomainGateTests.projectID
        static let routineID = Phase8CA2PlanningDirectionDomainGateTests.routineID
    }
}
