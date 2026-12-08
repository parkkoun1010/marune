import Foundation

enum CalendarEventAuthorizationStatus: String, Codable, CaseIterable, Sendable {
    case notDetermined
    case restricted
    case denied
    case writeOnly
    case fullAccess
    case unknown

    static func from(eventKitRawValue: Int) -> CalendarEventAuthorizationStatus {
        switch eventKitRawValue {
        case 0: .notDetermined
        case 1: .restricted
        case 2: .denied
        case 3: .fullAccess
        case 4: .writeOnly
        default: .unknown
        }
    }
}

enum CalendarAuthorizationValidator {
    static func requireFullAccess(
        _ status: CalendarEventAuthorizationStatus
    ) throws {
        switch status {
        case .fullAccess:
            return
        case .notDetermined:
            throw CalendarImportServiceError.calendarFullAccessRequired
        case .restricted:
            throw CalendarImportServiceError.calendarAccessRestricted
        case .denied:
            throw CalendarImportServiceError.calendarAccessDenied
        case .writeOnly:
            throw CalendarImportServiceError.calendarWriteOnlyAccessIsInsufficient
        case .unknown:
            throw CalendarImportServiceError.calendarAuthorizationResultWasUnexpected(.unknown)
        }
    }
}

struct CalendarDescriptor: Codable, Equatable, Hashable, Sendable {
    let calendarIdentifier: String
    let title: String
    let sourceIdentifier: String
    let sourceTitle: String
    let sourceTypeRaw: String
    let calendarTypeRaw: String
    let allowsContentModifications: Bool
    let isImmutable: Bool
    let isSubscribed: Bool
    let isBirthdayCalendar: Bool

    init(
        calendarIdentifier: String,
        title: String,
        sourceIdentifier: String,
        sourceTitle: String,
        sourceTypeRaw: String,
        calendarTypeRaw: String,
        allowsContentModifications: Bool,
        isImmutable: Bool,
        isSubscribed: Bool,
        isBirthdayCalendar: Bool
    ) throws {
        self.calendarIdentifier = try CalendarImportValueValidator.calendarIdentifier(
            calendarIdentifier
        )
        self.title = CalendarImportValueValidator.calendarTitle(title)
        self.sourceIdentifier = CalendarImportValueValidator.trimmed(sourceIdentifier)
        self.sourceTitle = CalendarImportValueValidator.trimmed(sourceTitle)
        self.sourceTypeRaw = CalendarImportValueValidator.trimmed(sourceTypeRaw)
        self.calendarTypeRaw = CalendarImportValueValidator.trimmed(calendarTypeRaw)
        self.allowsContentModifications = allowsContentModifications
        self.isImmutable = isImmutable
        self.isSubscribed = isSubscribed
        self.isBirthdayCalendar = isBirthdayCalendar
    }

    static func stableSorted(_ calendars: [CalendarDescriptor]) -> [CalendarDescriptor] {
        calendars.sorted {
            if $0.sourceTitle != $1.sourceTitle {
                return $0.sourceTitle < $1.sourceTitle
            }
            if $0.title != $1.title {
                return $0.title < $1.title
            }
            return $0.calendarIdentifier < $1.calendarIdentifier
        }
    }

    static func validatedUnique(
        _ calendars: [CalendarDescriptor]
    ) throws -> [CalendarDescriptor] {
        var identifiers = Set<String>()
        for calendar in calendars {
            guard identifiers.insert(calendar.calendarIdentifier).inserted else {
                throw CalendarImportServiceError.duplicateCalendarIdentifier(
                    calendar.calendarIdentifier
                )
            }
        }
        return stableSorted(calendars)
    }
}

struct CalendarEventDateRange: Codable, Equatable, Sendable {
    let start: Date
    let end: Date

    init(start: Date, end: Date) throws {
        guard start < end else {
            throw CalendarImportServiceError.invalidCalendarFetchRange
        }
        self.start = start
        self.end = end
    }
}

struct CalendarEventFetchRequest: Codable, Equatable, Sendable {
    let deviceID: String
    let rangeStart: Date
    let rangeEnd: Date
    let calendarIdentifiers: [String]
    let observedAt: Date

    init(
        deviceID: String,
        rangeStart: Date,
        rangeEnd: Date,
        calendarIdentifiers: [String],
        observedAt: Date
    ) throws {
        self.deviceID = try CalendarImportValueValidator.deviceID(deviceID)
        guard rangeStart < rangeEnd else {
            throw CalendarImportServiceError.invalidCalendarFetchRange
        }
        let identifiers = try calendarIdentifiers.map(
            CalendarImportValueValidator.calendarIdentifier
        )
        guard !identifiers.isEmpty else {
            throw CalendarImportServiceError.noCalendarSelected
        }
        var uniqueIdentifiers = Set<String>()
        for identifier in identifiers {
            guard uniqueIdentifiers.insert(identifier).inserted else {
                throw CalendarImportServiceError.duplicateCalendarIdentifier(identifier)
            }
        }
        self.rangeStart = rangeStart
        self.rangeEnd = rangeEnd
        self.calendarIdentifiers = identifiers.sorted()
        self.observedAt = observedAt
    }
}

/// What one fetch read. An event EventKit returns without a calendar or dates is left out and
/// counted, so one such event never stops a read.
struct CalendarEventFetchResult: Equatable, Sendable {
    let events: [EventKitRawEvent]
    let unreadable: Int
}

protocol CalendarEventAccessing: Sendable {
    func authorizationStatus() async -> CalendarEventAuthorizationStatus
    func requestFullAccess() async throws -> CalendarEventAuthorizationStatus
    func fetchCalendars() async throws -> [CalendarDescriptor]
    func fetchEvents(in request: CalendarEventFetchRequest) async throws -> CalendarEventFetchResult
}

enum CalendarImportValueValidator {
    static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func optionalText(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = trimmed(value)
        return normalized.isEmpty ? nil : normalized
    }

    static func deviceID(_ value: String) throws -> String {
        let normalized = trimmed(value)
        guard !normalized.isEmpty else {
            throw CalendarImportServiceError.invalidDeviceID
        }
        return normalized
    }

    static func calendarIdentifier(_ value: String) throws -> String {
        let normalized = trimmed(value)
        guard !normalized.isEmpty else {
            throw CalendarImportServiceError.invalidCalendarIdentifier
        }
        return normalized
    }

    static func calendarTitle(_ value: String) -> String {
        let normalized = trimmed(value)
        return normalized.isEmpty ? "제목 없는 캘린더" : normalized
    }
}
