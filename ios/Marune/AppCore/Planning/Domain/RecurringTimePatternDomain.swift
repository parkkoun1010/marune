import Foundation

enum RecurringTimePatternKind: String, CaseIterable, Codable, Sendable {
    case sleep
    case meal
    case transit
    case lifeMaintenance
    case fixedCommitment
    case custom
}

enum RecurringTimePatternTreatment: String, CaseIterable, Codable, Sendable {
    case unavailable
    case protected
    /// A slot of the usual week (U1, 2026-12-05, `docs/USUAL_WEEK_PLAN.md` §1.1) for a routine, a project,
    /// or a task, kept at its length.
    case usualFixed
    /// Such a slot that the user lets be shortened.
    case usualShortenable
    /// 자유: free time placed on purpose. Its required minutes are its 꼭 쉬는 시간.
    case usualFree
    /// 완충: time kept for replanning.
    case usualBuffer

    /// A slot of the usual week, rather than protected time: no 보호 일정 list, blocked time, or life
    /// frame reads one.
    var isUsualWeekSlot: Bool {
        switch self {
        case .unavailable, .protected: false
        case .usualFixed, .usualShortenable, .usualFree, .usualBuffer: true
        }
    }
}

enum RecurringTimePatternOrigin: String, CaseIterable, Codable, Sendable {
    case manual
    case calendarConfirmed
}

enum RecurringTimeShapeKind: String, CaseIterable, Codable, Sendable {
    case fixed
    case flexibleProtected
}

enum RecurringTimePatternValidationError: Error, Equatable, Sendable {
    case emptyLabel
    case emptyWeekdays
    case invalidWeekdayMask
    case invalidStartMinute
    case invalidDuration
    case invalidFlexibleWindow
    case flexibleMustBeProtected
    case invalidTravelDuration
    case travelRequiresFixedCommitment
    case invalidActiveRange
    case invalidRawValue
    /// A usual-week slot's kind, time shape, or travel is not its treatment's.
    case invalidUsualSlotShape
    /// A row points to a routine, project, or task other than its treatment allows.
    case invalidUsualSlotTarget
}

/// Sunday is bit 0 and Saturday is bit 6, matching Calendar weekday values 1...7.
struct RecurringWeekdaySet: Equatable, Hashable, Codable, Sendable {
    let bitmask: Int

    init(bitmask: Int) throws {
        guard bitmask > 0 else {
            throw RecurringTimePatternValidationError.emptyWeekdays
        }
        guard bitmask & ~0x7f == 0 else {
            throw RecurringTimePatternValidationError.invalidWeekdayMask
        }
        self.bitmask = bitmask
    }

    func contains(calendarWeekday: Int) -> Bool {
        guard (1 ... 7).contains(calendarWeekday) else { return false }
        return bitmask & (1 << (calendarWeekday - 1)) != 0
    }
}

enum RecurringLocalTimeShape: Equatable, Hashable, Codable, Sendable {
    case fixed(startMinute: Int, durationMinutes: Int)
    case flexibleProtected(
        windowStartMinute: Int,
        windowLengthMinutes: Int,
        requiredProtectedMinutes: Int
    )
}

/// Which day a stored weekday names, and the day the app shows for it.
///
/// Stored weekdays keep one meaning, so nothing migrates: a sleep's weekday is the day the user
/// wakes, and every other pattern's is the day its interval starts. A sleep that reaches midnight,
/// fixed or a 유동 window, therefore starts the day before its weekday.
///
/// The app shows and edits a sleep by the day it starts, counting a day from waking to waking
/// (2026-11-19): a sleep that starts from 00:00 up to, but not including, 12:00 counts as the day
/// before. So the shown day is the stored weekday minus one for an overnight sleep and for one that
/// starts after midnight, the stored weekday itself for a sleep inside one afternoon or evening,
/// and minus two only for a sleep longer than 12 hours that starts before noon and reaches
/// midnight. A 23:00–07:00 sleep shown on Monday is stored on Tuesday, a 01:00–09:00 sleep shown
/// on Saturday happens on Sunday at 01:00, and a 13:00–14:00 nap shown on Monday happens on
/// Monday. Two sleeps can share a stored weekday and still show on different days, so a check
/// that a set of days covers the week compares each sleep's shown days.
enum RecurringTimePatternDaySemantics {
    static func occurrenceStartMinuteOffset(
        kind: RecurringTimePatternKind,
        timeShape: RecurringLocalTimeShape
    ) -> Int {
        guard kind == .sleep else { return 0 }
        return reachesMidnight(timeShape) ? -1_440 : 0
    }

    static func occurrenceStartWeekday(
        selectedWeekday: Int,
        kind: RecurringTimePatternKind,
        timeShape: RecurringLocalTimeShape
    ) -> Int {
        guard occurrenceStartMinuteOffset(kind: kind, timeShape: timeShape) < 0 else {
            return selectedWeekday
        }
        return selectedWeekday == 1 ? 7 : selectedWeekday - 1
    }

    /// The days a sleep stored on `weekdays` with `shape` is shown and edited on: each stored day
    /// moves back by `sleepShownDayShift(shape)`.
    static func sleepShownDays(
        ofStored weekdays: RecurringWeekdaySet,
        shape: RecurringLocalTimeShape
    ) -> RecurringWeekdaySet {
        RecurringWeekdaySet(movedBitmask: moved(weekdays.bitmask, by: -sleepShownDayShift(shape)))
    }

    /// The stored weekdays, the days the user wakes, of a sleep with `shape` shown on `days`: the
    /// exact inverse of `sleepShownDays(ofStored:shape:)`.
    static func storedSleepWeekdays(
        ofShown days: RecurringWeekdaySet,
        shape: RecurringLocalTimeShape
    ) -> RecurringWeekdaySet {
        RecurringWeekdaySet(movedBitmask: moved(days.bitmask, by: sleepShownDayShift(shape)))
    }

    /// How many days the stored weekday of a sleep with `shape` comes after its shown day: one when
    /// it starts before noon, and one more when it reaches midnight.
    static func sleepShownDayShift(_ shape: RecurringLocalTimeShape) -> Int {
        (startMinute(shape) < 720 ? 1 : 0) + (reachesMidnight(shape) ? 1 : 0)
    }

    private static func startMinute(_ shape: RecurringLocalTimeShape) -> Int {
        switch shape {
        case .fixed(let startMinute, _): startMinute
        case .flexibleProtected(let windowStartMinute, _, _): windowStartMinute
        }
    }

    private static func reachesMidnight(_ shape: RecurringLocalTimeShape) -> Bool {
        switch shape {
        case .fixed(let startMinute, let durationMinutes):
            startMinute + durationMinutes >= 1_440
        case .flexibleProtected(let windowStartMinute, let windowLengthMinutes, _):
            windowStartMinute + windowLengthMinutes >= 1_440
        }
    }

    /// Moves every day of a week mask `days` days on (back when negative), wrapping around the week.
    private static func moved(_ mask: Int, by days: Int) -> Int {
        let shift = (days % 7 + 7) % 7
        return ((mask << shift) | (mask >> (7 - shift))) & 0x7f
    }
}

private extension RecurringWeekdaySet {
    /// A valid set moved by whole days, which stays non-empty and inside the week.
    init(movedBitmask: Int) {
        bitmask = movedBitmask
    }
}

struct RecurringTimePatternProvenance: Equatable, Hashable, Codable, Sendable {
    let providerRaw: String?
    let calendarIdentifier: String?
    let eventIdentifier: String?

    /// These values are diagnostic source provenance only. They are never a
    /// durable cross-device EventKit identity or a write-back authority.
    init(
        providerRaw: String? = nil,
        calendarIdentifier: String? = nil,
        eventIdentifier: String? = nil
    ) {
        self.providerRaw = providerRaw
        self.calendarIdentifier = calendarIdentifier
        self.eventIdentifier = eventIdentifier
    }
}

struct RecurringTimePatternValue: Equatable, Hashable, Sendable {
    /// Weekly V1 patterns may span at most one recurrence cycle. This keeps
    /// projection finite and prevents one occurrence from extending beyond
    /// the next equivalent weekly start.
    static let maximumFixedDurationMinutes = 7 * 1_440
    static let maximumFlexibleWindowMinutes = 1_440
    let id: UUID
    let label: String
    let kind: RecurringTimePatternKind
    let weekdays: RecurringWeekdaySet
    let timeShape: RecurringLocalTimeShape
    let treatment: RecurringTimePatternTreatment
    let activeStartDateKey: String?
    let activeEndDateKey: String?
    let travelBeforeMinutes: Int
    let travelAfterMinutes: Int
    let origin: RecurringTimePatternOrigin
    let provenance: RecurringTimePatternProvenance?
    /// The item's 카테고리, or nil for none (schema V8, 2026-11-20). It only colors the item on the
    /// timeline: planning, its fingerprints, and placement never read it. An ID that names no
    /// 카테고리 reads as none.
    let lifeAreaID: UUID?
    /// The project the item belongs to, or nil for none (schema V10, 2026-11-21). Like the 카테고리, it
    /// only labels the item: its protection and placement never read it, and finishing the project
    /// changes nothing. An ID that names no project reads as none. A project slot of the usual week
    /// points to its project here.
    let projectID: UUID?
    /// The routine or task a usual-week slot points to (U1, 2026-12-05); nil for every other row.
    let routineID: UUID?
    let workItemID: UUID?
    let createdAt: Date
    let updatedAt: Date

    init(
        id: UUID = UUID(),
        label: String,
        kind: RecurringTimePatternKind,
        weekdays: RecurringWeekdaySet,
        timeShape: RecurringLocalTimeShape,
        treatment: RecurringTimePatternTreatment,
        activeStartDateKey: String? = nil,
        activeEndDateKey: String? = nil,
        travelBeforeMinutes: Int = 0,
        travelAfterMinutes: Int = 0,
        origin: RecurringTimePatternOrigin,
        provenance: RecurringTimePatternProvenance? = nil,
        lifeAreaID: UUID? = nil,
        projectID: UUID? = nil,
        routineID: UUID? = nil,
        workItemID: UUID? = nil,
        createdAt: Date = Date(),
        updatedAt: Date? = nil
    ) throws {
        let canonicalLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !canonicalLabel.isEmpty else {
            throw RecurringTimePatternValidationError.emptyLabel
        }
        switch timeShape {
        case .fixed(let start, let duration):
            guard (0 ..< 1_440).contains(start) else {
                throw RecurringTimePatternValidationError.invalidStartMinute
            }
            guard duration > 0,
                  duration <= Self.maximumFixedDurationMinutes else {
                throw RecurringTimePatternValidationError.invalidDuration
            }
        case .flexibleProtected(let start, let length, let required):
            guard (0 ..< 1_440).contains(start) else {
                throw RecurringTimePatternValidationError.invalidStartMinute
            }
            // A 자유 slot may hold no 꼭 쉬는 시간; protected time always holds some.
            guard length > 0,
                  length <= Self.maximumFlexibleWindowMinutes,
                  required >= (treatment == .usualFree ? 0 : 1),
                  required <= length else {
                throw RecurringTimePatternValidationError.invalidFlexibleWindow
            }
            guard treatment == .protected || treatment == .usualFree else {
                throw treatment.isUsualWeekSlot
                    ? RecurringTimePatternValidationError.invalidUsualSlotShape
                    : RecurringTimePatternValidationError.flexibleMustBeProtected
            }
        }
        guard travelBeforeMinutes >= 0, travelAfterMinutes >= 0 else {
            throw RecurringTimePatternValidationError.invalidTravelDuration
        }
        let hasTravel = travelBeforeMinutes > 0 || travelAfterMinutes > 0
        let targetCount = [routineID, projectID, workItemID].count { $0 != nil }
        switch treatment {
        case .unavailable, .protected:
            if hasTravel {
                guard kind == .fixedCommitment,
                      case .fixed = timeShape else {
                    throw RecurringTimePatternValidationError.travelRequiresFixedCommitment
                }
            }
            // The project only labels protected time; it points to nothing.
            guard routineID == nil, workItemID == nil else {
                throw RecurringTimePatternValidationError.invalidUsualSlotTarget
            }
        case .usualFixed, .usualShortenable:
            guard kind == .custom, case .fixed = timeShape else {
                throw RecurringTimePatternValidationError.invalidUsualSlotShape
            }
            guard targetCount == 1 else {
                throw RecurringTimePatternValidationError.invalidUsualSlotTarget
            }
        case .usualFree:
            guard kind == .custom, !hasTravel, case .flexibleProtected = timeShape else {
                throw RecurringTimePatternValidationError.invalidUsualSlotShape
            }
            guard targetCount == 0 else {
                throw RecurringTimePatternValidationError.invalidUsualSlotTarget
            }
        case .usualBuffer:
            guard kind == .custom, !hasTravel, case .fixed = timeShape else {
                throw RecurringTimePatternValidationError.invalidUsualSlotShape
            }
            guard targetCount == 0 else {
                throw RecurringTimePatternValidationError.invalidUsualSlotTarget
            }
        }
        if let start = activeStartDateKey, !Self.isDateKey(start) {
            throw RecurringTimePatternValidationError.invalidActiveRange
        }
        if let end = activeEndDateKey, !Self.isDateKey(end) {
            throw RecurringTimePatternValidationError.invalidActiveRange
        }
        if let start = activeStartDateKey, let end = activeEndDateKey, start > end {
            throw RecurringTimePatternValidationError.invalidActiveRange
        }
        self.id = id
        self.label = canonicalLabel
        self.kind = kind
        self.weekdays = weekdays
        self.timeShape = timeShape
        self.treatment = treatment
        self.activeStartDateKey = activeStartDateKey
        self.activeEndDateKey = activeEndDateKey
        self.travelBeforeMinutes = travelBeforeMinutes
        self.travelAfterMinutes = travelAfterMinutes
        self.origin = origin
        self.provenance = provenance
        self.lifeAreaID = lifeAreaID
        self.projectID = projectID
        self.routineID = routineID
        self.workItemID = workItemID
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    private static func isDateKey(_ value: String) -> Bool {
        guard value.count == 10 else { return false }
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day
        )).map {
            let components = calendar.dateComponents([.year, .month, .day], from: $0)
            return components.year == year && components.month == month && components.day == day
        } ?? false
    }
}

enum RecurringPatternConstraintKind: String, Equatable, Hashable, Sendable {
    case fixed
    case flexibleProtected
    case travelBefore
    case travelAfter
}

struct RecurringPatternConstraint: Equatable, Hashable, Sendable {
    let patternID: UUID
    let occurrenceDateKey: String
    let patternKind: RecurringTimePatternKind
    let constraintKind: RecurringPatternConstraintKind
    let treatment: RecurringTimePatternTreatment
    let interval: PlanningTimeInterval
    let requiredProtectedMinutes: Int?
}
