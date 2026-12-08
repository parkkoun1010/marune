import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Phase 6F proposal construction and policy-preserving ranking")
struct Phase6FProposalRankingTests {
    @Test("MAR-ALLOC-019 one existing-plan move dominates two equivalent moves")
    func sameAllocationMinimalDisruptionWins() throws {
        let one = Phase6FTestSupport.proposal(
            "one",
            planKey: "same-plan",
            quality: Phase6FTestSupport.quality(changes: 1, low: 1)
        )
        let two = Phase6FTestSupport.proposal(
            "two",
            planKey: "same-plan",
            quality: Phase6FTestSupport.quality(changes: 2, low: 2)
        )
        let result = try ProposalRanker().rank([two, one])
        let ranked = try #require(result)
        #expect(ranked.primary?.id == one.id)
        #expect(ranked.alternatives.isEmpty)
    }

    @Test("Low-confidence work prefers an earlier non-tight placement")
    func lowConfidencePlacement() throws {
        let commitment = try Phase6FTestSupport.commitment(
            1, role: .focus, desiredMinutes: 60
        )
        let value = try Phase6FTestSupport.item(
            1,
            commitment: commitment,
            minutes: 60,
            confidence: .low
        )
        let plan = Phase6FTestSupport.plan([
            try Phase6FTestSupport.durationGrant(
                commitment: commitment, item: value.0,
                tier: .focusDesired, minutes: 60
            ),
        ])
        let context = try Phase6FTestSupport.context(
            commitments: [commitment], items: [value.0], estimates: [value.1],
            windows: [try Phase6FTestSupport.window(0, 240)]
        )
        let proposals = try proposals(plan: plan, context: context)
        let result = try ProposalRanker().rank(proposals)
        let ranked = try #require(result)
        let primary = try #require(ranked.primary)
        #expect(primary.quality.lowConfidenceTightPlacements == 0)
        #expect(primary.scheduleCandidates.first?.interval.start
            == Phase6DTestSupport.date(0))
        #expect(primary.reasons.contains(.compensatesForLowEstimateConfidence))
    }

    @Test("Phase 6E policy ambiguity remains primary-nil across allocation plans")
    func policyAmbiguityPreservedAcrossAllocationPlans() throws {
        let first = Phase6FTestSupport.proposal(
            "a",
            planKey: "policy-a",
            quality: Phase6FTestSupport.quality(changes: 2, medium: 2)
        )
        let second = Phase6FTestSupport.proposal(
            "b",
            planKey: "policy-b",
            quality: Phase6FTestSupport.quality(changes: 0)
        )
        let result = try ProposalRanker().rank([second, first])
        let ranked = try #require(result)
        #expect(ranked.primary == nil)
        #expect(Set(ranked.alternatives.map(\.id)) == [first.id, second.id])
        #expect(ranked.ambiguity == .allocationPreferenceRequired(
            [first.id, second.id].sorted()
        ))
    }

    @Test("True placement infeasibility may leave one feasible allocation primary")
    func placementFeasibilityMayEliminateImpossibleAlternative() throws {
        let feasible = Phase6FTestSupport.proposal(
            "feasible",
            planKey: "policy-b",
            quality: .neutral
        )
        let result = try ProposalRanker().rank([feasible])
        let ranked = try #require(result)
        #expect(ranked.primary == feasible)
        #expect(ranked.ambiguity == nil)
    }

    @Test("Placement convenience cannot invent a policy winner")
    func placementConvenienceCannotInventPolicyWinner() throws {
        let disrupted = Phase6FTestSupport.proposal(
            "disrupted",
            planKey: "policy-a",
            quality: Phase6FTestSupport.quality(
                tight: 2, changes: 3, high: 1
            )
        )
        let convenient = Phase6FTestSupport.proposal(
            "convenient",
            planKey: "policy-b",
            quality: .neutral
        )
        let result = try ProposalRanker().rank([convenient, disrupted])
        let ranked = try #require(result)
        #expect(ranked.primary == nil)
        #expect(ranked.alternatives.count == 2)
    }

    @Test("Incomparable placements within one plan retain explicit ambiguity")
    func primaryNilWhenNoDominantProposal() throws {
        let robustButMoved = Phase6FTestSupport.proposal(
            "robust",
            planKey: "same",
            quality: Phase6FTestSupport.quality(
                alternatives: 2, changes: 1, low: 1
            )
        )
        let stableButTight = Phase6FTestSupport.proposal(
            "stable",
            planKey: "same",
            quality: Phase6FTestSupport.quality(
                alternatives: 0, changes: 0
            )
        )
        let result = try ProposalRanker().rank([
            stableButTight, robustButMoved,
        ])
        let ranked = try #require(result)
        #expect(ranked.primary == nil)
        #expect(ranked.alternatives.count == 2)
        #expect(ranked.ambiguity != nil)
    }

    @Test("Equivalent cosmetic placements canonicalize to one representative")
    func equivalentPlacementsCanonicalized() throws {
        let first = Phase6FTestSupport.proposal(
            "a", planKey: "same", quality: .neutral
        )
        let second = Phase6FTestSupport.proposal(
            "b", planKey: "same", quality: .neutral
        )
        let result = try ProposalRanker().rank([second, first])
        let ranked = try #require(result)
        #expect(ranked.primary?.id == first.id)
        #expect(ranked.alternatives.isEmpty)
    }

    @Test("Equivalent moves keep the least displacement whatever the IDs")
    func equivalentMovesKeepLeastDisplacement() throws {
        for (nearID, farID) in [("a", "b"), ("b", "a")] {
            let near = try movedProposal(nearID, from: 540, to: 600)
            let far = try movedProposal(farID, from: 540, to: 780)
            let result = try ProposalRanker().rank([far, near])
            let ranked = try #require(result)
            #expect(ranked.primary?.existingBlockChanges.first?.after.start
                == Phase6DTestSupport.date(600))
            #expect(ranked.alternatives.isEmpty)
        }
    }

    @Test("Equal displacement keeps the earlier destination whatever the IDs")
    func equalDisplacementKeepsEarlierDestination() throws {
        for (earlierID, laterID) in [("a", "b"), ("b", "a")] {
            let earlier = try movedProposal(earlierID, from: 540, to: 480)
            let later = try movedProposal(laterID, from: 540, to: 600)
            let result = try ProposalRanker().rank([later, earlier])
            let ranked = try #require(result)
            #expect(ranked.primary?.existingBlockChanges.first?.after.start
                == Phase6DTestSupport.date(480))
        }
    }

    @Test("Equivalent new work keeps the earliest start whatever the IDs")
    func equivalentNewWorkKeepsEarliestStart() throws {
        let commitment = try Phase6FTestSupport.commitment(
            1, role: .focus, desiredMinutes: 60
        )
        let value = try Phase6FTestSupport.item(1, commitment: commitment, minutes: 60)
        let grant = try Phase6FTestSupport.durationGrant(
            commitment: commitment, item: value.0,
            tier: .focusDesired, minutes: 60
        )
        let plan = Phase6FTestSupport.plan([grant])
        for (earlierID, laterID) in [("a", "b"), ("b", "a")] {
            let earlier = try placedProposal(earlierID, plan: plan, grant: grant, start: 60)
            let later = try placedProposal(laterID, plan: plan, grant: grant, start: 180)
            let result = try ProposalRanker().rank([later, earlier])
            let ranked = try #require(result)
            #expect(ranked.primary?.scheduleCandidates.first?.interval.start
                == Phase6DTestSupport.date(60))
        }
    }

    @Test("Identical geometry on different blocks keeps one block whatever the IDs")
    func identicalGeometryKeepsOneBlock() throws {
        let firstBlock = try #require(UUID(uuidString: "00000000-0000-0000-0000-00000000000A"))
        let secondBlock = try #require(UUID(uuidString: "00000000-0000-0000-0000-00000000000B"))
        for (firstID, secondID) in [("a", "b"), ("b", "a")] {
            let first = try movedProposal(firstID, block: firstBlock, from: 540, to: 600)
            let second = try movedProposal(secondID, block: secondBlock, from: 540, to: 600)
            let result = try ProposalRanker().rank([second, first])
            let ranked = try #require(result)
            #expect(ranked.primary?.existingBlockChanges.first?.blockID == firstBlock)
        }
    }

    @Test("Alternatives keep one order whatever the IDs")
    func alternativesKeepOneOrder() throws {
        for (movedID, stableID) in [("a", "b"), ("b", "a")] {
            let moved = try movedProposal(
                movedID,
                from: 540,
                to: 600,
                quality: Phase6FTestSupport.quality(alternatives: 2, changes: 1, low: 1)
            )
            let stable = Phase6FTestSupport.proposal(
                stableID,
                planKey: "same",
                quality: Phase6FTestSupport.quality(alternatives: 0, changes: 0)
            )
            let result = try ProposalRanker().rank([moved, stable])
            let ranked = try #require(result)
            #expect(ranked.primary == nil)
            #expect(ranked.alternatives.map(\.existingBlockChanges.count) == [0, 1])
            #expect(ranked.ambiguity == .placementPreferenceRequired(
                ranked.alternatives.map(\.id)
            ))
        }
    }

    @Test("Invalid candidates are filtered before ranking")
    func invalidCandidateNeverRanked() throws {
        let invalid = Phase6FTestSupport.proposal(
            "invalid",
            planKey: "same",
            quality: .neutral,
            validation: .invalid([.scheduleOverlap])
        )
        #expect(try ProposalRanker().rank([invalid]) == nil)
    }

    @Test("Proposal IDs, construction, and ordering are deterministic")
    func deterministicProposalOrdering() throws {
        let first = Phase6FTestSupport.proposal(
            "a", planKey: "policy-a", quality: .neutral
        )
        let second = Phase6FTestSupport.proposal(
            "b", planKey: "policy-b", quality: .neutral
        )
        #expect(try ProposalRanker().rank([first, second])
            == ProposalRanker().rank([second, first]))

        let fixture = try proposalFixture()
        let one = try proposals(plan: fixture.plan, context: fixture.context)
        let two = try proposals(plan: fixture.plan, context: fixture.context)
        #expect(one == two)
    }

    @Test("Proposal preserves allocation-to-draft provenance and typed reasons")
    func proposalProvenance() throws {
        let fixture = try proposalFixture()
        let proposal = try #require(try proposals(
            plan: fixture.plan,
            context: fixture.context
        ).first)
        #expect(proposal.scheduleCandidates.allSatisfy {
            !$0.allocationGrantKey.isEmpty
        })
        #expect(proposal.allocationPlan == fixture.plan)
        #expect(proposal.reasons.contains(.protectsRequiredCommitment))
        #expect(proposal.projectedState != nil)
    }

    @Test("Phase 6F contracts are Sendable and schema-neutral")
    func isolation() {
        requireSendable(PlacementDraft.self)
        requireSendable(PlacementResult.self)
        requireSendable(SchedulePlacementEngine.self)
        requireSendable(ProposalSimulator.self)
        requireSendable(ProposalValidator.self)
        requireSendable(PlanningProposalBuilder.self)
        requireSendable(ProposalRanker.self)
        #expect(MaruneSchemaV1.models.count == 5)
        #expect(MaruneSchemaV2.models.count == 11)
        #expect(MaruneSchemaV3.models.count == 12)
        #expect(MaruneMigrationPlan.schemas.count == 5)
        #expect(MaruneMigrationPlan.stages.count == 4)
        let names = Set(MaruneSchemaV3.models.map { String(describing: $0) })
        #expect(!names.contains("PlacementDraft"))
        #expect(!names.contains("PlanningProposal"))
        #expect(!names.contains("SimulatedScheduleCandidate"))
    }

    @Test("No weighted proposal score exists")
    func noWeightedScore() {
        let labels = Set(Mirror(reflecting: PlacementQualityFacts.neutral)
            .children.compactMap(\.label))
        #expect(!labels.contains("score"))
        #expect(!labels.contains("weight"))
        #expect(!labels.contains("multiplier"))
        #expect(PlacementQualityFacts.neutral.planExecutionFit == .evidenceUnavailable)
        #expect(PlacementQualityFacts.neutral.continuity == .evidenceUnavailable)
    }

    private func movedProposal(
        _ suffix: String,
        block: UUID = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!,
        from: Int,
        to: Int,
        quality: PlacementQualityFacts = Phase6FTestSupport.quality(changes: 1, low: 1)
    ) throws -> PlanningProposal {
        Phase6FTestSupport.proposal(
            suffix,
            planKey: "same",
            quality: quality,
            changes: [ExistingBlockChange(
                blockID: block,
                before: try Phase6DTestSupport.interval(from, from + 60),
                after: try Phase6DTestSupport.interval(to, to + 60),
                cost: .low
            )]
        )
    }

    private func placedProposal(
        _ suffix: String,
        plan: AllocationPlan,
        grant: AllocationGrant,
        start: Int
    ) throws -> PlanningProposal {
        PlanningProposal(
            id: PlanningProposalID(rawValue: "proposal:\(suffix)"),
            revision: PlanningRevision(fingerprint: "revision"),
            allocationPlanKey: "same",
            allocationPlan: plan,
            scheduleCandidates: [
                try Phase6FTestSupport.candidate(
                    plan: plan,
                    grant: grant,
                    start: start,
                    end: start + 60
                ),
            ],
            reasons: [],
            validation: .valid
        )
    }

    private func proposals(
        plan: AllocationPlan,
        context: PlanningContext
    ) throws -> [PlanningProposal] {
        try SchedulePlacementEngine().place(plan: plan, in: context).candidates
            .compactMap { placement in
                let simulated = try ProposalSimulator().simulate(
                    candidate: placement,
                    in: context
                )
                let validation = ProposalValidator().validate(
                    candidate: simulated,
                    in: context
                )
                return PlanningProposalBuilder().build(
                    from: simulated,
                    validation: validation
                )
            }
    }

    private func proposalFixture() throws -> (
        plan: AllocationPlan,
        context: PlanningContext
    ) {
        let commitment = try Phase6FTestSupport.commitment(1, strength: .required)
        let value = try Phase6FTestSupport.item(1, commitment: commitment, minutes: 60)
        let plan = Phase6FTestSupport.plan([
            try Phase6FTestSupport.durationGrant(
                commitment: commitment, item: value.0,
                tier: .required, minutes: 60
            ),
        ])
        let context = try Phase6FTestSupport.context(
            commitments: [commitment], items: [value.0], estimates: [value.1],
            windows: [try Phase6FTestSupport.window(0, 120)]
        )
        return (plan, context)
    }

    private func requireSendable<T: Sendable>(_: T.Type) {}
}
