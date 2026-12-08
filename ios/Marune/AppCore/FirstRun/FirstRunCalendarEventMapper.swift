import Foundation

enum FirstRunCalendarEventMapper {
    static func map(
        _ events: [EventKitRawEvent],
        calendar inputCalendar: Calendar
    ) -> [FirstRunCalendarEvent] {
        var calendar = inputCalendar
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return EventKitRawEvent.stableSorted(events).map { event in
            FirstRunCalendarEvent(
                id: stableID(event),
                title: event.title,
                start: event.start,
                end: event.end,
                isAllDay: event.isAllDay,
                recurrence: recurrence(event, calendar: calendar),
                provenance: RecurringTimePatternProvenance(
                    providerRaw: "eventKit",
                    calendarIdentifier: event.calendarIdentifier,
                    eventIdentifier: event.identifierHint
                )
            )
        }
    }

    private static func recurrence(
        _ event: EventKitRawEvent,
        calendar: Calendar
    ) -> FirstRunCalendarRecurrence {
        guard event.recurrenceRules.count == 1, let rule = event.recurrenceRules.first else {
            return event.recurrenceRules.isEmpty ? .none : .unsupportedExplicit
        }
        guard rule.interval == 1 else { return .unsupportedExplicit }
        switch rule.frequency {
        case .daily:
            return (try? .weekly(RecurringWeekdaySet(bitmask: 0x7f))) ?? .unsupportedExplicit
        case .weekly:
            let days = rule.daysOfTheWeek.isEmpty
                ? [calendar.component(.weekday, from: event.start)]
                : rule.daysOfTheWeek.compactMap { day in
                    day.weekNumber == 0 && (1 ... 7).contains(day.dayOfTheWeek)
                        ? day.dayOfTheWeek : nil
                }
            guard !days.isEmpty, days.count == (rule.daysOfTheWeek.isEmpty ? 1 : rule.daysOfTheWeek.count) else {
                return .unsupportedExplicit
            }
            let mask = Set(days).reduce(0) { $0 | (1 << ($1 - 1)) }
            guard let weekdays = try? RecurringWeekdaySet(bitmask: mask) else {
                return .unsupportedExplicit
            }
            return .weekly(weekdays)
        case .monthly, .yearly, .unknown:
            return .unsupportedExplicit
        }
    }

    private static func stableID(_ event: EventKitRawEvent) -> String {
        [
            event.calendarIdentifier,
            event.identifierHint ?? "unidentified",
            String(event.start.timeIntervalSinceReferenceDate.bitPattern),
            String(event.end.timeIntervalSinceReferenceDate.bitPattern)
        ].joined(separator: "|")
    }
}

enum FirstRunCalendarPatternDraftBuilder {
    static func make(
        event: FirstRunCalendarEvent,
        calendar: Calendar
    ) -> RecurringTimePatternWriteValues? {
        guard case .weekly(let weekdays) = event.recurrence,
              !event.isAllDay,
              event.start < event.end else {
            return nil
        }
        return build(event: event, calendar: calendar, weekdays: weekdays)
    }

    static func make(
        event: FirstRunCalendarEvent,
        calendar: Calendar,
        confirmedWeekdays: RecurringWeekdaySet
    ) -> RecurringTimePatternWriteValues? {
        guard event.recurrence == .none,
              !event.isAllDay,
              event.start < event.end else {
            return nil
        }
        return build(event: event, calendar: calendar, weekdays: confirmedWeekdays)
    }

    private static func build(
        event: FirstRunCalendarEvent,
        calendar: Calendar,
        weekdays: RecurringWeekdaySet
    ) -> RecurringTimePatternWriteValues? {
        let start = calendar.component(.hour, from: event.start) * 60
            + calendar.component(.minute, from: event.start)
        let duration = Int(event.end.timeIntervalSince(event.start) / 60)
        guard duration > 0 else { return nil }
        return RecurringTimePatternWriteValues(
            label: event.title,
            kind: .fixedCommitment,
            weekdays: weekdays,
            timeShape: .fixed(startMinute: start, durationMinutes: duration),
            treatment: .unavailable,
            activeStartDateKey: nil,
            activeEndDateKey: nil,
            travelBeforeMinutes: 0,
            travelAfterMinutes: 0,
            origin: .calendarConfirmed,
            provenance: event.provenance
        )
    }
}
