import Foundation

struct CalendarCaptureRangeDraft: Equatable, Sendable {
    var inclusiveStartDate: Date
    var inclusiveEndDate: Date

    func fetchRange(
        calendar inputCalendar: Calendar,
        timeZone: TimeZone
    ) throws -> CalendarEventDateRange {
        var calendar = inputCalendar
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        let start = calendar.startOfDay(for: inclusiveStartDate)
        let inclusiveEnd = calendar.startOfDay(for: inclusiveEndDate)
        guard start <= inclusiveEnd,
              let exclusiveEnd = calendar.date(
                byAdding: .day,
                value: 1,
                to: inclusiveEnd
              ) else {
            throw CalendarImportServiceError.invalidCalendarFetchRange
        }
        return try CalendarEventDateRange(start: start, end: exclusiveEnd)
    }
}
