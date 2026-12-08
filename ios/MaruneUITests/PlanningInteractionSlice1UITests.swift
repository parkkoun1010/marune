import XCTest

@MainActor
final class PlanningInteractionSlice1UITests: XCTestCase {
    func testStandaloneRouteAndProjectLinkedProposalApplyStayInOneRealStore() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += [
            "-planningInteractionSlice1QA",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["core.tab.now"]
            .waitForExistence(timeout: 10))
        createStandaloneTask(app)
        openStandaloneRequestRoute(app)
        createAndPlanProjectLinkedTask(app)
    }

    func testStandaloneWorkItemDetailSubmitShouldReachProposal() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += [
            "-planningInteractionSlice1QA",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["core.tab.now"]
            .waitForExistence(timeout: 10))
        createStandaloneTask(app, title: "독립 제안 검증")
        openStandaloneRequestRouteForProposal(app)
    }

    /// A task is finished from its detail, listed under the finished ones, reopened, and finished
    /// again, in the real store with the clock frozen at 2026-09-05 09:00. Reflect counts it when
    /// 관리 closes, without a refresh, and it never moves a block.
    func testStandaloneWorkItemStatusIsChangedFromItsDetailAndReflectCountsIt() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += [
            "-planningInteractionSlice1QA",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()

        XCTAssertTrue(app.buttons["core.tab.now"].waitForExistence(timeout: 10))
        createStandaloneTask(app, title: "상태 검증")

        // Reflect before: one task left, none finished, and a project that has no 할 일. The QA
        // store keeps that project as an old 예정, which reads 보류, so the row says so.
        app.buttons["core.tab.reflect"].tap()
        waitForLabel(app, "core.reflect.tasks.left", "지금 남은 할 일 1개")
        XCTAssertEqual(label(app, "core.reflect.tasks.done"), "이 기간 끝낸 할 일 0개")
        XCTAssertEqual(label(app, "core.reflect.tasks.deadline"), "지금 마감 가까운 것, 없음")
        XCTAssertEqual(label(app, "core.reflect.project.row"), "새 앨범 데모, 지금 할 일 없음, 이 기간 0분, 지금 보류")
        attach(app, name: "07-reflect-before-status-change")

        // 관리 from Reflect, so that closing it is what reads Reflect again.
        app.buttons["core.reflect.management"].tap()
        XCTAssertTrue(app.buttons["management.workItems"].waitForExistence(timeout: 5))
        app.buttons["management.workItems"].tap()
        XCTAssertTrue(app.navigationBars["할 일"].waitForExistence(timeout: 3))
        XCTAssertFalse(element(app, "workItemList.done").exists, "Nothing is finished yet")
        app.staticTexts["상태 검증"].tap()

        // Open: the status reads 시작 전, time can be found, and there is no 끝낸 때.
        let status = element(app, "workItemDetail.status")
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertEqual(status.value as? String, "시작 전")
        XCTAssertTrue(app.buttons["workItemDetail.findTime"].exists)
        XCTAssertFalse(element(app, "workItemDetail.completedAt").exists)
        attach(app, name: "08-detail-open")

        // 완료: the status and 끝낸 때 say so, and time can no longer be found.
        chooseStatus("완료", in: app)
        let completedAt = element(app, "workItemDetail.completedAt")
        XCTAssertTrue(completedAt.waitForExistence(timeout: 5), "No 끝낸 때 after 완료")
        XCTAssertTrue(completedAt.label.contains("9월 5일 09:00"), completedAt.label)
        XCTAssertEqual(status.value as? String, "완료")
        XCTAssertTrue(app.buttons["workItemDetail.findTime"].waitForNonExistence(timeout: 5))
        attach(app, name: "09-detail-completed")

        // The list has no open task now, and the finished one is under its own heading.
        app.navigationBars["상태 검증"].buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["남은 할 일이 없어요."].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "workItemList.done").exists)
        XCTAssertTrue(app.staticTexts["완료"].exists, "The finished task does not say 완료")
        attach(app, name: "10-list-with-finished-task")

        // 진행 중 reopens it: 끝낸 때 goes and time can be found again.
        app.staticTexts["상태 검증"].tap()
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertEqual(status.value as? String, "완료")
        chooseStatus("진행 중", in: app)
        XCTAssertTrue(completedAt.waitForNonExistence(timeout: 5), "끝낸 때 stays after reopening")
        XCTAssertEqual(status.value as? String, "진행 중")
        XCTAssertTrue(app.buttons["workItemDetail.findTime"].waitForExistence(timeout: 5))

        // 완료 again, and back out to Reflect: 관리, then Reflect.
        chooseStatus("완료", in: app)
        XCTAssertTrue(completedAt.waitForExistence(timeout: 5))
        app.navigationBars["상태 검증"].buttons.firstMatch.tap()
        app.navigationBars["할 일"].buttons.firstMatch.tap()
        app.navigationBars["관리"].buttons.firstMatch.tap()

        // Reflect reads again by itself when 관리 closes.
        waitForLabel(app, "core.reflect.tasks.done", "이 기간 끝낸 할 일 1개")
        XCTAssertEqual(label(app, "core.reflect.tasks.left"), "지금 남은 할 일 0개")
        XCTAssertEqual(label(app, "core.reflect.tasks.deadline"), "지금 마감 가까운 것, 없음")
        XCTAssertEqual(label(app, "core.reflect.project.row"), "새 앨범 데모, 지금 할 일 없음, 이 기간 0분, 지금 보류")
        attach(app, name: "11-reflect-after-status-change")
    }

    func testPlanManagementDetailSubmitReturnsToPlanProposalWithoutBackNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += [
            "-planningInteractionSlice1QA",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()

        XCTAssertTrue(app.buttons["core.tab.now"].waitForExistence(timeout: 10))
        createStandaloneTask(app, title: "Plan 경로 제안 검증")

        app.buttons["core.tab.plan"].tap()
        XCTAssertTrue(app.buttons["core.plan.management"].waitForExistence(timeout: 5))
        app.buttons["core.plan.management"].tap()
        XCTAssertTrue(app.buttons["management.workItems"].waitForExistence(timeout: 5))
        app.buttons["management.workItems"].tap()
        XCTAssertTrue(app.navigationBars["할 일"].waitForExistence(timeout: 3))
        app.staticTexts["Plan 경로 제안 검증"].tap()
        XCTAssertTrue(app.buttons["workItemDetail.findTime"].waitForExistence(timeout: 3))
        app.buttons["workItemDetail.findTime"].tap()
        XCTAssertTrue(app.buttons["planningInteraction.preset.30"].waitForExistence(timeout: 5))
        app.buttons["planningInteraction.preset.30"].tap()
        app.buttons["planningInteraction.submit"].tap()

        let proposalReview = app.staticTexts["planningInteraction.proposalReview"].firstMatch
        XCTAssertTrue(proposalReview.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["workItemDetail.screen"]
            .waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["planningInteraction.target"]
            .waitForNonExistence(timeout: 5))
        // The card is the proposal on Plan. It was also drawn dashed on Plan's calendar until 박건 had
        // that removed (2026-12-02, "없애자").
        XCTAssertTrue(proposalReview.isHittable)
        XCTAssertFalse(app.descendants(matching: .any)["workItemDetail.screen"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["planningInteraction.target"].exists)
    }

    func testApprovedStandaloneWorkItemReentryAllocationReturnsToVisibleProposal() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += [
            "-planningInteractionSlice1QA",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()

        XCTAssertTrue(app.buttons["core.tab.now"].waitForExistence(timeout: 10))
        createStandaloneTask(app, title: "재진입 할당 제안 검증")

        app.buttons["core.tab.plan"].tap()
        openPlanManagementDetail(app, title: "재진입 할당 제안 검증")
        app.buttons["workItemDetail.findTime"].tap()
        XCTAssertTrue(app.buttons["planningInteraction.preset.60"].waitForExistence(timeout: 5))
        app.buttons["planningInteraction.preset.60"].tap()
        app.buttons["planningInteraction.submit"].tap()

        XCTAssertTrue(app.staticTexts["planningInteraction.proposalReview"].firstMatch
            .waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["planningInteraction.approve"].waitForExistence(timeout: 5))
        app.buttons["planningInteraction.approve"].tap()
        showTodaysWeek(app)
        XCTAssertTrue(appliedBlock(app, titled: "재진입 할당 제안 검증").waitForExistence(timeout: 10))

        app.buttons["core.tab.plan"].tap()
        openPlanManagementDetail(app, title: "재진입 할당 제안 검증")
        XCTAssertTrue(app.buttons["workItemDetail.findTime"].waitForExistence(timeout: 5))
        app.buttons["workItemDetail.findTime"].tap()
        XCTAssertTrue(app.buttons["planningInteraction.mode.할당형"].waitForExistence(timeout: 5))
        app.buttons["planningInteraction.mode.할당형"].tap()
        app.buttons["planningInteraction.preset.120"].tap()
        app.buttons["planningInteraction.directSetting"].tap()
        XCTAssertTrue(app.pickerWheels.element(boundBy: 1).waitForExistence(timeout: 3))
        app.pickerWheels.element(boundBy: 1).adjust(toPickerWheelValue: "30분")
        app.buttons["planningInteraction.directSetting.done"].tap()
        app.buttons["planningInteraction.submit"].tap()

        let proposalReview = app.staticTexts["planningInteraction.proposalReview"].firstMatch
        XCTAssertTrue(proposalReview.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["workItemDetail.screen"]
            .waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["planningInteraction.target"]
            .waitForNonExistence(timeout: 5))
        XCTAssertTrue(proposalReview.isHittable)
        XCTAssertFalse(app.descendants(matching: .any)["workItemDetail.screen"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["planningInteraction.target"].exists)
    }

    func testNowManagementReentryAllocationReturnsToVisibleProposal() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += [
            "-planningInteractionSlice1QA",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()

        XCTAssertTrue(app.buttons["core.tab.now"].waitForExistence(timeout: 10))
        createStandaloneTask(app, title: "Now 재진입 할당 제안 검증")

        openNowManagementDetail(app, title: "Now 재진입 할당 제안 검증")
        app.buttons["workItemDetail.findTime"].tap()
        XCTAssertTrue(app.buttons["planningInteraction.preset.60"].waitForExistence(timeout: 5))
        app.buttons["planningInteraction.preset.60"].tap()
        app.buttons["planningInteraction.submit"].tap()
        XCTAssertTrue(app.staticTexts["planningInteraction.proposalReview"].firstMatch
            .waitForExistence(timeout: 10))
        app.buttons["planningInteraction.approve"].tap()
        showTodaysWeek(app)
        XCTAssertTrue(appliedBlock(app, titled: "Now 재진입 할당 제안 검증").waitForExistence(timeout: 10))

        app.buttons["core.tab.now"].tap()
        openNowManagementDetail(app, title: "Now 재진입 할당 제안 검증")
        XCTAssertTrue(app.buttons["workItemDetail.findTime"].waitForExistence(timeout: 5))
        app.buttons["workItemDetail.findTime"].tap()
        XCTAssertTrue(app.buttons["planningInteraction.mode.할당형"].waitForExistence(timeout: 5))
        app.buttons["planningInteraction.mode.할당형"].tap()
        app.buttons["planningInteraction.preset.120"].tap()
        app.buttons["planningInteraction.directSetting"].tap()
        XCTAssertTrue(app.pickerWheels.element(boundBy: 1).waitForExistence(timeout: 3))
        app.pickerWheels.element(boundBy: 1).adjust(toPickerWheelValue: "30분")
        app.buttons["planningInteraction.directSetting.done"].tap()
        app.buttons["planningInteraction.submit"].tap()

        let proposalReview = app.staticTexts["planningInteraction.proposalReview"].firstMatch
        XCTAssertTrue(proposalReview.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["workItemDetail.screen"]
            .waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["planningInteraction.target"]
            .waitForNonExistence(timeout: 5))
        XCTAssertTrue(proposalReview.isHittable)
    }

    private func createStandaloneTask(_ app: XCUIApplication, title: String = "독립 메모 정리") {
        app.buttons["directAdd.open"].tap()
        XCTAssertTrue(app.buttons["directAdd.menu.task"].waitForExistence(timeout: 5))
        app.buttons["directAdd.menu.task"].tap()
        let titleField = app.textFields["directAdd.task.title"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 3))
        titleField.tap()
        titleField.typeText(title)
        dismissKeyboard(app)
        app.staticTexts["창작"].tap()
        app.buttons["directAdd.task.submit"].tap()
        XCTAssertTrue(app.buttons["directAdd.success.later"].waitForExistence(timeout: 5))
        attach(app, name: "01-standalone-created-no-schedule")
        app.buttons["directAdd.success.later"].tap()
    }

    /// Taps the text `title` on screen. Today and Plan stay built behind the tab that shows
    /// (2026-11-28), so a block or a row with the same title can be found there too.
    private func tapOnScreen(_ app: XCUIApplication, _ title: String) {
        let shown = app.staticTexts.matching(NSPredicate(format: "label == %@", title))
            .allElementsBoundByIndex.first(where: \.isHittable)
        XCTAssertNotNil(shown, "No \(title) on screen")
        shown?.tap()
    }

    /// Shows the calendar, Today's since 2026-11-28, in 주, where an applied plan is a block.
    private func showTodaysWeek(_ app: XCUIApplication) {
        app.buttons["core.tab.now"].tap()
        let mode = app.segmentedControls["scheduleCalendar.mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        mode.buttons["주"].tap()
    }

    /// An applied block of the calendar, found by its title at the start of its label.
    private func appliedBlock(_ app: XCUIApplication, titled title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'scheduleCalendar.block.' AND label BEGINSWITH %@",
            "\(title),"
        )).firstMatch
    }

    private func openPlanManagementDetail(_ app: XCUIApplication, title: String) {
        XCTAssertTrue(app.buttons["core.plan.management"].waitForExistence(timeout: 5))
        app.buttons["core.plan.management"].tap()
        XCTAssertTrue(app.buttons["management.workItems"].waitForExistence(timeout: 5))
        app.buttons["management.workItems"].tap()
        XCTAssertTrue(app.navigationBars["할 일"].waitForExistence(timeout: 3))
        tapOnScreen(app, title)
    }

    private func openNowManagementDetail(_ app: XCUIApplication, title: String) {
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 5))
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.workItems"].waitForExistence(timeout: 5))
        app.buttons["management.workItems"].tap()
        XCTAssertTrue(app.navigationBars["할 일"].waitForExistence(timeout: 3))
        tapOnScreen(app, title)
    }

    private func openStandaloneRequestRoute(_ app: XCUIApplication) {
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.workItems"].waitForExistence(timeout: 5))
        app.buttons["management.workItems"].tap()
        XCTAssertTrue(app.navigationBars["할 일"].waitForExistence(timeout: 3))
        app.staticTexts["독립 메모 정리"].tap()
        XCTAssertTrue(app.buttons["workItemDetail.findTime"].waitForExistence(timeout: 3))
        app.buttons["workItemDetail.findTime"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["planningInteraction.target"]
            .waitForExistence(timeout: 3))
        attach(app, name: "02-standalone-real-detail-route")
        app.buttons["BackButton"].tap()
        app.navigationBars["독립 메모 정리"].buttons.firstMatch.tap()
        app.navigationBars["할 일"].buttons.firstMatch.tap()
        app.navigationBars["관리"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["directAdd.open"].waitForExistence(timeout: 5))
    }

    private func openStandaloneRequestRouteForProposal(_ app: XCUIApplication) {
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.workItems"].waitForExistence(timeout: 5))
        app.buttons["management.workItems"].tap()
        XCTAssertTrue(app.navigationBars["할 일"].waitForExistence(timeout: 3))
        app.staticTexts["독립 제안 검증"].tap()
        XCTAssertTrue(app.buttons["workItemDetail.findTime"].waitForExistence(timeout: 3))
        app.buttons["workItemDetail.findTime"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["planningInteraction.target"]
            .waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["planningInteraction.preset.30"].waitForExistence(timeout: 5))
        app.buttons["planningInteraction.preset.30"].tap()

        let submit = app.buttons["planningInteraction.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 3))
        XCTAssertTrue(submit.isEnabled)
        XCTAssertTrue(submit.isHittable)
        submit.tap()

        XCTAssertTrue(app.descendants(matching: .any)["planningInteraction.proposalReview"]
            .waitForExistence(timeout: 10))
    }

    func testRequestSubmitButtonIsPinnedToBottomAndNotBehindCoreChrome() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += [
            "-planningInteractionSlice1QA",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["core.tab.now"]
            .waitForExistence(timeout: 10))
        createStandaloneTask(app, title: "요청 CTA 체크")
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.workItems"].waitForExistence(timeout: 5))
        app.buttons["management.workItems"].tap()
        XCTAssertTrue(app.navigationBars["할 일"].waitForExistence(timeout: 3))
        app.staticTexts["요청 CTA 체크"].tap()
        XCTAssertTrue(app.buttons["workItemDetail.findTime"].waitForExistence(timeout: 3))
        app.buttons["workItemDetail.findTime"].tap()

        let submit = app.buttons["planningInteraction.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["planningInteraction.preset.30"].waitForExistence(timeout: 3))
        app.buttons["planningInteraction.preset.30"].tap()
        XCTAssertTrue(submit.isEnabled)

        let requestWindow = app.windows.firstMatch
        XCTAssertTrue(requestWindow.waitForExistence(timeout: 2))
        let submitFrame = submit.frame
        let windowFrame = requestWindow.frame
        let distanceFromBottom = windowFrame.maxY - submitFrame.maxY
        XCTAssertLessThan(distanceFromBottom, 64, "Submit 버튼은 화면 하단에 고정되어야 합니다. 현재 하단 거리: \(distanceFromBottom)")

        // Request flow를 띄우는 동안에는 Core 하단 네비게이션이 버튼을 가로채면 안 됩니다.
        XCTAssertFalse(app.buttons["core.tab.plan"].exists)
        XCTAssertFalse(app.buttons["core.tab.now"].exists)
        XCTAssertFalse(app.buttons["core.tab.reflect"].exists)

        XCTAssertTrue(submit.isHittable)
        submit.tap()
        XCTAssertTrue(app.descendants(matching: .any)["planningInteraction.proposalReview"]
            .waitForExistence(timeout: 10))
    }

    private func createAndPlanProjectLinkedTask(_ app: XCUIApplication) {
        app.buttons["directAdd.open"].tap()
        app.buttons["directAdd.menu.task"].tap()
        let title = app.textFields["directAdd.task.title"]
        title.tap()
        title.typeText("데모 편곡 정리")
        dismissKeyboard(app)
        app.staticTexts["새 앨범 데모"].tap()
        app.buttons["directAdd.task.submit"].tap()
        XCTAssertTrue(app.buttons["directAdd.success.findTime"].waitForExistence(timeout: 5))
        app.buttons["directAdd.success.findTime"].tap()

        let amount = app.staticTexts["planningInteraction.currentAmount"].firstMatch
        let submit = app.buttons["planningInteraction.submit"]
        XCTAssertTrue(app.buttons["planningInteraction.preset.120"].waitForExistence(timeout: 4))
        app.buttons["planningInteraction.preset.120"].tap()
        XCTAssertEqual(amount.label, "2시간")

        app.buttons["planningInteraction.mode.할당형"].tap()
        XCTAssertEqual(amount.label, "2시간")
        app.buttons["planningInteraction.mode.여유형"].tap()
        XCTAssertEqual(amount.label, "2시간")
        app.buttons["planningInteraction.mode.완수형"].tap()
        XCTAssertEqual(amount.label, "2시간")

        app.buttons["planningInteraction.directSetting"].tap()
        XCTAssertTrue(app.pickerWheels.element(boundBy: 0).waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(app.pickerWheels.count, 2)
        XCTAssertTrue(submit.isEnabled)
        XCTAssertTrue(submit.isHittable)
        app.pickerWheels.element(boundBy: 1).adjust(toPickerWheelValue: "30분")
        app.buttons["planningInteraction.directSetting.done"].tap()
        XCTAssertEqual(amount.label, "2시간 30분")

        app.buttons["planningInteraction.directSetting"].tap()
        XCTAssertTrue(app.buttons["planningInteraction.directSetting.cancel"].waitForExistence(timeout: 3))
        app.buttons["planningInteraction.directSetting.cancel"].tap()
        XCTAssertEqual(amount.label, "2시간 30분")
        app.buttons["planningInteraction.directSetting"].tap()
        XCTAssertTrue(app.buttons["planningInteraction.directSetting.done"].waitForExistence(timeout: 3))
        app.buttons["planningInteraction.directSetting.done"].tap()
        XCTAssertEqual(amount.label, "2시간 30분")

        app.swipeUp()
        let customPeriod = app.buttons["planningInteraction.period.custom"]
        XCTAssertTrue(customPeriod.waitForExistence(timeout: 3))
        customPeriod.tap()
        XCTAssertTrue(app.buttons["planningInteraction.period.custom.cancel"]
            .waitForExistence(timeout: 3))
        XCTAssertTrue(submit.isEnabled)
        XCTAssertTrue(submit.isHittable)
        app.buttons["planningInteraction.period.custom.cancel"].tap()
        customPeriod.tap()
        XCTAssertTrue(app.buttons["planningInteraction.period.custom.done"]
            .waitForExistence(timeout: 3))
        app.buttons["planningInteraction.period.custom.done"].tap()

        app.buttons["planningInteraction.preset.120"].tap()
        XCTAssertEqual(amount.label, "2시간")
        XCTAssertTrue(submit.isEnabled)
        attach(app, name: "03-explicit-project-linked-request")
        submit.tap()

        XCTAssertTrue(app.descendants(matching: .any)["planningInteraction.proposalReview"]
            .waitForExistence(timeout: 10))
        let proposalTarget = app.staticTexts["planningInteraction.proposalTarget"]
        let proposalArea = app.staticTexts["planningInteraction.proposalArea"]
        let proposalDuration = app.staticTexts["planningInteraction.proposalDuration"].firstMatch
        XCTAssertEqual(proposalTarget.label, "데모 편곡 정리")
        XCTAssertEqual(proposalArea.label, "창작")
        XCTAssertTrue(proposalDuration.label.contains("2시간"))
        let proposalInterval = app.descendants(matching: .any)["planningInteraction.proposalInterval.1"]
        XCTAssertTrue(proposalInterval.exists)
        XCTAssertTrue(proposalInterval.label.contains("2026"))
        XCTAssertTrue(proposalInterval.label.contains(":"))
        revealTogether(
            app,
            elements: [
                app.staticTexts["planningInteraction.proposalReview"].firstMatch,
                proposalTarget,
                proposalArea,
                proposalDuration,
                proposalInterval,
                app.buttons["planningInteraction.approve"],
            ]
        )
        attach(app, name: "04-exact-proposal-unapplied")
        app.buttons["planningInteraction.approve"].tap()

        // The applied plan is a block of the calendar, Today's since 2026-11-28 (it was Plan's): its
        // label starts with its title and carries its time, and it is not a proposal any more. With
        // the clock at 09:00 it starts at the next quarter hour, 09:15 (step 1 S12; it was 09:01, now
        // plus a minute). Applying shows Plan again, so the tab is changed once that is done.
        XCTAssertTrue(element(app, "planningInteraction.applied").waitForExistence(timeout: 10))
        showTodaysWeek(app)
        let applied = appliedBlock(app, titled: "데모 편곡 정리")
        XCTAssertTrue(applied.waitForExistence(timeout: 10))
        revealTogether(app, elements: [applied])
        XCTAssertTrue(applied.label.contains("09:15"), applied.label)
        XCTAssertTrue(applied.label.contains("11:15"), applied.label)
        XCTAssertFalse(applied.label.contains("제안"), applied.label)
        attach(app, name: "05-real-proposal-applied-plan")

        // Today's 일 is what Now was.
        app.segmentedControls["scheduleCalendar.mode"].buttons["일"].tap()
        XCTAssertTrue(app.staticTexts["데모 편곡 정리"].waitForExistence(timeout: 8))
        attach(app, name: "06-same-store-now")
    }

    /// Opens the status menu of a task's detail and picks one of its five statuses.
    private func chooseStatus(_ name: String, in app: XCUIApplication, line: UInt = #line) {
        let status = element(app, "workItemDetail.status")
        XCTAssertTrue(status.waitForExistence(timeout: 5), "No status row", line: line)
        status.tap()
        let item = app.buttons[name]
        XCTAssertTrue(item.waitForExistence(timeout: 5), "The status menu has no \(name)", line: line)
        item.tap()
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func label(_ app: XCUIApplication, _ identifier: String) -> String {
        element(app, identifier).label
    }

    private func waitForLabel(
        _ app: XCUIApplication,
        _ identifier: String,
        _ label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let target = element(app, identifier)
        let matches = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", label),
            object: target
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [matches], timeout: 8), .completed,
            "\(identifier) is \"\(target.label)\", not \"\(label)\"",
            file: file, line: line
        )
    }

    private func dismissKeyboard(_ app: XCUIApplication) {
        if app.keyboards.buttons["Return"].exists {
            app.keyboards.buttons["Return"].tap()
        }
    }

    private func attach(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func revealTogether(
        _ app: XCUIApplication,
        elements: [XCUIElement],
        maximumSwipes: Int = 5
    ) {
        for _ in 0..<maximumSwipes where !elements.allSatisfy(\.isHittable) {
            app.swipeUp()
        }
        for element in elements {
            XCTAssertTrue(element.isHittable, "Expected \(element) to be visible in the screenshot")
        }
    }
}
