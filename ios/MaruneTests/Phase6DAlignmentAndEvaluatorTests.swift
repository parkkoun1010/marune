import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Phase 6D Alignment and Time State assembly")
struct Phase6DAlignmentAndEvaluatorTests {
    @Test("None target has no coverage or deficits")
    func noneTargetHasNoDeficit() throws {
        let commitment = try Phase6DTestSupport.commitment(1)
        let value = try alignment([commitment]).commitments[0]
        #expect(value.realized == nil)
        #expect(value.projected == nil)
        #expect(value.minimumDeficit == nil)
        #expect(value.desiredDeficit == nil)
    }

    @Test("Desired duration has desired deficit but no minimum")
    func desiredDuration() throws {
        let target = try Phase6DTestSupport.desiredDuration(480)
        let commitment = try Phase6DTestSupport.commitment(
            1,
            strength: .intended,
            target: target,
            realized: try Phase6DTestSupport.targetDuration(120),
            scheduled: try Phase6DTestSupport.targetDuration(180)
        )
        let value = try alignment([commitment]).commitments[0]
        let realized = try Phase6DTestSupport.targetDuration(120)
        let projected = try Phase6DTestSupport.targetDuration(300)
        let deficit = try Phase6DTestSupport.targetDuration(180)
        #expect(value.realized == realized)
        #expect(value.projected == projected)
        #expect(value.minimumDeficit == nil)
        #expect(value.desiredDeficit == deficit)
    }

    @Test("Desired occurrences preserve integer occurrence kind")
    func desiredOccurrences() throws {
        let target = try Phase6DTestSupport.desiredOccurrences(3)
        let commitment = try Phase6DTestSupport.commitment(
            1,
            strength: .intended,
            target: target,
            realized: try Phase6DTestSupport.targetOccurrences(1),
            scheduled: try Phase6DTestSupport.targetOccurrences(1)
        )
        let value = try alignment([commitment]).commitments[0]
        let deficit = try Phase6DTestSupport.targetOccurrences(1)
        #expect(value.minimumDeficit == nil)
        #expect(value.desiredDeficit == deficit)
        #expect(value.desiredDeficit?.kind == .occurrences)
    }

    @Test("Duration band carries both deficits")
    func durationBand() throws {
        let target = try Phase6DTestSupport.bandDuration(minimum: 240, desired: 480)
        let commitment = try Phase6DTestSupport.commitment(
            1,
            strength: .intended,
            target: target,
            realized: try Phase6DTestSupport.targetDuration(120),
            scheduled: try Phase6DTestSupport.targetDuration(60)
        )
        let value = try alignment([commitment]).commitments[0]
        let minimumDeficit = try Phase6DTestSupport.targetDuration(60)
        let desiredDeficit = try Phase6DTestSupport.targetDuration(300)
        #expect(value.minimumDeficit == minimumDeficit)
        #expect(value.desiredDeficit == desiredDeficit)
    }

    @Test("Occurrence band carries both integer deficits")
    func occurrenceBand() throws {
        let target = try Phase6DTestSupport.bandOccurrences(minimum: 2, desired: 4)
        let commitment = try Phase6DTestSupport.commitment(
            1,
            strength: .intended,
            target: target,
            realized: try Phase6DTestSupport.targetOccurrences(1),
            scheduled: try Phase6DTestSupport.targetOccurrences(0)
        )
        let value = try alignment([commitment]).commitments[0]
        let minimumDeficit = try Phase6DTestSupport.targetOccurrences(1)
        let desiredDeficit = try Phase6DTestSupport.targetOccurrences(3)
        #expect(value.minimumDeficit == minimumDeficit)
        #expect(value.desiredDeficit == desiredDeficit)
    }

    @Test("Ahead projection clamps deficit to zero without failure")
    func aheadClampsToZero() throws {
        let target = try Phase6DTestSupport.desiredDuration(180)
        let commitment = try Phase6DTestSupport.commitment(
            1,
            strength: .intended,
            target: target,
            realized: try Phase6DTestSupport.targetDuration(120),
            scheduled: try Phase6DTestSupport.targetDuration(180)
        )
        let value = try alignment([commitment]).commitments[0]
        #expect(value.desiredDeficit == .duration(.zero))
        #expect(value.minimumDeficit == nil)
    }

    @Test("Exact projection has zero desired deficit")
    func exactProjection() throws {
        let target = try Phase6DTestSupport.desiredOccurrences(3)
        let commitment = try Phase6DTestSupport.commitment(
            1,
            strength: .intended,
            target: target,
            realized: try Phase6DTestSupport.targetOccurrences(1),
            scheduled: try Phase6DTestSupport.targetOccurrences(2)
        )
        let zero = try Phase6DTestSupport.targetOccurrences(0)
        #expect(try alignment([commitment]).commitments[0].desiredDeficit == zero)
    }

    @Test("Unknown Phase 6B coverage stays unknown instead of becoming zero")
    func unknownCoverageStaysUnknown() throws {
        let target = try Phase6DTestSupport.desiredDuration(120)
        let commitment = try Phase6DTestSupport.commitment(
            1,
            strength: .intended,
            target: target,
            realized: nil,
            scheduled: nil
        )
        let value = try alignment([commitment]).commitments[0]
        #expect(value.realized == nil)
        #expect(value.projected == nil)
        #expect(value.minimumDeficit == nil)
        #expect(value.desiredDeficit == nil)
    }

    @Test("Resolved horizon override coverage is consumed without re-resolution")
    func horizonOverrideRespected() throws {
        let target = try Phase6DTestSupport.desiredDuration(120)
        let commitment = try Phase6DTestSupport.commitment(
            1,
            strength: .intended,
            target: target,
            realized: try Phase6DTestSupport.targetDuration(15),
            scheduled: try Phase6DTestSupport.targetDuration(15),
            intentSource: .horizonOverride,
            horizon: .daily
        )
        let value = try alignment([commitment]).commitments[0]
        let projected = try Phase6DTestSupport.targetDuration(30)
        let deficit = try Phase6DTestSupport.targetDuration(90)
        #expect(commitment.intentSource == .horizonOverride)
        #expect(value.projected == projected)
        #expect(value.desiredDeficit == deficit)
    }

    @Test("Commitment alignment ordering is canonical and permutation-independent")
    func alignmentOrdering() throws {
        let first = try Phase6DTestSupport.commitment(1)
        let second = try Phase6DTestSupport.commitment(2)
        let evaluator = AllocationAlignmentEvaluator()
        #expect(try evaluator.evaluate(commitments: [second, first])
            == evaluator.evaluate(commitments: [first, second]))
        #expect(try evaluator.evaluate(
            commitments: [second, first]
        ).commitments.map(\.commitmentID) == [first.id, second.id])
    }

    @Test("Allocation Alignment has no global score")
    func noGlobalScore() throws {
        let value = try alignment([])
        #expect(Mirror(reflecting: value).children.compactMap(\.label) == ["commitments"])
    }

    @Test("TimeStateEvaluator assembles exactly the three frozen states")
    func timeStateAssembly() throws {
        let input = try emptyInput()
        let value = try TimeStateEvaluator().evaluate(input)
        #expect(value.temporalPressure.profiles.count == 3)
        #expect(value.sustainabilityState.level == .unknown)
        #expect(value.allocationAlignment.commitments.isEmpty)
        #expect(Mirror(reflecting: value).children.count == 3)
    }

    @Test("PlanningContext is immutable, canonical, and persistence-neutral")
    func planningContext() throws {
        let second = try Phase6DTestSupport.commitment(2)
        let first = try Phase6DTestSupport.commitment(1)
        let input = TimeStateEvaluationInput(
            snapshot: Phase6DTestSupport.snapshot(),
            commitments: [second, first],
            workGraph: try WorkGraph(items: []),
            resources: try Phase6DTestSupport.resources([]),
            demandEstimates: []
        )
        let context = try TimeStateEvaluator().makeContext(input)
        #expect(context.revision == input.snapshot.revision)
        #expect(context.now == input.snapshot.capturedAt)
        #expect(context.horizon == input.snapshot.horizon)
        #expect(context.commitments.map(\.id) == [first.id, second.id])
        let expectedState = try TimeStateEvaluator().evaluate(input)
        #expect(context.timeState == expectedState)
        requireSendable(PlanningContext.self)
        requireSendable(TimeStateEvaluationInput.self)
    }

    @Test("Phase 6D adds no SwiftData model or migration stage")
    func persistenceIsolation() {
        #expect(MaruneSchemaV1.models.count == 5)
        #expect(MaruneSchemaV2.models.count == 11)
        #expect(MaruneSchemaV3.models.count == 12)
        #expect(MaruneMigrationPlan.schemas.count == 5)
        #expect(MaruneMigrationPlan.stages.count == 4)
        let modelNames = Set(MaruneSchemaV3.models.map { String(describing: $0) })
        #expect(!modelNames.contains("PlanningTimeState"))
        #expect(!modelNames.contains("PlanningContext"))
        #expect(!modelNames.contains("TimeStateEvaluationInput"))
    }

    @Test("Phase 6D value and service contracts are Sendable")
    func sendableContracts() {
        requireSendable(PressureCompleteness.self)
        requireSendable(SustainabilityObservation.self)
        requireSendable(TemporalPressureEvaluator.self)
        requireSendable(SustainabilityEvaluator.self)
        requireSendable(AllocationAlignmentEvaluator.self)
        requireSendable(TimeStateEvaluator.self)
    }

    private func alignment(
        _ commitments: [ResolvedCommitment]
    ) throws -> AllocationAlignment {
        try AllocationAlignmentEvaluator().evaluate(commitments: commitments)
    }

    private func emptyInput() throws -> TimeStateEvaluationInput {
        TimeStateEvaluationInput(
            snapshot: Phase6DTestSupport.snapshot(),
            commitments: [],
            workGraph: try WorkGraph(items: []),
            resources: try Phase6DTestSupport.resources([]),
            demandEstimates: []
        )
    }

    private func requireSendable<T: Sendable>(_: T.Type) {}
}
