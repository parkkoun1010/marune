import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Phase 6G read-side planning orchestration")
struct Phase6GPlanningOrchestratorTests {
    @Test("G1 full Phase 6B through 6F pipeline returns proposals with zero writes")
    func fullReadPipelineIsWriteZero() async throws {
        let fixture = try Phase6GStoreFixture()
        let before = try fixture.scheduledBlocks()
        let outcome = try await PlanningOrchestrator(
            contextBuilder: fixture.contextBuilder()
        ).plan(request: fixture.request)

        guard case .proposals(let ranked) = outcome else {
            Issue.record("Expected proposals, got \(outcome)")
            return
        }
        #expect(ranked.primary != nil)
        #expect(ranked.primary?.revisionScope != nil)
        #expect(try fixture.scheduledBlocks().map(\.id) == before.map(\.id))
        #expect(try fixture.freshContext().fetchCount(
            FetchDescriptor<ProjectWorkBlock>()
        ) == 0)
    }

    @Test("G2 allocation resolution short-circuits placement")
    func resolutionShortCircuitsPlacement() async throws {
        let fixture = try Phase6GStoreFixture()
        let built = try await fixture.built()
        let option = ResolutionOption(
            id: "required-infeasible",
            kind: .relaxCommitment
        )
        let spy = Phase6GPlacementSpy(result: PlacementResult(
            candidates: [], failures: [], searchEvidence: .none
        ))
        let outcome = try await PlanningOrchestrator(
            contextBuilder: Phase6GPreparedContextBuilder(result: built),
            allocationEngine: Phase6GFixedAllocationEngine(
                outcome: .resolutionRequired([option])
            ),
            placementEngine: spy
        ).plan(request: fixture.request)

        #expect(outcome == .resolutionRequired([option]))
        #expect(spy.count() == 0)
    }

    @Test("G3 all geometry failures become typed resolution rather than error")
    func allPlacementsFailAsResolution() async throws {
        let fixture = try Phase6GStoreFixture()
        let built = try await fixture.built()
        let plan = try fixture.allocationPlan(in: built.context)
        let failure = PlacementFailure.atomicWorkCannotFit(
            plan.grants[0].workItemID
        )
        let outcome = try await PlanningOrchestrator(
            contextBuilder: Phase6GPreparedContextBuilder(result: built),
            allocationEngine: Phase6GFixedAllocationEngine(outcome: .plans([plan])),
            placementEngine: Phase6GPlacementSpy(result: PlacementResult(
                candidates: [],
                failures: [failure],
                searchEvidence: .none
            ))
        ).plan(request: fixture.request)

        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("Expected typed placement resolution")
            return
        }
        #expect(options.flatMap(\.placementFailures).contains(failure))
    }

    @Test("G4 policy-incomparable allocation alternatives preserve ambiguity")
    func policyAmbiguitySurvivesEndToEnd() async throws {
        let fixture = try Phase6GStoreFixture()
        let built = try await fixture.built()
        let first = try fixture.allocationPlan(in: built.context)
        let second = AllocationPlan(
            grants: first.grants,
            deficits: [],
            tradeoffs: [AllocationTradeoff(
                kind: .sameTierAmbiguity,
                commitmentIDs: first.grants.map(\.commitmentID),
                reasons: [.preservesHigherTier]
            )]
        )
        let outcome = try await PlanningOrchestrator(
            contextBuilder: Phase6GPreparedContextBuilder(result: built),
            allocationEngine: Phase6GFixedAllocationEngine(
                outcome: .plans([second, first])
            )
        ).plan(request: fixture.request)

        guard case .proposals(let ranked) = outcome else {
            Issue.record("Expected ambiguous proposals")
            return
        }
        #expect(ranked.primary == nil)
        #expect(ranked.alternatives.count >= 2)
        if case .allocationPreferenceRequired = ranked.ambiguity {
            // Expected policy-level ambiguity.
        } else {
            Issue.record("Placement must not invent a policy winner")
        }
    }

    @Test("Mixed feasible and impossible plans retain the failure evidence")
    func mixedPlacementResults() async throws {
        let fixture = try Phase6GStoreFixture()
        let built = try await fixture.built()
        let valid = try fixture.allocationPlan(in: built.context)
        let impossible = try fixture.allocationPlan(
            minutes: 20 * 60,
            in: built.context
        )
        let validPlacement = try SchedulePlacementEngine().place(
            plan: valid,
            in: built.context
        )
        let failure = PlacementFailure.atomicWorkCannotFit(
            impossible.grants[0].workItemID
        )
        let outcome = try await PlanningOrchestrator(
            contextBuilder: Phase6GPreparedContextBuilder(result: built),
            allocationEngine: Phase6GFixedAllocationEngine(
                outcome: .plans([impossible, valid])
            ),
            placementEngine: Phase6GPlanMappedPlacementEngine(results: [
                PlacementIdentity.allocationPlanKey(valid): validPlacement,
                PlacementIdentity.allocationPlanKey(impossible): PlacementResult(
                    candidates: [],
                    failures: [failure],
                    searchEvidence: .none
                ),
            ])
        ).plan(request: fixture.request)

        guard case .proposals(let ranked) = outcome else {
            Issue.record("Expected surviving feasible proposal")
            return
        }
        #expect(ranked.primary != nil)
        #expect(ranked.placementFailures.contains(failure))
    }

    @Test("Same Reality and request produce the same read-side outcome")
    func deterministicRepeat() async throws {
        let fixture = try Phase6GStoreFixture()
        let orchestrator = PlanningOrchestrator(
            contextBuilder: fixture.contextBuilder()
        )
        let first = try await orchestrator.plan(request: fixture.request)
        let second = try await orchestrator.plan(request: fixture.request)
        #expect(first == second)
    }

    @Test("Planning request carries exact revision scope inputs")
    func exactRevisionScope() async throws {
        let fixture = try Phase6GStoreFixture()
        let built = try await fixture.built()
        #expect(built.scope.referenceNow == fixture.request.now)
        #expect(built.scope.horizon == fixture.request.horizon)
        let confirmed = fixture.request.intentEvidence.compactMap { evidence in
            if case .confirmed(let value) = evidence { return value }
            return nil
        }
        #expect(built.scope.confirmedIntents == confirmed)
        #expect(built.scope.canonicalizationVersion == "planning-snapshot-v4")
    }
}
