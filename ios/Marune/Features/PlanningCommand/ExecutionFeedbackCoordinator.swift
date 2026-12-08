import Foundation
import Observation

struct ExecutionFeedbackCommandDataSource: Sendable {
    let evaluate: @Sendable (
        ExecutionFeedbackRequest
    ) async throws -> PlanningCommandExecutionFeedbackCycle
    let isCurrent: @Sendable (
        PlanningRevisionScope,
        PlanningRevision
    ) async throws -> Bool
    let confirm: @Sendable (
        ExecutionOutcomeConfirmation
    ) async throws -> ExecutionOutcomeConfirmationResult
}

@MainActor
@Observable
final class ExecutionFeedbackCoordinator {
    private(set) var state: ExecutionFeedbackState = .quiet
    private(set) var hasPlanAdjustmentNeed = false

    private let dataSource: ExecutionFeedbackCommandDataSource
    private let calendar: Calendar
    private let now: @Sendable () -> Date
    private let mapper = ExecutionFeedbackPresentationMapper()
    private var operationTask: Task<Void, Never>?
    private var operationSerial = 0
    private var lastRequest: ExecutionFeedbackRequest?
    private var lastPlanAdjustmentCycle: PlanningCommandExecutionFeedbackCycle?

    init(
        dataSource: ExecutionFeedbackCommandDataSource,
        calendar: Calendar,
        now: @escaping @Sendable () -> Date
    ) {
        self.dataSource = dataSource
        self.calendar = calendar
        self.now = now
    }

    var isBusy: Bool {
        if case .evaluating = state { return true }
        return false
    }

    func refresh(trigger: ExecutionFeedbackTriggerSource) {
        let request: ExecutionFeedbackRequest
        do {
            request = try makeRequest(trigger: trigger)
        } catch {
            publishFailure()
            return
        }
        refresh(request: request)
    }

    /// A direct, user-requested plan adjustment may use the same bounded
    /// candidate-time authority as the existing Planning Interaction. The
    /// refresh remains read-only and the returned review still passes the
    /// existing Phase 7 freshness check before it becomes actionable.
    func refreshPlanAdjustmentNeed() {
        do {
            refresh(request: try makeRequest(
                trigger: .scheduleChanged,
                capacityAuthority: .userRequestedCandidateTime
            ))
        } catch {
            publishFailure()
        }
    }

    func openFreshPlanAdjustmentReview() async -> ExecutionFeedbackReviewEntry? {
        guard case .review(let entry) = await openFreshPlanAdjustmentDestination() else {
            return nil
        }
        return entry
    }

    func openFreshPlanAdjustmentDestination() async
        -> ExecutionFeedbackPlanAdjustmentDestination? {
        do {
            refresh(request: try makeRequest(
                trigger: .scheduleChanged,
                capacityAuthority: .userRequestedCandidateTime
            ))
        } catch {
            publishFailure()
            return nil
        }
        await waitForCurrentOperation()
        guard hasPlanAdjustmentNeed else { return nil }
        switch state {
        case .suggestionAvailable, .replanRequired:
            guard let entry = await openReview() else { return nil }
            return .review(entry)
        case .clarificationRequired, .durationRequired, .planningDeferred:
            guard let cycle = lastPlanAdjustmentCycle,
                  let request = lastRequest else { return nil }
            return .prerequisite(ExecutionFeedbackPlanAdjustmentPrerequisite(
                state: state,
                session: cycle.session,
                request: request
            ))
        default:
            return nil
        }
    }

    func openReview() async -> ExecutionFeedbackReviewEntry? {
        let presentation: AdaptivePlanningPresentation
        switch state {
        case .suggestionAvailable(let value), .replanRequired(let value):
            presentation = value
        default:
            return nil
        }
        let serial = nextSerial(cancelCurrent: true)
        do {
            let current = try await dataSource.isCurrent(
                presentation.reviewEntry.assessment.evaluatedScope,
                presentation.reviewEntry.assessment.basedOnRevision
            )
            guard owns(serial) else { return nil }
            if current {
                state = .quiet
                return presentation.reviewEntry
            }
            if let lastRequest { refresh(request: lastRequest) }
            return nil
        } catch {
            guard owns(serial) else { return nil }
            publishFailure()
            return nil
        }
    }

    func presentPlanAdjustmentPrerequisite(
        _ prerequisite: ExecutionFeedbackPlanAdjustmentPrerequisite
    ) {
        switch prerequisite.state {
        case .clarificationRequired, .durationRequired, .planningDeferred:
            cancel()
            hasPlanAdjustmentNeed = true
            lastPlanAdjustmentCycle = nil
            lastRequest = prerequisite.request
            state = prerequisite.state
        default:
            break
        }
    }

    func chooseOutcome(_ outcome: ConfirmedExecutionOutcome) {
        guard case .clarificationRequired(let presentation) = state,
              presentation.kind == .outcomeRequired else { return }
        if outcome != .notDone, presentation.selection.authoritativeDuration == nil {
            state = .durationRequired(ExecutionDurationInputPresentation(
                clarification: presentation,
                outcome: outcome,
                prompt: outcome == .completed
                    ? "완료한 실제 시간을 입력해 주세요."
                    : "실제로 진행한 시간을 입력해 주세요."
            ))
            return
        }
        confirm(
            presentation: presentation,
            outcome: outcome,
            duration: nil
        )
    }

    func submitDuration(minutes: Int) {
        guard case .durationRequired(let value) = state,
              let duration = try? PlanningDuration(minutes: minutes),
              duration.minutes > 0 else { return }
        confirm(
            presentation: value.clarification,
            outcome: value.outcome,
            duration: duration
        )
    }

    func cancelDurationInput() {
        guard case .durationRequired(let value) = state else { return }
        state = .clarificationRequired(value.clarification)
    }

    func answerLater() {
        switch state {
        case .clarificationRequired, .durationRequired:
            cancel()
            state = .quiet
        default:
            break
        }
    }

    func retryCorrectionCheck() {
        guard case .clarificationRequired(let value) = state,
              value.kind == .conflictingEvidence else { return }
        refresh(trigger: .executionCorrected)
    }

    func cancel() {
        operationSerial += 1
        operationTask?.cancel()
        operationTask = nil
    }

    func waitForCurrentOperation() async {
        while true {
            let serial = operationSerial
            let task = operationTask
            await task?.value
            if serial == operationSerial { return }
        }
    }

    private func refresh(request: ExecutionFeedbackRequest) {
        lastRequest = request
        let serial = nextSerial(cancelCurrent: true)
        hasPlanAdjustmentNeed = false
        lastPlanAdjustmentCycle = nil
        state = .evaluating
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let cycle = try await dataSource.evaluate(request)
                guard self.owns(serial) else { return }
                let mapped = try self.mapper.map(cycle, trigger: request.triggerSource)
                let isFresh: Bool
                if case .assessmentStale = cycle.evaluation.adaptiveResult.disposition {
                    isFresh = false
                } else {
                    isFresh = true
                }
                self.hasPlanAdjustmentNeed = isFresh
                    && cycle.evaluation.assessment.hasFutureScheduleConflict
                self.lastPlanAdjustmentCycle = self.hasPlanAdjustmentNeed ? cycle : nil
                self.state = mapped
            } catch is CancellationError {
                return
            } catch {
                guard self.owns(serial) else { return }
                self.publishFailure()
            }
        }
    }

    private func confirm(
        presentation: ExecutionClarificationPresentation,
        outcome: ConfirmedExecutionOutcome,
        duration: PlanningDuration?
    ) {
        let confirmedAt = now()
        let confirmation = ExecutionOutcomeConfirmation(
            scheduledBlockID: presentation.selection.need.scheduledBlockID,
            basedOnRevision: presentation.cycle.evaluation.assessment.basedOnRevision,
            revisionScope: presentation.cycle.evaluation.assessment.evaluatedScope,
            observationFingerprint: presentation.selection.observationFingerprint,
            outcome: outcome,
            confirmedDuration: duration,
            confirmedAt: confirmedAt
        )
        let serial = nextSerial(cancelCurrent: true)
        state = .evaluating
        operationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await dataSource.confirm(confirmation)
                guard self.owns(serial) else { return }
                switch result {
                case .confirmed:
                    self.refreshAfterConfirmation(trigger: .executionFinalized)
                case .stale:
                    self.refreshAfterConfirmation(trigger: .userRequestedRefresh)
                case .correctionRequired(let recordIDs):
                    var correction = presentation
                    correction = ExecutionClarificationPresentation(
                        id: correction.id,
                        selection: ExecutionClarificationSelection(
                            need: ExecutionClarificationNeed(
                                scheduledBlockID: correction.selection.need.scheduledBlockID,
                                commitmentID: correction.selection.need.commitmentID,
                                kind: .conflictingEvidence
                            ),
                            observation: correction.selection.observation,
                            observationFingerprint: correction.selection.observationFingerprint,
                            authoritativeDuration: correction.selection.authoritativeDuration
                        ),
                        cycle: correction.cycle,
                        title: correction.title,
                        detail: "서로 다른 기록이 아직 남아 있어요. 기록을 고친 뒤 다시 확인해 주세요.",
                        correctionRecordIDs: recordIDs
                    )
                    self.state = .clarificationRequired(correction)
                }
            } catch {
                guard self.owns(serial) else { return }
                self.publishFailure()
            }
        }
    }

    private func makeRequest(
        trigger: ExecutionFeedbackTriggerSource,
        capacityAuthority: PlanningCapacityAuthority = .explicitFactsOnly
    ) throws -> ExecutionFeedbackRequest {
        let referenceNow = now()
        return ExecutionFeedbackRequest(
            planningRequest: PlanningRequest(
                now: referenceNow,
                horizon: try PlanningWeek(calendar: calendar).horizon(now: referenceNow),
                capacityAuthority: capacityAuthority
            ),
            triggerSource: trigger
        )
    }

    private func refreshAfterConfirmation(trigger: ExecutionFeedbackTriggerSource) {
        let capacityAuthority = lastRequest?.planningRequest.capacityAuthority
            ?? .explicitFactsOnly
        do {
            refresh(request: try makeRequest(
                trigger: trigger,
                capacityAuthority: capacityAuthority
            ))
        } catch {
            publishFailure()
        }
    }

    private func nextSerial(cancelCurrent: Bool) -> Int {
        operationSerial += 1
        if cancelCurrent { operationTask?.cancel() }
        return operationSerial
    }

    private func owns(_ serial: Int) -> Bool {
        !Task.isCancelled && operationSerial == serial
    }

    private func failure() -> ExecutionFeedbackState {
        .failed(ExecutionFeedbackFailurePresentation(
            title: "진행 상황을 확인하지 못했어요",
            detail: "다시 확인해 주세요."
        ))
    }

    private func publishFailure() {
        hasPlanAdjustmentNeed = false
        lastPlanAdjustmentCycle = nil
        state = failure()
    }
}
