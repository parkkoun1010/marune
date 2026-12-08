import Foundation
import Testing
@testable import Marune

struct Phase6BCommitmentResolverTests {
    @Test("Persistent explicit intent resolves with exact provenance")
    func persistentExplicitIntent() throws {
        let intent = try Phase6BTestSupport.intent(
            source: .explicit(sourceID: Phase6BTestSupport.explicitID),
            strength: .optional,
            role: .focus,
            target: .desired(.duration(try PlanningDuration(minutes: 480)))
        )
        let commitments = try resolve(Phase6BTestSupport.snapshot(intents: [intent]))
        let commitment = try #require(commitments.first {
            $0.source == .explicit(sourceID: Phase6BTestSupport.explicitID)
        })

        #expect(commitment.policy == intent.policy)
        #expect(commitment.intentSource == .explicitPersistent)
        #expect(commitment.coverage.projected == nil)
        #expect(commitment.coverage.desiredDeficit == nil)
    }

    @Test("Current horizon override wins without changing persistent input")
    func horizonOverrideWins() throws {
        let source = CommitmentSource.routine(routineID: Phase6BTestSupport.routineID)
        let persistent = try Phase6BTestSupport.intent(
            source: source,
            target: .desired(try .occurrences(3))
        )
        let override = try Phase6BTestSupport.intent(
            source: source,
            target: .desired(try .occurrences(2)),
            provenance: .horizonOverride,
            scope: .horizonOverride(Phase6BTestSupport.horizon)
        )
        let snapshot = Phase6BTestSupport.snapshot(intents: [persistent, override])
        let commitment = try #require(resolve(snapshot).first { $0.source == source })
        let expectedTarget = try TargetAmount.occurrences(2)

        #expect(commitment.policy.allocationTarget.desired == expectedTarget)
        #expect(commitment.intentSource == .horizonOverride)
        #expect(snapshot.intentInputs.contains(persistent))
        #expect(snapshot.intentInputs.contains(override))
    }

    @Test("Expired horizon override is ignored in favor of persistent intent")
    func expiredHorizonOverrideIsIgnored() throws {
        let source = CommitmentSource.routine(routineID: Phase6BTestSupport.routineID)
        let persistent = try Phase6BTestSupport.intent(
            source: source,
            target: .desired(try .occurrences(3))
        )
        let expiredInterval = DateInterval(
            start: Phase6BTestSupport.now.addingTimeInterval(-7_200),
            end: Phase6BTestSupport.now.addingTimeInterval(-3_600)
        )
        let expired = try Phase6BTestSupport.intent(
            source: source,
            target: .desired(try .occurrences(1)),
            provenance: .horizonOverride,
            scope: .horizonOverride(expiredInterval)
        )
        let expected = try TargetAmount.occurrences(3)
        let commitment = try #require(resolve(
            Phase6BTestSupport.snapshot(intents: [expired, persistent])
        ).first { $0.source == source })

        #expect(commitment.policy.allocationTarget.desired == expected)
        #expect(commitment.intentSource == .explicitPersistent)
    }

    @Test("Routine fallback is intended maintain desired occurrences with no minimum")
    func routineFallback() throws {
        let source = CommitmentSource.routine(routineID: Phase6BTestSupport.routineID)
        let commitment = try #require(resolve(Phase6BTestSupport.snapshot()).first {
            $0.source == source
        })
        let expectedTarget = try TargetAmount.occurrences(3)

        #expect(commitment.policy.strength == .intended)
        #expect(commitment.policy.role == .maintain)
        #expect(commitment.policy.horizon == .weekly)
        #expect(commitment.policy.allocationTarget.minimum == nil)
        #expect(commitment.policy.allocationTarget.desired == expectedTarget)
        #expect(commitment.intentSource == .routineTarget)
    }

    /// Since step 1 a project's deadline makes no commitment by itself; the project carries its
    /// tasks due within 7 days at its own level, and their demand becomes its target later.
    @Test("A project carrying a due task never fabricates required strength or a target")
    func deadlineDoesNotImplyRequired() throws {
        let source = CommitmentSource.project(projectID: Phase6BTestSupport.projectID)
        let commitment = try #require(resolve(Phase6BTestSupport.snapshot()).first {
            $0.source == source
        })

        #expect(commitment.policy.strength == .intended)
        #expect(commitment.policy.allocationTarget == .none)
        #expect(commitment.intentSource == .itemLevel)
        #expect(commitment.coverage == .none)
    }

    /// Step 1 S3: a deadline alone no longer makes a project a commitment with no target, which
    /// planned nothing. Its tasks due within 7 days join the week instead.
    @Test("A project with a deadline and no task in the week is no commitment")
    func aDeadlineAloneIsNoCommitment() throws {
        let snapshot = Phase6BTestSupport.snapshot(source: Phase6BTestSupport.source(
            steps: [Phase6BTestSupport.step(status: .completed)]
        ))

        #expect(try !resolve(snapshot).contains {
            $0.source == .project(projectID: Phase6BTestSupport.projectID)
        })
    }

    @Test("Required commitment with no allocation target is valid")
    func requiredWithoutTarget() throws {
        let source = CommitmentSource.explicit(sourceID: Phase6BTestSupport.explicitID)
        let intent = try Phase6BTestSupport.intent(
            source: source,
            strength: .required,
            role: .maintain,
            target: .none
        )
        let commitment = try #require(resolve(
            Phase6BTestSupport.snapshot(intents: [intent])
        ).first { $0.source == source })

        #expect(commitment.policy.strength == .required)
        #expect(commitment.policy.allocationTarget == .none)
        #expect(commitment.coverage.minimumDeficit == nil)
        #expect(commitment.coverage.desiredDeficit == nil)
    }

    @Test("Band coverage computes exact minimum and desired deficits")
    func bandDeficits() throws {
        let source = CommitmentSource.routine(routineID: Phase6BTestSupport.routineID)
        let intent = try Phase6BTestSupport.intent(
            source: source,
            target: .band(try AllocationTargetBand(
                minimum: .duration(try PlanningDuration(minutes: 240)),
                desired: .duration(try PlanningDuration(minutes: 480))
            ))
        )
        let reality = Phase6BTestSupport.source(
            blocks: [Phase6BTestSupport.block(minutes: 120)],
            executions: [Phase6BTestSupport.execution(actualDurationSeconds: 3_600)],
            externalEvents: []
        )
        let commitment = try #require(resolve(
            Phase6BTestSupport.snapshot(source: reality, intents: [intent])
        ).first { $0.source == source })

        #expect(commitment.coverage.realized == .duration(try PlanningDuration(minutes: 60)))
        #expect(commitment.coverage.alreadyScheduled == .duration(try PlanningDuration(minutes: 120)))
        #expect(commitment.coverage.projected == .duration(try PlanningDuration(minutes: 180)))
        #expect(commitment.coverage.minimumDeficit == .duration(try PlanningDuration(minutes: 60)))
        #expect(commitment.coverage.desiredDeficit == .duration(try PlanningDuration(minutes: 300)))
    }

    @Test("Ahead coverage clamps desired deficit to zero")
    func aheadDeficit() throws {
        let source = CommitmentSource.routine(routineID: Phase6BTestSupport.routineID)
        let intent = try Phase6BTestSupport.intent(
            source: source,
            target: .desired(try .occurrences(1))
        )
        // A routine's amount is its own weekly target since step 1, so the routine wants one.
        let commitment = try #require(resolve(Phase6BTestSupport.snapshot(
            source: Phase6BTestSupport.source(routines: [Phase6BTestSupport.routine(target: 1)]),
            intents: [intent]
        )).first { $0.source == source })
        let expectedProjected = try TargetAmount.occurrences(2)
        let expectedDeficit = try TargetAmount.occurrences(0)

        #expect(commitment.coverage.projected == expectedProjected)
        #expect(commitment.coverage.minimumDeficit == nil)
        #expect(commitment.coverage.desiredDeficit == expectedDeficit)
    }

    @Test("Desired-only duration never fabricates minimum deficit")
    func desiredOnlyNoMinimum() throws {
        let source = CommitmentSource.routine(routineID: Phase6BTestSupport.routineID)
        let intent = try Phase6BTestSupport.intent(
            source: source,
            target: .desired(.duration(try PlanningDuration(minutes: 480)))
        )
        let commitment = try #require(resolve(
            Phase6BTestSupport.snapshot(intents: [intent])
        ).first { $0.source == source })

        #expect(commitment.policy.allocationTarget.minimum == nil)
        #expect(commitment.coverage.minimumDeficit == nil)
        #expect(commitment.coverage.desiredDeficit == .duration(try PlanningDuration(minutes: 360)))
    }

    @Test("No target remains no target without coverage fabrication")
    func noTargetNoCoverage() throws {
        // A routine plans its own weekly target whatever its row says since step 1, so an item that
        // takes its row's target stands in.
        let source = CommitmentSource.explicit(sourceID: Phase6BTestSupport.explicitID)
        let intent = try Phase6BTestSupport.intent(source: source, target: .none)
        let commitment = try #require(resolve(
            Phase6BTestSupport.snapshot(intents: [intent])
        ).first { $0.source == source })

        #expect(commitment.coverage == .none)
    }

    @Test("Commitment identity and ordering are stable across input permutations")
    func stableIdentityAndOrdering() throws {
        let explicitSource = CommitmentSource.explicit(sourceID: Phase6BTestSupport.explicitID)
        let explicit = try Phase6BTestSupport.intent(
            source: explicitSource,
            target: .desired(try .occurrences(2))
        )
        let forward = try resolve(Phase6BTestSupport.snapshot(intents: [explicit]))
        let reversedSource = Phase6BTestSupport.source(
            projects: Phase6BTestSupport.source().projects.reversed(),
            steps: Phase6BTestSupport.source().projectSteps.reversed(),
            routines: Phase6BTestSupport.source().routines.reversed(),
            blocks: Phase6BTestSupport.source().scheduledBlocks.reversed(),
            executions: Phase6BTestSupport.source().executions.reversed(),
            externalEvents: Phase6BTestSupport.source().externalEvents.reversed()
        )
        let reversed = try resolve(Phase6BTestSupport.snapshot(
            source: reversedSource,
            intents: [explicit]
        ))

        #expect(forward == reversed)
        #expect(forward.map(\.id) == forward.map(\.id).sorted())
        #expect(forward.first { $0.source == explicitSource }?.id
            == CommitmentResolver.commitmentID(for: explicitSource))
    }

    @Test("Conflicting intents at the same precedence fail explicitly")
    func ambiguousIntent() throws {
        let source = CommitmentSource.routine(routineID: Phase6BTestSupport.routineID)
        let first = try Phase6BTestSupport.intent(
            source: source,
            target: .desired(try .occurrences(2))
        )
        let second = try Phase6BTestSupport.intent(
            source: source,
            target: .desired(try .occurrences(3))
        )

        #expect(throws: PlanningError.ambiguousCommitmentIntent(source)) {
            try resolve(Phase6BTestSupport.snapshot(intents: [first, second]))
        }
    }

    private func resolve(_ snapshot: PlanningSnapshot) throws -> [ResolvedCommitment] {
        try CommitmentResolver(calendar: Phase6BTestSupport.calendar()).resolve(snapshot: snapshot)
    }
}
