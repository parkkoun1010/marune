import Foundation

protocol ExecutionFeedbackEvaluating: Sendable {
    func evaluate(
        request: ExecutionFeedbackRequest
    ) async throws -> ExecutionFeedbackEvaluation
}

/// App-active composition only. Every domain decision remains owned by its
/// Phase 7B, 7C, 7D, or Phase 6 source service.
struct ExecutionFeedbackPipeline: ExecutionFeedbackEvaluating, Sendable {
    private let contextBuilder: any PlanningContextBuilding
    private let observer: any PlanExecutionObserving
    private let planHealthEvaluator: any CurrentPlanHealthEvaluating
    private let replanNeedEvaluator: any ReplanNeedEvaluating
    private let adaptiveReplanner: any AdaptiveReplanning

    init(
        contextBuilder: any PlanningContextBuilding,
        observer: any PlanExecutionObserving = PlanExecutionObserver(),
        planHealthEvaluator: any CurrentPlanHealthEvaluating = CurrentPlanHealthEvaluator(),
        replanNeedEvaluator: any ReplanNeedEvaluating = ReplanNeedEvaluator(),
        adaptiveReplanner: (any AdaptiveReplanning)? = nil
    ) {
        self.contextBuilder = contextBuilder
        self.observer = observer
        self.planHealthEvaluator = planHealthEvaluator
        self.replanNeedEvaluator = replanNeedEvaluator
        self.adaptiveReplanner = adaptiveReplanner ?? AdaptiveReplanner(
            contextBuilder: contextBuilder
        )
    }

    func evaluate(
        request: ExecutionFeedbackRequest
    ) async throws -> ExecutionFeedbackEvaluation {
        let built = try await contextBuilder.build(request: request.planningRequest)
        let observations = try observer.observe(
            snapshot: built.snapshot,
            asOf: built.scope.referenceNow
        )
        let health = try planHealthEvaluator.evaluate(
            snapshot: built.snapshot,
            context: built.context,
            observations: observations,
            asOf: built.scope.referenceNow
        )
        let assessment = try replanNeedEvaluator.evaluate(
            context: built.context,
            observations: observations,
            planHealth: health,
            scope: built.scope,
            asOf: built.scope.referenceNow
        )
        let adaptive = try await adaptiveReplanner.replan(
            assessment: assessment,
            request: AdaptiveReplanRequest(scope: built.scope)
        )
        guard adaptive.assessment == assessment else {
            throw PlanningError.inconsistentSnapshot("feedbackAssessmentMismatch")
        }
        return ExecutionFeedbackEvaluation(
            build: built,
            observations: observations,
            planHealth: health,
            assessment: assessment,
            adaptiveResult: adaptive
        )
    }
}
