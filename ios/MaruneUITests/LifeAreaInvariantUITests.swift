import XCTest

@MainActor
final class LifeAreaInvariantUITests: XCTestCase {
    private var app: XCUIApplication {
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launchArguments += [
            "-uiTestingInMemoryStore",
            "-lifeAreaInvariantUITestFixture"
        ]
        return app
    }

    func testResolutionSeparatesActiveAndArchivedAndResolvesBoth() {
        let app = app
        app.launchArguments.append("-lifeAreaInvariantResolutionFixture")
        app.launch()

        XCTAssertTrue(app.staticTexts["현재 사용 중"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["보관한 항목"].exists)
        XCTAssertTrue(app.staticTexts["활성 목표"].exists)
        XCTAssertTrue(app.staticTexts["활성 루틴"].exists)
        XCTAssertTrue(app.staticTexts["보관 목표"].exists)
        XCTAssertTrue(app.staticTexts["보관 루틴"].exists)
        attachScreenshot(named: "01-unresolved-active-and-archived", app: app)

        let areaMenus = app.buttons.matching(identifier: "requiredLifeAreaPicker")
        XCTAssertEqual(areaMenus.count, 4)
        for index in 0..<areaMenus.count {
            areaMenus.element(boundBy: index).tap()
            app.collectionViews.buttons[
                index.isMultiple(of: 2) ? "일·커리어" : "건강"
            ].tap()
        }

        let confirm = app.buttons["lifeAreaResolution.confirm"]
        XCTAssertTrue(confirm.isEnabled)
        confirm.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["lifeAreaResolution.resolved"]
                .waitForExistence(timeout: 5)
        )
        attachScreenshot(named: "02-resolved-state", app: app)
    }

    func testProjectRequiresAreaAndInlineCreationPreservesDraft() {
        let app = app
        app.launchArguments.append("-lifeAreaInvariantProjectEditorFixture")
        app.launch()

        let title = app.textFields["projectEditor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("새 목표")
        XCTAssertFalse(app.buttons["projectEditor.save"].isEnabled)
        attachScreenshot(named: "03-project-required-area", app: app)

        app.buttons["projectEditor.lifeArea.create"].tap()
        XCTAssertTrue(app.navigationBars["새 카테고리"].waitForExistence(timeout: 3))
        app.textFields["newLifeArea.name"].tap()
        app.textFields["newLifeArea.name"].typeText("창작")
        // 2026-11-21: the icon is a tile before the name, and a tap on it opens the picker. The two
        // 카테고리 of this fixture have no color, so the new one gets the first preset, blue.
        XCTAssertFalse(app.textFields["newLifeArea.symbol"].exists, "The sheet still has a field for a symbol name")
        let tile = app.buttons["newLifeArea.icon"]
        XCTAssertTrue(tile.waitForExistence(timeout: 3))
        XCTAssertEqual(tile.value as? String, "", "No icon yet: circle is not in the catalog")
        sleep(1)
        XCTAssertTrue(tile.hasTileFill(overMidnight(CategoryColors.blue)), "The tile is \(tile.tileFill)")
        tile.tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["지금 아이콘"].exists)
        attachScreenshot(named: "04a-inline-area-icon-picker", app: app)
        app.buttons["lifeAreaIcon.book.closed.fill"].tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForNonExistence(timeout: 3))
        XCTAssertEqual(tile.value as? String, "책")
        attachScreenshot(named: "04-inline-area-creation", app: app)
        app.buttons["newLifeArea.confirm"].tap()

        XCTAssertTrue(app.buttons["projectEditor.save"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["projectEditor.save"].isEnabled)
        XCTAssertEqual(title.value as? String, "새 목표")
    }

    func testRoutineRequiresArea() {
        let app = app
        app.launchArguments.append("-lifeAreaInvariantRoutineEditorFixture")
        app.launch()

        let title = app.textFields["routineEditor.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("새 루틴")
        XCTAssertFalse(app.buttons["routineEditor.save"].isEnabled)
        XCTAssertTrue(app.buttons["routineEditor.lifeArea"].exists)
        attachScreenshot(named: "05-routine-required-area", app: app)

        // 2026-11-21: the routine editor's new-카테고리 sheet has the icon tile too, in the color the
        // new 카테고리 will get: this fixture's two have none, so the first preset, blue.
        app.buttons["routineEditor.lifeArea.create"].tap()
        XCTAssertTrue(app.navigationBars["새 카테고리"].waitForExistence(timeout: 3))
        let tile = app.buttons["newLifeArea.icon"]
        XCTAssertTrue(tile.waitForExistence(timeout: 3))
        XCTAssertFalse(app.textFields["newLifeArea.symbol"].exists)
        sleep(1)
        XCTAssertTrue(tile.hasTileFill(overMidnight(CategoryColors.blue)), "The tile is \(tile.tileFill)")
        // Its footer is a caption in `secondary`, not the text color at the body size.
        let footer = app.staticTexts["아이콘을 누르면 고를 수 있어요."]
        XCTAssertTrue(footer.exists)
        XCTAssertTrue(app.screenshot().isSecondaryText(in: footer.frame), "The footer is a caption in secondary")
        attachScreenshot(named: "05a-routine-new-area-sheet", app: app)
        app.navigationBars["새 카테고리"].buttons["취소"].tap()
        XCTAssertTrue(app.navigationBars["새 카테고리"].waitForNonExistence(timeout: 3))
    }

    /// 2026-11-21: the new-카테고리 sheet that 카테고리 연결 점검 opens has the icon tile, in the gray of no
    /// color, since this screen cannot say which color the new 카테고리 will get. A picked icon fills the tile.
    func testNewCategorySheetFromTheResolutionScreenHasNoColorAndTakesAnIcon() {
        let app = app
        app.launchArguments.append("-lifeAreaInvariantResolutionFixture")
        app.launch()

        let create = app.buttons["requiredLifeAreaPicker.create"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 5))
        create.tap()
        XCTAssertTrue(app.navigationBars["새 카테고리"].waitForExistence(timeout: 3))
        app.textFields["newLifeArea.name"].tap()
        app.textFields["newLifeArea.name"].typeText("연구")
        let tile = app.buttons["newLifeArea.icon"]
        XCTAssertTrue(tile.waitForExistence(timeout: 3))
        XCTAssertFalse(app.textFields["newLifeArea.symbol"].exists)
        sleep(1)
        XCTAssertTrue(tile.hasTileFill(overMidnight(CategoryColors.noColor)), "The tile is \(tile.tileFill)")
        attachScreenshot(named: "08-resolution-new-area-sheet", app: app)
        tile.tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForExistence(timeout: 3))
        app.buttons["lifeAreaIcon.lightbulb.fill"].tap()
        XCTAssertTrue(app.navigationBars["아이콘"].waitForNonExistence(timeout: 3))
        XCTAssertEqual(tile.value as? String, "전구")
        XCTAssertTrue(tile.hasTileFill(overMidnight(CategoryColors.noColor)), "The tile is \(tile.tileFill)")
        app.buttons["newLifeArea.confirm"].tap()
        XCTAssertTrue(app.navigationBars["새 카테고리"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(
            app.buttons.matching(identifier: "requiredLifeAreaPicker").firstMatch.label.contains("연구"),
            "The new 카테고리 is not selected for the item"
        )
    }

    func testDeletionReviewShowsReassignmentAndCategoryDetachImpact() {
        let app = app
        app.launchArguments.append("-lifeAreaInvariantDeletionFixture")
        app.launch()

        XCTAssertTrue(app.navigationBars["삭제 전 확인"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["다른 카테고리로 옮길 항목"].exists)
        XCTAssertTrue(app.staticTexts["해제되는 세부 카테고리 연결"].exists)
        XCTAssertTrue(app.staticTexts["학교 분류"].exists)
        XCTAssertTrue(app.staticTexts["이 세부 카테고리를 쓰던 루틴 1개에서도 세부 카테고리 연결이 해제돼요."].exists)
        XCTAssertTrue(app.staticTexts["일정 1개의 카테고리 연결 해제"].exists)
        attachScreenshot(named: "06-delete-dependency-impact", app: app)

        app.buttons["lifeAreaDeletion.targetPicker"].tap()
        app.buttons["건강"].tap()
        XCTAssertTrue(app.buttons["lifeAreaDeletion.confirm"].isEnabled)
        attachScreenshot(named: "07-reassign-delete-review", app: app)

        // The warning under the button is the one footer this flow keeps: nothing else in it says the
        // deletion cannot be undone. It is a caption in `secondary`, as every footer is (2026-11-23).
        let warning = app.staticTexts["카테고리 삭제는 되돌릴 수 없어요. 위의 이동과 연결 해제도 함께 적용돼요."]
        for _ in 0..<6 where !warning.exists || !warning.isHittable { app.swipeUp() }
        XCTAssertTrue(warning.exists, "The review has lost its warning that the deletion cannot be undone")
        XCTAssertTrue(app.screenshot().isSecondaryText(in: warning.frame), "The warning is a caption in secondary")
        attachScreenshot(named: "08-delete-review-warning-footer", app: app)
    }

    private func attachScreenshot(named name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
