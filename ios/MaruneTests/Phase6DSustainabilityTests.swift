import Foundation
import Testing
@testable import Marune

@Suite("Phase 6D Sustainability")
struct Phase6DSustainabilityTests {
    @Test("No evidence means unknown with low confidence")
    func noEvidenceMeansUnknown() {
        let value = SustainabilityEvaluator().evaluate(
            snapshot: Phase6DTestSupport.snapshot()
        )
        #expect(value.level == .unknown)
        #expect(value.confidence == .low)
        #expect(value.evidence == [.insufficientEvidence])
    }

    @Test("Stable requires explicit positive evidence")
    func stableRequiresEvidence() {
        let reportID = Phase6DTestSupport.uuid(201)
        let value = SustainabilityEvaluator().evaluate(observations: [
            .init(
                observedAt: Phase6DTestSupport.now,
                source: .explicitUserReport(reportID: reportID, level: .stable)
            ),
        ])
        #expect(value.level == .stable)
        #expect(value.confidence == .high)
        #expect(value.evidence == [.explicitUserReport(
            reportID: reportID,
            level: .stable,
            observedAt: Phase6DTestSupport.now
        )])
    }

    @Test("Explicit strain report maps deterministically")
    func explicitStrain() {
        let value = explicit(.strained)
        #expect(value.level == .strained)
        #expect(value.confidence == .high)
    }

    @Test("Explicit recovery-needed report maps deterministically")
    func explicitRecoveryNeeded() {
        let value = explicit(.recoveryNeeded)
        #expect(value.level == .recoveryNeeded)
        #expect(value.confidence == .high)
    }

    @Test("An active explicit Recovery block is medium-confidence recovery evidence")
    func activeRecoveryBlock() {
        let block = Phase6BTestSupport.block(
            id: Phase6DTestSupport.uuid(202),
            kind: .recovery,
            start: Phase6DTestSupport.now.addingTimeInterval(-1_800),
            minutes: 60,
            routineID: nil
        )
        let value = SustainabilityEvaluator().evaluate(
            snapshot: Phase6DTestSupport.snapshot(blocks: [block])
        )
        #expect(value.level == .recoveryNeeded)
        #expect(value.confidence == .medium)
        #expect(value.evidence == [.activeRecoveryBlock(
            blockID: block.id,
            observedAt: Phase6DTestSupport.now
        )])
    }

    @Test("A future Recovery block does not describe current sustainability")
    func futureRecoveryIsNotCurrentEvidence() {
        let block = Phase6BTestSupport.block(
            kind: .recovery,
            start: Phase6DTestSupport.now.addingTimeInterval(3_600),
            routineID: nil
        )
        let value = SustainabilityEvaluator().evaluate(
            snapshot: Phase6DTestSupport.snapshot(blocks: [block])
        )
        #expect(value.level == .unknown)
    }

    @Test("Execution failure does not mean fatigue")
    func executionFailureDoesNotMeanFatigue() {
        let miss = Phase6BTestSupport.execution(
            state: .notDone,
            actualDurationSeconds: 0
        )
        let value = SustainabilityEvaluator().evaluate(
            snapshot: Phase6DTestSupport.snapshot(executions: [miss])
        )
        #expect(value.level == .unknown)
    }

    @Test("A blocked work item does not mean fatigue")
    func blockerDoesNotMeanFatigue() {
        let value = SustainabilityEvaluator().evaluate(
            snapshot: Phase6DTestSupport.snapshot(
                steps: [Phase6BTestSupport.step(status: .blocked)]
            )
        )
        #expect(value.level == .unknown)
    }

    @Test("Duration overrun alone does not mean fatigue")
    func overrunDoesNotMeanFatigue() {
        let overrun = Phase6BTestSupport.execution(
            actualDurationSeconds: 18_000
        )
        let value = SustainabilityEvaluator().evaluate(
            snapshot: Phase6DTestSupport.snapshot(executions: [overrun])
        )
        #expect(value.level == .unknown)
    }

    @Test("Newer explicit evidence wins over older explicit evidence")
    func explicitRecencyPrecedence() {
        let older = SustainabilityObservation(
            observedAt: Phase6DTestSupport.now.addingTimeInterval(-3_600),
            source: .explicitUserReport(
                reportID: Phase6DTestSupport.uuid(203),
                level: .stable
            )
        )
        let newer = SustainabilityObservation(
            observedAt: Phase6DTestSupport.now,
            source: .explicitUserReport(
                reportID: Phase6DTestSupport.uuid(204),
                level: .strained
            )
        )
        let value = SustainabilityEvaluator().evaluate(observations: [older, newer])
        #expect(value.level == .strained)
        #expect(value.evidence.count == 2)
    }

    @Test("Explicit evidence outranks indirect recovery semantics")
    func explicitOutranksIndirect() {
        let explicit = SustainabilityObservation(
            observedAt: Phase6DTestSupport.now.addingTimeInterval(-3_600),
            source: .explicitUserReport(
                reportID: Phase6DTestSupport.uuid(205),
                level: .stable
            )
        )
        let recovery = SustainabilityObservation(
            observedAt: Phase6DTestSupport.now,
            source: .activeRecoveryBlock(blockID: Phase6DTestSupport.uuid(206))
        )
        #expect(SustainabilityEvaluator().evaluate(
            observations: [recovery, explicit]
        ).level == .stable)
    }

    @Test("Same-time explicit conflict uses conservative severity tie-break")
    func sameTimeSeverityTieBreak() {
        let stable = SustainabilityObservation(
            observedAt: Phase6DTestSupport.now,
            source: .explicitUserReport(
                reportID: Phase6DTestSupport.uuid(207),
                level: .stable
            )
        )
        let recovery = SustainabilityObservation(
            observedAt: Phase6DTestSupport.now,
            source: .explicitUserReport(
                reportID: Phase6DTestSupport.uuid(208),
                level: .recoveryNeeded
            )
        )
        #expect(SustainabilityEvaluator().evaluate(
            observations: [stable, recovery]
        ).level == .recoveryNeeded)
    }

    @Test("Evidence input ordering does not affect state or evidence ordering")
    func evidencePrecedenceDeterministic() {
        let values = [
            SustainabilityObservation(
                observedAt: Phase6DTestSupport.now,
                source: .activeRecoveryBlock(blockID: Phase6DTestSupport.uuid(209))
            ),
            SustainabilityObservation(
                observedAt: Phase6DTestSupport.now.addingTimeInterval(-60),
                source: .explicitUserReport(
                    reportID: Phase6DTestSupport.uuid(210),
                    level: .strained
                )
            ),
        ]
        let evaluator = SustainabilityEvaluator()
        #expect(evaluator.evaluate(observations: values)
            == evaluator.evaluate(observations: values.reversed()))
    }

    private func explicit(_ level: SustainabilityLevel) -> SustainabilityState {
        SustainabilityEvaluator().evaluate(observations: [
            SustainabilityObservation(
                observedAt: Phase6DTestSupport.now,
                source: .explicitUserReport(
                    reportID: Phase6DTestSupport.uuid(211),
                    level: level
                )
            ),
        ])
    }
}
