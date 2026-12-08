import Foundation

/// The period of a review as one short line, built from the review's own interval so it
/// names exactly the days that were counted. A week from the user's calendar would start
/// on Sunday in Korea, while a review week starts on Monday.
enum ReviewPeriodLabel {
    static let inProgressSuffix = " · 진행 중"

    /// A week as its days: "11월 9일–15일", "10월 27일–11월 2일", or "11월 9일" for one day. The
    /// others by name: "2026년 11월", "2026년 4분기", "2026년 상반기" or "2026년 하반기", and
    /// "2026년". The current period adds " · 진행 중".
    static func text(
        for period: DateInterval,
        selection: ReviewPeriodSelection,
        calendar: Calendar
    ) -> String {
        // A calendar period is named from the year and the month it starts in.
        let start = calendar.dateComponents([.year, .month], from: period.start)
        let startYear = start.year ?? 0
        let startMonth = start.month ?? 1
        let text: String
        switch selection.unit {
        case .week: text = days(of: period, calendar: calendar)
        case .month: text = "\(startYear)년 \(startMonth)월"
        case .quarter: text = "\(startYear)년 \((startMonth - 1) / 3 + 1)분기"
        case .half: text = "\(startYear)년 \(startMonth <= 6 ? "상반기" : "하반기")"
        case .year: text = "\(startYear)년"
        }
        return selection.isCurrentPeriod ? text + inProgressSuffix : text
    }

    private static func days(of period: DateInterval, calendar: Calendar) -> String {
        let first = calendar.dateComponents([.year, .month, .day], from: period.start)
        // The interval ends at its last instant, so its last day is the one just before.
        let lastInstant = period.end > period.start
            ? period.end.addingTimeInterval(-1)
            : period.end
        let last = calendar.dateComponents([.year, .month, .day], from: lastInstant)

        var text = "\(month(first))월 \(day(first))일"
        if first.year != last.year || first.month != last.month {
            text += "–\(month(last))월 \(day(last))일"
        } else if first.day != last.day {
            text += "–\(day(last))일"
        }
        return text
    }

    private static func month(_ components: DateComponents) -> Int { components.month ?? 0 }
    private static func day(_ components: DateComponents) -> Int { components.day ?? 0 }
}

extension ReviewPeriodUnit {
    /// The name on the selector.
    var title: String {
        switch self {
        case .week: "주"
        case .month: "월"
        case .quarter: "분기"
        case .half: "반기"
        case .year: "년"
        }
    }

    /// What VoiceOver says for the arrow back.
    var previousLabel: String {
        switch self {
        case .week: "이전 주"
        case .month: "이전 달"
        case .quarter: "이전 분기"
        case .half: "이전 반기"
        case .year: "이전 해"
        }
    }

    /// What VoiceOver says for the arrow forward.
    var nextLabel: String {
        switch self {
        case .week: "다음 주"
        case .month: "다음 달"
        case .quarter: "다음 분기"
        case .half: "다음 반기"
        case .year: "다음 해"
        }
    }
}

/// A block's planned interval as one line, in Korean on a 24-hour clock whatever the language of the
/// device: "11월 13일 목 09:00–10:00", and "11월 13일 목 23:00–11월 14일 금 01:00" past midnight.
/// It is built from the calendar's components instead of a formatter, so the device's locale and
/// 12-hour setting cannot change it.
enum ReviewIntervalLabel {
    private static let weekdays = ["일", "월", "화", "수", "목", "금", "토"]

    static func text(for interval: DateInterval, calendar: Calendar) -> String {
        let start = parts(of: interval.start, in: calendar)
        let end = parts(of: interval.end, in: calendar)
        let endsSameDay = start.year == end.year && start.month == end.month && start.day == end.day
        let endText = endsSameDay ? clock(end) : "\(date(end)) \(clock(end))"
        return "\(date(start)) \(clock(start))–\(endText)"
    }

    private static func parts(of instant: Date, in calendar: Calendar) -> DateComponents {
        calendar.dateComponents([.year, .month, .day, .weekday, .hour, .minute], from: instant)
    }

    /// "11월 13일 목". Weekday 1 is Sunday in every calendar.
    private static func date(_ parts: DateComponents) -> String {
        let weekday = weekdays[((parts.weekday ?? 1) - 1) % weekdays.count]
        return "\(parts.month ?? 0)월 \(parts.day ?? 0)일 \(weekday)"
    }

    private static func clock(_ parts: DateComponents) -> String {
        String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}
