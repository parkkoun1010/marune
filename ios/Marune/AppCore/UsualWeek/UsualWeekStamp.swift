import Foundation

/// The week the usual week fills (USUAL_WEEK_PLAN §1.4): Monday 00:00 to the next Monday 00:00. Day 0 is Monday,
/// and a time is minutes from its day's 00:00, as the engine counts them.
struct UsualWeekCalendar: Sendable {
    let calendar: Calendar
    /// Monday's 00:00 through the next Monday's.
    let dayStarts: [Date]

    init(containing date: Date, calendar: Calendar) {
        self.calendar = calendar
        let monday = MaruneWeekSemantics.interval(containing: date, calendar: calendar).start
        dayStarts = (0...7).map {
            calendar.date(byAdding: .day, value: $0, to: monday) ?? monday.addingTimeInterval(Double($0) * 86_400)
        }
    }

    var interval: DateInterval { DateInterval(start: dayStarts[0], end: dayStarts[7]) }

    func date(day: Int, minute: Int) -> Date { dayStarts[day].addingTimeInterval(Double(minute) * 60) }

    /// Minutes from Monday 00:00, kept inside the week.
    func minute(_ date: Date) -> Int {
        if date <= dayStarts[0] { return 0 }
        if date >= dayStarts[7] { return 7 * 1_440 }
        let day = (0..<7).last { dayStarts[$0] <= date } ?? 0
        return day * 1_440 + Int(date.timeIntervalSince(dayStarts[day]) / 60)
    }

    /// The part of [start, end) on each day of the week, in minutes from that day's 00:00.
    func pieces(from start: Date, to end: Date) -> [(day: Int, start: Int, end: Int)] {
        (0..<7).compactMap { day in
            let a = max(start, dayStarts[day]), z = min(end, dayStarts[day + 1])
            guard a < z else { return nil }
            return (day, Int(a.timeIntervalSince(dayStarts[day]) / 60), Int(z.timeIntervalSince(dayStarts[day]) / 60))
        }
    }

    /// The day's key as a slot's active range stores it (`RecurringTimePatternProjector`).
    func dateKey(day: Int) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: dayStarts[day])
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Whether a slot is active on the day: its weekday and its period.
    func isActive(_ slot: RecurringTimePatternValue, day: Int) -> Bool {
        let weekday = day == 6 ? 1 : day + 2
        guard slot.weekdays.contains(calendarWeekday: weekday) else { return false }
        let key = dateKey(day: day)
        if let start = slot.activeStartDateKey, key < start { return false }
        if let end = slot.activeEndDateKey, key > end { return false }
        return true
    }
}

/// What a slot of the usual week points to (§1.1).
enum UsualWeekTarget: Hashable, Sendable {
    case routine(UUID)
    case project(UUID)
    case task(UUID)

    init?(_ slot: RecurringTimePatternValue) {
        if let id = slot.routineID {
            self = .routine(id)
        } else if let id = slot.projectID {
            self = .project(id)
        } else if let id = slot.workItemID {
            self = .task(id)
        } else {
            return nil
        }
    }

    var id: UUID {
        switch self {
        case .routine(let id), .project(let id), .task(let id): id
        }
    }

    /// The engine's key for the item.
    var key: String { id.uuidString }
}

/// One block a slot of the usual week gives a date (§1.4, §2.1): made as a plan, or made already pushed out when its
/// time meets another block.
struct UsualWeekStamp: Equatable, Sendable {
    let id: UUID
    let key: String
    let patternID: UUID
    let target: UsualWeekTarget
    let start: Date
    let end: Date
    /// The block whose time it meets; it is then made pushed out by that block.
    let pushedOutBy: UUID?

    var minutes: Int { Int(end.timeIntervalSince(start) / 60) }

    static let keyPrefix = "usual:"

    static func key(patternID: UUID, dateKey: String) -> String {
        "\(keyPrefix)\(patternID.uuidString):\(dateKey)"
    }

    /// The pattern a stamp key names.
    static func patternID(ofKey key: String?) -> UUID? {
        guard let key, key.hasPrefix(keyPrefix) else { return nil }
        let parts = key.dropFirst(keyPrefix.count).split(separator: ":")
        return parts.first.flatMap { UUID(uuidString: String($0)) }
    }

    /// The stamps the week still needs: one per slot that points to an item, per date it is active on, for each
    /// `stampable` item, starting at `from` or later, whose key no block holds yet (so a week stamped twice is stamped
    /// once). A stamp that meets an `occupied` block, or an earlier stamp of the same run, is pushed out by it.
    static func plan(
        week: UsualWeekCalendar,
        slots: [RecurringTimePatternValue],
        stampable: Set<UsualWeekTarget>,
        existingKeys: Set<String>,
        occupied: [(id: UUID, start: Date, end: Date)],
        from: Date? = nil,
        makeID: () -> UUID = UUID.init
    ) -> [UsualWeekStamp] {
        let itemSlots = slots
            .filter { $0.treatment == .usualFixed || $0.treatment == .usualShortenable }
            .sorted { (start($0), $0.id.uuidString) < (start($1), $1.id.uuidString) }
        var taken = occupied.sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
        var stamps: [UsualWeekStamp] = []
        for day in 0..<7 {
            for slot in itemSlots where week.isActive(slot, day: day) {
                guard let target = UsualWeekTarget(slot), stampable.contains(target),
                      case .fixed(let startMinute, let minutes) = slot.timeShape else { continue }
                let start = week.date(day: day, minute: startMinute)
                let end = start.addingTimeInterval(Double(minutes) * 60)
                if let from, start < from { continue }
                let key = key(patternID: slot.id, dateKey: week.dateKey(day: day))
                guard !existingKeys.contains(key) else { continue }
                let stamp = UsualWeekStamp(
                    id: makeID(), key: key, patternID: slot.id, target: target, start: start, end: end,
                    pushedOutBy: taken.first { $0.start < end && start < $0.end }?.id
                )
                stamps.append(stamp)
                if stamp.pushedOutBy == nil {
                    taken.append((stamp.id, start, end))
                }
            }
        }
        return stamps
    }

    private static func start(_ slot: RecurringTimePatternValue) -> Int {
        switch slot.timeShape {
        case .fixed(let start, _): start
        case .flexibleProtected(let start, _, _): start
        }
    }
}
