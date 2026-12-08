import Foundation
import Testing
@testable import Marune

/// A deadline counts by itself (DECISIONS 2026-11-24 rule 2): a task due within 7 days joins the
/// week with no goal, at its project's level, earliest deadline first (step 1 S3, Q1).
@Suite("Tasks with a deadline")
@MainActor
struct DeadlineTaskJourneyTests {
    private typealias Journey = PersonalMVPJourney

    @Test("A task due Saturday with an estimate is planned before Saturday with no goal")
    func aTaskDueSaturdayIsPlanned() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))

        let proposal = try #require(await journey.primaryProposal())

        let block = try #require(proposal.scheduleCandidates.first { $0.workItemID == Self.step(report.id) })
        #expect(block.interval.durationMinutes == 60)
        #expect(block.interval.end <= Journey.date(day: 8, hour: 0))
    }

    @Test("A task due in three weeks is not planned this week")
    func aTaskDueInThreeWeeksWaits() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let draft = try await journey.task("초안", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        let final = try await journey.task("최종본", minutes: 60, project: capstone, deadline: journey.dueOn(day: 26))

        let proposal = try #require(await journey.primaryProposal())

        let planned = Set(proposal.scheduleCandidates.map(\.workItemID))
        #expect(planned.contains(Self.step(draft.id)))
        #expect(!planned.contains(Self.step(final.id)))
        #expect(journey.workItems(for: final.id, in: try await journey.session().context).isEmpty)
    }

    @Test("Three tasks of a 유지 project due this week go in earliest deadline first when two fit, and the third is named")
    func earliestDeadlineFirst() async throws {
        // Friday 09:00–11:00 is all the time left, two hours for three one-hour tasks.
        let journey = try await Journey.openLeavingFree([Journey.friday: [(9 * 60, 11 * 60)]])
        defer { journey.close() }
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        // Typed in the order Sunday, Saturday, Friday, so neither list order nor deadline is the other.
        let sunday = try await journey.task("발표", minutes: 60, project: capstone, deadline: journey.dueOn(day: 8))
        let saturday = try await journey.task("초안", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        let friday = try await journey.task("자료 조사", minutes: 60, project: capstone, deadline: journey.dueOn(day: 6))

        let proposal = try #require(await journey.primaryProposal())

        #expect(Set(proposal.scheduleCandidates.map(\.workItemID)) == [
            Self.step(friday.id), Self.step(saturday.id),
        ])
        #expect(!proposal.scheduleCandidates.contains { $0.workItemID == Self.step(sunday.id) })
        #expect(try await journey.review(proposal).tradeoffs.contains("캡스톤 1시간 못 넣음"))
    }

    @Test("A 반드시 project's due tasks are required; one without 예상 시간 stops the plan and is named")
    func aRequiredProjectsDueTasksAreRequired() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        try await journey.confirmDefault(
            source: .project(projectID: capstone), strength: .required, role: .focus, target: .none
        )
        let report = try await journey.task("보고서", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        let tidy = try await journey.task("정리", minutes: 30, project: capstone)

        let proposal = try #require(await journey.primaryProposal())

        let reportGrant = proposal.allocationPlan.grants.first { $0.workItemID == Self.step(report.id) }
        #expect(reportGrant?.tier == .required)
        #expect(!proposal.scheduleCandidates.contains { $0.workItemID == Self.step(tidy.id) })

        _ = try await journey.task("자료 조사", minutes: nil, project: capstone, deadline: journey.dueOn(day: 6))
        guard case .resolutionRequired(let options) = try await journey.dataSource.plan(journey.request) else {
            Issue.record("A 반드시 task without 예상 시간 stops the plan")
            return
        }
        let rows = PlanningCommandPresentationMapper().resolutions(options, session: try await journey.session())
        let row = try #require(rows.first { $0.title == "필요한 정보 입력" })
        #expect(row.detail == "자료 조사 · 예상 시간이 없어요.\n예상 시간을 넣으면 계획을 다시 세울 수 있어요.")
    }

    @Test("A task past its deadline is not planned")
    func aTaskPastItsDeadlineIsNotPlanned() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.deadlineProject("캡스톤", area: area, deadline: Journey.date(day: 20, hour: 18))
        let late = try await journey.task("보고서", minutes: 60, project: capstone, deadline: journey.dueOn(day: 4))

        let context = try await journey.session().context

        #expect(journey.workItems(for: late.id, in: context).isEmpty)
        let proposal = await journey.primaryProposal()
        #expect(proposal?.scheduleCandidates.contains { $0.workItemID == Self.step(late.id) } != true)
    }

    @Test("A task of a 보류 project is not planned")
    func aTaskOfAProjectOnHoldIsNotPlanned() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let paused = try await journey.project("캡스톤", area: area, classification: .onHold)
        let report = try await journey.task("보고서", minutes: 60, project: paused, deadline: journey.dueOn(day: 7))

        let context = try await journey.session().context

        #expect(journey.workItems(for: report.id, in: context).isEmpty)
    }

    @Test("A task with a future block is not asked for again")
    func aTaskWithAFutureBlockIsNotAskedAgain() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        let start = Journey.date(day: 6, hour: 9)
        _ = try await journey.persistence.planningOwner.createProjectWorkBlock(
            ProjectWorkBlockDraft(
                projectStepID: report.id, allocatedMinutes: 60,
                plannedStart: start, plannedEnd: start.addingTimeInterval(3_600)
            ),
            at: journey.now
        )

        let context = try await journey.session().context

        #expect(journey.workItems(for: report.id, in: context).isEmpty)
    }

    @Test("A task given 집중 this week is planned at 집중 inside a 유지 project")
    func aTaskGivenFocusThisWeek() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 60, project: capstone)
        let draft = try await journey.task("초안", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        try await journey.confirmTarget(
            source: .workItem(workItemID: report.id), target: .none, role: .focus, strength: .intended
        )

        let proposal = try #require(await journey.primaryProposal())

        let grants = proposal.allocationPlan.grants
        #expect(grants.first { $0.workItemID == Self.step(report.id) }?.tier == .focusDesired)
        #expect(grants.first { $0.workItemID == Self.step(draft.id) }?.tier == .maintainDesired)
    }

    static func step(_ id: UUID) -> WorkItemID {
        WorkItemID(rawValue: "project-step:\(id.uuidString.lowercased())")
    }
}
