import Foundation
@testable import Marune

enum ReplanSearchTestSupport {
    static let now = PlanningTestSupport.date(year: 2026, month: 8, day: 12, hour: 9)

    static func id(_ value: Int, prefix: String = "e1") -> UUID {
        UUID(uuidString: String(format: "%@000000-0000-0000-0000-%012d", prefix, value))!
    }

    static func date(_ now: Date, minutes: Int) -> Date {
        now.addingTimeInterval(TimeInterval(minutes * 60))
    }
}
