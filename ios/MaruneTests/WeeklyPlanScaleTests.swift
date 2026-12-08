import Foundation
import Testing
@testable import Marune

/// A week with many items in it (step 1 S3, R6): each project's tasks share one commitment, so the
/// allocator's branches do not grow with the number of tasks.
@Suite("A busy week at scale")
@MainActor
struct WeeklyPlanScaleTests {
    private typealias Journey = PersonalMVPJourney

    @Test("20 routines, 6 projects with 30 due tasks, and 5 standalone due tasks in a busy week plan without the branch limit")
    func aBusyWeekPlans() async throws {
        // Monday 07:00 of a busy week: sleep and classes, a 유동 hour for meals every day, weekday
        // evenings and weekend afternoons taken, so less time is free than the items want.
        let journey = try await Journey.open(now: Journey.date(day: 2, hour: 7))
        defer { journey.close() }
        try await journey.typicalWeek()
        try await journey.flexibleProtectionEveryDay(startMinute: 12 * 60, windowMinutes: 120, requiredMinutes: 60)
        try await journey.recurring(
            "저녁 일정", kind: .fixedCommitment, weekdays: try RecurringWeekdaySet(bitmask: 0b011_1110),
            startMinute: 18 * 60, durationMinutes: 3 * 60
        )
        try await journey.recurring(
            "주말 일정", kind: .fixedCommitment, weekdays: try RecurringWeekdaySet(bitmask: 0b100_0001),
            startMinute: 13 * 60, durationMinutes: 6 * 60
        )
        let area = try await journey.area("생활")
        for index in 0 ..< 20 {
            try await journey.routine(
                "루틴 \(index)", area: area, minutes: [30, 45, 60][index % 3],
                occurrencesPerWeek: 1 + index % 3, pace: index % 4 == 0 ? .frontline : .maintenance
            )
        }
        var taskIDs: [UUID] = []
        for projectIndex in 0 ..< 6 {
            let project = try await journey.project(
                "프로젝트 \(projectIndex)", area: area,
                classification: projectIndex % 3 == 0 ? .focus : .maintenance
            )
            for taskIndex in 0 ..< 5 {
                taskIDs.append(try await journey.task(
                    "할 일 \(projectIndex)-\(taskIndex)",
                    minutes: [30, 45, 60, 90][(projectIndex + taskIndex) % 4],
                    project: project,
                    deadline: journey.dueOn(day: 4 + (projectIndex + taskIndex) % 5)
                ).id)
            }
        }
        for index in 0 ..< 5 {
            taskIDs.append(try await journey.workItem(
                "따로 할 일 \(index)", minutes: 60, area: area,
                at: journey.now.addingTimeInterval(-86_400), deadline: journey.dueOn(day: 5 + index % 4)
            ))
        }

        let clock = ContinuousClock()
        let started = clock.now
        let outcome = try await journey.dataSource.plan(journey.request)
        let elapsed = clock.now - started

        let tasks = Set(taskIDs.map { $0.uuidString.lowercased() })
        var proposals: [PlanningProposal] = []
        if case .proposals(let set) = outcome {
            proposals = [set.primary].compactMap { $0 } + set.alternatives
        }
        let placedTasks = (proposals.first?.scheduleCandidates ?? []).filter {
            tasks.contains($0.workItemID.rawValue.components(separatedBy: ":").last ?? "")
        }.count
        print("WEEKLY-PLAN-SCALE elapsed=\(elapsed) placedTasks=\(placedTasks) outcome=\(Self.kind(outcome))")
        if case .resolutionRequired(let options) = outcome {
            #expect(!options.contains { $0.kind == .chooseTradeoff }, "the branch limit was reached")
        }
        #expect(placedTasks > 0)
        // Nothing is left out that the free time the plan leaves could still hold (2026-11-25): this
        // week left five 유지 routines of an hour with no occurrence while its weekend stood free.
        for proposal in proposals {
            let fits = try await journey.leftOutWorkThatFits(in: proposal)
            #expect(fits.isEmpty, "left out though it fits: \(fits.joined(separator: "; "))")
            let named = try await journey.shortfallsThatDoNotAddUp(in: proposal)
            #expect(named.isEmpty, "named short though placed, or left out unnamed: \(named)")
        }
        // This week took 49 s before the speed fix of 2026-11-25 and 3–8 s after it, varying with
        // the order its random IDs give the search, and about 3–4 s since left-out work goes into
        // the free time first, the same day. The ceiling leaves room for a busy machine.
        #expect(elapsed < .seconds(20), "planning took \(elapsed)")
    }

    private static func kind(_ outcome: PlanningOutcome) -> String {
        switch outcome {
        case .proposals(let set): "proposals(primary: \(set.primary != nil), alternatives: \(set.alternatives.count))"
        case .resolutionRequired(let options): "resolutionRequired(\(options.map(\.kind)))"
        case .noAdditionalTime: "noAdditionalTime"
        }
    }
}
