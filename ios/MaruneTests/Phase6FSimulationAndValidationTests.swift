import Foundation
import Testing
@testable import Marune

@Suite("Phase 6F simulation and hard validation")
struct Phase6FSimulationAndValidationTests {
    @Test("Simulation is pure and preserves the origin revision")
    func simulationIsPureAndRevisionPreserved() throws {
        let fixture = try validFixture()
        let original = fixture.context
        let simulated = try ProposalSimulator().simulate(
            candidate: fixture.draft,
            in: fixture.context
        )
        #expect(fixture.context == original)
        #expect(simulated.basedOnRevision == fixture.context.revision)
        #expect(simulated.projectedResources != fixture.context.resources)
    }

    @Test("Projected alignment adds candidate coverage through Phase 6D semantics")
    func projectedAlignmentUsesCandidateCoverage() throws {
        let commitment = try Phase6FTestSupport.commitment(
            1, role: .focus, desiredMinutes: 180
        )
        let value = try Phase6FTestSupport.item(
            1,
            commitment: commitment,
            minutes: 180,
            divisibility: .divisible(
                minimumChunk: try PlanningDuration(minutes: 60)
            )
        )
        let grant = try Phase6FTestSupport.durationGrant(
            commitment: commitment, item: value.0,
            tier: .focusDesired, minutes: 180
        )
        let plan = Phase6FTestSupport.plan([grant])
        let context = try Phase6FTestSupport.context(
            commitments: [commitment], items: [value.0], estimates: [value.1],
            windows: [try Phase6FTestSupport.window(0, 240)]
        )
        let draft = try #require(SchedulePlacementEngine().place(
            plan: plan, in: context
        ).candidates.first)
        let simulated = try ProposalSimulator().simulate(candidate: draft, in: context)
        let alignment = try #require(simulated.projectedState
            .allocationAlignment.commitments.first)
        #expect(alignment.desiredDeficit == .duration(.zero))
        #expect(alignment.minimumDeficit == nil)
    }

    @Test("Projected pressure reuses the existing evaluator over remaining work")
    func projectedPressureReusesTimeStateEvaluator() throws {
        let commitment = try Phase6FTestSupport.commitment(1, strength: .required)
        let value = try Phase6FTestSupport.item(1, commitment: commitment, minutes: 60)
        let plan = Phase6FTestSupport.plan([
            try Phase6FTestSupport.durationGrant(
                commitment: commitment, item: value.0, tier: .required, minutes: 60
            ),
        ])
        let context = try Phase6FTestSupport.context(
            commitments: [commitment], items: [value.0], estimates: [value.1],
            windows: [try Phase6FTestSupport.window(0, 74)]
        )
        #expect(profile(context.timeState, .requiredOnly).level == .atRisk)
        let draft = try #require(SchedulePlacementEngine().place(
            plan: plan, in: context
        ).candidates.first)
        let projected = try ProposalSimulator().simulate(candidate: draft, in: context)
        #expect(profile(projected.projectedState, .requiredOnly).level == .normal)
    }

    @Test("Simulation never invents future Sustainability recovery")
    func sustainabilityNotInventedAsRecovered() throws {
        let fixture = try validFixture(sustainability: .strained)
        let simulated = try ProposalSimulator().simulate(
            candidate: fixture.draft,
            in: fixture.context
        )
        #expect(simulated.projectedState.sustainabilityState
            == fixture.context.timeState.sustainabilityState)
        #expect(simulated.projectedState.sustainabilityState.level == .strained)
    }

    @Test("A valid placement passes hard validation and builds a proposal")
    func validCandidate() throws {
        let fixture = try validFixture()
        let simulated = try ProposalSimulator().simulate(
            candidate: fixture.draft,
            in: fixture.context
        )
        let validation = ProposalValidator().validate(
            candidate: simulated,
            in: fixture.context
        )
        #expect(validation == .valid)
        let proposal = PlanningProposalBuilder().build(
            from: simulated,
            validation: validation
        )
        #expect(proposal?.revision == fixture.context.revision)
        #expect(proposal?.allocationPlanKey == fixture.draft.allocationPlanKey)
        #expect(proposal?.projectedState == simulated.projectedState)
    }

    @Test("Protected time usage is a hard rejection")
    func protectedUsageRejected() throws {
        let base = try manualFixture(
            windows: [try Phase6FTestSupport.window(0, 120, kind: .protected)],
            candidateStart: 0,
            candidateEnd: 60
        )
        #expect(failures(base).contains {
            if case .protectedTimeUsedWithoutConsent = $0 { return true }
            return false
        })
    }

    @Test("Immutable and user-adjustable movement are hard rejections")
    func illegalBlockMoveRejected() throws {
        for policy in [ExistingBlockPolicy.immutable, .userAdjustable] {
            let block = try Phase6FTestSupport.block(1, 60, 120, policy: policy)
            let base = try manualFixture(
                windows: [try Phase6FTestSupport.window(0, 240)],
                candidateStart: 0,
                candidateEnd: 60,
                existingBlocks: [block],
                changes: [ExistingBlockChange(
                    blockID: block.blockID,
                    before: block.interval,
                    after: try Phase6DTestSupport.interval(120, 180),
                    cost: .low
                )]
            )
            #expect(failures(base).contains(.illegalExistingBlockChange(block.blockID)))
        }
    }

    @Test("Existing linked-work moves beyond exact and date-only deadlines are rejected")
    func linkedWorkDeadlineMoveRejected() throws {
        let exactDeadline = Phase6DTestSupport.now.addingTimeInterval(120 * 60)
        let localDeadline = try #require(PlanningLocalDateDeadline(
            localDateKey: "2026-08-17",
            timeZoneIdentifier: "UTC"
        ))
        for (suffix, constraint) in [
            (1, ExecutionConstraint.mustFinishBy(exactDeadline)),
            (2, ExecutionConstraint.mustFinishOnLocalDate(localDeadline)),
        ] {
            let block = try Phase6FTestSupport.block(
                suffix,
                0,
                60,
                policy: .systemMovable(cost: .low),
                executionConstraint: constraint
            )
            let after = try PlanningTimeInterval(
                start: {
                    switch constraint {
                    case .mustFinishBy(let deadline):
                        return deadline.addingTimeInterval(-30 * 60)
                    case .mustFinishOnLocalDate(let deadline):
                        return deadline.exclusiveEnd.addingTimeInterval(-30 * 60)
                    default:
                        return Phase6DTestSupport.now
                    }
                }(),
                end: {
                    switch constraint {
                    case .mustFinishBy(let deadline):
                        return deadline.addingTimeInterval(30 * 60)
                    case .mustFinishOnLocalDate(let deadline):
                        return deadline.exclusiveEnd.addingTimeInterval(30 * 60)
                    default:
                        return Phase6DTestSupport.now.addingTimeInterval(60 * 60)
                    }
                }()
            )
            let base = try manualFixture(
                windows: [ResourceWindow(
                    interval: after,
                    kind: .allocatable
                )],
                candidateStart: nil,
                candidateEnd: nil,
                existingBlocks: [block],
                changes: [ExistingBlockChange(
                    blockID: block.blockID,
                    before: block.interval,
                    after: after,
                    cost: .low
                )]
            )
            #expect(failures(base).contains(.illegalExistingBlockChange(block.blockID)))
        }
    }

    @Test("Existing standalone-work move beyond its deadline is rejected")
    func standaloneWorkDeadlineMoveRejected() throws {
        let deadline = Phase6DTestSupport.now.addingTimeInterval(120 * 60)
        let block = try Phase6FTestSupport.block(
            3,
            0,
            60,
            policy: .systemMovable(cost: .medium),
            executionConstraint: .mustFinishBy(deadline)
        )
        let after = try PlanningTimeInterval(
            start: deadline,
            end: deadline.addingTimeInterval(60 * 60)
        )
        let base = try manualFixture(
            windows: [ResourceWindow(interval: after, kind: .allocatable)],
            candidateStart: nil,
            candidateEnd: nil,
            existingBlocks: [block],
            changes: [ExistingBlockChange(
                blockID: block.blockID,
                before: block.interval,
                after: after,
                cost: .medium
            )]
        )
        #expect(failures(base).contains(.illegalExistingBlockChange(block.blockID)))
    }

    @Test("Candidate overlap is rejected rather than ranked")
    func overlapRejected() throws {
        let commitment = try Phase6FTestSupport.commitment(
            1, role: .focus, desiredMinutes: 120
        )
        let first = try Phase6FTestSupport.item(1, commitment: commitment, minutes: 60)
        let second = try Phase6FTestSupport.item(2, commitment: commitment, minutes: 60)
        let firstGrant = try Phase6FTestSupport.durationGrant(
            commitment: commitment, item: first.0, tier: .focusDesired, minutes: 60
        )
        let secondGrant = try Phase6FTestSupport.durationGrant(
            commitment: commitment, item: second.0, tier: .focusDesired, minutes: 60
        )
        let plan = Phase6FTestSupport.plan([firstGrant, secondGrant])
        let context = try Phase6FTestSupport.context(
            commitments: [commitment], items: [first.0, second.0],
            estimates: [first.1, second.1],
            windows: [try Phase6FTestSupport.window(0, 180)]
        )
        let draft = Phase6FTestSupport.draft(plan: plan, candidates: [
            try Phase6FTestSupport.candidate(
                plan: plan, grant: firstGrant, start: 0, end: 60
            ),
            try Phase6FTestSupport.candidate(
                plan: plan, grant: secondGrant, start: 30, end: 90
            ),
        ])
        let simulated = try ProposalSimulator().simulate(candidate: draft, in: context)
        #expect(validationFailures(simulated, context).contains(.scheduleOverlap))
    }

    @Test("Work outside its hard valid window is rejected")
    func invalidWindowRejected() throws {
        let base = try manualFixture(
            windows: [try Phase6FTestSupport.window(0, 180)],
            candidateStart: 60,
            candidateEnd: 120,
            constraint: .validWindow(Phase6DTestSupport.interval(0, 60))
        )
        #expect(failures(base).contains {
            if case .outsideValidExecutionWindow = $0 { return true }
            return false
        })
    }

    @Test("Dependency inversion is rejected")
    func dependencyViolationRejected() throws {
        let commitment = try Phase6FTestSupport.commitment(1, strength: .required)
        let upstream = try Phase6FTestSupport.item(1, commitment: commitment, minutes: 60)
        let downstream = try Phase6FTestSupport.item(
            2, commitment: commitment, minutes: 60,
            dependencies: [upstream.0.id]
        )
        let upGrant = try Phase6FTestSupport.durationGrant(
            commitment: commitment, item: upstream.0, tier: .required, minutes: 60
        )
        let downGrant = try Phase6FTestSupport.durationGrant(
            commitment: commitment, item: downstream.0, tier: .required, minutes: 60
        )
        let plan = Phase6FTestSupport.plan([upGrant, downGrant])
        let context = try Phase6FTestSupport.context(
            commitments: [commitment], items: [upstream.0, downstream.0],
            estimates: [upstream.1, downstream.1],
            windows: [try Phase6FTestSupport.window(0, 180)]
        )
        let draft = Phase6FTestSupport.draft(plan: plan, candidates: [
            try Phase6FTestSupport.candidate(
                plan: plan, grant: downGrant, start: 0, end: 60
            ),
            try Phase6FTestSupport.candidate(
                plan: plan, grant: upGrant, start: 60, end: 120
            ),
        ])
        let simulated = try ProposalSimulator().simulate(candidate: draft, in: context)
        #expect(validationFailures(simulated, context).contains(.dependencyViolation(
            workItemID: downstream.0.id,
            dependencyID: upstream.0.id
        )))
    }

    @Test("Required placement must be complete")
    func requiredGrantMustBeFullyPlaced() throws {
        let base = try manualFixture(
            windows: [try Phase6FTestSupport.window(0, 120)],
            candidateStart: nil,
            candidateEnd: nil
        )
        #expect(failures(base).contains {
            if case .requiredCommitmentDeficit = $0 { return true }
            return false
        })
        #expect(failures(base).contains {
            if case .allocationAmountMismatch = $0 { return true }
            return false
        })
    }

    @Test("Atomic work cannot be split even when totals match")
    func atomicSplitRejected() throws {
        let commitment = try Phase6FTestSupport.commitment(1, strength: .required)
        let value = try Phase6FTestSupport.item(1, commitment: commitment, minutes: 60)
        let grant = try Phase6FTestSupport.durationGrant(
            commitment: commitment, item: value.0, tier: .required, minutes: 60
        )
        let plan = Phase6FTestSupport.plan([grant])
        let context = try Phase6FTestSupport.context(
            commitments: [commitment], items: [value.0], estimates: [value.1],
            windows: [try Phase6FTestSupport.window(0, 120)]
        )
        let draft = Phase6FTestSupport.draft(plan: plan, candidates: [
            try Phase6FTestSupport.candidate(
                plan: plan, grant: grant, start: 0, end: 30,
                amount: .duration(try PlanningDuration(minutes: 30))
            ),
            try Phase6FTestSupport.candidate(
                plan: plan, grant: grant, start: 30, end: 60,
                amount: .duration(try PlanningDuration(minutes: 30))
            ),
        ])
        let simulated = try ProposalSimulator().simulate(candidate: draft, in: context)
        #expect(validationFailures(simulated, context).contains(.atomicWorkSplit(value.0.id)))
    }

    @Test("Allocation amount mismatch is rejected and not repaired")
    func allocationMismatchRejected() throws {
        let base = try manualFixture(
            windows: [try Phase6FTestSupport.window(0, 120)],
            candidateStart: 0,
            candidateEnd: 30,
            candidateAmount: .duration(try PlanningDuration(minutes: 30))
        )
        #expect(failures(base).contains {
            if case .allocationAmountMismatch = $0 { return true }
            return false
        })
    }

    @Test("Invalid candidates never become PlanningProposal")
    func invalidCandidateRejected() throws {
        let base = try manualFixture(
            windows: [try Phase6FTestSupport.window(0, 120, kind: .protected)],
            candidateStart: 0,
            candidateEnd: 60
        )
        let validation = ProposalValidator().validate(
            candidate: base.simulated,
            in: base.context
        )
        #expect(PlanningProposalBuilder().build(
            from: base.simulated,
            validation: validation
        ) == nil)
    }

    private func validFixture(
        sustainability: SustainabilityLevel = .stable
    ) throws -> (context: PlanningContext, draft: PlacementDraft) {
        let commitment = try Phase6FTestSupport.commitment(1, strength: .required)
        let value = try Phase6FTestSupport.item(1, commitment: commitment, minutes: 60)
        let grant = try Phase6FTestSupport.durationGrant(
            commitment: commitment, item: value.0, tier: .required, minutes: 60
        )
        let plan = Phase6FTestSupport.plan([grant])
        let context = try Phase6FTestSupport.context(
            commitments: [commitment], items: [value.0], estimates: [value.1],
            windows: [try Phase6FTestSupport.window(0, 120)],
            sustainability: sustainability
        )
        return (context, try #require(SchedulePlacementEngine().place(
            plan: plan, in: context
        ).candidates.first))
    }

    private func manualFixture(
        windows: [ResourceWindow],
        candidateStart: Int?,
        candidateEnd: Int?,
        constraint: ExecutionConstraint = .unconstrained,
        candidateAmount: TargetAmount? = nil,
        existingBlocks: [ExistingBlockResource] = [],
        changes: [ExistingBlockChange] = []
    ) throws -> (context: PlanningContext, simulated: SimulatedScheduleCandidate) {
        let commitment = try Phase6FTestSupport.commitment(1, strength: .required)
        let value = try Phase6FTestSupport.item(
            1, commitment: commitment, minutes: 60, constraint: constraint
        )
        let grant = try Phase6FTestSupport.durationGrant(
            commitment: commitment, item: value.0, tier: .required, minutes: 60
        )
        let plan = Phase6FTestSupport.plan([grant])
        let candidates: [ScheduleCandidate]
        if let candidateStart, let candidateEnd {
            candidates = [try Phase6FTestSupport.candidate(
                plan: plan,
                grant: grant,
                start: candidateStart,
                end: candidateEnd,
                amount: candidateAmount
            )]
        } else {
            candidates = []
        }
        let context = try Phase6FTestSupport.context(
            commitments: [commitment], items: [value.0], estimates: [value.1],
            windows: windows, existingBlocks: existingBlocks
        )
        let draft = Phase6FTestSupport.draft(
            plan: plan,
            candidates: candidates,
            changes: changes
        )
        return (context, try ProposalSimulator().simulate(candidate: draft, in: context))
    }

    private func failures(
        _ value: (context: PlanningContext, simulated: SimulatedScheduleCandidate)
    ) -> [ValidationFailure] {
        validationFailures(value.simulated, value.context)
    }

    private func validationFailures(
        _ candidate: SimulatedScheduleCandidate,
        _ context: PlanningContext
    ) -> [ValidationFailure] {
        guard case .invalid(let values) = ProposalValidator().validate(
            candidate: candidate,
            in: context
        ) else { return [] }
        return values
    }

    private func profile(
        _ state: PlanningTimeState,
        _ scope: PressureScope
    ) -> PressureProfile {
        state.temporalPressure.profiles.first { $0.scope == scope }!
    }
}
