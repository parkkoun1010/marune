import Foundation

extension ScheduleBlockSnapshot {
    /// A 메모 that is Marune's own (2026-12-01): an all-day `.maruneFixed` block that no import made.
    /// Its detail renames it, moves it to other dates, and deletes it. A 메모 imported earlier (an Apple
    /// event, one from a calendar import, or one with a link, a detached one included) keeps only its
    /// 카테고리 to change until it is moved.
    var isMaruneMemo: Bool {
        ScheduleDateSemanticClassifier.isDateSemantic(self)
            && kind == .maruneFixed
            && approvalSource != .calendarImport
            && !hasExternalEventLink
    }
}

/// The stored dates of a 메모 from `firstDay` through `lastDay`, both inclusive (2026-12-01): the
/// midnight that starts the first day with its key, and the midnight after the last day with its key,
/// since the end is exclusive, as `EventKitAllDayRangeNormalizer` stores an all-day event and
/// `ScheduleValueValidator` reads it. The keys are Gregorian dates in `timeZone`.
struct MemoDateRange: Equatable, Sendable {
    let start: Date
    let endExclusive: Date
    let startDateKey: String
    let endDateKeyExclusive: String
    let timeZoneIdentifier: String

    init(firstDay: Date, lastDay: Date, timeZone: TimeZone) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        let start = calendar.startOfDay(for: firstDay)
        guard let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: lastDay)),
              start < end else {
            throw ScheduleServiceError.invalidAllDayConfiguration
        }
        self.start = start
        endExclusive = end
        startDateKey = Self.key(start, calendar)
        endDateKeyExclusive = Self.key(end, calendar)
        timeZoneIdentifier = timeZone.identifier
    }

    private static func key(_ date: Date, _ calendar: Calendar) -> String {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }
}

extension ScheduleBlockDraft {
    /// A new 메모, one copied from an all-day event or made with + (박건, 2026-12-03): all day, free,
    /// unlocked, not blocking planning, in the 카테고리 or in none. As a `.maruneFixed` block it is one
    /// Marune owns (`isMaruneMemo`).
    init(memoTitled title: String, location: String? = nil, dates: MemoDateRange, lifeAreaID: UUID?) {
        self.init(
            title: title,
            location: location,
            plannedStart: dates.start,
            plannedEnd: dates.endExclusive,
            timeSemantics: .allDay,
            availability: .free,
            constraint: .hard,
            timeZoneIdentifier: dates.timeZoneIdentifier,
            allDayStartDateKey: dates.startDateKey,
            allDayEndDateKey: dates.endDateKeyExclusive,
            isUserLocked: false,
            blocksPlanningOverride: false,
            lifeAreaID: lifeAreaID
        )
    }

    /// What `ScheduleStoreActor.updateInternalBlock` writes for a 메모 Marune owns: the 메모 as stored,
    /// with `title` or `dates` in place of its own. The update writes every value of the draft, so one
    /// left out would be cleared, the 카테고리 too.
    init(memo: ScheduleBlockSnapshot, title: String? = nil, dates: MemoDateRange? = nil) throws {
        guard memo.isMaruneMemo else {
            throw ScheduleServiceError.externalBlockCannotBeEditedByScheduleService
        }
        self.init(
            title: title ?? memo.title,
            notes: memo.notes,
            location: memo.location,
            plannedStart: dates?.start ?? memo.plannedStart,
            plannedEnd: dates?.endExclusive ?? memo.plannedEnd,
            estimatedMinutes: memo.estimatedMinutes,
            timeSemantics: memo.timeSemantics,
            availability: memo.availability,
            constraint: memo.constraint,
            timeZoneIdentifier: dates?.timeZoneIdentifier ?? memo.timeZoneIdentifier,
            allDayStartDateKey: dates?.startDateKey ?? memo.allDayStartDateKey,
            allDayEndDateKey: dates?.endDateKeyExclusive ?? memo.allDayEndDateKey,
            deadline: memo.deadline,
            earliestStart: memo.earliestStart,
            latestEnd: memo.latestEnd,
            isUserLocked: memo.isUserLocked,
            blocksPlanningOverride: memo.blocksPlanning,
            lifeAreaID: memo.lifeAreaID,
            activityCategoryID: memo.activityCategoryID
        )
    }
}
