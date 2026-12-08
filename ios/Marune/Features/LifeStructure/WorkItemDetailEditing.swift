import Foundation

// What a task's detail changes in place (2026-11-22): every row of the detail saves as soon as it is
// picked, as a project's detail does. Each change is a `WorkItemInPlaceEdit`, and `WorkItemDetailWriter`
// makes it through the store path that already owns that change, so validation, the Trust record,
// and the cascades stay the path's, and picking what is stored writes nothing.

/// How the 마감 row of a task's detail treats the days 박건 picks, as the + form treats the kinds of
/// deadline: a task with no deadline, or a date-only one, gets a date-only deadline on the day; one
/// with a time keeps its time when the day changes.
enum WorkItemDeadlineEditing {
    /// The deadline the task has once `day` is picked on the calendar of the row.
    static func picking(
        _ day: Date,
        over current: WorkItemDeadline,
        calendar: Calendar
    ) throws -> WorkItemDeadline {
        guard current.kind == .exactDateTime else {
            return try .dateOnly(on: day, calendar: calendar)
        }
        guard let exact = current.exactDate else { throw WorkItemDomainError.invalidDeadline }
        let date = calendar.dateComponents([.year, .month, .day], from: day)
        let time = calendar.dateComponents([.hour, .minute, .second, .nanosecond], from: exact)
        guard let moved = calendar.date(from: DateComponents(
            year: date.year, month: date.month, day: date.day,
            hour: time.hour, minute: time.minute, second: time.second, nanosecond: time.nanosecond
        )) else {
            throw WorkItemDomainError.invalidDeadline
        }
        return .exactDateTime(moved)
    }

    /// The day the calendar shows picked for a deadline, or nil for none: a date-only deadline is its
    /// own civil date, shown at noon of that date in `calendar`, and an exact one is its instant.
    static func selectedDay(of deadline: WorkItemDeadline, calendar: Calendar) -> Date? {
        switch deadline.kind {
        case .none:
            return nil
        case .dateOnly:
            guard let key = deadline.localDateKey.flatMap(PlanningLocalDateKey.init(canonicalValue:)) else {
                return nil
            }
            return calendar.date(from: DateComponents(year: key.year, month: key.month, day: key.day, hour: 12))
        case .exactDateTime:
            return deadline.exactDate
        }
    }
}

/// The lengths the 예상 시간 row of a task's detail lists, and the weekly list's 예상 and 남은 시간:
/// every quarter hour from 15 minutes to 4 hours (step 1 S12; the eight of 2026-11-22 were 15, 30,
/// 45, 60, 90, 120, 180, and 240).
enum WorkItemEstimateChoices {
    static let standard = Array(stride(from: 15, through: 240, by: QuarterHourChoices.unitMinutes))

    /// The standard lengths, with the length the task has added where it falls when it is not one of
    /// them, so the menu can always check what is stored.
    static func lengths(including current: Int?) -> [Int] {
        guard let current, !standard.contains(current) else { return standard }
        return (standard + [current]).sorted()
    }

    /// "30분", or 없음 for a task with no estimate.
    static func text(_ minutes: Int?) -> String {
        minutes.map { "\($0)분" } ?? "없음"
    }
}

/// One change of a task made in place. 보류 is `.stage(.onHold)`, which stores 막힘 unless the task
/// already reads as 보류.
enum WorkItemInPlaceEdit: Equatable, Sendable {
    case title(String)
    case stage(WorkItemStage)
    case lifeArea(UUID)
    case activityCategory(UUID?)
    /// A project to move the task into, or nil for none: the task stays in the 카테고리 it has.
    case project(UUID?)
    /// A day picked on the 마감 row, or nil to take the deadline away.
    case deadlineDay(Date?)
    case estimatedMinutes(Int?)
    case isCritical(Bool)
    case notes(String)
}

/// The full editor's save: the four fields it holds, written as one change.
struct WorkItemEditorValues: Equatable, Sendable {
    var title: String
    var notes: String
    var estimatedMinutes: Int?
    var isCritical: Bool
}

@MainActor
struct WorkItemDetailWriter {
    let owner: PlanningPersistenceOwner
    let calendar: Calendar

    /// Makes `edit` on the task `detail` was read from, at `date`. A pick that is what the task
    /// already has writes nothing. A stale detail is refused by the path, as every write is made
    /// against the version the detail read.
    func apply(
        _ edit: WorkItemInPlaceEdit,
        to detail: StandaloneWorkItemManagementReader.Detail,
        id: UUID,
        at date: Date
    ) async throws {
        switch edit {
        case .stage(let stage):
            let status = stage.stored(replacing: detail.status)
            guard status != detail.status else { return }
            _ = try await owner.setWorkItemStatus(
                id: id, expectedUpdatedAt: detail.updatedAt, status: status, at: date
            )
        case .lifeArea(let lifeAreaID):
            guard lifeAreaID != detail.lifeAreaID else { return }
            _ = try await owner.setWorkItemLifeArea(
                id: id, expectedUpdatedAt: detail.updatedAt, lifeAreaID: lifeAreaID, at: date
            )
        case .activityCategory(let activityCategoryID):
            guard activityCategoryID != detail.activityCategoryID else { return }
            _ = try await owner.setWorkItemActivityCategory(
                id: id, expectedUpdatedAt: detail.updatedAt, activityCategoryID: activityCategoryID, at: date
            )
        case .project(let projectID):
            guard projectID != detail.projectID else { return }
            let placement: WorkItemPlacement
            if let projectID {
                placement = .project(projectID: projectID)
            } else if let lifeAreaID = detail.lifeAreaID {
                placement = .standalone(lifeAreaID: lifeAreaID)
            } else {
                return
            }
            _ = try await owner.reparentWorkItem(
                id: id, expectedUpdatedAt: detail.updatedAt, to: placement, at: date
            )
        case .title(let title):
            try await save(detail, id: id, at: date) { $0.title = title }
        case .deadlineDay(let day):
            let deadline: WorkItemDeadline = try day.map {
                try WorkItemDeadlineEditing.picking($0, over: detail.deadline, calendar: calendar)
            } ?? WorkItemDeadline.none
            try await save(detail, id: id, at: date) { $0.deadline = deadline }
        case .estimatedMinutes(let minutes):
            try await save(detail, id: id, at: date) { $0.estimatedMinutes = minutes }
        case .isCritical(let isCritical):
            try await save(detail, id: id, at: date) { $0.isCritical = isCritical }
        case .notes(let notes):
            try await save(detail, id: id, at: date) { $0.notes = notes }
        }
    }

    /// The full editor's save: its four fields in one write, the rest of the task as it is.
    func saveEditor(
        _ values: WorkItemEditorValues,
        over detail: StandaloneWorkItemManagementReader.Detail,
        id: UUID,
        at date: Date
    ) async throws {
        try await save(detail, id: id, at: date) {
            $0.title = values.title
            $0.notes = values.notes
            $0.estimatedMinutes = values.estimatedMinutes
            $0.isCritical = values.isCritical
        }
    }

    /// Deletes the task, as the project's 할 일 are deleted: at once, and not to be undone.
    func delete(
        _ detail: StandaloneWorkItemManagementReader.Detail,
        id: UUID,
        at date: Date
    ) async throws {
        try await owner.deleteWorkItem(id: id, expectedUpdatedAt: detail.updatedAt, at: date)
    }

    /// The whole task as the store's editor path takes it, with `change` made on it. A task with
    /// no place is not written.
    private func save(
        _ detail: StandaloneWorkItemManagementReader.Detail,
        id: UUID,
        at date: Date,
        change: (inout WorkItemEditableValues) -> Void
    ) async throws {
        guard let placement = detail.placement else { return }
        var values = WorkItemEditableValues(
            title: detail.title,
            notes: detail.notes ?? "",
            estimatedMinutes: detail.estimatedMinutes,
            isCritical: detail.isCritical,
            deadline: detail.deadline
        )
        change(&values)
        _ = try await owner.updateWorkItem(
            id: id,
            expectedUpdatedAt: detail.updatedAt,
            values: WorkItemWriteValues(
                title: values.title,
                notes: values.notes,
                status: detail.status,
                estimatedMinutes: values.estimatedMinutes,
                isCritical: values.isCritical,
                deadline: values.deadline,
                placement: placement
            ),
            at: date
        )
    }
}

/// What the editor path of a task writes besides its status and its place.
private struct WorkItemEditableValues {
    var title: String
    var notes: String
    var estimatedMinutes: Int?
    var isCritical: Bool
    var deadline: WorkItemDeadline
}
