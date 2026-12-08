import Foundation
import Testing
@testable import Marune

struct Phase6CDemandEstimatorTests {
    @Test("Nominal evidence with no history is preserved at low confidence")
    func nominalOnly() throws {
        let estimate = try projectEstimate(nominal: 120, actualMinutes: [])
        #expect(estimate.nominalDuration.minutes == 120)
        #expect(estimate.planningDuration.minutes == 120)
        #expect(estimate.confidence == .low)
        #expect(estimate.evidence == [
            .projectStepEstimate(
                stepID: Phase6BTestSupport.stepID,
                minutes: 120
            ),
        ])
    }

    @Test("MAR-ALLOC-008 repeated underestimation calibrates to exact median")
    func repeatedUnderestimate() throws {
        let estimate = try projectEstimate(
            nominal: 120,
            actualMinutes: [180, 192, 186]
        )
        #expect(estimate.nominalDuration.minutes == 120)
        #expect(estimate.planningDuration.minutes == 186)
        #expect(estimate.planningDuration > estimate.nominalDuration)
        #expect(estimate.confidence == .high)
        #expect(estimate.durationForTemporalPressure.minutes == 186)
        #expect(estimate.evidence.contains(
            .medianCalibration(sampleCount: 3, medianMinutes: 186)
        ))
    }

    @Test("Repeated overestimation may reduce planning demand without negative values")
    func repeatedOverestimate() throws {
        let estimate = try projectEstimate(
            nominal: 120,
            actualMinutes: [60, 66, 63]
        )
        #expect(estimate.planningDuration.minutes == 63)
        #expect(estimate.planningDuration < estimate.nominalDuration)
        #expect(estimate.confidence == .high)
    }

    @Test("Median calibration contains one extreme outlier deterministically")
    func outlierDefense() throws {
        let estimate = try projectEstimate(
            nominal: 120,
            actualMinutes: [118, 120, 10_000]
        )
        #expect(estimate.planningDuration.minutes == 120)
        #expect(estimate.confidence == .medium)
    }

    @Test("One or two samples provide evidence but do not overfit the estimate")
    func sparseHistory() throws {
        let one = try projectEstimate(nominal: 120, actualMinutes: [240])
        let two = try projectEstimate(nominal: 120, actualMinutes: [240, 300])
        #expect(one.planningDuration.minutes == 120)
        #expect(two.planningDuration.minutes == 120)
        #expect(one.confidence == .medium)
        #expect(two.confidence == .medium)
    }

    @Test("Unrelated execution history never calibrates another source")
    func unrelatedHistory() throws {
        let unrelatedStep = Phase6BTestSupport.id(
            "00000000-0000-0000-0000-000000000615"
        )
        let snapshot = projectSnapshot(
            nominal: 120,
            executions: executions(
                minutes: [300, 330, 360],
                projectStepID: unrelatedStep
            )
        )
        let estimate = try estimates(snapshot)[0]
        #expect(estimate.planningDuration.minutes == 120)
        #expect(estimate.confidence == .low)
    }

    @Test("Missing nominal duration is preserved for the typed allocation resolution")
    func missingNominal() throws {
        let snapshot = projectSnapshot(nominal: 0, executions: [])
        let graph = try workGraph(snapshot)
        #expect(try DemandEstimator().estimate(
            workGraph: graph,
            snapshot: snapshot,
            commitments: commitments(snapshot)
        ).isEmpty)
    }

    @Test("Partial or in-progress Project work requires remaining-work evidence")
    func remainingEstimateRequired() throws {
        let snapshot = projectSnapshot(
            status: .inProgress,
            nominal: 120,
            executions: [Phase6BTestSupport.execution(
                routineID: nil,
                projectStepID: Phase6BTestSupport.stepID,
                state: .partial,
                actualDurationSeconds: 3_600
            )]
        )
        let graph = try workGraph(snapshot)
        #expect(try DemandEstimator().estimate(
            workGraph: graph,
            snapshot: snapshot,
            commitments: commitments(snapshot)
        ).isEmpty)
    }

    /// Step 1 S3: the 남은 시간 the user confirmed for this week is the demand, as given.
    @Test("A task's 남은 시간 for this week is its demand, with no calibration")
    func confirmedRemainingIsTheDemand() throws {
        let remaining = try ConfirmedCommitmentIntent(
            commitmentSource: .workItem(workItemID: Phase6BTestSupport.stepID),
            policy: CommitmentPolicy(
                strength: .intended,
                role: .unspecified,
                horizon: .weekly,
                allocationTarget: .desired(.duration(try PlanningDuration(minutes: 120)))
            ),
            intentSource: .horizonOverride,
            scope: .horizonOverride(Phase6BTestSupport.horizon)
        )
        let base = projectSnapshot(
            status: .inProgress,
            nominal: 60,
            executions: executions(minutes: [30, 30, 30], projectStepID: Phase6BTestSupport.stepID)
        )
        let snapshot = Phase6BTestSupport.snapshot(
            source: .init(
                projects: base.projects,
                projectSteps: base.projectSteps,
                routines: [],
                scheduledBlocks: [],
                executions: base.executions,
                externalEvents: []
            ),
            intents: [remaining]
        )

        let estimate = try #require(try estimates(snapshot).first)

        #expect(estimate.planningDuration.minutes == 120)
        #expect(estimate.nominalDuration.minutes == 120)
        #expect(estimate.evidence == [.confirmedRemaining(workItemID: Phase6BTestSupport.stepID, minutes: 120)])
    }

    @Test("Routine occurrence demand uses normal duration and remains atomic")
    func routineDemand() throws {
        let snapshot = Phase6BTestSupport.snapshot(source: .init(
            projects: [],
            projectSteps: [],
            routines: [Phase6BTestSupport.routine(target: 2)],
            scheduledBlocks: [],
            executions: [],
            externalEvents: []
        ))
        let graph = try workGraph(snapshot)
        let values = try DemandEstimator().estimate(
            workGraph: graph,
            snapshot: snapshot,
            commitments: commitments(snapshot)
        )
        #expect(values.count == 2)
        #expect(values.allSatisfy { $0.nominalDuration.minutes == 30 })
        #expect(values.allSatisfy { $0.planningDuration.minutes == 30 })
        #expect(graph.items.allSatisfy { $0.divisibility == .atomic })
    }

    /// 2026-11-22: a Routine occurrence has one length, and the stored reduced and minimum
    /// lengths are not read for planning.
    @Test("A Routine occurrence has one length, whatever reduced and minimum lengths it stores")
    func routineHasOneLength() throws {
        let stored = try routineEstimate(normal: 60, reduced: 30, minimum: 15)

        #expect(stored.planningDuration.minutes == 60)
        #expect(stored.nominalDuration.minutes == 60)
        for (reduced, minimum) in [(60, 60), (60, 30), (30, 30), (45, 5)] {
            #expect(try routineEstimate(normal: 60, reduced: reduced, minimum: minimum) == stored)
        }
    }

    @Test("Calibration sets a Routine's one length below its stored reduced length")
    func calibrationSetsTheOneLength() throws {
        let value = try routineEstimate(
            normal: 30, reduced: 20, minimum: 10,
            executions: routineExecutions(minutes: [15, 15, 15])
        )

        #expect(value.planningDuration.minutes == 15)
    }

    @Test("A shortened completion never calibrates a Routine's normal length")
    func shortenedCompletionsDoNotCalibrate() throws {
        let value = try routineEstimate(
            normal: 60, reduced: 30, minimum: 15,
            executions: routineExecutions(minutes: [15, 15, 15], variant: .minimum)
                + routineExecutions(minutes: [30, 30, 30], variant: .reduced, firstID: 10)
        )

        #expect(value.planningDuration.minutes == 60)
        #expect(value.confidence == .low)
    }

    @Test("A completion at the normal length or with no recorded variant still calibrates")
    func normalCompletionsStillCalibrate() throws {
        let value = try routineEstimate(
            normal: 60, reduced: 30, minimum: 15,
            executions: routineExecutions(minutes: [45, 45], variant: .normal)
                + routineExecutions(minutes: [45], variant: nil, firstID: 10)
        )

        #expect(value.planningDuration.minutes == 45)
    }

    @Test("A required Routine has the same one length as any other")
    func requiredRoutineHasTheSameLength() throws {
        let snapshot = routineSnapshot(normal: 60, reduced: 30, minimum: 15)
        let intended = try commitments(snapshot)
        let required = intended.map { commitment in
            ResolvedCommitment(
                id: commitment.id,
                source: commitment.source,
                policy: CommitmentPolicy(
                    strength: .required,
                    role: commitment.policy.role,
                    horizon: commitment.policy.horizon,
                    allocationTarget: commitment.policy.allocationTarget
                ),
                intentSource: commitment.intentSource,
                coverage: commitment.coverage
            )
        }

        let values = try DemandEstimator().estimate(
            workGraph: workGraph(snapshot),
            snapshot: snapshot,
            commitments: required
        )

        #expect(!values.isEmpty)
        #expect(values.allSatisfy { $0.planningDuration.minutes == 60 })
        #expect(try values == DemandEstimator().estimate(
            workGraph: workGraph(snapshot),
            snapshot: snapshot,
            commitments: intended
        ))
    }

    @Test("History and input permutation preserve estimates and typed evidence")
    func deterministicPermutation() throws {
        let history = executions(
            minutes: [180, 192, 186],
            projectStepID: Phase6BTestSupport.stepID
        )
        let first = projectSnapshot(nominal: 120, executions: history)
        let second = projectSnapshot(
            nominal: 120,
            executions: Array(history.reversed())
        )
        #expect(try estimates(first) == estimates(second))
        #expect(try estimates(first) == estimates(first))
    }

    @Test("Phase 6C composition stops at graph, resources, and demand")
    func modelingBoundary() throws {
        let snapshot = projectSnapshot(nominal: 90, executions: [])
        let result = try PlanningModelingService(
            calendar: Phase6BTestSupport.calendar()
        ).model(snapshot: snapshot, commitments: commitments(snapshot))

        #expect(result.workGraph.items.count == 1)
        #expect(result.resourceModel.windows.isEmpty)
        #expect(result.demandEstimates.map(\.planningDuration.minutes) == [90])
        #expect(Set(Mirror(reflecting: result).children.compactMap(\.label)) == [
            "workGraph",
            "resourceModel",
            "demandEstimates",
        ])
    }

    private func routineSnapshot(
        normal: Int,
        reduced: Int,
        minimum: Int,
        executions: [PlanningSnapshotExecution] = []
    ) -> PlanningSnapshot {
        Phase6BTestSupport.snapshot(source: .init(
            projects: [],
            projectSteps: [],
            routines: [Phase6BTestSupport.routine(
                target: 1,
                normalMinutes: normal,
                reducedMinutes: reduced,
                minimumMinutes: minimum
            )],
            scheduledBlocks: [],
            executions: executions,
            externalEvents: []
        ))
    }

    private func routineEstimate(
        normal: Int,
        reduced: Int,
        minimum: Int,
        executions: [PlanningSnapshotExecution] = []
    ) throws -> DemandEstimate {
        let snapshot = routineSnapshot(
            normal: normal,
            reduced: reduced,
            minimum: minimum,
            executions: executions
        )
        return try #require(DemandEstimator().estimate(
            workGraph: workGraph(snapshot),
            snapshot: snapshot,
            commitments: commitments(snapshot)
        ).first)
    }

    private func routineExecutions(
        minutes: [Int],
        variant: RoutineDurationVariant? = nil,
        firstID: Int = 1
    ) -> [PlanningSnapshotExecution] {
        minutes.enumerated().map { index, minutes in
            Phase6BTestSupport.execution(
                id: UUID(uuid: (
                    0, 0, 0, 0, 0, 0, 0, 0,
                    0, 0, 0, 0, 0, 0, 2, UInt8(firstID + index)
                )),
                // Two weeks back, so it calibrates without covering this week's target.
                actualStart: Phase6BTestSupport.now.addingTimeInterval(-86_400 * 14),
                actualDurationSeconds: minutes * 60,
                durationVariant: variant
            )
        }
    }

    private func projectEstimate(
        nominal: Int,
        actualMinutes: [Int]
    ) throws -> DemandEstimate {
        let snapshot = projectSnapshot(
            nominal: nominal,
            executions: executions(
                minutes: actualMinutes,
                projectStepID: Phase6BTestSupport.stepID
            )
        )
        return try estimates(snapshot)[0]
    }

    private func estimates(
        _ snapshot: PlanningSnapshot
    ) throws -> [DemandEstimate] {
        try DemandEstimator().estimate(
            workGraph: projectDemandGraph(snapshot),
            snapshot: snapshot,
            commitments: commitments(snapshot)
        )
    }

    private func projectDemandGraph(
        _ snapshot: PlanningSnapshot
    ) throws -> WorkGraph {
        let commitment = try #require(commitments(snapshot).first {
            if case .project = $0.source { return true }
            return false
        })
        let step = try #require(snapshot.projectSteps.first)
        let project = try #require(snapshot.projects.first)
        return try WorkGraph(items: [PlanningWorkItem(
            id: WorkItemID(
                rawValue: "project-step:\(step.id.uuidString.lowercased())"
            ),
            commitmentID: commitment.id,
            source: .projectStep(projectID: project.id, stepID: step.id),
            kind: .normal,
            dependencies: [],
            divisibility: .atomic,
            executionConstraint: project.deadline.map {
                .mustFinishBy($0)
            } ?? .unconstrained
        )])
    }

    private func workGraph(_ snapshot: PlanningSnapshot) throws -> WorkGraph {
        try WorkGraphResolver(calendar: Phase6BTestSupport.calendar()).resolve(
            snapshot: snapshot,
            commitments: commitments(snapshot)
        )
    }

    private func commitments(
        _ snapshot: PlanningSnapshot
    ) throws -> [ResolvedCommitment] {
        try CommitmentResolver(calendar: Phase6BTestSupport.calendar())
            .resolve(snapshot: snapshot)
    }

    private func projectSnapshot(
        status: WorkItemStatus = .notStarted,
        nominal: Int,
        executions: [PlanningSnapshotExecution]
    ) -> PlanningSnapshot {
        Phase6BTestSupport.snapshot(source: .init(
            projects: [Phase6BTestSupport.project()],
            projectSteps: [Phase6BTestSupport.step(
                status: status,
                estimatedMinutes: nominal
            )],
            routines: [],
            scheduledBlocks: [],
            executions: executions,
            externalEvents: []
        ))
    }

    private func executions(
        minutes: [Int],
        projectStepID: UUID
    ) -> [PlanningSnapshotExecution] {
        minutes.enumerated().map { index, minutes in
            Phase6BTestSupport.execution(
                id: UUID(uuid: (
                    0, 0, 0, 0, 0, 0, 0, 0,
                    0, 0, 0, 0, 0, 0, 1, UInt8(index + 1)
                )),
                routineID: nil,
                projectStepID: projectStepID,
                actualDurationSeconds: minutes * 60
            )
        }
    }
}
