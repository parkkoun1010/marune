import Foundation

enum EventKitRecurrenceFrequencyValue: String, Codable, CaseIterable, Sendable {
    case daily
    case weekly
    case monthly
    case yearly
    case unknown
}

struct EventKitRecurrenceEndValue: Codable, Equatable, Sendable {
    let endDate: Date?
    let occurrenceCount: Int?
}

struct EventKitRecurrenceDayValue: Codable, Equatable, Sendable {
    let dayOfTheWeek: Int
    let weekNumber: Int
}

struct EventKitRecurrenceRuleValue: Codable, Equatable, Sendable {
    let frequency: EventKitRecurrenceFrequencyValue
    let interval: Int
    let firstDayOfTheWeek: Int
    let recurrenceEnd: EventKitRecurrenceEndValue?
    let daysOfTheWeek: [EventKitRecurrenceDayValue]
    let daysOfTheMonth: [Int]
    let monthsOfTheYear: [Int]
    let weeksOfTheYear: [Int]
    let daysOfTheYear: [Int]
    let setPositions: [Int]

    init(
        frequency: EventKitRecurrenceFrequencyValue,
        interval: Int,
        firstDayOfTheWeek: Int,
        recurrenceEnd: EventKitRecurrenceEndValue? = nil,
        daysOfTheWeek: [EventKitRecurrenceDayValue] = [],
        daysOfTheMonth: [Int] = [],
        monthsOfTheYear: [Int] = [],
        weeksOfTheYear: [Int] = [],
        daysOfTheYear: [Int] = [],
        setPositions: [Int] = []
    ) {
        self.frequency = frequency
        self.interval = interval
        self.firstDayOfTheWeek = firstDayOfTheWeek
        self.recurrenceEnd = recurrenceEnd
        self.daysOfTheWeek = daysOfTheWeek.sorted {
            if $0.dayOfTheWeek != $1.dayOfTheWeek {
                return $0.dayOfTheWeek < $1.dayOfTheWeek
            }
            return $0.weekNumber < $1.weekNumber
        }
        self.daysOfTheMonth = daysOfTheMonth.sorted()
        self.monthsOfTheYear = monthsOfTheYear.sorted()
        self.weeksOfTheYear = weeksOfTheYear.sorted()
        self.daysOfTheYear = daysOfTheYear.sorted()
        self.setPositions = setPositions.sorted()
    }
}

struct EventKitRawEvent: Codable, Equatable, Sendable {
    let calendarIdentifier: String
    let calendarTitle: String
    let sourceIdentifier: String
    let sourceTitle: String
    let sourceTypeRaw: String
    let calendarTypeRaw: String
    let calendarItemIdentifier: String?
    let externalIdentifier: String?
    let occurrenceDate: Date?
    let title: String
    let notes: String?
    let location: String?
    let urlString: String?
    let start: Date
    let end: Date
    let timeZoneIdentifier: String?
    let isAllDay: Bool
    let availabilityRaw: String
    let statusRaw: String
    let isDetached: Bool
    let lastModifiedDate: Date?
    let recurrenceRules: [EventKitRecurrenceRuleValue]

    var identifierHint: String? {
        calendarItemIdentifier ?? externalIdentifier
    }

    static func stableSorted(_ events: [EventKitRawEvent]) -> [EventKitRawEvent] {
        events.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.end != $1.end { return $0.end < $1.end }
            if $0.calendarIdentifier != $1.calendarIdentifier {
                return $0.calendarIdentifier < $1.calendarIdentifier
            }
            if $0.occurrenceDate != $1.occurrenceDate {
                return ($0.occurrenceDate ?? .distantPast) < ($1.occurrenceDate ?? .distantPast)
            }
            if $0.calendarItemIdentifier != $1.calendarItemIdentifier {
                return ($0.calendarItemIdentifier ?? "") < ($1.calendarItemIdentifier ?? "")
            }
            if $0.externalIdentifier != $1.externalIdentifier {
                return ($0.externalIdentifier ?? "") < ($1.externalIdentifier ?? "")
            }
            return $0.title < $1.title
        }
    }
}
