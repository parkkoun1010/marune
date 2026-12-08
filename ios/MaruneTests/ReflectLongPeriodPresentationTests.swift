import Foundation
import Testing
@testable import Marune

/// What Reflect shows for a month, a quarter, a half, and a year, built from blocks the way the
/// store would hand them over, and the rule that keeps a weekly target out of them.
@Suite("Reflect long periods: presentation")
struct ReflectLongPeriodPresentationTests {
    private let calendar = ReflectRealityFixture.calendar
    private let mapper = ReviewPresentationMapper(calendar: ReflectRealityFixture.calendar)
    private let work = ReflectShareFixture.area(1, "일", order: 0)
    private let health = ReflectShareFixture.area(2, "건강", order: 1)

    /// Wednesday 2026-08-19 15:00: August so far is 08-01 until now, and last week is 08-10 to 08-17.
    private var asOf: Date { ReflectRealityFixture.asOf }
    private var augustSoFar: DateInterval { DateInterval(start: ReflectRealityFixture.date(day: 1), end: asOf) }
    private var lastWeek: DateInterval { ReflectRealityFixture.lastWeek }

    private var routineMetadata: ReviewSourceMetadata {
        ReviewSourceMetadata(
            source: .routine(ReflectRealityFixture.routineID), displayTitle: "운동",
            createdAt: ReflectRealityFixture.date(day: 1), updatedAt: ReflectRealityFixture.date(day: 1),
            lifecycle: .eligible, currentDuration: try? PlanningDuration(minutes: 30),
            routineTargetOccurrences: 3
        )
    }

    private func review(
        _ selection: ReviewPeriodSelection,
        period: DateInterval,
        blocks: [PlanningSnapshotScheduledBlock],
        executions: [PlanningSnapshotExecution],
        titles: String,
        area: ReviewLifeAreaMetadata,
        sources: [ReviewSourceMetadata] = []
    ) throws -> ReviewSnapshot {
        try ReviewSnapshotBuilder().build(
            reality: ReflectRealityFixture.reality(
                period: period,
                blocks: blocks,
                executions: executions,
                titles: Dictionary(uniqueKeysWithValues: blocks.map { ($0.id, titles) }),
                areas: [work, health],
                areaIDs: Dictionary(uniqueKeysWithValues: blocks.map { ($0.id, area.id) }),
                sources: sources
            ),
            selection: selection,
            period: period,
            asOf: asOf
        )
    }

    /// One occurrence of the routine on each of `days` at 08:00, with how each ended: done, not
    /// done, or no record.
    private func routine(days: [Int], notDone: Set<Int> = [], unknown: Set<Int> = []) -> (
        blocks: [PlanningSnapshotScheduledBlock], executions: [PlanningSnapshotExecution]
    ) {
        var blocks: [PlanningSnapshotScheduledBlock] = []
        var executions: [PlanningSnapshotExecution] = []
        for (index, day) in days.enumerated() {
            let block = ReflectRealityFixture.block(
                index + 1, kind: .routineOccurrence, approval: .planningProposal, day: day,
                hour: 8, minutes: 30, routineID: ReflectRealityFixture.routineID
            )
            blocks.append(block)
            if notDone.contains(day) {
                executions.append(ReflectRealityFixture.enteredRecord(index + 1, block: block, state: .notDone, minutes: 0))
            } else if !unknown.contains(day) {
                executions.append(ReflectRealityFixture.nowRecord(index + 1, block: block))
            }
        }
        return (blocks, executions)
    }

    @Test("over a month or longer a routine reads 계획 N회 with a bar of how the occurrences ended")
    func routineRowOverALongPeriod() throws {
        // Twelve occurrences: eight done, two not done, and two with no record.
        let occurrences = routine(days: Array(1...12), notDone: [9, 10], unknown: [11, 12])
        for unit in [ReviewPeriodUnit.month, .quarter, .half, .year] {
            let snapshot = try review(
                ReviewPeriodSelection(unit: unit, periodsBack: 0), period: augustSoFar,
                blocks: occurrences.blocks, executions: occurrences.executions,
                titles: "운동", area: health, sources: [routineMetadata]
            )
            let row = try #require(mapper.map(snapshot).items.first, "\(unit)")
            #expect(row.title == "운동", "\(unit)")
            #expect(row.amountText == "계획 12회", "\(unit)")
            #expect(row.figures == "완료 8회 · 못 함 2회 · 기록 없음 2회", "\(unit)")
            #expect(row.visual == .bar([
                ReviewRecordSegment(kind: .completed, weight: 8),
                ReviewRecordSegment(kind: .notDone, weight: 2),
                ReviewRecordSegment(kind: .unknown, weight: 2),
            ]), "\(unit)")
            #expect(row.accessibilityLabel == "운동, 계획 12회, 완료 8회 · 못 함 2회 · 기록 없음 2회", "\(unit)")
        }
    }

    @Test("the same routine in a week keeps its target and its dots")
    func routineRowInAWeek() throws {
        let occurrences = routine(days: [10, 11, 12], notDone: [11], unknown: [12])
        let snapshot = try review(
            .lastCompletedWeek, period: lastWeek,
            blocks: occurrences.blocks, executions: occurrences.executions,
            titles: "운동", area: health, sources: [routineMetadata]
        )
        let row = try #require(mapper.map(snapshot).items.first)
        #expect(row.amountText == "목표 3회")
        #expect(row.visual == .dots([.completed, .notDone, .unknown]))
        #expect(row.figures == "완료 1회 · 못 함 1회 · 기록 없음 1회")

        // The same three occurrences read for a month have no target and no dots.
        let month = try review(
            ReviewPeriodSelection(unit: .month, periodsBack: 0), period: augustSoFar,
            blocks: occurrences.blocks, executions: occurrences.executions,
            titles: "운동", area: health, sources: [routineMetadata]
        )
        let monthRow = try #require(mapper.map(month).items.first)
        #expect(monthRow.amountText == "계획 3회")
        #expect(monthRow.figures == row.figures)
        #expect(monthRow.visual == .bar([
            ReviewRecordSegment(kind: .completed, weight: 1),
            ReviewRecordSegment(kind: .notDone, weight: 1),
            ReviewRecordSegment(kind: .unknown, weight: 1),
        ]))
    }

    @Test("a project or 할 일 row is the same in a week and in a month")
    func projectRowsDoNotDependOnTheUnit() throws {
        func step(_ ordinal: Int, day: Int, minutes: Int) -> PlanningSnapshotScheduledBlock {
            ReflectRealityFixture.block(
                ordinal, kind: .projectStepWork, approval: .planningProposal, day: day,
                minutes: minutes, projectID: ReflectRealityFixture.projectID, stepID: ReflectRealityFixture.stepID
            )
        }
        let done = step(1, day: 10, minutes: 60)
        let partial = step(2, day: 11, minutes: 60)
        let notDone = step(3, day: 12, minutes: 30)
        let unknown = step(4, day: 13, minutes: 120)
        let blocks = [done, partial, notDone, unknown]
        let executions = [
            ReflectRealityFixture.nowRecord(1, block: done),
            ReflectRealityFixture.enteredRecord(2, block: partial, state: .partial, minutes: 45),
            ReflectRealityFixture.enteredRecord(3, block: notDone, state: .notDone, minutes: 0),
        ]
        let week = try review(
            .lastCompletedWeek, period: lastWeek, blocks: blocks, executions: executions,
            titles: "포트폴리오", area: work
        )
        let weekItems = mapper.map(week).items
        #expect(weekItems.count == 1)
        for unit in [ReviewPeriodUnit.month, .quarter, .half, .year] {
            let longer = try review(
                ReviewPeriodSelection(unit: unit, periodsBack: 0), period: augustSoFar,
                blocks: blocks, executions: executions, titles: "포트폴리오", area: work
            )
            #expect(mapper.map(longer).items == weekItems, "\(unit)")
            // And so is everything that is a sum over the same blocks.
            #expect(mapper.map(longer).areaShare == mapper.map(week).areaShare, "\(unit)")
            #expect(mapper.map(longer).records == mapper.map(week).records, "\(unit)")
        }
    }

    @Test("an empty month keeps today's empty states, and its label")
    func emptyPeriod() throws {
        let snapshot = try review(
            ReviewPeriodSelection(unit: .month, periodsBack: 0), period: augustSoFar,
            blocks: [], executions: [], titles: "", area: work
        )
        let presentation = mapper.map(snapshot)
        #expect(presentation.period == "2026년 8월 · 진행 중")
        #expect(presentation.areaShare.emptyText == "이 기간에 계획한 시간이 없어요.")
        #expect(presentation.areaShare.rows.isEmpty)
        #expect(presentation.records.entries.map(\.text) == ["완료 0", "일부 0", "못 함 0", "기록 없음 0"])
        #expect(presentation.items.isEmpty)
        #expect(presentation.reflectFacts.isEmpty)
    }

    @Test("the 기록 legend stays on one line while its counts are short, and takes the grid when they are not")
    func legendLayoutRule() {
        func records(_ counts: [Int]) -> ReviewRecordsViewData {
            ReviewRecordsViewData(
                entries: zip(ReviewRecordKind.barKinds, counts).map {
                    ReviewRecordsViewData.Entry(kind: $0, count: $1)
                },
                needsCheck: 0, ongoing: 0
            )
        }
        #expect(records([0, 0, 0, 0]).fitsOneLine)
        #expect(records([1, 1, 1, 1]).fitsOneLine)
        // A busy week of 12, 3, 4, and 5 measured 305 pt, which a 375 pt phone holds in a card.
        #expect(records([12, 3, 4, 5]).fitsOneLine)
        #expect(records([10, 0, 0, 0]).fitsOneLine)
        // A month of 48, 6, 9, and 21 measured 314 pt, and a year of 612, 40, 85, and 233 measured 349 pt.
        #expect(!records([48, 6, 9, 21]).fitsOneLine)
        #expect(!records([612, 40, 85, 233]).fitsOneLine)
        #expect(!records([10, 10, 0, 0]).fitsOneLine)
        #expect(records([612, 40, 85, 233]).entries.map(\.text) == ["완료 612", "일부 40", "못 함 85", "기록 없음 233"])
    }
}

/// Which period has a weekly target. A target is a number for a week, so a month or a year has none,
/// whatever the intents or the routine say.
@Suite("Reflect long periods: targets")
struct ReflectLongPeriodTargetTests {
    private let calendar = ReflectRealityFixture.calendar
    private let routineID = ReflectRealityFixture.routineID
    private var asOf: Date { ReflectRealityFixture.asOf }

    private func period(_ selection: ReviewPeriodSelection) throws -> DateInterval {
        try ReviewPeriodResolver(calendar: calendar).resolve(selection, asOf: asOf)
    }

    private func intent(scope: CommitmentIntentScope) throws -> ReviewPersistedIntentSnapshot {
        let intent = try ConfirmedCommitmentIntent(
            commitmentSource: .routine(routineID: routineID),
            policy: CommitmentPolicy(
                strength: .intended, role: .maintain, horizon: .weekly,
                allocationTarget: .desired(try TargetAmount.occurrences(3))
            ),
            intentSource: scope == .persistent ? .explicitPersistent : .horizonOverride,
            scope: scope
        )
        // Confirmed long before any period of this test.
        let confirmed = ReflectRealityFixture.date(day: 1).addingTimeInterval(-200 * 86_400)
        return ReviewPersistedIntentSnapshot(
            id: ReflectShareFixture.id(8_100), intent: intent,
            confirmedAt: confirmed, createdAt: confirmed, updatedAt: confirmed
        )
    }

    private func routineMetadata(createdAt: Date) -> ReviewSourceMetadata {
        ReviewSourceMetadata(
            source: .routine(routineID), displayTitle: "운동", createdAt: createdAt, updatedAt: createdAt,
            lifecycle: .eligible, currentDuration: try? PlanningDuration(minutes: 30),
            routineTargetOccurrences: 3
        )
    }

    private func resolve(
        _ selection: ReviewPeriodSelection,
        intents: [ReviewPersistedIntentSnapshot] = [],
        metadata: ReviewSourceMetadata? = nil,
        source: ReviewCommitmentSource? = nil
    ) throws -> ReviewTargetEvidence {
        ReviewTargetResolver().resolve(
            source: source ?? .routine(routineID),
            period: try period(selection),
            selection: selection,
            asOf: asOf,
            intents: intents,
            metadata: metadata
        )
    }

    private let longPeriods: [ReviewPeriodSelection] = [
        ReviewPeriodSelection(unit: .month, periodsBack: 0), ReviewPeriodSelection(unit: .month, periodsBack: 2),
        ReviewPeriodSelection(unit: .quarter, periodsBack: 0), ReviewPeriodSelection(unit: .quarter, periodsBack: 1),
        ReviewPeriodSelection(unit: .half, periodsBack: 0), ReviewPeriodSelection(unit: .half, periodsBack: 1),
        ReviewPeriodSelection(unit: .year, periodsBack: 0), ReviewPeriodSelection(unit: .year, periodsBack: 1),
    ]

    @Test("a persistent weekly intent is the target of a week and of no month, quarter, half, or year")
    func persistentIntent() throws {
        let persistent = try intent(scope: .persistent)
        #expect(try resolve(.lastCompletedWeek, intents: [persistent]) == .exact(
            target: .desired(try TargetAmount.occurrences(3)), provenance: .unchangedPersistentIntent
        ))
        for selection in longPeriods {
            #expect(try resolve(selection, intents: [persistent]) == .unavailable(.noHistoricallyExactTarget),
                    "\(selection.identity)")
        }
    }

    @Test("a weekly bounded intent is the target of the current week and of no current month or year")
    func boundedIntent() throws {
        let week = try period(.currentWeekToDate)
        let bounded = try intent(scope: .horizonOverride(DateInterval(start: week.start, end: week.start.addingTimeInterval(7 * 86_400))))
        #expect(try resolve(.currentWeekToDate, intents: [bounded]) == .exact(
            target: .desired(try TargetAmount.occurrences(3)), provenance: .exactBoundedIntent
        ))
        for unit in [ReviewPeriodUnit.month, .quarter, .half, .year] {
            #expect(try resolve(ReviewPeriodSelection(unit: unit, periodsBack: 0), intents: [bounded])
                == .unavailable(.noHistoricallyExactTarget), "\(unit)")
        }
    }

    @Test("a routine's own weekly count is the target of a week and of no longer period")
    func routineFallback() throws {
        let metadata = routineMetadata(createdAt: ReflectRealityFixture.date(day: 1).addingTimeInterval(-200 * 86_400))
        #expect(try resolve(.lastCompletedWeek, metadata: metadata) == .exact(
            target: .desired(try TargetAmount.occurrences(3)), provenance: .unchangedRoutineFallback
        ))
        for selection in longPeriods {
            #expect(try resolve(selection, metadata: metadata) == .unavailable(.noHistoricallyExactTarget),
                    "\(selection.identity)")
        }
    }

    @Test("a block with no item behind it keeps the reason it always had, in every unit")
    func unsupportedSourceKeepsItsReason() throws {
        let block = ReviewCommitmentSource.scheduledBlock(ReflectShareFixture.id(5_000))
        for selection in [ReviewPeriodSelection.lastCompletedWeek] + longPeriods {
            #expect(try resolve(selection, source: block) == .unavailable(.unsupportedSource), "\(selection.identity)")
        }
    }

    @Test("a period that is still running is provisional, and one that is over is not")
    func completenessFollowsTheCurrentPeriod() throws {
        func completeness(_ selection: ReviewPeriodSelection, blockDay: Int) throws -> ReviewCoverageCompleteness? {
            let block = ReflectRealityFixture.block(
                1, kind: .routineOccurrence, approval: .planningProposal, day: blockDay, hour: 8,
                minutes: 30, routineID: routineID
            )
            let interval = try period(selection)
            let snapshot = try ReviewSnapshotBuilder().build(
                reality: ReflectRealityFixture.reality(
                    period: interval, blocks: [block],
                    executions: [ReflectRealityFixture.nowRecord(1, block: block)],
                    titles: [block.id: "운동"], areas: [ReflectShareFixture.area(2, "건강", order: 1)],
                    areaIDs: [block.id: ReflectShareFixture.id(2)], sources: []
                ),
                selection: selection, period: interval, asOf: asOf
            )
            return snapshot.commitmentSummaries.first?.completeness
        }
        // The block of 08-03 is in this month, and in the week of 08-03, which is over. The block of 08-18
        // is in the current week.
        #expect(try completeness(ReviewPeriodSelection(unit: .month, periodsBack: 0), blockDay: 3) == .provisional)
        #expect(try completeness(.currentWeekToDate, blockDay: 18) == .provisional)
        #expect(try completeness(.completedWeek(weeksBack: 2), blockDay: 3) == .exact)
    }
}
