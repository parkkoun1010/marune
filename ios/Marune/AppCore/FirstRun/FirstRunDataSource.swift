import Foundation

struct FirstRunDataSource: Sendable {
    let loadKnownFacts: @Sendable () async throws -> FirstRunKnownFacts
    let requestCalendarAccess: @Sendable () async throws -> CalendarEventAuthorizationStatus
    let loadCalendars: @Sendable () async throws -> FirstRunCalendarSourceLoad
    let loadEvents: @Sendable ([String], DateInterval) async throws -> [FirstRunCalendarEvent]
    let confirmReality: @Sendable ([RecurringTimePatternWriteValues], Date) async throws -> FirstRunKnownFacts
    /// Saves the life structure and each new routine's 최소 in one write (step 1 S7).
    let confirmLifeStructure: @Sendable (FirstRunLifeStructureDraft, Date) async throws -> (FirstRunLifeStructureReceipt, FirstRunKnownFacts)

    static func live(
        store: ScheduleStoreActor,
        eventAccess: any CalendarEventAccessing,
        calendar: Calendar
    ) -> Self {
        Self(
            loadKnownFacts: { try await store.firstRunKnownFacts() },
            requestCalendarAccess: {
                let status = await eventAccess.authorizationStatus()
                return status == .notDetermined
                    ? try await eventAccess.requestFullAccess()
                    : status
            },
            loadCalendars: {
                FirstRunCalendarSourceLoad(
                    calendars: try await eventAccess.fetchCalendars(),
                    selectedCalendarIDs: []
                )
            },
            loadEvents: { ids, week in
                let request = try CalendarEventFetchRequest(
                    deviceID: "first-run-local",
                    rangeStart: week.start,
                    rangeEnd: week.end,
                    calendarIdentifiers: ids,
                    observedAt: week.start
                )
                return FirstRunCalendarEventMapper.map(
                    try await eventAccess.fetchEvents(in: request).events,
                    calendar: calendar
                )
            },
            confirmReality: { values, now in
                try await store.confirmFirstRunReality(values, at: now)
            },
            confirmLifeStructure: { draft, now in
                try await store.confirmFirstRunLifeStructure(draft, at: now)
            }
        )
    }
}
