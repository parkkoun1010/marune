import Foundation
import SwiftData
import Testing
@testable import Marune

/// Tasks in pieces (step 1 S11, 박건 2026-11-25): a task of 30 minutes or more may be placed in pieces
/// whose lengths are multiples of 15 minutes, at least 30 minutes each; a shorter task goes whole.
/// A task is split only where it fits nowhere whole, and it is planned whole or left out.
@Suite("Tasks in pieces")
@MainActor
struct TaskPiecesJourneyTests {
    private typealias Journey = PersonalMVPJourney

    @Test("A 4-hour task due Friday is placed as pieces of at least 30 minutes on different days when no day has 4 free hours")
    func aLongTaskGoesInPieces() async throws {
        let journey = try await Self.monday(leavingFree: [
            Journey.monday: [(9 * 60, 11 * 60)], Journey.tuesday: [(9 * 60, 11 * 60)],
            Journey.wednesday: [(9 * 60, 11 * 60)], Journey.thursday: [(9 * 60, 11 * 60)],
        ])
        defer { journey.close() }
        let area = try await journey.area("학업")
        let report = try await journey.workItem(
            "보고서", minutes: 240, area: area, at: Self.yesterday(journey), deadline: journey.dueOn(day: 6)
        )

        let work = try #require(journey.workItems(for: report, in: try await journey.session().context).first)
        #expect(work.divisibility == .pieces)
        let proposal = try #require(await journey.primaryProposal())

        let pieces = proposal.scheduleCandidates.filter { $0.workItemID == work.id }.map(\.interval)
        #expect(pieces.count >= 2)
        #expect(pieces.reduce(0) { $0 + $1.durationMinutes } == 240)
        #expect(pieces.allSatisfy { $0.durationMinutes >= 30 && $0.durationMinutes % 15 == 0 })
        #expect(Set(pieces.map { Journey.calendar.startOfDay(for: $0.start) }).count == pieces.count)
        #expect(pieces.allSatisfy { $0.end <= Journey.date(day: 7, hour: 0) })
        #expect(!(try await journey.review(proposal).tradeoffs.contains { $0.hasPrefix("보고서") }))
    }

    @Test("A task that fits whole somewhere goes whole")
    func aLongTaskThatFitsGoesWhole() async throws {
        let journey = try await Self.monday(leavingFree: [
            Journey.monday: [(9 * 60, 11 * 60)], Journey.tuesday: [(9 * 60, 11 * 60)],
            Journey.wednesday: [(9 * 60, 13 * 60)], Journey.thursday: [(9 * 60, 11 * 60)],
        ])
        defer { journey.close() }
        let area = try await journey.area("학업")
        let report = try await journey.workItem(
            "보고서", minutes: 240, area: area, at: Self.yesterday(journey), deadline: journey.dueOn(day: 6)
        )

        let proposal = try #require(await journey.primaryProposal())

        let pieces = proposal.scheduleCandidates.filter { $0.workItemID == Self.work(report) }.map(\.interval)
        #expect(pieces == [try PlanningTimeInterval(
            start: Journey.date(day: 4, hour: 9), end: Journey.date(day: 4, hour: 13)
        )])
    }

    @Test("Piece lengths are multiples of 15 minutes")
    func pieceLengthsAreQuarterHours() async throws {
        let journey = try await Self.monday(leavingFree: [
            Journey.monday: [(9 * 60, 10 * 60 + 50)],
            Journey.tuesday: [(9 * 60, 10 * 60 + 20)],
            Journey.wednesday: [(9 * 60, 10 * 60 + 5)],
        ])
        defer { journey.close() }
        let area = try await journey.area("학업")
        let report = try await journey.workItem(
            "보고서", minutes: 240, area: area, at: Self.yesterday(journey), deadline: journey.dueOn(day: 4)
        )

        let proposal = try #require(await journey.primaryProposal())

        let lengths = proposal.scheduleCandidates.filter { $0.workItemID == Self.work(report) }
            .map(\.interval.durationMinutes)
        #expect(lengths.sorted() == [60, 75, 105])
    }

    @Test("A 20-minute task goes whole: three free stretches of 10 minutes do not hold it")
    func aShortTaskGoesWhole() async throws {
        let journey = try await Self.monday(leavingFree: [
            Journey.monday: [(9 * 60, 9 * 60 + 10), (9 * 60 + 20, 9 * 60 + 30), (9 * 60 + 40, 9 * 60 + 50)],
        ])
        defer { journey.close() }
        let area = try await journey.area("학업")
        // A task of 10 minutes takes one of the stretches, so the proposal places something.
        let check = try await journey.workItem(
            "메일 확인", minutes: 10, area: area, at: Self.yesterday(journey), deadline: journey.dueOn(day: 2)
        )
        let note = try await journey.workItem(
            "메모 정리", minutes: 20, area: area, at: Self.yesterday(journey), deadline: journey.dueOn(day: 2)
        )

        let work = try #require(journey.workItems(for: note, in: try await journey.session().context).first)
        #expect(work.divisibility == .atomic)
        #expect(TaskPieces.divisibility(minutes: 20) == .atomic)
        #expect(TaskPieces.divisibility(minutes: 45) == .atomic)
        #expect(TaskPieces.divisibility(minutes: 59) == .atomic)
        #expect(TaskPieces.divisibility(minutes: 60) == .pieces)
        let proposal = try #require(await journey.primaryProposal())
        #expect(proposal.scheduleCandidates.contains { $0.workItemID == Self.work(check) })
        #expect(!proposal.scheduleCandidates.contains { $0.workItemID == work.id })
        #expect(try await journey.review(proposal).tradeoffs.contains("메모 정리 20분 못 넣음"))
    }

    @Test("A task with one piece already placed plans only the rest, and the list keeps it in the week for the rest")
    func aPartlyPlacedTaskPlansTheRest() async throws {
        let journey = try await Self.monday(leavingFree: [
            Journey.monday: [(9 * 60, 11 * 60)], Journey.tuesday: [(9 * 60, 11 * 60)],
            Journey.wednesday: [(9 * 60, 11 * 60)], Journey.thursday: [(9 * 60, 11 * 60)],
        ])
        defer { journey.close() }
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 240, project: capstone, deadline: journey.dueOn(day: 6))
        let tuesday = try PlanningTimeInterval(
            start: Journey.date(day: 3, hour: 9), end: Journey.date(day: 3, hour: 10, minute: 30)
        )
        try await Self.piece(of: report.id, tuesday, in: journey)

        let context = try await journey.session().context
        let work = try #require(journey.workItems(for: report.id, in: context).first)
        #expect(work.divisibility == .pieces)
        let estimate = try #require(context.demandEstimates.first { $0.workItemID == work.id })
        #expect(estimate.planningDuration.minutes == 150)
        #expect(estimate.evidence.contains(.alreadyPlaced(minutes: 90)))
        let proposal = try #require(await journey.primaryProposal())
        let pieces = proposal.scheduleCandidates.filter { $0.workItemID == work.id }.map(\.interval)
        #expect(pieces.reduce(0) { $0 + $1.durationMinutes } == 150)
        #expect(!pieces.contains { PlacementIntervalGeometry.overlaps($0, tuesday) })
        #expect(!(try await journey.review(proposal).tradeoffs.contains { $0.hasPrefix("캡스톤") }))

        let list = try Self.list(try await journey.dataSource.weeklyPlanList(journey.now))
        let row = try #require(list.row("보고서"))
        #expect(row.canChange)
        #expect(row.placedStart == nil)
        #expect(row.placedMinutes == 90)
        #expect(row.amount == 150)
        #expect(row.level == .maintain)
        #expect(list.projects.first?.project.amount == 150)

        // Two more pieces hold the rest: the task is placed, and planning does not ask for it.
        try await Self.piece(of: report.id, try PlanningTimeInterval(
            start: Journey.date(day: 4, hour: 9), end: Journey.date(day: 4, hour: 11)
        ), in: journey)
        try await Self.piece(of: report.id, try PlanningTimeInterval(
            start: Journey.date(day: 5, hour: 9), end: Journey.date(day: 5, hour: 9, minute: 30)
        ), in: journey)
        #expect(journey.workItems(for: report.id, in: try await journey.session().context).isEmpty)
        let placed = try #require(try Self.list(try await journey.dataSource.weeklyPlanList(journey.now)).row("보고서"))
        #expect(placed.placedStart == tuesday.start)
        #expect(!placed.canChange)
    }

    /// The setup `UnmetGoalJourneyTests.aLowerTaskNeverTakesTheHigherTasksTime` had before S11: the
    /// lower goal's task now goes in pieces into the time the higher one leaves, and both are
    /// planned whole. Which of the two is split follows the search's order, not the level.
    @Test("A lower goal's task takes, in pieces, only the free time the higher goal's task leaves")
    func aLowerTaskTakesWhatTheHigherOneLeaves() async throws {
        let journey = try await Journey.openLeavingFree([
            Journey.friday: [(9 * 60, 11 * 60 + 30)],
            Journey.saturday: [(9 * 60, 10 * 60 + 30)],
        ])
        defer { journey.close() }
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let draft = try await journey.task("초안", minutes: 120, project: capstone)
        let study = try await journey.project("스터디", area: area)
        let problems = try await journey.task("문제 풀이", minutes: 120, project: study)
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

        for task in [draft, problems] {
            let pieces = proposal.scheduleCandidates.filter { $0.workItemID == DeadlineTaskJourneyTests.step(task.id) }
            #expect(pieces.reduce(0) { $0 + $1.interval.durationMinutes } == 120)
            #expect(pieces.allSatisfy { $0.interval.durationMinutes >= 30 && $0.interval.durationMinutes % 15 == 0 })
        }
        let review = try await journey.review(proposal)
        #expect(review.tradeoffs.contains("캡스톤 1시간 못 넣음"))
        #expect(!review.tradeoffs.contains { $0.hasPrefix("스터디") })
        #expect(try await journey.shortfallsThatDoNotAddUp(in: proposal).isEmpty)
    }

    /// Item 4 of S11: a task is planned whole or left out, never in part.
    @Test("When only part of a task fits before its deadline, the task is left out and named")
    func onlyPartFitsBeforeTheDeadline() async throws {
        let journey = try await Self.monday(leavingFree: [
            Journey.monday: [(9 * 60, 11 * 60)], Journey.tuesday: [(9 * 60, 10 * 60)],
            Journey.wednesday: [(9 * 60, 17 * 60)],
        ])
        defer { journey.close() }
        let area = try await journey.area("학업")
        let report = try await journey.workItem(
            "보고서", minutes: 240, area: area, at: Self.yesterday(journey), deadline: journey.dueOn(day: 3)
        )
        // Wednesday's time is after the deadline; a walk takes some of it.
        let walk = try await journey.routine("산책", area: area, minutes: 30, occurrencesPerWeek: 1)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: walk, in: proposal) == 1)
        #expect(!proposal.scheduleCandidates.contains { $0.workItemID == Self.work(report) })
        #expect(try await journey.review(proposal).tradeoffs.contains("보고서 4시간 못 넣음"))
        #expect(try await journey.shortfallsThatDoNotAddUp(in: proposal).isEmpty)
    }

    @Test("A 반드시 task that cannot be placed whole before its deadline stops the plan and is named")
    func aRequiredTaskThatCannotFitStopsThePlan() async throws {
        let journey = try await Self.monday(leavingFree: [
            Journey.monday: [(9 * 60, 11 * 60)], Journey.tuesday: [(9 * 60, 10 * 60)],
            Journey.wednesday: [(9 * 60, 17 * 60)],
        ])
        defer { journey.close() }
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        try await journey.confirmDefault(
            source: .project(projectID: capstone), strength: .required, role: .focus, target: .none
        )
        let report = try await journey.task("보고서", minutes: 240, project: capstone, deadline: journey.dueOn(day: 3))

        guard case .resolutionRequired(let options) = try await journey.dataSource.plan(journey.request) else {
            Issue.record("A 반드시 task that cannot be placed whole stops the plan")
            return
        }
        #expect(options.contains { $0.workItemIDs.contains(DeadlineTaskJourneyTests.step(report.id)) })
    }

    /// Item 1 of S11: the leave-out step skips the search of work no easier to place than work that
    /// found no place, which an exchange of whole work justifies. A task kept in the plan can go
    /// whole where its pieces would leave room, so work no easier can still find a place.
    @Test("The leave-out step still searches for work no easier than work that found no place while a kept task can go in pieces")
    func noEasierWorkIsSearchedBesideATaskInPieces() async throws {
        // Friday's two and a half hours hold the report whole or the hike; the weekend's two hours
        // hold the report in two pieces. The stretches of 25 minutes hold nothing, but their
        // minutes let the allocator grant all three, so placement decides.
        let journey = try await Journey.openLeavingFree([
            Journey.thursday: [(21 * 60 + 30, 21 * 60 + 55), (22 * 60 + 5, 22 * 60 + 30), (22 * 60 + 40, 23 * 60 + 5)],
            Journey.friday: [(9 * 60, 11 * 60 + 30), (13 * 60, 13 * 60 + 25), (14 * 60, 14 * 60 + 25)],
            Journey.saturday: [(9 * 60, 10 * 60)],
            Journey.sunday: [(9 * 60, 10 * 60)],
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        // First in the list, so the leave-out step tries it before the hike.
        let long = try await journey.routine("긴 운동", area: area, minutes: 120, occurrencesPerWeek: 1)
        let hike = try await journey.routine("등산", area: area, minutes: 150, occurrencesPerWeek: 1)
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 120, project: capstone, deadline: journey.dueOn(day: 8))

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: hike, in: proposal) == 1)
        #expect(journey.occurrences(of: long, in: proposal) == 0)
        let pieces = proposal.scheduleCandidates.filter { $0.workItemID == DeadlineTaskJourneyTests.step(report.id) }
        #expect(pieces.map(\.interval.durationMinutes) == [60, 60])
        #expect(try await journey.review(proposal).tradeoffs.contains("긴 운동 1회 못 넣음"))
        #expect(try await journey.leftOutWorkThatFits(in: proposal).isEmpty)
        #expect(try await journey.shortfallsThatDoNotAddUp(in: proposal).isEmpty)
    }

    /// A piece marked 완료 is part of the task done, so the task is begun (rule 12) and planning
    /// asks for no time the pieces already hold.
    @Test("A task with a piece done is begun, and planning again adds no piece the done one covers")
    func aDonePieceMakesTheTaskBegun() async throws {
        let journey = try await Self.monday(leavingFree: [
            Journey.monday: [(9 * 60, 11 * 60)], Journey.tuesday: [(9 * 60, 11 * 60)],
            Journey.wednesday: [(9 * 60, 11 * 60)], Journey.thursday: [(9 * 60, 11 * 60)],
        ])
        defer { journey.close() }
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 240, project: capstone, deadline: journey.dueOn(day: 6))
        let monday = try await Self.piece(of: report.id, try PlanningTimeInterval(
            start: Journey.date(day: 2, hour: 9), end: Journey.date(day: 2, hour: 10, minute: 30)
        ), in: journey)
        let wednesday = Journey.date(day: 4, hour: 9)
        try await Self.piece(of: report.id, try PlanningTimeInterval(
            start: wednesday, end: Journey.date(day: 4, hour: 11)
        ), in: journey)
        try await Self.piece(of: report.id, try PlanningTimeInterval(
            start: Journey.date(day: 5, hour: 9), end: Journey.date(day: 5, hour: 9, minute: 30)
        ), in: journey)
        let tuesday = journey.at(Journey.date(day: 3, hour: 12))
        try await Self.record(monday, .completed, minutes: 90, in: tuesday)

        let source = try await tuesday.dataSource.weeklyPlanList(tuesday.now)
        #expect(source.tasks.first { $0.id == report.id }?.isBegun == true)
        let row = try #require(try Self.list(source).row("보고서"))
        #expect(row.recordedMinutes == 90)
        #expect(row.placedStart == wednesday)
        #expect(!row.canChange)
        let context = try await tuesday.session().context
        #expect(tuesday.workItems(for: report.id, in: context).isEmpty)
        let snapshot = try await tuesday.session().loaded.build.snapshot
        #expect(try WeeklyLevelInput(snapshot: snapshot, calendar: Journey.calendar).tasks.allSatisfy { $0.id != report.id })
    }

    @Test("남은 시간 starts from every piece's record, and planning places only what the pieces later this week leave")
    func remainingTimeSumsEveryPiece() async throws {
        let journey = try await Self.monday(leavingFree: [
            Journey.monday: [(9 * 60, 11 * 60)], Journey.tuesday: [(9 * 60, 11 * 60)],
            Journey.wednesday: [(13 * 60, 15 * 60)], Journey.thursday: [(9 * 60, 11 * 60)],
            Journey.friday: [(9 * 60, 11 * 60)],
        ])
        defer { journey.close() }
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 180, project: capstone, deadline: journey.dueOn(day: 6))
        func hour(_ day: Int) throws -> PlanningTimeInterval {
            try PlanningTimeInterval(start: Journey.date(day: day, hour: 9), end: Journey.date(day: day, hour: 10))
        }
        let monday = try await Self.piece(of: report.id, try hour(2), in: journey)
        let tuesdayPiece = try await Self.piece(of: report.id, try hour(3), in: journey)
        try await Self.piece(of: report.id, try hour(5), in: journey)
        let wednesday = journey.at(Journey.date(day: 4, hour: 12))
        try await Self.record(monday, .completed, minutes: 60, in: wednesday)
        try await Self.record(tuesdayPiece, .partial, minutes: 30, in: wednesday)
        let coordinator = await Self.command(wednesday)

        let row = try #require(coordinator.weeklyList?.row("보고서"))
        #expect(row.isBegun)
        #expect(row.recordedMinutes == 90)
        #expect(row.week.remainingMinutes == 90)
        #expect(row.placedMinutes == 60)
        #expect(row.amount == 30)
        #expect(row.canChange)

        coordinator.planNow()
        await Self.settle(coordinator)

        guard case .proposalReview(_, let set, _) = coordinator.state, let proposal = set.primary else {
            Issue.record("Expected a proposal, got \(coordinator.state)")
            return
        }
        let blocks = proposal.scheduleCandidates.filter { $0.workItemID == DeadlineTaskJourneyTests.step(report.id) }
        #expect(blocks.map(\.interval.durationMinutes) == [30])
    }

    @Test("다시 잡기 under one piece places its unused time and leaves the task's other piece as it is")
    func repairOnePiece() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 180, project: capstone, deadline: journey.dueOn(day: 7))
        let owner = journey.persistence.planningOwner
        let start = journey.now.addingTimeInterval(-3 * 3_600)
        let first = try await owner.createProjectWorkBlock(
            ProjectWorkBlockDraft(
                projectStepID: report.id, allocatedMinutes: 90,
                plannedStart: start, plannedEnd: start.addingTimeInterval(90 * 60)
            ),
            at: journey.now.addingTimeInterval(-12 * 3_600)
        )
        let saturday = Journey.date(day: 7, hour: 13)
        let second = try await owner.createProjectWorkBlock(
            ProjectWorkBlockDraft(
                projectStepID: report.id, allocatedMinutes: 90,
                plannedStart: saturday, plannedEnd: saturday.addingTimeInterval(90 * 60)
            ),
            at: journey.now.addingTimeInterval(-12 * 3_600)
        )
        _ = try await owner.logManualExecution(
            draft: ManualExecutionDraft(blockID: first.id, durationSeconds: 45 * 60, state: .partial),
            expectedBlockUpdatedAt: first.updatedAt,
            at: journey.now
        )
        let period = try PlanningTimeInterval(start: journey.now, end: Journey.date(day: 7, hour: 0))

        let repair = try await journey.dataSource.planningCycle(PlanningRequest(
            now: journey.now,
            horizon: DateInterval(start: period.start, end: period.end),
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: try WorkItemPlanningRequest(
                source: .projectStep(workItemID: report.id, projectID: capstone, lifeAreaID: area),
                purpose: .repairUnusedScheduledTime(scheduledBlockID: first.id),
                requestedDuration: try PlanningDuration(minutes: 45),
                selectedPeriod: period
            )
        ))
        guard case .proposals(let set) = repair.outcome, let proposal = set.primary else {
            Issue.record("Expected a 다시 잡기 proposal, got \(repair.outcome)")
            return
        }
        #expect(proposal.scheduleCandidates.map(\.interval.durationMinutes) == [45])
        #expect(proposal.existingBlockChanges.isEmpty)
        _ = try await journey.approvedBlockIDs(proposal)

        let kept = try await owner.fetchBlock(id: second.id)
        #expect(kept.planState == .planned)
        #expect(kept.plannedStart == saturday)
        #expect(journey.workItems(for: report.id, in: try await journey.session().context).isEmpty)
    }

    @Test("Reflect counts a task in three pieces as one task")
    func reflectCountsATaskOnce() async throws {
        // Each day has 80 free minutes, so each task of 225 minutes takes three pieces of 75.
        let journey = try await Self.monday(leavingFree: [
            Journey.monday: [(9 * 60, 10 * 60 + 20)], Journey.tuesday: [(9 * 60, 10 * 60 + 20)],
            Journey.wednesday: [(9 * 60, 10 * 60 + 20)], Journey.thursday: [(9 * 60, 10 * 60 + 20)],
            Journey.friday: [(9 * 60, 10 * 60 + 20)], Journey.saturday: [(9 * 60, 10 * 60 + 20)],
        ])
        defer { journey.close() }
        let area = try await journey.area("학업")
        let tidy = try await journey.workItem(
            "정리", minutes: 225, area: area, at: Self.yesterday(journey), deadline: journey.dueOn(day: 4)
        )
        let capstone = try await journey.project("캡스톤", area: area)
        let talk = try await journey.task("발표", minutes: 225, project: capstone, deadline: journey.dueOn(day: 7))
        let proposal = try #require(await journey.primaryProposal())
        #expect(proposal.scheduleCandidates.filter { $0.workItemID == Self.work(tidy) }.count == 3)
        #expect(proposal.scheduleCandidates.filter {
            $0.workItemID == DeadlineTaskJourneyTests.step(talk.id)
        }.count == 3)
        let created = try await journey.approvedBlockIDs(proposal)

        let sunday = journey.at(Journey.date(day: 8, hour: 20))
        let owner = sunday.persistence.planningOwner
        for id in created {
            let block = try await owner.fetchBlock(id: id)
            _ = try await owner.logManualExecution(
                draft: ManualExecutionDraft(
                    blockID: id,
                    durationSeconds: Int(block.plannedEnd.timeIntervalSince(block.plannedStart)),
                    state: .completed
                ),
                expectedBlockUpdatedAt: block.updatedAt,
                at: sunday.now
            )
        }
        let items = try ModelContext(sunday.persistence.container).fetch(FetchDescriptor<WorkItem>())
        for item in items {
            _ = try await owner.setWorkItemStatus(
                id: item.id, expectedUpdatedAt: item.updatedAt, status: .completed, at: sunday.now
            )
        }

        let cards = try await Phase7FReviewService(reader: owner, calendar: Journey.calendar)
            .makeReview(selection: .currentWeekToDate, asOf: sunday.now).workCards
        #expect(cards.tasks.completedInPeriod == 1)
        #expect(cards.tasks.left == 0)
        let project = try #require(cards.projects.first { $0.title == "캡스톤" })
        #expect(project.stepsCounted == 1)
        #expect(project.stepsDone == 1)
        #expect(project.doneMinutes == 225)
    }

    // MARK: - Helpers

    /// Monday 08:00 of the journey's week, with only `windows` free on each weekday.
    private static func monday(leavingFree windows: [Int: [(start: Int, end: Int)]]) async throws -> Journey {
        let journey = try await Journey.open(now: Journey.date(day: 2, hour: 8))
        for weekday in 1 ... 7 {
            try await journey.leaveFree(weekday: weekday, windows[weekday] ?? [])
        }
        return journey
    }

    private static func yesterday(_ journey: Journey) -> Date {
        journey.now.addingTimeInterval(-86_400)
    }

    private static func work(_ id: UUID) -> WorkItemID {
        WorkItemID(rawValue: "work-item:\(id.uuidString.lowercased())")
    }

    /// A planned block of a project's task, made at the journey's clock.
    @discardableResult
    private static func piece(
        of taskID: UUID,
        _ interval: PlanningTimeInterval,
        in journey: Journey
    ) async throws -> ScheduleBlockSnapshot {
        try await journey.persistence.planningOwner.createProjectWorkBlock(
            ProjectWorkBlockDraft(
                projectStepID: taskID, allocatedMinutes: interval.durationMinutes,
                plannedStart: interval.start, plannedEnd: interval.end
            ),
            at: journey.now
        )
    }

    private static func record(
        _ block: ScheduleBlockSnapshot,
        _ state: ExecutionState,
        minutes: Int,
        in journey: Journey
    ) async throws {
        _ = try await journey.persistence.planningOwner.logManualExecution(
            draft: ManualExecutionDraft(blockID: block.id, durationSeconds: minutes * 60, state: state),
            expectedBlockUpdatedAt: block.updatedAt,
            at: journey.now
        )
    }

    private static func list(_ source: WeeklyPlanListSource) throws -> WeeklyPlanList {
        try WeeklyPlanListBuilder(calendar: Journey.calendar).build(source)
    }

    /// The 계획 screen, opened and settled.
    private static func command(_ journey: Journey) async -> PlanningCommandCoordinator {
        let now = journey.now
        let coordinator = PlanningCommandCoordinator(
            dataSource: journey.dataSource,
            calendar: Journey.calendar,
            now: { now }
        )
        coordinator.start()
        await settle(coordinator)
        return coordinator
    }

    private static func settle(_ coordinator: PlanningCommandCoordinator) async {
        await coordinator.waitForCurrentOperation()
        await coordinator.executionFeedbackCoordinator?.waitForCurrentOperation()
    }
}

/// The places placement offers a task (S11): whole where it fits whole, else the fewest pieces
/// first, each at least 30 minutes in quarter hours.
@Suite("Task pieces: the places a task is offered")
struct TaskPiecesPackingTests {
    private func window(_ day: Int, _ start: Int, _ end: Int) throws -> PlanningTimeInterval {
        try PlanningTimeInterval(
            start: PersonalMVPJourney.date(day: day, hour: 0).addingTimeInterval(Double(start * 60)),
            end: PersonalMVPJourney.date(day: day, hour: 0).addingTimeInterval(Double(end * 60))
        )
    }

    @Test("A task goes whole wherever a window holds it whole, and is not split there")
    func wholeWhereItFits() throws {
        let result = try PlacementPackingGenerator.pieces(
            totalMinutes: 240,
            windows: [try window(2, 9 * 60, 11 * 60), try window(3, 9 * 60, 13 * 60)]
        )
        #expect(result == [[try window(3, 9 * 60, 13 * 60)]])
    }

    @Test("Where no window holds it, the fewest pieces come first, each at least 30 minutes in quarter hours")
    func fewestPiecesFirst() throws {
        let result = try PlacementPackingGenerator.pieces(
            totalMinutes: 240,
            windows: [try window(2, 9 * 60, 10 * 60), try window(3, 9 * 60, 12 * 60), try window(4, 9 * 60, 11 * 60)]
        )
        #expect(!result.isEmpty)
        #expect(result.count <= 3)
        #expect(result.first?.map(\.durationMinutes) == [180, 60])
        for packing in result {
            #expect(packing.reduce(0) { $0 + $1.durationMinutes } == 240)
            #expect(packing.allSatisfy { $0.durationMinutes >= 30 && $0.durationMinutes % 15 == 0 })
        }
    }

    @Test("A task whose length is not a multiple of 15 keeps its extra minutes in one piece")
    func oddLengthKeepsItsMinutesInOnePiece() throws {
        let result = try PlacementPackingGenerator.pieces(
            totalMinutes: 205,
            windows: [try window(2, 9 * 60, 11 * 60), try window(3, 9 * 60, 11 * 60)]
        )
        let first = try #require(result.first)
        #expect(first.map(\.durationMinutes) == [120, 85])
        #expect(result.allSatisfy { packing in packing.filter { $0.durationMinutes % 15 != 0 }.count == 1 })
    }

    @Test("A task under an hour has no pieces, and the last piece never gets under 30 minutes")
    func noPieceUnderThirtyMinutes() throws {
        let short = try PlacementPackingGenerator.pieces(
            totalMinutes: 45,
            windows: [try window(2, 9 * 60, 9 * 60 + 40), try window(3, 9 * 60, 9 * 60 + 40)]
        )
        #expect(short.isEmpty)
        let hour = try PlacementPackingGenerator.pieces(
            totalMinutes: 60,
            windows: [try window(2, 9 * 60, 9 * 60 + 40), try window(3, 9 * 60, 9 * 60 + 40)]
        )
        #expect(hour.first?.map(\.durationMinutes) == [30, 30])
        // 105 minutes in the first window would leave 15; the piece takes 90 and leaves 30.
        let tight = try PlacementPackingGenerator.pieces(
            totalMinutes: 120,
            windows: [try window(2, 9 * 60, 10 * 60 + 45), try window(3, 9 * 60, 9 * 60 + 30)]
        )
        #expect(tight.first?.map(\.durationMinutes) == [90, 30])
    }
}

/// The weekly list reads pieces as planning does (S4's contract): a task whose pieces later this
/// week hold its time is placed; one whose pieces do not stays in the week for the rest (S11).
@Suite("Weekly list rows of tasks in pieces")
struct TaskPiecesListTests {
    private typealias Fixture = WeeklyPlanListFixture

    @Test("A task whose pieces later this week do not hold its time stays in the week with the rest as its amount")
    func aPartlyPlacedTaskStaysInTheWeek() throws {
        let capstone = Fixture.project("캡스톤", .maintenance)
        let friday = PersonalMVPJourney.date(day: 6, hour: 14)
        let list = try Fixture.build(Fixture.source(
            projects: [capstone],
            tasks: [
                try Fixture.task("보고서", of: capstone, minutes: 240, dueDay: 7, order: 0, placedAt: friday, placedMinutes: 90),
                try Fixture.task("설문", of: capstone, minutes: 60, order: 1, placedAt: friday),
            ]
        ))

        let report = try #require(list.row("보고서"))
        #expect(report.canChange)
        #expect(report.placedStart == nil)
        #expect(report.placedMinutes == 90)
        #expect(report.amount == 150)
        #expect(report.level == .maintain)
        #expect(report.caption == .due)
        let survey = try #require(list.row("설문"))
        #expect(survey.placedStart == friday)
        #expect(!survey.canChange)
        #expect(list.projects.first?.project.amount == 150)
        #expect(WeeklyPlanListView.partlyPlacedText(90) == "1시간 30분 잡혀 있어요")
    }

    @Test("A begun task's pieces later this week count against its 남은 시간")
    func aBegunTasksPiecesCountAgainstItsRemainingTime() throws {
        let friday = PersonalMVPJourney.date(day: 6, hour: 14)
        let list = try Fixture.build(Fixture.source(tasks: [
            // 남은 시간 starts at 180 − 60 = 120, of which an hour is placed.
            try Fixture.task("초안", minutes: 180, begun: true, recorded: 60, order: 0, placedAt: friday, placedMinutes: 60),
            // 120 − 60 = 60, all of it placed.
            try Fixture.task("정리", minutes: 120, begun: true, recorded: 60, order: 1, placedAt: friday, placedMinutes: 60),
            // No 기록, so no 남은 시간 to start from: a piece placed holds it, as before.
            try Fixture.task("발표", minutes: 60, begun: true, order: 2, placedAt: friday, placedMinutes: 30),
        ]))

        let draft = try #require(list.row("초안"))
        #expect(draft.canChange)
        #expect(draft.week.remainingMinutes == 120)
        #expect(draft.amount == 60)
        #expect(list.changes.upserts.contains { $0.commitmentSource == draft.source })
        #expect(list.row("정리")?.placedStart == friday)
        #expect(list.row("발표")?.placedStart == friday)
    }
}
