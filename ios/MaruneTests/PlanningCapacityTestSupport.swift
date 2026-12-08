import Foundation
@testable import Marune

enum PlanningCapacityTestSupport {
    static let now = PlanningTestSupport.date(year: 2026, month: 8, day: 10, hour: 9)

    static func interval(
        _ start: TimeInterval,
        _ end: TimeInterval,
        base: Date = now
    ) throws -> PlanningTimeInterval {
        try PlanningTimeInterval(
            start: base.addingTimeInterval(start),
            end: base.addingTimeInterval(end)
        )
    }
}
