import XCTest

@MainActor
final class DirectAddV1UITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-directAddUITestFixture"]
        app.launch()
    }

    func testGlobalPlusOpensAndDismissesWithoutWriting() {
        XCTAssertTrue(find("directAdd.open").waitForExistence(timeout: 5))
        find("directAdd.open").tap()
        XCTAssertTrue(find("directAdd.menu").waitForExistence(timeout: 3))
        XCTAssertEqual(find("directAdd.back").label, "닫기", "The menu of kinds closes the sheet")
        find("directAdd.back").tap()
        XCTAssertTrue(find("directAdd.menu").waitForNonExistence(timeout: 3))

        // The top-bar + path: the menu, then a kind, and 이전 goes back to the menu (2026-11-23: only a
        // form that a list opens says 닫기).
        find("directAdd.open").tap()
        find("directAdd.menu.task").tap()
        XCTAssertTrue(find("directAdd.editor.task").waitForExistence(timeout: 3))
        XCTAssertEqual(find("directAdd.back").label, "이전", "A kind picked from the menu goes back to it")
        capture("00-form-from-the-menu-says-back")
        find("directAdd.back").tap()
        XCTAssertTrue(find("directAdd.menu").waitForExistence(timeout: 3))
    }

    func testControlledDirectAddScreensAndSuccessfulProject() {
        find("directAdd.open").tap()
        XCTAssertTrue(find("directAdd.menu").waitForExistence(timeout: 5))
        capture("01-direct-add-menu")

        find("directAdd.menu.schedule").tap()
        XCTAssertTrue(find("directAdd.editor.schedule").waitForExistence(timeout: 3))
        capture("02-schedule-new-standalone")
        app.buttons["기존 항목"].tap()
        capture("03-schedule-existing-source")
        find("directAdd.back").tap()

        find("directAdd.menu.task").tap()
        capture("04-task-standalone")
        app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "앨범 데모 완성")
        ).firstMatch.tap()
        XCTAssertTrue(find("directAdd.area.inherited").exists)
        capture("05-task-project-linked")
        find("directAdd.back").tap()

        find("directAdd.menu.project").tap()
        capture("06-project")
        find("directAdd.back").tap()

        find("directAdd.menu.routine").tap()
        capture("07-routine-unknown-duration")
        find("directAdd.back").tap()

        find("directAdd.menu.lifeFrame").tap()
        capture("08-life-frame-form")
        find("directAdd.back").tap()

        find("directAdd.menu.project").tap()
        find("directAdd.area.new").tap()
        XCTAssertTrue(find("directAdd.area.new.name").waitForExistence(timeout: 3))
        capture("09-inline-new-life-area")
        app.buttons["취소"].tap()

        let title = find("directAdd.project.title")
        title.tap()
        title.typeText("QA 신제품 공개")
        app.buttons["창작"].tap()
        reveal("directAdd.project.submit")
        find("directAdd.project.submit").tap()
        XCTAssertTrue(find("directAdd.success").waitForExistence(timeout: 5))
        capture("10a-successful-addition-confirmation")

        app.buttons["완료"].tap()
        XCTAssertTrue(find("directAdd.open").waitForExistence(timeout: 5))
        find("directAdd.open").tap()
        find("directAdd.menu.schedule").tap()
        app.buttons["기존 항목"].tap()
        reveal("directAdd.schedule.submit")
        find("directAdd.schedule.submit").tap()
        XCTAssertTrue(find("directAdd.success").waitForExistence(timeout: 5))
        app.buttons["완료"].tap()

        XCTAssertTrue(app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "소개 글 교정,")
        ).firstMatch.waitForExistence(timeout: 5))
        capture("10-successful-addition-visible-in-now")
    }

    func testAdjustablePlanOverlapRequiresSeparateRealityConfirmation() {
        app.terminate()
        app.launchArguments = [
            "-directAddUITestFixture",
            "-directAddRealityConflictUITestFixture",
        ]
        app.launch()

        find("directAdd.open").tap()
        XCTAssertTrue(find("directAdd.menu").waitForExistence(timeout: 5))
        find("directAdd.menu.schedule").tap()
        let title = find("directAdd.schedule.title")
        title.tap()
        title.typeText("새 현실 일정")
        app.keyboards.buttons["Return"].tap()
        app.buttons["창작"].tap()
        reveal("directAdd.schedule.submit")
        find("directAdd.schedule.submit").tap()

        XCTAssertTrue(find("directAdd.schedule.conflictReview").waitForExistence(timeout: 5))
        // The review goes back to the form and closes nothing, so it says 이전.
        XCTAssertEqual(find("directAdd.back").label, "이전")
        XCTAssertTrue(app.staticTexts["겹치는 계획"].exists)
        XCTAssertTrue(app.staticTexts["새 현실 일정"].exists)
        XCTAssertTrue(app.staticTexts["집중 계획"].exists)
        XCTAssertTrue(find("directAdd.schedule.confirmReality").exists)
        capture("11-adjustable-plan-reality-review")

        find("directAdd.schedule.confirmReality").tap()
        XCTAssertTrue(find("directAdd.schedule.adjustmentNeeded").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["겹치는 계획이 있어요"].exists)
        XCTAssertTrue(find("directAdd.schedule.viewAdjustment").exists)
        XCTAssertTrue(find("directAdd.schedule.adjustmentLater").exists)
        capture("12-reality-saved-plan-adjustment-needed")
    }

    func testLifeFrameOverlapAsksBeforeSavingAndNeedsNoAdjustment() {
        app.terminate()
        app.launchArguments = [
            "-directAddUITestFixture",
            "-directAddLifeFrameConflictUITestFixture",
        ]
        app.launch()

        find("directAdd.open").tap()
        XCTAssertTrue(find("directAdd.menu").waitForExistence(timeout: 5))
        find("directAdd.menu.schedule").tap()
        let title = find("directAdd.schedule.title")
        title.tap()
        title.typeText("망원 버스킹")
        app.keyboards.buttons["Return"].tap()
        app.buttons["창작"].tap()
        reveal("directAdd.schedule.submit")
        find("directAdd.schedule.submit").tap()

        XCTAssertTrue(find("directAdd.schedule.conflictReview").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["보호 일정과 겹쳐요"].exists)
        XCTAssertTrue(find("directAdd.schedule.lifeFrameOverlap").exists)
        XCTAssertTrue(app.staticTexts["아침 산책 09:30–10:00"].exists)
        XCTAssertFalse(app.staticTexts["겹치는 계획"].exists)
        capture("13-life-frame-reality-review")

        find("directAdd.schedule.confirmReality").tap()
        XCTAssertTrue(find("directAdd.success").waitForExistence(timeout: 5))
        XCTAssertFalse(find("directAdd.schedule.adjustmentNeeded").exists)
        capture("14-life-frame-reality-saved")
    }

    func testAdjustmentLaterRemainsDiscoverableFromPlanReload() {
        launchRealityConflictJourney()
        confirmRealityConflict(title: "나중에 조정할 현실")

        find("directAdd.schedule.adjustmentLater").tap()
        XCTAssertTrue(find("directAdd.open").waitForExistence(timeout: 5))
        find("core.tab.plan").tap()

        XCTAssertTrue(find("core.plan.adjustment-needed").waitForExistence(timeout: 12))
        XCTAssertTrue(app.staticTexts["겹치는 계획이 있어요"].exists)
        XCTAssertTrue(find("core.plan.view-adjustment").exists)
    }

    func testAdjustmentCTAOpensFreshExistingAdaptiveReviewWithoutApplying() {
        launchRealityConflictJourney()
        confirmRealityConflict(title: "바로 조정할 현실")

        find("directAdd.schedule.viewAdjustment").tap()

        XCTAssertTrue(find("phase6h.proposal.review").waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["이대로 적용"].exists)
        // The new schedule shows above the plan it moves, which says why (박건, 2026-11-30).
        let schedule = app.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label ENDSWITH %@", "바로 조정할 현실, ", "현재 일정"
        )).firstMatch
        let move = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "이동 후")
        ).firstMatch
        XCTAssertTrue(schedule.exists)
        XCTAssertTrue(move.exists)
        XCTAssertLessThan(schedule.frame.minY, move.frame.minY)
        XCTAssertFalse(find("phase6h.applied").exists)
    }

    func testAdjustmentCTAOpensExistingClarificationWhenConflictHasPrerequisite() {
        app.terminate()
        app.launchArguments = [
            "-directAddUITestFixture",
            "-directAddRealityConflictClarificationUITestFixture",
        ]
        app.launch()
        confirmRealityConflict(title: "확인이 먼저 필요한 현실")

        find("directAdd.schedule.viewAdjustment").tap()

        XCTAssertTrue(find("phase7e.execution-clarification-card").waitForExistence(timeout: 15))
        XCTAssertTrue(find("phase7e.execution-outcome-partial").exists)
        XCTAssertFalse(find("phase6h.proposal.review").exists)
        XCTAssertFalse(find("phase6h.applied").exists)
    }

    /// The new schedule displaces 뜨개질, which has no other place this week, so the
    /// review proposes leaving it out (2026-11-08). Nothing is applied.
    func testDisplacedRoutineWithNoPlaceShowsAsLeftOutBeforeApproval() {
        app.terminate()
        app.launchArguments = [
            "-directAddUITestFixture",
            "-directAddUnplaceableRoutineUITestFixture",
        ]
        app.launch()
        confirmRealityConflict(title: "새 약속")

        find("directAdd.schedule.viewAdjustment").tap()

        XCTAssertTrue(find("phase6h.proposal.review").waitForExistence(timeout: 15))
        // 뜨개질 left to rest, under the new schedule that takes its time (박건, 2026-11-30).
        let appointment = app.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label ENDSWITH %@", "새 약속, ", "현재 일정"
        )).firstMatch
        let leftOut = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "이번 주 쉼")
        ).firstMatch
        XCTAssertTrue(appointment.exists)
        XCTAssertTrue(leftOut.exists)
        XCTAssertTrue(leftOut.label.contains("뜨개질 연습"))
        XCTAssertLessThan(appointment.frame.minY, leftOut.frame.minY)
        // The row counts as hittable even under the tab bar, so scroll by its frame.
        let tabBarTop = find("core.tab.plan").frame.minY - 24
        for _ in 0..<6 where leftOut.frame.maxY > tabBarTop { app.swipeUp() }
        XCTAssertLessThanOrEqual(leftOut.frame.maxY, tabBarTop)
        capture("14-unplaceable-routine-preview-left-out")
        XCTAssertFalse(find("phase6h.applied").exists)
    }

    private func launchRealityConflictJourney() {
        app.terminate()
        app.launchArguments = [
            "-directAddUITestFixture",
            "-directAddRealityConflictUITestFixture",
        ]
        app.launch()
    }

    private func confirmRealityConflict(title value: String) {
        find("directAdd.open").tap()
        XCTAssertTrue(find("directAdd.menu").waitForExistence(timeout: 5))
        find("directAdd.menu.schedule").tap()
        let title = find("directAdd.schedule.title")
        title.tap()
        title.typeText(value)
        app.keyboards.buttons["Return"].tap()
        app.buttons["창작"].tap()
        reveal("directAdd.schedule.submit")
        find("directAdd.schedule.submit").tap()
        XCTAssertTrue(find("directAdd.schedule.conflictReview").waitForExistence(timeout: 5))
        find("directAdd.schedule.confirmReality").tap()
        XCTAssertTrue(find("directAdd.schedule.adjustmentNeeded").waitForExistence(timeout: 5))
    }

    func testProjectAndTaskTakeASubcategoryOfTheirCategory() {
        app.terminate()
        app.launchArguments = ["-directAddUITestFixture", "-directAddSubcategoryUITestFixture"]
        app.launch()

        find("directAdd.open").tap()
        XCTAssertTrue(find("directAdd.menu").waitForExistence(timeout: 5))
        find("directAdd.menu.project").tap()
        let title = find("directAdd.project.title")
        title.tap()
        title.typeText("QA 작곡 앨범")
        // No 카테고리 yet, so there is no 세부 카테고리 to pick.
        let none = find("directAdd.project.category.none")
        XCTAssertFalse(none.exists)
        app.buttons["창작"].tap()
        XCTAssertTrue(none.waitForExistence(timeout: 3))
        XCTAssertTrue(none.isSelected)
        let composing = categoryRow("directAdd.project.category.", "작곡")
        composing.tap()
        XCTAssertTrue(composing.isSelected)
        capture("11-project-subcategory")
        // 건강 has none, and coming back to 창작 starts again at 없음.
        app.buttons["건강"].tap()
        XCTAssertTrue(none.waitForNonExistence(timeout: 3))
        app.buttons["창작"].tap()
        XCTAssertTrue(none.waitForExistence(timeout: 3))
        XCTAssertTrue(none.isSelected)
        XCTAssertFalse(composing.isSelected)
        composing.tap()
        reveal("directAdd.project.submit")
        find("directAdd.project.submit").tap()
        XCTAssertTrue(find("directAdd.success").waitForExistence(timeout: 5))
        app.buttons["완료"].tap()

        XCTAssertTrue(find("directAdd.open").waitForExistence(timeout: 5))
        find("directAdd.open").tap()
        find("directAdd.menu.task").tap()
        let taskTitle = find("directAdd.task.title")
        taskTitle.tap()
        taskTitle.typeText("QA 가사")
        app.buttons["창작"].tap()
        let taskComposing = categoryRow("directAdd.task.category.", "작곡")
        XCTAssertTrue(taskComposing.waitForExistence(timeout: 3))
        taskComposing.tap()
        capture("12-task-subcategory")
        reveal("directAdd.task.submit")
        find("directAdd.task.submit").tap()
        XCTAssertTrue(find("directAdd.success").waitForExistence(timeout: 5))
        app.buttons["완료"].tap()

        // Both sit under 작곡 in 관리 › 카테고리, the project above the task.
        XCTAssertTrue(find("core.now.management").waitForExistence(timeout: 5))
        find("core.now.management").tap()
        XCTAssertTrue(find("management.lifeStructure").waitForExistence(timeout: 5))
        find("management.lifeStructure").tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))
        let header = app.buttons["작곡 세부 카테고리 편집"]
        let project = app.buttons["프로젝트 QA 작곡 앨범"]
        // This fixture's 관리 has no planning session, so a task row is a plain element, not a button.
        let task = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "할 일 QA 가사"))
            .firstMatch
        for _ in 0..<8 where !task.isHittable { app.swipeUp() }
        XCTAssertTrue(header.exists)
        XCTAssertTrue(project.exists)
        XCTAssertTrue(task.isHittable)
        XCTAssertGreaterThan(project.frame.minY, header.frame.minY, "the project is under 작곡")
        XCTAssertGreaterThan(task.frame.minY, project.frame.minY, "projects come before tasks")
        capture("13-items-under-subcategory")
    }

    /// A 세부 카테고리 row of a picker, by its name.
    /// A project made from + › 프로젝트 starts as 유지, and 관리 › 프로젝트 says so. The fixture's
    /// own project is stored active at the pace 집중 had, so it reads 집중.
    func testProjectMadeFromPlusStartsAsMaintenance() {
        find("directAdd.open").tap()
        XCTAssertTrue(find("directAdd.menu").waitForExistence(timeout: 5))
        find("directAdd.menu.project").tap()
        let title = find("directAdd.project.title")
        title.tap()
        title.typeText("QA 신제품 공개")
        app.buttons["창작"].tap()
        reveal("directAdd.project.submit")
        find("directAdd.project.submit").tap()
        XCTAssertTrue(find("directAdd.success").waitForExistence(timeout: 5))
        app.buttons["완료"].tap()

        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 5))
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.projects"].waitForExistence(timeout: 5))
        app.buttons["management.projects"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트"].waitForExistence(timeout: 5))
        let made = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "QA 신제품 공개")).firstMatch
        XCTAssertTrue(made.waitForExistence(timeout: 5))
        XCTAssertTrue(made.label.contains("유지"), made.label)
        XCTAssertFalse(made.label.contains("보류"), made.label)
        let existing = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "앨범 데모 완성")).firstMatch
        XCTAssertTrue(existing.exists)
        XCTAssertTrue(existing.label.contains("집중"), existing.label)
        capture("13-project-from-plus-is-maintenance")
    }

    /// The pickers of + offer 집중, 유지, and 보류 projects and not 완료 ones, and the list of existing
    /// items leaves out the 할 일 of a 완료 project.
    func testProjectPickersOfferTheProjectsThatAreNotDone() {
        app.terminate()
        app.launchArguments = ["-directAddUITestFixture", "-directAddProjectClassificationUITestFixture"]
        app.launch()

        func projectRow(_ prefix: String, _ name: String) -> XCUIElement {
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", prefix, name))
                .firstMatch
        }

        find("directAdd.open").tap()
        XCTAssertTrue(find("directAdd.menu").waitForExistence(timeout: 5))
        find("directAdd.menu.task").tap()
        XCTAssertTrue(projectRow("directAdd.task.project.", "앨범 데모 완성").waitForExistence(timeout: 5))
        XCTAssertTrue(projectRow("directAdd.task.project.", "보류 프로젝트").exists, "A 보류 project is offered")
        XCTAssertFalse(projectRow("directAdd.task.project.", "완료 프로젝트").exists, "A 완료 project is not")
        capture("14-task-project-picker")
        find("directAdd.back").tap()

        find("directAdd.menu.schedule").tap()
        XCTAssertTrue(projectRow("directAdd.schedule.project.", "앨범 데모 완성").waitForExistence(timeout: 5))
        XCTAssertTrue(projectRow("directAdd.schedule.project.", "보류 프로젝트").exists, "A 보류 project is offered")
        XCTAssertFalse(projectRow("directAdd.schedule.project.", "완료 프로젝트").exists, "A 완료 project is not")
        app.buttons["기존 항목"].tap()
        XCTAssertTrue(
            projectRow("directAdd.schedule.source.work.", "보류 프로젝트의 할 일").waitForExistence(timeout: 5),
            "A 할 일 of a 보류 project is offered"
        )
        XCTAssertFalse(
            projectRow("directAdd.schedule.source.work.", "완료 프로젝트의 할 일").exists,
            "A 할 일 of a 완료 project is not"
        )
        capture("15-existing-item-picker")
    }

    /// + › 루틴 can put the routine in a project (2026-11-21, schema V10): 없음, then the projects a
    /// new link may take. Picking one gives the routine the project's 카테고리 and locks the 카테고리
    /// picker, and the project's detail then lists the routine.
    func testRoutineMadeFromPlusJoinsAProject() {
        app.terminate()
        app.launchArguments = ["-directAddUITestFixture", "-directAddProjectClassificationUITestFixture"]
        app.launch()

        find("directAdd.open").tap()
        XCTAssertTrue(find("directAdd.menu").waitForExistence(timeout: 5))
        find("directAdd.menu.routine").tap()
        XCTAssertTrue(find("directAdd.editor.routine").waitForExistence(timeout: 3))
        let health = categoryRow("directAdd.area.", "건강")
        let creative = categoryRow("directAdd.area.", "창작")
        health.tap()
        XCTAssertTrue(health.isSelected)
        XCTAssertTrue(creative.isEnabled, "With no project the 카테고리 can be picked")
        // Each 카테고리's card has its tile before the name (2026-11-21): in this fixture 창작 has the
        // first preset (blue) and 건강 the second (orange).
        XCTAssertGreaterThan(
            app.screenshot().pixelCount(near: overMidnight(CategoryColors.blue), in: creative.frame), 100,
            "창작's card has its tile"
        )
        XCTAssertGreaterThan(
            app.screenshot().pixelCount(near: overMidnight(CategoryColors.orange), in: health.frame), 100,
            "건강's card has its tile"
        )
        capture("15b-routine-category-cards-with-tiles")

        let none = find("directAdd.routine.project.none")
        XCTAssertTrue(none.isSelected)
        let album = categoryRow("directAdd.routine.project.", "앨범 데모 완성")
        XCTAssertTrue(album.exists)
        XCTAssertTrue(categoryRow("directAdd.routine.project.", "보류 프로젝트").exists, "A 보류 project is offered")
        XCTAssertFalse(categoryRow("directAdd.routine.project.", "완료 프로젝트").exists, "A 완료 project is not")
        album.tap()
        XCTAssertTrue(album.isSelected)
        // The 카테고리 is the project's, 창작, as one locked row with its tile (2026-11-21): the cards
        // give way to it, so no other 카테고리 can be picked while the routine is linked.
        let locked = find("directAdd.area.locked")
        XCTAssertTrue(locked.waitForExistence(timeout: 3))
        XCTAssertEqual(locked.value as? String, "창작", "The routine takes the project's 카테고리")
        XCTAssertFalse(health.exists, "No other 카테고리 can be picked")
        XCTAssertFalse(creative.exists, "창작 is the locked row, not a card")
        XCTAssertTrue(find("directAdd.area.followsProject").exists)
        XCTAssertGreaterThan(
            app.screenshot().pixelCount(near: overMidnight(CategoryColors.blue), in: locked.frame), 100,
            "The locked row has 창작's tile"
        )
        capture("16-routine-project-picker")
        // 없음 (of the project) brings the cards back, with 창작 still selected.
        none.tap()
        XCTAssertTrue(none.isSelected)
        XCTAssertTrue(creative.waitForExistence(timeout: 3), "The choices are back")
        XCTAssertTrue(creative.isSelected, "창작, the project's 카테고리, stays selected")
        XCTAssertFalse(health.isSelected)
        XCTAssertTrue(creative.isEnabled)
        XCTAssertFalse(locked.exists)
        album.tap()
        XCTAssertTrue(album.isSelected)
        XCTAssertTrue(locked.waitForExistence(timeout: 3))

        let title = find("directAdd.routine.title")
        title.tap()
        title.typeText("QA 데모 녹음")
        reveal("directAdd.routine.submit")
        find("directAdd.routine.submit").tap()
        XCTAssertTrue(find("directAdd.success").waitForExistence(timeout: 5))
        app.buttons["완료"].tap()

        // 관리 › 프로젝트 › 앨범 데모 완성 lists the routine.
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 5))
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.projects"].waitForExistence(timeout: 5))
        app.buttons["management.projects"].tap()
        let project = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "앨범 데모 완성")).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 5))
        project.tap()
        XCTAssertTrue(app.navigationBars["앨범 데모 완성"].waitForExistence(timeout: 5))
        let routine = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "projectDetail.routine.")
        ).firstMatch
        XCTAssertTrue(routine.waitForExistence(timeout: 5), "The project's detail lists the routine")
        XCTAssertTrue(routine.label.hasPrefix("QA 데모 녹음"), routine.label)
        capture("17-project-detail-lists-routine")
    }

    /// + › 루틴 asks for one length (2026-11-22): a switch for 한 번에 걸리는 시간 and one duration,
    /// with no 줄임 or 최소 length. The routine it makes reads its one length in 관리 › 루틴, under
    /// 유지, which has no icon before it.
    func testPlusRoutineAsksForOneLength() {
        find("directAdd.open").tap()
        XCTAssertTrue(find("directAdd.menu").waitForExistence(timeout: 5))
        find("directAdd.menu.routine").tap()
        XCTAssertTrue(find("directAdd.editor.routine").waitForExistence(timeout: 3))
        let title = find("directAdd.routine.title")
        title.tap()
        title.typeText("저녁 산책")
        app.keyboards.buttons["Return"].tap()
        categoryRow("directAdd.area.", "건강").tap()
        let lengthSwitch = find("directAdd.routine.duration.toggle")
        reveal("directAdd.routine.duration.toggle")
        XCTAssertEqual(lengthSwitch.label, "한 번에 걸리는 시간 정하기")
        lengthSwitch.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(find("directAdd.routine.duration").waitForExistence(timeout: 3))
        for word in ["줄임", "평소", "상황별 시간"] {
            XCTAssertFalse(
                app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", word)).firstMatch.exists,
                "+ › 루틴 has no \(word)"
            )
        }
        XCTAssertEqual(
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier BEGINSWITH %@", "directAdd.routine.duration"))
                .matching(NSPredicate(format: "identifier ENDSWITH %@", ".toggle"))
                .count,
            1,
            "One length switch"
        )
        capture("plus-routine-one-length")
        // The duration wheels push 추가 down to the sheet's edge, where it still counts as hittable.
        let submit = find("directAdd.routine.submit")
        revealAbove(submit, limit: app.windows.firstMatch.frame.maxY - 40)
        submit.tap()
        XCTAssertTrue(find("directAdd.success").waitForExistence(timeout: 5))
        app.buttons["완료"].tap()

        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 5))
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.routines"].waitForExistence(timeout: 5))
        app.buttons["management.routines"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "저녁 산책")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("유지, 건강, 한 회 60분"), row.label)
        XCTAssertTrue(app.staticTexts["유지"].exists)
        XCTAssertFalse(app.images["leaf.fill"].exists, "No icon stands before 유지")
        capture("plus-routine-in-the-list")
    }

    /// + › 메모 (박건, 2026-12-03) comes right after 일정. Its form asks for a name, two dates, and a 카테고리
    /// that may be 없음, and the 메모 it makes is in the calendar, with the detail a copied 메모 has.
    func testPlusMakesAMemoTheCalendarShows() {
        find("directAdd.open").tap()
        let memo = find("directAdd.menu.memo")
        XCTAssertTrue(memo.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(memo.frame.minY, find("directAdd.menu.schedule").frame.minY)
        XCTAssertLessThan(memo.frame.minY, find("directAdd.menu.task").frame.minY)
        capture("memo-1-menu")
        memo.tap()

        XCTAssertTrue(find("directAdd.editor.memo").waitForExistence(timeout: 3))
        let submit = find("directAdd.memo.submit")
        XCTAssertFalse(submit.isEnabled, "A 메모 needs a name")
        XCTAssertTrue(find("directAdd.memo.category.none").isSelected, "No 카테고리 until one is picked")
        let title = find("directAdd.memo.title")
        title.tap()
        title.typeText("제주 여행")
        app.keyboards.buttons["Return"].tap()
        // One day, today, until the days are picked. The first day takes the last along, and the last
        // cannot be picked before the first.
        XCTAssertEqual(memoDays, ["2026. 9. 7.", "2026. 9. 7."])
        pickSeptember(9, in: "directAdd.memo.last")
        XCTAssertEqual(memoDays, ["2026. 9. 7.", "2026. 9. 9."])
        pickSeptember(8, in: "directAdd.memo.first")
        XCTAssertEqual(memoDays, ["2026. 9. 8.", "2026. 9. 10."])
        find("directAdd.memo.last").tap()
        XCTAssertTrue(september(8).waitForExistence(timeout: 3))
        XCTAssertTrue(september(8).isEnabled)
        XCTAssertFalse(september(7).isEnabled, "The day before the first")
        closeCalendar()
        pickSeptember(7, in: "directAdd.memo.first")
        XCTAssertEqual(memoDays, ["2026. 9. 7.", "2026. 9. 9."])
        capture("memo-2-form")
        let health = categoryRow("directAdd.memo.category.", "건강")
        health.tap()
        XCTAssertTrue(health.isSelected)
        reveal("directAdd.memo.submit")
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
        XCTAssertTrue(find("directAdd.success").waitForExistence(timeout: 5))
        XCTAssertEqual(find("directAdd.success").label, "메모를 추가했어요")
        app.buttons["완료"].tap()

        // Today's calendar shows it at once, and 주 as one bar across its days.
        let shown = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "제주 여행")).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: 5))
        capture("memo-3-day")
        app.buttons["주"].firstMatch.tap()
        let bar = app.buttons.matching(NSPredicate(
            format: "label == %@", "제주 여행, 메모, 9월 7일부터 9월 9일까지"
        )).firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        capture("memo-4-week")

        // Its detail is a copied 메모's: its name, dates, and 카테고리 change there, and it can be deleted.
        bar.tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["scheduleCalendar.detail.title"].exists)
        XCTAssertTrue(app.buttons["scheduleCalendar.detail.editDate"].exists)
        XCTAssertTrue(find("scheduleCalendar.detail.category").exists)
        let delete = app.buttons["scheduleCalendar.detail.deleteMemo"]
        for _ in 0..<4 where !delete.isHittable { app.swipeUp() }
        capture("memo-5-detail")
        delete.tap()
        app.alerts.buttons["메모 지우기"].tap()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5), "A deleted 메모 leaves the calendar")
    }

    /// 시작 날짜 and 종료 날짜 of the 메모 form, as they read.
    private var memoDays: [String?] {
        ["directAdd.memo.first", "directAdd.memo.last"].map { find($0).buttons.firstMatch.value as? String }
    }

    /// A day of September in the calendar a date picker opened, in English or in Korean.
    private func september(_ day: Int) -> XCUIElement {
        app.datePickers.buttons.matching(NSPredicate(
            format: "label ENDSWITH %@ OR label BEGINSWITH %@", " September \(day)", "9월 \(day)일"
        )).firstMatch
    }

    private func pickSeptember(_ day: Int, in picker: String) {
        find(picker).tap()
        XCTAssertTrue(september(day).waitForExistence(timeout: 3))
        september(day).tap()
        closeCalendar()
    }

    /// A tap outside the calendar closes it, and the form stays.
    private func closeCalendar() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(app.buttons["DatePicker.NextMonth"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(find("directAdd.editor.memo").waitForExistence(timeout: 3))
    }

    /// Step 1 S12: + › 일정's 시작 and 종료 and + › 할 일's length are picked in quarter hours, so
    /// from 00 the next minute on a wheel is 15.
    func testScheduleTimesAndLengthsStepByAQuarterHour() {
        find("directAdd.open").tap()
        XCTAssertTrue(find("directAdd.menu").waitForExistence(timeout: 5))
        find("directAdd.menu.schedule").tap()
        XCTAssertTrue(find("directAdd.editor.schedule").waitForExistence(timeout: 3))
        reveal("firstRun.clock.종료")
        let start = find("firstRun.clock.시작")
        XCTAssertEqual(start.value as? String, "09:00")
        let startMinute = start.pickerWheels.element(boundBy: 1)
        XCTAssertEqual(startMinute.value as? String, "00")
        turnOneRowDown(startMinute)
        XCTAssertEqual(startMinute.value as? String, "15", "The minute after 00 is 15")
        turnOneRowDown(startMinute)
        XCTAssertEqual(startMinute.value as? String, "30")
        XCTAssertEqual(start.value as? String, "09:30")
        capture("s12-schedule-times-in-quarter-hours")
        find("directAdd.back").tap()

        XCTAssertTrue(find("directAdd.menu").waitForExistence(timeout: 3))
        find("directAdd.menu.task").tap()
        XCTAssertTrue(find("directAdd.editor.task").waitForExistence(timeout: 3))
        reveal("directAdd.task.effort.toggle")
        find("directAdd.task.effort.toggle").coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let length = find("directAdd.task.effort")
        XCTAssertTrue(length.waitForExistence(timeout: 3))
        reveal("directAdd.task.effort")
        XCTAssertEqual(length.value as? String, "1시간")
        let lengthMinute = length.pickerWheels.element(boundBy: 1)
        XCTAssertEqual(lengthMinute.value as? String, "00")
        turnOneRowDown(lengthMinute)
        XCTAssertEqual(lengthMinute.value as? String, "15", "The minute after 00 is 15")
        XCTAssertEqual(length.value as? String, "1시간 15분")
        capture("s12-task-length-in-quarter-hours")
    }

    /// A tight week places fewer occurrences, not shorter ones (2026-11-22). Three free hours hold
    /// three of the four occurrences of two routines that still store 30 and 15 minutes as shorter
    /// lengths; the proposal keeps each at 60 minutes and names the one it leaves out, and names
    /// nothing as shortened.
    func testTightWeekPlacesFewerOccurrencesNotShorterOnes() {
        app.terminate()
        app.launchArguments = ["-directAddUITestFixture", "-directAddTightWeekUITestFixture"]
        app.launch()
        XCTAssertTrue(find("core.tab.plan").waitForExistence(timeout: 10))
        // Plan opens on the planning screen itself (2026-11-28).
        find("core.tab.plan").tap()
        let plan = find("phase6h.plan")
        XCTAssertTrue(plan.waitForExistence(timeout: 10))
        revealAbove(plan, limit: find("core.tab.plan").frame.minY - 8)
        plan.tap()

        XCTAssertTrue(find("phase6h.proposal.review").waitForExistence(timeout: 20))
        // Three new rows and no move.
        let added = app.descendants(matching: .any).matching(NSPredicate(format: "label ENDSWITH %@", "새 계획 제안"))
        XCTAssertEqual(added.count, 3)
        XCTAssertFalse(app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "이동 후")
        ).firstMatch.exists)
        let leftOut = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "자주 1회 못 넣음")).firstMatch
        for _ in 0..<8 where !leftOut.isHittable { app.swipeUp() }
        XCTAssertTrue(leftOut.exists, "The proposal names the occurrence it leaves out")
        XCTAssertFalse(
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "줄임")).firstMatch.exists,
            "Nothing is named as shortened"
        )
        capture("tight-week-proposal")
        XCTAssertFalse(find("phase6h.applied").exists)
    }

    /// Scrolls until the element sits wholly above `limit`: one under the tab bar or at a sheet's
    /// edge still counts as hittable, and a tap there misses it.
    private func revealAbove(_ element: XCUIElement, limit: CGFloat) {
        for _ in 0..<10 where !element.exists || element.frame.maxY > limit { app.swipeUp() }
        XCTAssertLessThanOrEqual(element.frame.maxY, limit)
    }

    private func categoryRow(_ prefix: String, _ name: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", prefix, name))
            .firstMatch
    }

    private func find(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", identifier))
            .firstMatch
    }

    private func reveal(_ identifier: String) {
        let element = find(identifier)
        for _ in 0..<10 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

    /// Taps the row under the one a wheel has selected, which turns the wheel to it.
    private func turnOneRowDown(_ wheel: XCUIElement) {
        wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: 32))
            .tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
