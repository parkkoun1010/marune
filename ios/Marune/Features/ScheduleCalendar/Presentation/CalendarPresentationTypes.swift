import Foundation

enum ScheduleCalendarMode: String, CaseIterable, Identifiable, Sendable {
    case day
    case week
    case month
    case year

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day: "일"
        case .week: "주"
        case .month: "월"
        case .year: "년"
        }
    }
}

/// A month of 년: its days in the month view's weeks, blank before the 1st and after the last
/// day, as Apple Calendar draws a year (박건, 2026-11-30).
struct YearCalendarMonth: Identifiable, Equatable, Sendable {
    let start: Date
    let number: Int
    let weeks: [[Int?]]
    /// Today's day, in the month that holds today.
    let todayDay: Int?

    var id: Int { number }

    static func year(
        of date: Date,
        today: Date,
        context: ScheduleCalendarContext
    ) -> [Self] {
        let calendar = context.calendar
        let yearStart = calendar.dateInterval(of: .year, for: date)?.start ?? date
        let todayKey = ScheduleCalendarDateKey(date: today, calendar: calendar)
        return (0..<12).map { offset in
            let start = context.addingMonths(offset, to: yearStart)
            let key = ScheduleCalendarDateKey(date: start, calendar: calendar)
            let days = context.dates(in: context.monthGridInterval(containing: start)).map { day -> Int? in
                calendar.isDate(day, equalTo: start, toGranularity: .month)
                    ? calendar.component(.day, from: day)
                    : nil
            }
            return Self(
                start: start,
                number: key.month,
                weeks: stride(from: 0, to: days.count, by: 7).map {
                    Array(days[$0..<min($0 + 7, days.count)])
                },
                todayDay: todayKey.year == key.year && todayKey.month == key.month ? todayKey.day : nil
            )
        }
    }
}

struct ScheduleCalendarDateKey: Hashable, Comparable, Identifiable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    var id: String { canonicalValue }

    var canonicalValue: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    init(date: Date, calendar: Calendar) {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        year = components.year ?? 1970
        month = components.month ?? 1
        day = components.day ?? 1
    }

    init?(canonicalValue: String) {
        let parts = canonicalValue.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        var validator = Calendar(identifier: .gregorian)
        validator.locale = Locale(identifier: "en_US_POSIX")
        validator.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = validator.date(from: components) else {
            return nil
        }
        let resolved = validator.dateComponents([.year, .month, .day], from: date)
        guard resolved.year == year,
              resolved.month == month,
              resolved.day == day else {
            return nil
        }
        self.year = year
        self.month = month
        self.day = day
    }

    func date(in calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.year != rhs.year { return lhs.year < rhs.year }
        if lhs.month != rhs.month { return lhs.month < rhs.month }
        return lhs.day < rhs.day
    }
}

struct ScheduleCalendarContext: Sendable {
    static let rollingWeekRadius = 2
    static let dayPagingRadius = 2
    static let monthPagingRadius = 2

    let calendar: Calendar

    init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    func dayInterval(containing date: Date) -> DateInterval {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return DateInterval(start: start, end: end)
    }

    func weekInterval(containing date: Date) -> DateInterval {
        MaruneWeekSemantics.interval(containing: date, calendar: calendar)
    }

    func rollingWeekInterval(
        containing date: Date,
        radius: Int = Self.rollingWeekRadius
    ) -> DateInterval {
        let center = weekInterval(containing: date)
        let boundedRadius = max(radius, 0)
        let start = addingWeeks(-boundedRadius, to: center.start)
        let end = addingWeeks(boundedRadius + 1, to: center.start)
        return DateInterval(start: start, end: end)
    }

    func monthInterval(containing date: Date) -> DateInterval {
        calendar.dateInterval(of: .month, for: date)
            ?? dayInterval(containing: date)
    }

    func monthGridInterval(containing date: Date) -> DateInterval {
        let month = monthInterval(containing: date)
        let lastDay = calendar.date(byAdding: .day, value: -1, to: month.end)
            ?? month.start
        return DateInterval(
            start: weekInterval(containing: month.start).start,
            end: weekInterval(containing: lastDay).end
        )
    }

    func monthAnchor(containing date: Date) -> Date {
        monthInterval(containing: date).start
    }

    func dayPageDates(
        containing date: Date,
        radius: Int = Self.dayPagingRadius
    ) -> [Date] {
        let boundedRadius = max(radius, 0)
        return (-boundedRadius ... boundedRadius).map {
            adding(.day, value: $0, to: date)
        }
    }

    func monthPageDates(
        containing date: Date,
        radius: Int = Self.monthPagingRadius
    ) -> [Date] {
        let anchor = monthAnchor(containing: date)
        let boundedRadius = max(radius, 0)
        return (-boundedRadius ... boundedRadius).map {
            monthAnchor(containing: addingMonths($0, to: anchor))
        }
    }

    func dayPagingInterval(containing date: Date) -> DateInterval {
        let pages = dayPageDates(containing: date)
        guard let first = pages.first, let last = pages.last else {
            return dayInterval(containing: date)
        }
        return DateInterval(
            start: dayInterval(containing: first).start,
            end: dayInterval(containing: last).end
        )
    }

    func monthPagingInterval(containing date: Date) -> DateInterval {
        let pages = monthPageDates(containing: date)
        guard let first = pages.first, let last = pages.last else {
            return monthGridInterval(containing: date)
        }
        return DateInterval(
            start: monthGridInterval(containing: first).start,
            end: monthGridInterval(containing: last).end
        )
    }

    func adding(_ component: Calendar.Component, value: Int, to date: Date) -> Date {
        calendar.date(byAdding: component, value: value, to: date) ?? date
    }

    func addingWeeks(_ value: Int, to date: Date) -> Date {
        adding(.day, value: value * 7, to: date)
    }

    func addingMonths(_ value: Int, to date: Date) -> Date {
        adding(.month, value: value, to: date)
    }

    func dates(in interval: DateInterval) -> [Date] {
        var dates: [Date] = []
        var cursor = calendar.startOfDay(for: interval.start)
        while cursor < interval.end {
            dates.append(cursor)
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor),
                  next > cursor else {
                break
            }
            cursor = next
        }
        return dates
    }

    func isToday(_ date: Date, now: Date) -> Bool {
        calendar.isDate(date, inSameDayAs: now)
    }
}

enum MaruneWeekSemantics {
    static let mondayWeekday = 2

    static func interval(containing date: Date, calendar: Calendar) -> DateInterval {
        let selectedDayStart = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: selectedDayStart)
        let daysSinceMonday = (weekday - mondayWeekday + 7) % 7
        let monday = calendar.date(
            byAdding: .day,
            value: -daysSinceMonday,
            to: selectedDayStart
        ) ?? selectedDayStart
        let nextMonday = calendar.date(byAdding: .day, value: 7, to: monday)
            ?? selectedDayStart
        return DateInterval(start: monday, end: nextMonday)
    }
}

enum ScheduleCalendarOrigin: String, Sendable {
    case apple
    case direct
    case routine
    case project
    case life
    case recovery
}

/// What a block is, for drawing and naming it. Its fill strength, border, and icon say what kind
/// it is; its 카테고리's color, when it has one, says which 카테고리 (2026-11-20).
enum ScheduleCalendarBlockCategory: String, CaseIterable, Sendable {
    case lifeFrame
    case fixedEvent
    case external
    case memo
    case routine
    case projectTask
    case standaloneTask

    var label: String {
        switch self {
        case .lifeFrame: "보호 일정"
        case .fixedEvent: "일정"
        case .external: "Apple 일정"
        case .memo: "메모"
        case .routine: "루틴"
        case .projectTask: "프로젝트 할 일"
        case .standaloneTask: "할 일"
        }
    }

    /// The icon Now shows before a block's time. Only the types whose fill is not enough on its
    /// own carry one. A 메모 has the icon of its pill in 일.
    var systemImage: String? {
        switch self {
        case .fixedEvent: "pin"
        case .external: "calendar"
        case .memo: "note.text"
        case .routine: "arrow.triangle.2.circlepath"
        case .lifeFrame, .projectTask, .standaloneTask: nil
        }
    }

    /// The icon before a block's title on the timeline: Now's icon, and for 보호 일정 the shield of
    /// 관리 › 보호 일정, in place of the hatching (2026-11-20).
    var timelineSystemImage: String? {
        self == .lifeFrame ? "shield" : systemImage
    }
}

enum ScheduleCalendarExecutionStatus: String, Sendable {
    case none
    case inProgress
    case completed
    case partial
    case notDone

    init(record: ExecutionRecordSnapshot?) {
        guard let record else {
            self = .none
            return
        }
        switch record.executionState {
        case .inProgress: self = .inProgress
        case .completed: self = .completed
        case .partial: self = .partial
        case .notDone: self = .notDone
        }
    }

    var label: String {
        switch self {
        case .none: "기록 없음"
        case .inProgress: "진행 중"
        case .completed: "완료"
        case .partial: "일부"
        case .notDone: "못 함"
        }
    }

    var systemImage: String {
        switch self {
        case .none: "circle"
        case .inProgress: "play.circle.fill"
        case .completed: "checkmark.circle.fill"
        case .partial: "circle.lefthalf.filled"
        case .notDone: "xmark.circle"
        }
    }
}

struct ScheduleCalendarBlockPresentation: Identifiable, Equatable, Sendable {
    let block: ScheduleBlockSnapshot
    let execution: ExecutionRecordSnapshot?
    /// The color of the block's 카테고리, or nil when it has none, or one that is archived or
    /// unknown, or one with no color (2026-11-21).
    var categoryColor: LifeAreaColor? = nil
    /// The icon of the block's 카테고리 on the same terms, for the tile in its detail (2026-11-27).
    var categorySymbolName: String? = nil

    var id: UUID { block.id }

    var executionStatus: ScheduleCalendarExecutionStatus {
        ScheduleCalendarExecutionStatus(record: execution)
    }

    var origin: ScheduleCalendarOrigin {
        if block.kind == .appleFixed || block.approvalSource == .calendarImport {
            return .apple
        }
        switch block.kind {
        case .routineOccurrence:
            return .routine
        case .projectStepWork, .flexibleWork:
            return .project
        case .recovery, .intentionalBuffer:
            return .recovery
        case .sleep, .meal, .transit, .lifeMaintenance:
            return .life
        case .appleFixed:
            return .apple
        case .maruneFixed:
            return .direct
        }
    }

    var category: ScheduleCalendarBlockCategory {
        // A 메모 is a 메모 whatever its kind, one imported before 2026-12-01 too.
        if isMemo {
            return .memo
        }
        if block.kind == .appleFixed || block.approvalSource == .calendarImport {
            return .external
        }
        switch block.kind {
        case .sleep, .meal, .transit, .lifeMaintenance, .recovery, .intentionalBuffer:
            return .lifeFrame
        case .routineOccurrence:
            return .routine
        case .maruneFixed:
            return .fixedEvent
        case .projectStepWork where block.approvalSource == .directUser:
            // A schedule the user placed directly. A Marune plan the user moved keeps its own source
            // (step 2 S3), so it stays a 할 일.
            return .fixedEvent
        case .projectStepWork, .flexibleWork:
            return block.projectWorkBlock?.projectIDSnapshot == nil
                ? .standaloneTask
                : .projectTask
        case .appleFixed:
            return .external
        }
    }
}

/// Recurring Reality such as sleep or a class. It is context on the timeline:
/// it is not a scheduled block, so nothing selects or moves it there. A tap on its row in 일
/// opens the 보호 일정 editor of 관리 (박건, 2026-12-01).
struct ScheduleCalendarRecurringItem: Identifiable, Equatable, Sendable {
    let patternID: UUID
    let title: String
    let interval: DateInterval
    /// The item's 카테고리 (2026-11-20), and the color it draws with (2026-11-21).
    var lifeAreaID: UUID? = nil
    var categoryColor: LifeAreaColor? = nil

    var id: String {
        "\(patternID.uuidString)-\(interval.start.timeIntervalSinceReferenceDate)"
    }
}

struct ScheduleCalendarDayPresentation: Identifiable, Equatable, Sendable {
    let date: Date
    let dateKey: ScheduleCalendarDateKey
    let timedBlocks: [ScheduleCalendarBlockPresentation]
    let allDayBlocks: [ScheduleCalendarBlockPresentation]
    var recurringItems: [ScheduleCalendarRecurringItem] = []

    var id: ScheduleCalendarDateKey { dateKey }
    var isEmpty: Bool { timedBlocks.isEmpty && allDayBlocks.isEmpty }
    var showsEmptyTimelineMessage: Bool { timedBlocks.isEmpty && recurringItems.isEmpty }
}

struct ScheduleCalendarPresentation: Equatable, Sendable {
    let range: DateInterval
    let days: [ScheduleCalendarDayPresentation]

    var blockCount: Int {
        days.reduce(into: 0) { count, day in
            count += day.timedBlocks.count + day.allDayBlocks.count
        }
    }
}

struct ScheduleMonthDaySummary: Equatable, Sendable {
    let dateSemanticCount: Int

    var totalCount: Int { dateSemanticCount }

    init(day: ScheduleCalendarDayPresentation) {
        dateSemanticCount = day.allDayBlocks.filter {
            ScheduleDateSemanticClassifier.isDateSemantic($0.block)
        }.count
    }
}

enum ScheduleCalendarPresentationText {
    static func dateTitle(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy년 M월 d일"
        return formatter.string(from: date)
    }

    /// The 일 view's header, with the weekday (2026-11-23). Memo dates, the block detail, and the
    /// accessibility labels of day columns keep `dateTitle`.
    static func dayTitle(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy년 M월 d일 EEEE"
        return formatter.string(from: date)
    }

    static func weekTitle(_ interval: DateInterval, calendar: Calendar) -> String {
        let end = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        let startText = shortDate(interval.start, calendar: calendar)
        let endText = shortDate(end, calendar: calendar)
        return "\(startText) – \(endText)"
    }

    static func monthTitle(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy년 M월"
        return formatter.string(from: date)
    }

    static func dayHeader(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "E d"
        return formatter.string(from: date)
    }

    static func time(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// For a block with a time. A 메모 has none, so the calendar's views never ask for one; an all-day
    /// block still reads 종일 here for the Today screen, which only a debug fixture shows.
    static func timeRange(_ block: ScheduleBlockSnapshot, calendar: Calendar) -> String {
        if block.isAllDay { return "종일" }
        return "\(time(block.plannedStart, calendar: calendar))–\(time(block.plannedEnd, calendar: calendar))"
    }

    static func constraint(_ value: ScheduleConstraint) -> String {
        switch value {
        case .hard: "고정"
        case .protected: "보호"
        case .flexible: "유동"
        }
    }

    static func kind(_ value: ScheduledBlockKind) -> String {
        switch value {
        case .appleFixed: "Apple 일정"
        case .maruneFixed: "일정"
        case .flexibleWork: "할 일"
        case .routineOccurrence: "루틴"
        case .projectStepWork: "프로젝트 할 일"
        case .sleep: "수면"
        case .meal: "식사"
        case .transit: "이동"
        case .lifeMaintenance: "생활"
        case .recovery: "회복"
        case .intentionalBuffer: "여유"
        }
    }

    static func accessibilityLabel(
        _ item: ScheduleCalendarBlockPresentation,
        calendar: Calendar
    ) -> String {
        // A 메모 says it is one and which dates it covers where a block with a time says its time and
        // its kind.
        let when: [String?] = item.isMemo
            ? [item.category.label, memoSpokenDates(item, calendar: calendar)]
            : [timeRange(item.block, calendar: calendar), item.category.label]
        return ([item.block.title] + when + [
            constraint(item.block.constraint),
            item.executionStatus.label,
            item.block.location,
        ])
        .compactMap { value in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        .joined(separator: ", ")
    }

    static func shortDate(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "M월 d일"
        return formatter.string(from: date)
    }
}
