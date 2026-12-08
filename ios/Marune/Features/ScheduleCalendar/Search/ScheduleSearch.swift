import Foundation

/// What a search found: what is still to come, nearest first, and what is past, newest first.
struct ScheduleSearchResults: Equatable, Sendable {
    let upcoming: [ScheduleCalendarBlockPresentation]
    let past: [ScheduleCalendarBlockPresentation]

    var isEmpty: Bool { upcoming.isEmpty && past.isEmpty }
}

/// The blocks Today's search looks through, once each, with the names that find them (박건, 2026-12-03).
struct ScheduleSearchIndex: Sendable {
    private struct Entry: Sendable {
        let item: ScheduleCalendarBlockPresentation
        let start: Date
        let end: Date
        /// One name to a line, so no word is found half in one name and half in the next.
        let names: String
    }

    /// In start order.
    private let entries: [Entry]

    /// `categoryNames` are by 카테고리, and `projectTitles` by the 할 일 or the 루틴 a block is for: a
    /// block keeps the name its project had when it was planned, and a 루틴's block keeps none.
    init(
        items: [ScheduleCalendarBlockPresentation],
        categoryNames: [UUID: String] = [:],
        projectTitles: [UUID: String] = [:],
        calendar: Calendar
    ) {
        entries = items.map { item in
            let block = item.block
            let owner: UUID? = switch ScheduleBlockOwner(block) {
            case .workItem(let id), .routine(let id): id
            case nil: nil
            }
            let names = [
                block.title,
                block.location,
                block.projectWorkBlock?.stepTitleSnapshot,
                block.routineOccurrence?.titleSnapshot,
                owner.flatMap { projectTitles[$0] } ?? block.projectWorkBlock?.projectTitleSnapshot,
                block.lifeAreaID.flatMap { categoryNames[$0] } ?? block.lifeAreaName,
            ]
            let time = Self.time(of: item, calendar: calendar)
            return Entry(
                item: item,
                start: time.start,
                end: time.end,
                names: Self.sameWidth(names.compactMap(\.self).joined(separator: "\n"))
            )
        }
        .sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.end != $1.end { return $0.end < $1.end }
            return $0.item.id.uuidString < $1.item.id.uuidString
        }
    }

    /// What has every word of `query` in its names, or nil when nothing is typed.
    func results(for query: String, now: Date) -> ScheduleSearchResults? {
        let words = Self.sameWidth(query).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        let found = entries.filter { entry in
            words.allSatisfy { entry.names.localizedStandardContains($0) }
        }
        return ScheduleSearchResults(
            upcoming: found.filter { $0.end > now }.map(\.item),
            past: found.filter { $0.end <= now }.reversed().map(\.item)
        )
    }

    /// `localizedStandardContains` lets case go but not width: to it "ＡＰＩ" is not "API".
    private static func sameWidth(_ text: String) -> String {
        text.folding(options: .widthInsensitive, locale: nil)
    }

    /// A 메모 lasts through its last date here, whatever zone its midnights are of.
    private static func time(
        of item: ScheduleCalendarBlockPresentation,
        calendar: Calendar
    ) -> (start: Date, end: Date) {
        guard item.isMemo else { return (item.block.plannedStart, item.block.plannedEnd) }
        let dates = item.memoDates(calendar: calendar)
        func midnight(_ key: ScheduleCalendarDateKey) -> Date? {
            key.date(in: calendar).map(calendar.startOfDay(for:))
        }
        return (midnight(dates.first) ?? item.block.plannedStart, midnight(dates.end) ?? item.block.plannedEnd)
    }
}

/// The words of a result's row.
enum ScheduleSearchText {
    /// The date with its weekday, "12월 3일 (목)", and for a 메모 its dates. A year only when it is not
    /// this year's.
    static func date(_ item: ScheduleCalendarBlockPresentation, now: Date, calendar: Calendar) -> String {
        days(of: item, calendar: calendar)
            .map { day($0, weekday: "(E)", now: now, calendar: calendar) }
            .joined(separator: " – ")
    }

    /// Nil for a 메모, which has no time.
    static func time(_ item: ScheduleCalendarBlockPresentation, calendar: Calendar) -> String? {
        item.isMemo ? nil : ScheduleCalendarPresentationText.timeRange(item.block, calendar: calendar)
    }

    static func accessibilityLabel(
        _ item: ScheduleCalendarBlockPresentation,
        now: Date,
        calendar: Calendar
    ) -> String {
        let days = days(of: item, calendar: calendar)
            .map { day($0, weekday: "EEEE", now: now, calendar: calendar) }
        let when = days.count > 1 ? "\(days[0])부터 \(days[1])까지" : days[0]
        let parts = if let time = time(item, calendar: calendar) {
            [item.block.title, when, time, item.category.label]
        } else {
            [item.block.title, item.category.label, when]
        }
        return (parts + (item.executionStatus == .none ? [] : [item.executionStatus.label]))
            .joined(separator: ", ")
    }

    /// The day a block starts, and the first and the last day of a 메모 of several.
    private static func days(of item: ScheduleCalendarBlockPresentation, calendar: Calendar) -> [Date] {
        guard item.isMemo else { return [item.block.plannedStart] }
        let dates = item.memoDates(calendar: calendar)
        let first = dates.first.date(in: calendar) ?? item.block.plannedStart
        return dates.dayCount > 1 ? [first, dates.last.date(in: calendar) ?? first] : [first]
    }

    private static func day(_ date: Date, weekday: String, now: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = calendar.timeZone
        let year = calendar.isDate(date, equalTo: now, toGranularity: .year) ? "" : "yyyy년 "
        formatter.dateFormat = "\(year)M월 d일 \(weekday)"
        return formatter.string(from: date)
    }
}
