import Foundation
import Testing
@testable import Marune

struct ReplanSearchStabilityTests {
    private let now = ReplanSearchTestSupport.now

    @Test("Benefit-equivalent one long move beats two short moves")
    func countBeforeDistance() throws {
        let one = try ReplanStabilityCost.calculate(cohort: [
            placement(1, originalMinutes: 0, proposedMinutes: 480),
        ])
        let two = try ReplanStabilityCost.calculate(cohort: [
            placement(1, originalMinutes: 0, proposedMinutes: 10),
            placement(2, originalMinutes: 60, proposedMinutes: 70),
        ])
        #expect(one < two)
    }

    @Test("Equal move count prefers smaller total elapsed displacement")
    func displacementAfterCount() throws {
        let short = try ReplanStabilityCost.calculate(cohort: [
            placement(1, originalMinutes: 0, proposedMinutes: 10),
            placement(2, originalMinutes: 60, proposedMinutes: 70),
        ])
        let long = try ReplanStabilityCost.calculate(cohort: [
            placement(1, originalMinutes: 0, proposedMinutes: 30),
            placement(2, originalMinutes: 60, proposedMinutes: 120),
        ])
        #expect(short < long)
    }

    @Test("Equal count and distance prefers fewer relative-order inversions")
    func inversionTieBreak() throws {
        let stableOrder = try ReplanStabilityCost.calculate(cohort: [
            placement(1, originalMinutes: 0, proposedMinutes: 45),
            placement(2, originalMinutes: 60, proposedMinutes: 105),
        ])
        let inverted = try ReplanStabilityCost.calculate(cohort: [
            placement(1, originalMinutes: 0, proposedMinutes: 75),
            placement(2, originalMinutes: 60, proposedMinutes: 45),
        ])
        #expect(stableOrder.movedBlockCount == inverted.movedBlockCount)
        #expect(stableOrder.totalAbsoluteStartDisplacementSeconds
            == inverted.totalAbsoluteStartDisplacementSeconds)
        #expect(stableOrder.relativeOrderInversionCount < inverted.relativeOrderInversionCount)
        #expect(stableOrder < inverted)
    }

    @Test("Canonical signature is the final deterministic tie-break")
    func canonicalTieBreak() throws {
        let first = try ReplanStabilityCost.calculate(cohort: [
            placement(1, originalMinutes: 0, proposedMinutes: 30),
        ])
        let second = try ReplanStabilityCost.calculate(cohort: [
            placement(2, originalMinutes: 0, proposedMinutes: 30),
        ])
        #expect(first.movedBlockCount == second.movedBlockCount)
        #expect(first.totalAbsoluteStartDisplacementSeconds
            == second.totalAbsoluteStartDisplacementSeconds)
        #expect(first.relativeOrderInversionCount == second.relativeOrderInversionCount)
        #expect(first.canonicalMoveSignature != second.canonicalMoveSignature)
        #expect((first < second) != (second < first))
    }

    private func placement(
        _ value: Int,
        originalMinutes: Int,
        proposedMinutes: Int
    ) throws -> ReplanCohortPlacement {
        ReplanCohortPlacement(
            blockID: ReplanSearchTestSupport.id(value, prefix: "ec"),
            originalInterval: try interval(startMinutes: originalMinutes),
            proposedInterval: try interval(startMinutes: proposedMinutes)
        )
    }

    private func interval(startMinutes: Int) throws -> PlanningTimeInterval {
        try PlanningTimeInterval(
            start: ReplanSearchTestSupport.date(now, minutes: startMinutes),
            end: ReplanSearchTestSupport.date(now, minutes: startMinutes + 30)
        )
    }
}
