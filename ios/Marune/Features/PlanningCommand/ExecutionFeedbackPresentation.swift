import CryptoKit
import Foundation

struct PlanningCommandExecutionFeedbackCycle: Equatable, Sendable {
    let evaluation: ExecutionFeedbackEvaluation
    let reality: PlanningRealitySnapshot

    var session: PlanningCommandSession {
        PlanningCommandSession(
            loaded: PlanningCommandLoadedContext(
                build: evaluation.build,
                reality: reality
            ),
            confirmedIntents: evaluation.build.snapshot.intentInputs
        )
    }
}

struct ExecutionFeedbackPresentationID: RawRepresentable, Equatable, Hashable, Sendable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }
}

struct ExecutionClarificationPresentation: Equatable, Sendable {
    let id: ExecutionFeedbackPresentationID
    let selection: ExecutionClarificationSelection
    let cycle: PlanningCommandExecutionFeedbackCycle
    let title: String
    let detail: String
    let correctionRecordIDs: [UUID]

    var kind: ExecutionClarificationKind { selection.need.kind }
}

struct ExecutionDurationInputPresentation: Equatable, Sendable {
    let clarification: ExecutionClarificationPresentation
    let outcome: ConfirmedExecutionOutcome
    let prompt: String
}

struct AdaptivePlanningDeferralPresentation: Equatable, Sendable {
    let id: ExecutionFeedbackPresentationID
    let scheduledBlockIDs: [UUID]
    let title: String
    let detail: String
}

struct ExecutionFeedbackReviewEntry: Equatable, Sendable {
    let assessment: ReplanNeedAssessment
    let outcome: PlanningOutcome
    let session: PlanningCommandSession
    let triggerReasons: [AdaptiveTriggerReason]
}

/// Why an adaptive review opened, in words that name what it is about (박건, 2026-11-30).
struct AdaptiveTriggerReason: Equatable, Hashable, Sendable {
    let text: String
    /// An overlap with another schedule, which 계획 제안 already shows as the row above what
    /// moves, so its card does not say it again.
    let isShownByRows: Bool
}

struct AdaptivePlanningPresentation: Equatable, Sendable {
    let id: ExecutionFeedbackPresentationID
    let reviewEntry: ExecutionFeedbackReviewEntry
    let title: String
    let detail: String
    let actionTitle: String
}

struct ExecutionFeedbackFailurePresentation: Equatable, Sendable {
    let title: String
    let detail: String
}

enum ExecutionFeedbackState: Equatable, Sendable {
    case quiet
    case evaluating
    case clarificationRequired(ExecutionClarificationPresentation)
    case durationRequired(ExecutionDurationInputPresentation)
    case planningDeferred(AdaptivePlanningDeferralPresentation)
    case suggestionAvailable(AdaptivePlanningPresentation)
    case replanRequired(AdaptivePlanningPresentation)
    case noMaterialChange
    case failed(ExecutionFeedbackFailurePresentation)
}

struct ExecutionFeedbackPlanAdjustmentPrerequisite: Equatable, Sendable {
    let state: ExecutionFeedbackState
    let session: PlanningCommandSession
    let request: ExecutionFeedbackRequest
}

enum ExecutionFeedbackPlanAdjustmentDestination: Equatable, Sendable {
    case review(ExecutionFeedbackReviewEntry)
    case prerequisite(ExecutionFeedbackPlanAdjustmentPrerequisite)
}

extension ReplanNeedAssessment {
    var hasFutureScheduleConflict: Bool {
        reasons.contains { reason in
            switch reason {
            case .futureScheduleConflict, .futureRecurringConflict: true
            default: false
            }
        }
    }
}

struct ExecutionFeedbackPresentationMapper: Sendable {
    func map(
        _ cycle: PlanningCommandExecutionFeedbackCycle,
        trigger: ExecutionFeedbackTriggerSource
    ) throws -> ExecutionFeedbackState {
        let evaluation = cycle.evaluation
        let identity = identity(for: evaluation)
        switch evaluation.adaptiveResult.disposition {
        case .noAction:
            return .quiet

        case .clarificationRequired(let needs):
            guard let selected = try ExecutionClarificationSelector().select(
                from: needs,
                evaluation: evaluation
            ) else {
                throw PlanningError.internalInvariantViolation("missingClarificationSelection")
            }
            let title = blockTitle(selected.need.scheduledBlockID, reality: cycle.reality)
            let detail: String
            switch selected.need.kind {
            case .outcomeRequired:
                detail = "남은 계획을 살펴보는 데 필요해요."
            case .conflictingEvidence:
                detail = "이 일정에 서로 다른 기록이 있어요."
            }
            return .clarificationRequired(ExecutionClarificationPresentation(
                id: identity,
                selection: selected,
                cycle: cycle,
                title: title,
                detail: detail,
                correctionRecordIDs: conflictRecordIDs(selected.observation)
            ))

        case .planningDeferred(.ongoingExecutionActive(let ids)):
            return .planningDeferred(AdaptivePlanningDeferralPresentation(
                id: identity,
                scheduledBlockIDs: ids,
                title: "현재 작업이 진행 중이에요",
                detail: "작업이 끝나면 남은 계획을 살펴볼 수 있어요."
            ))

        case .planningOutcome(let outcome):
            let reasons = triggerReasons(evaluation.assessment.reasons, cycle: cycle)
            let presentation = AdaptivePlanningPresentation(
                id: identity,
                reviewEntry: ExecutionFeedbackReviewEntry(
                    assessment: evaluation.assessment,
                    outcome: outcome,
                    session: cycle.session,
                    triggerReasons: reasons
                ),
                title: evaluation.assessment.level == .replanRequired
                    ? "계획을 조정해야 해요"
                    : "계획을 다시 세울 수 있어요",
                detail: cardDetail(outcome: outcome),
                actionTitle: outcome.isResolution ? "할 수 있는 일 보기" : "옮길 계획 보기"
            )
            return evaluation.assessment.level == .replanRequired
                ? .replanRequired(presentation)
                : .suggestionAvailable(presentation)

        case .noMaterialChange:
            return trigger.isUserInitiated ? .noMaterialChange : .quiet

        case .minimumCoverageUnplaceable:
            // "No change needed" would be false while a minimum is short, so
            // even a user-requested check stays quiet. Planning places it.
            return .quiet

        case .assessmentStale:
            return .failed(ExecutionFeedbackFailurePresentation(
                title: "계획이 바뀌었어요",
                detail: "이전 결과는 맞지 않아요. 다시 확인해 주세요."
            ))
        }
    }

    /// One line for each reason the review opened for, each line once. A record that changes
    /// nothing ahead is no reason. A name leads its line and the word after it carries the
    /// particle, so the line reads right whatever the name ends in.
    func triggerReasons(
        _ reasons: [ReplanNeedReason],
        cycle: PlanningCommandExecutionFeedbackCycle
    ) -> [AdaptiveTriggerReason] {
        let titles = TitleIndex(reality: cycle.reality)
        let sources = Dictionary(
            cycle.session.context.commitments.map { ($0.id, $0.source) },
            uniquingKeysWith: { first, _ in first }
        )
        let times = Dictionary(
            cycle.evaluation.build.snapshot.recurringTimePatterns.map { ($0.id, $0.label) },
            uniquingKeysWith: { first, _ in first }
        )
        func commitment(_ id: CommitmentID?) -> String? {
            id.flatMap { sources[$0] }.map(titles.title(for:))
        }
        func lead(_ name: String?) -> String { name.map { "\($0) " } ?? "" }
        var seen: Set<String> = []
        return reasons.compactMap { reason in
            var isShownByRows = false
            let text: String
            switch reason {
            case .executionObservedWithoutPlanningImpact:
                return nil
            case .routinePeriodTargetExceeded(let evidence):
                text = "\(lead(titles.routineTitles[evidence.routineID]))일정이 목표보다 많아요."
            case .targetCoverageLost(let id):
                text = "\(lead(commitment(id)))기록이 계획보다 적어요."
            case .minimumCoverageLost(let id, _):
                text = "\(lead(commitment(id)))일정이 이번 주 최소보다 적어요."
            case .requiredWorkAtRisk(let id, .none):
                // No record fell short: the required work has a blocked step.
                text = commitment(id).map { "\($0)에 막힌 일이 있어요." } ?? "막힌 일이 있어요."
            case .requiredWorkAtRisk(let id, .some):
                text = "\(lead(commitment(id)))기록이 계획보다 적어요."
            case .requiredWorkInfeasible(let id, _):
                text = "지금 일정으로는 \(lead(commitment(id)))시간을 다 넣기 어려워요."
            case let .futureScheduleConflict(blockID, conflictingID, _, _):
                isShownByRows = true
                // Either block may come first, so the line names them as a pair.
                let names = [blockID, conflictingID].compactMap { titles.blockTitles[$0] }
                text = names.count == 2
                    ? "\(names[0]) 일정과 \(names[1]) 일정이 겹쳐요."
                    : "\(lead(names.first))일정이 다른 일정과 겹쳐요."
            case let .futureRecurringConflict(blockID, patternID, _):
                // A 보호 일정 is not a scheduled block, so no row shows it.
                let time = times[patternID].map { "\($0) 시간과" } ?? "보호 일정과"
                text = "\(lead(titles.blockTitles[blockID]))일정이 \(time) 겹쳐요."
            case .futureScheduleOutsideValidWindow(let blockID, _, _):
                text = "\(lead(titles.blockTitles[blockID]))일정이 할 수 있는 기간을 벗어났어요."
            case .dependencyInvalidated(let blockID, _, _, _):
                text = "\(lead(titles.blockTitles[blockID]))일정이 먼저 할 일보다 앞에 있어요."
            case .ongoingExecutionConflict(let ongoingID, _, _):
                text = "지금 하는 \(lead(titles.blockTitles[ongoingID]))일정이 다음 계획과 겹쳐요."
            case .futureSourceNoLongerExecutable(let blockID, _):
                text = "\(lead(titles.blockTitles[blockID]))일정을 더 할 수 없어요."
            case .executionOutcomeConfirmationRequired(let blockID, _):
                text = "\(lead(titles.blockTitles[blockID]))결과를 기록해야 계획을 세울 수 있어요."
            case .conflictingExecutionEvidence(let blockID, _):
                text = titles.blockTitles[blockID].map { "\($0)에 서로 다른 기록이 있어요." } ?? "서로 다른 기록이 있어요."
            case .planningEvidenceIncomplete(let id):
                text = "\(lead(commitment(id)))계획에 필요한 정보가 부족해요."
            }
            guard seen.insert(text).inserted else { return nil }
            return AdaptiveTriggerReason(text: text, isShownByRows: isShownByRows)
        }
    }

    func identity(
        for evaluation: ExecutionFeedbackEvaluation
    ) -> ExecutionFeedbackPresentationID {
        var values = [
            "phase7e-feedback-presentation-v1",
            String(evaluation.assessment.level.rawValue),
        ]
        values += evaluation.assessment.reasons.map(\.canonicalOrderKey)
        values += evaluation.assessment.affectedCommitments.map(\.rawValue)
        values += evaluation.assessment.affectedScheduledBlocks.map {
            $0.uuidString.lowercased()
        }
        values += dispositionComponents(evaluation.adaptiveResult.disposition)
        let digest = SHA256.hash(data: Data(values.joined(separator: "\n").utf8)).map {
            String(format: "%02x", $0)
        }.joined()
        return ExecutionFeedbackPresentationID(rawValue: digest)
    }

    private func dispositionComponents(
        _ disposition: AdaptiveReplanDisposition
    ) -> [String] {
        switch disposition {
        case .noAction:
            return ["noAction"]
        case .noMaterialChange:
            return ["noMaterialChange"]
        case .minimumCoverageUnplaceable:
            return ["minimumCoverageUnplaceable"]
        case .assessmentStale:
            return ["assessmentStale"]
        case .clarificationRequired(let needs):
            return ["clarification"] + needs.map(\.canonicalOrderKey).sorted()
        case .planningDeferred(.ongoingExecutionActive(let ids)):
            return ["deferred"] + ids.sorted { $0.uuidString < $1.uuidString }.map {
                $0.uuidString.lowercased()
            }
        case .planningOutcome(.resolutionRequired(let options)):
            return ["resolution"] + options.map(\.id).sorted()
        case .planningOutcome(.noAdditionalTime(let result)):
            return [
                "noAdditionalTime",
                result.request.workItemID.uuidString.lowercased(),
                String(result.existingCoverage?.duration.minutes ?? 0),
            ]
        case .planningOutcome(.proposals(let set)):
            let proposals = (set.primary.map { [$0] } ?? []) + set.alternatives
            var values = ["proposals", String(set.primary != nil)]
            for proposal in proposals.sorted(by: { $0.id < $1.id }) {
                values.append(proposal.allocationPlanKey)
                values.append(String(proposal.scheduleCandidates.count))
                values.append(String(proposal.existingBlockChanges.count))
                for candidate in proposal.scheduleCandidates.sorted(
                    by: PlacementIdentity.candidateOrder
                ) {
                    values.append(candidateComponent(candidate))
                }
                for change in proposal.existingBlockChanges.sorted(
                    by: PlacementIdentity.changeOrder
                ) {
                    values.append(changeComponent(change))
                }
                if !proposal.existingBlockCancellations.isEmpty {
                    values.append("cancelled")
                    values += proposal.existingBlockCancellations.sorted(
                        by: PlacementIdentity.cancellationOrder
                    ).map { $0.blockID.uuidString.lowercased() }
                }
            }
            return values
        }
    }

    private func candidateComponent(_ candidate: ScheduleCandidate) -> String {
        let start = candidate.interval.start.timeIntervalSinceReferenceDate
        let end = candidate.interval.end.timeIntervalSinceReferenceDate
        return "\(candidate.workItemID.rawValue)|\(start)|\(end)"
    }

    private func changeComponent(_ change: ExistingBlockChange) -> String {
        let identifier = change.blockID.uuidString.lowercased()
        let start = change.after.start.timeIntervalSinceReferenceDate
        let end = change.after.end.timeIntervalSinceReferenceDate
        return "\(identifier)|\(start)|\(end)"
    }

    private func blockTitle(_ id: UUID, reality: PlanningRealitySnapshot) -> String {
        reality.scheduledBlocks.first(where: { $0.id == id })?.displayTitle ?? "예정했던 일정"
    }

    private func cardDetail(outcome: PlanningOutcome) -> String {
        switch outcome {
        case .noAdditionalTime:
            return "추가할 일정이 없어요."
        case .resolutionRequired:
            return "지금 조건으로는 계획을 만들지 못했어요."
        case .proposals(let set):
            let proposals = (set.primary.map { [$0] } ?? []) + set.alternatives
            let created = proposals.map { $0.scheduleCandidates.count }.max() ?? 0
            let moved = proposals.map { $0.existingBlockChanges.count }.max() ?? 0
            let cancelled = proposals.map { $0.existingBlockCancellations.count }.max() ?? 0
            guard cancelled > 0 else {
                return "새 일정 최대 \(created)개와 이동 최대 \(moved)개를 검토할 수 있어요."
            }
            return "새 일정 최대 \(created)개, 이동 최대 \(moved)개, 쉬는 회차 최대 \(cancelled)개를 검토할 수 있어요."
        }
    }

    private func conflictRecordIDs(_ observation: PlanExecutionObservation) -> [UUID] {
        guard case .conflicting(let evidence) = observation.executionEvidence else { return [] }
        return evidence.recordIDs.sorted { $0.uuidString < $1.uuidString }
    }
}

private extension PlanningOutcome {
    var isResolution: Bool {
        if case .resolutionRequired = self { return true }
        return false
    }
}
