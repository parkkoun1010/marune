import Foundation
import SwiftData

/// Where a change of the usual week starts (plan §1.1). 이번 주부터 starts today, so the days already
/// past keep the slots they had; 다음 주부터 starts next Monday.
enum UsualWeekChangeStart: Sendable {
    case thisWeek
    case nextWeek
}

/// What a save changed from today to Sunday, for this week's restamp: the rows whose blocks from now on
/// no longer hold, and the rows whose blocks from now on are to be made. A row changed in place is in
/// both.
struct UsualWeekChange: Equatable, Sendable {
    let previousSlotIDs: Set<UUID>
    let currentSlotIDs: Set<UUID>
}

/// Runs after a save from 이번 주부터, with what it changed. This week's restamp plugs in here; until
/// then it does nothing.
typealias UsualWeekAppliedThisWeek = @MainActor @Sendable (UsualWeekChange) async throws -> Void

enum UsualWeekSlotError: Error, Equatable {
    case slotNotFound
    /// A new target that is gone, archived, or finished.
    case targetUnavailable
    /// Another slot takes some of its time on a weekday and a day both are in force.
    case overlapsAnotherSlot
    case endsAfterMidnight
    /// The slot is no longer in force on the day the change would start.
    case endsBeforeTheChange
}

/// The item whose 할 수 있는 시간 is set (plan §1.2): nil is 평소 칸 시간대만, `.anytime` 언제든.
enum UsualWeekAvailabilityOwner: Hashable, Sendable {
    case routine(UUID)
    case project(UUID)
}

/// What the usual-week editor offers and draws: the items a slot can point to, the 카테고리 that color
/// them, and the 보호 일정 under the slots.
struct UsualWeekChoices: Equatable, Sendable {
    struct Item: Identifiable, Equatable, Sendable {
        let target: UsualWeekTarget
        let title: String
        let lifeAreaID: UUID?
        /// A task's project.
        let projectTitle: String?
        /// A routine's or project's 할 수 있는 시간; always nil for a task.
        let availability: UsualWeekAvailability?
        /// Whether a slot may newly point to it: not archived, finished, or gone.
        let isOffered: Bool

        var id: UsualWeekTarget { target }
    }

    let routines: [Item]
    let projects: [Item]
    let tasks: [Item]
    let lifeAreas: [LifeAreaListEntry]
    /// 보호 일정 and unavailable time, sleep included.
    let frames: [RecurringTimePatternValue]

    func item(_ target: UsualWeekTarget) -> Item? {
        switch target {
        case .routine: routines.first { $0.target == target }
        case .project: projects.first { $0.target == target }
        case .task: tasks.first { $0.target == target }
        }
    }
}

extension ScheduleStoreActor {
    /// The slots in force on some day of `days`, by start time.
    func usualWeekSlots(inForceDuring days: DateInterval, calendar: Calendar) throws -> [UsualWeekSlot] {
        let first = UsualWeekSlot.dateKey(days.start, calendar: calendar)
        let last = UsualWeekSlot.dateKey(days.end.addingTimeInterval(-1), calendar: calendar)
        return try usualWeekSlotRows()
            .map(\.slot)
            .filter { $0.isInForce(from: first, through: last) }
            .sorted { ($0.shape.startMinute, $0.id.uuidString) < ($1.shape.startMinute, $1.id.uuidString) }
    }

    func usualWeekChoices() throws -> UsualWeekChoices {
        let routines = try modelContext.fetch(FetchDescriptor<Routine>())
            .sorted { ($0.sortOrder, $0.createdAt, $0.id.uuidString) < ($1.sortOrder, $1.createdAt, $1.id.uuidString) }
        let projectRows = try modelContext.fetch(FetchDescriptor<Project>())
        let windows = Dictionary(projectRows.map { ($0.id, $0.availableWindowsData) }, uniquingKeysWith: { first, _ in first })
        let tasks = try modelContext.fetch(FetchDescriptor<WorkItem>())
            .sorted { ($0.project?.title ?? "", $0.sortOrder, $0.createdAt) < ($1.project?.title ?? "", $1.sortOrder, $1.createdAt) }
        return UsualWeekChoices(
            routines: routines.map {
                UsualWeekChoices.Item(
                    target: .routine($0.id),
                    title: $0.title,
                    lifeAreaID: $0.lifeArea?.id,
                    projectTitle: nil,
                    availability: UsualWeekAvailability.decoded(from: $0.availableWindowsData),
                    isOffered: $0.archivedAt == nil
                )
            },
            projects: ProjectLinkEntry.list(projectRows).map {
                UsualWeekChoices.Item(
                    target: .project($0.id),
                    title: $0.title,
                    lifeAreaID: $0.lifeAreaID,
                    projectTitle: nil,
                    availability: UsualWeekAvailability.decoded(from: windows[$0.id] ?? nil),
                    isOffered: $0.takesNewLinks
                )
            },
            tasks: tasks.map {
                UsualWeekChoices.Item(
                    target: .task($0.id),
                    title: $0.title,
                    lifeAreaID: $0.effectiveLifeArea?.id,
                    projectTitle: $0.project?.title,
                    availability: nil,
                    isOffered: Self.takesNewSlots($0)
                )
            },
            lifeAreas: try fetchLifeAreaList(),
            frames: try fetchRecurringTimePatterns()
        )
    }

    /// Creates a slot (`id` nil) or changes one, from `start` on. A slot in force before that day is
    /// ended the day before and a new row takes the change, so the days and weeks before keep their
    /// base; a slot that starts on that day or later changes in place. Nil when this week does not
    /// change: from 다음 주부터, or when nothing changed.
    @discardableResult
    func saveUsualWeekSlot(
        _ shape: UsualWeekSlotShape,
        replacing id: UUID?,
        from start: UsualWeekChangeStart,
        calendar: Calendar,
        at now: Date
    ) throws -> UsualWeekChange? {
        let rows = try usualWeekSlotRows()
        let current = try id.map { id in
            guard let found = rows.first(where: { $0.slot.id == id }) else { throw UsualWeekSlotError.slotNotFound }
            return found
        }
        if let current, shape == current.slot.shape { return nil }
        let (fromKey, dayBeforeKey) = Self.usualWeekChangeKeys(start, calendar: calendar, now: now)
        let endKey = current?.slot.activeEndDateKey
        if let endKey, endKey < fromKey { throw UsualWeekSlotError.endsBeforeTheChange }
        let label = try usualWeekLabel(for: shape.kind, keeping: current?.slot.target)
        // The row changed in place: one that starts on that day or later.
        let kept = current.flatMap { ($0.slot.activeStartDateKey ?? "") < fromKey ? nil : $0 }
        let value = try shape.patternValue(
            id: kept?.slot.id ?? UUID(),
            label: label,
            activeStartDateKey: fromKey,
            activeEndDateKey: endKey,
            createdAt: kept?.row.createdAt ?? now,
            updatedAt: now
        )
        let slot = UsualWeekSlot(id: value.id, label: label, shape: shape, activeStartDateKey: fromKey, activeEndDateKey: endKey)
        if rows.contains(where: { $0.slot.id != current?.slot.id && $0.slot.overlaps(slot) }) {
            throw UsualWeekSlotError.overlapsAnotherSlot
        }
        let trustBaseline = try planningTrustSourceBaseline()
        if let kept {
            kept.row.apply(value)
        } else {
            if let current { try end(current, after: dayBeforeKey, at: now) }
            modelContext.insert(RecurringTimePattern(value))
        }
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: now)
        guard start == .thisWeek else { return nil }
        return UsualWeekChange(
            previousSlotIDs: Set([current?.slot.id].compactMap { $0 }),
            currentSlotIDs: [value.id]
        )
    }

    /// Takes a slot out from `start` on: one in force before that day ends the day before, so the days
    /// before keep it, and one that starts on that day or later is deleted.
    @discardableResult
    func deleteUsualWeekSlot(
        id: UUID,
        from start: UsualWeekChangeStart,
        calendar: Calendar,
        at now: Date
    ) throws -> UsualWeekChange? {
        guard let current = try usualWeekSlotRows().first(where: { $0.slot.id == id }) else {
            throw UsualWeekSlotError.slotNotFound
        }
        let (fromKey, dayBeforeKey) = Self.usualWeekChangeKeys(start, calendar: calendar, now: now)
        if let endKey = current.slot.activeEndDateKey, endKey < fromKey { throw UsualWeekSlotError.endsBeforeTheChange }
        let trustBaseline = try planningTrustSourceBaseline()
        if (current.slot.activeStartDateKey ?? "") < fromKey {
            try end(current, after: dayBeforeKey, at: now)
        } else {
            modelContext.delete(current.row)
        }
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: now)
        return start == .thisWeek ? UsualWeekChange(previousSlotIDs: [id], currentSlotIDs: []) : nil
    }

    /// Sets when a routine or a project can be done (plan §1.2), as its `availableWindowsData`.
    func setUsualWeekAvailability(
        _ availability: UsualWeekAvailability?,
        of owner: UsualWeekAvailabilityOwner,
        at now: Date
    ) throws {
        let data = try availability?.encoded()
        let trustBaseline = try planningTrustSourceBaseline()
        switch owner {
        case .routine(let id):
            var descriptor = FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            guard let routine = try modelContext.fetch(descriptor).first else { throw UsualWeekSlotError.targetUnavailable }
            guard UsualWeekAvailability.decoded(from: routine.availableWindowsData) != availability else { return }
            routine.availableWindowsData = data
            routine.updatedAt = now
        case .project(let id):
            var descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            guard let project = try modelContext.fetch(descriptor).first else { throw UsualWeekSlotError.targetUnavailable }
            guard UsualWeekAvailability.decoded(from: project.availableWindowsData) != availability else { return }
            project.availableWindowsData = data
            project.updatedAt = now
        }
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: now)
    }

    private func usualWeekSlotRows() throws -> [(row: RecurringTimePattern, slot: UsualWeekSlot)] {
        try modelContext.fetch(FetchDescriptor<RecurringTimePattern>()).compactMap { row in
            UsualWeekSlot(try row.value()).map { (row, $0) }
        }
    }

    /// The row in force through `lastKey` alone, its shape as it was.
    private func end(_ current: (row: RecurringTimePattern, slot: UsualWeekSlot), after lastKey: String, at now: Date) throws {
        current.row.apply(try current.slot.shape.patternValue(
            id: current.slot.id,
            label: current.slot.label,
            activeStartDateKey: current.slot.activeStartDateKey,
            activeEndDateKey: lastKey,
            createdAt: current.row.createdAt,
            updatedAt: now
        ))
    }

    /// The slot's name: its target's title, 자유, or 완충. A new target must take new slots; the one the
    /// slot already points to is kept as it is.
    private func usualWeekLabel(for kind: UsualWeekSlotShape.Kind, keeping current: UsualWeekTarget?) throws -> String {
        guard case .item(let target, _, _, _) = kind else {
            if case .free = kind { return "자유" }
            return "완충"
        }
        let title: String?
        let offered: Bool
        switch target {
        case .routine(let id):
            let routine = try modelContext.fetch(FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })).first
            (title, offered) = (routine?.title, routine.map { $0.archivedAt == nil } ?? false)
        case .project(let id):
            let project = try modelContext.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })).first
            (title, offered) = (project?.title, project.map { $0.archivedAt == nil && $0.classification.isOpen } ?? false)
        case .task(let id):
            let task = try modelContext.fetch(FetchDescriptor<WorkItem>(predicate: #Predicate { $0.id == id })).first
            (title, offered) = (task?.title, task.map(Self.takesNewSlots) ?? false)
        }
        guard let title, offered || target == current else { throw UsualWeekSlotError.targetUnavailable }
        return title
    }

    private static func takesNewSlots(_ task: WorkItem) -> Bool {
        task.status != .completed && task.status != .excluded
            && (task.project.map { $0.archivedAt == nil && $0.classification.isOpen } ?? true)
    }

    /// The first day a change from `start` takes, and the day before it, as date keys.
    private static func usualWeekChangeKeys(
        _ start: UsualWeekChangeStart,
        calendar: Calendar,
        now: Date
    ) -> (from: String, dayBefore: String) {
        let day = switch start {
        case .thisWeek: calendar.startOfDay(for: now)
        case .nextWeek: MaruneWeekSemantics.interval(containing: now, calendar: calendar).end
        }
        let dayBefore = calendar.date(byAdding: .day, value: -1, to: day) ?? day
        return (UsualWeekSlot.dateKey(day, calendar: calendar), UsualWeekSlot.dateKey(dayBefore, calendar: calendar))
    }
}
