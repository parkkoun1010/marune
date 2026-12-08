protocol TimeStateEvaluating: Sendable {
    func evaluate(_ input: TimeStateEvaluationInput) throws -> PlanningTimeState
}

struct TimeStateEvaluator: TimeStateEvaluating, Sendable {
    private let pressureEvaluator = TemporalPressureEvaluator()
    private let sustainabilityEvaluator = SustainabilityEvaluator()
    private let alignmentEvaluator = AllocationAlignmentEvaluator()

    func evaluate(_ input: TimeStateEvaluationInput) throws -> PlanningTimeState {
        PlanningTimeState(
            temporalPressure: try pressureEvaluator.evaluate(
                snapshot: input.snapshot,
                commitments: input.commitments,
                workGraph: input.workGraph,
                resources: input.resources,
                demandEstimates: input.demandEstimates
            ),
            sustainabilityState: sustainabilityEvaluator.evaluate(
                snapshot: input.snapshot
            ),
            allocationAlignment: try alignmentEvaluator.evaluate(
                commitments: input.commitments
            )
        )
    }

    func makeContext(_ input: TimeStateEvaluationInput) throws -> PlanningContext {
        PlanningContext(
            revision: input.snapshot.revision,
            now: input.snapshot.capturedAt,
            horizon: input.snapshot.horizon,
            commitments: input.commitments.sorted { $0.id < $1.id },
            workGraph: input.workGraph,
            resources: input.resources,
            demandEstimates: input.demandEstimates.sorted { $0.workItemID < $1.workItemID },
            timeState: try evaluate(input),
            routinePeriodTargetEvidence: input.routinePeriodTargetEvidence,
            proposalCancellationReadModel: input.proposalCancellationReadModel,
            workItemRequest: input.workItemRequest,
            workItemRequestParentAggregate: input.workItemRequestParentAggregate
        )
    }
}
