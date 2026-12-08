import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("WorkItem planning request apply")
struct WorkItemPlanningRequestApplyTests {
    @Test("Repair apply creates exact unused time without rewriting WorkItem estimate")
    func repairApplyPreservesStoredEstimate() async throws {
        let fixture = try WorkItemRequestTestFixture(estimatedMinutes: 45)
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(8 * 3_600)
        )
        try fixture.insertLinkedBlock(
            state: .planned,
            start: period.start,
            end: period.start.addingTimeInterval(60 * 60),
            blocksPlanning: true
        )
        let repair = try WorkItemPlanningRequest(
            source: fixture.source,
            purpose: .repairUnusedScheduledTime(scheduledBlockID: UUID()),
            requestedDuration: PlanningDuration(minutes: 75),
            selectedPeriod: period
        )
        let proposal = try await PlanningOrchestrator(contextBuilder: fixture.builder).plan(
            request: PlanningRequest(
                now: fixture.now,
                horizon: DateInterval(start: fixture.now, end: period.end),
                capacityAuthority: .userRequestedCandidateTime,
                workItemRequest: repair
            )
        )
        guard case .proposals(let proposals) = proposal,
              let exactProposal = proposals.primary else {
            Issue.record("Expected repair proposal")
            return
        }

        let result = try await PlanningApplyService(
            contextBuilder: fixture.builder,
            writer: fixture.owner
        ).apply(proposal: exactProposal, approval: approval(for: exactProposal))
        guard case .applied(let success) = result else {
            Issue.record("Expected repair apply")
            return
        }
        #expect(success.createdBlockIDs.count == 1)
        let inspection = ModelContext(fixture.persistence.container)
        let storedItem = try #require(try inspection.fetch(
            FetchDescriptor<WorkItem>()
        ).first { $0.id == fixture.workItemID })
        #expect(storedItem.estimatedMinutes == 45)
    }

    @Test("Mixed feasible demand applies only the requested WorkItem")
    func mixedFeasibilityAppliesTargetOnly() async throws {
        let now = Date()
        let fixture = try WorkItemRequestTestFixture(
            now: now
        )
        let other = try fixture.insertOtherWork(
            title: "필수 제출",
            minutes: 60,
            strength: .required,
            role: .focus
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(4 * 3_600)
        )
        let proposal = try await fixture.proposal(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        #expect(proposal.scheduleCandidates.count == 1)
        #expect(proposal.requestFeasibilityWitness?.placement.scheduleCandidates.count == 2)

        let result = try await PlanningApplyService(
            contextBuilder: fixture.builder,
            writer: fixture.owner
        ).apply(proposal: proposal, approval: approval(for: proposal))
        guard case .applied(let success) = result else {
            Issue.record("Expected the exact mixed-feasibility proposal to apply")
            return
        }
        #expect(success.createdBlockIDs.count == 1)
        let blocks = try ModelContext(fixture.persistence.container)
            .fetch(FetchDescriptor<ScheduledBlock>())
        #expect(blocks.filter { $0.semanticWorkItemID == fixture.workItemID }.count == 1)
        #expect(blocks.allSatisfy { $0.semanticWorkItemID != other.item.id })
    }

    @Test("Today request plans and applies one real standalone block without rewriting effort")
    func todayStandaloneRequestAppliesExactlyOnce() async throws {
        let now = Date()
        let fixture = try WorkItemRequestTestFixture(now: now, estimatedMinutes: nil)
        let period = fixture.period(
            start: now.addingTimeInterval(-3_600),
            end: now.addingTimeInterval(6 * 3_600)
        )
        let proposal = try await fixture.proposal(durationMinutes: 60, period: period)
        let candidate = try #require(proposal.scheduleCandidates.first)
        #expect(candidate.interval.start > now)

        let result = try await PlanningApplyService(
            contextBuilder: fixture.builder,
            writer: fixture.owner
        ).apply(
            proposal: proposal,
            approval: approval(for: proposal)
        )
        guard case .applied(let success) = result else {
            Issue.record("Expected applied request")
            return
        }
        #expect(success.createdBlockIDs.count == 1)
        let inspection = ModelContext(fixture.persistence.container)
        let blocks = try inspection.fetch(FetchDescriptor<ScheduledBlock>())
        let block = try #require(blocks.first {
            $0.semanticWorkItemID == fixture.workItemID
        })
        #expect(block.plannedStart == candidate.interval.start)
        #expect(block.plannedEnd == candidate.interval.end)
        #expect(block.estimatedMinutes == 60)
        let storedItem = try #require(try inspection.fetch(
            FetchDescriptor<WorkItem>()
        ).first { $0.id == fixture.workItemID })
        #expect(storedItem.estimatedMinutes == nil)
        #expect(storedItem.status == .notStarted)
    }

    @Test(
        "A 보류 Project request keeps exact source, Area, deadlines, status, pace and effort",
        arguments: StoredProjectPair.onHold
    )
    func onHoldProjectRequestAppliesWithoutActivation(pair: StoredProjectPair) async throws {
        let now = Date()
        let itemDeadline = now.addingTimeInterval(5 * 3_600)
        let projectDeadline = now.addingTimeInterval(6 * 3_600)
        let fixture = try WorkItemRequestTestFixture(
            now: now,
            projectLinked: true,
            projectStatus: pair.status,
            projectPace: pair.pace,
            estimatedMinutes: 45,
            deadline: .exactDateTime(itemDeadline),
            projectDeadline: projectDeadline
        )
        let period = fixture.period(
            start: now.addingTimeInterval(3_600),
            end: now.addingTimeInterval(8 * 3_600)
        )
        let proposal = try await fixture.proposal(durationMinutes: 120, period: period)
        let candidate = try #require(proposal.scheduleCandidates.first)
        #expect(candidate.interval.end <= itemDeadline)
        #expect(candidate.interval.end <= projectDeadline)

        _ = try await PlanningApplyService(
            contextBuilder: fixture.builder,
            writer: fixture.owner
        ).apply(proposal: proposal, approval: approval(for: proposal))

        let inspection = ModelContext(fixture.persistence.container)
        let detail = try #require(try inspection.fetch(
            FetchDescriptor<ProjectWorkBlock>()
        ).first { $0.workItemIDSnapshot == fixture.workItemID })
        #expect(detail.projectIDSnapshot == fixture.projectID)
        #expect(detail.workItem?.project?.id == fixture.projectID)
        #expect(detail.scheduledBlock?.lifeArea?.id == fixture.areaID)
        #expect(detail.estimatedMinutesSnapshot == 120)
        let project = try #require(try inspection.fetch(FetchDescriptor<Project>())
            .first { $0.id == fixture.projectID })
        #expect(project.status == pair.status)
        #expect(project.paceState == pair.pace)
        #expect(project.classification == .onHold)
        #expect(detail.workItem?.estimatedMinutes == 45)
    }

    @Test(
        "A 완료 Project takes no explicit request, at any pace",
        arguments: PaceState.allCases
    )
    func completedProjectRefusesARequest(pace: PaceState) async throws {
        let now = Date()
        let fixture = try WorkItemRequestTestFixture(
            now: now,
            projectLinked: true,
            projectStatus: .completed,
            projectPace: pace,
            estimatedMinutes: 45
        )
        let period = fixture.period(
            start: now.addingTimeInterval(3_600),
            end: now.addingTimeInterval(8 * 3_600)
        )

        await #expect(throws: PlanningError.invalidRequest) {
            _ = try await fixture.outcome(durationMinutes: 60, period: period)
        }
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test(
        "Ordinary nil-request actor apply still rejects a 보류 Project",
        arguments: StoredProjectPair.onHold
    )
    func nilRequestDoesNotBroadenPlannedProjectEligibility(pair: StoredProjectPair) async throws {
        // An explicit request is the only way into a Project the weekly plan does not read.
        let fixture = try WorkItemRequestTestFixture(
            now: Date(),
            projectLinked: true,
            projectStatus: pair.status,
            projectPace: pair.pace
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(6 * 3_600)
        )
        let proposal = try await fixture.proposal(durationMinutes: 60, period: period)
        let candidate = try #require(proposal.scheduleCandidates.first)
        let requestScope = try #require(proposal.revisionScope)
        let nilScope = try PlanningRevisionScope(
            referenceNow: requestScope.referenceNow,
            horizon: requestScope.horizon,
            evidenceStart: requestScope.evidenceStart,
            entityLimit: requestScope.entityLimit,
            canonicalizationVersion: requestScope.canonicalizationVersion,
            capacityAuthority: requestScope.capacityAuthority,
            confirmedIntents: requestScope.confirmedIntents,
            workItemRequest: nil
        )
        let ordinary = try await fixture.builder.build(scope: nilScope)
        let projectID = try #require(fixture.projectID)
        let plan = Phase6PlanningMutationPlan(
            proposalID: proposal.id,
            proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
            expectedRevision: ordinary.context.revision,
            expectedPersistenceRevision: ordinary.persistenceRevision,
            revisionScope: nilScope,
            approvedAt: Date(),
            approvalContext: .initial,
            planningReasons: [],
            tradeoffCodes: [],
            creates: [Phase6PlanningCreateMutation(
                workItemID: fixture.planningWorkItemID,
                source: .project(projectID: projectID, stepID: fixture.workItemID),
                interval: candidate.interval,
                plannedMinutes: 60
            )],
            moves: []
        )

        await #expect(throws: PlanningApplyError.self) {
            _ = try await fixture.owner.applyPhase6PlanningMutationPlan(plan)
        }
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Elapsed candidate is rejected at service clock before any writer call")
    func elapsedStartRejectsBeforeWriter() async throws {
        let fixture = try WorkItemRequestTestFixture(now: Date())
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(-3_600),
            end: fixture.now.addingTimeInterval(4 * 3_600)
        )
        let proposal = try await fixture.proposal(durationMinutes: 60, period: period)
        let start = try #require(proposal.scheduleCandidates.first?.interval.start)
        let writer = Phase6GWriterSpy()
        let service = PlanningApplyService(
            contextBuilder: fixture.builder,
            writer: writer,
            currentTimeProvider: { start }
        )

        await #expect(throws: PlanningApplyError.self) {
            _ = try await service.apply(
                proposal: proposal,
                approval: approval(for: proposal)
            )
        }
        #expect(await writer.calls == 0)
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Elapsed candidate is independently rejected at the actor clock")
    func elapsedStartRejectsAtActor() async throws {
        let fixture = try WorkItemRequestTestFixture(now: Date())
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(-3_600),
            end: fixture.now.addingTimeInterval(4 * 3_600)
        )
        let proposal = try await fixture.proposal(durationMinutes: 60, period: period)
        let candidate = try #require(proposal.scheduleCandidates.first)
        let scope = try #require(proposal.revisionScope)
        let fresh = try await fixture.builder.build(scope: scope)
        let exactApproval = approval(for: proposal)
        let plan = try Phase6PlanningMutationPlanBuilder().build(
            proposal: proposal,
            approval: exactApproval,
            context: fresh.context,
            persistenceRevision: fresh.persistenceRevision
        )
        let elapsedActor = ScheduleStoreActor(
            modelContainer: fixture.persistence.container,
            operationalGate: fixture.persistence.operationalGate,
            currentTimeProvider: { candidate.interval.start }
        )

        await #expect(throws: PlanningApplyError.self) {
            _ = try await elapsedActor.applyPhase6PlanningMutationPlan(plan)
        }
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Actor rejects when a non-target feasibility candidate expires after service validation")
    func nonTargetWitnessExpiryRejectsAtActor() async throws {
        let fixture = try WorkItemRequestTestFixture(now: Date())
        let other = try fixture.insertOtherWork(
            title: "필수 제출",
            minutes: 60,
            strength: .required,
            role: .focus
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(4 * 3_600)
        )
        let proposal = try await fixture.proposal(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        let nonTargetStart = try #require(proposal.requestFeasibilityWitness?
            .placement.scheduleCandidates.first(where: {
                $0.workItemID != fixture.planningWorkItemID
            })?.interval.start)
        let targetStart = try #require(proposal.scheduleCandidates.first?.interval.start)
        #expect(nonTargetStart < targetStart)
        let scope = try #require(proposal.revisionScope)
        let fresh = try await fixture.builder.build(scope: scope)
        let plan = try Phase6PlanningMutationPlanBuilder().build(
            proposal: proposal,
            approval: approval(for: proposal),
            context: fresh.context,
            persistenceRevision: fresh.persistenceRevision
        )
        let actor = ScheduleStoreActor(
            modelContainer: fixture.persistence.container,
            operationalGate: fixture.persistence.operationalGate,
            currentTimeProvider: { nonTargetStart }
        )

        do {
            _ = try await actor.applyPhase6PlanningMutationPlan(plan)
            Issue.record("Expired non-target feasibility must reject before mutation")
        } catch let error as PlanningApplyError {
            #expect(error == .proposalRejected([
                .workItemRequestContractViolation(fixture.planningWorkItemID),
            ]))
        }
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("A protected deficit in a request witness is rejected before any write")
    func protectedDeficitWitnessCannotAcquireApplyAuthority() async throws {
        let fixture = try WorkItemRequestTestFixture(now: Date())
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(6 * 3_600)
        )
        let original = try await fixture.proposal(
            durationMinutes: 60,
            period: period
        )
        let scope = try #require(original.revisionScope)
        let request = try #require(scope.workItemRequest)
        let witness = try #require(original.requestFeasibilityWitness)
        let protectedDeficit = AllocationDeficit(
            commitmentID: WorkItemPlanningRequestContract.targetCommitmentID(request),
            tier: .intendedMinimum,
            amount: .duration(try PlanningDuration(minutes: 30)),
            failure: .allocationCapacityExhausted
        )
        let malformedPlan = AllocationPlan(
            grants: witness.placement.allocationPlan.grants,
            deficits: witness.placement.allocationPlan.deficits + [protectedDeficit],
            tradeoffs: witness.placement.allocationPlan.tradeoffs
        )
        let malformedPlacement = PlacementDraft(
            allocationPlanKey: PlacementIdentity.allocationPlanKey(malformedPlan),
            allocationPlan: malformedPlan,
            scheduleCandidates: witness.placement.scheduleCandidates,
            existingBlockChanges: witness.placement.existingBlockChanges,
            existingBlockCancellations: witness.placement.existingBlockCancellations,
            quality: witness.placement.quality,
            searchEvidence: witness.placement.searchEvidence
        )
        let targetCandidates = malformedPlacement.scheduleCandidates.filter {
            $0.workItemID == fixture.planningWorkItemID
        }
        let projection = PlacementDraft(
            allocationPlanKey: malformedPlacement.allocationPlanKey,
            allocationPlan: malformedPlan,
            scheduleCandidates: targetCandidates,
            existingBlockChanges: [],
            existingBlockCancellations: [],
            quality: malformedPlacement.quality,
            searchEvidence: malformedPlacement.searchEvidence
        )
        let witnessFingerprint = PlacementIdentity.requestFeasibilityFingerprint(
            malformedPlacement
        )
        let malformedID = PlacementIdentity.proposalID(
            revision: original.revision,
            placement: projection,
            workItemRequest: request,
            requestFeasibilityFingerprint: witnessFingerprint
        )
        let malformed = PlanningProposal(
            id: malformedID,
            revision: original.revision,
            allocationPlanKey: malformedPlacement.allocationPlanKey,
            allocationPlan: malformedPlan,
            scheduleCandidates: targetCandidates,
            existingBlockChanges: [],
            existingBlockCancellations: [],
            projectedState: nil,
            tradeoffs: original.tradeoffs,
            quality: malformedPlacement.quality,
            searchEvidence: malformedPlacement.searchEvidence,
            reasons: original.reasons,
            validation: original.validation,
            revisionScope: scope,
            requestFeasibilityWitness: WorkItemPlanningRequestFeasibilityWitness(
                proposalID: malformedID,
                contentFingerprint: witnessFingerprint,
                placement: malformedPlacement
            )
        )
        #expect(!WorkItemPlanningRequestContract.acceptsFeasibility(
            plan: malformedPlan,
            request: request
        ))
        let writer = Phase6GWriterSpy()

        do {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.builder,
                writer: writer
            ).apply(
                proposal: malformed,
                approval: approval(for: malformed)
            )
            Issue.record("A protected witness deficit must fail the request contract")
        } catch let error as PlanningApplyError {
            #expect(error == .proposalRejected([
                .workItemRequestContractViolation(fixture.planningWorkItemID),
            ]))
        }
        #expect(await writer.calls == 0)
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Request target, amount and period are part of exact approval identity")
    func requestIdentityTamperingRejectsBeforeWriter() async throws {
        let fixture = try WorkItemRequestTestFixture(now: Date())
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(6 * 3_600)
        )
        let original = try await fixture.proposal(durationMinutes: 60, period: period)
        let scope = try #require(original.revisionScope)
        let changedPeriod = fixture.period(
            start: period.start,
            end: period.end.addingTimeInterval(3_600)
        )
        let changedRequest = try WorkItemPlanningRequest(
            source: .standaloneWorkItem(
                workItemID: UUID(),
                lifeAreaID: fixture.areaID
            ),
            requestedDuration: PlanningDuration(minutes: 90),
            selectedPeriod: changedPeriod
        )
        let changedScope = try PlanningRevisionScope(
            referenceNow: scope.referenceNow,
            horizon: DateInterval(start: scope.horizon.start, end: changedPeriod.end),
            evidenceStart: scope.evidenceStart,
            entityLimit: scope.entityLimit,
            canonicalizationVersion: scope.canonicalizationVersion,
            capacityAuthority: scope.capacityAuthority,
            confirmedIntents: scope.confirmedIntents,
            workItemRequest: changedRequest
        )
        let tampered = replacing(original, scope: changedScope)
        let writer = Phase6GWriterSpy()

        await #expect(throws: PlanningApplyError.proposalIntegrityMismatch) {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.builder,
                writer: writer
            ).apply(
                proposal: tampered,
                approval: approval(for: original)
            )
        }
        #expect(await writer.calls == 0)
    }

    @Test("Completion after review makes request stale with zero schedule writes")
    func completionAfterReviewRejects() async throws {
        let fixture = try WorkItemRequestTestFixture(now: Date())
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(6 * 3_600)
        )
        let proposal = try await fixture.proposal(durationMinutes: 60, period: period)
        _ = try await fixture.owner.setWorkItemStatus(
            id: fixture.workItemID,
            expectedUpdatedAt: fixture.item.updatedAt,
            status: .completed,
            at: fixture.now.addingTimeInterval(1)
        )
        let writer = Phase6GWriterSpy()
        await #expect(throws: PlanningApplyError.self) {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.builder,
                writer: writer
            ).apply(proposal: proposal, approval: approval(for: proposal))
        }
        #expect(await writer.calls == 0)
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("WorkItem reparenting after review makes the request stale")
    func reparentAfterReviewRejects() async throws {
        let fixture = try WorkItemRequestTestFixture(now: Date())
        let destination = LifeArea(
            name: "Moved Area",
            createdAt: fixture.now.addingTimeInterval(-86_400)
        )
        fixture.context.insert(destination)
        try fixture.context.save()
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(6 * 3_600)
        )
        let proposal = try await fixture.proposal(durationMinutes: 60, period: period)
        _ = try await fixture.owner.reparentWorkItem(
            id: fixture.workItemID,
            expectedUpdatedAt: fixture.item.updatedAt,
            to: .standalone(lifeAreaID: destination.id),
            at: fixture.now.addingTimeInterval(1)
        )
        let writer = Phase6GWriterSpy()

        await #expect(throws: PlanningApplyError.self) {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.builder,
                writer: writer
            ).apply(proposal: proposal, approval: approval(for: proposal))
        }
        #expect(await writer.calls == 0)
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("WorkItem deletion after review makes the request stale")
    func deletionAfterReviewRejects() async throws {
        let fixture = try WorkItemRequestTestFixture(now: Date())
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(6 * 3_600)
        )
        let proposal = try await fixture.proposal(durationMinutes: 60, period: period)
        try await fixture.owner.deleteWorkItem(
            id: fixture.workItemID,
            expectedUpdatedAt: fixture.item.updatedAt,
            at: fixture.now.addingTimeInterval(1)
        )
        let writer = Phase6GWriterSpy()

        await #expect(throws: PlanningApplyError.self) {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.builder,
                writer: writer
            ).apply(proposal: proposal, approval: approval(for: proposal))
        }
        #expect(await writer.calls == 0)
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("A Reality schedule change after review makes the request stale")
    func realityChangeAfterReviewRejects() async throws {
        let fixture = try WorkItemRequestTestFixture(now: Date())
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(6 * 3_600)
        )
        let proposal = try await fixture.proposal(durationMinutes: 60, period: period)
        try fixture.insertUnlinkedBlock(
            kind: .maruneFixed,
            constraint: .hard,
            approvalSource: .directUser,
            start: period.start,
            end: period.start.addingTimeInterval(1_800),
            isUserLocked: true
        )
        let writer = Phase6GWriterSpy()

        await #expect(throws: PlanningApplyError.self) {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.builder,
                writer: writer
            ).apply(proposal: proposal, approval: approval(for: proposal))
        }
        #expect(await writer.calls == 0)
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
    }

    @Test("Non-target Reality change invalidates a mixed witness before writer")
    func nonTargetRealityChangeInvalidatesMixedWitness() async throws {
        let fixture = try WorkItemRequestTestFixture(now: Date())
        try fixture.insertUnlinkedBlock(
            kind: .maruneFixed,
            constraint: .hard,
            approvalSource: .directUser,
            start: fixture.now,
            end: fixture.now.addingTimeInterval(60),
            isUserLocked: true
        )
        let other = try fixture.insertOtherWork(
            title: "필수 제출",
            minutes: 60,
            strength: .required,
            role: .focus
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(4 * 3_600)
        )
        let proposal = try await fixture.proposal(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        try fixture.insertUnlinkedBlock(
            kind: .maruneFixed,
            constraint: .hard,
            approvalSource: .directUser,
            start: period.end.addingTimeInterval(-1_800),
            end: period.end,
            isUserLocked: true
        )
        let writer = Phase6GWriterSpy()

        await #expect(throws: PlanningApplyError.self) {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.builder,
                writer: writer
            ).apply(proposal: proposal, approval: approval(for: proposal))
        }
        #expect(await writer.calls == 0)
        let blocks = try fixture.context.fetch(FetchDescriptor<ScheduledBlock>())
        #expect(blocks.allSatisfy { $0.semanticWorkItemID != fixture.workItemID })
        #expect(blocks.allSatisfy { $0.semanticWorkItemID != other.item.id })
    }

    @Test("Witness content and request choice are exact approval identity")
    func witnessAndChoiceTamperingRejectBeforeWriter() async throws {
        let fixture = try WorkItemRequestTestFixture(now: Date())
        let other = try fixture.insertOtherWork(
            title: "독서 목표",
            minutes: 60,
            strength: .intended,
            role: .maintain
        )
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(60)).addingTimeInterval(120 * 60)
        )
        let undecided = try await fixture.outcome(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        guard case .resolutionRequired(let options) = undecided,
              let choice = options.first(where: {
                  $0.kind == .chooseWorkItemRequestTradeoff
              }) else {
            Issue.record("Expected exact choice evidence")
            return
        }
        let proposal = try await fixture.proposal(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)],
            choice: .preferRequest(
                over: [other.commitmentID],
                resolutionID: choice.id
            )
        )
        let scope = try #require(proposal.revisionScope)
        let request = try #require(scope.workItemRequest)
        let changedRequest = try WorkItemPlanningRequest(
            source: request.source,
            requestedDuration: request.requestedDuration,
            selectedPeriod: request.selectedPeriod,
            choice: .preserveExistingDesired(
                [other.commitmentID],
                resolutionID: choice.id
            )
        )
        let changedScope = try PlanningRevisionScope(
            referenceNow: scope.referenceNow,
            horizon: scope.horizon,
            evidenceStart: scope.evidenceStart,
            entityLimit: scope.entityLimit,
            canonicalizationVersion: scope.canonicalizationVersion,
            capacityAuthority: scope.capacityAuthority,
            confirmedIntents: scope.confirmedIntents,
            workItemRequest: changedRequest
        )
        let choiceTampered = replacing(proposal, scope: changedScope)
        let writer = Phase6GWriterSpy()

        await #expect(throws: PlanningApplyError.proposalIntegrityMismatch) {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.builder,
                writer: writer
            ).apply(proposal: choiceTampered, approval: approval(for: proposal))
        }
        let witness = try #require(proposal.requestFeasibilityWitness)
        let movedCandidate = try #require(witness.placement.scheduleCandidates.first)
        let changedCandidate = ScheduleCandidate(
            commitmentID: movedCandidate.commitmentID,
            workItemID: movedCandidate.workItemID,
            allocationGrantKey: movedCandidate.allocationGrantKey,
            allocatedAmount: movedCandidate.allocatedAmount,
            interval: try PlanningTimeInterval(
                start: movedCandidate.interval.start.addingTimeInterval(60),
                end: movedCandidate.interval.end.addingTimeInterval(60)
            ),
            tier: movedCandidate.tier,
            reasons: movedCandidate.reasons
        )
        let changedPlacement = PlacementDraft(
            allocationPlanKey: witness.placement.allocationPlanKey,
            allocationPlan: witness.placement.allocationPlan,
            scheduleCandidates: [changedCandidate]
                + Array(witness.placement.scheduleCandidates.dropFirst()),
            existingBlockChanges: witness.placement.existingBlockChanges,
            existingBlockCancellations: witness.placement.existingBlockCancellations,
            quality: witness.placement.quality,
            searchEvidence: witness.placement.searchEvidence
        )
        let witnessTampered = replacing(
            proposal,
            witness: WorkItemPlanningRequestFeasibilityWitness(
                proposalID: witness.proposalID,
                contentFingerprint: witness.contentFingerprint,
                placement: changedPlacement
            )
        )
        await #expect(throws: PlanningApplyError.proposalIntegrityMismatch) {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.builder,
                writer: writer
            ).apply(proposal: witnessTampered, approval: approval(for: proposal))
        }
        #expect(await writer.calls == 0)
    }

    @Test("Elapsed non-target witness evidence rejects before writer")
    func elapsedNonTargetWitnessRejectsBeforeWriter() async throws {
        let fixture = try WorkItemRequestTestFixture(now: Date())
        try fixture.insertUnlinkedBlock(
            kind: .maruneFixed,
            constraint: .hard,
            approvalSource: .directUser,
            start: fixture.now,
            end: fixture.now.addingTimeInterval(60),
            isUserLocked: true
        )
        let other = try fixture.insertOtherWork(
            title: "필수 제출",
            minutes: 60,
            strength: .required,
            role: .focus
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(4 * 3_600)
        )
        let proposal = try await fixture.proposal(
            durationMinutes: 120,
            period: period,
            intentEvidence: [.confirmed(other.intent)]
        )
        let nonTargetStart = try #require(proposal.requestFeasibilityWitness?
            .placement.scheduleCandidates.first {
                $0.workItemID != fixture.planningWorkItemID
            }?.interval.start)
        let writer = Phase6GWriterSpy()

        await #expect(throws: PlanningApplyError.self) {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.builder,
                writer: writer,
                currentTimeProvider: { nonTargetStart }
            ).apply(proposal: proposal, approval: approval(for: proposal))
        }
        #expect(await writer.calls == 0)
    }

    @Test("Repeated approval cannot duplicate a request block")
    func repeatedApprovalWritesOnlyOnce() async throws {
        let fixture = try WorkItemRequestTestFixture(now: Date())
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(6 * 3_600)
        )
        let proposal = try await fixture.proposal(durationMinutes: 60, period: period)
        let service = PlanningApplyService(
            contextBuilder: fixture.builder,
            writer: fixture.owner
        )
        let exactApproval = approval(for: proposal)
        _ = try await service.apply(proposal: proposal, approval: exactApproval)
        await #expect(throws: PlanningApplyError.self) {
            _ = try await service.apply(
                proposal: proposal,
                approval: exactApproval
            )
        }
        let inspection = ModelContext(fixture.persistence.container)
        #expect(try inspection.fetch(FetchDescriptor<ScheduledBlock>()).filter {
            $0.semanticWorkItemID == fixture.workItemID
        }.count == 1)
    }

    @Test("Applied request source link survives disk reopen")
    func diskReopenRetainsExactBlockAndSource() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MaruneWorkItemRequest-\(UUID().uuidString)")
        let storeURL = directory.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: directory) }
        var expected: (workItemID: UUID, areaID: UUID, start: Date, end: Date)?
        do {
            let persistence = try PersistenceController.temporaryDisk(at: storeURL)
            let fixture = try WorkItemRequestTestFixture(
                now: Date(),
                persistence: persistence
            )
            let period = fixture.period(
                start: fixture.now.addingTimeInterval(3_600),
                end: fixture.now.addingTimeInterval(6 * 3_600)
            )
            let proposal = try await fixture.proposal(
                durationMinutes: 60,
                period: period
            )
            let candidate = try #require(proposal.scheduleCandidates.first)
            _ = try await PlanningApplyService(
                contextBuilder: fixture.builder,
                writer: fixture.owner
            ).apply(proposal: proposal, approval: approval(for: proposal))
            expected = (
                fixture.workItemID,
                fixture.areaID,
                candidate.interval.start,
                candidate.interval.end
            )
        }
        do {
            let expected = try #require(expected)
            let reopened = try PersistenceController.temporaryDisk(at: storeURL)
            let context = ModelContext(reopened.container)
            let block = try #require(try context.fetch(
                FetchDescriptor<ScheduledBlock>()
            ).first { $0.semanticWorkItemID == expected.workItemID })
            #expect(block.semanticLifeArea?.id == expected.areaID)
            #expect(block.plannedStart == expected.start)
            #expect(block.plannedEnd == expected.end)
            #expect(block.projectWorkBlock?.workItem?.id == expected.workItemID)
        }
    }

    private func approval(for proposal: PlanningProposal) -> PlanningApproval {
        PlanningApproval(
            proposalID: proposal.id,
            proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
            revision: proposal.revision,
            approvedAt: Date()
        )
    }

    private func replacing(
        _ proposal: PlanningProposal,
        scope: PlanningRevisionScope
    ) -> PlanningProposal {
        PlanningProposal(
            id: proposal.id,
            revision: proposal.revision,
            allocationPlanKey: proposal.allocationPlanKey,
            allocationPlan: proposal.allocationPlan,
            scheduleCandidates: proposal.scheduleCandidates,
            existingBlockChanges: proposal.existingBlockChanges,
            existingBlockCancellations: proposal.existingBlockCancellations,
            projectedState: proposal.projectedState,
            tradeoffs: proposal.tradeoffs,
            quality: proposal.quality,
            searchEvidence: proposal.searchEvidence,
            reasons: proposal.reasons,
            validation: proposal.validation,
            revisionScope: scope,
            requestFeasibilityWitness: proposal.requestFeasibilityWitness
        )
    }

    private func replacing(
        _ proposal: PlanningProposal,
        witness: WorkItemPlanningRequestFeasibilityWitness
    ) -> PlanningProposal {
        PlanningProposal(
            id: proposal.id,
            revision: proposal.revision,
            allocationPlanKey: proposal.allocationPlanKey,
            allocationPlan: proposal.allocationPlan,
            scheduleCandidates: proposal.scheduleCandidates,
            existingBlockChanges: proposal.existingBlockChanges,
            existingBlockCancellations: proposal.existingBlockCancellations,
            projectedState: proposal.projectedState,
            tradeoffs: proposal.tradeoffs,
            quality: proposal.quality,
            searchEvidence: proposal.searchEvidence,
            reasons: proposal.reasons,
            validation: proposal.validation,
            revisionScope: proposal.revisionScope,
            requestFeasibilityWitness: witness
        )
    }
}

/// A stored status and pace, to run one test over every stored form of a classification.
struct StoredProjectPair: Sendable, CustomTestStringConvertible {
    let status: ProjectStatus
    let pace: PaceState

    var testDescription: String { "\(status.rawValue) \(pace.rawValue)" }

    /// Every stored form of 보류 that matters: 예정, 일시 중지, 중단, and an active project at rest.
    static let onHold = [
        StoredProjectPair(status: .planned, pace: .frontline),
        StoredProjectPair(status: .planned, pace: .dormant),
        StoredProjectPair(status: .paused, pace: .frontline),
        StoredProjectPair(status: .paused, pace: .maintenance),
        StoredProjectPair(status: .cancelled, pace: .maintenance),
        StoredProjectPair(status: .active, pace: .dormant),
    ]
}
