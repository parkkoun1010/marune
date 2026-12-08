import Foundation
import Testing
@testable import Marune

@Suite("Phase 6E Required allocation and resolution")
struct Phase6ERequiredAllocationTests {
    @Test("MAR-ALLOC-013 required infeasibility returns resolution, not a plan")
    func requiredInfeasible() throws {
        let commitment = try Phase6ETestSupport.commitment(
            1,
            strength: .required
        )
        let (item, estimate) = try Phase6ETestSupport.item(
            1,
            commitment: commitment,
            minutes: 360
        )
        let outcome = try engine.allocate(context: Phase6ETestSupport.context(
            commitments: [commitment],
            items: [item],
            estimates: [estimate],
            allocatableMinutes: 300
        ))
        #expect(Phase6ETestSupport.plans(outcome).isEmpty)
        #expect(Phase6ETestSupport.resolutions(outcome).contains {
            $0.kind == .changeScope
        })
    }

    @Test("MAR-ALLOC-014 protected capacity is an explicit resolution option")
    func protectedTimeRequiresResolution() throws {
        let commitment = try Phase6ETestSupport.commitment(1, strength: .required)
        let (item, estimate) = try Phase6ETestSupport.item(
            1,
            commitment: commitment,
            minutes: 360
        )
        let outcome = try engine.allocate(context: Phase6ETestSupport.context(
            commitments: [commitment],
            items: [item],
            estimates: [estimate],
            allocatableMinutes: 300,
            protectedMinutes: 120
        ))
        let options = Phase6ETestSupport.resolutions(outcome)
        #expect(options.contains { $0.kind == .allowProtectedTime })
        #expect(Phase6ETestSupport.plans(outcome).isEmpty)
    }

    @Test("Immutable constraints never become move options")
    func immutableConstraintIsNotMovable() throws {
        let commitment = try Phase6ETestSupport.commitment(1, strength: .required)
        let (item, estimate) = try Phase6ETestSupport.item(
            1,
            commitment: commitment,
            minutes: 120
        )
        let block = ExistingBlockResource(
            blockID: Phase6DTestSupport.uuid(900),
            interval: try Phase6DTestSupport.interval(0, 60),
            policy: .immutable,
            occupiesCapacity: true
        )
        let outcome = try engine.allocate(context: Phase6ETestSupport.context(
            commitments: [commitment], items: [item], estimates: [estimate],
            allocatableMinutes: 60, existingBlocks: [block]
        ))
        #expect(!Phase6ETestSupport.resolutions(outcome).contains {
            $0.kind == .moveUserAdjustableConstraint
        })
    }

    @Test("User-adjustable constraint may be presented but is not moved")
    func userAdjustableConstraintOption() throws {
        let commitment = try Phase6ETestSupport.commitment(1, strength: .required)
        let (item, estimate) = try Phase6ETestSupport.item(
            1,
            commitment: commitment,
            minutes: 120
        )
        let block = ExistingBlockResource(
            blockID: Phase6DTestSupport.uuid(901),
            interval: try Phase6DTestSupport.interval(0, 60),
            policy: .userAdjustable,
            occupiesCapacity: true
        )
        let outcome = try engine.allocate(context: Phase6ETestSupport.context(
            commitments: [commitment], items: [item], estimates: [estimate],
            allocatableMinutes: 60, existingBlocks: [block]
        ))
        #expect(Phase6ETestSupport.resolutions(outcome).contains {
            $0.kind == .moveUserAdjustableConstraint
        })
    }

    @Test("Required target none still allocates actual planning demand")
    func requiredTargetNone() throws {
        let commitment = try Phase6ETestSupport.commitment(1, strength: .required)
        let (item, estimate) = try Phase6ETestSupport.item(
            1,
            commitment: commitment,
            minutes: 90
        )
        let plan = try #require(Phase6ETestSupport.plans(try engine.allocate(
            context: Phase6ETestSupport.context(
                commitments: [commitment], items: [item], estimates: [estimate],
                allocatableMinutes: 180
            )
        )).first)
        #expect(plan.grants.count == 1)
        #expect(plan.grants[0].tier == .required)
        #expect(plan.grants[0].amount == .duration(try PlanningDuration(minutes: 90)))
        #expect(plan.grants[0].scheduleCandidate == nil)
    }

    @Test("Required dependency closure is protected at the required tier")
    func requiredDependencyChain() throws {
        let dependencyCommitment = try Phase6ETestSupport.durationCommitment(
            1, role: .maintain, desired: 60
        )
        let required = try Phase6ETestSupport.commitment(2, strength: .required)
        let (upstream, upstreamEstimate) = try Phase6ETestSupport.item(
            1, commitment: dependencyCommitment, minutes: 60
        )
        let (downstream, downstreamEstimate) = try Phase6ETestSupport.item(
            2,
            commitment: required,
            minutes: 60,
            dependencies: [upstream.id]
        )
        let plan = try #require(Phase6ETestSupport.plans(try engine.allocate(
            context: Phase6ETestSupport.context(
                commitments: [required, dependencyCommitment],
                items: [downstream, upstream],
                estimates: [downstreamEstimate, upstreamEstimate],
                allocatableMinutes: 180
            )
        )).first)
        #expect(plan.grants.filter { $0.tier == .required }.map(\.workItemID)
            == [upstream.id, downstream.id])
    }

    @Test("Missing required demand is visible and never fabricated")
    func missingRequiredDemand() throws {
        let commitment = try Phase6ETestSupport.commitment(1, strength: .required)
        let (item, _) = try Phase6ETestSupport.item(
            1, commitment: commitment, minutes: 60
        )
        let outcome = try engine.allocate(context: Phase6ETestSupport.context(
            commitments: [commitment], items: [item], estimates: [],
            allocatableMinutes: 600
        ))
        let option = try #require(Phase6ETestSupport.resolutions(outcome).first)
        #expect(option.kind == .provideMissingInformation)
        #expect(option.workItemIDs == [item.id])
        #expect(Phase6ETestSupport.plans(outcome).isEmpty)
    }

    @Test("Exact fit and at-risk pressure still protect required work")
    func requiredAtRiskExactFit() throws {
        let commitment = try Phase6ETestSupport.commitment(1, strength: .required)
        let (item, estimate) = try Phase6ETestSupport.item(
            1, commitment: commitment, minutes: 60
        )
        let context = try Phase6ETestSupport.context(
            commitments: [commitment], items: [item], estimates: [estimate],
            allocatableMinutes: 60
        )
        #expect(context.timeState.temporalPressure.profiles.first {
            $0.scope == .requiredOnly
        }?.level == .atRisk)
        let plan = try #require(Phase6ETestSupport.plans(
            try engine.allocate(context: context)
        ).first)
        #expect(plan.grants.map(\.tier) == [.required])
        #expect(plan.tradeoffs.contains { $0.kind == .temporalRisk })
    }

    @Test("Required allocation uses planningDuration and never nominalDuration")
    func planningDurationOnly() throws {
        let commitment = try Phase6ETestSupport.commitment(1, strength: .required)
        let (item, base) = try Phase6ETestSupport.item(
            1, commitment: commitment, minutes: 120
        )
        let estimate = DemandEstimate(
            workItemID: item.id,
            nominalDuration: try PlanningDuration(minutes: 60),
            planningDuration: base.planningDuration,
            confidence: .high,
            evidence: base.evidence
        )
        let plan = try #require(Phase6ETestSupport.plans(try engine.allocate(
            context: Phase6ETestSupport.context(
                commitments: [commitment], items: [item], estimates: [estimate],
                allocatableMinutes: 150
            )
        )).first)
        #expect(plan.grants[0].amount == .duration(try PlanningDuration(minutes: 120)))
    }

    @Test("Deadline-bound required infeasibility exposes deadline resolution")
    func deadlineResolution() throws {
        let commitment = try Phase6ETestSupport.commitment(1, strength: .required)
        let (item, estimate) = try Phase6ETestSupport.item(
            1,
            commitment: commitment,
            minutes: 120,
            constraint: .mustFinishBy(Phase6DTestSupport.date(60))
        )
        let outcome = try engine.allocate(context: Phase6ETestSupport.context(
            commitments: [commitment], items: [item], estimates: [estimate],
            allocatableMinutes: 60
        ))
        #expect(Phase6ETestSupport.resolutions(outcome).contains {
            $0.kind == .changeDeadline
        })
    }

    private let engine = AllocationPolicyEngine()
}
