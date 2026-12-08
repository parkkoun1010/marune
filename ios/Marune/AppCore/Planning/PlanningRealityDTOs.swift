import Foundation

struct PlanningProjectMoveSourceSnapshot: Equatable, Sendable {
    let detailID: UUID
    let projectID: UUID?
    let projectStepID: UUID?
    let allocatedMinutes: Int
    let detailCreatedAt: Date
    let projectUpdatedAt: Date?
    let projectStepUpdatedAt: Date?
    let executionDeadline: Date?
}

struct PlanningRoutineMoveSourceSnapshot: Equatable, Sendable {
    let detailID: UUID
    let routineID: UUID?
    let durationVariant: RoutineDurationVariant
    let plannedMinutes: Int
    let generationKey: String?
    let detailCreatedAt: Date
    let routineUpdatedAt: Date?
}

struct PlanningStandaloneWorkItemMoveSourceSnapshot: Equatable, Sendable {
    let detailID: UUID
    let workItemID: UUID
    let lifeAreaID: UUID
    let allocatedMinutes: Int
    let detailCreatedAt: Date
    let workItemUpdatedAt: Date
    let executionDeadline: Date?
}

enum PlanningScheduledBlockMoveSourceSnapshot: Equatable, Sendable {
    case project(PlanningProjectMoveSourceSnapshot)
    case standaloneWorkItem(PlanningStandaloneWorkItemMoveSourceSnapshot)
    case routine(PlanningRoutineMoveSourceSnapshot)
    case generic
}

struct PlanningScheduledBlockSnapshot: Equatable, Sendable {
    let id: UUID
    let displayTitle: String
    let kind: ScheduledBlockKind
    let planState: ScheduledPlanState
    let constraint: ScheduleConstraint
    let timeSemantics: ScheduleTimeSemantics
    let availability: ScheduleAvailability
    let approvalSource: ScheduleApprovalSource
    let plannedStart: Date
    let plannedEnd: Date
    let timeZoneIdentifier: String?
    let isAllDay: Bool
    let allDayStartDateKey: String?
    let allDayEndDateKey: String?
    let blocksPlanning: Bool
    let isUserLocked: Bool
    let deadline: Date?
    let earliestStart: Date?
    let latestEnd: Date?
    let lifeAreaID: UUID?
    let activityCategoryID: UUID?
    let routineID: UUID?
    let projectStepID: UUID?
    let updatedAt: Date
    let estimatedMinutes: Int?
    let moveSource: PlanningScheduledBlockMoveSourceSnapshot?
}

struct PlanningExecutionSnapshot: Equatable, Sendable {
    let id: UUID
    let scheduledBlockID: UUID?
    let state: ExecutionState
    let routineID: UUID?
    let projectStepID: UUID?
    let plannedStart: Date?
    let actualStart: Date?
    let actualEnd: Date?
    let isFinalized: Bool
    let hasActiveSession: Bool
    let updatedAt: Date
    let routineOccurrenceGenerationKey: String?
}

struct PlanningProjectStepSnapshot: Equatable, Sendable {
    let id: UUID
    let displayTitle: String
    let status: WorkItemStatus
    let estimatedMinutes: Int?
    let deadline: WorkItemDeadline
    let sortOrder: Int
    let updatedAt: Date

    init(
        id: UUID,
        displayTitle: String,
        status: WorkItemStatus,
        estimatedMinutes: Int?,
        deadline: WorkItemDeadline = .none,
        sortOrder: Int,
        updatedAt: Date
    ) {
        self.id = id
        self.displayTitle = displayTitle
        self.status = status
        self.estimatedMinutes = estimatedMinutes
        self.deadline = deadline
        self.sortOrder = sortOrder
        self.updatedAt = updatedAt
    }
}

struct PlanningProjectSnapshot: Equatable, Sendable {
    let id: UUID
    let displayTitle: String
    let status: ProjectStatus
    let pace: PaceState
    let sortOrder: Int
    let deadline: Date?
    let lifeAreaID: UUID?
    let steps: [PlanningProjectStepSnapshot]
    let updatedAt: Date
}

struct PlanningRoutineSnapshot: Equatable, Sendable {
    let id: UUID
    let displayTitle: String
    let pace: PaceState
    let normalMinutes: Int?
    let reducedMinutes: Int?
    let minimumMinutes: Int?
    let targetOccurrencesPerWeek: Int
    let sortOrder: Int
    let lifeAreaID: UUID?
    let activityCategoryID: UUID?
    let createdAt: Date
    let updatedAt: Date
}

struct PlanningStandaloneWorkItemSnapshot: Equatable, Sendable {
    let id: UUID
    let displayTitle: String
    let lifeAreaID: UUID
}

struct PlanningRealitySnapshot: Equatable, Sendable {
    let referenceNow: Date
    let timeZoneIdentifier: String
    let calendarIdentifier: String
    let horizon: PlanningHorizon
    let scheduledBlocks: [PlanningScheduledBlockSnapshot]
    let executions: [PlanningExecutionSnapshot]
    let projects: [PlanningProjectSnapshot]
    let routines: [PlanningRoutineSnapshot]
    let standaloneWorkItems: [PlanningStandaloneWorkItemSnapshot]

    init(
        referenceNow: Date,
        timeZoneIdentifier: String,
        calendarIdentifier: String,
        horizon: PlanningHorizon,
        scheduledBlocks: [PlanningScheduledBlockSnapshot],
        executions: [PlanningExecutionSnapshot],
        projects: [PlanningProjectSnapshot],
        routines: [PlanningRoutineSnapshot],
        standaloneWorkItems: [PlanningStandaloneWorkItemSnapshot] = []
    ) {
        self.referenceNow = referenceNow
        self.timeZoneIdentifier = timeZoneIdentifier
        self.calendarIdentifier = calendarIdentifier
        self.horizon = horizon
        self.scheduledBlocks = scheduledBlocks
        self.executions = executions
        self.projects = projects
        self.routines = routines
        self.standaloneWorkItems = standaloneWorkItems
    }
}

struct PlanningRealityQuery: Equatable, Sendable {
    static let defaultEntityLimit = 10_000

    let referenceNow: Date
    let calendar: Calendar
    let policy: PlanningPolicyV1
    let entityLimit: Int

    init(
        referenceNow: Date,
        calendar: Calendar,
        policy: PlanningPolicyV1 = .approved,
        entityLimit: Int = Self.defaultEntityLimit
    ) {
        self.referenceNow = referenceNow
        self.calendar = calendar
        self.policy = policy
        self.entityLimit = entityLimit
    }
}
