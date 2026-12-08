import Foundation
import Testing
@testable import Marune

@Suite("Phase 6E Hierarchical allocation and Sustainability guard")
struct Phase6EHierarchicalAllocationTests {
    @Test("MAR-ALLOC-015 minimum is protected before focus desired")
    func minimumBeforeDesired() throws {
        let focus = try Phase6ETestSupport.durationCommitment(
            1, role: .focus, desired: 180
        )
        let maintain = try Phase6ETestSupport.durationCommitment(
            2, role: .maintain, minimum: 60, desired: 60
        )
        let (focusItem, focusEstimate) = try Phase6ETestSupport.item(
            1,
            commitment: focus,
            minutes: 180,
            divisibility: .divisible(minimumChunk: try PlanningDuration(minutes: 30))
        )
        let (minimumItem, minimumEstimate) = try Phase6ETestSupport.item(
            2, commitment: maintain, minutes: 60
        )
        let plan = try singlePlan(
            commitments: [focus, maintain],
            values: [(focusItem, focusEstimate), (minimumItem, minimumEstimate)],
            capacity: 180
        )
        #expect(try Phase6ETestSupport.amount(
            in: plan, commitmentID: maintain.id, tier: .intendedMinimum
        ) == .duration(try PlanningDuration(minutes: 60)))
        #expect(try Phase6ETestSupport.amount(
            in: plan, commitmentID: focus.id, tier: .focusDesired
        ) == .duration(try PlanningDuration(minutes: 120)))
    }

    @Test("MAR-ALLOC-016 focus desired never overrides maintain minimum")
    func focusDoesNotOverrideMaintainMinimum() throws {
        let focus = try Phase6ETestSupport.durationCommitment(
            1, role: .focus, desired: 120
        )
        let maintain = try Phase6ETestSupport.durationCommitment(
            2, role: .maintain, minimum: 60, desired: 120
        )
        let (focusItem, focusEstimate) = try Phase6ETestSupport.item(
            1, commitment: focus, minutes: 120,
            divisibility: .divisible(minimumChunk: try PlanningDuration(minutes: 30))
        )
        let (maintainItem, maintainEstimate) = try Phase6ETestSupport.item(
            2, commitment: maintain, minutes: 120,
            divisibility: .divisible(minimumChunk: try PlanningDuration(minutes: 30))
        )
        let plan = try singlePlan(
            commitments: [focus, maintain],
            values: [(focusItem, focusEstimate), (maintainItem, maintainEstimate)],
            capacity: 120
        )
        #expect(try Phase6ETestSupport.amount(
            in: plan, commitmentID: maintain.id, tier: .intendedMinimum
        ) == .duration(try PlanningDuration(minutes: 60)))
        #expect(try Phase6ETestSupport.amount(
            in: plan, commitmentID: focus.id, tier: .focusDesired
        ) == .duration(try PlanningDuration(minutes: 60)))
    }

    @Test("Desired-only target never enters the minimum tier")
    func desiredOnlyHasNoMinimum() throws {
        let focus = try Phase6ETestSupport.durationCommitment(
            1, role: .focus, desired: 120
        )
        let (item, estimate) = try Phase6ETestSupport.item(
            1, commitment: focus, minutes: 120,
            divisibility: .divisible(minimumChunk: try PlanningDuration(minutes: 30))
        )
        let plan = try singlePlan(
            commitments: [focus], values: [(item, estimate)], capacity: 180
        )
        #expect(plan.grants.allSatisfy { $0.tier != .intendedMinimum })
        #expect(plan.grants.map(\.tier) == [.focusDesired])
    }

    @Test("Focus and maintain are equal inside the minimum layer")
    func rolesAreEqualInsideMinimum() throws {
        let focus = try Phase6ETestSupport.durationCommitment(
            1, role: .focus, minimum: 120, desired: 120
        )
        let maintain = try Phase6ETestSupport.durationCommitment(
            2, role: .maintain, minimum: 120, desired: 120
        )
        let values = try [focus, maintain].enumerated().map { index, commitment in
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
            context: try Phase6ETestSupport.context(
                commitments: [maintain, focus],
                items: values.map(\.0).reversed(),
                estimates: values.map(\.1).reversed(),
                allocatableMinutes: 120
            )
        ))
        #expect(plans.count == 3)
        let vectors = try plans.map { plan in
            [
                try durationAmount(plan, focus.id, .intendedMinimum),
                try durationAmount(plan, maintain.id, .intendedMinimum),
            ]
        }
        #expect(Set(vectors.map { "\($0[0])/\($0[1])" }) == ["0/120", "60/60", "120/0"])
    }

    @Test("Focus desired precedes maintain desired")
    func focusDesiredBeforeMaintain() throws {
        let focus = try Phase6ETestSupport.durationCommitment(
            1, role: .focus, desired: 120
        )
        let maintain = try Phase6ETestSupport.durationCommitment(
            2, role: .maintain, desired: 120
        )
        let values = try [focus, maintain].enumerated().map { index, commitment in
            try Phase6ETestSupport.item(
                index + 1,
                commitment: commitment,
                minutes: 120,
                divisibility: .divisible(
                    minimumChunk: try PlanningDuration(minutes: 30)
                )
            )
        }
        let plan = try singlePlan(
            commitments: [maintain, focus], values: values, capacity: 120
        )
        #expect(try durationAmount(plan, focus.id, .focusDesired) == 120)
        #expect(try durationAmount(plan, maintain.id, .maintainDesired) == 0)
    }

    @Test("Band desired remainder moves to the role-specific desired tier")
    func bandDesiredAfterMinimum() throws {
        let commitment = try Phase6ETestSupport.durationCommitment(
            1, role: .maintain, minimum: 60, desired: 120
        )
        let (item, estimate) = try Phase6ETestSupport.item(
            1,
            commitment: commitment,
            minutes: 120,
            divisibility: .divisible(minimumChunk: try PlanningDuration(minutes: 30))
        )
        let plan = try singlePlan(
            commitments: [commitment], values: [(item, estimate)], capacity: 180
        )
        #expect(try durationAmount(plan, commitment.id, .intendedMinimum) == 60)
        #expect(try durationAmount(plan, commitment.id, .maintainDesired) == 60)
    }

    /// Until 2026-11-24 an unmet higher tier left the tiers below nothing, so optional got none
    /// of the 60 minutes the 120-minute minimum item cannot use. Now it gets only those.
    @Test("MAR-ALLOC-018 optional never jumps an unmet higher tier and gets only what it cannot use")
    func optionalNeverJumpsMinimum() throws {
        let minimum = try Phase6ETestSupport.durationCommitment(
            1, role: .maintain, minimum: 120, desired: 120
        )
        let optional = try Phase6ETestSupport.durationCommitment(
            2, strength: .optional, desired: 60
        )
        let (minimumItem, minimumEstimate) = try Phase6ETestSupport.item(
            1, commitment: minimum, minutes: 120
        )
        let (optionalItem, optionalEstimate) = try Phase6ETestSupport.item(
            2, commitment: optional, minutes: 60
        )
        let values = [(minimumItem, minimumEstimate), (optionalItem, optionalEstimate)]
        let short = try singlePlan(
            commitments: [minimum, optional], values: values, capacity: 60
        )
        #expect(short.grants.allSatisfy { $0.commitmentID != minimum.id })
        #expect(short.deficits.contains {
            $0.commitmentID == minimum.id && $0.tier == .intendedMinimum
        })
        #expect(try durationAmount(short, optional.id, .optional) == 60)

        let exact = try singlePlan(
            commitments: [minimum, optional], values: values, capacity: 120
        )
        #expect(try durationAmount(exact, minimum.id, .intendedMinimum) == 120)
        #expect(exact.grants.allSatisfy { $0.tier != .optional })
    }

    @Test("Optional receives only ample residual normal capacity")
    func optionalAfterHigherTiers() throws {
        let intended = try Phase6ETestSupport.durationCommitment(
            1, role: .maintain, desired: 60
        )
        let optional = try Phase6ETestSupport.durationCommitment(
            2, strength: .optional, desired: 60
        )
        let (first, firstEstimate) = try Phase6ETestSupport.item(
            1, commitment: intended, minutes: 60
        )
        let (second, secondEstimate) = try Phase6ETestSupport.item(
            2, commitment: optional, minutes: 60
        )
        let plan = try singlePlan(
            commitments: [intended, optional],
            values: [(first, firstEstimate), (second, secondEstimate)],
            capacity: 180
        )
        #expect(plan.grants.map(\.tier) == [.maintainDesired, .optional])
    }

    /// Whole tasks of 120 minutes cannot meet a 180-minute goal, and the free time they leave
    /// belongs to the tiers below (2026-11-24).
    @Test("A lower tier receives the capacity an unmet higher tier cannot use")
    func lowerTierUsesWhatTheHigherCannot() throws {
        let focus = try Phase6ETestSupport.durationCommitment(1, role: .focus, desired: 180)
        let maintain = try Phase6ETestSupport.occurrenceCommitment(2, role: .maintain, desired: 3)
        let focusWork = try Phase6ETestSupport.item(1, commitment: focus, minutes: 120)
        let occurrences = try (2 ... 4).map {
            try Phase6ETestSupport.item($0, commitment: maintain, minutes: 60)
        }
        let plan = try singlePlan(
            commitments: [focus, maintain],
            values: [focusWork] + occurrences,
            capacity: 600
        )
        #expect(try durationAmount(plan, focus.id, .focusDesired) == 120)
        #expect(try Phase6ETestSupport.amount(
            in: plan, commitmentID: maintain.id, tier: .maintainDesired
        ) == .occurrences(try PlanningOccurrenceCount(3)))
        let unmet = TargetAmount.duration(try PlanningDuration(minutes: 60))
        #expect(plan.deficits.contains {
            $0.commitmentID == focus.id && $0.tier == .focusDesired && $0.amount == unmet
        })
    }

    @Test("An unmet higher tier keeps first claim on the capacity it can use")
    func unmetHigherTierClaimsFirst() throws {
        let focus = try Phase6ETestSupport.durationCommitment(1, role: .focus, desired: 180)
        let maintain = try Phase6ETestSupport.occurrenceCommitment(2, role: .maintain, desired: 2)
        let focusWork = try Phase6ETestSupport.item(1, commitment: focus, minutes: 120)
        let occurrences = try (2 ... 3).map {
            try Phase6ETestSupport.item($0, commitment: maintain, minutes: 60)
        }
        let plan = try singlePlan(
            commitments: [focus, maintain],
            values: [focusWork] + occurrences,
            capacity: 150
        )
        #expect(try durationAmount(plan, focus.id, .focusDesired) == 120)
        #expect(plan.grants.allSatisfy { $0.commitmentID != maintain.id })
    }

    /// 여유가 되면 gets the time left while sustainability is unknown, which the app always is
    /// (step 1, Q5). Until then this test pinned that unknown withheld optional filling.
    @Test("Unknown permits explicit intended targets and optional filling")
    func unknownGuard() throws {
        let intended = try Phase6ETestSupport.durationCommitment(
            1, role: .focus, desired: 60
        )
        let optional = try Phase6ETestSupport.durationCommitment(
            2, strength: .optional, desired: 60
        )
        let values = try [intended, optional].enumerated().map { index, commitment in
            try Phase6ETestSupport.item(index + 1, commitment: commitment, minutes: 60)
        }
        let plan = try singlePlan(
            commitments: [intended, optional], values: values,
            capacity: 240, sustainability: .unknown
        )
        #expect(Set(plan.grants.map(\.tier)) == [.focusDesired, .optional])
        #expect(!plan.deficits.contains { $0.failure == .sustainabilityConflict })
    }

    @Test("Strained protects minimum and withholds desired without a multiplier")
    func strainedGuard() throws {
        let commitment = try Phase6ETestSupport.durationCommitment(
            1, role: .focus, minimum: 60, desired: 120
        )
        let (item, estimate) = try Phase6ETestSupport.item(
            1,
            commitment: commitment,
            minutes: 120,
            divisibility: .divisible(minimumChunk: try PlanningDuration(minutes: 30))
        )
        let plan = try singlePlan(
            commitments: [commitment], values: [(item, estimate)],
            capacity: 240, sustainability: .strained
        )
        #expect(try durationAmount(plan, commitment.id, .intendedMinimum) == 60)
        #expect(try durationAmount(plan, commitment.id, .focusDesired) == 0)
        #expect(plan.tradeoffs.contains { $0.kind == .sustainability })
    }

    @Test("Recovery-needed keeps required but surfaces intended minimum conflict")
    func recoveryNeededGuard() throws {
        let required = try Phase6ETestSupport.commitment(1, strength: .required)
        let intended = try Phase6ETestSupport.durationCommitment(
            2, role: .maintain, minimum: 60, desired: 60
        )
        let (requiredItem, requiredEstimate) = try Phase6ETestSupport.item(
            1, commitment: required, minutes: 60
        )
        let (intendedItem, intendedEstimate) = try Phase6ETestSupport.item(
            2, commitment: intended, minutes: 60
        )
        let plan = try singlePlan(
            commitments: [required, intended],
            values: [(requiredItem, requiredEstimate), (intendedItem, intendedEstimate)],
            capacity: 240,
            sustainability: .recoveryNeeded
        )
        #expect(plan.grants.map(\.tier) == [.required])
        #expect(plan.deficits.contains {
            $0.commitmentID == intended.id
                && $0.tier == .intendedMinimum
                && $0.failure == .sustainabilityConflict
        })
    }

    @Test("Atomic occurrence is whole and consumes its planning duration")
    func atomicOccurrence() throws {
        let commitment = try Phase6ETestSupport.occurrenceCommitment(
            1, role: .maintain, minimum: 1, desired: 1
        )
        let source: WorkItemSource = .routineOccurrence(
            routineID: Phase6DTestSupport.uuid(400),
            weekIdentity: RoutineWeekIdentity(
                weekStart: Phase6DTestSupport.now,
                calendar: Phase6BTestSupport.calendar()
            ),
            ordinal: 0
        )
        let (item, estimate) = try Phase6ETestSupport.item(
            1,
            commitment: commitment,
            minutes: 60,
            source: source
        )
        let plan = try singlePlan(
            commitments: [commitment], values: [(item, estimate)], capacity: 60
        )
        #expect(plan.grants.count == 1)
        let oneOccurrence = try TargetAmount.occurrences(1)
        #expect(plan.grants[0].amount == oneOccurrence)
        #expect(plan.grants[0].tier == .intendedMinimum)
    }

    @Test("Occurrence band keeps minimum and desired grants integer and separate")
    func occurrenceBandLayers() throws {
        let commitment = try Phase6ETestSupport.occurrenceCommitment(
            1, role: .maintain, minimum: 1, desired: 2
        )
        let values = try (1...2).map { index in
            try Phase6ETestSupport.item(
                index,
                commitment: commitment,
                minutes: 45
            )
        }
        let plan = try singlePlan(
            commitments: [commitment], values: values, capacity: 120
        )
        let one = try TargetAmount.occurrences(1)
        #expect(try Phase6ETestSupport.amount(
            in: plan, commitmentID: commitment.id, tier: .intendedMinimum
        ) == one)
        #expect(try Phase6ETestSupport.amount(
            in: plan, commitmentID: commitment.id, tier: .maintainDesired
        ) == one)
    }

    @Test("Divisible grants never fall below minimum chunk or above desired")
    func divisibleChunkAndDesiredCap() throws {
        let tooSmall = try Phase6ETestSupport.durationCommitment(
            1, role: .focus, desired: 20
        )
        let (smallItem, smallEstimate) = try Phase6ETestSupport.item(
            1,
            commitment: tooSmall,
            minutes: 100,
            divisibility: .divisible(minimumChunk: try PlanningDuration(minutes: 30))
        )
        let smallPlan = try singlePlan(
            commitments: [tooSmall], values: [(smallItem, smallEstimate)], capacity: 100
        )
        #expect(smallPlan.grants.isEmpty)

        let capped = try Phase6ETestSupport.durationCommitment(
            2, role: .focus, desired: 50
        )
        let (cappedItem, cappedEstimate) = try Phase6ETestSupport.item(
            2,
            commitment: capped,
            minutes: 100,
            divisibility: .divisible(minimumChunk: try PlanningDuration(minutes: 30))
        )
        let cappedPlan = try singlePlan(
            commitments: [capped], values: [(cappedItem, cappedEstimate)], capacity: 100
        )
        #expect(try durationAmount(cappedPlan, capped.id, .focusDesired) == 50)
    }

    private let engine = AllocationPolicyEngine()

    private func singlePlan(
        commitments: [ResolvedCommitment],
        values: [(PlanningWorkItem, DemandEstimate)],
        capacity: Int,
        sustainability: SustainabilityLevel = .stable
    ) throws -> AllocationPlan {
        try #require(Phase6ETestSupport.plans(try engine.allocate(
            context: Phase6ETestSupport.context(
                commitments: commitments,
                items: values.map(\.0),
                estimates: values.map(\.1),
                allocatableMinutes: capacity,
                sustainability: sustainability
            )
        )).first)
    }

    private func durationAmount(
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
}
