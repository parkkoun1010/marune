import Foundation

protocol PlanningOrchestrating: Sendable {
    func plan(request: PlanningRequest) async throws -> PlanningOutcome
}

/// Phase 6G read-side only. It preserves every lower-layer boundary and has no
/// persistence handle or write API.
struct PlanningOrchestrator: PlanningOrchestrating, Sendable {
    private let contextBuilder: any PlanningContextBuilding
    private let pipeline: any PlanningFromContextPlanning

    init(
        contextBuilder: any PlanningContextBuilding,
        allocationEngine: any AllocationPolicyEvaluating = AllocationPolicyEngine(),
        placementEngine: any SchedulePlacementEngineProtocol = SchedulePlacementEngine(),
        simulator: any ProposalSimulating = ProposalSimulator(),
        validator: any ProposalValidating = ProposalValidator(),
        proposalBuilder: any PlanningProposalBuilding = PlanningProposalBuilder(),
        ranker: any ProposalRanking = ProposalRanker(),
        resolutionMapper: PlacementResolutionMapper = PlacementResolutionMapper()
    ) {
        self.contextBuilder = contextBuilder
        pipeline = PlanningFromContextPipeline(
            allocationEngine: allocationEngine,
            placementEngine: placementEngine,
            simulator: simulator,
            validator: validator,
            proposalBuilder: proposalBuilder,
            ranker: ranker,
            resolutionMapper: resolutionMapper
        )
    }

    init(
        contextBuilder: any PlanningContextBuilding,
        pipeline: any PlanningFromContextPlanning
    ) {
        self.contextBuilder = contextBuilder
        self.pipeline = pipeline
    }

    init(
        sourceReader: any PlanningSnapshotSourceReading,
        calendar: Calendar
    ) {
        self.init(contextBuilder: PlanningContextBuilder(
            sourceReader: sourceReader,
            calendar: calendar
        ))
    }

    func plan(request: PlanningRequest) async throws -> PlanningOutcome {
        let built = try await contextBuilder.build(request: request)
        return try plan(built: built)
    }

    /// Runs the mandatory post-build gates and pipeline over one already
    /// captured context so presentation and planning can share that read cycle.
    func plan(built: PlanningContextBuildResult) throws -> PlanningOutcome {
        if !built.lifeAreaRequirement.isEmpty {
            return .resolutionRequired([ResolutionOption(
                id: "provide-life-area",
                kind: .provideLifeArea,
                workItemIDs: built.lifeAreaRequirement.workItemIDs,
                projectIDs: built.lifeAreaRequirement.projectIDs,
                routineIDs: built.lifeAreaRequirement.routineIDs
            )])
        }
        if let request = built.context.workItemRequest,
           request.mode == .allocation,
           request.planningDuration == .zero {
            return .noAdditionalTime(try WorkItemPlanningNoAdditionalTime(
                request: request,
                revision: built.context.revision
            ))
        }
        return try pipeline.plan(context: built.context, scope: built.scope)
    }
}
