import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Schedule block time change")
@MainActor
struct ScheduleBlockTimeChangeTests {
    @Test("A directly placed task moves to a new start and length as a successor")
    func directTaskTakesNewStartAndLength() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.placeTask("지민 독주회", startMinute: 10 * 60, minutes: 24)
        #expect(ScheduleBlockTimeChangePolicy.mode(for: original, now: fixture.now) == .startAndEnd)
        let trustBefore = try fixture.trustEventCount()
        let schedule = fixture.scheduleValues(startMinute: 19 * 60 + 30, durationMinutes: 90)

        let result = try await fixture.owner.submitBlockTimeChange(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            schedule: schedule,
            conflictContext: try await fixture.conflictContext(for: schedule),
            calendar: fixture.calendar,
            at: fixture.now
        )

        guard case .saved(let successor) = result else {
            Issue.record("Expected a saved change, got \(result)")
            return
        }
        let verification = ModelContext(fixture.container)
        let blocks = try verification.fetch(FetchDescriptor<ScheduledBlock>())
        let old = try #require(blocks.first { $0.id == original.id })
        let new = try #require(blocks.first { $0.id == successor.id })
        #expect(blocks.count == 2)
        #expect(old.planState == .superseded)
        #expect(old.supersededByBlockID == new.id)
        #expect(old.plannedStart == original.plannedStart)
        #expect(new.planState == .planned)
        #expect(new.kind == .projectStepWork)
        #expect(new.approvalSource == .directUser)
        #expect(new.plannedStart == schedule.plannedStart)
        #expect(new.plannedEnd == schedule.plannedEnd)
        #expect(new.estimatedMinutes == 90)
        #expect(new.projectWorkBlock?.estimatedMinutesSnapshot == 90)
        #expect(new.projectWorkBlock?.workItem?.id == original.projectWorkBlock?.projectStepIDSnapshot)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 1)
        #expect(try fixture.trustEventCount() == trustBefore + 1)
    }

    @Test("A block that only shifts may overlap its own old time")
    func shiftOverItsOwnOldTimeSaves() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.placeTask("집중", startMinute: 10 * 60, minutes: 60)
        let schedule = fixture.scheduleValues(startMinute: 10 * 60 + 30, durationMinutes: 60)

        let result = try await fixture.owner.submitBlockTimeChange(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            schedule: schedule,
            conflictContext: try await fixture.conflictContext(for: schedule),
            calendar: fixture.calendar,
            at: fixture.now
        )

        guard case .saved(let successor) = result else {
            Issue.record("Expected a saved change, got \(result)")
            return
        }
        #expect(successor.plannedStart == schedule.plannedStart)
    }

    /// Step 2 S3: a user's change owns its length, a Routine occurrence's too. Until then this test said
    /// the occurrence kept its length and refused a new one with zero writes. One placed with + 일정 ›
    /// 기존 항목 is the user's own: it keeps its source and its lock, and its routine keeps 한 회 시간.
    @Test("A Routine occurrence placed with 기존 항목 takes a new start and length for itself alone")
    func directRoutineTakesANewLength() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.placeRoutine("스트레칭", startMinute: 10 * 60, minutes: 30)
        #expect(ScheduleBlockTimeChangePolicy.mode(for: original, now: fixture.now) == .startAndEnd)

        let longer = fixture.scheduleValues(startMinute: 12 * 60, durationMinutes: 45)
        let result = try await fixture.owner.submitBlockTimeChange(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            schedule: longer,
            conflictContext: try await fixture.conflictContext(for: longer),
            calendar: fixture.calendar,
            at: fixture.now
        )
        guard case .saved(let successor) = result else {
            Issue.record("Expected a saved change, got \(result)")
            return
        }
        #expect(try fixture.blockCount() == 2)
        #expect(try await fixture.owner.fetchBlock(id: original.id).planState == .superseded)
        #expect(successor.kind == .routineOccurrence)
        #expect(successor.plannedStart == longer.plannedStart)
        #expect(successor.plannedEnd == longer.plannedEnd)
        #expect(successor.estimatedMinutes == 45)
        #expect(successor.routineOccurrence?.plannedMinutesSnapshot == 45)
        #expect(successor.routineOccurrence?.routineIDSnapshot == original.routineOccurrence?.routineIDSnapshot)
        #expect(successor.approvalSource == .directUser)
        #expect(successor.isUserLocked)
        #expect(try fixture.routineMinutes("스트레칭") == 30)
    }

    /// Step 2 S3: until then this test said a Marune plan keeps its length (`lengthMustStay`, zero
    /// writes). Its plan block was a placed task marked as a proposal, which kept the hard constraint
    /// and the lock of a placed one; it is now a plan block as an applied proposal leaves it.
    @Test("A Marune plan takes a new length, and its work block's minutes follow")
    func planningProposalTakesANewLength() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.planTask("계획된 작업", startMinute: 10 * 60, minutes: 60)
        #expect(ScheduleBlockTimeChangePolicy.mode(for: original, now: fixture.now) == .startAndEnd)

        let longer = fixture.scheduleValues(startMinute: 15 * 60, durationMinutes: 90)
        let result = try await fixture.owner.submitBlockTimeChange(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            schedule: longer,
            conflictContext: try await fixture.conflictContext(for: longer),
            calendar: fixture.calendar,
            at: fixture.now
        )
        guard case .saved(let successor) = result else {
            Issue.record("Expected a saved change, got \(result)")
            return
        }
        #expect(try fixture.blockCount() == 2)
        #expect(successor.kind == .projectStepWork)
        #expect(successor.approvalSource == .planningProposal)
        #expect(successor.isUserLocked)
        #expect(successor.plannedStart == longer.plannedStart)
        #expect(successor.plannedEnd == longer.plannedEnd)
        #expect(successor.estimatedMinutes == 90)
        #expect(successor.projectWorkBlock?.allocatedMinutesSnapshot == 90)
        #expect(successor.projectWorkBlock?.projectStepIDSnapshot
            == original.projectWorkBlock?.projectStepIDSnapshot)
        // The task's own 예상 시간 stays (2026-11-11).
        #expect(try fixture.taskEstimate("계획된 작업") == 60)
    }

    // MARK: - Pinned blocks (step 2 S3, rule 8)

    @Test("A moved routine occurrence stays a routine and is pinned")
    func movedRoutineOccurrenceIsPinned() async throws {
        let fixture = try TimeChangeFixture()
        let routine = try fixture.routine("스트레칭", minutes: 30)
        let original = try await fixture.planOccurrence(of: routine, startMinute: 10 * 60, minutes: 30)
        #expect(!original.isUserLocked)
        let trustBefore = try fixture.trustEventCount()

        let moved = fixture.scheduleValues(startMinute: 13 * 60, durationMinutes: 30)
        let result = try await fixture.owner.submitBlockTimeChange(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            schedule: moved,
            conflictContext: try await fixture.conflictContext(for: moved),
            calendar: fixture.calendar,
            at: fixture.now
        )
        guard case .saved(let successor) = result else {
            Issue.record("Expected a saved change, got \(result)")
            return
        }
        #expect(successor.kind == .routineOccurrence)
        #expect(successor.routineOccurrence?.routineIDSnapshot == routine.id)
        #expect(successor.routineOccurrence?.plannedMinutesSnapshot == 30)
        #expect(successor.approvalSource == .planningProposal)
        #expect(successor.constraint == .flexible)
        #expect(successor.isUserLocked)
        #expect(ScheduleCalendarBlockPresentation(block: successor, execution: nil).category == .routine)
        #expect(try fixture.trustEventCount() == trustBefore + 1)
    }

    @Test("A moved task piece stays a task, not an 일정, and is pinned")
    func movedTaskPieceIsPinned() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.planTask("자료 조사", startMinute: 10 * 60, minutes: 60)
        #expect(ScheduleCalendarBlockPresentation(block: original, execution: nil).category == .standaloneTask)

        let moved = fixture.scheduleValues(startMinute: 13 * 60, durationMinutes: 60)
        let result = try await fixture.owner.submitBlockTimeChange(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            schedule: moved,
            conflictContext: try await fixture.conflictContext(for: moved),
            calendar: fixture.calendar,
            at: fixture.now
        )
        guard case .saved(let successor) = result else {
            Issue.record("Expected a saved change, got \(result)")
            return
        }
        #expect(successor.kind == .projectStepWork)
        #expect(successor.approvalSource == .planningProposal)
        #expect(successor.constraint == .flexible)
        #expect(successor.isUserLocked)
        #expect(successor.projectWorkBlock?.projectStepIDSnapshot
            == original.projectWorkBlock?.projectStepIDSnapshot)
        #expect(successor.projectWorkBlock?.allocatedMinutesSnapshot == 60)
        #expect(ScheduleCalendarBlockPresentation(block: successor, execution: nil).category == .standaloneTask)
    }

    @Test("A moved 일정 stays an 일정 and offers no release")
    func movedScheduleEntryStaysAScheduleEntry() async throws {
        let fixture = try TimeChangeFixture()
        // A block placed with + 일정 › 기존 항목 is the user's own too. It comes first: its routine is
        // written in the fixture's context, whose stale 카테고리 would cut a later block's link to it.
        let routine = try await fixture.placeRoutine("스트레칭", startMinute: 16 * 60, minutes: 30)
        let entry = try await fixture.scheduleEntry("병원 진료", startMinute: 10 * 60, minutes: 60)
        let moved = fixture.scheduleValues(startMinute: 13 * 60, durationMinutes: 90)
        let result = try await fixture.owner.submitBlockTimeChange(
            id: entry.id,
            expectedUpdatedAt: entry.updatedAt,
            schedule: moved,
            conflictContext: try await fixture.conflictContext(for: moved),
            calendar: fixture.calendar,
            at: fixture.now
        )
        guard case .saved(let successor) = result else {
            Issue.record("Expected a saved change, got \(result)")
            return
        }
        #expect(successor.kind == .projectStepWork)
        #expect(successor.approvalSource == .directUser)
        #expect(successor.constraint == .hard)
        #expect(successor.isUserLocked)
        #expect(successor.projectWorkBlock?.allocatedMinutesSnapshot == 90)
        #expect(ScheduleCalendarBlockPresentation(block: successor, execution: nil).category == .fixedEvent)
        #expect(!successor.isPinnedPlan)
        #expect(!routine.isPinnedPlan)
        let trustBefore = try fixture.trustEventCount()
        for block in [successor, routine] {
            await #expect(throws: ScheduleBlockTimeChangeError.notChangeable) {
                try await fixture.owner.releasePinnedBlock(
                    id: block.id,
                    expectedUpdatedAt: block.updatedAt,
                    at: fixture.now
                )
            }
            let stored = try await fixture.owner.fetchBlock(id: block.id)
            #expect(stored == block)
        }
        #expect(try fixture.trustEventCount() == trustBefore)
    }

    @Test("A routine occurrence's length changes for it alone, and the routine's 한 회 시간 stays")
    func anOccurrenceLengthChangesForItAlone() async throws {
        let fixture = try TimeChangeFixture()
        let routine = try fixture.routine("스트레칭", minutes: 30)
        let first = try await fixture.planOccurrence(of: routine, startMinute: 10 * 60, minutes: 30)
        let second = try await fixture.planOccurrence(of: routine, startMinute: 16 * 60, minutes: 30)

        let longer = fixture.scheduleValues(startMinute: 11 * 60, durationMinutes: 45)
        let result = try await fixture.owner.submitBlockTimeChange(
            id: first.id,
            expectedUpdatedAt: first.updatedAt,
            schedule: longer,
            conflictContext: try await fixture.conflictContext(for: longer),
            calendar: fixture.calendar,
            at: fixture.now
        )
        guard case .saved(let successor) = result else {
            Issue.record("Expected a saved change, got \(result)")
            return
        }
        #expect(successor.plannedEnd == longer.plannedEnd)
        #expect(successor.estimatedMinutes == 45)
        #expect(successor.routineOccurrence?.plannedMinutesSnapshot == 45)
        #expect(successor.isUserLocked)
        #expect(try await fixture.owner.fetchBlock(id: second.id) == second)
        #expect(try fixture.routineMinutes("스트레칭") == 30)
    }

    @Test("An overlap with an adjustable plan needs a review, then saves without moving the plan")
    func adjustablePlanOverlapNeedsReview() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.placeTask("지민 독주회", startMinute: 10 * 60, minutes: 60)
        let plan = try fixture.createPlan(title: "집중 계획", startMinute: 15 * 60, minutes: 60)
        let schedule = fixture.scheduleValues(startMinute: 15 * 60, durationMinutes: 60)

        let result = try await fixture.owner.submitBlockTimeChange(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            schedule: schedule,
            conflictContext: try await fixture.conflictContext(for: schedule),
            calendar: fixture.calendar,
            at: fixture.now
        )
        guard case .review(let review) = result else {
            Issue.record("Expected a review, got \(result)")
            return
        }
        #expect(review.conflictingPlannedBlockIDs == [plan.id])
        #expect(try fixture.blockCount() == 2)
        #expect(try await fixture.owner.fetchBlock(id: original.id).planState == .planned)

        let successor = try await fixture.owner.confirmBlockTimeChange(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            schedule: schedule,
            review: review,
            conflictContext: try await fixture.conflictContext(scope: review.revisionScope),
            calendar: fixture.calendar,
            at: fixture.now.addingTimeInterval(1)
        )

        #expect(successor.plannedStart == schedule.plannedStart)
        let untouched = try await fixture.owner.fetchBlock(id: plan.id)
        #expect(untouched.planState == .planned)
        #expect(untouched.plannedStart == plan.plannedStart)
        #expect(try fixture.blockCount() == 3)
    }

    @Test("Fixed reality blocks a time change with zero writes")
    func fixedRealityBlocksTheChange() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.placeTask("지민 독주회", startMinute: 10 * 60, minutes: 60)
        _ = try await fixture.placeTask("병원 진료", startMinute: 15 * 60, minutes: 60)
        let schedule = fixture.scheduleValues(startMinute: 15 * 60 + 30, durationMinutes: 60)

        await #expect(throws: DirectAddMutationError.scheduleConflict(.exactReality)) {
            try await fixture.owner.submitBlockTimeChange(
                id: original.id,
                expectedUpdatedAt: original.updatedAt,
                schedule: schedule,
                conflictContext: try await fixture.conflictContext(for: schedule),
                calendar: fixture.calendar,
                at: fixture.now
            )
        }
        #expect(try fixture.blockCount() == 2)
        #expect(try await fixture.owner.fetchBlock(id: original.id).planState == .planned)
    }

    @Test("A stale detail cannot change the time")
    func staleDetailIsRejected() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.placeTask("지민 독주회", startMinute: 10 * 60, minutes: 60)
        let schedule = fixture.scheduleValues(startMinute: 13 * 60, durationMinutes: 60)

        await #expect(throws: ScheduleServiceError.staleScheduleBlock(original.id)) {
            try await fixture.owner.submitBlockTimeChange(
                id: original.id,
                expectedUpdatedAt: original.updatedAt.addingTimeInterval(-1),
                schedule: schedule,
                conflictContext: try await fixture.conflictContext(for: schedule),
                calendar: fixture.calendar,
                at: fixture.now
            )
        }
        #expect(try fixture.blockCount() == 1)
    }

    @Test("A time before now is refused")
    func timeBeforeNowIsRefused() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.placeTask("지민 독주회", startMinute: 10 * 60, minutes: 60)
        let schedule = fixture.scheduleValues(startMinute: 9 * 60, durationMinutes: 60)
        let later = schedule.plannedStart.addingTimeInterval(60)

        await #expect(throws: ScheduleBlockTimeChangeError.startsBeforeNow) {
            try await fixture.owner.submitBlockTimeChange(
                id: original.id,
                expectedUpdatedAt: original.updatedAt,
                schedule: schedule,
                conflictContext: try await fixture.conflictContext(for: schedule, now: later),
                calendar: fixture.calendar,
                at: later
            )
        }
        #expect(try fixture.blockCount() == 1)
    }

    /// Step 1 S12: the editor's wheels pick quarter hours, and a stored time off them stays as it is.
    @Test("A stored 13:08 block still opens and saves unchanged")
    func anOffQuarterTimeOpensAndSavesUnchanged() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.placeTask("소개 글 교정", startMinute: 13 * 60 + 8, minutes: 24)

        // The editor opens on 13:08–13:32 as stored, and its wheels keep 08 and 32 as choices.
        let opened = ScheduleBlockTimeDraft(original, calendar: fixture.calendar)
        #expect(opened.startMinute == 13 * 60 + 8)
        #expect(opened.endMinute == 13 * 60 + 32)
        #expect(try opened.schedule(.startAndEnd, of: original, calendar: fixture.calendar) == DirectScheduleWriteValues(
            plannedStart: original.plannedStart,
            plannedEnd: original.plannedEnd,
            timeZoneIdentifier: fixture.calendar.timeZone.identifier
        ))
        #expect(QuarterHourChoices.minutes(keeping: [opened.startMinute % 60]) == [0, 8, 15, 30, 45])
        #expect(QuarterHourChoices.minutes(keeping: [opened.endMinute % 60]) == [0, 15, 30, 32, 45])

        // Moved to the next day only, it keeps 13:08–13:32, and the store saves it so.
        var moved = opened
        moved.day = try #require(fixture.calendar.date(byAdding: .day, value: 1, to: original.plannedStart))
        let schedule = try moved.schedule(.startAndEnd, of: original, calendar: fixture.calendar)
        #expect(schedule.plannedStart == original.plannedStart.addingTimeInterval(86_400))
        #expect(schedule.plannedEnd == original.plannedEnd.addingTimeInterval(86_400))
        let result = try await fixture.owner.submitBlockTimeChange(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            schedule: schedule,
            conflictContext: try await fixture.conflictContext(for: schedule),
            calendar: fixture.calendar,
            at: fixture.now
        )
        guard case .saved(let successor) = result else {
            Issue.record("Expected a saved change, got \(result)")
            return
        }
        #expect(successor.plannedStart == schedule.plannedStart)
        #expect(successor.plannedEnd == schedule.plannedEnd)
    }

    @Test("Started and cancelled blocks keep a read-only time")
    func startedAndCancelledBlocksAreReadOnly() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.placeTask("지민 독주회", startMinute: 10 * 60, minutes: 60)

        #expect(ScheduleBlockTimeChangePolicy.mode(for: original, now: original.plannedStart) == nil)

        let cancelled = try await fixture.owner.cancelBlock(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            at: fixture.now
        )
        #expect(ScheduleBlockTimeChangePolicy.mode(for: cancelled, now: fixture.now) == nil)
        let schedule = fixture.scheduleValues(startMinute: 13 * 60, durationMinutes: 60)
        await #expect(throws: ScheduleBlockTimeChangeError.notChangeable) {
            try await fixture.owner.submitBlockTimeChange(
                id: cancelled.id,
                expectedUpdatedAt: cancelled.updatedAt,
                schedule: schedule,
                conflictContext: try await fixture.conflictContext(for: schedule),
                calendar: fixture.calendar,
                at: fixture.now
            )
        }
    }

    // MARK: - The end follows the start (2026-12-03)

    @Test("Moving the start in the time editor moves the end as much, and the end alone changes the length")
    func theEditorsEndFollowsItsStart() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.placeTask("소개 글 교정", startMinute: 13 * 60 + 8, minutes: 24)
        var draft = ScheduleBlockTimeDraft(original, calendar: fixture.calendar)

        draft.moveStart(to: 14 * 60 + 8)
        #expect(draft.startMinute == 14 * 60 + 8)
        #expect(draft.endMinute == 14 * 60 + 32)

        // The end alone: the start stays, and the next move keeps the new 40 minutes.
        draft.endMinute = 14 * 60 + 48
        #expect(draft.startMinute == 14 * 60 + 8)
        draft.moveStart(to: 9 * 60 + 15)
        #expect(draft.endMinute == 9 * 60 + 55)

        // To a start whose end is past midnight, and back.
        draft.moveStart(to: 23 * 60 + 45)
        #expect(draft.endMinute == 25)
        let late = try draft.schedule(.startAndEnd, of: original, calendar: fixture.calendar)
        #expect(fixture.calendar.isDate(late.plannedStart, inSameDayAs: original.plannedStart))
        #expect(late.plannedEnd.timeIntervalSince(late.plannedStart) == 40 * 60)
        draft.moveStart(to: 0)
        #expect(draft.startMinute == 0)
        #expect(draft.endMinute == 40)
        let early = try draft.schedule(.startAndEnd, of: original, calendar: fixture.calendar)
        #expect(early.plannedEnd.timeIntervalSince(early.plannedStart) == 40 * 60)
    }

    // MARK: - A move on the calendar (2026-12-03)

    @Test("A calendar move may stand over a fixed 일정 and over a plan, and leaves both as they are")
    func aCalendarMoveMayStandOverBlocks() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.planTask("자료 조사", startMinute: 10 * 60, minutes: 60)
        let plan = try fixture.createPlan(title: "집중 계획", startMinute: 15 * 60 + 30, minutes: 60)
        let planBefore = try await fixture.owner.fetchBlock(id: plan.id)
        let entry = try await fixture.scheduleEntry("병원 진료", startMinute: 15 * 60, minutes: 30)
        let trustBefore = try fixture.trustEventCount()

        let moved = fixture.scheduleValues(startMinute: 15 * 60, durationMinutes: 60)
        guard case .saved(let successor) = try await fixture.submit(original, to: moved, .allow) else {
            Issue.record("Expected a saved move")
            return
        }
        #expect(successor.plannedStart == moved.plannedStart)
        #expect(successor.plannedEnd == moved.plannedEnd)
        #expect(successor.isPinnedPlan)
        #expect(try await fixture.owner.fetchBlock(id: original.id).supersededByBlockID == successor.id)
        #expect(try await fixture.owner.fetchBlock(id: entry.id) == entry)
        #expect(try await fixture.owner.fetchBlock(id: plan.id) == planBefore)
        #expect(try fixture.blockCount() == 4)
        #expect(try fixture.trustEventCount() == trustBefore + 1)
    }

    @Test("A calendar move of an 일정 may stand over another one, and it stays the user's own")
    func aCalendarMoveOfAScheduleEntryMayStandOverAnother() async throws {
        let fixture = try TimeChangeFixture()
        let entry = try await fixture.scheduleEntry("지민 독주회", startMinute: 10 * 60, minutes: 60)
        let other = try await fixture.scheduleEntry("병원 진료", startMinute: 15 * 60, minutes: 60)

        let moved = fixture.scheduleValues(startMinute: 15 * 60 + 15, durationMinutes: 60)
        guard case .saved(let successor) = try await fixture.submit(entry, to: moved, .allow) else {
            Issue.record("Expected a saved move")
            return
        }
        #expect(successor.plannedStart == moved.plannedStart)
        #expect(successor.approvalSource == .directUser)
        #expect(successor.isUserLocked)
        #expect(!successor.isPinnedPlan)
        #expect(try await fixture.owner.fetchBlock(id: other.id) == other)
    }

    @Test("A calendar move over a 보호 일정 asks and names it alone, and the confirmation checks by the same rule")
    func aCalendarMoveOverALifeFrameAsks() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.planTask("자료 조사", startMinute: 10 * 60, minutes: 60)
        let plan = try fixture.createPlan(title: "집중 계획", startMinute: 15 * 60, minutes: 30)
        let planBefore = try await fixture.owner.fetchBlock(id: plan.id)
        let entry = try await fixture.scheduleEntry("병원 진료", startMinute: 15 * 60 + 30, minutes: 60)
        let frame = try await fixture.lifeFrame("산책", startMinute: 15 * 60 + 45, minutes: 30)
        let moved = fixture.scheduleValues(startMinute: 15 * 60, durationMinutes: 60)

        guard case .review(let review) = try await fixture.submit(original, to: moved, .allow) else {
            Issue.record("Expected a review")
            return
        }
        #expect(review.conflictingPlannedBlockIDs.isEmpty)
        #expect(review.overlappedLifeFrames.map(\.patternID) == [frame])
        #expect(try fixture.blockCount() == 3)

        // A typed time is refused over the 일정, so a confirmation by that rule is too.
        await #expect(throws: DirectAddMutationError.scheduleConflict(.exactReality)) {
            try await fixture.confirm(original, to: moved, review, .ask)
        }
        #expect(try fixture.blockCount() == 3)

        let successor = try await fixture.confirm(original, to: moved, review, .allow)
        #expect(successor.plannedStart == moved.plannedStart)
        #expect(successor.isPinnedPlan)
        #expect(try await fixture.owner.fetchBlock(id: entry.id) == entry)
        #expect(try await fixture.owner.fetchBlock(id: plan.id) == planBefore)
        #expect(try fixture.blockCount() == 4)
    }

    @Test("A 보호 일정 added after the question refuses the confirmation of a calendar move")
    func aLifeFrameAddedAfterTheQuestionRefusesTheMove() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.planTask("자료 조사", startMinute: 10 * 60, minutes: 60)
        _ = try await fixture.lifeFrame("산책", startMinute: 15 * 60 + 30, minutes: 30)
        let moved = fixture.scheduleValues(startMinute: 15 * 60, durationMinutes: 60)
        guard case .review(let review) = try await fixture.submit(original, to: moved, .allow) else {
            Issue.record("Expected a review")
            return
        }
        _ = try await fixture.lifeFrame("정리", startMinute: 15 * 60, minutes: 15)

        await #expect(throws: DirectAddMutationError.staleRealityReview) {
            try await fixture.confirm(original, to: moved, review, .allow)
        }
        #expect(try fixture.blockCount() == 1)
        #expect(try await fixture.owner.fetchBlock(id: original.id) == original)
    }

    @Test("A calendar move that leaves a 유동 보호 일정 without its free time is refused")
    func aCalendarMoveLeavesAFlexibleLifeFrameItsTime() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.planTask("자료 조사", startMinute: 10 * 60, minutes: 60)
        _ = try await fixture.scheduleEntry("저녁 약속", startMinute: 18 * 60, minutes: 60)
        // 18:00–20:00 keeps an hour free, and 저녁 약속 leaves 19:00–20:00.
        try await fixture.flexibleLifeFrame("저녁", startMinute: 18 * 60, windowMinutes: 120, requiredMinutes: 60)

        let short = fixture.scheduleValues(startMinute: 18 * 60 + 30, durationMinutes: 60)
        await #expect(throws: DirectAddMutationError.scheduleConflict(.flexibleProtectedTime)) {
            try await fixture.submit(original, to: short, .allow)
        }
        #expect(try fixture.blockCount() == 2)
        #expect(try await fixture.owner.fetchBlock(id: original.id) == original)

        // Over 저녁 약속 itself, the hour after it stays free.
        let over = fixture.scheduleValues(startMinute: 18 * 60, durationMinutes: 60)
        guard case .saved(let successor) = try await fixture.submit(original, to: over, .allow) else {
            Issue.record("Expected a saved move")
            return
        }
        #expect(successor.plannedStart == over.plannedStart)
    }

    @Test("A calendar move keeps every other refusal of a time change")
    func aCalendarMoveKeepsTheOtherRefusals() async throws {
        let fixture = try TimeChangeFixture()
        let imported = try await fixture.importedEvent("팀 회의", startMinute: 12 * 60, minutes: 60)
        let memo = try await fixture.memo("제주 여행")
        let plan = try await fixture.planTask("자료 조사", startMinute: 10 * 60, minutes: 60)
        let recorded = try await fixture.planTask("발표 연습", startMinute: 11 * 60, minutes: 30)
        _ = try await fixture.owner.startTimer(
            blockID: recorded.id,
            expectedBlockUpdatedAt: recorded.updatedAt,
            deviceID: "test",
            at: fixture.now
        )
        let blocks = try fixture.blockCount()
        let later = fixture.scheduleValues(startMinute: 14 * 60, durationMinutes: 60)

        for block in [imported, memo, recorded] {
            await #expect(throws: ScheduleBlockTimeChangeError.notChangeable, "\(block.title)") {
                try await fixture.submit(block, to: later, .allow)
            }
        }
        await #expect(throws: ScheduleBlockTimeChangeError.notChangeable, "A started block") {
            try await fixture.submit(plan, to: later, .allow, at: plan.plannedStart)
        }
        await #expect(throws: ScheduleBlockTimeChangeError.startsBeforeNow) {
            try await fixture.submit(
                plan,
                to: fixture.scheduleValues(startMinute: 5 * 60, durationMinutes: 60),
                .allow
            )
        }
        #expect(try fixture.blockCount() == blocks)
        #expect(try await fixture.owner.fetchBlock(id: plan.id) == plan)
    }

    @Test("The handler carries the rule, names the 보호 일정 alone, and hands back the block it moved")
    func theHandlerCarriesTheRule() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.planTask("자료 조사", startMinute: 10 * 60, minutes: 60)
        _ = try await fixture.scheduleEntry("병원 진료", startMinute: 15 * 60, minutes: 60)
        _ = try await fixture.lifeFrame("산책", startMinute: 19 * 60, minutes: 30)
        let handler = fixture.handler()

        // A request says nothing of the rule, and the 일정 refuses the time as before.
        var request = ScheduleBlockTimeChangeRequest(
            blockID: original.id,
            expectedUpdatedAt: original.updatedAt,
            schedule: fixture.scheduleValues(startMinute: 15 * 60, durationMinutes: 60)
        )
        await #expect(throws: DirectAddMutationError.scheduleConflict(.exactReality)) {
            try await handler.submit(request)
        }

        request.overlapRule = .allow
        guard case .saved(let moved) = try await handler.submit(request) else {
            Issue.record("Expected a saved move")
            return
        }
        #expect(moved.plannedStart == request.schedule.plannedStart)
        #expect(try await fixture.owner.fetchBlock(id: moved.id) == moved)

        let ontoFrame = ScheduleBlockTimeChangeRequest(
            blockID: moved.id,
            expectedUpdatedAt: moved.updatedAt,
            schedule: fixture.scheduleValues(startMinute: 19 * 60, durationMinutes: 60),
            overlapRule: .allow
        )
        guard case .review(let review) = try await handler.submit(ontoFrame) else {
            Issue.record("Expected a review")
            return
        }
        #expect(review.conflictingPlanTitles.isEmpty)
        #expect(review.lifeFrameTitles.count == 1)
        #expect(review.lifeFrameTitles.first?.hasPrefix("산책") == true)
        let confirmed = try await handler.confirm(ontoFrame, review)
        #expect(confirmed.plannedStart == ontoFrame.schedule.plannedStart)
        #expect(try await fixture.owner.fetchBlock(id: moved.id).supersededByBlockID == confirmed.id)

        // The block handed back is what an undo takes, after a confirmation too.
        let restored = try await handler.undo(ScheduleBlockTimeChangeUndo(
            blockID: confirmed.id,
            expectedUpdatedAt: confirmed.updatedAt,
            original: DateInterval(start: moved.plannedStart, end: moved.plannedEnd),
            wasPinned: moved.isPinnedPlan
        ))
        #expect(restored.plannedStart == moved.plannedStart)
        #expect(restored.isPinnedPlan)
    }

    @Test("A handler made without a store puts nothing back")
    func aHandlerWithoutAStorePutsNothingBack() async throws {
        let fixture = try TimeChangeFixture()
        let block = try await fixture.planTask("자료 조사", startMinute: 10 * 60, minutes: 60)
        let handler = ScheduleBlockTimeChangeHandler(submit: { _ in .saved(block) }, confirm: { _, _ in block })
        await #expect(throws: ScheduleBlockTimeChangeError.notChangeable) {
            try await handler.undo(ScheduleBlockTimeChangeUndo(
                blockID: block.id,
                expectedUpdatedAt: block.updatedAt,
                original: DateInterval(start: block.plannedStart, end: block.plannedEnd),
                wasPinned: false
            ))
        }
    }

    // MARK: - A project slot's block (U1, 2026-12-05)

    @Test("A project slot's block, with no task, moves as a pinned successor that is still the project's slot, then goes back and lets go")
    func aProjectSlotMoves() async throws {
        let fixture = try TimeChangeFixture()
        let (slot, projectID) = try await fixture.planProjectSlot("졸업", startMinute: 10 * 60, minutes: 90)
        let trustBefore = try fixture.trustEventCount()

        let moved = try await fixture.move(slot, startMinute: 14 * 60, minutes: 60)

        #expect(moved.kind == .projectStepWork)
        #expect(moved.isPinnedPlan)
        #expect(moved.plannedStart == fixture.scheduleValues(startMinute: 14 * 60, durationMinutes: 60).plannedStart)
        #expect(moved.estimatedMinutes == 60)
        #expect(moved.projectWorkBlock?.projectIDSnapshot == projectID)
        #expect(moved.projectWorkBlock?.projectStepIDSnapshot == nil)
        #expect(moved.projectWorkBlock?.projectTitleSnapshot == "졸업")
        #expect(moved.projectWorkBlock?.stepTitleSnapshot == "")
        #expect(moved.projectWorkBlock?.allocatedMinutesSnapshot == 60)
        // The stamp key goes with it, as a routine occurrence's does.
        #expect(try fixture.generationKey(of: moved.id) == "usual:졸업:test")
        // One change-log event, which names the move by its block, as any plan's of no task.
        #expect(try fixture.trustEventCount() == trustBefore + 1)
        let page = try await fixture.owner.fetchPlanningTrustEvents(limit: 1)
        guard case .valid(.manualSchedule(let payload)) = page.events.first?.decoded else {
            Issue.record("Expected a manual schedule event")
            return
        }
        let source = PlanningTrustSourceIdentity(kind: .scheduledBlock, id: slot.id)
        #expect(payload.mutations.map(\.source) == [source])
        #expect(try await fixture.owner.fetchPlanningTrustSourceTitles([source]) == [source: "졸업"])

        let restored = try await fixture.undo(moved, to: slot)
        #expect(restored.plannedStart == slot.plannedStart)
        #expect(restored.plannedEnd == slot.plannedEnd)
        #expect(!restored.isUserLocked)
        #expect(restored.projectWorkBlock?.projectIDSnapshot == projectID)
        #expect(restored.projectWorkBlock?.projectStepIDSnapshot == nil)
        #expect(restored.projectWorkBlock?.allocatedMinutesSnapshot == 90)

        let pinned = try await fixture.move(restored, startMinute: 16 * 60, minutes: 90)
        let released = try await fixture.owner.releasePinnedBlock(
            id: pinned.id, expectedUpdatedAt: pinned.updatedAt, at: fixture.now
        )
        #expect(!released.isPinnedPlan)
        #expect(released.plannedStart == pinned.plannedStart)
        #expect(released.projectWorkBlock?.projectIDSnapshot == projectID)
        #expect(released.projectWorkBlock?.projectStepIDSnapshot == nil)
    }

    @Test("The block of a task deleted since is still refused a time change and an undo, as before")
    func aDeletedTasksBlockIsStillRefused() async throws {
        let fixture = try TimeChangeFixture()
        let (orphan, taskID) = try await fixture.planDeletedTaskBlock("지운 할 일", startMinute: 10 * 60, minutes: 60)
        let moved = fixture.scheduleValues(startMinute: 14 * 60, durationMinutes: 60)
        await #expect(throws: ScheduleServiceError.projectWorkItemIsCorrupted(taskID)) {
            _ = try await fixture.submit(orphan, to: moved, .allow)
        }
        await #expect(throws: ScheduleServiceError.projectWorkItemIsCorrupted(taskID)) {
            _ = try await fixture.owner.undoBlockTimeChange(
                id: orphan.id, expectedUpdatedAt: orphan.updatedAt,
                original: DateInterval(start: moved.plannedStart, end: moved.plannedEnd), wasPinned: false,
                at: fixture.now
            )
        }
        #expect(try fixture.blockCount() == 1)
    }

    @Test("A slot of the usual week is no 보호 일정: a move over one asks nothing")
    func aMoveOverASlotAsksNothing() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.planTask("자료 조사", startMinute: 10 * 60, minutes: 60)
        _ = try await fixture.owner.createRecurringTimePattern(
            values: RecurringTimePatternWriteValues(
                label: "완충", kind: .custom, weekdays: try RecurringWeekdaySet(bitmask: 0b1111111),
                timeShape: .fixed(startMinute: 15 * 60, durationMinutes: 60), treatment: .usualBuffer,
                activeStartDateKey: nil, activeEndDateKey: nil, travelBeforeMinutes: 0, travelAfterMinutes: 0,
                origin: .manual, provenance: nil
            ),
            at: fixture.now
        )
        let moved = fixture.scheduleValues(startMinute: 15 * 60, durationMinutes: 60)
        guard case .saved(let successor) = try await fixture.submit(original, to: moved, .ask) else {
            Issue.record("A slot of the usual week must not be asked about")
            return
        }
        #expect(successor.plannedStart == moved.plannedStart)
    }

    // MARK: - Undo of a move on the calendar (2026-12-03)

    @Test("An undo puts a moved plan back at its time and length, unpinned, and touches nothing else")
    func anUndoPutsAPlanBack() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.planTask("자료 조사", startMinute: 10 * 60, minutes: 60)
        let plan = try fixture.createPlan(title: "집중 계획", startMinute: 10 * 60 + 30, minutes: 60)
        let planBefore = try await fixture.owner.fetchBlock(id: plan.id)
        let entry = try await fixture.scheduleEntry("병원 진료", startMinute: 15 * 60, minutes: 60)
        let moved = try await fixture.move(original, startMinute: 15 * 60, minutes: 90)
        #expect(moved.isPinnedPlan)
        let trustBefore = try fixture.trustEventCount()

        let restored = try await fixture.undo(moved, to: original)

        #expect(restored.plannedStart == original.plannedStart)
        #expect(restored.plannedEnd == original.plannedEnd)
        #expect(restored.estimatedMinutes == 60)
        #expect(restored.projectWorkBlock?.allocatedMinutesSnapshot == 60)
        #expect(restored.projectWorkBlock?.projectStepIDSnapshot == original.projectWorkBlock?.projectStepIDSnapshot)
        #expect(restored.kind == .projectStepWork)
        #expect(restored.approvalSource == .planningProposal)
        #expect(restored.constraint == .flexible)
        #expect(!restored.isUserLocked)
        #expect(restored.blocksPlanning)
        // The history reads original, then the move, then the block put back, one Trust event each.
        #expect(try await fixture.owner.fetchBlock(id: original.id).supersededByBlockID == moved.id)
        let left = try await fixture.owner.fetchBlock(id: moved.id)
        #expect(left.planState == .superseded)
        #expect(left.supersededByBlockID == restored.id)
        #expect(left.plannedStart == moved.plannedStart)
        #expect(try fixture.trustEventCount() == trustBefore + 1)
        #expect(try fixture.blockCount() == 5)
        #expect(try await fixture.owner.fetchBlock(id: entry.id) == entry)
        #expect(try await fixture.owner.fetchBlock(id: plan.id) == planBefore)
        #expect(try fixture.taskEstimate("자료 조사") == 60)
    }

    @Test("An undo leaves a plan that was pinned before the move pinned")
    func anUndoKeepsAPinnedPlanPinned() async throws {
        let fixture = try TimeChangeFixture()
        let planned = try await fixture.planTask("자료 조사", startMinute: 10 * 60, minutes: 60)
        let pinned = try await fixture.move(planned, startMinute: 13 * 60, minutes: 60)
        let moved = try await fixture.move(pinned, startMinute: 16 * 60, minutes: 60)

        let restored = try await fixture.undo(moved, to: pinned)

        #expect(restored.plannedStart == pinned.plannedStart)
        #expect(restored.isPinnedPlan)
    }

    @Test("An undo of a moved 일정 leaves it the user's own, locked as before")
    func anUndoLeavesAScheduleEntryTheUsersOwn() async throws {
        let fixture = try TimeChangeFixture()
        let entry = try await fixture.scheduleEntry("병원 진료", startMinute: 10 * 60, minutes: 60)
        let moved = try await fixture.move(entry, startMinute: 13 * 60, minutes: 90)

        // An 일정 is no pinned plan, so the undo is told it was not pinned.
        #expect(!entry.isPinnedPlan)
        let restored = try await fixture.undo(moved, to: entry)

        #expect(restored.plannedStart == entry.plannedStart)
        #expect(restored.plannedEnd == entry.plannedEnd)
        #expect(restored.approvalSource == .directUser)
        #expect(restored.constraint == .hard)
        #expect(restored.isUserLocked)
        #expect(!restored.isPinnedPlan)
    }

    @Test("An undo of a moved routine occurrence gives it its length back, unpinned")
    func anUndoPutsARoutineOccurrenceBack() async throws {
        let fixture = try TimeChangeFixture()
        let routine = try fixture.routine("스트레칭", minutes: 30)
        let original = try await fixture.planOccurrence(of: routine, startMinute: 10 * 60, minutes: 30)
        let moved = try await fixture.move(original, startMinute: 13 * 60, minutes: 45)

        let restored = try await fixture.undo(moved, to: original)

        #expect(restored.kind == .routineOccurrence)
        #expect(restored.plannedStart == original.plannedStart)
        #expect(restored.plannedEnd == original.plannedEnd)
        #expect(restored.routineOccurrence?.routineIDSnapshot == routine.id)
        #expect(restored.routineOccurrence?.plannedMinutesSnapshot == 30)
        #expect(!restored.isUserLocked)
        #expect(try fixture.routineMinutes("스트레칭") == 30)
    }

    @Test("An undo works when the old start has passed by then, and when the new one has")
    func anUndoWorksAfterAStartHasPassed() async throws {
        let fixture = try TimeChangeFixture()
        let first = try await fixture.planTask("자료 조사", startMinute: 10 * 60, minutes: 60)
        let second = try await fixture.planTask("발표 연습", startMinute: 16 * 60, minutes: 60)
        let dragged = first.plannedStart.addingTimeInterval(-60)
        let undone = first.plannedStart.addingTimeInterval(120)

        // From a start a minute away to the afternoon.
        let later = try await fixture.move(first, startMinute: 14 * 60, minutes: 60, at: dragged)
        let restoredFirst = try await fixture.undo(later, to: first, at: undone)
        #expect(restoredFirst.plannedStart == first.plannedStart)
        #expect(restoredFirst.plannedStart < undone)
        #expect(restoredFirst.planState == .planned)

        // From the afternoon to a start a minute away.
        let sooner = try await fixture.move(second, startMinute: 10 * 60, minutes: 60, at: dragged)
        let restoredSecond = try await fixture.undo(sooner, to: second, at: undone)
        #expect(restoredSecond.plannedStart == second.plannedStart)
    }

    @Test("An undo refuses a block that was changed since the move")
    func anUndoRefusesABlockChangedSince() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.planTask("자료 조사", startMinute: 10 * 60, minutes: 60)
        let released = try await fixture.planTask("발표 연습", startMinute: 12 * 60, minutes: 60)
        let moved = try await fixture.move(original, startMinute: 15 * 60, minutes: 60)
        let movedReleased = try await fixture.move(released, startMinute: 17 * 60, minutes: 60)

        // Moved again, it is another block; handed back to Marune, it is the same block changed.
        let again = try await fixture.move(
            moved, startMinute: 16 * 60, minutes: 60, at: fixture.now.addingTimeInterval(60)
        )
        let handedBack = try await fixture.owner.releasePinnedBlock(
            id: movedReleased.id,
            expectedUpdatedAt: movedReleased.updatedAt,
            at: fixture.now.addingTimeInterval(60)
        )
        let blocks = try fixture.blockCount()
        let trustBefore = try fixture.trustEventCount()
        let undone = fixture.now.addingTimeInterval(120)

        await #expect(throws: ScheduleServiceError.staleScheduleBlock(moved.id)) {
            try await fixture.undo(moved, to: original, at: undone)
        }
        await #expect(throws: ScheduleServiceError.staleScheduleBlock(movedReleased.id)) {
            try await fixture.undo(movedReleased, to: released, at: undone)
        }
        #expect(try fixture.blockCount() == blocks)
        #expect(try fixture.trustEventCount() == trustBefore)
        #expect(try await fixture.owner.fetchBlock(id: again.id) == again)
        #expect(try await fixture.owner.fetchBlock(id: handedBack.id) == handedBack)
    }

    @Test("An undo refuses a block that has a record")
    func anUndoRefusesABlockWithARecord() async throws {
        let fixture = try TimeChangeFixture()
        let original = try await fixture.planTask("자료 조사", startMinute: 10 * 60, minutes: 60)
        let moved = try await fixture.move(original, startMinute: 15 * 60, minutes: 60)
        _ = try await fixture.owner.logManualExecution(
            draft: ManualExecutionDraft(blockID: moved.id, durationSeconds: 1_200, state: .completed),
            expectedBlockUpdatedAt: moved.updatedAt,
            at: fixture.now
        )
        let recorded = try await fixture.owner.fetchBlock(id: moved.id)
        #expect(recorded.updatedAt == moved.updatedAt, "The record leaves the block's version as it was")
        let trustBefore = try fixture.trustEventCount()

        await #expect(throws: ScheduleBlockTimeChangeError.notChangeable) {
            try await fixture.undo(moved, to: original)
        }
        #expect(try fixture.blockCount() == 2)
        #expect(try fixture.trustEventCount() == trustBefore)
        #expect(try await fixture.owner.fetchBlock(id: moved.id) == recorded)
    }
}

@MainActor
private final class TimeChangeFixture {
    let container: ModelContainer
    let context: ModelContext
    let owner: ScheduleStoreActor
    let calendar: Calendar
    let now = Date(timeIntervalSince1970: 1_788_500_000)
    private var area: LifeArea?

    init() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        self.calendar = calendar
        let configuration = ModelConfiguration(
            "ScheduleBlockTimeChange",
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
        owner = ScheduleStoreActor(modelContainer: container)
    }

    func lifeArea() throws -> LifeArea {
        if let area { return area }
        let created = LifeArea(name: "취미", createdAt: now)
        context.insert(created)
        try context.save()
        area = created
        return created
    }

    func scheduleValues(startMinute: Int, durationMinutes: Int) -> DirectScheduleWriteValues {
        let start = calendar.date(
            byAdding: .minute,
            value: startMinute,
            to: calendar.startOfDay(for: now)
        )!
        return DirectScheduleWriteValues(
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(TimeInterval(durationMinutes * 60)),
            timeZoneIdentifier: calendar.timeZone.identifier
        )
    }

    func placeTask(_ title: String, startMinute: Int, minutes: Int) async throws -> ScheduleBlockSnapshot {
        let item = try await owner.createWorkItem(
            values: WorkItemWriteValues(
                title: title,
                notes: nil,
                status: .notStarted,
                estimatedMinutes: nil,
                isCritical: false,
                deadline: .none,
                placement: .standalone(lifeAreaID: try lifeArea().id)
            ),
            at: now
        )
        let receipt = try await owner.scheduleDirectWorkItem(
            id: item.id,
            schedule: scheduleValues(startMinute: startMinute, durationMinutes: minutes),
            conflictSnapshot: emptySnapshot(),
            calendar: calendar,
            at: now
        )
        return try await owner.fetchBlock(id: receipt.scheduledBlockID)
    }

    func placeRoutine(_ title: String, startMinute: Int, minutes: Int) async throws -> ScheduleBlockSnapshot {
        let routine = Routine(
            title: title,
            normalMinutes: minutes,
            reducedMinutes: minutes,
            minimumMinutes: minutes,
            targetOccurrencesPerWeek: 3,
            lifeArea: try lifeArea(),
            createdAt: now
        )
        context.insert(routine)
        try context.save()
        let receipt = try await owner.scheduleDirectRoutine(
            id: routine.id,
            schedule: scheduleValues(startMinute: startMinute, durationMinutes: minutes),
            conflictSnapshot: emptySnapshot(),
            calendar: calendar,
            at: now
        )
        return try await owner.fetchBlock(id: receipt.scheduledBlockID)
    }

    /// A task's piece as an applied Marune proposal leaves it: `.planningProposal`, flexible, and not
    /// locked. The task was typed in the day before, so it does not read as an 일정. All of it is written
    /// in this context: one the store made would leave this context's 카테고리 stale, and saving it would
    /// cut the task's link to it.
    func planTask(_ title: String, startMinute: Int, minutes: Int) async throws -> ScheduleBlockSnapshot {
        let item = WorkItem(
            title: title,
            estimatedMinutes: minutes,
            standaloneLifeArea: try lifeArea(),
            createdAt: now.addingTimeInterval(-86_400)
        )
        context.insert(item)
        let block = planBlock(
            title: title,
            kind: .projectStepWork,
            startMinute: startMinute,
            minutes: minutes,
            lifeArea: try lifeArea()
        )
        let detail = ProjectWorkBlock(
            projectIDSnapshot: nil,
            workItemIDSnapshot: item.id,
            projectTitleSnapshot: nil,
            workItemTitleSnapshot: title,
            estimatedMinutesSnapshot: minutes,
            workItem: item,
            scheduledBlock: block,
            createdAt: now
        )
        context.insert(block)
        context.insert(detail)
        try context.save()
        return try await owner.fetchBlock(id: block.id)
    }

    /// A project slot's block of the usual week, as stamping will make it (`docs/USUAL_WEEK_PLAN.md`
    /// §1.4): `.planningProposal`, flexible, and not locked, named and classified as its project, with a
    /// detail that names the project and no task, and the stamp key. All of it is written in this context.
    func planProjectSlot(
        _ title: String,
        startMinute: Int,
        minutes: Int
    ) async throws -> (block: ScheduleBlockSnapshot, projectID: UUID) {
        let project = Project(
            title: title, status: .active, paceState: .frontline, lifeArea: try lifeArea(),
            createdAt: now.addingTimeInterval(-86_400)
        )
        context.insert(project)
        let block = planBlock(
            title: title,
            kind: .projectStepWork,
            startMinute: startMinute,
            minutes: minutes,
            lifeArea: try lifeArea()
        )
        context.insert(block)
        context.insert(ProjectWorkBlock(
            projectIDSnapshot: project.id,
            workItemIDSnapshot: nil,
            projectTitleSnapshot: title,
            workItemTitleSnapshot: "",
            estimatedMinutesSnapshot: minutes,
            generationKey: "usual:\(title):test",
            workItem: nil,
            scheduledBlock: block,
            createdAt: now
        ))
        try context.save()
        return (try await owner.fetchBlock(id: block.id), project.id)
    }

    /// The block of a task deleted since: no link, but the task's ID and name, as deleting a task
    /// leaves its blocks.
    func planDeletedTaskBlock(
        _ title: String,
        startMinute: Int,
        minutes: Int
    ) async throws -> (block: ScheduleBlockSnapshot, taskID: UUID) {
        let taskID = UUID()
        let block = planBlock(
            title: title,
            kind: .projectStepWork,
            startMinute: startMinute,
            minutes: minutes,
            lifeArea: try lifeArea()
        )
        context.insert(block)
        context.insert(ProjectWorkBlock(
            projectIDSnapshot: nil,
            workItemIDSnapshot: taskID,
            projectTitleSnapshot: nil,
            workItemTitleSnapshot: title,
            estimatedMinutesSnapshot: minutes,
            workItem: nil,
            scheduledBlock: block,
            createdAt: now
        ))
        try context.save()
        return (try await owner.fetchBlock(id: block.id), taskID)
    }

    func generationKey(of blockID: UUID) throws -> String? {
        try ModelContext(container).fetch(FetchDescriptor<ScheduledBlock>())
            .first { $0.id == blockID }?.projectWorkBlock?.generationKey
    }

    func routine(_ title: String, minutes: Int) throws -> Routine {
        let routine = Routine(
            title: title,
            normalMinutes: minutes,
            reducedMinutes: minutes,
            minimumMinutes: minutes,
            targetOccurrencesPerWeek: 3,
            lifeArea: try lifeArea(),
            createdAt: now
        )
        context.insert(routine)
        try context.save()
        return routine
    }

    /// A Routine occurrence as an applied Marune proposal leaves it.
    func planOccurrence(
        of routine: Routine,
        startMinute: Int,
        minutes: Int
    ) async throws -> ScheduleBlockSnapshot {
        let block = planBlock(
            title: routine.title,
            kind: .routineOccurrence,
            startMinute: startMinute,
            minutes: minutes,
            lifeArea: routine.lifeArea
        )
        let occurrence = RoutineOccurrence(
            routineIDSnapshot: routine.id,
            titleSnapshot: routine.title,
            plannedMinutesSnapshot: minutes,
            routine: routine,
            scheduledBlock: block,
            createdAt: now
        )
        context.insert(block)
        context.insert(occurrence)
        try context.save()
        return try await owner.fetchBlock(id: block.id)
    }

    /// What `+` › 일정 › 새 일정 saves: the item and its block in one write.
    func scheduleEntry(_ title: String, startMinute: Int, minutes: Int) async throws -> ScheduleBlockSnapshot {
        let receipt = try await owner.createDirectScheduledWorkItem(
            workItem: WorkItemWriteValues(
                title: title,
                notes: nil,
                status: .notStarted,
                estimatedMinutes: nil,
                isCritical: false,
                deadline: .none,
                placement: .standalone(lifeAreaID: try lifeArea().id)
            ),
            schedule: scheduleValues(startMinute: startMinute, durationMinutes: minutes),
            conflictSnapshot: emptySnapshot(),
            calendar: calendar,
            at: now
        )
        return try await owner.fetchBlock(id: receipt.scheduledBlockID)
    }

    func routineMinutes(_ title: String) throws -> Int? {
        try ModelContext(container).fetch(FetchDescriptor<Routine>()).first { $0.title == title }?.normalMinutes
    }

    func taskEstimate(_ title: String) throws -> Int? {
        try ModelContext(container).fetch(FetchDescriptor<WorkItem>()).first { $0.title == title }?.estimatedMinutes
    }

    private func planBlock(
        title: String,
        kind: ScheduledBlockKind,
        startMinute: Int,
        minutes: Int,
        lifeArea: LifeArea?
    ) -> ScheduledBlock {
        let schedule = scheduleValues(startMinute: startMinute, durationMinutes: minutes)
        return ScheduledBlock(
            title: title,
            kind: kind,
            planState: .planned,
            constraint: .flexible,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: schedule.plannedStart,
            plannedEnd: schedule.plannedEnd,
            estimatedMinutes: minutes,
            isUserLocked: false,
            blocksPlanning: true,
            approvedAt: now,
            lifeArea: lifeArea,
            createdAt: now,
            updatedAt: now
        )
    }

    @discardableResult
    func createPlan(title: String, startMinute: Int, minutes: Int) throws -> ScheduledBlock {
        let schedule = scheduleValues(startMinute: startMinute, durationMinutes: minutes)
        let block = ScheduledBlock(
            title: title,
            kind: .flexibleWork,
            planState: .planned,
            constraint: .flexible,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: schedule.plannedStart,
            plannedEnd: schedule.plannedEnd,
            estimatedMinutes: minutes,
            timeZoneIdentifier: calendar.timeZone.identifier,
            isUserLocked: false,
            blocksPlanning: true,
            approvedAt: now,
            createdAt: now,
            updatedAt: now
        )
        context.insert(block)
        try context.save()
        return block
    }

    func conflictContext(
        for schedule: DirectScheduleWriteValues,
        now referenceNow: Date? = nil
    ) async throws -> DirectScheduleConflictContext {
        let referenceNow = referenceNow ?? now
        let service = PlanningSnapshotService(sourceReader: owner, calendar: calendar)
        let scope = try service.makeRevisionScope(
            now: referenceNow,
            horizon: DirectAddConflictHorizon.interval(
                for: schedule,
                now: referenceNow,
                calendar: calendar
            ),
            entityLimit: 100
        )
        return try await conflictContext(scope: scope)
    }

    func conflictContext(scope: PlanningRevisionScope) async throws -> DirectScheduleConflictContext {
        let service = PlanningSnapshotService(sourceReader: owner, calendar: calendar)
        let snapshot = try await service.makeSnapshot(scope: scope)
        return DirectScheduleConflictContext(
            snapshot: snapshot,
            revisionScope: scope,
            persistenceRevision: snapshot.revision
        )
    }

    func handler() -> ScheduleBlockTimeChangeHandler {
        let now = now
        return ScheduleBlockTimeChangeHandler(
            scheduleStore: owner,
            planningDataSource: PlanningCommandDataSource(
                store: owner,
                calendar: calendar,
                currentTimeProvider: { now }
            ),
            calendar: calendar,
            now: { now }
        )
    }

    func submit(
        _ block: ScheduleBlockSnapshot,
        to schedule: DirectScheduleWriteValues,
        _ overlapRule: ScheduleBlockOverlapRule,
        at date: Date? = nil
    ) async throws -> ScheduleBlockTimeChangeResult {
        try await owner.submitBlockTimeChange(
            id: block.id,
            expectedUpdatedAt: block.updatedAt,
            schedule: schedule,
            overlapRule: overlapRule,
            conflictContext: try await conflictContext(for: schedule, now: date),
            calendar: calendar,
            at: date ?? now
        )
    }

    func confirm(
        _ block: ScheduleBlockSnapshot,
        to schedule: DirectScheduleWriteValues,
        _ review: DirectScheduleConflictReview,
        _ overlapRule: ScheduleBlockOverlapRule
    ) async throws -> ScheduleBlockSnapshot {
        try await owner.confirmBlockTimeChange(
            id: block.id,
            expectedUpdatedAt: block.updatedAt,
            schedule: schedule,
            overlapRule: overlapRule,
            review: review,
            conflictContext: try await conflictContext(scope: review.revisionScope),
            calendar: calendar,
            at: now.addingTimeInterval(1)
        )
    }

    /// A move on the calendar, saved at once.
    func move(
        _ block: ScheduleBlockSnapshot,
        startMinute: Int,
        minutes: Int,
        at date: Date? = nil
    ) async throws -> ScheduleBlockSnapshot {
        let result = try await submit(
            block,
            to: scheduleValues(startMinute: startMinute, durationMinutes: minutes),
            .allow,
            at: date
        )
        guard case .saved(let moved) = result else {
            throw ScheduleBlockTimeChangeError.notChangeable
        }
        return moved
    }

    func undo(
        _ moved: ScheduleBlockSnapshot,
        to original: ScheduleBlockSnapshot,
        at date: Date? = nil
    ) async throws -> ScheduleBlockSnapshot {
        try await owner.undoBlockTimeChange(
            id: moved.id,
            expectedUpdatedAt: moved.updatedAt,
            original: DateInterval(start: original.plannedStart, end: original.plannedEnd),
            wasPinned: original.isPinnedPlan,
            at: date ?? now.addingTimeInterval(1)
        )
    }

    func lifeFrame(_ label: String, startMinute: Int, minutes: Int) async throws -> UUID {
        try await createLifeFrame(
            label, shape: .fixed(startMinute: startMinute, durationMinutes: minutes)
        ).id
    }

    func flexibleLifeFrame(
        _ label: String,
        startMinute: Int,
        windowMinutes: Int,
        requiredMinutes: Int
    ) async throws {
        _ = try await createLifeFrame(label, shape: .flexibleProtected(
            windowStartMinute: startMinute,
            windowLengthMinutes: windowMinutes,
            requiredProtectedMinutes: requiredMinutes
        ))
    }

    private func createLifeFrame(
        _ label: String,
        shape: RecurringLocalTimeShape
    ) async throws -> PlanningWriteReceipt {
        try await owner.createRecurringTimePattern(
            values: RecurringTimePatternWriteValues(
                label: label,
                kind: .meal,
                weekdays: try RecurringWeekdaySet(bitmask: 0b1111111),
                timeShape: shape,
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

    /// An event as a calendar import before 2026-12-01 left it.
    func importedEvent(_ title: String, startMinute: Int, minutes: Int) async throws -> ScheduleBlockSnapshot {
        let schedule = scheduleValues(startMinute: startMinute, durationMinutes: minutes)
        let block = ScheduledBlock(
            title: title,
            kind: .appleFixed,
            constraint: .hard,
            availability: .busy,
            approvalSource: .calendarImport,
            plannedStart: schedule.plannedStart,
            plannedEnd: schedule.plannedEnd,
            timeZoneIdentifier: calendar.timeZone.identifier,
            approvedAt: now,
            createdAt: now,
            updatedAt: now
        )
        context.insert(block)
        context.insert(ExternalEventLink(
            externalIdentifier: "event-\(title)",
            acceptedContentHash: "hash",
            scheduledBlock: block,
            createdAt: now
        ))
        try context.save()
        return try await owner.fetchBlock(id: block.id)
    }

    /// A 메모 on the fixture's day.
    func memo(_ title: String) async throws -> ScheduleBlockSnapshot {
        let dates = try MemoDateRange(firstDay: now, lastDay: now, timeZone: calendar.timeZone)
        let block = ScheduledBlock(
            title: title,
            kind: .maruneFixed,
            constraint: .hard,
            timeSemantics: .allDay,
            availability: .free,
            approvalSource: .directUser,
            plannedStart: dates.start,
            plannedEnd: dates.endExclusive,
            timeZoneIdentifier: dates.timeZoneIdentifier,
            isAllDay: true,
            allDayStartDateKey: dates.startDateKey,
            allDayEndDateKey: dates.endDateKeyExclusive,
            isUserLocked: false,
            blocksPlanning: false,
            approvedAt: now,
            createdAt: now,
            updatedAt: now
        )
        context.insert(block)
        try context.save()
        return try await owner.fetchBlock(id: block.id)
    }

    func blockCount() throws -> Int {
        try ModelContext(container).fetchCount(FetchDescriptor<ScheduledBlock>())
    }

    func trustEventCount() throws -> Int {
        try ModelContext(container).fetchCount(FetchDescriptor<PlanningTrustEvent>())
    }

    private func emptySnapshot() -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: now,
            horizon: DateInterval(
                start: calendar.startOfDay(for: now),
                end: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
            ),
            revision: PlanningRevision(rawValue: "schedule-block-time-change-test"),
            projects: [],
            projectSteps: [],
            routines: [],
            scheduledBlocks: [],
            executions: [],
            externalEvents: [],
            recurringTimePatterns: [],
            intentInputs: []
        )
    }
}
