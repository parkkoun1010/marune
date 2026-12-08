import Foundation

/// Names shown when a direct schedule or a time change overlaps the life frame.
enum DirectScheduleConflictText {
    static func lifeFrameTitle(
        _ frame: RecurringPatternConstraint,
        labels: [UUID: String]
    ) -> String {
        let label = labels[frame.patternID] ?? "보호 일정"
        let name: String = switch frame.constraintKind {
        case .travelBefore, .travelAfter: "\(label) 이동"
        case .fixed, .flexibleProtected: label
        }
        let start = ScheduleCalendarPresentationText.time(frame.interval.start, calendar: .current)
        let end = ScheduleCalendarPresentationText.time(frame.interval.end, calendar: .current)
        return "\(name) \(start)–\(end)"
    }
}
