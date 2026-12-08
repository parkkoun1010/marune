import Foundation

enum CalendarEventNormalizationFailureReason: String, CaseIterable, Equatable, Sendable {
    case invalidEventRange
    case invalidTimeZone
    case invalidAllDayRange
    case recurrenceEncodingFailed
    case contentHashGenerationFailed
    case unsupportedProviderValue
    case unknown

    static func reason(for error: Error) -> Self {
        guard let error = error as? CalendarImportServiceError else {
            return .unknown
        }
        switch error {
        case .invalidEventRange:
            return .invalidEventRange
        case .invalidEventTimeZone:
            return .invalidTimeZone
        case .invalidAllDayDateKeys:
            return .invalidAllDayRange
        case .recurrenceEncodingFailed:
            return .recurrenceEncodingFailed
        case .contentHashGenerationFailed:
            return .contentHashGenerationFailed
        case .invalidCalendarIdentifier:
            return .unsupportedProviderValue
        default:
            return .unknown
        }
    }
}

struct CalendarEventDiagnosticHint: Equatable, Sendable {
    let displayTitle: String
    let calendarTitle: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let timeZoneIdentifier: String?
    let occurrenceDate: Date?
    let hasRecurrenceRules: Bool
    let isDetachedOccurrence: Bool

    init(rawEvent: EventKitRawEvent) {
        displayTitle = Self.displayText(rawEvent.title, fallback: "제목 없는 일정")
        calendarTitle = Self.displayText(
            rawEvent.calendarTitle,
            fallback: "제목 없는 캘린더"
        )
        start = rawEvent.start
        end = rawEvent.end
        isAllDay = rawEvent.isAllDay
        timeZoneIdentifier = CalendarImportValueValidator.optionalText(
            rawEvent.timeZoneIdentifier
        )
        occurrenceDate = rawEvent.occurrenceDate
        hasRecurrenceRules = !rawEvent.recurrenceRules.isEmpty
        isDetachedOccurrence = rawEvent.isDetached
    }

    private static func displayText(_ value: String, fallback: String) -> String {
        let trimmed = CalendarImportValueValidator.trimmed(value)
        return trimmed.isEmpty ? fallback : trimmed
    }
}

struct CalendarEventNormalizationDiagnostic: Equatable, Sendable {
    let reason: CalendarEventNormalizationFailureReason
    let event: CalendarEventDiagnosticHint
}

enum CalendarImportServiceError: Error, Equatable, Sendable {
    case calendarFullAccessRequired
    case calendarAccessDenied
    case calendarAccessRestricted
    case calendarWriteOnlyAccessIsInsufficient
    case calendarAuthorizationRequestFailed
    case calendarAuthorizationResultWasUnexpected(CalendarEventAuthorizationStatus)
    case invalidDeviceID
    case invalidCalendarIdentifier
    case duplicateCalendarIdentifier(String)
    case invalidCalendarFetchRange
    case noCalendarSelected
    case selectedCalendarNoLongerExists([String])
    case duplicateResolvedCalendarIdentifier(String)
    case invalidCalendarCaptureInstant
    case eventReturnedFromUnselectedCalendar(
        eventHint: String?,
        calendarIdentifier: String
    )
    case eventFetchFailed
    case invalidEventRange
    case invalidEventTimeZone
    case invalidAllDayDateKeys
    case recurrenceEncodingFailed
    case contentHashGenerationFailed
    case eventNormalizationFailed(
        reason: CalendarEventNormalizationFailureReason,
        event: CalendarEventDiagnosticHint
    )
    case normalizedEventIntegrityFailed
    case sourceCaptureTimestampMismatch
    case eventCaptureTimestampMismatch(String?)
    case eventContentHashMismatch(String?)
    case sourceSelectionSnapshotEncodingFailed
    case sourceSelectionSnapshotCorrupted
    case calendarImportPersistenceFailure
    case calendarSelectionCorrupted(UUID)
    case calendarImportBatchCorrupted(UUID)
    case importedEventSnapshotCorrupted(UUID)
    case calendarImportBatchNotFound(UUID)
    case calendarDiffUsesSameBatch
    case calendarDiffDeviceMismatch
    case calendarDiffCalendarSelectionMismatch
    case calendarDiffCaptureRangeMismatch
    case calendarDiffCurrentCaptureMustBeNewer
    case calendarDiffCurrentBatchNotReady
    case calendarDiffBaselineStateIsNotUsable
    case calendarDiffBaselineNotFound(UUID)
    case calendarDiffAmbiguityLimitExceeded
    case calendarDiffCandidateComparisonLimitExceeded
    case calendarDiffGeneratedAtPrecedesCurrentCapture
    case calendarDiffSnapshotIdentityCollision(UUID)
    case calendarDiffApplicationKeyGenerationFailed
    case calendarDiffPlanIsInvalid
    case calendarDiffAlreadyExistsWithDifferentPlan
    case calendarDiffHasReviewedChanges
    case calendarReviewDiffNotGenerated(UUID)
    case calendarReviewBatchNotReady(UUID)
    case calendarReviewChangeNotFound(UUID)
    case calendarReviewChangeBatchMismatch(UUID)
    case calendarReviewChangeIsStale(UUID)
    case calendarReviewInvalidDecision(UUID)
    case calendarReviewAmbiguousComponentNotFound(String)
    case calendarReviewAmbiguousComponentCannotBeEdited(String)
    case calendarReviewAmbiguousComponentVersionMismatch(UUID)
    case calendarApplyDuplicateChangeID(UUID)
    case calendarApplyBatchIsStale(UUID)
    case calendarApplyBatchStateIsNotUsable(UUID)
    case calendarApplyChangeNotReviewed(UUID)
    case calendarApplyChangeIsNotActionable(UUID)
    case calendarApplyBindingNotFound(UUID)
    case calendarApplyBindingAmbiguous(UUID)
    case calendarApplyBindingIdentityMismatch(UUID)
    case calendarApplyJournalIsCorrupted(UUID)
    case calendarApplyResultMismatch(UUID)
    case calendarImportMutationTimestampIsInvalid(UUID)
    case deviceIdentityReadFailed
    case deviceIdentityWriteFailed
    case deviceIdentityCorrupted
}
