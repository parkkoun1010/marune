import Foundation
import SwiftData
import Testing
@testable import Marune

#if DEBUG
@Suite("Core Loop Build 2 validation harness")
struct CoreLoopBuild2ValidationHarnessTests {
    @Test("Each acceptance journey keeps one isolated persistent store until explicit reset")
    func persistentScenarioStoreIdentity() throws {
        let suiteName = "CoreLoopBuild2ValidationHarnessTests.storeIdentity"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let support = URL(fileURLWithPath: "/tmp/marune-validation-container")

        let firstA = CoreLoopBuild2ValidationEnvironment.activeSessionID(
            scenario: .journeyA,
            defaults: defaults
        )
        let relaunchedA = CoreLoopBuild2ValidationEnvironment.activeSessionID(
            scenario: .journeyA,
            defaults: defaults
        )
        let firstB = CoreLoopBuild2ValidationEnvironment.activeSessionID(
            scenario: .journeyB,
            defaults: defaults
        )
        let firstURL = try CoreLoopBuild2ValidationEnvironment.storeURL(
            applicationSupportRoot: support,
            scenario: .journeyA,
            sessionID: firstA
        )
        let resetA = CoreLoopBuild2ValidationEnvironment.rotateSession(
            scenario: .journeyA,
            defaults: defaults
        )
        let resetURL = try CoreLoopBuild2ValidationEnvironment.storeURL(
            applicationSupportRoot: support,
            scenario: .journeyA,
            sessionID: resetA
        )

        #expect(firstA == relaunchedA)
        #expect(firstA != firstB)
        #expect(firstA != resetA)
        #expect(firstURL != resetURL)
        #expect(firstURL.path.contains("CoreLoopBuild2QA/a/"))
        #expect(firstURL.lastPathComponent == "Marune.store")
    }

    @MainActor
    @Test("Journey A seeds real approved blocks with one clock and reopens the same identities")
    func journeyASeedUsesAlignedClockAndPersists() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "marune-build2-a-\(UUID().uuidString)",
            isDirectory: true
        )
        let url = root.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: root) }
        let calendar = testCalendar()
        let expectedNow = try #require(calendar.date(from: DateComponents(
            year: 2026, month: 9, day: 16, hour: 13
        )))
        let expectedPrimaryStart = try #require(calendar.date(from: DateComponents(
            year: 2026, month: 9, day: 16, hour: 9
        )))
        let expectedUnknownStart = try #require(calendar.date(from: DateComponents(
            year: 2026, month: 9, day: 16, hour: 11
        )))

        let ownerProbe = WeakScheduleStoreOwnerProbe()
        let preRelaunch = try await prepareJourneyASeed(
            storeURL: url,
            expectedNow: expectedNow,
            expectedPrimaryStart: expectedPrimaryStart,
            expectedUnknownStart: expectedUnknownStart,
            ownerProbe: ownerProbe
        )
        #expect(
            ownerProbe.owner == nil,
            "The first Journey A store owner must be released before reopen"
        )
        let reopened = try await CoreLoopBuild2ValidationFixture.open(
            scenario: .journeyA,
            storeURL: url
        )
        #expect(reopened.seed.primaryBlockID == preRelaunch.primaryID)
        #expect(reopened.seed.unknownBlockID == preRelaunch.unknownID)
        #expect(reopened.now() == preRelaunch.referenceTime)
        #expect(try scheduleSignatures(reopened.persistence) == preRelaunch.schedule)
    }

    @MainActor
    @Test("Journey A confirms 45 minutes, reviews and applies an exact 75-minute repair")
    func journeyAPartialRepairKeepsFactAndSchedulesDistinct() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "marune-build2-a-repair-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let runtime = try await CoreLoopBuild2ValidationFixture.open(
            scenario: .journeyA,
            storeURL: root.appendingPathComponent("Marune.store")
        )
        let primaryBefore = try await runtime.persistence.planningOwner.fetchBlock(
            id: runtime.seed.primaryBlockID
        )
        let unknownID = try #require(runtime.seed.unknownBlockID)
        let unknownBefore = try await runtime.persistence.planningOwner.fetchBlock(id: unknownID)
        let originalSchedule = scheduleSignature(primaryBefore)
        let unknownSchedule = scheduleSignature(unknownBefore)

        let executionSource = MaruneNowExecutionActionDataSource(
            store: runtime.persistence.planningOwner,
            planningDataSource: runtime.planningDataSource,
            calendar: CoreLoopBuild2ValidationFixture.calendar
        )
        let record = try await executionSource.confirm(
            primaryBefore,
            .partial(try PlanningDuration(minutes: 45)),
            runtime.now()
        )
        let repair = try #require(MaruneNowRepairOffer.unusedDuration(
            plannedDuration: try PlanningDuration(minutes: 120),
            executionState: record.executionState,
            executionSource: record.source,
            actualDurationSeconds: record.actualDurationSeconds
        ))
        let expectedRepair = try PlanningDuration(minutes: 75)
        #expect(repair == expectedRepair)
        #expect(record.scheduledBlockIDSnapshot == runtime.seed.primaryBlockID)
        #expect(record.executionState == .partial)
        #expect(record.actualDurationSeconds == 45 * 60)
        #expect(try await runtime.persistence.planningOwner.fetchCurrentExecution(
            forBlockID: unknownID
        ) == nil)
        #expect(scheduleSignature(
            try await runtime.persistence.planningOwner.fetchBlock(id: unknownID)
        ) == unknownSchedule)

        let target = PlanningInteractionTarget(
            workItemID: runtime.seed.primaryWorkItemID,
            projectID: runtime.seed.projectID,
            lifeAreaID: runtime.seed.areaID,
            title: primaryBefore.title,
            areaName: "Synthetic QA · Core Loop Build 2 · A",
            estimatedMinutes: 120
        )
        let session = PlanningInteractionSession(
            planningDataSource: runtime.planningDataSource,
            calendar: CoreLoopBuild2ValidationFixture.calendar,
            now: runtime.now
        )
        session.beginRepair(
            target: target,
            scheduledBlockID: runtime.seed.primaryBlockID,
            unusedDuration: repair
        )
        #expect(session.input.requestedMinutes == 75)
        #expect(session.input.mode == .completion)
        #expect(session.input.purpose == .repairUnusedScheduledTime(
            scheduledBlockID: runtime.seed.primaryBlockID
        ))
        session.requestProposal()
        await session.waitForCurrentOperation()
        #expect(session.phase == .proposal)
        let generated = try #require(session.generated)
        let proposal = generated.proposal
        let targetID = WorkItemPlanningRequestContract.targetID(generated.request)
        let repairCandidates = proposal.scheduleCandidates.filter {
            $0.workItemID == targetID
        }
        #expect(repairCandidates.reduce(0) { $0 + $1.interval.durationMinutes } == 75)
        let beforeApproval = try scheduleSignatures(runtime.persistence)
        #expect(beforeApproval.count == 2)

        session.approve()
        await session.waitForCurrentOperation()
        #expect(session.phase == .applied)
        guard case .applied(let success) = session.appliedResult else {
            Issue.record("Expected exact repair Proposal to apply")
            return
        }
        #expect(success.createdBlockIDs.count == 1)
        let repairBlockID = try #require(success.createdBlockIDs.first)
        #expect(repairBlockID != runtime.seed.primaryBlockID)
        let primaryAfter = try await runtime.persistence.planningOwner.fetchBlock(
            id: runtime.seed.primaryBlockID
        )
        let repairBlock = try await runtime.persistence.planningOwner.fetchBlock(id: repairBlockID)
        #expect(scheduleSignature(primaryAfter) == originalSchedule)
        #expect(repairBlock.plannedEnd.timeIntervalSince(repairBlock.plannedStart) == 75 * 60)
        #expect(repairBlock.approvalSource == .planningProposal)
        #expect(repairBlock.projectWorkBlock?.projectStepIDSnapshot
            == runtime.seed.primaryWorkItemID)
        #expect(try await runtime.persistence.planningOwner.fetchExecutionRecords(
            forBlockID: runtime.seed.primaryBlockID,
            includeVoided: false
        ).map(\.id) == [record.id])
        #expect(try await runtime.persistence.planningOwner.fetchExecutionRecords(
            forBlockID: repairBlockID,
            includeVoided: false
        ).isEmpty)
        #expect(scheduleSignature(
            try await runtime.persistence.planningOwner.fetchBlock(id: unknownID)
        ) == unknownSchedule)

        session.begin(target: target)
        #expect(session.input.purpose == .general)
        session.setRequestedMinutes(30)
        session.setMode(.buffer)
        #expect(session.input.requestedMinutes == 30)
        #expect(session.input.mode == .buffer)
        #expect(session.input.purpose == .general)
    }

    @MainActor
    @Test("Journey B seeds one applied flexible plan and one unrelated fixed schedule")
    func journeyBSeedUsesRealApplyAndPreservesIsolation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "marune-build2-b-seed-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let runtime = try await CoreLoopBuild2ValidationFixture.open(
            scenario: .journeyB,
            storeURL: root.appendingPathComponent("Marune.store")
        )
        let plan = try await runtime.persistence.planningOwner.fetchBlock(
            id: runtime.seed.primaryBlockID
        )
        let unrelatedID = try #require(runtime.seed.unrelatedBlockID)
        let unrelated = try await runtime.persistence.planningOwner.fetchBlock(id: unrelatedID)

        #expect(plan.plannedStart == CoreLoopBuild2ValidationFixture.date(hour: 9))
        #expect(plan.plannedEnd == CoreLoopBuild2ValidationFixture.date(hour: 10))
        #expect(plan.approvalSource == .planningProposal)
        #expect(plan.constraint == .flexible)
        #expect(plan.isUserLocked == false)
        #expect(unrelated.plannedStart == CoreLoopBuild2ValidationFixture.date(hour: 12))
        #expect(unrelated.plannedEnd == CoreLoopBuild2ValidationFixture.date(hour: 13))
        #expect(unrelated.approvalSource == .directUser)
        #expect(unrelated.isUserLocked)
    }

    @MainActor
    @Test("Journey B persists a reviewed Reality, rediscovers the conflict, and moves only the eligible plan")
    func journeyBReloadsFreshProposalAndAppliesExactly() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "marune-build2-b-conflict-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = root.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: root) }
        let ownerProbe = WeakScheduleStoreOwnerProbe()
        let preRelaunch = try await prepareJourneyBReality(
            storeURL: storeURL,
            ownerProbe: ownerProbe
        )

        #expect(
            ownerProbe.owner == nil,
            "The first store owner must be released before reopen"
        )
        let planID = preRelaunch.planID
        let unrelatedID = preRelaunch.unrelatedID
        let realityID = preRelaunch.realityID

        // "나중에" performs no mutation. Reopening this URL models leaving and
        // returning to the same persistent validation journey with recreated objects.
        let reopened = try await CoreLoopBuild2ValidationFixture.open(
            scenario: .journeyB,
            storeURL: storeURL
        )
        #expect(reopened.seed.primaryBlockID == planID)
        #expect(reopened.now() == preRelaunch.referenceTime)
        #expect(try scheduleSignatures(reopened.persistence) == preRelaunch.afterReality)
        let feedbackSource = try #require(reopened.planningDataSource.executionFeedback)
        let coordinator = ExecutionFeedbackCoordinator(
            dataSource: feedbackSource,
            calendar: CoreLoopBuild2ValidationFixture.calendar,
            now: reopened.now
        )
        let beforeView = try scheduleSignatures(reopened.persistence)
        let reviewEntry = try #require(await coordinator.openFreshPlanAdjustmentReview())
        #expect(reviewEntry.assessment.level == .replanRequired)
        #expect(reviewEntry.assessment.reasons.contains { reason in
            guard case .futureScheduleConflict(
                let blockID, let conflictingID, _, _
            ) = reason else { return false }
            return Set([blockID, conflictingID]) == Set([planID, realityID])
        })
        guard case .proposals(let set) = reviewEntry.outcome,
              let proposal = set.primary else {
            Issue.record("Expected a fresh Phase 7 Proposal")
            return
        }
        #expect(proposal.existingBlockChanges.map(\.blockID) == [planID])
        #expect(proposal.scheduleCandidates.isEmpty)
        #expect(try scheduleSignatures(reopened.persistence) == beforeView)

        let applyResult = try await reopened.planningDataSource.apply(
            proposal,
            PlanningApproval(
                proposalID: proposal.id,
                proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
                revision: proposal.revision,
                approvedAt: reopened.now(),
                context: .adaptive(reviewEntry.assessment)
            )
        )
        guard case .applied(let success) = applyResult else {
            Issue.record("Expected exact adaptive approval to apply")
            return
        }
        #expect(success.createdBlockIDs.isEmpty)
        #expect(success.cancelledBlockIDs.isEmpty)
        #expect(success.movedBlockIDs == [planID])
        let afterApply = try scheduleSignatures(reopened.persistence)
        #expect(afterApply[realityID] == beforeView[realityID])
        #expect(afterApply[unrelatedID] == beforeView[unrelatedID])
        #expect(afterApply[planID]?.start == proposal.existingBlockChanges.first?.after.start)
        #expect(afterApply[planID]?.end == proposal.existingBlockChanges.first?.after.end)
        #expect(afterApply[planID]?.approvalSource == .planningProposal)
    }

    @MainActor
    @Test("Journey B never moves the eligible plan before the journey reference time")
    func journeyBAdjustmentNeverMovesPlanIntoThePast() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "marune-build2-b-past-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = root.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: root) }
        let preRelaunch = try await prepareJourneyBReality(
            storeURL: storeURL,
            ownerProbe: WeakScheduleStoreOwnerProbe()
        )
        let reopened = try await CoreLoopBuild2ValidationFixture.open(
            scenario: .journeyB,
            storeURL: storeURL
        )
        let feedbackSource = try #require(reopened.planningDataSource.executionFeedback)
        let coordinator = ExecutionFeedbackCoordinator(
            dataSource: feedbackSource,
            calendar: CoreLoopBuild2ValidationFixture.calendar,
            now: reopened.now
        )

        let reviewEntry = try #require(await coordinator.openFreshPlanAdjustmentReview())

        guard case .proposals(let set) = reviewEntry.outcome else {
            Issue.record("Expected a fresh Phase 7 Proposal")
            return
        }
        let moves = ([set.primary].compactMap { $0 } + set.alternatives)
            .flatMap(\.existingBlockChanges)
        #expect(!moves.isEmpty)
        #expect(moves.allSatisfy { $0.after.start >= preRelaunch.referenceTime })
    }

    @MainActor
    @Test("Journey B proposes the least-moved adjustment whenever the plan is read")
    func journeyBAdjustmentDoesNotDependOnReadTime() async throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(
            "marune-build2-b-read-time-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? fileManager.removeItem(at: root) }
        let seedRoot = root.appendingPathComponent("seed", isDirectory: true)
        let ownerProbe = WeakScheduleStoreOwnerProbe()
        _ = try await prepareJourneyBReality(
            storeURL: seedRoot.appendingPathComponent("Marune.store"),
            ownerProbe: ownerProbe
        )
        #expect(
            ownerProbe.owner == nil,
            "The seed store owner must be released before the store is copied"
        )
        let expectedBefore = try PlanningTimeInterval(
            start: CoreLoopBuild2ValidationFixture.date(hour: 9),
            end: CoreLoopBuild2ValidationFixture.date(hour: 10)
        )
        let expectedAfter = try PlanningTimeInterval(
            start: CoreLoopBuild2ValidationFixture.date(hour: 10),
            end: CoreLoopBuild2ValidationFixture.date(hour: 11)
        )

        // Each offset changes the snapshot revision and with it every proposal ID.
        for offset in [0, 0.25, 0.5, 1, 2, 3, 5, 8, 13, 21, 34, 55] as [TimeInterval] {
            let readRoot = root.appendingPathComponent("read-\(offset)", isDirectory: true)
            try fileManager.copyItem(at: seedRoot, to: readRoot)
            let reopened = try await CoreLoopBuild2ValidationFixture.open(
                scenario: .journeyB,
                storeURL: readRoot.appendingPathComponent("Marune.store")
            )
            let feedbackSource = try #require(reopened.planningDataSource.executionFeedback)
            let referenceNow = reopened.now
            let coordinator = ExecutionFeedbackCoordinator(
                dataSource: feedbackSource,
                calendar: CoreLoopBuild2ValidationFixture.calendar,
                now: { referenceNow().addingTimeInterval(offset) }
            )

            let reviewEntry = try #require(await coordinator.openFreshPlanAdjustmentReview())

            guard case .proposals(let set) = reviewEntry.outcome else {
                Issue.record("Expected a fresh Phase 7 Proposal at offset \(offset)")
                continue
            }
            let moves = try #require(set.primary?.existingBlockChanges)
            #expect(moves.map(\.before) == [expectedBefore], "offset \(offset)")
            #expect(moves.map(\.after) == [expectedAfter], "offset \(offset)")
        }
    }

    @MainActor
    private func prepareJourneyASeed(
        storeURL: URL,
        expectedNow: Date,
        expectedPrimaryStart: Date,
        expectedUnknownStart: Date,
        ownerProbe: WeakScheduleStoreOwnerProbe
    ) async throws -> JourneyAPreRelaunchState {
        let runtime = try await CoreLoopBuild2ValidationFixture.open(
            scenario: .journeyA,
            storeURL: storeURL
        )
        ownerProbe.owner = runtime.persistence.planningOwner
        let primaryID = runtime.seed.primaryBlockID
        let unknownID = try #require(runtime.seed.unknownBlockID)
        let primary = try await runtime.persistence.planningOwner.fetchBlock(id: primaryID)
        let unknown = try await runtime.persistence.planningOwner.fetchBlock(id: unknownID)

        #expect(runtime.now() == expectedNow)
        #expect(primary.approvalSource == .planningProposal)
        #expect(primary.plannedStart == expectedPrimaryStart)
        #expect(primary.plannedEnd.timeIntervalSince(primary.plannedStart) == 120 * 60)
        #expect(unknown.approvalSource == .planningProposal)
        #expect(unknown.plannedStart == expectedUnknownStart)
        #expect(unknown.plannedEnd.timeIntervalSince(unknown.plannedStart) == 60 * 60)
        #expect(try await runtime.persistence.planningOwner.fetchCurrentExecution(
            forBlockID: primaryID
        ) == nil)
        #expect(try await runtime.persistence.planningOwner.fetchCurrentExecution(
            forBlockID: unknownID
        ) == nil)

        return JourneyAPreRelaunchState(
            primaryID: primaryID,
            unknownID: unknownID,
            schedule: try scheduleSignatures(runtime.persistence),
            referenceTime: runtime.now()
        )
    }

    @MainActor
    private func prepareJourneyBReality(
        storeURL: URL,
        ownerProbe: WeakScheduleStoreOwnerProbe
    ) async throws -> JourneyBPreRelaunchState {
        let runtime = try await CoreLoopBuild2ValidationFixture.open(
            scenario: .journeyB,
            storeURL: storeURL
        )
        ownerProbe.owner = runtime.persistence.planningOwner
        let planID = runtime.seed.primaryBlockID
        let unrelatedID = try #require(runtime.seed.unrelatedBlockID)
        let beforeReview = try scheduleSignatures(runtime.persistence)
        let request = PlanningRequest(
            now: runtime.now(),
            horizon: DateInterval(
                start: runtime.now(),
                end: CoreLoopBuild2ValidationFixture.date(hour: 23, minute: 59)
            ),
            capacityAuthority: .userRequestedCandidateTime
        )
        let loaded = try await runtime.planningDataSource.load(request)
        let workItem = WorkItemWriteValues(
            title: "B · 새 현실 일정",
            notes: "Synthetic / Core Loop Build 2 QA",
            status: .notStarted,
            estimatedMinutes: nil,
            isCritical: false,
            deadline: .none,
            placement: .standalone(lifeAreaID: runtime.seed.areaID)
        )
        let schedule = DirectScheduleWriteValues(
            plannedStart: CoreLoopBuild2ValidationFixture.date(hour: 9),
            plannedEnd: CoreLoopBuild2ValidationFixture.date(hour: 10),
            timeZoneIdentifier: CoreLoopBuild2ValidationFixture.calendar.timeZone.identifier
        )
        let submitted = try await runtime.persistence.planningOwner
            .submitDirectScheduledWorkItem(
                workItem: workItem,
                schedule: schedule,
                conflictContext: DirectScheduleConflictContext(
                    snapshot: loaded.build.snapshot,
                    revisionScope: loaded.build.scope,
                    persistenceRevision: loaded.build.persistenceRevision
                ),
                calendar: CoreLoopBuild2ValidationFixture.calendar,
                at: runtime.now()
            )
        let conflictReview = try #require(submitted.review)
        #expect(conflictReview.conflictingPlannedBlockIDs == [planID])
        #expect(try scheduleSignatures(runtime.persistence) == beforeReview)

        let refreshed = try await runtime.planningDataSource.reload(
            conflictReview.revisionScope
        )
        let realityReceipt = try await runtime.persistence.planningOwner
            .confirmDirectScheduledWorkItem(
                workItem: workItem,
                schedule: schedule,
                review: conflictReview,
                conflictContext: DirectScheduleConflictContext(
                    snapshot: refreshed.build.snapshot,
                    revisionScope: refreshed.build.scope,
                    persistenceRevision: refreshed.build.persistenceRevision
                ),
                calendar: CoreLoopBuild2ValidationFixture.calendar,
                at: runtime.now()
            )
        let realityID = realityReceipt.scheduledBlockID
        let afterReality = try scheduleSignatures(runtime.persistence)
        #expect(afterReality[planID] == beforeReview[planID])
        #expect(afterReality[unrelatedID] == beforeReview[unrelatedID])
        let reality = try await runtime.persistence.planningOwner.fetchBlock(id: realityID)
        #expect(reality.approvalSource == .directUser)
        #expect(reality.isUserLocked)
        #expect(reality.plannedStart == beforeReview[planID]?.start)
        #expect(reality.plannedEnd == beforeReview[planID]?.end)

        return JourneyBPreRelaunchState(
            planID: planID,
            unrelatedID: unrelatedID,
            realityID: realityID,
            afterReality: afterReality,
            referenceTime: runtime.now()
        )
    }

    private func testCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ko_KR")
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    @MainActor
    private func scheduleSignatures(
        _ persistence: PersistenceController
    ) throws -> [UUID: ScheduleSignature] {
        let blocks = try ModelContext(persistence.container).fetch(
            FetchDescriptor<ScheduledBlock>()
        )
        return Dictionary(uniqueKeysWithValues: blocks.map {
            ($0.id, ScheduleSignature(
                start: $0.plannedStart,
                end: $0.plannedEnd,
                planState: $0.planState,
                approvalSource: $0.approvalSource,
                semanticWorkItemID: $0.semanticWorkItemID
            ))
        })
    }

    private func scheduleSignature(_ block: ScheduleBlockSnapshot) -> ScheduleSignature {
        ScheduleSignature(
            start: block.plannedStart,
            end: block.plannedEnd,
            planState: block.planState,
            approvalSource: block.approvalSource,
            semanticWorkItemID: block.projectWorkBlock?.projectStepIDSnapshot
        )
    }

    private struct ScheduleSignature: Equatable {
        let start: Date
        let end: Date
        let planState: ScheduledPlanState
        let approvalSource: ScheduleApprovalSource
        let semanticWorkItemID: UUID?
    }

    private struct JourneyBPreRelaunchState {
        let planID: UUID
        let unrelatedID: UUID
        let realityID: UUID
        let afterReality: [UUID: ScheduleSignature]
        let referenceTime: Date
    }

    private struct JourneyAPreRelaunchState {
        let primaryID: UUID
        let unknownID: UUID
        let schedule: [UUID: ScheduleSignature]
        let referenceTime: Date
    }

    private final class WeakScheduleStoreOwnerProbe {
        weak var owner: ScheduleStoreActor?
    }
}
#endif
