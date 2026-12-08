import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Phase 6E Pareto ambiguity and determinism")
struct Phase6EParetoAndDeterminismTests {
    @Test("MAR-ALLOC-017 same-tier minimum conflict preserves three alternatives")
    func minimumConflictAlternatives() throws {
        let (commitments, values) = try conflictFixture()
        let outcome = try engine.allocate(context: Phase6ETestSupport.context(
            commitments: commitments,
            items: values.map(\.0),
            estimates: values.map(\.1),
            allocatableMinutes: 240
        ))
        let plans = Phase6ETestSupport.plans(outcome)
        #expect(plans.count == 3)
        let signatures = try Set(plans.map { plan in
            let first = try duration(plan, commitments[0].id, .intendedMinimum)
            let second = try duration(plan, commitments[1].id, .intendedMinimum)
            return "\(first)/\(second)"
        })
        #expect(signatures == ["0/240", "120/120", "240/0"])
        #expect(plans.allSatisfy { plan in
            plan.tradeoffs.contains { $0.kind == .sameTierAmbiguity }
        })
    }

    @Test("Multiple focus desired commitments preserve same-tier alternatives")
    func focusDesiredAlternatives() throws {
        let first = try Phase6ETestSupport.durationCommitment(
            1, role: .focus, desired: 120
        )
        let second = try Phase6ETestSupport.durationCommitment(
            2, role: .focus, desired: 120
        )
        let values = try [first, second].enumerated().map { index, commitment in
            try Phase6ETestSupport.item(
                index + 1,
                commitment: commitment,
                minutes: 120,
                divisibility: .divisible(
                    minimumChunk: try PlanningDuration(minutes: 30)
                )
            )
        }
        let plans = Phase6ETestSupport.plans(try engine.allocate(
            context: Phase6ETestSupport.context(
                commitments: [first, second],
                items: values.map(\.0),
                estimates: values.map(\.1),
                allocatableMinutes: 120
            )
        ))
        #expect(plans.count == 3)
    }

    @Test("Multiple optional commitments preserve ambiguity after higher tiers")
    func optionalAlternatives() throws {
        let first = try Phase6ETestSupport.durationCommitment(
            1, strength: .optional, desired: 120
        )
        let second = try Phase6ETestSupport.durationCommitment(
            2, strength: .optional, desired: 120
        )
        let values = try [first, second].enumerated().map { index, commitment in
            try Phase6ETestSupport.item(
                index + 1,
                commitment: commitment,
                minutes: 120,
                divisibility: .divisible(
                    minimumChunk: try PlanningDuration(minutes: 30)
                )
            )
        }
        let plans = Phase6ETestSupport.plans(try engine.allocate(
            context: Phase6ETestSupport.context(
                commitments: [first, second],
                items: values.map(\.0),
                estimates: values.map(\.1),
                allocatableMinutes: 120,
                sustainability: .stable
            )
        ))
        #expect(plans.count == 3)
        #expect(plans.allSatisfy { $0.grants.allSatisfy { $0.tier == .optional } })
    }

    @Test("Same-tier alternatives have no implicit winner or weighted score")
    func ambiguityHasNoWinner() throws {
        let (commitments, values) = try conflictFixture()
        let outcome = try engine.allocate(context: Phase6ETestSupport.context(
            commitments: commitments,
            items: values.map(\.0),
            estimates: values.map(\.1),
            allocatableMinutes: 240
        ))
        guard case .plans(let plans) = outcome else {
            Issue.record("Expected feasible ambiguous plans")
            return
        }
        #expect(plans.count == 3)
        #expect(Mirror(reflecting: outcome).children.count == 1)
        #expect(!plans.isEmpty)
    }

    @Test("Pareto comparison dominates, equals, and preserves incomparability")
    func paretoComparison() throws {
        let first = CommitmentID(rawValue: "a")
        let second = CommitmentID(rawValue: "b")
        let d120: TargetAmount = .duration(try PlanningDuration(minutes: 120))
        let d60: TargetAmount = .duration(try PlanningDuration(minutes: 60))
        let zero: TargetAmount = .duration(.zero)
        let pareto = AllocationParetoFrontier()

        #expect(try pareto.compare([first: d120, second: d60], [first: d60, second: d60])
            == .leftDominates)
        #expect(try pareto.compare([first: d60], [first: d120]) == .rightDominates)
        #expect(try pareto.compare([first: d60], [first: d60]) == .equal)
        #expect(try pareto.compare([first: d120, second: zero], [first: zero, second: d120])
            == .incomparable)
    }

    @Test("Pareto never adds duration and occurrence commitments together")
    func paretoPreservesKindsAcrossCommitments() throws {
        let durationID = CommitmentID(rawValue: "duration")
        let occurrenceID = CommitmentID(rawValue: "occurrence")
        let lhs: [CommitmentID: TargetAmount] = [
            durationID: .duration(try PlanningDuration(minutes: 120)),
            occurrenceID: try .occurrences(0),
        ]
        let rhs: [CommitmentID: TargetAmount] = [
            durationID: .duration(.zero),
            occurrenceID: try .occurrences(2),
        ]
        #expect(try AllocationParetoFrontier().compare(lhs, rhs) == .incomparable)
    }

    @Test("Dominated plans are removed without scoring")
    func dominatedPlanRemoval() throws {
        let first = try plan(minutesA: 120, minutesB: 120)
        let dominated = try plan(minutesA: 120, minutesB: 60)
        let frontier = try AllocationParetoFrontier().frontier([dominated, first])
        #expect(frontier == [first])
    }

    @Test("Input permutations produce identical logical plans and ordering")
    func sourceOrderingIndependence() throws {
        let (commitments, values) = try conflictFixture()
        let first = try engine.allocate(context: Phase6ETestSupport.context(
            commitments: commitments,
            items: values.map(\.0),
            estimates: values.map(\.1),
            allocatableMinutes: 240
        ))
        let second = try engine.allocate(context: Phase6ETestSupport.context(
            commitments: commitments.reversed(),
            items: values.map(\.0).reversed(),
            estimates: values.map(\.1).reversed(),
            allocatableMinutes: 240
        ))
        #expect(first == second)
    }

    @Test("Repeated runs use no random plan or action identity")
    func repeatedRunDeterminism() throws {
        let (commitments, values) = try conflictFixture()
        let context = try Phase6ETestSupport.context(
            commitments: commitments,
            items: values.map(\.0),
            estimates: values.map(\.1),
            allocatableMinutes: 240
        )
        #expect(try engine.allocate(context: context) == engine.allocate(context: context))
    }

    @Test("Bounded branching surfaces an explicit tradeoff instead of dropping a winner")
    func boundedBranching() throws {
        let commitments = try (1...130).map { suffix in
            try Phase6ETestSupport.durationCommitment(
                suffix, role: .focus, desired: 60
            )
        }
        let values = try commitments.enumerated().map { index, commitment in
            try Phase6ETestSupport.item(
                index + 1,
                commitment: commitment,
                minutes: 60,
                divisibility: .divisible(
                    minimumChunk: try PlanningDuration(minutes: 60)
                )
            )
        }
        let context = try Phase6ETestSupport.context(
            commitments: commitments.reversed(),
            items: values.map(\.0).reversed(),
            estimates: values.map(\.1).reversed(),
            allocatableMinutes: 60
        )
        let first = try engine.allocate(context: context)
        let second = try engine.allocate(context: context)
        #expect(first == second)
        let option = try #require(Phase6ETestSupport.resolutions(first).first)
        #expect(option.kind == .chooseTradeoff)
        #expect(option.commitmentIDs.count == 130)
        #expect(Phase6ETestSupport.plans(first).isEmpty)
    }

    @Test("Missing occurrence duration stays visible and is not one-hour default")
    func missingOccurrenceDuration() throws {
        let commitment = try Phase6ETestSupport.occurrenceCommitment(
            1, role: .focus, desired: 1
        )
        let (item, _) = try Phase6ETestSupport.item(
            1, commitment: commitment, minutes: 60
        )
        let plan = try #require(Phase6ETestSupport.plans(try engine.allocate(
            context: Phase6ETestSupport.context(
                commitments: [commitment], items: [item], estimates: [],
                allocatableMinutes: 600
            )
        )).first)
        #expect(plan.grants.isEmpty)
        #expect(plan.deficits.contains {
            $0.commitmentID == commitment.id
                && $0.failure == .missingDemand([item.id])
        })
    }

    @Test("Insufficient concrete occurrence items stays incomplete")
    func incompleteOccurrenceEvidence() throws {
        let commitment = try Phase6ETestSupport.occurrenceCommitment(
            1, role: .focus, desired: 2
        )
        let (item, estimate) = try Phase6ETestSupport.item(
            1, commitment: commitment, minutes: 60
        )
        let plan = try #require(Phase6ETestSupport.plans(try engine.allocate(
            context: Phase6ETestSupport.context(
                commitments: [commitment], items: [item], estimates: [estimate],
                allocatableMinutes: 600
            )
        )).first)
        #expect(plan.grants.count == 1)
        #expect(plan.deficits.contains {
            $0.commitmentID == commitment.id && $0.failure == .incompleteEvidence
        })
    }

    @Test("Phase 6E contracts are Sendable and schema-neutral")
    func isolation() {
        requireSendable(AllocationPolicyOutcome.self)
        requireSendable(AllocationPolicyEngine.self)
        requireSendable(AllocationParetoFrontier.self)
        #expect(MaruneSchemaV1.models.count == 5)
        #expect(MaruneSchemaV2.models.count == 11)
        #expect(MaruneSchemaV3.models.count == 12)
        #expect(MaruneMigrationPlan.schemas.count == 5)
        #expect(MaruneMigrationPlan.stages.count == 4)
        let names = Set(MaruneSchemaV3.models.map { String(describing: $0) })
        #expect(!names.contains("AllocationPolicyOutcome"))
        #expect(!names.contains("AllocationPolicyEngine"))
    }

    @Test("Engine output contains no concrete placement or ScheduleCandidate")
    func noPlacement() throws {
        let commitment = try Phase6ETestSupport.durationCommitment(
            1, role: .focus, desired: 60
        )
        let (item, estimate) = try Phase6ETestSupport.item(
            1, commitment: commitment, minutes: 60
        )
        let plan = try #require(Phase6ETestSupport.plans(try engine.allocate(
            context: Phase6ETestSupport.context(
                commitments: [commitment], items: [item], estimates: [estimate],
                allocatableMinutes: 120
            )
        )).first)
        #expect(plan.grants.allSatisfy { $0.scheduleCandidate == nil })
    }

    private let engine = AllocationPolicyEngine()

    private func conflictFixture() throws -> (
        [ResolvedCommitment],
        [(PlanningWorkItem, DemandEstimate)]
    ) {
        let first = try Phase6ETestSupport.durationCommitment(
            1, role: .focus, minimum: 240, desired: 240
        )
        let second = try Phase6ETestSupport.durationCommitment(
            2, role: .focus, minimum: 240, desired: 240
        )
        let values = try [first, second].enumerated().map { index, commitment in
            try Phase6ETestSupport.item(
                index + 1,
                commitment: commitment,
                minutes: 240,
                divisibility: .divisible(
                    minimumChunk: try PlanningDuration(minutes: 60)
                )
            )
        }
        return ([first, second], values)
    }

    private func plan(minutesA: Int, minutesB: Int) throws -> AllocationPlan {
        AllocationPlan(
            grants: [
                try grant("a", "a-work", minutesA),
                try grant("b", "b-work", minutesB),
            ],
            deficits: [],
            tradeoffs: []
        )
    }

    private func grant(
        _ commitment: String,
        _ work: String,
        _ minutes: Int
    ) throws -> AllocationGrant {
        AllocationGrant(
            commitmentID: CommitmentID(rawValue: commitment),
            workItemID: WorkItemID(rawValue: work),
            tier: .focusDesired,
            amount: .duration(try PlanningDuration(minutes: minutes)),
            scheduleCandidate: nil,
            reasons: [.advancesFocusDesired]
        )
    }

    private func duration(
        _ plan: AllocationPlan,
        _ commitmentID: CommitmentID,
        _ tier: AllocationTier
    ) throws -> Int {
        guard let amount = try Phase6ETestSupport.amount(
            in: plan, commitmentID: commitmentID, tier: tier
        ) else { return 0 }
        guard case .duration(let duration) = amount else {
            throw TargetValidationError.kindMismatch
        }
        return duration.minutes
    }

    private func requireSendable<T: Sendable>(_: T.Type) {}
}
