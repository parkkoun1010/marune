import XCTest

final class Phase7EExecutionFeedbackUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-phase6hPlanningUITestFixture",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
        ]
    }

    func testSuggestedCardDefersDraftUntilExistingReviewOpens() {
        launch("-phase7eSuggested")
        let card = find("phase7e.adaptive-suggestion-card")
        reveal(card)
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertFalse(find("phase6h.proposal.review").exists)
        XCTAssertFalse(find("phase6h.overlay.list").exists)
        tap("phase7e.adaptive-plan-open")
        XCTAssertTrue(find("phase6h.proposal.review").waitForExistence(timeout: 5))
        let overlay = find("phase6h.overlay.list")
        reveal(overlay)
        XCTAssertTrue(overlay.waitForExistence(timeout: 3))
        // A suggestion that opened for a record, not an overlap, says why (박건, 2026-11-30).
        XCTAssertTrue(find("phase7e.adaptive-trigger-reasons").exists)
        tap("phase6h.proposal.approve")
        let applied = find("phase6h.applied")
        reveal(applied)
        XCTAssertTrue(applied.waitForExistence(timeout: 5))
    }

    func testRequiredCardIsStrongerButNeverAutoOpensOrApplies() {
        launch("-phase7eRequired")
        let card = find("phase7e.adaptive-replan-required-card")
        reveal(card)
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertFalse(find("phase6h.proposal.review").exists)
        XCTAssertFalse(find("phase6h.applied").exists)
    }

    func testClarificationRequiresDurationBeforeCompletedConfirmation() {
        launch("-phase7eClarification")
        let card = find("phase7e.execution-clarification-card")
        reveal(card)
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertFalse(find("phase6h.overlay.list").exists)
        tap("phase7e.execution-outcome-completed")
        XCTAssertTrue(find("phase7e.execution-duration-card").waitForExistence(timeout: 3))
        let input = find("phase7e.execution-duration-input")
        input.tap()
        input.typeText("25")
        tap("phase7e.execution-duration-confirm")
        let suggestion = find("phase7e.adaptive-suggestion-card")
        reveal(suggestion)
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5))
    }

    func testExplicitNotDoneTriggersFreshSuggestionAndLaterWritesNothingVisible() {
        launch("-phase7eClarification")
        tap("phase7e.execution-outcome-not-done")
        let suggestion = find("phase7e.adaptive-suggestion-card")
        reveal(suggestion)
        XCTAssertTrue(suggestion.waitForExistence(timeout: 5))

        app.terminate()
        app.launch()
        XCTAssertTrue(find("phase6h.command").waitForExistence(timeout: 8))
        tap("phase7e.execution-outcome-later")
        XCTAssertFalse(find("phase7e.execution-clarification-card").exists)
        XCTAssertFalse(find("phase6h.overlay.list").exists)
    }

    func testOngoingExecutionIsDeferredWithoutSpeculativeDraft() {
        launch("-phase7eDeferred")
        let deferred = find("phase7e.adaptive-feedback-deferred")
        reveal(deferred)
        XCTAssertTrue(deferred.waitForExistence(timeout: 5))
        XCTAssertFalse(find("phase6h.proposal.review").exists)
        XCTAssertFalse(find("phase6h.overlay.list").exists)
    }

    func testAdaptiveResolutionReusesExistingResolutionUI() {
        launch("-phase7eResolution")
        tap("phase7e.adaptive-plan-open")
        XCTAssertTrue(find("phase6h.resolution").waitForExistence(timeout: 5))
        XCTAssertFalse(find("phase6h.proposal.review").exists)
        XCTAssertFalse(find("phase6h.overlay.list").exists)
    }

    func testStaleCardCannotOpenOldReview() {
        launch("-phase7eStale")
        tap("phase7e.adaptive-plan-open")
        XCTAssertFalse(find("phase6h.proposal.review").waitForExistence(timeout: 1))
        XCTAssertFalse(find("phase6h.overlay.list").exists)
    }

    func testConflictingEvidenceShowsFailClosedCorrectionRoute() {
        launch("-phase7eConflict")
        let correction = find("phase7e.execution-record-correction")
        reveal(correction)
        XCTAssertTrue(correction.waitForExistence(timeout: 5))
        XCTAssertFalse(find("phase7e.execution-outcome-completed").exists)
        XCTAssertFalse(find("phase6h.overlay.list").exists)
    }

    func testUserRequestedNoMaterialChangeIsVisibleWhileAutomaticRunIsQuiet() {
        launch("-phase7eNoMaterial")
        XCTAssertFalse(find("phase7e.adaptive-feedback-no-material").exists)
        tap("phase7e.execution-feedback-refresh")
        let noMaterial = find("phase7e.adaptive-feedback-no-material")
        reveal(noMaterial)
        XCTAssertTrue(noMaterial.waitForExistence(timeout: 5))
        XCTAssertFalse(find("phase6h.overlay.list").exists)
    }

    private func launch(_ scenario: String) {
        app.launchArguments.append(scenario)
        app.launch()
        XCTAssertTrue(find("phase6h.command").waitForExistence(timeout: 8))
    }

    private func find(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    private func tap(_ identifier: String) {
        let element = find(identifier)
        reveal(element)
        XCTAssertTrue(element.waitForExistence(timeout: 5), "Missing \(identifier)")
        makeHittable(element)
        XCTAssertTrue(element.isHittable, "Not hittable \(identifier)")
        element.tap()
    }

    private func reveal(_ element: XCUIElement) {
        for _ in 0..<10 where !element.exists { app.swipeUp() }
        for _ in 0..<15 where !element.exists { app.swipeDown() }
    }

    private func makeHittable(_ element: XCUIElement) {
        for _ in 0..<10 where !element.isHittable { app.swipeUp() }
        for _ in 0..<15 where !element.isHittable { app.swipeDown() }
    }
}
