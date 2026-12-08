import Foundation
import SwiftData
import Testing
@testable import Marune

/// The search of Today (박건, 2026-12-03): what a typed word finds, in what order, and what is left out.
/// Now is August 9, 2026, 11:15 in Seoul, a Sunday.
@MainActor
@Suite("Today's search")
struct ScheduleSearchTests {
    private let support = ScheduleCalendarTestSupport.self

    private func item(
        _ suffix: Int,
        _ title: String,
        day: Int = 10,
        hour: Int = 9,
        minute: Int = 0,
        duration: Int = 60,
        kind: ScheduledBlockKind = .maruneFixed,
        location: String? = nil,
        lifeAreaName: String? = nil,
        routineTitle: String? = nil,
        projectTitle: String? = nil,
        stepTitle: String? = nil
    ) -> ScheduleCalendarBlockPresentation {
        ScheduleCalendarBlockPresentation(
            block: ScheduleCalendarFixture.block(
                suffix: suffix,
                title: title,
                day: day,
                startHour: hour,
                startMinute: minute,
                durationMinutes: duration,
                kind: kind,
                location: location,
                lifeAreaName: lifeAreaName,
                routineTitle: routineTitle,
                projectTitle: projectTitle,
                stepTitle: stepTitle
            ),
            execution: nil
        )
    }

    private func memo(_ suffix: Int, _ title: String, from first: Int, through last: Int) -> ScheduleCalendarBlockPresentation {
        ScheduleCalendarBlockPresentation(
            block: support.block(
                suffix: suffix,
                title: title,
                day: first,
                hour: 0,
                duration: (last - first + 1) * 1_440,
                isAllDay: true,
                allDayStart: String(format: "2026-08-%02d", first),
                allDayEnd: String(format: "2026-08-%02d", last + 1)
            ),
            execution: nil
        )
    }

    private func index(
        _ items: [ScheduleCalendarBlockPresentation],
        categoryNames: [UUID: String] = [:],
        projectTitles: [UUID: String] = [:]
    ) -> ScheduleSearchIndex {
        ScheduleSearchIndex(
            items: items,
            categoryNames: categoryNames,
            projectTitles: projectTitles,
            calendar: support.calendar
        )
    }

    private func found(_ query: String, in index: ScheduleSearchIndex) -> [String]? {
        index.results(for: query, now: support.now).map { results in
            (results.upcoming + results.past).map(\.block.title)
        }
    }

    // MARK: what matches

    @Test("a part of the title finds a block", arguments: ["정기", "레이블", "팅", "정기 미팅"])
    func titlePart(_ query: String) {
        let index = index([item(1, "레이블 정기 미팅"), item(2, "치과")])
        #expect(found(query, in: index) == ["레이블 정기 미팅"])
    }

    @Test(
        "the place and the names of the 할 일, 프로젝트, 루틴, and 카테고리 find a block",
        arguments: ["강남", "믹스 다듬기", "앨범 데모", "매일 악기", "건강"]
    )
    func otherNames(_ query: String) {
        let index = index([
            item(1, "송년회", location: "강남역"),
            item(2, "녹음실", kind: .projectStepWork, projectTitle: "앨범 데모 완성", stepTitle: "믹스 다듬기"),
            item(3, "연습", kind: .routineOccurrence, routineTitle: "매일 악기 연습"),
            item(4, "달리기", kind: .routineOccurrence, lifeAreaName: "건강", routineTitle: "달리기"),
            item(5, "치과"),
        ])
        let expected = ["강남": "송년회", "믹스 다듬기": "녹음실", "앨범 데모": "녹음실", "매일 악기": "연습", "건강": "달리기"]
        #expect(found(query, in: index) == [expected[query]!])
    }

    @Test("the names of a 카테고리 and a 프로젝트 as they are now come before the ones a block keeps")
    func currentNames() throws {
        let work = item(
            1, "녹음실", kind: .projectStepWork, lifeAreaName: "창작", projectTitle: "앨범 데모 완성", stepTitle: "믹스"
        )
        let routine = item(2, "독서", kind: .routineOccurrence, routineTitle: "독서")
        let workID = try #require(work.block.projectWorkBlock?.projectStepIDSnapshot)
        let routineID = try #require(routine.block.routineOccurrence?.routineIDSnapshot)
        let index = index(
            [work, routine],
            categoryNames: [try #require(work.block.lifeAreaID): "음악"],
            projectTitles: [workID: "정규 1집", routineID: "정규 1집"]
        )
        #expect(found("정규", in: index) == ["녹음실", "독서"])
        #expect(found("앨범 데모", in: index) == [])
        #expect(found("음악", in: index) == ["녹음실"])
        #expect(found("창작", in: index) == [])
    }

    @Test("case and width do not matter", arguments: ["api", "API", "Api", "ＡＰＩ", "ａｐｉ"])
    func caseAndWidth(_ query: String) {
        let index = index([item(1, "API 회의"), item(2, "ＡＰＩ 정리"), item(3, "회의")])
        #expect(Set(found(query, in: index) ?? []) == ["API 회의", "ＡＰＩ 정리"])
    }

    @Test("with several words all must match, in any order and any of the names")
    func severalWords() {
        let index = index([
            item(1, "믹스 다듬기", kind: .projectStepWork, projectTitle: "앨범 데모 완성", stepTitle: "믹스 다듬기"),
            item(2, "믹스 커피 사기"),
        ])
        #expect(found("믹스", in: index)?.count == 2)
        #expect(found("앨범 믹스", in: index) == ["믹스 다듬기"])
        #expect(found("다듬기   앨범", in: index) == ["믹스 다듬기"])
        #expect(found("앨범 커피", in: index) == [])
    }

    @Test("a word is never found half in one name and half in another")
    func wordsStayInOneName() {
        let index = index([item(1, "집중", location: "력사관")])
        #expect(found("집중력", in: index) == [])
        #expect(found("집중 력사", in: index) == ["집중"])
    }

    @Test("nothing typed finds nothing to list, and a word that is nowhere finds none", arguments: ["", "   ", "\u{3000}"])
    func blankQuery(_ query: String) {
        let index = index([item(1, "치과")])
        #expect(index.results(for: query, now: support.now) == nil)
        #expect(index.results(for: "없는말", now: support.now)?.isEmpty == true)
    }

    // MARK: order

    @Test("what is still to come is first, nearest first, and then what is past, newest first")
    func order() throws {
        let index = index([
            item(1, "회의 모레", day: 11, hour: 9),
            item(2, "회의 그제", day: 7, hour: 9),
            item(3, "회의 오늘 저녁", day: 9, hour: 19),
            item(4, "회의 어제", day: 8, hour: 9),
            item(5, "회의 하는 중", day: 9, hour: 11, duration: 30),
            item(6, "회의 방금 끝", day: 9, hour: 10, minute: 15, duration: 60),
            item(7, "회의 다음 주", day: 16, hour: 9),
        ])
        let results = try #require(index.results(for: "회의", now: support.now))
        #expect(results.upcoming.map(\.block.title) == ["회의 하는 중", "회의 오늘 저녁", "회의 모레", "회의 다음 주"])
        #expect(results.past.map(\.block.title) == ["회의 방금 끝", "회의 어제", "회의 그제"])
    }

    @Test("a 메모 is still to come through its last day, whatever the hour")
    func memosByTheirDates() throws {
        let index = index([
            memo(1, "메모 오늘까지", from: 7, through: 9),
            memo(2, "메모 어제까지", from: 7, through: 8),
            memo(3, "메모 오늘", from: 9, through: 9),
            memo(4, "메모 내일부터", from: 10, through: 12),
            item(5, "메모 쓰기", day: 9, hour: 13),
        ])
        let results = try #require(index.results(for: "메모", now: support.date(day: 9, hour: 12)))
        #expect(results.upcoming.map(\.block.title) == ["메모 오늘까지", "메모 오늘", "메모 쓰기", "메모 내일부터"])
        #expect(results.past.map(\.block.title) == ["메모 어제까지"])
    }

    @Test("a 메모 reads its own dates and not the clock of the zone it was made in")
    func memoDatesDecide() throws {
        // Midnight to midnight in New York, so its planned end is past at noon of its own day in Seoul.
        let block = ScheduleBlockSnapshotCopy.memo(
            support.block(
                suffix: 1, title: "메모", day: 9, hour: 0, duration: 1_440,
                isAllDay: true, allDayStart: "2026-08-09", allDayEnd: "2026-08-10"
            ),
            plannedStart: support.date(day: 8, hour: 13),
            plannedEnd: support.date(day: 9, hour: 13)
        )
        let index = index([ScheduleCalendarBlockPresentation(block: block, execution: nil)])
        let results = try #require(index.results(for: "메모", now: support.date(day: 9, hour: 20)))
        #expect(results.upcoming.count == 1)
        #expect(results.past.isEmpty)
    }

    // MARK: the words of a row

    @Test("a row gives the date with its weekday, the year only when it is not this year's")
    func rowDates() {
        let calendar = support.calendar
        func when(_ item: ScheduleCalendarBlockPresentation, now: Date? = nil) -> String {
            ScheduleSearchText.date(item, now: now ?? support.now, calendar: calendar)
        }
        let dentist = item(1, "치과", day: 10, hour: 16, minute: 30)
        #expect(when(dentist) == "8월 10일 (월)")
        #expect(ScheduleSearchText.time(dentist, calendar: calendar) == "16:30–17:30")
        #expect(when(dentist, now: support.date(day: 9).addingTimeInterval(366 * 86_400)) == "2026년 8월 10일 (월)")

        let birthday = memo(2, "엄마 생신", from: 12, through: 12)
        #expect(when(birthday) == "8월 12일 (수)")
        #expect(ScheduleSearchText.time(birthday, calendar: calendar) == nil)
        let trip = memo(3, "제주 여행", from: 11, through: 13)
        #expect(when(trip) == "8월 11일 (화) – 8월 13일 (목)")
    }

    @Test("VoiceOver reads the title, the whole date, the time, the kind, and the record")
    func rowLabels() {
        let calendar = support.calendar
        let dentist = item(1, "치과", day: 10, hour: 16, minute: 30)
        #expect(
            ScheduleSearchText.accessibilityLabel(dentist, now: support.now, calendar: calendar)
                == "치과, 8월 10일 월요일, 16:30–17:30, 일정"
        )
        let done = ScheduleCalendarBlockPresentation(
            block: dentist.block,
            execution: support.execution(block: dentist.block, state: .completed).record
        )
        #expect(
            ScheduleSearchText.accessibilityLabel(done, now: support.now, calendar: calendar)
                == "치과, 8월 10일 월요일, 16:30–17:30, 일정, 완료"
        )
        #expect(
            ScheduleSearchText.accessibilityLabel(
                memo(2, "제주 여행", from: 11, through: 13), now: support.now, calendar: calendar
            ) == "제주 여행, 메모, 8월 11일 화요일부터 8월 13일 목요일까지"
        )
    }

    // MARK: the screen's model

    private func model(
        _ snapshot: @escaping @Sendable (ScheduleQuery) throws -> ScheduleWindowSnapshot,
        areas: [LifeAreaListEntry] = []
    ) -> ScheduleSearchModel {
        let now = support.now
        return ScheduleSearchModel(
            dataSource: ScheduleCalendarDataSource(
                fetchDay: snapshot,
                fetchWeek: snapshot,
                fetchMonth: snapshot,
                fetchLifeAreaList: { areas }
            ),
            calendar: support.calendar,
            now: { now }
        )
    }

    @Test("cancelled and superseded blocks are left out")
    func plannedBlocksOnly() async throws {
        let blocks = [
            support.block(suffix: 1, title: "회의 하나"),
            support.block(suffix: 2, title: "회의 취소", planState: .cancelled),
            support.block(suffix: 3, title: "회의 옮긴 자리", planState: .superseded),
        ]
        let model = model { query in
            ScheduleCalendarTestSupport.window(start: query.start, end: query.end, timed: blocks)
        }
        await model.load()
        model.query = "회의"
        await model.waitForSearch()
        let results = try #require(model.results)
        #expect((results.upcoming + results.past).map(\.block.title) == ["회의 하나"])
    }

    @Test("it reads from a year back to a year ahead, and reads once for everything typed")
    func readsTwoYearsOnce() async {
        let queries = QueryLog()
        let model = model { query in
            queries.append(query)
            return ScheduleCalendarTestSupport.window(start: query.start, end: query.end)
        }
        await model.load()
        for query in ["회", "회의", "", "치과"] {
            model.query = query
            await model.waitForSearch()
        }
        #expect(queries.all.count == 1)
        // The same day a year back through the same day a year ahead, both days whole.
        let calendar = support.calendar
        #expect(queries.all.first?.start == calendar.date(from: DateComponents(year: 2025, month: 8, day: 9)))
        #expect(queries.all.first?.end == calendar.date(from: DateComponents(year: 2027, month: 8, day: 10)))
        #expect(queries.all.first?.planStates == [.planned])
    }

    @Test("a row keeps its 카테고리's color while that 카테고리 is active, and its record")
    func colorsAndRecords() async throws {
        let music = UUID(), old = UUID()
        let block = ScheduleCalendarFixture.withLifeArea(
            support.block(suffix: 1, title: "작곡", kind: .flexibleWork), id: music, name: "음악"
        )
        let archived = ScheduleCalendarFixture.withLifeArea(
            support.block(suffix: 2, title: "작곡 레슨", kind: .flexibleWork), id: old, name: "옛 카테고리"
        )
        let record = support.execution(block: block, state: .completed)
        let model = model({ query in
            ScheduleCalendarTestSupport.window(
                start: query.start, end: query.end, timed: [block, archived], executions: [record]
            )
        }, areas: [
            LifeAreaListEntry(id: music, name: "음악", isArchived: false, color: LifeAreaColor.presets[2], symbolName: "music.note"),
            LifeAreaListEntry(id: old, name: "옛 카테고리", isArchived: true, color: LifeAreaColor.presets[1]),
        ])
        await model.load()
        model.query = "작곡"
        await model.waitForSearch()
        let items = try #require(model.results).past
        let colored = try #require(items.first { $0.id == block.id })
        #expect(colored.categoryColor == LifeAreaColor.presets[2])
        #expect(colored.categorySymbolName == "music.note")
        #expect(colored.executionStatus == .completed)
        let neutral = try #require(items.first { $0.id == archived.id })
        #expect(neutral.categoryColor == nil)
        #expect(neutral.executionStatus == .none)

        // An archived 카테고리 is still the block's, so its name finds it.
        model.query = "옛 카테고리"
        await model.waitForSearch()
        #expect(model.results?.past.map(\.id) == [archived.id])
    }

    @Test("what is typed before the read ends is searched when it ends")
    func typedBeforeTheRead() async {
        let block = support.block(suffix: 1, title: "회의")
        let model = model { query in
            ScheduleCalendarTestSupport.window(start: query.start, end: query.end, timed: [block])
        }
        model.query = "회의"
        await model.waitForSearch()
        #expect(model.results == nil)
        await model.load()
        await model.waitForSearch()
        #expect(model.results?.past.count == 1)
    }

    @Test("clearing the field empties the screen at once")
    func clearing() async {
        let block = support.block(suffix: 1, title: "회의")
        let model = model { query in
            ScheduleCalendarTestSupport.window(start: query.start, end: query.end, timed: [block])
        }
        await model.load()
        model.query = "회의"
        await model.waitForSearch()
        #expect(model.results != nil)
        model.query = ""
        #expect(model.results == nil)
    }

    @Test("what was found stays a moment while a syllable is typed through one that finds nothing")
    func keepsWhatWasFoundWhileTyping() async {
        let block = support.block(suffix: 1, title: "회의")
        let model = model { query in
            ScheduleCalendarTestSupport.window(start: query.start, end: query.end, timed: [block])
        }
        await model.load()
        model.query = "회"
        await model.waitForSearch()
        #expect(model.results?.past.count == 1)
        // The keyboard makes 횡 on the way from 회 to 회의.
        model.query = "횡"
        #expect(model.results?.past.count == 1)
        model.query = "회의"
        await model.waitForSearch()
        #expect(model.results?.past.count == 1)
        // Left at 횡, the screen says so after that moment.
        model.query = "횡"
        await model.waitForSearch()
        #expect(model.results?.isEmpty == true)
    }

    @Test("a read that fails says so, and reading again recovers")
    func failedRead() async {
        struct ReadFailure: Error {}
        let fails = FailSwitch()
        let block = support.block(suffix: 1, title: "회의")
        let model = model { query in
            if fails.isOn { throw ReadFailure() }
            return ScheduleCalendarTestSupport.window(start: query.start, end: query.end, timed: [block])
        }
        fails.isOn = true
        model.query = "회의"
        await model.load()
        await model.waitForSearch()
        #expect(model.readFailed)
        #expect(model.results == nil)
        fails.isOn = false
        await model.load()
        await model.waitForSearch()
        #expect(!model.readFailed)
        #expect(model.results?.past.count == 1)
    }
}

/// The same search over the app's own store, as Today builds its calendar source.
@MainActor
@Suite("Today's search over the store")
struct ScheduleSearchStoreTests {
    private let calendar = ScheduleCalendarTestSupport.calendar
    private let now = ScheduleCalendarTestSupport.now

    @MainActor
    private struct World {
        let persistence: PersistenceController
        let context: ModelContext
        let owner: ScheduleStoreActor
        let creative: LifeArea
        let health: LifeArea

        init(now: Date) throws {
            persistence = try PersistenceController.preview()
            context = persistence.container.mainContext
            owner = persistence.planningOwner
            creative = LifeArea(name: "창작", sortOrder: 0, symbolName: "paintpalette", createdAt: now,
                                colorHex: LifeAreaColor.presets[0].hex)
            health = LifeArea(name: "건강", sortOrder: 1, symbolName: "heart", createdAt: now,
                              colorHex: LifeAreaColor.presets[1].hex)
            [creative, health].forEach(context.insert)
            try context.save()
        }
    }

    private func days(_ value: Int, hour: Int = 10) -> Date {
        calendar.date(byAdding: DateComponents(day: value, hour: hour), to: calendar.startOfDay(for: now))!
    }

    @discardableResult
    private func block(
        _ world: World,
        _ title: String,
        _ kind: ScheduledBlockKind = .maruneFixed,
        at start: Date,
        state: ScheduledPlanState = .planned,
        area: LifeArea? = nil,
        location: String? = nil
    ) -> ScheduledBlock {
        let value = ScheduledBlock(
            title: title, location: location, kind: kind, planState: state, constraint: .flexible,
            timeSemantics: .absolute, availability: .busy, approvalSource: .planningProposal,
            plannedStart: start, plannedEnd: start.addingTimeInterval(3_600), estimatedMinutes: 60,
            blocksPlanning: true, approvedAt: now, cancelledAt: state == .cancelled ? now : nil,
            supersededAt: state == .superseded ? now : nil, lifeArea: area, createdAt: now
        )
        world.context.insert(value)
        return value
    }

    private func plan(_ world: World, _ item: WorkItem, at start: Date) {
        let value = block(world, item.title, .projectStepWork, at: start, area: item.project?.lifeArea ?? world.creative)
        world.context.insert(ProjectWorkBlock(
            projectIDSnapshot: item.project?.id, workItemIDSnapshot: item.id,
            projectTitleSnapshot: item.project?.title, workItemTitleSnapshot: item.title,
            estimatedMinutesSnapshot: 60, workItem: item, scheduledBlock: value, createdAt: now
        ))
    }

    private func occur(_ world: World, _ routine: Routine, at start: Date) {
        let value = block(world, routine.title, .routineOccurrence, at: start, area: routine.lifeArea)
        world.context.insert(RoutineOccurrence(
            routineIDSnapshot: routine.id, titleSnapshot: routine.title, durationVariant: .normal,
            plannedMinutesSnapshot: 60, routine: routine, scheduledBlock: value, createdAt: now
        ))
    }

    private func routine(_ title: String, area: LifeArea, projectID: UUID? = nil) -> Routine {
        Routine(
            title: title, paceState: .maintenance, normalMinutes: 60, reducedMinutes: 60, minimumMinutes: 60,
            targetOccurrencesPerWeek: 3, lifeArea: area, projectID: projectID, createdAt: now
        )
    }

    private func projectValues(_ title: String, area: LifeArea) -> ProjectWriteValues {
        ProjectWriteValues(
            title: title, notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
            status: .active, paceState: .frontline, lifeAreaID: area.id, activityCategoryID: nil
        )
    }

    private func model(_ world: World) -> ScheduleSearchModel {
        let now = now
        return ScheduleSearchModel(
            dataSource: ScheduleCalendarDataSource(scheduleStore: world.owner, calendar: calendar, now: { now }),
            calendar: calendar,
            now: { now }
        )
    }

    private func titles(_ query: String, _ model: ScheduleSearchModel) async -> [String] {
        model.query = query
        await model.waitForSearch()
        guard let results = model.results else { return [] }
        return (results.upcoming + results.past).map(\.block.title)
    }

    @Test("only planned blocks from a year back to a year ahead are found")
    func rangeAndState() async throws {
        let world = try World(now: now)
        block(world, "회의 일 년 전", at: days(-365))
        block(world, "회의 너무 옛날", at: days(-367))
        block(world, "회의 일 년 뒤", at: days(365))
        block(world, "회의 너무 먼 날", at: days(366))
        block(world, "회의 취소", at: days(1), state: .cancelled)
        block(world, "회의 옮긴 자리", at: days(1), state: .superseded)
        block(world, "회의 내일", at: days(1))
        try world.context.save()
        let model = model(world)
        await model.load()
        #expect(await titles("회의", model) == ["회의 내일", "회의 일 년 뒤", "회의 일 년 전"])
    }

    @Test("a project's name as it is now finds its 할 일 and its 루틴, and a 할 일 moved into it")
    func projectNames() async throws {
        let world = try World(now: now)
        let album = Project(
            title: "앨범 데모 완성", status: .active, paceState: .frontline, lifeArea: world.creative, createdAt: now
        )
        let mix = WorkItem(title: "믹스", estimatedMinutes: 60, project: album, createdAt: now)
        let moved = WorkItem(title: "커버 고르기", estimatedMinutes: 60, standaloneLifeArea: world.creative, createdAt: now)
        let alone = WorkItem(title: "자료 조사", estimatedMinutes: 60, standaloneLifeArea: world.creative, createdAt: now)
        let reading = routine("독서 연습", area: world.creative, projectID: album.id)
        world.context.insert(album)
        [mix, moved, alone].forEach(world.context.insert)
        world.context.insert(reading)
        plan(world, mix, at: days(1))
        plan(world, moved, at: days(2))
        plan(world, alone, at: days(3))
        occur(world, reading, at: days(4))
        try world.context.save()
        _ = try await world.owner.reparentWorkItem(
            id: moved.id, expectedUpdatedAt: now, to: .project(projectID: album.id), at: now.addingTimeInterval(60)
        )
        _ = try await world.owner.updateProject(
            id: album.id, values: projectValues("정규 1집", area: world.creative), at: now.addingTimeInterval(120)
        )

        let model = model(world)
        await model.load()
        #expect(await titles("정규", model) == ["믹스", "커버 고르기", "독서 연습"])
        #expect(await titles("앨범 데모", model) == [])
        #expect(await titles("창작", model) == ["믹스", "커버 고르기", "자료 조사", "독서 연습"])
    }

    @Test("after a change the results read again")
    func readsAgainAfterAChange() async throws {
        let world = try World(now: now)
        let task = WorkItem(title: "자료 조사", estimatedMinutes: 60, standaloneLifeArea: world.creative, createdAt: now)
        world.context.insert(task)
        plan(world, task, at: days(1))
        block(world, "자료 반납", at: days(2))
        try world.context.save()
        let model = model(world)
        await model.load()
        #expect(await titles("자료", model) == ["자료 조사", "자료 반납"])

        let item = try #require(model.results?.upcoming.first)
        let rename = ScheduleBlockRenameHandler(scheduleStore: world.owner, calendar: calendar)
        _ = try await rename.rename(item.block, "문헌 조사", now.addingTimeInterval(60))
        let returned = try #require(model.results?.upcoming.last)
        _ = try await world.owner.cancelBlock(
            id: returned.id, expectedUpdatedAt: returned.block.updatedAt, at: now.addingTimeInterval(120)
        )
        await model.load()
        await model.waitForSearch()
        #expect(model.results?.isEmpty == true, "The query stays and what it finds is read again")
        #expect(await titles("문헌", model) == ["문헌 조사"])
    }

    @Test("a few thousand blocks are read and searched whole", .timeLimit(.minutes(2)))
    func thousandsOfBlocks() async throws {
        let world = try World(now: now)
        let album = Project(
            title: "앨범 데모 완성", status: .active, paceState: .frontline, lifeArea: world.creative, createdAt: now
        )
        world.context.insert(album)
        let tasks = (0..<40).map { index in
            WorkItem(title: "할 일 \(index)", estimatedMinutes: 60, project: album, createdAt: now)
        }
        tasks.forEach(world.context.insert)
        let routines = (0..<8).map { routine("루틴 \($0)", area: world.health) }
        routines.forEach(world.context.insert)
        // Two years of three routines and a 할 일 a day, and an 일정 every third day.
        var count = 0
        for day in -364...364 {
            for slot in 0..<3 {
                occur(world, routines[(day + 364 + slot) % 8], at: days(day, hour: 6 + slot))
            }
            plan(world, tasks[(day + 364) % 40], at: days(day, hour: 13))
            count += 4
            if day % 3 == 0 {
                block(world, "약속 \(day)", at: days(day, hour: 19), location: "성수동")
                count += 1
            }
        }
        try world.context.save()
        for value in try world.context.fetch(FetchDescriptor<ScheduledBlock>()) where value.plannedEnd < now {
            world.context.insert(ExecutionRecord(
                executionState: .completed, source: .manualDuration, scheduledBlockIDSnapshot: value.id,
                actualDurationSeconds: 3_600, titleSnapshot: value.title, originKind: value.kind,
                plannedStartSnapshot: value.plannedStart, plannedEndSnapshot: value.plannedEnd,
                finalizedAt: value.plannedEnd, scheduledBlock: value, createdAt: value.plannedEnd
            ))
        }
        try world.context.save()
        #expect(count > 3_000)

        let model = model(world)
        await model.load()
        #expect(await titles("루틴", model).count == 729 * 3)
        #expect(await titles("앨범", model).count == 729)
        #expect(await titles("약속 성수", model).count == 243)
        #expect(model.results?.past.allSatisfy { $0.executionStatus == .completed } == true)
        #expect(await titles("없는말", model).isEmpty)
    }
}

private final class QueryLog: @unchecked Sendable {
    private let lock = NSLock()
    private var queries: [ScheduleQuery] = []

    func append(_ query: ScheduleQuery) {
        lock.withLock { queries.append(query) }
    }

    var all: [ScheduleQuery] { lock.withLock { queries } }
}

private final class FailSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isOn: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

private enum ScheduleBlockSnapshotCopy {
    /// `block` with another planned range, for a 메모 whose midnights are another zone's.
    static func memo(_ block: ScheduleBlockSnapshot, plannedStart: Date, plannedEnd: Date) -> ScheduleBlockSnapshot {
        ScheduleBlockSnapshot(
            id: block.id,
            title: block.title,
            notes: block.notes,
            location: block.location,
            kind: block.kind,
            planState: block.planState,
            constraint: block.constraint,
            timeSemantics: block.timeSemantics,
            availability: block.availability,
            approvalSource: block.approvalSource,
            plannedStart: plannedStart,
            plannedEnd: plannedEnd,
            estimatedMinutes: block.estimatedMinutes,
            timeZoneIdentifier: "America/New_York",
            isAllDay: block.isAllDay,
            allDayStartDateKey: block.allDayStartDateKey,
            allDayEndDateKey: block.allDayEndDateKey,
            deadline: block.deadline,
            earliestStart: block.earliestStart,
            latestEnd: block.latestEnd,
            isUserLocked: block.isUserLocked,
            blocksPlanning: block.blocksPlanning,
            approvedAt: block.approvedAt,
            cancelledAt: block.cancelledAt,
            supersededAt: block.supersededAt,
            supersededByBlockID: block.supersededByBlockID,
            lifeAreaID: block.lifeAreaID,
            lifeAreaName: block.lifeAreaName,
            activityCategoryID: block.activityCategoryID,
            activityCategoryName: block.activityCategoryName,
            routineOccurrence: block.routineOccurrence,
            projectWorkBlock: block.projectWorkBlock,
            hasExternalEventLink: block.hasExternalEventLink,
            externalCalendarTitle: block.externalCalendarTitle,
            externalSourceTitle: block.externalSourceTitle,
            executionRecordCount: block.executionRecordCount,
            createdAt: block.createdAt,
            updatedAt: block.updatedAt
        )
    }
}
