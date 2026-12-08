import Foundation

struct RoutineOccurrenceSnapshot: Equatable, Sendable {
    let id: UUID
    let routineIDSnapshot: UUID?
    let titleSnapshot: String
    let durationVariant: RoutineDurationVariant
    let plannedMinutesSnapshot: Int
    let generationKey: String?
    let createdAt: Date
}

struct ProjectWorkBlockSnapshot: Equatable, Sendable {
    let id: UUID
    let projectIDSnapshot: UUID?
    let projectStepIDSnapshot: UUID?
    let projectTitleSnapshot: String?
    let stepTitleSnapshot: String
    let allocatedMinutesSnapshot: Int
    let createdAt: Date
}

struct ScheduleBlockSnapshot: Equatable, Sendable {
    let id: UUID
    let title: String
    let notes: String?
    let location: String?
    let kind: ScheduledBlockKind
    let planState: ScheduledPlanState
    let constraint: ScheduleConstraint
    let timeSemantics: ScheduleTimeSemantics
    let availability: ScheduleAvailability
    let approvalSource: ScheduleApprovalSource
    let plannedStart: Date
    let plannedEnd: Date
    let estimatedMinutes: Int?
    let timeZoneIdentifier: String?
    let isAllDay: Bool
    let allDayStartDateKey: String?
    let allDayEndDateKey: String?
    let deadline: Date?
    let earliestStart: Date?
    let latestEnd: Date?
    let isUserLocked: Bool
    let blocksPlanning: Bool
    let approvedAt: Date?
    let cancelledAt: Date?
    let supersededAt: Date?
    let supersededByBlockID: UUID?
    let lifeAreaID: UUID?
    let lifeAreaName: String?
    let activityCategoryID: UUID?
    let activityCategoryName: String?
    let routineOccurrence: RoutineOccurrenceSnapshot?
    let projectWorkBlock: ProjectWorkBlockSnapshot?
    let hasExternalEventLink: Bool
    let externalCalendarTitle: String?
    let externalSourceTitle: String?
    let executionRecordCount: Int
    let createdAt: Date
    let updatedAt: Date
}

enum ScheduleDateSemanticClassifier {
    static func isDateSemantic(_ block: ScheduleBlockSnapshot) -> Bool {
        block.isAllDay
    }
}

struct ScheduleBlockDraft: Equatable, Sendable {
    let title: String
    let notes: String?
    let location: String?
    let plannedStart: Date
    let plannedEnd: Date
    let estimatedMinutes: Int?
    let timeSemantics: ScheduleTimeSemantics
    let availability: ScheduleAvailability?
    let constraint: ScheduleConstraint?
    let timeZoneIdentifier: String?
    let allDayStartDateKey: String?
    let allDayEndDateKey: String?
    let deadline: Date?
    let earliestStart: Date?
    let latestEnd: Date?
    let isUserLocked: Bool?
    let blocksPlanningOverride: Bool?
    let lifeAreaID: UUID?
    let activityCategoryID: UUID?

    init(
        title: String,
        notes: String? = nil,
        location: String? = nil,
        plannedStart: Date,
        plannedEnd: Date,
        estimatedMinutes: Int? = nil,
        timeSemantics: ScheduleTimeSemantics = .absolute,
        availability: ScheduleAvailability? = nil,
        constraint: ScheduleConstraint? = nil,
        timeZoneIdentifier: String? = nil,
        allDayStartDateKey: String? = nil,
        allDayEndDateKey: String? = nil,
        deadline: Date? = nil,
        earliestStart: Date? = nil,
        latestEnd: Date? = nil,
        isUserLocked: Bool? = nil,
        blocksPlanningOverride: Bool? = nil,
        lifeAreaID: UUID? = nil,
        activityCategoryID: UUID? = nil
    ) {
        self.title = title
        self.notes = notes
        self.location = location
        self.plannedStart = plannedStart
        self.plannedEnd = plannedEnd
        self.estimatedMinutes = estimatedMinutes
        self.timeSemantics = timeSemantics
        self.availability = availability
        self.constraint = constraint
        self.timeZoneIdentifier = timeZoneIdentifier
        self.allDayStartDateKey = allDayStartDateKey
        self.allDayEndDateKey = allDayEndDateKey
        self.deadline = deadline
        self.earliestStart = earliestStart
        self.latestEnd = latestEnd
        self.isUserLocked = isUserLocked
        self.blocksPlanningOverride = blocksPlanningOverride
        self.lifeAreaID = lifeAreaID
        self.activityCategoryID = activityCategoryID
    }
}

struct ScheduleQuery: Equatable, Sendable {
    let start: Date
    let end: Date
    let planStates: Set<ScheduledPlanState>
    let kinds: Set<ScheduledBlockKind>?
    let lifeAreaID: UUID?
    let blocksPlanning: Bool?

    init(
        start: Date,
        end: Date,
        planStates: Set<ScheduledPlanState> = [.planned],
        kinds: Set<ScheduledBlockKind>? = nil,
        lifeAreaID: UUID? = nil,
        blocksPlanning: Bool? = nil
    ) {
        self.start = start
        self.end = end
        self.planStates = planStates
        self.kinds = kinds
        self.lifeAreaID = lifeAreaID
        self.blocksPlanning = blocksPlanning
    }
}

struct RoutineOccurrenceBlockDraft: Equatable, Sendable {
    let routineID: UUID
    let durationVariant: RoutineDurationVariant
    let plannedStart: Date
    let plannedEnd: Date
    let constraint: ScheduleConstraint
    let timeSemantics: ScheduleTimeSemantics
    let availability: ScheduleAvailability
    let timeZoneIdentifier: String?
    let allDayStartDateKey: String?
    let allDayEndDateKey: String?
    let deadline: Date?
    let earliestStart: Date?
    let latestEnd: Date?
    let isUserLocked: Bool
    let blocksPlanningOverride: Bool?
    let generationKey: String?

    init(
        routineID: UUID,
        durationVariant: RoutineDurationVariant,
        plannedStart: Date,
        plannedEnd: Date,
        constraint: ScheduleConstraint = .protected,
        timeSemantics: ScheduleTimeSemantics = .absolute,
        availability: ScheduleAvailability = .busy,
        timeZoneIdentifier: String? = nil,
        allDayStartDateKey: String? = nil,
        allDayEndDateKey: String? = nil,
        deadline: Date? = nil,
        earliestStart: Date? = nil,
        latestEnd: Date? = nil,
        isUserLocked: Bool = false,
        blocksPlanningOverride: Bool? = nil,
        generationKey: String? = nil
    ) {
        self.routineID = routineID
        self.durationVariant = durationVariant
        self.plannedStart = plannedStart
        self.plannedEnd = plannedEnd
        self.constraint = constraint
        self.timeSemantics = timeSemantics
        self.availability = availability
        self.timeZoneIdentifier = timeZoneIdentifier
        self.allDayStartDateKey = allDayStartDateKey
        self.allDayEndDateKey = allDayEndDateKey
        self.deadline = deadline
        self.earliestStart = earliestStart
        self.latestEnd = latestEnd
        self.isUserLocked = isUserLocked
        self.blocksPlanningOverride = blocksPlanningOverride
        self.generationKey = generationKey
    }
}

struct ProjectWorkBlockDraft: Equatable, Sendable {
    let projectStepID: UUID
    let allocatedMinutes: Int
    let plannedStart: Date
    let plannedEnd: Date
    let constraint: ScheduleConstraint
    let timeSemantics: ScheduleTimeSemantics
    let availability: ScheduleAvailability
    let timeZoneIdentifier: String?
    let allDayStartDateKey: String?
    let allDayEndDateKey: String?
    let deadline: Date?
    let earliestStart: Date?
    let latestEnd: Date?
    let isUserLocked: Bool
    let blocksPlanningOverride: Bool?

    init(
        projectStepID: UUID,
        allocatedMinutes: Int,
        plannedStart: Date,
        plannedEnd: Date,
        constraint: ScheduleConstraint = .flexible,
        timeSemantics: ScheduleTimeSemantics = .absolute,
        availability: ScheduleAvailability = .busy,
        timeZoneIdentifier: String? = nil,
        allDayStartDateKey: String? = nil,
        allDayEndDateKey: String? = nil,
        deadline: Date? = nil,
        earliestStart: Date? = nil,
        latestEnd: Date? = nil,
        isUserLocked: Bool = false,
        blocksPlanningOverride: Bool? = nil
    ) {
        self.projectStepID = projectStepID
        self.allocatedMinutes = allocatedMinutes
        self.plannedStart = plannedStart
        self.plannedEnd = plannedEnd
        self.constraint = constraint
        self.timeSemantics = timeSemantics
        self.availability = availability
        self.timeZoneIdentifier = timeZoneIdentifier
        self.allDayStartDateKey = allDayStartDateKey
        self.allDayEndDateKey = allDayEndDateKey
        self.deadline = deadline
        self.earliestStart = earliestStart
        self.latestEnd = latestEnd
        self.isUserLocked = isUserLocked
        self.blocksPlanningOverride = blocksPlanningOverride
    }
}

struct DerivedScheduleBlockEditDraft: Equatable, Sendable {
    let plannedStart: Date
    let plannedEnd: Date
    let constraint: ScheduleConstraint
    let timeSemantics: ScheduleTimeSemantics
    let availability: ScheduleAvailability
    let timeZoneIdentifier: String?
    let allDayStartDateKey: String?
    let allDayEndDateKey: String?
    let deadline: Date?
    let earliestStart: Date?
    let latestEnd: Date?
    let isUserLocked: Bool
    let blocksPlanningOverride: Bool?

    init(
        plannedStart: Date,
        plannedEnd: Date,
        constraint: ScheduleConstraint,
        timeSemantics: ScheduleTimeSemantics = .absolute,
        availability: ScheduleAvailability = .busy,
        timeZoneIdentifier: String? = nil,
        allDayStartDateKey: String? = nil,
        allDayEndDateKey: String? = nil,
        deadline: Date? = nil,
        earliestStart: Date? = nil,
        latestEnd: Date? = nil,
        isUserLocked: Bool = false,
        blocksPlanningOverride: Bool? = nil
    ) {
        self.plannedStart = plannedStart
        self.plannedEnd = plannedEnd
        self.constraint = constraint
        self.timeSemantics = timeSemantics
        self.availability = availability
        self.timeZoneIdentifier = timeZoneIdentifier
        self.allDayStartDateKey = allDayStartDateKey
        self.allDayEndDateKey = allDayEndDateKey
        self.deadline = deadline
        self.earliestStart = earliestStart
        self.latestEnd = latestEnd
        self.isUserLocked = isUserLocked
        self.blocksPlanningOverride = blocksPlanningOverride
    }
}

struct FutureBlockImpactSnapshot: Equatable, Sendable {
    let blockID: UUID
    let title: String
    let kind: ScheduledBlockKind
    let plannedStart: Date
    let plannedEnd: Date
    let planState: ScheduledPlanState
    let originIDSnapshot: UUID?
    let updatedAt: Date
}
