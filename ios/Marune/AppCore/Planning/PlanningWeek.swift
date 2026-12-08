import Foundation

/// A week is Monday 00:00 to the next Monday 00:00 everywhere (DECISIONS 2026-11-24 rule 1): a plan
/// covers what is left of this week, and a value set for the week is stored for the whole of it.
/// The week is passed in as `now` from the start, so 다음 주 can be planned later (step 4).
struct PlanningWeek: Sendable {
    let calendar: Calendar

    /// The Monday week that holds `date`.
    func interval(containing date: Date) -> DateInterval {
        MaruneWeekSemantics.interval(containing: date, calendar: calendar)
    }

    /// What a plan made at `now` covers: today 00:00 to next Monday 00:00. On Sunday that is what
    /// is left of Sunday; next week is planned from Monday 00:00.
    func horizon(now: Date) throws -> DateInterval {
        let start = calendar.startOfDay(for: now)
        let end = interval(containing: now).end
        guard start <= now, now < end else { throw PlanningError.invalidSnapshotHorizon }
        return DateInterval(start: start, end: end)
    }

    /// The period a value set at `now` for this week is stored for, whatever day it is set.
    func overridePeriod(now: Date) -> DateInterval {
        interval(containing: now)
    }

    /// The end of the seventh day after today: a task due before it joins the week by itself (Q1).
    /// Planning and the weekly list read it here, so the two cannot disagree on who is due.
    func dueBefore(now: Date) -> Date {
        calendar.date(byAdding: .day, value: 8, to: calendar.startOfDay(for: now)) ?? now
    }

    /// Whether a stored week value applies at `date`: from its start until its own end or the end
    /// of the Monday week it starts in, whichever comes first. A 목표 수정 an older build stored for
    /// Thursday and seven days stops at Sunday.
    func boundedRowIsCurrent(start: Date, end: Date, at date: Date) -> Bool {
        Self.boundedRowIsCurrent(
            start: start,
            end: end,
            at: date,
            weekStart: interval(containing: date).start
        )
    }

    /// The same rule for a reader that knows the Monday of `date`'s week rather than the calendar:
    /// a value that starts before that Monday belongs to an earlier week.
    static func boundedRowIsCurrent(start: Date, end: Date, at date: Date, weekStart: Date) -> Bool {
        weekStart <= start && start <= date && date < end
    }
}
