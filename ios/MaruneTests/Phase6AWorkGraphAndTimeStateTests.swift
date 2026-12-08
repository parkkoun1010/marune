import Foundation
import Testing
@testable import Marune

struct Phase6AWorkGraphAndTimeStateTests {
    @Test("Empty WorkGraph is an explicitly valid DAG")
    func emptyGraph() throws {
        let graph = try WorkGraph(items: [])
        #expect(graph.isEmpty)
        #expect(graph.items.isEmpty)
    }

    @Test("Simple and multi-branch DAGs validate deterministically")
    func validDAGs() throws {
        let a = item("a")
        let b = item("b", dependencies: [a.id])
        let c = item("c", dependencies: [a.id])
        let d = item("d", dependencies: [b.id, c.id])

        let simple = try WorkGraph(items: [b, a])
        let multiBranch = try WorkGraph(items: [d, c, a, b])

        #expect(simple.items.map(\.id) == [a.id, b.id])
        #expect(multiBranch.items.map(\.id) == [a.id, b.id, c.id, d.id])
    }

    @Test("Self-cycle is an invariant failure")
    func selfCycle() {
        let id = WorkItemID(rawValue: "self")
        let value = item("self", dependencies: [id])
        #expect(throws: PlanningError.cyclicWorkGraph([id])) {
            try WorkGraph(items: [value])
        }
    }

    @Test("Indirect cycle is an invariant failure")
    func indirectCycle() {
        let a = WorkItemID(rawValue: "a")
        let b = WorkItemID(rawValue: "b")
        let c = WorkItemID(rawValue: "c")
        let items = [
            item("a", dependencies: [c]),
            item("b", dependencies: [a]),
            item("c", dependencies: [b]),
        ]
        #expect(throws: PlanningError.cyclicWorkGraph([a, b, c])) {
            try WorkGraph(items: items)
        }
    }

    @Test("Missing dependency is not silently dropped")
    func missingDependency() {
        let missing = WorkItemID(rawValue: "missing")
        #expect(throws: PlanningError.missingWorkItem(missing)) {
            try WorkGraph(items: [item("a", dependencies: [missing])])
        }
    }

    @Test("Time State V1 contains exactly the three frozen core dimensions")
    func exactCoreTimeState() throws {
        let value = try timeState()
        let labels = Set(Mirror(reflecting: value).children.compactMap(\.label))

        #expect(labels == [
            "temporalPressure",
            "sustainabilityState",
            "allocationAlignment",
        ])
        #expect(Mirror(reflecting: value).children.count == 3)
    }

    @Test("Sustainability unknown is not stable")
    func sustainabilityUnknown() {
        #expect(SustainabilityLevel.unknown != .stable)
        let unknown = SustainabilityState(
            level: .unknown,
            evidence: [.insufficientEvidence],
            confidence: .unknown
        )
        let stable = SustainabilityState(
            level: .stable,
            evidence: [.protectedTimePreserved],
            confidence: .high
        )
        #expect(unknown != stable)
    }

    @Test("Pressure contracts represent all scopes, boundaries, and negative slack")
    func pressureContracts() throws {
        let scopes: Set<PressureScope> = [
            .requiredOnly,
            .committedMinimums,
            .desiredPlan,
        ]
        let kinds: Set<PressureBoundaryKind> = [
            .deadline,
            .validWindowClosure,
            .latestFeasibleStart,
            .dependencyBoundary,
            .horizonEnd,
        ]
        let checkpoint = try PressureCheckpoint(
            boundary: Date(timeIntervalSince1970: 1_000),
            kind: .deadline,
            cumulativeDemand: duration(180),
            cumulativeCapacity: duration(120)
        )

        #expect(scopes.count == 3)
        #expect(kinds.count == 5)
        #expect(checkpoint.slack == TimeSlack(minutes: -60))
    }

    @Test("Temporal Pressure demand contract uses planningDuration")
    func demandUsesPlanningDuration() throws {
        let expectedPlanningDuration = try duration(90)
        let estimate = DemandEstimate(
            workItemID: WorkItemID(rawValue: "work"),
            nominalDuration: try duration(60),
            planningDuration: expectedPlanningDuration,
            confidence: .low,
            evidence: [.conservativeAdjustment]
        )
        #expect(estimate.durationForTemporalPressure == expectedPlanningDuration)
        #expect(estimate.durationForTemporalPressure != estimate.nominalDuration)
    }

    @Test("Protected resource is distinct from allocatable resource")
    func protectedResource() {
        #expect(ResourceWindowKind.protected != .allocatable)
        #expect(ExistingBlockPolicy.systemMovable(cost: .high)
            != ExistingBlockPolicy.userAdjustable)
    }

    private func item(
        _ value: String,
        dependencies: Set<WorkItemID> = []
    ) -> PlanningWorkItem {
        PlanningWorkItem(
            id: WorkItemID(rawValue: value),
            commitmentID: CommitmentID(rawValue: "commitment-\(value)"),
            source: .explicit(sourceID: UUID(
                uuidString: "00000000-0000-0000-0000-000000000000"
            )!),
            kind: .normal,
            dependencies: dependencies,
            divisibility: .atomic,
            executionConstraint: .unconstrained
        )
    }

    private func duration(_ minutes: Int) throws -> PlanningDuration {
        try PlanningDuration(minutes: minutes)
    }

    private func timeState() throws -> PlanningTimeState {
        PlanningTimeState(
            temporalPressure: TemporalPressure(profiles: [], bottlenecks: []),
            sustainabilityState: SustainabilityState(
                level: .unknown,
                evidence: [.insufficientEvidence],
                confidence: .unknown
            ),
            allocationAlignment: try AllocationAlignment(commitments: [])
        )
    }
}
