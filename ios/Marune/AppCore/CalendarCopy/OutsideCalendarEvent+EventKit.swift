import Foundation

extension OutsideCalendarEvent {
    /// The source of an event read through EventKit, the value First Run gives a 보호 일정's provenance.
    static let eventKitSource = "eventKit"

    /// An event as `EventKitAccessActor.fetchEvents` returns it. One without a time zone is read in
    /// `deviceTimeZone`, and an all-day one's dates come from `EventKitAllDayRangeNormalizer`. A
    /// zero-length event stays, for the planner to count. Throws for an event with neither identifier,
    /// an unknown time zone, or all-day dates that are not whole days.
    init(eventKit event: EventKitRawEvent, deviceTimeZone: TimeZone) throws {
        guard let identifier = event.externalIdentifier ?? event.calendarItemIdentifier,
              let provenanceIdentifier = event.identifierHint else {
            throw CalendarImportServiceError.eventFetchFailed
        }
        let timeZone: TimeZone
        if let name = CalendarImportValueValidator.optionalText(event.timeZoneIdentifier) {
            guard let zone = TimeZone(identifier: name) else {
                throw CalendarImportServiceError.invalidEventTimeZone
            }
            timeZone = zone
        } else {
            timeZone = deviceTimeZone
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone

        let time: Time
        if event.isAllDay {
            let range = try EventKitAllDayRangeNormalizer.normalize(
                start: event.start,
                end: event.end,
                timeZone: timeZone
            )
            guard let lastDay = calendar.date(byAdding: .day, value: -1, to: range.canonicalEndExclusive) else {
                throw CalendarImportServiceError.invalidAllDayDateKeys
            }
            time = .allDay(firstDateKey: range.startDateKey, lastDateKey: Self.dateKey(lastDay, calendar))
        } else {
            time = .timed(start: event.start, end: event.end)
        }
        // EventKit gives every occurrence of a repeat its original date; the start is that date for
        // one that was not moved.
        let occurrenceDateKey = !event.recurrenceRules.isEmpty || event.isDetached
            ? Self.dateKey(event.occurrenceDate ?? event.start, calendar)
            : nil

        self.init(
            source: Self.eventKitSource,
            identifier: identifier,
            occurrenceDateKey: occurrenceDateKey,
            provenanceIdentifier: provenanceIdentifier,
            calendarKey: event.calendarIdentifier,
            calendarTitle: event.calendarTitle,
            title: event.title,
            time: time,
            timeZone: timeZone,
            location: event.location,
            availability: EventKitSnapshotNormalizer.availability(from: event.availabilityRaw),
            isCancelled: EventKitSnapshotNormalizer.status(from: event.statusRaw) == "canceled"
        )
    }

    private static func dateKey(_ date: Date, _ calendar: Calendar) -> String {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }
}
