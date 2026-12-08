import Foundation
import Testing
@testable import Marune

struct Phase6APlanningPrimitiveAndTargetTests {
    @Test("PlanningDuration rejects negative minutes")
    func negativeDuration() {
        #expect(throws: PlanningError.invalidDuration(-1)) {
            try PlanningDuration(minutes: -1)
        }
    }

    @Test("Occurrence targets reject negative integer counts")
    func negativeOccurrences() {
        #expect(throws: TargetValidationError.negativeValue) {
            try TargetAmount.occurrences(-1)
        }
    }

    @Test("TimeSlack preserves negative shortage evidence")
    func negativeSlack() {
        let slack = TimeSlack(minutes: -45)
        #expect(slack.minutes == -45)
        #expect(slack < TimeSlack(minutes: 0))
    }

    @Test("Desired duration and occurrence targets preserve their exact kind")
    func desiredTargets() throws {
        let durationAmount = TargetAmount.duration(try duration(480))
        let occurrenceAmount = try TargetAmount.occurrences(3)
        let duration = AllocationTargetIntent.desired(durationAmount)
        let occurrences = AllocationTargetIntent.desired(occurrenceAmount)

        #expect(duration.minimum == nil)
        #expect(duration.desired == durationAmount)
        #expect(occurrences.minimum == nil)
        #expect(occurrences.desired == occurrenceAmount)
    }

    @Test("Duration and occurrence bands validate matching ordered targets")
    func validBands() throws {
        let durationMinimum = TargetAmount.duration(try duration(120))
        let durationDesired = TargetAmount.duration(try duration(300))
        let occurrenceMinimum = try TargetAmount.occurrences(2)
        let occurrenceDesired = try TargetAmount.occurrences(4)
        let durationBand = AllocationTargetIntent.band(try AllocationTargetBand(
            minimum: durationMinimum,
            desired: durationDesired
        ))
        let occurrenceBand = AllocationTargetIntent.band(try AllocationTargetBand(
            minimum: occurrenceMinimum,
            desired: occurrenceDesired
        ))

        #expect(durationBand.minimum == durationMinimum)
        #expect(durationBand.desired == durationDesired)
        #expect(occurrenceBand.minimum == occurrenceMinimum)
        #expect(occurrenceBand.desired == occurrenceDesired)
    }

    @Test("Band rejects mixed target kinds")
    func bandKindMismatch() throws {
        #expect(throws: TargetValidationError.kindMismatch) {
            try AllocationTargetBand(
                minimum: .duration(try duration(120)),
                desired: try .occurrences(3)
            )
        }
    }

    @Test("Band rejects desired below minimum")
    func desiredBelowMinimum() throws {
        #expect(throws: TargetValidationError.desiredBelowMinimum) {
            try AllocationTargetBand(
                minimum: .duration(try duration(300)),
                desired: .duration(try duration(180))
            )
        }
        #expect(throws: TargetValidationError.desiredBelowMinimum) {
            try AllocationTargetBand(
                minimum: try .occurrences(5),
                desired: try .occurrences(3)
            )
        }
    }

    @Test("Desired-only target never fabricates a minimum")
    func noFabricatedMinimum() throws {
        let target = AllocationTargetIntent.desired(.duration(try duration(480)))
        let expectedDesiredDeficit = TargetAmount.duration(try duration(120))
        let alignment = try CommitmentAlignment(
            commitmentID: id("career"),
            targetIntent: target,
            realized: .duration(try duration(120)),
            projected: .duration(try duration(360))
        )

        #expect(target.minimum == nil)
        #expect(alignment.minimumDeficit == nil)
        #expect(alignment.desiredDeficit == expectedDesiredDeficit)
    }

    @Test("Projection ahead of desired clamps deficit to zero without penalty")
    func aheadSemantics() throws {
        let alignment = try CommitmentAlignment(
            commitmentID: id("study"),
            targetIntent: .desired(.duration(try duration(480))),
            realized: .duration(try duration(300)),
            projected: .duration(try duration(600))
        )

        #expect(alignment.minimumDeficit == nil)
        #expect(alignment.desiredDeficit == .duration(.zero))
    }

    @Test("Work divisibility keeps duration chunks and occurrence work atomic")
    func workDivisibility() throws {
        let minimumChunk = try duration(25)
        let divisible = WorkDivisibility.divisible(minimumChunk: minimumChunk)
        let atomic = WorkDivisibility.atomic
        let occurrence = try TargetAmount.occurrences(1)
        let expectedOccurrence = TargetAmount.occurrences(try PlanningOccurrenceCount(1))

        #expect(divisible == .divisible(minimumChunk: minimumChunk))
        #expect(atomic == .atomic)
        #expect(occurrence == expectedOccurrence)
    }

    private func duration(_ minutes: Int) throws -> PlanningDuration {
        try PlanningDuration(minutes: minutes)
    }

    private func id(_ value: String) -> CommitmentID {
        CommitmentID(rawValue: value)
    }
}
