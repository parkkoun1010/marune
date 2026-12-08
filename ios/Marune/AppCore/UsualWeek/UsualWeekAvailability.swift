import Foundation

/// When a routine or a project can be done (`docs/USUAL_WEEK_PLAN.md` §1.2), stored as JSON in its
/// `availableWindowsData`. No data means 평소 칸 시간대만: the item is placed only inside the times its
/// own usual-week slots take on the same kind of day (평일 or 주말); nothing unconfirmed counts as
/// available. 언제든 is one window over every day, which the planner still keeps inside waking hours.
struct UsualWeekAvailability: Codable, Equatable, Sendable {
    struct Window: Codable, Equatable, Sendable {
        /// Sunday is bit 0 and Saturday is bit 6, as `WeekdayMask`.
        let weekdayMask: Int
        /// Minutes from midnight, `startMinute < endMinute <= 1440`.
        let startMinute: Int
        let endMinute: Int
    }

    let windows: [Window]

    static let anytime = UsualWeekAvailability(windows: [Window(weekdayMask: 0b111_1111, startMinute: 0, endMinute: 1_440)])

    var isAnytime: Bool { self == Self.anytime }

    func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }

    /// nil for no data or data this type cannot read; the integrity check refuses the latter.
    static func decoded(from data: Data?) -> UsualWeekAvailability? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(UsualWeekAvailability.self, from: data)
    }
}
