import XCTest

@MainActor
final class Phase7FVisualSmokeUITests: XCTestCase {
    private enum ScrollDirection {
        case up
        case down
    }

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testCaptureFourteenReviewAndCalibrationStates() {
        launch()
        reveal("review-command-entry")
        capture("01-command-review-entry")
        openReview()
        capture("02-last-completed-week")
        reveal("review-commitment-summary")
        capture("03-duration-summary")
        app.swipeUp()
        capture("04-occurrence-summary")
        reveal("review-unknown-outcome")
        capture("05-unknown-outcome")
        capture("06-conflicting-evidence")

        tap("review-period-current-week", scroll: .down)
        reveal("review-execution-ongoing")
        capture("07-current-week-ongoing")
        reveal("review-unlinked-execution")
        capture("08-unlinked-execution")
        capture("09-underestimate-suggestion")

        launch("-phase7fCalibrationOverestimate")
        openReview()
        reveal("review-calibration-suggestion")
        capture("10-overestimate-suggestion")

        launch("-phase7fCalibrationInconsistent")
        openReview()
        reveal("review-calibration-fact")
        capture("11-inconsistent-no-suggestion")

        launch()
        openReview()
        tap("review-calibration-apply")
        reveal("review-calibration-fact")
        capture("12-calibration-success")

        launch("-phase7fCalibrationStale")
        openReview()
        tap("review-calibration-apply")
        reveal("review-calibration-stale")
        capture("13-calibration-stale")

        launch()
        openReview()
        tap("review-execution-correction")
        reveal("phase6h.command")
        capture("14-execution-correction-refresh")
    }

    private func launch(_ extraArgument: String? = nil) {
        app?.terminate()
        app = XCUIApplication()
        app.launchArguments = [
            "-phase6hPlanningUITestFixture",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
        ]
        if let extraArgument { app.launchArguments.append(extraArgument) }
        app.launch()
        XCTAssertTrue(element("phase6h.command").waitForExistence(timeout: 8))
    }

    private func openReview() {
        reveal("review-command-entry")
        tap("review-command-open")
        XCTAssertTrue(element("review-period-last-week").waitForExistence(timeout: 5))
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func reveal(_ identifier: String, scroll: ScrollDirection = .up) {
        let target = element(identifier)
        for _ in 0..<8 where !isVisible(target) { swipe(scroll) }
        let opposite: ScrollDirection = scroll == .up ? .down : .up
        for _ in 0..<8 where !isVisible(target) { swipe(opposite) }
        XCTAssertTrue(target.waitForExistence(timeout: 5), "Missing \(identifier)")
        XCTAssertTrue(isVisible(target), "Not visible \(identifier)")
    }

    private func tap(_ identifier: String, scroll: ScrollDirection = .up) {
        let target = app.buttons[identifier].firstMatch
        for _ in 0..<8 where !isVisible(target) { swipe(scroll) }
        let opposite: ScrollDirection = scroll == .up ? .down : .up
        for _ in 0..<8 where !isVisible(target) { swipe(opposite) }
        XCTAssertTrue(target.waitForExistence(timeout: 5), "Missing \(identifier)")
        XCTAssertTrue(target.isHittable, "Not hittable \(identifier)")
        target.tap()
    }

    private func isVisible(_ element: XCUIElement) -> Bool {
        element.exists && !element.frame.isEmpty && element.frame.intersects(app.frame)
    }

    private func swipe(_ direction: ScrollDirection) {
        switch direction {
        case .up:
            app.swipeUp()
        case .down:
            app.swipeDown()
        }
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Phase7F-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
