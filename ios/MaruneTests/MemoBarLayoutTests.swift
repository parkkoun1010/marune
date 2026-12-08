import Foundation
import Testing
@testable import Marune

/// The bars of the 메모 lane (2026-11-20): the pure layout, the run that reads it from the calendar's
/// days, and the dates and words a 메모 shows.
struct MemoBarLayoutTests {
    private let support = ScheduleCalendarTestSupport.self

    // MARK: Layout

    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func uuid(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
    }

    /// A 메모 on `first` through `last`, as day indices of the run (both included).
    private func entry(
        _ number: Int,
        _ first: Int,
        _ last: Int,
        start: TimeInterval = 0,
        end: TimeInterval = 0
    ) -> MemoBarLayout.Entry {
        MemoBarLayout.Entry(
            id: uuid(number),
            startOffset: first,
            endOffset: last + 1,
            plannedStart: base.addingTimeInterval(start),
            plannedEnd: base.addingTimeInterval(end)
        )
    }

    private func bar(_ number: Int, in layout: MemoBarLayout) throws -> MemoBarLayout.Bar {
        try #require(layout.bars.first { $0.id == uuid(number) })
    }

    @Test("a one-day 메모 is one bar on its day in the top row")
    func oneDayMemo() throws {
        let layout = MemoBarLayout(dayCount: 7, entries: [entry(1, 2, 2)])
        let bar = try bar(1, in: layout)
        #expect(layout.bars.count == 1)
        #expect(bar.row == 0)
        #expect(bar.firstDay == 2)
        #expect(bar.lastDay == 2)
        #expect(bar.dayCount == 1)
        #expect(bar.startsHere && bar.endsHere)
        #expect(layout.hiddenCounts == Array(repeating: 0, count: 7))
    }

    @Test("a 메모 over several days is one bar from its first day to its last")
    func multiDayMemo() throws {
        let layout = MemoBarLayout(dayCount: 7, entries: [entry(1, 1, 3)])
        let bar = try bar(1, in: layout)
        #expect(layout.bars.count == 1)
        #expect(bar.firstDay == 1)
        #expect(bar.lastDay == 3)
        #expect(bar.dayCount == 3)
        #expect(bar.startsHere && bar.endsHere)
    }

    @Test("the longer 메모 takes the upper row, and a bar keeps its row on every day")
    func longerFirst() throws {
        // A one-day 메모 on day 1 sits under the three-day one that covers it, and a one-day 메모
        // on day 5, where nothing else is, takes the top row.
        let layout = MemoBarLayout(
            dayCount: 7,
            entries: [entry(1, 1, 1), entry(2, 0, 2), entry(3, 5, 5)]
        )
        #expect(try bar(2, in: layout).row == 0)
        #expect(try bar(1, in: layout).row == 1)
        #expect(try bar(3, in: layout).row == 0)
    }

    @Test("a bar that cannot take the row above keeps one row for all its days")
    func barNeverChangesRow() throws {
        // C covers days 3-5. Row 0 is busy on all of them (A) and row 1 on days 3 and 4 (B), so C goes
        // to row 2 on day 5 as well, though row 1 is free there.
        let layout = MemoBarLayout(
            dayCount: 7,
            entries: [entry(1, 0, 5), entry(2, 0, 4), entry(3, 3, 5)]
        )
        #expect(try bar(1, in: layout).row == 0)
        #expect(try bar(2, in: layout).row == 1)
        let third = try bar(3, in: layout)
        #expect(third.row == 2)
        #expect(!third.isDrawn)
        #expect(layout.hiddenCounts == [0, 0, 0, 1, 1, 1, 0])
    }

    @Test("메모 of equal length are ordered by the earlier start")
    func earlierStartBreaksEqualSpans() throws {
        let layout = MemoBarLayout(
            dayCount: 7,
            entries: [entry(1, 2, 3), entry(2, 1, 2)]
        )
        #expect(try bar(2, in: layout).row == 0)
        #expect(try bar(1, in: layout).row == 1)
    }

    @Test("a 메모 ranks by its own length, so one a week row cuts to a single day outranks a one-day 메모")
    func ranksByTheMemosOwnLength() throws {
        // One week row, and three 메모 on its last day, day 6. A is three days long and the row shows
        // only its first day; B is two days long and the row shows one; C is one day long and the
        // earliest to start, so a rule that measured what the row shows would put C first.
        let entries = [
            entry(1, 6, 8, start: 30),
            entry(2, 6, 7, start: 20),
            entry(3, 6, 6, start: 10),
        ]
        let week = MemoBarLayout(dayCount: 7, entries: entries)
        let first = try bar(1, in: week)
        #expect(first.row == 0)
        #expect(first.firstDay == 6 && first.lastDay == 6)
        #expect(first.startsHere && !first.endsHere)
        #expect(try bar(2, in: week).row == 1)
        let last = try bar(3, in: week)
        #expect(last.row == 2)
        #expect(!last.isDrawn)
        #expect(week.hiddenCounts == [0, 0, 0, 0, 0, 0, 1])

        // In a run that shows all three whole they rank the same.
        let wide = MemoBarLayout(dayCount: 14, entries: entries)
        for number in 1 ... 3 {
            #expect(try bar(number, in: wide).row == bar(number, in: week).row)
        }

        // Equal lengths go by the own start, also where the run cuts one of them: P began two days
        // before the run and Q starts on its first day.
        let ties = MemoBarLayout(dayCount: 7, entries: [entry(4, -2, 0), entry(5, 0, 2)])
        #expect(try bar(4, in: ties).row == 0)
        #expect(try bar(5, in: ties).row == 1)
    }

    @Test("ties are settled by planned start, planned end, and then id")
    func stableOrderBreaksTies() throws {
        // One day each on day 0: the order is the rows 0, 1, 2.
        let layout = MemoBarLayout(
            dayCount: 7,
            entries: [
                entry(5, 0, 0, start: 10, end: 20),
                entry(4, 0, 0, start: 10, end: 30),
                entry(3, 0, 0, start: 5, end: 40),
                entry(2, 0, 0, start: 10, end: 20),
            ]
        )
        #expect(try bar(3, in: layout).row == 0)
        // Same start and end as 5: the lower id first.
        #expect(try bar(2, in: layout).row == 1)
        #expect(try bar(5, in: layout).row == 2)
        #expect(try bar(4, in: layout).row == 3)
    }

    @Test("a 메모 that starts before or ends after the run is clipped to it")
    func clipsAtTheEdges() throws {
        let layout = MemoBarLayout(
            dayCount: 7,
            entries: [entry(1, -3, 10), entry(2, -2, 1), entry(3, 5, 9)]
        )
        let whole = try bar(1, in: layout)
        #expect(whole.firstDay == 0 && whole.lastDay == 6)
        #expect(!whole.startsHere && !whole.endsHere)
        let early = try bar(2, in: layout)
        #expect(early.firstDay == 0 && early.lastDay == 1)
        #expect(!early.startsHere && early.endsHere)
        let late = try bar(3, in: layout)
        #expect(late.firstDay == 5 && late.lastDay == 6)
        #expect(late.startsHere && !late.endsHere)
    }

    @Test("a 메모 that ends where the run begins, or begins where it ends, is not in the run")
    func outsideTheRun() {
        // The end is exclusive, so a 메모 ending at offset 0 covers only days before the run.
        let layout = MemoBarLayout(
            dayCount: 7,
            entries: [entry(1, -4, -1), entry(2, 7, 9)]
        )
        #expect(layout.bars.isEmpty)
        #expect(layout.hiddenCounts == Array(repeating: 0, count: 7))
    }

    @Test("three 메모 on one day hide one of them, the shortest")
    func threeOnOneDayHideOne() throws {
        let layout = MemoBarLayout(
            dayCount: 7,
            entries: [entry(1, 3, 3), entry(2, 2, 4), entry(3, 3, 5)]
        )
        #expect(layout.bars.count == 3)
        #expect(layout.drawnBars.count == 2)
        #expect(layout.hiddenCounts == [0, 0, 0, 1, 0, 0, 0])
        let hidden = try #require(layout.bars.first { !$0.isDrawn })
        #expect(hidden.id == uuid(1))
        #expect(layout.drawnRowCount == 2)
    }

    @Test("a day with no more than two 메모 hides none, and a week with none draws no row")
    func noHiddenCountWithinTwoRows() {
        let two = MemoBarLayout(dayCount: 7, entries: [entry(1, 1, 3), entry(2, 2, 2)])
        #expect(two.hiddenCounts == Array(repeating: 0, count: 7))
        #expect(two.drawnRowCount == 2)
        let none = MemoBarLayout(dayCount: 7, entries: [])
        #expect(none.bars.isEmpty)
        #expect(none.drawnRowCount == 0)
        let one = MemoBarLayout(dayCount: 7, entries: [entry(1, 0, 0)])
        #expect(one.drawnRowCount == 1)
    }

    @Test("the same 메모 in any order make the same bars")
    func sameInAnyOrder() {
        let entries = [
            entry(1, 0, 2, start: 1, end: 5),
            entry(2, 0, 2, start: 1, end: 5),
            entry(3, 1, 4, start: 2, end: 9),
            entry(4, 3, 3, start: 3, end: 4),
            entry(5, 3, 3, start: 3, end: 4),
            entry(6, 2, 6, start: 4, end: 8),
            entry(7, -1, 1, start: 0, end: 7),
            entry(8, 5, 9, start: 5, end: 6),
        ]
        let expected = MemoBarLayout(dayCount: 7, entries: entries)
        #expect(MemoBarLayout(dayCount: 7, entries: entries.reversed()) == expected)
        for shift in 1 ..< entries.count {
            let rotated = Array(entries[shift...] + entries[..<shift])
            #expect(MemoBarLayout(dayCount: 7, entries: rotated) == expected)
        }
    }

    @Test("an empty run has no bars")
    func emptyRun() {
        let layout = MemoBarLayout(dayCount: 0, entries: [entry(1, 0, 3)])
        #expect(layout.bars.isEmpty)
        #expect(layout.hiddenCounts.isEmpty)
    }

    // MARK: Reading the calendar's days

    private func weekDates(startingAt day: Int) -> [Date] {
        (0 ..< 7).map { support.date(day: day + $0) }
    }

    private func memo(
        _ suffix: Int,
        _ title: String = "메모",
        from first: Int,
        through last: Int
    ) -> ScheduleBlockSnapshot {
        support.block(
            suffix: suffix,
            title: title,
            day: first,
            hour: 0,
            duration: (last - first + 1) * 1_440,
            isAllDay: true,
            allDayStart: String(format: "2026-08-%02d", first),
            allDayEnd: String(format: "2026-08-%02d", last + 1)
        )
    }

    @Test("a 메모 over a Monday is one bar in each week row of the Month view, square where it goes on")
    func crossesAWeekBoundary() throws {
        // Saturday August 8 through Monday August 10; weeks run Monday to Sunday.
        let block = memo(2_001, from: 8, through: 10)
        let calendar = support.calendar
        let first = ScheduleMemoRun(
            days: support.presentation(allDay: [block], dates: weekDates(startingAt: 3)).days,
            calendar: calendar
        )
        let second = ScheduleMemoRun(
            days: support.presentation(allDay: [block], dates: weekDates(startingAt: 10)).days,
            calendar: calendar
        )
        let head = try #require(first.layout.bars.first)
        #expect(first.layout.bars.count == 1)
        #expect(head.firstDay == 5 && head.lastDay == 6)
        #expect(head.startsHere && !head.endsHere)
        let tail = try #require(second.layout.bars.first)
        #expect(second.layout.bars.count == 1)
        #expect(tail.firstDay == 0 && tail.lastDay == 0)
        #expect(!tail.startsHere && tail.endsHere)
        #expect(first.item(for: head)?.id == block.id)
        #expect(second.item(for: tail)?.id == block.id)
    }

    @Test("the Week view's thirty-five loaded days hold one bar for a two-day 메모")
    func weekRunHoldsOneBar() throws {
        let block = memo(2_002, from: 9, through: 10)
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let dates = context.dates(in: context.rollingWeekInterval(containing: support.date(day: 9)))
        #expect(dates.count == 35)
        let run = ScheduleMemoRun(
            days: support.presentation(allDay: [block], dates: dates).days,
            calendar: support.calendar
        )
        // July 20 is the first loaded day, so August 9 is the 21st.
        let bar = try #require(run.layout.bars.first)
        #expect(run.layout.bars.count == 1)
        #expect(bar.firstDay == 20 && bar.lastDay == 21)
        #expect(bar.startsHere && bar.endsHere)
    }

    @Test("a 메모 that began before the loaded days is square at the left end")
    func beganBeforeTheRun() throws {
        let block = memo(2_003, from: 3, through: 12)
        let run = ScheduleMemoRun(
            days: support.presentation(allDay: [block], dates: weekDates(startingAt: 9)).days,
            calendar: support.calendar
        )
        let bar = try #require(run.layout.bars.first)
        #expect(bar.firstDay == 0 && bar.lastDay == 3)
        #expect(!bar.startsHere && bar.endsHere)
    }

    @Test("without date keys a 메모 reads its planned range, every day the range overlaps")
    func readsPlannedRangeWithoutKeys() {
        let calendar = support.calendar
        let oneHour = ScheduleCalendarProjectionBuilder(context: ScheduleCalendarContext(calendar: calendar))
            .makePresentation(
                snapshot: support.window(allDay: [support.block(suffix: 2_004, isAllDay: true)]),
                dates: [support.date(day: 9)]
            ).days[0].allDayBlocks[0]
        let oneHourDates = oneHour.memoDates(calendar: calendar)
        #expect(oneHourDates.first.canonicalValue == "2026-08-09")
        #expect(oneHourDates.end.canonicalValue == "2026-08-10")

        // A range that ends at midnight covers the days before that midnight only.
        let twoDays = ScheduleCalendarProjectionBuilder(context: ScheduleCalendarContext(calendar: calendar))
            .makePresentation(
                snapshot: support.window(allDay: [support.block(
                    suffix: 2_005, hour: 0, duration: 2_880, isAllDay: true
                )]),
                dates: [support.date(day: 9)]
            ).days[0].allDayBlocks[0]
        let twoDayDates = twoDays.memoDates(calendar: calendar)
        #expect(twoDayDates.first.canonicalValue == "2026-08-09")
        #expect(twoDayDates.end.canonicalValue == "2026-08-11")
        #expect(twoDayDates.dayCount == 2)
        #expect(twoDayDates.last.canonicalValue == "2026-08-10")
    }

    @Test("the Month view's 500 timed blocks and five 메모 make five bars and no title for a timed one")
    func timedBlocksMakeNoBars() {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let dates = context.dates(in: context.monthGridInterval(containing: support.now))
        let blocks = ScheduleCalendarFixture.monthScaleBlocks()
        let presentation = support.presentation(
            timed: blocks.filter { !$0.isAllDay },
            allDay: blocks.filter(\.isAllDay),
            dates: dates
        )
        let weeks = stride(from: 0, to: presentation.days.count, by: 7).map {
            Array(presentation.days[$0 ..< $0 + 7])
        }
        let runs = weeks.map { ScheduleMemoRun(days: $0, calendar: support.calendar) }
        #expect(runs.reduce(0) { $0 + $1.layout.bars.count } == 5)
        #expect(runs.allSatisfy { $0.layout.drawnBars.count == $0.layout.bars.count })
    }

    // MARK: Dates and words

    @Test("a date key counts days from 1970-01-01 and back, as the Gregorian calendar does")
    func dayNumbersAgreeWithGregorian() throws {
        #expect(ScheduleCalendarDateKey(canonicalValue: "1970-01-01")?.dayNumber == 0)
        #expect(ScheduleCalendarDateKey(dayNumber: 0).canonicalValue == "1970-01-01")
        #expect(ScheduleCalendarDateKey(dayNumber: -1).canonicalValue == "1969-12-31")
        // Leap days: 2028 has one, 2100 does not, 2000 does.
        let leap = try #require(ScheduleCalendarDateKey(canonicalValue: "2028-02-28"))
        #expect(leap.adding(days: 1).canonicalValue == "2028-02-29")
        #expect(leap.adding(days: 2).canonicalValue == "2028-03-01")
        let century = try #require(ScheduleCalendarDateKey(canonicalValue: "2100-02-28"))
        #expect(century.adding(days: 1).canonicalValue == "2100-03-01")
        let millennium = try #require(ScheduleCalendarDateKey(canonicalValue: "2000-02-28"))
        #expect(millennium.adding(days: 1).canonicalValue == "2000-02-29")
        let yearEnd = try #require(ScheduleCalendarDateKey(canonicalValue: "2026-12-31"))
        #expect(yearEnd.adding(days: 1).canonicalValue == "2027-01-01")
        #expect(yearEnd.adding(days: -365).canonicalValue == "2025-12-31")

        // Against Foundation, a day in seven from 1900 to 2200, and the round trip for every day.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(secondsFromGMT: 0)!
        let epoch = try #require(gregorian.date(from: DateComponents(year: 1970, month: 1, day: 1)))
        for number in stride(from: -25_000, through: 84_000, by: 7) {
            let date = try #require(gregorian.date(byAdding: .day, value: number, to: epoch))
            let parts = gregorian.dateComponents([.year, .month, .day], from: date)
            let key = ScheduleCalendarDateKey(dayNumber: number)
            #expect(key.year == parts.year && key.month == parts.month && key.day == parts.day)
        }
        for number in -800_000 ... 800_000 where ScheduleCalendarDateKey(dayNumber: number).dayNumber != number {
            Issue.record("day number \(number) does not survive a round trip")
            break
        }
    }

    @Test("a 메모's dates end on the day before its exclusive end key")
    func memoDatesFromKeys() throws {
        let block = memo(2_010, from: 22, through: 23)
        let item = try #require(support.presentation(
            allDay: [block],
            dates: [support.date(day: 22)]
        ).days.first?.allDayBlocks.first)
        let dates = item.memoDates(calendar: support.calendar)
        #expect(dates.first.canonicalValue == "2026-08-22")
        #expect(dates.end.canonicalValue == "2026-08-24")
        #expect(dates.last.canonicalValue == "2026-08-23")
        #expect(dates.dayCount == 2)
        // Whatever the keys say, a 메모 covers at least its first date.
        let backwards = MemoDates(
            first: try #require(ScheduleCalendarDateKey(canonicalValue: "2026-08-22")),
            end: try #require(ScheduleCalendarDateKey(canonicalValue: "2026-08-20"))
        )
        #expect(backwards.dayCount == 1)
    }

    @Test("the detail names the dates of a one-day 메모 once and of a longer one as a range")
    func detailDates() throws {
        let calendar = support.calendar
        let one = try #require(support.presentation(
            allDay: [memo(2_011, from: 9, through: 9)]
        ).days.first?.allDayBlocks.first)
        // The planned end of an all-day block is the next midnight; it must not make this two days.
        #expect(one.block.plannedEnd == support.date(day: 10))
        #expect(ScheduleCalendarPresentationText.memoDates(one, calendar: calendar) == "2026년 8월 9일")

        let two = try #require(support.presentation(
            allDay: [memo(2_012, from: 22, through: 23)],
            dates: [support.date(day: 22)]
        ).days.first?.allDayBlocks.first)
        #expect(
            ScheduleCalendarPresentationText.memoDates(two, calendar: calendar)
                == "2026년 8월 22일 – 2026년 8월 23일"
        )
    }

    @Test("a 메모 says it is one and names its dates, and nothing says 종일 for it")
    func spokenWords() throws {
        let calendar = support.calendar
        let item = try #require(support.presentation(
            allDay: [memo(2_013, "부산 무아", from: 22, through: 23)],
            dates: [support.date(day: 22)]
        ).days.first?.allDayBlocks.first)
        #expect(
            ScheduleCalendarPresentationText.memoBarAccessibilityLabel(item, calendar: calendar)
                == "부산 무아, 메모, 8월 22일부터 8월 23일까지"
        )
        let card = ScheduleCalendarPresentationText.accessibilityLabel(item, calendar: calendar)
        #expect(card.hasPrefix("부산 무아, 메모, 8월 22일부터 8월 23일까지, "))
        #expect(!card.contains("종일"))

        let oneDay = try #require(support.presentation(
            allDay: [memo(2_014, "치과", from: 9, through: 9)]
        ).days.first?.allDayBlocks.first)
        #expect(
            ScheduleCalendarPresentationText.memoBarAccessibilityLabel(oneDay, calendar: calendar)
                == "치과, 메모, 8월 9일"
        )

        // A block with a time keeps its time range, and is not a 메모.
        let timed = try #require(support.presentation(
            timed: [support.block(suffix: 2_015, title: "회의", hour: 10)]
        ).days.first?.timedBlocks.first)
        #expect(!timed.isMemo)
        #expect(
            ScheduleCalendarPresentationText.accessibilityLabel(timed, calendar: calendar)
                .hasPrefix("회의, 10:00–11:00, ")
        )
    }
}
