import Foundation

enum PlanningFoundationError: Error, Equatable, Sendable {
    case invalidPlanningHorizon
    case invalidDuration
    case invalidPlanningInterval
    case calendarArithmeticFailed
    case inconsistentRealitySnapshot
    case planningRealityLimitExceeded(entity: PlanningRealityEntity, limit: Int)
}

enum PlanningRealityEntity: String, Equatable, Sendable {
    case lifeAreas
    case activityCategories
    case scheduledBlocks
    case executionRecords
    case projects
    case workItems
    case routines
    case recurringTimePatterns
    case confirmedPlanningIntents
}
