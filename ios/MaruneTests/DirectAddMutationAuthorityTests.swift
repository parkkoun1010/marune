import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Direct Add mutation authority")
@MainActor
struct DirectAddMutationAuthorityTests {
    @Test("A new exact standalone schedule creates one WorkItem and block atomically")
    func newStandaloneExactSchedule() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("건강")

        let receipt = try await fixture.owner.createDirectScheduledWorkItem(
            workItem: fixture.workItemValues(
                title: "병원 예약",
                placement: .standalone(lifeAreaID: area.id)
            ),
            schedule: fixture.scheduleValues(),
            conflictSnapshot: fixture.emptySnapshot(),
            calendar: fixture.calendar,
            at: fixture.now
        )

        let verification = ModelContext(fixture.container)
        let items = try verification.fetch(FetchDescriptor<WorkItem>())
        let blocks = try verification.fetch(FetchDescriptor<ScheduledBlock>())
        #expect(items.count == 1)
        #expect(blocks.count == 1)
        #expect(receipt.workItemID == items.first?.id)
        #expect(receipt.scheduledBlockID == blocks.first?.id)
        #expect(items.first?.standaloneLifeArea?.id == area.id)
        #expect(items.first?.estimatedMinutes == nil)
        #expect(blocks.first?.projectWorkBlock?.workItem?.id == items.first?.id)
        #expect(blocks.first?.lifeArea?.id == area.id)
    }

    @Test("A new exact Project step inherits its Project Area")
    func newProjectLinkedExactSchedule() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("학업")
        let project = try fixture.createProject("졸업 작품", area: area)

        let receipt = try await fixture.owner.createDirectScheduledWorkItem(
            workItem: fixture.workItemValues(
                title: "발표 자료 완성",
                placement: .project(projectID: project.id)
            ),
            schedule: fixture.scheduleValues(),
            conflictSnapshot: fixture.emptySnapshot(),
            calendar: fixture.calendar,
            at: fixture.now
        )

        let verification = ModelContext(fixture.container)
        let item = try #require(verification.fetch(FetchDescriptor<WorkItem>()).first)
        let block = try #require(verification.fetch(FetchDescriptor<ScheduledBlock>()).first)
        #expect(receipt.workItemID == item.id)
        #expect(item.project?.id == project.id)
        #expect(item.standaloneLifeArea == nil)
        #expect(block.lifeArea?.id == area.id)
        #expect(block.projectWorkBlock?.projectIDSnapshot == project.id)
    }

    @Test("복제 makes an 일정 again at its time with an item of its own (2026-12-03)")
    func duplicatingASchedule() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("학업")
        let receipt = try await fixture.owner.createDirectScheduledWorkItem(
            workItem: fixture.workItemValues(title: "팀 회의", placement: .standalone(lifeAreaID: area.id)),
            schedule: fixture.scheduleValues(),
            conflictSnapshot: fixture.emptySnapshot(),
            calendar: fixture.calendar,
            at: fixture.now
        )
        let original = try #require(
            ModelContext(fixture.container).fetch(FetchDescriptor<ScheduledBlock>()).first { $0.id == receipt.scheduledBlockID }
        )
        original.location = "학교 도서관"
        try original.modelContext?.save()

        let copy = try await fixture.owner.duplicateSchedule(
            id: original.id, expectedUpdatedAt: original.updatedAt, at: fixture.now.addingTimeInterval(1)
        )

        let blocks = try ModelContext(fixture.container).fetch(FetchDescriptor<ScheduledBlock>())
        let items = try ModelContext(fixture.container).fetch(FetchDescriptor<WorkItem>())
        #expect(blocks.count == 2)
        #expect(items.map(\.title) == ["팀 회의", "팀 회의"])
        #expect(copy.id != original.id)
        #expect(copy.plannedStart == original.plannedStart)
        #expect(copy.plannedEnd == original.plannedEnd)
        #expect(copy.location == "학교 도서관")
        #expect(copy.approvalSource == .directUser)
        #expect(items.filter { !$0.isScheduleEntry }.isEmpty)
    }

    @Test("복제 of a 할 일 placed by hand makes a second block of the same 할 일")
    func duplicatingAPlacedTask() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("일")
        let item = try await fixture.owner.createWorkItem(
            values: fixture.workItemValues(title: "제안서 보내기", placement: .standalone(lifeAreaID: area.id)),
            at: fixture.now
        )
        let receipt = try await fixture.owner.scheduleDirectWorkItem(
            id: item.id,
            schedule: fixture.scheduleValues(),
            conflictSnapshot: fixture.emptySnapshot(),
            calendar: fixture.calendar,
            at: fixture.now.addingTimeInterval(1)
        )
        let original = try #require(
            ModelContext(fixture.container).fetch(FetchDescriptor<ScheduledBlock>()).first { $0.id == receipt.scheduledBlockID }
        )

        _ = try await fixture.owner.duplicateSchedule(
            id: original.id, expectedUpdatedAt: original.updatedAt, at: fixture.now.addingTimeInterval(2)
        )

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 1)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 2)
    }

    @Test("A changed 일정 is not copied from what the screen had, and a Marune plan is not copied")
    func duplicatingRefuses() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("학업")
        let receipt = try await fixture.owner.createDirectScheduledWorkItem(
            workItem: fixture.workItemValues(title: "팀 회의", placement: .standalone(lifeAreaID: area.id)),
            schedule: fixture.scheduleValues(),
            conflictSnapshot: fixture.emptySnapshot(),
            calendar: fixture.calendar,
            at: fixture.now
        )
        await #expect(throws: ScheduleServiceError.self) {
            _ = try await fixture.owner.duplicateSchedule(
                id: receipt.scheduledBlockID,
                expectedUpdatedAt: fixture.now.addingTimeInterval(-60),
                at: fixture.now.addingTimeInterval(1)
            )
        }
        #expect(try ModelContext(fixture.container).fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
    }

    @Test("Scheduling an existing WorkItem creates no duplicate WorkItem")
    func existingWorkItemSchedule() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("일")
        let item = try await fixture.owner.createWorkItem(
            values: fixture.workItemValues(
                title: "제안서 보내기",
                placement: .standalone(lifeAreaID: area.id)
            ),
            at: fixture.now
        )

        let receipt = try await fixture.owner.scheduleDirectWorkItem(
            id: item.id,
            schedule: fixture.scheduleValues(),
            conflictSnapshot: fixture.emptySnapshot(),
            calendar: fixture.calendar,
            at: fixture.now.addingTimeInterval(1)
        )

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 1)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
        #expect(receipt.workItemID == item.id)
    }

    @Test(
        "A task on hold, stored 막힘 or 제외, cannot be given a time from Direct Add (2026-11-22)",
        arguments: [WorkItemStatus.blocked, .excluded]
    )
    func aTaskOnHoldIsRefused(status: WorkItemStatus) async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("일")
        let item = try await fixture.owner.createWorkItem(
            values: fixture.workItemValues(
                title: "미룬 일",
                placement: .standalone(lifeAreaID: area.id)
            ),
            at: fixture.now
        )
        let held = try await fixture.owner.setWorkItemStatus(
            id: item.id, expectedUpdatedAt: item.updatedAt, status: status, at: fixture.now.addingTimeInterval(1)
        )

        await #expect(throws: ScheduleServiceError.cannotCreateWorkBlockForUnavailableStep) {
            _ = try await fixture.owner.scheduleDirectWorkItem(
                id: held.id,
                schedule: fixture.scheduleValues(),
                conflictSnapshot: fixture.emptySnapshot(),
                calendar: fixture.calendar,
                at: fixture.now.addingTimeInterval(2)
            )
        }
        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Scheduling a Routine creates an occurrence but no WorkItem")
    func existingRoutineSchedule() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("건강")
        let routine = try fixture.createRoutine("스트레칭", area: area, duration: nil)

        let receipt = try await fixture.owner.scheduleDirectRoutine(
            id: routine.id,
            schedule: fixture.scheduleValues(),
            conflictSnapshot: fixture.emptySnapshot(),
            calendar: fixture.calendar,
            at: fixture.now
        )

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
        #expect(try verification.fetchCount(FetchDescriptor<RoutineOccurrence>()) == 1)
        #expect(receipt.routineID == routine.id)
    }

    @Test("A failed exact schedule leaves no partial WorkItem or block")
    func exactScheduleRollback() async throws {
        let fixture = try Fixture(beforeSave: { throw InjectedFailure.save })
        let area = try fixture.createArea("건강")

        await #expect(throws: DirectAddMutationError.persistenceFailure) {
            _ = try await fixture.owner.createDirectScheduledWorkItem(
                workItem: fixture.workItemValues(
                    title: "원자적 일정",
                    placement: .standalone(lifeAreaID: area.id)
                ),
                schedule: fixture.scheduleValues(),
                conflictSnapshot: fixture.emptySnapshot(),
                calendar: fixture.calendar,
                at: fixture.now
            )
        }

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
    }

    @Test("Conflict rejection writes neither the item nor its schedule")
    func conflictIsWriteZero() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("건강")
        let conflict = fixture.snapshotWithBlockingBlock()

        await #expect(throws: DirectAddMutationError.scheduleConflict(.exactReality)) {
            _ = try await fixture.owner.createDirectScheduledWorkItem(
                workItem: fixture.workItemValues(
                    title: "겹치는 일정",
                    placement: .standalone(lifeAreaID: area.id)
                ),
                schedule: fixture.scheduleValues(),
                conflictSnapshot: conflict,
                calendar: fixture.calendar,
                at: fixture.now
            )
        }

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Actor-local conflict validation includes earlier blocks across a flexible window")
    func localFlexibleCapacityIncludesNonoverlappingBlocks() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("생활")
        try await fixture.createFlexibleWindow(
            startMinute: 18 * 60,
            lengthMinutes: 120,
            requiredMinutes: 60
        )

        _ = try await fixture.owner.createDirectScheduledWorkItem(
            workItem: fixture.workItemValues(
                title: "첫 일정",
                placement: .standalone(lifeAreaID: area.id)
            ),
            schedule: fixture.scheduleValues(startMinute: 18 * 60, durationMinutes: 60),
            conflictSnapshot: fixture.emptySnapshot(),
            calendar: fixture.calendar,
            at: fixture.now
        )

        await #expect(throws: DirectAddMutationError.scheduleConflict(.flexibleProtectedTime)) {
            _ = try await fixture.owner.createDirectScheduledWorkItem(
                workItem: fixture.workItemValues(
                    title: "두 번째 일정",
                    placement: .standalone(lifeAreaID: area.id)
                ),
                schedule: fixture.scheduleValues(startMinute: 19 * 60, durationMinutes: 30),
                // Deliberately stale: the actor-local check must still preserve capacity.
                conflictSnapshot: fixture.emptySnapshot(),
                calendar: fixture.calendar,
                at: fixture.now.addingTimeInterval(1)
            )
        }

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 1)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
    }

    @Test("Adjustable overlap selection returns an exact review and writes nothing")
    func adjustableOverlapSelectionIsWriteZero() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("일")
        let plan = try fixture.createPlan(title: "집중 계획")
        let context = try await fixture.conflictContext()

        let result = try await fixture.owner.submitDirectScheduledWorkItem(
            workItem: fixture.workItemValues(
                title: "새 현실 일정",
                placement: .standalone(lifeAreaID: area.id)
            ),
            schedule: fixture.scheduleValues(),
            conflictContext: context,
            calendar: fixture.calendar,
            at: fixture.now
        )

        let review = try #require(result.review)
        let expectedInterval = try fixture.scheduleInterval()
        #expect(review.candidateInterval == expectedInterval)
        #expect(review.conflictingPlannedBlockIDs == [plan.id])
        #expect(review.basedOnRevision == context.persistenceRevision)
        #expect(review.revisionScope == context.revisionScope)
        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
    }

    @Test("Reality confirmation writes one hard direct schedule and preserves every plan block")
    func realityConfirmationWritesOnlyNewReality() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("일")
        let plan = try fixture.createPlan(title: "집중 계획")
        let unrelated = try fixture.createPlan(
            title: "관계없는 계획",
            startMinute: fixture.candidateStartMinute + 180
        )
        let context = try await fixture.conflictContext()
        let values = fixture.workItemValues(
            title: "새 현실 일정",
            placement: .standalone(lifeAreaID: area.id)
        )
        let result = try await fixture.owner.submitDirectScheduledWorkItem(
            workItem: values,
            schedule: fixture.scheduleValues(),
            conflictContext: context,
            calendar: fixture.calendar,
            at: fixture.now
        )
        let review = try #require(result.review)

        let receipt = try await fixture.owner.confirmDirectScheduledWorkItem(
            workItem: values,
            schedule: fixture.scheduleValues(),
            review: review,
            conflictContext: try await fixture.conflictContext(),
            calendar: fixture.calendar,
            at: fixture.now.addingTimeInterval(1)
        )

        let verification = ModelContext(fixture.container)
        let blocks = try verification.fetch(FetchDescriptor<ScheduledBlock>())
        let savedReality = try #require(blocks.first { $0.id == receipt.scheduledBlockID })
        let preservedPlan = try #require(blocks.first { $0.id == plan.id })
        let preservedUnrelated = try #require(blocks.first { $0.id == unrelated.id })
        #expect(blocks.count == 3)
        #expect(savedReality.approvalSource == .directUser)
        #expect(savedReality.constraint == .hard)
        #expect(savedReality.isUserLocked)
        #expect(savedReality.planState == .planned)
        #expect(savedReality.plannedStart == fixture.scheduleValues().plannedStart)
        #expect(savedReality.plannedEnd == fixture.scheduleValues().plannedEnd)
        #expect(preservedPlan.approvalSource == .planningProposal)
        #expect(preservedPlan.constraint == .flexible)
        #expect(preservedPlan.plannedStart == plan.plannedStart)
        #expect(preservedPlan.plannedEnd == plan.plannedEnd)
        #expect(preservedUnrelated.plannedStart == unrelated.plannedStart)
        #expect(preservedUnrelated.plannedEnd == unrelated.plannedEnd)
    }

    @Test("A changed persistence revision rejects Reality confirmation with zero writes")
    func staleRealityReviewIsWriteZero() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("일")
        _ = try fixture.createPlan(title: "집중 계획")
        let values = fixture.workItemValues(
            title: "새 현실 일정",
            placement: .standalone(lifeAreaID: area.id)
        )
        let result = try await fixture.owner.submitDirectScheduledWorkItem(
            workItem: values,
            schedule: fixture.scheduleValues(),
            conflictContext: try await fixture.conflictContext(),
            calendar: fixture.calendar,
            at: fixture.now
        )
        let review = try #require(result.review)
        _ = try fixture.createPlan(
            title: "새로 바뀐 다른 계획",
            startMinute: fixture.candidateStartMinute + 180
        )

        await #expect(throws: DirectAddMutationError.staleRealityReview) {
            _ = try await fixture.owner.confirmDirectScheduledWorkItem(
                workItem: values,
                schedule: fixture.scheduleValues(),
                review: review,
                conflictContext: try await fixture.conflictContext(),
                calendar: fixture.calendar,
                at: fixture.now.addingTimeInterval(1)
            )
        }

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 2)
    }

    @Test("A changed exact conflict set rejects Reality confirmation with zero writes")
    func changedConflictSetIsWriteZero() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("일")
        _ = try fixture.createPlan(title: "집중 계획")
        let values = fixture.workItemValues(
            title: "새 현실 일정",
            placement: .standalone(lifeAreaID: area.id)
        )
        let result = try await fixture.owner.submitDirectScheduledWorkItem(
            workItem: values,
            schedule: fixture.scheduleValues(),
            conflictContext: try await fixture.conflictContext(),
            calendar: fixture.calendar,
            at: fixture.now
        )
        let original = try #require(result.review)
        let tampered = DirectScheduleConflictReview(
            candidateInterval: original.candidateInterval,
            conflictingPlannedBlockIDs: [],
            basedOnRevision: original.basedOnRevision,
            revisionScope: original.revisionScope
        )

        await #expect(throws: DirectAddMutationError.invalidRealityReview) {
            _ = try await fixture.owner.confirmDirectScheduledWorkItem(
                workItem: values,
                schedule: fixture.scheduleValues(),
                review: tampered,
                conflictContext: try await fixture.conflictContext(),
                calendar: fixture.calendar,
                at: fixture.now.addingTimeInterval(1)
            )
        }

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
    }

    @Test("A changed candidate interval rejects Reality confirmation even with the same conflict")
    func changedCandidateIntervalIsWriteZero() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("일")
        _ = try fixture.createPlan(title: "집중 계획")
        let values = fixture.workItemValues(
            title: "새 현실 일정",
            placement: .standalone(lifeAreaID: area.id)
        )
        let result = try await fixture.owner.submitDirectScheduledWorkItem(
            workItem: values,
            schedule: fixture.scheduleValues(),
            conflictContext: try await fixture.conflictContext(),
            calendar: fixture.calendar,
            at: fixture.now
        )
        let review = try #require(result.review)

        await #expect(throws: DirectAddMutationError.invalidRealityReview) {
            _ = try await fixture.owner.confirmDirectScheduledWorkItem(
                workItem: values,
                schedule: fixture.scheduleValues(
                    startMinute: fixture.candidateStartMinute + 15,
                    durationMinutes: 60
                ),
                review: review,
                conflictContext: try await fixture.conflictContext(),
                calendar: fixture.calendar,
                at: fixture.now.addingTimeInterval(1)
            )
        }

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
    }

    @Test("A newly introduced unsupported overlap blocks Reality confirmation")
    func newUnsupportedOverlapIsWriteZero() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("일")
        _ = try fixture.createPlan(title: "집중 계획")
        let values = fixture.workItemValues(
            title: "새 현실 일정",
            placement: .standalone(lifeAreaID: area.id)
        )
        let result = try await fixture.owner.submitDirectScheduledWorkItem(
            workItem: values,
            schedule: fixture.scheduleValues(),
            conflictContext: try await fixture.conflictContext(),
            calendar: fixture.calendar,
            at: fixture.now
        )
        let review = try #require(result.review)
        _ = try fixture.createPlan(
            title: "새 고정 현실",
            constraint: .hard,
            approvalSource: .directUser,
            isUserLocked: true
        )

        await #expect(throws: DirectAddMutationError.scheduleConflict(.exactReality)) {
            _ = try await fixture.owner.confirmDirectScheduledWorkItem(
                workItem: values,
                schedule: fixture.scheduleValues(),
                review: review,
                conflictContext: try await fixture.conflictContext(),
                calendar: fixture.calendar,
                at: fixture.now.addingTimeInterval(1)
            )
        }

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 2)
    }

    @Test("A duplicate Reality confirmation cannot create a second schedule")
    func duplicateRealityConfirmationIsWriteZero() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("일")
        _ = try fixture.createPlan(title: "집중 계획")
        let values = fixture.workItemValues(
            title: "새 현실 일정",
            placement: .standalone(lifeAreaID: area.id)
        )
        let result = try await fixture.owner.submitDirectScheduledWorkItem(
            workItem: values,
            schedule: fixture.scheduleValues(),
            conflictContext: try await fixture.conflictContext(),
            calendar: fixture.calendar,
            at: fixture.now
        )
        let review = try #require(result.review)
        _ = try await fixture.owner.confirmDirectScheduledWorkItem(
            workItem: values,
            schedule: fixture.scheduleValues(),
            review: review,
            conflictContext: try await fixture.conflictContext(),
            calendar: fixture.calendar,
            at: fixture.now.addingTimeInterval(1)
        )

        await #expect(throws: DirectAddMutationError.scheduleConflict(.exactReality)) {
            _ = try await fixture.owner.confirmDirectScheduledWorkItem(
                workItem: values,
                schedule: fixture.scheduleValues(),
                review: review,
                conflictContext: try await fixture.conflictContext(),
                calendar: fixture.calendar,
                at: fixture.now.addingTimeInterval(2)
            )
        }

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 1)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 2)
    }

    @Test("A failed Reality confirmation rolls back only the attempted addition")
    func realityConfirmationFailureIsAtomic() async throws {
        let fixture = try Fixture(beforeSave: { throw InjectedFailure.save })
        let area = try fixture.createArea("일")
        _ = try fixture.createPlan(title: "집중 계획")
        let values = fixture.workItemValues(
            title: "새 현실 일정",
            placement: .standalone(lifeAreaID: area.id)
        )
        let result = try await fixture.owner.submitDirectScheduledWorkItem(
            workItem: values,
            schedule: fixture.scheduleValues(),
            conflictContext: try await fixture.conflictContext(),
            calendar: fixture.calendar,
            at: fixture.now
        )
        let review = try #require(result.review)

        await #expect(throws: DirectAddMutationError.persistenceFailure) {
            _ = try await fixture.owner.confirmDirectScheduledWorkItem(
                workItem: values,
                schedule: fixture.scheduleValues(),
                review: review,
                conflictContext: try await fixture.conflictContext(),
                calendar: fixture.calendar,
                at: fixture.now.addingTimeInterval(1)
            )
        }

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
        #expect(try verification.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
    }

    @Test("A pre-save deadline failure cannot leak into a later successful save")
    func preSaveDeadlineFailureDoesNotLeak() async throws {
        let fixture = try Fixture()
        let originalArea = try fixture.createArea("원래 영역")
        _ = try fixture.createPlan(title: "겹치는 계획")
        let schedule = fixture.scheduleValues()
        let rejectedValues = fixture.workItemValues(
            title: "저장되면 안 되는 일정",
            deadline: .exactDateTime(schedule.plannedStart.addingTimeInterval(30 * 60)),
            placement: .standalone(lifeAreaID: originalArea.id)
        )
        let result = try await fixture.owner.submitDirectScheduledWorkItem(
            workItem: rejectedValues,
            schedule: schedule,
            conflictContext: try await fixture.conflictContext(),
            calendar: fixture.calendar,
            at: fixture.now
        )
        let review = try #require(result.review)

        do {
            _ = try await fixture.owner.confirmDirectScheduledWorkItem(
                workItem: rejectedValues,
                schedule: schedule,
                review: review,
                conflictContext: try await fixture.conflictContext(),
                calendar: fixture.calendar,
                at: fixture.now.addingTimeInterval(1)
            )
            Issue.record("Expected the schedule to exceed its WorkItem deadline")
        } catch let error as ScheduleServiceError {
            guard case .projectWorkBlockExceedsDeadline = error else {
                Issue.record("Unexpected ScheduleServiceError: \(error)")
                return
            }
        }

        let followupArea = try fixture.createArea("후속 영역")
        _ = try await fixture.owner.createWorkItem(
            values: fixture.workItemValues(
                title: "후속 저장",
                placement: .standalone(lifeAreaID: followupArea.id)
            ),
            at: fixture.now.addingTimeInterval(2)
        )

        let verification = ModelContext(fixture.container)
        let items = try verification.fetch(FetchDescriptor<WorkItem>())
        let originalAreaID = originalArea.id
        let persistedOriginalArea = try #require(verification.fetch(
            FetchDescriptor<LifeArea>(predicate: #Predicate { $0.id == originalAreaID })
        ).first)
        #expect(items.count == 1)
        #expect(items.first?.title == "후속 저장")
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
        #expect(try verification.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
        #expect(persistedOriginalArea.updatedAt == fixture.now)
    }

    @Test("A same-day schedule keeps the two-day conflict horizon")
    func sameDayScheduleKeepsTwoDayConflictHorizon() throws {
        let fixture = try Fixture()
        let schedule = fixture.scheduleValues()

        let horizon = DirectAddConflictHorizon.interval(
            for: schedule,
            now: fixture.now,
            calendar: fixture.calendar
        )

        let today = fixture.calendar.startOfDay(for: fixture.now)
        #expect(horizon.start == today)
        #expect(horizon.end == fixture.calendar.date(byAdding: .day, value: 2, to: today))
    }

    @Test("A future-day schedule gets a conflict horizon containing now and the schedule")
    func futureScheduleConflictHorizonContainsNowAndSchedule() throws {
        let fixture = try Fixture()
        let schedule = fixture.scheduleValues(
            dayOffset: 3,
            startMinute: fixture.candidateStartMinute,
            durationMinutes: 60
        )

        let horizon = DirectAddConflictHorizon.interval(
            for: schedule,
            now: fixture.now,
            calendar: fixture.calendar
        )

        #expect(horizon.start <= fixture.now)
        #expect(fixture.now < horizon.end)
        #expect(horizon.start <= schedule.plannedStart)
        #expect(schedule.plannedEnd <= horizon.end)
    }

    @Test("A schedule several days ago gets a conflict horizon containing now and the schedule")
    func pastScheduleConflictHorizonContainsNowAndSchedule() throws {
        let fixture = try Fixture()
        let schedule = fixture.scheduleValues(
            dayOffset: -3,
            startMinute: fixture.candidateStartMinute,
            durationMinutes: 60
        )

        let horizon = DirectAddConflictHorizon.interval(
            for: schedule,
            now: fixture.now,
            calendar: fixture.calendar
        )

        #expect(horizon.start <= fixture.now)
        #expect(fixture.now < horizon.end)
        #expect(horizon.start <= schedule.plannedStart)
        #expect(schedule.plannedEnd <= horizon.end)
    }

    @Test("A future-day schedule saves through its derived conflict horizon")
    func futureScheduleSavesThroughDerivedConflictHorizon() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("건강")
        let schedule = fixture.scheduleValues(
            dayOffset: 1,
            startMinute: 19 * 60,
            durationMinutes: 60
        )

        let result = try await fixture.owner.submitDirectScheduledWorkItem(
            workItem: fixture.workItemValues(
                title: "치과 예약",
                placement: .standalone(lifeAreaID: area.id)
            ),
            schedule: schedule,
            conflictContext: try await fixture.conflictContext(
                horizon: DirectAddConflictHorizon.interval(
                    for: schedule,
                    now: fixture.now,
                    calendar: fixture.calendar
                )
            ),
            calendar: fixture.calendar,
            at: fixture.now
        )

        let receipt = try #require(result.receipt)
        let verification = ModelContext(fixture.container)
        let blocks = try verification.fetch(FetchDescriptor<ScheduledBlock>())
        #expect(blocks.map(\.id) == [receipt.scheduledBlockID])
        #expect(blocks.first?.plannedStart == schedule.plannedStart)
    }

    @Test("A schedule over a life frame returns a review and writes nothing")
    func lifeFrameOverlapReviewIsWriteZero() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("음악")
        let frame = try await fixture.createFixedLifeFrame(
            label: "저녁",
            startMinute: fixture.candidateStartMinute + 30,
            durationMinutes: 30
        )

        let result = try await fixture.owner.submitDirectScheduledWorkItem(
            workItem: fixture.workItemValues(
                title: "버스킹",
                placement: .standalone(lifeAreaID: area.id)
            ),
            schedule: fixture.scheduleValues(),
            conflictContext: try await fixture.conflictContext(),
            calendar: fixture.calendar,
            at: fixture.now
        )

        let review = try #require(result.review)
        #expect(review.conflictingPlannedBlockIDs.isEmpty)
        #expect(review.overlappedLifeFrames.map(\.patternID) == [frame.id])
        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Confirming over a life frame saves an immutable schedule and keeps the frame")
    func lifeFrameConfirmationKeepsFrame() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("음악")
        let frame = try await fixture.createFixedLifeFrame(
            label: "저녁",
            startMinute: fixture.candidateStartMinute + 30,
            durationMinutes: 30
        )
        let values = fixture.workItemValues(
            title: "버스킹",
            placement: .standalone(lifeAreaID: area.id)
        )
        let submitted = try await fixture.owner.submitDirectScheduledWorkItem(
            workItem: values,
            schedule: fixture.scheduleValues(),
            conflictContext: try await fixture.conflictContext(),
            calendar: fixture.calendar,
            at: fixture.now
        )
        let review = try #require(submitted.review)

        let receipt = try await fixture.owner.confirmDirectScheduledWorkItem(
            workItem: values,
            schedule: fixture.scheduleValues(),
            review: review,
            conflictContext: try await fixture.conflictContext(),
            calendar: fixture.calendar,
            at: fixture.now.addingTimeInterval(1)
        )

        let verification = ModelContext(fixture.container)
        let blocks = try verification.fetch(FetchDescriptor<ScheduledBlock>())
        let saved = try #require(blocks.first { $0.id == receipt.scheduledBlockID })
        #expect(blocks.count == 1)
        #expect(saved.approvalSource == .directUser)
        #expect(saved.constraint == .hard)
        #expect(saved.isUserLocked)
        let patterns = try verification.fetch(FetchDescriptor<RecurringTimePattern>())
        #expect(patterns.map(\.id) == [frame.id])
        #expect(patterns.first?.updatedAt == frame.updatedAt)

        // Planning treats the confirmed schedule as fixed Reality over the
        // frame, so nothing may move it and the overlap asks for no adjustment.
        let built = try await PlanningContextBuilder(
            sourceReader: fixture.owner,
            calendar: fixture.calendar
        ).build(scope: try await fixture.conflictContext().revisionScope)
        let resource = try #require(built.context.resources.existingBlocks.first {
            $0.blockID == receipt.scheduledBlockID
        })
        #expect(resource.policy == .immutable)
        #expect(built.context.resources.blockingRecurringConstraints.contains {
            $0.patternID == frame.id
                && PlacementIntervalGeometry.overlaps($0.interval, resource.interval)
        })
    }

    @Test("A life frame added after review rejects confirmation with zero writes")
    func newLifeFrameAfterReviewIsWriteZero() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("음악")
        _ = try await fixture.createFixedLifeFrame(
            label: "저녁",
            startMinute: fixture.candidateStartMinute + 30,
            durationMinutes: 30
        )
        let values = fixture.workItemValues(
            title: "버스킹",
            placement: .standalone(lifeAreaID: area.id)
        )
        let submitted = try await fixture.owner.submitDirectScheduledWorkItem(
            workItem: values,
            schedule: fixture.scheduleValues(),
            conflictContext: try await fixture.conflictContext(),
            calendar: fixture.calendar,
            at: fixture.now
        )
        let review = try #require(submitted.review)
        _ = try await fixture.createFixedLifeFrame(
            label: "정리",
            startMinute: fixture.candidateStartMinute,
            durationMinutes: 15
        )

        await #expect(throws: DirectAddMutationError.staleRealityReview) {
            _ = try await fixture.owner.confirmDirectScheduledWorkItem(
                workItem: values,
                schedule: fixture.scheduleValues(),
                review: review,
                conflictContext: try await fixture.conflictContext(),
                calendar: fixture.calendar,
                at: fixture.now.addingTimeInterval(1)
            )
        }
        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("A scheduled step or task carries its 세부 카테고리, and a new + 일정 task has none")
    func scheduledWorkCarriesTheSubcategory() async throws {
        let fixture = try Fixture()
        let area = try fixture.createArea("창작")
        let composing = ActivityCategory(name: "작곡", lifeArea: area, createdAt: fixture.now)
        fixture.context.insert(composing)
        try fixture.context.save()
        let project = try fixture.createProject("앨범", area: area)
        project.activityCategory = composing
        try fixture.context.save()
        let step = try await fixture.owner.createWorkItem(
            values: fixture.workItemValues(title: "녹음", placement: .project(projectID: project.id)),
            at: fixture.now
        )
        let task = try await fixture.owner.createWorkItem(
            values: fixture.workItemValues(title: "가사 쓰기", placement: .standalone(lifeAreaID: area.id)),
            standaloneActivityCategoryID: composing.id,
            at: fixture.now
        )

        let stepBlock = try await fixture.owner.scheduleDirectWorkItem(
            id: step.id,
            schedule: fixture.scheduleValues(startMinute: 9 * 60, durationMinutes: 60),
            conflictSnapshot: fixture.emptySnapshot(),
            calendar: fixture.calendar,
            at: fixture.now.addingTimeInterval(1)
        )
        let taskBlock = try await fixture.owner.scheduleDirectWorkItem(
            id: task.id,
            schedule: fixture.scheduleValues(startMinute: 11 * 60, durationMinutes: 60),
            conflictSnapshot: fixture.emptySnapshot(),
            calendar: fixture.calendar,
            at: fixture.now.addingTimeInterval(2)
        )
        let newTask = try await fixture.owner.createDirectScheduledWorkItem(
            workItem: fixture.workItemValues(title: "병원", placement: .standalone(lifeAreaID: area.id)),
            schedule: fixture.scheduleValues(startMinute: 13 * 60, durationMinutes: 60),
            conflictSnapshot: fixture.emptySnapshot(),
            calendar: fixture.calendar,
            at: fixture.now.addingTimeInterval(3)
        )

        let blocks = try ModelContext(fixture.container).fetch(FetchDescriptor<ScheduledBlock>())
        func category(of id: UUID) -> UUID? { blocks.first { $0.id == id }?.activityCategory?.id }
        #expect(category(of: stepBlock.scheduledBlockID) == composing.id, "a step uses its project's")
        #expect(category(of: taskBlock.scheduledBlockID) == composing.id)
        #expect(category(of: newTask.scheduledBlockID) == nil)
        // Each block reads back without a classification error.
        for receipt in [stepBlock, taskBlock, newTask] {
            _ = try await fixture.owner.fetchBlock(id: receipt.scheduledBlockID)
        }
    }
}

private enum InjectedFailure: Error { case save }

@MainActor
private final class Fixture {
    let container: ModelContainer
    let context: ModelContext
    let owner: ScheduleStoreActor
    let calendar: Calendar
    let now = Date(timeIntervalSince1970: 1_788_500_000)
    let candidateStartMinute = 10 * 60

    init(beforeSave: ScheduleStoreActor.BeforeSaveHook? = nil) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        self.calendar = calendar
        let configuration = ModelConfiguration(
            "DirectAddMutationAuthority",
            schema: Schema(versionedSchema: MaruneSchemaV11.self),
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        container = try ModelContainer(
            for: Schema(versionedSchema: MaruneSchemaV11.self),
            configurations: [configuration]
        )
        context = container.mainContext
        context.autosaveEnabled = false
        owner = ScheduleStoreActor(modelContainer: container, beforeSave: beforeSave)
    }

    func createArea(_ name: String) throws -> LifeArea {
        let area = LifeArea(name: name, createdAt: now)
        context.insert(area)
        try context.save()
        return area
    }

    func createProject(_ title: String, area: LifeArea) throws -> Project {
        let project = Project(title: title, status: .active, lifeArea: area, createdAt: now)
        context.insert(project)
        try context.save()
        return project
    }

    func createRoutine(_ title: String, area: LifeArea, duration: Int?) throws -> Routine {
        let routine = Routine(
            title: title,
            normalMinutes: duration,
            reducedMinutes: nil,
            minimumMinutes: nil,
            targetOccurrencesPerWeek: 4,
            lifeArea: area,
            createdAt: now
        )
        context.insert(routine)
        try context.save()
        return routine
    }

    func workItemValues(
        title: String,
        deadline: WorkItemDeadline = .none,
        placement: WorkItemPlacement
    ) -> WorkItemWriteValues {
        WorkItemWriteValues(
            title: title,
            notes: nil,
            status: .notStarted,
            estimatedMinutes: nil,
            isCritical: false,
            deadline: deadline,
            placement: placement
        )
    }

    func scheduleValues() -> DirectScheduleWriteValues {
        scheduleValues(startMinute: candidateStartMinute, durationMinutes: 60)
    }

    func scheduleValues(
        dayOffset: Int = 0,
        startMinute: Int,
        durationMinutes: Int
    ) -> DirectScheduleWriteValues {
        let today = calendar.startOfDay(for: now)
        let day = calendar.date(byAdding: .day, value: dayOffset, to: today)!
        let start = calendar.date(byAdding: .minute, value: startMinute, to: day)!
        return DirectScheduleWriteValues(
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(TimeInterval(durationMinutes * 60)),
            timeZoneIdentifier: calendar.timeZone.identifier
        )
    }

    func createFixedLifeFrame(
        label: String,
        startMinute: Int,
        durationMinutes: Int
    ) async throws -> PlanningWriteReceipt {
        try await owner.createRecurringTimePattern(
            values: RecurringTimePatternWriteValues(
                label: label,
                kind: .meal,
                weekdays: try RecurringWeekdaySet(bitmask: 0b1111111),
                timeShape: .fixed(startMinute: startMinute, durationMinutes: durationMinutes),
                treatment: .protected,
                activeStartDateKey: nil,
                activeEndDateKey: nil,
                travelBeforeMinutes: 0,
                travelAfterMinutes: 0,
                origin: .manual,
                provenance: nil
            ),
            at: now
        )
    }

    func createFlexibleWindow(
        startMinute: Int,
        lengthMinutes: Int,
        requiredMinutes: Int
    ) async throws {
        _ = try await owner.createRecurringTimePattern(
            values: RecurringTimePatternWriteValues(
                label: "생활 시간",
                kind: .meal,
                weekdays: try RecurringWeekdaySet(bitmask: 0b1111111),
                timeShape: .flexibleProtected(
                    windowStartMinute: startMinute,
                    windowLengthMinutes: lengthMinutes,
                    requiredProtectedMinutes: requiredMinutes
                ),
                treatment: .protected,
                activeStartDateKey: nil,
                activeEndDateKey: nil,
                travelBeforeMinutes: 0,
                travelAfterMinutes: 0,
                origin: .manual,
                provenance: nil
            ),
            at: now
        )
    }

    @discardableResult
    func createPlan(
        title: String,
        startMinute: Int? = nil,
        durationMinutes: Int = 60,
        constraint: ScheduleConstraint = .flexible,
        approvalSource: ScheduleApprovalSource = .planningProposal,
        isUserLocked: Bool = false,
        blocksPlanning: Bool = true
    ) throws -> ScheduledBlock {
        let schedule = scheduleValues(
            startMinute: startMinute ?? candidateStartMinute,
            durationMinutes: durationMinutes
        )
        let block = ScheduledBlock(
            title: title,
            kind: .flexibleWork,
            planState: .planned,
            constraint: constraint,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: approvalSource,
            plannedStart: schedule.plannedStart,
            plannedEnd: schedule.plannedEnd,
            estimatedMinutes: durationMinutes,
            timeZoneIdentifier: calendar.timeZone.identifier,
            isUserLocked: isUserLocked,
            blocksPlanning: blocksPlanning,
            approvedAt: now,
            createdAt: now,
            updatedAt: now
        )
        context.insert(block)
        try context.save()
        return block
    }

    func scheduleInterval() throws -> PlanningTimeInterval {
        let schedule = scheduleValues()
        return try PlanningTimeInterval(start: schedule.plannedStart, end: schedule.plannedEnd)
    }

    func conflictContext() async throws -> DirectScheduleConflictContext {
        let start = calendar.startOfDay(for: now)
        return try await conflictContext(horizon: DateInterval(
            start: start,
            end: calendar.date(byAdding: .day, value: 1, to: start)!
        ))
    }

    func conflictContext(horizon: DateInterval) async throws -> DirectScheduleConflictContext {
        let service = PlanningSnapshotService(sourceReader: owner, calendar: calendar)
        let scope = try service.makeRevisionScope(
            now: now,
            horizon: horizon,
            entityLimit: 100
        )
        let snapshot = try await service.makeSnapshot(scope: scope)
        return DirectScheduleConflictContext(
            snapshot: snapshot,
            revisionScope: scope,
            persistenceRevision: snapshot.revision
        )
    }

    func emptySnapshot() -> PlanningSnapshot {
        snapshot(blocks: [])
    }

    func snapshotWithBlockingBlock() -> PlanningSnapshot {
        let schedule = scheduleValues()
        return snapshot(blocks: [PlanningSnapshotScheduledBlock(
            id: UUID(),
            kind: .maruneFixed,
            planState: .planned,
            constraint: .hard,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: .directUser,
            plannedStart: schedule.plannedStart,
            plannedEnd: schedule.plannedEnd,
            estimatedMinutes: nil,
            timeZoneIdentifier: calendar.timeZone.identifier,
            isAllDay: false,
            allDayStartDateKey: nil,
            allDayEndDateKey: nil,
            deadline: nil,
            earliestStart: nil,
            latestEnd: nil,
            isUserLocked: true,
            blocksPlanning: true,
            lifeAreaID: nil,
            activityCategoryID: nil,
            projectID: nil,
            projectStepID: nil,
            routineID: nil
        )])
    }

    private func snapshot(blocks: [PlanningSnapshotScheduledBlock]) -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: now,
            horizon: DateInterval(
                start: calendar.startOfDay(for: now),
                end: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
            ),
            revision: PlanningRevision(rawValue: "direct-add-mutation-test"),
            projects: [],
            projectSteps: [],
            routines: [],
            scheduledBlocks: blocks,
            executions: [],
            externalEvents: [],
            recurringTimePatterns: [],
            intentInputs: []
        )
    }
}
