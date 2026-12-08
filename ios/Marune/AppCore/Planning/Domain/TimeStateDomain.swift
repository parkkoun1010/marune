import Foundation

enum PressureScope: String, Equatable, Hashable, Sendable {
    case requiredOnly
    case committedMinimums
    case desiredPlan
}

enum PressureLevel: String, Equatable, Hashable, Sendable {
    case normal
    case atRisk
    case infeasible
}

enum PressureBoundaryKind: String, Equatable, Hashable, Sendable {
    case deadline
    case validWindowClosure
    case latestFeasibleStart
    case dependencyBoundary
    case horizonEnd
}

struct PressureCheckpoint: Equatable, Hashable, Sendable {
    let boundary: Date
    let kind: PressureBoundaryKind
    let cumulativeDemand: PlanningDuration
    let cumulativeCapacity: PlanningDuration
    let slack: TimeSlack
    let workItemIDs: [WorkItemID]

    init(
        boundary: Date,
        kind: PressureBoundaryKind,
        cumulativeDemand: PlanningDuration,
        cumulativeCapacity: PlanningDuration,
        workItemIDs: [WorkItemID] = []
    ) throws {
        let (minutes, overflow) = cumulativeCapacity.minutes
            .subtractingReportingOverflow(cumulativeDemand.minutes)
        guard !overflow else {
            throw PlanningError.internalInvariantViolation("pressureSlackOverflow")
        }
        self.boundary = boundary
        self.kind = kind
        self.cumulativeDemand = cumulativeDemand
        self.cumulativeCapacity = cumulativeCapacity
        slack = TimeSlack(minutes: minutes)
        self.workItemIDs = Array(Set(workItemIDs)).sorted()
    }
}

enum PressureCompleteness: Equatable, Hashable, Sendable {
    case complete
    case incomplete(
        missingDemandWorkItemIDs: [WorkItemID],
        unknownTargetCommitmentIDs: [CommitmentID]
    )
}

/// Routine occurrences that no day left in the week can hold. Unlike
/// `PressureCompleteness.incomplete`, this is a known fact, so no input is missing.
struct RoutineDayShortfall: Equatable, Hashable, Sendable {
    let commitmentID: CommitmentID
    let occurrences: PlanningOccurrenceCount
}

struct PressureProfile: Equatable, Hashable, Sendable {
    let scope: PressureScope
    let level: PressureLevel
    let checkpoints: [PressureCheckpoint]
    let completeness: PressureCompleteness
    let routineDayShortfalls: [RoutineDayShortfall]

    init(
        scope: PressureScope,
        level: PressureLevel,
        checkpoints: [PressureCheckpoint],
        completeness: PressureCompleteness,
        routineDayShortfalls: [RoutineDayShortfall] = []
    ) {
        self.scope = scope
        self.level = level
        self.checkpoints = checkpoints
        self.completeness = completeness
        self.routineDayShortfalls = routineDayShortfalls
    }
}

struct PressureBottleneck: Equatable, Hashable, Sendable {
    let scope: PressureScope
    let boundary: Date
    let kind: PressureBoundaryKind
    let slack: TimeSlack
    let workItemIDs: [WorkItemID]
}

struct TemporalPressure: Equatable, Hashable, Sendable {
    let profiles: [PressureProfile]
    let bottlenecks: [PressureBottleneck]
}

enum SustainabilityLevel: String, Equatable, Hashable, Sendable {
    case unknown
    case stable
    case strained
    case recoveryNeeded
}

enum SustainabilityEvidence: Equatable, Hashable, Sendable {
    case insufficientEvidence
    case protectedTimePreserved
    case sustainedLoad
    case recoverySignal
    case explicitUserReport(
        reportID: UUID,
        level: SustainabilityLevel,
        observedAt: Date
    )
    case activeRecoveryBlock(blockID: UUID, observedAt: Date)
}

enum SustainabilityObservationSource: Equatable, Hashable, Sendable {
    case explicitUserReport(reportID: UUID, level: SustainabilityLevel)
    case activeRecoveryBlock(blockID: UUID)
}

/// Structured, PII-free evidence only. Natural-language interpretation and
/// persistence of user reports remain outside Phase 6D.
struct SustainabilityObservation: Equatable, Hashable, Sendable {
    let observedAt: Date
    let source: SustainabilityObservationSource
}

struct SustainabilityState: Equatable, Hashable, Sendable {
    let level: SustainabilityLevel
    let evidence: [SustainabilityEvidence]
    let confidence: EstimateConfidence
}

struct CommitmentAlignment: Equatable, Hashable, Sendable {
    let commitmentID: CommitmentID
    let realized: TargetAmount?
    let projected: TargetAmount?
    let minimumDeficit: TargetAmount?
    let desiredDeficit: TargetAmount?

    init(
        commitmentID: CommitmentID,
        targetIntent: AllocationTargetIntent,
        realized: TargetAmount?,
        projected: TargetAmount?
    ) throws {
        if let realized, let projected, realized.kind != projected.kind {
            throw TargetValidationError.kindMismatch
        }

        self.commitmentID = commitmentID
        self.realized = realized
        self.projected = projected

        switch targetIntent {
        case .none:
            minimumDeficit = nil
            desiredDeficit = nil
        case .desired(let desired):
            guard let realized, let projected,
                  realized.kind == desired.kind,
                  projected.kind == desired.kind else {
                throw TargetValidationError.kindMismatch
            }
            minimumDeficit = nil
            desiredDeficit = try desired.deficit(after: projected)
        case .band(let band):
            guard let realized, let projected,
                  realized.kind == band.minimum.kind,
                  projected.kind == band.minimum.kind else {
                throw TargetValidationError.kindMismatch
            }
            minimumDeficit = try band.minimum.deficit(after: projected)
            desiredDeficit = try band.desired.deficit(after: projected)
        }
    }

    /// Phase 6D consumes Phase 6B coverage as the source of truth. Unknown
    /// coverage remains nil rather than being re-resolved or converted to zero.
    init(resolvedCommitment: ResolvedCommitment) throws {
        commitmentID = resolvedCommitment.id
        realized = resolvedCommitment.coverage.realized
        projected = resolvedCommitment.coverage.projected

        switch resolvedCommitment.policy.allocationTarget {
        case .none:
            guard resolvedCommitment.coverage.minimumDeficit == nil,
                  resolvedCommitment.coverage.desiredDeficit == nil else {
                throw PlanningError.inconsistentSnapshot(
                    "noneTargetContainsDeficit"
                )
            }
            minimumDeficit = nil
            desiredDeficit = nil

        case .desired(let target):
            guard resolvedCommitment.coverage.minimumDeficit == nil else {
                throw PlanningError.inconsistentSnapshot(
                    "desiredOnlyContainsMinimumDeficit"
                )
            }
            try Self.validateKind(
                target.kind,
                values: [realized, projected, resolvedCommitment.coverage.desiredDeficit]
            )
            minimumDeficit = nil
            desiredDeficit = resolvedCommitment.coverage.desiredDeficit

        case .band(let band):
            try Self.validateKind(
                band.minimum.kind,
                values: [
                    realized,
                    projected,
                    resolvedCommitment.coverage.minimumDeficit,
                    resolvedCommitment.coverage.desiredDeficit,
                ]
            )
            minimumDeficit = resolvedCommitment.coverage.minimumDeficit
            desiredDeficit = resolvedCommitment.coverage.desiredDeficit
        }
    }

    private static func validateKind(
        _ expected: TargetAmountKind,
        values: [TargetAmount?]
    ) throws {
        guard values.compactMap({ $0 }).allSatisfy({ $0.kind == expected }) else {
            throw TargetValidationError.kindMismatch
        }
    }
}

struct AllocationAlignment: Equatable, Hashable, Sendable {
    let commitments: [CommitmentAlignment]

    init(commitments: [CommitmentAlignment]) throws {
        let ordered = commitments.sorted { $0.commitmentID < $1.commitmentID }
        guard Set(ordered.map(\.commitmentID)).count == ordered.count else {
            throw PlanningError.invalidRequest
        }
        self.commitments = ordered
    }
}

/// Time State V1 contains exactly the three frozen core dimensions. Capacity,
/// flexibility, forecast confidence, plan/execution fit, continuity, friction,
/// maneuverability, change cost, and neglect are inputs/evidence, not core state.
struct PlanningTimeState: Equatable, Hashable, Sendable {
    let temporalPressure: TemporalPressure
    let sustainabilityState: SustainabilityState
    let allocationAlignment: AllocationAlignment
}

struct RoutinePeriodTargetEvidence: Equatable, Hashable, Sendable {
    let routineID: UUID
    let period: DateInterval
    let desired: PlanningOccurrenceCount
    let realized: PlanningOccurrenceCount
    let futureScheduled: PlanningOccurrenceCount
}

struct TimeStateEvaluationInput: Equatable, Sendable {
    let snapshot: PlanningSnapshot
    let commitments: [ResolvedCommitment]
    let workGraph: WorkGraph
    let resources: ResourceModel
    let demandEstimates: [DemandEstimate]
    let routinePeriodTargetEvidence: [RoutinePeriodTargetEvidence]
    let proposalCancellationReadModel: ProposalCancellationReadModel
    let workItemRequest: WorkItemPlanningRequest?
    let workItemRequestParentAggregate: WorkItemPlanningParentAggregateEvidence?

    init(
        snapshot: PlanningSnapshot,
        commitments: [ResolvedCommitment],
        workGraph: WorkGraph,
        resources: ResourceModel,
        demandEstimates: [DemandEstimate],
        routinePeriodTargetEvidence: [RoutinePeriodTargetEvidence] = [],
        proposalCancellationReadModel: ProposalCancellationReadModel = .empty,
        workItemRequest: WorkItemPlanningRequest? = nil,
        workItemRequestParentAggregate: WorkItemPlanningParentAggregateEvidence? = nil
    ) {
        self.snapshot = snapshot
        self.commitments = commitments
        self.workGraph = workGraph
        self.resources = resources
        self.demandEstimates = demandEstimates
        self.routinePeriodTargetEvidence = routinePeriodTargetEvidence
        self.proposalCancellationReadModel = proposalCancellationReadModel
        self.workItemRequest = workItemRequest
        self.workItemRequestParentAggregate = workItemRequestParentAggregate
    }
}

/// First complete read-only planning context. It is a recomputable immutable
/// value and owns no persistence or apply behavior.
struct PlanningContext: Equatable, Sendable {
    let revision: PlanningRevision
    let now: Date
    let horizon: DateInterval
    let commitments: [ResolvedCommitment]
    let workGraph: WorkGraph
    let resources: ResourceModel
    let demandEstimates: [DemandEstimate]
    let timeState: PlanningTimeState
    let routinePeriodTargetEvidence: [RoutinePeriodTargetEvidence]
    let proposalCancellationReadModel: ProposalCancellationReadModel
    let workItemRequest: WorkItemPlanningRequest?
    let workItemRequestParentAggregate: WorkItemPlanningParentAggregateEvidence?

    init(
        revision: PlanningRevision,
        now: Date,
        horizon: DateInterval,
        commitments: [ResolvedCommitment],
        workGraph: WorkGraph,
        resources: ResourceModel,
        demandEstimates: [DemandEstimate],
        timeState: PlanningTimeState,
        routinePeriodTargetEvidence: [RoutinePeriodTargetEvidence] = [],
        proposalCancellationReadModel: ProposalCancellationReadModel = .empty,
        workItemRequest: WorkItemPlanningRequest? = nil,
        workItemRequestParentAggregate: WorkItemPlanningParentAggregateEvidence? = nil
    ) {
        self.revision = revision
        self.now = now
        self.horizon = horizon
        self.commitments = commitments
        self.workGraph = workGraph
        self.resources = resources
        self.demandEstimates = demandEstimates
        self.timeState = timeState
        self.routinePeriodTargetEvidence = routinePeriodTargetEvidence
        self.proposalCancellationReadModel = proposalCancellationReadModel
        self.workItemRequest = workItemRequest
        self.workItemRequestParentAggregate = workItemRequestParentAggregate
    }
}
