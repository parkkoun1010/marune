import XCTest

@MainActor
final class ProjectManagementFlowUITests: XCTestCase {
    private var app: XCUIApplication!

    func testProjectAndStepManagementFlow() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments.append("-uiTestingInMemoryStore")
        app.launch()
        openManagementFromToday()

        completeSetupIfNeeded()
        app.buttons["lifeStructure.manage"].tap()
        app.buttons["lifeStructure.projects"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트"].waitForExistence(timeout: 5))

        app.buttons["projectList.add"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트 추가"].waitForExistence(timeout: 3))
        app.textFields["projectEditor.title"].tap()
        app.textFields["projectEditor.title"].typeText("UI 프로젝트")
        dismissKeyboardIfPresent()
        // 기대 결과 and 완료 기준 are not in the editor (2026-11-21).
        XCTAssertFalse(app.textFields["projectEditor.outcome"].exists)
        XCTAssertFalse(app.textFields["projectEditor.criteria"].exists)
        selectPicker(identifier: "projectEditor.lifeArea", option: "커리어·학업")

        // One control holds the six levels, in this order, and a new project is 유지 (four
        // classifications until step 1 S6 added 반드시 and 여유). The old 상태 and 페이스 pickers are gone.
        let classification = app.segmentedControls["projectEditor.classification"]
        XCTAssertTrue(classification.waitForExistence(timeout: 3))
        XCTAssertEqual(
            classification.buttons.allElementsBoundByIndex.map(\.label),
            ["반드시", "집중", "유지", "여유", "보류", "완료"]
        )
        XCTAssertTrue(classification.buttons["유지"].isSelected, "A new project starts as 유지")
        XCTAssertFalse(app.buttons["projectEditor.status"].exists)
        XCTAssertFalse(app.segmentedControls["projectEditor.pace"].exists)
        XCTAssertFalse(app.buttons["전면"].exists)
        XCTAssertFalse(app.buttons["쉬는 중"].exists)
        classification.buttons["집중"].tap()
        XCTAssertTrue(classification.buttons["집중"].isSelected)
        attachScreenshot(named: "02-project-editor")

        // The app has no Korean localization, so a date the system formats reads in English here. The
        // 마감일 picker still reads its date in Korean, because the editor sets the locale.
        // The element of the toggle spans its name too, so the tap goes to its right end, where the
        // switch is.
        let usesDeadline = app.switches["projectEditor.usesDeadline"]
        usesDeadline.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(usesDeadline.value as? String, "1", "The 마감 switch turns on")
        app.swipeUp()
        let deadlinePicker = element("projectEditor.deadline")
        XCTAssertTrue(deadlinePicker.waitForExistence(timeout: 3))
        assertKoreanDate(deadlinePicker)
        attachScreenshot(named: "02b-project-editor-deadline")
        app.buttons["projectEditor.save"].tap()
        XCTAssertTrue(app.staticTexts["UI 프로젝트"].waitForExistence(timeout: 4))
        // The row says what it is in a small label, 집중 here, and the deadline (today) in words.
        XCTAssertTrue(app.staticTexts["집중"].exists)
        XCTAssertTrue(app.staticTexts["오늘까지"].exists)
        attachScreenshot(named: "01-project-list")

        app.staticTexts["UI 프로젝트"].tap()
        XCTAssertTrue(app.navigationBars["UI 프로젝트"].waitForExistence(timeout: 4))
        // The detail has one row for it, 분류, in place of 상태 and 페이스, and its 마감 is the
        // date in Korean.
        // The rows are menus and a date row since 2026-11-21 (in place), so each says its value.
        XCTAssertTrue(element("projectDetail.classification").exists)
        XCTAssertFalse(app.staticTexts["상태"].exists)
        XCTAssertFalse(app.staticTexts["페이스"].exists)
        XCTAssertEqual(
            element("projectDetail.deadline").value as? String, todayText,
            "The 마감 row reads \(todayText)"
        )
        app.buttons["projectDetail.actions"].tap()
        app.buttons["프로젝트 편집"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트 편집"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.segmentedControls["projectEditor.classification"].buttons["집중"].isSelected)
        app.textFields["projectEditor.title"].tap()
        clear(app.textFields["projectEditor.title"])
        app.textFields["projectEditor.title"].typeText("수정 프로젝트")
        app.segmentedControls["projectEditor.classification"].buttons["보류"].tap()
        attachScreenshot(named: "03-project-edit-and-classification")
        app.buttons["projectEditor.save"].tap()
        XCTAssertTrue(app.navigationBars["수정 프로젝트"].waitForExistence(timeout: 4))
        XCTAssertEqual(element("projectDetail.classification").value as? String, "보류")

        addStep(title: "첫 할 일", doubleSubmit: true)
        addStep(title: "둘째 할 일")
        XCTAssertEqual(
            app.staticTexts.matching(NSPredicate(format: "label == %@", "첫 할 일")).count,
            1
        )
        XCTAssertTrue(app.staticTexts["둘째 할 일"].exists)
        attachScreenshot(named: "04-project-detail-steps")

        app.buttons.matching(NSPredicate(format: "label == %@", "첫 할 일 상태")).firstMatch.tap()
        app.buttons["완료"].tap()
        // A finished 할 일 reads the day and 완료 in Korean, with no clock.
        XCTAssertTrue(
            app.staticTexts["\(todayText) 완료"].waitForExistence(timeout: 3),
            "A finished 할 일 reads \(todayText) 완료"
        )
        attachScreenshot(named: "04b-project-detail-finished-item")

        app.buttons["projectDetail.actions"].tap()
        app.buttons["할 일 순서 변경"].tap()
        XCTAssertTrue(app.navigationBars["할 일 순서"].waitForExistence(timeout: 3))
        app.buttons.matching(NSPredicate(format: "label == %@", "둘째 할 일 위로 이동")).firstMatch.tap()
        attachScreenshot(named: "05-step-reorder")
        app.buttons["완료"].tap()

        app.buttons.matching(NSPredicate(format: "label == %@", "둘째 할 일 할 일 편집")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["할 일 편집"].waitForExistence(timeout: 3))
        app.textFields["stepEditor.notes"].tap()
        app.textFields["stepEditor.notes"].typeText("순서를 바꾼 할 일")
        attachScreenshot(named: "06-step-editor")
        app.buttons["stepEditor.save"].tap()

        // The project is 보류 now, so the list keeps it in the group that opens on a tap.
        app.navigationBars["수정 프로젝트"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["프로젝트"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["수정 프로젝트"].exists, "A 보류 project is behind its group")
        let onHold = element("projectList.group.onHold")
        XCTAssertTrue(onHold.waitForExistence(timeout: 3))
        onHold.tap()
        XCTAssertTrue(app.staticTexts["수정 프로젝트"].waitForExistence(timeout: 3))
        app.staticTexts["수정 프로젝트"].tap()
        XCTAssertTrue(app.navigationBars["수정 프로젝트"].waitForExistence(timeout: 4))

        archiveCurrentProject()
        XCTAssertTrue(app.navigationBars["프로젝트"].waitForExistence(timeout: 4))
        app.buttons["projectList.archive"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트 보관함"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["수정 프로젝트"].exists)
        // The archive names the classification and counts 할 일.
        XCTAssertTrue(app.staticTexts["커리어·학업 · 보류 · 할 일 2개"].exists)
        attachScreenshot(named: "07-project-archive")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "복원")).firstMatch.tap()
        XCTAssertFalse(app.staticTexts["수정 프로젝트"].exists)
        app.navigationBars["프로젝트 보관함"].buttons.firstMatch.tap()

        XCTAssertTrue(element("projectList.group.onHold").waitForExistence(timeout: 4))
        if !app.staticTexts["수정 프로젝트"].exists { element("projectList.group.onHold").tap() }
        XCTAssertTrue(app.staticTexts["수정 프로젝트"].waitForExistence(timeout: 4))
        app.staticTexts["수정 프로젝트"].tap()
        XCTAssertTrue(app.navigationBars["수정 프로젝트"].waitForExistence(timeout: 4))
        archiveCurrentProject()
        app.buttons["projectList.archive"].tap()
        XCTAssertTrue(app.staticTexts["수정 프로젝트"].waitForExistence(timeout: 4))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "영구 삭제")).firstMatch.tap()
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(app.sheets.firstMatch.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "할 일 2개")).firstMatch.exists)
        attachScreenshot(named: "08-project-permanent-delete")
        app.sheets.firstMatch.buttons["영구 삭제"].tap()
        XCTAssertTrue(app.staticTexts["수정 프로젝트"].waitForNonExistence(timeout: 3))
    }

    /// 관리 › 프로젝트 over `-projectListUITestFixture` (see `ProjectListFixture`), the clock frozen at
    /// 2026-11-21 09:00: 집중 and 유지 in one list with the nearest deadline first, each row with its
    /// classification and its deadline in words, and 보류 and 완료 in two groups that open on a tap.
    func testProjectListShowsUntilWhenFirst() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            "-uiTestingInMemoryStore", "-projectListUITestFixture",
            "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.projects"].waitForExistence(timeout: 5))
        app.buttons["management.projects"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트"].waitForExistence(timeout: 5))

        // 집중 and 유지 together: the nearest deadline first, a past one among them, and the ones
        // with no deadline after them, 집중 before 유지.
        let inList = [
            ("중간 발표 준비", "집중", "11월 18일까지 · 3일 지남"),
            ("포트폴리오 정리", "유지", "오늘까지"),
            ("인공지능종합설계", "집중", "12월 15일까지 · 24일 남음"),
            ("졸업 작품", "유지", "2027년 2월 26일까지 · 97일 남음"),
            ("앨범 데모", "집중", nil),
            ("독서 목록 만들기", "유지", nil),
        ] as [(String, String, String?)]
        var tops: [CGFloat] = []
        for (title, classification, deadline) in inList {
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), "\(title) is in the list")
            let label = row.label
            XCTAssertTrue(label.contains(classification), "\(title) says \(classification): \(label)")
            if let deadline {
                XCTAssertTrue(label.contains(deadline), "\(title) says \(deadline): \(label)")
            } else {
                XCTAssertFalse(label.contains("까지"), "\(title) has no deadline: \(label)")
            }
            XCTAssertTrue(label.contains("할 일 "), "\(title) counts 할 일: \(label)")
            XCTAssertFalse(label.contains("단계"), "\(title) still says 단계: \(label)")
            tops.append(row.frame.minY)
        }
        XCTAssertEqual(tops, tops.sorted(), "The rows are out of order: \(tops)")

        // 보류 and 완료 wait behind their groups, which say how many they hold.
        for hidden in ["해외 교환 지원", "옛 동아리 홈페이지", "학회 발표"] {
            XCTAssertFalse(
                app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", hidden)).firstMatch.exists,
                "\(hidden) is behind its group"
            )
        }
        // The word alone: no icon stands before a classification (2026-11-21).
        for icon in ["flag.fill", "leaf.fill", "pause.circle", "checkmark.circle.fill"] {
            XCTAssertFalse(app.images[icon].exists, "The list has no \(icon) before a classification")
        }
        attachScreenshot(named: "01-project-list-until-when")
        // Swiping to archive is there for a project in the main list, and the swipe closes again.
        let album = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "앨범 데모")).firstMatch
        album.swipeLeft()
        XCTAssertTrue(app.buttons["보관"].waitForExistence(timeout: 3), "A project in the list swipes to 보관")
        album.swipeRight()
        XCTAssertTrue(app.buttons["보관"].waitForNonExistence(timeout: 3), "The swipe closes again")
        let onHold = element("projectList.group.onHold")
        let completed = element("projectList.group.completed")
        XCTAssertTrue(onHold.exists)
        XCTAssertTrue(completed.exists)
        XCTAssertTrue(onHold.label.contains("보류 2개"), onHold.label)
        XCTAssertTrue(completed.label.contains("완료 1개"), completed.label)
        // The groups end the list, and they scroll up above the bottom bar.
        revealAboveBar(completed)
        attachScreenshot(named: "02-project-list-groups-collapsed")

        // A tap opens a group. A project there shows its date and nothing counted.
        onHold.tap()
        let exchange = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "해외 교환 지원")).firstMatch
        XCTAssertTrue(exchange.waitForExistence(timeout: 3))
        XCTAssertTrue(exchange.label.contains("12월 1일까지"), exchange.label)
        XCTAssertFalse(exchange.label.contains("남음") || exchange.label.contains("지남"), exchange.label)
        XCTAssertTrue(exchange.label.contains("보류"), exchange.label)
        let club = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "옛 동아리 홈페이지")).firstMatch
        XCTAssertTrue(club.exists, "An old 예정 project reads 보류")
        XCTAssertTrue(club.label.contains("보류"), club.label)
        // Swiping to archive is still there for a project in a group, and the question names 할 일.
        // The opened group pushes its last row under the bottom bar, where a swipe reaches the bar and
        // not the row, so the row scrolls up above the bar first.
        revealAboveBar(club)
        club.swipeLeft()
        XCTAssertTrue(app.buttons["보관"].waitForExistence(timeout: 3), "A project in a group swipes to 보관")
        app.buttons["보관"].tap()
        XCTAssertTrue(app.buttons["보관하기"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["할 일은 삭제되지 않아요. 프로젝트 보관함에서 다시 복원할 수 있어요."].exists)
        // A tap outside the question leaves it without archiving.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(app.buttons["보관하기"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(club.waitForExistence(timeout: 3), "Leaving the question keeps the project")
        revealAboveBar(completed)
        completed.tap()
        let talk = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "학회 발표")).firstMatch
        XCTAssertTrue(talk.waitForExistence(timeout: 3))
        XCTAssertTrue(talk.label.contains("11월 10일까지"), talk.label)
        XCTAssertFalse(talk.label.contains("지남"), talk.label)
        XCTAssertTrue(talk.label.contains("완료"), talk.label)
        revealAboveBar(talk)
        attachScreenshot(named: "03-project-list-groups-open")

        // 인공지능종합설계: its detail lists an 일정 with its date and time, and two 할 일.
        let capstone = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "인공지능종합설계")).firstMatch
        reveal(capstone)
        capstone.tap()
        XCTAssertTrue(app.navigationBars["인공지능종합설계"].waitForExistence(timeout: 4))
        XCTAssertEqual(element("projectDetail.classification").value as? String, "집중")
        for icon in ["flag.fill", "leaf.fill", "pause.circle"] {
            XCTAssertFalse(app.images[icon].exists, "The detail has no \(icon) before the 분류")
        }
        // Every date here is Korean: the 마감 row, the 일정's date and time, and a finished 할 일's day.
        XCTAssertEqual(element("projectDetail.deadline").value as? String, "12월 15일", "The 마감 row reads 12월 15일")
        // The summary and the three texts, always shown since 2026-11-21, take the first screen, so the
        // items below are scrolled to; the last one is the 일정.
        let meeting = app.buttons["교수님 면담 일정 상세"]
        revealAboveBar(meeting)
        XCTAssertTrue(app.staticTexts["11월 21일 완료"].exists, "A finished 할 일 reads 11월 21일 완료")
        XCTAssertTrue(app.staticTexts["11월 26일 14:00–15:00"].waitForExistence(timeout: 3), "The 일정 shows its date and time")
        XCTAssertTrue(app.staticTexts["교수님 면담"].exists)
        XCTAssertTrue(app.staticTexts["중간 보고서 작성"].exists)
        XCTAssertTrue(app.staticTexts["데이터셋 정리"].exists)
        XCTAssertTrue(meeting.exists, "The 일정 is read as an 일정")
        XCTAssertEqual(meeting.value as? String, "11월 26일 14:00–15:00")
        XCTAssertTrue(app.buttons["중간 보고서 작성 할 일 상세"].exists)
        XCTAssertTrue(app.buttons["데이터셋 정리 할 일 상세"].exists)
        XCTAssertTrue(app.staticTexts["할 일"].exists, "The section and the rows say 할 일")
        XCTAssertFalse(app.staticTexts["단계"].exists)
        attachScreenshot(named: "04-project-detail-items")

        app.buttons["projectDetail.actions"].tap()
        app.buttons["프로젝트 편집"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트 편집"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.segmentedControls["projectEditor.classification"].buttons["집중"].isSelected)
        attachScreenshot(named: "05-project-editor-classification")
        app.swipeUp()
        let deadlinePicker = element("projectEditor.deadline")
        XCTAssertTrue(deadlinePicker.waitForExistence(timeout: 3))
        assertKoreanDate(deadlinePicker, year: 2026)
        attachScreenshot(named: "06-project-editor-deadline")
    }

    /// A routine and a 보호 일정 item belong to a project (2026-11-21), over `-projectListUITestFixture`.
    /// The routine editor's 프로젝트 picker and the 보호 일정 + form's offer 집중, 유지, and 보류 projects,
    /// give the item the project's 카테고리 and lock it; the project's detail then lists both after
    /// its 할 일, and each row opens the item's own editor.
    func testRoutineAndLifeFrameJoinAProject() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            "-uiTestingInMemoryStore", "-projectListUITestFixture",
            "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        app.buttons["core.now.management"].tap()

        // 관리 › 루틴 › 추가: a new routine picks 인공지능종합설계.
        XCTAssertTrue(app.buttons["management.routines"].waitForExistence(timeout: 5))
        app.buttons["management.routines"].tap()
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 5))
        app.buttons["routineList.add"].tap()
        XCTAssertTrue(app.navigationBars["루틴 추가"].waitForExistence(timeout: 3))
        app.textFields["routineEditor.title"].tap()
        app.textFields["routineEditor.title"].typeText("논문 읽기")
        dismissKeyboardIfPresent()
        let area = app.buttons["routineEditor.lifeArea"]
        XCTAssertTrue(area.isEnabled, "With no project the 카테고리 can be picked")
        XCTAssertTrue(app.buttons["routineEditor.category"].isEnabled, "...and so can the 세부 카테고리")
        XCTAssertFalse(element("routineEditor.category.locked").exists)
        let choicesNote = app.staticTexts["세부 카테고리는 선택한 카테고리 안에서만 고를 수 있어요."]
        XCTAssertTrue(choicesNote.exists)
        XCTAssertTrue(app.screenshot().isSecondaryText(in: choicesNote.frame), "A footer is a caption in secondary")
        attachScreenshot(named: "00-routine-editor-no-project")
        let projectPicker = app.buttons["routineEditor.project"]
        XCTAssertTrue(projectPicker.waitForExistence(timeout: 3))
        projectPicker.tap()
        XCTAssertTrue(app.buttons["인공지능종합설계"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["포트폴리오 정리"].exists, "A 유지 project is offered")
        XCTAssertTrue(app.buttons["해외 교환 지원"].exists, "A 보류 project is offered")
        XCTAssertFalse(app.buttons["학회 발표"].exists, "A 완료 project is not offered")
        attachScreenshot(named: "01a-routine-editor-project-menu")
        app.buttons["인공지능종합설계"].tap()
        // The 카테고리 is the project's, 학업, as one locked row: the menu of choices gives way to it,
        // so no other 카테고리 can be picked while the routine is linked (2026-11-21).
        let lockedArea = element("routineEditor.lifeArea.locked")
        XCTAssertTrue(lockedArea.waitForExistence(timeout: 3))
        XCTAssertEqual(lockedArea.value as? String, "학업", "The 카테고리 follows the project")
        XCTAssertFalse(area.exists, "No other 카테고리 can be picked")
        // The 세부 카테고리 is the project's too, a locked row like the 카테고리's (2026-11-22, in place
        // of a disabled menu): this project has none, so 없음.
        let lockedCategory = element("routineEditor.category.locked")
        XCTAssertTrue(lockedCategory.exists)
        XCTAssertEqual(lockedCategory.label, "세부 카테고리")
        XCTAssertEqual(lockedCategory.value as? String, "없음")
        XCTAssertFalse(app.buttons["routineEditor.category"].exists, "No menu of 세부 카테고리 while linked")
        let followsNote = app.staticTexts["프로젝트의 카테고리와 세부 카테고리를 따라요."]
        XCTAssertTrue(followsNote.exists)
        XCTAssertTrue(app.screenshot().isSecondaryText(in: followsNote.frame), "A footer is a caption in secondary")
        attachScreenshot(named: "01-routine-editor-project")
        app.buttons["routineEditor.save"].tap()
        let routineRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "논문 읽기")).firstMatch
        XCTAssertTrue(routineRow.waitForExistence(timeout: 4))
        XCTAssertTrue(routineRow.label.contains("학업"), routineRow.label)
        app.navigationBars["루틴"].buttons.firstMatch.tap()

        // 관리 › 보호 일정 › +: the form's 프로젝트 picker gives the item 학업 too.
        XCTAssertTrue(app.buttons["management.lifeFrames"].waitForExistence(timeout: 5))
        app.buttons["management.lifeFrames"].tap()
        XCTAssertTrue(app.navigationBars["보호 일정"].waitForExistence(timeout: 5))
        element("directAdd.open").tap()
        XCTAssertTrue(element("directAdd.editor.lifeFrame").waitForExistence(timeout: 5))
        let label = element("directAdd.lifeFrame.title")
        label.tap()
        label.typeText("세미나")
        dismissKeyboardIfPresent()
        func formRow(_ kind: String, _ title: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "directAdd.lifeFrame.\(kind).", title
            )).firstMatch
        }
        let projectRow = formRow("project", "인공지능종합설계")
        revealUpward(projectRow)
        XCTAssertTrue(element("directAdd.lifeFrame.project.none").isSelected)
        XCTAssertFalse(formRow("project", "학회 발표").exists, "A 완료 project is not offered")
        projectRow.tap()
        XCTAssertTrue(projectRow.isSelected)
        // The item takes the project's 카테고리, 학업, as one locked row with its tile; the choices
        // (없음 and every 카테고리) are gone while the item belongs to the project (2026-11-21).
        let lockedStudy = element("directAdd.lifeFrame.category.locked")
        revealUpward(lockedStudy)
        XCTAssertEqual(lockedStudy.value as? String, "학업", "The 카테고리 follows the project")
        XCTAssertFalse(formRow("category", "창작").exists, "No other 카테고리 can be picked")
        XCTAssertFalse(element("directAdd.lifeFrame.category.none").exists)
        XCTAssertTrue(element("directAdd.lifeFrame.category.followsProject").exists)
        attachScreenshot(named: "02-life-frame-form-project")
        revealUpward(element("directAdd.lifeFrame.submit"))
        element("directAdd.lifeFrame.submit").tap()
        XCTAssertTrue(element("directAdd.success").waitForExistence(timeout: 5))
        element("directAdd.success.done").tap()
        XCTAssertTrue(app.navigationBars["보호 일정"].waitForExistence(timeout: 5))
        app.navigationBars["보호 일정"].buttons.firstMatch.tap()

        // 관리 › 프로젝트 › 인공지능종합설계: the detail lists the routine and the item after its 할 일.
        XCTAssertTrue(app.buttons["management.projects"].waitForExistence(timeout: 5))
        app.buttons["management.projects"].tap()
        let capstone = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "인공지능종합설계")).firstMatch
        XCTAssertTrue(capstone.waitForExistence(timeout: 5))
        reveal(capstone)
        capstone.tap()
        XCTAssertTrue(app.navigationBars["인공지능종합설계"].waitForExistence(timeout: 4))
        let linkedRoutine = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "projectDetail.routine.")
        ).firstMatch
        let linkedFrame = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "projectDetail.lifeFrame.")
        ).firstMatch
        // The summary and the three texts, always shown since 2026-11-21, take the first screen, so
        // the sections below are scrolled to; the last section scrolls above the bottom bar.
        revealAboveBar(linkedFrame)
        XCTAssertTrue(linkedRoutine.exists, "The detail lists the routine")
        XCTAssertTrue(linkedRoutine.label.hasPrefix("논문 읽기"), linkedRoutine.label)
        XCTAssertTrue(linkedFrame.label.hasPrefix("세미나"), linkedFrame.label)
        let items = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "step.detail."))
        XCTAssertEqual(items.count, 3)
        let lastItem = items.allElementsBoundByIndex.map(\.frame.maxY).max() ?? 0
        XCTAssertLessThan(lastItem, linkedRoutine.frame.minY, "The routine comes after the 할 일 and 일정")
        XCTAssertLessThan(linkedRoutine.frame.maxY, linkedFrame.frame.minY, "보호 일정 comes after 루틴")
        attachScreenshot(named: "03-project-detail-linked")

        // Each row opens the item's own editor, still linked.
        linkedRoutine.tap()
        XCTAssertTrue(app.navigationBars["루틴 편집"].waitForExistence(timeout: 3))
        XCTAssertTrue(element("routineEditor.lifeArea.locked").exists, "The routine still follows the project")
        XCTAssertTrue(element("routineEditor.category.locked").exists, "...and so does its 세부 카테고리")
        XCTAssertFalse(app.buttons["routineEditor.lifeArea"].exists)
        app.buttons["취소"].tap()
        XCTAssertTrue(app.navigationBars["인공지능종합설계"].waitForExistence(timeout: 3))
        revealAboveBar(linkedFrame)
        linkedFrame.tap()
        XCTAssertTrue(app.navigationBars["세미나"].waitForExistence(timeout: 3))
        let editorProject = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "lifeFrames.editor.project.", "인공지능종합설계"
        )).firstMatch
        revealUpward(editorProject)
        XCTAssertTrue(editorProject.isSelected)
        XCTAssertFalse(element("lifeFrames.editor.save").isEnabled, "An untouched item saves nothing")
        attachScreenshot(named: "04-life-frame-editor-project")
        element("lifeFrames.editor.close").tap()
    }

    /// The 보호 일정 editor follows the 카테고리 of its project (2026-11-21), over `-projectListUITestFixture`.
    /// The 카테고리 cards show each 카테고리's tile before its name. Choosing a project gives the item
    /// the project's 카테고리 and replaces the cards with one locked row, with the tile and the name and a
    /// note, so no other 카테고리 can be picked. 없음 brings the cards back with that 카테고리 still
    /// selected.
    /// The routine editor locks the 세부 카테고리 of its project as a row of its own (2026-11-22): the
    /// project's name for it, or 없음, with the link mark and no menu, as the 카테고리 above it and a
    /// task's detail show it. With no project, and after 없음, both are menus again. The editor's
    /// footers are captions in `secondary`: the 분류 one under both states, and the 한 회 시간 one,
    /// which shows only with no time since 2026-11-22.
    func testRoutineEditorLocksTheProjectsSubcategoryAsARow() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            "-uiTestingInMemoryStore", "-projectListUITestFixture",
            "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        app.buttons["core.now.management"].tap()

        // 인공지능종합설계 (학업) has no 세부 카테고리 in this fixture: give it 논문 from its detail.
        XCTAssertTrue(app.buttons["management.projects"].waitForExistence(timeout: 5))
        app.buttons["management.projects"].tap()
        let capstone = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "인공지능종합설계")).firstMatch
        reveal(capstone)
        capstone.tap()
        XCTAssertTrue(app.navigationBars["인공지능종합설계"].waitForExistence(timeout: 4))
        let projectCategory = element("projectDetail.activityCategory")
        XCTAssertTrue(projectCategory.waitForExistence(timeout: 3))
        projectCategory.tap()
        XCTAssertTrue(app.buttons["논문"].waitForExistence(timeout: 3))
        app.buttons["논문"].tap()
        let chosen = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "논문"), object: projectCategory)
        XCTAssertEqual(XCTWaiter.wait(for: [chosen], timeout: 8), .completed, "The project's 세부 카테고리 is 논문")
        app.navigationBars["인공지능종합설계"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["프로젝트"].waitForExistence(timeout: 4))
        app.navigationBars["프로젝트"].buttons.firstMatch.tap()

        // 관리 › 루틴 › 추가, with no project: both are menus, and the footer is the caption.
        XCTAssertTrue(app.buttons["management.routines"].waitForExistence(timeout: 5))
        app.buttons["management.routines"].tap()
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 5))
        app.buttons["routineList.add"].tap()
        XCTAssertTrue(app.navigationBars["루틴 추가"].waitForExistence(timeout: 3))
        let area = app.buttons["routineEditor.lifeArea"]
        let category = app.buttons["routineEditor.category"]
        XCTAssertTrue(area.waitForExistence(timeout: 3))
        XCTAssertTrue(category.isEnabled)
        XCTAssertFalse(element("routineEditor.category.locked").exists)
        let choicesNote = app.staticTexts["세부 카테고리는 선택한 카테고리 안에서만 고를 수 있어요."]
        XCTAssertTrue(app.screenshot().isSecondaryText(in: choicesNote.frame), "The footer is a caption in secondary")
        attachScreenshot(named: "01-routine-editor-no-project")

        // The project: 학업 and 논문 are two locked rows, each with the link mark and no menu.
        selectPicker(identifier: "routineEditor.project", option: "인공지능종합설계")
        let lockedArea = element("routineEditor.lifeArea.locked")
        let lockedCategory = element("routineEditor.category.locked")
        XCTAssertTrue(lockedCategory.waitForExistence(timeout: 3))
        XCTAssertEqual(lockedArea.label, "카테고리")
        XCTAssertEqual(lockedArea.value as? String, "학업")
        XCTAssertEqual(lockedCategory.label, "세부 카테고리")
        XCTAssertEqual(lockedCategory.value as? String, "논문", "The 세부 카테고리 follows the project")
        XCTAssertFalse(area.exists)
        XCTAssertFalse(category.exists, "No menu of 세부 카테고리 while the routine is linked")
        let followsNote = app.staticTexts["프로젝트의 카테고리와 세부 카테고리를 따라요."]
        XCTAssertTrue(followsNote.exists)
        XCTAssertTrue(app.screenshot().isSecondaryText(in: followsNote.frame), "The footer is a caption in secondary")
        attachScreenshot(named: "02-routine-editor-project-with-subcategory")

        // 없음 brings both menus back.
        selectPicker(identifier: "routineEditor.project", option: "없음")
        XCTAssertTrue(area.waitForExistence(timeout: 3))
        XCTAssertTrue(category.exists)
        XCTAssertTrue(category.isEnabled)
        XCTAssertFalse(lockedArea.exists)
        XCTAssertFalse(lockedCategory.exists)
        XCTAssertTrue(choicesNote.waitForExistence(timeout: 3))

        // The 한 회 시간 section has no footer with a time (the order footer of 줄임 and 최소 went with
        // them on 2026-11-22), and with none its footer is the caption too.
        let unknownSwitch = element("routineEditor.durationUnknown")
        revealUpward(unknownSwitch)
        XCTAssertFalse(app.staticTexts["평소 ≥ 줄임 ≥ 최소 순서로 입력해 주세요."].exists)
        attachScreenshot(named: "03-routine-editor-time-footer")
        unknownSwitch.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let unknown = app.staticTexts["시간을 정하지 않으면 계획을 세울 때 물어봐요."]
        // The footer sits under the 한 회 row, below the screen until the form moves up.
        for _ in 0..<3 where !unknown.exists { app.swipeUp() }
        XCTAssertTrue(unknown.waitForExistence(timeout: 3))
        XCTAssertTrue(app.screenshot().isSecondaryText(in: unknown.frame), "The footer is a caption in secondary")
        attachScreenshot(named: "04-routine-editor-time-footer-no-time")
    }

    func testLifeFrameEditorLocksTheProjectsCategory() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            "-uiTestingInMemoryStore", "-projectListUITestFixture",
            "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        app.buttons["core.now.management"].tap()

        // An item with no project and no 카테고리, made from the + form.
        XCTAssertTrue(app.buttons["management.lifeFrames"].waitForExistence(timeout: 5))
        app.buttons["management.lifeFrames"].tap()
        XCTAssertTrue(app.navigationBars["보호 일정"].waitForExistence(timeout: 5))
        element("directAdd.open").tap()
        XCTAssertTrue(element("directAdd.editor.lifeFrame").waitForExistence(timeout: 5))
        let label = element("directAdd.lifeFrame.title")
        label.tap()
        label.typeText("세미나")
        dismissKeyboardIfPresent()
        scrollIntoReach(element("directAdd.lifeFrame.submit"))
        element("directAdd.lifeFrame.submit").tap()
        XCTAssertTrue(element("directAdd.success").waitForExistence(timeout: 5))
        element("directAdd.success.done").tap()

        // Its editor: the 카테고리 cards, 없음 chosen, and a tile before each name.
        let itemRow = app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", "lifeFrames.row", "세미나")
        ).firstMatch
        XCTAssertTrue(itemRow.waitForExistence(timeout: 5))
        itemRow.tap()
        func card(_ prefix: String, _ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(
                format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", prefix, name
            )).firstMatch
        }
        let none = element("lifeFrames.editor.category.none")
        scrollIntoReach(none)
        XCTAssertTrue(none.isSelected)
        let study = card("lifeFrames.editor.category.", "학업")
        let creative = card("lifeFrames.editor.category.", "창작")
        scrollIntoReach(creative)
        XCTAssertTrue(study.exists)
        // Each 카테고리's card has its tile: 학업's blue and 창작's orange, as 관리 draws them.
        let cards = app.screenshot()
        let blue = overMidnight(CategoryColors.blue)
        let orange = overMidnight(CategoryColors.orange)
        XCTAssertGreaterThan(cards.pixelCount(near: blue, in: study.frame), 100, "학업's card has its blue tile")
        XCTAssertGreaterThan(cards.pixelCount(near: orange, in: creative.frame), 100, "창작's card has its orange tile")
        // 창작 is picked first, so it can be seen again after the project and 없음.
        creative.tap()
        XCTAssertTrue(creative.isSelected)
        attachScreenshot(named: "01-life-frame-editor-cards-with-tiles")

        // A project: 학업 is the item's 카테고리 now, as one locked row with its tile, a note, and no
        // other card.
        let project = card("lifeFrames.editor.project.", "인공지능종합설계")
        scrollIntoReach(project)
        project.tap()
        XCTAssertTrue(project.isSelected)
        let locked = element("lifeFrames.editor.category.locked")
        scrollIntoReach(locked)
        XCTAssertTrue(locked.waitForExistence(timeout: 3))
        XCTAssertEqual(locked.value as? String, "학업", "The item takes the project's 카테고리")
        XCTAssertTrue(element("lifeFrames.editor.category.followsProject").exists)
        XCTAssertFalse(none.exists, "No other choice is offered")
        XCTAssertFalse(creative.exists, "창작 cannot be picked")
        XCTAssertFalse(study.exists, "학업 is the locked row, not a card")
        XCTAssertGreaterThan(
            app.screenshot().pixelCount(near: blue, in: locked.frame), 100,
            "The locked row has 학업's tile"
        )
        attachScreenshot(named: "02-life-frame-editor-project-locked")

        // 없음 (of the project): the cards come back, with 학업 still selected and nothing locked.
        let noProject = element("lifeFrames.editor.project.none")
        scrollIntoReach(noProject)
        noProject.tap()
        XCTAssertTrue(noProject.isSelected)
        XCTAssertTrue(none.waitForExistence(timeout: 3), "The choices are back")
        scrollIntoReach(study)
        XCTAssertTrue(study.isSelected, "학업, the project's 카테고리, stays selected")
        XCTAssertFalse(creative.isSelected)
        XCTAssertFalse(none.isSelected)
        XCTAssertFalse(locked.exists)
        XCTAssertTrue(creative.isEnabled, "Another 카테고리 can be picked again")
        attachScreenshot(named: "03-life-frame-editor-project-none-choices-back")
        element("lifeFrames.editor.close").tap()
    }

    /// A project's detail changes in place (2026-11-21), over `-projectListUITestFixture` (the clock is
    /// frozen at 2026-11-21 09:00): 분류, 세부 카테고리, 카테고리, and 마감 are picked on the screen and
    /// saved at once with no 저장 button, a text field has a pencil that opens a small sheet, and the
    /// name is renamed from the title.
    func testProjectDetailChangesInPlace() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            "-uiTestingInMemoryStore", "-projectListUITestFixture",
            "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.projects"].waitForExistence(timeout: 5))
        app.buttons["management.projects"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트"].waitForExistence(timeout: 5))
        let capstone = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "인공지능종합설계")).firstMatch
        reveal(capstone)
        capstone.tap()
        XCTAssertTrue(app.navigationBars["인공지능종합설계"].waitForExistence(timeout: 4))

        // The summary: each row says what it is and its value. 학업 has a 세부 카테고리, so that row
        // is there. The rows are the first group, with no title of its own, and 메모 is the one text,
        // 없음 when empty, with its pencil: 기대 결과 and 완료 기준 are not shown (2026-11-21).
        let lifeArea = element("projectDetail.lifeArea")
        let activityCategory = element("projectDetail.activityCategory")
        let classification = element("projectDetail.classification")
        let deadline = element("projectDetail.deadline")
        XCTAssertEqual(lifeArea.label, "카테고리")
        XCTAssertEqual(lifeArea.value as? String, "학업")
        XCTAssertEqual(activityCategory.label, "세부 카테고리")
        XCTAssertEqual(activityCategory.value as? String, "없음")
        XCTAssertEqual(classification.label, "분류")
        XCTAssertEqual(classification.value as? String, "집중")
        XCTAssertEqual(deadline.label, "마감")
        XCTAssertEqual(deadline.value as? String, "12월 15일")
        XCTAssertFalse(app.staticTexts["프로젝트 요약"].exists, "The summary has no header")
        XCTAssertFalse(app.staticTexts["기대 결과"].exists)
        XCTAssertFalse(app.staticTexts["완료 기준"].exists)
        XCTAssertFalse(element("projectDetail.outcome.edit").exists)
        XCTAssertFalse(element("projectDetail.completionCriteria.edit").exists)
        XCTAssertTrue(element("projectDetail.notes.edit").exists, "메모 has its pencil")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == %@", "없음")).count, 2,
            "세부 카테고리 and 메모 read 없음")
        // (The check mark is left out: a finished 할 일 on this screen has it as its own status icon.)
        for icon in ["flag.fill", "leaf.fill", "pause.circle"] {
            XCTAssertFalse(app.images[icon].exists, "No \(icon) stands before the 분류")
        }
        attachScreenshot(named: "01-detail-top")

        // The name of a row is fixed text under its control, so it is still drawn while the row's menu
        // or calendar is open: the bright pixels of the text in the row's left part are about as many
        // open as closed.
        func nameInk(of row: XCUIElement) -> Int {
            let frame = row.frame
            return app.screenshot().pixelCount(
                in: CGRect(x: frame.minX + 16, y: frame.minY + 8, width: 40, height: frame.height - 16)
            ) { red, green, blue in red > 150 && green > 150 && blue > 150 }
        }
        let closedInk = nameInk(of: classification)
        XCTAssertGreaterThan(closedInk, 20, "The name 분류 is drawn")

        // 분류: a menu of the six, in order, the current one checked (four until step 1 S6 added 반드시
        // and 여유). A pick is saved at once.
        classification.tap()
        let choices = ["반드시", "집중", "유지", "여유", "보류", "완료"].map { app.buttons[$0] }
        XCTAssertTrue(choices[0].waitForExistence(timeout: 3))
        XCTAssertEqual(
            choices.map(\.frame.minY), choices.map(\.frame.minY).sorted(), "반드시, 집중, 유지, 여유, 보류, 완료"
        )
        XCTAssertEqual(choices.map(\.isSelected), [false, true, false, false, false, false], "집중 is checked")
        XCTAssertGreaterThanOrEqual(
            nameInk(of: classification) * 10, closedInk * 8,
            "The name 분류 is still drawn while its menu is open"
        )
        attachScreenshot(named: "02-classification-menu-name-visible")
        choices[2].tap()
        XCTAssertEqual(classification.value as? String, "유지")

        // 세부 카테고리: 없음 and the 세부 카테고리 of 학업, 없음 checked.
        activityCategory.tap()
        XCTAssertTrue(app.buttons["논문"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["없음"].isSelected, "없음 is checked")
        XCTAssertFalse(app.buttons["논문"].isSelected)
        app.buttons["논문"].tap()
        XCTAssertEqual(activityCategory.value as? String, "논문")

        // 카테고리: the active ones, each with its color tile, the current one checked.
        let lifeAreaClosedInk = nameInk(of: lifeArea)
        XCTAssertGreaterThan(lifeAreaClosedInk, 20, "The name 카테고리 is drawn")
        lifeArea.tap()
        XCTAssertTrue(app.buttons["창작"].waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(
            nameInk(of: lifeArea) * 10, lifeAreaClosedInk * 8,
            "The name 카테고리 is still drawn while its menu is open"
        )
        XCTAssertTrue(app.buttons["학업"].isSelected, "학업 is checked")
        XCTAssertFalse(app.buttons["창작"].isSelected)
        attachScreenshot(named: "03-lifearea-menu")
        app.buttons["창작"].tap()
        XCTAssertEqual(lifeArea.value as? String, "창작")
        XCTAssertFalse(activityCategory.exists, "창작 has no 세부 카테고리, and the one picked went with 학업")

        // 마감: the date opens a picker in place, and a day picked is saved at once.
        let deadlineClosedInk = nameInk(of: deadline)
        XCTAssertGreaterThan(deadlineClosedInk, 20, "The name 마감 is drawn")
        deadline.tap()
        let picker = element("projectDetail.deadline.picker")
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(
            nameInk(of: deadline) * 10, deadlineClosedInk * 8,
            "The name 마감 is still drawn while its calendar is open"
        )
        XCTAssertEqual(
            app.buttons["DatePicker.Show"].value as? String, "2026년 12월",
            "The calendar names its month in Korean"
        )
        XCTAssertTrue(element("projectDetail.deadline.remove").exists, "With a deadline the button is 마감 없애기")
        XCTAssertFalse(element("projectDetail.deadline.today").exists, "…and not 오늘로 정하기")
        attachScreenshot(named: "04-deadline-picker")
        let day = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "December 20", "12월 20일")
        ).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 3))
        day.tap()
        XCTAssertEqual(deadline.value as? String, "12월 20일")
        // 마감 없애기 takes the deadline away, and the row reads 없음.
        let remove = element("projectDetail.deadline.remove")
        XCTAssertTrue(remove.exists)
        remove.tap()
        XCTAssertEqual(deadline.value as? String, "없음")
        XCTAssertTrue(picker.waitForNonExistence(timeout: 3), "The picker closes with the deadline")
        attachScreenshot(named: "05-deadline-removed")
        // With no deadline a tap on 없음 only opens the calendar, with today as a draft: the row keeps
        // reading 없음, and the button under the calendar is 오늘로 정하기, not 마감 없애기.
        deadline.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 3))
        let today = element("projectDetail.deadline.today")
        XCTAssertTrue(today.waitForExistence(timeout: 3), "With no deadline the calendar offers 오늘로 정하기")
        XCTAssertFalse(remove.exists, "…and not 마감 없애기")
        XCTAssertEqual(deadline.value as? String, "없음", "Opening the calendar saves nothing")
        attachScreenshot(named: "05b-deadline-draft-open")
        deadline.tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 3), "A tap on the date closes the picker")
        XCTAssertEqual(deadline.value as? String, "없음", "Closing it with nothing picked saves nothing")
        // 오늘로 정하기 saves today (the fixture's clock) and closes the calendar, so a quick second tap
        // cannot land on 마감 없애기.
        deadline.tap()
        XCTAssertTrue(today.waitForExistence(timeout: 3))
        today.tap()
        XCTAssertEqual(deadline.value as? String, "11월 21일", "오늘로 정하기 saves today")
        XCTAssertTrue(picker.waitForNonExistence(timeout: 3), "오늘로 정하기 closes the calendar")
        XCTAssertFalse(remove.exists, "A second tap cannot land on 마감 없애기")
        attachScreenshot(named: "05c-deadline-today-set")

        // 메모: the pencil opens a small sheet for that field, with 취소 and 저장. 취소 leaves it.
        element("projectDetail.notes.edit").tap()
        let field = element("projectTextEdit.field")
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertTrue(app.navigationBars["메모"].exists)
        field.typeText("논문 한 편을 학회에 낸다")
        attachScreenshot(named: "06-text-sheet")
        app.buttons["projectTextEdit.cancel"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["논문 한 편을 학회에 낸다"].exists, "취소 saves nothing")
        // 저장 writes it, and the sheet opens on what is stored.
        element("projectDetail.notes.edit").tap()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("논문 한 편을 학회에 낸다")
        app.buttons["projectTextEdit.save"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["논문 한 편을 학회에 낸다"].waitForExistence(timeout: 3))
        element("projectDetail.notes.edit").tap()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, "논문 한 편을 학회에 낸다")
        app.buttons["projectTextEdit.cancel"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))
        attachScreenshot(named: "07-detail-after-edits")

        // The name: a tap on the title offers 이름 바꾸기, which edits it there.
        app.navigationBars.buttons["인공지능종합설계"].tap()
        XCTAssertTrue(app.buttons["이름 바꾸기"].waitForExistence(timeout: 3))
        attachScreenshot(named: "08-title-menu")
        app.buttons["이름 바꾸기"].tap()
        app.typeText("논문 투고 준비")
        attachScreenshot(named: "09-renaming")
        app.keyboards.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["논문 투고 준비"].waitForExistence(timeout: 4))
        // An empty name is refused, as in the editor, and the title keeps the one stored. SwiftUI's
        // rename drops a name that was emptied, and the store refuses one of only spaces with the
        // editor's message.
        app.navigationBars.buttons["논문 투고 준비"].tap()
        app.buttons["이름 바꾸기"].tap()
        app.typeText(XCUIKeyboardKey.delete.rawValue)
        app.keyboards.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["논문 투고 준비"].waitForExistence(timeout: 4))
        // No alert comes: SwiftUI never hands the empty name to the screen.
        let alertAppears = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true"), object: app.alerts.firstMatch
        )
        alertAppears.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [alertAppears], timeout: 1.5), .completed, "An emptied name shows no alert")
        app.navigationBars.buttons["논문 투고 준비"].tap()
        app.buttons["이름 바꾸기"].tap()
        app.typeText("   ")
        app.keyboards.buttons["Done"].tap()
        XCTAssertTrue(app.alerts["문제가 생겼어요"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.alerts["문제가 생겼어요"].staticTexts["프로젝트 제목을 입력해 주세요."].exists)
        attachScreenshot(named: "10-empty-name-refused")
        app.alerts["문제가 생겼어요"].buttons["확인"].tap()
        XCTAssertTrue(app.navigationBars["논문 투고 준비"].waitForExistence(timeout: 4))

        // What was changed is stored: the list shows the project as 유지, in 창작, due today.
        app.navigationBars["논문 투고 준비"].buttons["BackButton"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트"].waitForExistence(timeout: 4))
        let renamed = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "논문 투고 준비")).firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 4))
        for expected in ["유지", "창작", "오늘까지"] {
            XCTAssertTrue(renamed.label.contains(expected), "The list row says \(expected): \(renamed.label)")
        }
        XCTAssertFalse(
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "인공지능종합설계")).firstMatch.exists,
            "The old name is gone"
        )
        attachScreenshot(named: "11-list-after-edits")
    }

    /// Step 1 S6, over `-projectListUITestFixture`: 반드시 and 여유 picked in the detail's 분류 menu are
    /// what the detail, the editor, and the list's row say, and the list keeps its order.
    func testProjectLevelReadsTheSameInTheDetailTheEditorAndTheList() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            "-uiTestingInMemoryStore", "-projectListUITestFixture",
            "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR", "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.projects"].waitForExistence(timeout: 5))
        app.buttons["management.projects"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트"].waitForExistence(timeout: 5))
        func row(_ title: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        }
        let before = ["중간 발표 준비", "포트폴리오 정리", "인공지능종합설계", "졸업 작품", "앨범 데모", "독서 목록 만들기"]

        // 인공지능종합설계 to 반드시 in its detail.
        let capstone = row("인공지능종합설계")
        reveal(capstone)
        capstone.tap()
        XCTAssertTrue(app.navigationBars["인공지능종합설계"].waitForExistence(timeout: 4))
        let classification = element("projectDetail.classification")
        classification.tap()
        XCTAssertTrue(app.buttons["반드시"].waitForExistence(timeout: 3))
        app.buttons["반드시"].tap()
        XCTAssertEqual(classification.value as? String, "반드시")
        // The editor says the same.
        app.buttons["projectDetail.actions"].tap()
        app.buttons["프로젝트 편집"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트 편집"].waitForExistence(timeout: 3))
        let segments = app.segmentedControls["projectEditor.classification"]
        XCTAssertTrue(segments.buttons["반드시"].isSelected)
        app.buttons["취소"].tap()
        XCTAssertTrue(app.navigationBars["인공지능종합설계"].waitForExistence(timeout: 3))
        app.navigationBars["인공지능종합설계"].buttons["BackButton"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트"].waitForExistence(timeout: 4))

        // 포트폴리오 정리 to 여유.
        let portfolio = row("포트폴리오 정리")
        reveal(portfolio)
        portfolio.tap()
        XCTAssertTrue(app.navigationBars["포트폴리오 정리"].waitForExistence(timeout: 4))
        classification.tap()
        XCTAssertTrue(app.buttons["여유"].waitForExistence(timeout: 3))
        app.buttons["여유"].tap()
        XCTAssertEqual(classification.value as? String, "여유")
        app.navigationBars["포트폴리오 정리"].buttons["BackButton"].tap()
        XCTAssertTrue(app.navigationBars["프로젝트"].waitForExistence(timeout: 4))

        // Each row says its level, and the order is the one before: 반드시 sorts with 집중, 여유 with 유지.
        XCTAssertTrue(row("인공지능종합설계").label.contains("반드시"), row("인공지능종합설계").label)
        XCTAssertTrue(row("포트폴리오 정리").label.contains("여유"), row("포트폴리오 정리").label)
        let tops = before.map { row($0).frame.minY }
        XCTAssertEqual(tops, tops.sorted(), "The order is unchanged: \(tops)")
        attachScreenshot(named: "12-list-with-levels")
    }

    private func completeSetupIfNeeded() {
        let completeSetup = app.buttons["setup.complete"]
        if completeSetup.waitForExistence(timeout: 2) {
            completeSetup.tap()
        }
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))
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

    private func addStep(title: String, doubleSubmit: Bool = false) {
        app.buttons["projectDetail.addStep"].tap()
        XCTAssertTrue(app.navigationBars["할 일 추가"].waitForExistence(timeout: 3))
        app.textFields["stepEditor.title"].tap()
        app.textFields["stepEditor.title"].typeText(title)
        if doubleSubmit {
            app.buttons["stepEditor.save"].doubleTap()
        } else {
            app.buttons["stepEditor.save"].tap()
        }
        let later = app.buttons["stepEditor.success.later"]
        if later.waitForExistence(timeout: 2) {
            later.tap()
        }
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 3))
    }

    /// Scrolls up until the element ends above the bottom bar. `isHittable` is true for an element
    /// under the bar, so the bar's own top is what the element is measured against.
    private func revealAboveBar(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let barTop = self.element("core.tab.now").frame.minY
        var swipes = 0
        // A row far down is not in the list yet, so it is not found before it is scrolled near.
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

    /// Scrolls down the content until the element can be tapped, never back up: a swipe down on a
    /// sheet at its top would close the sheet.
    private func revealUpward(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        var swipes = 0
        while !element.isHittable, swipes < 10 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(element.isHittable, "\(element) cannot be reached", file: file, line: line)
    }

    /// Scrolls the content of a sheet either way until the element can be tapped: down the content when
    /// it is below the screen, back up when it is above. The sheet's bar floats over the top of the
    /// content and takes a tap on a row behind it, though the row still counts as hittable, so a row
    /// has to be clear of the bar to count as reached. A swipe down is only made while the element is
    /// at the top, so the content is not at its top and the swipe cannot close the sheet. The content
    /// keeps gliding for a moment after a swipe, and a tap on a row that is still gliding only stops
    /// it, so this returns once the element holds still.
    private func scrollIntoReach(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let top = app.frame.minY + 130
        func isClear() -> Bool {
            element.exists && element.isHittable && element.frame.minY > top
        }
        var swipes = 0
        while !isClear(), swipes < 14 {
            if element.exists, element.frame.minY <= top {
                app.swipeDown()
            } else {
                app.swipeUp()
            }
            swipes += 1
        }
        var last = element.frame
        for _ in 0..<12 {
            Thread.sleep(forTimeInterval: 0.25)
            let now = element.frame
            if now == last { break }
            last = now
        }
        XCTAssertTrue(isClear(), "\(element) cannot be reached", file: file, line: line)
    }

    /// Scrolls until the element can be tapped: up to the top first, then down.
    private func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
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

    /// Today as the app writes a date, "11월 21일", from the device's own calendar.
    private var todayText: String {
        let parts = Calendar.current.dateComponents([.month, .day], from: Date())
        return "\(parts.month ?? 0)월 \(parts.day ?? 0)일"
    }

    /// The text of a date picker names no English month and carries the year, whatever the system
    /// language is. It is attached to the test so the words can be read.
    private func assertKoreanDate(
        _ picker: XCUIElement,
        year: Int = Calendar.current.component(.year, from: Date()),
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // A compact picker may keep its date in an element inside it, so what it holds is read too.
        let held = picker.descendants(matching: .any).allElementsBoundByIndex
            .flatMap { [$0.label, $0.value as? String ?? ""] }
        let text = ([picker.label, picker.value as? String ?? ""] + held)
            .filter { !$0.isEmpty }
            .joined(separator: " | ")
        let attachment = XCTAttachment(string: text)
        attachment.name = "date picker text"
        attachment.lifetime = .keepAlways
        add(attachment)
        let englishMonths = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        XCTAssertFalse(
            englishMonths.contains { text.contains($0) },
            "The 마감일 picker names an English month: \(text)", file: file, line: line
        )
        XCTAssertTrue(text.contains(String(year)), "The 마감일 picker lacks the year: \(text)", file: file, line: line)
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func dismissKeyboardIfPresent() {
        let returnKey = app.keyboards.buttons["Return"]
        if returnKey.exists {
            returnKey.tap()
        }
    }

    private func selectPicker(identifier: String, option: String) {
        app.buttons[identifier].tap()
        XCTAssertTrue(app.buttons[option].waitForExistence(timeout: 3))
        app.buttons[option].tap()
    }

    private func archiveCurrentProject() {
        app.buttons["projectDetail.actions"].tap()
        app.buttons["프로젝트 보관"].tap()
        XCTAssertTrue(app.buttons["보관하기"].waitForExistence(timeout: 3))
        app.buttons["보관하기"].tap()
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func clear(_ field: XCUIElement) {
        field.press(forDuration: 1)
        if app.menuItems["전체 선택"].waitForExistence(timeout: 1) {
            app.menuItems["전체 선택"].tap()
            field.typeText(XCUIKeyboardKey.delete.rawValue)
        } else {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 32))
        }
    }
}
