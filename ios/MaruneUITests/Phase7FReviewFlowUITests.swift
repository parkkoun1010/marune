import XCTest

final class Phase7FReviewFlowUITests: XCTestCase {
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

    func testReviewEntryDefaultsToLastWeekAndShowsStructuredUncertainty() {
        launchReview()
        XCTAssertTrue(find("review-period-last-week").exists)
        XCTAssertTrue(app.staticTexts["지난주 돌아보기"].exists)
        reveal("review-commitment-summary")
        XCTAssertTrue(find("review-commitment-summary").exists)
        reveal("review-unknown-outcome")
        XCTAssertTrue(find("review-unknown-outcome").exists)
        reveal("review-conflicting-evidence")
        XCTAssertTrue(find("review-conflicting-evidence").exists)
    }

    func testPeriodSwitchBuildsCurrentWeekProvisionalReview() {
        launchReview()
        // The fixture's now is Monday 2026-08-24 09:00: last week is 08-17 through 08-23.
        XCTAssertTrue(app.staticTexts["8월 17일–23일"].exists)
        tap("review-period-current-week")
        XCTAssertTrue(app.staticTexts["이번 주 현재까지"].waitForExistence(timeout: 5))
        // The week in progress says so in its period line.
        XCTAssertTrue(app.staticTexts["8월 24일 · 진행 중"].waitForExistence(timeout: 5))
        tap("review-period-last-week")
        XCTAssertTrue(app.staticTexts["지난주 돌아보기"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["8월 17일–23일"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["8월 24일 · 진행 중"].exists)
    }

    func testCalibrationRequiresExactTapAndReloadsWithoutTheAppliedSuggestion() {
        launchReview()
        reveal("review-calibration-suggestion")
        XCTAssertTrue(find("review-calibration-suggestion").waitForExistence(timeout: 5))
        tap("review-calibration-apply")
        XCTAssertTrue(find("review-calibration-suggestion").waitForNonExistence(timeout: 5))
        XCTAssertFalse(find("review-calibration-stale").exists)
    }

    func testStaleCalibrationShowsFreshReviewRecoveryAndNoSuccessState() {
        app.launchArguments.append("-phase7fCalibrationStale")
        launchReview()
        tap("review-calibration-apply")
        XCTAssertTrue(find("review-calibration-stale").waitForExistence(timeout: 5))
        XCTAssertFalse(find("review-calibration-suggestion").exists)
    }

    func testRepeatedOverestimateCanOfferAShorterExactSuggestion() {
        app.launchArguments.append("-phase7fCalibrationOverestimate")
        launchReview()
        reveal("review-calibration-suggestion")
        XCTAssertTrue(app.staticTexts["제안 1시간 3분"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["1시간 3분으로 바꾸기"].exists)
    }

    func testInconsistentEvidenceRemainsVisibleWithoutAnAction() {
        app.launchArguments.append("-phase7fCalibrationInconsistent")
        launchReview()
        reveal("review-calibration-fact")
        XCTAssertTrue(find("review-calibration-fact").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["변경 제안 없음 · 기록한 시간이 고르지 않아요"]
            .exists)
        XCTAssertFalse(find("review-calibration-apply").exists)
    }

    func testUnknownCorrectionUsesTheExistingExecutionFeedbackRoute() {
        launchReview()
        reveal("review-execution-correction")
        tap("review-execution-correction")
        XCTAssertTrue(find("phase6h.command").waitForExistence(timeout: 5))
        XCTAssertFalse(find("review-calibration-suggestion").exists)
    }

    private func launchReview() {
        app.launch()
        XCTAssertTrue(find("phase6h.command").waitForExistence(timeout: 8))
        reveal("review-command-entry")
        XCTAssertTrue(find("review-command-entry").waitForExistence(timeout: 5))
        tap("review-command-open")
        XCTAssertTrue(find("review-period-last-week").waitForExistence(timeout: 5))
    }

    private func find(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    private func tap(_ identifier: String) {
        let element = find(identifier)
        reveal(identifier)
        XCTAssertTrue(element.waitForExistence(timeout: 5), "Missing \(identifier)")
        for _ in 0..<12 where !element.isHittable { app.swipeUp() }
        for _ in 0..<12 where !element.isHittable { app.swipeDown() }
        XCTAssertTrue(element.isHittable, "Not hittable \(identifier)")
        element.tap()
    }

    private func reveal(_ identifier: String) {
        let element = find(identifier)
        for _ in 0..<12 where !element.exists { app.swipeUp() }
        for _ in 0..<12 where !element.exists { app.swipeDown() }
    }
}
