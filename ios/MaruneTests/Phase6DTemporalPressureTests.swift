import Foundation
import Testing
@testable import Marune

@Suite("Phase 6D Temporal Pressure")
struct Phase6DTemporalPressureTests {
    @Test("Empty work and capacity is complete and normal in every scope")
    func emptyState() throws {
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [], items: [], estimates: [], windows: []
        )
        #expect(pressure.profiles.map(\.scope) == [
            .requiredOnly, .committedMinimums, .desiredPlan,
        ])
        #expect(pressure.profiles.allSatisfy { $0.level == .normal })
        #expect(pressure.profiles.allSatisfy { $0.completeness == .complete })
        #expect(pressure.bottlenecks.isEmpty)
    }

    @Test("Zero demand with positive capacity remains normal")
    func zeroDemand() throws {
        let commitment = try Phase6DTestSupport.commitment(1)
        let item = Phase6DTestSupport.item(1, commitment: commitment)
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment],
            items: [item],
            estimates: [try Phase6DTestSupport.estimate(item, nominal: 0)],
            windows: [try Phase6DTestSupport.window(0, 120)]
        )
        #expect(Phase6DTestSupport.profile(pressure, .requiredOnly).level == .normal)
    }

    @Test("Exact fit has zero slack and is at risk")
    func exactFit() throws {
        let (commitment, item) = try requiredFixture()
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment],
            items: [item],
            estimates: [try Phase6DTestSupport.estimate(item, nominal: 60)],
            windows: [try Phase6DTestSupport.window(0, 60)]
        )
        let profile = Phase6DTestSupport.profile(pressure, .requiredOnly)
        #expect(profile.level == .atRisk)
        #expect(Phase6DTestSupport.horizonCheckpoint(profile).slack.minutes == 0)
    }

    @Test("Ample duration-relative reserve is normal")
    func positiveSlack() throws {
        let (commitment, item) = try requiredFixture()
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment],
            items: [item],
            estimates: [try Phase6DTestSupport.estimate(item, nominal: 60)],
            windows: [try Phase6DTestSupport.window(0, 120)]
        )
        let profile = Phase6DTestSupport.profile(pressure, .requiredOnly)
        #expect(profile.level == .normal)
        #expect(Phase6DTestSupport.horizonCheckpoint(profile).slack.minutes == 60)
    }

    @Test("Negative slack is infeasible")
    func negativeSlack() throws {
        let (commitment, item) = try requiredFixture()
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment],
            items: [item],
            estimates: [try Phase6DTestSupport.estimate(item, nominal: 120)],
            windows: [try Phase6DTestSupport.window(0, 60)]
        )
        let profile = Phase6DTestSupport.profile(pressure, .requiredOnly)
        #expect(profile.level == .infeasible)
        #expect(Phase6DTestSupport.horizonCheckpoint(profile).slack.minutes == -60)
    }

    @Test("Pressure reads planning duration and never nominal duration")
    func planningDurationOnly() throws {
        let (commitment, item) = try requiredFixture()
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment],
            items: [item],
            estimates: [try Phase6DTestSupport.estimate(
                item, nominal: 120, planning: 186
            )],
            windows: [try Phase6DTestSupport.window(0, 150)]
        )
        let checkpoint = Phase6DTestSupport.horizonCheckpoint(
            Phase6DTestSupport.profile(pressure, .requiredOnly)
        )
        #expect(checkpoint.cumulativeDemand.minutes == 186)
        #expect(checkpoint.slack.minutes == -36)
    }

    @Test("Required and desired scopes preserve different feasibility")
    func scopeSeparation() throws {
        let required = try Phase6DTestSupport.commitment(1)
        let desiredTarget = try Phase6DTestSupport.desiredDuration(180)
        let intended = try Phase6DTestSupport.commitment(
            2,
            strength: .intended,
            target: desiredTarget,
            realized: try Phase6DTestSupport.targetDuration(0),
            scheduled: try Phase6DTestSupport.targetDuration(0)
        )
        let requiredItem = Phase6DTestSupport.item(1, commitment: required)
        let desiredItem = Phase6DTestSupport.item(2, commitment: intended)
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [required, intended],
            items: [requiredItem, desiredItem],
            estimates: [
                try Phase6DTestSupport.estimate(requiredItem, nominal: 240),
                try Phase6DTestSupport.estimate(desiredItem, nominal: 180),
            ],
            windows: [try Phase6DTestSupport.window(0, 300)]
        )
        #expect(Phase6DTestSupport.profile(pressure, .requiredOnly).level == .normal)
        #expect(Phase6DTestSupport.profile(pressure, .desiredPlan).level == .infeasible)
    }

    @Test("Committed minimum and desired plan remain distinct")
    func committedMinimumDiffers() throws {
        let target = try Phase6DTestSupport.bandDuration(minimum: 120, desired: 240)
        let commitment = try Phase6DTestSupport.commitment(
            1,
            strength: .intended,
            target: target,
            realized: try Phase6DTestSupport.targetDuration(0),
            scheduled: try Phase6DTestSupport.targetDuration(0)
        )
        let first = Phase6DTestSupport.item(
            1,
            commitment: commitment,
            divisibility: .divisible(minimumChunk: try PlanningDuration(minutes: 15))
        )
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment],
            items: [first],
            estimates: [try Phase6DTestSupport.estimate(first, nominal: 240)],
            windows: [try Phase6DTestSupport.window(0, 200)]
        )
        #expect(Phase6DTestSupport.horizonCheckpoint(
            Phase6DTestSupport.profile(pressure, .committedMinimums)
        ).cumulativeDemand.minutes == 120)
        #expect(Phase6DTestSupport.horizonCheckpoint(
            Phase6DTestSupport.profile(pressure, .desiredPlan)
        ).cumulativeDemand.minutes == 240)
    }

    @Test("Desired-only commitment contributes no minimum pressure")
    func desiredOnlyHasNoMinimumPressure() throws {
        let target = try Phase6DTestSupport.desiredDuration(120)
        let commitment = try Phase6DTestSupport.commitment(
            1,
            strength: .intended,
            target: target,
            realized: try Phase6DTestSupport.targetDuration(0),
            scheduled: try Phase6DTestSupport.targetDuration(0)
        )
        let item = Phase6DTestSupport.item(1, commitment: commitment)
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment], items: [item],
            estimates: [try Phase6DTestSupport.estimate(item, nominal: 120)],
            windows: []
        )
        #expect(Phase6DTestSupport.horizonCheckpoint(
            Phase6DTestSupport.profile(pressure, .committedMinimums)
        ).cumulativeDemand == .zero)
        #expect(Phase6DTestSupport.profile(pressure, .desiredPlan).level == .infeasible)
    }

    @Test("Required work with no target still creates pressure")
    func requiredWithoutTargetStillHasPressure() throws {
        let (commitment, item) = try requiredFixture()
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment], items: [item],
            estimates: [try Phase6DTestSupport.estimate(item, nominal: 90)],
            windows: []
        )
        #expect(commitment.policy.allocationTarget == .none)
        #expect(Phase6DTestSupport.horizonCheckpoint(
            Phase6DTestSupport.profile(pressure, .requiredOnly)
        ).cumulativeDemand.minutes == 90)
        #expect(Phase6DTestSupport.profile(pressure, .requiredOnly).level == .infeasible)
    }

    @Test("Protected time is excluded from normal capacity")
    func protectedExcludedFromCapacity() throws {
        let (commitment, item) = try requiredFixture()
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment], items: [item],
            estimates: [try Phase6DTestSupport.estimate(item, nominal: 90)],
            windows: [
                try Phase6DTestSupport.window(0, 60),
                try Phase6DTestSupport.window(60, 180, .protected),
            ]
        )
        let checkpoint = Phase6DTestSupport.horizonCheckpoint(
            Phase6DTestSupport.profile(pressure, .requiredOnly)
        )
        #expect(checkpoint.cumulativeCapacity.minutes == 60)
        #expect(checkpoint.slack.minutes == -30)
    }

    @Test("Unavailable time is excluded from capacity")
    func unavailableExcludedFromCapacity() throws {
        let (commitment, item) = try requiredFixture()
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment], items: [item],
            estimates: [try Phase6DTestSupport.estimate(item, nominal: 90)],
            windows: [
                try Phase6DTestSupport.window(0, 60),
                try Phase6DTestSupport.window(60, 180, .unavailable),
            ]
        )
        #expect(Phase6DTestSupport.horizonCheckpoint(
            Phase6DTestSupport.profile(pressure, .requiredOnly)
        ).cumulativeCapacity.minutes == 60)
    }

    @Test("Valid-window closure reveals a bottleneck hidden by weekly total")
    func criticalBoundaryCoverage() throws {
        let commitment = try Phase6DTestSupport.commitment(1)
        let valid = try Phase6DTestSupport.interval(1_440, 1_620)
        let item = Phase6DTestSupport.item(
            1, commitment: commitment, constraint: .validWindow(valid)
        )
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment], items: [item],
            estimates: [try Phase6DTestSupport.estimate(item, nominal: 180)],
            windows: [
                ResourceWindow(
                    interval: try Phase6DTestSupport.interval(1_440, 1_560),
                    kind: .allocatable
                ),
                try Phase6DTestSupport.window(3_000, 3_480),
            ]
        )
        let profile = Phase6DTestSupport.profile(pressure, .requiredOnly)
        let closure = profile.checkpoints.first { $0.kind == .validWindowClosure }
        #expect(closure?.cumulativeCapacity.minutes == 120)
        #expect(closure?.slack.minutes == -60)
        #expect(profile.level == .infeasible)
        #expect(pressure.bottlenecks.contains { $0.kind == .validWindowClosure })
    }

    @Test("Multiple deadlines evaluate cumulative demand")
    func multipleDeadlines() throws {
        let commitment = try Phase6DTestSupport.commitment(1)
        let first = Phase6DTestSupport.item(
            1,
            commitment: commitment,
            constraint: .mustFinishBy(Phase6DTestSupport.date(120))
        )
        let second = Phase6DTestSupport.item(
            2,
            commitment: commitment,
            constraint: .mustFinishBy(Phase6DTestSupport.date(240))
        )
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment], items: [first, second],
            estimates: [
                try Phase6DTestSupport.estimate(first, nominal: 90),
                try Phase6DTestSupport.estimate(second, nominal: 120),
            ],
            windows: [try Phase6DTestSupport.window(0, 180)]
        )
        let deadlines = Phase6DTestSupport.profile(pressure, .requiredOnly)
            .checkpoints.filter { $0.kind == .deadline }
        #expect(deadlines.map(\.cumulativeDemand.minutes) == [90, 210])
        #expect(deadlines.map(\.slack.minutes) == [30, -30])
    }

    @Test("Dependency and latest-feasible boundaries are represented")
    func dependencyBoundaries() throws {
        let commitment = try Phase6DTestSupport.commitment(1)
        let upstream = Phase6DTestSupport.item(1, commitment: commitment)
        let downstream = Phase6DTestSupport.item(
            2,
            commitment: commitment,
            dependencies: [upstream.id],
            constraint: .mustFinishBy(Phase6DTestSupport.date(240))
        )
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment], items: [downstream, upstream],
            estimates: [
                try Phase6DTestSupport.estimate(upstream, nominal: 60),
                try Phase6DTestSupport.estimate(downstream, nominal: 120),
            ],
            windows: [try Phase6DTestSupport.window(0, 240)]
        )
        let kinds = Set(Phase6DTestSupport.profile(
            pressure, .requiredOnly
        ).checkpoints.map(\.kind))
        #expect(kinds.contains(.dependencyBoundary))
        #expect(kinds.contains(.latestFeasibleStart))
    }

    @Test("Missing demand remains incomplete and no duration is fabricated")
    func missingDemandNotFabricated() throws {
        let commitment = try Phase6DTestSupport.commitment(1)
        let item = Phase6DTestSupport.item(
            1,
            commitment: commitment,
            constraint: .mustFinishBy(Phase6DTestSupport.date(120))
        )
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment], items: [item], estimates: [], windows: []
        )
        let profile = Phase6DTestSupport.profile(pressure, .requiredOnly)
        #expect(profile.level == .atRisk)
        #expect(profile.completeness == .incomplete(
            missingDemandWorkItemIDs: [item.id],
            unknownTargetCommitmentIDs: []
        ))
        #expect(Phase6DTestSupport.horizonCheckpoint(profile).cumulativeDemand == .zero)
        #expect(profile.checkpoints.contains {
            $0.kind == .deadline && $0.workItemIDs == [item.id]
                && $0.cumulativeDemand == .zero
        })
    }

    @Test("Occurrence target without enough concrete items remains incomplete")
    func occurrenceMappingStaysUnknown() throws {
        let target = try Phase6DTestSupport.desiredOccurrences(2)
        let commitment = try Phase6DTestSupport.commitment(
            1,
            strength: .intended,
            target: target,
            realized: try Phase6DTestSupport.targetOccurrences(0),
            scheduled: try Phase6DTestSupport.targetOccurrences(0)
        )
        let item = Phase6DTestSupport.item(1, commitment: commitment)
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment], items: [item],
            estimates: [try Phase6DTestSupport.estimate(item, nominal: 30)],
            windows: [try Phase6DTestSupport.window(0, 60)]
        )
        #expect(Phase6DTestSupport.profile(
            pressure, .desiredPlan
        ).completeness == .incomplete(
            missingDemandWorkItemIDs: [],
            unknownTargetCommitmentIDs: [commitment.id]
        ))
    }

    @Test("Optional work is visible only in desired scope")
    func optionalIsNotRequired() throws {
        let target = try Phase6DTestSupport.desiredDuration(60)
        let commitment = try Phase6DTestSupport.commitment(
            1,
            strength: .optional,
            target: target,
            realized: try Phase6DTestSupport.targetDuration(0),
            scheduled: try Phase6DTestSupport.targetDuration(0)
        )
        let item = Phase6DTestSupport.item(1, commitment: commitment)
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [commitment], items: [item],
            estimates: [try Phase6DTestSupport.estimate(item, nominal: 60)],
            windows: []
        )
        #expect(Phase6DTestSupport.profile(pressure, .requiredOnly).level == .normal)
        #expect(Phase6DTestSupport.profile(pressure, .committedMinimums).level == .normal)
        #expect(Phase6DTestSupport.profile(pressure, .desiredPlan).level == .infeasible)
    }

    @Test("Input permutation produces identical pressure, ordering, and evidence")
    func deterministicPermutation() throws {
        let firstCommitment = try Phase6DTestSupport.commitment(1)
        let secondCommitment = try Phase6DTestSupport.commitment(2)
        let first = Phase6DTestSupport.item(1, commitment: firstCommitment)
        let second = Phase6DTestSupport.item(2, commitment: secondCommitment)
        let estimates = [
            try Phase6DTestSupport.estimate(first, nominal: 60),
            try Phase6DTestSupport.estimate(second, nominal: 30),
        ]
        let windows = [
            try Phase6DTestSupport.window(0, 40),
            try Phase6DTestSupport.window(60, 120),
        ]
        let one = try Phase6DTestSupport.pressure(
            commitments: [firstCommitment, secondCommitment],
            items: [first, second], estimates: estimates, windows: windows
        )
        let two = try Phase6DTestSupport.pressure(
            commitments: [secondCommitment, firstCommitment],
            items: [second, first],
            estimates: estimates.reversed(), windows: windows.reversed()
        )
        #expect(one == two)
    }

    @Test("Bottleneck retains canonical typed work identities")
    func bottleneckEvidence() throws {
        let firstCommitment = try Phase6DTestSupport.commitment(1)
        let secondCommitment = try Phase6DTestSupport.commitment(2)
        let first = Phase6DTestSupport.item(2, commitment: firstCommitment)
        let second = Phase6DTestSupport.item(1, commitment: secondCommitment)
        let pressure = try Phase6DTestSupport.pressure(
            commitments: [firstCommitment, secondCommitment],
            items: [first, second],
            estimates: [
                try Phase6DTestSupport.estimate(first, nominal: 60),
                try Phase6DTestSupport.estimate(second, nominal: 60),
            ],
            windows: [try Phase6DTestSupport.window(0, 90)]
        )
        let horizon = pressure.bottlenecks.first {
            $0.scope == .requiredOnly && $0.kind == .horizonEnd
        }
        #expect(horizon?.workItemIDs == [second.id, first.id])
        #expect(horizon?.slack.minutes == -30)
    }

    private func requiredFixture() throws -> (ResolvedCommitment, PlanningWorkItem) {
        let commitment = try Phase6DTestSupport.commitment(1)
        return (commitment, Phase6DTestSupport.item(1, commitment: commitment))
    }
}
