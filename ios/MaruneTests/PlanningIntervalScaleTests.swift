import Foundation
import Testing
@testable import Marune

@Suite("Phase 5B capacity determinism and scale")
struct PlanningCapacityDeterminismAndScaleTests {
    @Test("Five thousand dense raw intervals normalize deterministically")
    func fiveThousandIntervals() throws {
        let horizon = try PlanningCapacityTestSupport.interval(0, 14 * 86_400)
        let intervals = try (0..<5_000).map { index in
            try PlanningCapacityTestSupport.interval(
                Double(index * 120),
                Double(index * 120 + 3_600)
            )
        }
        let result = try PlanningIntervalNormalizer.normalize(intervals, clippedTo: horizon)
        #expect(result.count == 1)
        #expect(result.single?.start == PlanningCapacityTestSupport.now)
    }
}

private extension Array {
    var single: Element? { count == 1 ? first : nil }
}
