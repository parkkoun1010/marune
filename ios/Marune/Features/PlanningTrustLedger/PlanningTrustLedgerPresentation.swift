import Foundation

struct PlanningTrustEventPresentation: Identifiable, Equatable, Sendable {
    let id: UUID
    let ordinal: Int64
    let title: String
    let summary: String
    let occurredAt: Date
    let details: [String]
    let isCorrupt: Bool
}

enum PlanningTrustLedgerPresentation {
    static func sources(in event: PlanningTrustEventSnapshot) -> [PlanningTrustSourceIdentity] {
        guard case .valid(let payload) = event.decoded else { return [] }
        let values: [PlanningTrustSourceIdentity?]
        switch payload {
        case .intentBatch(let value): values = value.mutations.map(\.source)
        case .scheduleProposal(let value):
            values = value.created.map(\.source) + value.moved.map(\.source)
        case .manualSchedule(let value): values = value.mutations.map(\.source)
        case .planningSource(let value): values = value.mutations.map(\.source)
        case .executionSession(let value): values = [value.source]
        case .executionOutcome(let value): values = [value.source]
        case .durationCalibration(let value): values = [value.source]
        case .restoreCompleted: values = []
        }
        return Array(Set(values.compactMap { $0 })).sorted {
            if $0.kind != $1.kind { return $0.kind.rawValue < $1.kind.rawValue }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    static func make(
        event: PlanningTrustEventSnapshot,
        titles: [PlanningTrustSourceIdentity: String]
    ) -> PlanningTrustEventPresentation {
        guard case .valid(let payload) = event.decoded else {
            return PlanningTrustEventPresentation(
                id: event.id,
                ordinal: event.localOrdinal,
                title: "읽을 수 없는 기록",
                summary: "이 기록은 읽을 수 없어요.",
                occurredAt: event.occurredAt,
                details: ["손상됐거나 더 새로운 버전에서 만든 기록일 수 있어요."],
                isCorrupt: true
            )
        }
        let sources = sources(in: event)
        let named = sources.map { source in
            titles[source] ?? deletedSourceLabel(source.kind)
        }.prefix(2).joined(separator: ", ")
        let content = describe(payload)
        return PlanningTrustEventPresentation(
            id: event.id,
            ordinal: event.localOrdinal,
            title: content.title,
            summary: [named, content.summary].filter { !$0.isEmpty }.joined(separator: " · "),
            occurredAt: event.occurredAt,
            details: content.details,
            isCorrupt: false
        )
    }

    private static func deletedSourceLabel(_ kind: PlanningTrustSourceKind) -> String {
        switch kind {
        case .lifeArea: "삭제된 카테고리"
        case .project: "삭제된 프로젝트"
        case .projectStep: "삭제된 작업"
        case .workItem: "삭제된 할 일"
        case .routine: "삭제된 루틴"
        case .recurringTimePattern: "삭제된 보호 일정"
        case .scheduledBlock, .genericSchedule: "삭제된 일정"
        }
    }

    private static func describe(
        _ payload: PlanningTrustPayload
    ) -> (title: String, summary: String, details: [String]) {
        switch payload {
        case .intentBatch(let value):
            return (
                "목표 변경",
                "변경 \(value.mutations.count)개",
                value.mutations.map { "\(operation($0.operation)) · \(target($0.afterPolicy ?? $0.beforePolicy))" }
            )
        case .scheduleProposal(let value):
            let moved = value.moved.count
            let created = value.created.count
            let adaptiveDetails = value.adaptiveEvidence?.reasonCodes.map {
                "다시 계획한 이유 · \(replanReason($0))"
            } ?? []
            let planningDetails = value.planningReasonCodes.map {
                "계획을 세운 이유 · \(planningReason($0))"
            }
            let tradeoffDetails = value.tradeoffCodes.map {
                "아직 남는 점 · \(tradeoff($0))"
            }
            return (
                value.mode == .adaptive ? "다시 세운 계획 적용" : "계획 적용",
                "새 일정 \(created)개, 이동 \(moved)개",
                [
                    "새 일정 \(created)개",
                    "이동 일정 \(moved)개",
                ] + adaptiveDetails + planningDetails + tradeoffDetails
            )
        case .manualSchedule(let value):
            return (
                "일정 직접 변경",
                "변경 \(value.mutations.count)개",
                value.mutations.map { "\(operation($0.operation)) · \(interval($0.beforeInterval, $0.afterInterval))" }
            )
        case .planningSource(let value):
            return (
                "계획 기준 변경",
                "항목 \(value.mutations.count)개",
                value.mutations.map { "\(operation($0.operation)) · 바뀐 내용 \($0.deltas.count)개" }
            )
        case .executionSession(let value):
            return (
                "실행 기록",
                operation(value.operation),
                ["진행한 시간 \(duration(value.observedDurationSeconds))"]
            )
        case .executionOutcome(let value) where value.operation == .clear:
            return ("실행 결과 기록", "기록 없음", ["\(value.beforeStateRaw.map(outcome) ?? "기록")에서 기록 없음으로"])
        case .executionOutcome(let value):
            return (
                "실행 결과 기록",
                outcome(value.afterStateRaw),
                ["결과 \(outcome(value.afterStateRaw))", "실행 시간 \(duration(value.afterDurationSeconds ?? 0))"]
            )
        case .durationCalibration(let value):
            return (
                "예상 시간 조정",
                "\(value.oldMinutes)분 → \(value.newMinutes)분",
                ["기록 \(value.evidenceCount)회", "중앙값 \(value.medianMinutes)분"]
            )
        case .restoreCompleted(let value):
            let restoredCount = value.modelCountsAfter.reduce(0) { $0 + $1.count }
            return (
                "백업 복원 완료",
                "기록 \(restoredCount)개 복원",
                []
            )
        }
    }

    private static func operation(_ value: PlanningTrustMutationOperation) -> String {
        switch value {
        case .create: "생성"
        case .update: "수정"
        case .archive: "보관"
        case .restore: "복원"
        case .delete, .cancel: "삭제"
        case .reorder: "순서 변경"
        case .clear: "목표 해제"
        case .move: "이동"
        case .supersede: "대체"
        case .lockChange: "잠금 변경"
        case .start: "시작"
        case .pause: "일시 정지"
        case .resume: "재개"
        case .finalize: "완료"
        case .correct: "정정"
        }
    }

    private static func target(_ value: PlanningTrustIntentPolicy?) -> String {
        guard let value else { return "목표 해제" }
        switch value.targetModeRaw {
        case "none": return "목표 없음"
        case "desired": return "희망 목표"
        case "band": return "최소·희망 목표"
        default: return "목표"
        }
    }

    private static func interval(
        _ before: PlanningTrustInterval?,
        _ after: PlanningTrustInterval?
    ) -> String {
        switch (before, after) {
        case (nil, .some): "일정 추가"
        case (.some, nil): "일정 제거"
        case (.some, .some): "시간 변경"
        case (nil, nil): "속성 변경"
        }
    }

    private static func outcome(_ raw: String) -> String {
        switch raw {
        case ExecutionState.completed.rawValue: "완료"
        case ExecutionState.partial.rawValue: "일부"
        case ExecutionState.notDone.rawValue: "못 함"
        case ExecutionState.inProgress.rawValue: "진행 중"
        default: "실행 상태 변경"
        }
    }

    private static func duration(_ seconds: Int) -> String {
        let minutes = max(0, seconds / 60)
        return minutes >= 60 ? "\(minutes / 60)시간 \(minutes % 60)분" : "\(minutes)분"
    }

    private static func planningReason(_ raw: String) -> String {
        switch PlanningReason(rawValue: raw) {
        case .protectsRequiredCommitment: "필수 약속 보호"
        case .restoresMinimum: "최소 목표 회복"
        case .reducesTemporalPressure: "시간 압박 완화"
        case .protectsRecovery: "회복 시간 보호"
        case .preservesProtectedTime: "보호 일정 유지"
        case .usesScarceExecutionWindow: "제한된 실행 시간 활용"
        case .reducesScheduleDisruption: "일정 변경 최소화"
        case .compensatesForLowEstimateConfidence: "예상 시간 불확실성 고려"
        case .advancesFocusDesired: "집중 목표 진전"
        case .advancesMaintainDesired: "유지 목표 진전"
        case .usesRemainingOptionalCapacity: "남은 선택 시간 활용"
        case .respectsSustainabilityGuard: "지속 가능성 보호"
        case .preservesHigherTier: "더 중요한 약속 보호"
        case .preservesCriticalWindow: "중요 시간대 보호"
        case .preservesExistingApprovedBlock: "이미 적용한 일정 유지"
        case .satisfiesDependencyOrder: "작업 순서 준수"
        case .preservesManeuverability: "변경 여지 보존"
        case nil: "계획 근거"
        }
    }

    private static func replanReason(_ canonicalCode: String) -> String {
        let components = canonicalCode.split(separator: "|", omittingEmptySubsequences: false)
        guard components.count > 1 else { return "일정 변화 반영" }
        return switch components[1] {
        case "00": "실행 결과 기록"
        case "01": "목표 배분 부족"
        case "02": "최소 목표 배분 부족"
        case "03": "필수 작업 위험"
        case "04": "필수 작업 시간 부족"
        case "05": "새 일정 충돌"
        case "06": "가능 시간대 변경"
        case "07": "작업 순서 변경"
        case "08": "진행 중 실행과 충돌"
        case "09": "더 이상 실행할 수 없는 항목"
        case "10": "실행 결과 확인 필요"
        case "11": "실행 기록 충돌"
        case "12": "계획 근거 부족"
        default: "일정 변화 반영"
        }
    }

    private static func tradeoff(_ raw: String) -> String {
        switch AllocationTradeoffKind(rawValue: raw) {
        case .protectedTime: "보호 일정"
        case .minimumConflict: "최소 목표 충돌"
        case .sustainability: "지속 가능성"
        case .scheduleDisruption: "일정 변경"
        case .capacity: "사용 가능 시간"
        case .sameTierAmbiguity: "동등한 선택지"
        case .missingDemand: "예상 시간 부족"
        case .incompleteEvidence: "계획 근거 부족"
        case .temporalRisk: "시간 위험"
        case nil: "계획 선택의 절충"
        }
    }
}
