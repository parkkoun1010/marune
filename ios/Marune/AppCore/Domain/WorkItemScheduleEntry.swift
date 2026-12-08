import Foundation

extension WorkItem {
    /// Whether `+` › 일정 made this item. That path writes the item, its block, and the block's
    /// detail in one save with one `date`, so the item's `createdAt` equals the `createdAt` of one
    /// of its `ProjectWorkBlock`s to the bit. Every other path that gives an item a block writes the
    /// block for an item that already exists, at a later instant. A superseded block keeps its
    /// detail, so an 일정 whose time was changed keeps the mark.
    ///
    /// The limit: a clock that does not move. Where one instant is both when the item is made and
    /// when it is scheduled (the frozen clocks of the UI fixtures and the QA store), an item that
    /// was scheduled later looks like an 일정. Nothing in the data tells the two apart there.
    /// Reflect's 할 일 card leaves these out by the same rule (`phase7FIsScheduleEntry`). The planning
    /// reads ask the store the same question in their fetch (`planningStandaloneWorkItems`), so a
    /// change of the rule changes that predicate too.
    var isScheduleEntry: Bool {
        (workBlocks ?? []).contains { $0.createdAt == createdAt }
    }

    /// Where the item's planned block stands now: the earliest one that is planned and has a time
    /// of day. Nil when it has none, such as an 일정 that was cancelled.
    var plannedInterval: DateInterval? {
        (workBlocks ?? [])
            .compactMap(\.scheduledBlock)
            .filter { $0.planState == .planned && !$0.isAllDay && $0.plannedEnd >= $0.plannedStart }
            .min { ($0.plannedStart, $0.id.uuidString) < ($1.plannedStart, $1.id.uuidString) }
            .map { DateInterval(start: $0.plannedStart, end: $0.plannedEnd) }
    }
}
