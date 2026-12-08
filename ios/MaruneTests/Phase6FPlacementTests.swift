import Foundation
import Testing
@testable import Marune

@Suite("Phase 6F deterministic placement")
struct Phase6FPlacementTests {
    @Test("F1 required focus and maintain grants place without changing allocation")
    func normalPlacementAndAllocationImmutability() throws {
        let required = try Phase6FTestSupport.commitment(1, strength: .required)
        let focus = try Phase6FTestSupport.commitment(
            2, role: .focus, desiredMinutes: 60
        )
        let maintain = try Phase6FTestSupport.commitment(
            3, role: .maintain, desiredMinutes: 60
        )
        let r = try Phase6FTestSupport.item(1, commitment: required, minutes: 60)
        let f = try Phase6FTestSupport.item(2, commitment: focus, minutes: 60)
        let m = try Phase6FTestSupport.item(3, commitment: maintain, minutes: 60)
        let plan = Phase6FTestSupport.plan([
            try Phase6FTestSupport.durationGrant(
                commitment: required, item: r.0, tier: .required, minutes: 60
            ),
            try Phase6FTestSupport.durationGrant(
                commitment: focus, item: f.0, tier: .focusDesired, minutes: 60
            ),
            try Phase6FTestSupport.durationGrant(
                commitment: maintain, item: m.0, tier: .maintainDesired, minutes: 60
            ),
        ])
        let context = try Phase6FTestSupport.context(
            commitments: [maintain, required, focus],
            items: [m.0, r.0, f.0],
            estimates: [m.1, r.1, f.1],
            windows: [try Phase6FTestSupport.window(0, 240)]
        )
        let result = try engine.place(plan: plan, in: context)
        let candidate = try #require(result.candidates.first)
        #expect(candidate.allocationPlan.grants == plan.grants.sorted(
            by: AllocationParetoFrontier.grantOrder
        ))
        #expect(candidate.scheduleCandidates.count == 3)
        #expect(candidate.scheduleCandidates.map(\.allocatedAmount).contains(
            .duration(try PlanningDuration(minutes: 60))
        ))
    }

    @Test("F2 aggregate capacity cannot make fragmented atomic work fit")
    func aggregateCapacityDoesNotGuaranteePlacement() throws {
        let commitment = try Phase6FTestSupport.commitment(1, strength: .required)
        let value = try Phase6FTestSupport.item(1, commitment: commitment, minutes: 240)
        let plan = Phase6FTestSupport.plan([
            try Phase6FTestSupport.durationGrant(
                commitment: commitment, item: value.0, tier: .required, minutes: 240
            ),
        ])
        let result = try engine.place(plan: plan, in: Phase6FTestSupport.context(
            commitments: [commitment], items: [value.0], estimates: [value.1],
            windows: [
                try Phase6FTestSupport.window(0, 120),
                try Phase6FTestSupport.window(180, 300),
            ]
        ))
        #expect(result.candidates.isEmpty)
        #expect(result.failures.contains(.atomicWorkCannotFit(value.0.id)))
    }

    @Test("F3 scarce execution windows are placed before broad work")
    func scarceWindowsProtected() throws {
        let scarce = try Phase6FTestSupport.commitment(1, strength: .required)
        let broad = try Phase6FTestSupport.commitment(2, strength: .required)
        let windowSet = try ExecutionWindowSet([
            Phase6DTestSupport.interval(60, 120),
            Phase6DTestSupport.interval(180, 240),
        ])
        let a = try Phase6FTestSupport.item(
            1,
            commitment: scarce,
            minutes: 60,
            constraint: .validWindows(windowSet)
        )
        let b = try Phase6FTestSupport.item(2, commitment: broad, minutes: 180)
        let plan = Phase6FTestSupport.plan([
            try Phase6FTestSupport.durationGrant(
                commitment: broad, item: b.0, tier: .required, minutes: 180
            ),
            try Phase6FTestSupport.durationGrant(
                commitment: scarce, item: a.0, tier: .required, minutes: 60
            ),
        ])
        let result = try engine.place(plan: plan, in: Phase6FTestSupport.context(
            commitments: [broad, scarce], items: [b.0, a.0], estimates: [b.1, a.1],
            windows: [try Phase6FTestSupport.window(0, 240)]
        ))
        #expect(!result.candidates.isEmpty)
        #expect(result.candidates.allSatisfy { draft in
            draft.scheduleCandidates.filter { $0.workItemID == a.0.id }.allSatisfy { placed in
                windowSet.intervals.contains { window in
                    PlacementIntervalGeometry.contains(window, placed.interval)
                }
            }
        })
    }

    @Test("F6 protected-only capacity is never used automatically")
    func protectedNeverAutoUsed() throws {
        let commitment = try Phase6FTestSupport.commitment(1, strength: .required)
        let value = try Phase6FTestSupport.item(1, commitment: commitment, minutes: 60)
        let result = try engine.place(
            plan: Phase6FTestSupport.plan([
                try Phase6FTestSupport.durationGrant(
                    commitment: commitment, item: value.0, tier: .required, minutes: 60
                ),
            ]),
            in: Phase6FTestSupport.context(
                commitments: [commitment], items: [value.0], estimates: [value.1],
                windows: [try Phase6FTestSupport.window(0, 120, kind: .protected)]
            )
        )
        #expect(result.candidates.isEmpty)
        #expect(result.failures.contains {
            if case .protectedTimeRequired = $0 { return true }
            return false
        })
    }

    @Test("Immutable existing blocks are never moved")
    func immutableNeverMoved() throws {
        let result = try blockedPlacement(policy: .immutable)
        #expect(result.candidates.isEmpty)
        #expect(result.candidates.allSatisfy { $0.existingBlockChanges.isEmpty })
    }

    @Test("User-adjustable blocks require user action and are never auto-moved")
    func userAdjustableNeverAutoMoved() throws {
        let result = try blockedPlacement(policy: .userAdjustable)
        #expect(result.candidates.isEmpty)
        #expect(result.failures.contains {
            if case .userAdjustableConstraintMustMove = $0 { return true }
            return false
        })
    }

    @Test("System-movable block can be rehomed with qualitative cost preserved")
    func systemMovablePolicyRespected() throws {
        let result = try blockedPlacement(policy: .systemMovable(cost: .medium))
        let changed = try #require(result.candidates.first {
            !$0.existingBlockChanges.isEmpty
        })
        #expect(changed.existingBlockChanges.count == 1)
        #expect(changed.existingBlockChanges[0].cost == .medium)
        #expect(changed.existingBlockChanges[0].before.durationSeconds
            == changed.existingBlockChanges[0].after.durationSeconds)
    }

    @Test("F5 divisible grants preserve exact total and minimum chunk")
    func divisibleHonorsMinimumChunk() throws {
        let commitment = try Phase6FTestSupport.commitment(
            1, role: .focus, desiredMinutes: 240
        )
        let value = try Phase6FTestSupport.item(
            1,
            commitment: commitment,
            minutes: 240,
            divisibility: .divisible(
                minimumChunk: try PlanningDuration(minutes: 60)
            )
        )
        let plan = Phase6FTestSupport.plan([
            try Phase6FTestSupport.durationGrant(
                commitment: commitment, item: value.0,
                tier: .focusDesired, minutes: 240
            ),
        ])
        let result = try engine.place(plan: plan, in: Phase6FTestSupport.context(
            commitments: [commitment], items: [value.0], estimates: [value.1],
            windows: [
                try Phase6FTestSupport.window(0, 120),
                try Phase6FTestSupport.window(180, 300),
            ]
        ))
        let blocks = try #require(result.candidates.first?.scheduleCandidates)
        #expect(blocks.reduce(0) { $0 + $1.interval.durationMinutes } == 240)
        #expect(blocks.allSatisfy { $0.interval.durationMinutes >= 60 })
    }

    @Test("Divisible placement rejects a sub-minimum fragment")
    func subMinimumFragmentRejected() throws {
        let commitment = try Phase6FTestSupport.commitment(
            1, role: .focus, desiredMinutes: 240
        )
        let value = try Phase6FTestSupport.item(
            1,
            commitment: commitment,
            minutes: 240,
            divisibility: .divisible(
                minimumChunk: try PlanningDuration(minutes: 90)
            )
        )
        let result = try engine.place(
            plan: Phase6FTestSupport.plan([
                try Phase6FTestSupport.durationGrant(
                    commitment: commitment, item: value.0,
                    tier: .focusDesired, minutes: 240
                ),
            ]),
            in: Phase6FTestSupport.context(
                commitments: [commitment], items: [value.0], estimates: [value.1],
                windows: [
                    try Phase6FTestSupport.window(0, 80),
                    try Phase6FTestSupport.window(100, 260),
                ]
            )
        )
        #expect(result.candidates.isEmpty)
    }

    @Test("F4 dependency geometry rejects individually valid inverted windows")
    func dependencyOrderRespected() throws {
        let commitment = try Phase6FTestSupport.commitment(1, strength: .required)
        let upstream = try Phase6FTestSupport.item(
            1,
            commitment: commitment,
            minutes: 60,
            constraint: .validWindow(Phase6DTestSupport.interval(120, 180))
        )
        let downstream = try Phase6FTestSupport.item(
            2,
            commitment: commitment,
            minutes: 60,
            dependencies: [upstream.0.id],
            constraint: .validWindow(Phase6DTestSupport.interval(0, 60))
        )
        let plan = Phase6FTestSupport.plan([
            try Phase6FTestSupport.durationGrant(
                commitment: commitment, item: upstream.0, tier: .required, minutes: 60
            ),
            try Phase6FTestSupport.durationGrant(
                commitment: commitment, item: downstream.0, tier: .required, minutes: 60
            ),
        ])
        let result = try engine.place(plan: plan, in: Phase6FTestSupport.context(
            commitments: [commitment], items: [downstream.0, upstream.0],
            estimates: [downstream.1, upstream.1],
            windows: [try Phase6FTestSupport.window(0, 180)]
        ))
        #expect(result.candidates.isEmpty)
    }

    @Test("A selected dependent without its prerequisite is a typed failure")
    func missingDependencyAllocationFails() throws {
        let commitment = try Phase6FTestSupport.commitment(1, strength: .required)
        let upstream = try Phase6FTestSupport.item(1, commitment: commitment, minutes: 60)
        let downstream = try Phase6FTestSupport.item(
            2, commitment: commitment, minutes: 60,
            dependencies: [upstream.0.id]
        )
        let result = try engine.place(
            plan: Phase6FTestSupport.plan([
                try Phase6FTestSupport.durationGrant(
                    commitment: commitment, item: downstream.0,
                    tier: .required, minutes: 60
                ),
            ]),
            in: Phase6FTestSupport.context(
                commitments: [commitment], items: [upstream.0, downstream.0],
                estimates: [upstream.1, downstream.1],
                windows: [try Phase6FTestSupport.window(0, 180)]
            )
        )
        #expect(result.candidates.isEmpty)
        #expect(result.failures.contains(.dependencyCannotBeSatisfied(downstream.0.id)))
    }

    @Test("Missing placement demand never receives a default duration")
    func missingDemandNotFabricated() throws {
        let commitment = try Phase6FTestSupport.commitment(1, strength: .required)
        let value = try Phase6FTestSupport.item(1, commitment: commitment, minutes: 60)
        let result = try engine.place(
            plan: Phase6FTestSupport.plan([
                try Phase6FTestSupport.durationGrant(
                    commitment: commitment, item: value.0, tier: .required, minutes: 60
                ),
            ]),
            in: Phase6FTestSupport.context(
                commitments: [commitment], items: [value.0], estimates: [],
                windows: [try Phase6FTestSupport.window(0, 600)]
            )
        )
        #expect(result.candidates.isEmpty)
        #expect(result.failures == [.missingDemand([value.0.id])])
    }

    @Test("Occurrence work remains one whole occurrence with its evidenced duration")
    func occurrencePlacementIsWhole() throws {
        let commitment = try Phase6ETestSupport.occurrenceCommitment(
            1, role: .maintain, desired: 1
        )
        let value = try Phase6FTestSupport.item(
            1, commitment: commitment, minutes: 45
        )
        let plan = Phase6FTestSupport.plan([
            try Phase6FTestSupport.occurrenceGrant(
                commitment: commitment, item: value.0, tier: .maintainDesired
            ),
        ])
        let result = try engine.place(plan: plan, in: Phase6FTestSupport.context(
            commitments: [commitment], items: [value.0], estimates: [value.1],
            windows: [try Phase6FTestSupport.window(0, 90)]
        ))
        let block = try #require(result.candidates.first?.scheduleCandidates.first)
        #expect(block.allocatedAmount == (try TargetAmount.occurrences(1)))
        #expect(block.interval.durationMinutes == 45)
    }

    @Test("Planning duration is used exactly without nominal recalibration")
    func planningDurationNotRecalibrated() throws {
        let commitment = try Phase6FTestSupport.commitment(1, strength: .required)
        let value = try Phase6FTestSupport.item(
            1,
            commitment: commitment,
            minutes: 60,
            confidence: .low,
            planningMinutes: 90
        )
        let plan = Phase6FTestSupport.plan([
            try Phase6FTestSupport.durationGrant(
                commitment: commitment, item: value.0, tier: .required, minutes: 90
            ),
        ])
        let result = try engine.place(plan: plan, in: Phase6FTestSupport.context(
            commitments: [commitment], items: [value.0], estimates: [value.1],
            windows: [try Phase6FTestSupport.window(0, 180)]
        ))
        #expect(result.candidates.first?.scheduleCandidates.first?
            .interval.durationMinutes == 90)
    }

    @Test("Half-open touching placements do not overlap")
    func halfOpenTouching() throws {
        let first = try Phase6FTestSupport.commitment(1, strength: .required)
        let second = try Phase6FTestSupport.commitment(2, strength: .required)
        let a = try Phase6FTestSupport.item(
            1, commitment: first, minutes: 60,
            constraint: .validWindow(Phase6DTestSupport.interval(0, 60))
        )
        let b = try Phase6FTestSupport.item(
            2, commitment: second, minutes: 60,
            constraint: .validWindow(Phase6DTestSupport.interval(60, 120))
        )
        let plan = Phase6FTestSupport.plan([
            try Phase6FTestSupport.durationGrant(
                commitment: first, item: a.0, tier: .required, minutes: 60
            ),
            try Phase6FTestSupport.durationGrant(
                commitment: second, item: b.0, tier: .required, minutes: 60
            ),
        ])
        #expect(!(try engine.place(plan: plan, in: Phase6FTestSupport.context(
            commitments: [first, second], items: [a.0, b.0], estimates: [a.1, b.1],
            windows: [try Phase6FTestSupport.window(0, 120)]
        )).candidates.isEmpty))
    }

    @Test("Placement is deterministic under input and grant permutation")
    func sourceOrderingIndependence() throws {
        let first = try Phase6FTestSupport.commitment(1, strength: .required)
        let second = try Phase6FTestSupport.commitment(2, strength: .required)
        let a = try Phase6FTestSupport.item(1, commitment: first, minutes: 60)
        let b = try Phase6FTestSupport.item(2, commitment: second, minutes: 60)
        let grants = [
            try Phase6FTestSupport.durationGrant(
                commitment: first, item: a.0, tier: .required, minutes: 60
            ),
            try Phase6FTestSupport.durationGrant(
                commitment: second, item: b.0, tier: .required, minutes: 60
            ),
        ]
        let one = try engine.place(
            plan: Phase6FTestSupport.plan(grants),
            in: Phase6FTestSupport.context(
                commitments: [first, second], items: [a.0, b.0], estimates: [a.1, b.1],
                windows: [try Phase6FTestSupport.window(0, 180)]
            )
        )
        let two = try engine.place(
            plan: Phase6FTestSupport.plan(grants.reversed()),
            in: Phase6FTestSupport.context(
                commitments: [second, first], items: [b.0, a.0], estimates: [b.1, a.1],
                windows: [try Phase6FTestSupport.window(0, 180)]
            )
        )
        #expect(one == two)
    }

    @Test("Bounded placement search reports its deterministic candidate cap")
    func boundedSearchEvidence() throws {
        let commitments = try (1...8).map {
            try Phase6FTestSupport.commitment($0, strength: .required)
        }
        let values = try commitments.enumerated().map {
            try Phase6FTestSupport.item(
                $0.offset + 1, commitment: $0.element, minutes: 30
            )
        }
        let grants = try zip(commitments, values).map {
            try Phase6FTestSupport.durationGrant(
                commitment: $0.0, item: $0.1.0, tier: .required, minutes: 30
            )
        }
        let result = try engine.place(
            plan: Phase6FTestSupport.plan(grants),
            in: Phase6FTestSupport.context(
                commitments: commitments.reversed(),
                items: values.map(\.0).reversed(),
                estimates: values.map(\.1).reversed(),
                windows: [try Phase6FTestSupport.window(0, 480)]
            )
        )
        #expect(result.candidates.count <= SchedulePlacementEngine.maximumPlacementCandidates)
        #expect(result.searchEvidence.exploredStates <= SchedulePlacementEngine.maximumExploredStates)
        #expect(result.candidates.allSatisfy { draft in
            ProposalValidator().validate(
                candidate: try! ProposalSimulator().simulate(
                    candidate: draft,
                    in: try! Phase6FTestSupport.context(
                        commitments: commitments,
                        items: values.map(\.0), estimates: values.map(\.1),
                        windows: [try! Phase6FTestSupport.window(0, 480)]
                    )
                ),
                in: try! Phase6FTestSupport.context(
                    commitments: commitments,
                    items: values.map(\.0), estimates: values.map(\.1),
                    windows: [try! Phase6FTestSupport.window(0, 480)]
                )
            ) == .valid
        })
    }

    @Test("A placement that uses a flexible protection's last stretch ends its branch at once")
    func flexibleProtectionEndsABranchEarly() throws {
        let commitments = try (1...3).map {
            try Phase6FTestSupport.commitment($0, strength: .required)
        }
        // Work 1 goes first and is the only one that can fill all of 0–120 alone.
        let long = try Phase6FTestSupport.item(1, commitment: commitments[0], minutes: 120)
        let short = try Phase6FTestSupport.item(2, commitment: commitments[1], minutes: 60)
        let other = try Phase6FTestSupport.item(3, commitment: commitments[2], minutes: 60)
        let values = [long, short, other]
        let plan = Phase6FTestSupport.plan(try zip(commitments, values).map {
            try Phase6FTestSupport.durationGrant(
                commitment: $0.0, item: $0.1.0, tier: .required,
                minutes: $0.1.1.planningDuration.minutes
            )
        })
        let protection = FlexibleProtectedCapacity(
            patternID: Phase6DTestSupport.uuid(9_001),
            occurrenceDateKey: "2026-08-12",
            window: try Phase6DTestSupport.interval(0, 120),
            requiredMinutes: 60
        )
        func place(_ protections: [FlexibleProtectedCapacity]) throws -> PlacementResult {
            try engine.place(plan: plan, in: Phase6FTestSupport.context(
                commitments: commitments,
                items: values.map(\.0),
                estimates: values.map(\.1),
                windows: [
                    try Phase6FTestSupport.window(0, 120),
                    try Phase6FTestSupport.window(240, 600),
                ],
                flexibleProtectedCapacities: protections
            ))
        }

        let open = try place([])
        let protected = try place([protection])

        // Neither search stops at a limit, so each covers its whole tree.
        #expect(!open.searchEvidence.limitReached)
        #expect(!protected.searchEvidence.limitReached)
        let keeping = open.candidates.filter {
            FlexibleProtectedCapacityEvaluator.violations(
                constraints: [protection],
                occupiedIntervals: $0.scheduleCandidates.map(\.interval)
            ).isEmpty
        }
        #expect(!keeping.isEmpty)
        #expect(keeping.count < open.candidates.count)
        #expect(protected.candidates.map(\.scheduleCandidates) == keeping.map(\.scheduleCandidates))
        // A check on finished drafts alone would still place the other two below
        // the branch where work 1 takes 0–120.
        #expect(protected.searchEvidence.exploredStates < open.searchEvidence.exploredStates)
    }

    @Test("A movable block inside a flexible protection may move away instead of ending the search")
    func releasedBlockInAFlexibleProtectionStillMoves() throws {
        let commitment = try Phase6FTestSupport.commitment(1, strength: .required)
        let value = try Phase6FTestSupport.item(
            1, commitment: commitment, minutes: 60,
            constraint: .validWindow(Phase6DTestSupport.interval(0, 60))
        )
        let plan = Phase6FTestSupport.plan([
            try Phase6FTestSupport.durationGrant(
                commitment: commitment, item: value.0, tier: .required, minutes: 60
            ),
        ])
        let protection = FlexibleProtectedCapacity(
            patternID: Phase6DTestSupport.uuid(9_002),
            occurrenceDateKey: "2026-08-12",
            window: try Phase6DTestSupport.interval(0, 120),
            requiredMinutes: 60
        )
        // Where it is, the block leaves no hour of 0–120 free. The work must take
        // 0–60, so the plan keeps the hour only if the block moves past 120.
        let movable = try Phase6FTestSupport.block(
            1, 30, 90, policy: .systemMovable(cost: .medium)
        )
        let context = try Phase6FTestSupport.context(
            commitments: [commitment],
            items: [value.0],
            estimates: [value.1],
            windows: [try Phase6FTestSupport.window(0, 240)],
            existingBlocks: [movable],
            flexibleProtectedCapacities: [protection]
        )

        let result = try engine.place(plan: plan, in: context)

        let draft = try #require(result.candidates.first)
        #expect(result.candidates.count == 1)
        #expect(draft.scheduleCandidates.map(\.interval) == [try Phase6DTestSupport.interval(0, 60)])
        let change = try #require(draft.existingBlockChanges.first)
        #expect(change.blockID == movable.blockID)
        #expect(change.after.start >= protection.window.end)
        #expect(ProposalValidator().validate(
            candidate: try ProposalSimulator().simulate(candidate: draft, in: context),
            in: context
        ) == .valid)
    }

    @Test("A usual order that a flexible protection leaves with nothing still hands over to the second order")
    func flexibleProtectionCutStillTriesTheSecondOrder() throws {
        let commitments = try (1...2).map {
            try Phase6FTestSupport.commitment($0, strength: .required)
        }
        // The usual order places the scarcer work 1 first, at an end of 60–240,
        // and that leaves no free hour in 180–240. Only work 2 at 0–120 with work 1
        // right after it keeps that hour, and only the longest-first order reaches it.
        let scarce = try Phase6FTestSupport.item(
            1, commitment: commitments[0], minutes: 60,
            constraint: .validWindow(Phase6DTestSupport.interval(60, 240))
        )
        let long = try Phase6FTestSupport.item(2, commitment: commitments[1], minutes: 120)
        let plan = Phase6FTestSupport.plan([
            try Phase6FTestSupport.durationGrant(
                commitment: commitments[0], item: scarce.0, tier: .required, minutes: 60
            ),
            try Phase6FTestSupport.durationGrant(
                commitment: commitments[1], item: long.0, tier: .required, minutes: 120
            ),
        ])
        let protection = FlexibleProtectedCapacity(
            patternID: Phase6DTestSupport.uuid(9_003),
            occurrenceDateKey: "2026-08-12",
            window: try Phase6DTestSupport.interval(180, 240),
            requiredMinutes: 60
        )
        let context = try Phase6FTestSupport.context(
            commitments: commitments,
            items: [scarce.0, long.0],
            estimates: [scarce.1, long.1],
            windows: [try Phase6FTestSupport.window(0, 240)],
            flexibleProtectedCapacities: [protection]
        )

        let result = try engine.place(plan: plan, in: context)

        // The usual order holds three states, far below its limit, so only its cut
        // lets the second order run.
        let draft = try #require(result.candidates.first)
        #expect(result.candidates.count == 1)
        let placed = Dictionary(uniqueKeysWithValues: draft.scheduleCandidates.map {
            ($0.workItemID, $0.interval)
        })
        let longInterval = try Phase6DTestSupport.interval(0, 120)
        let scarceInterval = try Phase6DTestSupport.interval(120, 180)
        #expect(placed[long.0.id] == longInterval)
        #expect(placed[scarce.0.id] == scarceInterval)
        #expect(ProposalValidator().validate(
            candidate: try ProposalSimulator().simulate(candidate: draft, in: context),
            in: context
        ) == .valid)
    }

    private let engine = SchedulePlacementEngine()

    private func blockedPlacement(
        policy: ExistingBlockPolicy
    ) throws -> PlacementResult {
        let commitment = try Phase6FTestSupport.commitment(1, strength: .required)
        let value = try Phase6FTestSupport.item(1, commitment: commitment, minutes: 120)
        return try engine.place(
            plan: Phase6FTestSupport.plan([
                try Phase6FTestSupport.durationGrant(
                    commitment: commitment, item: value.0,
                    tier: .required, minutes: 120
                ),
            ]),
            in: Phase6FTestSupport.context(
                commitments: [commitment], items: [value.0], estimates: [value.1],
                windows: [try Phase6FTestSupport.window(0, 180)],
                existingBlocks: [try Phase6FTestSupport.block(
                    1, 60, 120, policy: policy
                )]
            )
        )
    }
}
