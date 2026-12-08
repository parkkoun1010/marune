import Foundation

struct ProjectAlert: Identifiable, Equatable {
    let id = UUID()
    let message: String
}

enum ProjectErrorPresentation {
    static let genericSaveFailure = "저장하지 못했어요. 잠시 후 다시 시도해 주세요."

    static func message(for error: DomainValidationError) -> String {
        switch error {
        case .projectTitleMustNotBeEmpty:
            "프로젝트 제목을 입력해 주세요."
        case .projectLifeAreaRequired:
            "프로젝트에 카테고리를 하나 정해 주세요."
        case .projectStepTitleMustNotBeEmpty:
            "할 일 제목을 입력해 주세요."
        case .cannotAssignProjectToArchivedLifeArea:
            "보관된 카테고리에는 프로젝트를 둘 수 없어요. 카테고리를 먼저 복원해 주세요."
        case .cannotRestoreProjectWhileLifeAreaIsArchived:
            "프로젝트의 카테고리가 보관돼 있어요. 카테고리를 먼저 복원해 주세요."
        case .cannotModifyStepsOfArchivedProject:
            "보관된 프로젝트의 할 일은 바꿀 수 없어요. 프로젝트를 먼저 복원해 주세요."
        case .projectReorderContainsDuplicateID:
            "순서를 바꾸지 못했어요. 목록을 새로고침한 뒤 다시 시도해 주세요."
        case .projectReorderContainsArchivedProject:
            "보관된 프로젝트와 활성 프로젝트는 함께 순서를 바꿀 수 없어요."
        case .projectReorderContainsDifferentPaceState:
            "프로젝트는 같은 분류 안에서만 순서를 바꿀 수 있어요."
        case .projectReorderMustContainEntireActiveGroup:
            "순서를 바꾸지 못했어요. 목록을 새로고침한 뒤 다시 시도해 주세요."
        case .projectStepReorderContainsDuplicateID:
            "순서를 바꾸지 못했어요. 목록을 새로고침한 뒤 다시 시도해 주세요."
        case .projectStepReorderContainsDifferentProject:
            "할 일은 같은 프로젝트 안에서만 순서를 바꿀 수 있어요."
        case .projectStepReorderMustContainEntireProject:
            "순서를 바꾸지 못했어요. 목록을 새로고침한 뒤 다시 시도해 주세요."
        case .projectStepEstimatedMinutesMustBeNonnegative:
            "예상 시간은 0분 이상이어야 해요."
        case .projectPermanentDeleteRequiresArchive:
            "프로젝트는 먼저 보관한 뒤 영구 삭제할 수 있어요."
        case .cannotAssignArchivedActivityCategory, .activityCategoryLifeAreaMismatch:
            DomainErrorPresentation.message(for: error)
        default:
            genericSaveFailure
        }
    }
}

extension ProjectClassification {
    var koreanName: String {
        switch self {
        case .focus: "집중"
        case .maintenance: "유지"
        case .onHold: "보류"
        case .completed: "완료"
        }
    }
}

extension ProjectLevel {
    /// 반드시, 집중, 유지, 여유, 보류, 완료 (step 1 S6): the weekly list's words, with 보류 for 쉼 and 완료
    /// apart.
    var koreanName: String {
        switch self {
        case .required: PlanningLevel.required.koreanName
        case .focus: PlanningLevel.focus.koreanName
        case .maintenance: PlanningLevel.maintain.koreanName
        case .optional: PlanningLevel.optional.koreanName
        case .onHold: ProjectClassification.onHold.koreanName
        case .completed: ProjectClassification.completed.koreanName
        }
    }
}

extension WorkItemStage {
    var koreanName: String {
        switch self {
        case .notStarted: "시작 전"
        case .inProgress: "진행 중"
        case .onHold: "보류"
        case .completed: "완료"
        }
    }

    /// The glyph at the start of a task's row, one for each of the four.
    var systemImage: String {
        switch self {
        case .notStarted: "circle"
        case .inProgress: "circle.lefthalf.filled"
        case .onHold: "pause.circle"
        case .completed: "checkmark.circle.fill"
        }
    }
}

/// A stored status is shown as its stage: 막힘 and 제외 both read 보류 (2026-11-22).
extension WorkItemStatus {
    var koreanName: String {
        stage.koreanName
    }

    var systemImage: String {
        stage.systemImage
    }
}
