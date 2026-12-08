import Foundation
@testable import Marune

enum ReplanTestSupport {
    static let now = PlanningTestSupport.date(year: 2026, month: 8, day: 12, hour: 9)
    static let detailID = UUID(uuidString: "a2000000-0000-0000-0000-000000000001")!

    static func interval(
        _ start: Date,
        minutes: Int
    ) throws -> PlanningTimeInterval {
        try PlanningTimeInterval(
            start: start,
            end: start.addingTimeInterval(TimeInterval(minutes * 60))
        )
    }
}
