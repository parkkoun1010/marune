import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Phase 7D adaptive routing and clarification")
struct Phase7DAdaptiveReplannerRoutingTests {
    @Test("D1-D2 none and refreshOnly return noAction with zero context or planner calls")
    func noActionRouting() async throws {
        for reasons: [ReplanNeedReason] in [
            [],
            [.executionObservedWithoutPlanningImpact(
                blockID: Phase7DTestSupport.uuid(1)
            )],
        ] {
            let built = try Phase7DTestSupport.built()
            let builder = Phase7DContextBuilderSpy(result: built)
            let pipeline = Phase7DPipelineSpy(outcome: .resolutionRequired([]))
            let assessment = try Phase7DTestSupport.assessment(
                scope: built.scope,
                revision: built.context.revision,
                reasons: reasons
            )
            let result = try await AdaptiveReplanner(
                contextBuilder: builder,
                pipeline: pipeline
            ).replan(
                assessment: assessment,
                request: AdaptiveReplanRequest(scope: built.scope)
            )

            #expect(result.disposition == .noAction)
            #expect(result.assessment == assessment)
            #expect(builder.count() == 0)
            #expect(pipeline.count() == 0)
        }
    }

    @Test("D3-D4 known suggested and required state invoke Phase 6 exactly once")
    func knownStatePlansOnce() async throws {
        let built = try Phase7DTestSupport.built()
        let outcome = PlanningOutcome.resolutionRequired([
            ResolutionOption(id: "known", kind: .resolvePlacementConflict),
        ])
        for reasons in [
            [ReplanNeedReason.targetCoverageLost(
                commitmentID: Phase7DTestSupport.commitmentID
            )],
            [ReplanNeedReason.requiredWorkInfeasible(
                commitmentID: Phase7DTestSupport.commitmentID,
                blockID: nil
            )],
        ] {
            let pipeline = Phase7DPipelineSpy(outcome: outcome)
            let assessment = try Phase7DTestSupport.assessment(
                scope: built.scope,
                revision: built.context.revision,
                reasons: reasons
            )
            let result = try await AdaptiveReplanner(
                contextBuilder: Phase7DContextBuilderSpy(result: built),
                pipeline: pipeline
            ).replan(
                assessment: assessment,
                request: AdaptiveReplanRequest(scope: built.scope)
            )

            #expect(result == AdaptiveReplanResult(
                assessment: assessment,
                disposition: .planningOutcome(outcome)
            ))
            #expect(pipeline.count() == 1)
        }
    }

    @Test("D5-D7 blocking clarification is canonical and dominates planning")
    func clarificationPrecedesPlanning() async throws {
        let built = try Phase7DTestSupport.built()
        let pipeline = Phase7DPipelineSpy(outcome: .resolutionRequired([]))
        let firstID = Phase7DTestSupport.uuid(1)
        let secondID = Phase7DTestSupport.uuid(2)
        let assessment = try Phase7DTestSupport.assessment(
            scope: built.scope,
            revision: built.context.revision,
            reasons: [
                .requiredWorkInfeasible(
                    commitmentID: Phase7DTestSupport.commitmentID,
                    blockID: nil
                ),
                .conflictingExecutionEvidence(
                    blockID: secondID,
                    commitmentID: Phase7DTestSupport.commitmentID
                ),
                .executionOutcomeConfirmationRequired(
                    blockID: firstID,
                    commitmentID: Phase7DTestSupport.commitmentID
                ),
            ]
        )
        let result = try await AdaptiveReplanner(
            contextBuilder: Phase7DContextBuilderSpy(result: built),
            pipeline: pipeline
        ).replan(
            assessment: assessment,
            request: AdaptiveReplanRequest(scope: built.scope)
        )

        #expect(result.disposition == .clarificationRequired([
            ExecutionClarificationNeed(
                scheduledBlockID: secondID,
                commitmentID: Phase7DTestSupport.commitmentID,
                kind: .conflictingEvidence
            ),
            ExecutionClarificationNeed(
                scheduledBlockID: firstID,
                commitmentID: Phase7DTestSupport.commitmentID,
                kind: .outcomeRequired
            ),
        ]))
        #expect(pipeline.count() == 0)
    }

    @Test("D8-D9 D15 ongoing conflict defers without speculative branches or movement")
    func activeOngoingDefers() async throws {
        let built = try Phase7DTestSupport.built()
        let pipeline = Phase7DPipelineSpy(outcome: .resolutionRequired([]))
        let ongoingID = Phase7DTestSupport.uuid(7)
        let assessment = try Phase7DTestSupport.assessment(
            scope: built.scope,
            revision: built.context.revision,
            reasons: [.ongoingExecutionConflict(
                ongoingBlockID: ongoingID,
                futureBlockID: Phase7DTestSupport.uuid(8),
                commitmentID: Phase7DTestSupport.commitmentID
            )]
        )
        let result = try await AdaptiveReplanner(
            contextBuilder: Phase7DContextBuilderSpy(result: built),
            pipeline: pipeline
        ).replan(
            assessment: assessment,
            request: AdaptiveReplanRequest(scope: built.scope)
        )

        #expect(result.disposition == .planningDeferred(
            .ongoingExecutionActive(scheduledBlockIDs: [ongoingID])
        ))
        #expect(pipeline.count() == 0)
    }
}

@Suite("Phase 7D freshness and one-context planning")
struct Phase7DAdaptiveReplannerFreshnessTests {
    @Test("D10 stale assessment returns current revision before planning")
    func staleRevision() async throws {
        let scope = try Phase7DTestSupport.scope()
        let assessment = try Phase7DTestSupport.assessment(
            scope: scope,
            revision: Phase7DTestSupport.revision("R20"),
            reasons: [.targetCoverageLost(
                commitmentID: Phase7DTestSupport.commitmentID
            )]
        )
        let current = try Phase7DTestSupport.built(
            scope: scope,
            revision: Phase7DTestSupport.revision("R21")
        )
        let pipeline = Phase7DPipelineSpy(outcome: .resolutionRequired([]))
        let result = try await AdaptiveReplanner(
            contextBuilder: Phase7DContextBuilderSpy(result: current),
            pipeline: pipeline
        ).replan(
            assessment: assessment,
            request: AdaptiveReplanRequest(scope: scope)
        )

        #expect(result.disposition == .assessmentStale(
            currentRevision: current.context.revision
        ))
        #expect(pipeline.count() == 0)
    }

    @Test("D12 changed asOf or horizon is rejected as stale scope")
    func scopeMismatch() async throws {
        let original = try Phase7DTestSupport.scope()
        let changed = try Phase7DTestSupport.scope(
            now: original.referenceNow.addingTimeInterval(60),
            horizon: DateInterval(
                start: original.horizon.start,
                end: original.horizon.end.addingTimeInterval(60)
            )
        )
        let assessment = try Phase7DTestSupport.assessment(
            scope: original,
            revision: Phase7DTestSupport.revision("R20"),
            reasons: [.targetCoverageLost(
                commitmentID: Phase7DTestSupport.commitmentID
            )]
        )
        let current = try Phase7DTestSupport.built(
            scope: changed,
            revision: Phase7DTestSupport.revision("R21")
        )
        let pipeline = Phase7DPipelineSpy(outcome: .resolutionRequired([]))
        let result = try await AdaptiveReplanner(
            contextBuilder: Phase7DContextBuilderSpy(result: current),
            pipeline: pipeline
        ).replan(
            assessment: assessment,
            request: AdaptiveReplanRequest(scope: changed)
        )

        #expect(result.disposition == .assessmentStale(
            currentRevision: current.context.revision
        ))
        #expect(pipeline.count() == 0)
    }

    @Test("D11 post-plan revision or scope mismatch is discarded fail-closed")
    func outcomeRevisionMismatch() async throws {
        let built = try Phase7DTestSupport.built()
        let wrong = Phase7DTestSupport.revision("R21")
        let outcome = try Phase7DTestSupport.proposalOutcome(
            revision: wrong,
            scope: built.scope,
            material: true
        )
        let pipeline = Phase7DPipelineSpy(outcome: outcome)
        let replanner = AdaptiveReplanner(
            contextBuilder: Phase7DContextBuilderSpy(result: built),
            pipeline: pipeline
        )
        let assessment = try Phase7DTestSupport.suggestedAssessment(built)

        await #expect(throws: PlanningError.self) {
            try await replanner.replan(
                assessment: assessment,
                request: AdaptiveReplanRequest(scope: built.scope)
            )
        }
        #expect(pipeline.count() == 1)
    }

    @Test("D14 D38 exact verified context and scope are passed unchanged")
    func sameContextIsPassedToPipeline() async throws {
        let existing = ExistingBlockResource(
            blockID: Phase7DTestSupport.uuid(20),
            interval: try PlanningTimeInterval(
                start: Phase7DTestSupport.now.addingTimeInterval(3_600),
                end: Phase7DTestSupport.now.addingTimeInterval(7_200)
            ),
            policy: .systemMovable(cost: .low),
            occupiesCapacity: true
        )
        let built = try Phase7DTestSupport.built(existingBlocks: [existing])
        let outcome = PlanningOutcome.resolutionRequired([])
        let pipeline = Phase7DPipelineSpy(outcome: outcome)
        _ = try await AdaptiveReplanner(
            contextBuilder: Phase7DContextBuilderSpy(result: built),
            pipeline: pipeline
        ).replan(
            assessment: Phase7DTestSupport.suggestedAssessment(built),
            request: AdaptiveReplanRequest(scope: built.scope)
        )

        #expect(pipeline.lastContext() == built.context)
        #expect(pipeline.lastScope() == built.scope)
        #expect(pipeline.lastContext()?.resources.existingBlocks == [existing])
    }
}

@Suite("Phase 7D outcome preservation and minimal change")
struct Phase7DAdaptiveReplannerOutcomeTests {
    @Test("D17 suggested with only zero semantic deltas becomes noMaterialChange")
    func suggestedZeroDelta() async throws {
        let built = try Phase7DTestSupport.built()
        let outcome = try Phase7DTestSupport.proposalOutcome(
            revision: built.context.revision,
            scope: built.scope,
            material: false
        )
        let result = try await Phase7DTestSupport.replan(
            built: built,
            assessment: Phase7DTestSupport.suggestedAssessment(built),
            outcome: outcome
        )
        #expect(result.disposition == .noMaterialChange)
    }

    @Test("D18 required replan with only zero deltas fails closed")
    func requiredZeroDeltaFails() async throws {
        let built = try Phase7DTestSupport.built()
        let outcome = try Phase7DTestSupport.proposalOutcome(
            revision: built.context.revision,
            scope: built.scope,
            material: false
        )
        let assessment = try Phase7DTestSupport.assessment(
            scope: built.scope,
            revision: built.context.revision,
            reasons: [.requiredWorkInfeasible(
                commitmentID: Phase7DTestSupport.commitmentID,
                blockID: nil
            )]
        )
        await #expect(throws: PlanningError.self) {
            try await Phase7DTestSupport.replan(
                built: built,
                assessment: assessment,
                outcome: outcome
            )
        }
    }

    @Test("D18 a required replan for a minimum alone may find nothing to add")
    func requiredMinimumZeroDeltaIsUnplaceable() async throws {
        let built = try Phase7DTestSupport.built()
        let outcome = try Phase7DTestSupport.proposalOutcome(
            revision: built.context.revision,
            scope: built.scope,
            material: false
        )
        let assessment = try Phase7DTestSupport.assessment(
            scope: built.scope,
            revision: built.context.revision,
            reasons: [.minimumCoverageLost(
                commitmentID: Phase7DTestSupport.commitmentID,
                feasibility: .infeasible
            )]
        )
        let result = try await Phase7DTestSupport.replan(
            built: built,
            assessment: assessment,
            outcome: outcome
        )
        #expect(result.disposition == .minimumCoverageUnplaceable)
    }

    @Test("D18 a structural reason beside a minimum still fails closed on zero deltas")
    func requiredStructuralZeroDeltaBesideMinimumFails() async throws {
        let built = try Phase7DTestSupport.built()
        let outcome = try Phase7DTestSupport.proposalOutcome(
            revision: built.context.revision,
            scope: built.scope,
            material: false
        )
        let assessment = try Phase7DTestSupport.assessment(
            scope: built.scope,
            revision: built.context.revision,
            reasons: [
                .minimumCoverageLost(
                    commitmentID: Phase7DTestSupport.commitmentID,
                    feasibility: .infeasible
                ),
                .requiredWorkInfeasible(
                    commitmentID: CommitmentID(rawValue: "phase7d-required"),
                    blockID: nil
                ),
            ]
        )
        await #expect(throws: PlanningError.self) {
            try await Phase7DTestSupport.replan(
                built: built,
                assessment: assessment,
                outcome: outcome
            )
        }
    }

    @Test("D19-D20 proposal and resolution outcomes are preserved exactly")
    func phase6OutcomesArePreserved() async throws {
        let built = try Phase7DTestSupport.built()
        let proposal = try Phase7DTestSupport.proposalOutcome(
            revision: built.context.revision,
            scope: built.scope,
            material: true
        )
        let resolution = PlanningOutcome.resolutionRequired([
            ResolutionOption(
                id: "missing",
                kind: .provideMissingInformation,
                commitmentIDs: [Phase7DTestSupport.commitmentID]
            ),
        ])
        for outcome in [proposal, resolution] {
            let result = try await Phase7DTestSupport.replan(
                built: built,
                assessment: Phase7DTestSupport.suggestedAssessment(built),
                outcome: outcome
            )
            #expect(result.disposition == .planningOutcome(outcome))
        }
    }

    @Test("D21-D23 policy ambiguity and separate trigger/planning reasons survive")
    func ambiguityAndReasonProvenance() async throws {
        let built = try Phase7DTestSupport.built()
        let outcome = try Phase7DTestSupport.ambiguousOutcome(
            revision: built.context.revision,
            scope: built.scope
        )
        let assessment = try Phase7DTestSupport.suggestedAssessment(built)
        let result = try await Phase7DTestSupport.replan(
            built: built,
            assessment: assessment,
            outcome: outcome
        )

        #expect(result == AdaptiveReplanResult(
            assessment: assessment,
            disposition: .planningOutcome(outcome)
        ))
        guard case .planningOutcome(.proposals(let ranked)) = result.disposition else {
            Issue.record("Expected preserved ambiguous proposal set")
            return
        }
        #expect(ranked.primary == nil)
        #expect(ranked.alternatives.count == 2)
        #expect(ranked.alternatives.allSatisfy {
            $0.reasons == [.preservesExistingApprovedBlock]
        })
        #expect(result.assessment.reasons == assessment.reasons)
    }

    @Test("D43 mixed zero and material alternatives are not collapsed")
    func mixedDeltasRemainOutcome() async throws {
        let built = try Phase7DTestSupport.built()
        let zero = Phase7DTestSupport.proposal(
            id: "zero",
            revision: built.context.revision,
            scope: built.scope,
            material: false,
            allocationPlanKey: "a"
        )
        let material = Phase7DTestSupport.proposal(
            id: "material",
            revision: built.context.revision,
            scope: built.scope,
            material: true,
            allocationPlanKey: "b"
        )
        let outcome = PlanningOutcome.proposals(try RankedProposalSet(
            primary: nil,
            alternatives: [zero, material],
            ambiguity: .allocationPreferenceRequired([zero.id, material.id])
        ))
        let result = try await Phase7DTestSupport.replan(
            built: built,
            assessment: Phase7DTestSupport.suggestedAssessment(built),
            outcome: outcome
        )
        #expect(result.disposition == .planningOutcome(outcome))
    }

    @Test("D26-D27 PlanningError propagates and is never retried")
    func planningErrorPropagatesOnce() async throws {
        let built = try Phase7DTestSupport.built()
        let pipeline = Phase7DPipelineSpy(
            outcome: .resolutionRequired([]),
            error: .internalInvariantViolation("injected")
        )
        let replanner = AdaptiveReplanner(
            contextBuilder: Phase7DContextBuilderSpy(result: built),
            pipeline: pipeline
        )
        await #expect(throws: PlanningError.self) {
            try await replanner.replan(
                assessment: Phase7DTestSupport.suggestedAssessment(built),
                request: AdaptiveReplanRequest(scope: built.scope)
            )
        }
        #expect(pipeline.count() == 1)
    }

    @Test("D28 equal assessment/context produces identical adaptive result")
    func deterministicRepeat() async throws {
        let built = try Phase7DTestSupport.built()
        let outcome = try Phase7DTestSupport.ambiguousOutcome(
            revision: built.context.revision,
            scope: built.scope
        )
        let pipeline = Phase7DPipelineSpy(outcome: outcome)
        let replanner = AdaptiveReplanner(
            contextBuilder: Phase7DContextBuilderSpy(result: built),
            pipeline: pipeline
        )
        let assessment = try Phase7DTestSupport.suggestedAssessment(built)
        let first = try await replanner.replan(
            assessment: assessment,
            request: AdaptiveReplanRequest(scope: built.scope)
        )
        let second = try await replanner.replan(
            assessment: assessment,
            request: AdaptiveReplanRequest(scope: built.scope)
        )
        #expect(first == second)
        #expect(pipeline.count() == 2)
    }

    @Test("D29 schema and migration stack remain unchanged")
    func schemaUnchanged() {
        #expect(MaruneSchemaV1.models.count == 5)
        #expect(MaruneSchemaV2.models.count == 11)
        #expect(MaruneSchemaV3.models.count == 12)
        #expect(MaruneMigrationPlan.schemas.count == 5)
        #expect(MaruneMigrationPlan.stages.count == 4)
    }
}

@MainActor
@Suite("Phase 7D shared Phase 6 planning pipeline")
struct Phase7DPlanningFromContextRegressionTests {
    @Test("D13 explicitly-not-executed past block remains immutable history")
    func pastBlockRemainsUnchanged() async throws {
        let fixture = try Phase6GStoreFixture()
        let historyID = Phase7DTestSupport.uuid(30)
        let recordID = Phase7DTestSupport.uuid(31)
        let start = fixture.now.addingTimeInterval(-7_200)
        let end = fixture.now.addingTimeInterval(-3_600)
        let createdAt = fixture.now.addingTimeInterval(-86_400)
        let block = ScheduledBlock(
            id: historyID,
            title: "Past history fixture",
            kind: .projectStepWork,
            planState: .planned,
            constraint: .flexible,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: start,
            plannedEnd: end,
            estimatedMinutes: 60,
            blocksPlanning: true,
            approvedAt: createdAt,
            createdAt: createdAt,
            updatedAt: createdAt
        )
        let record = ExecutionRecord(
            id: recordID,
            executionState: .notDone,
            source: .manualDuration,
            scheduledBlockIDSnapshot: historyID,
            actualDurationSeconds: 0,
            titleSnapshot: "Past history fixture",
            originKind: .projectStepWork,
            plannedStartSnapshot: start,
            plannedEndSnapshot: end,
            finalizedAt: end,
            scheduledBlock: block,
            createdAt: end,
            updatedAt: end
        )
        fixture.persistence.container.mainContext.insert(block)
        fixture.persistence.container.mainContext.insert(record)
        try fixture.persistence.container.mainContext.save()

        let built = try await fixture.built()
        let outcome = try PlanningFromContextPipeline().plan(
            context: built.context,
            scope: built.scope
        )
        let result = try await AdaptiveReplanner(
            contextBuilder: Phase6GPreparedContextBuilder(result: built)
        ).replan(
            assessment: Phase7DTestSupport.suggestedAssessment(built),
            request: AdaptiveReplanRequest(scope: built.scope)
        )
        #expect(result.disposition == .planningOutcome(outcome))
        if case .planningOutcome(.proposals(let ranked)) = result.disposition {
            let proposals = (ranked.primary.map { [$0] } ?? []) + ranked.alternatives
            #expect(proposals.allSatisfy { proposal in
                !proposal.existingBlockChanges.contains { $0.blockID == historyID }
            })
        }

        let verification = fixture.freshContext()
        let blocks = try verification.fetch(FetchDescriptor<ScheduledBlock>())
        let records = try verification.fetch(FetchDescriptor<ExecutionRecord>())
        let unchangedBlock = try #require(blocks.first { $0.id == historyID })
        let unchangedRecord = try #require(records.first { $0.id == recordID })
        #expect(unchangedBlock.plannedStart == start)
        #expect(unchangedBlock.plannedEnd == end)
        #expect(unchangedBlock.planState == .planned)
        #expect(unchangedBlock.supersededAt == nil)
        #expect(unchangedBlock.supersededByBlockID == nil)
        #expect(unchangedBlock.updatedAt == createdAt)
        #expect(unchangedRecord.executionState == .notDone)
        #expect(unchangedRecord.actualDurationSeconds == 0)
        #expect(unchangedRecord.updatedAt == end)
    }

    @Test("D13-D16 D24 shared pipeline preserves Reality and writes zero")
    func sharedPipelineMatchesOrchestrator() async throws {
        let fixture = try Phase6GStoreFixture(existing: .systemMovable)
        let before = try fixture.scheduledBlocks()
        let built = try await fixture.built()
        let pipeline = PlanningFromContextPipeline()
        let direct = try pipeline.plan(context: built.context, scope: built.scope)
        let orchestrated = try await PlanningOrchestrator(
            contextBuilder: Phase6GPreparedContextBuilder(result: built),
            pipeline: pipeline
        ).plan(request: fixture.request)
        #expect(direct == orchestrated)

        let assessment = try Phase7DTestSupport.suggestedAssessment(built)
        let adaptive = try await AdaptiveReplanner(
            contextBuilder: Phase6GPreparedContextBuilder(result: built),
            pipeline: pipeline
        ).replan(
            assessment: assessment,
            request: AdaptiveReplanRequest(scope: built.scope)
        )
        #expect(adaptive.disposition == .planningOutcome(direct))
        #expect(try fixture.scheduledBlocks().map(\.id) == before.map(\.id))
        #expect(built.context.resources.existingBlocks.contains {
            $0.blockID == fixture.existingBlockID
        })
    }

    @Test("D30 shared pipeline contains no adaptive policy input")
    func pipelineIsAdaptiveNeutral() async throws {
        let fixture = try Phase6GStoreFixture()
        let built = try await fixture.built()
        let outcome = try PlanningFromContextPipeline().plan(
            context: built.context,
            scope: built.scope
        )
        let orchestrated = try await PlanningOrchestrator(
            contextBuilder: Phase6GPreparedContextBuilder(result: built)
        ).plan(request: fixture.request)
        #expect(outcome == orchestrated)
    }
}

@MainActor
@Suite("Core Loop Build 2 persisted Direct Add conflict replan")
struct CoreLoopBuild2PersistedConflictReplanTests {
    @Test("The production feedback coordinator opens a fresh review from persisted overlap")
    @MainActor
    func productionCoordinatorOpensFreshReview() async throws {
        let scenario = try await makeScenario()
        let source = try #require(scenario.dataSource.executionFeedback)
        let coordinator = ExecutionFeedbackCoordinator(
            dataSource: source,
            calendar: scenario.fixture.calendar,
            now: { scenario.fixture.now }
        )

        let entry = await coordinator.openFreshPlanAdjustmentReview()

        let review = try #require(entry)
        #expect(review.assessment.level == .replanRequired)
        guard case .proposals(let set) = review.outcome else {
            Issue.record("Expected a fresh adaptive Proposal")
            return
        }
        #expect(set.primary?.existingBlockChanges.map(\.blockID)
            == [scenario.fixture.existingBlockID])
        #expect(coordinator.state == .quiet)
    }

    @Test("A fresh production adjustment never moves a plan before the reference time")
    @MainActor
    func productionAdjustmentNeverMovesPlanIntoThePast() async throws {
        let scenario = try await makeScenario()
        let source = try #require(scenario.dataSource.executionFeedback)
        let coordinator = ExecutionFeedbackCoordinator(
            dataSource: source,
            calendar: scenario.fixture.calendar,
            now: { scenario.fixture.now }
        )

        let entry = await coordinator.openFreshPlanAdjustmentReview()

        let review = try #require(entry)
        guard case .proposals(let set) = review.outcome else {
            Issue.record("Expected a fresh adaptive Proposal")
            return
        }
        let moves = ([set.primary].compactMap { $0 } + set.alternatives)
            .flatMap(\.existingBlockChanges)
        #expect(!moves.isEmpty)
        #expect(moves.allSatisfy { $0.after.start >= scenario.fixture.now })
    }

    @Test("Persisted overlap remains routable when an outcome prerequisite dominates mapping")
    func persistedConflictWithClarificationRoutesToPrerequisite() async throws {
        let scenario = try await makeScenario()
        try installOutcomeClarification(in: scenario.fixture)
        let before = try blockSignatures(scenario.fixture)
        let source = try #require(scenario.dataSource.executionFeedback)
        let cycle = try await source.evaluate(feedbackRequest(for: scenario.fixture))

        #expect(cycle.evaluation.assessment.hasFutureScheduleConflict)
        #expect(cycle.evaluation.assessment.reasons.contains { reason in
            if case .executionOutcomeConfirmationRequired = reason { return true }
            return false
        })
        guard case .clarificationRequired = cycle.evaluation.adaptiveResult.disposition else {
            Issue.record("Expected persisted outcome clarification to dominate the Proposal")
            return
        }

        let coordinator = ExecutionFeedbackCoordinator(
            dataSource: source,
            calendar: scenario.fixture.calendar,
            now: { scenario.fixture.now }
        )
        let destination = await coordinator.openFreshPlanAdjustmentDestination()
        guard case .prerequisite(let prerequisite) = destination,
              case .clarificationRequired = prerequisite.state else {
            Issue.record("Expected the persisted clarification route")
            return
        }
        #expect(coordinator.hasPlanAdjustmentNeed)
        #expect(try blockSignatures(scenario.fixture) == before)
    }

    @Test("Persisted overlap remains routable while an active timer defers planning")
    func persistedConflictWithOngoingExecutionRoutesToDeferral() async throws {
        let scenario = try await makeScenario()
        try await installOngoingExecution(in: scenario.fixture)
        let before = try blockSignatures(scenario.fixture)
        let source = try #require(scenario.dataSource.executionFeedback)
        let cycle = try await source.evaluate(feedbackRequest(for: scenario.fixture))

        #expect(cycle.evaluation.assessment.hasFutureScheduleConflict)
        #expect(cycle.evaluation.assessment.reasons.contains { reason in
            if case .ongoingExecutionConflict = reason { return true }
            return false
        })
        guard case .planningDeferred = cycle.evaluation.adaptiveResult.disposition else {
            Issue.record("Expected persisted ongoing execution to defer the Proposal")
            return
        }

        let coordinator = ExecutionFeedbackCoordinator(
            dataSource: source,
            calendar: scenario.fixture.calendar,
            now: { scenario.fixture.now }
        )
        let destination = await coordinator.openFreshPlanAdjustmentDestination()
        guard case .prerequisite(let prerequisite) = destination,
              case .planningDeferred = prerequisite.state else {
            Issue.record("Expected the persisted ongoing deferral route")
            return
        }
        #expect(coordinator.hasPlanAdjustmentNeed)
        #expect(try blockSignatures(scenario.fixture) == before)
    }

    @Test("Fresh persisted overlap yields one write-zero move Proposal and applies only on exact approval")
    func persistedOverlapMovesOnlyEligiblePlanAfterApproval() async throws {
        let scenario = try await makeScenario()
        let proposal = scenario.proposal

        #expect(scenario.cycle.evaluation.assessment.level == .replanRequired)
        #expect(scenario.cycle.evaluation.assessment.reasons.contains { reason in
            guard case .futureScheduleConflict(
                let blockID, let conflictingID, _, _
            ) = reason else { return false }
            return blockID == scenario.fixture.existingBlockID
                && conflictingID == scenario.directReceipt.scheduledBlockID
        })
        #expect(proposal.existingBlockChanges.map(\.blockID)
            == [scenario.fixture.existingBlockID])
        // Since step 1 the fixture's step, due within 7 days, joins the week by itself, so the
        // adjustment places it as well (S3); before, its project's deadline planned nothing.
        let step = WorkItemID(
            rawValue: "project-step:\(scenario.fixture.stepID.uuidString.lowercased())"
        )
        #expect(proposal.scheduleCandidates.map(\.workItemID) == [step])

        let beforeApproval = try blockSignatures(scenario.fixture)
        #expect(beforeApproval[scenario.directReceipt.scheduledBlockID]?.planState == .planned)
        #expect(beforeApproval[scenario.fixture.existingBlockID]?.planState == .planned)

        let result = try await scenario.dataSource.apply(
            proposal,
            PlanningApproval(
                proposalID: proposal.id,
                proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
                revision: proposal.revision,
                approvedAt: scenario.fixture.now,
                context: .adaptive(scenario.cycle.evaluation.assessment)
            )
        )
        guard case .applied(let success) = result else {
            Issue.record("Expected exact adaptive apply")
            return
        }

        #expect(success.createdBlockIDs.count == proposal.scheduleCandidates.count)
        #expect(success.cancelledBlockIDs.isEmpty)
        #expect(success.movedBlockIDs == [scenario.fixture.existingBlockID])
        let afterApproval = try blockSignatures(scenario.fixture)
        #expect(afterApproval[scenario.directReceipt.scheduledBlockID]
            == beforeApproval[scenario.directReceipt.scheduledBlockID])
        #expect(afterApproval[scenario.unrelatedBlockID]
            == beforeApproval[scenario.unrelatedBlockID])
        #expect(afterApproval[scenario.fixture.existingBlockID]?.planState == .planned)
        #expect(afterApproval[scenario.fixture.existingBlockID]?.start
            == proposal.existingBlockChanges.first?.after.start)
        #expect(afterApproval[scenario.fixture.existingBlockID]?.end
            == proposal.existingBlockChanges.first?.after.end)
        #expect(afterApproval[scenario.fixture.existingBlockID]?.approvalSource
            == beforeApproval[scenario.fixture.existingBlockID]?.approvalSource)
    }

    @Test("Reality drift makes adaptive apply stale and preserves the complete current schedule")
    func staleApplyIsWriteZero() async throws {
        let scenario = try await makeScenario()
        _ = try await scenario.fixture.owner.createMaruneFixedBlock(
            ScheduleBlockDraft(
                title: "Fresh unrelated Reality",
                plannedStart: scenario.fixture.now.addingTimeInterval(11 * 3_600),
                plannedEnd: scenario.fixture.now.addingTimeInterval(12 * 3_600)
            ),
            at: scenario.fixture.now.addingTimeInterval(1)
        )
        let beforeApply = try blockSignatures(scenario.fixture)

        await #expect(throws: PlanningApplyError.self) {
            _ = try await scenario.dataSource.apply(
                scenario.proposal,
                PlanningApproval(
                    proposalID: scenario.proposal.id,
                    proposalFingerprint: PlanningProposalContentIdentity.make(
                        scenario.proposal
                    ),
                    revision: scenario.proposal.revision,
                    approvedAt: scenario.fixture.now,
                    context: .adaptive(scenario.cycle.evaluation.assessment)
                )
            )
        }

        #expect(try blockSignatures(scenario.fixture) == beforeApply)
    }

    private struct Scenario {
        let fixture: Phase6GStoreFixture
        let dataSource: PlanningCommandDataSource
        let directReceipt: DirectAddScheduleReceipt
        let unrelatedBlockID: UUID
        let cycle: PlanningCommandExecutionFeedbackCycle
        let proposal: PlanningProposal
    }

    private struct BlockSignature: Equatable {
        let start: Date
        let end: Date
        let planState: ScheduledPlanState
        let approvalSource: ScheduleApprovalSource
        let supersededByBlockID: UUID?
    }

    private func feedbackRequest(
        for fixture: Phase6GStoreFixture
    ) -> ExecutionFeedbackRequest {
        ExecutionFeedbackRequest(
            planningRequest: PlanningRequest(
                now: fixture.now,
                horizon: DateInterval(
                    start: fixture.calendar.startOfDay(for: fixture.now),
                    end: fixture.calendar.date(
                        byAdding: .day,
                        value: 7,
                        to: fixture.calendar.startOfDay(for: fixture.now)
                    )!
                ),
                capacityAuthority: .userRequestedCandidateTime
            ),
            triggerSource: .scheduleChanged
        )
    }

    private func installOutcomeClarification(
        in fixture: Phase6GStoreFixture
    ) throws {
        let context = fixture.persistence.container.mainContext
        let workItem = try #require(try context.fetch(FetchDescriptor<WorkItem>()).first {
            $0.id == fixture.stepID
        })
        let block = ScheduledBlock(
            title: "Past required work",
            kind: .projectStepWork,
            planState: .planned,
            constraint: .flexible,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: fixture.now.addingTimeInterval(-2 * 3_600),
            plannedEnd: fixture.now.addingTimeInterval(-3_600),
            estimatedMinutes: 60,
            blocksPlanning: true,
            approvedAt: fixture.now.addingTimeInterval(-3 * 3_600),
            createdAt: fixture.now.addingTimeInterval(-3 * 3_600)
        )
        let workBlock = ProjectWorkBlock(
            projectIDSnapshot: fixture.projectID,
            projectStepIDSnapshot: fixture.stepID,
            projectTitleSnapshot: "Fixture Project",
            stepTitleSnapshot: "Fixture Step",
            estimatedMinutesSnapshot: 60,
            projectStep: workItem,
            scheduledBlock: block,
            createdAt: fixture.now.addingTimeInterval(-3 * 3_600)
        )
        let intent = ConfirmedPlanningIntent(
            sourceKindRaw: ConfirmedPlanningIntentSourceKind.project.rawValue,
            sourceStableID: fixture.projectID,
            scopeRaw: ConfirmedPlanningIntentScopeKind.persistent.rawValue,
            strengthRaw: CommitmentStrength.required.rawValue,
            roleRaw: CommitmentRole.focus.rawValue,
            targetModeRaw: ConfirmedPlanningIntentTargetMode.band.rawValue,
            targetUnitRaw: ConfirmedPlanningIntentTargetUnit.duration.rawValue,
            minimumValue: 60,
            desiredValue: 60,
            targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue,
            confirmationOriginRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue,
            confirmedAt: fixture.now.addingTimeInterval(-3 * 3_600),
            createdAt: fixture.now.addingTimeInterval(-3 * 3_600)
        )
        context.insert(block)
        context.insert(workBlock)
        context.insert(intent)
        try context.save()
    }

    private func installOngoingExecution(
        in fixture: Phase6GStoreFixture
    ) async throws {
        let context = fixture.persistence.container.mainContext
        let block = ScheduledBlock(
            title: "Ongoing work",
            kind: .maruneFixed,
            planState: .planned,
            constraint: .hard,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: .directUser,
            plannedStart: fixture.now.addingTimeInterval(-1_800),
            plannedEnd: fixture.now.addingTimeInterval(9_000),
            estimatedMinutes: 180,
            isUserLocked: true,
            blocksPlanning: true,
            approvedAt: fixture.now.addingTimeInterval(-3_600),
            createdAt: fixture.now.addingTimeInterval(-3_600)
        )
        let currentPlan = ScheduledBlock(
            title: "Current planned work",
            kind: .flexibleWork,
            planState: .planned,
            constraint: .flexible,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: fixture.now.addingTimeInterval(-900),
            plannedEnd: fixture.now.addingTimeInterval(1_800),
            estimatedMinutes: 45,
            blocksPlanning: true,
            approvedAt: fixture.now.addingTimeInterval(-3_600),
            createdAt: fixture.now.addingTimeInterval(-3_600)
        )
        context.insert(block)
        context.insert(currentPlan)
        try context.save()
        let snapshot = try await fixture.owner.fetchBlock(id: block.id)
        _ = try await fixture.owner.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: snapshot.updatedAt,
            deviceID: "phase7-persisted-deferral",
            at: fixture.now.addingTimeInterval(-900)
        )
    }

    private func makeScenario() async throws -> Scenario {
        let fixture = try Phase6GStoreFixture(existing: .systemMovable)
        let unrelated = try await fixture.owner.createMaruneFixedBlock(
            ScheduleBlockDraft(
                title: "Unrelated commitment",
                plannedStart: fixture.now.addingTimeInterval(9 * 3_600),
                plannedEnd: fixture.now.addingTimeInterval(10 * 3_600)
            ),
            at: fixture.now
        )
        let dataSource = PlanningCommandDataSource(
            store: fixture.owner,
            calendar: fixture.calendar,
            currentTimeProvider: { fixture.now }
        )
        let request = PlanningRequest(
            now: fixture.now,
            horizon: fixture.horizon,
            capacityAuthority: .userRequestedCandidateTime
        )
        let loaded = try await dataSource.load(request)
        let conflictContext = DirectScheduleConflictContext(
            snapshot: loaded.build.snapshot,
            revisionScope: loaded.build.scope,
            persistenceRevision: loaded.build.persistenceRevision
        )
        let context = fixture.persistence.container.mainContext
        let areaID = try #require(try context.fetch(FetchDescriptor<LifeArea>()).first?.id)
        let values = WorkItemWriteValues(
            title: "New fixed Reality",
            notes: nil,
            status: .notStarted,
            estimatedMinutes: nil,
            isCritical: false,
            deadline: .none,
            placement: .standalone(lifeAreaID: areaID)
        )
        let schedule = DirectScheduleWriteValues(
            plannedStart: fixture.now.addingTimeInterval(2 * 3_600),
            plannedEnd: fixture.now.addingTimeInterval(3 * 3_600),
            timeZoneIdentifier: fixture.calendar.timeZone.identifier
        )
        let submitted = try await fixture.owner.submitDirectScheduledWorkItem(
            workItem: values,
            schedule: schedule,
            conflictContext: conflictContext,
            calendar: fixture.calendar,
            at: fixture.now
        )
        let review = try #require(submitted.review)
        #expect(review.conflictingPlannedBlockIDs == [fixture.existingBlockID])
        let refreshed = try await dataSource.reload(review.revisionScope)
        let receipt = try await fixture.owner.confirmDirectScheduledWorkItem(
            workItem: values,
            schedule: schedule,
            review: review,
            conflictContext: DirectScheduleConflictContext(
                snapshot: refreshed.build.snapshot,
                revisionScope: refreshed.build.scope,
                persistenceRevision: refreshed.build.persistenceRevision
            ),
            calendar: fixture.calendar,
            at: fixture.now
        )

        let feedback = try #require(dataSource.executionFeedback)
        let cycle = try await feedback.evaluate(ExecutionFeedbackRequest(
            planningRequest: request,
            triggerSource: .scheduleChanged
        ))
        guard case .planningOutcome(.proposals(let set))
                = cycle.evaluation.adaptiveResult.disposition,
              let proposal = set.primary else {
            Issue.record("Expected a fresh adaptive Proposal for the persisted overlap")
            throw PlanningError.internalInvariantViolation(
                "missingPersistedConflictProposal"
            )
        }
        return Scenario(
            fixture: fixture,
            dataSource: dataSource,
            directReceipt: receipt,
            unrelatedBlockID: unrelated.id,
            cycle: cycle,
            proposal: proposal
        )
    }

    private func blockSignatures(
        _ fixture: Phase6GStoreFixture
    ) throws -> [UUID: BlockSignature] {
        Dictionary(uniqueKeysWithValues: try fixture.scheduledBlocks().map { block in
            (block.id, BlockSignature(
                start: block.plannedStart,
                end: block.plannedEnd,
                planState: block.planState,
                approvalSource: block.approvalSource,
                supersededByBlockID: block.supersededByBlockID
            ))
        })
    }
}

private enum Phase7DTestSupport {
    static let now = Phase6BTestSupport.now
    static let horizon = DateInterval(
        start: now,
        end: now.addingTimeInterval(7 * 86_400)
    )
    static let commitmentID = CommitmentID(rawValue: "phase7d-commitment")

    static func revision(_ value: String = "R20") -> PlanningRevision {
        PlanningRevision(fingerprint: "phase7d-\(value)")
    }

    static func scope(
        now: Date = now,
        horizon: DateInterval = horizon
    ) throws -> PlanningRevisionScope {
        try PlanningRevisionScope(
            referenceNow: now,
            horizon: horizon,
            evidenceStart: horizon.start,
            entityLimit: PlanningSnapshotReadRequest.defaultEntityLimit,
            confirmedIntents: []
        )
    }

    static func built(
        scope: PlanningRevisionScope? = nil,
        revision: PlanningRevision = revision(),
        existingBlocks: [ExistingBlockResource] = []
    ) throws -> PlanningContextBuildResult {
        let scope = try scope ?? self.scope()
        let interval = try PlanningTimeInterval(
            start: scope.horizon.start,
            end: scope.horizon.end
        )
        let context = PlanningContext(
            revision: revision,
            now: scope.referenceNow,
            horizon: scope.horizon,
            commitments: [],
            workGraph: try WorkGraph(items: []),
            resources: ResourceModel(
                horizon: interval,
                windows: [ResourceWindow(interval: interval, kind: .allocatable)],
                existingBlocks: existingBlocks
            ),
            demandEstimates: [],
            timeState: PlanningTimeState(
                temporalPressure: TemporalPressure(
                    profiles: PressureScope.allCasesForTests.map {
                        PressureProfile(
                            scope: $0,
                            level: .normal,
                            checkpoints: [],
                            completeness: .complete
                        )
                    },
                    bottlenecks: []
                ),
                sustainabilityState: SustainabilityState(
                    level: .unknown,
                    evidence: [.insufficientEvidence],
                    confidence: .low
                ),
                allocationAlignment: try AllocationAlignment(commitments: [])
            )
        )
        let snapshot = PlanningSnapshot(
            capturedAt: scope.referenceNow,
            horizon: scope.horizon,
            revision: revision,
            projects: [],
            projectSteps: [],
            routines: [],
            scheduledBlocks: [],
            executions: [],
            externalEvents: [],
            intentInputs: []
        )
        return PlanningContextBuildResult(
            scope: scope,
            snapshot: snapshot,
            context: context
        )
    }

    static func assessment(
        scope: PlanningRevisionScope,
        revision: PlanningRevision,
        reasons: [ReplanNeedReason]
    ) throws -> ReplanNeedAssessment {
        try ReplanNeedAssessment(
            basedOnRevision: revision,
            observedAsOf: scope.referenceNow,
            evaluatedScope: scope,
            reasons: reasons
        )
    }

    static func suggestedAssessment(
        _ built: PlanningContextBuildResult
    ) throws -> ReplanNeedAssessment {
        try assessment(
            scope: built.scope,
            revision: built.context.revision,
            reasons: [.targetCoverageLost(commitmentID: commitmentID)]
        )
    }

    static func replan(
        built: PlanningContextBuildResult,
        assessment: ReplanNeedAssessment,
        outcome: PlanningOutcome
    ) async throws -> AdaptiveReplanResult {
        try await AdaptiveReplanner(
            contextBuilder: Phase7DContextBuilderSpy(result: built),
            pipeline: Phase7DPipelineSpy(outcome: outcome)
        ).replan(
            assessment: assessment,
            request: AdaptiveReplanRequest(scope: built.scope)
        )
    }

    static func proposalOutcome(
        revision: PlanningRevision,
        scope: PlanningRevisionScope,
        material: Bool
    ) throws -> PlanningOutcome {
        let value = proposal(
            id: material ? "material" : "zero",
            revision: revision,
            scope: scope,
            material: material,
            allocationPlanKey: "plan"
        )
        return .proposals(try RankedProposalSet(
            primary: value,
            alternatives: [],
            ambiguity: nil
        ))
    }

    static func ambiguousOutcome(
        revision: PlanningRevision,
        scope: PlanningRevisionScope
    ) throws -> PlanningOutcome {
        let first = proposal(
            id: "a",
            revision: revision,
            scope: scope,
            material: true,
            allocationPlanKey: "policy-a"
        )
        let second = proposal(
            id: "b",
            revision: revision,
            scope: scope,
            material: true,
            allocationPlanKey: "policy-b"
        )
        return .proposals(try RankedProposalSet(
            primary: nil,
            alternatives: [first, second],
            ambiguity: .allocationPreferenceRequired([first.id, second.id])
        ))
    }

    static func proposal(
        id: String,
        revision: PlanningRevision,
        scope: PlanningRevisionScope,
        material: Bool,
        allocationPlanKey: String
    ) -> PlanningProposal {
        let candidate: ScheduleCandidate? = material ? ScheduleCandidate(
            commitmentID: commitmentID,
            workItemID: WorkItemID(rawValue: "phase7d-work"),
            allocationGrantKey: "grant",
            allocatedAmount: .duration((try? PlanningDuration(minutes: 60)) ?? .zero),
            interval: try! PlanningTimeInterval(
                start: scope.referenceNow.addingTimeInterval(3_600),
                end: scope.referenceNow.addingTimeInterval(7_200)
            ),
            tier: .focusDesired,
            reasons: [.preservesExistingApprovedBlock]
        ) : nil
        return PlanningProposal(
            id: PlanningProposalID(rawValue: id),
            revision: revision,
            allocationPlanKey: allocationPlanKey,
            allocationPlan: AllocationPlan(
                grants: [],
                deficits: [],
                tradeoffs: []
            ),
            scheduleCandidates: candidate.map { [$0] } ?? [],
            reasons: [.preservesExistingApprovedBlock],
            validation: .valid,
            revisionScope: scope
        )
    }

    static func uuid(_ suffix: Int) -> UUID {
        UUID(uuidString: String(
            format: "00000000-0000-0000-0000-%012d",
            71_000 + suffix
        ))!
    }
}

private extension PressureScope {
    static let allCasesForTests: [PressureScope] = [
        .requiredOnly,
        .committedMinimums,
        .desiredPlan,
    ]
}

private final class Phase7DContextBuilderSpy: PlanningContextBuilding, @unchecked Sendable {
    private let lock = NSLock()
    private var invocationCount = 0
    private let result: PlanningContextBuildResult

    init(result: PlanningContextBuildResult) {
        self.result = result
    }

    func build(request _: PlanningRequest) async throws -> PlanningContextBuildResult {
        record()
        return result
    }

    func build(scope _: PlanningRevisionScope) async throws -> PlanningContextBuildResult {
        record()
        return result
    }

    func count() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return invocationCount
    }

    private func record() {
        lock.lock()
        invocationCount += 1
        lock.unlock()
    }
}

private final class Phase7DPipelineSpy: PlanningFromContextPlanning, @unchecked Sendable {
    private let lock = NSLock()
    private var invocationCount = 0
    private var contexts: [PlanningContext] = []
    private var scopes: [PlanningRevisionScope] = []
    private let outcome: PlanningOutcome
    private let error: PlanningError?

    init(
        outcome: PlanningOutcome,
        error: PlanningError? = nil
    ) {
        self.outcome = outcome
        self.error = error
    }

    func plan(
        context: PlanningContext,
        scope: PlanningRevisionScope
    ) throws -> PlanningOutcome {
        lock.lock()
        invocationCount += 1
        contexts.append(context)
        scopes.append(scope)
        lock.unlock()
        if let error { throw error }
        return outcome
    }

    func count() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return invocationCount
    }

    func lastContext() -> PlanningContext? {
        lock.lock()
        defer { lock.unlock() }
        return contexts.last
    }

    func lastScope() -> PlanningRevisionScope? {
        lock.lock()
        defer { lock.unlock() }
        return scopes.last
    }
}
