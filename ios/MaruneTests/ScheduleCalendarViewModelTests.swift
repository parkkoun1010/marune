import Foundation
import Testing
@testable import Marune

@MainActor
struct ScheduleCalendarViewModelTests {
    private let support = ScheduleCalendarTestSupport.self

    @Test("기본 선택 날짜는 주입한 today다")
    func defaultsToToday() {
        let viewModel = makeViewModel()
        #expect(viewModel.selectedDate == support.now)
        #expect(viewModel.mode == .day)
    }

    @Test("Day previous와 next는 하루씩 이동한다")
    func dayPreviousNext() {
        let viewModel = makeViewModel()
        viewModel.goPrevious()
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-08")
        viewModel.goNext()
        viewModel.goNext()
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-10")
        viewModel.cancelLoading()
    }

    @Test("Day 제목은 날짜 뒤에 요일을 붙인다")
    func dayTitleShowsTheWeekday() {
        let viewModel = makeViewModel()
        #expect(viewModel.title == "2026년 8월 9일 일요일")
        viewModel.goNext()
        #expect(viewModel.title == "2026년 8월 10일 월요일")
        viewModel.cancelLoading()
    }

    @Test("Day 연속 이동은 month와 year boundary에서도 calendar day를 유지한다")
    func dayNavigationAcrossMonthAndYearBoundary() throws {
        let december31 = try #require(
            support.calendar.date(from: DateComponents(year: 2026, month: 12, day: 31))
        )
        let viewModel = makeViewModel(initialDate: december31)
        viewModel.goNext()
        #expect(viewModel.selectedDateKey.canonicalValue == "2027-01-01")
        viewModel.goPrevious()
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-12-31")
        viewModel.cancelLoading()
    }

    @Test("Day 이동은 New York DST 경계에서도 local date 하루만 이동한다")
    func dayNavigationAcrossDST() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let march7 = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))
        )
        let viewModel = ScheduleCalendarViewModel(
            dataSource: ScheduleCalendarDataSource(
                fetchDay: { query in ScheduleWindowSnapshot(
                    rangeStart: query.start,
                    rangeEnd: query.end,
                    timedBlocks: [],
                    allDayBlocks: [],
                    planningBlocks: [],
                    executionOverlays: []
                ) },
                fetchWeek: { query in ScheduleWindowSnapshot(
                    rangeStart: query.start,
                    rangeEnd: query.end,
                    timedBlocks: [],
                    allDayBlocks: [],
                    planningBlocks: [],
                    executionOverlays: []
                ) }
            ),
            initialDate: march7,
            calendar: calendar,
            now: { march7 }
        )
        viewModel.goNext()
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-03-08")
        viewModel.goNext()
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-03-09")
        viewModel.cancelLoading()
    }

    @Test("Week previous와 next는 한 주씩 이동한다")
    func weekPreviousNext() {
        let viewModel = makeViewModel(mode: .week)
        viewModel.goPrevious()
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-02")
        viewModel.goNext()
        viewModel.goNext()
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-16")
        viewModel.cancelLoading()
    }

    @Test("Month previous와 next는 calendar month 단위로 이동한다")
    func monthPreviousNext() {
        let viewModel = makeViewModel(mode: .month)
        viewModel.goPrevious()
        #expect(viewModel.title == "2026년 7월")
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-09")
        viewModel.goNext()
        viewModel.goNext()
        #expect(viewModel.title == "2026년 9월")
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-09")
        viewModel.cancelLoading()
    }

    @Test("오늘 action은 주입한 now로 돌아간다")
    func todayAction() {
        let viewModel = makeViewModel(initialDate: support.date(day: 14))
        viewModel.goToday()
        #expect(viewModel.selectedDate == support.now)
        viewModel.cancelLoading()
    }

    @Test("Day와 Week mode를 전환한다")
    func modeSwitch() {
        let viewModel = makeViewModel()
        viewModel.setMode(.week)
        #expect(viewModel.mode == .week)
        viewModel.setMode(.day)
        #expect(viewModel.mode == .day)
        viewModel.setMode(.month)
        #expect(viewModel.mode == .month)
        #expect(viewModel.title == "2026년 8월")
        viewModel.cancelLoading()
    }

    @Test("직접 날짜 선택은 selected date를 갱신한다")
    func directDateSelection() {
        let viewModel = makeViewModel()
        viewModel.selectDate(support.date(day: 12))
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-12")
        viewModel.cancelLoading()
    }

    @Test("Week day tap은 선택 날짜를 유지하며 Day로 전환한다")
    func weekDayTapMovesToDay() {
        let viewModel = makeViewModel(mode: .week)
        viewModel.selectWeekDay(support.date(day: 11))
        #expect(viewModel.mode == .day)
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-11")
        viewModel.cancelLoading()
    }

    @Test("Month date tap은 선택 날짜 Day로 전환하고 return context를 만든다")
    func monthDayTapMovesToDay() {
        let viewModel = makeViewModel(mode: .month)
        viewModel.selectMonthDay(support.date(day: 11))
        #expect(viewModel.mode == .day)
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-11")
        #expect(viewModel.canReturnToMonth)
        viewModel.cancelLoading()
    }

    @Test("Month에서 연 인접 날짜 Day도 원래 month context로 돌아간다")
    func monthDayReturnsToOriginalMonthContext() throws {
        let viewModel = makeViewModel(mode: .month)
        let adjacent = try #require(
            support.calendar.date(from: DateComponents(year: 2026, month: 7, day: 31))
        )
        viewModel.selectMonthDay(adjacent)
        viewModel.returnToMonth()
        #expect(viewModel.mode == .month)
        #expect(viewModel.title == "2026년 8월")
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-07-31")
        #expect(!viewModel.canReturnToMonth)
        viewModel.cancelLoading()
    }

    @Test("Day load는 현재 날짜 중심 five-page range를 한 번 read한다")
    func dayUsesFivePageRange() async {
        let probe = ScheduleCalendarReaderProbe()
        let viewModel = makeViewModel(probe: probe)
        viewModel.start()
        await viewModel.waitForCurrentLoad()
        let queries = await probe.queries
        #expect(queries.count == 1)
        #expect(ScheduleCalendarDateKey(
            date: queries[0].start,
            calendar: support.calendar
        ).canonicalValue == "2026-08-07")
        #expect(ScheduleCalendarDateKey(
            date: queries[0].end,
            calendar: support.calendar
        ).canonicalValue == "2026-08-12")
        #expect(viewModel.presentation?.days.count == 5)
        #expect(viewModel.dayPageDates.count == 5)
    }

    @Test("Sunday의 Week load는 선택 주 중심 5주 exact range를 read한다")
    func weekUsesRollingFiveWeekRange() async {
        let probe = ScheduleCalendarReaderProbe()
        let viewModel = makeViewModel(mode: .week, probe: probe)
        viewModel.start()
        await viewModel.waitForCurrentLoad()
        let query = await probe.queries[0]
        let days = support.calendar.dateComponents([.day], from: query.start, to: query.end).day
        #expect(days == 35)
        #expect(ScheduleCalendarDateKey(date: query.start, calendar: support.calendar).canonicalValue == "2026-07-20")
        #expect(ScheduleCalendarDateKey(date: query.end, calendar: support.calendar).canonicalValue == "2026-08-24")
        #expect(viewModel.presentation?.days.first?.dateKey.canonicalValue == "2026-07-20")
        #expect(viewModel.presentation?.days.last?.dateKey.canonicalValue == "2026-08-23")
        #expect(viewModel.presentation?.days.count == 35)
    }

    @Test("Week manual viewport는 Sunday 다음 Monday에서 title과 window를 동기화한다")
    func manualWeekBoundarySynchronizesTitleAndWindow() async throws {
        let probe = ScheduleCalendarReaderProbe()
        let viewModel = makeViewModel(mode: .week, probe: probe)
        viewModel.start()
        await viewModel.waitForCurrentLoad()

        let nextMonday = try #require(ScheduleCalendarDateKey(canonicalValue: "2026-08-10"))
        viewModel.updateWeekViewport(nextMonday)
        await viewModel.waitForCurrentLoad()

        #expect(viewModel.selectedDateKey == nextMonday)
        #expect(viewModel.title == "8월 10일 – 8월 16일")
        let queries = await probe.queries
        #expect(queries.count == 1)
        #expect(viewModel.presentation?.days.contains { $0.dateKey == nextMonday } == true)
    }

    @Test("Week viewport는 outer buffer week에서 stable anchor를 유지하며 재중심화한다")
    func outerBufferRecentersRollingWindow() async throws {
        let probe = ScheduleCalendarReaderProbe()
        let viewModel = makeViewModel(mode: .week, probe: probe)
        viewModel.start()
        await viewModel.waitForCurrentLoad()

        let outerMonday = try #require(
            ScheduleCalendarDateKey(canonicalValue: "2026-08-17")
        )
        viewModel.updateWeekViewport(outerMonday)
        await viewModel.waitForCurrentLoad()

        let queries = await probe.queries
        #expect(queries.count == 2)
        #expect(ScheduleCalendarDateKey(date: queries[1].start, calendar: support.calendar).canonicalValue == "2026-08-03")
        #expect(ScheduleCalendarDateKey(date: queries[1].end, calendar: support.calendar).canonicalValue == "2026-09-07")
        #expect(viewModel.selectedDateKey == outerMonday)
        #expect(viewModel.presentation?.days.contains { $0.dateKey == outerMonday } == true)
    }

    @Test("Week viewport의 같은 semantic week 이동은 다시 fetch하지 않는다")
    func manualMovementInsideWeekDoesNotRefetch() async throws {
        let probe = ScheduleCalendarReaderProbe()
        let viewModel = makeViewModel(mode: .week, probe: probe)
        viewModel.start()
        await viewModel.waitForCurrentLoad()

        let tuesday = try #require(ScheduleCalendarDateKey(canonicalValue: "2026-08-04"))
        viewModel.updateWeekViewport(tuesday)

        #expect(viewModel.selectedDateKey == tuesday)
        #expect(await probe.queries.count == 1)
    }

    @Test("Week manual scroll과 arrow는 하나의 viewport state에서 이어진다")
    func manualThenArrowSharesViewportState() async throws {
        let viewModel = makeViewModel(mode: .week)
        viewModel.updateWeekViewport(
            try #require(ScheduleCalendarDateKey(canonicalValue: "2026-08-10"))
        )
        viewModel.goNext()
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-17")
        viewModel.goPrevious()
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-10")
        viewModel.cancelLoading()
    }

    @Test("Week today는 오늘 date anchor와 semantic week를 함께 복원한다")
    func weekTodayRestoresDateAnchor() throws {
        let viewModel = makeViewModel(initialDate: support.date(day: 16), mode: .week)
        viewModel.updateWeekViewport(
            try #require(ScheduleCalendarDateKey(canonicalValue: "2026-08-17"))
        )
        viewModel.goToday()
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-09")
        #expect(viewModel.title == "8월 3일 – 8월 9일")
        viewModel.cancelLoading()
    }

    @Test("Month load는 current month 중심 five-page grid union을 read한다")
    func monthUsesFivePageGridRange() async {
        let probe = ScheduleCalendarReaderProbe()
        let viewModel = makeViewModel(mode: .month, probe: probe)
        viewModel.start()
        await viewModel.waitForCurrentLoad()
        let query = await probe.queries[0]
        #expect(ScheduleCalendarDateKey(date: query.start, calendar: support.calendar).canonicalValue == "2026-06-01")
        #expect(ScheduleCalendarDateKey(date: query.end, calendar: support.calendar).canonicalValue == "2026-11-02")
        #expect(viewModel.presentation?.days.count == 154)
        #expect(viewModel.presentation?.days.first?.dateKey.canonicalValue == "2026-06-01")
        #expect(viewModel.presentation?.days.last?.dateKey.canonicalValue == "2026-11-01")
        #expect(viewModel.monthPageDates.count == 5)
    }

    @Test("Month today는 현재 month와 선택 날짜를 함께 복원한다")
    func monthTodayAction() {
        let viewModel = makeViewModel(initialDate: support.date(day: 14), mode: .month)
        viewModel.goNext()
        viewModel.goToday()
        #expect(viewModel.title == "2026년 8월")
        #expect(viewModel.selectedDate == support.now)
        viewModel.cancelLoading()
    }

    @Test("Month 직접 날짜 선택은 표시 month도 바꾼다")
    func monthDirectDateSelection() throws {
        let viewModel = makeViewModel(mode: .month)
        let september = try #require(
            support.calendar.date(from: DateComponents(year: 2026, month: 9, day: 3))
        )
        viewModel.selectDate(september)
        #expect(viewModel.title == "2026년 9월")
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-09-03")
        viewModel.cancelLoading()
    }

    @Test("Day swipe viewport와 arrow는 같은 selected-date transition을 공유한다")
    func dayViewportAndArrowShareState() throws {
        let viewModel = makeViewModel()
        viewModel.updateDayViewport(
            try #require(ScheduleCalendarDateKey(canonicalValue: "2026-08-10"))
        )
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-10")
        viewModel.goPrevious()
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-09")
        viewModel.goNext()
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-10")
        viewModel.cancelLoading()
    }

    @Test("Day rapid left-left-right viewport sequence는 마지막 날짜를 유지한다")
    func rapidDayViewportSequence() throws {
        let viewModel = makeViewModel()
        for value in ["2026-08-10", "2026-08-11", "2026-08-10"] {
            viewModel.updateDayViewport(
                try #require(ScheduleCalendarDateKey(canonicalValue: value))
            )
        }
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-10")
        viewModel.cancelLoading()
    }

    @Test("Day pager는 scroll idle 뒤 outer buffer를 deterministic하게 재중심화한다")
    func dayPagerRecentersAfterSettling() async throws {
        let probe = ScheduleCalendarReaderProbe()
        let viewModel = makeViewModel(probe: probe)
        viewModel.start()
        await viewModel.waitForCurrentLoad()

        viewModel.updateDayViewport(
            try #require(ScheduleCalendarDateKey(canonicalValue: "2026-08-11"))
        )
        #expect(await probe.queries.count == 1)
        viewModel.settleDayViewport()
        await viewModel.waitForCurrentLoad()

        #expect(await probe.queries.count == 2)
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-11")
        #expect(ScheduleCalendarDateKey(
            date: try #require(viewModel.dayPageDates.first),
            calendar: support.calendar
        ).canonicalValue == "2026-08-09")
    }

    @Test("Month swipe viewport와 arrow는 같은 selected-month transition을 공유한다")
    func monthViewportAndArrowShareState() throws {
        let viewModel = makeViewModel(mode: .month)
        viewModel.updateMonthViewport(
            try #require(ScheduleCalendarDateKey(canonicalValue: "2026-09-01"))
        )
        #expect(viewModel.title == "2026년 9월")
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-09")
        viewModel.goPrevious()
        #expect(viewModel.title == "2026년 8월")
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-09")
        viewModel.goNext()
        #expect(viewModel.title == "2026년 9월")
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-09")
        viewModel.cancelLoading()
    }

    @Test("Month Aug 19 selection은 Sep-Oct-Nov 표시 이동에도 exact date를 유지한다")
    func monthPagingKeepsExactAugustSelection() throws {
        let august19 = try #require(
            support.calendar.date(from: DateComponents(year: 2026, month: 8, day: 19))
        )
        let viewModel = makeViewModel(initialDate: august19, mode: .month)

        for month in 9 ... 11 {
            viewModel.updateMonthViewport(
                try #require(ScheduleCalendarDateKey(
                    canonicalValue: String(format: "2026-%02d-01", month)
                ))
            )
            #expect(viewModel.title == "2026년 \(month)월")
            #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-19")
        }
        viewModel.cancelLoading()
    }

    @Test("Month pager는 scroll idle 뒤 outer buffer를 deterministic하게 재중심화한다")
    func monthPagerRecentersAfterSettling() async throws {
        let probe = ScheduleCalendarReaderProbe()
        let viewModel = makeViewModel(mode: .month, probe: probe)
        viewModel.start()
        await viewModel.waitForCurrentLoad()

        viewModel.updateMonthViewport(
            try #require(ScheduleCalendarDateKey(canonicalValue: "2026-10-01"))
        )
        #expect(await probe.queries.count == 1)
        viewModel.settleMonthViewport()
        await viewModel.waitForCurrentLoad()

        #expect(await probe.queries.count == 2)
        #expect(viewModel.selectedMonthKey.canonicalValue == "2026-10-01")
        #expect(ScheduleCalendarDateKey(
            date: try #require(viewModel.monthPageDates.first),
            calendar: support.calendar
        ).canonicalValue == "2026-08-01")
    }

    @Test("Month transition은 Dec-Jan과 leap-year February에서도 exact selection을 보존한다")
    func monthNavigationAcrossYearAndLeapBoundary() throws {
        let december31 = try #require(
            support.calendar.date(from: DateComponents(year: 2027, month: 12, day: 31))
        )
        let viewModel = makeViewModel(initialDate: december31, mode: .month)
        viewModel.goNext()
        #expect(viewModel.title == "2028년 1월")
        #expect(viewModel.selectedDateKey.canonicalValue == "2027-12-31")
        viewModel.goNext()
        #expect(viewModel.title == "2028년 2월")
        #expect(viewModel.selectedDateKey.canonicalValue == "2027-12-31")
        viewModel.goPrevious()
        #expect(viewModel.title == "2028년 1월")
        #expect(viewModel.selectedDateKey.canonicalValue == "2027-12-31")
        viewModel.cancelLoading()
    }

    @Test("빈 결과도 empty presentation으로 완료한다")
    func emptyState() async {
        let viewModel = makeViewModel()
        viewModel.start()
        await viewModel.waitForCurrentLoad()
        #expect(viewModel.presentation?.days.first?.isEmpty == true)
        #expect(!viewModel.isLoading)
        #expect(viewModel.errorMessage == nil)
    }

    @Test("민감 정보 없는 일반 오류와 retry 상태를 제공한다")
    func errorState() async {
        let source = ScheduleCalendarDataSource(
            fetchDay: { _ in throw FixtureFailure.failed },
            fetchWeek: { _ in throw FixtureFailure.failed }
        )
        let viewModel = ScheduleCalendarViewModel(
            dataSource: source,
            initialDate: support.now,
            calendar: support.calendar,
            now: { support.now }
        )
        viewModel.start()
        await viewModel.waitForCurrentLoad()
        #expect(viewModel.presentation == nil)
        #expect(viewModel.errorMessage == "시간표를 불러오지 못했어요. 다시 시도해 주세요.")
    }

    @Test("새 요청 뒤 늦은 stale response를 반영하지 않는다")
    func staleResponseProtection() async {
        let probe = ScheduleCalendarReaderProbe(delaysFirstResponse: true)
        let viewModel = makeViewModel(probe: probe)
        viewModel.start()
        viewModel.selectDate(support.date(day: 10))
        await viewModel.waitForCurrentLoad()
        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-10")
        #expect(viewModel.presentation?.days.first?.dateKey.canonicalValue == "2026-08-08")
        try? await Task.sleep(for: .milliseconds(150))
        #expect(viewModel.presentation?.days.first?.dateKey.canonicalValue == "2026-08-08")
    }

    @Test("빠른 Week viewport 이동의 stale response는 최신 rolling window를 덮지 않는다")
    func rapidWeekNavigationRejectsStaleResponse() async throws {
        let probe = ScheduleCalendarReaderProbe(delaysFirstResponse: true)
        let viewModel = makeViewModel(mode: .week, probe: probe)
        viewModel.start()
        viewModel.updateWeekViewport(
            try #require(ScheduleCalendarDateKey(canonicalValue: "2026-08-10"))
        )
        viewModel.updateWeekViewport(
            try #require(ScheduleCalendarDateKey(canonicalValue: "2026-08-17"))
        )
        viewModel.updateWeekViewport(
            try #require(ScheduleCalendarDateKey(canonicalValue: "2026-08-10"))
        )
        await viewModel.waitForCurrentLoad()
        try? await Task.sleep(for: .milliseconds(150))

        #expect(viewModel.selectedDateKey.canonicalValue == "2026-08-10")
        #expect(viewModel.presentation?.days.first?.dateKey.canonicalValue == "2026-08-03")
        #expect(viewModel.presentation?.days.last?.dateKey.canonicalValue == "2026-09-06")
        #expect(viewModel.presentation?.days.contains {
            $0.dateKey == viewModel.selectedDateKey
        } == true)
    }

    @Test("loading task를 취소하면 loading state를 끝낸다")
    func taskCancellation() async {
        let probe = ScheduleCalendarReaderProbe(delaysFirstResponse: true)
        let viewModel = makeViewModel(probe: probe)
        viewModel.start()
        #expect(viewModel.isLoading)
        viewModel.cancelLoading()
        #expect(!viewModel.isLoading)
        await viewModel.waitForCurrentLoad()
        #expect(viewModel.presentation == nil)
    }

    @Test("년은 보던 달의 해를 보여 주고, 한 해씩 넘기고, 누른 달을 월로 연다")
    func yearShowsPagesAndOpensAMonth() throws {
        let viewModel = makeViewModel(mode: .month)
        for _ in 0..<5 { viewModel.goNext() }
        viewModel.setMode(.year)
        #expect(viewModel.title == "2027년")
        viewModel.goPrevious()
        #expect(viewModel.title == "2026년")
        let march = try #require(
            support.calendar.date(from: DateComponents(year: 2026, month: 3, day: 1))
        )
        viewModel.selectYearMonth(march)
        #expect(viewModel.mode == .month)
        #expect(viewModel.title == "2026년 3월")
        viewModel.cancelLoading()
    }

    @Test("일에서 년으로 가면 보던 날의 해를 날짜만으로 보여 준다")
    func yearFromDayReadsNothing() async throws {
        let december31 = try #require(
            support.calendar.date(from: DateComponents(year: 2027, month: 12, day: 31))
        )
        let probe = ScheduleCalendarReaderProbe()
        let viewModel = makeViewModel(initialDate: december31, probe: probe)
        viewModel.setMode(.year)
        #expect(viewModel.title == "2027년")
        #expect(!viewModel.isLoading)
        #expect(await probe.queries.isEmpty)
    }

    @Test("년은 열두 달을 월요일부터 시작하는 주로 놓고 오늘을 표시한다")
    func yearLaysOutTwelveMonths() throws {
        let today = try #require(
            support.calendar.date(from: DateComponents(year: 2026, month: 11, day: 30))
        )
        let months = YearCalendarMonth.year(
            of: today,
            today: today,
            context: ScheduleCalendarContext(calendar: support.calendar)
        )
        #expect(months.map(\.number) == Array(1...12))
        // 1 January 2026 is a Thursday. February starts on a Sunday and fills five weeks.
        #expect(months[0].weeks.first == [nil, nil, nil, 1, 2, 3, 4])
        #expect(months[1].weeks.count == 5)
        #expect(months[10].weeks.last == [30, nil, nil, nil, nil, nil, nil])
        let todays: [Int?] = Array(repeating: nil, count: 10) + [30, nil]
        #expect(months.map(\.todayDay) == todays)
    }

    private func makeViewModel(
        initialDate: Date? = nil,
        mode: ScheduleCalendarMode = .day,
        probe: ScheduleCalendarReaderProbe? = nil
    ) -> ScheduleCalendarViewModel {
        let probe = probe ?? ScheduleCalendarReaderProbe()
        return ScheduleCalendarViewModel(
            dataSource: ScheduleCalendarDataSource(
                fetchDay: { query in try await probe.fetch(query) },
                fetchWeek: { query in try await probe.fetch(query) }
            ),
            initialDate: initialDate ?? support.now,
            initialMode: mode,
            calendar: support.calendar,
            now: { support.now }
        )
    }
}

private actor ScheduleCalendarReaderProbe {
    private(set) var queries: [ScheduleQuery] = []
    private let delaysFirstResponse: Bool

    init(delaysFirstResponse: Bool = false) {
        self.delaysFirstResponse = delaysFirstResponse
    }

    func fetch(_ query: ScheduleQuery) async throws -> ScheduleWindowSnapshot {
        queries.append(query)
        if delaysFirstResponse, queries.count == 1 {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return ScheduleWindowSnapshot(
            rangeStart: query.start,
            rangeEnd: query.end,
            timedBlocks: [],
            allDayBlocks: [],
            planningBlocks: [],
            executionOverlays: []
        )
    }
}

private enum FixtureFailure: Error {
    case failed
}
