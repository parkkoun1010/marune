import Foundation
import Testing
@testable import Marune

@MainActor
struct EventKitSnapshotNormalizerTests {
    @Test("EventKit availability values map to canonical availability")
    func availabilityMapping() {
        let expected: [(String, ScheduleAvailability)] = [
            ("busy", .busy),
            ("free", .free),
            ("tentative", .tentative),
            ("unavailable", .unavailable),
            ("future", .unknown),
        ]
        for (rawValue, value) in expected {
            #expect(EventKitSnapshotNormalizer.availability(from: rawValue) == value)
        }
    }

    @Test("EventKit status values map to canonical strings")
    func statusMapping() {
        #expect(EventKitSnapshotNormalizer.status(from: "none") == "none")
        #expect(EventKitSnapshotNormalizer.status(from: "confirmed") == "confirmed")
        #expect(EventKitSnapshotNormalizer.status(from: "tentative") == "tentative")
        #expect(EventKitSnapshotNormalizer.status(from: "canceled") == "canceled")
        #expect(EventKitSnapshotNormalizer.status(from: "future") == "unknown")
    }

    @Test("Recurrence value arrays use canonical ordering")
    func recurrenceCanonicalOrdering() {
        let rule = CalendarImportTestSupport.recurrenceRule(
            weekDays: [
                EventKitRecurrenceDayValue(dayOfTheWeek: 6, weekNumber: 0),
                EventKitRecurrenceDayValue(dayOfTheWeek: 2, weekNumber: -1),
            ]
        )
        #expect(rule.daysOfTheWeek.map(\.dayOfTheWeek) == [2, 6])
        #expect(rule.daysOfTheMonth == [1, 15])
        #expect(rule.monthsOfTheYear == [1, 12])
        #expect(rule.weeksOfTheYear == [1, 20])
        #expect(rule.daysOfTheYear == [1, 100])
        #expect(rule.setPositions == [-1, 2])
    }

    @Test("Invalid event ranges map to a stable diagnostic reason")
    func invalidEventRangeReasonMapping() {
        #expect(
            CalendarEventNormalizationFailureReason.reason(
                for: CalendarImportServiceError.invalidEventRange
            ) == .invalidEventRange
        )
    }

    @Test("Invalid timezones map to a stable diagnostic reason")
    func invalidTimeZoneReasonMapping() {
        #expect(
            CalendarEventNormalizationFailureReason.reason(
                for: CalendarImportServiceError.invalidEventTimeZone
            ) == .invalidTimeZone
        )
    }

    @Test("Invalid all-day ranges map to a stable diagnostic reason")
    func invalidAllDayReasonMapping() {
        #expect(
            CalendarEventNormalizationFailureReason.reason(
                for: CalendarImportServiceError.invalidAllDayDateKeys
            ) == .invalidAllDayRange
        )
    }

    @Test("Unsupported provider values map without reflecting error text")
    func unsupportedProviderReasonMapping() {
        #expect(
            CalendarEventNormalizationFailureReason.reason(
                for: CalendarImportServiceError.invalidCalendarIdentifier
            ) == .unsupportedProviderValue
        )
    }

    @Test("Unrecognized errors use the unknown diagnostic fallback")
    func unknownReasonFallback() {
        let error = NSError(
            domain: "private-provider-detail",
            code: 42
        )
        #expect(
            CalendarEventNormalizationFailureReason.reason(for: error) == .unknown
        )
    }

    @Test("Diagnostic event titles and Calendar names are trimmed")
    func diagnosticHintTrimsDisplayText() {
        let hint = CalendarEventDiagnosticHint(
            rawEvent: CalendarImportTestSupport.rawEvent(
                calendarTitle: "  개인 캘린더\n",
                title: "  회의 제목\n"
            )
        )
        #expect(hint.displayTitle == "회의 제목")
        #expect(hint.calendarTitle == "개인 캘린더")
    }

    @Test("Blank diagnostic display values receive safe fallbacks")
    func diagnosticHintDisplayFallbacks() {
        let hint = CalendarEventDiagnosticHint(
            rawEvent: CalendarImportTestSupport.rawEvent(
                calendarTitle: " \n ",
                title: " \n "
            )
        )
        #expect(hint.displayTitle == "제목 없는 일정")
        #expect(hint.calendarTitle == "제목 없는 캘린더")
    }

    @Test("Diagnostic hints preserve only useful time and recurrence metadata")
    func diagnosticHintPreservesSafeMetadata() {
        let occurrence = CalendarImportTestSupport.baseDate.addingTimeInterval(-86_400)
        let raw = CalendarImportTestSupport.rawEvent(
            occurrenceDate: occurrence,
            timeZoneIdentifier: " Asia/Seoul ",
            isAllDay: true,
            detached: true,
            recurrenceRules: [CalendarImportTestSupport.recurrenceRule()]
        )
        let hint = CalendarEventDiagnosticHint(rawEvent: raw)
        #expect(hint.start == raw.start)
        #expect(hint.end == raw.end)
        #expect(hint.isAllDay)
        #expect(hint.timeZoneIdentifier == "Asia/Seoul")
        #expect(hint.occurrenceDate == occurrence)
        #expect(hint.hasRecurrenceRules)
        #expect(hint.isDetachedOccurrence)
    }

    @Test("Diagnostic hints have no sensitive content or identifier fields")
    func diagnosticHintFieldBoundary() {
        let hint = CalendarEventDiagnosticHint(
            rawEvent: CalendarImportTestSupport.rawEvent(
                calendarItemID: "private-local-id",
                externalID: "private-external-id",
                notes: "private-note",
                location: "private-location",
                urlString: "https://private.example"
            )
        )
        let labels = Set(Mirror(reflecting: hint).children.compactMap(\.label))
        #expect(!labels.contains("notes"))
        #expect(!labels.contains("location"))
        #expect(!labels.contains("urlString"))
        #expect(!labels.contains("calendarItemIdentifier"))
        #expect(!labels.contains("externalIdentifier"))
    }

    @Test("Normalization service errors preserve typed reason and safe hint")
    func normalizationErrorPreservesDiagnostic() {
        let hint = CalendarEventDiagnosticHint(
            rawEvent: CalendarImportTestSupport.rawEvent(title: "진단 대상")
        )
        let error = CalendarImportServiceError.eventNormalizationFailed(
            reason: .invalidTimeZone,
            event: hint
        )
        guard case let .eventNormalizationFailed(reason, event) = error else {
            Issue.record("Expected eventNormalizationFailed")
            return
        }
        #expect(reason == .invalidTimeZone)
        #expect(event == hint)
    }

    @Test("Diagnostic reason codes are stable and contain no provider text")
    func diagnosticReasonCodesAreStable() {
        #expect(
            CalendarEventNormalizationFailureReason.allCases.map(\.rawValue) == [
                "invalidEventRange",
                "invalidTimeZone",
                "invalidAllDayRange",
                "recurrenceEncodingFailed",
                "contentHashGenerationFailed",
                "unsupportedProviderValue",
                "unknown",
            ]
        )
        #expect(
            CalendarEventNormalizationFailureReason.reason(
                for: CalendarImportServiceError.contentHashGenerationFailed
            ) == .contentHashGenerationFailed
        )
    }

    @Test("Normalization diagnostic values cross concurrency boundaries")
    func normalizationDiagnosticsAreSendable() {
        requireSendable(CalendarEventNormalizationFailureReason.self)
        requireSendable(CalendarEventDiagnosticHint.self)
        requireSendable(CalendarEventNormalizationDiagnostic.self)
    }
}
