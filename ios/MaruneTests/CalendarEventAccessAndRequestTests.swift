import Foundation
import Testing
@testable import Marune

@MainActor
struct CalendarEventAccessAndRequestTests {
    @Test("Every EventKit authorization raw status maps safely")
    func authorizationMapping() {
        let expected: [(Int, CalendarEventAuthorizationStatus)] = [
            (0, .notDetermined),
            (1, .restricted),
            (2, .denied),
            (3, .fullAccess),
            (4, .writeOnly),
            (999, .unknown),
        ]
        for (rawValue, status) in expected {
            #expect(CalendarEventAuthorizationStatus.from(eventKitRawValue: rawValue) == status)
        }
    }

    @Test("Only full access permits Calendar reads")
    func onlyFullAccessPermitsReads() async throws {
        try CalendarAuthorizationValidator.requireFullAccess(.fullAccess)
        let denied: [(CalendarEventAuthorizationStatus, CalendarImportServiceError)] = [
            (.notDetermined, .calendarFullAccessRequired),
            (.restricted, .calendarAccessRestricted),
            (.denied, .calendarAccessDenied),
            (.writeOnly, .calendarWriteOnlyAccessIsInsufficient),
            (.unknown, .calendarAuthorizationResultWasUnexpected(.unknown)),
        ]
        for (status, error) in denied {
            expectCalendarImportErrorSync(error) {
                try CalendarAuthorizationValidator.requireFullAccess(status)
            }
        }
    }

    @Test("Write-only access is explicitly insufficient for reads")
    func writeOnlyIsInsufficient() {
        expectCalendarImportErrorSync(.calendarWriteOnlyAccessIsInsufficient) {
            try CalendarAuthorizationValidator.requireFullAccess(.writeOnly)
        }
    }

    @Test("An explicit full-access request can succeed")
    func explicitRequestSucceeds() async throws {
        let access = FakeCalendarEventAccess(
            status: .notDetermined,
            requestResult: .fullAccess
        )
        #expect(try await access.requestFullAccess() == .fullAccess)
        let calls = await access.callSnapshot()
        #expect(calls.request == 1)
    }

    @Test("An explicit full-access request can return denial")
    func explicitRequestCanBeDenied() async throws {
        let access = FakeCalendarEventAccess(
            status: .notDetermined,
            requestResult: .denied
        )
        #expect(try await access.requestFullAccess() == .denied)
    }

    @Test("A full-access request error is propagated as a typed failure")
    func explicitRequestError() async {
        let access = FakeCalendarEventAccess(shouldFailRequest: true)
        await expectCalendarImportError(.calendarAuthorizationRequestFailed) {
            _ = try await access.requestFullAccess()
        }
    }

    @Test("Calendar descriptors trim values and sort deterministically")
    func descriptorNormalizationAndSorting() async throws {
        let second = try CalendarImportTestSupport.descriptor(
            id: " b ",
            title: " Beta ",
            sourceTitle: " Zeta "
        )
        let first = try CalendarImportTestSupport.descriptor(
            id: "a",
            title: " Alpha ",
            sourceTitle: "Alpha"
        )
        let ordered = try CalendarDescriptor.validatedUnique([second, first])

        #expect(ordered.map(\.calendarIdentifier) == ["a", "b"])
        #expect(ordered.map(\.title) == ["Alpha", "Beta"])
        #expect(second.sourceTitle == "Zeta")
    }

    @Test("A blank Calendar title receives a safe display value")
    func blankCalendarTitle() async throws {
        let descriptor = try CalendarImportTestSupport.descriptor(title: " \n ")
        #expect(descriptor.title == "제목 없는 캘린더")
    }

    @Test("Duplicate Calendar identifiers are rejected")
    func duplicateCalendarDescriptors() async throws {
        let first = try CalendarImportTestSupport.descriptor(id: "same")
        let second = try CalendarImportTestSupport.descriptor(id: " same ")
        expectCalendarImportErrorSync(.duplicateCalendarIdentifier("same")) {
            _ = try CalendarDescriptor.validatedUnique([first, second])
        }
    }

    @Test("Fetch requests normalize device and identifiers")
    func fetchRequestNormalization() async throws {
        let request = try CalendarEventFetchRequest(
            deviceID: " phone ",
            rangeStart: CalendarImportTestSupport.baseDate,
            rangeEnd: CalendarImportTestSupport.baseDate.addingTimeInterval(60),
            calendarIdentifiers: [" z ", "a"],
            observedAt: CalendarImportTestSupport.baseDate
        )
        #expect(request.deviceID == "phone")
        #expect(request.calendarIdentifiers == ["a", "z"])
    }

    @Test("Fetch requests reject a blank device identifier")
    func fetchRequestRejectsBlankDevice() {
        expectCalendarImportErrorSync(.invalidDeviceID) {
            _ = try CalendarImportTestSupport.request(deviceID: " \n ")
        }
    }

    @Test("Fetch requests reject an invalid range")
    func fetchRequestRejectsInvalidRange() {
        expectCalendarImportErrorSync(.invalidCalendarFetchRange) {
            _ = try CalendarImportTestSupport.request(
                start: CalendarImportTestSupport.baseDate,
                end: CalendarImportTestSupport.baseDate
            )
        }
    }

    @Test("Fetch requests reject an empty Calendar list")
    func fetchRequestRejectsNoCalendar() {
        expectCalendarImportErrorSync(.noCalendarSelected) {
            _ = try CalendarImportTestSupport.request(calendarIDs: [])
        }
    }

    @Test("Fetch requests reject duplicate Calendar identifiers")
    func fetchRequestRejectsDuplicateCalendar() {
        expectCalendarImportErrorSync(.duplicateCalendarIdentifier("calendar-a")) {
            _ = try CalendarImportTestSupport.request(
                calendarIDs: ["calendar-a", " calendar-a "]
            )
        }
    }

    @Test("Raw EventKit DTOs use the required stable order")
    func rawEventStableOrder() {
        let later = CalendarImportTestSupport.rawEvent(
            calendarItemID: "b",
            start: CalendarImportTestSupport.baseDate.addingTimeInterval(60),
            end: CalendarImportTestSupport.baseDate.addingTimeInterval(120)
        )
        let earlier = CalendarImportTestSupport.rawEvent(
            calendarItemID: "a",
            start: CalendarImportTestSupport.baseDate,
            end: CalendarImportTestSupport.baseDate.addingTimeInterval(60)
        )
        #expect(EventKitRawEvent.stableSorted([later, earlier]).map(\.calendarItemIdentifier) == ["a", "b"])
    }

    @Test("EventKit access and all boundary values are Sendable")
    func sendableBoundary() {
        requireSendable(EventKitAccessActor.self)
        requireSendable(CalendarDescriptor.self)
        requireSendable(CalendarEventFetchRequest.self)
        requireSendable(EventKitRawEvent.self)
        requireSendable(EventKitRecurrenceRuleValue.self)
    }

    @Test("Calendar import failures receive Korean, privacy-safe presentation")
    func errorPresentationIsKoreanAndSanitized() {
        let errors: [CalendarImportServiceError] = [
            .calendarFullAccessRequired,
            .calendarAccessDenied,
            .calendarAccessRestricted,
            .calendarWriteOnlyAccessIsInsufficient,
            .noCalendarSelected,
            .selectedCalendarNoLongerExists(["private-calendar-id"]),
            .invalidCalendarFetchRange,
            .invalidCalendarCaptureInstant,
            .eventNormalizationFailed(
                reason: .invalidEventRange,
                event: CalendarEventDiagnosticHint(
                    rawEvent: CalendarImportTestSupport.rawEvent(
                        calendarItemID: "private-event-id"
                    )
                )
            ),
            .eventReturnedFromUnselectedCalendar(
                eventHint: "private-event-id",
                calendarIdentifier: "private-calendar-id"
            ),
            .sourceCaptureTimestampMismatch,
            .eventContentHashMismatch("private-event-id"),
            .calendarImportPersistenceFailure,
            .deviceIdentityReadFailed,
        ]
        for error in errors {
            let message = CalendarConnectionErrorPresentation.message(for: error)
            #expect(!message.isEmpty)
            #expect(!message.contains("private-event-id"))
            #expect(!message.contains("private-calendar-id"))
        }
    }
}
