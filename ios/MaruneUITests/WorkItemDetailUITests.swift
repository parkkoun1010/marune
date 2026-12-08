import XCTest

/// A task's detail changes it in place (2026-11-22), and a task's 상태 is one of four, over the
/// in-memory fixture `-categoryItemsUITestFixture` (see `CategoryItemsFixture`, the clock frozen at
/// 2026-09-05 09:00): the standalone tasks 가사 쓰기 (시작 전, in 창작) and 악보 정리 (완료), and the
/// project 새 앨범 데모 with its 할 일 (곡 순서 정하기, 녹음 일정 잡기, and 믹싱 맡기기, stored 제외).
/// 창작, 건강, and 관계 are blue, orange, and green.
@MainActor
final class WorkItemDetailUITests: XCTestCase {
    private var app: XCUIApplication!

    private func launch() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            "-uiTestingInMemoryStore", "-categoryItemsUITestFixture",
            "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func value(_ element: XCUIElement) -> String { element.value as? String ?? "" }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// 관리 › 할 일, from Now.
    private func openTaskList() {
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.workItems"].waitForExistence(timeout: 5))
        app.buttons["management.workItems"].tap()
        XCTAssertTrue(app.navigationBars["할 일"].waitForExistence(timeout: 5))
    }

    /// A task of 관리 › 할 일 opens its detail.
    private func openTask(_ title: String) {
        let row = app.staticTexts[title]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "No \(title) in the list")
        row.tap()
        XCTAssertTrue(element("workItemDetail.status").waitForExistence(timeout: 5), "No detail of \(title)")
    }

    /// Opens the menu of a row and taps one of its items.
    private func choose(_ item: String, in row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        row.tap()
        let button = app.buttons[item]
        XCTAssertTrue(button.waitForExistence(timeout: 3), "\(item) is not in the menu", file: file, line: line)
        button.tap()
    }

    /// Scrolls up until the element ends above the bottom bar. `isHittable` is true for an element
    /// under the bar, and a tap there lands on the bar, so the bar's own top is what it is measured against.
    private func revealAboveBar(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let barTop = self.element("core.tab.now").frame.minY
        var swipes = 0
        while !element.exists || element.frame.maxY > barTop - 4, swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertLessThanOrEqual(
            element.frame.maxY, barTop,
            "\(element) ends under the bottom bar at \(element.frame.maxY), which starts at \(barTop)",
            file: file, line: line
        )
    }

    private func waitForValue(
        _ row: XCUIElement, _ expected: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        let reached = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", expected), object: row
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [reached], timeout: 8), .completed,
            "The row reads \(value(row)), not \(expected)", file: file, line: line
        )
    }

    // MARK: Every row

    func testATaskDetailIsOneEditableScreenWithTheFourStatuses() {
        launch()
        openTaskList()
        // The list says each task's 상태 in the four words: 가사 쓰기 is 시작 전, 악보 정리 is 완료 under
        // the heading of the finished ones.
        XCTAssertTrue(app.staticTexts["시작 전"].exists)
        XCTAssertTrue(element("workItemList.done").exists)
        XCTAssertTrue(app.staticTexts["완료한 할 일"].exists, "Only 완료 is under the finished ones")
        XCTAssertTrue(app.staticTexts["완료"].exists)
        openTask("가사 쓰기")

        // Every row of the detail, each with its name and its value, and no header over them.
        let status = element("workItemDetail.status")
        let project = element("workItemDetail.project")
        let lifeArea = element("workItemDetail.lifeArea")
        let subcategory = element("workItemDetail.category")
        let deadline = element("workItemDetail.deadline")
        let estimate = element("workItemDetail.estimate")
        for (row, name, shown) in [
            (status, "상태", "시작 전"), (project, "프로젝트", "없음"), (lifeArea, "카테고리", "창작"),
            (subcategory, "세부 카테고리", "없음"), (deadline, "마감", "없음"), (estimate, "예상 시간", "없음"),
        ] {
            XCTAssertTrue(row.exists, "No \(name) row")
            XCTAssertEqual(row.label, name)
            XCTAssertEqual(value(row), shown, name)
        }
        XCTAssertEqual(value(app.switches["workItemDetail.critical"]), "0")
        XCTAssertTrue(element("workItemDetail.notes.edit").exists, "메모 has its pencil")
        XCTAssertTrue(app.buttons["workItemDetail.findTime"].exists)
        XCTAssertTrue(element("workItemDetail.actions").exists, "⋯ keeps the full editor and 삭제")
        XCTAssertFalse(app.staticTexts["할 일"].exists, "The rows are the first group, with no title of their own")
        // 상태 shows the word alone, with no glyph before it (2026-11-23). The circle of "○ 시작 전" stood
        // 86-107pt from the row's trailing edge, and the word with its ⌃⌄ fills only the last 68pt.
        let glyphStrip = CGRect(x: status.frame.maxX - 104, y: status.frame.minY, width: 16, height: status.frame.height)
        XCTAssertEqual(
            app.screenshot().pixelCount(in: glyphStrip) { red, _, blue in red > 100 && blue > 130 }, 0,
            "A glyph stands before the word of the 상태 row"
        )
        attach("01-task-detail-top")

        // 상태: the four words, in order, the current one checked, and no 막힘 or 제외.
        status.tap()
        let items = ["시작 전", "진행 중", "보류", "완료"].map { app.buttons[$0] }
        XCTAssertTrue(items[0].waitForExistence(timeout: 3))
        XCTAssertEqual(items.map(\.frame.minY), items.map(\.frame.minY).sorted(), "시작 전, 진행 중, 보류, 완료")
        XCTAssertEqual(items.map(\.isSelected), [true, false, false, false], "시작 전 is checked")
        XCTAssertFalse(app.buttons["막힘"].exists)
        XCTAssertFalse(app.buttons["제외"].exists)
        attach("02-status-menu-four-words")
        items[1].tap()
        waitForValue(status, "진행 중")

        // 카테고리: each 카테고리 with its tile, and the row has the tile of the one the task is in.
        let blue = overMidnight(CategoryColors.blue)
        let orange = overMidnight(CategoryColors.orange)
        XCTAssertGreaterThan(app.screenshot().pixelCount(near: blue, in: lifeArea.frame), 30, "창작's tile on the row")
        lifeArea.tap()
        XCTAssertTrue(app.buttons["건강"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["관계"].exists)
        XCTAssertTrue(app.buttons["창작"].isSelected, "창작 is checked")
        attach("03-category-menu-with-tiles")
        app.buttons["건강"].tap()
        waitForValue(lifeArea, "건강")
        XCTAssertGreaterThan(app.screenshot().pixelCount(near: orange, in: lifeArea.frame), 30, "건강's tile on the row")
        XCTAssertTrue(subcategory.waitForNonExistence(timeout: 5), "건강 has no 세부 카테고리 to pick")
        choose("창작", in: lifeArea)
        waitForValue(lifeArea, "창작")

        // 세부 카테고리: 없음 and the ones of 창작.
        XCTAssertTrue(subcategory.waitForExistence(timeout: 5))
        subcategory.tap()
        XCTAssertTrue(app.buttons["작곡"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["없음"].isSelected, "없음 is checked")
        app.buttons["작곡"].tap()
        waitForValue(subcategory, "작곡")
        attach("04-detail-after-edits")
    }

    func testTheDeadlineTheEstimateTheStarTheNoteAndTheNameChangeInPlace() {
        launch()
        openTaskList()
        openTask("가사 쓰기")
        let deadline = element("workItemDetail.deadline")
        let picker = element("workItemDetail.deadline.picker")
        let today = element("workItemDetail.deadline.today")
        let remove = element("workItemDetail.deadline.remove")

        // 마감: a tap opens the calendar and writes nothing, and 오늘로 정하기 sets the day of the clock.
        deadline.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        XCTAssertTrue(today.exists, "With no deadline the button is 오늘로 정하기")
        XCTAssertFalse(remove.exists)
        XCTAssertEqual(value(deadline), "없음", "Opening the calendar saves nothing")
        attach("05-deadline-calendar-open")
        deadline.tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 3))
        XCTAssertEqual(value(deadline), "없음", "Closing it with nothing picked saves nothing")
        deadline.tap()
        XCTAssertTrue(today.waitForExistence(timeout: 3))
        revealAboveBar(today)
        today.tap()
        waitForValue(deadline, "9월 5일")
        XCTAssertTrue(picker.waitForNonExistence(timeout: 3), "오늘로 정하기 closes the calendar")

        // A day picked in the calendar is saved at once, and 마감 없애기 takes the deadline away.
        deadline.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        XCTAssertTrue(remove.exists, "With a deadline the button is 마감 없애기")
        XCTAssertFalse(today.exists)
        let day = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "September 12", "9월 12일")
        ).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 3))
        revealAboveBar(day)
        day.tap()
        waitForValue(deadline, "9월 12일")
        revealAboveBar(remove)
        remove.tap()
        waitForValue(deadline, "없음")
        XCTAssertTrue(picker.waitForNonExistence(timeout: 3))

        // 예상 시간: 없음 and the lengths, every quarter hour from 15 to 240분 since step 1 S12, the one
        // chosen saved at once.
        let estimate = element("workItemDetail.estimate")
        estimate.tap()
        for item in ["없음"] + stride(from: 15, through: 240, by: 15).map({ "\($0)분" }) {
            XCTAssertTrue(app.buttons[item].waitForExistence(timeout: 3), "No \(item) in the 예상 시간 menu")
        }
        XCTAssertTrue(app.buttons["없음"].isSelected)
        attach("06-estimate-menu")
        app.buttons["45분"].tap()
        waitForValue(estimate, "45분")

        // 핵심 할 일: a switch in place.
        let critical = app.switches["workItemDetail.critical"]
        XCTAssertEqual(value(critical), "0")
        critical.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(value(critical), "1")

        // 메모: the pencil opens a small sheet, 취소 leaves it and 저장 writes it.
        element("workItemDetail.notes.edit").tap()
        let field = element("projectTextEdit.field")
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertTrue(app.navigationBars["메모"].exists)
        field.typeText("후렴을 먼저 쓴다")
        app.buttons["projectTextEdit.cancel"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["후렴을 먼저 쓴다"].exists, "취소 saves nothing")
        element("workItemDetail.notes.edit").tap()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("후렴을 먼저 쓴다")
        attach("07-notes-sheet")
        app.buttons["projectTextEdit.save"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["후렴을 먼저 쓴다"].waitForExistence(timeout: 3))

        // The name: a tap on the title offers 이름 바꾸기, which edits it there. A name of only spaces
        // is refused with the words of the editor, and the title keeps the stored name.
        app.navigationBars.buttons["가사 쓰기"].tap()
        XCTAssertTrue(app.buttons["이름 바꾸기"].waitForExistence(timeout: 3))
        app.buttons["이름 바꾸기"].tap()
        app.typeText("후렴 가사 쓰기")
        app.keyboards.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["후렴 가사 쓰기"].waitForExistence(timeout: 4))
        app.navigationBars.buttons["후렴 가사 쓰기"].tap()
        app.buttons["이름 바꾸기"].tap()
        app.typeText("   ")
        app.keyboards.buttons["Done"].tap()
        XCTAssertTrue(app.alerts["문제가 생겼어요"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.alerts["문제가 생겼어요"].staticTexts["할 일 제목을 입력해 주세요."].exists)
        app.alerts["문제가 생겼어요"].buttons["확인"].tap()
        XCTAssertTrue(app.navigationBars["후렴 가사 쓰기"].waitForExistence(timeout: 4))
        attach("08-detail-after-edits")

        // What was changed is stored: the list reads the new name, and the detail reads the rest.
        app.navigationBars["후렴 가사 쓰기"].buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["후렴 가사 쓰기"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["가사 쓰기"].exists, "The old name is gone")
        openTask("후렴 가사 쓰기")
        XCTAssertEqual(value(element("workItemDetail.estimate")), "45분")
        XCTAssertEqual(value(app.switches["workItemDetail.critical"]), "1")
        XCTAssertEqual(value(element("workItemDetail.deadline")), "없음")
    }

    // MARK: A task in a project

    func testATaskInAProjectShowsItsProjectsCategoryAsLockedRows() {
        launch()
        openTaskList()
        openTask("가사 쓰기")
        let project = element("workItemDetail.project")
        let lifeArea = element("workItemDetail.lifeArea")
        let locked = element("workItemDetail.lifeArea.locked")
        XCTAssertFalse(locked.exists)

        // 프로젝트: 없음 and the projects a new link may take, not the finished ones.
        project.tap()
        XCTAssertTrue(app.buttons["새 앨범 데모"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["없음"].isSelected, "없음 is checked")
        XCTAssertFalse(app.buttons["옛 앨범"].exists, "A 완료 project is not offered")
        XCTAssertFalse(app.buttons["건강 검진"].exists)
        app.buttons["새 앨범 데모"].tap()
        waitForValue(project, "새 앨범 데모")

        // The 카테고리 is the project's, one locked row with its tile and a note, and nothing to pick.
        XCTAssertTrue(locked.waitForExistence(timeout: 5))
        XCTAssertEqual(locked.label, "카테고리")
        XCTAssertEqual(value(locked), "창작")
        XCTAssertTrue(lifeArea.waitForNonExistence(timeout: 5), "No menu of 카테고리 while the task is in a project")
        XCTAssertTrue(app.staticTexts["프로젝트의 카테고리를 따라요."].exists)
        XCTAssertGreaterThan(
            app.screenshot().pixelCount(near: overMidnight(CategoryColors.blue), in: locked.frame), 30,
            "The locked row has 창작's tile"
        )
        attach("09-project-task-locked-category")

        // 없음 takes it out of the project, keeping the 카테고리, and the menu is back.
        choose("없음", in: project)
        waitForValue(project, "없음")
        XCTAssertTrue(lifeArea.waitForExistence(timeout: 5))
        XCTAssertEqual(value(lifeArea), "창작")
        XCTAssertTrue(locked.waitForNonExistence(timeout: 5))
    }

    func testAProjectsOwnTaskOpensTheSameDetailWithItsProjectsCategoryAndSubcategory() {
        launch()
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.projects"].waitForExistence(timeout: 5))
        app.buttons["management.projects"].tap()
        let album = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "새 앨범 데모")).firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 5))
        album.tap()
        XCTAssertTrue(app.navigationBars["새 앨범 데모"].waitForExistence(timeout: 5))

        // The project's 세부 카테고리, which its 할 일 follow.
        let projectSubcategory = element("projectDetail.activityCategory")
        XCTAssertTrue(projectSubcategory.waitForExistence(timeout: 3))
        choose("작곡", in: projectSubcategory)
        waitForValue(projectSubcategory, "작곡")

        // The status menu of a 할 일's row lists the four, and a 할 일 stored 제외 says 보류.
        let statusMenu = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "stepStatus.")).firstMatch
        XCTAssertTrue(statusMenu.waitForExistence(timeout: 3))
        statusMenu.tap()
        for word in ["시작 전", "진행 중", "보류", "완료"] {
            XCTAssertTrue(app.buttons[word].waitForExistence(timeout: 3), "No \(word) in the status menu")
        }
        XCTAssertFalse(app.buttons["막힘"].exists)
        XCTAssertFalse(app.buttons["제외"].exists)
        attach("10-project-step-status-menu")
        app.buttons["진행 중"].tap()
        XCTAssertTrue(app.staticTexts["보류"].exists, "믹싱 맡기기, stored 제외, says 보류")
        XCTAssertFalse(app.staticTexts["제외"].exists)

        // The 할 일's row opens the one detail: its project, and the project's 카테고리 and 세부 카테고리
        // as locked rows, with the other rows in place.
        let step = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "step.detail.", "곡 순서 정하기"
        )).firstMatch
        XCTAssertTrue(step.waitForExistence(timeout: 3))
        step.tap()
        XCTAssertTrue(element("workItemDetail.status").waitForExistence(timeout: 5))
        XCTAssertEqual(value(element("workItemDetail.project")), "새 앨범 데모")
        let lifeArea = element("workItemDetail.lifeArea.locked")
        let subcategory = element("workItemDetail.category.locked")
        XCTAssertTrue(lifeArea.exists)
        XCTAssertEqual(value(lifeArea), "창작")
        XCTAssertTrue(subcategory.exists)
        XCTAssertEqual(value(subcategory), "작곡")
        XCTAssertTrue(app.staticTexts["프로젝트의 카테고리와 세부 카테고리를 따라요."].exists)
        XCTAssertFalse(element("workItemDetail.lifeArea").exists)
        XCTAssertFalse(element("workItemDetail.category").exists)
        attach("11-project-task-detail-locked-rows")

        // The rows that are the task's own change in place.
        let estimate = element("workItemDetail.estimate")
        choose("30분", in: estimate)
        waitForValue(estimate, "30분")
        let status = element("workItemDetail.status")
        choose("완료", in: status)
        waitForValue(status, "완료")
        XCTAssertTrue(element("workItemDetail.completedAt").waitForExistence(timeout: 5))
    }

    // MARK: 보류

    func testATaskOnHoldStaysVisibleMarkedAndGivenNoTime() {
        launch()
        // Reflect before: one task is left (가사 쓰기), and the finished one is not.
        XCTAssertTrue(app.buttons["core.tab.reflect"].waitForExistence(timeout: 20))
        app.buttons["core.tab.reflect"].tap()
        let left = element("core.reflect.tasks.left")
        XCTAssertTrue(left.waitForExistence(timeout: 10))
        XCTAssertEqual(left.label, "지금 남은 할 일 1개")

        app.buttons["core.reflect.management"].tap()
        XCTAssertTrue(app.buttons["management.workItems"].waitForExistence(timeout: 5))
        app.buttons["management.workItems"].tap()
        XCTAssertTrue(app.navigationBars["할 일"].waitForExistence(timeout: 5))
        openTask("가사 쓰기")
        let status = element("workItemDetail.status")
        XCTAssertTrue(app.buttons["workItemDetail.findTime"].exists)

        // 보류: no 시간 잡기, and the words that say why.
        choose("보류", in: status)
        waitForValue(status, "보류")
        XCTAssertTrue(app.buttons["workItemDetail.findTime"].waitForNonExistence(timeout: 5))
        let note = element("workItemDetail.onHold")
        XCTAssertTrue(note.waitForExistence(timeout: 3))
        XCTAssertEqual(note.label, "보류인 할 일이에요. 상태를 바꾼 뒤 시간을 잡아 주세요.")
        attach("12-task-on-hold")
        // Picking 보류 again writes nothing and changes nothing.
        choose("보류", in: status)
        waitForValue(status, "보류")

        // The list keeps it among the open ones, marked 보류; only 악보 정리 is under the finished ones.
        app.navigationBars["가사 쓰기"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["할 일"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["가사 쓰기"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["보류"].exists, "The task on hold says 보류")
        XCTAssertFalse(app.staticTexts["남은 할 일이 없어요."].exists, "A task on hold is still in the list")
        XCTAssertTrue(element("workItemList.done").exists)
        attach("13-list-with-task-on-hold")

        // Reflect counts it as left no longer, and it is not a failure there.
        app.navigationBars["할 일"].buttons.firstMatch.tap()
        app.navigationBars["관리"].buttons.firstMatch.tap()
        let reached = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "지금 남은 할 일 0개"), object: left
        )
        XCTAssertEqual(XCTWaiter.wait(for: [reached], timeout: 10), .completed, "Reflect says \(left.label)")

        // 관리 › 카테고리 lists it with the open ones, with the word, and 완료 hides behind the switch.
        app.buttons["core.reflect.management"].tap()
        XCTAssertTrue(app.buttons["management.lifeStructure"].waitForExistence(timeout: 5))
        app.buttons["management.lifeStructure"].tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))
        let lyrics = app.buttons["할 일 가사 쓰기"]
        XCTAssertTrue(lyrics.waitForExistence(timeout: 5), "A task on hold stays listed under its 카테고리")
        XCTAssertEqual(value(lyrics), "보류")
        XCTAssertFalse(app.buttons["할 일 악보 정리"].exists, "완료 is behind the switch of 끝난 것")
        attach("14-category-listing-with-task-on-hold")
    }

    // MARK: The full editor and 삭제

    func testTheDetailMenuHasTheFullEditorAndDelete() {
        launch()
        openTaskList()
        openTask("가사 쓰기")
        element("workItemDetail.actions").tap()
        XCTAssertTrue(element("workItemDetail.edit").waitForExistence(timeout: 3))
        XCTAssertTrue(element("workItemDetail.delete").exists)
        element("workItemDetail.edit").tap()

        // The editor holds the name, 메모, 예상 시간, and 핵심 할 일, saved in one write.
        let title = element("workItemEditor.title")
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(value(title), "가사 쓰기")
        title.tap()
        title.typeText(" 다듬기")
        let notes = element("workItemEditor.notes")
        notes.tap()
        notes.typeText("두 번째 절")
        let minutes = element("workItemEditor.estimatedMinutes")
        minutes.tap()
        minutes.typeText("50")
        attach("15-full-editor")
        app.buttons["workItemEditor.save"].tap()
        XCTAssertTrue(app.navigationBars["가사 쓰기 다듬기"].waitForExistence(timeout: 5))
        XCTAssertEqual(value(element("workItemDetail.estimate")), "50분", "A length that is not in the menu is listed")
        XCTAssertTrue(app.staticTexts["두 번째 절"].exists)

        // 삭제 asks first, and then the task is gone from the list.
        // The dialog opens from the ⋯ as a popover, which a tap outside closes with nothing deleted. The
        // tap lands on the empty strip between 시간 잡기 and the tab bar; the status bar does not close it.
        let warning = app.staticTexts["할 일은 보관함 없이 바로 삭제돼요. 되돌릴 수 없어요."]
        element("workItemDetail.actions").tap()
        element("workItemDetail.delete").tap()
        XCTAssertTrue(warning.waitForExistence(timeout: 5), "삭제 asks first")
        attach("16-delete-asks-first")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
        XCTAssertTrue(warning.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.navigationBars["가사 쓰기 다듬기"].exists, "Closing the dialog keeps the task")
        element("workItemDetail.actions").tap()
        element("workItemDetail.delete").tap()
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        app.buttons["할 일 삭제"].tap()
        XCTAssertTrue(app.navigationBars["할 일"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["가사 쓰기 다듬기"].exists)
        XCTAssertTrue(app.staticTexts["남은 할 일이 없어요."].waitForExistence(timeout: 5))
    }
}
