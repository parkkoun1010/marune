import XCTest

/// Dragging on 일 and 주 as in Apple Calendar (박건, 2026-12-03), in the showcase at 14:30.
final class CalendarGridDragUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        launch(["-today.dayStyle", "timeline"])
    }

    private func launch(_ arguments: [String]) {
        app = XCUIApplication()
        app.launchArguments = [
            "-uiTestingInMemoryStore", "-todayShowcase",
            "-todayShowcaseNow", "14:30", "-todayShowcaseBase", "14:30",
            "-scheduleCalendar.zoom", "1",
            "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR",
        ] + arguments
        app.launch()
    }

    func testABlockDraggedInTheDayMovesAndComesBack() {
        let block = blockNamed("발표 연습")
        XCTAssertTrue(block.waitForExistence(timeout: 10))
        XCTAssertTrue(block.label.contains("17:15"), block.label)
        let start = block.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.7, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 64)), withVelocity: .slow, thenHoldForDuration: 0.3)

        let notice = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '발표 연습, '")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 8))
        XCTAssertEqual(notice.label, "발표 연습, 18:15–19:15")

        app.buttons["scheduleCalendar.edit.undo"].tap()
        XCTAssertTrue(blockNamed("발표 연습", at: "17:15").waitForExistence(timeout: 8))
    }

    func testTheLowerHandleMakesABlockLonger() {
        let block = blockNamed("발표 연습")
        XCTAssertTrue(block.waitForExistence(timeout: 10))
        block.press(forDuration: 0.7)
        let handle = element("scheduleCalendar.edit.end")
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["scheduleCalendar.edit.cancel"].exists)
        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 32)), withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.staticTexts["발표 연습, 17:15–18:45"].waitForExistence(timeout: 8))
    }

    func testAnEmptyPlaceHeldOpensTheFormOnItsTime() {
        let mixing = blockNamed("앨범 믹스")
        XCTAssertTrue(mixing.waitForExistence(timeout: 10))
        // 앨범 믹스 ends at 15:15, and 25 points under it, at 64 an hour, is 15:38.
        let empty = mixing.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 0, dy: 25))
        empty.press(forDuration: 0.8)
        XCTAssertTrue(element("directAdd.schedule.title").waitForExistence(timeout: 8))
        XCTAssertEqual(element("firstRun.clock.시작").value as? String, "15:30")
        XCTAssertEqual(element("firstRun.clock.종료").value as? String, "16:30")

        // The keyboard is in the name, and the form closes by itself on what was made.
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        element("directAdd.schedule.title").typeText("치과\n")
        app.buttons["생활"].firstMatch.tap()
        let submit = element("directAdd.schedule.submit")
        for _ in 0..<4 where !submit.isHittable { app.swipeUp() }
        submit.tap()
        XCTAssertTrue(element("directAdd.schedule.title").waitForNonExistence(timeout: 8))
        XCTAssertTrue(blockNamed("치과", at: "15:30").waitForExistence(timeout: 8))
        XCTAssertFalse(element("directAdd.success").exists)
    }

    func testABlockDraggedInTheWeekMovesToAnotherDay() {
        app.buttons["주"].firstMatch.tap()
        let block = blockNamed("발표 연습")
        XCTAssertTrue(block.waitForExistence(timeout: 10))
        let start = block.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.7, thenDragTo: start.withOffset(CGVector(dx: 130, dy: 0)), withVelocity: .slow, thenHoldForDuration: 0.3)
        let notice = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '발표 연습, '")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 8))
        XCTAssertTrue(notice.label.hasSuffix(" 17:15–18:15"), notice.label)
        XCTAssertTrue(notice.label.contains("요일"), notice.label)
    }

    func testAMemoDraggedInTheMonthMovesToAnotherDay() {
        app.buttons["월"].firstMatch.tap()
        let memo = app.buttons.matching(NSPredicate(
            format: "identifier CONTAINS '.memoBar.' AND label CONTAINS '가족 모임'"
        )).firstMatch
        XCTAssertTrue(memo.waitForExistence(timeout: 10))
        let start = memo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // One week down, so it stays in the month whatever day it is.
        let week = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'scheduleCalendar.month.day.'"))
            .firstMatch.frame.height
        start.press(forDuration: 0.7, thenDragTo: start.withOffset(CGVector(dx: 0, dy: week)), withVelocity: .slow, thenHoldForDuration: 0.3)
        let notice = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '가족 모임, '")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 8))
        app.buttons["scheduleCalendar.edit.undo"].tap()
        XCTAssertTrue(memo.waitForExistence(timeout: 8))
    }

    func testAScheduleHeldIsCopied() {
        let meeting = blockNamed("팀 회의")
        XCTAssertTrue(meeting.waitForExistence(timeout: 10))
        meeting.press(forDuration: 0.7)
        let copy = app.buttons["scheduleCalendar.edit.duplicate"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        copy.tap()
        XCTAssertTrue(app.staticTexts["팀 회의 복제함"].waitForExistence(timeout: 8))
    }

    func testTheDayShowsItsHoursOrItsList() {
        // Without the launch value, which would win over the one a tap keeps.
        launch([])
        let style = app.buttons["core.now.dayStyle"]
        XCTAssertTrue(style.waitForExistence(timeout: 10))
        if style.label == "시간표로 보기" { style.tap() }
        XCTAssertTrue(element("scheduleCalendar.day.timeline").waitForExistence(timeout: 5))
        style.tap()
        XCTAssertTrue(element("core.now.timeline.now").waitForExistence(timeout: 5))
        XCTAssertFalse(element("scheduleCalendar.day.timeline").exists)
        style.tap()
        XCTAssertTrue(element("scheduleCalendar.day.timeline").waitForExistence(timeout: 5))
    }

    // MARK: Support

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func blockNamed(_ name: String, at time: String = "") -> XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'scheduleCalendar.block.' AND label CONTAINS %@ AND label CONTAINS %@",
            name, time.isEmpty ? name : time
        )).firstMatch
    }
}
