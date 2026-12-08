import Foundation

enum RoutinePlanningHorizonRole: String, Codable, Equatable, Sendable {
    case currentWeekDue
    case futureWeekVisible
}

struct RoutineWeekIdentity: Codable, Equatable, Hashable, Comparable, Sendable {
    static let version = "routine-week-v1"

    let version: String
    let localMondayDateKey: PlanningLocalDateKey
    let timeZoneIdentifier: String
    let calendarIdentifier: String

    init(weekStart: Date, calendar: Calendar) {
        version = Self.version
        localMondayDateKey = PlanningLocalDateKey(date: weekStart, calendar: calendar)
        timeZoneIdentifier = calendar.timeZone.identifier
        calendarIdentifier = String(describing: calendar.identifier)
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.localMondayDateKey != rhs.localMondayDateKey {
            return lhs.localMondayDateKey < rhs.localMondayDateKey
        }
        if lhs.timeZoneIdentifier != rhs.timeZoneIdentifier {
            return lhs.timeZoneIdentifier < rhs.timeZoneIdentifier
        }
        if lhs.calendarIdentifier != rhs.calendarIdentifier {
            return lhs.calendarIdentifier < rhs.calendarIdentifier
        }
        return lhs.version < rhs.version
    }
}

struct RoutineTouchedWeek: Equatable, Sendable {
    let identity: RoutineWeekIdentity
    let interval: PlanningTimeInterval
    let concreteVisibleInterval: PlanningTimeInterval
    let horizonRole: RoutinePlanningHorizonRole
}
