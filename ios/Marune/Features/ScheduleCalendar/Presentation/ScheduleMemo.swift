import Foundation

/// A 메모 is what Apple Calendar keeps as an all-day event, under the name 박건 chose on 2026-11-20:
/// a note that a day, or a run of days, is something, such as an appointment. It has no time, so
/// nothing about it says 종일 or shows a time range. Marune only reads one from Apple Calendar; it
/// cannot make one.
extension ScheduleCalendarBlockPresentation {
    var isMemo: Bool { ScheduleDateSemanticClassifier.isDateSemantic(block) }

    /// The dates the 메모 covers. They come from its date keys. A block without keys, which only a
    /// fixture can be, gets them from its planned range, read as the day projection reads it: every
    /// day the range overlaps.
    func memoDates(calendar: Calendar) -> MemoDates {
        if let startValue = block.allDayStartDateKey,
           let endValue = block.allDayEndDateKey,
           let first = ScheduleCalendarDateKey(canonicalValue: startValue),
           let end = ScheduleCalendarDateKey(canonicalValue: endValue) {
            return MemoDates(first: first, end: end)
        }
        let first = ScheduleCalendarDateKey(date: block.plannedStart, calendar: calendar)
        let last = ScheduleCalendarDateKey(
            date: block.plannedEnd.addingTimeInterval(-1),
            calendar: calendar
        )
        return MemoDates(first: first, end: last.adding(days: 1))
    }
}

/// The dates a 메모 covers, with the end exclusive as Apple Calendar keeps it: a 메모 on one day
/// ends on the next.
struct MemoDates: Equatable, Sendable {
    let first: ScheduleCalendarDateKey
    let end: ScheduleCalendarDateKey

    init(first: ScheduleCalendarDateKey, end: ScheduleCalendarDateKey) {
        self.first = first
        // A 메모 covers at least its first date.
        self.end = end > first ? end : first.adding(days: 1)
    }

    var dayCount: Int { end.dayNumber - first.dayNumber }

    /// The last date it covers.
    var last: ScheduleCalendarDateKey { end.adding(days: -1) }
}

extension ScheduleCalendarDateKey {
    /// Days since 1970-01-01 on the proleptic Gregorian calendar, the calendar a date key is
    /// written in. Two keys subtract without a Calendar or a time zone, which keeps the bar layout
    /// pure.
    var dayNumber: Int {
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = (shiftedYear >= 0 ? shiftedYear : shiftedYear - 399) / 400
        let yearOfEra = shiftedYear - era * 400
        let monthFromMarch = (month + 9) % 12
        let dayOfYear = (153 * monthFromMarch + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// The key of the day `dayNumber` counts from 1970-01-01, the inverse of `dayNumber`.
    init(dayNumber: Int) {
        let shifted = dayNumber + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthFromMarch = (5 * dayOfYear + 2) / 153
        let month = monthFromMarch < 10 ? monthFromMarch + 3 : monthFromMarch - 9
        self.year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
        self.month = month
        self.day = dayOfYear - (153 * monthFromMarch + 2) / 5 + 1
    }

    func adding(days: Int) -> ScheduleCalendarDateKey {
        ScheduleCalendarDateKey(dayNumber: dayNumber + days)
    }
}

extension ScheduleCalendarPresentationText {
    /// The detail's 날짜 row for a 메모: its own dates, one date for a one-day 메모 and
    /// "first – last" for more. The block's planned end is the next midnight, so it is not used.
    static func memoDates(_ item: ScheduleCalendarBlockPresentation, calendar: Calendar) -> String {
        let dates = item.memoDates(calendar: calendar)
        let first = memoDateTitle(dates.first, calendar: calendar)
        guard dates.dayCount > 1 else { return first }
        return "\(first) – \(memoDateTitle(dates.last, calendar: calendar))"
    }

    /// What VoiceOver says for the dates of a 메모: "11월 22일", or "11월 22일부터 11월 23일까지".
    static func memoSpokenDates(
        _ item: ScheduleCalendarBlockPresentation,
        calendar: Calendar
    ) -> String {
        let dates = item.memoDates(calendar: calendar)
        let first = shortDate(of: dates.first, calendar: calendar)
        guard dates.dayCount > 1 else { return first }
        return "\(first)부터 \(shortDate(of: dates.last, calendar: calendar))까지"
    }

    /// The one label of a 메모 bar: its title, that it is a 메모, and its own dates, whatever part
    /// of it the bar shows.
    static func memoBarAccessibilityLabel(
        _ item: ScheduleCalendarBlockPresentation,
        calendar: Calendar
    ) -> String {
        [
            item.block.title,
            "메모",
            memoSpokenDates(item, calendar: calendar),
            item.executionStatus == .none ? nil : item.executionStatus.label,
            item.block.location,
        ]
        .compactMap { value in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        .joined(separator: ", ")
    }

    private static func memoDateTitle(_ key: ScheduleCalendarDateKey, calendar: Calendar) -> String {
        key.date(in: calendar).map { dateTitle($0, calendar: calendar) } ?? key.canonicalValue
    }

    private static func shortDate(of key: ScheduleCalendarDateKey, calendar: Calendar) -> String {
        key.date(in: calendar).map { shortDate($0, calendar: calendar) } ?? key.canonicalValue
    }
}
