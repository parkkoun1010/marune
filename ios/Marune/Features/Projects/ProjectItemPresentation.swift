import Foundation

/// How one of a project's items reads in the project's detail: an 일정 that `+` › 일정 made, with
/// its date and time, or a 할 일.
struct ProjectItemPresentation: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case scheduleEntry
        case task
    }

    let kind: Kind
    /// "11월 25일 14:00–15:00" for an 일정 that has a planned block. Nil for a 할 일.
    let timeText: String?
    /// "11월 21일" for an item that has been finished, the day it was set to 완료, and "2027년 1월
    /// 5일" when that is not this year. Nil for any other item.
    let completedDateText: String?

    /// "일정" or "할 일", the word in front of the row's other details.
    var kindName: String {
        kind == .scheduleEntry ? "일정" : "할 일"
    }

    /// The item's status as its row writes it: "11월 21일 완료" for a finished item, so that its date
    /// is part of the word, and the status's own word for any other.
    func statusText(for status: WorkItemStatus) -> String {
        guard status == .completed, let completedDateText else { return status.koreanName }
        return "\(completedDateText) 완료"
    }

    init(item: ProjectStep, now: Date, calendar: Calendar) {
        completedDateText = item.completedAt.map {
            ReflectDateText.date(
                $0, calendar: calendar, referenceYear: calendar.component(.year, from: now)
            )
        }
        if item.isScheduleEntry {
            kind = .scheduleEntry
            timeText = item.plannedInterval.map {
                Self.timeText($0, now: now, calendar: calendar)
            }
        } else {
            kind = .task
            timeText = nil
        }
    }

    init(kind: Kind, timeText: String?, completedDateText: String? = nil) {
        self.kind = kind
        self.timeText = timeText
        self.completedDateText = completedDateText
    }

    /// The date and time on a 24-hour clock, "11월 25일 14:00–15:00". The end repeats its date only
    /// when it falls on another day, and a year is written only when it is not this year's.
    static func timeText(_ interval: DateInterval, now: Date, calendar: Calendar) -> String {
        let referenceYear = calendar.component(.year, from: now)
        let start = ReflectDateText.dateTime(
            interval.start, calendar: calendar, referenceYear: referenceYear
        )
        guard !calendar.isDate(interval.start, inSameDayAs: interval.end) else {
            let end = calendar.dateComponents([.hour, .minute], from: interval.end)
            return start + "–" + ReflectDateText.clock(hour: end.hour ?? 0, minute: end.minute ?? 0)
        }
        let end = ReflectDateText.dateTime(
            interval.end, calendar: calendar, referenceYear: referenceYear
        )
        return start + "–" + end
    }
}
