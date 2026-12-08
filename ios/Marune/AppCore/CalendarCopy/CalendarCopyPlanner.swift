import Foundation

/// What the copy writes for one outside event (DECISIONS 2026-12-01, rules 1 and 2): an 일정 for a
/// timed event, a 메모 for an all-day one, in the 카테고리 chosen for its calendar.
struct CalendarCopyEntry: Equatable, Sendable {
    enum Shape: Equatable, Sendable {
        /// An 일정 at the event's time, in its time zone.
        case scheduleEntry(DirectScheduleWriteValues)
        /// A 메모 on the event's days.
        case memo(MemoDateRange)
    }

    let originKey: String
    let title: String
    let location: String?
    let lifeAreaID: UUID
    let shape: Shape
}

/// The events a copy leaves out, by reason. Each counts once, under the first reason in this order.
struct CalendarCopySkips: Equatable, Sendable {
    var cancelled = 0
    /// Shorter than a minute, the least an 일정 holds, or all day with no day.
    var zeroLength = 0
    /// An event a 보호 일정 was made from, in whichever calendar shows it (rule 3).
    var madeIntoProtectedTime = 0
    var alreadyCopied = 0
    /// An event this copy writes from another calendar.
    var inAnotherCalendar = 0
    /// An event of a calendar with no 카테고리 chosen: an 일정 needs one, and a 메모 takes it (rule 2).
    var calendarWithoutCategory = 0
}

struct CalendarCopyPlan: Equatable, Sendable {
    let entries: [CalendarCopyEntry]
    let skipped: CalendarCopySkips
}

/// Decides, before anything is written, what a copy writes and what it leaves out. Its counts are the
/// summary the user approves, and `ScheduleStoreActor.copyScheduleEntries` writes its entries.
enum CalendarCopyPlanner {
    static let untitledTitle = "제목 없는 일정"
    /// An untitled all-day event becomes a 메모, so it is named as one.
    static let untitledMemoTitle = "제목 없는 메모"

    /// `categories` maps a calendar key to the 카테고리 chosen for it. `copiedOriginKeys` are the
    /// store's (`importOriginKeys`), and `protectedTimeProvenances` those of the stored 보호 일정. Of one
    /// event that two calendars show, the first in `events` that can be copied is.
    static func plan(
        events: [OutsideCalendarEvent],
        categories: [String: UUID],
        copiedOriginKeys: Set<String>,
        protectedTimeProvenances: [RecurringTimePatternProvenance]
    ) throws -> CalendarCopyPlan {
        let keys = events.map(\.originKey)
        let provenances = Set(protectedTimeProvenances)
        // By origin key, so the event is left out in a second calendar too.
        let protectedKeys = Set(zip(events, keys).compactMap { event, key in
            provenances.contains(RecurringTimePatternProvenance(
                providerRaw: event.source,
                calendarIdentifier: event.calendarKey,
                eventIdentifier: event.provenanceIdentifier
            )) ? key : nil
        })
        var entries: [CalendarCopyEntry] = []
        var written: Set<String> = []
        var withoutCategory: [String] = []
        var skipped = CalendarCopySkips()
        for (event, key) in zip(events, keys) {
            if event.isCancelled {
                skipped.cancelled += 1
            } else if !hasLength(event.time) {
                skipped.zeroLength += 1
            } else if protectedKeys.contains(key) {
                skipped.madeIntoProtectedTime += 1
            } else if copiedOriginKeys.contains(key) {
                skipped.alreadyCopied += 1
            } else if let lifeAreaID = categories[event.calendarKey] {
                if written.insert(key).inserted {
                    entries.append(try entry(event, originKey: key, lifeAreaID: lifeAreaID))
                } else {
                    skipped.inAnotherCalendar += 1
                }
            } else {
                withoutCategory.append(key)
            }
        }
        // Counted last, so an event another calendar copies counts as that, in any order.
        for key in withoutCategory {
            if written.contains(key) {
                skipped.inAnotherCalendar += 1
            } else {
                skipped.calendarWithoutCategory += 1
            }
        }
        return CalendarCopyPlan(entries: entries, skipped: skipped)
    }

    private static func hasLength(_ time: OutsideCalendarEvent.Time) -> Bool {
        switch time {
        case .timed(let start, let end):
            end.timeIntervalSince(start) >= 60
        case .allDay(let firstDateKey, let lastDateKey):
            firstDateKey <= lastDateKey
        }
    }

    private static func entry(
        _ event: OutsideCalendarEvent,
        originKey: String,
        lifeAreaID: UUID
    ) throws -> CalendarCopyEntry {
        let shape: CalendarCopyEntry.Shape
        let untitled: String
        switch event.time {
        case .timed(let start, let end):
            shape = .scheduleEntry(DirectScheduleWriteValues(
                plannedStart: start,
                plannedEnd: end,
                timeZoneIdentifier: event.timeZone.identifier
            ))
            untitled = untitledTitle
        case .allDay(let firstDateKey, let lastDateKey):
            shape = .memo(try MemoDateRange(
                firstDay: noon(of: firstDateKey, in: event.timeZone),
                lastDay: noon(of: lastDateKey, in: event.timeZone),
                timeZone: event.timeZone
            ))
            untitled = untitledMemoTitle
        }
        let title = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return CalendarCopyEntry(
            originKey: originKey,
            title: title.isEmpty ? untitled : title,
            location: ScheduleValueValidator.normalizeOptionalText(event.location),
            lifeAreaID: lifeAreaID,
            shape: shape
        )
    }

    /// Noon of the day `key` names, a time that every day has in every zone.
    private static func noon(of key: String, in timeZone: TimeZone) throws -> Date {
        let parts = try GregorianLocalDateKey.normalizedAndValidated(key)
            .split(separator: "-")
            .compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(
                  year: parts[0], month: parts[1], day: parts[2], hour: 12
              )) else {
            throw ScheduleServiceError.invalidAllDayDateKey(key)
        }
        return date
    }
}
