import Foundation
import Testing
@testable import Marune

/// The weekly list on the 계획 screen (step 1 S5, plan §3): the coordinator keeps the list's
/// draft, 계획 세우기 stores exactly what changed for this week and then plans, and nothing is
/// stored from a list that is stale or was read in the week before.
@Suite("The weekly list on the 계획 screen")
@MainActor
struct PlanningCommandWeeklyListTests {
    private typealias Journey = PersonalMVPJourney

    @Test("A change in the list marks it changed and stores nothing")
    func aChangeMarksTheList() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        let coordinator = await command(journey)
        #expect(!coordinator.isListChanged)
        let exercise = try #require(coordinator.weeklyList?.row("운동"))
        #expect(exercise.level == .maintain)

        coordinator.setLevel(.focus, of: exercise)

        #expect(coordinator.isListChanged)
        let changed = try #require(coordinator.weeklyList?.row("운동"))
        #expect(changed.level == .focus)
        #expect(changed.isThisWeekOnly)
        #expect(try await storedRows(journey).isEmpty)
    }

    @Test("계획 세우기 stores exactly the changed rows for this week, then plans with them")
    func planningStoresTheChangedRowsThenPlans() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("건강")
        let exercise = try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        let reading = try await journey.routine("독서", area: area, minutes: 30, occurrencesPerWeek: 2)
        let capstone = try await journey.project("캡스톤", area: area)
        _ = try await journey.task("보고서", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        let coordinator = await command(journey)

        coordinator.setLevel(.focus, of: try #require(coordinator.weeklyList?.row("운동")))
        coordinator.setCount(4, of: try #require(coordinator.weeklyList?.row("운동")))
        coordinator.planNow()
        await settle(coordinator)

        let week = PlanningWeek(calendar: Journey.calendar).overridePeriod(now: journey.now)
        #expect(try await storedRows(journey) == [try ConfirmedCommitmentIntent(
            commitmentSource: .routine(routineID: exercise),
            policy: CommitmentPolicy(
                strength: .intended, role: .focus, horizon: .weekly,
                allocationTarget: .desired(try .occurrences(4))
            ),
            intentSource: .horizonOverride,
            scope: .horizonOverride(week)
        )])
        let batches = try await intentBatches(journey)
        #expect(batches.count == 1)
        #expect(batches.first?.mutations.map(\.source.id) == [exercise])
        guard case .proposalReview(_, let set, _) = coordinator.state, let proposal = set.primary else {
            Issue.record("Expected a proposal, got \(coordinator.state)")
            return
        }
        #expect(journey.occurrences(of: exercise, in: proposal) == 4)
        #expect(journey.occurrences(of: reading, in: proposal) == 2)
        // The list reads the stored value back, and the draft is empty again.
        #expect(!coordinator.isListChanged)
        #expect(coordinator.weeklyList?.row("운동")?.isThisWeekOnly == true)
        #expect(coordinator.weeklyList?.row("운동")?.amount == 4)
    }

    @Test("기본으로 clears this week's stored value at 계획 세우기")
    func backToTheDefaultClearsAtPlanning() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("건강")
        let exercise = try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        let coordinator = await command(journey)
        coordinator.setCount(4, of: try #require(coordinator.weeklyList?.row("운동")))
        coordinator.planNow()
        await settle(coordinator)
        #expect(try await storedRows(journey).count == 1)

        coordinator.resetToDefault(try #require(coordinator.weeklyList?.row("운동")))
        coordinator.planNow()
        await settle(coordinator)

        #expect(try await storedRows(journey).isEmpty)
        guard case .proposalReview(_, let set, _) = coordinator.state, let proposal = set.primary else {
            Issue.record("Expected a proposal, got \(coordinator.state)")
            return
        }
        #expect(journey.occurrences(of: exercise, in: proposal) == 3)
        #expect(coordinator.weeklyList?.row("운동")?.isThisWeekOnly == false)
    }

    @Test("A list that went stale stores nothing, keeps its change, and 계획 다시 세우기 stores it")
    func aStaleListStoresNothing() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("건강")
        let exercise = try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        let coordinator = await command(journey)
        coordinator.setCount(4, of: try #require(coordinator.weeklyList?.row("운동")))
        // Another screen changes the store while the list is open.
        try await journey.routine("명상", area: area, minutes: 30, occurrencesPerWeek: 1)

        coordinator.planNow()
        await settle(coordinator)

        guard case .stale = coordinator.state else {
            Issue.record("Expected the stale state, got \(coordinator.state)")
            return
        }
        #expect(try await storedRows(journey).isEmpty)
        #expect(try await intentBatches(journey).isEmpty)
        #expect(coordinator.isListChanged)
        #expect(coordinator.weeklyList?.row("운동")?.amount == 4)
        #expect(coordinator.weeklyList?.row("명상") != nil)

        coordinator.replanAfterStale()
        await settle(coordinator)

        #expect(try await storedRows(journey).map(\.commitmentSource) == [.routine(routineID: exercise)])
        guard case .proposalReview(_, let set, _) = coordinator.state, let proposal = set.primary else {
            Issue.record("Expected a proposal, got \(coordinator.state)")
            return
        }
        #expect(journey.occurrences(of: exercise, in: proposal) == 4)
    }

    @Test("A change while a proposal shows drops the proposal and stores nothing")
    func aChangeDropsTheProposal() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        let coordinator = await command(journey)
        coordinator.planNow()
        await settle(coordinator)
        guard case .proposalReview = coordinator.state else {
            Issue.record("Expected a proposal, got \(coordinator.state)")
            return
        }

        coordinator.setCount(2, of: try #require(coordinator.weeklyList?.row("운동")))

        guard case .idle = coordinator.state else {
            Issue.record("Expected the proposal to be dropped, got \(coordinator.state)")
            return
        }
        #expect(coordinator.isListChanged)
        #expect(try await storedRows(journey).isEmpty)
    }

    @Test("Iru's \"운동 이번 주 4번\" sets the row to 4 and stores nothing")
    func iruFillsTheList() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        let coordinator = await command(journey)

        coordinator.setIntentText("운동 이번 주 4번")
        coordinator.submitIntent()
        await settle(coordinator)

        let row = try #require(coordinator.weeklyList?.row("운동"))
        #expect(row.amount == 4)
        #expect(row.level == .maintain)
        #expect(row.isThisWeekOnly)
        #expect(coordinator.isListChanged)
        #expect(coordinator.intentText.isEmpty)
        guard case .idle = coordinator.state else {
            Issue.record("Expected the list to wait for 계획 세우기, got \(coordinator.state)")
            return
        }
        #expect(try await storedRows(journey).isEmpty)
        #expect(try await intentBatches(journey).isEmpty)
    }

    @Test("A list read on Sunday at 23:58 and confirmed on Monday at 00:01 stores nothing and reads the new week")
    func aSundayListConfirmedOnMondayStoresNothing() async throws {
        let clock = MutablePlanningClock(Journey.date(day: 8, hour: 23, minute: 58))
        let journey = try await Journey.open(now: clock.value)
        defer { journey.close() }
        let area = try await journey.area("건강")
        try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        let coordinator = PlanningCommandCoordinator(
            dataSource: journey.dataSource,
            calendar: Journey.calendar,
            now: { clock.value }
        )
        coordinator.start()
        await settle(coordinator)
        #expect(coordinator.weeklyList?.week == DateInterval(
            start: Journey.date(day: 2, hour: 0), end: Journey.date(day: 9, hour: 0)
        ))
        coordinator.setCount(5, of: try #require(coordinator.weeklyList?.row("운동")))

        clock.set(Journey.date(day: 9, hour: 0, minute: 1))
        coordinator.planNow()
        await settle(coordinator)

        guard case .stale = coordinator.state else {
            Issue.record("Expected the stale state, got \(coordinator.state)")
            return
        }
        #expect(try await storedRows(journey).isEmpty)
        #expect(try await intentBatches(journey).isEmpty)
        #expect(!coordinator.isListChanged)
        #expect(coordinator.weeklyList?.week == DateInterval(
            start: Journey.date(day: 9, hour: 0), end: Journey.date(day: 16, hour: 0)
        ))
        #expect(coordinator.weeklyList?.row("운동")?.amount == 3)
    }

    @Test("Picking a project's task gives it the project's level, and the pick follows the project")
    func aPickFollowsTheProject() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let talk = try await journey.task("발표", minutes: 60, project: capstone, deadline: journey.dueOn(day: 26))
        _ = try await journey.task("보고서", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        let coordinator = await command(journey)
        #expect(coordinator.weeklyList?.row("발표")?.level == .rest)

        coordinator.setPicked(true, of: try #require(coordinator.weeklyList?.row("발표")))
        #expect(coordinator.weeklyList?.row("발표")?.level == .maintain)

        coordinator.setLevel(.focus, of: try #require(coordinator.weeklyList?.row("캡스톤")))
        #expect(coordinator.weeklyList?.row("발표")?.level == .focus)
        // 보고서 joined by itself (due Saturday) and follows the project without a value of its own.
        #expect(coordinator.weeklyList?.row("보고서")?.level == .focus)
        let upserts = try #require(coordinator.weeklyList?.changes.upserts)
        #expect(Set(upserts.map(\.commitmentSource)) == [
            .project(projectID: capstone), .workItem(workItemID: talk.id),
        ])

        coordinator.setPicked(false, of: try #require(coordinator.weeklyList?.row("발표")))
        #expect(coordinator.weeklyList?.row("발표")?.level == .rest)
        #expect(coordinator.weeklyList?.changes.upserts.map(\.commitmentSource) == [.project(projectID: capstone)])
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
        await settle(coordinator)
        return coordinator
    }

    private func settle(_ coordinator: PlanningCommandCoordinator) async {
        await coordinator.waitForCurrentOperation()
        await coordinator.executionFeedbackCoordinator?.waitForCurrentOperation()
    }

    /// Every stored planning value, decoded.
    private func storedRows(_ journey: Journey) async throws -> [ConfirmedCommitmentIntent] {
        try await journey.persistence.planningOwner.phase7FConfirmedIntentSnapshots(limit: 1_000)
            .map(\.intent)
    }

    /// The intent batches the Trust ledger recorded, oldest first.
    private func intentBatches(_ journey: Journey) async throws -> [PlanningTrustIntentBatchPayload] {
        let page = try await journey.persistence.planningOwner.fetchPlanningTrustEvents(limit: 200)
        return page.events.sorted { $0.localOrdinal < $1.localOrdinal }.compactMap { event in
            guard case .valid(.intentBatch(let batch)) = event.decoded else { return nil }
            return batch
        }
    }
}

private final class MutablePlanningClock: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue: Date

    init(_ value: Date) {
        storedValue = value
    }

    var value: Date {
        lock.withLock { storedValue }
    }

    func set(_ value: Date) {
        lock.withLock { storedValue = value }
    }
}
