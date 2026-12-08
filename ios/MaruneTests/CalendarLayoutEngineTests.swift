import Foundation
import Testing
@testable import Marune

struct CalendarLayoutEngineTests {
    private let support = ScheduleCalendarTestSupport.self

    @Test("겹치지 않는 일정은 한 column을 쓴다")
    func noOverlap() {
        let layouts = layout([
            input(1, 9, 0, 60),
            input(2, 10, 0, 60),
        ])
        #expect(layouts.map(\.columnCount) == [1, 1])
        #expect(layouts.map(\.column) == [0, 0])
    }

    @Test("단순 겹침은 두 column으로 나눈다")
    func simplePair() {
        let layouts = layout([
            input(1, 9, 0, 120),
            input(2, 9, 30, 60),
        ])
        #expect(Set(layouts.map(\.column)) == [0, 1])
        #expect(layouts.allSatisfy { $0.columnCount == 2 })
    }

    @Test("삼중 겹침은 세 column으로 나눈다")
    func tripleOverlap() {
        let layouts = layout([
            input(1, 9, 0, 180),
            input(2, 9, 30, 120),
            input(3, 10, 0, 60),
        ])
        #expect(Set(layouts.map(\.column)) == [0, 1, 2])
        #expect(layouts.allSatisfy { $0.columnCount == 3 })
    }

    @Test("partial overlap chain은 한 연결 group이다")
    func partialChain() {
        let layouts = layout([
            input(1, 9, 0, 60),
            input(2, 9, 30, 60),
            input(3, 10, 0, 60),
        ])
        #expect(layouts.allSatisfy { $0.columnCount == 2 })
    }

    @Test("nested overlap을 모두 읽을 수 있다")
    func nestedOverlap() {
        let layouts = layout([
            input(1, 8, 0, 240),
            input(2, 9, 0, 60),
            input(3, 9, 15, 15),
        ])
        #expect(layouts.map(\.columnCount) == [3, 3, 3])
    }

    @Test("맞닿는 boundary는 겹치지 않는다")
    func touchingBoundaries() {
        let layouts = layout([
            input(1, 9, 0, 60),
            input(2, 10, 0, 60),
        ])
        #expect(layouts.map(\.column) == [0, 0])
    }

    @Test("입력 permutation은 결과에 영향을 주지 않는다")
    func deterministicPermutation() {
        let inputs = [
            input(1, 9, 0, 180),
            input(2, 9, 30, 60),
            input(3, 10, 0, 120),
        ]
        #expect(layout(inputs) == layout(inputs.reversed()))
    }

    @Test("같은 시간은 UUID로 tie-break한다")
    func uuidTieBreak() {
        let first = input(1, 9, 0, 60)
        let second = input(2, 9, 0, 60)
        let result = layout([second, first])
        #expect(result.map(\.id) == [first.id, second.id])
        #expect(result.map(\.column) == [0, 1])
    }

    @Test("전날부터 이어진 일정은 00:00으로 clip한다")
    func clipsStartAtMidnight() {
        let interval = dayInterval
        let item = CalendarLayoutInput(
            id: ScheduleCalendarFixture.id(41),
            start: interval.start.addingTimeInterval(-1_800),
            end: interval.start.addingTimeInterval(1_800)
        )
        #expect(layout([item])[0].startMinute == 0)
    }

    @Test("다음날까지 이어진 일정은 24:00으로 clip한다")
    func clipsEndAtMidnight() {
        let interval = dayInterval
        let item = CalendarLayoutInput(
            id: ScheduleCalendarFixture.id(42),
            start: interval.end.addingTimeInterval(-1_800),
            end: interval.end.addingTimeInterval(1_800)
        )
        #expect(layout([item])[0].endMinute == 1_440)
    }

    @Test("범위 밖 일정은 layout에서 제외한다")
    func excludesOutsideInterval() {
        let interval = dayInterval
        let item = CalendarLayoutInput(
            id: ScheduleCalendarFixture.id(43),
            start: interval.end,
            end: interval.end.addingTimeInterval(60)
        )
        #expect(layout([item]).isEmpty)
    }

    @Test("1분 block도 최소 tappable 표시 높이를 가진다")
    func oneMinuteMinimumFrameHeight() {
        let value = layout([input(44, 14, 0, 1)])[0]
        let frame = CalendarLayoutEngine.frame(for: value, contentWidth: 300, hourHeight: 60)
        // 최소 높이 12pt를 먼저 적용한 뒤 위아래 1pt씩 안쪽으로 넣는다.
        #expect(frame.height == 10)
    }

    @Test("frame은 최소 높이를 먼저 적용한 뒤 위아래 1pt씩 안쪽으로 넣는다")
    func frameInsetsAfterTheMinimumHeight() {
        // 6분 block은 hourHeight 60에서 6pt라 최소 12pt가 먼저 적용되고, 그다음 10pt가 된다.
        // 인셋을 먼저 빼면 4pt가 되어 최소 높이로 다시 올라가 12pt가 되므로 둘은 다르다.
        let short = CalendarLayoutEngine.frame(
            for: layout([input(47, 14, 0, 6)])[0],
            contentWidth: 300,
            hourHeight: 60
        )
        #expect(short.minY == 841) // 14:00은 840pt, 거기서 1pt 안쪽
        #expect(short.height == 10)

        // 최소 높이보다 긴 block은 위아래 1pt씩만 줄어든다.
        let hour = CalendarLayoutEngine.frame(
            for: layout([input(48, 9, 0, 60)])[0],
            contentWidth: 300,
            hourHeight: 60
        )
        #expect(hour.minY == 541) // 09:00은 540pt, 거기서 1pt 안쪽
        #expect(hour.height == 58)
    }

    @Test("맞닿는 일정 사이에는 2pt 틈이 생기고 가로 위치는 그대로다")
    func touchingItemsLeaveATwoPointGap() {
        let values = layout([input(49, 9, 0, 60), input(50, 10, 0, 60)])
        let first = CalendarLayoutEngine.frame(for: values[0], contentWidth: 300, hourHeight: 60)
        let second = CalendarLayoutEngine.frame(for: values[1], contentWidth: 300, hourHeight: 60)
        #expect(second.minY - first.maxY == 2)
        #expect(first.minX == 0)
        #expect(first.width == 300)
        #expect(second.width == 300)
    }

    @Test("최소 표시 분은 최소 높이와 시간당 높이에서 나온다")
    func minimumDisplayMinutesFollowsTheHeights() {
        #expect(CalendarLayoutEngine.minimumDisplayMinutes(hourHeight: 48) == 15)
        #expect(CalendarLayoutEngine.minimumDisplayMinutes(hourHeight: 64) == 11.25)
        #expect(CalendarLayoutEngine.minimumDisplayMinutes(hourHeight: 48, minimumHeight: 24) == 30)
    }

    @Test("30분 일정 둘이 맞닿아 있으면 최소 표시 30분이어도 한 column을 쓴다")
    func touchingThirtyMinuteItemsShareAColumn() {
        let layouts = layout(
            [input(51, 14, 5, 30), input(52, 14, 35, 30)],
            minimumDisplayMinutes: 30
        )
        #expect(layouts.map(\.column) == [0, 0])
        #expect(layouts.allSatisfy { $0.columnCount == 1 })
    }

    @Test("15분 일정 바로 뒤 일정은 최소 표시 30분이면 나란히, 0이면 한 column이다")
    func shortItemKeepsItsMinimumDisplayExtent() {
        let items = [input(53, 14, 35, 15), input(54, 14, 50, 30)]

        let withMinimum = layout(items, minimumDisplayMinutes: 30)
        #expect(withMinimum.map(\.column) == [0, 1])
        #expect(withMinimum.allSatisfy { $0.columnCount == 2 })

        let withoutMinimum = layout(items, minimumDisplayMinutes: 0)
        #expect(withoutMinimum.map(\.column) == [0, 0])
        #expect(withoutMinimum.allSatisfy { $0.columnCount == 1 })
    }

    @Test("실제로 겹치는 일정은 최소 표시와 관계없이 나란히 놓인다", arguments: [0.0, 30.0])
    func trulyOverlappingItemsStaySideBySide(minimum: Double) {
        let layouts = layout(
            [input(55, 9, 0, 60), input(56, 9, 30, 60)],
            minimumDisplayMinutes: minimum
        )
        #expect(layouts.map(\.column) == [0, 1])
        #expect(layouts.allSatisfy { $0.columnCount == 2 })
    }

    @Test("표시 범위만 겹치는 세 일정의 연쇄는 한 군집이고 column은 둘이다")
    func displayExtentChainFormsOneCluster() {
        // 실제 구간은 하나도 겹치지 않지만, 15분 일정이 각각 30분을 차지한다.
        let items = [input(57, 14, 0, 15), input(58, 14, 20, 15), input(59, 14, 40, 15)]
        #expect(layout(items).allSatisfy { $0.columnCount == 1 })

        let layouts = layout(items, minimumDisplayMinutes: 30)
        #expect(layouts.map(\.column) == [0, 1, 0])
        #expect(layouts.allSatisfy { $0.columnCount == 2 })
    }

    @Test("frame column 폭과 위치가 결정적이다")
    func frameUsesColumns() {
        let values = layout([input(45, 9, 0, 60), input(46, 9, 0, 60)])
        let first = CalendarLayoutEngine.frame(for: values[0], contentWidth: 203, hourHeight: 60)
        let second = CalendarLayoutEngine.frame(for: values[1], contentWidth: 203, hourHeight: 60)
        #expect(first.width == 100)
        #expect(second.minX == 103)
    }

    @Test("2,000개 입력도 stable ID ordering을 유지한다")
    func scaleTwoThousand() {
        let inputs = (0..<2_000).map { index in
            input(100 + index, index % 24, index % 60, 1)
        }
        let first = layout(inputs)
        let replay = layout(inputs.reversed())
        #expect(first == replay)
        #expect(first.count == 2_000)
    }

    @Test("분으로 만든 frame은 layout frame과 같고, 더 높은 최소 높이를 받을 수 있다")
    func frameFromMinutesMatchesTheLayoutFrame() throws {
        let layouts = layout([input(1, 14, 5, 15), input(2, 14, 10, 60)], minimumDisplayMinutes: 30)
        for item in layouts {
            #expect(
                CalendarLayoutEngine.frame(
                    startMinute: item.startMinute,
                    endMinute: item.endMinute,
                    column: item.column,
                    columnCount: item.columnCount,
                    contentWidth: 300,
                    hourHeight: 64
                ) == CalendarLayoutEngine.frame(for: item, contentWidth: 300, hourHeight: 64)
            )
        }
        // Plan's day view: a 15-minute block is drawn 30 minutes tall at 64pt an hour.
        let short = CalendarLayoutEngine.frame(
            startMinute: 845,
            endMinute: 860,
            column: 0,
            columnCount: 1,
            contentWidth: 300,
            hourHeight: 64,
            minimumHeight: 32
        )
        #expect(short.minY == 845.0 / 60 * 64 + CalendarLayoutEngine.verticalInset)
        #expect(short.height == 32 - 2 * CalendarLayoutEngine.verticalInset)
    }

    @Test("DST 날짜의 wall-clock 위치는 hour marker와 정렬된다")
    func dstWallClockPosition() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let day = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 3, day: 8))
        )
        let noon = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12))
        )
        let interval = try #require(calendar.dateInterval(of: .day, for: day))
        #expect(
            CalendarLayoutEngine.wallClockMinute(
                noon,
                dayInterval: interval,
                calendar: calendar,
                isEnd: false
            ) == 720
        )
    }

    private var dayInterval: DateInterval {
        ScheduleCalendarContext(calendar: support.calendar).dayInterval(containing: support.date(day: 9))
    }

    private func input(
        _ suffix: Int,
        _ hour: Int,
        _ minute: Int,
        _ duration: Int
    ) -> CalendarLayoutInput {
        let start = support.date(day: 9, hour: hour, minute: minute)
        return CalendarLayoutInput(
            id: ScheduleCalendarFixture.id(suffix),
            start: start,
            end: start.addingTimeInterval(Double(duration * 60))
        )
    }

    private func layout<S: Sequence>(
        _ inputs: S,
        minimumDisplayMinutes: Double = 0
    ) -> [CalendarTimedBlockLayout]
    where S.Element == CalendarLayoutInput {
        CalendarLayoutEngine.layout(
            Array(inputs),
            dayInterval: dayInterval,
            calendar: support.calendar,
            minimumDisplayMinutes: minimumDisplayMinutes
        )
    }
}

struct MaruneTimelineClockTests {
    private let hours = 6..<24

    @Test("정각에서 12분 안이면 그 시의 눈금 숫자를 숨긴다")
    func hidesTheHourLabelNearTheCurrentTime() {
        #expect(hidden(17, 56) == 18)
        #expect(hidden(18, 5) == 18)
        #expect(hidden(18, 0) == 18)
        #expect(hidden(6, 3) == 6)
    }

    @Test("12분은 포함하고 13분부터는 숨기지 않는다")
    func marginIsTwelveMinutesInclusive() {
        #expect(hidden(17, 48) == 18)
        #expect(hidden(18, 12) == 18)
        #expect(hidden(17, 47) == nil)
        #expect(hidden(18, 13) == nil)
        // Seconds count: 17:47:30 is 12.5 minutes before 18:00.
        #expect(MaruneTimelineClock.hiddenHour(atMinuteOfDay: 17 * 60 + 47.5, hours: hours) == nil)
        #expect(MaruneTimelineClock.hiddenHour(atMinuteOfDay: 17 * 60 + 48.5, hours: hours) == 18)
    }

    @Test("시와 시 사이에서는 아무 숫자도 숨기지 않는다")
    func hidesNothingBetweenHours() {
        #expect(hidden(18, 30) == nil)
        #expect(hidden(12, 25) == nil)
    }

    @Test("눈금이 그리지 않는 24시 숫자는 숨길 것이 없다")
    func hidesNothingForTheHourTheRailDoesNotDraw() {
        // 23:55 is 5 minutes before 24, but the rail draws 6..<24.
        #expect(hidden(23, 55) == nil)
        #expect(hidden(23, 5) == 23)
    }

    @Test("하루 전체 눈금(0..<24)에서는 0시 숫자도 숨기고 24시는 숨길 것이 없다")
    func wholeDayRailOfTheCalendar() {
        let day = 0..<24
        #expect(MaruneTimelineClock.hiddenHour(atMinuteOfDay: 5, hours: day) == 0)
        #expect(MaruneTimelineClock.hiddenHour(atMinuteOfDay: 11 * 60 + 15, hours: day) == nil)
        #expect(MaruneTimelineClock.hiddenHour(atMinuteOfDay: 23 * 60 + 55, hours: day) == nil)
    }

    private func hidden(_ hour: Int, _ minute: Int) -> Int? {
        MaruneTimelineClock.hiddenHour(atMinuteOfDay: Double(hour * 60 + minute), hours: hours)
    }
}
