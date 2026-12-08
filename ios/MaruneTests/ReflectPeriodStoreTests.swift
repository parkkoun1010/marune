import Foundation
import SwiftData
import Testing
@testable import Marune

/// A month, a quarter, a half, and a year of Reflect read from the store, against sums worked out
/// from the blocks that were put in.
@MainActor
@Suite("Reflect periods from the store")
struct ReflectPeriodStoreTests {
    private let calendar = ReflectRealityFixture.calendar

    /// Wednesday 2026-08-19 15:00.
    private var asOf: Date { ReflectRealityFixture.asOf }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: year, month: month, day: day, hour: hour
        ))!
    }

    /// One block that is put into the store, and what it is worth to Reflect.
    private struct Spec {
        let name: String
        let start: Date
        let minutes: Int
        var kind: ScheduledBlockKind = .projectStepWork
        var approval: ScheduleApprovalSource = .planningProposal
        var planState: ScheduledPlanState = .planned
        var area: String?
        var record: (state: ExecutionState, minutes: Int)?

        var end: Date { start.addingTimeInterval(Double(minutes * 60)) }

        /// The rule of the share of time: a planned work block or routine occurrence of an item
        /// with an area, and not an imported calendar event.
        var counts: Bool {
            planState == .planned && approval != .calendarImport && area != nil
                && (kind == .projectStepWork || kind == .routineOccurrence)
        }

        /// A completed block counts at its planned length, a partial one at the minutes entered.
        var doneMinutes: Int {
            switch record?.state {
            case .completed?: minutes
            case .partial?: record?.minutes ?? 0
            default: 0
            }
        }
    }

    private var specs: [Spec] {
        [
            // Across the new year: both 2025 and 2026 read it.
            Spec(name: "연말 작업", start: date(2025, 12, 31, 23), minutes: 120, area: "일", record: (.completed, 120)),
            Spec(name: "2월 작업", start: date(2026, 2, 10), minutes: 60, area: "일", record: (.completed, 60)),
            Spec(name: "4월 운동", start: date(2026, 4, 2, 9), minutes: 30, kind: .routineOccurrence, area: "건강", record: (.partial, 10)),
            // Across the start of July: June and July, the second and the third quarter, both halves.
            Spec(name: "6월말 작업", start: date(2026, 6, 30, 23), minutes: 120, area: "일"),
            Spec(name: "옛 루틴", start: date(2026, 7, 15), minutes: 40, kind: .routineOccurrence, area: "옛 영역"),
            // Across the start of August.
            Spec(name: "7월말 운동", start: date(2026, 7, 31, 23), minutes: 120, kind: .routineOccurrence, area: "건강", record: (.completed, 120)),
            Spec(name: "8월 작업", start: date(2026, 8, 5), minutes: 60, area: "일", record: (.partial, 45)),
            Spec(name: "8월 운동", start: date(2026, 8, 12), minutes: 30, kind: .routineOccurrence, area: "건강", record: (.completed, 30)),
            Spec(name: "이번 주 작업", start: date(2026, 8, 18), minutes: 90, area: "일"),
            // Still ahead of now, so no period read so far has it.
            Spec(name: "오늘 오후", start: date(2026, 8, 19, 16), minutes: 60, area: "일"),
            // Never counted: sleep, an imported event, and plans that were moved or cancelled.
            Spec(name: "수면", start: date(2026, 8, 5, 2), minutes: 480, kind: .sleep, approval: .directUser, area: "일"),
            Spec(name: "치과", start: date(2026, 8, 6, 14), minutes: 120, kind: .appleFixed, approval: .calendarImport),
            Spec(name: "옮긴 계획", start: date(2026, 7, 20), minutes: 60, planState: .superseded, area: "일"),
            Spec(name: "취소한 계획", start: date(2026, 7, 21), minutes: 60, planState: .cancelled, area: "일"),
        ]
    }

    /// Puts the specs, three areas, a project with one step, and two routines into the store.
    /// Returns the id each block got, by name.
    @discardableResult
    private func seed(_ context: ModelContext, specs: [Spec]? = nil) throws -> [String: UUID] {
        let created = date(2025, 11, 1)
        let work = LifeArea(name: "일", sortOrder: 0, createdAt: created)
        let health = LifeArea(name: "건강", sortOrder: 1, createdAt: created)
        let old = LifeArea(name: "옛 영역", sortOrder: 2, createdAt: created, archivedAt: date(2026, 7, 30))
        [work, health, old].forEach(context.insert)
        let areas = ["일": work, "건강": health, "옛 영역": old]

        let project = Project(
            title: "포트폴리오", status: .active, paceState: .frontline, lifeArea: work, createdAt: created
        )
        let step = ProjectStep(
            title: "정리", status: .notStarted, estimatedMinutes: 60, project: project, createdAt: created
        )
        let routine = Routine(
            title: "운동", paceState: .maintenance, normalMinutes: 30, reducedMinutes: 20,
            minimumMinutes: 10, targetOccurrencesPerWeek: 3, lifeArea: health, createdAt: created
        )
        let oldRoutine = Routine(
            title: "옛 루틴", paceState: .maintenance, normalMinutes: 40, reducedMinutes: 30,
            minimumMinutes: 20, targetOccurrencesPerWeek: 1, lifeArea: old, createdAt: created
        )
        context.insert(project)
        context.insert(step)
        context.insert(routine)
        context.insert(oldRoutine)

        var ids: [String: UUID] = [:]
        for spec in specs ?? self.specs {
            let isRoutine = spec.kind == .routineOccurrence
            let owner = spec.area == "옛 영역" ? oldRoutine : routine
            let block = ScheduledBlock(
                title: spec.name, kind: spec.kind, planState: spec.planState, constraint: .flexible,
                timeSemantics: .absolute, availability: .busy, approvalSource: spec.approval,
                plannedStart: spec.start, plannedEnd: spec.end, estimatedMinutes: spec.minutes,
                timeZoneIdentifier: calendar.timeZone.identifier, blocksPlanning: true,
                approvedAt: created,
                // A routine occurrence is stored without an area of its own: its routine's area counts.
                lifeArea: isRoutine ? nil : spec.area.flatMap { areas[$0] },
                createdAt: created
            )
            context.insert(block)
            ids[spec.name] = block.id
            if spec.kind == .projectStepWork {
                context.insert(ProjectWorkBlock(
                    projectIDSnapshot: project.id, projectStepIDSnapshot: step.id,
                    projectTitleSnapshot: project.title, stepTitleSnapshot: step.title,
                    estimatedMinutesSnapshot: 60, projectStep: step, scheduledBlock: block,
                    createdAt: created
                ))
            }
            if isRoutine {
                context.insert(RoutineOccurrence(
                    routineIDSnapshot: owner.id, titleSnapshot: owner.title,
                    durationVariant: .normal, plannedMinutesSnapshot: spec.minutes,
                    routine: owner, scheduledBlock: block, createdAt: created
                ))
            }
            if let record = spec.record {
                let end = spec.start.addingTimeInterval(Double(record.minutes * 60))
                context.insert(ExecutionRecord(
                    executionState: record.state, source: .manualDuration,
                    scheduledBlockIDSnapshot: block.id, actualStart: spec.start, actualEnd: end,
                    actualDurationSeconds: record.minutes * 60, titleSnapshot: spec.name,
                    originKind: spec.kind, routineIDSnapshot: isRoutine ? owner.id : nil,
                    projectStepIDSnapshot: isRoutine ? nil : step.id,
                    plannedStartSnapshot: spec.start, plannedEndSnapshot: spec.end,
                    finalizedAt: end, scheduledBlock: block, createdAt: spec.start
                ))
            }
        }
        try context.save()
        return ids
    }

    private func service(_ persistence: PersistenceController) -> Phase7FReviewService {
        Phase7FReviewService(reader: persistence.planningOwner, calendar: calendar)
    }

    /// The sums and the blocks an independent reading of the specs gives for an interval: every
    /// counted block that overlaps it, in full.
    private func expected(for interval: DateInterval) -> (planned: [String: Int], done: [String: Int], names: Set<String>) {
        var planned = ["일": 0, "건강": 0, "옛 영역": 0]
        var done = planned
        var names = Set<String>()
        for spec in specs where spec.counts && spec.start < interval.end && spec.end > interval.start {
            planned[spec.area!, default: 0] += spec.minutes
            done[spec.area!, default: 0] += spec.doneMinutes
            names.insert(spec.name)
        }
        return (planned, done, names)
    }

    private func month(_ back: Int) -> ReviewPeriodSelection { ReviewPeriodSelection(unit: .month, periodsBack: back) }

    @Test("a month, a quarter, a half, and a year count the blocks that overlap them, in full")
    func periodsCountTheirBlocks() async throws {
        let persistence = try PersistenceController.preview()
        let ids = try seed(persistence.container.mainContext)
        let service = service(persistence)

        let cases: [(ReviewPeriodSelection, DateInterval)] = [
            (.lastCompletedWeek, DateInterval(start: date(2026, 8, 10, 0), end: date(2026, 8, 17, 0))),
            (month(0), DateInterval(start: date(2026, 8, 1, 0), end: asOf)),
            (month(1), DateInterval(start: date(2026, 7, 1, 0), end: date(2026, 8, 1, 0))),
            (month(2), DateInterval(start: date(2026, 6, 1, 0), end: date(2026, 7, 1, 0))),
            (ReviewPeriodSelection(unit: .quarter, periodsBack: 0), DateInterval(start: date(2026, 7, 1, 0), end: asOf)),
            (ReviewPeriodSelection(unit: .quarter, periodsBack: 1), DateInterval(start: date(2026, 4, 1, 0), end: date(2026, 7, 1, 0))),
            (ReviewPeriodSelection(unit: .half, periodsBack: 0), DateInterval(start: date(2026, 7, 1, 0), end: asOf)),
            (ReviewPeriodSelection(unit: .half, periodsBack: 1), DateInterval(start: date(2026, 1, 1, 0), end: date(2026, 7, 1, 0))),
            (ReviewPeriodSelection(unit: .year, periodsBack: 0), DateInterval(start: date(2026, 1, 1, 0), end: asOf)),
            (ReviewPeriodSelection(unit: .year, periodsBack: 1), DateInterval(start: date(2025, 1, 1, 0), end: date(2026, 1, 1, 0))),
        ]
        for (selection, interval) in cases {
            let review = try await service.makeReview(selection: selection, asOf: asOf)
            let want = expected(for: interval)
            #expect(review.period == interval, "\(selection.identity) period")
            let planned = Dictionary(uniqueKeysWithValues: review.areaTime.entries.map { ($0.area.name, $0.plannedMinutes) })
            let done = Dictionary(uniqueKeysWithValues: review.areaTime.entries.map { ($0.area.name, $0.doneMinutes) })
            #expect(planned == want.planned, "\(selection.identity) planned")
            #expect(done == want.done, "\(selection.identity) done")
            #expect(review.areaTime.countedBlockIDs == Set(want.names.map { ids[$0]! }), "\(selection.identity) counted")
            #expect(review.areaTime.entries.map(\.area.name) == ["일", "건강", "옛 영역"], "\(selection.identity) order")
        }
    }

    @Test("the sums are the ones worked out by hand, edges included")
    func sumsByHand() async throws {
        let persistence = try PersistenceController.preview()
        try seed(persistence.container.mainContext)
        let service = service(persistence)

        func minutes(_ selection: ReviewPeriodSelection) async throws -> (planned: [Int], done: [Int]) {
            let entries = try await service.makeReview(selection: selection, asOf: asOf).areaTime.entries
            return (entries.map(\.plannedMinutes), entries.map(\.doneMinutes))
        }
        // August so far: the block that crosses into August counts, the one that starts after now does not.
        // 일: 8월 작업 60 and 이번 주 작업 90, 45 entered. 건강: 7월말 운동 120 done and 8월 운동 30 done.
        let august = try await minutes(month(0))
        #expect(august.planned == [150, 150, 0])
        #expect(august.done == [45, 150, 0])
        // July: both blocks that cross its edges, and the archived routine. The moved and cancelled plans are not there.
        let july = try await minutes(month(1))
        #expect(july.planned == [120, 120, 40])
        #expect(july.done == [0, 120, 0])
        // The new year's block is in both years.
        let lastYear = try await minutes(ReviewPeriodSelection(unit: .year, periodsBack: 1))
        #expect(lastYear.planned == [120, 0, 0])
        #expect(lastYear.done == [120, 0, 0])
        let thisYear = try await minutes(ReviewPeriodSelection(unit: .year, periodsBack: 0))
        #expect(thisYear.planned == [450, 180, 40])
        // The start of July is in the second and the third quarter, and in both halves.
        let secondQuarter = try await minutes(ReviewPeriodSelection(unit: .quarter, periodsBack: 1))
        #expect(secondQuarter.planned == [120, 30, 0])
        let thirdQuarter = try await minutes(ReviewPeriodSelection(unit: .quarter, periodsBack: 0))
        #expect(thirdQuarter.planned == [270, 150, 40])
        let firstHalf = try await minutes(ReviewPeriodSelection(unit: .half, periodsBack: 1))
        #expect(firstHalf.planned == [300, 30, 0])
    }

    @Test("the same blocks give the same week review as before")
    func weekReviewIsUnchanged() async throws {
        let persistence = try PersistenceController.preview()
        let ids = try seed(persistence.container.mainContext)
        let review = try await service(persistence).makeReview(selection: .lastCompletedWeek, asOf: asOf)
        let presentation = ReviewPresentationMapper(calendar: calendar).map(review)

        #expect(review.areaTime.countedBlockIDs == [ids["8월 운동"]!])
        #expect(presentation.areaShare.plan.totalText == "30분")
        #expect(presentation.records.entries.map(\.text) == ["완료 1", "일부 0", "못 함 0", "기록 없음 0"])
        #expect(presentation.period == "8월 10일–16일")
    }

    @Test("for every unit, the periods before the current one that have area time are the ones found by hand")
    func periodsWithAreaTimeFromTheStore() async throws {
        let persistence = try PersistenceController.preview()
        try seed(persistence.container.mainContext)
        let found = try await service(persistence).periodsWithAreaTime(asOf: asOf)

        // The weeks of 12-29, 02-09, 03-30, 06-29, 07-13, 07-27, 08-03, and 08-10 before the week of 08-17.
        #expect(found[.week] == [1, 2, 3, 5, 7, 20, 27, 33])
        // July, June, April, February, January, and December.
        #expect(found[.month] == [1, 2, 4, 6, 7, 8])
        #expect(found[.quarter] == [1, 2, 3])
        #expect(found[.half] == [1, 2])
        #expect(found[.year] == [1])

        // The same, found again by asking the resolver for every period and the store for its review.
        let service = service(persistence)
        let resolver = ReviewPeriodResolver(calendar: calendar)
        for unit in [ReviewPeriodUnit.month, .quarter, .half, .year] {
            var withTime: [Int] = []
            for back in 1...12 {
                let selection = ReviewPeriodSelection(unit: unit, periodsBack: back)
                guard (try? resolver.resolve(selection, asOf: asOf)) != nil else { continue }
                let review = try await service.makeReview(selection: selection, asOf: asOf)
                if review.areaTime.entries.contains(where: { $0.plannedMinutes > 0 }) { withTime.append(back) }
            }
            #expect(found[unit] == withTime, "\(unit)")
        }
    }

    @Test("a block on the Monday that starts the current week still makes the month before count")
    func weekThatStartsInThePreviousMonth() async throws {
        let persistence = try PersistenceController.preview()
        // Wednesday 2026-09-02: the current week started on Monday 08-31, so the history read has to go
        // up to 09-01 or August has no area time at all.
        let monday = Spec(name: "월요일 작업", start: date(2026, 8, 31, 10), minutes: 60, area: "일")
        try seed(persistence.container.mainContext, specs: [monday])
        let september = date(2026, 9, 2, 10)

        let found = try await service(persistence).periodsWithAreaTime(asOf: september)
        #expect(found[.month] == [1])
        // The Monday is in the current week and the current quarter.
        #expect(found[.week] == [])
        #expect(found[.quarter] == [])
        #expect(found[.year] == [])

        let review = try await service(persistence).makeReview(selection: month(1), asOf: september)
        #expect(review.areaTime.entries.first?.plannedMinutes == 60)
    }

    @Test("a routine's weekly target is shown for a week and for no longer period")
    func routineTargetIsForWeeksOnly() async throws {
        let persistence = try PersistenceController.preview()
        try seed(persistence.container.mainContext)
        let service = service(persistence)
        let mapper = ReviewPresentationMapper(calendar: calendar)

        let week = try await service.makeReview(selection: .lastCompletedWeek, asOf: asOf)
        let weekRow = try #require(mapper.map(week).items.first { $0.title == "운동" })
        #expect(weekRow.amountText == "목표 3회")
        #expect(weekRow.visual == .dots([.completed]))

        // August has two of its occurrences, both done: the one that crosses into it and the one on 08-12.
        let august = try await service.makeReview(selection: month(0), asOf: asOf)
        let augustRow = try #require(mapper.map(august).items.first { $0.title == "운동" })
        #expect(augustRow.amountText == "계획 2회")
        #expect(augustRow.visual == .bar([ReviewRecordSegment(kind: .completed, weight: 2)]))
        #expect(augustRow.figures == "완료 2회")
        #expect(!mapper.map(august).items.contains { $0.amountText.contains("목표") })

        // Every item of a longer period has no target and counts the facts only. A block with no item
        // behind it has none either, for the reason it always had.
        for selection in [month(0), month(1), ReviewPeriodSelection(unit: .year, periodsBack: 0)] {
            let review = try await service.makeReview(selection: selection, asOf: asOf)
            let items = review.commitmentSummaries.filter { $0.source.commitmentSource != nil }
            #expect(!items.isEmpty, "\(selection.identity)")
            for summary in items {
                #expect(summary.targetEvidence == .unavailable(.noHistoricallyExactTarget), "\(selection.identity)")
                #expect(summary.targetDelta == nil, "\(selection.identity)")
                if case .factualOnly = summary.coverage {} else {
                    Issue.record("\(selection.identity): coverage is not factual only")
                }
            }
        }
        // The week keeps the target it had.
        let threeTimes = try TargetAmount.occurrences(3)
        let weekRoutine = try #require(week.commitmentSummaries.first { $0.displayTitle == "운동" })
        #expect(weekRoutine.targetEvidence == .exact(
            target: .desired(threeTimes), provenance: .unchangedRoutineFallback
        ))
    }

    @Test("예상 시간 고치기 reads the same evidence whatever period is shown")
    func calibrationDoesNotDependOnThePeriod() async throws {
        let persistence = try PersistenceController.preview()
        try seed(persistence.container.mainContext)
        let service = service(persistence)

        let week = try await service.makeReview(selection: .lastCompletedWeek, asOf: asOf)
        #expect(!week.calibrationFacts.isEmpty)
        for selection in [month(0), month(2), ReviewPeriodSelection(unit: .half, periodsBack: 1),
                          ReviewPeriodSelection(unit: .year, periodsBack: 0)] {
            let review = try await service.makeReview(selection: selection, asOf: asOf)
            #expect(review.calibrationFacts == week.calibrationFacts, "\(selection.identity)")
            #expect(review.calibrationSuggestions.map(\.source) == week.calibrationSuggestions.map(\.source),
                    "\(selection.identity)")
        }
    }

    @Test("the read of a period is bounded and says so when there are more blocks than the limit")
    func readIsBounded() async throws {
        let persistence = try PersistenceController.preview()
        try seed(persistence.container.mainContext)
        let service = service(persistence)

        await #expect(throws: PlanningFoundationError.planningRealityLimitExceeded(
            entity: .scheduledBlocks, limit: 3
        )) {
            _ = try await service.periodsWithAreaTime(asOf: asOf, entityLimit: 3)
        }
        #expect(try await service.periodsWithAreaTime(asOf: asOf, entityLimit: 100)[.month] == [1, 2, 4, 6, 7, 8])
    }

    @Test("reading a month, a year, and the periods writes nothing")
    func readsAreReadOnly() async throws {
        let persistence = try PersistenceController.preview()
        try seed(persistence.container.mainContext)
        func blocks() throws -> [String] {
            try ModelContext(persistence.container).fetch(FetchDescriptor<ScheduledBlock>())
                .map { "\($0.id.uuidString)|\($0.planStateRaw)|\($0.updatedAt.timeIntervalSince1970)" }
                .sorted()
        }
        let before = try blocks()
        let service = service(persistence)

        _ = try await service.periodsWithAreaTime(asOf: asOf)
        for selection in [month(0), month(1), ReviewPeriodSelection(unit: .year, periodsBack: 0),
                          ReviewPeriodSelection(unit: .year, periodsBack: 1)] {
            _ = try await service.makeReview(selection: selection, asOf: asOf)
        }

        #expect(try blocks() == before)
        #expect(before.count == specs.count)
    }

    @Test("a store with no blocks has no periods in any unit, and an empty month shows today's empty states")
    func emptyStore() async throws {
        let persistence = try PersistenceController.preview()
        let service = service(persistence)
        #expect(try await service.periodsWithAreaTime(asOf: asOf)
            == Dictionary(uniqueKeysWithValues: ReviewPeriodUnit.allCases.map { ($0, [Int]()) }))

        let presentation = ReviewPresentationMapper(calendar: calendar)
            .map(try await service.makeReview(selection: month(0), asOf: asOf))
        #expect(presentation.period == "2026년 8월 · 진행 중")
        #expect(presentation.areaShare.emptyText == "이 기간에 계획한 시간이 없어요.")
        #expect(presentation.areaShare.rows.isEmpty)
        #expect(presentation.records.entries.map(\.text) == ["완료 0", "일부 0", "못 함 0", "기록 없음 0"])
        #expect(presentation.items.isEmpty)
        #expect(presentation.reflectFacts.isEmpty)
    }
}
