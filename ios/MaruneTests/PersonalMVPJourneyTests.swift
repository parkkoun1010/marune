import Foundation
import SwiftData
import Testing
@testable import Marune

/// Defects found by walking the personal-use journey (2026-11-05).
@Suite("Personal MVP journey")
@MainActor
struct PersonalMVPJourneyTests {
    @Test("Approving a plan succeeds whatever order the store reads records in")
    func approvalSucceedsWhateverTheStoreReadOrder() async throws {
        // The store handed back the same records in a different order about
        // half the time, so a single pass would prove little.
        for attempt in 0 ..< 16 {
            let journey = try await PersonalMVPJourney.open()
            defer { journey.close() }
            let area = try await journey.area("생활")
            let exercise = try await journey.routine("운동", area: area)
            try await journey.routine("취미", area: area)
            try await journey.routine("독서", area: area)
            for title in ["보고서", "발표 준비", "과제"] {
                try await journey.workItem(title, minutes: 60, area: area)
            }
            try await journey.confirmTarget(routine: exercise, occurrences: 3)

            let proposal = try #require(
                await journey.primaryProposal(),
                "attempt \(attempt) produced no proposal"
            )
            await #expect(throws: Never.self, "attempt \(attempt)") {
                _ = try await journey.approve(proposal)
            }
        }
    }

    /// A routine First Run's goal step chose lost its weekly target and planned nothing (found
    /// 2026-11-05). Since step 1 S7 First Run has no goal step, and a routine's 최소 is stored with
    /// its life structure.
    @Test("A routine with a 최소 from First Run opens the first 계획 세우기 at 유지 · 최소 1 and plans its own weekly target")
    func firstRunMinimumKeepsRoutineInThePlan() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let exercise = try await journey.firstRunRoutine(occurrencesPerWeek: 3, minimum: 1, minutes: 30)

        // After 시작하기, 계획 세우기 opens the 계획 screen on the weekly list (step 1 S5).
        let now = journey.now
        let command = PlanningCommandCoordinator(
            dataSource: journey.dataSource,
            calendar: PersonalMVPJourney.calendar,
            now: { now }
        )
        command.start()
        await command.waitForCurrentOperation()
        let row = try #require(command.weeklyList?.row("운동"))
        #expect(row.level == .maintain)
        #expect(row.minimum == 1)
        #expect(row.amount == 3)
        #expect(!row.isThisWeekOnly)

        let commitment = try #require(try await journey.session().context.commitments.first {
            $0.source == .routine(routineID: exercise)
        })
        #expect(commitment.policy.role == .maintain)
        #expect(commitment.policy.allocationTarget == .band(try AllocationTargetBand(
            minimum: .occurrences(1), desired: .occurrences(3)
        )))
        let proposal = try #require(await journey.primaryProposal())
        #expect(proposal.scheduleCandidates.count == 3)
        #expect(journey.occurrences(of: exercise, in: proposal) == 3)
    }

    @Test("A routine's weekly occurrences take different days")
    func routineOccurrencesTakeDifferentDays() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 3)

        let proposal = try #require(await journey.primaryProposal())

        #expect(proposal.scheduleCandidates.count == 3)
        #expect(journey.days(of: proposal).count == 3)
    }

    @Test("A week with fewer days left than occurrences plans what still fits")
    func occurrencesBeyondTheRemainingDaysAreOmitted() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 7))
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 3)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.days(of: proposal) == [
            PersonalMVPJourney.date(day: 7, hour: 0),
            PersonalMVPJourney.date(day: 8, hour: 0),
        ])
    }

    @Test("A fully booked day is skipped without blocking the plan")
    func fullyBookedDayIsSkipped() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 7))
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 2)
        try await journey.fixedBlock(
            "하루 종일 약속",
            from: PersonalMVPJourney.date(day: 8, hour: 0),
            to: PersonalMVPJourney.date(day: 9, hour: 0)
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(proposal.scheduleCandidates.count == 1)
        #expect(journey.days(of: proposal) == [PersonalMVPJourney.date(day: 7, hour: 0)])
    }

    @Test("A new occurrence avoids a day the routine already holds")
    func newOccurrenceAvoidsAPlannedDay() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("건강")
        let exercise = try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        let friday = PersonalMVPJourney.date(day: 6, hour: 0)
        try await journey.occurrence(
            of: exercise,
            at: PersonalMVPJourney.date(day: 6, hour: 10)
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(proposal.scheduleCandidates.count == 2)
        #expect(journey.days(of: proposal).count == 2)
        #expect(!journey.days(of: proposal).contains(friday))
    }

    @Test("A new occurrence avoids a day the routine was already completed on")
    func newOccurrenceAvoidsACompletedDay() async throws {
        let noon = PersonalMVPJourney.date(day: 5, hour: 12)
        let journey = try await PersonalMVPJourney.open(now: noon)
        defer { journey.close() }
        let area = try await journey.area("건강")
        let exercise = try await journey.routine("운동", area: area, occurrencesPerWeek: 2)
        try await journey.completedOccurrence(
            of: exercise,
            at: PersonalMVPJourney.date(day: 5, hour: 9)
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(proposal.scheduleCandidates.count == 1)
        #expect(!journey.days(of: proposal).contains(PersonalMVPJourney.date(day: 5, hour: 0)))
    }

    @Test("A new appointment over a planned occurrence gets a plan that moves it")
    func conflictIsResolvedWhileOtherWorkIsStillUnplaced() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.typicalWeek()
        try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        let approved = try #require(await journey.primaryProposal())
        let created = try await journey.approvedBlockIDs(approved)
        #expect(created.count == 3)

        // Typed in a minute before the plan that gives it a block, so the clock that does not move
        // does not make it read as an 일정 (2026-11-23).
        let report = try await journey.workItem(
            "보고서", minutes: 180, area: area, at: journey.now.addingTimeInterval(-60)
        )
        try await journey.confirmTarget(
            source: .workItem(workItemID: report),
            target: .desired(.duration(try PlanningDuration(minutes: 180)))
        )
        let friday = try #require(try await journey.block(on: 6, among: created))
        try await journey.fixedBlock(
            "새 약속",
            from: friday.plannedStart,
            to: friday.plannedEnd
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(proposal.existingBlockChanges.map(\.blockID) == [friday.id])
        #expect(!proposal.scheduleCandidates.isEmpty)
        _ = try await journey.approve(proposal)
    }

    @Test("A moved occurrence stays off the days its routine already holds")
    func movedOccurrenceAvoidsHeldDays() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        let approved = try #require(await journey.primaryProposal())
        let created = try await journey.approvedBlockIDs(approved)
        let friday = try #require(try await journey.block(on: 6, among: created))
        try await journey.fixedBlock(
            "하루 종일 약속",
            from: PersonalMVPJourney.date(day: 6, hour: 0),
            to: PersonalMVPJourney.date(day: 7, hour: 0)
        )

        let proposal = try #require(await journey.primaryProposal())

        let move = try #require(proposal.existingBlockChanges.first)
        #expect(move.blockID == friday.id)
        #expect(
            PersonalMVPJourney.calendar.startOfDay(for: move.after.start)
                == PersonalMVPJourney.date(day: 8, hour: 0)
        )
    }

    @Test("A moved occurrence never crosses into the next week")
    func movedOccurrenceStaysInItsWeek() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 8))
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 1)
        let approved = try #require(await journey.primaryProposal())
        _ = try await journey.approvedBlockIDs(approved)
        try await journey.fixedBlock(
            "남은 하루 약속",
            from: PersonalMVPJourney.date(day: 8, hour: 6),
            to: PersonalMVPJourney.date(day: 9, hour: 0)
        )

        #expect(await journey.primaryProposal() == nil)
    }

    @Test("An overlap that has already passed does not block planning")
    func passedOverlapDoesNotBlockPlanning() async throws {
        let journey = try await PersonalMVPJourney.open(
            now: PersonalMVPJourney.date(day: 5, hour: 12)
        )
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 1)
        try await journey.fixedBlock(
            "오전 약속",
            from: PersonalMVPJourney.date(day: 5, hour: 9),
            to: PersonalMVPJourney.date(day: 5, hour: 10)
        )
        try await journey.fixedBlock(
            "겹친 오전 약속",
            from: PersonalMVPJourney.date(day: 5, hour: 9, minute: 30),
            to: PersonalMVPJourney.date(day: 5, hour: 10, minute: 30)
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(try await journey.approvedBlockIDs(proposal).count == 1)
    }

    @Test("A recurring class added over a plan asks to move that plan")
    func recurringOverlapAsksForAnAdjustment() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        let approved = try #require(await journey.primaryProposal())
        let created = try await journey.approvedBlockIDs(approved)
        let friday = try #require(try await journey.block(on: 6, among: created))
        let start = PersonalMVPJourney.calendar.dateComponents(
            [.hour, .minute],
            from: friday.plannedStart
        )
        try await journey.recurring(
            "금요일 수업",
            kind: .fixedCommitment,
            weekdays: try RecurringWeekdaySet(bitmask: 1 << 5),
            startMinute: (start.hour ?? 0) * 60 + (start.minute ?? 0),
            durationMinutes: 60
        )

        let coordinator = try journey.feedbackCoordinator()
        let review = try #require(await coordinator.openFreshPlanAdjustmentReview())

        #expect(review.assessment.level == .replanRequired)
        guard case .proposals(let set) = review.outcome,
              let proposal = set.primary else {
            Issue.record("Expected a proposal that moves the overlapping plan")
            return
        }
        #expect(proposal.existingBlockChanges.map(\.blockID) == [friday.id])
        let applied = try await journey.approve(proposal, context: .adaptive(review.assessment))
        guard case .applied(let success) = applied else {
            Issue.record("Expected the reviewed adjustment to apply")
            return
        }
        #expect(success.movedBlockIDs == [friday.id])
    }

    @Test("A life frame corrected over a plan asks to move that plan")
    func correctedLifeFrameOverPlanAsksForAnAdjustment() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        let approved = try #require(await journey.primaryProposal())
        let created = try await journey.approvedBlockIDs(approved)
        let friday = try #require(try await journey.block(on: 6, among: created))
        let start = PersonalMVPJourney.calendar.dateComponents(
            [.hour, .minute],
            from: friday.plannedStart
        )
        let planStart = (start.hour ?? 0) * 60 + (start.minute ?? 0)
        // The class first sits six hours away from Friday's only plan.
        let classStart = planStart >= 12 * 60 ? planStart - 6 * 60 : planStart + 6 * 60
        try await journey.recurring(
            "금요일 수업",
            kind: .fixedCommitment,
            weekdays: try RecurringWeekdaySet(bitmask: 1 << 5),
            startMinute: classStart,
            durationMinutes: 60
        )
        let owner = journey.persistence.planningOwner
        let lesson = try #require(
            try await owner.fetchRecurringTimePatterns().first { $0.label == "금요일 수업" }
        )

        var draft = LifeFrameEditDraft(lesson)
        draft.startMinute = planStart
        draft.endMinute = (planStart + 60) % 1_440
        _ = try await owner.updateRecurringTimePattern(
            id: lesson.id,
            values: try draft.writeValues(),
            at: journey.now
        )

        let coordinator = try journey.feedbackCoordinator()
        let review = try #require(await coordinator.openFreshPlanAdjustmentReview())

        #expect(review.assessment.level == .replanRequired)
        guard case .proposals(let set) = review.outcome,
              let proposal = set.primary else {
            Issue.record("Expected a proposal that moves the plan the corrected frame covers")
            return
        }
        #expect(proposal.existingBlockChanges.map(\.blockID) == [friday.id])
    }

    @Test("Overlapping fixed appointments raise no adjustment nothing could make")
    func fixedOverlapRaisesNoAdjustment() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        try await journey.fixedBlock(
            "약속",
            from: PersonalMVPJourney.date(day: 6, hour: 9),
            to: PersonalMVPJourney.date(day: 6, hour: 10)
        )
        try await journey.fixedBlock(
            "겹친 약속",
            from: PersonalMVPJourney.date(day: 6, hour: 9, minute: 30),
            to: PersonalMVPJourney.date(day: 6, hour: 10, minute: 30)
        )

        let coordinator = try journey.feedbackCoordinator()
        coordinator.refreshPlanAdjustmentNeed()
        await coordinator.waitForCurrentOperation()

        #expect(!coordinator.hasPlanAdjustmentNeed)
        #expect(coordinator.state == .quiet)
    }

    @Test("A minimum count the automatic check cannot add stays quiet")
    func minimumCountTheCheckCannotAddStaysQuiet() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let routine = try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        try await journey.confirmTarget(
            source: .routine(routineID: routine),
            target: .band(try AllocationTargetBand(
                minimum: .occurrences(try PlanningOccurrenceCount(3)),
                desired: .occurrences(try PlanningOccurrenceCount(3))
            ))
        )
        let coordinator = try journey.feedbackCoordinator()

        // The automatic check sees no free time, so it can add nothing for the
        // minimum. Planning with candidate time is what places it.
        coordinator.refresh(trigger: .intentConfirmed)
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.state == .quiet)

        // Asking again does not claim the plan needs no change either.
        coordinator.refresh(trigger: .userRequestedRefresh)
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.state == .quiet)

        let proposal = try #require(await journey.primaryProposal())
        #expect(journey.occurrences(of: routine, in: proposal) == 3)
    }

    @Test("A minimum count with no free time left stays quiet in the adjustment check")
    func minimumCountWithNoFreeTimeStaysQuiet() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 5, hour: 21))
        defer { journey.close() }
        for weekday in [PersonalMVPJourney.thursday, PersonalMVPJourney.friday, PersonalMVPJourney.saturday, PersonalMVPJourney.sunday] {
            try await journey.leaveFree(weekday: weekday, [])
        }
        let area = try await journey.area("생활")
        let routine = try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 2)
        try await journey.confirmTarget(
            source: .routine(routineID: routine),
            target: .band(try AllocationTargetBand(
                minimum: .occurrences(try PlanningOccurrenceCount(2)),
                desired: .occurrences(try PlanningOccurrenceCount(2))
            ))
        )
        let coordinator = try journey.feedbackCoordinator()

        // Candidate time finds no free minute either, so nothing can be added.
        coordinator.refreshPlanAdjustmentNeed()
        await coordinator.waitForCurrentOperation()

        #expect(coordinator.state == .quiet)
        #expect(!coordinator.hasPlanAdjustmentNeed)
    }

    @Test("The calendar shows sleep and classes on each day they touch")
    func calendarShowsRecurringReality() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let now = journey.now

        let viewModel = ScheduleCalendarViewModel(
            dataSource: ScheduleCalendarDataSource(
                scheduleStore: journey.persistence.planningOwner
            ),
            initialDate: now,
            initialMode: .week,
            calendar: PersonalMVPJourney.calendar,
            now: { now }
        )
        viewModel.start()
        await viewModel.waitForCurrentLoad()

        let presentation = try #require(viewModel.presentation)
        let days = Dictionary(uniqueKeysWithValues: presentation.days.map {
            (PersonalMVPJourney.calendar.startOfDay(for: $0.date), $0)
        })
        let friday = try #require(days[PersonalMVPJourney.date(day: 6, hour: 0)])
        let saturday = try #require(days[PersonalMVPJourney.date(day: 7, hour: 0)])
        #expect(friday.recurringItems.map(\.title).sorted() == ["수면", "수면", "수업", "오후 수업"])
        #expect(saturday.recurringItems.map(\.title) == ["수면", "수면"])
        #expect(friday.recurringItems.contains {
            $0.title == "수면" && $0.interval.start == PersonalMVPJourney.date(day: 6, hour: 23)
        })
        #expect(presentation.blockCount == 0)
    }

    @Test("Two fixed appointments that overlap do not block planning other work")
    func fixedOverlapDoesNotBlockPlanning() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 1)
        try await journey.fixedBlock(
            "약속",
            from: PersonalMVPJourney.date(day: 6, hour: 9),
            to: PersonalMVPJourney.date(day: 6, hour: 10)
        )
        try await journey.fixedBlock(
            "겹친 약속",
            from: PersonalMVPJourney.date(day: 6, hour: 9, minute: 30),
            to: PersonalMVPJourney.date(day: 6, hour: 10, minute: 30)
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(try await journey.approvedBlockIDs(proposal).count == 1)
    }

    @Test("A placement the usual search order misses is still found")
    func placementTheFirstSearchMissesIsFound() async throws {
        let journey = try await PersonalMVPJourney.openDenseEvening()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let exercise = try await journey.routine("헬스", area: area, minutes: 110, occurrencesPerWeek: 3)
        let reading = try await journey.routine("독서", area: area, minutes: 60, occurrencesPerWeek: 3)
        let drawing = try await journey.routine("드로잉", area: area, minutes: 90, occurrencesPerWeek: 3)
        let yoga = try await journey.routine("요가", area: area, minutes: 90, occurrencesPerWeek: 3)
        let knitting = try await journey.routine("뜨개질", area: area, minutes: 60, occurrencesPerWeek: 2)
        let calligraphy = try await journey.routine("서예", area: area, minutes: 60, occurrencesPerWeek: 1)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: exercise, in: proposal) == 3)
        #expect(journey.occurrences(of: reading, in: proposal) == 3)
        #expect(journey.occurrences(of: drawing, in: proposal) == 3)
        #expect(journey.occurrences(of: yoga, in: proposal) == 3)
        #expect(journey.occurrences(of: knitting, in: proposal) == 2)
        #expect(journey.occurrences(of: calligraphy, in: proposal) == 1)
    }

    @Test("A week that cannot hold every occurrence plans the earlier ones")
    func aFullWeekLeavesOutLaterOccurrences() async throws {
        let journey = try await PersonalMVPJourney.openDenseEvening()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let exercise = try await journey.routine("헬스", area: area, minutes: 110, occurrencesPerWeek: 6)
        let reading = try await journey.routine("독서", area: area, minutes: 60, occurrencesPerWeek: 7)
        let drawing = try await journey.routine("드로잉", area: area, minutes: 90, occurrencesPerWeek: 3)
        let yoga = try await journey.routine("요가", area: area, minutes: 90, occurrencesPerWeek: 3)
        let knitting = try await journey.routine("뜨개질", area: area, minutes: 60, occurrencesPerWeek: 2)
        let calligraphy = try await journey.routine("서예", area: area, minutes: 60, occurrencesPerWeek: 1)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: exercise, in: proposal) == 3)
        #expect(journey.occurrences(of: reading, in: proposal) == 3)
        #expect(journey.occurrences(of: drawing, in: proposal) == 3)
        #expect(journey.occurrences(of: yoga, in: proposal) == 3)
        #expect(journey.occurrences(of: knitting, in: proposal) == 2)
        #expect(journey.occurrences(of: calligraphy, in: proposal) == 1)
        let readingDeficit = proposal.allocationPlan.deficits.first {
            $0.commitmentID == journey.commitmentID(of: reading)
        }
        #expect(readingDeficit?.amount == .occurrences(try PlanningOccurrenceCount(4)))
    }

    @Test("Every routine keeps its first occurrence before another gets a later one")
    func laterOccurrencesGiveWayBeforeFirstOnes() async throws {
        let journey = try await PersonalMVPJourney.openWithThreeFreeHours()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let frequent = try await journey.routine("자주", area: area, minutes: 60, occurrencesPerWeek: 3)
        let rare = try await journey.routine("가끔", area: area, minutes: 60, occurrencesPerWeek: 1)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: frequent, in: proposal) == 2)
        #expect(journey.occurrences(of: rare, in: proposal) == 1)
    }

    @Test("The routine higher in the list keeps the last place")
    func listOrderBreaksATie() async throws {
        // Ties must not fall to the random identity, so one pass would prove little.
        for attempt in 0 ..< 4 {
            let journey = try await PersonalMVPJourney.openWithThreeFreeHours()
            defer { journey.close() }
            let area = try await journey.area("생활")
            let first = try await journey.routine("먼저", area: area, minutes: 60, occurrencesPerWeek: 2)
            let second = try await journey.routine("나중", area: area, minutes: 60, occurrencesPerWeek: 2)

            let proposal = try #require(await journey.primaryProposal())

            #expect(journey.occurrences(of: first, in: proposal) == 2, "attempt \(attempt)")
            #expect(journey.occurrences(of: second, in: proposal) == 1, "attempt \(attempt)")
        }
    }

    @Test("A routine in focus keeps its occurrences over one that is only maintained")
    func focusOutranksMaintain() async throws {
        // Ninety free minutes a day hold one occurrence each, so the allocator,
        // which counts minutes, grants all four.
        let journey = try await PersonalMVPJourney.open(
            now: PersonalMVPJourney.date(day: 5, hour: 21)
        )
        defer { journey.close() }
        try await journey.leaveFree(weekday: PersonalMVPJourney.thursday, [])
        for weekday in [PersonalMVPJourney.friday, PersonalMVPJourney.saturday, PersonalMVPJourney.sunday] {
            try await journey.leaveFree(weekday: weekday, [(9 * 60, 10 * 60 + 30)])
        }
        let area = try await journey.area("생활")
        let maintained = try await journey.routine("유지", area: area, minutes: 60, occurrencesPerWeek: 1)
        let focused = try await journey.routine("집중", area: area, minutes: 60, occurrencesPerWeek: 3)
        try await journey.confirmTarget(
            source: .routine(routineID: focused),
            target: .desired(.occurrences(try PlanningOccurrenceCount(3))),
            role: .focus
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: focused, in: proposal) == 3)
        #expect(journey.occurrences(of: maintained, in: proposal) == 0)
    }

    @Test("A minimum target is never left out for a desired one")
    func minimumOutranksDesired() async throws {
        let journey = try await PersonalMVPJourney.openWithThreeFreeHours()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let desired = try await journey.routine("희망", area: area, minutes: 60, occurrencesPerWeek: 3)
        let minimum = try await journey.routine("최소", area: area, minutes: 60, occurrencesPerWeek: 2)
        try await journey.confirmTarget(
            source: .routine(routineID: minimum),
            target: .band(try AllocationTargetBand(
                minimum: .occurrences(try PlanningOccurrenceCount(2)),
                desired: .occurrences(try PlanningOccurrenceCount(2))
            ))
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: minimum, in: proposal) == 2)
        #expect(journey.occurrences(of: desired, in: proposal) == 1)
    }

    @Test("A minimum target that cannot fit stops the plan instead of being left out")
    func minimumIsNeverLeftOut() async throws {
        // Ninety free minutes a day hold one occurrence each, so the allocator,
        // which counts minutes, grants all four.
        let journey = try await PersonalMVPJourney.open(
            now: PersonalMVPJourney.date(day: 5, hour: 21)
        )
        defer { journey.close() }
        try await journey.leaveFree(weekday: PersonalMVPJourney.thursday, [])
        for weekday in [PersonalMVPJourney.friday, PersonalMVPJourney.saturday, PersonalMVPJourney.sunday] {
            try await journey.leaveFree(weekday: weekday, [(9 * 60, 10 * 60 + 30)])
        }
        let area = try await journey.area("생활")
        for title in ["첫째", "둘째"] {
            let routine = try await journey.routine(title, area: area, minutes: 60, occurrencesPerWeek: 2)
            try await journey.confirmTarget(
                source: .routine(routineID: routine),
                target: .band(try AllocationTargetBand(
                    minimum: .occurrences(try PlanningOccurrenceCount(2)),
                    desired: .occurrences(try PlanningOccurrenceCount(2))
                ))
            )
        }

        #expect(await journey.primaryProposal() == nil)
    }

    @Test("Planning again after approving a partial plan does not stop at a dead end")
    func replanningAfterAPartialPlanFindsNothingMore() async throws {
        let journey = try await PersonalMVPJourney.openWithThreeFreeHours()
        defer { journey.close() }
        let area = try await journey.area("생활")
        try await journey.routine("자주", area: area, minutes: 60, occurrencesPerWeek: 3)
        try await journey.routine("가끔", area: area, minutes: 60, occurrencesPerWeek: 1)
        let proposal = try #require(await journey.primaryProposal())
        #expect(try await journey.approvedBlockIDs(proposal).count == 3)

        let again = try #require(await journey.primaryProposal())

        #expect(again.scheduleCandidates.isEmpty)
    }

    // MARK: What the planning screen says

    @Test("Running out of days in the week is not called missing information")
    func shortDaysAreNotMissingInformation() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 7))
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 3)

        let attention = try await journey.command().attention

        #expect(!attention.contains { $0.id == "incomplete-evidence" })
        let shortfall = try #require(attention.first { $0.id == "routine-day-shortfall" })
        #expect(shortfall.title == "이번 주에 넣을 날이 모자라요")
        // The reason names the length too (2026-11-22): a day with time but no stretch long
        // enough for the one length cannot hold an occurrence either.
        #expect(shortfall.detail == "운동 1회는 넣을 날이 없어요. 루틴은 하루에 한 번, 한 회 시간 그대로만 잡을 수 있어요.")
    }

    @Test("A routine short of days is a known fact, not an unknown target")
    func shortDaysStayKnown() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 7))
        defer { journey.close() }
        let area = try await journey.area("건강")
        let routine = try await journey.routine("운동", area: area, occurrencesPerWeek: 3)

        let profiles = try await journey.session().context.timeState.temporalPressure.profiles
        let desired = try #require(profiles.first { $0.scope == .desiredPlan })

        #expect(desired.completeness == .complete)
        #expect(desired.level == .atRisk)
        #expect(desired.routineDayShortfalls == [RoutineDayShortfall(
            commitmentID: journey.commitmentID(of: routine),
            occurrences: try PlanningOccurrenceCount(1)
        )])
        let proposal = try #require(await journey.primaryProposal())
        #expect(proposal.allocationPlan.deficits.map(\.failure) == [.allocationCapacityExhausted])
    }

    @Test("Real missing information is still reported next to a shortage of days")
    func realMissingInformationStaysReported() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 7))
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        // No duration-to-occurrence conversion exists, so this target stays unknown.
        let timed = try await journey.routine("독서", area: area)
        try await journey.confirmTarget(
            source: .routine(routineID: timed),
            target: .desired(.duration(try PlanningDuration(minutes: 120)))
        )

        let attention = try await journey.command().attention

        #expect(attention.contains { $0.id == "incomplete-evidence" })
        let shortfall = try #require(attention.first { $0.id == "routine-day-shortfall" })
        #expect(shortfall.detail.hasPrefix("운동 1회는"))
    }

    @Test("A proposal names each routine it left out and how many times")
    func proposalNamesWhatItLeftOut() async throws {
        let journey = try await PersonalMVPJourney.openWithThreeFreeHours()
        defer { journey.close() }
        let area = try await journey.area("생활")
        try await journey.routine("자주", area: area, minutes: 60, occurrencesPerWeek: 3)
        try await journey.routine("가끔", area: area, minutes: 60, occurrencesPerWeek: 1)

        let proposal = try #require(await journey.primaryProposal())
        let tradeoffs = try await journey.review(proposal).tradeoffs

        #expect(tradeoffs.contains("자주 1회 못 넣음"))
        #expect(!tradeoffs.contains("일부 희망 목표가 아직 남아 있어요."))
        #expect(!tradeoffs.contains { $0.hasPrefix("가끔") })
    }

    @Test("A dense week's proposal counts what had no day and what did not fit, in list order")
    func leftOutCountsEveryCauseInListOrder() async throws {
        let journey = try await PersonalMVPJourney.openDenseEvening()
        defer { journey.close() }
        let area = try await journey.area("생활")
        try await journey.routine("헬스", area: area, minutes: 110, occurrencesPerWeek: 6)
        try await journey.routine("독서", area: area, minutes: 60, occurrencesPerWeek: 7)
        try await journey.routine("드로잉", area: area, minutes: 90, occurrencesPerWeek: 3)
        try await journey.routine("요가", area: area, minutes: 90, occurrencesPerWeek: 3)
        try await journey.routine("뜨개질", area: area, minutes: 60, occurrencesPerWeek: 2)
        try await journey.routine("서예", area: area, minutes: 60, occurrencesPerWeek: 1)

        let proposal = try #require(await journey.primaryProposal())
        let tradeoffs = try await journey.review(proposal).tradeoffs

        #expect(tradeoffs.filter { $0.hasSuffix("못 넣음") } == ["헬스 3회 못 넣음", "독서 4회 못 넣음"])
    }

    @Test("A target with a minimum counts what was left out once")
    func minimumAndDesiredAreNotAddedTogether() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 7))
        defer { journey.close() }
        let area = try await journey.area("건강")
        let routine = try await journey.routine("운동", area: area)
        try await journey.confirmTarget(
            source: .routine(routineID: routine),
            target: .band(try AllocationTargetBand(
                minimum: .occurrences(try PlanningOccurrenceCount(3)),
                desired: .occurrences(try PlanningOccurrenceCount(5))
            ))
        )

        let proposal = try #require(await journey.primaryProposal())
        let tradeoffs = try await journey.review(proposal).tradeoffs

        #expect(tradeoffs.filter { $0.hasPrefix("운동") } == ["운동 3회 못 넣음"])
    }

    @Test("A minimum cut short by days is a known fact in both scopes")
    func minimumShortOfDaysStaysKnown() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 7))
        defer { journey.close() }
        let area = try await journey.area("건강")
        let routine = try await journey.routine("운동", area: area)
        try await journey.confirmTarget(
            source: .routine(routineID: routine),
            target: .band(try AllocationTargetBand(
                minimum: .occurrences(try PlanningOccurrenceCount(3)),
                desired: .occurrences(try PlanningOccurrenceCount(5))
            ))
        )

        let profiles = try await journey.session().context.timeState.temporalPressure.profiles
        let minimum = try #require(profiles.first { $0.scope == .committedMinimums })
        let desired = try #require(profiles.first { $0.scope == .desiredPlan })

        #expect(minimum.completeness == .complete)
        #expect(minimum.routineDayShortfalls.map(\.occurrences.value) == [1])
        #expect(desired.routineDayShortfalls.map(\.occurrences.value) == [3])
    }

    @Test("A plan that changes nothing says so and still names what is left out")
    func emptyProposalSaysNothingChanges() async throws {
        let journey = try await PersonalMVPJourney.openWithThreeFreeHours()
        defer { journey.close() }
        let area = try await journey.area("생활")
        try await journey.routine("자주", area: area, minutes: 60, occurrencesPerWeek: 3)
        try await journey.routine("가끔", area: area, minutes: 60, occurrencesPerWeek: 1)
        let first = try #require(await journey.primaryProposal())
        _ = try await journey.approvedBlockIDs(first)

        let again = try #require(await journey.primaryProposal())
        let review = try await journey.review(again)

        #expect(!review.hasScheduleChanges)
        #expect(review.title == "바꿀 일정 없음")
        #expect(review.summary == "지금은 더 넣거나 옮길 일정이 없어요.")
        #expect(review.tradeoffs.contains("자주 1회 못 넣음"))
        #expect(review.planOverlayMessage == nil)
    }

    @Test("A plan with changes keeps asking for its review")
    func proposalWithChangesStillAsksForReview() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 3)

        let proposal = try #require(await journey.primaryProposal())
        let review = try await journey.review(proposal)

        #expect(review.hasScheduleChanges)
        #expect(review.title == "계획 제안")
        #expect(review.summary == "새 계획 3개와 이동 0개를 검토해 주세요.")
        #expect(review.planOverlayMessage == "제안 3개는 아직 적용되지 않았어요. 변경 내용을 먼저 확인해 주세요.")
    }

    @Test("A proposal that only cancels a plan is still a change")
    func cancellationOnlyIsAChange() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("건강")
        let routine = try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        let planned = try #require(await journey.primaryProposal())
        let start = PersonalMVPJourney.date(day: 6, hour: 9)
        let end = PersonalMVPJourney.date(day: 6, hour: 10)
        let cancelling = PlanningProposal(
            id: planned.id,
            revision: planned.revision,
            allocationPlan: planned.allocationPlan,
            scheduleCandidates: [],
            existingBlockCancellations: [ExistingBlockCancellation(
                blockID: UUID(),
                routineID: routine,
                sourceKind: .routineOccurrence,
                before: try PlanningTimeInterval(start: start, end: end),
                beforePlanState: .planned,
                overrideIdentity: PlanningIntentLogicalKey(
                    source: .routine(routineID: routine),
                    scope: .bounded(start: start, end: end)
                )
            )],
            reasons: [],
            validation: .valid
        )

        let review = try await journey.review(cancelling)

        #expect(review.hasScheduleChanges)
        #expect(review.title == "계획 제안")
        // The timeline draws additions and moves only, so it has nothing to announce.
        #expect(review.planOverlayMessage == nil)
    }

    @Test("A resolution leads to a screen that can act on it, or only explains")
    func resolutionsActOrOnlyExplain() {
        let expected: [(ResolutionOptionKind, [ResolutionAction])] = [
            (.searchLimitReached, [.weeklyDirection]),
            (.resolvePlacementConflict, [.weeklyDirection]),
            (.changeScope, [.weeklyDirection]),
            (.chooseTradeoff, [.weeklyDirection]),
            (.relaxCommitment, [.weeklyDirection]),
            (.relaxIntendedMinimum, [.weeklyDirection]),
            (.preserveProtectedTime, [.weeklyDirection]),
            (.moveUserAdjustableConstraint, [.calendar, .weeklyDirection]),
            (.allowProtectedTime, [.weeklyDirection, .explanationOnly]),
            (.provideMissingInformation, [.projectList]),
            (.changeDeadline, [.projectList]),
            (.provideRoutineDuration, [.routineList]),
            (.provideLifeArea, [.lifeArea]),
            (.chooseWorkItemRequestTradeoff, [.explanationOnly]),
            (.preserveExistingDesired, [.explanationOnly]),
        ]

        for (kind, actions) in expected {
            let mapped = PlanningCommandPresentationMapper().resolutions([
                ResolutionOption(id: kind.rawValue, kind: kind),
            ])
            #expect(mapped.map(\.action) == actions, "\(kind)")
        }
    }

    @Test("Asking for less is offered once, however many failures call for it")
    func reducingGoalsAppearsOnce() {
        let mapped = PlanningCommandPresentationMapper().resolutions([
            ResolutionOption(id: "adjustable", kind: .moveUserAdjustableConstraint),
            ResolutionOption(id: "conflict", kind: .resolvePlacementConflict),
            ResolutionOption(id: "protected", kind: .allowProtectedTime),
            ResolutionOption(id: "search", kind: .searchLimitReached),
        ])

        #expect(mapped.map(\.id) == ["adjustable", "reduce-goals", "protected"])
    }

    @Test("A resolution no longer offers what the screen cannot do")
    func resolutionCopyMatchesWhatHappens() {
        let mapped = PlanningCommandPresentationMapper().resolutions([
            ResolutionOption(id: "search", kind: .searchLimitReached),
            ResolutionOption(id: "protected", kind: .allowProtectedTime),
        ])

        let reduceGoals = mapped.first { $0.id == "reduce-goals" }
        #expect(reduceGoals?.title == "이번 주 목표 줄이기")
        #expect(reduceGoals?.detail == "일정을 모두 넣을 수 없어요. 목표를 줄이면 계획을 다시 세워요.")
        let protected = mapped.first { $0.id == "protected" }
        #expect(protected?.title == "보호 일정 유지")
        #expect(protected?.detail == "시간이 모자라도 보호 일정에는 계획을 넣지 않아요.")
    }

    // MARK: - Fewer occurrences, not shorter ones (2026-11-22)
    //
    // A tight week places fewer occurrences, and none is shortened. The routines here store
    // reduced and minimum lengths below their one length, as every routine made before
    // 2026-11-22 does, and planning reads neither.

    @Test("A short week leaves out an occurrence instead of shortening any")
    func leavesOutInsteadOfShortening() async throws {
        let journey = try await PersonalMVPJourney.openWithThreeFreeHours()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let frequent = try await journey.shortenable("자주", area: area, occurrencesPerWeek: 3)
        let rare = try await journey.shortenable("가끔", area: area, occurrencesPerWeek: 1)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.lengths(of: frequent, in: proposal) == [60, 60])
        #expect(journey.lengths(of: rare, in: proposal) == [60])
        #expect(journey.leftOut(in: proposal) == [journey.commitmentID(of: frequent): 1])
    }

    @Test("The week that exposed the all-or-nothing plan leaves out one occurrence and shortens none")
    func theDenseWeekLeavesOutOne() async throws {
        let journey = try await PersonalMVPJourney.openDenseEvening()
        defer { journey.close() }
        let routines = try await journey.denseWeekRoutines()

        let proposal = try #require(await journey.primaryProposal())

        #expect(routines.map { journey.lengths(of: $0, in: proposal) } == [
            [110, 110, 110], [60, 60, 60], [90, 90, 90], [90, 90, 90], [60, 60], [60],
        ])
        #expect(journey.leftOut(in: proposal) == [journey.commitmentID(of: routines[1]): 1])
    }

    @Test("A week with room keeps every occurrence at its one length")
    func roomyWeekKeepsTheOneLength() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let routine = try await journey.shortenable("운동", area: area, occurrencesPerWeek: 3)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.lengths(of: routine, in: proposal) == [60, 60, 60])
    }

    @Test("Approving stores every occurrence at its one length")
    func approvalStoresTheOneLength() async throws {
        let journey = try await PersonalMVPJourney.openWithThreeFreeHours()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let frequent = try await journey.shortenable("자주", area: area, occurrencesPerWeek: 3)
        let rare = try await journey.shortenable("가끔", area: area, occurrencesPerWeek: 1)
        let proposal = try #require(await journey.primaryProposal())

        let stored = try await journey.storedOccurrences(approving: proposal)

        let whole = StoredOccurrence(.normal, minutes: 60)
        #expect(stored[frequent] == [whole, whole])
        #expect(stored[rare] == [whole])
    }

    @Test("Free time shorter than the one length holds no occurrence, whatever minimum is stored")
    func shorterFreeTimeHoldsNothing() async throws {
        let free = [(start: 9 * 60, end: 9 * 60 + 30)]
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: free,
            PersonalMVPJourney.saturday: free,
            PersonalMVPJourney.sunday: free,
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        let first = try await journey.shortenable("첫째", area: area, occurrencesPerWeek: 3)
        let second = try await journey.shortenable("둘째", area: area, occurrencesPerWeek: 3)

        let outcome = try await journey.dataSource.plan(journey.request)

        #expect(journey.scheduled(in: outcome).isEmpty)
        let proposal = try #require(await journey.primaryProposal())
        #expect(journey.leftOut(in: proposal) == [
            journey.commitmentID(of: first): 3,
            journey.commitmentID(of: second): 3,
        ])
    }

    @Test("Every routine's first occurrence is kept before another's second, at its one length")
    func firstOccurrencesAreKeptFirst() async throws {
        // Each day holds one occurrence, and the allocator, which counts minutes, grants all three.
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: [(start: 9 * 60, end: 10 * 60 + 30)],
            PersonalMVPJourney.saturday: [(start: 9 * 60, end: 10 * 60 + 30)],
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        let twice = try await journey.shortenable("두 번", area: area, occurrencesPerWeek: 2)
        let once = try await journey.shortenable("한 번", area: area, occurrencesPerWeek: 1)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.lengths(of: twice, in: proposal) == [60])
        #expect(journey.lengths(of: once, in: proposal) == [60])
        #expect(journey.leftOut(in: proposal) == [journey.commitmentID(of: twice): 1])
    }

    @Test("The routine higher in the list keeps the last place, at its one length")
    func listOrderKeepsTheLastPlace() async throws {
        // Ties must not fall to the random identity, so one pass would prove little.
        for attempt in 0 ..< 4 {
            // Saturday's half hour holds no occurrence and lets the allocator grant both.
            let journey = try await PersonalMVPJourney.openLeavingFree([
                PersonalMVPJourney.friday: [(start: 9 * 60, end: 10 * 60 + 30)],
                PersonalMVPJourney.saturday: [(start: 9 * 60, end: 9 * 60 + 30)],
            ])
            defer { journey.close() }
            let area = try await journey.area("생활")
            let first = try await journey.shortenable("먼저", area: area, occurrencesPerWeek: 1)
            let second = try await journey.shortenable("나중", area: area, occurrencesPerWeek: 1)

            let proposal = try #require(await journey.primaryProposal())

            #expect(journey.lengths(of: first, in: proposal) == [60], "attempt \(attempt)")
            #expect(journey.lengths(of: second, in: proposal) == [], "attempt \(attempt)")
        }
    }

    @Test("A routine in focus keeps its occurrences over one that is only maintained, at its one length")
    func focusKeepsItsOccurrences() async throws {
        let free = [(start: 9 * 60, end: 10 * 60 + 30)]
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: free,
            PersonalMVPJourney.saturday: free,
            PersonalMVPJourney.sunday: free,
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        let maintained = try await journey.shortenable("유지", area: area, occurrencesPerWeek: 1)
        let focused = try await journey.shortenable("집중", area: area, occurrencesPerWeek: 3)
        try await journey.confirmTarget(
            source: .routine(routineID: focused),
            target: .desired(.occurrences(try PlanningOccurrenceCount(3))),
            role: .focus
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.lengths(of: focused, in: proposal) == [60, 60, 60])
        #expect(journey.lengths(of: maintained, in: proposal) == [])
    }

    @Test("A day with only a short gap holds no occurrence, and the others keep their length")
    func aShortGapHoldsNothing() async throws {
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: [(start: 9 * 60, end: 10 * 60)],
            PersonalMVPJourney.saturday: [(start: 9 * 60, end: 10 * 60)],
            PersonalMVPJourney.sunday: [(start: 9 * 60, end: 9 * 60 + 20)],
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        let routine = try await journey.shortenable("운동", area: area, occurrencesPerWeek: 3)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.lengths(of: routine, in: proposal) == [60, 60])
        #expect(journey.leftOut(in: proposal) == [journey.commitmentID(of: routine): 1])
    }

    /// 2026-11-20: a 보호 일정 item's 카테고리 only colors it. Giving every item one leaves the plan,
    /// the planning revision, and each item's version as they were, so a proposal made before still
    /// applies.
    @Test("A 카테고리 on 보호 일정 changes neither the plan nor its revision, and an earlier proposal still applies")
    func protectedTimeCategoryLeavesPlanningAlone() async throws {
        let journey = try await PersonalMVPJourney.openWithThreeFreeHours()
        defer { journey.close() }
        try await journey.flexibleProtection(
            weekday: PersonalMVPJourney.friday,
            startMinute: 9 * 60,
            windowMinutes: 60,
            requiredMinutes: 15
        )
        let area = try await journey.area("생활")
        try await journey.routine("운동", area: area, minutes: 30, occurrencesPerWeek: 2)
        let before = try #require(await journey.primaryProposal())

        let owner = journey.persistence.planningOwner
        let patterns = try await owner.fetchRecurringTimePatterns()
        #expect(patterns.count > 1)
        for pattern in patterns {
            let receipt = try await owner.updateRecurringTimePattern(
                id: pattern.id,
                values: RecurringTimePatternWriteValues(
                    label: pattern.label,
                    kind: pattern.kind,
                    weekdays: pattern.weekdays,
                    timeShape: pattern.timeShape,
                    treatment: pattern.treatment,
                    activeStartDateKey: pattern.activeStartDateKey,
                    activeEndDateKey: pattern.activeEndDateKey,
                    travelBeforeMinutes: pattern.travelBeforeMinutes,
                    travelAfterMinutes: pattern.travelAfterMinutes,
                    origin: pattern.origin,
                    provenance: pattern.provenance,
                    lifeAreaID: area
                ),
                at: journey.now.addingTimeInterval(60)
            )
            #expect(receipt.updatedAt == pattern.updatedAt)
        }
        #expect(try await owner.fetchRecurringTimePatterns().allSatisfy { $0.lifeAreaID == area })

        let after = try #require(await journey.primaryProposal())
        #expect(after.revision == before.revision)
        #expect(after == before)
        guard case .applied = try await journey.approve(before) else {
            Issue.record("The proposal made before the 카테고리 changed did not apply")
            return
        }
    }

    /// 2026-11-21: a 카테고리's color only draws it. Planning reads a 카테고리's id and sort order
    /// (`PlanningRevisionGenerator`), never its color, and the color alone leaves the 카테고리's
    /// version and the 변경 기록 as they were, so a proposal made before still applies.
    @Test("A 카테고리's color changes neither the plan nor its revision, and an earlier proposal still applies")
    func categoryColorLeavesPlanningAlone() async throws {
        let journey = try await PersonalMVPJourney.openWithThreeFreeHours()
        defer { journey.close() }
        let areaID = try await journey.area("생활")
        try await journey.routine("운동", area: areaID, minutes: 30, occurrencesPerWeek: 2)
        let before = try #require(await journey.primaryProposal())

        let context = journey.persistence.container.mainContext
        let area = try #require(try context.fetch(FetchDescriptor<LifeArea>()).first { $0.id == areaID })
        #expect(area.colorHex == LifeAreaColor.presets[0].hex)
        let version = area.updatedAt
        let events = try context.fetchCount(FetchDescriptor<PlanningTrustEvent>())
        try LifeStructureService(context: context, operationalGate: journey.persistence.operationalGate)
            .updateLifeArea(
                area,
                name: area.name,
                symbolName: area.symbolName,
                color: LifeAreaColor(hex: "#F4D35E"),
                at: journey.now.addingTimeInterval(60)
            )
        #expect(area.colorHex == "#F4D35E")
        #expect(area.updatedAt == version)
        #expect(try context.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == events)

        let after = try #require(await journey.primaryProposal())
        #expect(after.revision == before.revision)
        #expect(after == before)
        guard case .applied = try await journey.approve(before) else {
            Issue.record("The proposal made before the color changed did not apply")
            return
        }
    }

    @Test("A flexible protection keeps its time while the occurrences keep their one length")
    func aFlexibleProtectionKeepsItsTime() async throws {
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: [(start: 19 * 60, end: 22 * 60)],
        ])
        defer { journey.close() }
        try await journey.flexibleProtection(
            weekday: PersonalMVPJourney.friday,
            startMinute: 19 * 60,
            windowMinutes: 60,
            requiredMinutes: 60
        )
        let area = try await journey.area("생활")
        let first = try await journey.shortenable("첫째", area: area, occurrencesPerWeek: 1)
        let second = try await journey.shortenable("둘째", area: area, occurrencesPerWeek: 1)
        let third = try await journey.shortenable("셋째", area: area, occurrencesPerWeek: 1)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.lengths(of: first, in: proposal) == [60])
        #expect(journey.lengths(of: second, in: proposal) == [60])
        #expect(journey.lengths(of: third, in: proposal) == [])
        let protected = try PlanningTimeInterval(
            start: PersonalMVPJourney.date(day: 6, hour: 19),
            end: PersonalMVPJourney.date(day: 6, hour: 20)
        )
        #expect(!proposal.scheduleCandidates.contains {
            $0.interval.start < protected.end && protected.start < $0.interval.end
        })
    }

    @Test("The dense week with a 유동 hour on each day and no 시간대 leaves out two occurrences and shortens none")
    func theDenseWeekWithAWholeDayFlexibleHour() async throws {
        let journey = try await PersonalMVPJourney.openDenseEvening()
        defer { journey.close() }
        try await journey.flexibleProtectionEveryDay(
            startMinute: 0, windowMinutes: 1_440, requiredMinutes: 60
        )
        let routines = try await journey.denseWeekRoutines()

        let proposal = try #require(await journey.primaryProposal())

        // 14 of 16 at their one length (15 with some shortened before 2026-11-22). 독서's fourth
        // goes first, being the only fourth occurrence, then 요가's third, the last third in the list.
        #expect(routines.map { journey.occurrences(of: $0, in: proposal) } == [3, 3, 3, 2, 2, 1])
        #expect(try journey.keepsTheOneLength(routines, in: proposal))
        #expect(journey.leftOut(in: proposal) == [
            journey.commitmentID(of: routines[1]): 1,
            journey.commitmentID(of: routines[3]): 1,
        ])
    }

    @Test("The dense week with a 유동 hour in 20:30–23:30 on each day leaves out two occurrences and shortens none")
    func theDenseWeekWithABandedFlexibleHour() async throws {
        let journey = try await PersonalMVPJourney.openDenseEvening()
        defer { journey.close() }
        // Thursday's only free time, 22:00–23:30, lies in this 시간대.
        try await journey.flexibleProtectionEveryDay(
            startMinute: 20 * 60 + 30, windowMinutes: 180, requiredMinutes: 60
        )
        let routines = try await journey.denseWeekRoutines()

        let proposal = try #require(await journey.primaryProposal())

        // 14 of 16 at their one length (15 with some shortened before 2026-11-22). 독서's fourth
        // goes first, being the only fourth occurrence, then 요가's third, the last third in the list.
        #expect(routines.map { journey.occurrences(of: $0, in: proposal) } == [3, 3, 3, 2, 2, 1])
        #expect(try journey.keepsTheOneLength(routines, in: proposal))
        #expect(journey.leftOut(in: proposal) == [
            journey.commitmentID(of: routines[1]): 1,
            journey.commitmentID(of: routines[3]): 1,
        ])
    }

    // Until 2026-11-25 these two and `routinesShortOfRoomShareIt` asked which routine to keep; 박건
    // then settled that routines at the same level share a tight week evenly, proposed at once.

    @Test("A horizon short of minutes shares the occurrences between same-level routines, whatever shorter lengths are stored")
    func aHorizonShortOfMinutesShares() async throws {
        let journey = try await PersonalMVPJourney.openWithThreeFreeHoursInTheHorizon()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let first = try await journey.shortenable("첫째", area: area, occurrencesPerWeek: 3)
        let second = try await journey.shortenable("둘째", area: area, occurrencesPerWeek: 3)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.lengths(of: first, in: proposal) == [60, 60])
        #expect(journey.lengths(of: second, in: proposal) == [60])
    }

    @Test("A horizon short of minutes shares the occurrences when nothing can be shortened")
    func aHorizonShortOfMinutesSharesWithoutShorterLengths() async throws {
        let journey = try await PersonalMVPJourney.openWithThreeFreeHoursInTheHorizon()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let first = try await journey.routine("첫째", area: area, minutes: 60, occurrencesPerWeek: 3)
        let second = try await journey.routine("둘째", area: area, minutes: 60, occurrencesPerWeek: 3)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.lengths(of: first, in: proposal) == [60, 60])
        #expect(journey.lengths(of: second, in: proposal) == [60])
    }

    @Test("With two days left, a routine keeps two occurrences at its one length")
    func twoDaysLeftKeepTwoOccurrences() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 7))
        defer { journey.close() }
        let area = try await journey.area("생활")
        let routine = try await journey.shortenable("운동", area: area, occurrencesPerWeek: 3)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.lengths(of: routine, in: proposal) == [60, 60])
    }

    @Test("Routines short of room share it at their one length, whatever shorter lengths are stored")
    func routinesShortOfRoomShareIt() async throws {
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: [(start: 9 * 60, end: 10 * 60)],
            PersonalMVPJourney.saturday: [(start: 9 * 60, end: 10 * 60)],
        ])
        defer { journey.close() }
        for weekday in [PersonalMVPJourney.monday, PersonalMVPJourney.tuesday, PersonalMVPJourney.wednesday] {
            try await journey.leaveFree(weekday: weekday, [])
        }
        let area = try await journey.area("생활")
        // Forty minutes each would fit the two free hours by count, but no day holds two.
        let twice = try await journey.routine(
            "두 번", area: area, normal: 60, reduced: 60, minimum: 40, occurrencesPerWeek: 2
        )
        let once = try await journey.routine(
            "한 번", area: area, normal: 60, reduced: 60, minimum: 40, occurrencesPerWeek: 1
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.lengths(of: twice, in: proposal) == [60])
        #expect(journey.lengths(of: once, in: proposal) == [60])
    }

    @Test("An approved block stays where it is, and a new occurrence with no room at its length is left out")
    func anApprovedBlockStaysAndTheNewOccurrenceIsLeftOut() async throws {
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: [(start: 9 * 60, end: 10 * 60)],
            PersonalMVPJourney.saturday: [(start: 9 * 60, end: 9 * 60 + 30)],
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        try await journey.routine("이미 있음", area: area, minutes: 30, occurrencesPerWeek: 1)
        let existing = try #require(await journey.primaryProposal())
        #expect(try await journey.approvedBlockIDs(existing).count == 1)
        let added = try await journey.shortenable("새 루틴", area: area, occurrencesPerWeek: 1)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.lengths(of: added, in: proposal) == [])
        #expect(proposal.existingBlockChanges.isEmpty)
        #expect(journey.leftOut(in: proposal) == [journey.commitmentID(of: added): 1])
    }

    @Test("A required routine keeps its length while a desired one gives way")
    func aRequiredRoutineKeepsItsLength() async throws {
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: [(start: 9 * 60, end: 10 * 60)],
            PersonalMVPJourney.saturday: [(start: 9 * 60, end: 10 * 60)],
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        let required = try await journey.shortenable("필수", area: area, occurrencesPerWeek: 2)
        let desired = try await journey.shortenable("희망", area: area, occurrencesPerWeek: 1)
        try await journey.confirmTarget(
            source: .routine(routineID: required),
            target: .desired(.occurrences(try PlanningOccurrenceCount(2))),
            strength: .required
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.lengths(of: required, in: proposal) == [60, 60])
        #expect(journey.lengths(of: desired, in: proposal) == [])
    }

    @Test("A required routine that cannot fit at its length is reported, not shortened")
    func aRequiredRoutineThatCannotFitIsReported() async throws {
        let free = [(start: 9 * 60, end: 10 * 60 + 30)]
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: free,
            PersonalMVPJourney.saturday: free,
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        // Each day holds one occurrence at its length and two at 30 minutes.
        for title in ["첫째", "둘째"] {
            let routine = try await journey.shortenable(title, area: area, occurrencesPerWeek: 2)
            try await journey.confirmTarget(
                source: .routine(routineID: routine),
                target: .desired(.occurrences(try PlanningOccurrenceCount(2))),
                strength: .required
            )
        }

        let outcome = try await journey.dataSource.plan(journey.request)

        #expect(journey.scheduled(in: outcome).allSatisfy { $0.interval.durationMinutes == 60 })
        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("A required routine that cannot fit at its length must stop the plan, got \(outcome)")
            return
        }
        #expect(PlanningCommandPresentationMapper().resolutions(options).map(\.id).contains("reduce-goals"))
    }

    /// Before, `RoutineOccurrenceDayFit` dropped the third occurrence of a required routine and
    /// nothing said so: the screen read "계획을 세우는 데 문제가 없어요."
    @Test("A required routine short of days is reported as short of days, and what fits is proposed whole")
    func aRequiredRoutineShortOfDaysIsReported() async throws {
        let free = [(start: 9 * 60, end: 11 * 60)]
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: free,
            PersonalMVPJourney.saturday: free,
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        let routine = try await journey.routine("필수", area: area, minutes: 60, occurrencesPerWeek: 3)
        try await journey.confirmTarget(
            source: .routine(routineID: routine),
            target: .desired(.occurrences(try PlanningOccurrenceCount(3))),
            strength: .required
        )

        let proposal = try #require(await journey.primaryProposal())
        #expect(journey.lengths(of: routine, in: proposal) == [60, 60])

        let shortfall = [RoutineDayShortfall(
            commitmentID: journey.commitmentID(of: routine),
            occurrences: try PlanningOccurrenceCount(1)
        )]
        let profiles = try await journey.session().context.timeState.temporalPressure.profiles
        for scope in [PressureScope.requiredOnly, .committedMinimums, .desiredPlan] {
            let profile = try #require(profiles.first { $0.scope == scope })
            #expect(profile.routineDayShortfalls == shortfall, "\(scope)")
            #expect(profile.level == .atRisk, "\(scope)")
        }
        let command = try await journey.command()
        let attention = try #require(command.attention.first { $0.id == "routine-day-shortfall" })
        #expect(attention.title == "이번 주에 넣을 날이 모자라요")
        #expect(attention.detail == "필수 1회는 넣을 날이 없어요. 루틴은 하루에 한 번, 한 회 시간 그대로만 잡을 수 있어요.")
    }

    /// Before 2026-11-22 the second routine's second occurrence shortened to 30 minutes here.
    @Test("A minimum-count occurrence that cannot fit at its length is reported, not shortened")
    func aMinimumCountThatCannotFitIsReported() async throws {
        let free = [(start: 9 * 60, end: 10 * 60 + 30)]
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: free,
            PersonalMVPJourney.saturday: free,
            PersonalMVPJourney.sunday: free,
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        let first = try await journey.shortenable("첫째", area: area, occurrencesPerWeek: 2)
        let second = try await journey.shortenable("둘째", area: area, occurrencesPerWeek: 2)
        for routine in [first, second] {
            try await journey.confirmTarget(
                source: .routine(routineID: routine),
                target: .band(try AllocationTargetBand(
                    minimum: .occurrences(try PlanningOccurrenceCount(2)),
                    desired: .occurrences(try PlanningOccurrenceCount(2))
                ))
            )
        }

        let outcome = try await journey.dataSource.plan(journey.request)

        #expect(journey.scheduled(in: outcome).allSatisfy { $0.interval.durationMinutes == 60 })
        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("A minimum that cannot fit at its length must stop the plan, got \(outcome)")
            return
        }
        #expect(PlanningCommandPresentationMapper().resolutions(options).map(\.id).contains("reduce-goals"))
    }

    /// Before 2026-11-22 the 20 minutes held a 15-minute occurrence on each day, and the plan
    /// stopped because four did not fit. Now no day is long enough for the one length, so the
    /// minimum is short of days and is reported as such.
    @Test("A minimum-count occurrence with no day long enough for its length is reported as short of days")
    func aMinimumCountWithNoDayIsReported() async throws {
        let free = [(start: 9 * 60, end: 9 * 60 + 20)]
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: free,
            PersonalMVPJourney.saturday: free,
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        var routines: [UUID] = []
        for title in ["첫째", "둘째"] {
            let routine = try await journey.shortenable(title, area: area, occurrencesPerWeek: 2)
            try await journey.confirmTarget(
                source: .routine(routineID: routine),
                target: .band(try AllocationTargetBand(
                    minimum: .occurrences(try PlanningOccurrenceCount(2)),
                    desired: .occurrences(try PlanningOccurrenceCount(2))
                ))
            )
            routines.append(routine)
        }

        let outcome = try await journey.dataSource.plan(journey.request)
        let profiles = try await journey.session().context.timeState.temporalPressure.profiles
        let minimum = try #require(profiles.first { $0.scope == .committedMinimums })
        let attention = try await journey.command().attention

        let expected = Set(try routines.map {
            RoutineDayShortfall(
                commitmentID: journey.commitmentID(of: $0),
                occurrences: try PlanningOccurrenceCount(2)
            )
        })
        #expect(journey.scheduled(in: outcome).isEmpty)
        #expect(Set(minimum.routineDayShortfalls) == expected)
        #expect(attention.contains { $0.id == "routine-day-shortfall" })
    }

    /// Before 2026-11-22 the ordinary plan counted Saturday's 20 minutes as a day for a
    /// shortened occurrence, and a Work Item request did not.
    @Test("Every plan counts a routine's days at its one length")
    func everyPlanCountsDaysAtTheOneLength() async throws {
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: [(start: 9 * 60, end: 10 * 60)],
            PersonalMVPJourney.saturday: [(start: 9 * 60, end: 9 * 60 + 20)],
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        try await journey.shortenable("운동", area: area, occurrencesPerWeek: 2)
        let report = try await journey.workItem("보고서", minutes: 30, area: area)
        func routineOccurrences(_ request: PlanningRequest) async throws -> Int {
            try await journey.dataSource.load(request).build.context.workGraph.items.filter {
                if case .routineOccurrence = $0.source { return true }
                return false
            }.count
        }

        let requested = PlanningRequest(
            now: journey.now,
            horizon: journey.request.horizon,
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: try WorkItemPlanningRequest(
                source: .standaloneWorkItem(workItemID: report, lifeAreaID: area),
                requestedDuration: PlanningDuration(minutes: 30),
                selectedPeriod: PlanningTimeInterval(
                    start: journey.now,
                    end: journey.request.horizon.end
                )
            )
        )

        #expect(try await routineOccurrences(journey.request) == 1)
        #expect(try await routineOccurrences(requested) == 1)
    }

    @Test("A completed shortened occurrence does not lower a routine's planned length")
    func aShortenedCompletionKeepsThePlannedLength() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 7))
        defer { journey.close() }
        let area = try await journey.area("생활")
        let routine = try await journey.shortenable("운동", area: area, occurrencesPerWeek: 4)
        for day in 2 ... 4 {
            try await journey.completedOccurrence(
                of: routine,
                at: PersonalMVPJourney.date(day: day, hour: 10),
                variant: .minimum,
                plannedMinutes: 15,
                actualMinutes: 15
            )
        }

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.lengths(of: routine, in: proposal) == [60])
    }

    @Test("A completed normal occurrence still calibrates a routine's planned length")
    func aNormalCompletionStillCalibratesThePlannedLength() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 7))
        defer { journey.close() }
        let area = try await journey.area("생활")
        let routine = try await journey.shortenable("운동", area: area, occurrencesPerWeek: 4)
        for day in 2 ... 4 {
            try await journey.completedOccurrence(
                of: routine,
                at: PersonalMVPJourney.date(day: day, hour: 10),
                plannedMinutes: 60,
                actualMinutes: 45
            )
        }

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.lengths(of: routine, in: proposal) == [45])
    }

    @Test("Planning again after a week that left an occurrence out changes nothing and shortens nothing")
    func replanningAfterLeavingOutChangesNothing() async throws {
        let journey = try await PersonalMVPJourney.openWithThreeFreeHours()
        defer { journey.close() }
        let area = try await journey.area("생활")
        try await journey.shortenable("자주", area: area, occurrencesPerWeek: 3)
        try await journey.shortenable("가끔", area: area, occurrencesPerWeek: 1)
        let proposal = try #require(await journey.primaryProposal())
        #expect(try await journey.approvedBlockIDs(proposal).count == 3)

        let again = try #require(await journey.primaryProposal())

        #expect(again.scheduleCandidates.isEmpty)
    }

    /// Before 2026-11-22 this held four occurrences shortened to 15 minutes in two 30-minute
    /// gaps. At a length that fits, two 30-minute occurrences share each hour.
    @Test("Planning again after leaving an occurrence out finds nothing more")
    func replanningAfterLeavingOutFindsNothingMore() async throws {
        // The twenty-minute gaps hold no occurrence and let the allocator grant all six.
        let free = [(start: 9 * 60, end: 10 * 60), (start: 11 * 60, end: 11 * 60 + 20)]
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: free,
            PersonalMVPJourney.saturday: free,
            PersonalMVPJourney.sunday: [(start: 9 * 60, end: 9 * 60 + 20)],
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        for title in ["첫째", "둘째", "셋째"] {
            try await journey.routine(title, area: area, minutes: 30, occurrencesPerWeek: 2)
        }
        let proposal = try #require(await journey.primaryProposal())
        #expect(proposal.scheduleCandidates.allSatisfy { $0.interval.durationMinutes == 30 })
        #expect(try await journey.approvedBlockIDs(proposal).count == 4)

        let again = try #require(await journey.primaryProposal())

        #expect(again.scheduleCandidates.isEmpty)
    }

    /// With shortening (before 2026-11-22), the new occurrence would have taken Sunday's 30
    /// minutes while the approved one moved to Saturday.
    @Test("A plan that moves an approved occurrence keeps its length and shortens no new one")
    func aMoveKeepsItsLengthAndShortensNothing() async throws {
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: [(start: 9 * 60, end: 10 * 60)],
            PersonalMVPJourney.saturday: [(start: 9 * 60, end: 10 * 60)],
            PersonalMVPJourney.sunday: [(start: 9 * 60, end: 9 * 60 + 30)],
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        let routine = try await journey.shortenable("운동", area: area, occurrencesPerWeek: 2)
        let approved = try journey.approvedOccurrence(
            of: routine, at: PersonalMVPJourney.date(day: 6, hour: 9), minutes: 60
        )
        try await journey.fixedBlock(
            "약속",
            from: PersonalMVPJourney.date(day: 6, hour: 9),
            to: PersonalMVPJourney.date(day: 6, hour: 10)
        )

        let proposal = try #require(await journey.primaryProposal())

        let moves = Dictionary(uniqueKeysWithValues: proposal.existingBlockChanges.map {
            ($0.blockID, $0.after)
        })
        #expect(moves == [approved: try PlanningTimeInterval(
            start: PersonalMVPJourney.date(day: 7, hour: 9),
            end: PersonalMVPJourney.date(day: 7, hour: 10)
        )])
        #expect(journey.lengths(of: routine, in: proposal) == [])
        #expect(journey.leftOut(in: proposal) == [journey.commitmentID(of: routine): 1])
    }

    @Test("A placed occurrence at its one length counts as planned in the projected state")
    func aPlacedOccurrenceCountsAsPlanned() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("생활")
        try await journey.shortenable("운동", area: area, occurrencesPerWeek: 3)
        let proposal = try #require(await journey.primaryProposal())
        let context = try await journey.dataSource.load(journey.request).build.context

        let simulated = try ProposalSimulator().simulate(
            candidate: journey.draft(of: proposal, candidates: proposal.scheduleCandidates),
            in: context
        )

        #expect(proposal.scheduleCandidates.count == 3)
        #expect(simulated.projectedWorkGraph.items.isEmpty)
        #expect(simulated.projectedDemandEstimates.isEmpty)
    }

    @Test("Validation rejects a block longer than the routine's one length")
    func validationChecksTheOneLength() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("생활")
        try await journey.shortenable("운동", area: area, occurrencesPerWeek: 3)
        let proposal = try #require(await journey.primaryProposal())
        let longer = try #require(proposal.scheduleCandidates.first)
        let context = try await journey.dataSource.load(journey.request).build.context
        let candidates = try proposal.scheduleCandidates.map { value in
            guard value.workItemID == longer.workItemID else { return value }
            return ScheduleCandidate(
                commitmentID: value.commitmentID,
                workItemID: value.workItemID,
                allocationGrantKey: value.allocationGrantKey,
                allocatedAmount: value.allocatedAmount,
                interval: try PlanningTimeInterval(
                    start: value.interval.start,
                    end: value.interval.end.addingTimeInterval(60)
                ),
                tier: value.tier,
                reasons: value.reasons
            )
        }

        let result = ProposalValidator().validate(
            candidate: try ProposalSimulator().simulate(
                candidate: journey.draft(of: proposal, candidates: candidates),
                in: context
            ),
            in: context
        )

        guard case .invalid(let failures) = result else {
            Issue.record("A block longer than its one length must not validate")
            return
        }
        #expect(failures.contains(.allocationAmountMismatch(longer.workItemID)))
    }

    // MARK: - What a proposal says about routine lengths

    @Test("A proposal names what it left out, and nothing as shortened")
    func proposalNamesWhatItLeftOutAndNothingShortened() async throws {
        let journey = try await PersonalMVPJourney.openWithThreeFreeHours()
        defer { journey.close() }
        let area = try await journey.area("생활")
        try await journey.shortenable("자주", area: area, occurrencesPerWeek: 3)
        try await journey.shortenable("가끔", area: area, occurrencesPerWeek: 1)
        let proposal = try #require(await journey.primaryProposal())

        let review = try await journey.review(proposal)

        #expect(review.tradeoffs.contains("자주 1회 못 넣음"))
        #expect(!review.tradeoffs.contains { $0.contains("줄임") })
    }

    @Test("Routines with the same title keep their own left-out lines")
    func sameTitledRoutinesKeepTheirOwnLines() async throws {
        // The 45-minute gaps hold no occurrence and let the allocator grant all three.
        let gap = (start: 11 * 60, end: 11 * 60 + 45)
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: [(start: 9 * 60, end: 10 * 60), gap],
            PersonalMVPJourney.saturday: [gap],
            PersonalMVPJourney.sunday: [gap],
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        for _ in 0 ..< 3 {
            try await journey.shortenable("운동", area: area, occurrencesPerWeek: 1)
        }
        let proposal = try #require(await journey.primaryProposal())

        let review = try await journey.review(proposal)

        #expect(review.tradeoffs.filter { $0.hasSuffix("못 넣음") } == [
            "운동 1회 못 넣음", "운동 1회 못 넣음",
        ])
    }

    @Test("A proposal at normal lengths names nothing as shortened")
    func normalLengthsNameNothing() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("생활")
        try await journey.shortenable("운동", area: area, occurrencesPerWeek: 3)
        let proposal = try #require(await journey.primaryProposal())

        let review = try await journey.review(proposal)

        #expect(!review.tradeoffs.contains { $0.hasSuffix("줄임") })
    }

    // MARK: + 일정 is no 할 일 (2026-11-23)

    /// Before 2026-11-23 a 카테고리 goal made the passed 일정 a commitment and work to place again,
    /// and as it has no 예상 시간, the plan asked for one.
    @Test("A passed 일정 in a 카테고리 with a goal is no commitment, no work, and no goal to edit")
    func aPassedScheduleEntryIsNoTaskDemand() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("생활")
        try await journey.confirmTarget(source: .lifeArea(lifeAreaID: area), target: .none, role: .focus)
        let visit = try await journey.scheduleEntry(
            "병원 진료",
            placement: .standalone(lifeAreaID: area),
            from: PersonalMVPJourney.date(day: 4, hour: 10),
            to: PersonalMVPJourney.date(day: 4, hour: 11)
        )
        // Due Saturday, so it joins the week at the 카테고리 goal's level (step 1); a 카테고리 goal
        // alone no longer makes a task part of the week.
        let report = try await journey.workItem("보고서", minutes: 60, area: area, deadline: journey.dueOn(day: 7))

        let context = try await journey.session().context
        #expect(!context.commitments.contains { $0.source == .workItem(workItemID: visit.workItemID) })
        #expect(context.commitments.contains {
            $0.source == .workItem(workItemID: report) && $0.policy.role == .focus
        })
        #expect(journey.workItems(for: visit.workItemID, in: context).isEmpty)
        #expect(journey.workItems(for: report, in: context).count == 1)
        let command = try await journey.command()
        #expect(!command.intentCatalog.contains { $0.source == .workItem(workItemID: visit.workItemID) })
        #expect(!command.attention.contains { $0.id == "incomplete-evidence" })

        // Plan health and replan-need read the same context, and find nothing of it to place again.
        let feedback = try #require(journey.dataSource.executionFeedback)
        let evaluation = try await feedback.evaluate(ExecutionFeedbackRequest(
            planningRequest: journey.request,
            triggerSource: .scheduleChanged
        )).evaluation
        #expect(journey.workItems(for: visit.workItemID, in: evaluation.build.context).isEmpty)
        #expect(evaluation.planHealth.issues.isEmpty)
        #expect(evaluation.assessment.level == .none)
    }

    /// Before 2026-11-23 the passed 면담 was a step of the project to place again, and as it has
    /// no 예상 시간, the plan stopped to ask for one instead of placing 발표 자료.
    @Test("A passed 일정 of a project is not placed again, and the 할 일 beside it is")
    func aPassedProjectScheduleEntryIsNotPlacedAgain() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("학업")
        let project = try await journey.project("인공지능종합설계", area: area)
        try await journey.confirmTarget(
            source: .project(projectID: project),
            target: .desired(.duration(try PlanningDuration(minutes: 60))),
            role: .focus
        )
        let meeting = try await journey.scheduleEntry(
            "교수님 면담",
            placement: .project(projectID: project),
            from: PersonalMVPJourney.date(day: 4, hour: 15),
            to: PersonalMVPJourney.date(day: 4, hour: 16)
        )
        let slides = try await journey.step("발표 자료", minutes: 60, project: project)

        let context = try await journey.session().context
        #expect(journey.workItems(for: meeting.workItemID, in: context).isEmpty)
        let slidesWork = try #require(journey.workItems(for: slides, in: context).first)
        let proposal = try #require(await journey.primaryProposal())
        #expect(proposal.scheduleCandidates.map(\.workItemID) == [slidesWork.id])
    }

    @Test("A 시간 잡기 request for an 일정 is refused, and one for a 할 일 is planned")
    func aRequestForAScheduleEntryIsRefused() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let visit = try await journey.scheduleEntry(
            "병원 진료",
            placement: .standalone(lifeAreaID: area),
            from: PersonalMVPJourney.date(day: 6, hour: 10),
            to: PersonalMVPJourney.date(day: 6, hour: 11)
        )
        let report = try await journey.workItem("보고서", minutes: 60, area: area)
        func request(for id: UUID) throws -> PlanningRequest {
            PlanningRequest(
                now: journey.now,
                horizon: journey.request.horizon,
                capacityAuthority: .userRequestedCandidateTime,
                workItemRequest: try WorkItemPlanningRequest(
                    source: .standaloneWorkItem(workItemID: id, lifeAreaID: area),
                    requestedDuration: try PlanningDuration(minutes: 60),
                    selectedPeriod: try PlanningTimeInterval(
                        start: PersonalMVPJourney.date(day: 6, hour: 13),
                        end: PersonalMVPJourney.date(day: 6, hour: 18)
                    )
                )
            )
        }

        await #expect(throws: PlanningError.invalidRequest) {
            _ = try await journey.dataSource.plan(try request(for: visit.workItemID))
        }
        guard case .proposals = try await journey.dataSource.plan(try request(for: report)) else {
            Issue.record("A request for a 할 일 must be planned")
            return
        }
    }

    @Test("An 일정's block stays a fixed block the plan works around")
    func aScheduleEntrysBlockStaysFixed() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let visit = try await journey.scheduleEntry(
            "병원 진료",
            placement: .standalone(lifeAreaID: area),
            from: PersonalMVPJourney.date(day: 6, hour: 10),
            to: PersonalMVPJourney.date(day: 6, hour: 11)
        )

        let context = try await journey.session().context
        let block = try #require(
            context.resources.existingBlocks.first { $0.blockID == visit.scheduledBlockID }
        )
        #expect(block.policy == .immutable)
        #expect(block.occupiesCapacity)
    }

    // MARK: - Pinned blocks (step 2 S3, rule 8)
    //
    // A Marune plan the user moved or resized in its detail is pinned: planning never moves, rests, or
    // shortens it until the user lets Marune move it again.

    @Test("계획 세우기 and the plan adjustment review move the plan beside a pinned block, never the pinned one")
    func planningLeavesAPinnedBlockWhereItIs() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        let owner = journey.persistence.planningOwner
        let created = try await journey.approvedBlockIDs(try #require(await journey.primaryProposal()))
        let friday = try #require(try await journey.block(on: 6, among: created))
        let other = try #require(try await journey.block(on: 7, among: created))
        // The user moves Friday's occurrence an hour later in its detail, which pins it.
        let pinned = try await journey.changeTime(
            of: friday.id, to: friday.plannedStart.addingTimeInterval(3_600), minutes: 30
        )
        #expect(pinned.approvalSource == .planningProposal)
        #expect(pinned.isUserLocked)
        // Then something fixed stands over both occurrences.
        try await journey.fixedBlock("약속", from: pinned.plannedStart, to: pinned.plannedEnd)
        try await journey.fixedBlock("약속", from: other.plannedStart, to: other.plannedEnd)

        let proposal = try #require(await journey.primaryProposal())
        #expect(proposal.existingBlockChanges.map(\.blockID) == [other.id])
        #expect(proposal.existingBlockCancellations.isEmpty)

        let coordinator = try journey.feedbackCoordinator()
        let review = try #require(await coordinator.openFreshPlanAdjustmentReview())
        guard case .proposals(let set) = review.outcome, let adjustment = set.primary else {
            Issue.record("Expected an adjustment that moves the plan beside the pinned one, got \(review.outcome)")
            return
        }
        #expect(adjustment.existingBlockChanges.map(\.blockID) == [other.id])
        #expect(adjustment.existingBlockCancellations.isEmpty)
        guard case .applied = try await journey.approve(adjustment, context: .adaptive(review.assessment)) else {
            Issue.record("Expected the adjustment to apply")
            return
        }
        #expect(try await owner.fetchBlock(id: pinned.id) == pinned)
    }

    @Test("An occurrence pinned where nothing else is free is never cancelled for lack of a place")
    func aPinnedOccurrenceIsNeverCancelled() async throws {
        let journey = try await PersonalMVPJourney.open(
            now: PersonalMVPJourney.date(day: 7, hour: 14, minute: 30)
        )
        defer { journey.close() }
        try await journey.leaveFree(weekday: PersonalMVPJourney.saturday, [(15 * 60, 17 * 60)])
        try await journey.leaveFree(weekday: PersonalMVPJourney.sunday, [])
        let area = try await journey.area("취미")
        let routine = try await journey.routine("뜨개질", area: area, minutes: 60, occurrencesPerWeek: 1)
        let placed = try journey.approvedOccurrence(
            of: routine, at: PersonalMVPJourney.date(day: 7, hour: 15), minutes: 60
        )
        let pinned = try await journey.changeTime(
            of: placed, to: PersonalMVPJourney.date(day: 7, hour: 16), minutes: 60
        )
        // A fixed block then takes all the free time left, the pinned occurrence's too. An occurrence
        // planning may move has no place left there and is cancelled (`aCancellationOnlyAdjustmentIsProposed`).
        try await journey.fixedBlock(
            "직접 일정",
            from: PersonalMVPJourney.date(day: 7, hour: 15),
            to: PersonalMVPJourney.date(day: 7, hour: 17)
        )

        let coordinator = try journey.feedbackCoordinator()
        coordinator.refreshPlanAdjustmentNeed()
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.state == .quiet)
        let proposal = await journey.primaryProposal()
        #expect(proposal?.existingBlockCancellations.isEmpty ?? true)
        #expect(proposal?.existingBlockChanges.isEmpty ?? true)
        #expect(try await journey.persistence.planningOwner.fetchBlock(id: pinned.id) == pinned)
    }

    @Test("A released block can be moved by planning again")
    func aReleasedBlockMovesAgain() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        let owner = journey.persistence.planningOwner
        let created = try await journey.approvedBlockIDs(try #require(await journey.primaryProposal()))
        let friday = try #require(try await journey.block(on: 6, among: created))
        let pinned = try await journey.changeTime(
            of: friday.id, to: friday.plannedStart.addingTimeInterval(3_600), minutes: 30
        )
        #expect(pinned.isUserLocked)

        // Its detail's "Marune에게 다시 맡기기" clears the lock in place, as a lock change.
        let released = try await owner.releasePinnedBlock(
            id: pinned.id, expectedUpdatedAt: pinned.updatedAt, at: journey.now
        )
        #expect(released.id == pinned.id)
        #expect(!released.isUserLocked)
        #expect(released.approvalSource == .planningProposal)
        #expect(released.plannedStart == pinned.plannedStart)
        #expect(released.plannedEnd == pinned.plannedEnd)
        guard case .valid(.manualSchedule(let payload))
                = try await owner.fetchPlanningTrustEvents(limit: 1).events.first?.decoded else {
            Issue.record("Expected a manual schedule event for the release")
            return
        }
        #expect(payload.mutations.map(\.operation) == [.lockChange])
        #expect(payload.mutations.first?.beforeLocked == true)
        #expect(payload.mutations.first?.afterLocked == false)

        try await journey.fixedBlock("새 약속", from: released.plannedStart, to: released.plannedEnd)
        let proposal = try #require(await journey.primaryProposal())
        #expect(proposal.existingBlockChanges.map(\.blockID) == [released.id])
    }

    @Test("The next plan's occurrences take the routine's 한 회 시간, whatever length one was given")
    func theNextPlanTakesTheOneLength() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let area = try await journey.area("건강")
        let routine = try await journey.routine("운동", area: area, minutes: 30, occurrencesPerWeek: 2)
        let created = try await journey.approvedBlockIDs(try #require(await journey.primaryProposal()))
        let friday = try #require(try await journey.block(on: 6, among: created))
        // The user gives Friday's occurrence 45 minutes in its detail.
        let longer = try await journey.changeTime(of: friday.id, to: friday.plannedStart, minutes: 45)
        #expect(longer.routineOccurrence?.plannedMinutesSnapshot == 45)

        try await journey.editWeeklyTarget(of: routine, to: 3)
        let proposal = try #require(await journey.primaryProposal())

        #expect(try await journey.storedOccurrences(approving: proposal)
            == [routine: [StoredOccurrence(.normal, minutes: 30)]])
        let stored = try journey.persistence.container.mainContext.fetch(FetchDescriptor<Routine>())
        #expect(stored.first { $0.id == routine }?.normalMinutes == 30)
    }
}

/// The Saturday 2026-11-07, where one occurrence with no place left stopped
/// the whole plan (2026-11-08).
@Suite("An occurrence with no place left")
@MainActor
struct UnplaceableOccurrenceJourneyTests {
    @Test("A new block moves what can move and cancels only the occurrence with no place left")
    func onlyTheOccurrenceWithNoPlaceIsCancelled() async throws {
        let (journey, week) = try await PersonalMVPJourney.openDisplacedSaturday()
        defer { journey.close() }

        let outcome = try await journey.dataSource.plan(journey.request)
        guard case .proposals(let set) = outcome, let proposal = set.primary else {
            Issue.record("Expected one proposal, got \(outcome)")
            return
        }

        #expect(proposal.validation == .valid)
        #expect(proposal.existingBlockCancellations.map(\.blockID) == [week.reading])
        #expect(proposal.existingBlockCancellations.map(\.reason) == [.noLegalPlacement])
        let moves = Dictionary(uniqueKeysWithValues: proposal.existingBlockChanges.map {
            ($0.blockID, $0.after)
        })
        #expect(moves == [
            week.calligraphy: try PlanningTimeInterval(
                start: PersonalMVPJourney.date(day: 8, hour: 15, minute: 30),
                end: PersonalMVPJourney.date(day: 8, hour: 16, minute: 30)
            ),
            week.knitting: try PlanningTimeInterval(
                start: PersonalMVPJourney.date(day: 8, hour: 19),
                end: PersonalMVPJourney.date(day: 8, hour: 20)
            ),
        ])
    }

    @Test("The proposal shows the cancelled occurrence and names it as left out before approval")
    func reviewShowsTheCancellation() async throws {
        let (journey, week) = try await PersonalMVPJourney.openDisplacedSaturday()
        defer { journey.close() }
        let proposal = try #require(await journey.primaryProposal())

        let review = try await journey.review(proposal)

        #expect(review.hasScheduleChanges)
        #expect(review.summary == "새 계획 0개, 이동 2개, 쉬는 회차 1개를 검토해 주세요.")
        #expect(review.cancelledCount == 1)
        // Sunday's 독서 is the only one of seven this week that stays.
        #expect(review.tradeoffs.contains("독서 연습 6회 못 넣음"))
        let cancelled = review.overlayItems.filter { $0.kind == .draftCancelled }
        #expect(cancelled.map(\.relatedBlockID) == [week.reading])
        #expect(cancelled.map(\.title) == ["독서 연습"])
        #expect(DraftCalendarOverlayKind.draftCancelled.label == "이번 주 쉼")
    }

    @Test("Approving cancels that occurrence, keeps its history, and records why")
    func approvingCancelsAndKeepsHistory() async throws {
        let (journey, week) = try await PersonalMVPJourney.openDisplacedSaturday()
        defer { journey.close() }
        let proposal = try #require(await journey.primaryProposal())

        guard case .applied(let success) = try await journey.approve(proposal) else {
            Issue.record("Expected the proposal to apply")
            return
        }

        #expect(success.cancelledBlockIDs == [week.reading])
        #expect(Set(success.movedBlockIDs) == [week.calligraphy, week.knitting])
        let reading = try await journey.persistence.planningOwner.fetchBlock(id: week.reading)
        #expect(reading.planState == .cancelled)
        #expect(reading.plannedStart == PersonalMVPJourney.date(day: 7, hour: 15, minute: 20))
        let events = try await journey.persistence.planningOwner
            .fetchPlanningTrustEvents(limit: 50).events
        let payloads = events.compactMap { event -> PlanningTrustScheduleProposalPayload? in
            guard case .valid(.scheduleProposal(let payload)) = event.decoded else { return nil }
            return payload
        }
        let payload = try #require(payloads.first)
        #expect(payloads.count == 1)
        #expect(payload.payloadVersion == PlanningTrustScheduleProposalPayload.v2Version)
        #expect(payload.cancelled?.map(\.blockID) == [week.reading])
        #expect(payload.cancelled?.map(\.reason) == [.noLegalPlacement])

        // Nothing is left to change, and the cancelled occurrence does not come back.
        let again = try #require(await journey.primaryProposal())
        #expect(again.existingBlockChanges.isEmpty)
        #expect(again.existingBlockCancellations.isEmpty)
    }

    @Test("An occurrence its minimum still needs is never cancelled, so the plan still stops")
    func aMinimumOccurrenceIsNeverCancelled() async throws {
        let (journey, _) = try await PersonalMVPJourney.openDisplacedSaturday(readingMinimum: 2)
        defer { journey.close() }

        let outcome = try await journey.dataSource.plan(journey.request)

        guard case .resolutionRequired = outcome else {
            Issue.record("Expected the plan to stop, got \(outcome)")
            return
        }
    }

    @Test("Without candidate time nothing is cancelled for lack of a place")
    func explicitFactsAloneCancelNothing() async throws {
        let (journey, _) = try await PersonalMVPJourney.openDisplacedSaturday()
        defer { journey.close() }
        let request = PlanningRequest(
            now: journey.request.now,
            horizon: journey.request.horizon,
            capacityAuthority: .explicitFactsOnly
        )

        let outcome = try await journey.dataSource.plan(request)

        if case .proposals(let set) = outcome {
            let proposals = (set.primary.map { [$0] } ?? []) + set.alternatives
            #expect(proposals.allSatisfy { $0.existingBlockCancellations.isEmpty })
        }
    }

    @Test("An occurrence that still has a place cannot be cancelled for lack of one")
    func aPlaceableOccurrenceCannotBeCancelled() async throws {
        let (journey, week) = try await PersonalMVPJourney.openDisplacedSaturday()
        defer { journey.close() }
        let proposal = try #require(await journey.primaryProposal())
        let reading = try #require(proposal.existingBlockCancellations.first)
        let context = try await journey.session().context
        let calligraphy = ExistingBlockCancellation(
            blockID: week.calligraphy,
            routineID: week.calligraphyRoutine,
            sourceKind: .routineOccurrence,
            before: try PlanningTimeInterval(
                start: PersonalMVPJourney.date(day: 7, hour: 16, minute: 20),
                end: PersonalMVPJourney.date(day: 7, hour: 17, minute: 20)
            ),
            beforePlanState: .planned,
            overrideIdentity: PlanningIntentLogicalKey(
                source: .routine(routineID: week.calligraphyRoutine),
                scope: reading.overrideIdentity.scope
            ),
            reason: .noLegalPlacement
        )

        #expect(throws: ProposalCancellationError.ineligibleBlock(week.calligraphy, .legalPlacementAvailable)) {
            try ProposalCancellationEligibilityValidator().validateSelection(
                [calligraphy],
                in: context,
                movingBlockIDs: []
            )
        }
    }

    @Test("Two occurrences that compete for the one place left each have a place, so neither is cancelled")
    func competingOccurrencesAreNotCancelled() async throws {
        let journey = try await PersonalMVPJourney.open(
            now: PersonalMVPJourney.date(day: 7, hour: 14, minute: 30)
        )
        defer { journey.close() }
        try await journey.leaveFree(weekday: PersonalMVPJourney.saturday, [])
        try await journey.leaveFree(weekday: PersonalMVPJourney.sunday, [(9 * 60, 10 * 60)])
        let area = try await journey.area("취미")
        for (title, hour) in [("뜨개질", 16), ("서예", 17)] {
            let routine = try await journey.routine(title, area: area, minutes: 60, occurrencesPerWeek: 1)
            try journey.approvedOccurrence(
                of: routine, at: PersonalMVPJourney.date(day: 7, hour: hour), minutes: 60
            )
        }
        try await journey.fixedBlock(
            "직접 일정",
            from: PersonalMVPJourney.date(day: 7, hour: 16),
            to: PersonalMVPJourney.date(day: 7, hour: 18)
        )

        let outcome = try await journey.dataSource.plan(journey.request)

        guard case .resolutionRequired = outcome else {
            Issue.record("Expected the plan to stop, got \(outcome)")
            return
        }
    }

    @Test("An occurrence that fits only where another movable occurrence sits is never cancelled")
    func anOccurrenceThatCouldSwapIsNotCancelled() async throws {
        let journey = try await PersonalMVPJourney.open(
            now: PersonalMVPJourney.date(day: 7, hour: 14, minute: 30)
        )
        defer { journey.close() }
        // Saturday keeps 18:00–19:00, too short for 요가, and Sunday keeps
        // 09:00–10:30, where 뜨개질 sits.
        try await journey.leaveFree(weekday: PersonalMVPJourney.saturday, [(18 * 60, 19 * 60)])
        try await journey.leaveFree(weekday: PersonalMVPJourney.sunday, [(9 * 60, 10 * 60 + 30)])
        let area = try await journey.area("취미")
        let yoga = try await journey.routine("요가", area: area, minutes: 90, occurrencesPerWeek: 1)
        let knitting = try await journey.routine("뜨개질", area: area, minutes: 60, occurrencesPerWeek: 1)
        let displaced = try journey.approvedOccurrence(
            of: yoga, at: PersonalMVPJourney.date(day: 7, hour: 16), minutes: 90
        )
        try journey.approvedOccurrence(
            of: knitting, at: PersonalMVPJourney.date(day: 8, hour: 9), minutes: 60
        )

        let outcome = try await journey.dataSource.plan(journey.request)

        // 요가 has a place if 뜨개질 moves to Saturday 18:00. A released block's
        // interval stays unavailable (2026-11-06), so no proposal swaps them and
        // the plan stops as it did at 72ee225. Either way 요가 is never cancelled.
        switch outcome {
        case .proposals(let set):
            let proposals = (set.primary.map { [$0] } ?? []) + set.alternatives
            #expect(proposals.allSatisfy { $0.existingBlockCancellations.isEmpty })
            #expect(proposals.allSatisfy { proposal in
                proposal.existingBlockChanges.contains { $0.blockID == displaced }
            })
        case .resolutionRequired:
            break
        case .noAdditionalTime:
            Issue.record("Expected a swap or the old stop, got \(outcome)")
        }
    }

    @Test("An occurrence over a block the user can adjust still offers that adjustment instead of a cancellation")
    func aUserAdjustableOverlapStillReachesTheUser() async throws {
        let journey = try await PersonalMVPJourney.open(
            now: PersonalMVPJourney.date(day: 7, hour: 14, minute: 30)
        )
        defer { journey.close() }
        try await journey.leaveFree(weekday: PersonalMVPJourney.saturday, [(16 * 60, 17 * 60)])
        try await journey.leaveFree(weekday: PersonalMVPJourney.sunday, [])
        let area = try await journey.area("취미")
        let knitting = try await journey.routine("뜨개질", area: area, minutes: 60, occurrencesPerWeek: 1)
        try journey.approvedOccurrence(
            of: knitting, at: PersonalMVPJourney.date(day: 7, hour: 16), minutes: 60
        )
        try await journey.adjustableBlock(
            "직접 일정",
            from: PersonalMVPJourney.date(day: 7, hour: 16),
            to: PersonalMVPJourney.date(day: 7, hour: 17)
        )

        let outcome = try await journey.dataSource.plan(journey.request)

        guard case .resolutionRequired(let options) = outcome else {
            Issue.record("Expected the old resolution, got \(outcome)")
            return
        }
        #expect(options.contains { $0.kind == .moveUserAdjustableConstraint })
    }

    @Test("An adjustment that only cancels is still a change the review proposes")
    func aCancellationOnlyAdjustmentIsProposed() async throws {
        let journey = try await PersonalMVPJourney.open(
            now: PersonalMVPJourney.date(day: 7, hour: 14, minute: 30)
        )
        defer { journey.close() }
        try await journey.leaveFree(weekday: PersonalMVPJourney.saturday, [])
        try await journey.leaveFree(weekday: PersonalMVPJourney.sunday, [])
        let area = try await journey.area("취미")
        let routine = try await journey.routine("뜨개질", area: area, minutes: 60, occurrencesPerWeek: 1)
        let block = try journey.approvedOccurrence(
            of: routine, at: PersonalMVPJourney.date(day: 7, hour: 16), minutes: 60
        )
        try await journey.fixedBlock(
            "직접 일정",
            from: PersonalMVPJourney.date(day: 7, hour: 16),
            to: PersonalMVPJourney.date(day: 7, hour: 17)
        )
        let coordinator = try journey.feedbackCoordinator()
        coordinator.refreshPlanAdjustmentNeed()
        await coordinator.waitForCurrentOperation()
        guard case .replanRequired(let card) = coordinator.state else {
            Issue.record("Expected a required adjustment, got \(coordinator.state)")
            return
        }
        #expect(card.detail.hasSuffix("새 일정 최대 0개, 이동 최대 0개, 쉬는 회차 최대 1개를 검토할 수 있어요."))

        let review = try #require(await coordinator.openFreshPlanAdjustmentReview())

        guard case .proposals(let set) = review.outcome, let proposal = set.primary else {
            Issue.record("Expected a proposal, got \(review.outcome)")
            return
        }
        #expect(proposal.existingBlockChanges.isEmpty)
        #expect(proposal.existingBlockCancellations.map(\.blockID) == [block])
        let tradeoffs = PlanningCommandPresentationMapper().proposal(
            proposal, session: review.session
        ).tradeoffs
        #expect(tradeoffs.contains("뜨개질 1회 못 넣음"))
        #expect(!tradeoffs.contains("기존 계획 일부를 옮겨요."))
    }

    @Test("The plan adjustment review proposes the same cancellation and applies it")
    func planAdjustmentReviewCancelsToo() async throws {
        let (journey, week) = try await PersonalMVPJourney.openDisplacedSaturday()
        defer { journey.close() }
        let coordinator = try journey.feedbackCoordinator()

        let review = try #require(await coordinator.openFreshPlanAdjustmentReview())

        guard case .proposals(let set) = review.outcome, let proposal = set.primary else {
            Issue.record("Expected a proposal, got \(review.outcome)")
            return
        }
        #expect(proposal.existingBlockCancellations.map(\.blockID) == [week.reading])
        guard case .applied(let success) = try await journey.approve(
            proposal,
            context: .adaptive(review.assessment)
        ) else {
            Issue.record("Expected the reviewed adjustment to apply")
            return
        }
        #expect(success.cancelledBlockIDs == [week.reading])
    }
}

/// Each 목표 수정 stored a goal for today 00:00 and seven days, so a second edit on a later day,
/// or one after a First Run 이번 주 goal, left two current goals for one item, and planning
/// stopped on them until the earlier one ended (found 2026-11-24). Since step 1 a goal is stored
/// for its Monday week, so a second edit that week updates the one row.
@Suite("A goal edited again on a later day")
@MainActor
struct GoalEditedAgainJourneyTests {
    @Test("The newer goal plans, and the week keeps one stored goal")
    func theNewerGoalPlans() async throws {
        let thursday = try await PersonalMVPJourney.open()
        defer { thursday.close() }
        try await thursday.typicalWeek()
        let area = try await thursday.area("건강")
        let exercise = try await thursday.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        try await thursday.confirmTarget(routine: exercise, occurrences: 2)
        let friday = thursday.at(PersonalMVPJourney.date(day: 6, hour: 9))

        try await friday.confirmTarget(routine: exercise, occurrences: 3)

        #expect(try friday.storedGoalCount(of: exercise) == 1)
        let commitment = try #require(try await friday.session().context.commitments.first {
            $0.source == .routine(routineID: exercise)
        })
        #expect(commitment.policy.allocationTarget == .desired(try .occurrences(3)))
        // The screen shows the newer goal: since step 1 S5 the weekly list's row, where the 이번 주
        // 목표 card read "목표 3회".
        let list = try WeeklyPlanListBuilder(calendar: PersonalMVPJourney.calendar)
            .build(try await friday.dataSource.weeklyPlanList(friday.now))
        #expect(list.row("운동")?.amount == 3)
        let proposal = try #require(await friday.primaryProposal())
        #expect(friday.occurrences(of: exercise, in: proposal) == 3)
    }

    @Test("Whatever order the store reads the two goals in, the newer one applies")
    func theNewerGoalWinsWhateverTheReadOrder() async throws {
        for attempt in 0 ..< 8 {
            let thursday = try await PersonalMVPJourney.open()
            defer { thursday.close() }
            let area = try await thursday.area("건강")
            let exercise = try await thursday.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
            try await thursday.confirmTarget(routine: exercise, occurrences: 3)
            let friday = thursday.at(PersonalMVPJourney.date(day: 6, hour: 9))
            try await friday.confirmTarget(routine: exercise, occurrences: 1)

            let commitment = try await friday.session().context.commitments.first {
                $0.source == .routine(routineID: exercise)
            }
            #expect(commitment?.policy.allocationTarget == .desired(try .occurrences(1)), "attempt \(attempt)")
        }
    }

    /// Since step 1 S7 First Run stores no goal for the week, only a routine's 최소 as its default,
    /// and the week is set in the weekly list.
    @Test("A First Run 최소 changed later the same week in the weekly list plans with the change and keeps the 최소")
    func anEditAfterFirstRunPlans() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        let exercise = try await journey.firstRunRoutine(occurrencesPerWeek: 3, minimum: 1, minutes: 60)
        let later = journey.at(journey.now.addingTimeInterval(5 * 60))
        let now = later.now
        let command = PlanningCommandCoordinator(
            dataSource: later.dataSource,
            calendar: PersonalMVPJourney.calendar,
            now: { now }
        )
        command.start()
        await command.waitForCurrentOperation()

        command.setCount(2, of: try #require(command.weeklyList?.row("운동")))
        command.planNow()
        await command.waitForCurrentOperation()
        await command.executionFeedbackCoordinator?.waitForCurrentOperation()

        // The default from First Run and this week's count.
        #expect(try later.storedGoalCount(of: exercise) == 2)
        let commitment = try #require(try await later.session().context.commitments.first {
            $0.source == .routine(routineID: exercise)
        })
        #expect(commitment.policy.role == .maintain)
        #expect(commitment.policy.allocationTarget == .band(try AllocationTargetBand(
            minimum: .occurrences(1), desired: .occurrences(2)
        )))
        guard case .proposalReview(_, let set, _) = command.state, let proposal = set.primary else {
            Issue.record("Expected a proposal, got \(command.state)")
            return
        }
        #expect(later.occurrences(of: exercise, in: proposal) == 2)
        let row = try #require(command.weeklyList?.row("운동"))
        #expect(row.amount == 2)
        #expect(row.minimum == 1)
        #expect(row.isThisWeekOnly)
    }

    @Test("시간 잡기 and the plan adjustment review still work after the second edit")
    func findingTimeAndTheAdjustmentReviewStillWork() async throws {
        let thursday = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 5, hour: 21))
        defer { thursday.close() }
        try await thursday.typicalWeek()
        let area = try await thursday.area("건강")
        let exercise = try await thursday.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        let homework = try await thursday.workItem(
            "과제", minutes: 60, area: area, at: thursday.now.addingTimeInterval(-86_400)
        )
        try await thursday.confirmTarget(routine: exercise, occurrences: 2)
        let created = try await thursday.approvedBlockIDs(try #require(await thursday.primaryProposal()))
        let friday = thursday.at(PersonalMVPJourney.date(day: 6, hour: 6))
        try await friday.confirmTarget(routine: exercise, occurrences: 3)

        let findingTime = try await friday.dataSource.planningCycle(PlanningRequest(
            now: friday.now,
            horizon: friday.request.horizon,
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: try WorkItemPlanningRequest(
                source: .standaloneWorkItem(workItemID: homework, lifeAreaID: area),
                requestedDuration: try PlanningDuration(minutes: 60),
                selectedPeriod: try PlanningTimeInterval(
                    start: PersonalMVPJourney.date(day: 6, hour: 12),
                    end: PersonalMVPJourney.date(day: 6, hour: 18)
                )
            )
        ))
        guard case .proposals = findingTime.outcome else {
            Issue.record("Expected a 시간 잡기 proposal, got \(findingTime.outcome)")
            return
        }

        let fridayBlock = try #require(try await friday.block(on: 6, among: created))
        try await friday.fixedBlock("새 약속", from: fridayBlock.plannedStart, to: fridayBlock.plannedEnd)
        let review = try #require(await friday.feedbackCoordinator().openFreshPlanAdjustmentReview())
        guard case .proposals(let set) = review.outcome, let proposal = set.primary else {
            Issue.record("Expected a proposal that moves Friday's plan, got \(review.outcome)")
            return
        }
        #expect(proposal.existingBlockChanges.map(\.blockID).contains(fridayBlock.id))
    }
}

private extension PersonalMVPJourney {
    /// First Run from its life structure on (step 1 S7): 운동 in 건강, `occurrencesPerWeek` a week with
    /// a 최소 of `minimum`, confirmed, and then 시작하기. First Run leaves a routine's length for later,
    /// so 관리 › 루틴 then gives it `minutes`, a save that leaves its default as it is (S6).
    func firstRunRoutine(occurrencesPerWeek: Int, minimum: Int, minutes: Int) async throws -> UUID {
        let source = FirstRunDataSource.live(
            store: persistence.planningOwner,
            eventAccess: FakeCalendarEventAccess(),
            calendar: Self.calendar
        )
        var draft = FirstRunDraft()
        draft.lifeStructure = FirstRunLifeStructureDraft(
            areas: [FirstRunAreaDraft(id: "health", name: "건강", symbolName: nil)],
            routines: [FirstRunRoutineDraft(
                id: "exercise", title: "운동",
                target: .band(minimum: minimum, desired: occurrencesPerWeek),
                areaDraftID: "health", existingAreaID: nil
            )]
        )
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .lifeStructureReview,
            knownFacts: try await source.loadKnownFacts(),
            draft: draft,
            checkpoint: .realityConfirmed,
            failureCode: nil
        ))
        let confirmation = try director.send(.confirmLifeStructure)
        #expect(confirmation.effects == [.confirmLifeStructure(draft.lifeStructure)])
        let (receipt, facts) = try await source.confirmLifeStructure(draft.lifeStructure, now)
        #expect(try director.send(.lifeStructureCommitted(receipt, facts)).state.chapter == .ready)
        #expect(try director.send(.complete).effects == [.complete])

        let routine = try #require(receipt.routineIDsByDraftID["exercise"])
        let area = try #require(receipt.areaIDsByDraftID["health"])
        _ = try await persistence.planningOwner.updateRoutine(
            id: routine,
            values: RoutineWriteValues(
                title: "운동", notes: nil, paceState: .maintenance,
                normalMinutes: minutes, reducedMinutes: minutes, minimumMinutes: minutes,
                targetOccurrencesPerWeek: occurrencesPerWeek,
                lifeAreaID: area,
                activityCategoryID: nil
            ),
            at: now
        )
        return routine
    }
}

/// Planning has no time for a task that is 진행 중, has a running or 일부 record, or has no
/// 예상 시간. One such task stopped the whole plan and other tasks' 시간 잡기 (found 2026-11-24).
@Suite("A task planning has no time for")
@MainActor
struct TaskWithoutDemandJourneyTests {
    @Test("A 진행 중 task is left out of the plan, which names it and why")
    func anInProgressTaskIsLeftOut() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let exercise = try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        let project = try await journey.deadlineProject(
            "캡스톤", area: area, deadline: PersonalMVPJourney.date(day: 20, hour: 18)
        )
        try await journey.markInProgress(try await journey.task("보고서", minutes: 60, project: project))

        let outcome = try await journey.dataSource.plan(journey.request)

        guard case .proposals(let set) = outcome, let proposal = set.primary else {
            Issue.record("Expected a plan without 보고서, got \(outcome)")
            return
        }
        #expect(journey.occurrences(of: exercise, in: proposal) == 3)
        let review = try await journey.review(proposal)
        // Since step 1 the line asks for the 남은 시간 the weekly list will hold.
        #expect(review.tradeoffs.contains("보고서 못 넣음 · 남은 시간을 적지 않았어요."))
    }

    @Test("A task with no 예상 시간 and one with an 일부 record are left out and named")
    func tasksWithoutAnEstimateOrWithAPartialRecordAreLeftOut() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let exercise = try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        let project = try await journey.deadlineProject(
            "캡스톤", area: area, deadline: PersonalMVPJourney.date(day: 20, hour: 18)
        )
        // Due Saturday, so it joins the week by itself (step 1); a task that does not join is not
        // the plan's work and is not named.
        _ = try await journey.task("자료 조사", minutes: nil, project: project, deadline: journey.dueOn(day: 7))
        let report = try await journey.task("보고서", minutes: 60, project: project)
        let owner = journey.persistence.planningOwner
        let start = journey.now.addingTimeInterval(-3 * 3_600)
        let block = try await owner.createProjectWorkBlock(
            ProjectWorkBlockDraft(
                projectStepID: report.id, allocatedMinutes: 60,
                plannedStart: start, plannedEnd: start.addingTimeInterval(3_600)
            ),
            at: journey.now.addingTimeInterval(-12 * 3_600)
        )
        _ = try await owner.logManualExecution(
            draft: ManualExecutionDraft(blockID: block.id, durationSeconds: 1_800, state: .partial),
            expectedBlockUpdatedAt: block.updatedAt,
            at: journey.now
        )

        let outcome = try await journey.dataSource.plan(journey.request)

        guard case .proposals(let set) = outcome, let proposal = set.primary else {
            Issue.record("Expected a plan without either task, got \(outcome)")
            return
        }
        #expect(journey.occurrences(of: exercise, in: proposal) == 3)
        let review = try await journey.review(proposal)
        #expect(review.tradeoffs.contains("자료 조사 못 넣음 · 예상 시간이 없어요."))
        #expect(review.tradeoffs.contains("보고서 못 넣음 · 남은 시간을 적지 않았어요."))
    }

    @Test("시간 잡기 for one task goes on while another project's task is 진행 중")
    func findingTimeGoesOnBesideAnInProgressTask() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 2, hour: 8, minute: 30))
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let project = try await journey.deadlineProject(
            "캡스톤", area: area, deadline: PersonalMVPJourney.date(day: 13, hour: 18)
        )
        try await journey.markInProgress(try await journey.task("보고서", minutes: 60, project: project))
        let homework = try await journey.workItem(
            "과제 제출", minutes: 90, area: area, at: journey.now.addingTimeInterval(-86_400)
        )
        let period = try PlanningTimeInterval(start: journey.now, end: PersonalMVPJourney.date(day: 5, hour: 0))

        let cycle = try await journey.dataSource.planningCycle(PlanningRequest(
            now: journey.now,
            horizon: DateInterval(start: period.start, end: period.end),
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: try WorkItemPlanningRequest(
                source: .standaloneWorkItem(workItemID: homework, lifeAreaID: area),
                requestedDuration: try PlanningDuration(minutes: 90),
                selectedPeriod: period
            )
        ))

        guard case .proposals = cycle.outcome else {
            Issue.record("Expected a 시간 잡기 proposal, got \(cycle.outcome)")
            return
        }
    }

    @Test("A 반드시 project's 진행 중 task stops the plan, and the screen names it and why")
    func aRequiredInProgressTaskStopsThePlan() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        let project = try await journey.deadlineProject(
            "캡스톤", area: area, deadline: PersonalMVPJourney.date(day: 20, hour: 18)
        )
        let report = try await journey.task("보고서", minutes: 60, project: project)
        try await journey.confirmTarget(
            source: .project(projectID: project),
            target: .desired(.duration(try PlanningDuration(minutes: 60))),
            role: .focus,
            strength: .required
        )
        try await journey.markInProgress(report)
        let now = journey.now
        let coordinator = PlanningCommandCoordinator(
            dataSource: journey.dataSource,
            calendar: PersonalMVPJourney.calendar,
            now: { now }
        )
        coordinator.start()
        await coordinator.waitForCurrentOperation()
        await coordinator.executionFeedbackCoordinator?.waitForCurrentOperation()

        coordinator.planNow()
        await coordinator.waitForCurrentOperation()

        guard case .resolutionRequired(_, let rows) = coordinator.state else {
            Issue.record("Expected the plan to stop on the 반드시 task")
            return
        }
        let row = try #require(rows.first { $0.title == "필요한 정보 입력" })
        #expect(row.detail == "보고서 · 남은 시간을 적지 않았어요.\n반드시 지킬 할 일은 남은 시간을 알아야 계획할 수 있어요.")
        #expect(coordinator.commandPresentation?.attention.contains { $0.id == "incomplete-evidence" } == true)
    }

    @Test("A 반드시 task with no 예상 시간 is named, and the screen asks for one")
    func aRequiredTaskWithoutAnEstimateAsksForOne() async throws {
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let project = try await journey.deadlineProject(
            "캡스톤", area: area, deadline: PersonalMVPJourney.date(day: 20, hour: 18)
        )
        _ = try await journey.task("자료 조사", minutes: nil, project: project)
        try await journey.confirmTarget(
            source: .project(projectID: project),
            target: .desired(.duration(try PlanningDuration(minutes: 60))),
            role: .focus,
            strength: .required
        )
        guard case .resolutionRequired(let options) = try await journey.dataSource.plan(journey.request) else {
            Issue.record("Expected the plan to stop on the 반드시 task")
            return
        }

        let rows = PlanningCommandPresentationMapper().resolutions(options, session: try await journey.session())

        let row = try #require(rows.first { $0.title == "필요한 정보 입력" })
        #expect(row.detail == "자료 조사 · 예상 시간이 없어요.\n예상 시간을 넣으면 계획을 다시 세울 수 있어요.")
    }
}

/// Allocation gave nothing to the tiers below one whose target it could not meet, so a project
/// goal whole tasks cannot meet exactly left out every 유지 routine of a free week (found 2026-11-24).
@Suite("A goal whole tasks cannot meet")
@MainActor
struct UnmetGoalJourneyTests {
    @Test("A project goal its tasks cannot meet leaves the rest of the week to the routines")
    func routinesKeepTheFreeTime() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 2, hour: 8, minute: 30))
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let exercise = try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        let capstone = try await journey.project("캡스톤", area: area)
        _ = try await journey.task("자료 조사", minutes: 120, project: capstone)
        try await journey.confirmTarget(
            source: .project(projectID: capstone),
            target: .desired(.duration(try PlanningDuration(minutes: 180))),
            role: .focus,
            strength: .intended
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: exercise, in: proposal) == 3)
        #expect(proposal.scheduleCandidates.count == 4)
        let review = try await journey.review(proposal)
        #expect(review.tradeoffs.contains("캡스톤 1시간 못 넣음"))
        #expect(!review.tradeoffs.contains { $0.hasPrefix("운동") })
    }

    /// Step 1: a project's due tasks give it a target of their own demand, with no goal set. When
    /// not all of them fit, the routines below still get the minutes left.
    @Test("A 집중 project's due tasks that cannot all fit leave the rest of the week to the routines")
    func routinesKeepTheTimeDueTasksCannotUse() async throws {
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: [(9 * 60, 12 * 60)],
        ])
        defer { journey.close() }
        let area = try await journey.area("학업")
        let exercise = try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 1)
        let capstone = try await journey.project("캡스톤", area: area, classification: .focus)
        _ = try await journey.task("초안", minutes: 120, project: capstone, deadline: journey.dueOn(day: 7))
        _ = try await journey.task("자료 조사", minutes: 120, project: capstone, deadline: journey.dueOn(day: 8))

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: exercise, in: proposal) == 1)
        #expect(proposal.scheduleCandidates.map(\.interval.durationMinutes).sorted() == [60, 120])
        let review = try await journey.review(proposal)
        #expect(review.tradeoffs.contains("캡스톤 2시간 못 넣음"))
        #expect(!review.tradeoffs.contains { $0.hasPrefix("운동") })
    }

    @Test("A routine never takes the free time the higher goal's task needs")
    func aRoutineNeverTakesTheHigherTasksTime() async throws {
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: [(9 * 60, 11 * 60 + 30)],
            PersonalMVPJourney.saturday: [(9 * 60, 9 * 60 + 30)],
        ])
        defer { journey.close() }
        for weekday in [PersonalMVPJourney.monday, PersonalMVPJourney.tuesday, PersonalMVPJourney.wednesday] {
            try await journey.leaveFree(weekday: weekday, [])
        }
        let area = try await journey.area("학업")
        let exercise = try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 1)
        let capstone = try await journey.project("캡스톤", area: area)
        _ = try await journey.task("자료 조사", minutes: 120, project: capstone)
        try await journey.confirmTarget(
            source: .project(projectID: capstone),
            target: .desired(.duration(try PlanningDuration(minutes: 180))),
            role: .focus,
            strength: .intended
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: exercise, in: proposal) == 0)
        #expect(proposal.scheduleCandidates.map(\.interval.durationMinutes) == [120])
        #expect(journey.days(of: proposal) == [PersonalMVPJourney.date(day: 6, hour: 0)])
        let review = try await journey.review(proposal)
        #expect(review.tradeoffs.contains("운동 1회 못 넣음"))
        #expect(review.tradeoffs.contains("캡스톤 1시간 못 넣음"))
    }

    /// Saturday's time is in stretches of 25 minutes, which hold no piece of 30 (S11), so the lower
    /// task cannot take the half hour 초안 leaves on Friday with them. Where it can, it takes only
    /// that leftover time (`TaskPiecesJourneyTests.aLowerTaskTakesWhatTheHigherOneLeaves`).
    @Test("A lower goal's task never takes the free time the higher goal's task needs")
    func aLowerTaskNeverTakesTheHigherTasksTime() async throws {
        let journey = try await PersonalMVPJourney.openLeavingFree([
            PersonalMVPJourney.friday: [(9 * 60, 11 * 60 + 30)],
            PersonalMVPJourney.saturday: [
                (9 * 60, 9 * 60 + 25), (9 * 60 + 35, 10 * 60), (10 * 60 + 10, 10 * 60 + 35), (10 * 60 + 45, 11 * 60 + 10),
            ],
        ])
        defer { journey.close() }
        for weekday in [PersonalMVPJourney.monday, PersonalMVPJourney.tuesday, PersonalMVPJourney.wednesday] {
            try await journey.leaveFree(weekday: weekday, [])
        }
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let draft = try await journey.task("초안", minutes: 120, project: capstone)
        let study = try await journey.project("스터디", area: area)
        _ = try await journey.task("문제 풀이", minutes: 120, project: study)
        try await journey.confirmTarget(
            source: .project(projectID: capstone),
            target: .desired(.duration(try PlanningDuration(minutes: 180))),
            role: .focus,
            strength: .intended
        )
        try await journey.confirmTarget(
            source: .project(projectID: study),
            target: .desired(.duration(try PlanningDuration(minutes: 120))),
            role: .maintain,
            strength: .intended
        )

        let proposal = try #require(await journey.primaryProposal())

        let context = try await journey.session().context
        let draftWork = try #require(journey.workItems(for: draft.id, in: context).first)
        #expect(proposal.scheduleCandidates.map(\.workItemID) == [draftWork.id])
        #expect(journey.days(of: proposal) == [PersonalMVPJourney.date(day: 6, hour: 0)])
        let review = try await journey.review(proposal)
        #expect(review.tradeoffs.contains("캡스톤 1시간 못 넣음"))
        #expect(review.tradeoffs.contains("스터디 2시간 못 넣음"))
    }

    /// A neutral 시간 잡기 compares a plan where the request comes first with one where it
    /// yields to every unmet goal, so it keeps the earlier rule (2026-11-24).
    @Test("시간 잡기 still proposes beside a routine with no day left for the rest of its goal")
    func findingTimeBesideARoutineShortOfDays() async throws {
        let journey = try await PersonalMVPJourney.open(now: PersonalMVPJourney.date(day: 8, hour: 20))
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("생활")
        try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        let homework = try await journey.workItem(
            "과제", minutes: 60, area: area, at: journey.now.addingTimeInterval(-86_400)
        )
        let period = try PlanningTimeInterval(
            start: journey.now, end: PersonalMVPJourney.date(day: 8, hour: 23)
        )

        let cycle = try await journey.dataSource.planningCycle(PlanningRequest(
            now: journey.now,
            horizon: DateInterval(start: period.start, end: period.end),
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: try WorkItemPlanningRequest(
                source: .standaloneWorkItem(workItemID: homework, lifeAreaID: area),
                requestedDuration: try PlanningDuration(minutes: 60),
                selectedPeriod: period
            )
        ))

        guard case .proposals = cycle.outcome else {
            Issue.record("Expected a 시간 잡기 proposal, got \(cycle.outcome)")
            return
        }
    }
}
