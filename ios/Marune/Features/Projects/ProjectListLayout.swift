import Foundation

/// What 관리 › 프로젝트 needs to know of a project to place it, with no model behind it.
struct ProjectListEntry: Equatable, Sendable {
    let id: UUID
    let classification: ProjectClassification
    let deadline: Date?
    let sortOrder: Int
    let createdAt: Date

    init(_ project: Project) {
        id = project.id
        classification = project.classification
        deadline = project.deadline
        sortOrder = project.sortOrder
        createdAt = project.createdAt
    }

    init(
        id: UUID,
        classification: ProjectClassification,
        deadline: Date? = nil,
        sortOrder: Int = 0,
        createdAt: Date = Date(timeIntervalSinceReferenceDate: 0)
    ) {
        self.id = id
        self.classification = classification
        self.deadline = deadline
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }
}

/// The order and the words of 관리 › 프로젝트. Pure and deterministic: the same entries give the
/// same list in any input order.
enum ProjectListLayout {
    /// 집중 and 유지 in one list, for the list to open with. A project with a deadline comes first,
    /// the nearest day first. The ones with no deadline follow in the order the app already keeps:
    /// 집중 before 유지, then `sortOrder`, then when the project was made. Two projects due on the
    /// same day are ordered the same way, so a time of day left in a stored deadline never decides.
    static func weeklyPlanOrder(_ entries: [ProjectListEntry], calendar: Calendar) -> [UUID] {
        entries
            .filter { $0.classification.isInWeeklyPlan }
            .sorted { lhs, rhs in
                switch (lhs.deadline, rhs.deadline) {
                case (.some(let left), .some(let right)):
                    let leftDay = calendar.startOfDay(for: left)
                    let rightDay = calendar.startOfDay(for: right)
                    if leftDay != rightDay { return leftDay < rightDay }
                case (.some, .none):
                    return true
                case (.none, .some):
                    return false
                case (.none, .none):
                    break
                }
                return keptOrder(lhs, rhs)
            }
            .map(\.id)
    }

    /// The projects of one classification in the order the app keeps them, which is where a
    /// project with no deadline stands in the first list and where 보류 and 완료 list theirs.
    static func keptOrder(of classification: ProjectClassification, in entries: [ProjectListEntry]) -> [UUID] {
        entries
            .filter { $0.classification == classification }
            .sorted(by: keptOrder)
            .map(\.id)
    }

    /// The whole order of one pace after `id` swaps places with its neighbor of the same
    /// classification, `offset` places away (-1 up, 1 down). The store orders each pace on its
    /// own and takes the whole pace in one list, and a pace also holds projects of other
    /// classifications (a 보류 project keeps the pace it had), so the others keep their places and
    /// only the slots of this classification trade. Nil when `id` is not in `pace` or the swap
    /// goes past either end.
    static func reorderedPace(
        _ pace: [ProjectListEntry],
        moving id: UUID,
        by offset: Int
    ) -> [UUID]? {
        guard let mover = pace.first(where: { $0.id == id }) else { return nil }
        let sameClassification = pace.filter { $0.classification == mover.classification }.map(\.id)
        guard let index = sameClassification.firstIndex(of: id) else { return nil }
        let destination = index + offset
        guard sameClassification.indices.contains(destination) else { return nil }
        var swapped = sameClassification
        swapped.swapAt(index, destination)
        var next = swapped.makeIterator()
        return pace.map { entry in
            entry.classification == mover.classification ? (next.next() ?? entry.id) : entry.id
        }
    }

    /// `sortOrder` counts inside one pace, so two projects of different paces can share one. The
    /// 집중 before 유지 comparison, then the time the project was made, and its id last, keep the
    /// order total.
    private static func keptOrder(_ lhs: ProjectListEntry, _ rhs: ProjectListEntry) -> Bool {
        let leftRank = lhs.classification == .focus ? 0 : 1
        let rightRank = rhs.classification == .focus ? 0 : 1
        if leftRank != rightRank { return leftRank < rightRank }
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

/// How a project's deadline reads in the list.
enum ProjectDeadlineText {
    /// "12월 15일까지 · 24일 남음", "오늘까지", or "12월 1일까지 · 3일 지남". The days count whole
    /// calendar days from today's date to the deadline's date in `calendar`, so a time of day in the
    /// stored deadline changes nothing. A year is written only when it is not this year's. With
    /// `showsDaysLeft` off the text is the date and 까지 alone: a project on hold or done is not
    /// counted down, and a deadline that has passed on one is not a lateness to point at.
    static func text(
        deadline: Date,
        now: Date,
        calendar: Calendar,
        showsDaysLeft: Bool = true
    ) -> String {
        let date = ReflectDateText.date(
            deadline,
            calendar: calendar,
            referenceYear: calendar.component(.year, from: now)
        )
        guard showsDaysLeft else { return "\(date)까지" }
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: deadline)
        ).day ?? 0
        switch days {
        case 0: return "오늘까지"
        case 1...: return "\(date)까지 · \(days)일 남음"
        default: return "\(date)까지 · \(-days)일 지남"
        }
    }
}
