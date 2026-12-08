import Foundation

enum DomainValidationError: Error, Equatable, Sendable {
    case lifeAreaNameMustNotBeEmpty
    case activityCategoryNameMustNotBeEmpty
    case cannotAssignCategoryToArchivedLifeArea
    case cannotRestoreCategoryWhileLifeAreaIsArchived
    case lifeAreaArchiveBlocked(
        activeCategories: Int,
        activeProjects: Int,
        activeRoutines: Int,
        activeStandaloneWorkItems: Int
    )
    case activityCategoryArchiveBlocked(activeRoutines: Int)
    case activityCategoryMoveWouldInvalidateRoutines(count: Int)
    /// Archiving is blocked while unfinished projects or tasks use the 세부 카테고리. Routine-only use
    /// keeps `activityCategoryArchiveBlocked`.
    case activityCategoryInUse(activeProjects: Int, activeTasks: Int, activeRoutines: Int)
    /// Moving to another 카테고리 is blocked while projects or tasks use the 세부 카테고리.
    /// Routine-only use keeps `activityCategoryMoveWouldInvalidateRoutines`.
    case activityCategoryMoveWouldInvalidateItems(projects: Int, tasks: Int, routines: Int)
    case activityCategoryNotFound
    case cannotAssignArchivedActivityCategory
    case activityCategoryLifeAreaMismatch
    case lifeAreaReorderContainsDuplicateID
    case lifeAreaReorderMixesArchiveStates
    case lifeAreaReorderMustContainEntireActiveList
    case activityCategoryReorderContainsDuplicateID
    case activityCategoryReorderContainsDifferentLifeArea
    case activityCategoryReorderMustContainEntireActiveGroup
    case lifeAreaSetupRequiresAtLeastOneArea
    case lifeAreaSetupContainsDuplicateID
    case lifeAreaSetupContainsExistingID
    case lifeAreaPermanentDeleteRequiresArchive
    case lifeAreaDeletionRequiresResolution
    case activityCategoryPermanentDeleteRequiresArchive
    case projectPermanentDeleteRequiresArchive
    case routinePermanentDeleteRequiresArchive
    case projectTitleMustNotBeEmpty
    case projectLifeAreaRequired
    case cannotAssignProjectToArchivedLifeArea
    case cannotRestoreProjectWhileLifeAreaIsArchived
    case projectReorderContainsDuplicateID
    case projectReorderContainsArchivedProject
    case projectReorderContainsDifferentPaceState
    case projectReorderMustContainEntireActiveGroup
    case projectStepTitleMustNotBeEmpty
    case cannotModifyStepsOfArchivedProject
    case projectStepReorderContainsDuplicateID
    case projectStepReorderContainsDifferentProject
    case projectStepReorderMustContainEntireProject
    case routineTitleMustNotBeEmpty
    case routineLifeAreaRequired
    case cannotAssignRoutineToArchivedLifeArea
    case cannotAssignRoutineToArchivedActivityCategory
    case cannotRestoreRoutineWhileLifeAreaIsArchived
    case cannotRestoreRoutineWhileActivityCategoryIsArchived
    case routineReorderContainsDuplicateID
    case routineReorderContainsArchivedRoutine
    case routineReorderContainsDifferentPaceState
    case routineReorderMustContainEntireActiveGroup
    case routineDurationsOutOfOrder
    case routineMinimumMinutesMustBePositive
    case routineTargetOccurrencesOutOfRange(Int)
    case routineCategoryLifeAreaMismatch
    case projectStepEstimatedMinutesMustBeNonnegative(Int)
    case workItemNotFound(UUID)
    case staleWorkItem(UUID)
    case workItemTitleMustNotBeEmpty
    case workItemEstimatedMinutesMustBePositive(Int)
    case workItemLifeAreaRequired
    case cannotAssignWorkItemToArchivedLifeArea
    case cannotAssignWorkItemToArchivedProject
    case workItemProjectLifeAreaRequired
    case recurringTimePatternNotFound(UUID)
    case cannotAssignRecurringTimePatternToUnavailableLifeArea
    /// A routine or a 보호 일정 item can be linked only to a project that exists, is not archived, and
    /// is not 완료 (2026-11-21). The link it already has is kept.
    case cannotLinkToUnavailableProject
}

extension DomainValidationError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .lifeAreaNameMustNotBeEmpty:
            "A life area name must not be empty."
        case .activityCategoryNameMustNotBeEmpty:
            "An activity category name must not be empty."
        case .cannotAssignCategoryToArchivedLifeArea:
            "An activity category cannot be assigned to an archived life area."
        case .cannotRestoreCategoryWhileLifeAreaIsArchived:
            "An activity category cannot be restored while its life area is archived."
        case .lifeAreaArchiveBlocked(
            let activeCategories,
            let activeProjects,
            let activeRoutines,
            let activeStandaloneWorkItems
        ):
            "Archiving this life area is blocked by \(activeCategories) active categories, \(activeProjects) active projects, \(activeRoutines) active routines, and \(activeStandaloneWorkItems) active standalone work items."
        case .activityCategoryArchiveBlocked(let activeRoutines):
            "Archiving this activity category is blocked by \(activeRoutines) active routines."
        case .activityCategoryMoveWouldInvalidateRoutines(let count):
            "Moving this activity category would invalidate \(count) linked routine(s)."
        case .activityCategoryInUse(let activeProjects, let activeTasks, let activeRoutines):
            "Archiving this activity category is blocked by \(activeProjects) unfinished projects, \(activeTasks) unfinished tasks, and \(activeRoutines) active routines."
        case .activityCategoryMoveWouldInvalidateItems(let projects, let tasks, let routines):
            "Moving this activity category would invalidate \(projects) project(s), \(tasks) task(s), and \(routines) routine(s)."
        case .activityCategoryNotFound:
            "The activity category no longer exists."
        case .cannotAssignArchivedActivityCategory:
            "An archived activity category cannot be assigned."
        case .activityCategoryLifeAreaMismatch:
            "An activity category must belong to the item's life area."
        case .lifeAreaReorderContainsDuplicateID:
            "A life area reorder request cannot contain duplicate IDs."
        case .lifeAreaReorderMixesArchiveStates:
            "Active and archived life areas cannot be reordered together."
        case .lifeAreaReorderMustContainEntireActiveList:
            "A life area reorder request must contain the entire active list exactly once."
        case .activityCategoryReorderContainsDuplicateID:
            "An activity category reorder request cannot contain duplicate IDs."
        case .activityCategoryReorderContainsDifferentLifeArea:
            "Activity categories can only be reordered within one life area group."
        case .activityCategoryReorderMustContainEntireActiveGroup:
            "An activity category reorder request must contain the entire active group exactly once."
        case .lifeAreaSetupRequiresAtLeastOneArea:
            "Initial life area setup requires at least one included area."
        case .lifeAreaSetupContainsDuplicateID:
            "Initial life area setup cannot contain duplicate IDs."
        case .lifeAreaSetupContainsExistingID:
            "Initial life area setup cannot replace an existing life area."
        case .lifeAreaPermanentDeleteRequiresArchive:
            "A life area must be archived before permanent deletion."
        case .lifeAreaDeletionRequiresResolution:
            "A life area with linked data must be reassigned through the reviewed deletion flow."
        case .activityCategoryPermanentDeleteRequiresArchive:
            "An activity category must be archived before permanent deletion."
        case .projectPermanentDeleteRequiresArchive:
            "A project must be archived before permanent deletion."
        case .routinePermanentDeleteRequiresArchive:
            "A routine must be archived before permanent deletion."
        case .projectTitleMustNotBeEmpty:
            "A project title must not be empty."
        case .projectLifeAreaRequired:
            "A project must belong to an active life area."
        case .cannotAssignProjectToArchivedLifeArea:
            "An active project cannot be assigned to an archived life area."
        case .cannotRestoreProjectWhileLifeAreaIsArchived:
            "A project cannot be restored while its life area is archived."
        case .projectReorderContainsDuplicateID:
            "A project reorder request cannot contain duplicate IDs."
        case .projectReorderContainsArchivedProject:
            "Archived projects cannot be reordered with active projects."
        case .projectReorderContainsDifferentPaceState:
            "Projects can only be reordered within one pace state."
        case .projectReorderMustContainEntireActiveGroup:
            "A project reorder request must contain the entire active pace group exactly once."
        case .projectStepTitleMustNotBeEmpty:
            "A project step title must not be empty."
        case .cannotModifyStepsOfArchivedProject:
            "Steps of an archived project cannot be modified."
        case .projectStepReorderContainsDuplicateID:
            "A project step reorder request cannot contain duplicate IDs."
        case .projectStepReorderContainsDifferentProject:
            "Project steps can only be reordered within one project."
        case .projectStepReorderMustContainEntireProject:
            "A project step reorder request must contain every step in the project exactly once."
        case .routineTitleMustNotBeEmpty:
            "A routine title must not be empty."
        case .routineLifeAreaRequired:
            "A routine must belong to an active life area."
        case .cannotAssignRoutineToArchivedLifeArea:
            "An active routine cannot be assigned to an archived life area."
        case .cannotAssignRoutineToArchivedActivityCategory:
            "An active routine cannot be assigned to an archived activity category."
        case .cannotRestoreRoutineWhileLifeAreaIsArchived:
            "A routine cannot be restored while its life area is archived."
        case .cannotRestoreRoutineWhileActivityCategoryIsArchived:
            "A routine cannot be restored while its activity category is archived."
        case .routineReorderContainsDuplicateID:
            "A routine reorder request cannot contain duplicate IDs."
        case .routineReorderContainsArchivedRoutine:
            "Archived routines cannot be reordered with active routines."
        case .routineReorderContainsDifferentPaceState:
            "Routines can only be reordered within one pace state."
        case .routineReorderMustContainEntireActiveGroup:
            "A routine reorder request must contain the entire active pace group exactly once."
        case .routineDurationsOutOfOrder:
            "Routine durations must satisfy normalMinutes >= reducedMinutes >= minimumMinutes."
        case .routineMinimumMinutesMustBePositive:
            "Routine minimumMinutes must be greater than zero."
        case .routineTargetOccurrencesOutOfRange(let value):
            "Routine targetOccurrencesPerWeek must be between 0 and 7; received \(value)."
        case .routineCategoryLifeAreaMismatch:
            "A routine's activity category and life area must belong to the same life area."
        case .projectStepEstimatedMinutesMustBeNonnegative(let value):
            "Project step estimatedMinutes must be nonnegative; received \(value)."
        case .workItemNotFound:
            "The work item no longer exists."
        case .staleWorkItem:
            "The work item changed before this edit could be applied."
        case .workItemTitleMustNotBeEmpty:
            "A work item title must not be empty."
        case .workItemEstimatedMinutesMustBePositive(let value):
            "A known work item estimate must be positive; received \(value)."
        case .workItemLifeAreaRequired:
            "A standalone work item must belong to an active life area."
        case .cannotAssignWorkItemToArchivedLifeArea:
            "A standalone work item cannot belong to an archived life area."
        case .cannotAssignWorkItemToArchivedProject:
            "A work item cannot belong to an archived project."
        case .workItemProjectLifeAreaRequired:
            "A project-linked work item requires its project to belong to an active life area."
        case .recurringTimePatternNotFound:
            "The recurring time pattern no longer exists."
        case .cannotAssignRecurringTimePatternToUnavailableLifeArea:
            "A recurring time pattern can only take an existing, active life area."
        case .cannotLinkToUnavailableProject:
            "A routine or recurring time pattern can only be linked to an existing project that is neither archived nor completed."
        }
    }
}
