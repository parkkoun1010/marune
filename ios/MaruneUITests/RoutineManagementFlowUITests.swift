import XCTest

@MainActor
final class RoutineManagementFlowUITests: XCTestCase {
    private var app: XCUIApplication!

    /// A routine row opened only where its text was drawn, so tapping the row's
    /// empty side did nothing during the 2026-11-09 demo rehearsal.
    func testRoutineRowOpensFromItsEmptySide() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments.append("-uiTestingInMemoryStore")
        app.launch()
        openManagementFromToday()
        completeSetupIfNeeded()
        openManagementItem(identifier: "lifeStructure.routines")
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 5))

        app.buttons["routineList.add"].tap()
        XCTAssertTrue(app.navigationBars["루틴 추가"].waitForExistence(timeout: 3))
        fillTitle("빈칸 루틴")
        dismissKeyboardIfPresent()
        selectPicker(identifier: "routineEditor.lifeArea", option: "건강")
        app.buttons["routineEditor.save"].tap()

        let row = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "빈칸 루틴")
        ).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 4))
        let window = app.windows.firstMatch.frame
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: window.maxX - 48, dy: row.frame.midY))
            .tap()
        XCTAssertTrue(app.navigationBars["루틴 편집"].waitForExistence(timeout: 3))
    }

    func testRoutineManagementAndParentArchiveFlow() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments.append("-uiTestingInMemoryStore")
        app.launch()
        openManagementFromToday()

        completeSetupIfNeeded()
        createHealthCategory()
        openManagementItem(identifier: "lifeStructure.routines")
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 5))

        app.buttons["routineList.add"].tap()
        XCTAssertTrue(app.navigationBars["루틴 추가"].waitForExistence(timeout: 3))
        fillTitle("UI 루틴")
        dismissKeyboardIfPresent()
        selectPicker(identifier: "routineEditor.lifeArea", option: "건강")
        selectPicker(identifier: "routineEditor.category", option: "루틴 분류")
        attachScreenshot(named: "02-routine-add-and-classification")
        // One length since 2026-11-22: 한 회 시간, with no 줄임 or 최소 to enter. Since step 1 S12 it
        // steps a quarter hour, so the 40 this typed is 45, one step up from 30.
        stepLength(control("routineEditor.normal"), up: true)
        attachScreenshot(named: "03-routine-durations")
        app.buttons["routineEditor.save"].tap()
        XCTAssertTrue(app.staticTexts["UI 루틴"].waitForExistence(timeout: 4))
        XCTAssertTrue(
            app.buttons.matching(
                NSPredicate(format: "label CONTAINS %@", "한 회 45분")
            ).firstMatch
                .waitForExistence(timeout: 3)
        )
        attachScreenshot(named: "01-routine-list")

        app.buttons["routineList.add"].tap()
        XCTAssertTrue(app.navigationBars["루틴 추가"].waitForExistence(timeout: 3))
        fillTitle("둘째 루틴")
        dismissKeyboardIfPresent()
        selectPicker(identifier: "routineEditor.lifeArea", option: "건강")
        app.buttons["routineEditor.save"].tap()
        XCTAssertTrue(app.staticTexts["둘째 루틴"].waitForExistence(timeout: 4))

        app.buttons["routineList.reorder"].tap()
        XCTAssertTrue(app.navigationBars["루틴 순서"].waitForExistence(timeout: 3))
        app.buttons.matching(NSPredicate(format: "label == %@", "둘째 루틴 위로 이동")).firstMatch.tap()
        attachScreenshot(named: "05-routine-reorder")
        app.buttons["완료"].tap()

        app.staticTexts["UI 루틴"].tap()
        XCTAssertTrue(app.navigationBars["루틴 편집"].waitForExistence(timeout: 3))
        let title = app.textFields["routineEditor.title"]
        title.tap()
        clear(title)
        title.typeText("수정 루틴")
        // 수준 since step 1 S6: 쉼 where the pace said 쉬는 중.
        app.buttons["쉼"].tap()
        attachScreenshot(named: "04-routine-edit")
        app.buttons["routineEditor.save"].tap()
        XCTAssertTrue(app.staticTexts["수정 루틴"].waitForExistence(timeout: 4))

        archiveRoutine(named: "수정 루틴")
        app.navigationBars["루틴"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 4))

        let categoryButton = app.buttons["루틴 분류 세부 카테고리 편집"]
        scrollToExistence(categoryButton)
        categoryButton.swipeLeft()
        app.buttons["보관"].tap()
        XCTAssertTrue(app.buttons["보관하기"].waitForExistence(timeout: 3))
        app.buttons["보관하기"].tap()
        XCTAssertTrue(app.staticTexts["루틴 분류"].waitForNonExistence(timeout: 3))

        openManagementItem(identifier: "lifeStructure.archive")
        XCTAssertTrue(app.navigationBars["보관함"].waitForExistence(timeout: 4))
        let restoreCategory = archivedButton(identifierPrefix: "archivedCategory.restore.")
        XCTAssertTrue(restoreCategory.waitForExistence(timeout: 3))
        restoreCategory.tap()
        XCTAssertTrue(restoreCategory.waitForNonExistence(timeout: 3))
        app.navigationBars["보관함"].buttons.firstMatch.tap()

        openManagementItem(identifier: "lifeStructure.routines")
        app.buttons["routineList.archive"].tap()
        XCTAssertTrue(app.navigationBars["루틴 보관함"].waitForExistence(timeout: 4))
        let restoreRoutine = archivedButton(identifierPrefix: "archivedRoutine.restore.")
        XCTAssertTrue(restoreRoutine.waitForExistence(timeout: 3))
        attachScreenshot(named: "06-routine-archive")
        restoreRoutine.tap()
        XCTAssertTrue(restoreRoutine.waitForNonExistence(timeout: 3))
        app.navigationBars["루틴 보관함"].buttons.firstMatch.tap()

        XCTAssertTrue(app.staticTexts["수정 루틴"].waitForExistence(timeout: 4))
        archiveRoutine(named: "수정 루틴")
        app.buttons["routineList.archive"].tap()
        let deleteRoutine = archivedButton(identifierPrefix: "archivedRoutine.delete.")
        XCTAssertTrue(deleteRoutine.waitForExistence(timeout: 4))
        deleteRoutine.tap()
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 3))
        XCTAssertTrue(
            app.sheets.firstMatch.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "완전히 삭제")
            ).firstMatch.exists
        )
        attachScreenshot(named: "07-routine-permanent-delete")
        app.sheets.firstMatch.buttons["영구 삭제"].tap()
        XCTAssertTrue(deleteRoutine.waitForNonExistence(timeout: 3))
    }

    /// A routine has one length, 한 회 시간 (2026-11-22). The editor has no 줄임 or 최소 length and no
    /// "평소 ≥ 줄임 ≥ 최소" footer; the footer under no time is the caption in `secondary`. Its level
    /// reads the weekly list's five words, 반드시, 집중, 유지, 여유, and 쉼 (step 1 S6, where the pace
    /// read 집중, 유지, or 쉬는 중), and the list groups the routines under 집중, 유지, and 쉼, in that
    /// order, as plain words with no icon before them.
    func testRoutineEditorHasOneLengthAndTheListReadsThePaces() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            "-uiTestingInMemoryStore", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR",
        ]
        app.launch()
        openManagementFromToday()
        completeSetupIfNeeded()
        openManagementItem(identifier: "lifeStructure.routines")
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 5))

        app.buttons["routineList.add"].tap()
        XCTAssertTrue(app.navigationBars["루틴 추가"].waitForExistence(timeout: 3))
        let pace = app.segmentedControls["routineEditor.level"]
        XCTAssertTrue(pace.waitForExistence(timeout: 3))
        XCTAssertEqual(pace.buttons.allElementsBoundByIndex.map(\.label), ["반드시", "집중", "유지", "여유", "쉼"])
        XCTAssertFalse(app.buttons["전면"].exists)
        XCTAssertFalse(app.buttons["쉬는 중"].exists)
        // A stepper of quarter hours since step 1 S12, where it was a field of minutes.
        let length = control("routineEditor.normal")
        XCTAssertTrue(length.exists)
        XCTAssertEqual(length.label, "한 회 시간")
        XCTAssertEqual(length.value as? String, "30분")
        XCTAssertFalse(app.textFields["routineEditor.reduced"].exists)
        XCTAssertFalse(app.textFields["routineEditor.minimum"].exists)
        for word in ["상황별 시간", "평소", "줄임", "최소", "평소 ≥ 줄임 ≥ 최소 순서로 입력해 주세요."] {
            XCTAssertFalse(app.staticTexts[word].exists, "The editor has no \(word)")
        }
        let header = app.staticTexts["한 회 시간"]
        XCTAssertTrue(header.exists)
        XCTAssertGreaterThan(length.frame.minY, header.frame.minY)

        fillTitle("집중 루틴")
        dismissKeyboardIfPresent()
        pace.buttons["집중"].tap()
        selectPicker(identifier: "routineEditor.lifeArea", option: "건강")
        // The form scrolls up so the one length and the weekly count beside it are both in view.
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["주간 목표"].waitForExistence(timeout: 3))
        attachScreenshot(named: "routine-editor-one-length")

        // No time: the switch keeps its footer, in the caption and `secondary`; a time has none.
        let unknown = app.switches["routineEditor.durationUnknown"]
        unknown.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        let unknownNote = app.staticTexts["시간을 정하지 않으면 계획을 세울 때 물어봐요."]
        for _ in 0..<3 where !unknownNote.exists { app.swipeUp() }
        XCTAssertTrue(unknownNote.waitForExistence(timeout: 3))
        XCTAssertTrue(app.screenshot().isSecondaryText(in: unknownNote.frame), "The footer is a caption in secondary")
        attachScreenshot(named: "routine-editor-no-time")
        unknown.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(unknownNote.waitForNonExistence(timeout: 3), "A time has no footer")
        stepLength(length, up: true)

        app.buttons["routineEditor.save"].tap()
        XCTAssertTrue(app.staticTexts["집중 루틴"].waitForExistence(timeout: 4))
        XCTAssertTrue(
            app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "집중 루틴, 집중, 건강, 한 회 45분"))
                .firstMatch.exists,
            "The row reads its pace and its one length"
        )
        addRoutine("유지 루틴", pace: "유지")
        addRoutine("쉬는 루틴", pace: "쉼")

        // Each row says its level too since step 1 S6, so a header is found by its group, not its word.
        let headers = ["frontline", "maintenance", "dormant"].map { app.staticTexts["routineList.group.\($0)"] }
        for header in headers {
            XCTAssertTrue(header.waitForExistence(timeout: 3), "The list has the header of \(header)")
        }
        XCTAssertEqual(headers.map(\.label), ["집중", "유지", "쉼"], "The headers read 집중, 유지, and 쉼")
        XCTAssertEqual(
            headers.map(\.frame.minY), headers.map(\.frame.minY).sorted(),
            "The headers come in the order 집중, 유지, 쉼"
        )
        XCTAssertFalse(app.staticTexts["쉬는 중"].exists)
        XCTAssertFalse(app.staticTexts["전면"].exists)
        for icon in ["flag.fill", "leaf.fill", "moon.zzz.fill"] {
            XCTAssertFalse(app.images[icon].exists, "No \(icon) stands before a pace")
        }
        attachScreenshot(named: "routine-list-paces")
    }

    /// Step 1 S6, over the weekly list's fixture (`-weeklyListJourneyUITestFixture`, Wednesday
    /// 2026-11-25): the editor's 수준 has the weekly list's five words, 최소 stands on the line of 주
    /// N회 at 집중 or 유지 only, a save shows the level on the routine's row, and a routine of a 보류
    /// project (밴드 연습, of 동아리) is locked at 쉼 with the reason under it.
    func testRoutineEditorSetsTheLevelAndTheMinimum() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            "-weeklyListJourneyUITestFixture", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.routines"].waitForExistence(timeout: 5))
        app.buttons["management.routines"].tap()
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 5))

        // 운동 is 유지, three a week.
        routineRow("운동").tap()
        XCTAssertTrue(app.navigationBars["루틴 편집"].waitForExistence(timeout: 3))
        let level = app.segmentedControls["routineEditor.level"]
        XCTAssertTrue(level.waitForExistence(timeout: 3))
        XCTAssertEqual(level.buttons.allElementsBoundByIndex.map(\.label), ["반드시", "집중", "유지", "여유", "쉼"])
        XCTAssertTrue(level.buttons["유지"].isSelected)
        let count = control("routineEditor.target")
        revealBelow(count)
        XCTAssertEqual(count.label, "주간 목표")
        XCTAssertEqual(count.value as? String, "3회")
        let minimum = control("routineEditor.minimumCount")
        XCTAssertTrue(minimum.exists, "유지 has a 최소")
        XCTAssertEqual(minimum.label, "최소 횟수")
        XCTAssertEqual(minimum.value as? String, "없음")
        XCTAssertEqual(minimum.frame.midY, count.frame.midY, accuracy: 2, "최소 is on the line of 주 N회")
        XCTAssertGreaterThan(minimum.frame.minX, count.frame.maxX, "…after it")
        // The −|+ is one element: its right half is the +.
        minimum.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).tap()
        XCTAssertEqual(minimum.value as? String, "1회")

        // 반드시 has no 최소; back at 집중 the one set comes back.
        revealAbove(level)
        level.buttons["반드시"].tap()
        revealBelow(count)
        XCTAssertTrue(minimum.waitForNonExistence(timeout: 3), "최소 is for 집중 or 유지")
        revealAbove(level)
        level.buttons["집중"].tap()
        revealBelow(count)
        XCTAssertTrue(minimum.waitForExistence(timeout: 3))
        XCTAssertEqual(minimum.value as? String, "1회")
        app.buttons["routineEditor.save"].tap()
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 4))
        XCTAssertTrue(routineRow("운동").label.hasPrefix("운동, 집중,"), routineRow("운동").label)

        // 영어 공부 at 반드시: the row says it, in the group of 집중.
        routineRow("영어 공부").tap()
        XCTAssertTrue(level.waitForExistence(timeout: 3))
        level.buttons["반드시"].tap()
        app.buttons["routineEditor.save"].tap()
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 4))
        XCTAssertTrue(routineRow("영어 공부").label.hasPrefix("영어 공부, 반드시,"), routineRow("영어 공부").label)

        // 밴드 연습 belongs to 동아리, which is 보류: its row reads 쉼, and its 수준 is locked there.
        let band = routineRow("밴드 연습")
        XCTAssertTrue(band.waitForExistence(timeout: 3))
        XCTAssertTrue(band.label.hasPrefix("밴드 연습, 쉼,"), band.label)
        band.tap()
        XCTAssertTrue(app.navigationBars["루틴 편집"].waitForExistence(timeout: 3))
        let locked = control("routineEditor.level.locked")
        XCTAssertTrue(locked.waitForExistence(timeout: 3))
        XCTAssertEqual(locked.label, "수준")
        XCTAssertEqual(locked.value as? String, "쉼")
        XCTAssertFalse(level.exists, "No level can be picked while the project rests")
        let reason = app.staticTexts["프로젝트를 따라 쉬어요."]
        XCTAssertTrue(reason.exists)
        XCTAssertTrue(app.screenshot().isSecondaryText(in: reason.frame), "The footer is a caption in secondary")
        revealBelow(control("routineEditor.target"))
        XCTAssertFalse(control("routineEditor.minimumCount").exists, "…and no 최소")
        attachScreenshot(named: "routine-editor-project-rests")
        app.buttons["취소"].tap()
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 4))
    }

    /// Step 1 S12, over the weekly list's fixture: 한 회 steps a quarter hour, and a length stored off
    /// the quarter hours goes to the nearest one that way. 명상 of 20 minutes opens at 20, goes to 15
    /// down and to 30 up, and saves as it shows.
    func testRoutineLengthStepsByAQuarterHour() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += [
            "-weeklyListJourneyUITestFixture", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
        app.buttons["core.now.management"].tap()
        XCTAssertTrue(app.buttons["management.routines"].waitForExistence(timeout: 5))
        app.buttons["management.routines"].tap()
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 5))
        XCTAssertTrue(routineRow("명상").waitForExistence(timeout: 5))
        XCTAssertTrue(routineRow("명상").label.contains("한 회 20분"), routineRow("명상").label)

        tapClearOfTheBar(routineRow("명상"))
        XCTAssertTrue(app.navigationBars["루틴 편집"].waitForExistence(timeout: 3))
        let length = control("routineEditor.normal")
        revealBelow(length)
        XCTAssertEqual(length.label, "한 회 시간")
        XCTAssertEqual(length.value as? String, "20분", "A stored 20 opens as it is")
        stepLength(length, up: false)
        XCTAssertEqual(length.value as? String, "15분", "20 steps down to 15")
        app.buttons["취소"].tap()
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 4))

        tapClearOfTheBar(routineRow("명상"))
        XCTAssertTrue(app.navigationBars["루틴 편집"].waitForExistence(timeout: 3))
        revealBelow(length)
        XCTAssertEqual(length.value as? String, "20분", "취소 kept it")
        stepLength(length, up: true)
        XCTAssertEqual(length.value as? String, "30분", "20 steps up to 30")
        attachScreenshot(named: "routine-editor-length-steps-a-quarter-hour")
        app.buttons["routineEditor.save"].tap()
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 4))
        XCTAssertTrue(routineRow("명상").label.contains("한 회 30분"), routineRow("명상").label)
    }

    private func routineRow(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(title),")).firstMatch
    }

    private func control(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Drags the form up a little at a time until `element`, further down, can be tapped.
    private func revealBelow(_ element: XCUIElement) {
        for _ in 0..<6 where !(element.exists && element.isHittable) { drag(up: true) }
    }

    /// Drags the form down a little at a time until `element`, further up, can be tapped. It stops as
    /// soon as it can, so the sheet is not pulled down.
    private func revealAbove(_ element: XCUIElement) {
        for _ in 0..<6 where !(element.exists && element.isHittable) { drag(up: false) }
    }

    private func drag(up: Bool) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.7 : 0.5))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.5 : 0.7))
        from.press(forDuration: 0.05, thenDragTo: to)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    }

    private func addRoutine(_ title: String, pace: String) {
        app.buttons["routineList.add"].tap()
        XCTAssertTrue(app.navigationBars["루틴 추가"].waitForExistence(timeout: 3))
        fillTitle(title)
        dismissKeyboardIfPresent()
        app.segmentedControls["routineEditor.level"].buttons[pace].tap()
        selectPicker(identifier: "routineEditor.lifeArea", option: "건강")
        app.buttons["routineEditor.save"].tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 4))
    }

    private func completeSetupIfNeeded() {
        let completeSetup = app.buttons["setup.complete"]
        if completeSetup.waitForExistence(timeout: 3) {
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

    private func createHealthCategory() {
        let areaActions = app.buttons["건강 카테고리 작업"]
        scrollToExistence(areaActions)
        areaActions.tap()
        app.buttons["세부 카테고리 추가"].tap()
        XCTAssertTrue(app.navigationBars["세부 카테고리 추가"].waitForExistence(timeout: 3))
        app.textFields["categoryEditor.name"].tap()
        app.textFields["categoryEditor.name"].typeText("루틴 분류")
        app.buttons["categoryEditor.save"].tap()
        XCTAssertTrue(app.staticTexts["루틴 분류"].waitForExistence(timeout: 4))
    }

    private func openManagementItem(identifier: String) {
        let manageButton = app.buttons["lifeStructure.manage"]
        XCTAssertTrue(manageButton.waitForExistence(timeout: 3))
        manageButton.tap()

        let item = app.buttons[identifier]
        XCTAssertTrue(item.waitForExistence(timeout: 3))
        item.tap()
    }

    private func archivedButton(identifierPrefix: String) -> XCUIElement {
        app.buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", identifierPrefix))
            .firstMatch
    }

    private func fillTitle(_ value: String) {
        let field = app.textFields["routineEditor.title"]
        field.tap()
        field.typeText(value)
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

    /// Scrolls a row of the list clear of the bottom bar, where a tap would land on a tab, and taps it.
    private func tapClearOfTheBar(_ row: XCUIElement) {
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        for _ in 0..<6 where row.frame.maxY > app.frame.height - 110 { drag(up: true) }
        row.tap()
    }

    /// One step of 한 회's stepper: its second button is the +.
    private func stepLength(_ stepper: XCUIElement, up: Bool) {
        revealBelow(stepper)
        stepper.buttons.element(boundBy: up ? 1 : 0).tap()
    }

    private func archiveRoutine(named name: String) {
        let row = app.staticTexts[name]
        row.swipeLeft()
        app.buttons["보관"].tap()
        XCTAssertTrue(app.buttons["보관하기"].waitForExistence(timeout: 3))
        app.buttons["보관하기"].tap()
        XCTAssertTrue(app.staticTexts[name].waitForNonExistence(timeout: 3))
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

    private func scrollToExistence(_ element: XCUIElement) {
        var attempts = 0
        while !element.isHittable, attempts < 10 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(element.isHittable)
    }
}
