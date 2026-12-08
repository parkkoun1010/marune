import Foundation
import Testing
@testable import Marune

/// The snapshot planning reads: Thursday 2026-11-05 09:00, Asia/Seoul, the rest of that Monday week.
private enum LevelFixture {
    static let calendar = PersonalMVPJourney.calendar
    static let now = PersonalMVPJourney.date(day: 5, hour: 9)
    static let week = DateInterval(
        start: PersonalMVPJourney.date(day: 2, hour: 0),
        end: PersonalMVPJourney.date(day: 9, hour: 0)
    )
    static let routineID = UUID(uuidString: "5B000000-0000-4000-8000-000000000001")!
    static let areaID = UUID(uuidString: "5B000000-0000-4000-8000-0000000000A1")!

    static func routine(
        pace: PaceState = .maintenance,
        target: Int = 3,
        id: UUID = routineID
    ) -> PlanningSnapshotRoutine {
        PlanningSnapshotRoutine(
            id: id,
            pace: pace,
            normalMinutes: 60,
            reducedMinutes: 60,
            minimumMinutes: 60,
            targetOccurrencesPerWeek: target,
            sortOrder: 0,
            lifeAreaID: areaID,
            activityCategoryID: nil,
            createdAt: now.addingTimeInterval(-30 * 86_400)
        )
    }

    static func snapshot(
        routines: [PlanningSnapshotRoutine],
        intents: [ConfirmedCommitmentIntent] = []
    ) -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: now,
            horizon: DateInterval(start: PersonalMVPJourney.date(day: 5, hour: 0), end: week.end),
            revision: PlanningRevision(rawValue: "level-fixture"),
            lifeAreas: [PlanningSnapshotLifeArea(id: areaID, sortOrder: 0)],
            projects: [],
            projectSteps: [],
            routines: routines,
            scheduledBlocks: [],
            executions: [],
            externalEvents: [],
            intentInputs: intents
        )
    }

    static func intent(
        _ source: CommitmentSource = .routine(routineID: routineID),
        strength: CommitmentStrength = .intended,
        role: CommitmentRole,
        target: AllocationTargetIntent,
        thisWeek: Bool = false
    ) throws -> ConfirmedCommitmentIntent {
        try ConfirmedCommitmentIntent(
            commitmentSource: source,
            policy: CommitmentPolicy(
                strength: strength, role: role, horizon: .weekly, allocationTarget: target
            ),
            intentSource: thisWeek ? .horizonOverride : .explicitPersistent,
            scope: thisWeek ? .horizonOverride(week) : .persistent
        )
    }

    static func band(_ minimum: Int, _ desired: Int) throws -> AllocationTargetIntent {
        .band(try AllocationTargetBand(
            minimum: .occurrences(minimum), desired: .occurrences(desired)
        ))
    }

    static func commitment(
        _ snapshot: PlanningSnapshot,
        routine: UUID = routineID
    ) throws -> ResolvedCommitment? {
        try CommitmentResolver(calendar: calendar).resolve(snapshot: snapshot).first {
            $0.source == .routine(routineID: routine)
        }
    }
}

/// What planning makes of a routine's level and amount (step 1 S2): its pace, unless a goal of its
/// own says otherwise, and always its own weekly target as the amount.
@Suite("A routine's level and amount in the plan")
struct RoutineLevelCommitmentTests {
    private typealias Fixture = LevelFixture

    @Test("A routine's pace is its level: 집중 and 유지, and 쉬는 중 plans nothing")
    func paceIsTheLevel() throws {
        let focus = try #require(try Fixture.commitment(Fixture.snapshot(routines: [
            Fixture.routine(pace: .frontline),
        ])))
        #expect(focus.policy.strength == .intended)
        #expect(focus.policy.role == .focus)
        #expect(focus.policy.allocationTarget == .desired(try .occurrences(3)))

        let maintain = try #require(try Fixture.commitment(Fixture.snapshot(routines: [
            Fixture.routine(pace: .maintenance),
        ])))
        #expect(maintain.policy.role == .maintain)

        #expect(try Fixture.commitment(Fixture.snapshot(routines: [
            Fixture.routine(pace: .dormant),
        ])) == nil)
    }

    @Test("A First Run 계속 goal sets the level, and the amount is the routine's own weekly target")
    func aDefaultGoalSetsTheLevelNotTheAmount() throws {
        let commitment = try #require(try Fixture.commitment(Fixture.snapshot(
            routines: [Fixture.routine(pace: .maintenance, target: 3)],
            intents: [try Fixture.intent(role: .focus, target: .desired(try .occurrences(4)))]
        )))

        #expect(commitment.policy.role == .focus)
        #expect(commitment.policy.allocationTarget == .desired(try .occurrences(3)))
    }

    @Test("A + 루틴 최소 stays when the weekly target goes from 3 to 5, and a smaller target clamps it")
    func aMinimumStaysWithTheTarget() throws {
        let raised = try #require(try Fixture.commitment(Fixture.snapshot(
            routines: [Fixture.routine(target: 5)],
            intents: [try Fixture.intent(role: .unspecified, target: Fixture.band(2, 3))]
        )))
        #expect(raised.policy.role == .maintain)
        #expect(raised.policy.allocationTarget == (try Fixture.band(2, 5)))

        let lowered = try #require(try Fixture.commitment(Fixture.snapshot(
            routines: [Fixture.routine(target: 3)],
            intents: [try Fixture.intent(role: .unspecified, target: Fixture.band(4, 5))]
        )))
        #expect(lowered.policy.allocationTarget == (try Fixture.band(3, 3)))
    }

    @Test("A 카테고리 goal does not change a routine's level")
    func aCategoryGoalLeavesTheRoutine() throws {
        let commitment = try #require(try Fixture.commitment(Fixture.snapshot(
            routines: [Fixture.routine(pace: .maintenance)],
            intents: [try Fixture.intent(
                .lifeArea(lifeAreaID: Fixture.areaID), role: .focus, target: .none
            )]
        )))

        #expect(commitment.policy.role == .maintain)
        #expect(commitment.policy.allocationTarget == .desired(try .occurrences(3)))
    }

    @Test("This week's value wins over the default")
    func thisWeeksValueWins() throws {
        let countOnly = try #require(try Fixture.commitment(Fixture.snapshot(
            routines: [Fixture.routine(target: 3)],
            intents: [
                try Fixture.intent(role: .focus, target: .desired(try .occurrences(4))),
                try Fixture.intent(role: .unspecified, target: .desired(try .occurrences(2)), thisWeek: true),
            ]
        )))
        #expect(countOnly.policy.role == .focus)
        #expect(countOnly.policy.allocationTarget == .desired(try .occurrences(2)))

        let level = try #require(try Fixture.commitment(Fixture.snapshot(
            routines: [Fixture.routine(pace: .frontline, target: 3)],
            intents: [try Fixture.intent(
                strength: .optional, role: .maintain, target: .desired(try .occurrences(2)), thisWeek: true
            )]
        )))
        #expect(level.policy.strength == .optional)
        #expect(level.policy.allocationTarget == .desired(try .occurrences(2)))
    }

    @Test("This week's 0 plans nothing for the routine")
    func zeroThisWeekPlansNothing() throws {
        let snapshot = Fixture.snapshot(
            routines: [Fixture.routine(target: 3)],
            intents: [try Fixture.intent(role: .unspecified, target: .desired(try .occurrences(0)), thisWeek: true)]
        )
        let commitments = try CommitmentResolver(calendar: Fixture.calendar).resolve(snapshot: snapshot)

        let graph = try WorkGraphResolver(calendar: Fixture.calendar).resolve(
            snapshot: snapshot, commitments: commitments
        )
        #expect(graph.items.isEmpty)
    }
}

/// Reflect's goal for a routine this week is what planning reads: its own weekly target, with the
/// 최소 of its default (step 1 S2).
@Suite("Reflect's routine goal for this week")
struct RoutineLevelReflectTargetTests {
    private typealias Fixture = LevelFixture

    private func target(
        defaultRow: ConfirmedCommitmentIntent,
        routineTarget: Int
    ) throws -> ReviewTargetEvidence {
        let longAgo = Fixture.now.addingTimeInterval(-30 * 86_400)
        let period = try ReviewPeriodResolver(calendar: Fixture.calendar)
            .resolve(.currentWeekToDate, asOf: Fixture.now)
        return ReviewTargetResolver().resolve(
            source: .routine(Fixture.routineID),
            period: period,
            selection: .currentWeekToDate,
            asOf: Fixture.now,
            intents: [ReviewPersistedIntentSnapshot(
                id: UUID(), intent: defaultRow, confirmedAt: longAgo, createdAt: longAgo, updatedAt: longAgo
            )],
            metadata: ReviewSourceMetadata(
                source: .routine(Fixture.routineID), displayTitle: "운동",
                createdAt: longAgo, updatedAt: longAgo, lifecycle: .eligible,
                currentDuration: try PlanningDuration(minutes: 60),
                routineTargetOccurrences: routineTarget
            )
        )
    }

    @Test("This week's goal is the routine's own weekly target, not a First Run 계속 count")
    func theOwnTargetIsTheGoal() throws {
        let evidence = try target(
            defaultRow: try Fixture.intent(role: .focus, target: .desired(try .occurrences(4))),
            routineTarget: 5
        )

        guard case .exact(let goal, _) = evidence else {
            Issue.record("Expected a goal, got \(evidence)")
            return
        }
        #expect(goal == .desired(try .occurrences(5)))
    }

    @Test("This week's goal keeps the 최소 of the default, clamped to the target")
    func theMinimumStays() throws {
        let evidence = try target(
            defaultRow: try Fixture.intent(role: .unspecified, target: Fixture.band(4, 5)),
            routineTarget: 3
        )

        guard case .exact(let goal, _) = evidence else {
            Issue.record("Expected a goal, got \(evidence)")
            return
        }
        #expect(goal == (try Fixture.band(3, 3)))
    }
}

/// The one reader of each item's level and amount for the week (step 1 S2: routines and projects).
@Suite("Weekly level resolver")
struct WeeklyLevelResolverTests {
    private typealias Fixture = LevelFixture
    private let projectID = UUID(uuidString: "5B000000-0000-4000-8000-0000000000B1")!

    private func levels(
        routines: [WeeklyLevelInput.Routine] = [],
        projects: [WeeklyLevelInput.Project] = [],
        intents: [ConfirmedCommitmentIntent] = []
    ) throws -> [CommitmentSource: ItemWeekLevel] {
        let values = try WeeklyLevelResolver().resolve(WeeklyLevelInput(
            week: Fixture.week,
            now: Fixture.now,
            routines: routines,
            projects: projects,
            intents: intents
        ))
        return Dictionary(uniqueKeysWithValues: values.map { ($0.source, $0) })
    }

    private func routine(_ pace: PaceState, target: Int = 3) -> WeeklyLevelInput.Routine {
        WeeklyLevelInput.Routine(id: Fixture.routineID, pace: pace, targetOccurrencesPerWeek: target)
    }

    private var source: CommitmentSource { .routine(routineID: Fixture.routineID) }

    @Test("A routine's pace is its default level", arguments: [
        (PaceState.frontline, PlanningLevel.focus),
        (.maintenance, .maintain),
        (.dormant, .rest),
    ])
    func paceIsTheDefault(pace: PaceState, level: PlanningLevel) throws {
        let value = try #require(try levels(routines: [routine(pace)])[source])

        #expect(value.level == level)
        #expect(value.amount == 3)
        #expect(value.minimum == nil)
        #expect(value.origin == .itemField)
    }

    @Test("A First Run 계속 row is the default level, and the amount stays the routine's weekly target")
    func aDefaultRowSetsTheLevel() throws {
        let value = try #require(try levels(
            routines: [routine(.maintenance, target: 3)],
            intents: [try Fixture.intent(role: .focus, target: .desired(try .occurrences(4)))]
        )[source])

        #expect(value.level == .focus)
        #expect(value.amount == 3)
        #expect(value.origin == .itemDefault)
    }

    @Test("A + 루틴 최소 stays when the weekly target goes from 3 to 5, and is clamped when above it")
    func theMinimumFollowsTheTarget() throws {
        let raised = try #require(try levels(
            routines: [routine(.maintenance, target: 5)],
            intents: [try Fixture.intent(role: .unspecified, target: Fixture.band(2, 3))]
        )[source])
        #expect(raised.level == .maintain)
        #expect(raised.amount == 5)
        #expect(raised.minimum == 2)

        let lowered = try #require(try levels(
            routines: [routine(.maintenance, target: 3)],
            intents: [try Fixture.intent(role: .unspecified, target: Fixture.band(4, 5))]
        )[source])
        #expect(lowered.amount == 3)
        #expect(lowered.minimum == 3)
    }

    @Test("A 카테고리 goal does not change a routine's level")
    func aCategoryGoalIsNotTheRoutinesLevel() throws {
        let value = try #require(try levels(
            routines: [routine(.maintenance)],
            intents: [try Fixture.intent(.lifeArea(lifeAreaID: Fixture.areaID), role: .focus, target: .none)]
        )[source])

        #expect(value.level == .maintain)
        #expect(value.origin == .itemField)
    }

    @Test("This week's row wins, and 0 this week is 쉼")
    func thisWeeksRowWins() throws {
        let level = try #require(try levels(
            routines: [routine(.frontline)],
            intents: [try Fixture.intent(
                strength: .optional, role: .maintain, target: .desired(try .occurrences(2)), thisWeek: true
            )]
        )[source])
        #expect(level.level == .optional)
        #expect(level.amount == 2)
        #expect(level.origin == .thisWeek)
        #expect(level.defaultLevel == .focus)

        let resting = try #require(try levels(
            routines: [routine(.frontline)],
            intents: [try Fixture.intent(role: .unspecified, target: .desired(try .occurrences(0)), thisWeek: true)]
        )[source])
        #expect(resting.level == .rest)
        #expect(resting.amount == 0)
        #expect(resting.defaultLevel == .focus)
    }

    @Test("A project's 분류 is its default level, and a row of its own wins")
    func projectLevels() throws {
        let project: CommitmentSource = .project(projectID: projectID)
        for (classification, level) in [
            (ProjectClassification.focus, PlanningLevel.focus), (.maintenance, .maintain), (.onHold, .rest),
        ] {
            let value = try #require(try levels(projects: [
                WeeklyLevelInput.Project(id: projectID, classification: classification),
            ])[project])
            #expect(value.level == level, "\(classification)")
            #expect(value.amount == nil)
        }

        let required = try #require(try levels(
            projects: [WeeklyLevelInput.Project(id: projectID, classification: .maintenance)],
            intents: [
                try Fixture.intent(project, strength: .required, role: .focus, target: .none),
                try Fixture.intent(.lifeArea(lifeAreaID: Fixture.areaID), strength: .optional, role: .maintain, target: .none),
            ]
        )[project])
        #expect(required.level == .required)
        #expect(required.origin == .itemDefault)
    }

    @Test("Each level is one strength and role, and 쉼 is none")
    func levelPolicies() {
        #expect(PlanningLevel.required.commitment == CommitmentLevelPolicy(strength: .required, role: .focus))
        #expect(PlanningLevel.focus.commitment == CommitmentLevelPolicy(strength: .intended, role: .focus))
        #expect(PlanningLevel.maintain.commitment == CommitmentLevelPolicy(strength: .intended, role: .maintain))
        #expect(PlanningLevel.optional.commitment == CommitmentLevelPolicy(strength: .optional, role: .maintain))
        #expect(PlanningLevel.rest.commitment == nil)
        #expect(PlanningLevel(strength: .required, role: .maintain) == .required)
        #expect(PlanningLevel(strength: .optional, role: .focus) == .optional)
        #expect(PlanningLevel(strength: .intended, role: .unspecified) == nil)
    }
}
