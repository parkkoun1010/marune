import XCTest

/// Waking a 쉼 item for this week (step 1 S8), for 박건's review, on the app's own screens, store, and
/// planning (`WeeklyPlanListJourneyFixture`, Wednesday 2026-11-25 09:00): 명상 is 쉬는 중, and 동아리 is
/// 보류 with 발표 준비 due Sunday and 밴드 연습 resting with it. Each capture is a kept attachment named for
/// what it shows. The captures named "overlay-…" show 계획 제안 in one line to a row (2026-11-26, the
/// card 박건 chose 2026-11-30): after the journey above, on the fixture that moves a block, and at a
/// large text size.
final class WakeForTheWeekScreenshotUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testCaptureWakingARoutineAndAProjectThenPlanning() {
        openTheList()
        let resting = element("weeklyList.resting")
        bringToTop(resting)
        tap(resting)
        capture("01-resting-items-open")

        // 명상 to 유지, then one fewer: 유지 · 2회 for this week. Since B1 a row shows its level once
        // it is tapped, and the level moves it under 유지.
        open("명상")
        let meditation = segments("명상 수준")
        bringToTop(meditation, slack: 0.45)
        meditation.buttons["유지"].tap()
        let count = labeled("명상 이번 주 횟수")
        XCTAssertEqual(count.value as? String, "3회")
        waitUntilStill(count)
        // The −|+ is one element: its left half is the −.
        count.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5)).tap()
        XCTAssertEqual(count.value as? String, "2회")
        XCTAssertTrue(element("weeklyList.thisWeekOnly.\(key(of: meditation))").exists)
        bringToTop(row("명상"))
        capture("02-routine-woken-for-the-week")

        // 동아리 to 유지: 발표 준비, due Sunday, joins at once.
        open("동아리")
        let club = segments("동아리 수준")
        bringToTop(club, slack: 0.45)
        club.buttons["유지"].tap()
        let talk = app.buttons.matching(NSPredicate(format: "label == %@", "발표 준비")).firstMatch
        XCTAssertTrue(talk.waitForExistence(timeout: 5))
        XCTAssertEqual(talk.value as? String, "유지")
        bringToTop(element("weeklyList.section.\(key(of: club))"))
        capture("03-project-woken-with-its-due-task")

        // Clear of the bottom bar first: a tap under it would land on the Plan tab.
        let plan = element("phase6h.plan")
        bringToTop(plan, slack: 0.5)
        tap(plan)
        let review = element("phase6h.proposal.review")
        let tradeoff = element("phase6h.tradeoff")
        let resolution = element("phase6h.resolution")
        let deadline = Date().addingTimeInterval(60)
        while !review.exists, !tradeoff.exists, !resolution.exists, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(review.exists, "Expected a proposal after 계획 세우기")
        let occurrences = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "phase6h.overlay.", "명상,"))
        XCTAssertEqual(occurrences.count, 2, "Expected the woken routine twice in the proposal")
        bringToTop(occurrences.element(boundBy: 0), slack: 0.25)
        capture("04-proposal-with-the-woken-routine")
        if !occurrences.element(boundBy: 1).isHittable {
            bringToTop(occurrences.element(boundBy: 1), slack: 0.25)
            capture("04b-proposal-with-the-woken-routine-second")
        }

        // The whole 계획 제안, one line to a row (박건, 2026-11-26).
        captureTheProposalList(named: "04c-proposal-list-one-line-rows")
        assertTheRowsAreOneLine()

        // After the reload the woken items sit with this week's items.
        bringToTop(element("weeklyList.header"))
        capture("05-list-after-planning")
    }

    func testCaptureTheRestingItemsWithOneWoken() {
        openTheList()
        let resting = element("weeklyList.resting")
        bringToTop(resting)
        tap(resting)
        open("명상")
        let meditation = segments("명상 수준")
        bringToTop(meditation, slack: 0.45)
        meditation.buttons["유지"].tap()
        XCTAssertEqual(labeled("명상 이번 주 횟수").value as? String, "3회")
        bringToTop(element("weeklyList.resting"))
        capture("06-resting-items-open-one-woken")
    }

    /// The proposal of `Phase6HPlanningFixture`, which moves a block, so the list has the move, in
    /// one row since 2026-11-30, as well as a new 계획 (박건, 2026-11-26).
    func testCaptureTheProposalListWithAMove() {
        openTheMoveProposal()
        captureTheProposalList(named: "07-proposal-list-with-a-move")
        assertTheRowsAreOneLine()
    }

    /// The same list at the last text size where a row is one line (xLarge), at the first where its time
    /// goes under its title (xxLarge), and at an accessibility size, with nothing cut in half.
    func testCaptureTheProposalListAtLargeTextSizes() {
        for (name, size) in [
            ("08-proposal-list-xlarge-text", "UICTContentSizeCategoryXL"),
            ("09-proposal-list-xxlarge-text", "UICTContentSizeCategoryXXL"),
            ("10-proposal-list-accessibility-text", "UICTContentSizeCategoryAccessibilityL"),
        ] {
            openTheMoveProposal(textSize: size)
            captureTheProposalList(named: name)
            app.terminate()
        }
    }

    // MARK: - Helpers

    private func openTheList() {
        app = XCUIApplication()
        app.launchArguments = [
            "-weeklyListJourneyUITestFixture",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
        ]
        app.launch()
        XCTAssertTrue(element("core.tab.plan").waitForExistence(timeout: 20))
        // Plan opens on the planning screen itself since 2026-11-28.
        tap(element("core.tab.plan"))
        XCTAssertTrue(element("weeklyList.header").waitForExistence(timeout: 15))
    }

    /// `Phase6HPlanningFixture` through 계획 세우기, with the list of its proposal in reach.
    private func openTheMoveProposal(textSize: String? = nil) {
        app = XCUIApplication()
        app.launchArguments = [
            "-phase6hPlanningUITestFixture",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
        ]
        if let textSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize]
        }
        app.launch()
        XCTAssertTrue(element("phase6h.command").waitForExistence(timeout: 15))
        // The weekly list is long at large text, so scroll further a step than `tap` does.
        let plan = element("phase6h.plan")
        for _ in 0 ..< 40 where !plan.isHittable { drag(up: true, distance: 0.5) }
        tap(plan)
        XCTAssertTrue(element("phase6h.proposal.review").waitForExistence(timeout: 10))
    }

    /// 계획 제안 from its title down, and a capture more for each screen its last row is below (the
    /// list runs on at large text). The last row is the last element whose identifier starts with the
    /// list's.
    private func captureTheProposalList(named name: String) {
        bringToTop(element("phase6h.proposal.review"), slack: 0.3)
        capture(name, prefix: "overlay")
        let items = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "phase6h.overlay."))
        var page = 2
        while items.element(boundBy: items.count - 1).frame.maxY > app.frame.height - 90, page <= 6 {
            drag(up: true, distance: 0.6)
            capture("\(name)-\(page)", prefix: "overlay")
            page += 1
        }
    }

    /// At the default text size a row is one text line and its padding, about 40 pt; the cards it
    /// replaced were more than twice that.
    private func assertTheRowsAreOneLine() {
        let rows = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "phase6h.overlay.", ", "
        ))
        XCTAssertGreaterThan(rows.count, 0, "Expected rows in the proposal list")
        for index in 0 ..< rows.count {
            let row = rows.element(boundBy: index)
            XCTAssertLessThan(row.frame.height, 56, "\(row.label) is taller than one line")
        }
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func labeled(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func segments(_ label: String) -> XCUIElement {
        app.segmentedControls.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// An item's row in the weekly list, which reads its name first (B1).
    private func row(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "weeklyList.item.", "\(title), "
        )).firstMatch
    }

    /// Taps an item's row, which shows its controls (B1).
    private func open(_ title: String) {
        let target = row(title)
        bringToTop(target, slack: 0.45)
        tap(target)
    }

    /// The item key of a level control, from its identifier "weeklyList.level.<key>".
    private func key(of control: XCUIElement) -> String {
        String(control.identifier.dropFirst("weeklyList.level.".count))
    }

    private func tap(_ target: XCUIElement) {
        XCTAssertTrue(target.waitForExistence(timeout: 10), "Missing \(target)")
        for _ in 0 ..< 12 where !target.isHittable { drag(up: true) }
        for _ in 0 ..< 18 where !target.isHittable { drag(up: false) }
        XCTAssertTrue(target.isHittable, "Not hittable \(target)")
        target.tap()
    }

    /// A row moves to the level that was picked, so it is touched once it stands still there.
    private func waitUntilStill(_ target: XCUIElement) {
        var frame = target.frame
        for _ in 0 ..< 20 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            if target.frame == frame { return }
            frame = target.frame
        }
    }

    /// Scrolls until `target` starts in the top part of the screen, under the bar.
    private func bringToTop(_ target: XCUIElement, slack: CGFloat = 0.3) {
        XCTAssertTrue(target.waitForExistence(timeout: 10), "Missing \(target)")
        let height = app.frame.height
        for _ in 0 ..< 30 {
            let top = target.frame.minY
            if top < height * 0.14 {
                drag(up: false, distance: 0.2)
            } else if top > height * slack {
                drag(up: true)
            } else {
                break
            }
        }
    }

    private func drag(up: Bool, distance: CGFloat = 0.3) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.75 : 0.4))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: up ? 0.75 - distance : 0.4 + distance))
        from.press(forDuration: 0.05, thenDragTo: to)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    }

    private func capture(_ name: String, prefix: String = "S8") {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "\(prefix)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
