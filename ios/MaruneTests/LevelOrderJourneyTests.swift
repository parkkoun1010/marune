import Foundation
import Testing
@testable import Marune

/// Time is shared out top-down, 반드시 → 최소 → 집중 → 유지 → 여유가 되면, and a routine's pace is
/// its level when no goal says otherwise (DECISIONS 2026-11-24 rule 3, step 1 S2).
@Suite("Levels and their order")
@MainActor
struct LevelOrderJourneyTests {
    private typealias Journey = PersonalMVPJourney

    @Test("In a tight week a 집중 routine keeps its occurrences before a 유지 routine, with no goal set")
    func aFocusRoutineKeepsItsOccurrences() async throws {
        // Three free hours hold three of the four occurrences.
        let journey = try await Journey.openWithThreeFreeHours()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let maintained = try await journey.routine("가끔", area: area, minutes: 60, occurrencesPerWeek: 1)
        let focused = try await journey.routine(
            "자주", area: area, minutes: 60, occurrencesPerWeek: 3, pace: .frontline
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: focused, in: proposal) == 3)
        #expect(journey.occurrences(of: maintained, in: proposal) == 0)
        #expect(try await journey.review(proposal).tradeoffs.contains("가끔 1회 못 넣음"))
    }

    @Test("A weekly target edited in 관리 plans even with a First Run 계속 goal")
    func aWeeklyTargetEditedInManagementPlans() async throws {
        let journey = try await Journey.open(now: Journey.date(day: 2))
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("건강")
        let exercise = try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        // First Run's 계속 with 더 힘주기 stored the count of that day.
        try await journey.confirmDefault(
            source: .routine(routineID: exercise), role: .focus, target: .desired(try .occurrences(3))
        )

        try await journey.editWeeklyTarget(of: exercise, to: 5)

        let proposal = try #require(await journey.primaryProposal())
        #expect(journey.occurrences(of: exercise, in: proposal) == 5)
        let commitment = try await journey.session().context.commitments.first {
            $0.source == .routine(routineID: exercise)
        }
        #expect(commitment?.policy.role == .focus)
    }

    @Test("A 여유 routine gets the free time left after 집중 and 유지")
    func anOptionalRoutineGetsTheTimeLeft() async throws {
        let (journey, routines) = try await weekWithAnOptionalRoutine()
        defer { journey.close() }

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: routines.focused, in: proposal) == 1)
        #expect(journey.occurrences(of: routines.maintained, in: proposal) == 1)
        #expect(journey.occurrences(of: routines.optional, in: proposal) == 1)
    }

    @Test("A 여유 routine gets nothing while a recovery block runs")
    func anOptionalRoutineWaitsWhileRecoveryRuns() async throws {
        let (journey, routines) = try await weekWithAnOptionalRoutine()
        defer { journey.close() }
        try journey.runningRecoveryBlock()

        let outcome = try await journey.dataSource.plan(journey.request)

        let optional = journey.commitmentID(of: routines.optional)
        #expect(!journey.scheduled(in: outcome).contains { $0.commitmentID == optional })
    }

    // Routines at the same level share a tight week evenly, one occurrence each in turn and an
    // odd one by list order, and the plan proposes that without asking (박건, 2026-11-25).

    @Test("Two 유지 routines with room for three occurrences get two and one, the first in the list two")
    func sameLevelRoutinesShareThreeOccurrences() async throws {
        // One free hour on each of Friday, Saturday, and Sunday, so the count of minutes runs short.
        let journey = try await Journey.openWithThreeFreeHoursInTheHorizon()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let first = try await journey.routine("첫째", area: area, minutes: 60, occurrencesPerWeek: 3)
        let second = try await journey.routine("둘째", area: area, minutes: 60, occurrencesPerWeek: 3)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: first, in: proposal) == 2)
        #expect(journey.occurrences(of: second, in: proposal) == 1)
        let tradeoffs = try await journey.review(proposal).tradeoffs
        #expect(tradeoffs.contains("첫째 1회 못 넣음"))
        #expect(tradeoffs.contains("둘째 2회 못 넣음"))
    }

    @Test("Two 유지 routines with room for four occurrences get two each")
    func sameLevelRoutinesShareFourOccurrences() async throws {
        // One free hour on each of the four days left, so either routine could take three.
        let journey = try await Journey.openLeavingFree([
            Journey.thursday: [(start: 22 * 60, end: 23 * 60)],
            Journey.friday: [(start: 9 * 60, end: 10 * 60)],
            Journey.saturday: [(start: 9 * 60, end: 10 * 60)],
            Journey.sunday: [(start: 9 * 60, end: 10 * 60)],
        ])
        defer { journey.close() }
        let area = try await journey.area("생활")
        let first = try await journey.routine("첫째", area: area, minutes: 60, occurrencesPerWeek: 3)
        let second = try await journey.routine("둘째", area: area, minutes: 60, occurrencesPerWeek: 3)

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: first, in: proposal) == 2)
        #expect(journey.occurrences(of: second, in: proposal) == 2)
    }

    @Test("An occurrence done this week counts in the turn: the routine without one gets the free hour")
    func anOccurrenceDoneThisWeekCounts() async throws {
        // Friday's hour is the only free time left.
        let journey = try await Journey.openLeavingFree([Journey.friday: [(start: 9 * 60, end: 10 * 60)]])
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
    }

    @Test("A 집중 routine and a 유지 routine short of minutes still fill 집중 first")
    func aFocusRoutineStillFillsFirst() async throws {
        let journey = try await Journey.openWithThreeFreeHoursInTheHorizon()
        defer { journey.close() }
        let area = try await journey.area("생활")
        let maintained = try await journey.routine("첫째", area: area, minutes: 60, occurrencesPerWeek: 3)
        let focused = try await journey.routine(
            "둘째", area: area, minutes: 60, occurrencesPerWeek: 3, pace: .frontline
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(journey.occurrences(of: focused, in: proposal) == 3)
        #expect(journey.occurrences(of: maintained, in: proposal) == 0)
    }

    /// Three free hours, and four occurrences: 집중 1, 유지 1, and 여유 2.
    private func weekWithAnOptionalRoutine() async throws -> (
        Journey, (focused: UUID, maintained: UUID, optional: UUID)
    ) {
        let journey = try await Journey.openWithThreeFreeHours()
        let area = try await journey.area("생활")
        let focused = try await journey.routine(
            "집중", area: area, minutes: 60, occurrencesPerWeek: 1, pace: .frontline
        )
        let maintained = try await journey.routine("유지", area: area, minutes: 60, occurrencesPerWeek: 1)
        let optional = try await journey.routine("여유", area: area, minutes: 60, occurrencesPerWeek: 2)
        // First Run's 계속 with 여유가 있을 때.
        try await journey.confirmDefault(
            source: .routine(routineID: optional),
            strength: .optional,
            role: .maintain,
            target: .desired(try .occurrences(2))
        )
        return (journey, (focused, maintained, optional))
    }
}
