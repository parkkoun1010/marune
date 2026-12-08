import XCTest

/// The weekly list for 박건's review (step 1 S5), on the app's own screens, store, and planning
/// (`WeeklyPlanListJourneyFixture`, Wednesday 2026-11-25 09:00). Each capture is a kept attachment
/// named for what it shows.
final class WeeklyPlanListScreenshotUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testCaptureTheListAChangeAndPlanAfterPlanning() {
        launch()
        // Plan opens on the planning screen itself since 2026-11-28.
        tap(element("core.tab.plan"))
        XCTAssertTrue(element("weeklyList.header").waitForExistence(timeout: 15))
        capture("00-plan-before")
        capture("01-list-top")

        let project = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "weeklyList.section.project.")).firstMatch
        bringToTop(project)
        capture("02-project-with-its-tasks")
        let otherTasks = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "weeklyList.otherTasks.project.")).firstMatch
        bringToTop(otherTasks)
        tap(otherTasks)
        capture("03-project-other-tasks-open")

        let resting = element("weeklyList.resting")
        bringToTop(resting)
        tap(resting)
        capture("04-resting-items-open")

        // Since B1 the tasks of their own with no deadline are folded under 쉼.
        let standaloneOthers = element("weeklyList.otherTasks.standalone")
        bringToTop(standaloneOthers)
        tap(standaloneOthers)
        capture("05-tasks-and-other-tasks-open")

        // Since B1 a row shows its level once it is tapped, and a level moves it to that level's
        // section, still open.
        let exerciseRow = row("운동")
        bringToTop(exerciseRow, slack: 0.45)
        tap(exerciseRow)
        capture("05b-routine-open")
        let exercise = app.segmentedControls.matching(NSPredicate(format: "label == %@", "운동 수준")).firstMatch
        XCTAssertTrue(exercise.waitForExistence(timeout: 5))
        exercise.buttons["집중"].tap()
        XCTAssertTrue(element("weeklyList.section.focus").descendants(matching: .any)
            .matching(identifier: exerciseRow.identifier).firstMatch.waitForExistence(timeout: 5))
        capture("05c-routine-moved-to-its-level")
        // The −|+ is one element (2026-11-26): its right half is the +.
        let count = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "운동 이번 주 횟수")).firstMatch
        XCTAssertEqual(count.value as? String, "3회")
        count.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).tap()
        XCTAssertEqual(count.value as? String, "4회")
        capture("06-list-after-a-change")

        tap(element("phase6h.plan"))
        let review = element("phase6h.proposal.review")
        let tradeoff = element("phase6h.tradeoff")
        let resolution = element("phase6h.resolution")
        let deadline = Date().addingTimeInterval(60)
        while !review.exists, !tradeoff.exists, !resolution.exists, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(review.exists, "Expected a proposal after 계획 세우기")
        bringToTop(element("weeklyList.header"))
        capture("07-list-after-planning")
        bringToTop(element("phase6h.proposal.review"), slack: 0.2)
        capture("08-proposal-after-planning")
        bringToTop(element("phase6h.overlay.list"), slack: 0.2)
        capture("09-proposal-schedule-after-planning")

        // 이대로 적용, then what the plan placed, in the day and in the week of the calendar, which is
        // Today's since 2026-11-28.
        tap(element("phase6h.proposal.approve"))
        XCTAssertTrue(element("phase6h.applied").waitForExistence(timeout: 20))
        // The applied card's identifier covers its button, so 닫기 is found by its label.
        tap(app.buttons["닫기"].firstMatch)
        XCTAssertTrue(element("weeklyList.header").waitForExistence(timeout: 10))
        element("core.tab.now").tap()
        let mode = element("scheduleCalendar.mode")
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        capture("10-plan-after-applying-day")
        mode.buttons["주"].tap()
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        capture("11-plan-after-applying-week")
    }

    func testCaptureTheListAtAnAccessibilityTextSize() {
        launch(textSize: "UICTContentSizeCategoryAccessibilityL")
        // Plan opens on the planning screen itself since 2026-11-28.
        tap(element("core.tab.plan"))
        let header = element("weeklyList.header")
        XCTAssertTrue(header.waitForExistence(timeout: 15))
        bringToTop(header)
        capture("12-accessibility-list-top")
        let project = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "weeklyList.section.project.")).firstMatch
        bringToTop(project)
        capture("13-accessibility-project")
    }

    /// The plan places 과제 제출, a task of its own, and the list read again shows it in 잡힌 할 일
    /// with 쉼 still folded, and 쉼 does not count it (박건, 2026-11-27).
    func testAPlacedTaskOfItsOwnStaysInSight() {
        launch()
        // Plan opens on the planning screen itself since 2026-11-28, and 닫기 opens it again on the
        // list as it now is.
        tap(element("core.tab.plan"))
        XCTAssertTrue(element("weeklyList.header").waitForExistence(timeout: 15))
        tap(element("phase6h.plan"))
        let review = element("phase6h.proposal.review")
        let tradeoff = element("phase6h.tradeoff")
        let resolution = element("phase6h.resolution")
        let deadline = Date().addingTimeInterval(60)
        while !review.exists, !tradeoff.exists, !resolution.exists, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(review.exists, "Expected a proposal after 계획 세우기")
        tap(element("phase6h.proposal.approve"))
        XCTAssertTrue(element("phase6h.applied").waitForExistence(timeout: 20))
        tap(app.buttons["닫기"].firstMatch)
        XCTAssertTrue(element("weeklyList.header").waitForExistence(timeout: 15))

        let placed = element("weeklyList.section.placed")
        bringToTop(placed)
        let submit = placed.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "weeklyList.placed.", "과제 제출, "
        )).firstMatch
        XCTAssertTrue(submit.waitForExistence(timeout: 5), "Expected 과제 제출 in 잡힌 할 일")
        XCTAssertEqual(element("weeklyList.resting").label, "쉼 5개")
        capture("14-placed-task-above-rest")
    }

    // MARK: - Helpers

    private func launch(textSize: String? = nil) {
        app = XCUIApplication()
        app.launchArguments = [
            "-weeklyListJourneyUITestFixture",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
        ]
        if let textSize {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize]
        }
        app.launch()
        XCTAssertTrue(element("core.tab.plan").waitForExistence(timeout: 20))
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// An item's row in the weekly list, which reads its name first (B1).
    private func row(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "weeklyList.item.", "\(title), "
        )).firstMatch
    }

    private func tap(_ target: XCUIElement) {
        XCTAssertTrue(target.waitForExistence(timeout: 10), "Missing \(target)")
        // XCTest calls a row under the tab bar hittable, but the tap opens a tab (계획 세우기 opened
        // Now, 2026-11-27), so a row must also end above the bar.
        let tabs = element("core.tab.now")
        let bottom = tabs.exists && !target.identifier.hasPrefix("core.tab.") ? tabs.frame.minY : .infinity
        func canTap() -> Bool { target.isHittable && target.frame.maxY <= bottom }
        for _ in 0 ..< 12 where !canTap() { drag(up: true) }
        for _ in 0 ..< 18 where !canTap() { drag(up: false) }
        XCTAssertTrue(canTap(), "Not hittable \(target)")
        target.tap()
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

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "S5-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
