import Foundation

struct CalendarConnectionAlert: Equatable, Sendable {
    let message: String
}

enum CalendarConnectionFailureContext: Sendable {
    case status
    case permissionRequest
    case calendarList
    case selectionSave
    case capture
    case preview
    case deviceIdentity
}

enum CalendarConnectionErrorPresentation {
    static func message(
        for error: Error,
        context: CalendarConnectionFailureContext = .capture
    ) -> String {
        guard let error = error as? CalendarImportServiceError else {
            return genericMessage(for: context)
        }
        switch error {
        case .calendarFullAccessRequired:
            return "Apple 캘린더 연결이 필요해요. 연결 버튼을 누르고 접근을 허용해 주세요."
        case .calendarAccessDenied:
            return "캘린더 접근이 꺼져 있어요. 설정에서 Marune의 캘린더 전체 접근을 허용해 주세요."
        case .calendarAccessRestricted:
            return "이 기기에서는 캘린더 접근이 제한돼 있어요. 기기의 제한 설정을 확인해 주세요."
        case .calendarWriteOnlyAccessIsInsufficient:
            return "지금은 일정 추가만 허용돼 있어서 기존 일정을 읽을 수 없어요. 설정에서 전체 접근을 허용해 주세요."
        case .calendarAuthorizationRequestFailed,
             .calendarAuthorizationResultWasUnexpected:
            return "캘린더 접근 상태를 알 수 없어요. 잠시 후 다시 시도해 주세요."
        case .noCalendarSelected:
            return "가져올 캘린더를 한 개 이상 선택해 주세요."
        case .selectedCalendarNoLongerExists:
            return "선택했던 캘린더를 찾을 수 없어요. 목록에서 다시 선택해 주세요."
        case .invalidCalendarFetchRange:
            return "시작일은 종료일보다 늦을 수 없어요."
        case .eventNormalizationFailed,
             .normalizedEventIntegrityFailed,
             .invalidEventRange,
             .invalidEventTimeZone,
             .invalidAllDayDateKeys,
             .recurrenceEncodingFailed,
             .contentHashGenerationFailed:
            return "일정 하나를 읽지 못해서 가져오기를 멈췄어요. 이번에 가져온 일정은 저장되지 않았어요."
        case .eventReturnedFromUnselectedCalendar:
            return "선택하지 않은 캘린더의 일정이 섞여 들어와서 가져오기를 멈췄어요. 다시 시도해 주세요."
        case .invalidCalendarCaptureInstant,
             .sourceCaptureTimestampMismatch,
             .eventCaptureTimestampMismatch:
            return "가져온 시각을 알 수 없어서 저장하지 않았어요. 다시 시도해 주세요."
        case .eventContentHashMismatch,
             .importedEventSnapshotCorrupted:
            return "저장된 일정 미리보기를 읽지 못했어요. 일정을 다시 가져와 주세요."
        case .calendarImportPersistenceFailure:
            return genericMessage(for: context)
        case .deviceIdentityReadFailed,
             .deviceIdentityWriteFailed,
             .deviceIdentityCorrupted:
            return "이 기기의 캘린더 연결 정보를 불러오지 못했어요. 잠시 후 다시 시도해 주세요."
        case .eventFetchFailed:
            return "선택한 캘린더에서 일정을 읽지 못했어요. 잠시 후 다시 시도해 주세요."
        case .calendarSelectionCorrupted,
             .calendarImportBatchCorrupted,
             .sourceSelectionSnapshotCorrupted:
            return "저장된 캘린더 정보를 읽지 못했어요. 캘린더를 다시 선택해 주세요."
        default:
            return genericMessage(for: context)
        }
    }

    static func statusMessage(for status: CalendarEventAuthorizationStatus) -> String {
        switch status {
        case .notDetermined:
            return "Apple 캘린더의 일정을 가져와요. 원본 일정은 바뀌지 않아요."
        case .denied:
            return "캘린더 접근이 꺼져 있어요. 설정에서 전체 접근을 허용해 주세요."
        case .restricted:
            return "이 기기에서는 캘린더에 접근할 수 없어요."
        case .writeOnly:
            return "지금은 일정 추가만 허용돼 있어요. 기존 일정을 읽으려면 전체 접근이 필요해요."
        case .fullAccess:
            return "Apple 캘린더가 연결돼 있어요."
        case .unknown:
            return "캘린더 접근 상태를 알 수 없어요. 다시 확인해 주세요."
        }
    }

    private static func genericMessage(
        for context: CalendarConnectionFailureContext
    ) -> String {
        switch context {
        case .calendarList:
            return "캘린더 목록을 불러오지 못했어요. 잠시 후 다시 시도해 주세요."
        case .selectionSave:
            return "선택한 캘린더를 저장하지 못했어요. 다시 시도해 주세요."
        case .capture:
            return "일정을 가져오지 못했어요. 다시 시도해 주세요."
        case .preview:
            return "최근 가져온 일정을 불러오지 못했어요. 잠시 후 다시 시도해 주세요."
        case .deviceIdentity:
            return "캘린더 연결 정보를 준비하지 못했어요. 잠시 후 다시 시도해 주세요."
        case .status, .permissionRequest:
            return "캘린더 접근 상태를 알 수 없어요. 잠시 후 다시 시도해 주세요."
        }
    }
}
