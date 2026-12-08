import XCTest

final class Phase7EVisualSmokeUITests: XCTestCase {
    private let deviceID = "phase7e.visual-smoke"
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    func testCaptureTenSemanticStates() {
        launch("-phase7eNoMaterial")
        capture("01-quiet-command")

        launch("-phase7eSuggested")
        reveal("phase7e.adaptive-suggestion-card")
        capture("02-suggested-card")

        launch("-phase7eRequired")
        reveal("phase7e.adaptive-replan-required-card")
        capture("03-replan-required-card")

        launch("-phase7eClarification")
        reveal("phase7e.execution-clarification-card")
        capture("04-execution-clarification")
        tap("phase7e.execution-outcome-completed")
        reveal("phase7e.execution-duration-card")
        capture("05-duration-input")

        launch("-phase7eConflict")
        reveal("phase7e.execution-clarification-card")
        capture("06-conflict-correction")

        launch("-phase7eDeferred")
        reveal("phase7e.adaptive-feedback-deferred")
        capture("07-ongoing-deferred")

        launch("-phase7eSuggested")
        tap("phase7e.adaptive-plan-open")
        reveal("phase6h.proposal.review")
        capture("08-adaptive-proposal-review")

        launch("-phase7eStale")
        reveal("phase7e.adaptive-suggestion-card")
        capture("09-stale-card-before-open")

        launch("-phase7eNoMaterial")
        tap("phase7e.execution-feedback-refresh")
        reveal("phase7e.adaptive-feedback-no-material")
        capture("10-user-requested-no-material")
    }

    private func launch(_ scenario: String) {
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = [
            "-phase6hPlanningUITestFixture", scenario,
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-phase7eVisualSmoke", deviceID,
        ]
        app.launch()
        XCTAssertTrue(element("phase6h.command").waitForExistence(timeout: 8))
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    private func reveal(_ identifier: String) {
        let target = element(identifier)
        for _ in 0..<10 where !target.exists { app.swipeUp() }
        for _ in 0..<10 where !target.isHittable { app.swipeUp() }
        XCTAssertTrue(target.waitForExistence(timeout: 5), "Missing \(identifier)")
    }

    private func tap(_ identifier: String) {
        reveal(identifier)
        let target = element(identifier)
        XCTAssertTrue(target.isHittable, "Not hittable \(identifier)")
        target.tap()
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Phase7E-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
