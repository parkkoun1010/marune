import Foundation

/// History-preserving draft movement. It is neither an in-place write nor apply
/// authority; Phase 6G must translate and validate an approved proposal later.
struct ExistingBlockChange: Equatable, Hashable, Sendable {
    let blockID: UUID
    let before: PlanningTimeInterval
    let after: PlanningTimeInterval
    let cost: ScheduleChangeCost
}

struct ScheduleChangeCostCounts: Equatable, Hashable, Sendable {
    let low: Int
    let medium: Int
    let high: Int

    static let zero = ScheduleChangeCostCounts(low: 0, medium: 0, high: 0)
}

enum PlacementModifierEvidence: String, Equatable, Hashable, Sendable {
    case evidenceUnavailable
    case neutral
    case preserved
}

/// Structured comparison facts only. No field is a global score.
struct PlacementQualityFacts: Equatable, Hashable, Sendable {
    let criticalWindowsConsumed: Int
    let remainingAlternativeWindows: Int
    let lowConfidenceTightPlacements: Int
    let tightReservePlacements: Int
    let existingBlockChangeCount: Int
    let changeCosts: ScheduleChangeCostCounts
    let planExecutionFit: PlacementModifierEvidence
    let continuity: PlacementModifierEvidence

    static let neutral = PlacementQualityFacts(
        criticalWindowsConsumed: 0,
        remainingAlternativeWindows: 0,
        lowConfidenceTightPlacements: 0,
        tightReservePlacements: 0,
        existingBlockChangeCount: 0,
        changeCosts: .zero,
        planExecutionFit: .evidenceUnavailable,
        continuity: .evidenceUnavailable
    )
}

struct PlacementSearchEvidence: Equatable, Hashable, Sendable {
    let exploredStates: Int
    let stateLimit: Int
    let candidateLimit: Int
    let limitReached: Bool

    static let none = PlacementSearchEvidence(
        exploredStates: 0,
        stateLimit: 0,
        candidateLimit: 0,
        limitReached: false
    )
}

enum ProposalTradeoffKind: String, Equatable, Hashable, Sendable {
    case leavesDesiredUnmet
    case usesSystemMovableBlock
    case lowManeuverability
    case tightReserve
    case requiresEarlyCriticalWork
    case replanRecommendedAfterUnblock
    case lowEstimateConfidence
}

struct ProposalTradeoff: Equatable, Hashable, Sendable {
    let kind: ProposalTradeoffKind
    let commitmentIDs: [CommitmentID]
    let workItemIDs: [WorkItemID]

    init(
        kind: ProposalTradeoffKind,
        commitmentIDs: [CommitmentID] = [],
        workItemIDs: [WorkItemID] = []
    ) {
        self.kind = kind
        self.commitmentIDs = Array(Set(commitmentIDs)).sorted()
        self.workItemIDs = Array(Set(workItemIDs)).sorted()
    }
}

/// One complete geometry realization of an immutable Phase 6E AllocationPlan.
struct PlacementDraft: Equatable, Hashable, Sendable {
    let allocationPlanKey: String
    let allocationPlan: AllocationPlan
    let scheduleCandidates: [ScheduleCandidate]
    let existingBlockChanges: [ExistingBlockChange]
    let existingBlockCancellations: [ExistingBlockCancellation]
    let quality: PlacementQualityFacts
    let searchEvidence: PlacementSearchEvidence

    init(
        allocationPlanKey: String,
        allocationPlan: AllocationPlan,
        scheduleCandidates: [ScheduleCandidate],
        existingBlockChanges: [ExistingBlockChange],
        existingBlockCancellations: [ExistingBlockCancellation] = [],
        quality: PlacementQualityFacts,
        searchEvidence: PlacementSearchEvidence
    ) {
        self.allocationPlanKey = allocationPlanKey
        self.allocationPlan = allocationPlan
        self.scheduleCandidates = scheduleCandidates
        self.existingBlockChanges = existingBlockChanges
        self.existingBlockCancellations = existingBlockCancellations
        self.quality = quality
        self.searchEvidence = searchEvidence
    }
}

struct PlacementResult: Equatable, Hashable, Sendable {
    let candidates: [PlacementDraft]
    let failures: [PlacementFailure]
    let searchEvidence: PlacementSearchEvidence
}

/// Pure projection used by validation and proposal construction. Sustainability
/// is carried from the original evidence; it is never forecast as recovered.
struct SimulatedScheduleCandidate: Equatable, Sendable {
    let placement: PlacementDraft
    let basedOnRevision: PlanningRevision
    let projectedCommitments: [ResolvedCommitment]
    let projectedWorkGraph: WorkGraph
    let projectedResources: ResourceModel
    let projectedDemandEstimates: [DemandEstimate]
    let projectedState: PlanningTimeState
}
