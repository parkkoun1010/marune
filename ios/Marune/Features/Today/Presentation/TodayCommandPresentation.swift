import Foundation

struct TodayCommandBlockPresentation: Identifiable, Equatable, Sendable {
    let block: ScheduleBlockSnapshot
    let execution: ExecutionRecordSnapshot?

    var id: UUID { block.id }
}

enum TodayCommandPresentationText {
    static func dateTitle(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "M월 d일 EEEE"
        return formatter.string(from: date)
    }

    static func time(_ date: Date, calendar: Calendar) -> String {
        ScheduleCalendarPresentationText.time(date, calendar: calendar)
    }
}
