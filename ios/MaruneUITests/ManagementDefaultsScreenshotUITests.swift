import XCTest

/// 관리's defaults for 박건's review (step 1 S6): the routine list and editor at their levels, a routine
/// of a 보류 project, the project list, the project detail's 분류 menu, and the project editor, on the
/// app's own screens and store. Each capture is a kept attachment named for what it shows.
final class ManagementDefaultsScreenshotUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Over the weekly list's fixture (`WeeklyPlanListJourneyFixture`, Wednesday 2026-11-25 09:00): 운동
    /// to 집중 with 최소 1, 영어 공부 to 반드시, 독서 to 여유, then the list, and 밴드 연습, which belongs
    /// to 동아리 (보류).
    func testCaptureRoutineDefaults() {
        launch(["-weeklyListJourneyUITestFixture"])
        openManagement("management.routines", title: "루틴")
        let level = app.segmentedControls["routineEditor.level"]

        openRoutine("운동")
        tap(level.buttons["집중"])
        let minimum = element("routineEditor.minimumCount")
        revealBelow(minimum)
        minimum.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).tap()
        XCTAssertEqual(minimum.value as? String, "1회")
        captureEditor("02-routine-editor-focus-minimum", top: level, bottom: minimum)
        save()

        openRoutine("영어 공부")
        tap(level.buttons["반드시"])
        captureEditor("03-routine-editor-required", top: level, bottom: element("routineEditor.target"))
        save()

        openRoutine("독서")
        tap(level.buttons["여유"])
        save()
        capture("01-routine-list")

        openRoutine("밴드 연습")
        XCTAssertTrue(element("routineEditor.level.locked").waitForExistence(timeout: 3))
        capture("04-routine-editor-project-rests")
        tap(app.buttons["취소"])
    }

    /// Over `-projectListUITestFixture` (Saturday 2026-11-21 09:00): 인공지능종합설계 to 반드시 from its
    /// detail's open 분류 menu, its editor, and 포트폴리오 정리 to 여유, then the list.
    func testCaptureProjectDefaults() {
        launch(["-uiTestingInMemoryStore", "-projectListUITestFixture", "-AppleInterfaceStyle", "Dark"])
        openManagement("management.projects", title: "프로젝트")
        let classification = element("projectDetail.classification")

        openProject("인공지능종합설계")
        tap(classification)
        XCTAssertTrue(app.buttons["반드시"].waitForExistence(timeout: 3))
        capture("06-project-detail-classification-menu")
        tap(app.buttons["반드시"])
        XCTAssertEqual(classification.value as? String, "반드시")
        tap(app.buttons["projectDetail.actions"])
        tap(app.buttons["프로젝트 편집"])
        XCTAssertTrue(app.navigationBars["프로젝트 편집"].waitForExistence(timeout: 3))
        capture("07-project-editor-classification")
        tap(app.buttons["취소"])
        back(from: "인공지능종합설계")

        openProject("포트폴리오 정리")
        tap(classification)
        tap(app.buttons["여유"])
        XCTAssertEqual(classification.value as? String, "여유")
        back(from: "포트폴리오 정리")
        capture("05-project-list")
    }

    /// The routine editor at an accessibility text size: 수준 is a menu, and 주 N회 and 최소 are two
    /// rows, each with its −|+ at the trailing edge.
    func testCaptureRoutineEditorAtAnAccessibilityTextSize() {
        launch(["-weeklyListJourneyUITestFixture", "-UIPreferredContentSizeCategoryName",
                "UICTContentSizeCategoryAccessibilityL"])
        openManagement("management.routines", title: "루틴")
        openRoutine("운동")
        XCTAssertTrue(element("routineEditor.level").waitForExistence(timeout: 3))
        capture("08-accessibility-routine-editor-top")
        revealBelow(element("routineEditor.minimumCount"))
        // Both rows of 주간 목표 whole: the form ends there.
        drag(up: true)
        drag(up: true)
        capture("09-accessibility-routine-editor-counts")
    }

    // MARK: - Helpers

    private func launch(_ arguments: [String]) {
        app = XCUIApplication()
        app.launchArguments = arguments + ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        app.launch()
        XCTAssertTrue(app.buttons["core.now.management"].waitForExistence(timeout: 20))
    }

    private func openManagement(_ identifier: String, title: String) {
        tap(app.buttons["core.now.management"])
        tap(app.buttons[identifier])
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
    }

    private func openRoutine(_ title: String) {
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(title),")).firstMatch)
        XCTAssertTrue(app.navigationBars["루틴 편집"].waitForExistence(timeout: 5))
    }

    private func openProject(_ title: String) {
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch)
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
    }

    private func save() {
        tap(app.buttons["routineEditor.save"])
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 5))
    }

    private func back(from title: String) {
        tap(app.navigationBars[title].buttons["BackButton"])
        XCTAssertTrue(app.navigationBars["프로젝트"].waitForExistence(timeout: 5))
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func tap(_ target: XCUIElement) {
        XCTAssertTrue(target.waitForExistence(timeout: 10), "Missing \(target)")
        // A row under the bottom bar still reads as hittable, and a tap there lands on a tab (on the
        // SE, the routine list's lower rows), so it is scrolled clear of the bar first, toward wherever
        // it is: up from the lower half, down from the upper half.
        let bottom = app.frame.height - 110
        for _ in 0 ..< 8 {
            if target.isHittable, target.frame.maxY <= bottom { break }
            drag(up: target.frame.minY > app.frame.height / 2)
        }
        XCTAssertTrue(target.isHittable, "Not hittable \(target)")
        target.tap()
    }

    /// One capture of the editor when `top` and `bottom` fit on the screen together; otherwise the
    /// top first and then the part with `bottom`. Decided by frames: a control under the bar's glass
    /// still reads as hittable.
    private func captureEditor(_ name: String, top: XCUIElement, bottom: XCUIElement) {
        let barBottom = app.navigationBars["루틴 편집"].frame.maxY
        let screenBottom = app.frame.height - 16
        let topShows = { top.exists && top.frame.midY >= barBottom }
        let bottomShows = { bottom.exists && bottom.frame.maxY <= screenBottom }
        for _ in 0 ..< 6 where !bottomShows() { drag(up: true) }
        if topShows() {
            capture(name)
            return
        }
        for _ in 0 ..< 8 where !topShows() { drag(up: false) }
        capture("\(name)-top")
        for _ in 0 ..< 8 where !bottomShows() { drag(up: true) }
        capture("\(name)-counts")
    }

    /// Drags the form up a little at a time until `element`, further down, can be tapped.
    private func revealBelow(_ element: XCUIElement) {
        for _ in 0 ..< 6 where !(element.exists && element.isHittable) { drag(up: true) }
    }

    private func drag(up: Bool) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.7 : 0.5))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.5 : 0.7))
        from.press(forDuration: 0.05, thenDragTo: to)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "S6-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
