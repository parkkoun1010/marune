import Foundation

struct ExecutionOutcomeConfirmationService: ExecutionOutcomeConfirming, Sendable {
    private let writer: any ExecutionOutcomeConfirmationWriting

    init(writer: any ExecutionOutcomeConfirmationWriting) {
        self.writer = writer
    }

    init(store: ScheduleStoreActor) {
        writer = store
    }

    func confirm(
        _ confirmation: ExecutionOutcomeConfirmation
    ) async throws -> ExecutionOutcomeConfirmationResult {
        guard confirmation.revisionScope.referenceNow
                == confirmation.revisionScope.readRequest.now else {
            throw PlanningError.inconsistentSnapshot("executionConfirmationScopeMismatch")
        }
        switch confirmation.outcome {
        case .completed, .partial:
            if let duration = confirmation.confirmedDuration, duration.minutes <= 0 {
                throw ExecutionOutcomeConfirmationError.outcomeRequiresPositiveDuration
            }
        case .notDone:
            guard confirmation.confirmedDuration == nil else {
                throw ExecutionOutcomeConfirmationError.notDoneMustNotHaveDuration
            }
        }
        return try await writer.confirmPhase7EExecutionOutcome(confirmation)
    }
}
