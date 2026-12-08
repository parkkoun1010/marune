import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("V6 standalone WorkItem planning integration")
struct WorkItemV6PlanningIntegrationTests {
    private let areaID = UUID(uuidString: "00000000-0000-0000-0000-00000000f601")!
    private let itemID = UUID(uuidString: "00000000-0000-0000-0000-00000000f602")!

    /// Since step 1 a 카테고리 direction is the default level of a standalone task that joins the
    /// week (here, due within 7 days), and 유지 is the level of one with no direction; before, the
    /// direction made every task of the 카테고리 a commitment and a task with none had none.
    @Test("LifeArea direction is a joined standalone task's level, without child fan-out; 유지 without one")
    func areaDirectionOnly() throws {
        let focus = try direction(strength: .intended, role: .focus)
        let snapshot = makeSnapshot(deadline: dueWithinTheWeek, intents: [focus])

        let commitments = try resolver.resolve(snapshot: snapshot)
        let item = try #require(commitments.first {
            $0.source == .workItem(workItemID: itemID)
        })

        #expect(item.policy.strength == .intended)
        #expect(item.policy.role == .focus)
        #expect(item.policy.allocationTarget == .none)
        #expect(item.intentSource == .lifeAreaDirection)
        #expect(!commitments.contains { $0.source == .lifeArea(lifeAreaID: areaID) })

        let unspecified = try #require(try resolver.resolve(
            snapshot: makeSnapshot(deadline: dueWithinTheWeek, intents: [])
        ).first { $0.source == .workItem(workItemID: itemID) })
        #expect(unspecified.policy.role == .maintain)
        #expect(unspecified.intentSource == .itemLevel)
        #expect(try resolver.resolve(snapshot: makeSnapshot(deadline: .none, intents: [focus])).isEmpty)
    }

    @Test("Deadline shape never changes commitment strength or role")
    func deadlineIsOrthogonalToCommitment() throws {
        let direction = try direction(strength: .optional, role: .maintain)
        let exact = WorkItemDeadline.exactDateTime(
            Phase6BTestSupport.horizon.end.addingTimeInterval(-3_600)
        )
        let dateOnly = try WorkItemDeadline.dateOnly(
            localDateKey: "2026-08-18",
            timeZoneIdentifier: "Asia/Seoul"
        )
        // Begun, so it joins the week whatever its deadline (step 1).
        let values = try [WorkItemDeadline.none, dateOnly, exact].map { deadline in
            try #require(resolver.resolve(snapshot: makeSnapshot(
                deadline: deadline,
                status: .inProgress,
                intents: [direction]
            )).first { $0.source == .workItem(workItemID: itemID) }).policy
        }
        #expect(values[0] == values[1])
        #expect(values[1] == values[2])
        #expect(values[2].strength == .optional)
        #expect(values[2].role == .maintain)
    }

    @Test("Exact and date-only deadlines constrain time without fabricating 23:59")
    func typedDeadlineConstraint() throws {
        let direction = try direction(strength: .intended, role: .focus)
        let exactDate = Phase6BTestSupport.horizon.end.addingTimeInterval(-7_200)
        let exactGraph = try graph(
            deadline: .exactDateTime(exactDate),
            direction: direction
        )
        #expect(exactGraph.items.first?.executionConstraint == .mustFinishBy(exactDate))

        let dateOnly = try WorkItemDeadline.dateOnly(
            localDateKey: "2026-08-18",
            timeZoneIdentifier: "Asia/Seoul"
        )
        let dateOnlyGraph = try graph(deadline: dateOnly, direction: direction)
        guard case .mustFinishOnLocalDate(let localDeadline) =
            dateOnlyGraph.items.first?.executionConstraint else {
            Issue.record("Expected typed local-date constraint")
            return
        }
        #expect(localDeadline.localDateKey.canonicalValue == "2026-08-18")
        #expect(localDeadline.timeZoneIdentifier == "Asia/Seoul")
        #expect(localDeadline.exclusiveEnd == Phase6BTestSupport.date(
            year: 2026,
            month: 8,
            day: 19,
            hour: 0
        ))
    }

    @Test("Project-linked WorkItem deadline participates without changing policy")
    func projectLinkedDeadlineConstraint() throws {
        let projectID = UUID(uuidString: "00000000-0000-0000-0000-00000000f603")!
        let projectDeadline = Phase6BTestSupport.date(
            year: 2026,
            month: 8,
            day: 20,
            hour: 18
        )
        let itemDeadline = try WorkItemDeadline.dateOnly(
            localDateKey: "2026-08-18",
            timeZoneIdentifier: "Asia/Seoul"
        )
        let policy = try Phase6BTestSupport.intent(
            source: .project(projectID: projectID),
            strength: .optional,
            role: .maintain,
            target: .none
        )
        let snapshot = PlanningSnapshot(
            capturedAt: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon,
            revision: PlanningRevision(fingerprint: "project-work-item-deadline"),
            lifeAreas: [.init(id: areaID, sortOrder: 0)],
            projects: [.init(
                id: projectID,
                status: .active,
                pace: .frontline,
                sortOrder: 0,
                deadline: projectDeadline,
                lifeAreaID: areaID
            )],
            projectSteps: [.init(
                id: itemID,
                projectID: projectID,
                status: .notStarted,
                estimatedMinutes: 60,
                isCritical: false,
                sortOrder: 0,
                completedAt: nil,
                deadline: itemDeadline
            )],
            standaloneWorkItems: [],
            routines: [],
            scheduledBlocks: [],
            executions: [],
            externalEvents: [],
            intentInputs: [policy]
        )
        let commitments = try resolver.resolve(snapshot: snapshot)
        let commitment = try #require(commitments.first {
            $0.source == .project(projectID: projectID)
        })
        #expect(commitment.policy.strength == .optional)
        #expect(commitment.policy.role == .maintain)

        let graph = try WorkGraphResolver(calendar: calendar).resolve(
            snapshot: snapshot,
            commitments: commitments
        )
        guard case .mustFinishOnLocalDate(let localDeadline) =
            graph.items.first?.executionConstraint else {
            Issue.record("Expected earlier typed WorkItem local-date deadline")
            return
        }
        #expect(localDeadline.localDateKey.canonicalValue == "2026-08-18")
        #expect(localDeadline.timeZoneIdentifier == "Asia/Seoul")

        let laterItemSnapshot = PlanningSnapshot(
            capturedAt: snapshot.capturedAt,
            horizon: snapshot.horizon,
            revision: snapshot.revision,
            lifeAreas: snapshot.lifeAreas,
            projects: snapshot.projects,
            // Begun, so it joins the week though its deadline is more than 7 days away (step 1).
            projectSteps: [.init(
                id: itemID,
                projectID: projectID,
                status: .inProgress,
                estimatedMinutes: 60,
                isCritical: false,
                sortOrder: 0,
                completedAt: nil,
                deadline: .exactDateTime(projectDeadline.addingTimeInterval(3_600))
            )],
            standaloneWorkItems: [],
            routines: [],
            scheduledBlocks: [],
            executions: [],
            externalEvents: [],
            intentInputs: [policy]
        )
        let laterCommitments = try resolver.resolve(snapshot: laterItemSnapshot)
        let laterGraph = try WorkGraphResolver(calendar: calendar).resolve(
            snapshot: laterItemSnapshot,
            commitments: laterCommitments
        )
        #expect(laterGraph.items.first?.executionConstraint == .mustFinishBy(
            projectDeadline
        ))
    }

    @Test("Canonical WorkItem intent remains valid while linked to a Project")
    func linkedCanonicalWorkItemIntentPlans() throws {
        let projectID = UUID(uuidString: "00000000-0000-0000-0000-00000000f60a")!
        // Picked at 반드시 for this week: a stored level alone no longer brings a task into the
        // week (step 1).
        let intent = try Phase6BTestSupport.intent(
            source: .workItem(workItemID: itemID),
            strength: .required,
            role: .focus,
            target: .none,
            provenance: .horizonOverride,
            scope: .horizonOverride(Phase6BTestSupport.horizon)
        )
        let snapshot = PlanningSnapshot(
            capturedAt: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon,
            revision: PlanningRevision(fingerprint: "linked-canonical-workitem"),
            lifeAreas: [.init(id: areaID, sortOrder: 0)],
            projects: [.init(
                id: projectID, status: .active, pace: .frontline,
                sortOrder: 0, deadline: nil, lifeAreaID: areaID
            )],
            projectSteps: [.init(
                id: itemID, projectID: projectID, status: .notStarted,
                estimatedMinutes: 45, isCritical: false, sortOrder: 0,
                completedAt: nil, deadline: .none
            )],
            routines: [], scheduledBlocks: [], executions: [], externalEvents: [],
            intentInputs: [intent]
        )
        let commitments = try resolver.resolve(snapshot: snapshot)
        let commitment = try #require(commitments.first {
            $0.source == .workItem(workItemID: itemID)
        })
        #expect(commitment.policy.strength == .required)
        let graph = try WorkGraphResolver(calendar: calendar).resolve(
            snapshot: snapshot, commitments: commitments
        )
        #expect(graph.items.count == 1)
        #expect(graph.items.first?.commitmentID == commitment.id)
        #expect(graph.items.first?.source == .projectStep(
            projectID: projectID, stepID: itemID
        ))
    }

    /// Until 2026-11-24 a missing estimate stopped the plan at every strength. Only required work
    /// does now (DECISIONS 2026-08-21, Phase 6E), and other such work gets no fabricated demand.
    @Test("Known estimate plans finite work; a missing estimate stops only required work")
    func estimateContract() throws {
        // Due within the week, so the task joins it by itself (step 1).
        let direction = try direction(strength: .intended, role: .focus)
        let snapshot = makeSnapshot(
            deadline: dueWithinTheWeek,
            estimatedMinutes: 75,
            intents: [direction]
        )
        let commitments = try resolver.resolve(snapshot: snapshot)
        let graph = try WorkGraphResolver(calendar: calendar).resolve(
            snapshot: snapshot,
            commitments: commitments
        )
        let demand = try DemandEstimator().estimate(
            workGraph: graph,
            snapshot: snapshot,
            commitments: commitments
        )
        #expect(demand.count == 1)
        #expect(demand.first?.nominalDuration.minutes == 75)

        let required = try Phase6BTestSupport.intent(
            source: .workItem(workItemID: itemID),
            strength: .required,
            role: .focus,
            target: .none
        )
        for intent in [direction, required] {
            let missing = makeSnapshot(
                deadline: dueWithinTheWeek,
                estimatedMinutes: nil,
                intents: [intent]
            )
            let missingCommitments = try resolver.resolve(snapshot: missing)
            let missingGraph = try WorkGraphResolver(calendar: calendar).resolve(
                snapshot: missing,
                commitments: missingCommitments
            )
            let estimates = try DemandEstimator().estimate(
                workGraph: missingGraph,
                snapshot: missing,
                commitments: missingCommitments
            )
            #expect(estimates.isEmpty)
            #expect(missingGraph.items.count == 1)
            let context = try Phase6ETestSupport.context(
                commitments: missingCommitments,
                items: missingGraph.items,
                estimates: estimates,
                allocatableMinutes: 600
            )
            let outcome = try AllocationPolicyEngine().allocate(context: context)
            switch (intent.policy.strength, outcome) {
            case (.required, .resolutionRequired(let options)):
                #expect(options.contains {
                    $0.kind == .provideMissingInformation
                        && $0.workItemIDs == missingGraph.items.map(\.id)
                })
            case (.intended, .plans(let plans)):
                #expect(plans.allSatisfy { $0.grants.isEmpty })
            default:
                Issue.record("\(intent.policy.strength) work without an estimate gave \(outcome)")
            }
        }
    }

    @Test("Completed standalone WorkItem creates no new demand")
    func completedMeansNoDemand() throws {
        let direction = try direction(strength: .intended, role: .focus)
        let snapshot = makeSnapshot(
            deadline: .none,
            status: .completed,
            intents: [direction]
        )
        let commitments = try resolver.resolve(snapshot: snapshot)
        let graph = try WorkGraphResolver(calendar: calendar).resolve(
            snapshot: snapshot,
            commitments: commitments
        )
        #expect(graph.isEmpty)
    }

    @Test("Completed execution alone does not remove an incomplete Project-linked WorkItem")
    func executionCompletionIsNotWorkItemCompletion() throws {
        let projectID = UUID(uuidString: "00000000-0000-0000-0000-00000000f604")!
        let intent = try Phase6BTestSupport.intent(
            source: .project(projectID: projectID),
            strength: .intended,
            role: .focus,
            target: .none
        )
        let snapshot = PlanningSnapshot(
            capturedAt: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon,
            revision: PlanningRevision(fingerprint: "execution-is-not-completion"),
            lifeAreas: [.init(id: areaID, sortOrder: 0)],
            projects: [.init(
                id: projectID,
                status: .active,
                pace: .frontline,
                sortOrder: 0,
                deadline: nil,
                lifeAreaID: areaID
            )],
            projectSteps: [.init(
                id: itemID,
                projectID: projectID,
                status: .inProgress,
                estimatedMinutes: 60,
                isCritical: false,
                sortOrder: 0,
                completedAt: nil,
                deadline: .none
            )],
            standaloneWorkItems: [],
            routines: [],
            scheduledBlocks: [],
            executions: [Phase6BTestSupport.execution(
                routineID: nil,
                projectStepID: itemID,
                state: .completed
            )],
            externalEvents: [],
            intentInputs: [intent]
        )
        let commitments = try resolver.resolve(snapshot: snapshot)
        let graph = try WorkGraphResolver(calendar: calendar).resolve(
            snapshot: snapshot,
            commitments: commitments
        )

        #expect(graph.items.contains {
            if case .projectStep(_, let stepID) = $0.source { return stepID == itemID }
            return false
        })
        #expect(try DemandEstimator().estimate(
            workGraph: graph,
            snapshot: snapshot,
            commitments: commitments
        ).isEmpty)
    }

    @Test("A standalone WorkItem on hold, stored 막힘 or 제외, puts nothing in the graph and asks for nothing")
    func onHoldStandaloneIsNotPlanned() throws {
        for status in [WorkItemStatus.blocked, .excluded] {
            let intent = try direction(strength: .intended, role: .focus)
            let snapshot = makeSnapshot(
                deadline: .none,
                status: status,
                intents: [intent]
            )
            let commitments = try resolver.resolve(snapshot: snapshot)
            let graph = try WorkGraphResolver(calendar: calendar).resolve(
                snapshot: snapshot,
                commitments: commitments
            )
            #expect(graph.items.isEmpty, "\(status)")
            #expect(try DemandEstimator().estimate(
                workGraph: graph,
                snapshot: snapshot,
                commitments: commitments
            ).isEmpty, "\(status)")
        }
    }

    @MainActor
    @Test("Standalone WorkItem produces an applicable Proposal without a fake Project")
    func standaloneProposalApplies() async throws {
        let fixture = try standaloneStoreFixture()
        let proposal = try await standaloneProposal(fixture)

        let result = try await PlanningApplyService(
            contextBuilder: fixture.contextBuilder(),
            writer: fixture.owner
        ).apply(
            proposal: proposal,
            approval: Phase6GTestSupport.approval(for: proposal)
        )
        guard case .applied(let success) = result else {
            Issue.record("Expected exact standalone WorkItem approval to apply, got \(result)")
            return
        }
        #expect(success.createdBlockIDs.count == proposal.scheduleCandidates.count)
        let context = fixture.freshContext()
        let details = try context.fetch(FetchDescriptor<ProjectWorkBlock>())
        let detail = try #require(details.first { $0.workItemIDSnapshot == itemID })
        #expect(detail.projectIDSnapshot == nil)
        #expect(detail.projectTitleSnapshot == nil)
        #expect(detail.workItem?.id == itemID)
        #expect(detail.workItemTitleSnapshot == "독립 작업")
        let trust = try await fixture.owner.fetchPlanningTrustEvents(limit: 20)
        guard case .valid(.scheduleProposal(let payload)) = trust.events.first?.decoded else {
            Issue.record("expected standalone schedule Trust payload")
            return
        }
        #expect(payload.created.first?.source == PlanningTrustSourceIdentity(
            kind: .workItem, id: itemID
        ))
    }

    @MainActor
    @Test("Standalone date-only deadline persists as the exclusive local-day boundary")
    func standaloneDateOnlyDeadlinePersistsOnAppliedBlock() async throws {
        let fixture = try standaloneStoreFixture()
        let context = fixture.persistence.container.mainContext
        let item = try #require(try context.fetch(FetchDescriptor<WorkItem>()).first {
            $0.id == itemID
        })
        item.deadline = try .dateOnly(
            localDateKey: "2026-08-24",
            timeZoneIdentifier: "Asia/Seoul"
        )
        try context.save()
        let proposal = try await standaloneProposal(fixture)

        let result = try await PlanningApplyService(
            contextBuilder: fixture.contextBuilder(),
            writer: fixture.owner
        ).apply(
            proposal: proposal,
            approval: Phase6GTestSupport.approval(for: proposal)
        )
        guard case .applied = result else {
            Issue.record("Expected date-only standalone Proposal to apply")
            return
        }
        let block = try #require(try fixture.freshContext().fetch(
            FetchDescriptor<ScheduledBlock>()
        ).first { $0.projectWorkBlock?.workItemIDSnapshot == itemID })
        #expect(block.deadline == Phase6BTestSupport.date(
            year: 2026,
            month: 8,
            day: 25,
            hour: 0
        ))
    }

    @MainActor
    @Test("Calibrated standalone WorkItem Proposal applies without raw-effort guard mismatch")
    func calibratedStandaloneProposalApplies() async throws {
        let fixture = try standaloneStoreFixture()
        try seedStandaloneCalibrationEvidence(fixture)
        let proposal = try await standaloneProposal(fixture)
        let candidate = try #require(proposal.scheduleCandidates.first)
        #expect(candidate.allocatedAmount == .duration(
            try PlanningDuration(minutes: 90)
        ))

        let result = try await PlanningApplyService(
            contextBuilder: fixture.contextBuilder(),
            writer: fixture.owner
        ).apply(
            proposal: proposal,
            approval: Phase6GTestSupport.approval(for: proposal)
        )
        guard case .applied = result else {
            Issue.record("Expected calibrated standalone Proposal to apply")
            return
        }
        let detail = try #require(try fixture.freshContext().fetch(
            FetchDescriptor<ProjectWorkBlock>()
        ).first {
            guard $0.workItemIDSnapshot == itemID,
                  let start = $0.scheduledBlock?.plannedStart else { return false }
            return start >= fixture.now
        })
        #expect(detail.estimatedMinutesSnapshot == 90)
        #expect(detail.projectIDSnapshot == nil)
        #expect(detail.workItem?.id == itemID)
    }

    @MainActor
    @Test("Standalone WorkItem edit makes its Proposal stale before schedule writes")
    func standaloneMutationStalesProposal() async throws {
        let fixture = try standaloneStoreFixture()
        let proposal = try await standaloneProposal(fixture)
        let current = try #require(try fixture.freshContext().fetch(
            FetchDescriptor<WorkItem>()
        ).first { $0.id == itemID })
        _ = try await fixture.owner.updateWorkItem(
            id: itemID,
            expectedUpdatedAt: current.updatedAt,
            values: standaloneWriteValues(
                title: "수정된 독립 작업",
                estimatedMinutes: 75
            ),
            at: fixture.now.addingTimeInterval(60)
        )

        try await expectStaleWriteZero(proposal, fixture: fixture)
    }

    @MainActor
    @Test("Standalone WorkItem deletion makes its Proposal stale before schedule writes")
    func standaloneDeletionStalesProposal() async throws {
        let fixture = try standaloneStoreFixture()
        let proposal = try await standaloneProposal(fixture)
        let current = try #require(try fixture.freshContext().fetch(
            FetchDescriptor<WorkItem>()
        ).first { $0.id == itemID })
        try await fixture.owner.deleteWorkItem(
            id: itemID,
            expectedUpdatedAt: current.updatedAt,
            at: fixture.now.addingTimeInterval(60)
        )

        try await expectStaleWriteZero(proposal, fixture: fixture)
    }

    @MainActor
    @Test("WorkItem reparent preserves identity and makes its prior Proposal stale")
    func standaloneReparentStalesProposal() async throws {
        let fixture = try standaloneStoreFixture()
        let proposal = try await standaloneProposal(fixture)
        let current = try #require(try fixture.freshContext().fetch(
            FetchDescriptor<WorkItem>()
        ).first { $0.id == itemID })
        _ = try await fixture.owner.reparentWorkItem(
            id: itemID,
            expectedUpdatedAt: current.updatedAt,
            to: .project(projectID: fixture.projectID),
            at: fixture.now.addingTimeInterval(60)
        )
        let moved = try #require(try fixture.freshContext().fetch(
            FetchDescriptor<WorkItem>()
        ).first { $0.id == itemID })
        #expect(moved.id == itemID)
        #expect(moved.project?.id == fixture.projectID)
        #expect(moved.standaloneLifeArea == nil)

        try await expectStaleWriteZero(proposal, fixture: fixture)
    }

    @MainActor
    @Test("Actor rejects a Project-linked WorkItem scheduled after its exact deadline")
    func projectLinkedExactDeadlineIsRevalidatedAtApply() async throws {
        let fixture = try Phase6GStoreFixture()
        let step = try #require(try fixture.freshContext().fetch(
            FetchDescriptor<WorkItem>()
        ).first { $0.id == fixture.stepID })
        step.deadline = .exactDateTime(fixture.now.addingTimeInterval(2 * 3_600))
        try step.modelContext?.save()

        try await expectProjectLinkedDeadlineWriteZero(
            fixture: fixture,
            interval: try PlanningTimeInterval(
                start: fixture.now.addingTimeInterval(2 * 3_600),
                end: fixture.now.addingTimeInterval(3 * 3_600)
            )
        )
    }

    @MainActor
    @Test("Actor rejects a Project-linked WorkItem after a typed local-date boundary")
    func projectLinkedDateOnlyDeadlineIsRevalidatedAtApply() async throws {
        let fixture = try Phase6GStoreFixture()
        let step = try #require(try fixture.freshContext().fetch(
            FetchDescriptor<WorkItem>()
        ).first { $0.id == fixture.stepID })
        step.deadline = try .dateOnly(
            localDateKey: "2026-08-24",
            timeZoneIdentifier: "Asia/Seoul"
        )
        try step.modelContext?.save()

        try await expectProjectLinkedDeadlineWriteZero(
            fixture: fixture,
            interval: try PlanningTimeInterval(
                start: Phase6BTestSupport.date(year: 2026, month: 8, day: 25, hour: 0),
                end: Phase6BTestSupport.date(year: 2026, month: 8, day: 25, hour: 1)
            )
        )
    }

    @MainActor
    @Test("Covered Project-linked WorkItem detects a tightened exact deadline")
    func coveredLinkedWorkItemDeadlineNeedsReplan() async throws {
        let fixture = try Phase6GStoreFixture()
        let context = fixture.persistence.container.mainContext
        let item = try #require(try context.fetch(FetchDescriptor<WorkItem>()).first {
            $0.id == fixture.stepID
        })
        item.deadline = .exactDateTime(fixture.now.addingTimeInterval(4 * 3_600))
        let block = try insertPlannedWorkItemBlock(
            in: context,
            item: item,
            project: item.project,
            start: fixture.now.addingTimeInterval(4 * 3_600),
            end: fixture.now.addingTimeInterval(5 * 3_600)
        )
        try context.save()

        let built = try await fixture.built()
        #expect(!built.context.workGraph.items.contains {
            if case .projectStep(_, let id) = $0.source { return id == item.id }
            return false
        })
        let health = try CurrentPlanHealthEvaluator().evaluate(
            snapshot: built.snapshot,
            context: built.context,
            observations: emptyObservations(for: built, asOf: fixture.now),
            asOf: fixture.now
        )
        let workItemID = WorkItemID(
            rawValue: "project-step:\(item.id.uuidString.lowercased())"
        )
        #expect(health.issues.contains(.coveredWorkOutsideValidExecutionWindow(
            blockID: block.id,
            workItemID: workItemID,
            commitmentID: built.context.commitments.first {
                $0.source == .project(projectID: fixture.projectID)
            }?.id
        )))
        let assessment = try ReplanNeedEvaluator().evaluate(
            context: built.context,
            observations: emptyObservations(for: built, asOf: fixture.now),
            planHealth: health,
            scope: built.scope,
            asOf: fixture.now
        )
        #expect(assessment.level == .replanRequired)
        #expect(assessment.affectedScheduledBlocks == [block.id])
    }

    @MainActor
    @Test("Covered Project-linked WorkItem detects its Project deadline")
    func coveredLinkedProjectDeadlineNeedsReplan() async throws {
        let fixture = try Phase6GStoreFixture()
        let context = fixture.persistence.container.mainContext
        let item = try #require(try context.fetch(FetchDescriptor<WorkItem>()).first {
            $0.id == fixture.stepID
        })
        let project = try #require(item.project)
        project.deadline = fixture.now.addingTimeInterval(4 * 3_600)
        let block = try insertPlannedWorkItemBlock(
            in: context,
            item: item,
            project: project,
            start: fixture.now.addingTimeInterval(4 * 3_600),
            end: fixture.now.addingTimeInterval(5 * 3_600)
        )
        try context.save()

        let built = try await fixture.built()
        let health = try CurrentPlanHealthEvaluator().evaluate(
            snapshot: built.snapshot,
            context: built.context,
            observations: emptyObservations(for: built, asOf: fixture.now),
            asOf: fixture.now
        )
        #expect(health.issues.contains(.coveredWorkOutsideValidExecutionWindow(
            blockID: block.id,
            workItemID: WorkItemID(
                rawValue: "project-step:\(item.id.uuidString.lowercased())"
            ),
            commitmentID: built.context.commitments.first {
                $0.source == .project(projectID: fixture.projectID)
            }?.id
        )))
    }

    @MainActor
    @Test("Covered standalone WorkItem detects a typed local-date deadline")
    func coveredStandaloneDateOnlyDeadlineNeedsReplan() async throws {
        let fixture = try standaloneStoreFixture()
        let context = fixture.persistence.container.mainContext
        let item = try #require(try context.fetch(FetchDescriptor<WorkItem>()).first {
            $0.id == itemID
        })
        item.deadline = try .dateOnly(
            localDateKey: "2026-08-24",
            timeZoneIdentifier: "Asia/Seoul"
        )
        let block = try insertPlannedWorkItemBlock(
            in: context,
            item: item,
            project: nil,
            start: Phase6BTestSupport.date(year: 2026, month: 8, day: 25, hour: 1),
            end: Phase6BTestSupport.date(year: 2026, month: 8, day: 25, hour: 2)
        )
        try context.save()

        let request = PlanningRequest(
            now: fixture.now,
            horizon: fixture.horizon,
            intentEvidence: [.confirmed(try standalonePlanningIntent())]
        )
        let built = try await fixture.contextBuilder().build(request: request)
        #expect(!built.context.workGraph.items.contains {
            if case .standaloneWorkItem(let id, _) = $0.source { return id == item.id }
            return false
        })
        let health = try CurrentPlanHealthEvaluator().evaluate(
            snapshot: built.snapshot,
            context: built.context,
            observations: emptyObservations(for: built, asOf: fixture.now),
            asOf: fixture.now
        )
        #expect(health.issues.contains(.coveredWorkOutsideValidExecutionWindow(
            blockID: block.id,
            workItemID: WorkItemID(
                rawValue: "work-item:\(item.id.uuidString.lowercased())"
            ),
            commitmentID: built.context.commitments.first {
                $0.source == .workItem(workItemID: item.id)
            }?.id
        )))
    }

    private var calendar: Calendar { Phase6BTestSupport.calendar() }
    private var resolver: CommitmentResolver { CommitmentResolver(calendar: calendar) }

    private func direction(
        strength: CommitmentStrength,
        role: CommitmentRole
    ) throws -> ConfirmedCommitmentIntent {
        try Phase6BTestSupport.intent(
            source: .lifeArea(lifeAreaID: areaID),
            strength: strength,
            role: role,
            target: .none
        )
    }

    /// Picked at 반드시 for this week: a stored level alone no longer brings a task into the week
    /// (step 1).
    private func standalonePlanningIntent() throws -> ConfirmedCommitmentIntent {
        try Phase6BTestSupport.intent(
            source: .workItem(workItemID: itemID),
            strength: .required,
            role: .focus,
            horizon: .until(Phase6GTestSupport.horizon.end),
            target: .none,
            provenance: .horizonOverride,
            scope: .horizonOverride(Phase6GTestSupport.horizon)
        )
    }

    /// A date within 7 days of `Phase6BTestSupport.now`, so a task due then joins the week.
    private var dueWithinTheWeek: WorkItemDeadline {
        try! WorkItemDeadline.dateOnly(localDateKey: "2026-08-15", timeZoneIdentifier: "Asia/Seoul")
    }

    private func graph(
        deadline: WorkItemDeadline,
        direction: ConfirmedCommitmentIntent
    ) throws -> WorkGraph {
        let snapshot = makeSnapshot(deadline: deadline, intents: [direction])
        return try WorkGraphResolver(calendar: calendar).resolve(
            snapshot: snapshot,
            commitments: resolver.resolve(snapshot: snapshot)
        )
    }

    private func makeSnapshot(
        deadline: WorkItemDeadline,
        estimatedMinutes: Int? = 60,
        status: WorkItemStatus = .notStarted,
        intents: [ConfirmedCommitmentIntent]
    ) -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon,
            revision: PlanningRevision(fingerprint: "work-item-v6"),
            lifeAreas: [.init(id: areaID, sortOrder: 0)],
            projects: [],
            projectSteps: [],
            standaloneWorkItems: [.init(
                id: itemID,
                lifeAreaID: areaID,
                status: status,
                estimatedMinutes: estimatedMinutes,
                isCritical: false,
                sortOrder: 0,
                completedAt: status == .completed ? Phase6BTestSupport.now : nil,
                deadline: deadline
            )],
            routines: [],
            scheduledBlocks: [],
            executions: [],
            externalEvents: [],
            intentInputs: intents
        )
    }

    @MainActor
    private func standaloneStoreFixture() throws -> Phase6GStoreFixture {
        let fixture = try Phase6GStoreFixture()
        let context = fixture.persistence.container.mainContext
        let area = LifeArea(id: areaID, name: "독립 영역", createdAt: fixture.now)
        let item = WorkItem(
            id: itemID,
            title: "독립 작업",
            estimatedMinutes: 60,
            standaloneLifeArea: area,
            createdAt: fixture.now
        )
        context.insert(area)
        context.insert(item)
        try context.save()
        return fixture
    }

    @MainActor
    private func seedStandaloneCalibrationEvidence(
        _ fixture: Phase6GStoreFixture
    ) throws {
        let context = fixture.persistence.container.mainContext
        let area = try #require(try context.fetch(FetchDescriptor<LifeArea>()).first {
            $0.id == areaID
        })
        let item = try #require(try context.fetch(FetchDescriptor<WorkItem>()).first {
            $0.id == itemID
        })
        for ordinal in 0..<3 {
            let start = fixture.now.addingTimeInterval(Double((-8 + ordinal * 2) * 3_600))
            let block = ScheduledBlock(
                title: "독립 작업 기록",
                kind: .projectStepWork,
                planState: .planned,
                constraint: .flexible,
                approvalSource: .planningProposal,
                plannedStart: start,
                plannedEnd: start.addingTimeInterval(60 * 60),
                estimatedMinutes: 60,
                lifeArea: area,
                createdAt: start
            )
            let origin = ProjectWorkBlock(
                projectIDSnapshot: nil,
                workItemIDSnapshot: item.id,
                projectTitleSnapshot: nil,
                workItemTitleSnapshot: item.title,
                estimatedMinutesSnapshot: 60,
                workItem: item,
                scheduledBlock: block,
                createdAt: start
            )
            block.projectWorkBlock = origin
            let execution = ExecutionRecord(
                executionState: .completed,
                source: .manualDuration,
                scheduledBlockIDSnapshot: block.id,
                actualStart: start,
                actualEnd: start.addingTimeInterval(90 * 60),
                actualDurationSeconds: 90 * 60,
                titleSnapshot: item.title,
                originKind: .projectStepWork,
                projectStepIDSnapshot: item.id,
                lifeAreaIDSnapshot: area.id,
                plannedStartSnapshot: block.plannedStart,
                plannedEndSnapshot: block.plannedEnd,
                finalizedAt: start.addingTimeInterval(90 * 60),
                scheduledBlock: block,
                createdAt: start
            )
            context.insert(block)
            context.insert(origin)
            context.insert(execution)
        }
        try context.save()
    }

    @MainActor
    private func standaloneProposal(
        _ fixture: Phase6GStoreFixture
    ) async throws -> PlanningProposal {
        let request = PlanningRequest(
            now: fixture.now,
            horizon: fixture.horizon,
            intentEvidence: [.confirmed(try standalonePlanningIntent())]
        )
        let outcome = try await PlanningOrchestrator(
            contextBuilder: fixture.contextBuilder()
        ).plan(request: request)
        guard case .proposals(let ranked) = outcome,
              let proposal = ranked.primary else {
            throw PlanningError.internalInvariantViolation(
                "expected standalone WorkItem proposal"
            )
        }
        return proposal
    }

    private func standaloneWriteValues(
        title: String,
        estimatedMinutes: Int = 60
    ) -> WorkItemWriteValues {
        WorkItemWriteValues(
            title: title,
            notes: nil,
            status: .notStarted,
            estimatedMinutes: estimatedMinutes,
            isCritical: false,
            deadline: .none,
            placement: .standalone(lifeAreaID: areaID)
        )
    }

    @MainActor
    @discardableResult
    private func insertPlannedWorkItemBlock(
        in context: ModelContext,
        item: WorkItem,
        project: Project?,
        start: Date,
        end: Date
    ) throws -> ScheduledBlock {
        let block = ScheduledBlock(
            title: "마감 재검증",
            kind: .projectStepWork,
            planState: .planned,
            constraint: .flexible,
            approvalSource: .planningProposal,
            plannedStart: start,
            plannedEnd: end,
            estimatedMinutes: Int(end.timeIntervalSince(start) / 60),
            approvedAt: start.addingTimeInterval(-3_600),
            lifeArea: project?.lifeArea ?? item.standaloneLifeArea,
            createdAt: start.addingTimeInterval(-3_600)
        )
        let source = ProjectWorkBlock(
            projectIDSnapshot: project?.id,
            workItemIDSnapshot: item.id,
            projectTitleSnapshot: project?.title,
            workItemTitleSnapshot: item.title,
            estimatedMinutesSnapshot: item.estimatedMinutes ?? 0,
            workItem: item,
            scheduledBlock: block,
            createdAt: start.addingTimeInterval(-3_600)
        )
        block.projectWorkBlock = source
        context.insert(block)
        context.insert(source)
        return block
    }

    private func emptyObservations(
        for built: PlanningContextBuildResult,
        asOf: Date
    ) -> PlanExecutionObservationSet {
        PlanExecutionObservationSet(
            revision: built.context.revision,
            asOf: asOf,
            observations: [],
            unlinkedEvidence: [],
            diagnostics: []
        )
    }

    @MainActor
    private func expectStaleWriteZero(
        _ proposal: PlanningProposal,
        fixture: Phase6GStoreFixture
    ) async throws {
        do {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.contextBuilder(),
                writer: fixture.owner
            ).apply(
                proposal: proposal,
                approval: Phase6GTestSupport.approval(for: proposal)
            )
            Issue.record("Expected stale WorkItem proposal")
        } catch let error as PlanningApplyError {
            guard case .staleProposal = error else {
                Issue.record("Expected stale proposal, got \(error)")
                return
            }
        }
        #expect(try fixture.freshContext().fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
        #expect(try fixture.scheduledBlocks().isEmpty)
    }

    @MainActor
    private func expectProjectLinkedDeadlineWriteZero(
        fixture: Phase6GStoreFixture,
        interval: PlanningTimeInterval
    ) async throws {
        let built = try await fixture.built()
        let item = try #require(built.context.workGraph.items.first {
            if case .projectStep(_, let stepID) = $0.source {
                return stepID == fixture.stepID
            }
            return false
        })
        let plan = Phase6PlanningMutationPlan(
            proposalID: PlanningProposalID(rawValue: "deadline-apply-guard"),
            proposalFingerprint: ProposalFingerprint(rawValue: "deadline-apply-guard"),
            expectedRevision: built.context.revision,
            expectedPersistenceRevision: built.persistenceRevision,
            revisionScope: built.scope,
            approvedAt: fixture.now,
            approvalContext: .initial,
            planningReasons: [],
            tradeoffCodes: [],
            creates: [Phase6PlanningCreateMutation(
                workItemID: item.id,
                source: .project(projectID: fixture.projectID, stepID: fixture.stepID),
                interval: interval,
                plannedMinutes: interval.durationMinutes
            )],
            moves: []
        )

        do {
            _ = try await fixture.owner.applyPhase6PlanningMutationPlan(plan)
            Issue.record("Expected actor deadline defense")
        } catch let error as PlanningApplyError {
            guard case .proposalRejected(let failures) = error else {
                Issue.record("Expected proposal rejection, got \(error)")
                return
            }
            #expect(failures.contains(.hardConstraintViolation(item.id)))
        }
        #expect(try fixture.freshContext().fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
        #expect(try fixture.scheduledBlocks().isEmpty)
    }
}
