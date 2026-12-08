import XCTest

final class Phase6IVisualSmokeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func prepareApp() {
        app = XCUIApplication()
        app.launchArguments = [
            "-phase6hPlanningUITestFixture",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
        ]
    }

    @MainActor
    func testCommandIntentAndResolutionEvidence() {
        prepareApp()
        launch()
        capture("Phase6I-01-Command-Idle")

        // Step 1 S5: Iru's text fills the weekly list, where it opened a preview, and the list
        // takes no project hours, so the text names a level.
        let input = find("phase6h.iru.input")
        reveal(input)
        XCTAssertTrue(input.waitForExistence(timeout: 3))
        input.tap()
        input.typeText("취업 준비 이번 주 집중")
        tap("phase6h.iru.submit")
        let changed = find("weeklyList.thisWeekOnly.project.00000000-0000-0000-0000-000000006801")
        reveal(changed)
        XCTAssertTrue(changed.waitForExistence(timeout: 5))
        capture("Phase6I-02-Iru-Fills-The-List")

        app.terminate()
        app.launchArguments.append("-phase6hResolution")
        launch()
        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.resolution").waitForExistence(timeout: 5))
        capture("Phase6I-03-Resolution-Required")
    }

    @MainActor
    func testProposalDraftAlternativeAndAppliedEvidence() {
        prepareApp()
        app.launchArguments.append("-phase6hSlowApply")
        launch()
        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.proposal.review").waitForExistence(timeout: 5))
        capture("Phase6I-04-Proposal-Review")

        let overlay = find("phase6h.overlay.list")
        reveal(overlay)
        XCTAssertTrue(overlay.waitForExistence(timeout: 3))
        capture("Phase6I-05-Draft-Added-Moved")

        let alternatives = find("phase6h.proposal.alternatives")
        reveal(alternatives)
        XCTAssertTrue(alternatives.waitForExistence(timeout: 3))
        alternatives.tap()
        let alternativeLabel = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "대안 1 · 새 일정 1 · 이동")
        ).firstMatch
        XCTAssertTrue(alternativeLabel.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["baf2d07b"].exists)
        capture("Phase6I-06-Alternative-Menu")
        app.tap()

        tap("phase6h.proposal.approve")
        XCTAssertTrue(find("phase6h.proposal.approve").waitForExistence(timeout: 2))
        capture("Phase6I-07-Applying")
        XCTAssertTrue(find("phase6h.applied").waitForExistence(timeout: 5))
        capture("Phase6I-08-Applied")
    }

    @MainActor
    func testTradeoffAndStaleEvidence() {
        prepareApp()
        app.launchArguments.append("-phase6hAmbiguity")
        launch()
        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.tradeoff").waitForExistence(timeout: 5))
        capture("Phase6I-09-Tradeoff")

        app.terminate()
        app.launchArguments.removeAll { $0 == "-phase6hAmbiguity" }
        app.launchArguments.append("-phase6hStale")
        launch()
        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.proposal.review").waitForExistence(timeout: 5))
        tap("phase6h.proposal.approve")
        XCTAssertTrue(find("phase6h.stale").waitForExistence(timeout: 5))
        capture("Phase6I-10-Stale")
    }

    @MainActor
    private func launch() {
        app.launch()
        XCTAssertTrue(find("phase6h.command").waitForExistence(timeout: 8))
        let ready = find("phase6h.plan")
        reveal(ready)
        XCTAssertTrue(ready.waitForExistence(timeout: 5))
    }

    @MainActor
    private func find(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    @MainActor
    private func tap(_ identifier: String) {
        let element = find(identifier)
        reveal(element)
        XCTAssertTrue(element.waitForExistence(timeout: 5), "Missing \(identifier)")
        makeHittable(element)
        XCTAssertTrue(element.isHittable, "Not hittable \(identifier)")
        element.tap()
    }

    @MainActor
    private func reveal(_ element: XCUIElement) {
        for _ in 0 ..< 10 where !element.exists { app.swipeUp() }
        for _ in 0 ..< 15 where !element.exists { app.swipeDown() }
    }

    @MainActor
    private func makeHittable(_ element: XCUIElement) {
        for _ in 0 ..< 10 where !element.isHittable { app.swipeUp() }
        for _ in 0 ..< 15 where !element.isHittable { app.swipeDown() }
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
