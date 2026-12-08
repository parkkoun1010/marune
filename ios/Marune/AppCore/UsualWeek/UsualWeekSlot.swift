import Foundation

// `UsualWeekTarget`, what a slot points to, is declared with the stamp (UsualWeekStamp.swift).

/// What a slot holds and when, apart from the days it is in force. Each kind keeps only what it may
/// have, so a 자유 slot never carries travel and a 완충 slot never points to anything.
struct UsualWeekSlotShape: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// A routine's, project's, or task's time, kept at its length unless `shortenable`.
        case item(UsualWeekTarget, shortenable: Bool, travelBeforeMinutes: Int, travelAfterMinutes: Int)
        /// 자유, of which `protectedMinutes` are 꼭 쉬는 시간.
        case free(protectedMinutes: Int)
        /// 완충.
        case buffer
    }

    var kind: Kind
    var weekdays: RecurringWeekdaySet
    var startMinute: Int
    var lengthMinutes: Int

    /// The row that stores the slot, through the pattern validator. A slot ends by midnight, since
    /// the usual week is drawn and counted day by day.
    func patternValue(
        id: UUID,
        label: String,
        activeStartDateKey: String?,
        activeEndDateKey: String?,
        createdAt: Date,
        updatedAt: Date
    ) throws -> RecurringTimePatternValue {
        var treatment = RecurringTimePatternTreatment.usualBuffer
        var timeShape = RecurringLocalTimeShape.fixed(startMinute: startMinute, durationMinutes: lengthMinutes)
        var travel = (before: 0, after: 0)
        var target: UsualWeekTarget?
        switch kind {
        case .item(let item, let shortenable, let before, let after):
            treatment = shortenable ? .usualShortenable : .usualFixed
            travel = (before, after)
            target = item
        case .free(let protectedMinutes):
            treatment = .usualFree
            timeShape = .flexibleProtected(
                windowStartMinute: startMinute,
                windowLengthMinutes: lengthMinutes,
                requiredProtectedMinutes: protectedMinutes
            )
        case .buffer:
            break
        }
        let value = try RecurringTimePatternValue(
            id: id,
            label: label,
            kind: .custom,
            weekdays: weekdays,
            timeShape: timeShape,
            treatment: treatment,
            activeStartDateKey: activeStartDateKey,
            activeEndDateKey: activeEndDateKey,
            travelBeforeMinutes: travel.before,
            travelAfterMinutes: travel.after,
            origin: .manual,
            projectID: target.flatMap { if case .project(let id) = $0 { id } else { nil } },
            routineID: target.flatMap { if case .routine(let id) = $0 { id } else { nil } },
            workItemID: target.flatMap { if case .task(let id) = $0 { id } else { nil } },
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        guard startMinute + lengthMinutes <= 1_440 else { throw UsualWeekSlotError.endsAfterMidnight }
        return value
    }
}

/// A slot of the usual week as its row stores it: the shape and the days it is in force. A slot
/// changed in the middle of a week is two rows, the old one ending the day before the new one
/// starts, so read a week day by day with `occurs(on:calendar:)`.
struct UsualWeekSlot: Identifiable, Equatable, Sendable {
    let id: UUID
    /// The name saved with the slot: its target's title then, 자유, or 완충.
    let label: String
    let shape: UsualWeekSlotShape
    /// The first and last days in force as date keys ("2026-12-07"), nil for no bound.
    let activeStartDateKey: String?
    let activeEndDateKey: String?

    init(id: UUID, label: String, shape: UsualWeekSlotShape, activeStartDateKey: String?, activeEndDateKey: String?) {
        self.id = id
        self.label = label
        self.shape = shape
        self.activeStartDateKey = activeStartDateKey
        self.activeEndDateKey = activeEndDateKey
    }

    /// Nil for a row that is not a slot: 보호 일정 and unavailable time.
    init?(_ value: RecurringTimePatternValue) {
        let kind: UsualWeekSlotShape.Kind
        let start: Int
        let length: Int
        switch (value.treatment, value.timeShape) {
        case (.usualFixed, .fixed(let s, let d)), (.usualShortenable, .fixed(let s, let d)):
            let target = value.routineID.map(UsualWeekTarget.routine)
                ?? value.projectID.map(UsualWeekTarget.project)
                ?? value.workItemID.map(UsualWeekTarget.task)
            guard let target else { return nil }
            kind = .item(
                target,
                shortenable: value.treatment == .usualShortenable,
                travelBeforeMinutes: value.travelBeforeMinutes,
                travelAfterMinutes: value.travelAfterMinutes
            )
            (start, length) = (s, d)
        case (.usualFree, .flexibleProtected(let s, let l, let required)):
            kind = .free(protectedMinutes: required)
            (start, length) = (s, l)
        case (.usualBuffer, .fixed(let s, let d)):
            kind = .buffer
            (start, length) = (s, d)
        default:
            return nil
        }
        self.init(
            id: value.id,
            label: value.label,
            shape: UsualWeekSlotShape(kind: kind, weekdays: value.weekdays, startMinute: start, lengthMinutes: length),
            activeStartDateKey: value.activeStartDateKey,
            activeEndDateKey: value.activeEndDateKey
        )
    }

    var target: UsualWeekTarget? {
        if case .item(let target, _, _, _) = shape.kind { target } else { nil }
    }

    var endMinute: Int { shape.startMinute + shape.lengthMinutes }

    var minutesPerWeek: Int { shape.lengthMinutes * shape.weekdays.bitmask.nonzeroBitCount }

    /// Whether the slot is in force on some day from `first` through `last`, both date keys.
    func isInForce(from first: String, through last: String) -> Bool {
        (activeStartDateKey ?? first) <= last && first <= (activeEndDateKey ?? last)
    }

    /// Whether the slot falls on `date`: in force that day and on its weekday.
    func occurs(on date: Date, calendar: Calendar) -> Bool {
        let key = Self.dateKey(date, calendar: calendar)
        return isInForce(from: key, through: key)
            && shape.weekdays.contains(calendarWeekday: calendar.component(.weekday, from: date))
    }

    /// Whether the two take the same minute of the same weekday on a day both are in force.
    func overlaps(_ other: UsualWeekSlot) -> Bool {
        let periodsMeet = (activeStartDateKey ?? "") <= (other.activeEndDateKey ?? "~")
            && (other.activeStartDateKey ?? "") <= (activeEndDateKey ?? "~")
        return periodsMeet
            && shape.weekdays.bitmask & other.shape.weekdays.bitmask != 0
            && shape.startMinute < other.endMinute
            && other.shape.startMinute < endMinute
    }

    static func dateKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// The hours of a usual week (plan §1.1, §3.2): what the slots give each 카테고리 of what they point
/// to, then 자유, the 꼭 쉬는 시간 inside it, and 완충, in minutes a week.
struct UsualWeekTotals: Equatable, Sendable {
    /// Keyed by the 카테고리 of each slot's target; nil for a target with none.
    private(set) var byLifeArea: [UUID?: Int] = [:]
    private(set) var free = 0
    private(set) var protectedFree = 0
    private(set) var buffer = 0

    init(_ slots: [UsualWeekSlot], lifeArea: (UsualWeekTarget) -> UUID?) {
        for slot in slots {
            let minutes = slot.minutesPerWeek
            switch slot.shape.kind {
            case .item(let target, _, _, _):
                byLifeArea[lifeArea(target), default: 0] += minutes
            case .free(let protectedMinutes):
                free += minutes
                protectedFree += protectedMinutes * slot.shape.weekdays.bitmask.nonzeroBitCount
            case .buffer:
                buffer += minutes
            }
        }
    }
}
