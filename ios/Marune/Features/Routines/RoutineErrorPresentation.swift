import Foundation

struct RoutineAlert: Identifiable, Equatable {
    let id = UUID()
    let message: String
}

enum RoutineErrorPresentation {
    static let genericSaveFailure = "저장하지 못했어요. 잠시 후 다시 시도해 주세요."

    static func message(for error: DomainValidationError) -> String {
        switch error {
        case .routineTitleMustNotBeEmpty:
            "루틴 제목을 입력해 주세요."
        case .routineLifeAreaRequired:
            "루틴에 카테고리를 하나 정해 주세요."
        case .routineDurationsOutOfOrder:
            "한 회 시간을 저장하지 못했어요. 다시 입력해 주세요."
        case .routineMinimumMinutesMustBePositive:
            "한 회 시간은 1분 이상이어야 해요."
        case .routineTargetOccurrencesOutOfRange:
            "주간 목표 횟수는 0회에서 7회 사이여야 해요."
        case .routineCategoryLifeAreaMismatch:
            "선택한 세부 카테고리가 이 카테고리에 속하지 않아요. 세부 카테고리를 다시 골라 주세요."
        case .cannotAssignRoutineToArchivedLifeArea:
            "보관된 카테고리에는 루틴을 둘 수 없어요. 카테고리를 먼저 복원해 주세요."
        case .cannotAssignRoutineToArchivedActivityCategory:
            "보관된 세부 카테고리에는 루틴을 둘 수 없어요. 세부 카테고리를 먼저 복원해 주세요."
        case .cannotRestoreRoutineWhileLifeAreaIsArchived:
            "루틴의 카테고리가 보관돼 있어요. 카테고리를 먼저 복원해 주세요."
        case .cannotRestoreRoutineWhileActivityCategoryIsArchived:
            "루틴의 세부 카테고리가 보관돼 있어요. 세부 카테고리를 먼저 복원해 주세요."
        case .routineReorderContainsDuplicateID:
            "순서를 바꾸지 못했어요. 목록을 새로고침한 뒤 다시 시도해 주세요."
        case .routineReorderContainsArchivedRoutine:
            "보관된 루틴과 활성 루틴은 함께 순서를 바꿀 수 없어요."
        case .routineReorderContainsDifferentPaceState:
            "루틴은 같은 페이스 안에서만 순서를 바꿀 수 있어요."
        case .routineReorderMustContainEntireActiveGroup:
            "순서를 바꾸지 못했어요. 목록을 새로고침한 뒤 다시 시도해 주세요."
        case .routinePermanentDeleteRequiresArchive:
            "루틴은 먼저 보관한 뒤 영구 삭제할 수 있어요."
        case .cannotLinkToUnavailableProject:
            DomainErrorPresentation.message(for: error)
        default:
            genericSaveFailure
        }
    }
}

extension PlanningLevel {
    /// The five words a level reads, in the weekly list and in 관리 › 루틴 (step 1 S5, S6): 반드시,
    /// 집중, 유지, 여유, 쉼. A project says 보류 for 쉼 (`ProjectLevel.koreanName`).
    var koreanName: String {
        switch self {
        case .required: "반드시"
        case .focus: "집중"
        case .maintain: "유지"
        case .optional: "여유"
        case .rest: "쉼"
        }
    }
}

extension PaceState {
    /// The word of a group of 관리 › 루틴, the level of the pace: 집중, 유지, 쉼 (step 1 S6, where it
    /// was 쉬는 중; 집중 replaced 전면 on 2026-11-22 and the stored value stays `frontline`). A routine
    /// at 반드시 is in 집중's group and one at 여유 in 유지's. The words have no icon before them.
    var routineKoreanName: String {
        PlanningLevel(pace: self).koreanName
    }
}
