import XCTest

@MainActor
final class ZCalendarConnectionFlowUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    func testCalendarConnectionEntryDoesNotPromptAutomatically() {
        app = XCUIApplication()
        app.launchArguments.append("-uiTestingInMemoryStore")
        app.launch()
        openManagementFromToday()

        let completeSetup = app.buttons["setup.complete"]
        if completeSetup.waitForExistence(timeout: 3) {
            completeSetup.tap()
        }
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))

        app.buttons["lifeStructure.manage"].tap()
        app.buttons["lifeStructure.calendarConnection"].tap()

        // Since 2026-12-02 the entry opens the copy (DECISIONS 2026-12-01).
        XCTAssertTrue(app.navigationBars["Apple 캘린더에서 가져오기"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 1))
        XCTAssertTrue(
            app.buttons["calendarCopy.permissionAction"].exists
                || app.otherElements["calendarCopy.list"].exists
                || app.collectionViews["calendarCopy.list"].exists
        )

        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "01-calendar-connection-entry"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openManagementFromToday() {
        XCTAssertTrue(
            app.descendants(matching: .any)["core.tab.now"].firstMatch
                .waitForExistence(timeout: 5)
        )
        let management = app.descendants(matching: .any)["core.now.management"].firstMatch
        XCTAssertTrue(management.waitForExistence(timeout: 5))
        management.tap()
        XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 5))
        app.buttons["management.lifeStructure"].tap()
    }
}
