import Foundation
import Observation

enum MaruneNowExecutionOutcome: Equatable, Sendable {
    case done
    case notDone
    case partial(PlanningDuration)
}

struct MaruneNowExecutionActionDataSource: Sendable {
    let confirm: @Sendable (
        ScheduleBlockSnapshot,
        MaruneNowExecutionOutcome,
        Date
    ) async throws -> ExecutionRecordSnapshot
    /// Puts another outcome in the place of the record a block has, such as a mistaken 완료. Nil where
    /// a record cannot be changed.
    let correct: (@Sendable (
        ExecutionRecordSnapshot,
        MaruneNowExecutionOutcome,
        Date
    ) async throws -> ExecutionRecordSnapshot)?
    /// Takes back the record a block has, so it has none. Nil where a record cannot be taken back.
    let clear: (@Sendable (ExecutionRecordSnapshot, Date) async throws -> Void)?

    init(
        confirm: @escaping @Sendable (
            ScheduleBlockSnapshot,
            MaruneNowExecutionOutcome,
            Date
        ) async throws -> ExecutionRecordSnapshot,
        correct: (@Sendable (
            ExecutionRecordSnapshot,
            MaruneNowExecutionOutcome,
            Date
        ) async throws -> ExecutionRecordSnapshot)? = nil,
        clear: (@Sendable (ExecutionRecordSnapshot, Date) async throws -> Void)? = nil
    ) {
        self.confirm = confirm
        self.correct = correct
        self.clear = clear
    }

    init(store: ScheduleStoreActor) {
        let service = ExecutionLoggingService(store: store)
        confirm = { block, outcome, confirmedAt in
            switch outcome {
            case .done:
                // A row check means "performed", not an exact timer claim.
                // The existing percentage authority preserves that distinction
                // through ExecutionSource.plannedPercentageEstimate.
                return try await service.logPercentageExecution(
                    draft: PercentageExecutionDraft(
                        blockID: block.id,
                        percentage: 1
                    ),
                    expectedBlockUpdatedAt: block.updatedAt,
                    at: confirmedAt
                )
            case .notDone:
                return try await service.logManualExecution(
                    draft: ManualExecutionDraft(
                        blockID: block.id,
                        durationSeconds: 0,
                        state: .notDone
                    ),
                    expectedBlockUpdatedAt: block.updatedAt,
                    at: confirmedAt
                )
            case .partial(let duration):
                return try await service.logManualExecution(
                    draft: ManualExecutionDraft(
                        blockID: block.id,
                        durationSeconds: duration.minutes * 60,
                        state: .partial
                    ),
                    expectedBlockUpdatedAt: block.updatedAt,
                    at: confirmedAt
                )
            }
        }
        clear = { record, clearedAt in
            try await service.clearFinalizedExecution(
                recordID: record.id,
                expectedRecordUpdatedAt: record.updatedAt,
                at: clearedAt
            )
        }
        correct = { record, outcome, correctedAt in
            guard let blockID = record.scheduledBlockIDSnapshot else {
                throw PlanningError.invalidRequest
            }
            let replacement: ExecutionReplacementDraft = switch outcome {
            case .done:
                .percentage(PercentageExecutionDraft(blockID: blockID, percentage: 1))
            case .notDone:
                .manual(ManualExecutionDraft(blockID: blockID, durationSeconds: 0, state: .notDone))
            case .partial(let duration):
                .manual(ManualExecutionDraft(
                    blockID: blockID,
                    durationSeconds: duration.minutes * 60,
                    state: .partial
                ))
            }
            return try await service.replaceFinalizedExecution(
                recordID: record.id,
                expectedRecordUpdatedAt: record.updatedAt,
                replacement: replacement,
                at: correctedAt
            )
        }
    }

    init(
        store: ScheduleStoreActor,
        planningDataSource: PlanningCommandDataSource,
        calendar: Calendar
    ) {
        let fallback = MaruneNowExecutionActionDataSource(store: store)
        confirm = { block, outcome, confirmedAt in
            switch outcome {
            // A missed 일부 of an earlier day is past what planning observes, so it is written as it is.
            case .partial where !calendar.isDate(block.plannedEnd, inSameDayAs: confirmedAt):
                return try await fallback.confirm(block, outcome, confirmedAt)
            case .partial(let duration):
                guard let feedback = planningDataSource.executionFeedback else {
                    throw PlanningError.invalidRequest
                }
                return try await Self.confirmPartial(
                    block: block,
                    duration: duration,
                    confirmedAt: confirmedAt,
                    feedback: feedback,
                    calendar: calendar
                )
            case .done, .notDone:
                return try await fallback.confirm(block, outcome, confirmedAt)
            }
        }
        correct = fallback.correct
        clear = fallback.clear
    }

    private static func confirmPartial(
        block: ScheduleBlockSnapshot,
        duration: PlanningDuration,
        confirmedAt: Date,
        feedback: ExecutionFeedbackCommandDataSource,
        calendar: Calendar
    ) async throws -> ExecutionRecordSnapshot {
        let request = ExecutionFeedbackRequest(
            planningRequest: PlanningRequest(
                now: confirmedAt,
                horizon: try PlanningWeek(calendar: calendar).horizon(now: confirmedAt)
            ),
            triggerSource: .userRequestedRefresh
        )
        let cycle = try await feedback.evaluate(request)
        guard let observation = cycle.evaluation.observations.observations.first(where: {
            $0.scheduledBlockID == block.id
        }) else {
            throw ExecutionOutcomeConfirmationError.targetObservationMissing(block.id)
        }
        let confirmation = ExecutionOutcomeConfirmation(
            scheduledBlockID: block.id,
            basedOnRevision: cycle.evaluation.assessment.basedOnRevision,
            revisionScope: cycle.evaluation.assessment.evaluatedScope,
            observationFingerprint: ExecutionObservationFingerprintGenerator.make(
                observation: observation
            ),
            outcome: .partial,
            confirmedDuration: duration,
            confirmedAt: confirmedAt
        )
        switch try await feedback.confirm(confirmation) {
        case .confirmed(let record, _, _):
            return record
        case .stale:
            throw PlanningError.inconsistentSnapshot("staleExecutionConfirmation")
        case .correctionRequired:
            throw ExecutionOutcomeConfirmationError.observationPostconditionFailed
        }
    }
}

enum MaruneNowExecutionActionState: Equatable, Sendable {
    case idle
    case confirming(blockID: UUID, outcome: MaruneNowExecutionOutcome)
    case confirmed(blockID: UUID, outcome: MaruneNowExecutionOutcome)
    case clearing(blockID: UUID)
    case cleared(blockID: UUID)
    case failed(blockID: UUID)
}

@MainActor
@Observable
final class MaruneNowExecutionActionCoordinator {
    private(set) var state: MaruneNowExecutionActionState = .idle

    private let dataSource: MaruneNowExecutionActionDataSource

    init(dataSource: MaruneNowExecutionActionDataSource) {
        self.dataSource = dataSource
    }

    var canCorrect: Bool { dataSource.correct != nil }

    func confirm(
        _ outcome: MaruneNowExecutionOutcome,
        block: ScheduleBlockSnapshot,
        at confirmedAt: Date
    ) async -> Bool {
        let dataSource = dataSource
        return await write(outcome, blockID: block.id) {
            try await dataSource.confirm(block, outcome, confirmedAt)
        }
    }

    /// Changes the record of a block to another outcome.
    func correct(
        _ record: ExecutionRecordSnapshot,
        to outcome: MaruneNowExecutionOutcome,
        blockID: UUID,
        at correctedAt: Date
    ) async -> Bool {
        guard let correct = dataSource.correct else { return false }
        return await write(outcome, blockID: blockID) {
            try await correct(record, outcome, correctedAt)
        }
    }

    /// Takes back the record of a block, so it has none.
    func clear(_ record: ExecutionRecordSnapshot, blockID: UUID, at clearedAt: Date) async -> Bool {
        guard let clear = dataSource.clear, !isConfirming(blockID) else { return false }
        state = .clearing(blockID: blockID)
        do {
            try await clear(record, clearedAt)
            state = .cleared(blockID: blockID)
            return true
        } catch {
            state = .failed(blockID: blockID)
            return false
        }
    }

    private func write(
        _ outcome: MaruneNowExecutionOutcome,
        blockID: UUID,
        _ write: () async throws -> ExecutionRecordSnapshot
    ) async -> Bool {
        guard !isConfirming(blockID) else { return false }
        state = .confirming(blockID: blockID, outcome: outcome)
        do {
            let record = try await write()
            guard record.scheduledBlockIDSnapshot == blockID else {
                state = .failed(blockID: blockID)
                return false
            }
            let expectedState: ExecutionState
            switch outcome {
            case .done: expectedState = .completed
            case .notDone: expectedState = .notDone
            case .partial: expectedState = .partial
            }
            guard record.executionState == expectedState else {
                state = .failed(blockID: blockID)
                return false
            }
            state = .confirmed(blockID: blockID, outcome: outcome)
            return true
        } catch {
            state = .failed(blockID: blockID)
            return false
        }
    }

    var canClear: Bool { dataSource.clear != nil }

    func isConfirming(_ blockID: UUID) -> Bool {
        switch state {
        case .confirming(let value, _), .clearing(let value): value == blockID
        case .idle, .confirmed, .cleared, .failed: false
        }
    }
}
