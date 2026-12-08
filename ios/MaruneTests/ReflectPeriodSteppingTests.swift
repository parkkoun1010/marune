import Foundation
import Testing
@testable import Marune

/// What the coordinator asked the data source for, and what it was told.
private actor PeriodProbe {
    private(set) var loaded: [ReviewPeriodSelection] = []
    private(set) var reads = 0
    private(set) var applies = 0
    private var periods: [ReviewPeriodUnit: [Int]]
    private var readFails = false
    private var applyWaiter: CheckedContinuation<Void, Never>?
    private var applyReleased: Bool

    init(periods: [ReviewPeriodUnit: [Int]], holdsApply: Bool = false) {
        self.periods = periods
        applyReleased = !holdsApply
    }

    func recordLoad(_ selection: ReviewPeriodSelection) { loaded.append(selection) }

    func readPeriods() throws -> [ReviewPeriodUnit: [Int]] {
        reads += 1
        if readFails { throw PlanningError.invalidSnapshotHorizon }
        return periods
    }

    func set(periods: [ReviewPeriodUnit: [Int]]) { self.periods = periods }

    func failReads() { readFails = true }

    /// An apply that waits until `releaseApply`, so a test can act while it is running.
    func recordApply() async {
        applies += 1
        guard !applyReleased else { return }
        await withCheckedContinuation { applyWaiter = $0 }
    }

    func releaseApply() {
        applyReleased = true
        applyWaiter?.resume()
        applyWaiter = nil
    }
}

@MainActor
@Suite("Reflect period stepping")
struct ReflectPeriodSteppingTests {
    private let calendar = ReflectRealityFixture.calendar

    /// Wednesday 2026-08-19 15:00: July is one month back and May three, with June and the months
    /// before May empty, and so on for the other units.
    private static let lists: [ReviewPeriodUnit: [Int]] = [
        .week: [2, 5], .month: [1, 3, 8], .quarter: [1], .half: [], .year: [1],
    ]

    private func snapshot(
        selection: ReviewPeriodSelection,
        asOf: Date,
        withSuggestion: Bool
    ) throws -> ReviewSnapshot {
        let period = try ReviewPeriodResolver(calendar: calendar).resolve(selection, asOf: asOf)
        var facts: [DurationCalibrationFact] = []
        var suggestions: [DurationCalibrationSuggestion] = []
        if withSuggestion {
            let source = DurationCalibrationSource.projectStep(ReflectRealityFixture.stepID)
            let samples = try [180, 192, 186].enumerated().map {
                DurationCalibrationSample(
                    evidenceID: ReflectShareFixture.id(4_000 + $0.offset),
                    duration: try PlanningDuration(minutes: $0.element)
                )
            }
            facts = [DurationCalibrationFact(
                source: source, displayTitle: "정리",
                currentDuration: try PlanningDuration(minutes: 120), samples: samples,
                observedMedian: try PlanningDuration(minutes: 186), confidence: .high
            )]
            let scope = try PlanningRevisionScope(
                referenceNow: asOf,
                horizon: DateInterval(
                    start: ReflectRealityFixture.date(day: 19), end: ReflectRealityFixture.date(day: 26)
                ),
                evidenceStart: period.start, entityLimit: 10_000, confirmedIntents: []
            )
            suggestions = [DurationCalibrationSuggestion(
                id: DurationCalibrationSuggestionID(rawValue: "period-stepping-suggestion"),
                source: source, displayTitle: "정리",
                currentDuration: try PlanningDuration(minutes: 120),
                suggestedDuration: try PlanningDuration(minutes: 186),
                evidenceCount: 3, observedMedian: try PlanningDuration(minutes: 186),
                confidence: .high, reviewPeriod: period, periodSelection: selection,
                generatedAsOf: asOf,
                reviewRevision: ReviewRevision(rawValue: "probe|\(selection.identity)"),
                basedOnPlanningRevision: PlanningRevision(rawValue: "probe"),
                planningRevisionScope: scope,
                evidenceFingerprint: CalibrationEvidenceFingerprint(rawValue: "evidence"),
                sourceValueFingerprint: CalibrationSourceValueFingerprint(rawValue: "source")
            )]
        }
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
            calibrationFacts: facts,
            calibrationSuggestions: suggestions,
            diagnostics: []
        )
    }

    private func dataSource(_ probe: PeriodProbe, withSuggestion: Bool = false) -> ReviewCommandDataSource {
        let owner = self
        return ReviewCommandDataSource(
            load: { selection, asOf in
                await probe.recordLoad(selection)
                return try await owner.snapshot(selection: selection, asOf: asOf, withSuggestion: withSuggestion)
            },
            apply: { _, _ in
                await probe.recordApply()
                return .applied(
                    previousRevision: PlanningRevision(rawValue: "before"),
                    newRevision: PlanningRevision(rawValue: "after")
                )
            },
            periodsWithAreaTime: { _ in try await probe.readPeriods() }
        )
    }

    private func coordinator(
        _ probe: PeriodProbe,
        now: Date = ReflectRealityFixture.asOf,
        withSuggestion: Bool = false
    ) -> ReviewCoordinator {
        ReviewCoordinator(
            dataSource: dataSource(probe, withSuggestion: withSuggestion),
            calendar: calendar,
            now: { now },
            initialSelection: .currentWeekToDate,
            stepsThroughPeriods: true
        )
    }

    private func started(_ probe: PeriodProbe, now: Date = ReflectRealityFixture.asOf) async -> ReviewCoordinator {
        let value = coordinator(probe, now: now)
        value.start()
        await value.waitForCurrentOperation()
        return value
    }

    private func month(_ back: Int) -> ReviewPeriodSelection { ReviewPeriodSelection(unit: .month, periodsBack: back) }

    @Test("the unit starts as a week, and a switch from the current week opens the new unit's current period")
    func currentWeekOpensTheCurrentPeriodOfTheNewUnit() async {
        let probe = PeriodProbe(periods: Self.lists)
        let coordinator = await started(probe)
        #expect(coordinator.selection.unit == .week)

        coordinator.selectUnit(.month)
        #expect(coordinator.selection == month(0))
        // The label follows the selection at once, before the month has loaded.
        #expect(coordinator.presentation == nil)
        #expect(coordinator.periodLabel == "2026년 8월 · 진행 중")
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.presentation?.period == "2026년 8월 · 진행 중")
        #expect(await probe.loaded == [.currentWeekToDate, month(0)])
    }

    @Test("from the current period every unit opens its own current period, and a week comes back as this week")
    func currentStaysCurrent() async {
        let expected: [(ReviewPeriodUnit, String)] = [
            (.month, "2026년 8월 · 진행 중"), (.quarter, "2026년 3분기 · 진행 중"),
            (.half, "2026년 하반기 · 진행 중"), (.year, "2026년 · 진행 중"),
        ]
        for (unit, label) in expected {
            let coordinator = await started(PeriodProbe(periods: Self.lists))
            coordinator.selectUnit(unit)
            #expect(coordinator.selection == ReviewPeriodSelection(unit: unit, periodsBack: 0), "\(unit)")
            #expect(coordinator.periodLabel == label, "\(unit)")
            // And back to a week: this week, not the week that holds the first of the month.
            coordinator.selectUnit(.week)
            #expect(coordinator.selection == .currentWeekToDate, "\(unit) and back")
            #expect(coordinator.periodLabel == "8월 17일–19일 · 진행 중", "\(unit) and back")
        }
    }

    @Test("a week that started in the month before still opens the current month")
    func weekThatStartedLastMonth() async {
        // Wednesday 2026-12-02: the current week started on Monday 11-30.
        let asOf = calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: 2026, month: 12, day: 2, hour: 10
        ))!
        let coordinator = await started(PeriodProbe(periods: Self.lists), now: asOf)
        #expect(coordinator.periodLabel == "11월 30일–12월 2일 · 진행 중")
        coordinator.selectUnit(.month)
        #expect(coordinator.selection == month(0))
        #expect(coordinator.periodLabel == "2026년 12월 · 진행 중")
    }

    @Test("from an earlier period a unit shows the period that holds the start of the one on screen")
    func earlierPeriodsFollowTheDecidedRule() async {
        let coordinator = await started(PeriodProbe(periods: Self.lists))
        // The week of Monday 07-27 starts in July.
        coordinator.select(.completedWeek(weeksBack: 3))
        coordinator.selectUnit(.month)
        #expect(coordinator.selection == month(1))
        #expect(coordinator.periodLabel == "2026년 7월")

        // July 1 is a Wednesday, so its week starts on Monday 06-29, seven weeks before this one.
        coordinator.selectUnit(.week)
        #expect(coordinator.selection == .completedWeek(weeksBack: 7))
        #expect(coordinator.periodLabel == "6월 29일–7월 5일")

        // A week that is not the current one still reads as the current year, and so is the current year.
        coordinator.selectUnit(.year)
        #expect(coordinator.selection == ReviewPeriodSelection(unit: .year, periodsBack: 0))

        // The second quarter starts on 04-01, four months before this one.
        coordinator.select(ReviewPeriodSelection(unit: .quarter, periodsBack: 1))
        coordinator.selectUnit(.month)
        #expect(coordinator.selection == month(4))
        #expect(coordinator.periodLabel == "2026년 4월")
    }

    @Test("choosing the unit that is already shown does nothing")
    func sameUnitIsIgnored() async {
        let probe = PeriodProbe(periods: Self.lists)
        let coordinator = await started(probe)
        coordinator.selectUnit(.week)
        coordinator.select(month(2))
        coordinator.selectUnit(.month)
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.selection == month(2))
        #expect(await probe.loaded == [.currentWeekToDate, month(2)])
    }

    @Test("every unit steps through its own periods that have area time, and one read serves all of them")
    func eachUnitHasItsOwnList() async {
        let probe = PeriodProbe(periods: Self.lists)
        let coordinator = await started(probe)

        // Months: 1, 3, and 8 back, with the months between skipped.
        coordinator.selectUnit(.month)
        #expect(coordinator.canStepToPreviousPeriod)
        #expect(!coordinator.canStepToNextPeriod)
        for back in [1, 3, 8] {
            coordinator.stepToPreviousPeriod()
            #expect(coordinator.selection == month(back))
        }
        #expect(!coordinator.canStepToPreviousPeriod)
        coordinator.stepToPreviousPeriod()
        #expect(coordinator.selection == month(8))
        for back in [3, 1, 0] {
            coordinator.stepToNextPeriod()
            #expect(coordinator.selection == month(back))
        }
        #expect(!coordinator.canStepToNextPeriod)
        coordinator.stepToNextPeriod()
        #expect(coordinator.selection == month(0))

        // Quarters have one earlier period, halves none, and years one.
        coordinator.selectUnit(.quarter)
        #expect(coordinator.canStepToPreviousPeriod)
        coordinator.stepToPreviousPeriod()
        #expect(coordinator.selection == ReviewPeriodSelection(unit: .quarter, periodsBack: 1))
        #expect(!coordinator.canStepToPreviousPeriod)
        #expect(coordinator.canStepToNextPeriod)

        coordinator.select(ReviewPeriodSelection(unit: .half, periodsBack: 0))
        #expect(!coordinator.canStepToPreviousPeriod)
        #expect(!coordinator.canStepToNextPeriod)

        coordinator.select(ReviewPeriodSelection(unit: .year, periodsBack: 0))
        #expect(coordinator.canStepToPreviousPeriod)
        coordinator.stepToPreviousPeriod()
        #expect(coordinator.selection == ReviewPeriodSelection(unit: .year, periodsBack: 1))

        // The week list is still the week list.
        coordinator.selectUnit(.week)
        #expect(coordinator.periodsWithAreaTime(for: .week) == [2, 5])
        await coordinator.waitForCurrentOperation()
        // Switching units and stepping read the periods once. Nothing was written.
        #expect(await probe.reads == 1)
        #expect(await probe.applies == 0)
    }

    @Test("the current period is reachable when no earlier period has area time")
    func currentPeriodIsAlwaysReachable() async {
        let probe = PeriodProbe(periods: [:])
        let coordinator = await started(probe)
        for unit in ReviewPeriodUnit.allCases {
            coordinator.select(ReviewPeriodSelection(unit: unit, periodsBack: 0))
            #expect(!coordinator.canStepToPreviousPeriod, "\(unit)")
            coordinator.select(ReviewPeriodSelection(unit: unit, periodsBack: 7))
            #expect(coordinator.canStepToNextPeriod, "\(unit)")
            coordinator.stepToNextPeriod()
            #expect(coordinator.selection == ReviewPeriodSelection(unit: unit, periodsBack: 0), "\(unit)")
        }
    }

    @Test("a read that fails leaves the arrows off in every unit, and the current period still loads")
    func failedReadIsHarmless() async {
        let probe = PeriodProbe(periods: Self.lists)
        await probe.failReads()
        let coordinator = await started(probe)
        #expect(coordinator.presentation?.period == "8월 17일–19일 · 진행 중")
        for unit in ReviewPeriodUnit.allCases {
            coordinator.selectUnit(unit)
            #expect(!coordinator.canStepToPreviousPeriod, "\(unit)")
            #expect(coordinator.periodsWithAreaTime(for: unit).isEmpty, "\(unit)")
        }
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.presentation != nil)
    }

    @Test("refresh keeps the unit and the period, and reads the periods again")
    func refreshKeepsTheUnitAndThePeriod() async {
        let probe = PeriodProbe(periods: Self.lists)
        let coordinator = await started(probe)
        coordinator.selectUnit(.month)
        coordinator.stepToPreviousPeriod()
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.selection == month(1))

        await probe.set(periods: [.month: [1, 2, 3]])
        coordinator.refresh()
        await coordinator.waitForCurrentOperation()

        #expect(coordinator.selection == month(1))
        #expect(await probe.loaded.last == month(1))
        #expect(coordinator.periodsWithAreaTime(for: .month) == [1, 2, 3])
        #expect(await probe.reads == 2)
    }

    @Test("a period that cannot be resolved still lets the unit change, to the current period of the new unit")
    func unresolvablePeriodFallsBackToTheCurrentPeriod() async {
        let probe = PeriodProbe(periods: Self.lists)
        let coordinator = await started(probe)
        coordinator.select(.completedWeek(weeksBack: 6_000))
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.presentation == nil)
        coordinator.selectUnit(.month)
        #expect(coordinator.selection == month(0))
    }

    @Test("a unit switch is ignored while an estimate is being changed")
    func switchIsIgnoredWhileApplying() async throws {
        let probe = PeriodProbe(periods: Self.lists, holdsApply: true)
        let coordinator = coordinator(probe, withSuggestion: true)
        coordinator.start()
        await coordinator.waitForCurrentOperation()
        let suggestion = try #require(coordinator.presentation?.calibrations.first?.suggestion)

        coordinator.apply(suggestion)
        #expect(coordinator.isApplying)
        coordinator.selectUnit(.month)
        #expect(coordinator.selection == .currentWeekToDate)
        #expect(await probe.loaded == [.currentWeekToDate])

        await probe.releaseApply()
        await coordinator.waitForCurrentOperation()
        await coordinator.waitForCurrentOperation()
        #expect(!coordinator.isApplying)
        // The review of the same week is read again, and now the unit can change.
        #expect(await probe.loaded == [.currentWeekToDate, .currentWeekToDate])
        coordinator.selectUnit(.month)
        #expect(coordinator.selection == month(0))
    }
}
