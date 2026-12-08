import XCTest

/// First Run without its goal step, for 박건's review (step 1 S7), over the in-memory First Run
/// fixture (`-phase8ca2FirstRunUITestFixture`): the routine chapter with 최소 on, the clock and length
/// wheels at 15-minute steps, the life structure's review with 이대로 저장, and Ready. Each capture is
/// a kept attachment named for what it shows.
@MainActor
final class FirstRunScreenshotUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// The routine chapter with 최소 횟수 정하기 on (운동, 주 4회, 최소 3회), then Ready.
    func testCaptureTheRoutineChapterAndReady() {
        launch("routine", showing: "firstRun.routine")
        let minimum = app.switches["최소 횟수 정하기"]
        XCTAssertTrue(minimum.waitForExistence(timeout: 5))
        XCTAssertEqual(minimum.value as? String, "1")
        // The switch and the menu under it, with the room the menu needs; where that takes a scroll,
        // the chapter's top, with the progress bar, first.
        if isOnScreen(minimum, keeping: 130) {
            capture("01-routine-chapter-minimum")
        } else {
            capture("01a-routine-chapter-top")
            reveal(minimum, keeping: 130)
            capture("01b-routine-chapter-minimum")
        }

        launch("ready", showing: "firstRun.ready")
        XCTAssertTrue(app.staticTexts["준비가 끝났어요."].exists)
        XCTAssertTrue(app.buttons["firstRun.ready.start"].exists)
        capture("05-ready")
    }

    /// A 생활 시간 range (저녁 18:30–20:00, 1시간 in it): its length wheel and its two clocks at
    /// quarter hours; then 수업's travel, 40 minutes, kept as one more choice; then the life
    /// structure's review down to 이대로 저장.
    func testCaptureTheWheelsAndTheReview() {
        launch("dailyLifeEditor", showing: "firstRun.dailyPatternEditor")
        let end = element("firstRun.clock.범위 끝")
        XCTAssertTrue(end.waitForExistence(timeout: 5))
        reveal(end, keeping: 24)
        XCTAssertEqual(element("firstRun.duration.그 안에서 필요한 시간").value as? String, "1시간")
        XCTAssertEqual(end.value as? String, "20:00")
        capture("02-wheels-quarter-hours")

        launch("fixedTravelEditor", showing: "firstRun.fixedCommitmentEditor")
        let travel = element("firstRun.dayPattern.row.0.travelBefore")
        XCTAssertTrue(travel.waitForExistence(timeout: 5))
        XCTAssertEqual(travel.value as? String, "40분")
        reveal(travel, keeping: 24)
        capture("03-wheel-keeps-40-minutes")

        launch("lifeStructureReview", showing: "firstRun.lifeStructureReview")
        let save = app.buttons["firstRun.lifeStructure.confirm"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        let header = app.staticTexts["내 삶"].firstMatch
        if isOnScreen(save, keeping: 24), isOnScreen(header, keeping: 0) {
            capture("04-life-structure-review")
        } else {
            capture("04a-life-structure-review-top")
            reveal(save, keeping: 24)
            capture("04b-life-structure-review-save")
        }
    }

    // MARK: - Helpers

    private func launch(_ screen: String, showing identifier: String) {
        app?.terminate()
        app = XCUIApplication()
        app.launchArguments = [
            "-phase8ca2FirstRunUITestFixture", "-phase8ca2Screen", screen,
            "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()
        XCTAssertTrue(element(identifier).waitForExistence(timeout: 15), "Missing \(identifier)")
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Whether `target` shows whole, with `margin` points under it still on the screen.
    private func isOnScreen(_ target: XCUIElement, keeping margin: CGFloat) -> Bool {
        target.exists && target.frame.minY >= 0 && target.frame.maxY <= app.frame.height - margin
    }

    /// Drags the screen up a little at a time until `target` shows whole with `margin` points under it.
    private func reveal(_ target: XCUIElement, keeping margin: CGFloat) {
        for _ in 0 ..< 10 where !isOnScreen(target, keeping: margin) {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
            from.press(forDuration: 0.05, thenDragTo: to)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
        XCTAssertTrue(isOnScreen(target, keeping: margin), "Not on screen: \(target)")
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "S7-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
