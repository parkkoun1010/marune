import Foundation

enum DirectAddKind: String, CaseIterable, Identifiable, Sendable {
    case schedule
    case memo
    case task
    case project
    case routine
    case lifeFrame

    var id: String { rawValue }

    var title: String {
        switch self {
        case .schedule: "일정"
        case .memo: "메모"
        case .task: "할 일"
        case .project: "프로젝트"
        case .routine: "루틴"
        case .lifeFrame: "보호 일정"
        }
    }

    var subtitle: String {
        switch self {
        case .schedule: "날짜와 시간이 정해진 일"
        case .memo: "생일이나 여행처럼 날짜만 있는 것"
        case .task: "한 번 하면 끝나는 일"
        case .project: "끝이 있는 큰 일"
        case .routine: "꾸준히 계속하고 싶은 것"
        case .lifeFrame: "수면·수업·식사처럼 늘 지키는 시간"
        }
    }

    var symbolName: String {
        switch self {
        case .schedule: "calendar.badge.plus"
        case .memo: "note.text"
        case .task: "checkmark.circle"
        case .project: "target"
        case .routine: "arrow.triangle.2.circlepath"
        case .lifeFrame: "shield"
        }
    }
}

enum DirectAddScheduleSource: Equatable, Sendable {
    case new
    case workItem(UUID)
    case routine(UUID)
}

/// The tasks `+` › 일정 › 기존 항목 offers to give a time.
enum DirectAddExistingItems {
    /// Tasks that are still to be done, in an active 카테고리, and alone or in an open project. An
    /// 일정 that + 일정 made already has its time and is no 할 일 (2026-11-23).
    static func offered(_ items: [WorkItem]) -> [WorkItem] {
        items.filter {
            $0.status.isRemaining && !$0.isScheduleEntry && $0.effectiveLifeArea?.archivedAt == nil
                && ($0.project == nil
                    || ($0.project?.archivedAt == nil && $0.project?.classification.isOpen == true))
        }
    }
}

enum DirectAddScheduleMutationPayload: Equatable, Sendable {
    case newWorkItem(workItem: WorkItemWriteValues, schedule: DirectScheduleWriteValues)
    case workItem(id: UUID, schedule: DirectScheduleWriteValues)
    case routine(id: UUID, schedule: DirectScheduleWriteValues)

    var schedule: DirectScheduleWriteValues {
        switch self {
        case .newWorkItem(_, let schedule),
             .workItem(_, let schedule),
             .routine(_, let schedule):
            schedule
        }
    }
}

struct DirectAddScheduleDraft: Equatable, Sendable {
    var source: DirectAddScheduleSource = .new
    var title = ""
    var date = Date(timeIntervalSince1970: 0)
    var startMinute = 9 * 60
    var endMinute = 10 * 60
    var projectID: UUID?
    var lifeAreaID: UUID?
    var estimatedMinutes: Int?

    /// Picking a project gives the item the project's 카테고리, which the form then locks; 없음 keeps
    /// it (2026-11-21). A project with no 카테고리 leaves the 카테고리 as it is.
    mutating func selectProject(_ project: ProjectLinkEntry?) {
        projectID = project?.id
        if let area = project?.lifeAreaID { lifeAreaID = area }
    }

    /// The hour a new 일정 begins with (박건, 2026-12-03): from `date` when it is a whole hour, and from
    /// the next one when it is not.
    static func nextWholeHour(from date: Date, calendar: Calendar) -> DateInterval {
        let hour = calendar.dateInterval(of: .hour, for: date)
        return DateInterval(start: hour?.start == date ? date : (hour?.end ?? date), duration: 3_600)
    }

    /// The day `interval` starts on, and its start and end as minutes of the day.
    mutating func setTime(_ interval: DateInterval, calendar: Calendar) {
        date = interval.start
        startMinute = Self.minuteOfDay(interval.start, calendar: calendar)
        endMinute = Self.minuteOfDay(interval.end, calendar: calendar)
    }

    /// Moves the start, and the end by as much, so the length stays (박건, 2026-12-03).
    mutating func moveStart(to minute: Int) {
        endMinute = (endMinute + minute - startMinute + 24 * 60) % (24 * 60)
        startMinute = minute
    }

    private static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

/// A new 메모 (박건, 2026-12-03): a name, the days it covers, both ends included, and a 카테고리 or none.
struct DirectAddMemoDraft: Equatable, Sendable {
    var title = ""
    private(set) var firstDay = Date(timeIntervalSince1970: 0)
    private(set) var lastDay = Date(timeIntervalSince1970: 0)
    var lifeAreaID: UUID?

    /// The days `interval` touches. An end at midnight is the end of the day before.
    mutating func setDays(_ interval: DateInterval, calendar: Calendar) {
        firstDay = calendar.startOfDay(for: interval.start)
        lastDay = calendar.startOfDay(for: max(interval.start, interval.end.addingTimeInterval(-1)))
    }

    /// Moves the first day, and the last by as many days, as an 일정's start takes its end along.
    mutating func moveFirstDay(to day: Date, calendar: Calendar) {
        let moved = calendar.startOfDay(for: day)
        let days = calendar.dateComponents([.day], from: firstDay, to: lastDay).day ?? 0
        firstDay = moved
        lastDay = calendar.date(byAdding: .day, value: days, to: moved) ?? moved
    }

    /// The last day never comes before the first.
    mutating func moveLastDay(to day: Date, calendar: Calendar) {
        lastDay = max(firstDay, calendar.startOfDay(for: day))
    }

    func dates(calendar: Calendar) throws -> MemoDateRange {
        try MemoDateRange(firstDay: firstDay, lastDay: lastDay, timeZone: calendar.timeZone)
    }
}

enum DirectAddDeadlineMode: String, CaseIterable, Sendable {
    case none
    case dateOnly
    case exactDateTime
}

struct DirectAddTaskDraft: Equatable, Sendable {
    var title = ""
    var projectID: UUID?
    var lifeAreaID: UUID?
    /// A 세부 카테고리 of `lifeAreaID`, for a task without a project.
    var activityCategoryID: UUID?
    var deadlineMode: DirectAddDeadlineMode = .none
    var deadlineDate = Date(timeIntervalSince1970: 0)
    var estimatedMinutes: Int?

    /// Picking a project gives the task the project's 카테고리, which the form then locks; 없음 keeps
    /// it (2026-11-21). The task's own 세부 카테고리 belonged to the 카테고리 it had, so a new
    /// 카테고리 drops it. A project with no 카테고리 leaves both as they are.
    mutating func selectProject(_ project: ProjectLinkEntry?) {
        projectID = project?.id
        guard let area = project?.lifeAreaID else { return }
        if area != lifeAreaID { activityCategoryID = nil }
        lifeAreaID = area
    }

    func deadline(calendar: Calendar) throws -> WorkItemDeadline {
        switch deadlineMode {
        case .none:
            return .none
        case .dateOnly:
            return try .dateOnly(on: deadlineDate, calendar: calendar)
        case .exactDateTime:
            return .exactDateTime(deadlineDate)
        }
    }
}

struct DirectAddProjectDraft: Equatable, Sendable {
    var title = ""
    var lifeAreaID: UUID?
    /// A 세부 카테고리 of `lifeAreaID`.
    var activityCategoryID: UUID?
}

struct DirectAddRoutineDraft: Equatable, Sendable {
    var title = ""
    var lifeAreaID: UUID?
    /// The project the routine belongs to (2026-11-21, schema V10). The store gives a linked routine
    /// the project's 카테고리 and 세부 카테고리.
    var projectID: UUID?
    var desiredOccurrencesPerWeek = 3
    var minimumOccurrencesPerWeek: Int?
    var durationMinutes: Int?

    /// Picking a project gives the routine the project's 카테고리, which the form then locks; 없음
    /// keeps the one it has, as in the routine editor. A project with no 카테고리 leaves it as it is.
    mutating func selectProject(_ project: ProjectLinkEntry?) {
        projectID = project?.id
        if let area = project?.lifeAreaID { lifeAreaID = area }
    }
}

struct DirectAddSessionDraft: Equatable, Sendable {
    var selectedKind: DirectAddKind?
    var schedule = DirectAddScheduleDraft()
    var memo = DirectAddMemoDraft()
    var task = DirectAddTaskDraft()
    var project = DirectAddProjectDraft()
    var routine = DirectAddRoutineDraft()

    /// An 일정 begins at `interval`, or with none at the next whole hour, and a 메모 is on its days, or with
    /// none on the reference date's.
    mutating func begin(
        _ kind: DirectAddKind,
        referenceDate: Date = Date(),
        interval: DateInterval? = nil,
        calendar: Calendar = .current
    ) {
        self = DirectAddSessionDraft()
        selectedKind = kind
        schedule.setTime(
            interval
                ?? DirectAddScheduleDraft.nextWholeHour(from: referenceDate, calendar: calendar),
            calendar: calendar
        )
        memo.setDays(interval ?? DateInterval(start: referenceDate, duration: 0), calendar: calendar)
        task.deadlineDate = referenceDate
    }

    mutating func selectInlineArea(_ areaID: UUID) {
        switch selectedKind {
        case .schedule:
            schedule.lifeAreaID = areaID
        case .task:
            task.lifeAreaID = areaID
            task.activityCategoryID = nil
        case .project:
            project.lifeAreaID = areaID
            project.activityCategoryID = nil
        case .routine:
            routine.lifeAreaID = areaID
        case .memo, .lifeFrame, nil:
            break
        }
    }
}
