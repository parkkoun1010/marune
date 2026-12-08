import Foundation

enum ScheduleServiceError: Error, Equatable, Sendable {
    case scheduleTitleMustNotBeEmpty
    case invalidPlannedRange
    case estimatedMinutesMustNotBeNegative
    case invalidAvailabilityWindow
    case invalidAllDayConfiguration
    case invalidAllDayDateKey(String)
    case invalidZonedTimeZone
    case invalidQueryRange
    case staleScheduleBlock(UUID)
    case scheduleBlockNotFound(UUID)
    case lifeAreaSelectionNotFound(UUID)
    case activityCategorySelectionNotFound(UUID)
    case routineNotFound(UUID)
    case projectStepNotFound(UUID)
    case cannotAssignScheduleToArchivedLifeArea
    case cannotAssignScheduleToArchivedCategory
    case scheduleCategoryLifeAreaMismatch
    case cannotCreateOccurrenceFromArchivedRoutine
    case routineDurationMissing(UUID)
    case cannotCreateWorkBlockFromArchivedProject
    case cannotCreateWorkBlockForInactiveProject(ProjectStatus)
    case cannotCreateWorkBlockForUnavailableStep
    case durationBoundBlockCannotBeAllDay
    case allocatedMinutesMustBePositive
    case routineOccurrenceDurationMismatch(expectedMinutes: Int)
    case projectWorkBlockDurationMismatch(expectedMinutes: Int)
    case projectWorkBlockExceedsDeadline(UUID)
    case projectWorkItemIsCorrupted(UUID)
    case unsupportedInternalBlockKind(ScheduledBlockKind)
    case appleFixedRequiresImportService
    case externalBlockCannotBeEditedByScheduleService
    case scheduleKindDetailMismatch(UUID)
    case multipleScheduleDetailsAreNotAllowed(UUID)
    case scheduleDetailInverseIsCorrupted(UUID)
    case scheduleClassificationIsCorrupted(UUID)
    case scheduleValueIsCorrupted(UUID)
    case cancelledBlockCannotBeModified
    case supersededBlockCannotBeModified
    case blockAlreadySuperseded
    case scheduleBatchContainsDuplicateID
    case scheduleBatchContainsUnavailableBlock(UUID)
    case scheduleBlockHasActiveExecution(UUID)
    case persistenceFailure
}
