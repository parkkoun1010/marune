import Foundation

/// What a time change asks or says, in a block's detail and on the calendar.
enum ScheduleBlockTimeChangeText {
    static func overlap(_ review: ScheduleBlockTimeChangeReview) -> String {
        var lines: [String] = []
        if !review.lifeFrameTitles.isEmpty {
            lines.append("겹치는 보호 일정: " + review.lifeFrameTitles.joined(separator: ", "))
            lines.append("바꾸면 이 시간에는 이 일정이 먼저예요.")
        }
        if !review.conflictingPlanTitles.isEmpty {
            lines.append("겹치는 계획: " + review.conflictingPlanTitles.joined(separator: ", "))
            lines.append("겹치는 계획은 계획 세우기에서 조정할 수 있어요.")
        }
        return lines.joined(separator: "\n")
    }

    static func message(_ error: Error) -> String {
        if let error = error as? ScheduleBlockTimeChangeError {
            switch error {
            case .startsBeforeNow: return "지금보다 이른 시간으로는 옮길 수 없어요."
            case .notChangeable: return "이 일정은 지금 시간을 바꿀 수 없어요."
            }
        }
        if let error = error as? DirectAddMutationError {
            switch error {
            case .scheduleConflict(.exactReality):
                return "그 시간에는 이미 정해진 일정이 있어요. 다른 시간을 골라 주세요."
            case .scheduleConflict(.flexibleProtectedTime):
                return "그 시간으로 옮기면 보호 일정을 지킬 시간이 모자라요."
            case .staleRealityReview, .invalidRealityReview:
                return "그사이 일정이 바뀌었어요. 상세를 다시 열어 주세요."
            case .persistenceFailure:
                break
            }
        }
        if let error = error as? ScheduleServiceError {
            switch error {
            case .staleScheduleBlock:
                return "그사이 일정이 바뀌었어요. 상세를 다시 열어 주세요."
            case .invalidAvailabilityWindow:
                return "이 계획은 정해진 기간 안에서만 옮길 수 있어요."
            case .projectWorkBlockExceedsDeadline:
                return "마감 뒤로는 옮길 수 없어요."
            default:
                break
            }
        }
        return "시간을 바꾸지 못했어요. 다시 시도해 주세요."
    }
}
