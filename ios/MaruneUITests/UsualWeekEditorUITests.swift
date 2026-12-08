import XCTest

/// 관리 › 보통 주 (`docs/USUAL_WEEK_PLAN.md` §3.2): a slot added on empty time, changed, and deleted, each
/// from 이번 주부터, with the totals following; and captures of the demo week and a slot's sheet.
@MainActor
final class UsualWeekEditorUITests: XCTestCase {
    private var app: XCUIApplication!

    func testAddChangeAndDeleteASlot() {
        launch([])
        openEditor()
        XCTAssertEqual(find("usualWeek.total.완충").value as? String, "0분")

        // Monday 10:00 on the empty grid: the grid starts at 07:00, 44 points an hour.
        let monday = app.staticTexts["월"]
        XCTAssertTrue(monday.waitForExistence(timeout: 5))
        monday.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1))
            .withOffset(CGVector(dx: 0, dy: 6 + 3 * 44 + 10))
            .tap()
        XCTAssertTrue(app.navigationBars["새 칸"].waitForExistence(timeout: 5))
        XCTAssertFalse(find("usualWeek.sheet.save").isEnabled)
        pick("완충")
        saveFromThisWeek()
        let buffer = slot("완충, 월 10:00–11:00")
        XCTAssertTrue(buffer.waitForExistence(timeout: 5))
        XCTAssertEqual(find("usualWeek.total.완충").value as? String, "1시간")

        buffer.tap()
        XCTAssertTrue(app.navigationBars["완충"].waitForExistence(timeout: 5))
        pick("자유")
        find("usualWeek.sheet.keepsFreeTime").buttons["전부"].tap()
        saveFromThisWeek()
        let free = slot("자유, 월 10:00–11:00, 꼭 쉬는 시간")
        XCTAssertTrue(free.waitForExistence(timeout: 5))
        XCTAssertFalse(slot("완충").exists)
        XCTAssertEqual(find("usualWeek.total.자유").value as? String, "1시간")
        XCTAssertEqual(find("usualWeek.total.꼭 쉬는 시간").value as? String, "1시간")
        XCTAssertEqual(find("usualWeek.total.완충").value as? String, "0분")

        free.tap()
        XCTAssertTrue(app.navigationBars["자유"].waitForExistence(timeout: 5))
        reveal("usualWeek.sheet.delete")
        find("usualWeek.sheet.delete").tap()
        let delete = app.buttons["이번 주부터 지우기"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(slot("자유").waitForNonExistence(timeout: 5))
        XCTAssertEqual(find("usualWeek.total.자유").value as? String, "0분")
    }

    /// The demo week (`-usualWeekDemoSeed`), its totals, 독서's sheet, the question a save asks, the week // MVP (submission 2026-12-08)
    /// after a change from 다음 주부터, and a 자유 slot's sheet. // MVP (submission 2026-12-08)
    func testCaptureTheDemoWeekAndASlotSheet() { // MVP (submission 2026-12-08)
        launch(["-usualWeekDemoSeed"]) // MVP (submission 2026-12-08)
        openEditor() // MVP (submission 2026-12-08)
        XCTAssertTrue(slot("독서, 월 08:30–09:30").waitForExistence(timeout: 5)) // MVP (submission 2026-12-08)
        XCTAssertEqual(find("usualWeek.total.취미").value as? String, "18시간 30분") // MVP (submission 2026-12-08)
        XCTAssertEqual(find("usualWeek.total.운동").value as? String, "8시간 45분") // MVP (submission 2026-12-08)
        XCTAssertFalse(find("usualWeek.week").exists) // MVP (submission 2026-12-08)
        capture("01-editor") // MVP (submission 2026-12-08)
        reveal("usualWeek.total.완충") // MVP (submission 2026-12-08)
        capture("02-editor-totals") // MVP (submission 2026-12-08)
        for _ in 0 ..< 3 { app.swipeDown() } // MVP (submission 2026-12-08)

        slot("독서, 월 08:30–09:30").tap() // MVP (submission 2026-12-08)
        XCTAssertTrue(app.navigationBars["독서"].waitForExistence(timeout: 5)) // MVP (submission 2026-12-08)
        capture("03-slot-sheet") // MVP (submission 2026-12-08)
        find("usualWeek.sheet.shortenable").buttons["줄여도 됨"].tap() // MVP (submission 2026-12-08)
        reveal("usualWeek.sheet.save") // MVP (submission 2026-12-08)
        find("usualWeek.sheet.save").tap() // MVP (submission 2026-12-08)
        let nextWeek = app.buttons["다음 주부터"] // MVP (submission 2026-12-08)
        XCTAssertTrue(nextWeek.waitForExistence(timeout: 5)) // MVP (submission 2026-12-08)
        capture("04-when-dialog") // MVP (submission 2026-12-08)
        nextWeek.tap() // MVP (submission 2026-12-08)

        // This week keeps 독서 as it was, and the editor shows next week, where it may be shortened. // MVP (submission 2026-12-08)
        XCTAssertTrue(find("usualWeek.week").waitForExistence(timeout: 5)) // MVP (submission 2026-12-08)
        XCTAssertTrue(slot("독서, 월 08:30–09:30, 줄여도 됨").waitForExistence(timeout: 5)) // MVP (submission 2026-12-08)
        capture("05-next-week") // MVP (submission 2026-12-08)
        find("usualWeek.week").buttons["이번 주"].tap() // MVP (submission 2026-12-08)
        XCTAssertTrue(slot("독서, 월 08:30–09:30").waitForExistence(timeout: 5)) // MVP (submission 2026-12-08)
        XCTAssertFalse(slot("독서, 월 08:30–09:30, 줄여도 됨").exists) // MVP (submission 2026-12-08)

        slot("자유, 토 13:30–19:30, 꼭 쉬는 시간").tap() // MVP (submission 2026-12-08)
        XCTAssertTrue(app.navigationBars["자유"].waitForExistence(timeout: 5)) // MVP (submission 2026-12-08)
        capture("06-free-sheet") // MVP (submission 2026-12-08)
    } // MVP (submission 2026-12-08)

    private func launch(_ arguments: [String]) {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore"] + arguments + ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        app.launch()
    }

    private func openEditor() {
        XCTAssertTrue(find("core.now.management").waitForExistence(timeout: 20))
        find("core.now.management").tap()
        XCTAssertTrue(find("management.usualWeek").waitForExistence(timeout: 5))
        find("management.usualWeek").tap()
        XCTAssertTrue(find("usualWeek.screen").waitForExistence(timeout: 5))
    }

    /// Picks what the slot points to from the sheet's 항목 menu.
    private func pick(_ title: String) {
        find("usualWeek.sheet.what").tap()
        let item = app.buttons[title].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        XCTAssertEqual(find("usualWeek.sheet.what").value as? String, title)
    }

    private func saveFromThisWeek() {
        reveal("usualWeek.sheet.save")
        find("usualWeek.sheet.save").tap()
        let thisWeek = app.buttons["이번 주부터"]
        XCTAssertTrue(thisWeek.waitForExistence(timeout: 5))
        thisWeek.tap()
    }

    private func slot(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", "usualWeek.slot", label))
            .firstMatch
    }

    private func find(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@", identifier)).firstMatch
    }

    private func reveal(_ identifier: String) {
        let element = find(identifier)
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        for _ in 0 ..< 10 where !element.isHittable || element.frame.maxY > app.frame.height - 100 {
            app.swipeUp()
        }
        XCTAssertTrue(element.isHittable)
    }

    private func capture(_ name: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "usual-week-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
