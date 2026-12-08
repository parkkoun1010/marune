import XCTest

@MainActor
final class PlanningInteractionControlledValidationNavigationUITests: XCTestCase {
    func testScenarioAReentryPresentsProposalWithoutReturningToDetail() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += [
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["phase8c.controlledValidationRoot"]
            .waitForExistence(timeout: 10))
        app.descendants(matching: .any)["phase8c.openPlanningInteractionSlice1QA"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["planningInteractionQA.scenarioList"]
            .waitForExistence(timeout: 5))
        app.descendants(matching: .any)["planningInteractionQA.openScenario.a"].tap()
        XCTAssertTrue(app.buttons["planningInteractionQA.resetScenario"].waitForExistence(timeout: 10))
        app.buttons["planningInteractionQA.resetScenario"].tap()
        XCTAssertTrue(app.buttons["directAdd.open"].waitForExistence(timeout: 10))

        createTarget(app)
        createAndApproveInitialProposal(app)
        createAllocationProposalFromNowManagement(app)

        let proposal = app.staticTexts["planningInteraction.proposalReview"].firstMatch
        XCTAssertTrue(proposal.waitForExistence(timeout: 10))
        XCTAssertTrue(proposal.isHittable)
        XCTAssertEqual(app.staticTexts["planningInteraction.proposalTarget"].label, "QA 요청 대상 A")
        XCTAssertTrue(app.staticTexts["Slice 1 QA A"].exists)
        XCTAssertTrue(app.buttons["core.tab.plan"].isSelected)
        XCTAssertFalse(app.descendants(matching: .any)["workItemDetail.screen"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["planningInteraction.target"].exists)
        XCTAssertTrue(app.staticTexts["planningInteraction.proposalDuration"].label
            .contains("기존 일정 1시간 + 새 제안 1시간 30분"))
        XCTAssertTrue(app.descendants(matching: .any)["core.plan.applied-marker"].exists)
    }

    private func createTarget(_ app: XCUIApplication) {
        app.buttons["directAdd.open"].tap()
        XCTAssertTrue(app.buttons["directAdd.menu.task"].waitForExistence(timeout: 5))
        app.buttons["directAdd.menu.task"].tap()
        let title = app.textFields["directAdd.task.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.tap()
        title.typeText("QA 요청 대상 A")
        if app.keyboards.buttons["Return"].exists {
            app.keyboards.buttons["Return"].tap()
        }
        app.staticTexts["Synthetic QA Slice 1 · A"].tap()
        app.buttons["directAdd.task.submit"].tap()
        XCTAssertTrue(app.buttons["directAdd.success.findTime"].waitForExistence(timeout: 5))
        app.buttons["directAdd.success.findTime"].tap()
    }

    private func createAndApproveInitialProposal(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["planningInteraction.preset.60"].waitForExistence(timeout: 5))
        app.buttons["planningInteraction.preset.60"].tap()
        app.buttons["planningInteraction.submit"].tap()
        XCTAssertTrue(app.staticTexts["planningInteraction.proposalReview"].firstMatch
            .waitForExistence(timeout: 10))
        app.buttons["planningInteraction.approve"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["core.plan.applied-marker"]
            .waitForExistence(timeout: 10))
    }

    private func createAllocationProposalFromNowManagement(_ app: XCUIApplication) {
        app.buttons["core.tab.now"].tap()
        openNowManagementDetail(app)
        app.buttons["workItemDetail.findTime"].tap()
        XCTAssertTrue(app.buttons["planningInteraction.mode.할당형"].waitForExistence(timeout: 5))
        app.buttons["planningInteraction.mode.할당형"].tap()
        app.buttons["planningInteraction.preset.120"].tap()
        app.buttons["planningInteraction.directSetting"].tap()
        XCTAssertTrue(app.pickerWheels.element(boundBy: 1).waitForExistence(timeout: 3))
        app.pickerWheels.element(boundBy: 1).adjust(toPickerWheelValue: "30분")
        app.buttons["planningInteraction.directSetting.done"].tap()
        XCTAssertEqual(app.staticTexts["planningInteraction.currentAmount"].firstMatch.label, "2시간 30분")
        app.buttons["planningInteraction.submit"].tap()
    }

    private func openNowManagementDetail(_ app: XCUIApplication) {
        let management = app.buttons["core.now.management"]
        XCTAssertTrue(management.waitForExistence(timeout: 5))
        XCTAssertTrue(management.isHittable)
        management.tap()
        let workItems = app.descendants(matching: .any)["management.workItems"]
        XCTAssertTrue(workItems.waitForExistence(timeout: 5))
        workItems.tap()
        XCTAssertTrue(app.navigationBars["독립 할 일"].waitForExistence(timeout: 3))
        app.staticTexts["QA 요청 대상 A"].tap()
        XCTAssertTrue(app.buttons["workItemDetail.findTime"].waitForExistence(timeout: 5))
    }
}
