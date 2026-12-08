import Foundation

enum ExecutionFeedbackTriggerSource: String, Equatable, Hashable, Sendable {
    case appForeground
    case commandScreenEntered
    case executionFinalized
    case executionCorrected
    case intentConfirmed
    case scheduleChanged
    case externalSnapshotRefreshed
    case ongoingExecutionEnded
    case userRequestedRefresh

    var isUserInitiated: Bool { self == .userRequestedRefresh }
}

struct ExecutionFeedbackRequest: Equatable, Hashable, Sendable {
    let planningRequest: PlanningRequest
    let triggerSource: ExecutionFeedbackTriggerSource

    var asOf: Date { planningRequest.now }
    var horizon: DateInterval { planningRequest.horizon }
}

struct ExecutionFeedbackEvaluation: Equatable, Sendable {
    let build: PlanningContextBuildResult
    let observations: PlanExecutionObservationSet
    let planHealth: CurrentPlanHealth
    let assessment: ReplanNeedAssessment
    let adaptiveResult: AdaptiveReplanResult
}

enum ConfirmedExecutionOutcome: String, Equatable, Hashable, Sendable {
    case completed
    case partial
    case notDone

    var executionState: ExecutionState {
        switch self {
        case .completed: .completed
        case .partial: .partial
        case .notDone: .notDone
        }
    }
}

struct ExecutionObservationFingerprint: RawRepresentable, Equatable, Hashable, Sendable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }
}

struct ExecutionOutcomeConfirmation: Equatable, Hashable, Sendable {
    let scheduledBlockID: UUID
    let basedOnRevision: PlanningRevision
    let revisionScope: PlanningRevisionScope
    let observationFingerprint: ExecutionObservationFingerprint
    let outcome: ConfirmedExecutionOutcome
    let confirmedDuration: PlanningDuration?
    let confirmedAt: Date
}

enum ExecutionOutcomeConfirmationResult: Equatable, Sendable {
    case confirmed(
        record: ExecutionRecordSnapshot,
        previousRevision: PlanningRevision,
        newRevision: PlanningRevision
    )
    case stale(currentRevision: PlanningRevision)
    case correctionRequired(recordIDs: [UUID])
}

enum ExecutionOutcomeConfirmationError: Error, Equatable, Sendable {
    case targetObservationMissing(UUID)
    case outcomeRequiresPositiveDuration
    case notDoneMustNotHaveDuration
    case authoritativeDurationMismatch
    case unsupportedExecutionSource(ExecutionSource)
    case sourceLifecycleChanged(UUID)
    case observationPostconditionFailed
    case atomicWriteFailed
}

protocol ExecutionOutcomeConfirming: Sendable {
    func confirm(
        _ confirmation: ExecutionOutcomeConfirmation
    ) async throws -> ExecutionOutcomeConfirmationResult
}

protocol ExecutionOutcomeConfirmationWriting: Sendable {
    func confirmPhase7EExecutionOutcome(
        _ confirmation: ExecutionOutcomeConfirmation
    ) async throws -> ExecutionOutcomeConfirmationResult
}
