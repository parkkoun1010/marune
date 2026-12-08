import XCTest

@MainActor
final class Phase7GVisualSmokeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testCaptureTwentyFourClosureStates() {
        launch()
        capture("01-command-idle")
        launch()
        capture("02-persisted-weekly-direction-relaunch")

        // Step 1 S5: Iru's text fills the weekly list, where it opened a preview, and the list
        // takes no project hours, so the text names a level.
        let input = element("phase6h.iru.input")
        reveal("phase6h.iru.input")
        input.tap()
        input.typeText("취업 준비 이번 주 집중")
        tap("phase6h.iru.submit")
        reveal("weeklyList.thisWeekOnly.project.00000000-0000-0000-0000-000000006801")
        capture("03-iru-fills-the-list")

        launch()
        tap("phase6h.plan")
        reveal("phase6h.proposal.review")
        capture("04-proposal-review")
        reveal("phase6h.overlay.list")
        capture("05-draft-added")
        capture("06-draft-moved-from")
        capture("07-draft-moved-to")

        launch("-phase6hResolution")
        tap("phase6h.plan")
        reveal("phase6h.resolution")
        capture("08-resolution")

        launch("-phase6hAmbiguity")
        tap("phase6h.plan")
        reveal("phase6h.tradeoff")
        capture("09-tradeoff-other-plans")

        launch("-phase7eSuggested")
        reveal("phase7e.adaptive-suggestion-card")
        capture("10-suggested-feedback")
        launch("-phase7eRequired")
        reveal("phase7e.adaptive-replan-required-card")
        capture("11-replan-required")
        launch("-phase7eClarification")
        reveal("phase7e.execution-clarification-card")
        capture("12-execution-clarification")
        tap("phase7e.execution-outcome-completed")
        reveal("phase7e.execution-duration-card")
        capture("13-duration-input")
        launch("-phase7eConflict")
        reveal("phase7e.execution-clarification-card")
        capture("14-conflicting-evidence-correction")
        launch("-phase7eDeferred")
        reveal("phase7e.adaptive-feedback-deferred")
        capture("15-ongoing-deferred")
        launch("-phase7eSuggested")
        tap("phase7e.adaptive-plan-open")
        reveal("phase6h.proposal.review")
        capture("16-adaptive-proposal-review")
        launch("-phase6hStale")
        tap("phase6h.plan")
        reveal("phase6h.proposal.review")
        tap("phase6h.proposal.approve")
        reveal("phase6h.stale")
        capture("17-stale-recovery")

        launch()
        openReview()
        capture("18-last-week-review")
        reveal("review-unknown-outcome")
        capture("20-unknown-conflicting-review")
        tap("review-period-current-week", preferDown: true)
        reveal("review-execution-ongoing")
        capture("19-current-week-review")

        launch()
        openReview()
        reveal("review-calibration-suggestion")
        capture("21-calibration-suggestion")
        tap("review-calibration-apply")
        reveal("review-calibration-fact")
        capture("22-calibration-apply")
        if app.navigationBars.buttons.firstMatch.exists {
            app.navigationBars.buttons.firstMatch.tap()
        }
        reveal("phase6h.command")
        capture("24-fresh-planning-after-calibration")

        launch("-phase7fCalibrationStale")
        openReview()
        tap("review-calibration-apply")
        reveal("review-calibration-stale")
        capture("23-calibration-stale")
    }

    private func launch(_ scenario: String? = nil) {
        app?.terminate()
        app = XCUIApplication()
        app.launchArguments = [
            "-phase6hPlanningUITestFixture",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-phase7eVisualSmoke", "phase7g.visual-smoke",
        ]
        if let scenario { app.launchArguments.append(scenario) }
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

    private func reveal(_ identifier: String, preferDown: Bool = false) {
        let target = element(identifier)
        for _ in 0 ..< 10 where !isVisible(target) { swipe(down: preferDown) }
        for _ in 0 ..< 10 where !isVisible(target) { swipe(down: !preferDown) }
        XCTAssertTrue(target.waitForExistence(timeout: 5), "Missing \(identifier)")
        XCTAssertTrue(isVisible(target), "Not visible \(identifier)")
    }

    private func tap(_ identifier: String, preferDown: Bool = false) {
        reveal(identifier, preferDown: preferDown)
        let target = element(identifier)
        for _ in 0 ..< 10 where !target.isHittable { swipe(down: preferDown) }
        for _ in 0 ..< 10 where !target.isHittable { swipe(down: !preferDown) }
        XCTAssertTrue(target.isHittable, "Not hittable \(identifier)")
        target.tap()
    }

    private func isVisible(_ element: XCUIElement) -> Bool {
        element.exists && !element.frame.isEmpty && element.frame.intersects(app.frame)
    }

    private func swipe(down: Bool) {
        if down { app.swipeDown() }
        else { app.swipeUp() }
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Phase7G-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
