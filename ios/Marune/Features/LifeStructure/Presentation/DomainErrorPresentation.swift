import Foundation

struct LifeStructureAlert: Identifiable, Equatable {
    let id = UUID()
    let message: String
}

enum DomainErrorPresentation {
    static let genericSaveFailure = "저장하지 못했어요. 잠시 후 다시 시도해 주세요."

    static func message(for error: DomainValidationError) -> String {
        switch error {
        case .lifeAreaNameMustNotBeEmpty:
            "카테고리 이름을 입력해 주세요."
        case .activityCategoryNameMustNotBeEmpty:
            "세부 카테고리 이름을 입력해 주세요."
        case .cannotAssignCategoryToArchivedLifeArea:
            "보관된 카테고리에는 세부 카테고리를 둘 수 없어요. 카테고리를 먼저 복원해 주세요."
        case .cannotRestoreCategoryWhileLifeAreaIsArchived:
            "이 세부 카테고리가 속한 카테고리가 보관돼 있어요. 그 카테고리를 먼저 복원해 주세요."
        case .lifeAreaArchiveBlocked(
            let activeCategories,
            let activeProjects,
            let activeRoutines,
            let activeStandaloneWorkItems
        ):
            "이 카테고리에 세부 카테고리 \(activeCategories)개, 프로젝트 \(activeProjects)개, 루틴 \(activeRoutines)개, 할 일 \(activeStandaloneWorkItems)개가 남아 있어요. 먼저 다른 카테고리로 옮기거나 끝내 주세요."
        case .activityCategoryArchiveBlocked(let activeRoutines):
            "이 세부 카테고리를 쓰는 루틴이 \(activeRoutines)개 있어요. 루틴을 먼저 다른 세부 카테고리로 옮기거나 보관해 주세요."
        case .activityCategoryMoveWouldInvalidateRoutines(let count):
            "이 세부 카테고리를 옮기면 연결된 루틴 \(count)개의 카테고리와 맞지 않아요. 루틴을 먼저 다른 세부 카테고리로 옮겨 주세요."
        case .activityCategoryInUse(let activeProjects, let activeTasks, let activeRoutines):
            "이 세부 카테고리를 쓰는 프로젝트 \(activeProjects)개, 할 일 \(activeTasks)개, 루틴 \(activeRoutines)개가 있어요. 먼저 다른 세부 카테고리로 옮기거나 끝내 주세요."
        case .activityCategoryMoveWouldInvalidateItems(let projects, let tasks, let routines):
            "이 세부 카테고리를 옮기면 연결된 프로젝트 \(projects)개, 할 일 \(tasks)개, 루틴 \(routines)개의 카테고리와 맞지 않아요. 먼저 다른 세부 카테고리로 옮겨 주세요."
        case .cannotAssignArchivedActivityCategory:
            "보관된 세부 카테고리는 고를 수 없어요. 다른 세부 카테고리를 골라 주세요."
        case .cannotAssignRecurringTimePatternToUnavailableLifeArea:
            "보관된 카테고리는 고를 수 없어요. 다른 카테고리를 골라 주세요."
        case .cannotLinkToUnavailableProject:
            "완료되거나 보관된 프로젝트는 고를 수 없어요. 다른 프로젝트를 골라 주세요."
        case .workItemTitleMustNotBeEmpty:
            "할 일 제목을 입력해 주세요."
        case .cannotAssignWorkItemToArchivedProject:
            "보관된 프로젝트에는 할 일을 둘 수 없어요. 프로젝트를 먼저 복원해 주세요."
        case .workItemProjectLifeAreaRequired:
            "프로젝트에 카테고리를 하나 정해 주세요."
        case .activityCategoryLifeAreaMismatch:
            "세부 카테고리는 선택한 카테고리 안에서만 고를 수 있어요."
        case .lifeAreaReorderContainsDuplicateID,
             .activityCategoryReorderContainsDuplicateID:
            "순서를 바꾸지 못했어요. 목록을 새로고침한 뒤 다시 시도해 주세요."
        case .lifeAreaReorderMixesArchiveStates:
            "활성 카테고리와 보관된 카테고리는 순서를 따로 바꿔 주세요."
        case .lifeAreaReorderMustContainEntireActiveList:
            "순서를 바꾸지 못했어요. 목록을 새로고침한 뒤 다시 시도해 주세요."
        case .activityCategoryReorderContainsDifferentLifeArea:
            "세부 카테고리는 같은 카테고리 안에서만 순서를 바꿀 수 있어요."
        case .activityCategoryReorderMustContainEntireActiveGroup:
            "순서를 바꾸지 못했어요. 목록을 새로고침한 뒤 다시 시도해 주세요."
        case .lifeAreaSetupRequiresAtLeastOneArea:
            "시작하려면 카테고리를 하나 이상 골라 주세요."
        case .lifeAreaSetupContainsDuplicateID:
            "같은 카테고리가 두 번 들어 있어요. 하나만 남겨 주세요."
        case .lifeAreaSetupContainsExistingID:
            "이미 저장된 카테고리는 처음 설정으로 바꿀 수 없어요."
        case .lifeAreaPermanentDeleteRequiresArchive:
            "카테고리는 먼저 보관한 뒤 영구 삭제할 수 있어요."
        case .lifeAreaDeletionRequiresResolution:
            "연결된 항목을 먼저 다른 카테고리로 옮겨 주세요."
        case .activityCategoryPermanentDeleteRequiresArchive:
            "세부 카테고리는 먼저 보관한 뒤 영구 삭제할 수 있어요."
        case .projectPermanentDeleteRequiresArchive:
            "프로젝트는 먼저 보관한 뒤 영구 삭제할 수 있어요."
        case .routinePermanentDeleteRequiresArchive:
            "루틴은 먼저 보관한 뒤 영구 삭제할 수 있어요."
        case .projectTitleMustNotBeEmpty,
             .projectLifeAreaRequired,
             .cannotAssignProjectToArchivedLifeArea,
             .cannotRestoreProjectWhileLifeAreaIsArchived,
             .projectReorderContainsDuplicateID,
             .projectReorderContainsArchivedProject,
             .projectReorderContainsDifferentPaceState,
             .projectReorderMustContainEntireActiveGroup,
             .projectStepTitleMustNotBeEmpty,
             .cannotModifyStepsOfArchivedProject,
             .projectStepReorderContainsDuplicateID,
             .projectStepReorderContainsDifferentProject,
             .projectStepReorderMustContainEntireProject,
             .workItemNotFound,
             .staleWorkItem,
             .workItemLifeAreaRequired,
             .cannotAssignWorkItemToArchivedLifeArea,
             .routineTitleMustNotBeEmpty,
             .routineLifeAreaRequired,
             .cannotAssignRoutineToArchivedLifeArea,
             .cannotAssignRoutineToArchivedActivityCategory,
             .cannotRestoreRoutineWhileLifeAreaIsArchived,
             .cannotRestoreRoutineWhileActivityCategoryIsArchived,
             .routineReorderContainsDuplicateID,
             .routineReorderContainsArchivedRoutine,
             .routineReorderContainsDifferentPaceState,
             .routineReorderMustContainEntireActiveGroup,
             .recurringTimePatternNotFound,
             .activityCategoryNotFound:
            genericSaveFailure
        case .routineDurationsOutOfOrder,
             .routineMinimumMinutesMustBePositive,
             .routineTargetOccurrencesOutOfRange,
             .routineCategoryLifeAreaMismatch,
             .projectStepEstimatedMinutesMustBeNonnegative,
             .workItemEstimatedMinutesMustBePositive:
            genericSaveFailure
        }
    }
}
