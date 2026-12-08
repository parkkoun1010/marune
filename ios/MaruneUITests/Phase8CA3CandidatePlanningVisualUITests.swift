import XCTest

@MainActor
final class Phase8CA3CandidatePlanningVisualUITests: XCTestCase {
    func testCandidatePlanningBeforeProposalAndAppliedScreens() {
        let app = XCUIApplication()
        app.launchArguments = commonArguments + ["-phase6hPlanningUITestFixture"]
        app.launch()
        let command = element("phase6h.command", in: app)
        XCTAssertTrue(command.waitForExistence(timeout: 8))
        let plan = element("phase6h.plan", in: app)
        reveal(plan, in: app)
        XCTAssertTrue(plan.waitForExistence(timeout: 5))
        capture("01-plan-before-request")

        tap(plan, in: app)
        let proposal = element("phase6h.proposal.review", in: app)
        XCTAssertTrue(proposal.waitForExistence(timeout: 5))
        reveal(proposal, in: app)
        capture("02-candidate-proposal-visible")

        let approve = element("phase6h.proposal.approve", in: app)
        tap(approve, in: app)
        XCTAssertTrue(element("phase6h.applied", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(element("phase6h.overlay.list", in: app).exists)
        capture("03-plan-after-approval")
    }

    func testFirstRunCalendarDraftAndRealityReviewScreens() {
        captureFirstRun(screen: "calendarSources", name: "04-first-run-calendar-draft")
        captureFirstRun(screen: "realityReview", name: "05-first-run-reality-review")
    }

    func testPostFirstRunPlanShowsIncludedSyntheticCalendarReality() {
        let app = XCUIApplication()
        app.launchArguments = commonArguments + [
            "-phase8ca1CoreExperienceUITestFixture",
        ]
        app.launch()
        XCTAssertTrue(element("scheduleCalendar.dateTitle", in: app)
            .waitForExistence(timeout: 8))
        // The calendar is Today's since 2026-11-28 (Plan's from 2026-11-20); in 주 a block names
        // its kind in its label.
        let mode = app.segmentedControls["scheduleCalendar.mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        mode.buttons["주"].tap()
        let includedCalendarReality = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier BEGINSWITH 'scheduleCalendar.block.' AND label BEGINSWITH %@ AND label CONTAINS %@",
                "레이블 정기 미팅,",
                ", Apple 일정,"
            )
        ).firstMatch
        XCTAssertTrue(includedCalendarReality.waitForExistence(timeout: 5))
        capture("06-post-first-run-included-calendar")
    }

    private var commonArguments: [String] {
        [
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
        ]
    }

    private func captureFirstRun(screen: String, name: String) {
        let app = XCUIApplication()
        app.launchArguments = commonArguments + [
            "-phase8ca2FirstRunUITestFixture",
            "-phase8ca2Screen", screen,
        ]
        app.launch()
        XCTAssertTrue(element("firstRun.\(screen)", in: app).waitForExistence(timeout: 8))
        capture(name)
        app.terminate()
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0 ..< 10 where !element.exists || !element.isHittable {
            app.swipeUp()
        }
        for _ in 0 ..< 15 where !element.exists || !element.isHittable {
            app.swipeDown()
        }
    }

    private func tap(_ element: XCUIElement, in app: XCUIApplication) {
        reveal(element, in: app)
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        XCTAssertTrue(element.isHittable)
        element.tap()
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Phase8C-A3-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
