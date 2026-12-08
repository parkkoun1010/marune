import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Reflect week selection identity")
struct ReflectWeekSelectionIdentityTests {
    /// The revision of a review with nothing in it, from fixed inputs. The digests were worked out
    /// before `ReviewPeriodSelection` was generalized, with the hash of the same strings, so the
    /// two selections that existed then are shown to keep their revisions byte for byte.
    private func revision(_ selection: ReviewPeriodSelection, period: DateInterval, asOf: Date) -> String {
        Phase7FReviewIdentity.reviewRevision(
            period: period,
            selection: selection,
            asOf: asOf,
            planningRevision: PlanningRevision(rawValue: "golden-planning-revision"),
            summaries: [],
            facts: [],
            unlinked: [],
            calibrations: []
        ).rawValue
    }

    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var end: Date { start.addingTimeInterval(7 * 86_400) }
    private var asOf: Date { end.addingTimeInterval(3 * 86_400 + 3_600) }

    @Test("the last completed week keeps the revision it had before the selection was generalized")
    func lastCompletedWeekRevisionIsUnchanged() {
        #expect(
            revision(.lastCompletedWeek, period: DateInterval(start: start, end: end), asOf: asOf)
                == "8c67f2dbb0537e5474aa59e91cd31cfb027f9da2df7c6d579a49a01d04c6ec67"
        )
    }

    @Test("the current week keeps the revision it had before the selection was generalized")
    func currentWeekRevisionIsUnchanged() {
        #expect(
            revision(.currentWeekToDate, period: DateInterval(start: end, end: asOf), asOf: asOf)
                == "aae230887eced229bf56fc3a6643c79e8e9b60aa5c20681038df862ef8febaf7"
        )
    }
}

@Suite("Reflect week selection by offset")
struct ReflectWeekSelectionOffsetTests {
    @Test("the two selections that existed are weeks one and zero back, and equal their offsets")
    func existingSelectionsAreOffsets() {
        #expect(ReviewPeriodSelection.currentWeekToDate.weeksBack == 0)
        #expect(ReviewPeriodSelection.lastCompletedWeek.weeksBack == 1)
        #expect(ReviewPeriodSelection.completedWeek(weeksBack: 1) == .lastCompletedWeek)
        #expect(ReviewPeriodSelection.completedWeek(weeksBack: 0) == .currentWeekToDate)
        #expect(ReviewPeriodSelection.completedWeek(weeksBack: 3) != .lastCompletedWeek)
        #expect(ReviewPeriodSelection.currentWeekToDate.isCurrentWeek)
        #expect(!ReviewPeriodSelection.lastCompletedWeek.isCurrentWeek)
        #expect(!ReviewPeriodSelection.completedWeek(weeksBack: 7).isCurrentWeek)
    }

    @Test("an earlier week has an identity of its own, and the two old names are kept")
    func identities() {
        #expect(ReviewPeriodSelection.currentWeekToDate.identity == "currentWeekToDate")
        #expect(ReviewPeriodSelection.lastCompletedWeek.identity == "lastCompletedWeek")
        #expect(ReviewPeriodSelection.completedWeek(weeksBack: 2).identity == "completedWeek|2")
        let identities = (0..<30).map { ReviewPeriodSelection.completedWeek(weeksBack: $0).identity }
        #expect(Set(identities).count == identities.count)
    }

    @Test("a review of an earlier week has a revision of its own")
    func earlierWeeksHaveTheirOwnRevision() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func revision(_ selection: ReviewPeriodSelection) -> String {
            Phase7FReviewIdentity.reviewRevision(
                period: DateInterval(start: start, end: start.addingTimeInterval(7 * 86_400)),
                selection: selection,
                asOf: start.addingTimeInterval(20 * 86_400),
                planningRevision: PlanningRevision(rawValue: "golden-planning-revision"),
                summaries: [], facts: [], unlinked: [], calibrations: []
            ).rawValue
        }
        #expect(revision(.completedWeek(weeksBack: 2)) != revision(.lastCompletedWeek))
        #expect(revision(.completedWeek(weeksBack: 2)) != revision(.completedWeek(weeksBack: 3)))
    }
}

@Suite("Reflect period resolver")
struct ReflectPeriodResolverTests {
    private let calendar = ReflectRealityFixture.calendar

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, in calendar: Calendar? = nil) -> Date {
        let calendar = calendar ?? self.calendar
        return calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: year, month: month, day: day, hour: hour
        ))!
    }

    private func resolve(
        _ selection: ReviewPeriodSelection,
        asOf: Date,
        in calendar: Calendar? = nil
    ) throws -> DateInterval {
        try ReviewPeriodResolver(calendar: calendar ?? self.calendar).resolve(selection, asOf: asOf)
    }

    @Test("the two selections that existed resolve as they did")
    func existingSelectionsAreUnchanged() throws {
        // Wednesday 2026-08-19 15:00.
        let asOf = date(2026, 8, 19, 15)
        #expect(try resolve(.currentWeekToDate, asOf: asOf)
            == DateInterval(start: date(2026, 8, 17), end: asOf))
        #expect(try resolve(.lastCompletedWeek, asOf: asOf)
            == DateInterval(start: date(2026, 8, 10), end: date(2026, 8, 17)))
    }

    @Test("a completed week by offset is a whole Monday week")
    func completedWeeksByOffset() throws {
        let asOf = date(2026, 8, 19, 15)
        let expected: [(weeksBack: Int, start: Date, end: Date)] = [
            (2, date(2026, 8, 3), date(2026, 8, 10)),
            (3, date(2026, 7, 27), date(2026, 8, 3)),
            (4, date(2026, 7, 20), date(2026, 7, 27)),
            (12, date(2026, 5, 25), date(2026, 6, 1)),
        ]
        for value in expected {
            let period = try resolve(.completedWeek(weeksBack: value.weeksBack), asOf: asOf)
            #expect(period == DateInterval(start: value.start, end: value.end), "weeks back \(value.weeksBack)")
        }
    }

    @Test("weeks across a month and a year boundary keep their whole seven days")
    func monthAndYearBoundaries() throws {
        // Wednesday 2026-01-07: the week before last starts in 2025.
        let january = date(2026, 1, 7, 9)
        #expect(try resolve(.lastCompletedWeek, asOf: january)
            == DateInterval(start: date(2025, 12, 29), end: date(2026, 1, 5)))
        #expect(try resolve(.completedWeek(weeksBack: 2), asOf: january)
            == DateInterval(start: date(2025, 12, 22), end: date(2025, 12, 29)))
        #expect(try resolve(.completedWeek(weeksBack: 3), asOf: january)
            == DateInterval(start: date(2025, 12, 15), end: date(2025, 12, 22)))
        // Wednesday 2026-03-04: February has 28 days in 2026.
        let march = date(2026, 3, 4, 9)
        #expect(try resolve(.completedWeek(weeksBack: 2), asOf: march)
            == DateInterval(start: date(2026, 2, 16), end: date(2026, 2, 23)))
        #expect(try resolve(.lastCompletedWeek, asOf: march)
            == DateInterval(start: date(2026, 2, 23), end: date(2026, 3, 2)))
    }

    @Test("each week ends where the next one starts, on a Monday, whatever the offset")
    func weeksAreContiguous() throws {
        let asOf = date(2026, 11, 15, 21)
        var following = try resolve(.lastCompletedWeek, asOf: asOf)
        #expect(calendar.component(.weekday, from: following.start) == 2)
        for weeksBack in 2...80 {
            let week = try resolve(.completedWeek(weeksBack: weeksBack), asOf: asOf)
            #expect(week.end == following.start, "weeks back \(weeksBack)")
            #expect(calendar.component(.weekday, from: week.start) == 2)
            #expect(calendar.startOfDay(for: week.start) == week.start)
            #expect(calendar.dateComponents([.day], from: week.start, to: week.end).day == 7)
            following = week
        }
    }

    @Test("a week with a daylight saving change still starts and ends at midnight")
    func daylightSavingWeeks() throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.locale = Locale(identifier: "ko_KR")
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        // The clocks go forward on Sunday 2026-03-08, so that week has 167 hours.
        let asOf = date(2026, 3, 12, 12, in: newYork)
        let week = try resolve(.lastCompletedWeek, asOf: asOf, in: newYork)
        #expect(week == DateInterval(start: date(2026, 3, 2, in: newYork), end: date(2026, 3, 9, in: newYork)))
        #expect(week.duration == 167 * 3_600)
        let before = try resolve(.completedWeek(weeksBack: 2), asOf: asOf, in: newYork)
        #expect(before == DateInterval(start: date(2026, 2, 23, in: newYork), end: date(2026, 3, 2, in: newYork)))
    }

    @Test("a week that is not before the current one, or far out of range, is refused")
    func refusedSelections() {
        let asOf = date(2026, 8, 19, 15)
        #expect(throws: PlanningError.self) {
            try resolve(.completedWeek(weeksBack: -1), asOf: asOf)
        }
        #expect(throws: PlanningError.self) {
            try resolve(.completedWeek(weeksBack: Int.max), asOf: asOf)
        }
        // At Monday 00:00 the current week has not started, as before.
        #expect(throws: PlanningError.self) {
            try resolve(.currentWeekToDate, asOf: date(2026, 8, 17))
        }
    }
}

@Suite("Reflect weeks with area time")
struct ReflectWeekFinderTests {
    private let calendar = ReflectRealityFixture.calendar
    private let work = ReflectShareFixture.area(1, "일", order: 0)
    private let health = ReflectShareFixture.area(2, "건강", order: 1)
    private let archived = ReflectShareFixture.area(3, "옛 영역", order: 2, archived: true)
    /// Monday 2026-08-17 00:00: week 1 is 08-10 through 08-16, week 2 is 08-03 through 08-09.
    private var currentWeekStart: Date { ReflectRealityFixture.date(day: 17) }

    private func date(_ day: Int, _ hour: Int = 10, month: Int = 8) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: 2026, month: month, day: day, hour: hour
        ))!
    }

    private func dated(
        _ area: ReviewLifeAreaMetadata?,
        at start: Date,
        minutes: Int = 60,
        kind: ScheduledBlockKind = .projectStepWork,
        planState: ScheduledPlanState = .planned,
        approval: ScheduleApprovalSource = .planningProposal
    ) -> Phase7FDatedAreaTimeBlock {
        Phase7FDatedAreaTimeBlock(
            block: AreaTimeBlock(
                blockID: UUID(), kind: kind, planState: planState, approvalSource: approval,
                lifeAreaID: area?.id, plannedMinutes: minutes, outcome: .unknown, observedMinutes: nil
            ),
            interval: DateInterval(start: start, end: start.addingTimeInterval(Double(minutes * 60)))
        )
    }

    private func weeks(_ blocks: [Phase7FDatedAreaTimeBlock]) -> [Int] {
        AreaTimePeriodFinder(calendar: calendar).periodsBack(
            in: Phase7FAreaTimeHistory(lifeAreas: [work, health, archived], blocks: blocks),
            asOf: currentWeekStart
        )[.week] ?? []
    }

    @Test("a history with no blocks has no weeks")
    func emptyHistory() {
        #expect(weeks([]).isEmpty)
    }

    @Test("a week with no area time is skipped, and the weeks are nearest first")
    func emptyWeeksAreSkipped() {
        // Weeks 1 and 3 have work, week 2 has nothing, and a week has many blocks without repeating.
        #expect(weeks([
            dated(work, at: date(29, month: 7)),
            dated(health, at: date(12)),
            dated(work, at: date(14)),
            dated(work, at: date(30, 15, month: 7)),
        ]) == [1, 3])
    }

    @Test("calendar events, fixed time, and plans that were moved or cancelled are not area time")
    func blocksThatDoNotCountAreIgnored() {
        #expect(weeks([
            dated(work, at: date(12), kind: .appleFixed, approval: .calendarImport),
            dated(work, at: date(5), approval: .calendarImport),
            dated(work, at: date(29, month: 7), kind: .sleep, approval: .directUser),
            dated(work, at: date(22, month: 7), kind: .maruneFixed, approval: .directUser),
            dated(work, at: date(15, month: 7), planState: .superseded),
            dated(work, at: date(8, month: 7), planState: .cancelled),
            dated(work, at: date(1, month: 7), kind: .flexibleWork),
        ]).isEmpty)
    }

    @Test("a block with no area, an unknown area, or no minutes is not area time")
    func blocksWithoutAreaTimeAreIgnored() {
        let stray = ReflectShareFixture.area(99, "없는 영역", order: 9)
        #expect(weeks([
            dated(nil, at: date(12)),
            dated(stray, at: date(5)),
            dated(work, at: date(29, month: 7), minutes: 0),
        ]).isEmpty)
    }

    @Test("an archived area that has time makes its week count")
    func archivedAreaCounts() {
        #expect(weeks([dated(archived, at: date(5))]) == [2])
    }

    @Test("a block that crosses a week boundary belongs to both weeks it overlaps")
    func blocksAcrossWeekBoundaries() {
        // Sunday 08-09 23:00 until Monday 01:00 overlaps weeks 2 and 1.
        #expect(weeks([dated(work, at: date(9, 23), minutes: 120)]) == [1, 2])
        // Ending exactly at Monday 00:00 stays in the week before.
        #expect(weeks([dated(work, at: date(9, 22), minutes: 120)]) == [2])
        // Sunday 08-16 23:00 until Monday 01:00 overlaps week 1 and the current week: only week 1
        // is an earlier week.
        #expect(weeks([dated(work, at: date(16, 23), minutes: 120)]) == [1])
    }

    @Test("the result does not depend on the order of the blocks")
    func orderDoesNotMatter() {
        let blocks = [
            dated(work, at: date(29, month: 7)),
            dated(health, at: date(12)),
            dated(archived, at: date(5)),
            dated(work, at: date(10, month: 6)),
        ]
        #expect(weeks(blocks) == [1, 2, 3, 10])
        #expect(weeks(blocks.reversed()) == [1, 2, 3, 10])
    }
}

@MainActor
@Suite("Reflect weeks with area time from the store")
struct ReflectWeekDiscoveryStoreTests {
    private let calendar = ReflectRealityFixture.calendar
    private let asOf = ReflectRealityFixture.asOf

    private func date(_ month: Int, _ day: Int, _ hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: 2026, month: month, day: day, hour: hour
        ))!
    }

    private func block(
        _ title: String,
        kind: ScheduledBlockKind,
        approval: ScheduleApprovalSource,
        planState: ScheduledPlanState = .planned,
        start: Date,
        minutes: Int = 60,
        lifeArea: LifeArea? = nil
    ) -> ScheduledBlock {
        ScheduledBlock(
            title: title, kind: kind, planState: planState, constraint: .flexible,
            timeSemantics: .absolute, availability: .busy, approvalSource: approval,
            plannedStart: start, plannedEnd: start.addingTimeInterval(Double(minutes * 60)),
            estimatedMinutes: minutes, timeZoneIdentifier: calendar.timeZone.identifier,
            blocksPlanning: true, approvedAt: date(8, 1), lifeArea: lifeArea,
            createdAt: date(6, 1)
        )
    }

    /// Plans on the weeks before 2026-08-19: week 2 has work, week 5 has a routine of an archived
    /// area, and the rest have nothing that counts.
    private func seed(_ context: ModelContext) throws {
        let created = date(6, 1)
        let work = LifeArea(name: "일", sortOrder: 0, createdAt: created)
        let old = LifeArea(name: "옛 영역", sortOrder: 1, createdAt: created, archivedAt: date(7, 30))
        [work, old].forEach(context.insert)

        let project = Project(
            title: "포트폴리오", status: .active, paceState: .frontline, lifeArea: work, createdAt: created
        )
        let step = ProjectStep(
            title: "정리", status: .notStarted, estimatedMinutes: 60, project: project, createdAt: created
        )
        context.insert(project)
        context.insert(step)
        func addWork(_ title: String, start: Date, planState: ScheduledPlanState = .planned) {
            let value = block(title, kind: .projectStepWork, approval: .planningProposal,
                              planState: planState, start: start, lifeArea: work)
            context.insert(value)
            context.insert(ProjectWorkBlock(
                projectIDSnapshot: project.id, projectStepIDSnapshot: step.id,
                projectTitleSnapshot: project.title, stepTitleSnapshot: step.title,
                estimatedMinutesSnapshot: 60, projectStep: step, scheduledBlock: value, createdAt: created
            ))
        }
        // Week 2 (08-03 through 08-09): work that counts.
        addWork("월요일 작업", start: date(8, 5))
        // The current week and the next one are not earlier weeks.
        addWork("이번 주 작업", start: date(8, 18))
        addWork("다음 주 작업", start: date(8, 25))
        // Week 4 (07-20 through 07-26): a plan that was moved and one that was cancelled.
        addWork("옮긴 계획", start: date(7, 22), planState: .superseded)
        addWork("취소한 계획", start: date(7, 23), planState: .cancelled)

        // Week 5 (07-13 through 07-19): a routine of an archived area still counts.
        let routine = Routine(
            title: "옛 루틴", paceState: .maintenance, normalMinutes: 40,
            reducedMinutes: 30, minimumMinutes: 20,
            targetOccurrencesPerWeek: 1, lifeArea: old, createdAt: created
        )
        let occurrence = block("옛 루틴", kind: .routineOccurrence, approval: .planningProposal,
                               start: date(7, 15), minutes: 40, lifeArea: old)
        context.insert(routine)
        context.insert(occurrence)
        context.insert(RoutineOccurrence(
            routineIDSnapshot: routine.id, titleSnapshot: routine.title,
            durationVariant: .normal, plannedMinutesSnapshot: 40,
            routine: routine, scheduledBlock: occurrence, createdAt: created
        ))

        // Things that never count: fixed time with an area, an Apple Calendar event.
        context.insert(block("수면", kind: .sleep, approval: .directUser, start: date(8, 12), lifeArea: work))
        context.insert(block("치과", kind: .appleFixed, approval: .calendarImport, start: date(7, 29)))
        context.insert(block("가져온 일정", kind: .projectStepWork, approval: .calendarImport,
                             start: date(7, 8), lifeArea: work))
        try context.save()
    }

    @Test("the weeks before the current one that have area time, nearest first")
    func weeksFromTheStore() async throws {
        let persistence = try PersistenceController.preview()
        try seed(persistence.container.mainContext)
        let service = Phase7FReviewService(reader: persistence.planningOwner, calendar: calendar)

        #expect(try await service.periodsWithAreaTime(asOf: asOf)[.week] == [2, 5])
        // A week ahead, the same blocks are one week further back, and this week counts.
        #expect(try await service.periodsWithAreaTime(asOf: date(8, 26))[.week] == [1, 3, 6])
    }

    @Test("the read is bounded and says so when there are more blocks than the limit")
    func readIsBounded() async throws {
        let persistence = try PersistenceController.preview()
        try seed(persistence.container.mainContext)
        let service = Phase7FReviewService(reader: persistence.planningOwner, calendar: calendar)

        await #expect(throws: PlanningFoundationError.planningRealityLimitExceeded(
            entity: .scheduledBlocks, limit: 3
        )) {
            _ = try await service.periodsWithAreaTime(asOf: asOf, entityLimit: 3)
        }
        #expect(try await service.periodsWithAreaTime(asOf: asOf, entityLimit: 100)[.week] == [2, 5])
    }

    @Test("finding the weeks writes nothing")
    func readIsReadOnly() async throws {
        let persistence = try PersistenceController.preview()
        try seed(persistence.container.mainContext)
        func blocks() throws -> [String] {
            try ModelContext(persistence.container).fetch(FetchDescriptor<ScheduledBlock>())
                .map { "\($0.id.uuidString)|\($0.planStateRaw)|\($0.updatedAt.timeIntervalSince1970)" }
                .sorted()
        }
        let before = try blocks()

        _ = try await Phase7FReviewService(reader: persistence.planningOwner, calendar: calendar)
            .periodsWithAreaTime(asOf: asOf)

        #expect(try blocks() == before)
        #expect(before.count == 9)
    }

    @Test("a store with no blocks has no weeks")
    func emptyStore() async throws {
        let persistence = try PersistenceController.preview()
        let service = Phase7FReviewService(reader: persistence.planningOwner, calendar: calendar)
        #expect(try await service.periodsWithAreaTime(asOf: asOf)[.week, default: []].isEmpty)
    }
}
