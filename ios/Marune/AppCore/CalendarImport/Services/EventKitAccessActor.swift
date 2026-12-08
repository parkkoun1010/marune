import EventKit
import Foundation

actor EventKitAccessActor: CalendarEventAccessing {
    private lazy var eventStore = EKEventStore()

    func authorizationStatus() async -> CalendarEventAuthorizationStatus {
        let status = Self.authorizationStatus(
            from: EKEventStore.authorizationStatus(for: .event)
        )
#if DEBUG
        await Phase8CEventKitRuntimeAudit.shared.recordAuthorizationStatusRead()
#endif
        return status
    }

    func requestFullAccess() async throws -> CalendarEventAuthorizationStatus {
#if DEBUG
        await Phase8CEventKitRuntimeAudit.shared.recordFullAccessAuthorizationRequest()
#endif
        let granted: Bool
        do {
            granted = try await eventStore.requestFullAccessToEvents()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CalendarImportServiceError.calendarAuthorizationRequestFailed
        }

        let status = Self.authorizationStatus(
            from: EKEventStore.authorizationStatus(for: .event)
        )
        if granted {
            guard status == .fullAccess else {
                throw CalendarImportServiceError.calendarAuthorizationResultWasUnexpected(status)
            }
        } else if status == .fullAccess || status == .notDetermined || status == .unknown {
            throw CalendarImportServiceError.calendarAuthorizationResultWasUnexpected(status)
        }
        return status
    }

    func fetchCalendars() async throws -> [CalendarDescriptor] {
        try await requireFullAccess()
        let descriptors = try eventStore.calendars(for: .event).map(Self.descriptor)
        let validated = try CalendarDescriptor.validatedUnique(descriptors)
#if DEBUG
        await Phase8CEventKitRuntimeAudit.shared.recordCalendarFetch(count: validated.count)
#endif
        return validated
    }

    func fetchEvents(
        in request: CalendarEventFetchRequest
    ) async throws -> CalendarEventFetchResult {
        try await requireFullAccess()
        let currentCalendars = eventStore.calendars(for: .event)
        var resolvedByIdentifier: [String: EKCalendar] = [:]

        for calendar in currentCalendars {
            let identifier = try CalendarImportValueValidator.calendarIdentifier(
                calendar.calendarIdentifier
            )
            guard request.calendarIdentifiers.contains(identifier) else { continue }
            guard resolvedByIdentifier[identifier] == nil else {
                throw CalendarImportServiceError.duplicateResolvedCalendarIdentifier(identifier)
            }
            resolvedByIdentifier[identifier] = calendar
        }

        let missing = request.calendarIdentifiers.filter {
            resolvedByIdentifier[$0] == nil
        }
        guard missing.isEmpty else {
            throw CalendarImportServiceError.selectedCalendarNoLongerExists(missing.sorted())
        }
        let calendars = request.calendarIdentifiers.compactMap {
            resolvedByIdentifier[$0]
        }
        let predicate = eventStore.predicateForEvents(
            withStart: request.rangeStart,
            end: request.rangeEnd,
            calendars: calendars
        )
        let fetched = Self.readableEvents(eventStore.events(matching: predicate))
#if DEBUG
        await Phase8CEventKitRuntimeAudit.shared.recordEventFetch(
            count: fetched.events.count,
            allDayCount: fetched.events.filter(\.isAllDay).count,
            recurringCount: fetched.events.filter { !$0.recurrenceRules.isEmpty }.count
        )
#endif
        return fetched
    }

    /// The events `rawEvent` can read, in stable order, and how many it could not: one without a
    /// calendar or dates is left out and counted, so the rest still come through.
    static func readableEvents(_ events: [EKEvent]) -> CalendarEventFetchResult {
        var readable: [EventKitRawEvent] = []
        var unreadable = 0
        for event in events {
            if let value = try? rawEvent(event) {
                readable.append(value)
            } else {
                unreadable += 1
            }
        }
        return CalendarEventFetchResult(
            events: EventKitRawEvent.stableSorted(readable),
            unreadable: unreadable
        )
    }

    private func requireFullAccess() async throws {
        try CalendarAuthorizationValidator.requireFullAccess(
            await authorizationStatus()
        )
    }

    private static func authorizationStatus(
        from status: EKAuthorizationStatus
    ) -> CalendarEventAuthorizationStatus {
        CalendarEventAuthorizationStatus.from(eventKitRawValue: status.rawValue)
    }

    private static func descriptor(_ calendar: EKCalendar) throws -> CalendarDescriptor {
        let source = calendar.source
        return try CalendarDescriptor(
            calendarIdentifier: calendar.calendarIdentifier,
            title: calendar.title,
            sourceIdentifier: source?.sourceIdentifier ?? "",
            sourceTitle: source?.title ?? "",
            sourceTypeRaw: source.map { sourceType($0.sourceType) } ?? "unknown",
            calendarTypeRaw: calendarType(calendar.type),
            allowsContentModifications: calendar.allowsContentModifications,
            isImmutable: calendar.isImmutable,
            isSubscribed: calendar.isSubscribed,
            isBirthdayCalendar: calendar.type == .birthday
        )
    }

    private static func rawEvent(_ event: EKEvent) throws -> EventKitRawEvent {
        guard let calendar = event.calendar,
              let start = event.startDate,
              let end = event.endDate else {
            throw CalendarImportServiceError.eventFetchFailed
        }
        let source = calendar.source
        return EventKitRawEvent(
            calendarIdentifier: try CalendarImportValueValidator.calendarIdentifier(
                calendar.calendarIdentifier
            ),
            calendarTitle: CalendarImportValueValidator.calendarTitle(calendar.title),
            sourceIdentifier: CalendarImportValueValidator.trimmed(
                source?.sourceIdentifier ?? ""
            ),
            sourceTitle: CalendarImportValueValidator.trimmed(source?.title ?? ""),
            sourceTypeRaw: source.map { sourceType($0.sourceType) } ?? "unknown",
            calendarTypeRaw: calendarType(calendar.type),
            calendarItemIdentifier: CalendarImportValueValidator.optionalText(
                event.calendarItemIdentifier
            ),
            externalIdentifier: CalendarImportValueValidator.optionalText(
                event.calendarItemExternalIdentifier
            ),
            occurrenceDate: event.occurrenceDate,
            title: event.title ?? "",
            notes: event.notes,
            location: event.location,
            urlString: event.url?.absoluteString,
            start: start,
            end: end,
            timeZoneIdentifier: event.timeZone?.identifier,
            isAllDay: event.isAllDay,
            availabilityRaw: availability(event.availability),
            statusRaw: status(event.status),
            isDetached: event.isDetached,
            lastModifiedDate: event.lastModifiedDate,
            recurrenceRules: (event.recurrenceRules ?? []).map(recurrenceRule)
        )
    }

    private static func recurrenceRule(
        _ rule: EKRecurrenceRule
    ) -> EventKitRecurrenceRuleValue {
        let recurrenceEnd: EventKitRecurrenceEndValue?
        if let end = rule.recurrenceEnd {
            recurrenceEnd = EventKitRecurrenceEndValue(
                endDate: end.endDate,
                occurrenceCount: end.endDate == nil && end.occurrenceCount > 0
                    ? Int(end.occurrenceCount)
                    : nil
            )
        } else {
            recurrenceEnd = nil
        }
        return EventKitRecurrenceRuleValue(
            frequency: recurrenceFrequency(rule.frequency),
            interval: rule.interval,
            firstDayOfTheWeek: rule.firstDayOfTheWeek,
            recurrenceEnd: recurrenceEnd,
            daysOfTheWeek: (rule.daysOfTheWeek ?? []).map {
                EventKitRecurrenceDayValue(
                    dayOfTheWeek: $0.dayOfTheWeek.rawValue,
                    weekNumber: $0.weekNumber
                )
            },
            daysOfTheMonth: (rule.daysOfTheMonth ?? []).map(\.intValue),
            monthsOfTheYear: (rule.monthsOfTheYear ?? []).map(\.intValue),
            weeksOfTheYear: (rule.weeksOfTheYear ?? []).map(\.intValue),
            daysOfTheYear: (rule.daysOfTheYear ?? []).map(\.intValue),
            setPositions: (rule.setPositions ?? []).map(\.intValue)
        )
    }

    private static func sourceType(_ type: EKSourceType) -> String {
        switch type {
        case .local: "local"
        case .exchange: "exchange"
        case .calDAV: "calDAV"
        case .mobileMe: "mobileMe"
        case .subscribed: "subscribed"
        case .birthdays: "birthdays"
        @unknown default: "unknown"
        }
    }

    private static func calendarType(_ type: EKCalendarType) -> String {
        switch type {
        case .local: "local"
        case .calDAV: "calDAV"
        case .exchange: "exchange"
        case .subscription: "subscription"
        case .birthday: "birthday"
        @unknown default: "unknown"
        }
    }

    private static func availability(_ value: EKEventAvailability) -> String {
        switch value {
        case .busy: "busy"
        case .free: "free"
        case .tentative: "tentative"
        case .unavailable: "unavailable"
        case .notSupported: "unknown"
        @unknown default: "unknown"
        }
    }

    private static func status(_ value: EKEventStatus) -> String {
        switch value {
        case .none: "none"
        case .confirmed: "confirmed"
        case .tentative: "tentative"
        case .canceled: "canceled"
        @unknown default: "unknown"
        }
    }

    private static func recurrenceFrequency(
        _ value: EKRecurrenceFrequency
    ) -> EventKitRecurrenceFrequencyValue {
        switch value {
        case .daily: .daily
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        @unknown default: .unknown
        }
    }
}
