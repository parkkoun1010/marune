import Foundation
import Testing
@testable import Marune

@Suite("Phase 5B interval normalization")
struct PlanningIntervalNormalizerTests {
    private let horizon = try! PlanningCapacityTestSupport.interval(0, 10_800)

    @Test("Empty input normalizes to empty")
    func empty() throws {
        #expect(try PlanningIntervalNormalizer.normalize([], clippedTo: horizon).isEmpty)
    }

    @Test("One interval remains unchanged")
    func one() throws {
        let value = try PlanningCapacityTestSupport.interval(60, 120)
        #expect(try PlanningIntervalNormalizer.normalize([value], clippedTo: horizon) == [value])
    }

    @Test("Unordered intervals become chronological")
    func unordered() throws {
        let first = try PlanningCapacityTestSupport.interval(60, 120)
        let second = try PlanningCapacityTestSupport.interval(180, 240)
        #expect(try PlanningIntervalNormalizer.normalize([second, first], clippedTo: horizon) == [first, second])
    }

    @Test("Overlapping intervals merge")
    func overlap() throws {
        let result = try PlanningIntervalNormalizer.normalize([
            PlanningCapacityTestSupport.interval(0, 120),
            PlanningCapacityTestSupport.interval(60, 180),
        ], clippedTo: horizon)
        #expect(result == [try PlanningCapacityTestSupport.interval(0, 180)])
    }

    @Test("Nested intervals merge")
    func nested() throws {
        let result = try PlanningIntervalNormalizer.normalize([
            PlanningCapacityTestSupport.interval(0, 300),
            PlanningCapacityTestSupport.interval(60, 120),
        ], clippedTo: horizon)
        #expect(result == [try PlanningCapacityTestSupport.interval(0, 300)])
    }

    @Test("Touching occupied intervals merge")
    func touching() throws {
        let result = try PlanningIntervalNormalizer.normalize([
            PlanningCapacityTestSupport.interval(0, 60),
            PlanningCapacityTestSupport.interval(60, 120),
        ], clippedTo: horizon)
        #expect(result == [try PlanningCapacityTestSupport.interval(0, 120)])
    }

    @Test("One-second gap remains free")
    func oneSecondGap() throws {
        let result = try PlanningIntervalNormalizer.normalize([
            PlanningCapacityTestSupport.interval(0, 60),
            PlanningCapacityTestSupport.interval(61, 120),
        ], clippedTo: horizon)
        #expect(result.count == 2)
    }

    @Test("Left crossing interval clips to horizon")
    func clipLeft() throws {
        let value = try PlanningCapacityTestSupport.interval(-60, 60)
        #expect(try PlanningIntervalNormalizer.normalize([value], clippedTo: horizon) == [try PlanningCapacityTestSupport.interval(0, 60)])
    }

    @Test("Right crossing interval clips to horizon")
    func clipRight() throws {
        let value = try PlanningCapacityTestSupport.interval(10_700, 11_000)
        #expect(try PlanningIntervalNormalizer.normalize([value], clippedTo: horizon) == [try PlanningCapacityTestSupport.interval(10_700, 10_800)])
    }

    @Test("Intervals outside horizon are removed")
    func outside() throws {
        let value = try PlanningCapacityTestSupport.interval(-120, -60)
        #expect(try PlanningIntervalNormalizer.normalize([value], clippedTo: horizon).isEmpty)
    }

    @Test("Reversed interval fails with typed error")
    func invalid() {
        #expect(throws: PlanningFoundationError.invalidPlanningInterval) {
            try PlanningTimeInterval(start: PlanningCapacityTestSupport.now, end: PlanningCapacityTestSupport.now)
        }
    }

    @Test("Every permutation normalizes identically")
    func deterministicPermutation() throws {
        let values = [
            try PlanningCapacityTestSupport.interval(120, 240),
            try PlanningCapacityTestSupport.interval(0, 180),
            try PlanningCapacityTestSupport.interval(400, 500),
        ]
        let expected = try PlanningIntervalNormalizer.normalize(values, clippedTo: horizon)
        #expect(try PlanningIntervalNormalizer.normalize(values.reversed(), clippedTo: horizon) == expected)
        #expect(try PlanningIntervalNormalizer.normalize([values[1], values[2], values[0]], clippedTo: horizon) == expected)
    }
}

@Suite("Phase 5B free-window subtraction")
struct PlanningFreeWindowTests {
    private let horizon = try! PlanningCapacityTestSupport.interval(0, 9 * 3_600)

    @Test("Empty occupancy yields one full free span")
    func emptyOccupancy() throws {
        #expect(try PlanningIntervalNormalizer.subtract(occupied: [], from: [horizon], within: horizon) == [horizon])
    }

    @Test("Full occupancy yields no free span")
    func full() throws {
        #expect(try PlanningIntervalNormalizer.subtract(occupied: [horizon], from: [horizon], within: horizon).isEmpty)
    }

    @Test("One blocker yields before and after windows")
    func oneBlocker() throws {
        let result = try PlanningIntervalNormalizer.subtract(
            occupied: [PlanningCapacityTestSupport.interval(3_600, 7_200)],
            from: [horizon],
            within: horizon
        )
        #expect(result == [
            try PlanningCapacityTestSupport.interval(0, 3_600),
            try PlanningCapacityTestSupport.interval(7_200, 9 * 3_600),
        ])
    }

    @Test("Multiple blockers subtract linearly")
    func multiple() throws {
        let result = try PlanningIntervalNormalizer.subtract(occupied: [
            PlanningCapacityTestSupport.interval(3_600, 7_200),
            PlanningCapacityTestSupport.interval(10_800, 14_400),
        ], from: [horizon], within: horizon)
        #expect(result.count == 3)
    }

    @Test("Touching blockers leave no artificial gap")
    func touching() throws {
        let result = try PlanningIntervalNormalizer.subtract(occupied: [
            PlanningCapacityTestSupport.interval(3_600, 7_200),
            PlanningCapacityTestSupport.interval(7_200, 10_800),
        ], from: [horizon], within: horizon)
        #expect(result.count == 2)
    }

    @Test("Cross-midnight blocker subtracts exact absolute interval")
    func crossMidnightBlocker() throws {
        let start = PlanningTestSupport.date(year: 2026, month: 8, day: 10, hour: 22)
        let end = PlanningTestSupport.date(year: 2026, month: 8, day: 11, hour: 4)
        let blockerStart = PlanningTestSupport.date(year: 2026, month: 8, day: 10, hour: 23)
        let blockerEnd = PlanningTestSupport.date(year: 2026, month: 8, day: 11, hour: 1)
        let range = try PlanningTimeInterval(start: start, end: end)
        let blocker = try PlanningTimeInterval(start: blockerStart, end: blockerEnd)
        let result = try PlanningIntervalNormalizer.subtract(occupied: [blocker], from: [range], within: range)
        #expect(result.map(\.durationMinutes) == [60, 180])
    }

    @Test("Exact horizon-boundary blockers are ignored or clipped")
    func exactBoundary() throws {
        let result = try PlanningIntervalNormalizer.subtract(occupied: [
            PlanningCapacityTestSupport.interval(-60, 0),
            PlanningCapacityTestSupport.interval(9 * 3_600, 10 * 3_600),
        ], from: [horizon], within: horizon)
        #expect(result == [horizon])
    }

    @Test("One-second free gap is preserved exactly")
    func secondGap() throws {
        let result = try PlanningIntervalNormalizer.subtract(occupied: [
            PlanningCapacityTestSupport.interval(0, 60),
            PlanningCapacityTestSupport.interval(61, 9 * 3_600),
        ], from: [horizon], within: horizon)
        #expect(result == [try PlanningCapacityTestSupport.interval(60, 61)])
        #expect(result[0].durationMinutes == 0)
    }

    @Test("Overlapping blocker kinds normalize before subtraction")
    func overlappingKinds() throws {
        let result = try PlanningIntervalNormalizer.subtract(occupied: [
            PlanningCapacityTestSupport.interval(0, 7_200),
            PlanningCapacityTestSupport.interval(3_600, 10_800),
        ], from: [horizon], within: horizon)
        #expect(result.first?.start == PlanningCapacityTestSupport.now.addingTimeInterval(10_800))
    }
}
