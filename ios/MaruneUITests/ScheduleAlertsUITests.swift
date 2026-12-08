import XCTest

/// 관리 › 알림 (2026-12-03) over a store in memory, where iOS is asked nothing.
@MainActor
final class ScheduleAlertsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testAChoiceIsKeptAndIOSAsksNothing() {
        launch()
        openAlerts()
        for (id, name) in [("schedule", "일정"), ("work", "할 일과 루틴"), ("memo", "메모")] {
            XCTAssertEqual(row(id).label, name)
            XCTAssertEqual(row(id).value as? String, "없음")
        }

        row("schedule").tap()
        for name in ["없음", "시작할 때", "5분 전", "10분 전", "15분 전", "30분 전", "1시간 전"] {
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 3), "Missing \(name)")
        }
        app.buttons["10분 전"].tap()
        expect(row("schedule"), "10분 전")
        pick("하루 전 오전 9시", in: "memo")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertFalse(springboard.alerts.firstMatch.waitForExistence(timeout: 2), "iOS asked")
        XCTAssertFalse(app.staticTexts["scheduleAlerts.blocked"].exists)

        app.navigationBars["알림"].buttons["BackButton"].tap()
        tap(app.buttons["management.scheduleAlerts"])
        expect(row("schedule"), "10분 전")
        expect(row("work"), "없음")
        expect(row("memo"), "하루 전 오전 9시")
    }

    func testTheScreenSaysThatIOSKeepsTheAlertsFromComing() {
        launch(["-scheduleAlertsDenied"])
        openAlerts()
        let line = app.staticTexts["scheduleAlerts.blocked"]
        XCTAssertFalse(line.exists)

        pick("시작할 때", in: "work")
        XCTAssertTrue(line.waitForExistence(timeout: 3))
        XCTAssertEqual(line.label, "iPhone 설정에서 알림이 꺼져 있어요.")
        XCTAssertTrue(app.buttons["scheduleAlerts.openSettings"].isHittable)
        expect(row("work"), "시작할 때")

        pick("없음", in: "work")
        XCTAssertTrue(line.waitForNonExistence(timeout: 3))
    }

    // MARK: - Helpers

    private func launch(_ arguments: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-uiTestingInMemoryStore", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"] + arguments
        app.launch()
    }

    private func openAlerts() {
        tap(app.buttons["core.now.management"])
        XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 5))
        tap(app.buttons["management.scheduleAlerts"])
        XCTAssertTrue(app.navigationBars["알림"].waitForExistence(timeout: 5))
    }

    private func row(_ id: String) -> XCUIElement {
        app.buttons["scheduleAlerts.\(id)"]
    }

    private func pick(_ choice: String, in id: String) {
        tap(row(id))
        tap(app.buttons[choice])
        expect(row(id), choice)
    }

    private func expect(_ row: XCUIElement, _ value: String) {
        let reads = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: row)
        XCTAssertEqual(XCTWaiter.wait(for: [reads], timeout: 3), .completed, "\(row.label) is \(row.value ?? "")")
    }

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "Missing \(element)")
        element.tap()
    }
}
