import Foundation

enum TargetValidationError: Error, Equatable, Sendable {
    case kindMismatch
    case negativeValue
    case desiredBelowMinimum
}

/// Invariant and program-state failures only.
///
/// Ordinary inability to make a plan belongs in `PlanningOutcome`,
/// `PlacementFailure`, or `ValidationFailure`, not in this error type.
enum PlanningError: Error, Equatable, Sendable {
    case invalidRequest
    /// A same-WorkItem future schedule overlaps this request's selected period.
    /// Only allocation requests treat that schedule as part of a requested total.
    case existingScheduleRequiresAllocation
    /// The task the request names is on hold (stored 막힘 or 제외, 2026-11-22), so planning gives it
    /// no time until it is 시작 전 or 진행 중 again.
    case workItemOnHold
    case inconsistentSnapshot(String)
    case invalidDuration(Int)
    case invalidTarget(TargetValidationError)
    case missingCommitmentSource(CommitmentID)
    case missingWorkItem(WorkItemID)
    case duplicateWorkItem(WorkItemID)
    case cyclicWorkGraph([WorkItemID])
    case demandEstimateMissing(WorkItemID)
    case invalidProposalSet
    case invalidSnapshotHorizon
    case ambiguousCommitmentIntent(CommitmentSource)
    case quantityOverflow
    case internalInvariantViolation(String)
}
