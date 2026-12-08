import XCTest

/// The path of the submission (USUAL_WEEK_PLAN §9) after the editor, on the app's own screens and store
/// (`WeekBalanceFixture`): Plan's 이번 주 card after an 일정 pushed plans out, 이번 주 맞추기 with its bars and proposal,
/// 이대로 바꾸기, and 되돌리기. Each capture is a kept attachment named for what it shows.
final class WeekBalanceUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-weekBalanceUITestFixture"]
        app.launch()
    }

    func testPushedOutCardSheetApplyAndUndo() {
        element("core.tab.plan").tap()
        let card = element("weekBalance.card.pushedOut")
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        XCTAssertEqual(card.label, "토요일 일정으로 계획 3개가 빠졌어요")
        capture("01-plan-card-pushed-out")

        element("weekBalance.card.open").tap()
        let apply = element("weekBalance.apply")
        XCTAssertTrue(apply.waitForExistence(timeout: 20))
        XCTAssertTrue(element("weekBalance.pushedOut").exists)
        XCTAssertTrue(element("weekBalance.deadlines").exists)
        // Rows keep their own identifiers under their section's, and Saturday's 생활 일정, with no slot, has its row.
        for prefix in ["weekBalance.deadline.", "weekBalance.change."] {
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
                .firstMatch.exists, prefix)
        }
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label == %@", "weekBalance.bar.", "생활, 일정 14시간"
        )).count, 1)
        capture("02-sheet-bars")
        app.swipeUp()
        capture("03-sheet-proposal")
        app.swipeUp()
        capture("04-sheet-left-and-buttons")

        apply.tap()
        let applied = element("weekBalance.card.applied")
        XCTAssertTrue(applied.waitForExistence(timeout: 20))
        XCTAssertTrue(applied.label.hasSuffix("넣었어요"), applied.label)
        capture("05-plan-card-applied")

        element("weekBalance.card.undo").tap()
        XCTAssertTrue(element("weekBalance.card.pushedOut").waitForExistence(timeout: 20))
        XCTAssertFalse(element("weekBalance.card.applied").exists)
        capture("06-plan-card-after-undo")
    }

    /// + 일정 at the next hour, Wednesday 10:00, over 팀 프로젝트's plan: saved at once with the plan pushed out,
    /// 되돌리기 brings it back, and 이번 주 맞춰 보기 opens the sheet on Plan.
    func testPlusSchedulePushesOutUndoesAndOpensTheSheet() {
        addSchedule("병원")
        let pushed = element("directAdd.schedule.pushedOut")
        XCTAssertTrue(pushed.waitForExistence(timeout: 20))
        XCTAssertEqual(pushed.label, "계획 1개가 빠졌어요")
        XCTAssertTrue(element("directAdd.schedule.undo").exists)
        capture("07-plus-schedule-pushed-out")

        element("directAdd.schedule.undo").tap()
        let success = element("directAdd.success")
        XCTAssertTrue(success.waitForExistence(timeout: 20))
        XCTAssertEqual(success.label, "일정을 되돌렸어요")
        element("directAdd.success.done").tap()
        element("core.tab.plan").tap()
        let card = element("weekBalance.card.pushedOut")
        XCTAssertTrue(card.waitForExistence(timeout: 20))
        XCTAssertEqual(card.label, "토요일 일정으로 계획 3개가 빠졌어요")

        addSchedule("치과")
        XCTAssertTrue(element("directAdd.schedule.pushedOut").waitForExistence(timeout: 20))
        element("directAdd.schedule.openWeekBalance").tap()
        XCTAssertTrue(element("weekBalance.apply").waitForExistence(timeout: 20))
        capture("08-sheet-after-plus-schedule")
    }

    private func addSchedule(_ title: String) {
        let open = element("directAdd.open")
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        open.tap()
        XCTAssertTrue(element("directAdd.menu").waitForExistence(timeout: 5))
        element("directAdd.menu.schedule").tap()
        let field = element("directAdd.schedule.title")
        field.tap()
        field.typeText(title)
        app.keyboards.buttons["Return"].tap()
        app.buttons["생활"].tap()
        let submit = element("directAdd.schedule.submit")
        for _ in 0..<10 where !submit.isHittable { app.swipeUp() }
        submit.tap()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
