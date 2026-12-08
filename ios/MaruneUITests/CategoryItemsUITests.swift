import XCTest

/// 관리 › 카테고리 with the projects, tasks, and routines under each 카테고리, over the in-memory
/// fixture `-categoryItemsUITestFixture` (see `CategoryItemsFixture`).
///
/// - 창작: 세부 카테고리 작곡 with the routine 요가 연습 under it. The project 새 앨범 데모, the
///   task 가사 쓰기, and the routine 리듬 연습. Finished: the project 옛 앨범, the task 악보 정리,
///   and the routine 옛 루틴.
/// - 건강: only a finished project, 건강 검진. 관계: nothing.
@MainActor
final class CategoryItemsUITests: XCTestCase {
    // The count lines of 창작, 건강, and 관계 while finished items are hidden and while they are shown.
    private let creativeHidden = "세부 카테고리 1 · 프로젝트 1 · 할 일 1 · 루틴 2"
    private let creativeShown = "세부 카테고리 1 · 프로젝트 2 · 할 일 2 · 루틴 3"
    private let nothing = "세부 카테고리 0 · 프로젝트 0 · 할 일 0 · 루틴 0"
    private let healthShown = "세부 카테고리 0 · 프로젝트 1 · 할 일 0 · 루틴 0"

    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += [
            "-uiTestingInMemoryStore", "-categoryItemsUITestFixture",
            "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-AppleInterfaceStyle", "Dark",
        ] + arguments
        app.launch()
        return app
    }

    private func openCategories(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.lifeStructure"].waitForExistence(timeout: 5))
        app.buttons["management.lifeStructure"].tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["lifeStructure.showFinished"].waitForExistence(timeout: 5))
    }

    /// Scrolls until the element can be tapped: up to the top first, then down.
    private func reveal(
        _ element: XCUIElement, in app: XCUIApplication,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        if !element.isHittable {
            for _ in 0..<3 { app.swipeDown() }
        }
        var swipes = 0
        while !element.isHittable, swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(element.isHittable, "\(element) cannot be reached", file: file, line: line)
    }

    private func row(_ app: XCUIApplication, _ kind: String, _ title: String) -> XCUIElement {
        app.buttons["\(kind) \(title)"]
    }

    private func value(_ element: XCUIElement) -> String { element.value as? String ?? "" }

    private func attach(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func line(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.staticTexts[text]
    }

    /// How many static texts say exactly this. The count lines of 건강 and 관계 can read the same.
    private func lines(_ app: XCUIApplication, _ text: String) -> Int {
        app.staticTexts.matching(NSPredicate(format: "label == %@", text)).count
    }

    // MARK: the list and the switch

    func testCategoryScreenListsItemsAndTheSwitchShowsFinishedOnes() {
        let app = launch()
        openCategories(app)

        // The switch starts off, and the finished items are not listed.
        let showFinished = app.switches["lifeStructure.showFinished"]
        XCTAssertEqual(value(showFinished), "0")
        let album = row(app, "프로젝트", "새 앨범 데모")
        let task = row(app, "할 일", "가사 쓰기")
        let rhythm = row(app, "루틴", "리듬 연습")
        let composing = app.buttons["작곡 세부 카테고리 편집"]
        let yoga = row(app, "루틴", "요가 연습")
        reveal(album, in: app)
        for element in [task, rhythm, composing, yoga] {
            XCTAssertTrue(element.waitForExistence(timeout: 3), "\(element)")
        }
        for finished in [
            row(app, "프로젝트", "옛 앨범"), row(app, "할 일", "악보 정리"),
            row(app, "루틴", "옛 루틴"), row(app, "프로젝트", "건강 검진"),
        ] {
            XCTAssertFalse(finished.exists, "A finished item is listed with the switch off: \(finished)")
        }
        // Each row says what it is: 할 일 N개 for a project, 주 N회 · M분 for a routine, nothing for a task.
        XCTAssertEqual(value(album), "할 일 2개")
        XCTAssertEqual(value(task), "")
        XCTAssertEqual(value(rhythm), "주 2회 · 30분")
        XCTAssertEqual(value(yoga), "주 3회 · 45분")

        // The order is projects, tasks, routines, and then the 세부 카테고리 with its routine.
        let positions = [album, task, rhythm, composing, yoga].map(\.frame.minY)
        XCTAssertEqual(positions, positions.sorted(), "The rows are out of order: \(positions)")
        XCTAssertTrue(line(app, creativeHidden).exists, "The count line of 창작")
        attach(app, name: "01-switch-off")

        // 건강 has only a finished item, so it says so and offers it. 관계 has nothing.
        let revealFinished = app.buttons.matching(NSPredicate(format: "label == %@", "끝난 것 1개 보기")).firstMatch
        reveal(revealFinished, in: app)
        XCTAssertTrue(app.staticTexts["진행 중인 항목이 없어요."].exists)
        XCTAssertTrue(app.staticTexts["아직 항목이 없어요."].exists)
        XCTAssertEqual(lines(app, nothing), 2)
        attach(app, name: "02-empty-states")

        // The button turns the switch on, and the finished project of 건강 shows with its word.
        revealFinished.tap()
        let health = row(app, "프로젝트", "건강 검진")
        XCTAssertTrue(health.waitForExistence(timeout: 3))
        XCTAssertEqual(value(health), "완료, 할 일 0개")
        XCTAssertFalse(app.staticTexts["진행 중인 항목이 없어요."].exists)
        XCTAssertTrue(line(app, healthShown).exists)
        reveal(showFinished, in: app)
        XCTAssertEqual(value(showFinished), "1")

        // 창작 shows the rest of them in place, each with a word: 완료, 완료, and 보관됨.
        let oldAlbum = row(app, "프로젝트", "옛 앨범")
        reveal(oldAlbum, in: app)
        XCTAssertEqual(value(oldAlbum), "완료, 할 일 0개")
        let oldTask = row(app, "할 일", "악보 정리")
        XCTAssertTrue(oldTask.exists)
        XCTAssertEqual(value(oldTask), "완료")
        let oldRoutine = row(app, "루틴", "옛 루틴")
        XCTAssertTrue(oldRoutine.exists)
        XCTAssertEqual(value(oldRoutine), "보관됨, 주 1회 · 20분")
        XCTAssertTrue(line(app, creativeShown).exists, "The count line follows the switch")
        attach(app, name: "03-switch-on")

        // Off again, and they are gone again.
        reveal(showFinished, in: app)
        // The switch is at the right end of its row, and the middle of the row is its label.
        showFinished.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(value(showFinished), "0")
        XCTAssertTrue(oldAlbum.waitForNonExistence(timeout: 3))
        XCTAssertTrue(line(app, creativeHidden).exists)

        // It is not kept: on again, and leaving the screen and opening it again finds it off.
        showFinished.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(value(showFinished), "1")
        app.navigationBars["카테고리"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 5))
        app.buttons["management.lifeStructure"].tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))
        XCTAssertTrue(showFinished.waitForExistence(timeout: 5))
        XCTAssertEqual(value(showFinished), "0")
        XCTAssertTrue(line(app, creativeHidden).waitForExistence(timeout: 3))
    }

    // MARK: + 일정 is no 할 일 (2026-11-23)

    /// With `-categoryItemsScheduleEntries` the fixture also has two items + › 일정 › 새 일정 saved:
    /// 작곡 레슨 alone in 창작 and 녹음실 예약 in 새 앨범 데모. Neither list of 할 일 shows them.
    func testScheduleEntriesAreNoTasksInTheTaskAndCategoryLists() {
        let app = launch(["-categoryItemsScheduleEntries"])
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        app.buttons["core.now.management"].tap()

        // 관리 › 할 일: 가사 쓰기 is listed, and the 일정 are not.
        XCTAssertTrue(element(app, "management.workItems").waitForExistence(timeout: 5))
        element(app, "management.workItems").tap()
        XCTAssertTrue(app.navigationBars["할 일"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["가사 쓰기"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["작곡 레슨"].exists, "An 일정 is listed among the 할 일")
        XCTAssertFalse(app.staticTexts["녹음실 예약"].exists, "An 일정 is listed among the 할 일")
        attach(app, name: "management-tasks-without-entries")
        app.navigationBars["할 일"].buttons.firstMatch.tap()

        // 관리 › 카테고리: 창작 lists and counts no 일정, and the project still has two 할 일.
        XCTAssertTrue(app.buttons["management.lifeStructure"].waitForExistence(timeout: 5))
        app.buttons["management.lifeStructure"].tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))
        let album = row(app, "프로젝트", "새 앨범 데모")
        reveal(album, in: app)
        XCTAssertEqual(value(album), "할 일 2개")
        XCTAssertTrue(row(app, "할 일", "가사 쓰기").exists)
        XCTAssertFalse(row(app, "할 일", "작곡 레슨").exists, "An 일정 is listed among the 할 일")
        XCTAssertTrue(line(app, creativeHidden).exists, "The count line of 창작")
        attach(app, name: "category-items-without-entries")
    }

    // MARK: the task's 카테고리

    func testChangingATasksCategoryFromItsDetailMovesItOnTheCategoryScreen() {
        let app = launch()
        openCategories(app)

        let task = row(app, "할 일", "가사 쓰기")
        reveal(task, in: app)
        XCTAssertTrue(line(app, creativeHidden).exists)
        XCTAssertEqual(lines(app, nothing), 2)
        task.tap()

        // The 카테고리 row is a menu that says where the task is and lists the others.
        let category = app.descendants(matching: .any)["workItemDetail.lifeArea"].firstMatch
        XCTAssertTrue(category.waitForExistence(timeout: 5))
        XCTAssertEqual(value(category), "창작")
        attach(app, name: "04-task-detail")
        category.tap()
        XCTAssertTrue(app.buttons["관계"].waitForExistence(timeout: 3))
        attach(app, name: "05-category-menu")
        app.buttons["건강"].tap()
        let moved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "건강"), object: category
        )
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 8), .completed, "The 카테고리 is \(value(category))")

        // Back on the screen, the task is under 건강, and 창작 and 건강 count it that way.
        app.navigationBars["가사 쓰기"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))
        let creativeNow = "세부 카테고리 1 · 프로젝트 1 · 할 일 0 · 루틴 2"
        let healthNow = "세부 카테고리 0 · 프로젝트 0 · 할 일 1 · 루틴 0"
        reveal(line(app, creativeNow), in: app)
        XCTAssertFalse(line(app, creativeHidden).exists, "창작 still counts the task")
        let health = line(app, healthNow)
        reveal(health, in: app)
        let movedTask = row(app, "할 일", "가사 쓰기")
        XCTAssertTrue(movedTask.exists)
        // 관계 is the next section and has nothing, so the task sits between the two lines.
        let relations = line(app, nothing)
        XCTAssertEqual(lines(app, nothing), 1)
        XCTAssertTrue(relations.exists)
        XCTAssertGreaterThan(movedTask.frame.minY, health.frame.minY)
        XCTAssertLessThan(movedTask.frame.minY, relations.frame.minY)
        // 건강 has an open item now, so it no longer says there is none.
        XCTAssertFalse(app.staticTexts["진행 중인 항목이 없어요."].exists)
        attach(app, name: "06-task-under-health")
    }

    // MARK: opening an item, and what it leaves behind

    func testItemsOpenTheirScreensAndTheListShowsWhatWasChanged() {
        let app = launch()
        openCategories(app)

        // A project opens its detail, and changing its 카테고리 there moves it on the screen.
        let album = row(app, "프로젝트", "새 앨범 데모")
        reveal(album, in: app)
        album.tap()
        XCTAssertTrue(app.navigationBars["새 앨범 데모"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["곡 순서 정하기"].waitForExistence(timeout: 3), "The project detail lists its steps")
        app.buttons["projectDetail.actions"].tap()
        app.buttons["프로젝트 편집"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트 편집"].waitForExistence(timeout: 3))
        app.buttons["projectEditor.lifeArea"].tap()
        XCTAssertTrue(app.buttons["건강"].waitForExistence(timeout: 3))
        app.buttons["건강"].tap()
        app.buttons["projectEditor.save"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트 편집"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["새 앨범 데모"].waitForExistence(timeout: 4))
        app.navigationBars["새 앨범 데모"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))
        let creativeWithoutAlbum = "세부 카테고리 1 · 프로젝트 0 · 할 일 1 · 루틴 2"
        let healthWithAlbum = "세부 카테고리 0 · 프로젝트 1 · 할 일 0 · 루틴 0"
        reveal(line(app, creativeWithoutAlbum), in: app)
        XCTAssertFalse(line(app, creativeHidden).exists, "창작 still counts the project")
        reveal(line(app, healthWithAlbum), in: app)
        XCTAssertGreaterThan(row(app, "프로젝트", "새 앨범 데모").frame.minY, line(app, healthWithAlbum).frame.minY)
        attach(app, name: "07-project-under-health")

        // A routine opens the editor of the routine list, and a 세부 카테고리 chosen there puts it under it.
        let rhythm = row(app, "루틴", "리듬 연습")
        reveal(rhythm, in: app)
        rhythm.tap()
        XCTAssertTrue(app.navigationBars["루틴 편집"].waitForExistence(timeout: 5))
        app.buttons["routineEditor.category"].tap()
        XCTAssertTrue(app.buttons["작곡"].waitForExistence(timeout: 3))
        app.buttons["작곡"].tap()
        attach(app, name: "08-routine-editor")
        app.buttons["routineEditor.save"].tap()
        XCTAssertTrue(app.navigationBars["루틴 편집"].waitForNonExistence(timeout: 5))

        let composing = app.buttons["작곡 세부 카테고리 편집"]
        let movedRhythm = row(app, "루틴", "리듬 연습")
        let yoga = row(app, "루틴", "요가 연습")
        reveal(composing, in: app)
        XCTAssertTrue(movedRhythm.waitForExistence(timeout: 3))
        XCTAssertTrue(yoga.exists)
        XCTAssertGreaterThan(movedRhythm.frame.minY, composing.frame.minY, "리듬 연습 is under 작곡")
        XCTAssertGreaterThan(yoga.frame.minY, composing.frame.minY, "요가 연습 is under 작곡")
        attach(app, name: "09-routine-under-category")
    }

    // MARK: 세부 카테고리 of projects and tasks

    func testASubcategoryFromTheTaskDetailAndTheProjectEditorNestsTheItem() {
        let app = launch()
        openCategories(app)

        // The task's 세부 카테고리 menu offers 없음 and the active 세부 카테고리 of its 카테고리.
        let lyrics = row(app, "할 일", "가사 쓰기")
        reveal(lyrics, in: app)
        lyrics.tap()
        let subcategory = app.descendants(matching: .any)["workItemDetail.category"].firstMatch
        XCTAssertTrue(subcategory.waitForExistence(timeout: 5))
        XCTAssertEqual(value(subcategory), "없음")
        subcategory.tap()
        XCTAssertTrue(app.buttons["작곡"].waitForExistence(timeout: 3))
        attach(app, name: "10-task-subcategory-menu")
        app.buttons["작곡"].tap()
        let given = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "작곡"), object: subcategory
        )
        XCTAssertEqual(XCTWaiter.wait(for: [given], timeout: 8), .completed, "The 세부 카테고리 is \(value(subcategory))")
        app.navigationBars["가사 쓰기"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))

        // The project editor has the same choice under its 카테고리.
        let album = row(app, "프로젝트", "새 앨범 데모")
        reveal(album, in: app)
        album.tap()
        XCTAssertTrue(app.navigationBars["새 앨범 데모"].waitForExistence(timeout: 5))
        app.buttons["projectDetail.actions"].tap()
        app.buttons["프로젝트 편집"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트 편집"].waitForExistence(timeout: 3))
        let picker = app.buttons["projectEditor.category"]
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        picker.tap()
        XCTAssertTrue(app.buttons["작곡"].waitForExistence(timeout: 3))
        app.buttons["작곡"].tap()
        attach(app, name: "11-project-editor-subcategory")
        app.buttons["projectEditor.save"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트 편집"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["새 앨범 데모"].waitForExistence(timeout: 4))
        app.navigationBars["새 앨범 데모"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))

        // Under 작곡: the project, then the task, then the routine, and 창작 still counts them.
        let composing = app.buttons["작곡 세부 카테고리 편집"]
        let movedAlbum = row(app, "프로젝트", "새 앨범 데모")
        let movedLyrics = row(app, "할 일", "가사 쓰기")
        let yoga = row(app, "루틴", "요가 연습")
        reveal(yoga, in: app)
        XCTAssertTrue(movedAlbum.exists)
        XCTAssertTrue(movedLyrics.exists)
        XCTAssertGreaterThan(movedAlbum.frame.minY, composing.frame.minY, "새 앨범 데모 is under 작곡")
        XCTAssertGreaterThan(movedLyrics.frame.minY, movedAlbum.frame.minY)
        XCTAssertGreaterThan(yoga.frame.minY, movedLyrics.frame.minY)
        XCTAssertTrue(line(app, creativeHidden).exists)
        attach(app, name: "12-items-under-subcategory")

        // A 카테고리 with no 세부 카테고리 clears it: the task leaves 작곡, and its detail has no menu.
        reveal(movedLyrics, in: app)
        movedLyrics.tap()
        let category = app.descendants(matching: .any)["workItemDetail.lifeArea"].firstMatch
        XCTAssertTrue(category.waitForExistence(timeout: 5))
        category.tap()
        XCTAssertTrue(app.buttons["건강"].waitForExistence(timeout: 3))
        app.buttons["건강"].tap()
        let moved = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "건강"), object: category
        )
        XCTAssertEqual(XCTWaiter.wait(for: [moved], timeout: 8), .completed)
        XCTAssertFalse(app.descendants(matching: .any)["workItemDetail.category"].firstMatch.exists)
        attach(app, name: "13-task-in-health-without-subcategory")
    }
    // MARK: + at the top right of every 관리 screen

    /// The + of a 관리 screen is the one of the tabs: the same button in the same place, and the only
    /// one on the screen. A list that has its own add keeps it, shown as that +.
    private func assertPlus(
        _ app: XCUIApplication, like tabPlus: CGRect, on screen: String,
        identifier: String = "directAdd.open", label: String = "추가",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let plus = app.buttons.matching(identifier: identifier).firstMatch
        XCTAssertTrue(plus.waitForExistence(timeout: 5), "No + on \(screen)", file: file, line: line)
        XCTAssertEqual(plus.label, label, screen, file: file, line: line)
        XCTAssertTrue(plus.isHittable, "The + of \(screen) cannot be tapped", file: file, line: line)
        // A menu is one element the size of the bar item, and a button is a smaller one inside it, so
        // the places are compared by their centers.
        XCTAssertEqual(plus.frame.midX, tabPlus.midX, accuracy: 0.5, "\(screen): the + is not at the same x", file: file, line: line)
        XCTAssertEqual(plus.frame.midY, tabPlus.midY, accuracy: 0.5, "\(screen): the + is not at the same y", file: file, line: line)
        XCTAssertEqual(plus.frame.height, tabPlus.height, accuracy: 0.5, "\(screen): the + is not the same height", file: file, line: line)
        // The + of the tab leaves with the screen it belongs to, so there is one once the push ends.
        let pluses = app.buttons.matching(NSPredicate(
            format: "identifier IN %@", [
                "directAdd.open", "projectList.add", "routineList.add", "lifeStructure.add",
            ]
        ))
        let one = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in pluses.count == 1 }, object: nil
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [one], timeout: 5), .completed,
            "\(screen): \(pluses.count) +: \(pluses.allElementsBoundByIndex.map { "\($0.identifier) \($0.frame)" })",
            file: file, line: line
        )
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Opens a screen from 관리, checks its +, and goes back to 관리.
    private func checkPlusOnScreen(
        _ app: XCUIApplication, entry: String, title: String, like tabPlus: CGRect,
        identifier: String = "directAdd.open", label: String = "추가"
    ) {
        XCTAssertTrue(element(app, entry).waitForExistence(timeout: 5), "No \(entry) in 관리")
        element(app, entry).tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), "\(title) did not open")
        assertPlus(app, like: tabPlus, on: title, identifier: identifier, label: label)
        attach(app, name: "15-plus-on-\(title)")
        app.navigationBars[title].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 5))
    }

    /// Closes the add sheet from wherever it is: 이전 goes to the menu of kinds, and 닫기 closes it.
    private func closeAddSheet(_ app: XCUIApplication) {
        let back = element(app, "directAdd.back")
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        if back.label == "이전" {
            back.tap()
            XCTAssertTrue(element(app, "directAdd.menu").waitForExistence(timeout: 5))
        }
        back.tap()
        XCTAssertTrue(element(app, "directAdd.back").waitForNonExistence(timeout: 5), "The add sheet did not close")
    }

    func testEveryManagementScreenHasThePlusOfTheTabs() {
        let app = launch()
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        let tabPlus = app.buttons["directAdd.open"]
        XCTAssertTrue(tabPlus.waitForExistence(timeout: 5))
        let tabFrame = tabPlus.frame
        XCTAssertFalse(element(app, "core.now.refresh").exists, "Now still has a ↻")
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 5))

        // 관리 itself: the + opens the menu of kinds, and closing it leaves 관리 where it was.
        assertPlus(app, like: tabFrame, on: "관리")
        app.buttons["directAdd.open"].tap()
        XCTAssertTrue(element(app, "directAdd.menu").waitForExistence(timeout: 5))
        attach(app, name: "14-plus-opens-the-menu")
        closeAddSheet(app)
        XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 5), "Closing the sheet left 관리")

        // The lists that have their own add keep it, shown as the same +.
        checkPlusOnScreen(app, entry: "management.lifeStructure", title: "카테고리", like: tabFrame,
                          identifier: "lifeStructure.add")
        checkPlusOnScreen(app, entry: "management.projects", title: "프로젝트", like: tabFrame,
                          identifier: "projectList.add", label: "프로젝트 추가")
        checkPlusOnScreen(app, entry: "management.routines", title: "루틴", like: tabFrame,
                          identifier: "routineList.add", label: "루틴 추가")
        // The others open the add sheet.
        checkPlusOnScreen(app, entry: "management.lifeFrames", title: "보호 일정", like: tabFrame)
        checkPlusOnScreen(app, entry: "management.workItems", title: "할 일", like: tabFrame)
        checkPlusOnScreen(app, entry: "management.calendarConnection", title: "Apple 캘린더에서 가져오기", like: tabFrame)
        checkPlusOnScreen(app, entry: "management.dataSafety", title: "백업", like: tabFrame)
        checkPlusOnScreen(app, entry: "trust-ledger-entry", title: "변경 기록", like: tabFrame)

        // The calendar is Today since 2026-11-28 (Plan from 2026-11-20), so 관리 has no 캘린더 of its
        // own, and Plan, the planning screen, has the + of the tabs at the same place.
        XCTAssertFalse(element(app, "management.calendar").exists, "관리 still has 캘린더")
        app.navigationBars["관리"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["core.tab.plan"].waitForExistence(timeout: 5))
        app.buttons["core.tab.plan"].tap()
        XCTAssertTrue(element(app, "phase6h.plan").waitForExistence(timeout: 10))
        assertPlus(app, like: tabFrame, on: "Plan")
    }

    /// One calendar (2026-11-20), on Today since 2026-11-28 (the name is from when Plan held it):
    /// Today shows the calendar with 일·주·월·년 and opens on today's 일, 주 shows the week, Plan
    /// opens on the planning screen with 계획 세우기, and 관리 keeps Apple 캘린더에서 가져오기 under
    /// 캘린더 with no 캘린더 row of its own.
    func testPlanIsTheCalendarAndManagementHasNoCalendarRow() {
        // 일 as its list (2026-12-03): it opens on its hours otherwise.
        let app = launch(["-today.dayStyle", "list"])
        XCTAssertTrue(app.buttons["core.tab.now"].waitForExistence(timeout: 20))

        let title = element(app, "scheduleCalendar.dateTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "9월 5일 토요일")
        let mode = element(app, "scheduleCalendar.mode")
        XCTAssertTrue(mode.exists)
        for segment in ["일", "주", "월", "년"] {
            XCTAssertTrue(mode.buttons[segment].exists, "No \(segment)")
        }
        XCTAssertTrue(mode.buttons["일"].isSelected, "Today does not open on 일")
        // 일 is the day's flow, and the fixture has nothing on 9-5.
        let emptyDay = app.staticTexts["오늘은 일정이 없어요."]
        XCTAssertTrue(emptyDay.waitForExistence(timeout: 5))
        attach(app, name: "20-today-day")

        mode.buttons["주"].tap()
        XCTAssertTrue(element(app, "scheduleCalendar.week.horizontalScroll").waitForExistence(timeout: 5))
        XCTAssertTrue(mode.buttons["주"].isSelected)
        // 2026-09-05 is a Saturday; its week runs from Monday 8-31 to Sunday 9-6.
        let week = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "8월 31일 – 9월 6일"),
            object: title
        )
        XCTAssertEqual(XCTWaiter.wait(for: [week], timeout: 5), .completed, title.label)
        XCTAssertTrue(element(app, "scheduleCalendar.week.day.2026-09-05").exists)
        XCTAssertFalse(emptyDay.exists)
        // Today's column draws its current-time line at 09:00, below the 07:00 the week opens at.
        // A LazyHStack left the whole column blank after 일 → 주 (2026-11-20).
        sleep(2)
        let today = element(app, "scheduleCalendar.week.day.2026-09-05")
        let timeline = element(app, "scheduleCalendar.week.timedVerticalScroll")
        let column = CGRect(
            x: today.frame.minX, y: timeline.frame.minY,
            width: today.frame.width, height: timeline.frame.height
        )
        XCTAssertGreaterThan(
            XCUIScreen.main.screenshot().amberPixelCount(in: column), 200,
            "No current-time line on today's column in Today's week"
        )
        attach(app, name: "21-today-week")

        // Plan opens on the planning screen, which holds 계획 세우기.
        app.buttons["core.tab.plan"].tap()
        let planCommand = element(app, "phase6h.plan")
        XCTAssertTrue(planCommand.waitForExistence(timeout: 10))
        for _ in 0..<8 where !planCommand.isHittable { app.swipeUp() }
        XCTAssertTrue(planCommand.isHittable)
        attach(app, name: "21b-plan-planning-screen")

        app.buttons["core.plan.management"].tap()
        XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "management.calendarConnection").exists)
        XCTAssertFalse(element(app, "management.calendar").exists, "관리 still has 캘린더")
        XCTAssertFalse(app.buttons["캘린더"].exists, "관리 still has a 캘린더 row")
        attach(app, name: "22-management-without-calendar")
    }

    func testThePlusOfTheLifeFrameAndTaskListsOpenTheirFormsAndTheListsShowWhatWasAdded() {
        let app = launch()
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        app.buttons["core.now.management"].tap()

        // 보호 일정: the + goes to its form, not the menu of kinds. The form has no kinds to pick.
        XCTAssertTrue(element(app, "management.lifeFrames").waitForExistence(timeout: 5))
        element(app, "management.lifeFrames").tap()
        XCTAssertTrue(app.navigationBars["보호 일정"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["보호 일정이 없어요"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["추가 버튼에서 보호 일정을 만들 수 있어요."].exists)
        app.buttons["directAdd.open"].tap()
        XCTAssertTrue(element(app, "directAdd.editor.lifeFrame").waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, "directAdd.menu").exists, "The menu of kinds is first")
        XCTAssertTrue(app.staticTexts["보호 일정"].exists, "The form is not named 보호 일정")
        XCTAssertTrue(element(app, "directAdd.lifeFrame.title").exists)
        // No menu of kinds is behind the form, so its leading button closes the sheet (2026-11-23).
        XCTAssertEqual(element(app, "directAdd.back").label, "닫기", "The form from its list says 이전")
        attach(app, name: "16-life-frame-form-from-its-list")
        // Named 수면, the form adds a sleep with the days and times it starts with, and the list
        // under the sheet has it.
        let name = element(app, "directAdd.lifeFrame.title")
        name.tap()
        name.typeText("수면")
        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }
        let addSleep = element(app, "directAdd.lifeFrame.submit")
        for _ in 0..<10 where !addSleep.isHittable { app.swipeUp() }
        addSleep.tap()
        XCTAssertTrue(element(app, "directAdd.success").waitForExistence(timeout: 5))
        XCTAssertEqual(element(app, "directAdd.success").label, "보호 일정을 추가했어요")
        XCTAssertEqual(element(app, "directAdd.back").label, "닫기", "The sheet has no menu behind it yet")
        // 하나 더 추가 shows the menu of kinds, so a kind picked from it goes back to it with 이전, and the
        // menu closes the sheet (2026-11-23).
        element(app, "directAdd.success.another").tap()
        XCTAssertTrue(element(app, "directAdd.menu").waitForExistence(timeout: 5))
        XCTAssertEqual(element(app, "directAdd.back").label, "닫기")
        element(app, "directAdd.menu.lifeFrame").tap()
        XCTAssertTrue(element(app, "directAdd.editor.lifeFrame").waitForExistence(timeout: 5))
        XCTAssertEqual(element(app, "directAdd.back").label, "이전", "A kind picked from the menu goes back to it")
        element(app, "directAdd.back").tap()
        XCTAssertTrue(element(app, "directAdd.menu").waitForExistence(timeout: 5))
        element(app, "directAdd.back").tap()
        XCTAssertTrue(element(app, "directAdd.back").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["보호 일정"].exists, "Closing the sheet left the list")
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "수면")).firstMatch
                .waitForExistence(timeout: 5),
            "The list does not show the new frame"
        )
        XCTAssertFalse(app.staticTexts["보호 일정이 없어요"].exists)
        attach(app, name: "17-life-frame-list-with-the-new-frame")
        app.navigationBars["보호 일정"].buttons.firstMatch.tap()

        // 할 일: the + goes to the form of a task.
        XCTAssertTrue(element(app, "management.workItems").waitForExistence(timeout: 5))
        element(app, "management.workItems").tap()
        XCTAssertTrue(app.navigationBars["할 일"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["QA 새 할 일"].exists)
        app.buttons["directAdd.open"].tap()
        XCTAssertTrue(element(app, "directAdd.editor.task").waitForExistence(timeout: 5))
        XCTAssertFalse(element(app, "directAdd.menu").exists, "The menu of kinds is first")
        attach(app, name: "18-task-form-from-its-list")
        // 닫기 closes the sheet and leaves the list as it was, with nothing added; the + opens it again.
        XCTAssertEqual(element(app, "directAdd.back").label, "닫기", "The form from its list says 이전")
        element(app, "directAdd.back").tap()
        XCTAssertTrue(element(app, "directAdd.back").waitForNonExistence(timeout: 5), "닫기 did not close the sheet")
        XCTAssertTrue(app.navigationBars["할 일"].exists, "Closing the sheet left the list")
        XCTAssertFalse(element(app, "directAdd.menu").exists, "닫기 went to the menu of kinds")
        app.buttons["directAdd.open"].tap()
        XCTAssertTrue(element(app, "directAdd.editor.task").waitForExistence(timeout: 5))
        let title = element(app, "directAdd.task.title")
        title.tap()
        title.typeText("QA 새 할 일")
        app.keyboards.buttons["Return"].tap()
        app.buttons["창작"].tap()
        let submit = element(app, "directAdd.task.submit")
        for _ in 0..<10 where !submit.isHittable { app.swipeUp() }
        submit.tap()
        XCTAssertTrue(element(app, "directAdd.success").waitForExistence(timeout: 5))
        XCTAssertEqual(element(app, "directAdd.success").label, "할 일을 추가했어요")
        element(app, "directAdd.success.later").tap()
        XCTAssertTrue(element(app, "directAdd.back").waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["할 일"].exists, "Closing the sheet left the list")
        XCTAssertTrue(app.staticTexts["QA 새 할 일"].waitForExistence(timeout: 5), "The list does not show the new task")
        attach(app, name: "19-task-list-with-the-new-task")
    }

    // MARK: the 카테고리's color

    /// 2026-11-21: a 카테고리 stores its color. The fixture's three take the first three presets, blue,
    /// orange, and green. Picking orchid in the editor colors the icon of 창작 in the list and its
    /// 루틴 block in the calendar, each as a block of its kind fills the color over the midnight base. The
    /// system color picker cannot be driven reliably, so the picked-color path is a unit test.
    func testPickingAPresetColorsTheListIconAndThePlanBlock() throws {
        let app = launch(["-categoryItemsColorBlock"])
        openCategories(app)
        // A color drawn at `alpha` over midnight (#05081A), in 0–255.
        func drawn(_ hex: (Double, Double, Double), _ alpha: Double) -> (Double, Double, Double) {
            (alpha * hex.0 + (1 - alpha) * 5.1, alpha * hex.1 + (1 - alpha) * 7.65, alpha * hex.2 + (1 - alpha) * 25.5)
        }
        func pixels(near color: (Double, Double, Double), in rect: CGRect, _ shot: XCUIScreenshot) -> Int {
            shot.pixelCount(in: rect) { red, green, blue in
                abs(Double(red) - color.0) <= 12 && abs(Double(green) - color.1) <= 12 && abs(Double(blue) - color.2) <= 12
            }
        }
        let blue = (27.0, 118.0, 231.0), orchid = (173.0, 81.0, 167.0)
        // The icon is a 26pt square 8pt before the name, centered on it.
        func iconRect() -> CGRect {
            let name = app.staticTexts["창작"].firstMatch
            return CGRect(x: name.frame.minX - 34, y: name.frame.midY - 13, width: 26, height: 26)
        }
        XCTAssertTrue(app.staticTexts["창작"].waitForExistence(timeout: 5))
        sleep(1)
        let before = XCUIScreen.main.screenshot()
        XCTAssertGreaterThan(pixels(near: drawn(blue, 0.80), in: iconRect(), before), 600, "창작's icon is not blue")
        attach(app, name: "23-category-icons")

        // The editor: 창작's blue is chosen, and orange and green have the dot of another 카테고리.
        let menu = app.buttons["창작 카테고리 작업"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["카테고리 편집"].waitForExistence(timeout: 3))
        app.buttons["카테고리 편집"].tap()
        XCTAssertTrue(app.navigationBars["카테고리 편집"].waitForExistence(timeout: 3))
        let presets = (0..<8).map { element(app, "lifeAreaEditor.color.preset.\($0)") }
        XCTAssertTrue(presets[0].waitForExistence(timeout: 3))
        XCTAssertTrue(element(app, "lifeAreaEditor.color.custom").exists)
        XCTAssertTrue(presets[0].isSelected)
        XCTAssertEqual(presets.filter(\.isSelected).count, 1)
        XCTAssertEqual(value(presets[1]), "다른 카테고리가 쓰는 색")
        XCTAssertEqual(value(presets[2]), "다른 카테고리가 쓰는 색")
        XCTAssertEqual(value(presets[3]), "")
        // The 색 section has no footer (2026-11-23); the dots are read from the presets' values above.
        XCTAssertFalse(app.staticTexts["점이 있는 색은 다른 카테고리가 쓰고 있어요. 같은 색을 골라도 돼요."].exists)
        attach(app, name: "24-editor-color-before")

        presets[3].tap()
        XCTAssertTrue(presets[3].isSelected)
        XCTAssertFalse(presets[0].isSelected)
        attach(app, name: "25-editor-color-orchid")
        app.buttons["lifeAreaEditor.save"].tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["카테고리 편집"].exists)
        sleep(1)
        let after = XCUIScreen.main.screenshot()
        XCTAssertGreaterThan(pixels(near: drawn(orchid, 0.80), in: iconRect(), after), 600, "창작's icon is not orchid")
        XCTAssertLessThan(pixels(near: drawn(blue, 0.80), in: iconRect(), after), 50, "창작's icon is still blue")
        attach(app, name: "26-category-icon-orchid")

        // The calendar, Today's since 2026-11-28: in 주, 리듬 연습, a 루틴 of 창작 at 10:00, fills
        // orchid at a 루틴's 0.52. A tap on Today, which shows 관리, goes back to the calendar.
        app.buttons["core.tab.now"].tap()
        let mode = element(app, "scheduleCalendar.mode")
        XCTAssertTrue(mode.waitForExistence(timeout: 10))
        mode.buttons["주"].tap()
        let block = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'scheduleCalendar.block.' AND label BEGINSWITH '리듬 연습'"
        )).firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 10))
        sleep(1)
        let plan = XCUIScreen.main.screenshot()
        let frame = block.frame
        XCTAssertGreaterThan(frame.height, 20)
        XCTAssertGreaterThan(
            pixels(near: drawn(orchid, 0.52), in: frame.insetBy(dx: 2, dy: 2), plan), 400,
            "The block is not orchid at \(frame): \(plan.meanColor(in: frame.insetBy(dx: 2, dy: 2)))"
        )
        XCTAssertLessThan(pixels(near: drawn(blue, 0.52), in: frame.insetBy(dx: 2, dy: 2), plan), 50)
        attach(app, name: "27-plan-block-orchid")
    }

    // MARK: the 카테고리's icon

    /// Opens the editor of a 카테고리 from the menu in its header.
    private func openLifeAreaEditor(_ app: XCUIApplication, named name: String) {
        let menu = app.buttons["\(name) 카테고리 작업"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 3))
        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["카테고리 편집"].waitForExistence(timeout: 3))
        app.buttons["카테고리 편집"].tap()
        XCTAssertTrue(app.navigationBars["카테고리 편집"].waitForExistence(timeout: 3))
    }

    /// Scrolls the icon picker, a sheet, until the element can be tapped.
    private func scrollPicker(to element: XCUIElement, in app: XCUIApplication) {
        var swipes = 0
        while !element.isHittable, swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(element.isHittable, "\(element) cannot be reached in the picker")
    }

    /// 2026-11-21: the editor's icon is a tile before the name, and a tap on it opens a sheet of icons
    /// in six groups where a symbol name used to be typed. 창작 stores the outline `paintpalette`, and
    /// the catalog lists the same icon as `paintpalette.fill`: the sheet marks that one, has no 지금
    /// 아이콘 and no second palette, and the tile is read as 팔레트, while the stored name stays until
    /// a pick. A pick shows on the tile at once but reaches the header of 창작 only with 저장, and 취소
    /// leaves the header as it was. The tile and the marked icon take the draft's color, here the
    /// orchid that is picked below the name.
    func testPickingAnIconFromTheSheetChangesTheCategoryIconOnlyWhenSaved() {
        let app = launch()
        openCategories(app)
        XCTAssertTrue(element(app, "lifeArea.icon.paintpalette").waitForExistence(timeout: 5), "창작 has no paintpalette")

        // The editor: a tile before the name, no field for a symbol name, and the tile in 창작's blue.
        openLifeAreaEditor(app, named: "창작")
        let tile = app.buttons["lifeAreaEditor.icon"]
        let name = app.textFields["lifeAreaEditor.name"]
        XCTAssertTrue(tile.waitForExistence(timeout: 3))
        XCTAssertFalse(app.textFields["lifeAreaEditor.symbol"].exists, "The editor still has a field for a symbol name")
        XCTAssertEqual(value(name), "창작")
        // The editor has no footer under the tile (2026-11-23); the new-카테고리 sheet keeps its own.
        XCTAssertFalse(app.staticTexts["아이콘을 누르면 고를 수 있어요."].exists)
        XCTAssertEqual(tile.label, "아이콘")
        XCTAssertEqual(value(tile), "팔레트", "paintpalette is the catalog's 팔레트")
        XCTAssertGreaterThanOrEqual(tile.frame.width, 44)
        XCTAssertGreaterThanOrEqual(tile.frame.height, 44)
        XCTAssertLessThanOrEqual(tile.frame.maxX, name.frame.minX + 1, "The tile is not before the name")
        XCTAssertEqual(tile.frame.midY, name.frame.midY, accuracy: 12, "The tile and the name are not in one row")
        sleep(1)
        let tileRect = CGRect(x: tile.frame.minX, y: tile.frame.minY, width: 40, height: 40)
        XCTAssertGreaterThan(
            XCUIScreen.main.screenshot().pixelCount(near: overMidnight(CategoryColors.blue), in: tileRect), 3000,
            "The tile is not blue"
        )
        attach(app, name: "28-icon-editor")

        // Another color below recolors the tile at once, before anything is saved.
        element(app, "lifeAreaEditor.color.preset.3").tap()
        sleep(1)
        let recolored = XCUIScreen.main.screenshot()
        XCTAssertGreaterThan(recolored.pixelCount(near: overMidnight(CategoryColors.orchid), in: tileRect), 3000, "The tile is not orchid")
        XCTAssertLessThan(recolored.pixelCount(near: overMidnight(CategoryColors.blue), in: tileRect), 100, "The tile is still blue")

        // The sheet: the filled twin of paintpalette marked on the orchid tile, the others on the raised
        // surface, no second palette and no 지금 아이콘, and the six groups.
        tile.tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["lifeAreaIcon.close"].exists)
        XCTAssertFalse(app.staticTexts["지금 아이콘"].exists, "paintpalette is in the catalog as paintpalette.fill")
        XCTAssertFalse(app.buttons["lifeAreaIcon.paintpalette"].exists, "The sheet shows the palette twice")
        let current = app.buttons["lifeAreaIcon.paintpalette.fill"]
        XCTAssertTrue(current.exists)
        XCTAssertTrue(current.isSelected)
        XCTAssertEqual(current.label, "팔레트", "The sheet must not read a symbol name")
        let book = app.buttons["lifeAreaIcon.book.closed.fill"]
        XCTAssertTrue(book.exists)
        XCTAssertFalse(book.isSelected)
        XCTAssertEqual(book.label, "책")
        sleep(1)
        let sheet = XCUIScreen.main.screenshot()
        XCTAssertGreaterThan(sheet.pixelCount(near: overMidnight(CategoryColors.orchid), in: current.frame), 3000, "The marked icon is not on the draft's color")
        XCTAssertLessThan(sheet.pixelCount(near: overMidnight(CategoryColors.orchid), in: book.frame), 100, "An icon that is not chosen is on the draft's color")
        attach(app, name: "29-icon-picker-from-a-default-category")
        for title in ["공부·일", "몸·건강", "음악·창작", "생활·관계", "이동·여가", "기타"] {
            XCTAssertTrue(app.staticTexts[title].exists, "No group \(title)")
        }
        scrollPicker(to: app.buttons["lifeAreaIcon.square.grid.2x2.fill"], in: app)
        attach(app, name: "30-icon-picker-last-groups")

        // 닫기 leaves the icon as it was.
        app.buttons["lifeAreaIcon.close"].tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.navigationBars["카테고리 편집"].exists)
        XCTAssertEqual(value(tile), "팔레트")

        // A pick from 음악·창작 closes the sheet and shows on the tile; the header waits for 저장.
        tile.tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForExistence(timeout: 3))
        let guitar = app.buttons["lifeAreaIcon.guitars.fill"]
        scrollPicker(to: guitar, in: app)
        guitar.tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForNonExistence(timeout: 3), "The sheet did not close on a pick")
        XCTAssertTrue(app.navigationBars["카테고리 편집"].exists)
        XCTAssertEqual(value(tile), "기타")
        attach(app, name: "31-icon-editor-after-pick")
        app.buttons["lifeAreaEditor.save"].tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "lifeArea.icon.guitars.fill").waitForExistence(timeout: 5), "The header does not show guitars.fill")
        XCTAssertFalse(element(app, "lifeArea.icon.paintpalette").exists, "The header still shows paintpalette")
        attach(app, name: "32-category-icon-guitar")

        // The icon is in the catalog as it is: no 지금 아이콘, and it is the marked one. A pick from
        // 몸·건강 that is not saved changes nothing.
        openLifeAreaEditor(app, named: "창작")
        XCTAssertEqual(value(tile), "기타")
        tile.tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["지금 아이콘"].exists, "The icon is in the catalog, so there is no 지금 아이콘")
        XCTAssertTrue(app.buttons["lifeAreaIcon.guitars.fill"].isSelected)
        XCTAssertEqual(app.buttons["lifeAreaIcon.guitars.fill"].label, "기타")
        let runner = app.buttons["lifeAreaIcon.figure.run"]
        scrollPicker(to: runner, in: app)
        runner.tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForNonExistence(timeout: 3))
        XCTAssertEqual(value(tile), "달리기")
        app.buttons["취소"].tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "lifeArea.icon.guitars.fill").waitForExistence(timeout: 5), "취소 changed the icon")
        XCTAssertFalse(element(app, "lifeArea.icon.figure.run").exists, "An icon that was not saved reached the header")
    }

    /// 2026-11-21: the new-카테고리 sheet that the project editor opens has the icon tile before the name,
    /// as the 카테고리 editor has, and no field for a symbol name. The fixture's three 카테고리 hold blue,
    /// orange, and green, so the tile is the orchid that a fourth one gets, and the 카테고리 that is made
    /// shows the picked icon in that orchid in 관리 › 카테고리. A 카테고리 with no icon yet has `circle`,
    /// which has no twin in the catalog, so the sheet lists it first as 지금 아이콘.
    func testTheNewCategorySheetPicksAnIconInTheColorTheCategoryWillGet() {
        let app = launch()
        openCategories(app)
        let album = row(app, "프로젝트", "새 앨범 데모")
        reveal(album, in: app)
        album.tap()
        XCTAssertTrue(app.navigationBars["새 앨범 데모"].waitForExistence(timeout: 5))
        app.buttons["projectDetail.actions"].tap()
        app.buttons["프로젝트 편집"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트 편집"].waitForExistence(timeout: 3))
        let create = app.buttons["projectEditor.lifeArea.create"]
        for _ in 0..<6 where !create.isHittable { app.swipeUp() }
        create.tap()
        XCTAssertTrue(app.navigationBars["새 카테고리"].waitForExistence(timeout: 3))

        // The sheet: a tile before the name in the color the new 카테고리 will get, and no symbol field.
        let name = app.textFields["newLifeArea.name"]
        name.tap()
        name.typeText("독서")
        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }
        let tile = app.buttons["newLifeArea.icon"]
        XCTAssertTrue(tile.waitForExistence(timeout: 3))
        XCTAssertFalse(app.textFields["newLifeArea.symbol"].exists, "The sheet still has a field for a symbol name")
        XCTAssertTrue(app.staticTexts["아이콘을 누르면 고를 수 있어요."].exists)
        XCTAssertEqual(tile.label, "아이콘")
        XCTAssertEqual(value(tile), "", "No icon yet: circle is not in the catalog")
        XCTAssertGreaterThanOrEqual(tile.frame.width, 44)
        XCTAssertLessThanOrEqual(tile.frame.maxX, name.frame.minX + 1, "The tile is not before the name")
        sleep(1)
        let tileRect = CGRect(x: tile.frame.minX, y: tile.frame.minY, width: 40, height: 40)
        XCTAssertGreaterThan(
            XCUIScreen.main.screenshot().pixelCount(near: overMidnight(CategoryColors.orchid), in: tileRect), 3000,
            "The tile is not the orchid of the fourth 카테고리"
        )
        attach(app, name: "33-new-category-sheet")

        // The picker lists circle first, as 지금 아이콘, on the same orchid, and a pick fills the tile.
        tile.tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["지금 아이콘"].exists)
        let circle = app.buttons["lifeAreaIcon.circle"]
        XCTAssertTrue(circle.isSelected)
        XCTAssertEqual(circle.label, "지금 아이콘")
        sleep(1)
        XCTAssertGreaterThan(
            XCUIScreen.main.screenshot().pixelCount(near: overMidnight(CategoryColors.orchid), in: circle.frame), 3000,
            "지금 아이콘 is not on the color the new 카테고리 will get"
        )
        attach(app, name: "34-new-category-sheet-icon-picker")
        app.buttons["lifeAreaIcon.book.closed.fill"].tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForNonExistence(timeout: 3))
        XCTAssertEqual(value(tile), "책")
        attach(app, name: "35-new-category-sheet-after-pick")
        app.buttons["newLifeArea.confirm"].tap()
        XCTAssertTrue(app.navigationBars["새 카테고리"].waitForNonExistence(timeout: 5))

        // The project editor is left without saving, and the 카테고리 that was made stays: 관리 shows 독서
        // with the picked icon, in the orchid that the tile showed.
        XCTAssertTrue(app.navigationBars["프로젝트 편집"].exists)
        app.buttons["취소"].tap()
        XCTAssertTrue(app.navigationBars["새 앨범 데모"].waitForExistence(timeout: 5))
        app.navigationBars["새 앨범 데모"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))
        // The header of 독서 is the last on the screen: scroll until it is clear of the bottom bar.
        let header = app.staticTexts["독서"].firstMatch
        var swipes = 0
        while swipes < 10, !header.exists || !header.isHittable || header.frame.maxY > app.frame.height - 200 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(header.isHittable, "관리 does not show the new 카테고리 독서")
        XCTAssertTrue(element(app, "lifeArea.icon.book.closed.fill").waitForExistence(timeout: 3), "독서 does not have the picked icon")
        sleep(1)
        // The icon is a 26pt square 8pt before the name, centered on it.
        let madeIcon = CGRect(x: header.frame.minX - 34, y: header.frame.midY - 13, width: 26, height: 26)
        XCTAssertGreaterThan(
            XCUIScreen.main.screenshot().pixelCount(near: overMidnight(CategoryColors.orchid), in: madeIcon), 1500,
            "독서 did not get the orchid that its tile showed"
        )
        attach(app, name: "36-category-made-from-the-sheet")
    }

    /// The 할 일 and 보호 일정 lists read again when they are pulled down. Nothing in the fixture can
    /// change behind their back, so this shows that the pull runs without breaking either one.
    func testPullingTheTaskAndLifeFrameListsDownKeepsThemWorking() {
        let app = launch()
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        app.buttons["core.now.management"].tap()
        for (entry, title, row) in [
            ("management.workItems", "할 일", "가사 쓰기"),
            ("management.lifeFrames", "보호 일정", "보호 일정이 없어요"),
        ] {
            XCTAssertTrue(element(app, entry).waitForExistence(timeout: 5))
            element(app, entry).tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts[row].waitForExistence(timeout: 5), "\(title) does not show \(row)")
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
            XCTAssertTrue(app.navigationBars[title].exists, "\(title) is gone after the pull")
            XCTAssertTrue(app.staticTexts[row].waitForExistence(timeout: 5), "\(title) lost \(row) after the pull")
            app.navigationBars[title].buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 5))
        }
    }
}
