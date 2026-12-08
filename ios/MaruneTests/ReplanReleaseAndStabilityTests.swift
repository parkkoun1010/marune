import Foundation
import Testing
@testable import Marune

struct ReplanReleaseAndStabilityTests {
    @Test("Stability cost is lexicographic with moved count first and no hard cap")
    func lexicographicCost() throws {
        let now = ReplanTestSupport.now
        let first = UUID(uuidString: "b1000000-0000-0000-0000-000000000001")!
        let second = UUID(uuidString: "b1000000-0000-0000-0000-000000000002")!
        let firstOriginal = try ReplanTestSupport.interval(now, minutes: 30)
        let secondOriginal = try ReplanTestSupport.interval(now.addingTimeInterval(3_600), minutes: 30)
        let unchanged = try ReplanStabilityCost.calculate(cohort: [
            ReplanCohortPlacement(
                blockID: first,
                originalInterval: firstOriginal,
                proposedInterval: firstOriginal
            ),
            ReplanCohortPlacement(
                blockID: second,
                originalInterval: secondOriginal,
                proposedInterval: secondOriginal
            ),
        ])
        let oneMove = try ReplanStabilityCost.calculate(cohort: [
            ReplanCohortPlacement(
                blockID: first,
                originalInterval: firstOriginal,
                proposedInterval: try ReplanTestSupport.interval(
                    now.addingTimeInterval(600),
                    minutes: 30
                )
            ),
            ReplanCohortPlacement(
                blockID: second,
                originalInterval: secondOriginal,
                proposedInterval: secondOriginal
            ),
        ])
        let twoMoves = try ReplanStabilityCost.calculate(cohort: [
            ReplanCohortPlacement(
                blockID: first,
                originalInterval: firstOriginal,
                proposedInterval: try ReplanTestSupport.interval(
                    now.addingTimeInterval(60),
                    minutes: 30
                )
            ),
            ReplanCohortPlacement(
                blockID: second,
                originalInterval: secondOriginal,
                proposedInterval: try ReplanTestSupport.interval(
                    now.addingTimeInterval(3_660),
                    minutes: 30
                )
            ),
        ])
        #expect(unchanged < oneMove)
        #expect(oneMove < twoMoves)
        #expect(twoMoves.movedBlockCount == 2)
        #expect(oneMove.totalAbsoluteStartDisplacementSeconds == 600)

        let many = try (0..<20).map { index in
            let original = try ReplanTestSupport.interval(
                now.addingTimeInterval(TimeInterval(index * 3_600)),
                minutes: 30
            )
            return ReplanCohortPlacement(
                blockID: UUID(uuidString: String(
                    format: "b2000000-0000-0000-0000-%012d",
                    index
                ))!,
                originalInterval: original,
                proposedInterval: try ReplanTestSupport.interval(
                    original.start.addingTimeInterval(60),
                    minutes: 30
                )
            )
        }
        #expect(try ReplanStabilityCost.calculate(cohort: many).movedBlockCount == 20)
    }

    @Test("Relative ordering, canonical signature, DST distance, and permutation are deterministic")
    func deterministicCost() throws {
        let calendar = PlanningTestSupport.calendar("America/New_York")
        let first = UUID(uuidString: "b3000000-0000-0000-0000-000000000001")!
        let second = UUID(uuidString: "b3000000-0000-0000-0000-000000000002")!
        let beforeDST = PlanningTestSupport.date(
            year: 2026,
            month: 3,
            day: 8,
            hour: 1,
            timeZone: calendar.timeZone.identifier
        )
        let afterDST = calendar.date(byAdding: .hour, value: 2, to: beforeDST)!
        let values = [
            ReplanCohortPlacement(
                blockID: first,
                originalInterval: try ReplanTestSupport.interval(beforeDST, minutes: 30),
                proposedInterval: try ReplanTestSupport.interval(afterDST, minutes: 30)
            ),
            ReplanCohortPlacement(
                blockID: second,
                originalInterval: try ReplanTestSupport.interval(
                    beforeDST.addingTimeInterval(3_600),
                    minutes: 30
                ),
                proposedInterval: try ReplanTestSupport.interval(
                    beforeDST.addingTimeInterval(-3_600),
                    minutes: 30
                )
            ),
        ]
        let lhs = try ReplanStabilityCost.calculate(cohort: values)
        let rhs = try ReplanStabilityCost.calculate(cohort: values.reversed())
        #expect(lhs == rhs)
        #expect(lhs.relativeOrderInversionCount == 1)
        #expect(lhs.totalAbsoluteStartDisplacementSeconds == 4 * 3_600)
        #expect(!lhs.canonicalMoveSignature.contains("PRIVATE"))
    }
}
