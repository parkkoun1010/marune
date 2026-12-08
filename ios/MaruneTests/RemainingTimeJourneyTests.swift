import Foundation
import SwiftData
import Testing
@testable import Marune

/// A task already begun is planned for its 남은 시간, the time the user says is left this week,
/// and is left out and named without one (DECISIONS 2026-11-24 rule 12, step 1 S3).
@Suite("A task already begun")
@MainActor
struct RemainingTimeJourneyTests {
    private typealias Journey = PersonalMVPJourney

    @Test("A 진행 중 task with 남은 시간 2시간 is planned for two hours")
    func remainingTimeIsPlanned() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 60, project: capstone)
        try await journey.markInProgress(report)

        try await remainingTime(of: report.id, minutes: 120, in: journey)

        let proposal = try #require(await journey.primaryProposal())
        let blocks = proposal.scheduleCandidates.filter { $0.workItemID == DeadlineTaskJourneyTests.step(report.id) }
        #expect(blocks.map(\.interval.durationMinutes) == [120])
    }

    @Test("With no 남은 시간 a begun task is left out and named")
    func noRemainingTimeIsNamed() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 60, project: capstone)
        try await journey.markInProgress(report)

        let proposal = try #require(await journey.primaryProposal())

        #expect(!proposal.scheduleCandidates.contains { $0.workItemID == DeadlineTaskJourneyTests.step(report.id) })
        #expect(try await journey.review(proposal).tradeoffs.contains("보고서 못 넣음 · 남은 시간을 적지 않았어요."))
    }

    @Test("남은 시간 written this week does not apply next week")
    func remainingTimeEndsWithTheWeek() async throws {
        let thursday = try await Journey.open()
        defer { thursday.close() }
        try await thursday.typicalWeek()
        let area = try await thursday.area("학업")
        let capstone = try await thursday.project("캡스톤", area: area)
        let report = try await thursday.task("보고서", minutes: 60, project: capstone)
        try await thursday.markInProgress(report)
        try await remainingTime(of: report.id, minutes: 120, in: thursday)
        let monday = thursday.at(Journey.date(day: 9, hour: 9))

        let proposal = try #require(await monday.primaryProposal())

        #expect(!proposal.scheduleCandidates.contains { $0.workItemID == DeadlineTaskJourneyTests.step(report.id) })
        #expect(try await monday.review(proposal).tradeoffs.contains("보고서 못 넣음 · 남은 시간을 적지 않았어요."))
    }

    @Test("시간 잡기 for a due task keeps its project's level")
    func findingTimeKeepsTheProjectsLevel() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area, classification: .focus)
        let report = try await journey.task("보고서", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        let period = try PlanningTimeInterval(start: journey.now, end: Journey.date(day: 7, hour: 0))

        let cycle = try await journey.dataSource.planningCycle(PlanningRequest(
            now: journey.now,
            horizon: DateInterval(start: period.start, end: period.end),
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: try WorkItemPlanningRequest(
                source: .projectStep(workItemID: report.id, projectID: capstone, lifeAreaID: area),
                requestedDuration: try PlanningDuration(minutes: 60),
                selectedPeriod: period
            )
        ))

        let request = try #require(cycle.loaded.build.context.commitments.first {
            $0.intentSource == .workItemPlanningRequest
        })
        #expect(request.policy.strength == .intended)
        #expect(request.policy.role == .focus)
        guard case .proposals = cycle.outcome else {
            Issue.record("Expected a 시간 잡기 proposal, got \(cycle.outcome)")
            return
        }
    }

    @Test("다시 잡기 after an 일부 record places the unused time, and the task leaves the week's work")
    func repairAfterAPartialRecord() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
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
        let period = try PlanningTimeInterval(start: journey.now, end: Journey.date(day: 7, hour: 0))

        let repair = try await journey.dataSource.planningCycle(PlanningRequest(
            now: journey.now,
            horizon: DateInterval(start: period.start, end: period.end),
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: try WorkItemPlanningRequest(
                source: .projectStep(workItemID: report.id, projectID: capstone, lifeAreaID: area),
                purpose: .repairUnusedScheduledTime(scheduledBlockID: block.id),
                requestedDuration: try PlanningDuration(minutes: 30),
                selectedPeriod: period
            )
        ))
        guard case .proposals(let set) = repair.outcome, let proposal = set.primary else {
            Issue.record("Expected a 다시 잡기 proposal, got \(repair.outcome)")
            return
        }
        #expect(proposal.scheduleCandidates.map(\.interval.durationMinutes) == [30])
        _ = try await journey.approvedBlockIDs(proposal)

        let week = try await journey.session()
        #expect(journey.workItems(for: report.id, in: week.context).isEmpty)
        let weekly = try #require(await journey.primaryProposal())
        #expect(!(try await journey.review(weekly).tradeoffs.contains { $0.hasPrefix("보고서") }))
    }

    @Test("A missed block of a due task gives that task's replan reason")
    func aMissedBlockGivesTheReplanReason() async throws {
        let thursday = try await Journey.open()
        defer { thursday.close() }
        try await thursday.typicalWeek()
        let area = try await thursday.area("학업")
        let capstone = try await thursday.project("캡스톤", area: area)
        let report = try await thursday.task("보고서", minutes: 60, project: capstone, deadline: thursday.dueOn(day: 7))
        let created = try await thursday.approvedBlockIDs(try #require(await thursday.primaryProposal()))
        var reportBlock: ScheduleBlockSnapshot?
        for id in created {
            let block = try await thursday.persistence.planningOwner.fetchBlock(id: id)
            if block.projectWorkBlock?.projectStepIDSnapshot == report.id { reportBlock = block }
        }
        let block = try #require(reportBlock)
        let later = thursday.at(block.plannedEnd.addingTimeInterval(3_600))
        _ = try await later.persistence.planningOwner.logManualExecution(
            draft: ManualExecutionDraft(blockID: block.id, durationSeconds: 0, state: .notDone),
            expectedBlockUpdatedAt: block.updatedAt,
            at: later.now
        )

        let feedback = try #require(later.dataSource.executionFeedback)
        let cycle = try await feedback.evaluate(ExecutionFeedbackRequest(
            planningRequest: later.request, triggerSource: .userRequestedRefresh
        ))

        let project = CommitmentResolver.commitmentID(for: .project(projectID: capstone))
        #expect(cycle.evaluation.assessment.reasons.contains(.targetCoverageLost(commitmentID: project)))
    }

    // MARK: - Begun in an earlier week (rule 12, after S5)

    @Test("A task whose only 일부 record is from last week is begun: the list fills in its 남은 시간, picks it, and 계획 세우기 plans that time")
    func anEarlierPartialRecordIsBegun() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 180, project: capstone, deadline: journey.dueOn(day: 7))
        try await record(of: report.id, at: lastThursday, .partial, minutes: 60, in: journey)
        let coordinator = await command(journey)

        let row = try #require(coordinator.weeklyList?.row("보고서"))
        #expect(row.isBegun)
        #expect(row.recordedMinutes == 60)
        #expect(row.week.remainingMinutes == 120)
        #expect(row.level == .maintain)

        coordinator.planNow()
        await settle(coordinator)

        guard case .proposalReview(_, let set, _) = coordinator.state, let proposal = set.primary else {
            Issue.record("Expected a proposal, got \(coordinator.state)")
            return
        }
        let blocks = proposal.scheduleCandidates.filter { $0.workItemID == DeadlineTaskJourneyTests.step(report.id) }
        #expect(blocks.map(\.interval.durationMinutes) == [120])
    }

    @Test("With no 남은 시간, a task whose only 일부 record is from last week is left out and named")
    func anEarlierPartialRecordWithNoRemainingTimeIsNamed() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 180, project: capstone, deadline: journey.dueOn(day: 7))
        try await record(of: report.id, at: lastThursday, .partial, minutes: 60, in: journey)

        let proposal = try #require(await journey.primaryProposal())

        #expect(!proposal.scheduleCandidates.contains { $0.workItemID == DeadlineTaskJourneyTests.step(report.id) })
        #expect(try await journey.review(proposal).tradeoffs.contains("보고서 못 넣음 · 남은 시간을 적지 않았어요."))
    }

    @Test("Last week's 일부 that was corrected, a 완료, or a 못 함 does not make a task begun")
    func otherEarlierRecordsDoNotMakeATaskBegun() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let survey = try await journey.task("설문", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        let talk = try await journey.task("발표", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        let code = try await journey.task("코드 정리", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        // 설문's 일부 was corrected to 못 함, which voids it.
        try await correct(
            try await record(of: survey.id, at: lastThursday, .partial, minutes: 30, in: journey),
            to: .notDone, in: journey
        )
        try await record(of: talk.id, at: lastThursday, .completed, minutes: 60, in: journey)
        try await record(of: code.id, at: lastThursday, .notDone, minutes: 0, in: journey)

        let listed = try await journey.dataSource.weeklyPlanList(journey.now).tasks
        let planned = try WeeklyLevelInput(
            snapshot: try await journey.session().loaded.build.snapshot, calendar: Journey.calendar
        ).tasks
        for task in [survey, talk, code] {
            #expect(listed.first { $0.id == task.id }?.isBegun == false)
            #expect(planned.first { $0.id == task.id }?.isBegun == false)
        }
        let proposal = try #require(await journey.primaryProposal())
        for task in [survey, talk, code] {
            let blocks = proposal.scheduleCandidates.filter { $0.workItemID == DeadlineTaskJourneyTests.step(task.id) }
            #expect(blocks.map(\.interval.durationMinutes) == [60])
        }
    }

    @Test("The weekly list's read and planning agree on which tasks have begun, and on their levels")
    func theListAndPlanningAgreeOnBegun() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        // Begun: an 일부 of last week only, due this week or with no deadline; 진행 중; an 일부 of
        // this week.
        let report = try await journey.task("보고서", minutes: 180, project: capstone, deadline: journey.dueOn(day: 7))
        let notes = try await journey.task("자료 정리", minutes: 120, project: capstone)
        let talk = try await journey.task("발표", minutes: 60, project: capstone)
        let draft = try await journey.task("초안", minutes: 90, project: capstone)
        try await record(of: report.id, at: lastThursday, .partial, minutes: 60, in: journey)
        try await record(of: notes.id, at: lastThursday, .partial, minutes: 30, in: journey)
        try await journey.markInProgress(talk)
        try await record(of: draft.id, at: Journey.date(day: 4, hour: 17), .partial, minutes: 30, in: journey)
        // Not begun: a corrected 일부, a 완료, and a 못 함 of last week, and no record.
        let survey = try await journey.task("설문", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        let check = try await journey.task("검토", minutes: 60, project: capstone)
        let code = try await journey.task("코드 정리", minutes: 60, project: capstone)
        let plan = try await journey.task("계획서", minutes: 60, project: capstone)
        try await correct(
            try await record(of: survey.id, at: lastThursday, .partial, minutes: 30, in: journey),
            to: .notDone, in: journey
        )
        try await record(of: check.id, at: lastThursday, .completed, minutes: 60, in: journey)
        try await record(of: code.id, at: lastThursday, .notDone, minutes: 0, in: journey)

        let source = try await journey.dataSource.weeklyPlanList(journey.now)
        let snapshot = try await journey.session().loaded.build.snapshot
        let input = try WeeklyLevelInput(snapshot: snapshot, calendar: Journey.calendar)

        let listed = Dictionary(uniqueKeysWithValues: source.tasks.map { ($0.id, $0.isBegun) })
        let planned = Dictionary(uniqueKeysWithValues: input.tasks.map { ($0.id, $0.isBegun) })
        #expect(listed == planned)
        #expect(Set(listed.filter(\.value).keys) == [report.id, notes.id, talk.id, draft.id])
        #expect(Set(listed.keys) == [
            report.id, notes.id, talk.id, draft.id, survey.id, check.id, code.id, plan.id,
        ])
        let list = try WeeklyPlanListBuilder(calendar: Journey.calendar).build(source)
        for value in try WeeklyLevelResolver().resolve(input) {
            let row = try #require(list.rows.first { $0.source == value.source }, "\(value.source)")
            #expect(row.level == value.level, "\(row.title)")
        }
    }

    @Test("Correcting last week's 일부 after the list was read makes 계획 세우기 stale, so its 남은 시간 is not stored")
    func correctingAnEarlierPartialRecordMakesTheListStale() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 180, project: capstone, deadline: journey.dueOn(day: 7))
        let partial = try await record(of: report.id, at: lastThursday, .partial, minutes: 60, in: journey)
        let coordinator = await command(journey)
        // Another screen corrects last week's 일부 to 완료 while the list is open.
        try await correct(partial, to: .completed, in: journey)

        coordinator.planNow()
        await settle(coordinator)

        guard case .stale = coordinator.state else {
            Issue.record("Expected the stale state, got \(coordinator.state)")
            return
        }
        #expect(try await journey.persistence.planningOwner.phase7FConfirmedIntentSnapshots(limit: 1_000).isEmpty)
    }

    // MARK: - 남은 시간 counts down (after S11, 박건 2026-11-26)

    @Test("남은 시간 2시간 confirmed Monday less a 1-hour piece done Tuesday: on Wednesday the list shows 1시간, planning asks 1 hour, and 계획 세우기 plans 1 hour")
    func remainingTimeCountsDown() async throws {
        let (monday, _, report) = try await mondayWithABegunReport()
        defer { monday.close() }
        try await remainingTime(of: report, minutes: 120, in: monday)
        try await record(of: report, at: Journey.date(day: 3, hour: 9), .completed, minutes: 60, hours: 1, in: monday)
        let wednesday = monday.at(Journey.date(day: 4, hour: 9))
        let coordinator = await command(wednesday)

        let row = try #require(coordinator.weeklyList?.row("보고서"))
        #expect(row.recordedMinutes == 60)
        #expect(row.week.remainingMinutes == 60)
        #expect(row.amount == 60)
        let demand = try await wednesday.session().context.demandEstimates.first {
            $0.workItemID == DeadlineTaskJourneyTests.step(report)
        }
        #expect(demand?.planningDuration.minutes == 60)

        let (proposal, _) = try await plan(coordinator)
        #expect(minutes(of: report, in: proposal) == [60])
    }

    @Test("A record finalized before the 남은 시간 was confirmed is not taken off")
    func aRecordBeforeTheConfirmationIsNotTakenOff() async throws {
        let (monday, _, report) = try await mondayWithABegunReport()
        defer { monday.close() }
        // Monday 07:00–08:00, marked 완료 at 08:00, an hour before 남은 시간 is confirmed.
        try await record(of: report, at: Journey.date(day: 2, hour: 7), .completed, minutes: 60, hours: 1, in: monday)
        try await remainingTime(of: report, minutes: 120, in: monday)
        let coordinator = await command(monday.at(Journey.date(day: 4, hour: 9)))

        let row = try #require(coordinator.weeklyList?.row("보고서"))
        #expect(row.recordedMinutes == 60)
        #expect(row.week.remainingMinutes == 120)
        let (proposal, _) = try await plan(coordinator)
        #expect(minutes(of: report, in: proposal) == [120])
    }

    @Test("A missed record of a day before the 남은 시간 was confirmed, made after it, is not taken off")
    func aMissedRecordOfAnEarlierDayIsNotTakenOff() async throws {
        let (monday, _, report) = try await mondayWithABegunReport()
        defer { monday.close() }
        // Monday 14:00–15:00 has no record until Tuesday 10:00, an hour after 남은 시간 is confirmed.
        try await remainingTime(of: report, minutes: 120, in: monday.at(Journey.date(day: 3, hour: 9)))
        try await record(
            of: report, at: Journey.date(day: 2, hour: 14), .completed, minutes: 60, hours: 1,
            recordedAt: Journey.date(day: 3, hour: 10), in: monday
        )
        let coordinator = await command(monday.at(Journey.date(day: 4, hour: 9)))

        let row = try #require(coordinator.weeklyList?.row("보고서"))
        #expect(row.recordedMinutes == 60)
        #expect(row.week.remainingMinutes == 120)
        let (proposal, _) = try await plan(coordinator)
        #expect(minutes(of: report, in: proposal) == [120])
    }

    @Test("A record taken back takes off nothing, and one made in its place takes off its own minutes")
    func aRecordTakenBackTakesOffNothing() async throws {
        let (monday, _, report) = try await mondayWithABegunReport()
        defer { monday.close() }
        try await remainingTime(of: report, minutes: 120, in: monday)
        let done = try await record(of: report, at: Journey.date(day: 3, hour: 9), .completed, minutes: 60, hours: 1, in: monday)
        try await takeBack(done, in: monday.at(Journey.date(day: 3, hour: 11)))
        let cleared = await command(monday.at(Journey.date(day: 3, hour: 11)))
        #expect(cleared.weeklyList?.row("보고서")?.recordedMinutes == 0)
        #expect(cleared.weeklyList?.row("보고서")?.week.remainingMinutes == 120)

        try await recordAgain(done, .partial, minutes: 30, in: monday.at(Journey.date(day: 3, hour: 12)))
        let again = await command(monday.at(Journey.date(day: 4, hour: 9)))
        #expect(again.weeklyList?.row("보고서")?.recordedMinutes == 30)
        #expect(again.weeklyList?.row("보고서")?.week.remainingMinutes == 90)
    }

    @Test("A record first made before the 남은 시간 was confirmed is not taken off when it is taken back and made again")
    func aRecordMadeAgainCountsAsFirstMade() async throws {
        let (monday, _, report) = try await mondayWithABegunReport()
        defer { monday.close() }
        // Monday 07:00–08:00, marked 완료 at 08:00; 남은 시간 is confirmed at 09:00.
        let done = try await record(of: report, at: Journey.date(day: 2, hour: 7), .completed, minutes: 60, hours: 1, in: monday)
        try await remainingTime(of: report, minutes: 120, in: monday)
        try await takeBack(done, in: monday.at(Journey.date(day: 2, hour: 10)))
        try await recordAgain(done, .completed, minutes: 60, in: monday.at(Journey.date(day: 2, hour: 11)))
        let coordinator = await command(monday.at(Journey.date(day: 4, hour: 9)))

        let row = try #require(coordinator.weeklyList?.row("보고서"))
        #expect(row.recordedMinutes == 60)
        #expect(row.week.remainingMinutes == 120)
    }

    @Test("An 일부 takes off the minutes entered for it")
    func aPartialRecordTakesOffItsMinutes() async throws {
        let (monday, _, report) = try await mondayWithABegunReport()
        defer { monday.close() }
        try await remainingTime(of: report, minutes: 120, in: monday)
        try await record(of: report, at: Journey.date(day: 3, hour: 9), .partial, minutes: 45, hours: 1, in: monday)
        let coordinator = await command(monday.at(Journey.date(day: 4, hour: 9)))

        #expect(coordinator.weeklyList?.row("보고서")?.week.remainingMinutes == 75)
        let (proposal, _) = try await plan(coordinator)
        #expect(minutes(of: report, in: proposal) == [75])
    }

    @Test("A corrected record counts only as corrected: a 완료 changed to an 일부 of 30 minutes takes off 30, and the voided 완료 nothing")
    func aVoidedRecordTakesOffNothing() async throws {
        let (monday, _, report) = try await mondayWithABegunReport()
        defer { monday.close() }
        try await remainingTime(of: report, minutes: 120, in: monday)
        let done = try await record(of: report, at: Journey.date(day: 3, hour: 9), .completed, minutes: 60, hours: 1, in: monday)
        try await correct(done, to: .partial, minutes: 30, in: monday.at(Journey.date(day: 3, hour: 11)))
        let coordinator = await command(monday.at(Journey.date(day: 4, hour: 9)))

        let row = try #require(coordinator.weeklyList?.row("보고서"))
        #expect(row.recordedMinutes == 30)
        #expect(row.week.remainingMinutes == 90)
        let (proposal, _) = try await plan(coordinator)
        #expect(minutes(of: report, in: proposal) == [90])
    }

    @Test("Once the work recorded since reaches the 남은 시간, the task asks nothing more this week and is not named")
    func atZeroNothingMoreIsAsked() async throws {
        let (monday, capstone, report) = try await mondayWithABegunReport()
        defer { monday.close() }
        let survey = try await monday.task("설문", minutes: 60, project: capstone, deadline: monday.dueOn(day: 7))
        try await remainingTime(of: report, minutes: 60, in: monday)
        try await record(of: report, at: Journey.date(day: 3, hour: 9), .completed, minutes: 60, hours: 1, in: monday)
        let wednesday = monday.at(Journey.date(day: 4, hour: 9))
        let coordinator = await command(wednesday)

        // The list keeps it in the week, so its 남은 시간 can be raised again.
        let row = try #require(coordinator.weeklyList?.row("보고서"))
        #expect(row.week.remainingMinutes == 0)
        #expect(row.level == .maintain)
        #expect(row.canChange)
        #expect(row.placedStart == nil)
        #expect(wednesday.workItems(for: report, in: try await wednesday.session().context).isEmpty)

        let (proposal, review) = try await plan(coordinator)
        #expect(minutes(of: report, in: proposal).isEmpty)
        #expect(minutes(of: survey.id, in: proposal) == [60])
        #expect(!review.tradeoffs.contains { $0.hasPrefix("보고서") })
    }

    /// Claude's call: a correction is the record it replaces, so one made after the confirmation of
    /// a record finalized before it takes nothing off.
    @Test("Correcting, after the confirmation, a record finalized before it takes nothing off")
    func correctingAnEarlierRecordTakesNothingOff() async throws {
        let (monday, _, report) = try await mondayWithABegunReport()
        defer { monday.close() }
        let partial = try await record(of: report, at: Journey.date(day: 2, hour: 7), .partial, minutes: 30, hours: 1, in: monday)
        try await remainingTime(of: report, minutes: 120, in: monday)
        try await correct(partial, to: .partial, minutes: 45, in: monday.at(Journey.date(day: 3, hour: 12)))
        let coordinator = await command(monday.at(Journey.date(day: 4, hour: 9)))

        let row = try #require(coordinator.weeklyList?.row("보고서"))
        #expect(row.recordedMinutes == 45)
        #expect(row.week.remainingMinutes == 120)
        let (proposal, _) = try await plan(coordinator)
        #expect(minutes(of: report, in: proposal) == [120])
    }

    /// Claude's call: confirming the figure first confirmed again is a confirmation, so the count
    /// starts again from it.
    @Test("Setting in the list the figure first confirmed starts the count again")
    func confirmingTheFirstFigureAgainStartsAgain() async throws {
        let (monday, _, report) = try await mondayWithABegunReport()
        defer { monday.close() }
        try await remainingTime(of: report, minutes: 120, in: monday)
        try await record(of: report, at: Journey.date(day: 3, hour: 9), .completed, minutes: 60, hours: 1, in: monday)
        let coordinator = await command(monday.at(Journey.date(day: 4, hour: 9)))
        let row = try #require(coordinator.weeklyList?.row("보고서"))
        #expect(row.week.remainingMinutes == 60)

        coordinator.setRemaining(120, of: row)
        #expect(coordinator.weeklyList?.row("보고서")?.week.remainingMinutes == 120)
        let (proposal, _) = try await plan(coordinator)

        #expect(minutes(of: report, in: proposal) == [120])
        #expect(coordinator.weeklyList?.row("보고서")?.week.remainingMinutes == 120)
    }

    @Test("A task picked at another level counts down too, and no shortfall is named for it")
    func aPickedTaskCountsDownToo() async throws {
        let (monday, _, report) = try await mondayWithABegunReport()
        defer { monday.close() }
        // 집중 with 남은 시간 2시간, as the list stores a pick of a begun task of a 유지 project.
        try await monday.confirmTarget(
            source: .workItem(workItemID: report),
            target: .desired(.duration(try PlanningDuration(minutes: 120))),
            role: .focus,
            strength: .intended
        )
        try await record(of: report, at: Journey.date(day: 3, hour: 9), .completed, minutes: 60, hours: 1, in: monday)
        let coordinator = await command(monday.at(Journey.date(day: 4, hour: 9)))

        let row = try #require(coordinator.weeklyList?.row("보고서"))
        #expect(row.level == .focus)
        #expect(row.week.remainingMinutes == 60)
        let (proposal, review) = try await plan(coordinator)
        #expect(minutes(of: report, in: proposal) == [60])
        #expect(!review.tradeoffs.contains { $0.hasPrefix("보고서") })
    }

    /// Monday 2 November 09:00 with sleep and classes, and 보고서 (예상 3시간) of 캡스톤 marked 진행 중.
    // MARK: - A project slot's records (U1, 2026-12-05)

    @Test("A record on a project slot's block names no task: a task of the project keeps its 남은 시간 and is not begun")
    func aProjectSlotsRecordsNameNoTask() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 180, project: capstone)
        try await remainingTime(of: report.id, minutes: 120, in: journey)
        // The project's slot block of this morning, as stamping will make it.
        let context = journey.persistence.container.mainContext
        let project = try #require(try context.fetch(FetchDescriptor<Project>()).first { $0.id == capstone })
        let start = journey.now.addingTimeInterval(-3 * 3_600)
        let made = start.addingTimeInterval(-86_400)
        let slot = ScheduledBlock(
            title: project.title, kind: .projectStepWork, planState: .planned, constraint: .flexible,
            availability: .busy, approvalSource: .planningProposal, plannedStart: start,
            plannedEnd: start.addingTimeInterval(90 * 60), estimatedMinutes: 90,
            timeZoneIdentifier: Journey.calendar.timeZone.identifier, approvedAt: made,
            lifeArea: project.lifeArea, createdAt: made
        )
        context.insert(slot)
        context.insert(ProjectWorkBlock(
            projectIDSnapshot: project.id, workItemIDSnapshot: nil, projectTitleSnapshot: project.title,
            workItemTitleSnapshot: "", estimatedMinutesSnapshot: 90, workItem: nil, scheduledBlock: slot,
            createdAt: made
        ))
        try context.save()

        // A 완료, corrected to an 일부.
        let owner = journey.persistence.planningOwner
        let done = try await owner.logManualExecution(
            draft: ManualExecutionDraft(blockID: slot.id, durationSeconds: 90 * 60, state: .completed),
            expectedBlockUpdatedAt: try await owner.fetchBlock(id: slot.id).updatedAt,
            at: journey.now
        )
        let partial = try await owner.replaceFinalizedExecution(
            recordID: done.id,
            expectedRecordUpdatedAt: done.updatedAt,
            replacement: .manual(ManualExecutionDraft(blockID: slot.id, durationSeconds: 30 * 60, state: .partial)),
            at: journey.now
        )
        #expect(partial.executionState == .partial)
        for record in [done, partial] {
            #expect(record.projectStepIDSnapshot == nil)
            #expect(record.routineIDSnapshot == nil)
            #expect(record.lifeAreaIDSnapshot == area)
        }

        let listed = try #require(try await journey.dataSource.weeklyPlanList(journey.now).tasks.first {
            $0.id == report.id
        })
        #expect(!listed.isBegun)
        #expect(listed.recordedMinutes == 0)
        #expect(listed.recordedSinceRemaining == 0)
        let planned = try WeeklyLevelInput(
            snapshot: try await journey.session().loaded.build.snapshot, calendar: Journey.calendar
        ).tasks
        #expect(planned.first { $0.id == report.id }?.isBegun == false)
    }

    private func mondayWithABegunReport() async throws -> (Journey, capstone: UUID, report: UUID) {
        let journey = try await Journey.open(now: Journey.date(day: 2, hour: 9))
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 180, project: capstone)
        try await journey.markInProgress(report)
        return (journey, capstone, report.id)
    }

    /// 계획 세우기 on the opened screen: the primary proposal and its review.
    private func plan(
        _ coordinator: PlanningCommandCoordinator
    ) async throws -> (PlanningProposal, ProposalReviewViewData) {
        coordinator.planNow()
        await settle(coordinator)
        guard case .proposalReview(_, let set, let review) = coordinator.state, let proposal = set.primary else {
            Issue.record("Expected a proposal, got \(coordinator.state)")
            throw PlanningError.invalidRequest
        }
        return (proposal, review)
    }

    /// The lengths of the blocks the proposal gives a project's task.
    private func minutes(of taskID: UUID, in proposal: PlanningProposal) -> [Int] {
        proposal.scheduleCandidates
            .filter { $0.workItemID == DeadlineTaskJourneyTests.step(taskID) }
            .map(\.interval.durationMinutes)
    }

    /// 남은 시간 as the weekly list stores it when 계획 세우기 is pressed: this week's value of the
    /// task, a duration with no level of its own.
    private func remainingTime(of taskID: UUID, minutes: Int, in journey: Journey) async throws {
        try await journey.confirmTarget(
            source: .workItem(workItemID: taskID),
            target: .desired(.duration(try PlanningDuration(minutes: minutes))),
            role: .unspecified,
            strength: .intended
        )
    }

    /// Thursday 29 October 10:00, a week before the journey's Thursday.
    private var lastThursday: Date {
        Journey.date(day: 5, hour: 10).addingTimeInterval(-7 * 86_400)
    }

    /// A block of the task from `start`, two hours unless `hours` says otherwise, made the day
    /// before, with its record entered when the block ended.
    @discardableResult
    private func record(
        of taskID: UUID,
        at start: Date,
        _ state: ExecutionState,
        minutes: Int,
        hours: Int = 2,
        recordedAt: Date? = nil,
        in journey: Journey
    ) async throws -> ExecutionRecordSnapshot {
        let owner = journey.persistence.planningOwner
        let end = start.addingTimeInterval(Double(hours * 3_600))
        let block = try await owner.createProjectWorkBlock(
            ProjectWorkBlockDraft(projectStepID: taskID, allocatedMinutes: hours * 60, plannedStart: start, plannedEnd: end),
            at: start.addingTimeInterval(-86_400)
        )
        return try await owner.logManualExecution(
            draft: ManualExecutionDraft(blockID: block.id, durationSeconds: minutes * 60, state: state),
            expectedBlockUpdatedAt: block.updatedAt,
            at: recordedAt ?? end
        )
    }

    /// The record taken back now, so its block has none.
    private func takeBack(_ record: ExecutionRecordSnapshot, in journey: Journey) async throws {
        try await journey.persistence.planningOwner.clearFinalizedExecution(
            recordID: record.id,
            expectedRecordUpdatedAt: record.updatedAt,
            at: journey.now
        )
    }

    /// A record of the block of one that was taken back, made now.
    private func recordAgain(
        _ record: ExecutionRecordSnapshot,
        _ state: ExecutionState,
        minutes: Int,
        in journey: Journey
    ) async throws {
        let owner = journey.persistence.planningOwner
        let blockID = try #require(record.scheduledBlockIDSnapshot)
        let block = try await owner.fetchBlock(id: blockID)
        _ = try await owner.logManualExecution(
            draft: ManualExecutionDraft(blockID: blockID, durationSeconds: minutes * 60, state: state),
            expectedBlockUpdatedAt: block.updatedAt,
            at: journey.now
        )
    }

    /// The record corrected now, as its block's detail corrects one: the record is voided and
    /// replaced, with `minutes` entered, else none for 못 함 and two hours for the others.
    private func correct(
        _ record: ExecutionRecordSnapshot,
        to state: ExecutionState,
        minutes: Int? = nil,
        in journey: Journey
    ) async throws {
        let blockID = try #require(record.scheduledBlockIDSnapshot)
        _ = try await journey.persistence.planningOwner.replaceFinalizedExecution(
            recordID: record.id,
            expectedRecordUpdatedAt: record.updatedAt,
            replacement: .manual(ManualExecutionDraft(
                blockID: blockID,
                durationSeconds: minutes.map { $0 * 60 } ?? (state == .notDone ? 0 : 2 * 3_600),
                state: state
            )),
            at: journey.now
        )
    }

    /// The 계획 screen, opened and settled.
    private func command(_ journey: Journey) async -> PlanningCommandCoordinator {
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

    private func settle(_ coordinator: PlanningCommandCoordinator) async {
        await coordinator.waitForCurrentOperation()
        await coordinator.executionFeedbackCoordinator?.waitForCurrentOperation()
    }
}
