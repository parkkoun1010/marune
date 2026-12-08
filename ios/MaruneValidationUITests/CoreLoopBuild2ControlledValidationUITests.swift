import XCTest

@MainActor
final class CoreLoopBuild2ControlledValidationUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()
    }

    func testJourneyAConfirmsPartialRepairAndKeepsOrdinaryReplanSeparate() {
        openScenario("a", reset: true)
        XCTAssertTrue(app.staticTexts["A · 2시간 집중 블록"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["A · 확인하지 않은 후속 블록"].exists)

        let executionMenu = firstButton(prefix: "core.now.execution.more.")
        XCTAssertTrue(executionMenu.waitForExistence(timeout: 5))
        executionMenu.tap()
        let partial = firstButton(prefix: "core.now.execution.partial.")
        XCTAssertTrue(partial.waitForExistence(timeout: 3))
        partial.tap()
        let picker = app.pickerWheels.firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        picker.adjust(toPickerWheelValue: "45분")
        app.buttons["core.now.execution.partial.confirm"].tap()

        let repair = firstButton(prefix: "core.now.repair.")
        XCTAssertTrue(repair.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["A · 확인하지 않은 후속 블록"].exists)
        repair.tap()
        let amount = app.staticTexts["planningInteraction.currentAmount"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(amount.label, "1시간 15분")
        XCTAssertFalse(app.buttons["planningInteraction.mode.여유형"].exists)
        app.buttons["planningInteraction.submit"].tap()
        XCTAssertTrue(app.staticTexts["planningInteraction.proposalReview"].firstMatch
            .waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["A · 확인하지 않은 후속 블록"].exists)
        app.buttons["planningInteraction.approve"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["core.plan.applied-marker"]
            .waitForExistence(timeout: 10))

        app.buttons["core.tab.now"].tap()
        let ordinaryReplan = firstButton(prefix: "core.now.replan.")
        XCTAssertTrue(ordinaryReplan.waitForExistence(timeout: 10))
        ordinaryReplan.tap()
        XCTAssertTrue(app.buttons["planningInteraction.mode.완수형"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["planningInteraction.mode.할당형"].exists)
        XCTAssertTrue(app.buttons["planningInteraction.mode.여유형"].exists)
    }

    func testJourneyBDefersReloadsFreshAdjustmentAndAppliesExplicitly() {
        openScenario("b", reset: true)
        XCTAssertTrue(app.staticTexts["B · 이동 가능한 기존 계획"]
            .waitForExistence(timeout: 10))
        app.buttons["directAdd.open"].tap()
        XCTAssertTrue(app.buttons["directAdd.menu.schedule"].waitForExistence(timeout: 5))
        app.buttons["directAdd.menu.schedule"].tap()
        let title = app.textFields["directAdd.schedule.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.tap()
        title.typeText("B · 새 현실 일정")
        if app.keyboards.buttons["Return"].exists {
            app.keyboards.buttons["Return"].tap()
        }
        app.staticTexts["Synthetic QA · Core Loop Build 2 · B"].tap()
        reveal(app.buttons["directAdd.schedule.submit"])
        app.buttons["directAdd.schedule.submit"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["directAdd.schedule.conflictReview"]
            .waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["B · 이동 가능한 기존 계획"].exists)
        app.buttons["directAdd.schedule.confirmReality"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["directAdd.schedule.adjustmentNeeded"]
            .waitForExistence(timeout: 10))
        app.buttons["directAdd.schedule.adjustmentLater"].tap()

        app.terminate()
        app.launch()
        openScenario("b", reset: false)
        app.buttons["core.tab.plan"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["core.plan.adjustment-needed"]
            .waitForExistence(timeout: 10))
        app.buttons["core.plan.view-adjustment"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["phase6h.proposal.review"]
            .waitForExistence(timeout: 10))
        let approveAdjustment = app.buttons["phase6h.proposal.approve"]
        reveal(approveAdjustment)
        let command = app.scrollViews["phase6h.command"]
        let tabBarTop = app.buttons["core.tab.plan"].frame.minY
        for _ in 0..<3 where approveAdjustment.frame.maxY >= tabBarTop {
            command.swipeUp()
        }
        XCTAssertLessThan(approveAdjustment.frame.maxY, tabBarTop)
        XCTAssertEqual(approveAdjustment.label, "이대로 조정")
        approveAdjustment.tap()
        XCTAssertTrue(app.descendants(matching: .any)["phase6h.applied"]
            .waitForExistence(timeout: 10))
    }

    private func openScenario(_ rawValue: String, reset: Bool) {
        XCTAssertTrue(app.descendants(matching: .any)["phase8c.controlledValidationRoot"]
            .waitForExistence(timeout: 10))
        let build2 = app.descendants(matching: .any)["phase8c.openCoreLoopBuild2QA"]
        reveal(build2)
        build2.tap()
        XCTAssertTrue(app.descendants(matching: .any)["coreLoopBuild2QA.scenarioList"]
            .waitForExistence(timeout: 5))
        app.descendants(matching: .any)["coreLoopBuild2QA.openScenario.\(rawValue)"].tap()
        XCTAssertTrue(app.buttons["coreLoopBuild2QA.resetScenario"].waitForExistence(timeout: 10))
        if reset {
            app.buttons["coreLoopBuild2QA.resetScenario"].tap()
            XCTAssertTrue(app.buttons["directAdd.open"].waitForExistence(timeout: 10))
        }
    }

    private func firstButton(prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@",
            prefix
        )).firstMatch
    }

    private func reveal(_ element: XCUIElement) {
        for _ in 0..<10 where !element.exists { app.swipeUp() }
        for _ in 0..<10 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        XCTAssertTrue(element.isHittable)
    }
}
