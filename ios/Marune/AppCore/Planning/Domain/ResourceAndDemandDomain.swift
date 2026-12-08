import Foundation

enum ResourceWindowKind: String, Equatable, Hashable, Sendable {
    case allocatable
    case protected
    case unavailable
}

/// Identifies whether capacity was stated by Reality or derived for one
/// explicit user-requested planning run. Derived capacity is transient and is
/// never a persisted availability preference.
enum PlanningCapacitySource: String, Equatable, Hashable, Sendable {
    case explicitResourceFact
    case derivedCandidateTime
}

/// Candidate-time derivation is request-scoped authority. The default keeps
/// every existing read/review/background path on the Phase 6C explicit-facts-
/// only contract.
enum PlanningCapacityAuthority: String, Equatable, Hashable, Sendable {
    case explicitFactsOnly
    case userRequestedCandidateTime
}

enum ScheduleChangeCost: String, Equatable, Hashable, Sendable {
    case low
    case medium
    case high
}

enum ExistingBlockPolicy: Equatable, Hashable, Sendable {
    case immutable
    case userAdjustable
    case systemMovable(cost: ScheduleChangeCost)
}

struct ResourceWindowFact: Equatable, Hashable, Sendable {
    let interval: PlanningTimeInterval
    let kind: ResourceWindowKind
}

struct ResourceWindow: Equatable, Hashable, Sendable {
    let interval: PlanningTimeInterval
    let kind: ResourceWindowKind
    let source: PlanningCapacitySource

    init(
        interval: PlanningTimeInterval,
        kind: ResourceWindowKind,
        source: PlanningCapacitySource = .explicitResourceFact
    ) {
        self.interval = interval
        self.kind = kind
        self.source = source
    }
}

struct ExistingBlockResource: Equatable, Hashable, Sendable {
    let blockID: UUID
    let interval: PlanningTimeInterval
    let policy: ExistingBlockPolicy
    let occupiesCapacity: Bool
    let executionConstraint: ExecutionConstraint
    /// Set when this block is an occurrence of a Routine.
    let routineID: UUID?

    init(
        blockID: UUID,
        interval: PlanningTimeInterval,
        policy: ExistingBlockPolicy,
        occupiesCapacity: Bool,
        executionConstraint: ExecutionConstraint = .unconstrained,
        routineID: UUID? = nil
    ) {
        self.blockID = blockID
        self.interval = interval
        self.policy = policy
        self.occupiesCapacity = occupiesCapacity
        self.executionConstraint = executionConstraint
        self.routineID = routineID
    }
}

extension ExecutionConstraint {
    func allows(_ interval: PlanningTimeInterval) -> Bool {
        switch self {
        case .unconstrained:
            true
        case .validWindow(let window):
            PlacementIntervalGeometry.contains(window, interval)
        case .validWindows(let windows):
            windows.intervals.contains { PlacementIntervalGeometry.contains($0, interval) }
        case .mustFinishBy(let deadline):
            interval.end <= deadline
        case .mustFinishOnLocalDate(let deadline):
            interval.end <= deadline.exclusiveEnd
        }
    }
}

/// A flexible recurring protection does not block its whole window. Planning
/// may use part of the window only while leaving this many minutes unallocated.
struct FlexibleProtectedCapacity: Equatable, Hashable, Sendable {
    let patternID: UUID
    let occurrenceDateKey: String
    let window: PlanningTimeInterval
    let requiredMinutes: Int
}

struct ResourceModel: Equatable, Hashable, Sendable {
    let horizon: PlanningTimeInterval
    let windows: [ResourceWindow]
    let existingBlocks: [ExistingBlockResource]
    let flexibleProtectedCapacities: [FlexibleProtectedCapacity]
    let routineLocalDays: RoutineLocalDays
    /// Recurring Reality that rules its whole interval out, such as a class.
    /// A flexible protection only reserves part of its window, so it is absent.
    let blockingRecurringConstraints: [RecurringPatternConstraint]

    init(
        horizon: PlanningTimeInterval,
        windows: [ResourceWindow],
        existingBlocks: [ExistingBlockResource],
        flexibleProtectedCapacities: [FlexibleProtectedCapacity] = [],
        routineLocalDays: RoutineLocalDays = .none,
        blockingRecurringConstraints: [RecurringPatternConstraint] = []
    ) {
        self.horizon = horizon
        self.windows = windows
        self.existingBlocks = existingBlocks
        self.flexibleProtectedCapacities = flexibleProtectedCapacities
        self.routineLocalDays = routineLocalDays
        self.blockingRecurringConstraints = blockingRecurringConstraints
    }
}

enum EstimateConfidence: String, Equatable, Hashable, Sendable {
    case unknown
    case low
    case medium
    case high
}

enum DemandEvidence: Equatable, Hashable, Sendable {
    case explicitEstimate(workItemID: WorkItemID)
    case historicalExecution(workItemID: WorkItemID)
    case projectStepEstimate(stepID: UUID, minutes: Int)
    case routineNormalEstimate(routineID: UUID, minutes: Int)
    case actualExecution(executionID: UUID, minutes: Int)
    case medianCalibration(sampleCount: Int, medianMinutes: Int)
    case conservativeAdjustment
    case workItemPlanningRequest(
        source: WorkItemPlanningRequestSource,
        requestedMinutes: Int
    )
    /// The 남은 시간 the user confirmed for a task this week (step 1, rule 12), less the minutes
    /// recorded for the task after it was confirmed (`TaskWorkState.remaining`, after S11): its
    /// demand, never calibrated.
    case confirmedRemaining(workItemID: UUID, minutes: Int)
    /// The minutes of a task's pieces already placed later this week, taken off what planning
    /// places for it (step 1 S11): scheduled time, not executed work.
    case alreadyPlaced(minutes: Int)
    case missing
}

/// A Routine occurrence has one length, `planningDuration`, and is placed at it or
/// left out (2026-11-22).
struct DemandEstimate: Equatable, Hashable, Sendable {
    let workItemID: WorkItemID
    let nominalDuration: PlanningDuration
    let planningDuration: PlanningDuration
    let confidence: EstimateConfidence
    let evidence: [DemandEvidence]

    /// Temporal Pressure consumes the conservative planning value, never the
    /// nominal estimate.
    var durationForTemporalPressure: PlanningDuration {
        planningDuration
    }
}

/// Why a task has no `DemandEstimate` (2026-11-24).
enum MissingDemandReason: Equatable, Hashable, Sendable {
    /// 진행 중, or a block of it is running: what is left is unknown.
    case inProgress
    /// An 일부 record: what is left is unknown.
    case partlyDone
    /// No 예상 시간.
    case noEstimate
}

/// Phase 6C composition output. It deliberately stops before Time State,
/// pressure evaluation, allocation, placement, or proposal generation.
struct PlanningModelingResult: Equatable, Sendable {
    let workGraph: WorkGraph
    let resourceModel: ResourceModel
    let demandEstimates: [DemandEstimate]
}
