import XCTest

@MainActor
final class LifeStructureFlowUITests: XCTestCase {
    private var app: XCUIApplication!

    func testLifeStructureSetupAndManagementFlow() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments.append("-uiTestingInMemoryStore")
        app.launch()
        openManagementFromToday()

        let completeSetup = app.buttons["setup.complete"]
        XCTAssertTrue(completeSetup.waitForExistence(timeout: 5))
        attachScreenshot(named: "01-initial-setup")
        XCTAssertLessThanOrEqual(
            completeSetup.frame.maxY, bottomBarTop(),
            "the setup button ends at \(completeSetup.frame.maxY), under the bottom bar that starts at \(bottomBarTop())"
        )

        completeSetup.tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))
        attachScreenshot(named: "02-active-life-structure")

        app.buttons["lifeStructure.add"].tap()
        app.buttons["카테고리 추가"].tap()
        XCTAssertTrue(app.navigationBars["카테고리 추가"].waitForExistence(timeout: 3))
        app.textFields["lifeAreaEditor.name"].tap()
        app.textFields["lifeAreaEditor.name"].typeText("테스트 영역")
        // The icon is a tile before the name, and a tap on it opens the picker (2026-11-21).
        XCTAssertFalse(app.textFields["lifeAreaEditor.symbol"].exists, "The editor still has a field for a symbol name")
        pickIcon("sparkles", screenshotOfPicker: "03a-life-area-create-icon-picker")
        attachScreenshot(named: "03-life-area-create")
        app.buttons["lifeAreaEditor.save"].tap()
        scrollToExistence(app.staticTexts["테스트 영역"])
        XCTAssertTrue(
            app.descendants(matching: .any)["lifeArea.icon.sparkles"].firstMatch.waitForExistence(timeout: 3),
            "The new 카테고리's header does not show the icon that was picked"
        )

        openAreaActions(named: "테스트 영역", expecting: "카테고리 편집")
        app.buttons["카테고리 편집"].tap()
        XCTAssertTrue(app.navigationBars["카테고리 편집"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons["lifeAreaEditor.icon"].value as? String, "반짝임")
        pickIcon("star.fill")
        XCTAssertEqual(app.buttons["lifeAreaEditor.icon"].value as? String, "별")
        attachScreenshot(named: "04-life-area-editor")
        app.buttons["lifeAreaEditor.save"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["lifeArea.icon.star.fill"].firstMatch.waitForExistence(timeout: 3),
            "The edited 카테고리's header does not show the icon that was picked"
        )
        XCTAssertFalse(app.descendants(matching: .any)["lifeArea.icon.sparkles"].firstMatch.exists)

        openAreaActions(named: "테스트 영역", expecting: "세부 카테고리 추가")
        app.buttons["세부 카테고리 추가"].tap()
        XCTAssertTrue(app.navigationBars["세부 카테고리 추가"].waitForExistence(timeout: 3))
        // Its footer is a caption in `secondary`, not the text color at the body size.
        let footer = app.staticTexts["연결된 프로젝트, 할 일, 루틴의 카테고리와 맞지 않으면 다른 카테고리로 옮길 수 없어요."]
        XCTAssertTrue(footer.exists)
        XCTAssertTrue(app.screenshot().isSecondaryText(in: footer.frame), "The footer is a caption in secondary")
        attachScreenshot(named: "05a-category-editor-footer")
        app.textFields["categoryEditor.name"].tap()
        app.textFields["categoryEditor.name"].typeText("테스트 분류")
        attachScreenshot(named: "05-category-create")
        app.buttons["categoryEditor.save"].tap()
        scrollToExistence(app.buttons["테스트 분류 세부 카테고리 편집"])

        app.buttons["테스트 분류 세부 카테고리 편집"].tap()
        XCTAssertTrue(app.navigationBars["세부 카테고리 편집"].waitForExistence(timeout: 3))
        app.textFields["categoryEditor.name"].tap()
        clear(app.textFields["categoryEditor.name"])
        app.textFields["categoryEditor.name"].typeText("수정 분류")
        attachScreenshot(named: "06-category-editor")
        app.buttons["categoryEditor.save"].tap()
        scrollToExistence(app.buttons["수정 분류 세부 카테고리 편집"])

        app.buttons["lifeStructure.reorder"].tap()
        XCTAssertTrue(app.navigationBars["순서 변경"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["테스트 영역"].exists)
        XCTAssertTrue(app.staticTexts["수정 분류"].exists)
        attachScreenshot(named: "07-reorder")
        app.buttons["완료"].tap()

        let categoryButton = app.buttons["수정 분류 세부 카테고리 편집"]
        scrollToExistence(categoryButton)
        categoryButton.press(forDuration: 1)
        XCTAssertTrue(app.buttons["보관"].waitForExistence(timeout: 3))
        app.buttons["보관"].tap()
        XCTAssertTrue(app.buttons["보관하기"].waitForExistence(timeout: 2))
        app.buttons["보관하기"].tap()

        openManagementItem(identifier: "lifeStructure.archive")
        XCTAssertTrue(app.navigationBars["보관함"].waitForExistence(timeout: 3))
        let restoreCategory = archivedButton(identifierPrefix: "archivedCategory.restore.")
        XCTAssertTrue(restoreCategory.waitForExistence(timeout: 3))
        attachScreenshot(named: "08-archive")
        restoreCategory.tap()
        XCTAssertTrue(restoreCategory.waitForNonExistence(timeout: 3))
        app.navigationBars["보관함"].buttons.firstMatch.tap()

        scrollToExistence(categoryButton)
        categoryButton.press(forDuration: 1)
        XCTAssertTrue(app.buttons["보관"].waitForExistence(timeout: 3))
        app.buttons["보관"].tap()
        XCTAssertTrue(app.buttons["보관하기"].waitForExistence(timeout: 2))
        app.buttons["보관하기"].tap()

        openAreaActions(named: "테스트 영역", expecting: "보관")
        app.buttons["보관"].tap()
        XCTAssertTrue(app.buttons["보관하기"].waitForExistence(timeout: 2))
        app.buttons["보관하기"].tap()
        openManagementItem(identifier: "lifeStructure.archive")
        let restoreArea = archivedButton(identifierPrefix: "archivedLifeArea.restore.")
        XCTAssertTrue(restoreArea.waitForExistence(timeout: 3))
        restoreArea.tap()
        XCTAssertTrue(restoreArea.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["수정 분류"].exists)
        app.navigationBars["보관함"].buttons.firstMatch.tap()
        reloadLifeStructureFromManagement()

        openAreaActions(named: "테스트 영역", expecting: "보관")
        app.buttons["보관"].tap()
        XCTAssertTrue(app.buttons["보관하기"].waitForExistence(timeout: 2))
        app.buttons["보관하기"].tap()
        openManagementItem(identifier: "lifeStructure.archive")
        let deleteArea = archivedButton(identifierPrefix: "archivedLifeArea.delete.")
        XCTAssertTrue(deleteArea.waitForExistence(timeout: 3))

        deleteArea.tap()
        XCTAssertTrue(app.navigationBars["삭제 전 확인"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["해제되는 세부 카테고리 연결"].exists)
        XCTAssertTrue(app.staticTexts["수정 분류"].exists)
        attachScreenshot(named: "09-permanent-delete-confirmation")
        app.buttons["lifeAreaDeletion.confirm"].tap()
        XCTAssertTrue(deleteArea.waitForNonExistence(timeout: 3))

        let deleteCategory = archivedButton(identifierPrefix: "archivedCategory.delete.")
        XCTAssertTrue(deleteCategory.waitForExistence(timeout: 3))
        deleteCategory.tap()
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 2))
        app.sheets.firstMatch.buttons["영구 삭제"].tap()
        XCTAssertTrue(deleteCategory.waitForNonExistence(timeout: 3))
    }

    /// 2026-11-21: in the first setup each draft has the icon tile in place of a field for a symbol name,
    /// and the tile has the color the 카테고리 will get once the setup is saved: blue, orange, and green
    /// for the first three. Leaving the second out gives the third its orange and the second the gray of
    /// no color, and putting it back restores both. The default drafts store outline icons, so the
    /// sheet marks the filled twin of the first draft's, with no 지금 아이콘; a pick from it reaches the
    /// 카테고리 that the setup makes, and the drafts that were not picked for keep their stored names.
    func testTheFirstSetupGivesEachDraftItsColorAndLetsAnIconBePicked() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments.append("-uiTestingInMemoryStore")
        app.launch()
        openManagementFromToday()
        let completeSetup = app.buttons["setup.complete"]
        XCTAssertTrue(completeSetup.waitForExistence(timeout: 5))
        XCTAssertFalse(app.textFields["아이콘 이름"].exists, "The setup still has a field for a symbol name")

        // The first three default drafts: 창작, 커리어·학업, and 건강, with the outline icons they store.
        let tiles = ["0001", "0002", "0003"].map {
            app.buttons["setup.area.6EB7FC4B-EA33-45B8-9C84-86F0F00A\($0).icon"]
        }
        for tile in tiles { XCTAssertTrue(tile.waitForExistence(timeout: 3), "\(tile)") }
        XCTAssertEqual(tiles.map { $0.value as? String }, ["팔레트", "학사모", "하트"])
        sleep(1)
        XCTAssertTrue(tiles[0].hasTileFill(overMidnight(CategoryColors.blue)), "The first tile is \(tiles[0].tileFill)")
        XCTAssertTrue(tiles[1].hasTileFill(overMidnight(CategoryColors.orange)), "The second tile is \(tiles[1].tileFill)")
        XCTAssertTrue(tiles[2].hasTileFill(overMidnight(CategoryColors.green)), "The third tile is \(tiles[2].tileFill)")
        attachScreenshot(named: "setup-01-tiles-in-the-color-each-draft-will-get")

        // Leave the second draft out: the third takes the second's place in the order of colors, and
        // the second has none. Its row is dimmed, so its gray is read as a gray and not as a preset.
        // The element of the toggle spans the name too, so the tap goes to its right end, where the switch is.
        let careerSwitch = app.switches["커리어·학업, 포함"]
        XCTAssertTrue(careerSwitch.waitForExistence(timeout: 3))
        careerSwitch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        sleep(1)
        XCTAssertTrue(tiles[2].hasTileFill(overMidnight(CategoryColors.orange)), "The third tile is \(tiles[2].tileFill)")
        let leftOut = tiles[1].tileFill
        XCTAssertLessThan(abs(leftOut.red - leftOut.green), 10, "The tile of a draft that is left out is \(leftOut)")
        XCTAssertTrue(leftOut.blue > leftOut.red && leftOut.blue - leftOut.red < 40, "The tile of a draft that is left out is \(leftOut)")
        attachScreenshot(named: "setup-02-second-draft-left-out")
        careerSwitch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        sleep(1)
        XCTAssertTrue(tiles[1].hasTileFill(overMidnight(CategoryColors.orange)), "The second tile is \(tiles[1].tileFill)")
        XCTAssertTrue(tiles[2].hasTileFill(overMidnight(CategoryColors.green)), "The third tile is \(tiles[2].tileFill)")

        // The sheet from the first draft: paintpalette is in the catalog as paintpalette.fill, which is
        // marked on the draft's blue, with no 지금 아이콘 and no second palette.
        tiles[0].tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["지금 아이콘"].exists)
        XCTAssertFalse(app.buttons["lifeAreaIcon.paintpalette"].exists, "The sheet shows the palette twice")
        let marked = app.buttons["lifeAreaIcon.paintpalette.fill"]
        XCTAssertTrue(marked.isSelected)
        XCTAssertEqual(marked.label, "팔레트")
        sleep(1)
        XCTAssertGreaterThan(
            XCUIScreen.main.screenshot().pixelCount(near: overMidnight(CategoryColors.blue), in: marked.frame), 3000,
            "The marked icon is not on the draft's color"
        )
        attachScreenshot(named: "setup-03-icon-picker-from-a-default-draft")
        let guitar = app.buttons["lifeAreaIcon.guitars.fill"]
        var swipes = 0
        while !guitar.isHittable, swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        guitar.tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForNonExistence(timeout: 3))
        XCTAssertEqual(tiles[0].value as? String, "기타")
        attachScreenshot(named: "setup-04-icon-picked")

        // The list ends with its last draft and has no explanation under it (2026-11-23).
        for _ in 0..<4 { app.swipeUp() }
        XCTAssertFalse(
            app.staticTexts["편집을 눌러 순서를 바꿀 수 있어요. 선택한 카테고리만 저장돼요."].exists,
            "The setup list still has its footer"
        )
        attachScreenshot(named: "setup-04b-end-of-the-list-without-footer")

        // Saved: the first 카테고리 has the picked icon, and a draft that was not picked for keeps the
        // outline icon it stored.
        completeSetup.tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["lifeArea.icon.guitars.fill"].firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["lifeArea.icon.paintpalette"].firstMatch.exists)
        scrollToExistence(app.staticTexts["커리어·학업"])
        XCTAssertTrue(app.descendants(matching: .any)["lifeArea.icon.graduationcap"].firstMatch.exists)
        attachScreenshot(named: "setup-05-categories-after-setup")
    }

    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// In the 카테고리 editor: opens the icon picker from the tile, scrolls to the icon, and taps it.
    /// The sheet closes on the tap, and the editor shows the icon.
    private func pickIcon(_ symbolName: String, screenshotOfPicker: String? = nil) {
        let tile = app.buttons["lifeAreaEditor.icon"]
        XCTAssertTrue(tile.waitForExistence(timeout: 3))
        tile.tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForExistence(timeout: 3))
        if let screenshotOfPicker {
            attachScreenshot(named: screenshotOfPicker)
        }
        let cell = app.buttons["lifeAreaIcon.\(symbolName)"]
        var swipes = 0
        while !cell.isHittable, swipes < 8 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(cell.isHittable, "The picker has no \(symbolName) to tap")
        cell.tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForNonExistence(timeout: 3), "The picker did not close")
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

    /// The top of the bottom bar: the highest of its three tabs.
    private func bottomBarTop() -> CGFloat {
        ["core.tab.now", "core.tab.plan", "core.tab.reflect"]
            .map { app.buttons[$0] }.filter(\.exists).map(\.frame.minY).min() ?? app.frame.maxY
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

    private func openAreaActions(named name: String, expecting action: String) {
        let menu = app.buttons["\(name) 카테고리 작업"].firstMatch
        scrollToExistence(menu)
        menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons[action].waitForExistence(timeout: 3))
    }

    private func reloadLifeStructureFromManagement() {
        app.navigationBars["카테고리"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 3))
        app.buttons["management.lifeStructure"].tap()
        XCTAssertTrue(app.navigationBars["카테고리"].waitForExistence(timeout: 3))
    }

    private func clear(_ field: XCUIElement) {
        field.press(forDuration: 1)
        if app.menuItems["전체 선택"].waitForExistence(timeout: 1) {
            app.menuItems["전체 선택"].tap()
            field.typeText(XCUIKeyboardKey.delete.rawValue)
        } else {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 24))
        }
    }

    private func scrollToExistence(_ element: XCUIElement) {
        var attempts = 0
        while !element.isHittable, attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(element.isHittable)
    }
}
