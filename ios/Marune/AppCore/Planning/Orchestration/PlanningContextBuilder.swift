import Foundation

struct PlanningRequest: Equatable, Hashable, Sendable {
    let now: Date
    let horizon: DateInterval
    let intentEvidence: [PlanningIntentEvidence]
    let entityLimit: Int
    let capacityAuthority: PlanningCapacityAuthority
    let workItemRequest: WorkItemPlanningRequest?

    init(
        now: Date,
        horizon: DateInterval,
        intentEvidence: [PlanningIntentEvidence] = [],
        entityLimit: Int = PlanningSnapshotReadRequest.defaultEntityLimit,
        capacityAuthority: PlanningCapacityAuthority = .explicitFactsOnly,
        workItemRequest: WorkItemPlanningRequest? = nil
    ) {
        self.now = now
        self.horizon = workItemRequest.map {
            DateInterval(
                start: min(now, $0.selectedPeriod.start),
                end: $0.selectedPeriod.end
            )
        } ?? horizon
        self.intentEvidence = intentEvidence
        self.entityLimit = entityLimit
        self.capacityAuthority = capacityAuthority
        self.workItemRequest = workItemRequest
    }
}

struct PlanningContextBuildResult: Equatable, Sendable {
    let scope: PlanningRevisionScope
    let snapshot: PlanningSnapshot
    let context: PlanningContext
    let persistenceRevision: PlanningRevision
    let lifeAreaRequirement: PlanningLifeAreaRequirement

    init(
        scope: PlanningRevisionScope,
        snapshot: PlanningSnapshot,
        context: PlanningContext,
        persistenceRevision: PlanningRevision? = nil,
        lifeAreaRequirement: PlanningLifeAreaRequirement? = nil
    ) {
        self.scope = scope
        self.snapshot = snapshot
        self.context = context
        self.persistenceRevision = persistenceRevision ?? context.revision
        self.lifeAreaRequirement = lifeAreaRequirement
            ?? PlanningLifeAreaRequirementEvaluator.evaluate(
                snapshot: snapshot,
                workGraph: context.workGraph
            )
    }
}

protocol PlanningContextBuilding: Sendable {
    func build(request: PlanningRequest) async throws -> PlanningContextBuildResult
    func build(scope: PlanningRevisionScope) async throws -> PlanningContextBuildResult
    func currentRevision(scope: PlanningRevisionScope) async throws -> PlanningRevision
}

extension PlanningContextBuilding {
    func currentRevision(scope: PlanningRevisionScope) async throws -> PlanningRevision {
        try await build(scope: scope).context.revision
    }
}

/// The only Phase 6G read-side composition up through PlanningContext. Each
/// lower-layer service remains the source of truth for its own semantics.
struct PlanningContextBuilder: PlanningContextBuilding, Sendable {
    private let snapshotService: PlanningSnapshotService
    private let persistenceSnapshotService: PlanningSnapshotService?
    private let calendar: Calendar

    init(
        sourceReader: any PlanningSnapshotSourceReading,
        persistenceSourceReader: (any PlanningSnapshotSourceReading)? = nil,
        calendar: Calendar
    ) {
        snapshotService = PlanningSnapshotService(
            sourceReader: sourceReader,
            calendar: calendar
        )
        persistenceSnapshotService = persistenceSourceReader.map {
            PlanningSnapshotService(sourceReader: $0, calendar: calendar)
        }
        self.calendar = calendar
    }

    func build(request: PlanningRequest) async throws -> PlanningContextBuildResult {
        let scope = try snapshotService.makeRevisionScope(
            now: request.now,
            horizon: request.horizon,
            intentEvidence: request.intentEvidence,
            entityLimit: request.entityLimit,
            capacityAuthority: request.capacityAuthority,
            workItemRequest: request.workItemRequest
        )
        return try await build(scope: scope)
    }

    func build(scope: PlanningRevisionScope) async throws -> PlanningContextBuildResult {
        if let request = scope.workItemRequest,
           request.mode == .allocation,
           request.existingCoverage == nil {
            let snapshot = try await snapshotService.makeSnapshot(scope: scope)
            let resolvedRequest = try request.resolvingExistingCoverage(in: snapshot)
            let resolvedScope = try PlanningRevisionScope(
                referenceNow: scope.referenceNow,
                horizon: scope.horizon,
                evidenceStart: scope.evidenceStart,
                entityLimit: scope.entityLimit,
                canonicalizationVersion: scope.canonicalizationVersion,
                capacityAuthority: scope.capacityAuthority,
                confirmedIntents: scope.confirmedIntents,
                workItemRequest: resolvedRequest
            )
            return try await build(scope: resolvedScope)
        }
        // Read the independently mutable local store first. A local mutation
        // between this read and the complete Reality read either changes the
        // complete revision or is rejected by the actor-owned final CAS.
        let persistenceRevision = try await persistenceSnapshotService?
            .makeSnapshot(scope: scope).revision
        let snapshot = try await snapshotService.makeSnapshot(scope: scope)
        if let request = scope.workItemRequest,
           request.mode == .allocation,
           request.existingCoverage != nil {
            let refreshed = try request.resolvingExistingCoverage(in: snapshot)
            guard refreshed.existingCoverage == request.existingCoverage else {
                throw PlanningError.inconsistentSnapshot("staleRequestCoverage")
            }
        }
        let commitments = try CommitmentResolver(calendar: calendar).resolve(
            snapshot: snapshot
        )
        let graph = try WorkGraphResolver(calendar: calendar).resolve(
            snapshot: snapshot,
            commitments: commitments
        )
        let explicitResources = try ResourceModelBuilder(calendar: calendar).build(from: snapshot)
        let resources = try CandidateTimeCapacityDeriver().derive(
            from: explicitResources,
            authority: scope.capacityAuthority
        )
        let baseRealityResources = try ResourceModelBuilder(calendar: calendar).build(
            from: PlanningSnapshot(
                capturedAt: snapshot.capturedAt,
                horizon: snapshot.horizon,
                revision: snapshot.revision,
                lifeAreas: snapshot.lifeAreas,
                activityCategories: snapshot.activityCategories,
                projects: snapshot.projects,
                projectSteps: snapshot.projectSteps,
                standaloneWorkItems: snapshot.standaloneWorkItems,
                routines: snapshot.routines,
                scheduledBlocks: [],
                executions: snapshot.executions,
                externalEvents: snapshot.externalEvents,
                recurringTimePatterns: snapshot.recurringTimePatterns,
                intentInputs: snapshot.intentInputs
            )
        )
        let estimates = try DemandEstimator().estimate(
            workGraph: graph,
            snapshot: snapshot,
            commitments: commitments
        )
        // Only candidate time gives a Routine real days to land on.
        let fitted = scope.capacityAuthority == .userRequestedCandidateTime
            ? try RoutineOccurrenceDayFit().fit(
                workGraph: graph,
                demandEstimates: estimates,
                resources: resources,
                now: snapshot.capturedAt
            )
            : (workGraph: graph, demandEstimates: estimates)
        let requested = try scope.workItemRequest.map {
            try WorkItemPlanningRequestContextOverlay().apply(
                $0,
                snapshot: snapshot,
                commitments: commitments,
                workGraph: fitted.workGraph,
                demandEstimates: fitted.demandEstimates
            )
        }
        let effectiveGraph = requested?.workGraph ?? fitted.workGraph
        let effectiveEstimates = requested?.demandEstimates ?? fitted.demandEstimates
        // After the 시간 잡기 overlay, so a requested task leaves its project's target with it.
        let effectiveCommitments = try WeeklyTargetOverlay().apply(
            commitments: requested?.commitments ?? commitments,
            workGraph: effectiveGraph,
            demandEstimates: effectiveEstimates
        )
        let routinePeriodTargetEvidence = try RoutinePeriodTargetEvidenceBuilder().build(
            snapshot: snapshot,
            scope: scope
        )
        let proposalCancellationReadModel = try ProposalCancellationReadModel(
            snapshot: snapshot,
            resources: resources,
            baseRealityResources: baseRealityResources,
            capacityAuthority: scope.capacityAuthority,
            scope: scope,
            routinePeriodTargetEvidence: routinePeriodTargetEvidence,
            commitments: commitments,
            currentWeek: MaruneWeekSemantics.interval(
                containing: snapshot.capturedAt,
                calendar: calendar
            )
        )
        let input = TimeStateEvaluationInput(
            snapshot: snapshot,
            commitments: effectiveCommitments,
            workGraph: effectiveGraph,
            resources: resources,
            demandEstimates: effectiveEstimates,
            routinePeriodTargetEvidence: routinePeriodTargetEvidence,
            proposalCancellationReadModel: proposalCancellationReadModel,
            workItemRequest: scope.workItemRequest,
            workItemRequestParentAggregate: requested?.parentAggregateEvidence
        )
        return PlanningContextBuildResult(
            scope: scope,
            snapshot: snapshot,
            context: try TimeStateEvaluator().makeContext(input),
            persistenceRevision: persistenceRevision
        )
    }

    func currentRevision(scope: PlanningRevisionScope) async throws -> PlanningRevision {
        try await snapshotService.makeSnapshot(scope: scope).revision
    }

}
