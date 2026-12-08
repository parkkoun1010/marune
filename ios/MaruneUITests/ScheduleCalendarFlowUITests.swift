import XCTest

@MainActor
final class ScheduleCalendarFlowUITests: XCTestCase {
    private let appleBlockID = "A4000000-0000-0000-0000-000000000002"
    private let completedBlockID = "A4000000-0000-0000-0000-000000000007"
    // The 메모 of `-scheduleCalendarFixtureMemos`. 발매 준비 주간 is the fixture's own one-day 메모 on
    // Sunday August 9; the others are over several days, and 연극 준비 and 부산 무아 cross the Monday.
    private let launchMemoID = "A4000000-0000-0000-0000-000000000001"
    private let busanMemoID = "A4000000-0000-0000-0000-00000000001F"
    private let playMemoID = "A4000000-0000-0000-0000-000000000020"
    private let workshopMemoID = "A4000000-0000-0000-0000-000000000021"
    private let vacationMemoID = "A4000000-0000-0000-0000-000000000022"

    func testDayTimelineAllDayOverlapAndExecutionStates() {
        let app = launchFixture()

        XCTAssertTrue(app.navigationBars["캘린더"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["메모"].waitForExistence(timeout: 3))
        // A 메모 has no time, so its card has no second line and nothing says 종일.
        XCTAssertFalse(app.staticTexts["종일"].exists)
        XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).exists)
        XCTAssertTrue(app.staticTexts["09:00"].exists)
        XCTAssertTrue(
            element("scheduleCalendar.day.currentTime", in: app)
                .waitForExistence(timeout: 3)
        )
        XCTAssertTrue(element("scheduleCalendar.block.\(appleBlockID)", in: app).exists)

        attach(app, name: "phase4a-today-normal")
        attach(app, name: "phase4a-today-overlapping-blocks")
        attach(app, name: "phase4a-all-day-and-timed")

        element("scheduleCalendar.day.timeline", in: app).swipeUp()
        XCTAssertTrue(element("scheduleCalendar.block.\(completedBlockID)", in: app).waitForExistence(timeout: 3))
        attach(app, name: "phase4a-execution-states")
    }

    func testDayAllDayLaneSharesTimedContentGrid() {
        let app = launchFixture(additionalArguments: ["-scheduleCalendarFixtureDayGrid"])
        let rail = element("scheduleCalendar.day.allDayRail", in: app)
        let allDay = element("scheduleCalendar.block.A4000000-0000-0000-0000-000000000001", in: app)
        let timed = element("scheduleCalendar.block.A4000000-0000-0000-0000-000000000005", in: app)
        XCTAssertTrue(rail.waitForExistence(timeout: 5))
        XCTAssertTrue(allDay.exists)
        XCTAssertTrue(timed.exists)
        XCTAssertLessThan(rail.frame.maxX, allDay.frame.minX)
        XCTAssertLessThanOrEqual(allDay.frame.minX - rail.frame.maxX, 12)
        XCTAssertEqual(allDay.frame.minX, timed.frame.minX, accuracy: 3)
        XCTAssertEqual(allDay.frame.width, timed.frame.width, accuracy: 3)
        attach(app, name: "phase4f-day-shared-grid")
    }

    func testDayHorizontalSwipeSharesDateStateWithArrowsAndToday() {
        let app = launchFixture()
        XCTAssertTrue(
            element("scheduleCalendar.day.timeline", in: app)
                .waitForExistence(timeout: 5)
        )

        swipeDay(in: app, direction: .next)
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 10일", in: app))
        XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 3))
        app.buttons["scheduleCalendar.previous"].tap()
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 9일", in: app))
        XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 3))
        app.buttons["scheduleCalendar.next"].tap()
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 10일", in: app))
        XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 3))
        swipeDay(in: app, direction: .previous)
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 9일", in: app))
        app.buttons["scheduleCalendar.next"].tap()
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 10일", in: app))
        app.buttons["scheduleCalendar.today"].tap()
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 9일", in: app))
        attach(app, name: "phase4f-day-swipe-navigation")
    }

    func testDayInteractivePagerHandlesRapidLeftLeftRightAndKeepsVerticalScroll() {
        let app = launchFixture()
        let pager = element("scheduleCalendar.day.pager", in: app)
        XCTAssertTrue(pager.waitForExistence(timeout: 5))

        swipeDay(in: app, direction: .next)
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 10일", in: app))
        swipeDay(in: app, direction: .next)
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 11일", in: app))
        swipeDay(in: app, direction: .previous)
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 10일", in: app))

        let timeline = element("scheduleCalendar.day.timeline", in: app)
        XCTAssertTrue(timeline.waitForExistence(timeout: 3))
        timeline.swipeUp(velocity: .slow)
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 10일", in: app))
        attach(app, name: "phase5f31-day-native-paging")
    }

    func testDayTimeRailAndEveningViewportStayFixedAcrossPagingAndArrow() {
        let app = launchFixture()
        let timeline = element("scheduleCalendar.day.timeline", in: app)
        let rail = element("scheduleCalendar.day.hourRail", in: app)
        let hour18 = element("scheduleCalendar.day.hour.18", in: app)
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        XCTAssertTrue(rail.waitForExistence(timeout: 3))

        for _ in 0..<3 {
            timeline.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(hour18.waitForExistence(timeout: 3))
        let originalHourY = hour18.frame.minY
        let originalRailX = rail.frame.minX

        swipeDay(in: app, direction: .next)
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 10일", in: app))
        swipeDay(in: app, direction: .next)
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 11일", in: app))
        swipeDay(in: app, direction: .previous)
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 10일", in: app))
        XCTAssertEqual(hour18.frame.minY, originalHourY, accuracy: 16)
        XCTAssertEqual(rail.frame.minX, originalRailX, accuracy: 2)

        element("scheduleCalendar.next", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 11일", in: app))
        XCTAssertEqual(hour18.frame.minY, originalHourY, accuracy: 16)
        XCTAssertEqual(rail.frame.minX, originalRailX, accuracy: 2)

        element("scheduleCalendar.today", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 9일", in: app))
        let allDayLane = element("scheduleCalendar.day.allDayLane", in: app)
        XCTAssertTrue(allDayLane.waitForExistence(timeout: 3))
        XCTAssertEqual(
            hour18.frame.minY - originalHourY,
            allDayLane.frame.height,
            accuracy: 1
        )
        XCTAssertEqual(rail.frame.minX, originalRailX, accuracy: 2)
        attach(app, name: "phase5f32-day-fixed-rail-viewport")
    }

    func testBlockDetailOpensAndReturnsWithoutMutationActions() {
        let app = launchFixture()
        let block = element("scheduleCalendar.block.\(appleBlockID)", in: app)
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        block.tap()

        XCTAssertTrue(app.navigationBars["일정 상세"].waitForExistence(timeout: 3))
        // 종류 names an imported event; the detail has no 출처 row since 박건's call of 2026-11-27.
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "Apple 일정")
        ).firstMatch.exists)
        XCTAssertFalse(app.buttons["삭제"].exists)
        XCTAssertFalse(app.buttons["편집"].exists)
        attach(app, name: "phase4a-block-detail")

        app.buttons["scheduleCalendar.detail.close"].tap()
        XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 3))
    }

    func testWeekHorizontalCalendarAndDayHeaderNavigation() {
        let app = launchFixture(additionalArguments: ["-scheduleCalendarFixtureWeek"])

        XCTAssertTrue(app.navigationBars["캘린더"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("scheduleCalendar.week.horizontalScroll", in: app).exists)
        XCTAssertTrue(element("scheduleCalendar.week.timedVerticalScroll", in: app).exists)
        XCTAssertFalse(element("scheduleCalendar.week.headerScroll", in: app).exists)
        XCTAssertFalse(element("scheduleCalendar.week.bodyScroll", in: app).exists)
        XCTAssertTrue(element("scheduleCalendar.dateTitle", in: app).label.contains("8월 3일"))
        XCTAssertTrue(element("scheduleCalendar.week.day.2026-08-09", in: app).exists)
        attach(app, name: "phase4a-week")
        attach(app, name: "phase4a-week-overlap")

        element("scheduleCalendar.week.day.2026-08-09", in: app).tap()
        XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 3))
        XCTAssertTrue(element("scheduleCalendar.dateTitle", in: app).label.contains("2026년 8월 9일"))
    }

    func testWeekHeaderAndAllDayStayFixedWhileOnlyTimelineMovesVertically() {
        let app = launchFixture(additionalArguments: ["-scheduleCalendarFixtureWeek"])

        let header = element("scheduleCalendar.week.day.2026-08-09", in: app)
        let allDay = element("scheduleCalendar.week.allDayLane.2026-08-09", in: app)
        let timed = element("scheduleCalendar.block.\(appleBlockID)", in: app)
        let timeline = element("scheduleCalendar.week.timedVerticalScroll", in: app)
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        XCTAssertTrue(allDay.waitForExistence(timeout: 3))
        XCTAssertTrue(timed.waitForExistence(timeout: 3))
        XCTAssertTrue(timeline.exists)

        let headerY = header.frame.minY
        let allDayY = allDay.frame.minY
        let timedY = timed.frame.minY
        timeline.swipeUp(velocity: .slow)

        XCTAssertEqual(header.frame.minY, headerY, accuracy: 3)
        XCTAssertEqual(allDay.frame.minY, allDayY, accuracy: 3)
        XCTAssertLessThan(timed.frame.minY, timedY - 10)
        attach(app, name: "phase4d-week-fixed-all-day")
    }

    func testWeekManualScrollCrossesBoundaryAndArrowUsesSameViewport() {
        let app = launchFixture(additionalArguments: ["-scheduleCalendarFixtureWeek"])
        let horizontal = element("scheduleCalendar.week.horizontalScroll", in: app)
        let title = element("scheduleCalendar.dateTitle", in: app)
        XCTAssertTrue(horizontal.waitForExistence(timeout: 5))
        XCTAssertTrue(title.label.contains("8월 3일"))

        horizontal.swipeLeft(velocity: .slow)
        let nextWeek = NSPredicate(format: "label CONTAINS %@", "8월 10일")
        expectation(for: nextWeek, evaluatedWith: title)
        waitForExpectations(timeout: 5)

        element("scheduleCalendar.next", in: app).tap()
        let followingWeek = NSPredicate(format: "label CONTAINS %@", "8월 17일")
        expectation(for: followingWeek, evaluatedWith: title)
        waitForExpectations(timeout: 5)
        attach(app, name: "phase4e-week-continuous-navigation")
    }

    /// 2026-11-23, seen on a simulator: Plan's 주 named one week in its header and showed the columns of
    /// another. After < under "11월 16일 – 11월 22일" the columns were 8, 9, 10; after > under
    /// "11월 23일 – 11월 29일" they were 30 and 1. An arrow loads five new weeks around the one it steps
    /// to, and the horizontal scroll kept its point offset (and its slide, still running) into them, so
    /// that offset showed a date a week away. The fixture's selected date is Sunday August 9, so the
    /// first column is that Sunday and each arrow moves it by a week; the column a week off must not
    /// be in view.
    func testWeekArrowsKeepTheSelectedDateAsTheFirstColumn() {
        let app = launchFixture(additionalArguments: ["-scheduleCalendarFixtureWeek"])
        XCTAssertTrue(element("scheduleCalendar.week.horizontalScroll", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(waitForCalendarTitle("8월 3일 – 8월 9일", in: app))
        assertWeekFirstColumn(
            "2026-08-09", notShowing: ["2026-08-02", "2026-08-16"], in: app, "on opening"
        )

        // The vertical offset the week keeps is the same after the arrows.
        element("scheduleCalendar.week.timedVerticalScroll", in: app).swipeUp(velocity: .slow)
        let hour = element("scheduleCalendar.week.hour.12", in: app)
        XCTAssertTrue(hour.exists)
        let hourY = hour.frame.minY

        element("scheduleCalendar.next", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("8월 10일 – 8월 16일", in: app))
        assertWeekFirstColumn(
            "2026-08-16", notShowing: ["2026-08-09", "2026-08-23"], in: app, "after >"
        )
        attach(app, name: "b36-week-fixture-after-next")

        element("scheduleCalendar.previous", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("8월 3일 – 8월 9일", in: app))
        attach(app, name: "b36-week-fixture-after-previous")
        assertWeekFirstColumn(
            "2026-08-09", notShowing: ["2026-08-02", "2026-08-16"], in: app, "after < back to the opening week"
        )

        element("scheduleCalendar.previous", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("7월 27일 – 8월 2일", in: app))
        assertWeekFirstColumn(
            "2026-08-02", notShowing: ["2026-07-26", "2026-08-09"], in: app, "after < past the opening week"
        )
        XCTAssertEqual(hour.frame.minY, hourY, accuracy: 2, "The vertical offset changed with the arrows")
    }

    /// The week reached from 일 on a Monday, as in the report (Monday 11월 23일): the header names that
    /// Monday's week, so the first column is that Monday, not the Sunday before it, and < and > keep it
    /// the Monday of the week they name.
    func testWeekReachedFromDayAndItsArrowsStartAtTheWeekTheHeaderNames() {
        let app = launchFixture()
        XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 5))
        element("scheduleCalendar.next", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 10일", in: app))
        element("scheduleCalendar.mode", in: app).buttons["주"].tap()
        XCTAssertTrue(waitForCalendarTitle("8월 10일 – 8월 16일", in: app))
        assertWeekFirstColumn(
            "2026-08-10", notShowing: ["2026-08-09", "2026-08-17"], in: app, "on opening 주 from 일"
        )
        attach(app, name: "b36-week-from-day-on-opening")

        element("scheduleCalendar.previous", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("8월 3일 – 8월 9일", in: app))
        attach(app, name: "b36-week-from-day-after-previous")
        assertWeekFirstColumn(
            "2026-08-03", notShowing: ["2026-08-02", "2026-08-10"], in: app, "after <"
        )

        element("scheduleCalendar.next", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("8월 10일 – 8월 16일", in: app))
        attach(app, name: "b36-week-from-day-after-next")
        assertWeekFirstColumn(
            "2026-08-10", notShowing: ["2026-08-03", "2026-08-17"], in: app, "after > back"
        )

        element("scheduleCalendar.next", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("8월 17일 – 8월 23일", in: app))
        assertWeekFirstColumn(
            "2026-08-17", notShowing: ["2026-08-10", "2026-08-24"], in: app, "after > again"
        )

        // Out to 일 and back to 주 on another date: the columns start at that date, not where the
        // week was left (the first column was the one 주 last showed, 8월 17일).
        element("scheduleCalendar.mode", in: app).buttons["일"].tap()
        XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 5))
        for _ in 0..<3 {
            element("scheduleCalendar.next", in: app).tap()
        }
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 20일", in: app))
        element("scheduleCalendar.mode", in: app).buttons["주"].tap()
        XCTAssertTrue(waitForCalendarTitle("8월 17일 – 8월 23일", in: app))
        assertWeekFirstColumn(
            "2026-08-20", notShowing: ["2026-08-17", "2026-08-27"], in: app, "on opening 주 again from 일"
        )
    }

    /// 주 → 일 → 주 with no date change (2026-11-23, seen on the review device): 주 was left with the
    /// anchor on the selected date, so opening it again assigned the same date and nothing moved. The
    /// columns started two before the selected date, which stood third and cut off, under the header of
    /// its own week. Every opening puts the selected date's column first: a Monday three times, and
    /// today (Sunday in the fixture, reached with 오늘 in 일) twice.
    func testWeekReopenedFromDayOnTheSameDateStartsAtTheSelectedDatesColumn() {
        let app = launchFixture()
        XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 5))
        element("scheduleCalendar.next", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 10일", in: app))
        for opening in 1...3 {
            element("scheduleCalendar.mode", in: app).buttons["주"].tap()
            XCTAssertTrue(waitForCalendarTitle("8월 10일 – 8월 16일", in: app))
            attach(app, name: "b36-week-reopened-monday-\(opening)")
            assertWeekFirstColumn(
                "2026-08-10", notShowing: ["2026-08-08", "2026-08-09", "2026-08-17"], in: app,
                "opening \(opening) of 주 on Monday August 10"
            )
            element("scheduleCalendar.mode", in: app).buttons["일"].tap()
            XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 5))
            XCTAssertTrue(waitForCalendarTitle("2026년 8월 10일", in: app))
        }

        element("scheduleCalendar.today", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 9일", in: app))
        for opening in 1...2 {
            element("scheduleCalendar.mode", in: app).buttons["주"].tap()
            XCTAssertTrue(waitForCalendarTitle("8월 3일 – 8월 9일", in: app))
            attach(app, name: "b36-week-reopened-today-\(opening)")
            assertWeekFirstColumn(
                "2026-08-09", notShowing: ["2026-08-07", "2026-08-08", "2026-08-16"], in: app,
                "opening \(opening) of 주 on today, Sunday August 9, after 오늘"
            )
            element("scheduleCalendar.mode", in: app).buttons["일"].tap()
            XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 5))
            XCTAssertTrue(waitForCalendarTitle("2026년 8월 9일", in: app))
        }
    }

    /// 오늘 from weeks that are not among the loaded ones: the days around today replace them, and the
    /// first column is today's.
    func testWeekTodayFromAnotherPeriodStartsAtTodaysColumn() {
        let app = launchFixture(additionalArguments: ["-scheduleCalendarFixtureWeek"])
        XCTAssertTrue(element("scheduleCalendar.week.horizontalScroll", in: app).waitForExistence(timeout: 5))
        for title in ["8월 10일 – 8월 16일", "8월 17일 – 8월 23일", "8월 24일 – 8월 30일"] {
            element("scheduleCalendar.next", in: app).tap()
            XCTAssertTrue(waitForCalendarTitle(title, in: app))
        }
        assertWeekFirstColumn(
            "2026-08-30", notShowing: ["2026-08-23", "2026-09-06"], in: app, "three weeks on"
        )

        element("scheduleCalendar.today", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("8월 3일 – 8월 9일", in: app))
        assertWeekFirstColumn(
            "2026-08-09", notShowing: ["2026-08-02", "2026-08-16"], in: app, "after 오늘"
        )
    }

    /// The Week loads five weeks, and a drag that reaches the first or the last of them has the view model
    /// load the days around the date it reached (from August 17 on, in the fixture). Those replaced the
    /// loaded days under a scroll that was still moving: the same offset then named a date two weeks on,
    /// which was loaded around in turn, and so on (2026-11-23: the fifth swipe took the first column from
    /// August 16 to a date a year on). Each swipe now moves the first column a day or two, and the header
    /// names its week. Six swipes go on past the last week, eight come back over the first.
    func testWeekManualScrollAcrossTheEdgeOfTheLoadedWeeksKeepsHeaderAndColumnsTogether() {
        let app = launchFixture(additionalArguments: ["-scheduleCalendarFixtureWeek"])
        let horizontal = element("scheduleCalendar.week.horizontalScroll", in: app)
        let title = element("scheduleCalendar.dateTitle", in: app)
        XCTAssertTrue(horizontal.waitForExistence(timeout: 5))
        var previous = "2026-08-09"
        for swipe in 1...14 {
            let forward = swipe <= 6
            let moment = "Swipe \(forward ? "left" : "right") \(forward ? swipe : swipe - 6)"
            if forward {
                horizontal.swipeLeft(velocity: .slow)
            } else {
                horizontal.swipeRight(velocity: .slow)
            }
            let columns = settledWeekColumns(in: app)
            let shown = columns.map { "\($0.date)@\($0.left)" }.joined(separator: ", ")
            guard let first = columns.first(where: { abs($0.left) <= 4 })?.date else {
                XCTFail("\(moment): no column at the left edge, the columns are \(shown)")
                return
            }
            let moved = days(from: previous, to: first) * (forward ? 1 : -1)
            XCTAssertTrue(
                (1...4).contains(moved),
                "\(moment) moved the first column from \(previous) to \(first), the columns are \(shown)"
            )
            XCTAssertTrue(
                title.label.contains(weekTitle(containing: first)),
                "\(moment): the header says \(title.label) over the first column \(first)"
            )
            previous = first
        }
        attach(app, name: "b36-week-manual-scroll-back-over-the-edge")
    }

    func testWeekCompactRailKeepsAllDayAndAccessibleHourLabels() {
        let app = launchFixture(additionalArguments: ["-scheduleCalendarFixtureWeek"])
        let allDay = element("scheduleCalendar.week.allDayRail", in: app)
        let midnight = element("scheduleCalendar.week.hour.0", in: app)
        let hourRail = element("scheduleCalendar.week.hourRail", in: app)
        let horizontal = element("scheduleCalendar.week.horizontalScroll", in: app)
        XCTAssertTrue(allDay.waitForExistence(timeout: 5))
        XCTAssertEqual(allDay.label, "메모")
        XCTAssertTrue(midnight.exists)
        XCTAssertEqual(midnight.label, "0시")
        XCTAssertEqual(midnight.value as? String, "00:00")
        XCTAssertTrue(hourRail.exists)
        XCTAssertLessThanOrEqual(hourRail.frame.width, 50)
        XCTAssertGreaterThanOrEqual(allDay.frame.minX, hourRail.frame.minX)
        XCTAssertLessThanOrEqual(allDay.frame.maxX, hourRail.frame.maxX)
        XCTAssertGreaterThan(horizontal.frame.width, app.frame.width * 0.8)
        attach(app, name: "phase4f-week-compact-hhmm-rail")
    }

    func testEmptyDayHasExplicitState() {
        let app = launchFixture(additionalArguments: ["-scheduleCalendarFixtureEmpty"])
        XCTAssertTrue(app.staticTexts["이 날은 일정이 없어요."].waitForExistence(timeout: 5))
        attach(app, name: "phase4a-empty-day")
    }

    func testDayRemainsReadableInDarkModeAndAccessibilityText() {
        let app = launchFixture(additionalArguments: [
            "-AppleInterfaceStyle",
            "Dark",
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityExtraExtraLarge",
        ])
        XCTAssertTrue(app.navigationBars["캘린더"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("scheduleCalendar.today", in: app).exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        attach(app, name: "phase4a-day-dark-mode")
    }

    func testYearOpensTheTappedMonthInMonth() {
        let app = launchFixture()
        XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 5))
        app.segmentedControls["scheduleCalendar.mode"].buttons["년"].tap()
        XCTAssertTrue(element("scheduleCalendar.year", in: app).waitForExistence(timeout: 3))
        let title = element("scheduleCalendar.dateTitle", in: app)
        XCTAssertTrue(title.label.contains("2026년"))

        // 10월's pages reach back to August, the month of the selected date. The pager starts on
        // 10월 all the same, and nothing moves it to the first of its pages (2026-11-30).
        element("scheduleCalendar.year.month.10", in: app).tap()
        XCTAssertTrue(element("scheduleCalendar.month.grid", in: app).waitForExistence(timeout: 3))
        XCTAssertFalse(waitForLabel(title, containing: "2026년 8월", timeout: 2))
        XCTAssertTrue(title.label.contains("2026년 10월"), title.label)
    }

    func testMonthGridDateNavigationAndReturnContext() {
        let app = launchFixture(additionalArguments: ["-scheduleCalendarFixtureMonth"])

        XCTAssertTrue(app.navigationBars["캘린더"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("scheduleCalendar.month.grid", in: app).exists)
        XCTAssertTrue(element("scheduleCalendar.dateTitle", in: app).label.contains("2026년 8월"))
        XCTAssertTrue(element("scheduleCalendar.month.day.2026-07-27", in: app).exists)
        let selected = element("scheduleCalendar.month.day.2026-08-09", in: app)
        XCTAssertTrue(selected.label.contains("오늘"))
        XCTAssertTrue(selected.label.contains("선택됨"))
        attach(app, name: "phase4c-month")

        element("scheduleCalendar.month.day.2026-08-10", in: app).tap()
        XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 3))
        XCTAssertTrue(element("scheduleCalendar.dateTitle", in: app).label.contains("2026년 8월 10일"))
        XCTAssertTrue(element("scheduleCalendar.returnToMonth", in: app).exists)

        element("scheduleCalendar.returnToMonth", in: app).tap()
        XCTAssertTrue(element("scheduleCalendar.month.grid", in: app).waitForExistence(timeout: 3))
        XCTAssertTrue(element("scheduleCalendar.dateTitle", in: app).label.contains("2026년 8월"))
    }

    func testMonthPreviousNextTodayAndFiveHundredFixture() {
        let app = launchFixture(additionalArguments: [
            "-scheduleCalendarFixtureMonth",
            "-scheduleCalendarFixtureScale500",
        ])

        XCTAssertTrue(element("scheduleCalendar.month.grid", in: app).waitForExistence(timeout: 5))
        let today = element("scheduleCalendar.month.day.2026-08-09", in: app)
        XCTAssertTrue(today.label.contains("메모 1개"))
        XCTAssertFalse(today.label.contains("시간 일정"))
        // At most the five 메모 are built as bars, and none of the 500 timed blocks.
        let titles = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@",
            "scheduleCalendar.month.memoBar.", "월간 날짜 일정"
        ))
        XCTAssertGreaterThan(titles.count, 0)
        XCTAssertLessThanOrEqual(titles.count, 5)

        let timedOnly = element("scheduleCalendar.month.day.2026-08-10", in: app)
        XCTAssertFalse(timedOnly.label.contains("일정"))
        timedOnly.tap()
        XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 3))
        XCTAssertTrue(
            app.buttons.matching(
                NSPredicate(format: "label CONTAINS %@", "월간 검증 시간 일정")
            ).firstMatch.waitForExistence(timeout: 3)
        )
        element("scheduleCalendar.returnToMonth", in: app).tap()
        XCTAssertTrue(element("scheduleCalendar.month.grid", in: app).waitForExistence(timeout: 3))

        element("scheduleCalendar.previous", in: app).tap()
        XCTAssertTrue(element("scheduleCalendar.dateTitle", in: app).label.contains("2026년 7월"))
        element("scheduleCalendar.next", in: app).tap()
        XCTAssertTrue(element("scheduleCalendar.dateTitle", in: app).label.contains("2026년 8월"))
        element("scheduleCalendar.today", in: app).tap()
        XCTAssertTrue(element("scheduleCalendar.month.day.2026-08-09", in: app).label.contains("오늘"))
        attach(app, name: "phase4c-month-500")
    }

    func testMonthInteractivePagerSharesArrowTodayAndDateTapState() {
        let app = launchFixture(additionalArguments: ["-scheduleCalendarFixtureMonth"])
        let pager = element("scheduleCalendar.month.pager", in: app)
        XCTAssertTrue(pager.waitForExistence(timeout: 5))

        pager.swipeLeft(velocity: .slow)
        XCTAssertTrue(waitForCalendarTitle("2026년 9월", in: app))
        element("scheduleCalendar.previous", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("2026년 8월", in: app))
        pager.swipeRight(velocity: .slow)
        XCTAssertTrue(waitForCalendarTitle("2026년 7월", in: app))
        element("scheduleCalendar.today", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("2026년 8월", in: app))

        let day = element("scheduleCalendar.month.day.2026-08-10", in: app)
        XCTAssertTrue(day.waitForExistence(timeout: 3))
        day.tap()
        XCTAssertTrue(element("scheduleCalendar.day.pager", in: app).waitForExistence(timeout: 3))
        XCTAssertTrue(waitForCalendarTitle("2026년 8월 10일", in: app))
        attach(app, name: "phase5f31-month-native-paging")
    }

    func testMonthPagingChangesDisplayWithoutRepeatingSelectedDayOfMonth() {
        let app = launchFixture(additionalArguments: [
            "-scheduleCalendarFixtureMonth",
            "-scheduleCalendarFixtureSelectedAugust19",
        ])
        let pager = element("scheduleCalendar.month.pager", in: app)
        XCTAssertTrue(pager.waitForExistence(timeout: 5))
        XCTAssertTrue(
            element("scheduleCalendar.month.day.2026-08-19", in: app)
                .label.contains("선택됨")
        )

        pager.swipeLeft(velocity: .slow)
        XCTAssertTrue(waitForCalendarTitle("2026년 9월", in: app))
        XCTAssertFalse(
            element("scheduleCalendar.month.day.2026-09-19", in: app)
                .label.contains("선택됨")
        )
        element("scheduleCalendar.next", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("2026년 10월", in: app))
        XCTAssertFalse(
            element("scheduleCalendar.month.day.2026-10-19", in: app)
                .label.contains("선택됨")
        )
        element("scheduleCalendar.next", in: app).tap()
        XCTAssertTrue(waitForCalendarTitle("2026년 11월", in: app))
        XCTAssertFalse(
            element("scheduleCalendar.month.day.2026-11-19", in: app)
                .label.contains("선택됨")
        )
        attach(app, name: "phase5f32-month-exact-selection")
    }

    func testMonthRemainsReadableInDarkModeAndAccessibilityText() {
        let app = launchFixture(additionalArguments: [
            "-scheduleCalendarFixtureMonth",
            "-AppleInterfaceStyle",
            "Dark",
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityExtraExtraLarge",
        ])
        XCTAssertTrue(element("scheduleCalendar.month.grid", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(
            element("scheduleCalendar.month.day.2026-08-09", in: app)
                .label.contains("메모 1개")
        )
        XCTAssertFalse(app.alerts.firstMatch.exists)
        attach(app, name: "phase4c-month-dark-accessibility")
    }

    /// The week reached from 일 draws today's column, current-time line included (2026-11-20). With
    /// its columns in a LazyHStack, the column under the header stayed blank after 일 → 주: no hour
    /// lines, no blocks, and no amber line. Launching straight into 주 did not show it.
    func testWeekReachedFromDayDrawsTodaysCurrentTimeLine() {
        let app = launchFixture(additionalArguments: ["-AppleInterfaceStyle", "Dark"])
        XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 5))
        element("scheduleCalendar.mode", in: app).buttons["주"].tap()
        let today = element("scheduleCalendar.week.day.2026-08-09", in: app)
        let timeline = element("scheduleCalendar.week.timedVerticalScroll", in: app)
        XCTAssertTrue(today.waitForExistence(timeout: 5))
        XCTAssertTrue(timeline.waitForExistence(timeout: 5))
        sleep(2)
        // The week opens at 09:00, two hours before 11:15, so the line is in view.
        let column = CGRect(
            x: today.frame.minX, y: timeline.frame.minY,
            width: today.frame.width, height: timeline.frame.height
        )
        let shot = XCUIScreen.main.screenshot()
        attach(app, name: "b17-week-from-day-current-time")
        XCTAssertGreaterThan(shot.amberPixelCount(in: column), 200, "No current-time line on today's column")
    }

    /// 2026-11-20: a 메모 over several days is one bar across its days. 부산 무아 is Sunday August 9 and
    /// Monday the 10th, the first two columns of the week; 연극 준비 is three days from Sunday and
    /// lies over it, so the shortest 메모 that day, 발매 준비 주간, is left to the count.
    func testWeekDrawsAMultiDayMemoAsOneBarAcrossItsDays() {
        let app = launchFixture(additionalArguments: [
            "-scheduleCalendarFixtureWeek",
            "-scheduleCalendarFixtureMemos",
        ])
        let busan = element("scheduleCalendar.week.memoBar.\(busanMemoID)", in: app)
        let play = element("scheduleCalendar.week.memoBar.\(playMemoID)", in: app)
        let sunday = element("scheduleCalendar.week.day.2026-08-09", in: app)
        let monday = element("scheduleCalendar.week.day.2026-08-10", in: app)
        XCTAssertTrue(busan.waitForExistence(timeout: 5))
        XCTAssertTrue(play.exists)
        XCTAssertTrue(sunday.exists)
        XCTAssertTrue(monday.exists)

        // One element for the 메모, whose frame runs from the left of Sunday's column across Monday's
        // (two 156pt columns, 4pt clear at each end), under the date buttons and as high as the
        // compact cards were. Monday's date button is only as wide as its text, so the columns are
        // measured from Sunday's selected one, which fills its column.
        XCTAssertEqual(memoBars(inWeek: busanMemoID, in: app).count, 1)
        XCTAssertEqual(busan.frame.minX, sunday.frame.minX, accuracy: 3)
        XCTAssertEqual(busan.frame.width, 2 * 156 - 8, accuracy: 3)
        XCTAssertEqual(sunday.frame.width, 156 - 8, accuracy: 3)
        XCTAssertGreaterThan(monday.frame.midX, sunday.frame.maxX)
        XCTAssertLessThan(monday.frame.midX, busan.frame.maxX)
        XCTAssertEqual(busan.frame.height, 26, accuracy: 1)
        XCTAssertGreaterThan(busan.frame.minY, sunday.frame.maxY)

        // The longer 연극 준비 takes the top row and starts where 부산 무아 does; each row is 26pt
        // with 5pt between. It runs on past Monday's column into Tuesday's.
        XCTAssertEqual(play.frame.minX, busan.frame.minX, accuracy: 1)
        XCTAssertGreaterThan(play.frame.maxX, busan.frame.maxX + 100)
        XCTAssertEqual(busan.frame.minY - play.frame.minY, 31, accuracy: 1)

        // Three 메모 on Sunday: the two longer ones are drawn, and the shortest is behind the count,
        // which is no card of its own.
        XCTAssertFalse(element("scheduleCalendar.week.memoBar.\(launchMemoID)", in: app).exists)
        XCTAssertTrue(app.staticTexts["메모 1개 더 있음"].exists)
        XCTAssertEqual(
            element("scheduleCalendar.week.allDayLane.2026-08-09", in: app).label,
            "메모 3개"
        )
        XCTAssertEqual(
            busan.label,
            "부산 무아, 메모, 8월 9일부터 8월 10일까지"
        )
        attach(app, name: "memo-week-multi-day-bars")

        // A tap on the bar opens the 메모's detail: its own dates, no time, no 종일 row.
        busan.tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "2026년 8월 9일 – 2026년 8월 10일")
        ).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["계획 시간"].exists)
        XCTAssertFalse(app.staticTexts["종일"].exists)
        attach(app, name: "memo-detail")
    }

    /// The week reached from 일 once drew nothing in its lazy rows (2026-11-20), so the bars are
    /// checked there too, with the same frame as when the week is the first screen.
    func testWeekReachedFromDayDrawsTheMemoBars() {
        let app = launchFixture(additionalArguments: [
            "-AppleInterfaceStyle", "Dark",
            "-scheduleCalendarFixtureMemos",
        ])
        XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 5))
        element("scheduleCalendar.mode", in: app).buttons["주"].tap()
        let busan = element("scheduleCalendar.week.memoBar.\(busanMemoID)", in: app)
        let sunday = element("scheduleCalendar.week.day.2026-08-09", in: app)
        let monday = element("scheduleCalendar.week.day.2026-08-10", in: app)
        XCTAssertTrue(busan.waitForExistence(timeout: 5))
        XCTAssertTrue(sunday.waitForExistence(timeout: 5))
        XCTAssertTrue(monday.exists)
        XCTAssertEqual(busan.frame.minX, sunday.frame.minX, accuracy: 3)
        XCTAssertEqual(busan.frame.width, 2 * 156 - 8, accuracy: 3)
        XCTAssertGreaterThan(monday.frame.midX, sunday.frame.maxX)
        XCTAssertLessThan(monday.frame.midX, busan.frame.maxX)
        XCTAssertGreaterThan(busan.frame.minY, sunday.frame.maxY)
        XCTAssertTrue(element("scheduleCalendar.week.memoBar.\(playMemoID)", in: app).exists)
        XCTAssertTrue(app.staticTexts["메모 1개 더 있음"].exists)
        // The bars are in the picture, not only in the tree: the bar's own pixels differ from the
        // canvas next to it, which is not so where nothing is drawn.
        sleep(1)
        let shot = XCUIScreen.main.screenshot()
        let canvas = shot.meanColor(in: CGRect(
            x: busan.frame.minX, y: busan.frame.maxY + 8, width: 40, height: 3
        ))
        let inside = shot.meanColor(in: CGRect(
            x: busan.frame.minX + busan.frame.width / 2, y: busan.frame.minY + 11, width: 60, height: 4
        ))
        XCTAssertGreaterThan(
            abs(inside.red - canvas.red) + abs(inside.green - canvas.green) + abs(inside.blue - canvas.blue),
            8,
            "No bar is drawn where 부산 무아 is"
        )
        attach(app, name: "memo-week-after-day-to-week")
    }

    /// In the Month view each 메모 is one bar for every week row it touches: 팀 워크숍 is Wednesday
    /// through Friday of one week, and 여름 휴가 is Friday the 14th through Tuesday the 18th, so
    /// it is a bar to Sunday and a new bar from Monday. A 메모 ranks by its own length in every week
    /// row, not by the part of it the row shows.
    func testMonthDrawsOneBarForEachWeekRowAMemoTouches() {
        let app = launchFixture(additionalArguments: [
            "-scheduleCalendarFixtureMonth",
            "-scheduleCalendarFixtureMemos",
        ])
        XCTAssertTrue(element("scheduleCalendar.month.grid", in: app).waitForExistence(timeout: 5))

        let workshop = memoBars(inMonth: workshopMemoID, in: app)
        XCTAssertEqual(workshop.count, 1)
        let wednesday = element("scheduleCalendar.month.day.2026-08-12", in: app)
        let friday = element("scheduleCalendar.month.day.2026-08-14", in: app)
        let bar = workshop.firstMatch
        // One bar across three cells, inside the cells, under the day number.
        XCTAssertEqual(bar.frame.minX, wednesday.frame.minX + 2, accuracy: 2)
        XCTAssertEqual(bar.frame.maxX, friday.frame.maxX - 2, accuracy: 2)
        XCTAssertGreaterThan(bar.frame.minY, wednesday.frame.minY + 28)
        XCTAssertLessThan(bar.frame.maxY, wednesday.frame.maxY)

        let vacation = memoBars(inMonth: vacationMemoID, in: app)
        XCTAssertEqual(vacation.count, 2)
        let head = element("scheduleCalendar.month.memoBar.\(vacationMemoID).2026-08-14", in: app)
        let tail = element("scheduleCalendar.month.memoBar.\(vacationMemoID).2026-08-17", in: app)
        XCTAssertTrue(head.exists)
        XCTAssertTrue(tail.exists)
        let sunday16 = element("scheduleCalendar.month.day.2026-08-16", in: app)
        let monday17 = element("scheduleCalendar.month.day.2026-08-17", in: app)
        let tuesday18 = element("scheduleCalendar.month.day.2026-08-18", in: app)
        // Rounded where it starts, and to the edge of Sunday's cell where it goes on.
        XCTAssertEqual(head.frame.minX, friday.frame.minX + 2, accuracy: 2)
        XCTAssertEqual(head.frame.maxX, sunday16.frame.maxX, accuracy: 2)
        // The new bar starts at the edge of Monday's cell and ends inside Tuesday's, in the row below.
        XCTAssertEqual(tail.frame.minX, monday17.frame.minX, accuracy: 2)
        XCTAssertEqual(tail.frame.maxX, tuesday18.frame.maxX - 2, accuracy: 2)
        XCTAssertGreaterThan(tail.frame.minY, head.frame.maxY)
        XCTAssertEqual(head.label, "여름 휴가, 메모, 8월 14일부터 8월 18일까지")
        XCTAssertEqual(tail.label, head.label)

        // 부산 무아 and 연극 준비 cross the Monday the same way, from Sunday the 9th, so each has a bar in
        // both rows it touches. On that Sunday the longest, 연극 준비 (three days), takes the top row, 부산
        // 무아 (two) the next, and 발매 준비 주간 (one) is the "+1": it has no bar in the Month at all.
        XCTAssertEqual(memoBars(inMonth: busanMemoID, in: app).count, 2)
        XCTAssertEqual(memoBars(inMonth: playMemoID, in: app).count, 2)
        XCTAssertEqual(memoBars(inMonth: launchMemoID, in: app).count, 0)
        let play9 = element("scheduleCalendar.month.memoBar.\(playMemoID).2026-08-09", in: app)
        let busan9 = element("scheduleCalendar.month.memoBar.\(busanMemoID).2026-08-09", in: app)
        let play10 = element("scheduleCalendar.month.memoBar.\(playMemoID).2026-08-10", in: app)
        let busan10 = element("scheduleCalendar.month.memoBar.\(busanMemoID).2026-08-10", in: app)
        XCTAssertTrue(play9.exists && busan9.exists && play10.exists && busan10.exists)
        // The same ranking in both rows: 연극 준비 above 부산 무아, one bar step apart (14pt and 2pt).
        XCTAssertEqual(busan9.frame.minY - play9.frame.minY, 16, accuracy: 1)
        XCTAssertEqual(busan10.frame.minY - play10.frame.minY, 16, accuracy: 1)
        // In the week of the 10th 여름 휴가 (five days) and 연극 준비 share the top row, and 팀 워크숍
        // (on Friday it meets 여름 휴가) shares the second with 부산 무아.
        XCTAssertEqual(play10.frame.minY, head.frame.minY, accuracy: 1)
        XCTAssertEqual(bar.frame.minY, busan10.frame.minY, accuracy: 1)
        XCTAssertEqual(bar.frame.minY - head.frame.minY, 16, accuracy: 1)

        // Sunday the 9th holds three 메모, so its cell has room for the count under two rows.
        let ninth = element("scheduleCalendar.month.day.2026-08-09", in: app)
        XCTAssertTrue(ninth.label.contains("메모 3개"))
        XCTAssertGreaterThan(
            ninth.frame.height,
            element("scheduleCalendar.month.day.2026-08-10", in: app).frame.height + 3
        )
        attach(app, name: "memo-month-multi-day-bars")
    }

    /// 박건, 2026-12-02: a tap on a bar of the Month opens its 메모's detail, on any day the bar covers and
    /// in either week it is drawn in, and a tap anywhere else in a cell still opens that day. A bar is 14pt
    /// high, and its taps reach 28pt where the week has room.
    func testMonthOpensTheTappedMemoAndElsewhereTheDay() {
        let app = launchFixture(additionalArguments: [
            "-scheduleCalendarFixtureMonth",
            "-scheduleCalendarFixtureMemos",
        ])
        XCTAssertTrue(element("scheduleCalendar.month.grid", in: app).waitForExistence(timeout: 5))
        let workshop = memoBars(inMonth: workshopMemoID, in: app).firstMatch
        XCTAssertTrue(workshop.waitForExistence(timeout: 3))
        XCTAssertEqual(workshop.elementType, .button)
        XCTAssertEqual(workshop.label, "팀 워크숍, 메모, 8월 12일부터 8월 14일까지")

        // Its first, middle, and last day.
        for part in [0.06, 0.5, 0.94] {
            workshop.coordinate(withNormalizedOffset: CGVector(dx: part, dy: 0.5)).tap()
            assertMemoDetail("팀 워크숍", "2026년 8월 12일 – 2026년 8월 14일", in: app)
        }
        // 여름 휴가 has a bar in two weeks, and both open it.
        let head = element("scheduleCalendar.month.memoBar.\(vacationMemoID).2026-08-14", in: app)
        let tail = element("scheduleCalendar.month.memoBar.\(vacationMemoID).2026-08-17", in: app)
        for bar in [head, tail] {
            bar.tap()
            assertMemoDetail("여름 휴가", "2026년 8월 14일 – 2026년 8월 18일", in: app)
        }
        // On Friday it lies right over 팀 워크숍, and each opens its own.
        let friday = element("scheduleCalendar.month.day.2026-08-14", in: app)
        func tapFriday(at bar: XCUIElement) {
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: friday.frame.midX, dy: bar.frame.midY)).tap()
        }
        tapFriday(at: head)
        assertMemoDetail("여름 휴가", "2026년 8월 14일 – 2026년 8월 18일", in: app)
        tapFriday(at: workshop)
        assertMemoDetail("팀 워크숍", "2026년 8월 12일 – 2026년 8월 14일", in: app)

        // Nothing is under the bar of the 17th, so a tap 5pt below it is still the bar's.
        tail.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 0, dy: 5)).tap()
        assertMemoDetail("여름 휴가", "2026년 8월 14일 – 2026년 8월 18일", in: app)

        // The day number above a bar, the free room under one, a day with no bar, and the "+1" under two
        // all open the day.
        let seventeenth = element("scheduleCalendar.month.day.2026-08-17", in: app)
        XCTAssertTrue(seventeenth.label.contains("8월 17일"), seventeenth.label)
        let ninth = element("scheduleCalendar.month.day.2026-08-09", in: app)
        let twentieth = element("scheduleCalendar.month.day.2026-08-20", in: app)
        for (cell, point, title) in [
            (seventeenth, CGVector(dx: 0.3, dy: 0.18), "2026년 8월 17일"),
            (seventeenth, CGVector(dx: 0.5, dy: 0.92), "2026년 8월 17일"),
            (twentieth, CGVector(dx: 0.5, dy: 0.5), "2026년 8월 20일"),
            (ninth, CGVector(dx: 0.15, dy: 0.87), "2026년 8월 9일"),
        ] {
            cell.coordinate(withNormalizedOffset: point).tap()
            XCTAssertTrue(element("scheduleCalendar.day.timeline", in: app).waitForExistence(timeout: 3), title)
            XCTAssertTrue(waitForCalendarTitle(title, in: app))
            XCTAssertFalse(app.navigationBars["일정 상세"].exists)
            element("scheduleCalendar.returnToMonth", in: app).tap()
            XCTAssertTrue(element("scheduleCalendar.month.grid", in: app).waitForExistence(timeout: 3))
        }
    }

    /// The detail of the 메모 `title` is open, with its own dates; closes it again.
    private func assertMemoDetail(
        _ title: String,
        _ dates: String,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForExistence(timeout: 3), file: file, line: line)
        XCTAssertEqual(element("scheduleCalendar.detail.title", in: app).label, title, file: file, line: line)
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", dates)
        ).firstMatch.exists, dates, file: file, line: line)
        app.buttons["scheduleCalendar.detail.close"].tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForNonExistence(timeout: 3), file: file, line: line)
    }

    private func memoBars(inWeek id: String, in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "scheduleCalendar.week.memoBar.\(id)"
        ))
    }

    private func memoBars(inMonth id: String, in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@", "scheduleCalendar.month.memoBar.\(id)"
        ))
    }

    /// A day column of the Week view that is in view: its date (`yyyy-mm-dd`) and how far its left edge
    /// is right of the left edge of the horizontal scroll.
    private struct WeekColumn: Equatable {
        let date: String
        let left: Int
    }

    /// The Week's columns that are at least partly in the horizontal scroll, left to right. A column is
    /// 156pt wide and its date button is centered in it, so the button's `midX` places the column.
    private func weekColumns(in app: XCUIApplication) -> [WeekColumn] {
        let scroll = element("scheduleCalendar.week.horizontalScroll", in: app).frame
        let prefix = "scheduleCalendar.week.day."
        let buttons = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@", prefix
        )).allElementsBoundByIndex
        return buttons.compactMap { button -> WeekColumn? in
            let left = button.frame.midX - 78 - scroll.minX
            guard left < scroll.width - 1, left + 156 > 1 else { return nil }
            return WeekColumn(
                date: String(button.identifier.dropFirst(prefix.count)),
                left: Int(left.rounded())
            )
        }.sorted { $0.left < $1.left }
    }

    /// The Week's columns once they stop moving: the same two reads 0.4s apart, so that a scroll that is
    /// still running or a window that is still loading is over.
    private func settledWeekColumns(in app: XCUIApplication) -> [WeekColumn] {
        var previous = weekColumns(in: app)
        for _ in 0..<15 {
            Thread.sleep(forTimeInterval: 0.4)
            let current = weekColumns(in: app)
            if current == previous { return current }
            previous = current
        }
        return previous
    }

    /// After the Week settles, `date` is the column at the left edge of the scroll, and none of `absent`
    /// is in view.
    private func assertWeekFirstColumn(
        _ date: String,
        notShowing absent: [String],
        in app: XCUIApplication,
        _ moment: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let columns = settledWeekColumns(in: app)
        let shown = columns.map { "\($0.date)@\($0.left)" }.joined(separator: ", ")
        XCTAssertEqual(
            columns.first { abs($0.left) <= 4 }?.date, date,
            "\(moment): the columns in view are \(shown)", file: file, line: line
        )
        for other in absent {
            XCTAssertFalse(
                columns.contains { $0.date == other },
                "\(moment): \(other) is in view, the columns are \(shown)", file: file, line: line
            )
        }
    }

    private var fixtureCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(_ key: String) -> Date {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        return fixtureCalendar.date(
            from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)
        )!
    }

    /// The days from `start` to `end`, both `yyyy-mm-dd`.
    private func days(from start: String, to end: String) -> Int {
        fixtureCalendar.dateComponents([.day], from: date(start), to: date(end)).day!
    }

    /// The Week's header text for the Monday-to-Sunday week that holds `key`, as the header writes it.
    private func weekTitle(containing key: String) -> String {
        let calendar = fixtureCalendar
        let monday = calendar.dateInterval(of: .weekOfYear, for: date(key))!.start
        let sunday = calendar.date(byAdding: .day, value: 6, to: monday)!
        func short(_ value: Date) -> String {
            let parts = calendar.dateComponents([.month, .day], from: value)
            return "\(parts.month!)월 \(parts.day!)일"
        }
        return "\(short(monday)) – \(short(sunday))"
    }

    private func launchFixture(additionalArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        let appearance = additionalArguments.contains("-AppleInterfaceStyle")
            ? []
            : ["-AppleInterfaceStyle", "Light"]
        app.launchArguments = ["-scheduleCalendarUITestFixture"] + appearance + additionalArguments
        app.launch()
        return app
    }

    private func attach(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    private func waitForLabel(
        _ element: XCUIElement,
        containing value: String,
        timeout: TimeInterval = 5
    ) -> Bool {
        let predicate = NSPredicate(format: "label CONTAINS %@", value)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    private func waitForCalendarTitle(
        _ value: String,
        in app: XCUIApplication,
        timeout: TimeInterval = 5
    ) -> Bool {
        waitForLabel(
            element("scheduleCalendar.dateTitle", in: app),
            containing: value,
            timeout: timeout
        )
    }

    private func swipeDay(
        in app: XCUIApplication,
        direction: DaySwipeDirection
    ) {
        let startX: CGFloat = direction == .next ? 0.85 : 0.15
        let endX: CGFloat = direction == .next ? 0.15 : 0.85
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: startX, dy: 0.32))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: endX, dy: 0.32))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
    }
}

private enum DaySwipeDirection {
    case previous
    case next
}
