import Foundation

enum AllocationTier: Int, Comparable, Hashable, Sendable {
    case required = 4
    case intendedMinimum = 3
    case focusDesired = 2
    case maintainDesired = 1
    case requestedDesired = -1
    case optional = 0

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.order < rhs.order
    }

    private var order: Int {
        switch self {
        case .required: 5
        case .intendedMinimum: 4
        case .focusDesired: 3
        case .maintainDesired: 2
        case .requestedDesired: 1
        case .optional: 0
        }
    }
}

enum PlanningReason: String, Equatable, Hashable, Sendable {
    case protectsRequiredCommitment
    case restoresMinimum
    case reducesTemporalPressure
    case protectsRecovery
    case preservesProtectedTime
    case usesScarceExecutionWindow
    case reducesScheduleDisruption
    case compensatesForLowEstimateConfidence
    case advancesFocusDesired
    case advancesMaintainDesired
    case usesRemainingOptionalCapacity
    case respectsSustainabilityGuard
    case preservesHigherTier
    case preservesCriticalWindow
    case preservesExistingApprovedBlock
    case satisfiesDependencyOrder
    case preservesManeuverability
}

struct ScheduleCandidate: Equatable, Hashable, Sendable {
    let commitmentID: CommitmentID
    let workItemID: WorkItemID
    let allocationGrantKey: String
    let allocatedAmount: TargetAmount
    let interval: PlanningTimeInterval
    let tier: AllocationTier
    let reasons: [PlanningReason]
}

struct AllocationGrant: Equatable, Hashable, Sendable {
    let commitmentID: CommitmentID
    let workItemID: WorkItemID
    let tier: AllocationTier
    let amount: TargetAmount
    let scheduleCandidate: ScheduleCandidate?
    let reasons: [PlanningReason]
}

enum PlacementFailure: Equatable, Hashable, Sendable {
    case insufficientTime(required: PlanningDuration, available: PlanningDuration)
    case protectedTimeRequired(PlanningDuration)
    case minimumConflict([CommitmentID])
    case noEligibleWindow(WorkItemID)
    case sustainabilityConflict
    case userDecisionRequired
    case allocationCapacityExhausted
    case missingDemand([WorkItemID])
    case incompleteEvidence
    case noValidWindow(WorkItemID)
    case insufficientContiguousTime(
        workItemID: WorkItemID,
        required: PlanningDuration
    )
    case dependencyCannotBeSatisfied(WorkItemID)
    case atomicWorkCannotFit(WorkItemID)
    case userAdjustableConstraintMustMove([UUID])
    case allocationAmountCannotBeFullyPlaced(WorkItemID)
    case searchLimitReached(exploredStates: Int)
    case workItemRequestContractViolation(WorkItemID)
}

struct AllocationDeficit: Equatable, Hashable, Sendable {
    let commitmentID: CommitmentID
    let tier: AllocationTier
    let amount: TargetAmount
    let failure: PlacementFailure
}

enum AllocationTradeoffKind: String, Equatable, Hashable, Sendable {
    case protectedTime
    case minimumConflict
    case sustainability
    case scheduleDisruption
    case capacity
    case sameTierAmbiguity
    case missingDemand
    case incompleteEvidence
    case temporalRisk
}

struct AllocationTradeoff: Equatable, Hashable, Sendable {
    let kind: AllocationTradeoffKind
    let commitmentIDs: [CommitmentID]
    let reasons: [PlanningReason]
}

struct AllocationPlan: Equatable, Hashable, Sendable {
    let grants: [AllocationGrant]
    let deficits: [AllocationDeficit]
    let tradeoffs: [AllocationTradeoff]
}

enum ValidationFailure: Equatable, Hashable, Sendable {
    case protectedTimeRequired
    case minimumConflict([CommitmentID])
    case workSlotUnavailable(WorkItemID)
    case sustainabilityConflict
    case userResolutionRequired
    case staleRevision(expected: PlanningRevision, actual: PlanningRevision)
    case hardConstraintViolation(WorkItemID)
    case requiredCommitmentDeficit(CommitmentID)
    case protectedTimeUsedWithoutConsent(WorkItemID)
    case flexibleProtectedCapacityViolated(UUID)
    case dependencyViolation(workItemID: WorkItemID, dependencyID: WorkItemID)
    case scheduleOverlap
    case outsideValidExecutionWindow(WorkItemID)
    case illegalExistingBlockChange(UUID)
    case illegalExistingBlockCancellation(UUID)
    case overlappingExistingBlockMutation(UUID)
    case routineCancellationCoverageFloor(UUID)
    case atomicWorkSplit(WorkItemID)
    case allocationAmountMismatch(WorkItemID)
    case missingReferencedWorkItem(WorkItemID)
    case revisionOriginMismatch
    case workItemRequestContractViolation(WorkItemID)
}

enum ProposalValidationResult: Equatable, Hashable, Sendable {
    case valid
    case invalid([ValidationFailure])
}

struct PlanningProposal: Equatable, Hashable, Sendable {
    let id: PlanningProposalID
    let revision: PlanningRevision
    let allocationPlanKey: String
    let allocationPlan: AllocationPlan
    let scheduleCandidates: [ScheduleCandidate]
    let existingBlockChanges: [ExistingBlockChange]
    let existingBlockCancellations: [ExistingBlockCancellation]
    let projectedState: PlanningTimeState?
    let tradeoffs: [ProposalTradeoff]
    let quality: PlacementQualityFacts
    let searchEvidence: PlacementSearchEvidence
    let reasons: [PlanningReason]
    let validation: ProposalValidationResult
    let revisionScope: PlanningRevisionScope?
    let requestFeasibilityWitness: WorkItemPlanningRequestFeasibilityWitness?

    init(
        id: PlanningProposalID,
        revision: PlanningRevision,
        allocationPlanKey: String = "legacy",
        allocationPlan: AllocationPlan,
        scheduleCandidates: [ScheduleCandidate],
        existingBlockChanges: [ExistingBlockChange] = [],
        existingBlockCancellations: [ExistingBlockCancellation] = [],
        projectedState: PlanningTimeState? = nil,
        tradeoffs: [ProposalTradeoff] = [],
        quality: PlacementQualityFacts = .neutral,
        searchEvidence: PlacementSearchEvidence = .none,
        reasons: [PlanningReason],
        validation: ProposalValidationResult,
        revisionScope: PlanningRevisionScope? = nil,
        requestFeasibilityWitness: WorkItemPlanningRequestFeasibilityWitness? = nil
    ) {
        self.id = id
        self.revision = revision
        self.allocationPlanKey = allocationPlanKey
        self.allocationPlan = allocationPlan
        self.scheduleCandidates = scheduleCandidates
        self.existingBlockChanges = existingBlockChanges
        self.existingBlockCancellations = existingBlockCancellations
        self.projectedState = projectedState
        self.tradeoffs = tradeoffs
        self.quality = quality
        self.searchEvidence = searchEvidence
        self.reasons = reasons
        self.validation = validation
        self.revisionScope = revisionScope
        self.requestFeasibilityWitness = requestFeasibilityWitness
    }
}

enum ProposalAmbiguity: Equatable, Hashable, Sendable {
    case equivalentOutcomes([PlanningProposalID])
    case insufficientInformation
    case conflictingTradeoffs([AllocationTradeoff])
    case allocationPreferenceRequired([PlanningProposalID])
    case placementPreferenceRequired([PlanningProposalID])
    case multipleEquivalentSafePlans([PlanningProposalID])
}

struct RankedProposalSet: Equatable, Hashable, Sendable {
    let primary: PlanningProposal?
    let alternatives: [PlanningProposal]
    let ambiguity: ProposalAmbiguity?
    let placementFailures: [PlacementFailure]

    init(
        primary: PlanningProposal?,
        alternatives: [PlanningProposal],
        ambiguity: ProposalAmbiguity?,
        placementFailures: [PlacementFailure] = []
    ) throws {
        guard primary != nil || (!alternatives.isEmpty && ambiguity != nil) else {
            throw PlanningError.invalidProposalSet
        }
        let ids = (primary.map { [$0.id] } ?? []) + alternatives.map(\.id)
        guard Set(ids).count == ids.count else {
            throw PlanningError.invalidProposalSet
        }
        self.primary = primary
        self.alternatives = alternatives
        self.ambiguity = ambiguity
        self.placementFailures = Array(Set(placementFailures)).sorted {
            String(describing: $0) < String(describing: $1)
        }
    }
}

enum ResolutionOptionKind: String, Equatable, Hashable, Sendable {
    case preserveProtectedTime
    case relaxCommitment
    case chooseTradeoff
    case provideMissingInformation
    case provideRoutineDuration
    case provideLifeArea
    case allowProtectedTime
    case relaxIntendedMinimum
    case moveUserAdjustableConstraint
    case changeScope
    case changeDeadline
    case resolvePlacementConflict
    case chooseWorkItemRequestTradeoff
    case searchLimitReached
    case preserveExistingDesired
}

struct ResolutionOption: Equatable, Hashable, Sendable {
    let id: String
    let kind: ResolutionOptionKind
    let commitmentIDs: [CommitmentID]
    let workItemIDs: [WorkItemID]
    let projectIDs: [UUID]
    let routineIDs: [UUID]
    let placementFailures: [PlacementFailure]
    let commitmentImpacts: [ResolutionCommitmentImpact]

    init(
        id: String,
        kind: ResolutionOptionKind,
        commitmentIDs: [CommitmentID] = [],
        workItemIDs: [WorkItemID] = [],
        projectIDs: [UUID] = [],
        routineIDs: [UUID] = [],
        placementFailures: [PlacementFailure] = [],
        commitmentImpacts: [ResolutionCommitmentImpact] = []
    ) {
        self.id = id
        self.kind = kind
        self.commitmentIDs = Array(Set(commitmentIDs)).sorted()
        self.workItemIDs = Array(Set(workItemIDs)).sorted()
        self.projectIDs = Array(Set(projectIDs)).sorted { $0.uuidString < $1.uuidString }
        self.routineIDs = Array(Set(routineIDs)).sorted { $0.uuidString < $1.uuidString }
        self.placementFailures = Array(Set(placementFailures)).sorted {
            String(describing: $0) < String(describing: $1)
        }
        self.commitmentImpacts = Array(Set(commitmentImpacts)).sorted {
            $0.commitmentID < $1.commitmentID
        }
    }
}

struct ResolutionCommitmentImpact: Equatable, Hashable, Sendable {
    let commitmentID: CommitmentID
    let unmetDuration: PlanningDuration
}

/// Phase 6E stops at allocation amounts and typed resolution needs. Multiple
/// plans are a deterministic Pareto frontier, not a ranking and not a proposal.
enum AllocationPolicyOutcome: Equatable, Hashable, Sendable {
    case plans([AllocationPlan])
    case resolutionRequired([ResolutionOption])
}

struct WorkItemPlanningNoAdditionalTime: Equatable, Hashable, Sendable {
    enum Reason: Equatable, Hashable, Sendable {
        case alreadyCovered
        case noAvailableTime
    }

    let request: WorkItemPlanningRequest
    let reason: Reason
    let existingCoverage: WorkItemPlanningExistingCoverage?
    let additionalDuration: PlanningDuration
    let revision: PlanningRevision

    init(
        request: WorkItemPlanningRequest,
        revision: PlanningRevision
    ) throws {
        switch request.mode {
        case .allocation:
            guard let existingCoverage = request.existingCoverage,
                  existingCoverage.additionalDuration == .zero else {
                throw PlanningError.invalidRequest
            }
            reason = .alreadyCovered
            self.existingCoverage = existingCoverage
        case .buffer:
            reason = .noAvailableTime
            existingCoverage = nil
        case .completion:
            throw PlanningError.invalidRequest
        }
        self.request = request
        additionalDuration = .zero
        self.revision = revision
    }
}

enum PlanningOutcome: Equatable, Hashable, Sendable {
    case proposals(RankedProposalSet)
    case resolutionRequired([ResolutionOption])
    case noAdditionalTime(WorkItemPlanningNoAdditionalTime)
}
