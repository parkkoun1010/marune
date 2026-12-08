import Foundation
import Testing
@testable import Marune

/// What the week stepper asked the data source for, and what it was told.
private actor SteppingProbe {
    private(set) var loaded: [ReviewPeriodSelection] = []
    private(set) var weekReads = 0
    private var weeks: [Int]
    private var weekReadFails = false

    init(weeks: [Int]) {
        self.weeks = weeks
    }

    func recordLoad(_ selection: ReviewPeriodSelection) { loaded.append(selection) }

    func readWeeks() throws -> [Int] {
        weekReads += 1
        if weekReadFails { throw PlanningError.invalidSnapshotHorizon }
        return weeks
    }

    func set(weeks: [Int]) { self.weeks = weeks }

    func failWeekReads() { weekReadFails = true }
}

@MainActor
@Suite("Reflect week stepping")
struct ReflectWeekSteppingTests {
    private let calendar = ReflectRealityFixture.calendar

    private func dataSource(_ probe: SteppingProbe) -> ReviewCommandDataSource {
        let calendar = calendar
        return ReviewCommandDataSource(
            load: { selection, asOf in
                await probe.recordLoad(selection)
                let period = try ReviewPeriodResolver(calendar: calendar).resolve(selection, asOf: asOf)
                return ReviewSnapshot(
                    period: period,
                    periodSelection: selection,
                    generatedAsOf: asOf,
                    reviewRevision: ReviewRevision(rawValue: "probe|\(selection.identity)"),
                    basedOnPlanningRevision: PlanningRevision(rawValue: "probe"),
                    commitmentSummaries: [],
                    planExecutionFacts: [],
                    unlinkedExecution: [],
                    areaTime: .empty,
                    calibrationFacts: [],
                    calibrationSuggestions: [],
                    diagnostics: []
                )
            },
            apply: { _, _ in throw PlanningError.invalidSnapshotHorizon },
            periodsWithAreaTime: { _ in [.week: try await probe.readWeeks()] }
        )
    }

    /// Wednesday 2026-08-19 15:00: this week is 08-17, week 2 is 08-03, week 5 is 07-13.
    private func coordinator(_ probe: SteppingProbe, steps: Bool = true) -> ReviewCoordinator {
        ReviewCoordinator(
            dataSource: dataSource(probe),
            calendar: calendar,
            now: { ReflectRealityFixture.asOf },
            initialSelection: .currentWeekToDate,
            stepsThroughPeriods: steps
        )
    }

    @Test("it opens on the current week and knows the weeks before it")
    func opensOnTheCurrentWeek() async {
        let coordinator = coordinator(SteppingProbe(weeks: [2, 5]))
        coordinator.start()
        await coordinator.waitForCurrentOperation()

        #expect(coordinator.selection == .currentWeekToDate)
        #expect(coordinator.periodsWithAreaTime(for: .week) == [2, 5])
        #expect(coordinator.canStepToPreviousPeriod)
        #expect(!coordinator.canStepToNextPeriod)
        #expect(coordinator.periodLabel == "8월 17일–19일 · 진행 중")
        #expect(coordinator.presentation?.period == "8월 17일–19일 · 진행 중")
    }

    @Test("back goes to the nearest earlier week with area time, skipping the empty ones")
    func stepsBackAcrossEmptyWeeks() async {
        let probe = SteppingProbe(weeks: [2, 5])
        let coordinator = coordinator(probe)
        coordinator.start()
        await coordinator.waitForCurrentOperation()

        coordinator.stepToPreviousPeriod()
        #expect(coordinator.selection == .completedWeek(weeksBack: 2))
        await coordinator.waitForCurrentOperation()
        #expect(await probe.loaded == [.currentWeekToDate, .completedWeek(weeksBack: 2)])
        #expect(coordinator.presentation?.period == "8월 3일–9일")
        #expect(coordinator.canStepToPreviousPeriod)
        #expect(coordinator.canStepToNextPeriod)

        coordinator.stepToPreviousPeriod()
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.selection == .completedWeek(weeksBack: 5))
        #expect(coordinator.presentation?.period == "7월 13일–19일")
        // No week before it has area time, so there is nowhere to go and nothing is loaded.
        #expect(!coordinator.canStepToPreviousPeriod)
        coordinator.stepToPreviousPeriod()
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.selection == .completedWeek(weeksBack: 5))
        #expect(await probe.loaded.count == 3)
    }

    @Test("forward goes to the nearest later week with area time, and last to the current week")
    func stepsForward() async {
        let probe = SteppingProbe(weeks: [2, 5])
        let coordinator = coordinator(probe)
        coordinator.start()
        await coordinator.waitForCurrentOperation()
        coordinator.select(.completedWeek(weeksBack: 5))
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.canStepToNextPeriod)

        coordinator.stepToNextPeriod()
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.selection == .completedWeek(weeksBack: 2))

        // Week 1 has no area time, so the next step is the current week itself.
        coordinator.stepToNextPeriod()
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.selection == .currentWeekToDate)
        #expect(!coordinator.canStepToNextPeriod)
        coordinator.stepToNextPeriod()
        #expect(coordinator.selection == .currentWeekToDate)
    }

    @Test("the current week is reachable even when no earlier week has area time")
    func currentWeekIsAlwaysReachable() async {
        let coordinator = coordinator(SteppingProbe(weeks: []))
        coordinator.start()
        await coordinator.waitForCurrentOperation()
        #expect(!coordinator.canStepToPreviousPeriod)

        coordinator.select(.completedWeek(weeksBack: 7))
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.canStepToNextPeriod)
        coordinator.stepToNextPeriod()
        #expect(coordinator.selection == .currentWeekToDate)
    }

    @Test("a week read that fails leaves the arrows off, and the current week still loads")
    func failedWeekReadIsHarmless() async {
        let probe = SteppingProbe(weeks: [2])
        await probe.failWeekReads()
        let coordinator = coordinator(probe)
        coordinator.start()
        await coordinator.waitForCurrentOperation()

        #expect(coordinator.periodsWithAreaTime(for: .week).isEmpty)
        #expect(!coordinator.canStepToPreviousPeriod)
        #expect(coordinator.presentation?.period == "8월 17일–19일 · 진행 중")
    }

    @Test("the label follows the selection at once, before the week has loaded")
    func labelFollowsTheSelection() async {
        let coordinator = coordinator(SteppingProbe(weeks: [2, 5]))
        coordinator.start()
        await coordinator.waitForCurrentOperation()

        coordinator.stepToPreviousPeriod()
        #expect(coordinator.presentation == nil)
        #expect(coordinator.periodLabel == "8월 3일–9일")
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.periodLabel == "8월 3일–9일")
    }

    @Test("two steps in a row end on the second week, and only its review is kept")
    func stepsInARow() async {
        let coordinator = coordinator(SteppingProbe(weeks: [2, 5]))
        coordinator.start()
        await coordinator.waitForCurrentOperation()

        coordinator.stepToPreviousPeriod()
        coordinator.stepToPreviousPeriod()
        #expect(coordinator.selection == .completedWeek(weeksBack: 5))
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.presentation?.period == "7월 13일–19일")
    }

    @Test("refresh loads the selected week again and reads the weeks again")
    func refreshReadsAgain() async {
        let probe = SteppingProbe(weeks: [2])
        let coordinator = coordinator(probe)
        coordinator.start()
        await coordinator.waitForCurrentOperation()
        coordinator.select(.completedWeek(weeksBack: 2))
        await coordinator.waitForCurrentOperation()

        await probe.set(weeks: [2, 3, 5])
        coordinator.refresh()
        await coordinator.waitForCurrentOperation()

        #expect(coordinator.periodsWithAreaTime(for: .week) == [2, 3, 5])
        #expect(coordinator.selection == .completedWeek(weeksBack: 2))
        #expect(await probe.loaded.last == .completedWeek(weeksBack: 2))
        #expect(await probe.weekReads == 2)
    }

    @Test("a coordinator that does not step never reads the weeks")
    func notSteppingNeverReadsTheWeeks() async {
        let probe = SteppingProbe(weeks: [2, 5])
        let coordinator = coordinator(probe, steps: false)
        coordinator.start()
        await coordinator.waitForCurrentOperation()
        coordinator.refresh()
        await coordinator.waitForCurrentOperation()

        #expect(await probe.weekReads == 0)
        #expect(!coordinator.canStepToPreviousPeriod)
    }
}
