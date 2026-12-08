import Foundation
import SwiftUI
import Testing
@testable import Marune

struct ScheduleCalendarDateAndProjectionTests {
    private let support = ScheduleCalendarTestSupport.self

    @Test("날짜 키는 canonical value를 왕복한다")
    func dateKeyRoundTrip() {
        let key = ScheduleCalendarDateKey(date: support.date(day: 9), calendar: support.calendar)
        #expect(key.canonicalValue == "2026-08-09")
        #expect(ScheduleCalendarDateKey(canonicalValue: key.canonicalValue) == key)
    }

    @Test("날짜 키는 잘못된 달력을 거부한다")
    func dateKeyRejectsInvalidDate() {
        #expect(ScheduleCalendarDateKey(canonicalValue: "2026-02-30") == nil)
    }

    @Test("날짜 키는 형식 오류를 거부한다")
    func dateKeyRejectsInvalidFormat() {
        #expect(ScheduleCalendarDateKey(canonicalValue: "2026/08/09") == nil)
    }

    @Test("날짜 키 정렬은 연월일 순서다")
    func dateKeyOrdering() {
        let values = ["2027-01-01", "2026-08-10", "2026-08-09"]
            .compactMap(ScheduleCalendarDateKey.init(canonicalValue:))
            .sorted()
        #expect(values.map(\.canonicalValue) == ["2026-08-09", "2026-08-10", "2027-01-01"])
    }

    @Test("Day interval은 선택 날짜 하루다")
    func dayInterval() {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let interval = context.dayInterval(containing: support.date(day: 9, hour: 18))
        #expect(interval.start == support.date(day: 9))
        #expect(interval.end == support.date(day: 10))
    }

    @Test("Week interval은 locale과 무관하게 Monday부터 시작한다")
    func weekIntervalAlwaysStartsMonday() throws {
        let calendar = calendar(timeZone: "Asia/Seoul", firstWeekday: 1)
        let context = ScheduleCalendarContext(calendar: calendar)

        for input in [
            date(2026, 8, 3, calendar: calendar),
            date(2026, 8, 4, calendar: calendar),
            date(2026, 8, 9, calendar: calendar),
        ] {
            let interval = context.weekInterval(containing: try #require(input))
            #expect(ScheduleCalendarDateKey(date: interval.start, calendar: calendar).canonicalValue == "2026-08-03")
            #expect(ScheduleCalendarDateKey(date: interval.end, calendar: calendar).canonicalValue == "2026-08-10")
        }

        #expect(calendar.firstWeekday == 1)
    }

    @Test("Week header 날짜는 Monday부터 Sunday 순서다")
    func weekHeaderDatesAreMondayThroughSunday() throws {
        let calendar = calendar(timeZone: "Asia/Seoul", firstWeekday: 1)
        let context = ScheduleCalendarContext(calendar: calendar)
        let sunday = try #require(date(2026, 8, 9, calendar: calendar))
        let dates = context.dates(in: context.weekInterval(containing: sunday))

        #expect(dates.map { calendar.component(.weekday, from: $0) } == [2, 3, 4, 5, 6, 7, 1])
        #expect(dates.map { ScheduleCalendarDateKey(date: $0, calendar: calendar).canonicalValue } == [
            "2026-08-03", "2026-08-04", "2026-08-05", "2026-08-06",
            "2026-08-07", "2026-08-08", "2026-08-09",
        ])
    }

    @Test("Monday-first week은 month boundary를 넘는다")
    func weekCrossesMonthBoundary() throws {
        let calendar = calendar(timeZone: "Asia/Seoul")
        let context = ScheduleCalendarContext(calendar: calendar)
        let monday = try #require(date(2026, 8, 31, calendar: calendar))
        let interval = context.weekInterval(containing: monday)
        let keys = context.dates(in: interval).map {
            ScheduleCalendarDateKey(date: $0, calendar: calendar).canonicalValue
        }

        #expect(keys == [
            "2026-08-31", "2026-09-01", "2026-09-02", "2026-09-03",
            "2026-09-04", "2026-09-05", "2026-09-06",
        ])
    }

    @Test("Monday-first week은 year boundary를 넘는다")
    func weekCrossesYearBoundary() throws {
        let calendar = calendar(timeZone: "Asia/Seoul")
        let context = ScheduleCalendarContext(calendar: calendar)
        let monday = try #require(date(2025, 12, 29, calendar: calendar))
        let interval = context.weekInterval(containing: monday)
        let keys = context.dates(in: interval).map {
            ScheduleCalendarDateKey(date: $0, calendar: calendar).canonicalValue
        }

        #expect(keys == [
            "2025-12-29", "2025-12-30", "2025-12-31", "2026-01-01",
            "2026-01-02", "2026-01-03", "2026-01-04",
        ])
    }

    @Test("4-row month grid는 Monday부터 다음 Monday까지다")
    func fourRowMonthGrid() throws {
        let calendar = calendar(timeZone: "Asia/Seoul", firstWeekday: 1)
        let context = ScheduleCalendarContext(calendar: calendar)
        let february = try #require(date(2021, 2, 14, calendar: calendar))
        let interval = context.monthGridInterval(containing: february)
        #expect(dateKey(interval.start, calendar: calendar) == "2021-02-01")
        #expect(dateKey(interval.end, calendar: calendar) == "2021-03-01")
        #expect(context.dates(in: interval).count == 28)
    }

    @Test("5-row month grid는 정확히 35개 date cell을 만든다")
    func fiveRowMonthGrid() throws {
        let calendar = calendar(timeZone: "Asia/Seoul")
        let context = ScheduleCalendarContext(calendar: calendar)
        let november = try #require(date(2021, 11, 15, calendar: calendar))
        let interval = context.monthGridInterval(containing: november)
        #expect(dateKey(interval.start, calendar: calendar) == "2021-11-01")
        #expect(dateKey(interval.end, calendar: calendar) == "2021-12-06")
        #expect(context.dates(in: interval).count == 35)
    }

    @Test("6-row month grid는 인접 월을 포함한 42개 cell이다")
    func sixRowMonthGrid() throws {
        let calendar = calendar(timeZone: "Asia/Seoul")
        let context = ScheduleCalendarContext(calendar: calendar)
        let august = try #require(date(2026, 8, 9, calendar: calendar))
        let interval = context.monthGridInterval(containing: august)
        #expect(dateKey(interval.start, calendar: calendar) == "2026-07-27")
        #expect(dateKey(interval.end, calendar: calendar) == "2026-09-07")
        #expect(context.dates(in: interval).count == 42)
    }

    @Test("Sunday 시작 month도 이전 Monday에서 시작한다")
    func sundayStartingMonth() throws {
        let calendar = calendar(timeZone: "Asia/Seoul", firstWeekday: 1)
        let context = ScheduleCalendarContext(calendar: calendar)
        let may = try #require(date(2022, 5, 1, calendar: calendar))
        let interval = context.monthGridInterval(containing: may)
        #expect(dateKey(interval.start, calendar: calendar) == "2022-04-25")
        #expect(calendar.component(.weekday, from: interval.start) == 2)
    }

    @Test("Monday 시작 month는 같은 날 grid가 시작한다")
    func mondayStartingMonth() throws {
        let calendar = calendar(timeZone: "Asia/Seoul", firstWeekday: 1)
        let context = ScheduleCalendarContext(calendar: calendar)
        let may = try #require(date(2023, 5, 1, calendar: calendar))
        #expect(dateKey(context.monthGridInterval(containing: may).start, calendar: calendar) == "2023-05-01")
    }

    @Test("윤년 2월은 February 29를 포함한다")
    func leapFebruaryGrid() throws {
        let calendar = calendar(timeZone: "Asia/Seoul")
        let context = ScheduleCalendarContext(calendar: calendar)
        let february = try #require(date(2024, 2, 29, calendar: calendar))
        let keys = context.dates(in: context.monthGridInterval(containing: february)).map {
            dateKey($0, calendar: calendar)
        }
        #expect(keys.contains("2024-02-29"))
        #expect(keys.first == "2024-01-29")
        #expect(keys.last == "2024-03-03")
    }

    @Test("Month grid는 year boundary 인접 날짜를 보존한다")
    func monthGridCrossesYearBoundary() throws {
        let calendar = calendar(timeZone: "Asia/Seoul")
        let context = ScheduleCalendarContext(calendar: calendar)
        let january = try #require(date(2027, 1, 15, calendar: calendar))
        let interval = context.monthGridInterval(containing: january)
        #expect(dateKey(interval.start, calendar: calendar) == "2026-12-28")
        #expect(dateKey(interval.end, calendar: calendar) == "2027-02-01")
    }

    @Test("New York spring DST month는 local date 42개를 잃지 않는다")
    func monthGridHandlesSpringDST() throws {
        let calendar = calendar(timeZone: "America/New_York", firstWeekday: 1)
        let context = ScheduleCalendarContext(calendar: calendar)
        let march = try #require(date(2026, 3, 8, calendar: calendar))
        let interval = context.monthGridInterval(containing: march)
        #expect(dateKey(interval.start, calendar: calendar) == "2026-02-23")
        #expect(dateKey(interval.end, calendar: calendar) == "2026-04-06")
        #expect(context.dates(in: interval).count == 42)
        #expect(interval.duration == (42 * 24 - 1) * 60 * 60)
    }

    @Test("Month 제목은 주입 Calendar timezone의 연월을 사용한다")
    func koreanMonthTitle() throws {
        let calendar = calendar(timeZone: "Asia/Seoul")
        let value = try #require(date(2026, 8, 9, calendar: calendar))
        #expect(ScheduleCalendarPresentationText.monthTitle(value, calendar: calendar) == "2026년 8월")
    }

    @Test("New York DST 시작 week은 calendar Monday range다")
    func weekHandlesNewYorkSpringDST() throws {
        let calendar = calendar(timeZone: "America/New_York", firstWeekday: 1)
        let context = ScheduleCalendarContext(calendar: calendar)
        let sunday = try #require(date(2026, 3, 8, calendar: calendar))
        let interval = context.weekInterval(containing: sunday)

        #expect(ScheduleCalendarDateKey(date: interval.start, calendar: calendar).canonicalValue == "2026-03-02")
        #expect(ScheduleCalendarDateKey(date: interval.end, calendar: calendar).canonicalValue == "2026-03-09")
        #expect(interval.duration == 167 * 60 * 60)
    }

    @Test("New York DST 종료 week은 calendar Monday range다")
    func weekHandlesNewYorkFallDST() throws {
        let calendar = calendar(timeZone: "America/New_York", firstWeekday: 1)
        let context = ScheduleCalendarContext(calendar: calendar)
        let sunday = try #require(date(2026, 11, 1, calendar: calendar))
        let interval = context.weekInterval(containing: sunday)

        #expect(ScheduleCalendarDateKey(date: interval.start, calendar: calendar).canonicalValue == "2026-10-26")
        #expect(ScheduleCalendarDateKey(date: interval.end, calendar: calendar).canonicalValue == "2026-11-02")
        #expect(interval.duration == 169 * 60 * 60)
    }

    @Test("rolling Week window는 Monday-first 5주 bounded range다")
    func rollingWeekWindowUsesFiveMondayFirstWeeks() throws {
        let calendar = calendar(timeZone: "Asia/Seoul", firstWeekday: 1)
        let context = ScheduleCalendarContext(calendar: calendar)
        let selected = try #require(date(2026, 8, 9, calendar: calendar))
        let interval = context.rollingWeekInterval(containing: selected)

        #expect(dateKey(interval.start, calendar: calendar) == "2026-07-20")
        #expect(dateKey(interval.end, calendar: calendar) == "2026-08-24")
        #expect(context.dates(in: interval).count == 35)
        #expect(calendar.component(.weekday, from: interval.start) == 2)
    }

    @Test("rolling Week window는 month와 year boundary에서도 연속 날짜를 보존한다")
    func rollingWeekWindowCrossesMonthAndYear() throws {
        let calendar = calendar(timeZone: "Asia/Seoul")
        let context = ScheduleCalendarContext(calendar: calendar)
        let selected = try #require(date(2026, 1, 1, calendar: calendar))
        let keys = context.dates(in: context.rollingWeekInterval(containing: selected)).map {
            dateKey($0, calendar: calendar)
        }

        #expect(keys.count == 35)
        #expect(keys.first == "2025-12-15")
        #expect(keys.last == "2026-01-18")
        #expect(Set(keys).count == 35)
    }

    @Test("New York DST 시작 rolling Week은 local date 35개를 잃지 않는다")
    func rollingWeekWindowHandlesSpringDST() throws {
        let calendar = calendar(timeZone: "America/New_York", firstWeekday: 1)
        let context = ScheduleCalendarContext(calendar: calendar)
        let selected = try #require(date(2026, 3, 8, calendar: calendar))
        let interval = context.rollingWeekInterval(containing: selected)

        #expect(context.dates(in: interval).count == 35)
        #expect(interval.duration == (35 * 24 - 1) * 60 * 60)
    }

    @Test("New York DST 종료 rolling Week은 local date 35개를 잃지 않는다")
    func rollingWeekWindowHandlesFallDST() throws {
        let calendar = calendar(timeZone: "America/New_York", firstWeekday: 1)
        let context = ScheduleCalendarContext(calendar: calendar)
        let selected = try #require(date(2026, 11, 1, calendar: calendar))
        let interval = context.rollingWeekInterval(containing: selected)

        #expect(context.dates(in: interval).count == 35)
        #expect(interval.duration == (35 * 24 + 1) * 60 * 60)
    }

    @Test("Monday-first helper는 Day interval semantics를 바꾸지 않는다")
    func mondayWeekDoesNotChangeDaySemantics() throws {
        let calendar = calendar(timeZone: "America/New_York", firstWeekday: 1)
        let context = ScheduleCalendarContext(calendar: calendar)
        let dstSunday = try #require(date(2026, 3, 8, calendar: calendar))
        let interval = context.dayInterval(containing: dstSunday)

        #expect(ScheduleCalendarDateKey(date: interval.start, calendar: calendar).canonicalValue == "2026-03-08")
        #expect(ScheduleCalendarDateKey(date: interval.end, calendar: calendar).canonicalValue == "2026-03-09")
        #expect(interval.duration == 23 * 60 * 60)
    }

    @Test("today 판정은 주입한 Calendar를 따른다")
    func todayMatching() {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        #expect(context.isToday(support.date(day: 9), now: support.now))
        #expect(!context.isToday(support.date(day: 10), now: support.now))
    }

    @Test("Day 제목은 한국어 날짜를 제공한다")
    func koreanDateTitle() {
        #expect(
            ScheduleCalendarPresentationText.dateTitle(
                support.date(day: 9),
                calendar: support.calendar
            ) == "2026년 8월 9일"
        )
    }

    @Test("all-day와 timed 일정은 분리된다")
    func separatesAllDayAndTimed() {
        let timed = support.block(suffix: 21)
        let allDay = support.block(
            suffix: 22,
            isAllDay: true,
            allDayStart: "2026-08-09",
            allDayEnd: "2026-08-10"
        )
        let day = support.presentation(timed: [timed], allDay: [allDay]).days[0]
        #expect(day.timedBlocks.map(\.id) == [timed.id])
        #expect(day.allDayBlocks.map(\.id) == [allDay.id])
    }

    @Test("Month day summary는 date-semantic 일정만 센다")
    func monthSummaryCountsDateSemanticOnly() {
        let allDay = [41, 42].map {
            support.block(
                suffix: $0,
                isAllDay: true,
                allDayStart: "2026-08-09",
                allDayEnd: "2026-08-10"
            )
        }
        let timed = [43, 44].map { support.block(suffix: $0) }
        let day = support.presentation(timed: timed, allDay: allDay).days[0]
        let summary = ScheduleMonthDaySummary(day: day)
        #expect(summary.totalCount == 2)
        #expect(summary.dateSemanticCount == 2)
        #expect(day.timedBlocks.map(\.id) == timed.map(\.id))
    }

    @Test("Month day summary 개수는 timed 일정을 제외한 date-semantic 수만 센다")
    func monthSummaryCountExcludesTimed() {
        let allDay = (0 ..< 3).map {
            support.block(
                suffix: 4_100 + $0,
                isAllDay: true,
                allDayStart: "2026-08-09",
                allDayEnd: "2026-08-10"
            )
        }
        let timed = (0 ..< 12).map { support.block(suffix: 4_200 + $0) }
        let summary = ScheduleMonthDaySummary(
            day: support.presentation(timed: timed, allDay: allDay).days[0]
        )

        #expect(summary.totalCount == 3)
    }

    @Test("빈 Month day summary의 개수는 0이다")
    func emptyMonthSummary() {
        let summary = ScheduleMonthDaySummary(day: support.presentation().days[0])
        #expect(summary.totalCount == 0)
    }

    @Test("timed-only Month day의 date-semantic 개수는 0이다")
    func fiftyEventMonthSummary() {
        let blocks = (0 ..< 50).map { support.block(suffix: 5_000 + $0) }
        let summary = ScheduleMonthDaySummary(
            day: support.presentation(timed: blocks).days[0]
        )
        #expect(summary.totalCount == 0)
    }

    @Test("Week top lane과 Month는 같은 date-semantic predicate를 공유한다")
    func weekMonthDateSemanticParity() {
        let timed = support.block(suffix: 5_100)
        let dateSemantic = support.block(
            suffix: 5_101,
            isAllDay: true,
            allDayStart: "2026-08-09",
            allDayEnd: "2026-08-10"
        )
        let day = support.presentation(timed: [timed], allDay: [dateSemantic]).days[0]
        let month = ScheduleMonthDaySummary(day: day)

        #expect(ScheduleDateSemanticClassifier.isDateSemantic(dateSemantic))
        #expect(!ScheduleDateSemanticClassifier.isDateSemantic(timed))
        #expect(month.totalCount == day.allDayBlocks.count)
    }

    @Test("인접 월의 multi-day date event도 canonical date 범위로 표시된다")
    func adjacentMonthDateSemanticEvent() throws {
        let event = support.block(
            suffix: 5_102,
            day: 1,
            isAllDay: true,
            allDayStart: "2026-07-31",
            allDayEnd: "2026-08-02"
        )
        let july31 = try #require(
            support.calendar.date(from: DateComponents(year: 2026, month: 7, day: 31))
        )
        let august1 = support.date(day: 1)
        let result = support.presentation(allDay: [event], dates: [july31, august1])

        #expect(result.days.map { ScheduleMonthDaySummary(day: $0).totalCount } == [1, 1])
    }

    @Test("cancelled와 superseded date-semantic 일정은 Month에서 제외된다")
    func inactiveDateSemanticEventsAreExcluded() {
        let cancelled = support.block(
            suffix: 5_103,
            isAllDay: true,
            allDayStart: "2026-08-09",
            allDayEnd: "2026-08-10",
            planState: .cancelled
        )
        let superseded = support.block(
            suffix: 5_104,
            isAllDay: true,
            allDayStart: "2026-08-09",
            allDayEnd: "2026-08-10",
            planState: .superseded
        )
        let day = support.presentation(allDay: [cancelled, superseded]).days[0]

        #expect(day.allDayBlocks.isEmpty)
        #expect(ScheduleMonthDaySummary(day: day).totalCount == 0)
    }

    @Test("timed 일정은 시작 종료 UUID로 안정 정렬된다")
    func timedOrdering() {
        let late = support.block(suffix: 25, hour: 11)
        let tiedHigh = support.block(suffix: 24, hour: 9)
        let tiedLow = support.block(suffix: 23, hour: 9)
        let ids = support.presentation(timed: [late, tiedHigh, tiedLow]).days[0].timedBlocks.map(\.id)
        #expect(ids == [tiedLow.id, tiedHigh.id, late.id])
    }

    @Test("cancelled 일정은 projection에서 제외된다")
    func cancelledExcluded() {
        let cancelled = support.block(suffix: 26, planState: .cancelled)
        #expect(support.presentation(timed: [cancelled]).days[0].isEmpty)
    }

    @Test("superseded 일정은 projection에서 제외된다")
    func supersededExcluded() {
        let superseded = support.block(suffix: 27, planState: .superseded)
        #expect(support.presentation(timed: [superseded]).days[0].isEmpty)
    }

    @Test("midnight crossing 일정은 양쪽 날짜에 표시된다")
    func midnightCrossing() {
        let block = support.block(suffix: 28, hour: 23, minute: 30, duration: 90)
        let result = support.presentation(
            timed: [block],
            dates: [support.date(day: 9), support.date(day: 10)]
        )
        #expect(result.days[0].timedBlocks.map(\.id) == [block.id])
        #expect(result.days[1].timedBlocks.map(\.id) == [block.id])
    }

    @Test("all-day 종료 키는 half-open이다")
    func allDayEndIsExclusive() {
        let block = support.block(
            suffix: 29,
            isAllDay: true,
            allDayStart: "2026-08-09",
            allDayEnd: "2026-08-11"
        )
        let result = support.presentation(
            allDay: [block],
            dates: [support.date(day: 9), support.date(day: 10), support.date(day: 11)]
        )
        #expect(result.days.map { $0.allDayBlocks.count } == [1, 1, 0])
    }

    @Test("canonical key가 없으면 all-day가 시간 overlap을 사용한다")
    func allDayFallbackOverlap() {
        let block = support.block(suffix: 30, isAllDay: true)
        #expect(support.presentation(allDay: [block]).days[0].allDayBlocks.count == 1)
    }

    @Test("execution 없음 상태를 표시한다")
    func executionNone() {
        let item = support.presentation(timed: [support.block(suffix: 31)]).days[0].timedBlocks[0]
        #expect(item.executionStatus == .none)
    }

    @Test("execution 진행 중 상태를 표시한다")
    func executionInProgress() {
        expectExecution(.inProgress, expected: .inProgress, suffix: 32)
    }

    @Test("execution 완료 상태를 표시한다")
    func executionCompleted() {
        expectExecution(.completed, expected: .completed, suffix: 33)
    }

    @Test("execution 부분 완료 상태를 표시한다")
    func executionPartial() {
        expectExecution(.partial, expected: .partial, suffix: 34)
    }

    @Test("execution 미수행 상태를 표시한다")
    func executionNotDone() {
        expectExecution(.notDone, expected: .notDone, suffix: 35)
    }

    @Test("Apple import는 Apple origin이다")
    func appleOrigin() {
        let block = support.block(
            suffix: 36,
            kind: .appleFixed,
            approvalSource: .calendarImport
        )
        let item = support.presentation(timed: [block]).days[0].timedBlocks[0]
        #expect(item.origin == .apple)
    }

    @Test("Routine 종류는 routine origin이다")
    func routineOrigin() {
        let block = support.block(suffix: 37, kind: .routineOccurrence)
        #expect(support.presentation(timed: [block]).days[0].timedBlocks[0].origin == .routine)
    }

    @Test("Project 종류는 project origin이다")
    func projectOrigin() {
        let block = support.block(suffix: 38, kind: .projectStepWork)
        #expect(support.presentation(timed: [block]).days[0].timedBlocks[0].origin == .project)
    }

    @Test("접근성 label은 시간 출처 실행 상태를 함께 제공한다")
    func blockAccessibilityLabel() {
        let block = support.block(suffix: 39, title: "접근성 일정")
        let item = support.presentation(timed: [block]).days[0].timedBlocks[0]
        let label = ScheduleCalendarPresentationText.accessibilityLabel(item, calendar: support.calendar)
        #expect(label.contains("접근성 일정"))
        #expect(label.contains("09:00–10:00"))
        #expect(label.contains("기록 없음"))
    }

    private func expectExecution(
        _ state: ExecutionState,
        expected: ScheduleCalendarExecutionStatus,
        suffix: Int
    ) {
        let block = support.block(suffix: suffix)
        let overlay = support.execution(block: block, state: state)
        let item = support.presentation(timed: [block], executions: [overlay]).days[0].timedBlocks[0]
        #expect(item.executionStatus == expected)
    }

    private func calendar(timeZone identifier: String, firstWeekday: Int = 2) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = TimeZone(identifier: identifier)!
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        calendar: Calendar
    ) -> Date? {
        calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    private func dateKey(_ date: Date, calendar: Calendar) -> String {
        ScheduleCalendarDateKey(date: date, calendar: calendar).canonicalValue
    }
}

struct ScheduleCalendarBlockCategoryTests {
    private let support = ScheduleCalendarTestSupport.self

    @Test("생활의 틀 종류는 모두 lifeFrame이다", arguments: [
        ScheduledBlockKind.sleep, .meal, .transit, .lifeMaintenance, .recovery, .intentionalBuffer,
    ])
    func lifeKindsAreLifeFrame(_ kind: ScheduledBlockKind) {
        #expect(categoryOf(support.block(suffix: 9_100, kind: kind)) == .lifeFrame)
    }

    @Test("Apple 고정 일정은 external이다")
    func appleFixedIsExternal() {
        let imported = support.block(suffix: 9_110, kind: .appleFixed, approvalSource: .calendarImport)
        let kindOnly = support.block(suffix: 9_111, kind: .appleFixed)
        #expect(categoryOf(imported) == .external)
        #expect(categoryOf(kindOnly) == .external)
    }

    @Test("캘린더 가져오기는 종류와 관계없이 external이 우선한다", arguments: [
        ScheduledBlockKind.maruneFixed, .routineOccurrence, .projectStepWork, .flexibleWork, .sleep,
    ])
    func calendarImportWinsOverKind(_ kind: ScheduledBlockKind) {
        let block = support.block(suffix: 9_120, kind: kind, approvalSource: .calendarImport)
        #expect(categoryOf(block) == .external)
    }

    /// 2026-12-01: a 메모 is Marune's own. One imported before reads 메모 too, where it read Apple 일정.
    @Test("메모는 종류와 관계없이 memo다: Marune의 메모도, 전에 가져온 메모도")
    func memoIsMemoWhateverItsKind() {
        let memo: (Int, ScheduledBlockKind, ScheduleApprovalSource) -> ScheduleBlockSnapshot = {
            support.block(
                suffix: $0, title: "엄마 생신", hour: 0, duration: 1_440, kind: $1, approvalSource: $2,
                isAllDay: true, allDayStart: "2026-08-09", allDayEnd: "2026-08-10"
            )
        }
        let marune = memo(9_190, .maruneFixed, .directUser)
        let imported = memo(9_191, .appleFixed, .calendarImport)
        #expect(marune.isMaruneMemo)
        #expect(!imported.isMaruneMemo)
        for block in [marune, imported] {
            let item = ScheduleCalendarBlockPresentation(block: block, execution: nil)
            #expect(item.category == .memo)
            // The detail's header reads the category's label as the kind.
            #expect(item.category.label == "메모")
            #expect(item.category.timelineSystemImage == "note.text")
            // VoiceOver says 메모 once, with its date.
            #expect(
                ScheduleCalendarPresentationText.accessibilityLabel(item, calendar: support.calendar)
                    == "엄마 생신, 메모, 8월 9일, 유동, 기록 없음"
            )
        }
        // A block with a time keeps its kind.
        #expect(categoryOf(support.block(suffix: 9_192, kind: .appleFixed, approvalSource: .calendarImport)) == .external)
        #expect(categoryOf(support.block(suffix: 9_193, kind: .maruneFixed)) == .fixedEvent)
    }

    @Test("Marune 고정 일정은 fixedEvent다", arguments: [
        ScheduleApprovalSource.directUser, .planningProposal,
    ])
    func maruneFixedIsFixedEvent(_ source: ScheduleApprovalSource) {
        let block = support.block(suffix: 9_130, kind: .maruneFixed, approvalSource: source)
        #expect(categoryOf(block) == .fixedEvent)
    }

    @Test("직접 추가한 프로젝트 단계 블록은 프로젝트 ID가 있어도 fixedEvent다")
    func directUserProjectStepWorkIsFixedEvent() {
        let withoutProject = support.block(suffix: 9_140, kind: .projectStepWork)
        let withProject = projectBlock(
            suffix: 9_141,
            kind: .projectStepWork,
            approvalSource: .directUser
        )
        #expect(categoryOf(withoutProject) == .fixedEvent)
        #expect(categoryOf(withProject) == .fixedEvent)
    }

    @Test("직접 추가한 유동 작업은 fixedEvent가 아니라 독립 할 일이다")
    func directUserFlexibleWorkIsNotFixedEvent() {
        #expect(categoryOf(support.block(suffix: 9_150, kind: .flexibleWork)) == .standaloneTask)
    }

    @Test("Routine은 직접 추가여도 routine이다", arguments: [
        ScheduleApprovalSource.directUser, .planningProposal,
    ])
    func routineStaysRoutine(_ source: ScheduleApprovalSource) {
        let block = support.block(suffix: 9_160, kind: .routineOccurrence, approvalSource: source)
        #expect(categoryOf(block) == .routine)
    }

    @Test("계획 제안으로 확정된 프로젝트 작업은 projectTask다", arguments: [
        ScheduledBlockKind.projectStepWork, .flexibleWork,
    ])
    func plannedProjectWorkIsProjectTask(_ kind: ScheduledBlockKind) {
        let block = projectBlock(suffix: 9_170, kind: kind, approvalSource: .planningProposal)
        #expect(categoryOf(block) == .projectTask)
    }

    @Test("프로젝트가 없는 계획 작업은 standaloneTask다", arguments: [
        ScheduledBlockKind.projectStepWork, .flexibleWork,
    ])
    func plannedWorkWithoutProjectIsStandaloneTask(_ kind: ScheduledBlockKind) {
        let noDetail = support.block(suffix: 9_180, kind: kind, approvalSource: .planningProposal)
        #expect(categoryOf(noDetail) == .standaloneTask)
        #expect(categoryOf(standaloneWorkBlock(suffix: 9_181, kind: kind)) == .standaloneTask)
    }

    @Test("범주 이름과 아이콘은 정해진 값이다")
    func labelsAndIcons() {
        let expected: [(ScheduleCalendarBlockCategory, label: String, icon: String?)] = [
            (.lifeFrame, "보호 일정", nil),
            (.fixedEvent, "일정", "pin"),
            (.external, "Apple 일정", "calendar"),
            (.memo, "메모", "note.text"),
            (.routine, "루틴", "arrow.triangle.2.circlepath"),
            (.projectTask, "프로젝트 할 일", nil),
            (.standaloneTask, "할 일", nil),
        ]
        #expect(expected.count == ScheduleCalendarBlockCategory.allCases.count)
        for (category, label, icon) in expected {
            #expect(category.label == label)
            #expect(category.systemImage == icon)
        }
    }

    @Test("접근성 label은 한국어 범주 이름을 포함한다", arguments: ScheduleCalendarBlockCategory.allCases)
    func accessibilityLabelNamesTheCategory(_ category: ScheduleCalendarBlockCategory) {
        let item = ScheduleCalendarBlockPresentation(
            block: representativeBlock(for: category),
            execution: nil
        )
        #expect(item.category == category)
        let label = ScheduleCalendarPresentationText.accessibilityLabel(
            item,
            calendar: support.calendar
        )
        #expect(label.contains(category.label))
    }

    @Test("일정 블록과 카드는 색 있는 왼쪽 가장자리 줄을 그리지 않는다", arguments: [
        "Marune/Features/CoreExperience/MarunePlanView.swift",
        "Marune/Features/CoreExperience/MaruneNowView.swift",
        "Marune/Features/ScheduleCalendar/Shared/ScheduleBlockCard.swift",
        // Plan's blocks are drawn in the calendar's Day and Week views since 2026-11-20.
        "Marune/Features/ScheduleCalendar/Day/DayTimelineView.swift",
        "Marune/Features/ScheduleCalendar/Week/WeekCalendarView.swift",
    ])
    func blocksDrawNoEdgeStripe(_ path: String) throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent(path),
            encoding: .utf8
        )
        #expect(!source.contains(".overlay(alignment: .leading)"))
    }

    /// 2026-11-20: hue says which 카테고리; fill strength, border, and icon say what kind. Without a
    /// 카테고리 color the kinds keep their earlier look, and Apple events never take one. The bundle's
    /// dots draw the same style, so the earlier per-kind mark colors are gone.
    @Test("블록과 띠는 종류로 세기·테두리·아이콘을, 카테고리로 색을 고른다")
    func blockStyleTakesStrengthFromTheKindAndHueFromTheCategory() {
        let none: [(ScheduleCalendarBlockCategory, ScheduleBlockStyle.Hue, Double, Bool)] = [
            (.projectTask, .indigo, 0.80, false),
            (.routine, .indigo, 0.52, false),
            (.standaloneTask, .indigo, 0.30, false),
            (.fixedEvent, .slate, 0.30, true),
            (.external, .slate, 0.16, true),
            (.memo, .slate, 0.16, true),
            (.lifeFrame, .slate, 0.18, false),
        ]
        for (category, hue, opacity, border) in none {
            #expect(ScheduleBlockStyle.of(category, color: nil)
                == ScheduleBlockStyle(hue: hue, fillOpacity: opacity, hasBorder: border), "\(category)")
        }
        // Any stored color, a preset or one picked (2026-11-21).
        for color in [LifeAreaColor.presets[2], LifeAreaColor(red: 0xF4, green: 0xD3, blue: 0x5E)] {
            let colored: [(ScheduleCalendarBlockCategory, ScheduleBlockStyle.Hue, Double, Bool)] = [
                (.projectTask, .category(color), 0.80, false),
                (.routine, .category(color), 0.52, false),
                (.standaloneTask, .category(color), 0.30, false),
                (.fixedEvent, .category(color), 0.30, true),
                (.external, .slate, 0.16, true),
                // A 메모 in a 카테고리 takes its color (박건, 2026-12-01).
                (.memo, .category(color), 0.30, true),
                (.lifeFrame, .category(color), 0.18, false),
            ]
            for (category, hue, opacity, border) in colored {
                #expect(ScheduleBlockStyle.of(category, color: color)
                    == ScheduleBlockStyle(hue: hue, fillOpacity: opacity, hasBorder: border), "\(category)")
            }
        }
        // 보호 일정 stay quieter than any planned work.
        #expect(MaruneCategoryPalette.protectedFill < MaruneCategoryPalette.taskFill)
    }

    @Test("블록과 보호 일정 띠는 자기 카테고리의 색을 받고, 모르는 카테고리는 무채색이다")
    func blocksAndBandsTakeTheirCategoryColor() {
        let music = UUID()
        let study = UUID()
        let gone = UUID()
        let colored = ScheduleCalendarFixture.withLifeArea(support.block(suffix: 9_301, kind: .flexibleWork), id: music, name: "음악")
        let unknown = ScheduleCalendarFixture.withLifeArea(support.block(suffix: 9_302, kind: .routineOccurrence, approvalSource: .planningProposal), id: gone, name: "옛 카테고리")
        let neutral = support.block(suffix: 9_303, kind: .sleep)
        let band = ScheduleCalendarRecurringItem(
            patternID: UUID(), title: "수업",
            interval: DateInterval(start: support.date(day: 9, hour: 13), end: support.date(day: 9, hour: 14)),
            lifeAreaID: study
        )
        let plainBand = ScheduleCalendarRecurringItem(
            patternID: UUID(), title: "저녁",
            interval: DateInterval(start: support.date(day: 9, hour: 19), end: support.date(day: 9, hour: 20))
        )
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let day = ScheduleCalendarProjectionBuilder(context: context).makePresentation(
            snapshot: support.window(start: support.date(day: 8), end: support.date(day: 16), timed: [colored, unknown, neutral]),
            dates: [support.date(day: 9)],
            recurringItems: [band, plainBand],
            categoryColors: [study: LifeAreaColor.presets[0], music: LifeAreaColor.presets[1]]
        ).days[0]
        func color(_ block: ScheduleBlockSnapshot) -> LifeAreaColor? {
            day.timedBlocks.first { $0.id == block.id }?.categoryColor
        }
        #expect(color(colored) == LifeAreaColor.presets[1])
        #expect(color(unknown) == nil)
        #expect(color(neutral) == nil)
        #expect(day.recurringItems.first { $0.title == "수업" }?.categoryColor == LifeAreaColor.presets[0])
        #expect(day.recurringItems.first { $0.title == "저녁" }?.categoryColor == nil)
    }

    /// 2026-11-21: a 카테고리 draws its stored color, not the color of its place, so the order of the
    /// list does not matter, an archived 카테고리 is neutral whatever it keeps, and one with no color
    /// is neutral too.
    @Test("캘린더는 활성 카테고리가 저장한 색으로 그리고, 보관했거나 색이 없으면 무채색이다")
    @MainActor
    func viewModelColorsByTheStoredColor() async {
        let study = UUID(), archived = UUID(), music = UUID(), plain = UUID()
        let picked = LifeAreaColor(red: 0x2A, green: 0x9D, blue: 0x8F)
        let blocks = [
            ScheduleCalendarFixture.withLifeArea(support.block(suffix: 9_311, kind: .flexibleWork), id: music, name: "음악"),
            ScheduleCalendarFixture.withLifeArea(support.block(suffix: 9_312, hour: 11, kind: .flexibleWork), id: archived, name: "옛 카테고리"),
            ScheduleCalendarFixture.withLifeArea(support.block(suffix: 9_313, hour: 13, kind: .flexibleWork), id: plain, name: "쉼"),
        ]
        let dataSource = ScheduleCalendarDataSource(
            fetchDay: { query in support.window(start: query.start, end: query.end, timed: blocks) },
            fetchWeek: { query in support.window(start: query.start, end: query.end, timed: blocks) },
            fetchLifeAreaList: {
                [
                    LifeAreaListEntry(id: study, name: "학업", isArchived: false, color: LifeAreaColor.presets[0]),
                    LifeAreaListEntry(id: music, name: "음악", isArchived: false, color: picked),
                    LifeAreaListEntry(id: plain, name: "쉼", isArchived: false),
                    LifeAreaListEntry(id: archived, name: "옛 카테고리", isArchived: true, color: LifeAreaColor.presets[1]),
                ]
            }
        )
        let viewModel = ScheduleCalendarViewModel(
            dataSource: dataSource,
            initialDate: support.date(day: 9, hour: 9),
            calendar: support.calendar,
            now: { support.now }
        )
        viewModel.start()
        await viewModel.waitForCurrentLoad()
        let items = viewModel.presentation?.days.flatMap(\.timedBlocks) ?? []
        func color(_ index: Int) -> LifeAreaColor? {
            items.first { $0.id == blocks[index].id }?.categoryColor
        }
        #expect(items.count == 3)
        #expect(color(0) == picked)
        #expect(color(1) == nil)
        #expect(color(2) == nil)
    }

    @Test("타임라인의 보호 일정은 관리 › 보호 일정과 같은 방패를 쓰고, Now의 아이콘은 그대로다")
    func protectedTimeShowsTheShieldOnTheTimelineOnly() {
        #expect(ScheduleCalendarBlockCategory.lifeFrame.timelineSystemImage == "shield")
        #expect(ScheduleCalendarBlockCategory.lifeFrame.systemImage == nil)
        for category in ScheduleCalendarBlockCategory.allCases where category != .lifeFrame {
            #expect(category.timelineSystemImage == category.systemImage)
        }
    }

    private func categoryOf(_ block: ScheduleBlockSnapshot) -> ScheduleCalendarBlockCategory {
        ScheduleCalendarBlockPresentation(block: block, execution: nil).category
    }

    private func representativeBlock(
        for category: ScheduleCalendarBlockCategory
    ) -> ScheduleBlockSnapshot {
        switch category {
        case .lifeFrame:
            support.block(suffix: 9_200, kind: .sleep)
        case .fixedEvent:
            support.block(suffix: 9_201, kind: .maruneFixed)
        case .external:
            support.block(suffix: 9_202, kind: .appleFixed, approvalSource: .calendarImport)
        case .memo:
            support.block(
                suffix: 9_206, hour: 0, duration: 1_440, kind: .maruneFixed,
                isAllDay: true, allDayStart: "2026-08-09", allDayEnd: "2026-08-10"
            )
        case .routine:
            support.block(suffix: 9_203, kind: .routineOccurrence)
        case .projectTask:
            projectBlock(suffix: 9_204, kind: .projectStepWork, approvalSource: .planningProposal)
        case .standaloneTask:
            support.block(suffix: 9_205, kind: .projectStepWork, approvalSource: .planningProposal)
        }
    }

    /// A work block whose detail names a project, as an approved project step stores it.
    private func projectBlock(
        suffix: Int,
        kind: ScheduledBlockKind,
        approvalSource: ScheduleApprovalSource
    ) -> ScheduleBlockSnapshot {
        ScheduleCalendarFixture.block(
            suffix: suffix,
            title: "프로젝트 일정",
            day: 9,
            startHour: 9,
            durationMinutes: 60,
            kind: kind,
            approvalSource: approvalSource,
            projectTitle: "새 프로젝트",
            stepTitle: "첫 단계"
        )
    }

    /// What an approved standalone work item stores: a work-block detail with no project ID.
    private func standaloneWorkBlock(
        suffix: Int,
        kind: ScheduledBlockKind
    ) -> ScheduleBlockSnapshot {
        let base = projectBlock(suffix: suffix, kind: kind, approvalSource: .planningProposal)
        return ScheduleBlockSnapshot(
            id: base.id,
            title: base.title,
            notes: base.notes,
            location: base.location,
            kind: base.kind,
            planState: base.planState,
            constraint: base.constraint,
            timeSemantics: base.timeSemantics,
            availability: base.availability,
            approvalSource: base.approvalSource,
            plannedStart: base.plannedStart,
            plannedEnd: base.plannedEnd,
            estimatedMinutes: base.estimatedMinutes,
            timeZoneIdentifier: base.timeZoneIdentifier,
            isAllDay: base.isAllDay,
            allDayStartDateKey: base.allDayStartDateKey,
            allDayEndDateKey: base.allDayEndDateKey,
            deadline: base.deadline,
            earliestStart: base.earliestStart,
            latestEnd: base.latestEnd,
            isUserLocked: base.isUserLocked,
            blocksPlanning: base.blocksPlanning,
            approvedAt: base.approvedAt,
            cancelledAt: base.cancelledAt,
            supersededAt: base.supersededAt,
            supersededByBlockID: base.supersededByBlockID,
            lifeAreaID: base.lifeAreaID,
            lifeAreaName: base.lifeAreaName,
            activityCategoryID: base.activityCategoryID,
            activityCategoryName: base.activityCategoryName,
            routineOccurrence: base.routineOccurrence,
            projectWorkBlock: ProjectWorkBlockSnapshot(
                id: ScheduleCalendarFixture.id(suffix + 5_000),
                projectIDSnapshot: nil,
                projectStepIDSnapshot: nil,
                projectTitleSnapshot: nil,
                stepTitleSnapshot: "독립 작업",
                allocatedMinutesSnapshot: 60,
                createdAt: base.createdAt
            ),
            hasExternalEventLink: base.hasExternalEventLink,
            externalCalendarTitle: base.externalCalendarTitle,
            externalSourceTitle: base.externalSourceTitle,
            executionRecordCount: base.executionRecordCount,
            createdAt: base.createdAt,
            updatedAt: base.updatedAt
        )
    }
}
