import Foundation
import Testing
@testable import Marune

actor FakeCalendarEventAccess: CalendarEventAccessing {
    struct Calls: Equatable, Sendable {
        let authorization: Int
        let request: Int
        let calendars: Int
        let events: Int
        let lastFetchRequest: CalendarEventFetchRequest?
    }

    private var status: CalendarEventAuthorizationStatus
    private var requestResult: CalendarEventAuthorizationStatus
    private var shouldFailRequest: Bool
    private var calendars: [CalendarDescriptor]
    private var events: [EventKitRawEvent]
    /// Events EventKit returned that the fetch could not read.
    private let unreadable: Int
    private var authorizationCalls = 0
    private var requestCalls = 0
    private var calendarCalls = 0
    private var eventCalls = 0
    private var lastFetchRequest: CalendarEventFetchRequest?

    init(
        status: CalendarEventAuthorizationStatus = .fullAccess,
        requestResult: CalendarEventAuthorizationStatus = .fullAccess,
        shouldFailRequest: Bool = false,
        calendars: [CalendarDescriptor] = [],
        events: [EventKitRawEvent] = [],
        unreadable: Int = 0
    ) {
        self.status = status
        self.requestResult = requestResult
        self.shouldFailRequest = shouldFailRequest
        self.calendars = calendars
        self.events = events
        self.unreadable = unreadable
    }

    func authorizationStatus() async -> CalendarEventAuthorizationStatus {
        authorizationCalls += 1
        return status
    }

    func requestFullAccess() async throws -> CalendarEventAuthorizationStatus {
        requestCalls += 1
        if shouldFailRequest {
            throw CalendarImportServiceError.calendarAuthorizationRequestFailed
        }
        status = requestResult
        return requestResult
    }

    func fetchCalendars() async throws -> [CalendarDescriptor] {
        calendarCalls += 1
        try CalendarAuthorizationValidator.requireFullAccess(status)
        return calendars
    }

    func fetchEvents(
        in request: CalendarEventFetchRequest
    ) async throws -> CalendarEventFetchResult {
        eventCalls += 1
        lastFetchRequest = request
        try CalendarAuthorizationValidator.requireFullAccess(status)
        return CalendarEventFetchResult(events: events, unreadable: unreadable)
    }

    func callSnapshot() -> Calls {
        Calls(
            authorization: authorizationCalls,
            request: requestCalls,
            calendars: calendarCalls,
            events: eventCalls,
            lastFetchRequest: lastFetchRequest
        )
    }
}

@MainActor
enum CalendarImportTestSupport {
    static let baseDate = Date(timeIntervalSince1970: 1_800_000_000)

    static func descriptor(
        id: String = "calendar-a",
        title: String = "개인",
        sourceID: String = "source-a",
        sourceTitle: String = "iCloud",
        sourceType: String = "calDAV",
        calendarType: String = "calDAV",
        allowsModifications: Bool = true,
        immutable: Bool = false,
        subscribed: Bool = false,
        birthday: Bool = false
    ) throws -> CalendarDescriptor {
        try CalendarDescriptor(
            calendarIdentifier: id,
            title: title,
            sourceIdentifier: sourceID,
            sourceTitle: sourceTitle,
            sourceTypeRaw: sourceType,
            calendarTypeRaw: calendarType,
            allowsContentModifications: allowsModifications,
            isImmutable: immutable,
            isSubscribed: subscribed,
            isBirthdayCalendar: birthday
        )
    }

    static func rawEvent(
        calendarID: String = "calendar-a",
        calendarTitle: String = "개인",
        calendarItemID: String? = "item-a",
        externalID: String? = "external-a",
        occurrenceDate: Date? = nil,
        title: String = "회의",
        notes: String? = nil,
        location: String? = nil,
        urlString: String? = nil,
        start: Date = baseDate,
        end: Date = baseDate.addingTimeInterval(3_600),
        timeZoneIdentifier: String? = "Asia/Seoul",
        isAllDay: Bool = false,
        availability: String = "busy",
        status: String = "confirmed",
        detached: Bool = false,
        lastModifiedDate: Date? = baseDate,
        recurrenceRules: [EventKitRecurrenceRuleValue] = []
    ) -> EventKitRawEvent {
        EventKitRawEvent(
            calendarIdentifier: calendarID,
            calendarTitle: calendarTitle,
            sourceIdentifier: "source-a",
            sourceTitle: "iCloud",
            sourceTypeRaw: "calDAV",
            calendarTypeRaw: "calDAV",
            calendarItemIdentifier: calendarItemID,
            externalIdentifier: externalID,
            occurrenceDate: occurrenceDate,
            title: title,
            notes: notes,
            location: location,
            urlString: urlString,
            start: start,
            end: end,
            timeZoneIdentifier: timeZoneIdentifier,
            isAllDay: isAllDay,
            availabilityRaw: availability,
            statusRaw: status,
            isDetached: detached,
            lastModifiedDate: lastModifiedDate,
            recurrenceRules: recurrenceRules
        )
    }

    static func recurrenceRule(
        frequency: EventKitRecurrenceFrequencyValue = .weekly,
        interval: Int = 1,
        weekDays: [EventKitRecurrenceDayValue] = [
            EventKitRecurrenceDayValue(dayOfTheWeek: 2, weekNumber: 0),
        ]
    ) -> EventKitRecurrenceRuleValue {
        EventKitRecurrenceRuleValue(
            frequency: frequency,
            interval: interval,
            firstDayOfTheWeek: 2,
            recurrenceEnd: EventKitRecurrenceEndValue(
                endDate: nil,
                occurrenceCount: 10
            ),
            daysOfTheWeek: weekDays,
            daysOfTheMonth: [15, 1],
            monthsOfTheYear: [12, 1],
            weeksOfTheYear: [20, 1],
            daysOfTheYear: [100, 1],
            setPositions: [2, -1]
        )
    }

    static func request(
        deviceID: String = "device-a",
        calendarIDs: [String] = ["calendar-a"],
        start: Date = baseDate,
        end: Date = baseDate.addingTimeInterval(86_400),
        observedAt: Date = baseDate
    ) throws -> CalendarEventFetchRequest {
        try CalendarEventFetchRequest(
            deviceID: deviceID,
            rangeStart: start,
            rangeEnd: end,
            calendarIdentifiers: calendarIDs,
            observedAt: observedAt
        )
    }
}

@MainActor
func expectCalendarImportError(
    _ expected: CalendarImportServiceError,
    _ operation: () async throws -> Void
) async {
    do {
        try await operation()
        Issue.record("Expected CalendarImportServiceError: \(expected)")
    } catch let error as CalendarImportServiceError {
        #expect(error == expected)
    } catch {
        Issue.record("Unexpected error: \(error)")
    }
}

func expectCalendarImportErrorSync(
    _ expected: CalendarImportServiceError,
    _ operation: () throws -> Void
) {
    do {
        try operation()
        Issue.record("Expected CalendarImportServiceError: \(expected)")
    } catch let error as CalendarImportServiceError {
        #expect(error == expected)
    } catch {
        Issue.record("Unexpected error: \(error)")
    }
}
