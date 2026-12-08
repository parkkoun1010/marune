import Foundation
import SwiftData
import Testing
@testable import Marune

/// A week is Monday to Sunday everywhere (DECISIONS 2026-11-24 rule 1): a plan covers what is left
/// of this week, and a value set for the week holds Monday to next Monday whatever day it is set.
/// Until step 4 next week is planned from Monday 00:00.
@Suite("The Monday–Sunday week")
@MainActor
struct WeekBoundaryJourneyTests {
    private typealias Journey = PersonalMVPJourney

    @Test("A plan made on Thursday places nothing on or after next Monday")
    func aThursdayPlanStopsAtSunday() async throws {
        let journey = try await Journey.openLeavingFree([Journey.friday: [(9 * 60, 10 * 60)]])
        defer { journey.close() }
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        _ = try await journey.task("자료 조사", minutes: 60, project: capstone)
        _ = try await journey.task("초안", minutes: 120, project: capstone)
        try await journey.confirmTarget(
            source: .project(projectID: capstone),
            target: .desired(.duration(try PlanningDuration(minutes: 180))),
            role: .focus,
            strength: .intended
        )
        let coordinator = await command(journey)

        coordinator.planNow()
        await coordinator.waitForCurrentOperation()

        let nextMonday = Journey.date(day: 9, hour: 0)
        #expect(coordinator.session?.horizon == DateInterval(
            start: Journey.date(day: 5, hour: 0), end: nextMonday
        ))
        let candidates = proposed(coordinator)
        #expect(!candidates.isEmpty, "Friday's free hour still takes a task")
        #expect(candidates.allSatisfy { $0.interval.end <= nextMonday })
        #expect(review(coordinator)?.tradeoffs.contains("캡스톤 2시간 못 넣음") == true)
    }

    @Test("On Sunday at 20:00 the plan covers only the rest of Sunday")
    func aSundayEveningPlanCoversTheRestOfSunday() async throws {
        let journey = try await Journey.open(now: Journey.date(day: 8, hour: 20))
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        _ = try await journey.task("자료 조사", minutes: 60, project: capstone)
        _ = try await journey.task("초안", minutes: 120, project: capstone)
        try await journey.confirmTarget(
            source: .project(projectID: capstone),
            target: .desired(.duration(try PlanningDuration(minutes: 180))),
            role: .focus,
            strength: .intended
        )
        let coordinator = await command(journey)

        coordinator.planNow()
        await coordinator.waitForCurrentOperation()

        let monday = Journey.date(day: 9, hour: 0)
        #expect(coordinator.session?.horizon == DateInterval(start: Journey.date(day: 8, hour: 0), end: monday))
        let candidates = proposed(coordinator)
        #expect(!candidates.isEmpty)
        #expect(candidates.allSatisfy { $0.interval.start >= journey.now && $0.interval.end <= monday })
    }

    @Test("A goal changed on Thursday holds through Sunday and not next Monday to Wednesday")
    func aThursdayGoalStopsAtSunday() async throws {
        let thursday = try await Journey.open()
        defer { thursday.close() }
        try await thursday.typicalWeek()
        let area = try await thursday.area("건강")
        let exercise = try await thursday.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)

        try await changeGoal(of: exercise, to: 2, on: thursday)

        for (day, expected) in [(5, 2), (8, 2), (9, 3), (11, 3)] {
            let later = await command(thursday.at(Journey.date(day: day, hour: 9)))
            #expect(target(of: exercise, in: later) == .desired(try .occurrences(expected)), "day \(day)")
        }
    }

    @Test("Two changes in one week leave one stored row with the later value and two Trust events")
    func twoChangesInOneWeekUpdateOneRow() async throws {
        let thursday = try await Journey.open()
        defer { thursday.close() }
        try await thursday.typicalWeek()
        let area = try await thursday.area("건강")
        let exercise = try await thursday.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)

        try await changeGoal(of: exercise, to: 2, on: thursday)
        try await changeGoal(of: exercise, to: 4, on: thursday.at(Journey.date(day: 6, hour: 9)))

        let rows = try thursday.persistence.container.mainContext
            .fetch(FetchDescriptor<ConfirmedPlanningIntent>())
            .filter { $0.sourceStableID == exercise }
        #expect(rows.count == 1)
        let row = try #require(rows.first)
        #expect(row.desiredValue == 4)
        #expect(row.effectiveStart == Journey.date(day: 2, hour: 0))
        #expect(row.effectiveEnd == Journey.date(day: 9, hour: 0))
        let changes = try await intentChanges(of: exercise, in: thursday)
        #expect(changes.count == 2)
        #expect(changes.map(\.operation) == [.create, .update])
        #expect(changes.last?.beforePolicy?.desiredValue == 2)
        #expect(changes.last?.afterPolicy?.desiredValue == 4)
    }

    @Test("A today-plus-seven-days row stored before the change does not apply after its Sunday")
    func aSevenDayRowStopsAtItsSunday() async throws {
        let thursday = try await Journey.open()
        defer { thursday.close() }
        try await thursday.typicalWeek()
        let area = try await thursday.area("건강")
        let exercise = try await thursday.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        try await thursday.confirmTarget(
            source: .routine(routineID: exercise),
            target: .desired(try .occurrences(2)),
            period: DateInterval(start: Journey.date(day: 5, hour: 0), end: Journey.date(day: 12, hour: 0))
        )

        let sunday = await command(thursday.at(Journey.date(day: 8, hour: 9)))
        let monday = await command(thursday.at(Journey.date(day: 9, hour: 9)))

        #expect(target(of: exercise, in: sunday) == .desired(try .occurrences(2)))
        #expect(target(of: exercise, in: monday) == .desired(try .occurrences(3)))
    }

    // MARK: - Helpers

    private func command(_ journey: Journey) async -> PlanningCommandCoordinator {
        let now = journey.now
        let coordinator = PlanningCommandCoordinator(
            dataSource: journey.dataSource,
            calendar: Journey.calendar,
            now: { now }
        )
        coordinator.start()
        await coordinator.waitForCurrentOperation()
        await coordinator.executionFeedbackCoordinator?.waitForCurrentOperation()
        return coordinator
    }

    /// The weekly list on the 계획 screen: the routine's count for this week, stored by 계획
    /// 세우기 and planned. Until step 1 S5 this was 목표 수정, which the list replaced.
    private func changeGoal(of routine: UUID, to occurrences: Int, on journey: Journey) async throws {
        let coordinator = await command(journey)
        let row = try #require(coordinator.weeklyList?.rows.first { $0.source == .routine(routineID: routine) })
        coordinator.setCount(occurrences, of: row)
        coordinator.planNow()
        await coordinator.waitForCurrentOperation()
        await coordinator.executionFeedbackCoordinator?.waitForCurrentOperation()
        if case .failed = coordinator.state { Issue.record("The goal was not confirmed") }
    }

    private func target(of routine: UUID, in coordinator: PlanningCommandCoordinator) -> AllocationTargetIntent? {
        coordinator.session?.context.commitments.first {
            $0.source == .routine(routineID: routine)
        }?.policy.allocationTarget
    }

    private func proposed(_ coordinator: PlanningCommandCoordinator) -> [ScheduleCandidate] {
        let set: RankedProposalSet
        switch coordinator.state {
        case .proposalReview(_, let value, _), .tradeoffQuestion(_, let value, _):
            set = value
        default:
            Issue.record("Expected a proposal, got \(coordinator.state)")
            return []
        }
        return ([set.primary].compactMap { $0 } + set.alternatives).flatMap(\.scheduleCandidates)
    }

    private func review(_ coordinator: PlanningCommandCoordinator) -> ProposalReviewViewData? {
        guard case .proposalReview(_, _, let value) = coordinator.state else { return nil }
        return value
    }

    /// The intent changes the Trust ledger recorded for one item, oldest first.
    private func intentChanges(of sourceID: UUID, in journey: Journey) async throws -> [PlanningTrustIntentMutation] {
        let page = try await journey.persistence.planningOwner.fetchPlanningTrustEvents(limit: 200)
        return page.events.sorted { $0.localOrdinal < $1.localOrdinal }.flatMap { event -> [PlanningTrustIntentMutation] in
            guard case .valid(.intentBatch(let batch)) = event.decoded else { return [] }
            return batch.mutations.filter { $0.source.id == sourceID }
        }
    }
}

/// Reflect's goal for this week reads week values the way planning does (step 1, S1).
@Suite("Reflect's goal for this week")
struct WeekBoundaryReflectTargetTests {
    private let calendar = PersonalMVPJourney.calendar
    private let routineID = UUID(uuidString: "6A0B1C2D-0000-4000-8000-000000000001")!

    private func date(_ day: Int, _ hour: Int = 0) -> Date {
        PersonalMVPJourney.date(day: day, hour: hour)
    }

    private func goal(
        _ occurrences: Int,
        from start: Date,
        to end: Date,
        confirmedAt: Date
    ) throws -> ReviewPersistedIntentSnapshot {
        ReviewPersistedIntentSnapshot(
            id: UUID(),
            intent: try ConfirmedCommitmentIntent(
                commitmentSource: .routine(routineID: routineID),
                policy: CommitmentPolicy(
                    strength: .intended,
                    role: .maintain,
                    horizon: .weekly,
                    allocationTarget: .desired(try .occurrences(occurrences))
                ),
                intentSource: .iruConfirmed,
                scope: .horizonOverride(DateInterval(start: start, end: end))
            ),
            confirmedAt: confirmedAt,
            createdAt: confirmedAt,
            updatedAt: confirmedAt
        )
    }

    private func thisWeeksTarget(
        asOf: Date,
        intents: [ReviewPersistedIntentSnapshot]
    ) throws -> ReviewTargetEvidence {
        let period = try ReviewPeriodResolver(calendar: calendar).resolve(.currentWeekToDate, asOf: asOf)
        return ReviewTargetResolver().resolve(
            source: .routine(routineID),
            period: period,
            selection: .currentWeekToDate,
            asOf: asOf,
            intents: intents,
            metadata: ReviewSourceMetadata(
                source: .routine(routineID), displayTitle: "운동",
                createdAt: date(1).addingTimeInterval(-30 * 86_400),
                updatedAt: date(1).addingTimeInterval(-30 * 86_400),
                lifecycle: .eligible, currentDuration: try PlanningDuration(minutes: 60),
                routineTargetOccurrences: 3
            )
        )
    }

    @Test("This week's goal is the later of two overlapping goals")
    func theLaterGoalIsThisWeeks() throws {
        // First Run's 이번 주 on Monday, then a 목표 수정 of an older build on Wednesday.
        let firstRun = try goal(2, from: date(2), to: date(9), confirmedAt: date(2, 9))
        let edit = try goal(4, from: date(4), to: date(11), confirmedAt: date(4, 10))

        for intents in [[firstRun, edit], [edit, firstRun]] {
            #expect(try thisWeeksTarget(asOf: date(5, 15), intents: intents) == .exact(
                target: .desired(try .occurrences(4)), provenance: .exactBoundedIntent
            ))
        }
    }

    @Test("Last Thursday's goal is not this week's")
    func lastThursdaysGoalIsNotThisWeeks() throws {
        let lastThursday = try goal(2, from: date(5), to: date(12), confirmedAt: date(5, 9))

        #expect(try thisWeeksTarget(asOf: date(10, 15), intents: [lastThursday]) == .exact(
            target: .desired(try .occurrences(3)), provenance: .unchangedRoutineFallback
        ))
    }
}
