import Foundation
import Testing
@testable import Marune

struct Phase6BPlanningSnapshotAndRevisionTests {
    @Test("Current revision canonicalization is v4 while historical v3 remains supported")
    func revisionVersionCompatibility() {
        #expect(PlanningRevisionGenerator.version == "planning-snapshot-v4")
        #expect(PlanningRevisionGenerator.supportedVersions.contains(
            "planning-snapshot-v3"
        ))
    }

    @Test("Empty Reality creates an immutable empty snapshot")
    func emptySnapshot() async throws {
        let reader = Phase6BSnapshotReader(source: .init(
            projects: [],
            projectSteps: [],
            routines: [],
            scheduledBlocks: [],
            executions: [],
            externalEvents: []
        ))
        let snapshot = try await service(reader).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon
        )

        #expect(snapshot.projects.isEmpty)
        #expect(snapshot.routines.isEmpty)
        #expect(snapshot.scheduledBlocks.isEmpty)
        #expect(await reader.readCount == 1)
        requireSendable(PlanningSnapshot.self)
        requireSendable(PlanningSnapshotSource.self)
    }

    @Test("Mixed Reality is canonical and repeated reads are semantically equal")
    func mixedCanonicalSnapshot() async throws {
        let secondProjectID = Phase6BTestSupport.id("00000000-0000-0000-0000-000000000611")
        let secondStepID = Phase6BTestSupport.id("00000000-0000-0000-0000-000000000612")
        let source = Phase6BTestSupport.source(
            projects: [
                Phase6BTestSupport.project(id: secondProjectID, sortOrder: 2),
                Phase6BTestSupport.project(sortOrder: 1)
            ],
            steps: [
                Phase6BTestSupport.step(id: secondStepID, projectID: secondProjectID, sortOrder: 2),
                Phase6BTestSupport.step(sortOrder: 1)
            ]
        )
        let reader = Phase6BSnapshotReader(source: source)
        let first = try await service(reader).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon
        )
        let second = try await service(reader).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon
        )

        #expect(first == second)
        #expect(first.projects.map(\.id) == [Phase6BTestSupport.projectID, secondProjectID])
        #expect(first.projectSteps.map(\.id) == [Phase6BTestSupport.stepID, secondStepID])
    }

    @Test("Canonical revision ignores input record order")
    func revisionOrderingIndependent() async throws {
        let secondRoutineID = Phase6BTestSupport.id("00000000-0000-0000-0000-000000000613")
        let firstSource = Phase6BTestSupport.source(routines: [
            Phase6BTestSupport.routine(),
            Phase6BTestSupport.routine(id: secondRoutineID, sortOrder: 1)
        ])
        let secondSource = Phase6BTestSupport.source(routines: firstSource.routines.reversed())

        let first = try await service(Phase6BSnapshotReader(source: firstSource)).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon
        )
        let second = try await service(Phase6BSnapshotReader(source: secondSource)).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon
        )

        #expect(first.revision == second.revision)
        #expect(first == second)
    }

    @Test("Deadline mutation invalidates the planning revision")
    func deadlineMutation() async throws {
        let baseline = Phase6BTestSupport.source()
        let changed = Phase6BTestSupport.source(projects: [
            Phase6BTestSupport.project(deadline: Phase6BTestSupport.horizon.end.addingTimeInterval(60))
        ])
        try await expectDifferentRevisions(baseline, changed)
    }

    @Test("Project-linked WorkItem deadline mutation invalidates the planning revision")
    func workItemDeadlineMutation() async throws {
        let baseline = Phase6BTestSupport.source()
        let changed = Phase6BTestSupport.source(steps: [
            Phase6BTestSupport.step(deadline: .exactDateTime(
                Phase6BTestSupport.horizon.end.addingTimeInterval(-60)
            ))
        ])
        try await expectDifferentRevisions(baseline, changed)
    }

    @Test("Malformed linked WorkItem deadline fails before planning")
    func malformedLinkedWorkItemDeadlineFailsClosed() async {
        let malformed = WorkItemDeadline(
            kind: .exactDateTime,
            localDateKey: nil,
            timeZoneIdentifier: nil,
            exactDate: nil
        )
        let source = Phase6BTestSupport.source(steps: [
            Phase6BTestSupport.step(deadline: malformed),
        ])

        await #expect(throws: PlanningError.self) {
            try await service(Phase6BSnapshotReader(source: source)).makeSnapshot(
                now: Phase6BTestSupport.now,
                horizon: Phase6BTestSupport.horizon
            )
        }
    }

    @Test("Routine target mutation invalidates the planning revision")
    func routineTargetMutation() async throws {
        try await expectDifferentRevisions(
            Phase6BTestSupport.source(),
            Phase6BTestSupport.source(routines: [Phase6BTestSupport.routine(target: 4)])
        )
    }

    @Test("Active LifeArea membership invalidates the planning revision")
    func activeLifeAreaMembershipMutation() async throws {
        let area = PlanningSnapshotLifeArea(
            id: Phase6BTestSupport.id("00000000-0000-0000-0000-000000000620"),
            sortOrder: 0
        )
        try await expectDifferentRevisions(
            PlanningSnapshotSource(
                lifeAreas: [area],
                projects: [],
                projectSteps: [],
                routines: [],
                scheduledBlocks: [],
                executions: [],
                externalEvents: []
            ),
            PlanningSnapshotSource(
                lifeAreas: [],
                projects: [],
                projectSteps: [],
                routines: [],
                scheduledBlocks: [],
                executions: [],
                externalEvents: []
            )
        )
    }

    @Test("Active ActivityCategory ownership invalidates the planning revision")
    func activityCategoryOwnershipMutation() async throws {
        let firstAreaID = Phase6BTestSupport.id(
            "00000000-0000-0000-0000-000000000621"
        )
        let secondAreaID = Phase6BTestSupport.id(
            "00000000-0000-0000-0000-000000000622"
        )
        let categoryID = Phase6BTestSupport.id(
            "00000000-0000-0000-0000-000000000623"
        )
        let areas = [
            PlanningSnapshotLifeArea(id: firstAreaID, sortOrder: 0),
            PlanningSnapshotLifeArea(id: secondAreaID, sortOrder: 1),
        ]
        try await expectDifferentRevisions(
            PlanningSnapshotSource(
                lifeAreas: areas,
                activityCategories: [PlanningSnapshotActivityCategory(
                    id: categoryID,
                    lifeAreaID: firstAreaID
                )],
                projects: [],
                projectSteps: [],
                routines: [],
                scheduledBlocks: [],
                executions: [],
                externalEvents: []
            ),
            PlanningSnapshotSource(
                lifeAreas: areas,
                activityCategories: [PlanningSnapshotActivityCategory(
                    id: categoryID,
                    lifeAreaID: secondAreaID
                )],
                projects: [],
                projectSteps: [],
                routines: [],
                scheduledBlocks: [],
                executions: [],
                externalEvents: []
            )
        )
    }

    @Test("ScheduledBlock movement invalidates the planning revision")
    func blockMutation() async throws {
        try await expectDifferentRevisions(
            Phase6BTestSupport.source(),
            Phase6BTestSupport.source(blocks: [
                Phase6BTestSupport.block(start: Phase6BTestSupport.now.addingTimeInterval(7_200))
            ])
        )
    }

    @Test("Relevant execution mutation invalidates the planning revision")
    func executionMutation() async throws {
        try await expectDifferentRevisions(
            Phase6BTestSupport.source(),
            Phase6BTestSupport.source(executions: [
                Phase6BTestSupport.execution(actualDurationSeconds: 3_601)
            ])
        )
    }

    @Test("Relevant external event mutation invalidates the planning revision")
    func externalEventMutation() async throws {
        try await expectDifferentRevisions(
            Phase6BTestSupport.source(),
            Phase6BTestSupport.source(externalEvents: [
                Phase6BTestSupport.externalEvent(hash: "accepted-v2")
            ])
        )
    }

    @Test("Confirmed intent changes revision while unconfirmed interpretation cannot enter it")
    func intentBoundary() async throws {
        let source = Phase6BTestSupport.source(
            projects: [], steps: [], routines: [], blocks: [], executions: [], externalEvents: []
        )
        let confirmed = try Phase6BTestSupport.intent(
            source: .explicit(sourceID: Phase6BTestSupport.explicitID),
            target: .desired(try .occurrences(2))
        )
        let baseline = try await service(Phase6BSnapshotReader(source: source)).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon
        )
        let unconfirmed = try await service(Phase6BSnapshotReader(source: source)).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon,
            intentEvidence: [.unconfirmedInterpretation(
                commitmentSource: .explicit(sourceID: Phase6BTestSupport.explicitID)
            )]
        )
        let withConfirmed = try await service(Phase6BSnapshotReader(source: source)).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon,
            intentEvidence: [.confirmed(confirmed)]
        )

        #expect(unconfirmed.intentInputs.isEmpty)
        #expect(unconfirmed.revision == baseline.revision)
        #expect(withConfirmed.intentInputs == [confirmed])
        #expect(withConfirmed.revision != baseline.revision)
    }

    @Test("Conflicting same-precedence intents remain canonical under permutation")
    func conflictingIntentPermutation() async throws {
        let source = Phase6BTestSupport.source(
            projects: [], steps: [], routines: [], blocks: [], executions: [], externalEvents: []
        )
        let commitmentSource = CommitmentSource.explicit(
            sourceID: Phase6BTestSupport.explicitID
        )
        let firstIntent = try Phase6BTestSupport.intent(
            source: commitmentSource,
            target: .desired(try .occurrences(2))
        )
        let secondIntent = try Phase6BTestSupport.intent(
            source: commitmentSource,
            target: .desired(try .occurrences(3))
        )
        let first = try await service(Phase6BSnapshotReader(source: source)).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon,
            intentEvidence: [.confirmed(firstIntent), .confirmed(secondIntent)]
        )
        let second = try await service(Phase6BSnapshotReader(source: source)).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon,
            intentEvidence: [.confirmed(secondIntent), .confirmed(firstIntent)]
        )

        #expect(first == second)
        #expect(first.revision == second.revision)
    }

    @Test("Snapshot request must contain referenceNow in a non-empty horizon")
    func invalidHorizon() async {
        let reader = Phase6BSnapshotReader(source: Phase6BTestSupport.source())
        let invalid = DateInterval(
            start: Phase6BTestSupport.now.addingTimeInterval(1),
            end: Phase6BTestSupport.now.addingTimeInterval(60)
        )
        await #expect(throws: PlanningError.invalidSnapshotHorizon) {
            try await service(reader).makeSnapshot(
                now: Phase6BTestSupport.now,
                horizon: invalid
            )
        }
    }

    private func expectDifferentRevisions(
        _ firstSource: PlanningSnapshotSource,
        _ secondSource: PlanningSnapshotSource
    ) async throws {
        let first = try await service(Phase6BSnapshotReader(source: firstSource)).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon
        )
        let second = try await service(Phase6BSnapshotReader(source: secondSource)).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon
        )
        #expect(first.revision != second.revision)
    }

    private func service(_ reader: Phase6BSnapshotReader) -> PlanningSnapshotService {
        PlanningSnapshotService(
            sourceReader: reader,
            calendar: Phase6BTestSupport.calendar()
        )
    }
}
