import Foundation
import Testing
@testable import Marune

/// A plan leaves out no work that the free time it leaves could still hold (2026-11-25). The
/// leave-out step searched the whole plan again for each piece of work it added back, and a search
/// that stopped at its state limit left out work an open stretch could hold.
@Suite("Work a plan leaves out")
@MainActor
struct LeftOutWorkJourneyTests {
    private typealias Journey = PersonalMVPJourney

    @Test("Six 유지 routines and a task due tonight all get their place beside a report no free stretch can hold")
    func everyRoutineGetsItsPlace() async throws {
        // Thursday night has one free hour, which the task due tonight needs. Saturday and Sunday
        // have three free stretches of three hours each. The report needs four hours by Friday,
        // which no free time before then holds, even in pieces (S11), so the plan cannot place
        // whole and the leave-out step decides what goes in.
        let journey = try await Journey.openLeavingFree([
            Journey.thursday: [(start: 22 * 60, end: 23 * 60)],
            Journey.saturday: [(9 * 60, 12 * 60), (14 * 60, 17 * 60), (19 * 60, 22 * 60)],
            Journey.sunday: [(9 * 60, 12 * 60), (14 * 60, 17 * 60), (19 * 60, 22 * 60)],
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        let yesterday = journey.now.addingTimeInterval(-86_400)
        try await journey.workItem(
            "제출", minutes: 30, area: area, at: yesterday, deadline: journey.dueOn(day: 5)
        )
        try await journey.workItem(
            "보고서", minutes: 240, area: area, at: yesterday, deadline: journey.dueOn(day: 6)
        )
        var routines: [UUID] = []
        for index in 1 ... 6 {
            routines.append(try await journey.routine(
                "루틴 \(index)", area: area, minutes: 45, occurrencesPerWeek: 1
            ))
        }

        let outcome = try await journey.dataSource.plan(journey.request)

        guard case .proposals(let set) = outcome else {
            Issue.record("no proposal: \(outcome)")
            return
        }
        for proposal in [set.primary].compactMap({ $0 }) + set.alternatives {
            let fits = try await journey.leftOutWorkThatFits(in: proposal)
            #expect(fits.isEmpty, "left out though it fits: \(fits.joined(separator: "; "))")
            #expect(routines.map { journey.occurrences(of: $0, in: proposal) } == [1, 1, 1, 1, 1, 1])
            #expect(try journey.keepsTheOneLength(routines, in: proposal))
            #expect(try await journey.shortfallsThatDoNotAddUp(in: proposal).isEmpty)
            let review = try await journey.review(proposal)
            #expect(review.tradeoffs.filter { $0.hasSuffix("못 넣음") } == ["보고서 4시간 못 넣음"])
        }
    }

    // What is left out goes in the plan's order: routines of a level in turn, and a commitment's
    // tasks earliest deadline first, as the allocator gives them out.

    @Test("Where one free stretch holds an hour, the routine with none done this week gets it")
    func theRoutineWithFewerThisWeekGetsTheStretch() async throws {
        // Friday's ninety minutes hold one occurrence of an hour. The short stretches of the
        // weekend hold none, but their minutes let the allocator grant both, so placement decides.
        let journey = try await Journey.openLeavingFree([
            Journey.friday: [(start: 9 * 60, end: 10 * 60 + 30)],
            Journey.saturday: [(9 * 60, 9 * 60 + 45), (10 * 60, 10 * 60 + 45), (11 * 60, 11 * 60 + 45)],
            Journey.sunday: [(9 * 60, 9 * 60 + 45)],
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        let first = try await journey.routine("첫째", area: area, minutes: 60, occurrencesPerWeek: 3)
        let second = try await journey.routine("둘째", area: area, minutes: 60, occurrencesPerWeek: 3)
        try await journey.completedOccurrence(
            of: first, at: Journey.date(day: 5, hour: 9), plannedMinutes: 60, actualMinutes: 60
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: first, in: proposal) == 0)
        #expect(journey.occurrences(of: second, in: proposal) == 1)
        #expect(try await journey.leftOutWorkThatFits(in: proposal).isEmpty)
    }

    @Test("Where one free stretch holds an hour, a project's task due sooner gets it")
    func theTaskDueSoonerGetsTheStretch() async throws {
        // Random IDs once settled which task the leave-out step tried first, so one pass would
        // prove little. Saturday's stretches of 25 minutes hold no piece of 30 (S11), but their
        // minutes let the allocator grant both, so placement decides.
        for attempt in 0 ..< 4 {
            let journey = try await Journey.openLeavingFree([
                Journey.friday: [(start: 9 * 60, end: 10 * 60)],
                Journey.saturday: [(9 * 60, 9 * 60 + 25), (10 * 60, 10 * 60 + 25), (11 * 60, 11 * 60 + 25)],
            ])
            defer { journey.close() }
            let area = try await journey.area("생활")
            let project = try await journey.project("캡스톤", area: area)
            // First in the list, due later.
            let talk = try await journey.task("발표", minutes: 60, project: project, deadline: journey.dueOn(day: 8))
            let report = try await journey.task("보고서", minutes: 60, project: project, deadline: journey.dueOn(day: 6))

            let proposal = try #require(await journey.primaryProposal(), "attempt \(attempt)")

            let placed = Set(proposal.scheduleCandidates.map(\.workItemID.rawValue))
            #expect(placed.contains { $0.hasSuffix(report.id.uuidString.lowercased()) }, "attempt \(attempt)")
            #expect(!placed.contains { $0.hasSuffix(talk.id.uuidString.lowercased()) }, "attempt \(attempt)")
            #expect(
                try await journey.review(proposal).tradeoffs.contains("캡스톤 1시간 못 넣음"),
                "attempt \(attempt)"
            )
        }
    }
}
