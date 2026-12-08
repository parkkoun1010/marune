import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("WorkItem request amount semantics")
struct WorkItemRequestAmountSemanticsTests {
    /// 15-minute steps since step 1 S12 (5-minute steps before).
    @Test("Direct input minute picker uses 15-minute steps")
    func directInputMinutePickerUsesStandardIntervals() {
        #expect(PlanningInteractionDirectInputPolicy.minuteOptions == [0, 15, 30, 45])
    }

    @Test("Direct input retains one non-standard minute only when draft has remainder")
    func directInputMinutePickerRetainsArbitraryRemainderMinute() {
        let custom = PlanningInteractionDirectInputPolicy.minutePickerOptions(requestedMinutes: 107)
        #expect(custom == [0, 15, 30, 45, 47])

        let rounded = PlanningInteractionDirectInputPolicy.minutePickerOptions(requestedMinutes: 150)
        #expect(rounded == [0, 15, 30, 45])
        #expect(!rounded.contains(47))
        // A 50 that was a 5-minute step before is a minute off the quarter hours now, kept the same way.
        #expect(PlanningInteractionDirectInputPolicy.minutePickerOptions(requestedMinutes: 50) == [0, 15, 30, 45, 50])
    }

    @Test("Allocation total subtracts valid existing future coverage")
    func allocationUsesOnlyAdditionalDelta() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(8 * 3_600)
        )
        try fixture.insertLinkedBlock(
            state: .planned,
            start: period.start,
            end: period.start.addingTimeInterval(3_600),
            blocksPlanning: true
        )
        let request = try WorkItemPlanningRequest(
            source: fixture.source,
            mode: .allocation,
            requestedDuration: PlanningDuration(minutes: 150),
            selectedPeriod: period
        )

        let outcome = try await PlanningOrchestrator(
            contextBuilder: fixture.builder
        ).plan(request: PlanningRequest(
            now: fixture.now,
            horizon: DateInterval(start: fixture.now, end: period.end),
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: request
        ))

        guard case .proposals(let proposals) = outcome,
              let proposal = proposals.primary,
              let candidate = proposal.scheduleCandidates.first else {
            Issue.record("Expected an additional-only allocation proposal")
            return
        }
        #expect(request.requestedDuration.minutes == 150)
        #expect(proposal.scheduleCandidates.count == 1)
        #expect(candidate.interval.durationMinutes == 90)
    }

    @Test("Existing same-WorkItem coverage requires allocation mode instead of a generic invalid request")
    func nonAllocationModesWithOverlappingExistingScheduleThrowActionableDomainError() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(8 * 3_600)
        )
        try fixture.insertLinkedBlock(
            state: .planned,
            start: period.start,
            end: period.start.addingTimeInterval(3_600),
            blocksPlanning: true
        )
        for mode in [WorkItemPlanningRequestMode.completion, .buffer] {
            let request = try WorkItemPlanningRequest(
                source: fixture.source,
                mode: mode,
                requestedDuration: PlanningDuration(minutes: 150),
                selectedPeriod: period
            )

            await #expect(throws: PlanningError.existingScheduleRequiresAllocation) {
                _ = try await PlanningOrchestrator(
                    contextBuilder: fixture.builder
                ).plan(request: PlanningRequest(
                    now: fixture.now,
                    horizon: DateInterval(start: fixture.now, end: period.end),
                    capacityAuthority: .userRequestedCandidateTime,
                    workItemRequest: request
                ))
            }
        }
    }

    @Test("Allocation coverage clips to now and period and never double-counts overlap")
    func allocationCoverageUsesUnionOfFuturePeriodOverlap() async throws {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let fixture = try WorkItemRequestTestFixture(now: now)
        let period = fixture.period(
            start: now.addingTimeInterval(-3_600),
            end: now.addingTimeInterval(3 * 3_600)
        )
        try fixture.insertLinkedBlock(
            state: .planned,
            start: now.addingTimeInterval(-30 * 60),
            end: now.addingTimeInterval(45 * 60),
            blocksPlanning: true
        )
        try fixture.insertLinkedBlock(
            state: .planned,
            start: now.addingTimeInterval(30 * 60),
            end: now.addingTimeInterval(90 * 60),
            blocksPlanning: true
        )
        try fixture.insertLinkedBlock(
            state: .cancelled,
            start: now.addingTimeInterval(100 * 60),
            end: now.addingTimeInterval(120 * 60),
            blocksPlanning: true
        )
        try fixture.insertUnlinkedBlock(
            kind: .flexibleWork,
            constraint: .flexible,
            approvalSource: .directUser,
            start: now.addingTimeInterval(120 * 60),
            end: now.addingTimeInterval(150 * 60),
            isUserLocked: false
        )
        let request = try WorkItemPlanningRequest(
            source: fixture.source,
            mode: .allocation,
            requestedDuration: PlanningDuration(minutes: 150),
            selectedPeriod: period
        )

        let loaded = try await fixture.builder.build(request: PlanningRequest(
            now: now,
            horizon: DateInterval(start: now, end: period.end),
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: request
        ))
        let resolved = try #require(loaded.scope.workItemRequest)
        let coverage = try #require(resolved.existingCoverage)

        #expect(coverage.blockIDs.count == 2)
        #expect(coverage.duration.minutes == 90)
        #expect(coverage.additionalDuration.minutes == 60)
    }

    @Test("Bound allocation coverage is revalidated against current Reality")
    func resolvedCoverageRejectsChangedReality() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(8 * 3_600)
        )
        try fixture.insertLinkedBlock(
            state: .planned,
            start: period.start,
            end: period.start.addingTimeInterval(3_600),
            blocksPlanning: true
        )
        let request = try WorkItemPlanningRequest(
            source: fixture.source,
            mode: .allocation,
            requestedDuration: PlanningDuration(minutes: 150),
            selectedPeriod: period
        )
        let loaded = try await fixture.builder.build(request: PlanningRequest(
            now: fixture.now,
            horizon: DateInterval(start: fixture.now, end: period.end),
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: request
        ))
        let block = try #require(
            fixture.context.fetch(FetchDescriptor<ScheduledBlock>()).first
        )
        block.planState = .cancelled
        block.cancelledAt = fixture.now
        try fixture.context.save()

        await #expect(throws: PlanningError.self) {
            _ = try await fixture.builder.build(scope: loaded.scope)
        }
    }

    @Test("Mode and arbitrary minute amount remain request identity")
    func modeAndMinutePrecisionRemainCanonical() throws {
        let fixture = try WorkItemRequestTestFixture()
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(30 * 3_600)
        )
        let minutes = [47, 150, 1_200, 1_499]

        for value in minutes {
            let completion = try WorkItemPlanningRequest(
                source: fixture.source,
                mode: .completion,
                requestedDuration: PlanningDuration(minutes: value),
                selectedPeriod: period
            )
            let allocation = try WorkItemPlanningRequest(
                source: fixture.source,
                mode: .allocation,
                requestedDuration: PlanningDuration(minutes: value),
                selectedPeriod: period
            )
            let buffer = try WorkItemPlanningRequest(
                source: fixture.source,
                mode: .buffer,
                requestedDuration: PlanningDuration(minutes: value),
                selectedPeriod: period
            )

            #expect(completion.requestedDuration.minutes == value)
            #expect(allocation.requestedDuration.minutes == value)
            #expect(buffer.requestedDuration.minutes == value)
            #expect(completion.conditionCanonicalComponents != allocation.conditionCanonicalComponents)
            #expect(allocation.conditionCanonicalComponents != buffer.conditionCanonicalComponents)
        }
    }

    @Test("Allocation with enough existing coverage returns a no-additional-time state")
    func allocationAlreadySatisfiedDoesNotCreateFakeProposal() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(8 * 3_600)
        )
        try fixture.insertLinkedBlock(
            state: .planned,
            start: period.start,
            end: period.start.addingTimeInterval(3 * 3_600),
            blocksPlanning: true
        )
        let request = try WorkItemPlanningRequest(
            source: fixture.source,
            mode: .allocation,
            requestedDuration: PlanningDuration(minutes: 150),
            selectedPeriod: period
        )

        let outcome = try await PlanningOrchestrator(
            contextBuilder: fixture.builder
        ).plan(request: PlanningRequest(
            now: fixture.now,
            horizon: DateInterval(start: fixture.now, end: period.end),
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: request
        ))

        guard case .noAdditionalTime(let result) = outcome else {
            Issue.record("Expected a typed no-additional-time outcome, got \(outcome)")
            return
        }
        #expect(result.request.mode == .allocation)
        #expect(result.request.requestedDuration.minutes == 150)
        #expect(result.existingCoverage?.duration.minutes == 180)
        #expect(result.additionalDuration == .zero)
        #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
    }

    @Test("Buffer proposes only the amount that actually fits under its cap")
    func bufferAcceptsPartialProposal() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(3_600)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(3_600)).addingTimeInterval(3 * 3_600)
        )
        try fixture.insertUnlinkedBlock(
            kind: .maruneFixed,
            constraint: .hard,
            approvalSource: .directUser,
            start: period.start,
            end: period.start.addingTimeInterval(2 * 3_600),
            isUserLocked: true
        )
        let request = try WorkItemPlanningRequest(
            source: fixture.source,
            mode: .buffer,
            requestedDuration: PlanningDuration(minutes: 90),
            selectedPeriod: period
        )

        let outcome = try await PlanningOrchestrator(
            contextBuilder: fixture.builder
        ).plan(request: PlanningRequest(
            now: fixture.now,
            horizon: DateInterval(start: fixture.now, end: period.end),
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: request
        ))

        guard case .proposals(let proposals) = outcome,
              let proposal = proposals.primary else {
            Issue.record("Expected a partial buffer proposal, got \(outcome)")
            return
        }
        #expect(proposal.scheduleCandidates.reduce(0) {
            $0 + $1.interval.durationMinutes
        } == 60)
    }

    @Test("Buffer result zero is a normal no-additional-time state")
    func bufferAcceptsZeroProposalResult() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(3_600),
            end: fixture.now.addingTimeInterval(2 * 3_600)
        )
        try fixture.insertUnlinkedBlock(
            kind: .maruneFixed,
            constraint: .hard,
            approvalSource: .directUser,
            start: period.start,
            end: period.end,
            isUserLocked: true
        )
        let request = try WorkItemPlanningRequest(
            source: fixture.source,
            mode: .buffer,
            requestedDuration: PlanningDuration(minutes: 90),
            selectedPeriod: period
        )

        let outcome = try await PlanningOrchestrator(
            contextBuilder: fixture.builder
        ).plan(request: PlanningRequest(
            now: fixture.now,
            horizon: DateInterval(start: fixture.now, end: period.end),
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: request
        ))

        guard case .noAdditionalTime(let result) = outcome else {
            Issue.record("Expected a normal zero buffer result, got \(outcome)")
            return
        }
        #expect(result.request.mode == .buffer)
        #expect(result.existingCoverage == nil)
        #expect(result.additionalDuration == .zero)
    }

    @Test("Split request returns real dated chunks whose sum equals the request")
    func splitRequestProducesRealPlacementOption() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(3_600)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(3_600)).addingTimeInterval(3 * 3_600)
        )
        try fixture.insertUnlinkedBlock(
            kind: .maruneFixed,
            constraint: .hard,
            approvalSource: .directUser,
            start: period.start.addingTimeInterval(3_600),
            end: period.start.addingTimeInterval(2 * 3_600),
            isUserLocked: true
        )
        let request = try WorkItemPlanningRequest(
            source: fixture.source,
            mode: .completion,
            requestedDuration: PlanningDuration(minutes: 120),
            selectedPeriod: period,
            placement: .splitOptions(minimumChunk: PlanningDuration(minutes: 60))
        )

        let outcome = try await PlanningOrchestrator(
            contextBuilder: fixture.builder
        ).plan(request: PlanningRequest(
            now: fixture.now,
            horizon: DateInterval(start: fixture.now, end: period.end),
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: request
        ))
        guard case .proposals(let set) = outcome else {
            Issue.record("Expected a real split proposal, got \(outcome)")
            return
        }
        let proposals = (set.primary.map { [$0] } ?? []) + set.alternatives
        let split = try #require(proposals.first {
            $0.scheduleCandidates.count == 2
        })
        #expect(split.scheduleCandidates.reduce(0) {
            $0 + $1.interval.durationMinutes
        } == 120)
        #expect(split.scheduleCandidates.allSatisfy {
            period.start <= $0.interval.start && $0.interval.end <= period.end
        })
        #expect(split.scheduleCandidates[0].interval.end
            <= split.scheduleCandidates[1].interval.start)
    }

    @Test("Exact approval atomically creates every selected split chunk")
    func splitRequestAppliesAllChunks() async throws {
        let fixture = try WorkItemRequestTestFixture()
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(3_600)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(3_600)).addingTimeInterval(3 * 3_600)
        )
        try fixture.insertUnlinkedBlock(
            kind: .maruneFixed,
            constraint: .hard,
            approvalSource: .directUser,
            start: period.start.addingTimeInterval(3_600),
            end: period.start.addingTimeInterval(2 * 3_600),
            isUserLocked: true
        )
        let request = try WorkItemPlanningRequest(
            source: fixture.source,
            mode: .completion,
            requestedDuration: PlanningDuration(minutes: 120),
            selectedPeriod: period,
            placement: .splitOptions(minimumChunk: PlanningDuration(minutes: 60))
        )
        let outcome = try await PlanningOrchestrator(
            contextBuilder: fixture.builder
        ).plan(request: PlanningRequest(
            now: fixture.now,
            horizon: DateInterval(start: fixture.now, end: period.end),
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: request
        ))
        guard case .proposals(let set) = outcome else {
            Issue.record("Expected a real split proposal, got \(outcome)")
            return
        }
        let proposals = (set.primary.map { [$0] } ?? []) + set.alternatives
        let proposal = try #require(proposals.first {
            $0.scheduleCandidates.count == 2
        })
        let approval = PlanningApproval(
            proposalID: proposal.id,
            proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
            revision: proposal.revision,
            approvedAt: fixture.now
        )

        let result = try await PlanningApplyService(
            contextBuilder: fixture.builder,
            writer: fixture.owner,
            currentTimeProvider: { fixture.now }
        ).apply(proposal: proposal, approval: approval)
        guard case .applied(let success) = result else {
            Issue.record("Expected exact split apply")
            return
        }
        #expect(success.createdBlockIDs.count == 2)
        let stored = try ModelContext(fixture.persistence.container)
            .fetch(FetchDescriptor<ScheduledBlock>())
        let targetBlocks = stored.filter {
            $0.semanticWorkItemID == fixture.workItemID
        }
        #expect(targetBlocks.count == 2)
        #expect(Set(targetBlocks.map { $0.id }) == Set(success.createdBlockIDs))
        #expect(stored.contains { $0.semanticWorkItemID == nil })
    }

    @Test("Project aggregate retains only the residual not covered by the step request")
    func projectAggregateUsesExactResidual() async throws {
        let fixture = try WorkItemRequestTestFixture(
            projectLinked: true,
            estimatedMinutes: 60
        )
        let project = try #require(fixture.project)
        let projectID = try #require(fixture.projectID)
        let sibling = WorkItem(
            title: "Sibling Step",
            estimatedMinutes: 60,
            project: project,
            createdAt: fixture.now.addingTimeInterval(-86_400)
        )
        fixture.context.insert(sibling)
        try fixture.context.save()
        let projectIntent = try ConfirmedCommitmentIntent(
            commitmentSource: .project(projectID: projectID),
            policy: CommitmentPolicy(
                strength: .intended,
                role: .maintain,
                horizon: .until(fixture.now.addingTimeInterval(8 * 3_600)),
                allocationTarget: .desired(.duration(
                    PlanningDuration(minutes: 120)
                ))
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        )
        let period = fixture.period(
            start: fixture.now.addingTimeInterval(60),
            end: fixture.now.addingTimeInterval(4 * 3_600)
        )
        let request = try WorkItemPlanningRequest(
            source: fixture.source,
            mode: .completion,
            requestedDuration: PlanningDuration(minutes: 60),
            selectedPeriod: period
        )

        let outcome = try await PlanningOrchestrator(
            contextBuilder: fixture.builder
        ).plan(request: PlanningRequest(
            now: fixture.now,
            horizon: DateInterval(start: fixture.now, end: period.end),
            intentEvidence: [.confirmed(projectIntent)],
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: request
        ))
        guard case .proposals(let set) = outcome,
              let proposal = set.primary,
              let witness = proposal.requestFeasibilityWitness else {
            Issue.record("Expected request plus exact parent residual feasibility")
            return
        }
        let targetMinutes = witness.placement.scheduleCandidates.filter {
            $0.workItemID == fixture.planningWorkItemID
        }.reduce(0) { $0 + $1.interval.durationMinutes }
        let siblingID = WorkItemID(
            rawValue: "project-step:\(sibling.id.uuidString.lowercased())"
        )
        let siblingMinutes = witness.placement.scheduleCandidates.filter {
            $0.workItemID == siblingID
        }.reduce(0) { $0 + $1.interval.durationMinutes }

        #expect(proposal.scheduleCandidates.count == 1)
        #expect(targetMinutes == 60)
        #expect(siblingMinutes == 60)
        #expect(witness.placement.scheduleCandidates.reduce(0) {
            $0 + $1.interval.durationMinutes
        } == 120)
    }

    @Test("Partial Project buffer restores aggregate residual from the actual amount")
    func partialProjectBufferUsesActualAggregateResidual() async throws {
        let fixture = try WorkItemRequestTestFixture(
            projectLinked: true,
            estimatedMinutes: 60
        )
        let project = try #require(fixture.project)
        let projectID = try #require(fixture.projectID)
        let sibling = WorkItem(
            title: "Sibling Step",
            estimatedMinutes: 60,
            project: project,
            createdAt: fixture.now.addingTimeInterval(-86_400)
        )
        fixture.context.insert(sibling)
        try fixture.context.save()
        let projectIntent = try ConfirmedCommitmentIntent(
            commitmentSource: .project(projectID: projectID),
            policy: CommitmentPolicy(
                strength: .intended,
                role: .maintain,
                horizon: .until(fixture.now.addingTimeInterval(8 * 3_600)),
                allocationTarget: .desired(.duration(
                    PlanningDuration(minutes: 120)
                ))
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        )
        let period = fixture.period(
            start: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(3_600)),
            end: fixture.quarterHour(atOrAfter: fixture.now.addingTimeInterval(3_600)).addingTimeInterval(3 * 3_600)
        )
        try fixture.insertUnlinkedBlock(
            kind: .maruneFixed,
            constraint: .hard,
            approvalSource: .directUser,
            start: period.start.addingTimeInterval(3_600),
            end: period.start.addingTimeInterval(2 * 3_600),
            isUserLocked: true
        )
        let request = try WorkItemPlanningRequest(
            source: fixture.source,
            mode: .buffer,
            requestedDuration: PlanningDuration(minutes: 90),
            selectedPeriod: period
        )

        let outcome = try await PlanningOrchestrator(
            contextBuilder: fixture.builder
        ).plan(request: PlanningRequest(
            now: fixture.now,
            horizon: DateInterval(start: fixture.now, end: period.end),
            intentEvidence: [.confirmed(projectIntent)],
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: request
        ))
        guard case .proposals(let set) = outcome,
              let proposal = set.primary,
              let witness = proposal.requestFeasibilityWitness else {
            Issue.record(
                "Expected a partial buffer proposal with aggregate witness, got \(String(reflecting: outcome))"
            )
            return
        }
        let siblingID = WorkItemID(
            rawValue: "project-step:\(sibling.id.uuidString.lowercased())"
        )
        let targetMinutes = witness.placement.scheduleCandidates.filter {
            $0.workItemID == fixture.planningWorkItemID
        }.reduce(0) { $0 + $1.interval.durationMinutes }
        let siblingMinutes = witness.placement.scheduleCandidates.filter {
            $0.workItemID == siblingID
        }.reduce(0) { $0 + $1.interval.durationMinutes }

        #expect(targetMinutes == 60)
        #expect(siblingMinutes == 60)
        #expect(witness.placement.scheduleCandidates.reduce(0) {
            $0 + $1.interval.durationMinutes
        } == 120)
        #expect(proposal.scheduleCandidates.reduce(0) {
            $0 + $1.interval.durationMinutes
        } == 60)

        let approval = PlanningApproval(
            proposalID: proposal.id,
            proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
            revision: proposal.revision,
            approvedAt: fixture.now
        )
        let applied = try await PlanningApplyService(
            contextBuilder: fixture.builder,
            writer: fixture.owner,
            currentTimeProvider: { fixture.now }
        ).apply(proposal: proposal, approval: approval)
        guard case .applied(let success) = applied else {
            Issue.record("Expected partial Project buffer apply")
            return
        }
        #expect(success.createdBlockIDs.count == 1)
        let stored = try ModelContext(fixture.persistence.container)
            .fetch(FetchDescriptor<ScheduledBlock>())
        #expect(stored.filter {
            $0.semanticWorkItemID == fixture.workItemID
        }.reduce(0) {
            $0 + Int($1.plannedEnd.timeIntervalSince($1.plannedStart) / 60)
        } == 60)
        #expect(!stored.contains { $0.semanticWorkItemID == sibling.id })
        #expect(stored.contains { $0.semanticWorkItemID == nil })
    }
}
