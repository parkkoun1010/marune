import Foundation

/// A block as alerts read it.
struct ScheduleAlertBlock: Equatable, Sendable {
    let id: UUID
    let title: String
    let location: String?
    let kind: ScheduledBlockKind
    let approvalSource: ScheduleApprovalSource
    let planState: ScheduledPlanState
    let plannedStart: Date
    let isAllDay: Bool
    let allDayStartDateKey: String?
    let allDayEndDateKey: String?
    /// Whether a record of it stands. One taken back does not count.
    let hasRecord: Bool
}

/// One alert: what iOS shows, and when.
struct ScheduleAlert: Equatable, Sendable {
    let identifier: String
    let fireDate: Date
    let title: String
    let body: String
}

/// Decides which alerts to set (2026-12-03). Pure: the same blocks, choices, time, and calendar always
/// give the same alerts.
enum ScheduleAlertPlanner {
    /// iOS keeps this many pending requests of an app.
    static let limit = 64

    private static let identifierPrefix = "marune.scheduleAlert."

    /// From the block alone, so an alert set again takes the place of the one before.
    static func identifier(forBlockID id: UUID) -> String { identifierPrefix + id.uuidString }

    static func isMarunes(_ identifier: String) -> Bool { identifier.hasPrefix(identifierPrefix) }

    /// The alerts still to come, the nearest first, at most `limit`.
    static func alerts(
        for blocks: [ScheduleAlertBlock],
        choices: ScheduleAlertChoices,
        now: Date,
        calendar: Calendar
    ) -> [ScheduleAlert] {
        // Dates and times are read in the Gregorian calendar, as 메모 dates are stored, in the zone of
        // where the user is.
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        return blocks
            .compactMap { block in
                fireDate(of: block, choices: choices, calendar: local)
                    .map { (block: block, date: $0, identifier: identifier(forBlockID: block.id)) }
            }
            .filter { $0.date > now }
            .sorted { ($0.date, $0.identifier) < ($1.date, $1.identifier) }
            .prefix(limit)
            .map {
                ScheduleAlert(
                    identifier: $0.identifier,
                    fireDate: $0.date,
                    title: $0.block.title,
                    body: body(of: $0.block, calendar: local)
                )
            }
    }

    private enum Kind {
        case schedule
        case work
        case memo
    }

    /// The choice a block follows, on the terms the calendar names its kind
    /// (`ScheduleCalendarBlockPresentation.category`). A 보호 일정 follows none.
    private static func kind(of block: ScheduleAlertBlock) -> Kind? {
        if block.isAllDay { return .memo }
        if block.approvalSource == .calendarImport { return .schedule }
        switch block.kind {
        case .appleFixed, .maruneFixed:
            return .schedule
        case .projectStepWork:
            return block.approvalSource == .directUser ? .schedule : .work
        case .flexibleWork, .routineOccurrence:
            return .work
        case .sleep, .meal, .transit, .lifeMaintenance, .recovery, .intentionalBuffer:
            return nil
        }
    }

    private static func fireDate(
        of block: ScheduleAlertBlock,
        choices: ScheduleAlertChoices,
        calendar: Calendar
    ) -> Date? {
        guard block.planState == .planned, !block.hasRecord, let kind = kind(of: block) else { return nil }
        switch kind {
        case .schedule:
            return choices.schedule.minutes.map { block.plannedStart.addingTimeInterval(-Double($0 * 60)) }
        case .work:
            return choices.work.minutes.map { block.plannedStart.addingTimeInterval(-Double($0 * 60)) }
        case .memo:
            guard let daysBefore = choices.memo.daysBefore, let dates = memoDates(of: block) else { return nil }
            let first = dates.first.adding(days: -daysBefore)
            return calendar.date(from: DateComponents(
                year: first.year, month: first.month, day: first.day, hour: ScheduleAlertMemoTime.hour
            ))
        }
    }

    /// A 메모 is its dates wherever the user is, so they are read and not its instants.
    private static func memoDates(of block: ScheduleAlertBlock) -> MemoDates? {
        guard let first = block.allDayStartDateKey.flatMap(ScheduleCalendarDateKey.init(canonicalValue:)),
              let end = block.allDayEndDateKey.flatMap(ScheduleCalendarDateKey.init(canonicalValue:)) else {
            return nil
        }
        return MemoDates(first: first, end: end)
    }

    private static func body(of block: ScheduleAlertBlock, calendar: Calendar) -> String {
        if let dates = memoDates(of: block) {
            let first = "\(dates.first.month)월 \(dates.first.day)일"
            return dates.dayCount == 1 ? first : "\(first)부터 \(dates.last.month)월 \(dates.last.day)일까지"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "a h:mm"
        let place = (block.location ?? "")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return (["\(formatter.string(from: block.plannedStart)) 시작"] + place).joined(separator: ", ")
    }
}
