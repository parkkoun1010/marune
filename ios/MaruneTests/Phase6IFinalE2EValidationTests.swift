import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Phase 6I final cross-layer E2E validation")
struct Phase6IFinalE2EValidationTests {
    @Test("I1 comfortable week stays write-zero until exact approval and applies only its delta")
    func normalWeekExactApply() async throws {
        let fixture = try Phase6GStoreFixture()
        let before = try await fixture.built()
        let beforeBlocks = try fixture.scheduledBlocks()
        let outcome = try await PlanningOrchestrator(
            contextBuilder: fixture.contextBuilder()
        ).plan(request: fixture.request)

        guard case .proposals(let ranked) = outcome,
              let proposal = ranked.primary else {
            Issue.record("Expected one executable proposal")
            return
        }
        #expect(try fixture.scheduledBlocks() == beforeBlocks)
        #expect(try fixture.freshContext().fetchCount(
            FetchDescriptor<ProjectWorkBlock>()
        ) == 0)

        let result = try await applyService(fixture).apply(
            proposal: proposal,
            approval: Phase6GTestSupport.approval(for: proposal)
        )
        guard case .applied(let success) = result else {
            Issue.record("Expected exact approved delta to apply")
            return
        }
        let after = try await fixture.contextBuilder().build(
            scope: try #require(proposal.revisionScope)
        )
        #expect(success.createdBlockIDs.count == proposal.scheduleCandidates.count)
        #expect(after.snapshot.projects == before.snapshot.projects)
        #expect(after.snapshot.projectSteps == before.snapshot.projectSteps)
        #expect(after.snapshot.routines == before.snapshot.routines)
        #expect(after.snapshot.executions == before.snapshot.executions)
        #expect(after.snapshot.externalEvents == before.snapshot.externalEvents)
        #expect(try fixture.freshContext().fetchCount(
            FetchDescriptor<ProjectWorkBlock>()
        ) == 1)
    }

    @Test("Candidate-time planning from the start of today never creates work before now")
    func candidateTimePlanningNeverCreatesWorkBeforeNow() async throws {
        let fixture = try Phase6GStoreFixture()
        let today = fixture.calendar.startOfDay(for: fixture.now)
        let dataSource = PlanningCommandDataSource(
            store: fixture.owner,
            calendar: fixture.calendar,
            currentTimeProvider: { fixture.now }
        )

        let outcome = try await dataSource.plan(PlanningRequest(
            now: fixture.now,
            horizon: DateInterval(
                start: today,
                end: fixture.calendar.date(byAdding: .day, value: 7, to: today)!
            ),
            intentEvidence: fixture.request.intentEvidence,
            capacityAuthority: .userRequestedCandidateTime
        ))

        guard case .proposals(let ranked) = outcome else {
            Issue.record("Expected a candidate-time Proposal")
            return
        }
        let creates = ([ranked.primary].compactMap { $0 } + ranked.alternatives)
            .flatMap(\.scheduleCandidates)
        #expect(!creates.isEmpty)
        #expect(creates.allSatisfy { $0.interval.start >= fixture.now })
    }

    @Test("I2 physically infeasible required work resolves without a proposal or write")
    func requiredInfeasibleIsResolution() async throws {
        let fixture = try Phase6GStoreFixture()
        let base = try await fixture.built()
        let commitment = try Phase6ETestSupport.commitment(
            201,
            strength: .required
        )
        let value = try Phase6ETestSupport.item(
            201,
            commitment: commitment,
            minutes: 360
        )
        let context = try Phase6ETestSupport.context(
            commitments: [commitment],
            items: [value.0],
            estimates: [value.1],
            allocatableMinutes: 300
        )
        let outcome = try await PlanningOrchestrator(
            contextBuilder: Phase6GPreparedContextBuilder(result:
                PlanningContextBuildResult(
                    scope: base.scope,
                    snapshot: base.snapshot,
                    context: context
                )
            )
        ).plan(request: fixture.request)

        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("Required infeasibility must not become a fake proposal")
            return
        }
        #expect(!options.isEmpty)
        #expect(try fixture.scheduledBlocks().isEmpty)
        #expect(try fixture.freshContext().fetchCount(
            FetchDescriptor<ProjectWorkBlock>()
        ) == 0)
    }

    @Test("I3 and I4 Sustainability strained and unknown preserve their distinct guards")
    func sustainabilityGuardCrossLayer() throws {
        let required = try Phase6ETestSupport.commitment(
            301,
            strength: .required
        )
        let intended = try Phase6ETestSupport.durationCommitment(
            302,
            role: .focus,
            minimum: 60,
            desired: 120
        )
        let optional = try Phase6ETestSupport.durationCommitment(
            303,
            strength: .optional,
            desired: 60
        )
        let values = try [required, intended, optional].enumerated().map { index, value in
            try Phase6ETestSupport.item(
                301 + index,
                commitment: value,
                minutes: index == 1 ? 120 : 60,
                divisibility: index == 1
                    ? .divisible(minimumChunk: PlanningDuration(minutes: 30))
                    : .atomic
            )
        }
        let strained = try plan(
            commitments: [required, intended, optional],
            values: values,
            capacity: 300,
            sustainability: .strained
        )
        #expect(strained.grants.contains { $0.tier == .required })
        #expect(strained.grants.contains { $0.tier == .intendedMinimum })
        #expect(strained.grants.allSatisfy {
            $0.tier != .focusDesired && $0.tier != .optional
        })
        #expect(strained.tradeoffs.contains { $0.kind == .sustainability })

        let unknown = try plan(
            commitments: [required, optional],
            values: [values[0], values[2]],
            capacity: 180,
            sustainability: .unknown
        )
        // Unknown lets 여유가 되면 have the time left (step 1, Q5); strained above still does not.
        #expect(Set(unknown.grants.map(\.tier)) == [.required, .optional])
    }

    @Test("I6 desired-only intent keeps minimum absent through resolver, alignment, and allocation")
    func desiredOnlyCrossLayer() async throws {
        let source = CommitmentSource.project(projectID: Phase6BTestSupport.projectID)
        let policy = CommitmentPolicy(
            strength: .intended,
            role: .maintain,
            horizon: .weekly,
            allocationTarget: .none
        )
        let interpretation = await DeterministicIruIntentInterpreter().interpret(
            IruIntentInterpretationRequest(
                text: "Fixture Project 이번 주 8시간 정도",
                catalog: [IruIntentCatalogItem(
                    source: source,
                    title: "Fixture Project",
                    currentPolicy: policy
                )],
                horizon: Phase6BTestSupport.horizon
            )
        )
        guard case .weeklyDirection(let draft) = interpretation else {
            Issue.record("Expected a confirmed-intent draft")
            return
        }
        let intents = try IruIntentConfirmation().confirm(
            draft,
            horizon: Phase6BTestSupport.horizon
        )
        let snapshot = Phase6BTestSupport.snapshot(
            source: .init(
                projects: [Phase6BTestSupport.project()],
                projectSteps: [Phase6BTestSupport.step(estimatedMinutes: 480)],
                routines: [],
                scheduledBlocks: [],
                executions: [],
                externalEvents: []
            ),
            intents: intents
        )
        let commitments = try CommitmentResolver(
            calendar: Phase6BTestSupport.calendar()
        ).resolve(snapshot: snapshot)
        let commitment = try #require(commitments.first { $0.source == source })
        let graph = try WorkGraphResolver(
            calendar: Phase6BTestSupport.calendar()
        ).resolve(snapshot: snapshot, commitments: commitments)
        let estimates = try DemandEstimator().estimate(
            workGraph: graph,
            snapshot: snapshot,
            commitments: commitments
        )
        let context = try Phase6ETestSupport.context(
            commitments: commitments,
            items: graph.items,
            estimates: estimates,
            allocatableMinutes: 600
        )
        let allocation = try #require(
            Phase6ETestSupport.plans(AllocationPolicyEngine().allocate(
                context: context
            )).first
        )
        let alignment = try #require(context.timeState.allocationAlignment.commitments
            .first { $0.commitmentID == commitment.id })

        #expect(commitment.policy.allocationTarget.minimum == nil)
        #expect(commitment.coverage.minimumDeficit == nil)
        #expect(alignment.minimumDeficit == nil)
        #expect(allocation.grants.allSatisfy { $0.tier != .intendedMinimum })
        #expect(allocation.grants.flatMap(\.reasons).allSatisfy {
            $0 != .restoresMinimum
        })
    }

    @Test("I7 explicit Korean occurrence band survives confirmation and minimum-first allocation")
    func explicitBandCrossLayer() async throws {
        let source = CommitmentSource.routine(routineID: Phase6BTestSupport.routineID)
        let interpretation = await DeterministicIruIntentInterpreter().interpret(
            IruIntentInterpretationRequest(
                text: "Fixture Routine은 최소 두 번, 가능하면 세 번",
                catalog: [IruIntentCatalogItem(
                    source: source,
                    title: "Fixture Routine",
                    currentPolicy: CommitmentPolicy(
                        strength: .intended,
                        role: .maintain,
                        horizon: .weekly,
                        allocationTarget: .none
                    )
                )],
                horizon: Phase6BTestSupport.horizon
            )
        )
        guard case .weeklyDirection(let draft) = interpretation else {
            Issue.record("Expected occurrence band preview")
            return
        }
        let intents = try IruIntentConfirmation().confirm(
            draft,
            horizon: Phase6BTestSupport.horizon
        )
        let snapshot = Phase6BTestSupport.snapshot(
            source: .init(
                projects: [], projectSteps: [],
                routines: [Phase6BTestSupport.routine(target: 3)],
                scheduledBlocks: [], executions: [], externalEvents: []
            ),
            intents: intents
        )
        let commitments = try CommitmentResolver(
            calendar: Phase6BTestSupport.calendar()
        ).resolve(snapshot: snapshot)
        let commitment = try #require(commitments.first { $0.source == source })
        let graph = try WorkGraphResolver(
            calendar: Phase6BTestSupport.calendar()
        ).resolve(snapshot: snapshot, commitments: commitments)
        let estimates = try DemandEstimator().estimate(
            workGraph: graph,
            snapshot: snapshot,
            commitments: commitments
        )
        let context = try Phase6ETestSupport.context(
            commitments: commitments,
            items: graph.items,
            estimates: estimates,
            allocatableMinutes: 90
        )
        let allocation = try #require(
            Phase6ETestSupport.plans(AllocationPolicyEngine().allocate(
                context: context
            )).first
        )

        let expectedMinimum = try TargetAmount.occurrences(2)
        let expectedDesired = try TargetAmount.occurrences(3)
        #expect(commitment.policy.allocationTarget.minimum == expectedMinimum)
        #expect(commitment.policy.allocationTarget.desired == expectedDesired)
        #expect(allocation.grants.filter { $0.tier == .intendedMinimum }.count == 2)
        #expect(allocation.grants.filter { $0.tier == .maintainDesired }.count == 1)
    }

    @Test("I8 work on hold, stored 막힘 or 제외, puts nothing in the graph and demands nothing")
    func onHoldWorkDemandsNothing() throws {
        for status in [WorkItemStatus.blocked, .excluded] {
            let snapshot = Phase6BTestSupport.snapshot(source: .init(
                projects: [Phase6BTestSupport.project()],
                projectSteps: [Phase6BTestSupport.step(status: status)],
                routines: [], scheduledBlocks: [], executions: [], externalEvents: []
            ))
            let commitments = try CommitmentResolver(
                calendar: Phase6BTestSupport.calendar()
            ).resolve(snapshot: snapshot)
            let graph = try WorkGraphResolver(
                calendar: Phase6BTestSupport.calendar()
            ).resolve(snapshot: snapshot, commitments: commitments)

            #expect(graph.items.isEmpty, "\(status)")
            let estimates = try DemandEstimator().estimate(
                workGraph: graph,
                snapshot: snapshot,
                commitments: commitments
            )
            #expect(estimates.isEmpty, "\(status)")
            #expect(SustainabilityEvaluator().evaluate(snapshot: snapshot).level == .unknown, "\(status)")
        }
    }

    @Test("I9 scarce-window pressure and placement preserve the constrained work")
    func scarceWindowConsistency() throws {
        let scarce = try Phase6FTestSupport.commitment(901, strength: .required)
        let broad = try Phase6FTestSupport.commitment(902, strength: .required)
        let scarceWindows = try ExecutionWindowSet([
            Phase6DTestSupport.interval(60, 120),
            Phase6DTestSupport.interval(180, 240),
        ])
        let constrained = try Phase6FTestSupport.item(
            901,
            commitment: scarce,
            minutes: 60,
            constraint: .validWindows(scarceWindows)
        )
        let flexible = try Phase6FTestSupport.item(
            902,
            commitment: broad,
            minutes: 180
        )
        let context = try Phase6FTestSupport.context(
            commitments: [broad, scarce],
            items: [flexible.0, constrained.0],
            estimates: [flexible.1, constrained.1],
            windows: [try Phase6FTestSupport.window(0, 240)]
        )
        let allocation = Phase6FTestSupport.plan([
            try Phase6FTestSupport.durationGrant(
                commitment: broad, item: flexible.0, tier: .required, minutes: 180
            ),
            try Phase6FTestSupport.durationGrant(
                commitment: scarce, item: constrained.0, tier: .required, minutes: 60
            ),
        ])
        let placement = try SchedulePlacementEngine().place(
            plan: allocation,
            in: context
        )

        #expect(context.timeState.temporalPressure.profiles.flatMap(\.checkpoints)
            .contains { $0.kind == .validWindowClosure })
        #expect(!placement.candidates.isEmpty)
        #expect(placement.candidates.allSatisfy { draft in
            draft.scheduleCandidates.filter {
                $0.workItemID == constrained.0.id
            }.allSatisfy { placed in
                scarceWindows.intervals.contains {
                    PlacementIntervalGeometry.contains($0, placed.interval)
                }
            }
        })
    }

    @Test("I10 calibrated planning duration flows through pressure, allocation, and placement once")
    func durationCalibrationEndToEnd() throws {
        let intent = try Phase6BTestSupport.intent(
            source: .project(projectID: Phase6BTestSupport.projectID),
            strength: .required,
            role: .focus,
            horizon: .until(Phase6BTestSupport.horizon.end),
            target: .none
        )
        let executions = [180, 192, 186].enumerated().map { index, minutes in
            Phase6BTestSupport.execution(
                id: UUID(uuid: (
                    0, 0, 0, 0, 0, 0, 0, 0,
                    0, 0, 0, 0, 0, 2, 0, UInt8(index + 1)
                )),
                routineID: nil,
                projectStepID: Phase6BTestSupport.stepID,
                actualDurationSeconds: minutes * 60
            )
        }
        let snapshot = Phase6BTestSupport.snapshot(
            source: .init(
                projects: [Phase6BTestSupport.project()],
                projectSteps: [Phase6BTestSupport.step(estimatedMinutes: 120)],
                routines: [], scheduledBlocks: [],
                executions: executions, externalEvents: []
            ),
            intents: [intent]
        )
        let commitments = try CommitmentResolver(
            calendar: Phase6BTestSupport.calendar()
        ).resolve(snapshot: snapshot)
        let commitment = try #require(commitments.first {
            $0.source == .project(projectID: Phase6BTestSupport.projectID)
        })
        let graph = try WorkGraph(items: [PlanningWorkItem(
            id: WorkItemID(
                rawValue: "project-step:\(Phase6BTestSupport.stepID.uuidString.lowercased())"
            ),
            commitmentID: commitment.id,
            source: .projectStep(
                projectID: Phase6BTestSupport.projectID,
                stepID: Phase6BTestSupport.stepID
            ),
            kind: .normal,
            dependencies: [],
            divisibility: .atomic,
            executionConstraint: .mustFinishBy(Phase6BTestSupport.horizon.end)
        )])
        let estimates = try DemandEstimator().estimate(
            workGraph: graph,
            snapshot: snapshot,
            commitments: commitments
        )
        let estimate = try #require(estimates.first)
        let resources = ResourceModel(
            horizon: try PlanningTimeInterval(
                start: snapshot.horizon.start,
                end: snapshot.horizon.end
            ),
            windows: [try Phase6DTestSupport.window(0, 200)],
            existingBlocks: []
        )
        let context = try TimeStateEvaluator().makeContext(TimeStateEvaluationInput(
            snapshot: snapshot,
            commitments: commitments,
            workGraph: graph,
            resources: resources,
            demandEstimates: estimates
        ))
        let plan = try #require(
            Phase6ETestSupport.plans(AllocationPolicyEngine().allocate(
                context: context
            )).first
        )
        let placement = try SchedulePlacementEngine().place(plan: plan, in: context)
        let checkpoint = try #require(context.timeState.temporalPressure.profiles
            .first { $0.scope == .requiredOnly }?.checkpoints
            .first { $0.kind == .horizonEnd })

        #expect(estimate.nominalDuration.minutes == 120)
        #expect(estimate.planningDuration.minutes == 186)
        #expect(checkpoint.cumulativeDemand.minutes == 186)
        let expectedGrant = TargetAmount.duration(try PlanningDuration(minutes: 186))
        #expect(plan.grants.first?.amount == expectedGrant)
        #expect(placement.candidates.first?.scheduleCandidates
            .reduce(0) { $0 + $1.interval.durationMinutes } == 186)
    }

    @Test("I11 aggregate capacity cannot hide atomic geometry failure")
    func aggregateGeometryTrap() async throws {
        let fixture = try Phase6GStoreFixture()
        let base = try await fixture.built()
        let commitment = try Phase6FTestSupport.commitment(1_101, strength: .required)
        let value = try Phase6FTestSupport.item(
            1_101,
            commitment: commitment,
            minutes: 240
        )
        let context = try Phase6FTestSupport.context(
            commitments: [commitment],
            items: [value.0],
            estimates: [value.1],
            windows: [
                try Phase6FTestSupport.window(0, 120),
                try Phase6FTestSupport.window(180, 300),
            ]
        )
        let plan = Phase6FTestSupport.plan([
            try Phase6FTestSupport.durationGrant(
                commitment: commitment,
                item: value.0,
                tier: .required,
                minutes: 240
            ),
        ])
        let outcome = try await PlanningOrchestrator(
            contextBuilder: Phase6GPreparedContextBuilder(result:
                PlanningContextBuildResult(
                    scope: base.scope,
                    snapshot: base.snapshot,
                    context: context
                )
            ),
            allocationEngine: Phase6GFixedAllocationEngine(outcome: .plans([plan]))
        ).plan(request: fixture.request)

        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("Geometry failure must remain a typed resolution")
            return
        }
        #expect(options.flatMap(\.placementFailures).contains(
            .atomicWorkCannotFit(value.0.id)
        ))
        let expectedGrant = TargetAmount.duration(try PlanningDuration(minutes: 240))
        #expect(plan.grants.first?.amount == expectedGrant)
    }

    @Test("I12 and I17 minimal disruption wins only inside one policy plan")
    func disruptionAndPolicyAmbiguity() throws {
        let minimal = Phase6FTestSupport.proposal(
            "minimal",
            planKey: "same-plan",
            quality: Phase6FTestSupport.quality(changes: 1, low: 1)
        )
        let disruptive = Phase6FTestSupport.proposal(
            "disruptive",
            planKey: "same-plan",
            quality: Phase6FTestSupport.quality(changes: 2, low: 2)
        )
        let withinRanked = try ProposalRanker().rank([disruptive, minimal])
        let within = try #require(withinRanked)
        #expect(within.primary?.id == minimal.id)

        let policyAlternative = Phase6FTestSupport.proposal(
            "policy-alternative",
            planKey: "different-plan",
            quality: Phase6FTestSupport.quality(changes: 0)
        )
        let acrossRanked = try ProposalRanker().rank([
            minimal,
            policyAlternative,
        ])
        let across = try #require(acrossRanked)
        #expect(across.primary == nil)
        #expect(across.alternatives.count == 2)
        guard case .allocationPreferenceRequired = across.ambiguity else {
            Issue.record("Placement convenience must not invent a policy winner")
            return
        }
    }

    @Test("I14 stale Reality rejects before persistence")
    func staleProposalIsWriteZero() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        _ = try await fixture.owner.updateProjectStep(
            id: fixture.stepID,
            title: "Fixture Step",
            notes: nil,
            estimatedMinutes: 75,
            isCritical: false,
            at: fixture.now.addingTimeInterval(30)
        )
        let writer = Phase6GWriterSpy()

        do {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.contextBuilder(),
                writer: writer
            ).apply(
                proposal: proposal,
                approval: Phase6GTestSupport.approval(for: proposal)
            )
            Issue.record("Expected stale rejection")
        } catch let error as PlanningApplyError {
            guard case .staleProposal = error else {
                Issue.record("Expected stale proposal, got \(error)")
                return
            }
        }
        #expect(await writer.calls == 0)
        #expect(try fixture.freshContext().fetchCount(
            FetchDescriptor<ProjectWorkBlock>()
        ) == 0)
    }

    @Test("I15 injected failure rolls back and repeated exact apply cannot duplicate")
    func rollbackAndDoubleApply() async throws {
        let failing = try Phase6GStoreFixture(
            existing: .systemMovable,
            beforeSave: { throw Phase6GInjectedFailure() }
        )
        let failingProposal = try await failing.proposal(move: failing.moveChange())
        await #expect(throws: PlanningApplyError.atomicWriteFailed) {
            try await applyService(failing).apply(
                proposal: failingProposal,
                approval: Phase6GTestSupport.approval(for: failingProposal)
            )
        }
        let failedContext = failing.freshContext()
        #expect(try failedContext.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
        #expect(try failedContext.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)

        let success = try Phase6GStoreFixture()
        let proposal = try await success.proposal()
        let approval = Phase6GTestSupport.approval(for: proposal)
        _ = try await applyService(success).apply(
            proposal: proposal,
            approval: approval
        )
        do {
            _ = try await applyService(success).apply(
                proposal: proposal,
                approval: approval
            )
            Issue.record("Expected duplicate apply to be stale")
        } catch let error as PlanningApplyError {
            guard case .staleProposal = error else {
                Issue.record("Expected stale proposal, got \(error)")
                return
            }
        }
        #expect(try success.freshContext().fetchCount(
            FetchDescriptor<ProjectWorkBlock>()
        ) == 1)
    }

    @Test("I16 true geometry infeasibility may eliminate only impossible policy alternatives")
    func geometryResolvesOnlyImpossibleAlternative() async throws {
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
            Issue.record("Expected the feasible policy alternative")
            return
        }
        #expect(ranked.primary != nil)
        #expect(ranked.placementFailures.contains(failure))
    }

    @Test("I18 through I20 placement blockers map to explicit user decisions")
    func typedResolutionRoutes() throws {
        let work = WorkItemID(rawValue: "phase6i:missing")
        let block = Phase6DTestSupport.uuid(6_918)
        let options = PlacementResolutionMapper().resolutions(
            failures: [
                .protectedTimeRequired(try PlanningDuration(minutes: 60)),
                .userAdjustableConstraintMustMove([block]),
                .missingDemand([work]),
            ],
            plans: []
        )
        #expect(Set(options.map(\.kind)) == [
            .allowProtectedTime,
            .moveUserAdjustableConstraint,
            .provideMissingInformation,
        ])
    }

    @Test("Deterministic repeat and V1 search bounds stay explicit")
    func determinismAndCalibrationBounds() async throws {
        let fixture = try Phase6GStoreFixture()
        let orchestrator = PlanningOrchestrator(
            contextBuilder: fixture.contextBuilder()
        )
        let first = try await orchestrator.plan(request: fixture.request)
        for _ in 0 ..< 4 {
            #expect(try await orchestrator.plan(request: fixture.request) == first)
        }
        #expect(AllocationPolicyEngine.maximumPlanBranches == 128)
        #expect(SchedulePlacementEngine.maximumExploredStates == 20_000)
        #expect(SchedulePlacementEngine.maximumPlacementCandidates == 64)
    }

    private func plan(
        commitments: [ResolvedCommitment],
        values: [(PlanningWorkItem, DemandEstimate)],
        capacity: Int,
        sustainability: SustainabilityLevel
    ) throws -> AllocationPlan {
        let context = try Phase6ETestSupport.context(
            commitments: commitments,
            items: values.map(\.0),
            estimates: values.map(\.1),
            allocatableMinutes: capacity,
            sustainability: sustainability
        )
        return try #require(
            Phase6ETestSupport.plans(AllocationPolicyEngine().allocate(
                context: context
            )).first
        )
    }

    private func applyService(
        _ fixture: Phase6GStoreFixture
    ) -> PlanningApplyService {
        PlanningApplyService(
            contextBuilder: fixture.contextBuilder(),
            writer: fixture.owner
        )
    }
}
