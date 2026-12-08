import Foundation
import Testing
@testable import Marune

@Suite("Phase 8C-A.3 candidate-time capacity")
struct Phase8CA3CandidateCapacityTests {
    @Test("default planning requests preserve the explicit-facts-only contract")
    func defaultRequestDoesNotInventCapacity() async throws {
        let reader = Phase6BSnapshotReader(source: emptySource())
        let builder = PlanningContextBuilder(
            sourceReader: reader,
            calendar: Phase6BTestSupport.calendar()
        )

        let result = try await builder.build(request: PlanningRequest(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon
        ))

        #expect(result.scope.capacityAuthority == .explicitFactsOnly)
        #expect(result.context.resources.windows.isEmpty)
    }

    @Test("an explicit user planning request derives the bounded free complement")
    func explicitUserRequestDerivesCandidateTime() async throws {
        let reader = Phase6BSnapshotReader(source: emptySource())
        let builder = PlanningContextBuilder(
            sourceReader: reader,
            calendar: Phase6BTestSupport.calendar()
        )

        let result = try await builder.build(request: PlanningRequest(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon,
            capacityAuthority: .userRequestedCandidateTime
        ))

        #expect(result.scope.capacityAuthority == .userRequestedCandidateTime)
        #expect(result.context.resources.windows == [ResourceWindow(
            interval: try PlanningTimeInterval(
                start: Phase6BTestSupport.horizon.start,
                end: Phase6BTestSupport.horizon.end
            ),
            kind: .allocatable,
            source: .derivedCandidateTime
        )])
    }

    @Test("protected and unavailable facts cut exact half-open holes in candidate time")
    func occupiedRealityCutsCandidateComplement() throws {
        let horizon = try interval(0, 8)
        let base = ResourceModel(
            horizon: horizon,
            windows: [
                ResourceWindow(interval: try interval(2, 3), kind: .protected),
                ResourceWindow(interval: try interval(5, 7), kind: .unavailable),
            ],
            existingBlocks: []
        )

        let result = try CandidateTimeCapacityDeriver().derive(
            from: base,
            authority: .userRequestedCandidateTime
        )

        #expect(result.windows == [
            ResourceWindow(
                interval: try interval(0, 2),
                kind: .allocatable,
                source: .derivedCandidateTime
            ),
            ResourceWindow(
                interval: try interval(2, 3),
                kind: .protected,
                source: .explicitResourceFact
            ),
            ResourceWindow(
                interval: try interval(3, 5),
                kind: .allocatable,
                source: .derivedCandidateTime
            ),
            ResourceWindow(
                interval: try interval(5, 7),
                kind: .unavailable,
                source: .explicitResourceFact
            ),
            ResourceWindow(
                interval: try interval(7, 8),
                kind: .allocatable,
                source: .derivedCandidateTime
            ),
        ])
    }

    @Test("explicit allocatable facts keep their source inside candidate capacity")
    func explicitAllocatableSourceIsPreserved() throws {
        let base = ResourceModel(
            horizon: try interval(0, 4),
            windows: [ResourceWindow(
                interval: try interval(1, 2),
                kind: .allocatable,
                source: .explicitResourceFact
            )],
            existingBlocks: []
        )

        let result = try CandidateTimeCapacityDeriver().derive(
            from: base,
            authority: .userRequestedCandidateTime
        )

        #expect(result.windows.map(\.source) == [
            .derivedCandidateTime,
            .explicitResourceFact,
            .derivedCandidateTime,
        ])
        #expect(result.windows.map(\.interval) == [
            try interval(0, 1),
            try interval(1, 2),
            try interval(2, 4),
        ])
    }

    @Test("candidate capacity is deterministic under explicit fact permutation")
    func candidateCapacityIsPermutationInvariant() throws {
        let first = ResourceWindow(interval: try interval(1, 3), kind: .protected)
        let second = ResourceWindow(interval: try interval(5, 6), kind: .unavailable)
        let deriver = CandidateTimeCapacityDeriver()

        let lhs = try deriver.derive(
            from: ResourceModel(
                horizon: interval(0, 8),
                windows: [first, second],
                existingBlocks: []
            ),
            authority: .userRequestedCandidateTime
        )
        let rhs = try deriver.derive(
            from: ResourceModel(
                horizon: interval(0, 8),
                windows: [second, first],
                existingBlocks: []
            ),
            authority: .userRequestedCandidateTime
        )

        #expect(lhs == rhs)
    }

    private func emptySource() -> PlanningSnapshotSource {
        PlanningSnapshotSource(
            projects: [],
            projectSteps: [],
            routines: [],
            scheduledBlocks: [],
            executions: [],
            externalEvents: []
        )
    }

    private func interval(_ startHour: Int, _ endHour: Int) throws -> PlanningTimeInterval {
        try PlanningTimeInterval(
            start: Phase6BTestSupport.now.addingTimeInterval(Double(startHour * 3_600)),
            end: Phase6BTestSupport.now.addingTimeInterval(Double(endHour * 3_600))
        )
    }
}
