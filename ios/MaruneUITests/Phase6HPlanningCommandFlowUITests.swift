import XCTest

final class Phase6HPlanningCommandFlowUITests: XCTestCase {
    private var app: XCUIApplication!

    /// The fixture's items in the weekly list (`Phase6HPlanningFixture`).
    private enum Fixture {
        static let exercise = "routine.00000000-0000-0000-0000-000000006805"
        static let reading = "routine.00000000-0000-0000-0000-000000006811"
        static let career = "project.00000000-0000-0000-0000-000000006801"
        static let portfolio = "workItem.00000000-0000-0000-0000-000000006802"
        static let coverLetter = "workItem.00000000-0000-0000-0000-000000006815"
    }

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-phase6hPlanningUITestFixture",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
        ]
    }

    func testH1NormalProposalApprovesExactDraft() {
        launch()
        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.proposal.review").waitForExistence(timeout: 5))
        let overlay = find("phase6h.overlay.list")
        reveal(overlay)
        XCTAssertTrue(overlay.waitForExistence(timeout: 3))
        tap("phase6h.proposal.approve")
        XCTAssertTrue(find("phase6h.applied").waitForExistence(timeout: 5))
        XCTAssertFalse(find("phase6h.overlay.list").exists)
    }

    /// Step 1 S5: the weekly list sets 운동 to 집중 · 4회 for this week, and 계획 세우기 stores it
    /// before it plans, so the proposal holds four 운동. Since B1 a row shows its level once it is
    /// tapped.
    func testWeeklyListSetsExerciseAndThePlanHoldsIt() {
        launch()
        open(Fixture.exercise)
        let level = app.segmentedControls["weeklyList.level.\(Fixture.exercise)"]
        XCTAssertTrue(level.waitForExistence(timeout: 5))
        XCTAssertTrue(level.buttons["유지"].isSelected)
        level.buttons["집중"].tap()
        XCTAssertTrue(level.buttons["집중"].isSelected)

        // The −|+ is one element (2026-11-26): its right half is the +.
        let count = find("weeklyList.count.\(Fixture.exercise)")
        XCTAssertTrue(count.waitForExistence(timeout: 3))
        makeHittable(count)
        XCTAssertEqual(count.value as? String, "3회")
        count.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).tap()
        XCTAssertEqual(count.value as? String, "4회")
        XCTAssertTrue(find("weeklyList.thisWeekOnly.\(Fixture.exercise)").exists)
        XCTAssertTrue(find("weeklyList.reset.\(Fixture.exercise)").exists)

        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.proposal.review").waitForExistence(timeout: 5))
        let overlay = find("phase6h.overlay.list")
        reveal(overlay)
        XCTAssertTrue(overlay.waitForExistence(timeout: 3))
        // 운동's new rows, found by their labels.
        let exerciseBlocks = app.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label ENDSWITH %@", "운동, ", "새 계획 제안"
        ))
        XCTAssertEqual(exerciseBlocks.count, 4)
    }

    /// B1: a tap shows a row's controls and closes the row open before, and a second tap closes
    /// them. A level moves the row to that level's section, still open and in view; 쉼 opens the
    /// folded 쉼 to show it.
    func testARowOpensAloneAndItsLevelMovesIt() {
        launch()
        let exercise = find("weeklyList.item.\(Fixture.exercise)")
        reveal(exercise)
        XCTAssertTrue(exercise.waitForExistence(timeout: 5))
        XCTAssertTrue(isIn("maintain", Fixture.exercise))
        let level = app.segmentedControls["weeklyList.level.\(Fixture.exercise)"]
        XCTAssertFalse(level.exists)
        open(Fixture.exercise)
        XCTAssertTrue(level.waitForExistence(timeout: 3))

        level.buttons["집중"].tap()
        XCTAssertTrue(isIn("focus", Fixture.exercise))
        XCTAssertFalse(isIn("maintain", Fixture.exercise))
        XCTAssertTrue(level.buttons["집중"].isSelected)
        XCTAssertTrue(isOnScreen(level))

        level.buttons["쉼"].tap()
        XCTAssertTrue(isIn("rest", Fixture.exercise))
        XCTAssertTrue(level.buttons["쉼"].isSelected)
        XCTAssertTrue(isOnScreen(level))

        open(Fixture.reading)
        let reading = app.segmentedControls["weeklyList.level.\(Fixture.reading)"]
        XCTAssertTrue(reading.waitForExistence(timeout: 3))
        XCTAssertFalse(level.exists)
        open(Fixture.reading)
        XCTAssertFalse(reading.exists)
    }

    /// A task begun with 1시간 recorded of its 3시간 shows 남은 시간 2시간 already filled in.
    func testBegunTaskShowsItsRemainingTimeFilledIn() {
        launch()
        let remaining = find("weeklyList.remaining.\(Fixture.portfolio)")
        reveal(remaining)
        XCTAssertTrue(remaining.waitForExistence(timeout: 5))
        XCTAssertEqual(remaining.label, "포트폴리오 정리 남은 시간")
        XCTAssertEqual(remaining.value as? String, "2시간")
        XCTAssertTrue(app.staticTexts["1시간 했어요"].exists)
    }

    /// Step 1 S12: a task's 예상 menu lists every quarter hour, so 1시간 15분 can be picked, and the
    /// row shows it once it is saved.
    func testEstimateMenuOffersEveryQuarterHour() {
        launch()
        let estimate = find("weeklyList.estimate.\(Fixture.coverLetter)")
        reveal(estimate)
        XCTAssertTrue(estimate.waitForExistence(timeout: 5))
        makeHittable(estimate)
        XCTAssertEqual(estimate.label, "자기소개서 예상 시간")
        XCTAssertEqual(estimate.value as? String, "1시간")
        estimate.tap()
        let quarter = app.buttons["1시간 15분"]
        XCTAssertTrue(quarter.waitForExistence(timeout: 3), "No 1시간 15분 in the 예상 menu")
        XCTAssertTrue(app.buttons["45분"].exists)
        XCTAssertTrue(app.buttons["1시간 45분"].exists)
        quarter.tap()
        let deadline = Date().addingTimeInterval(5)
        while estimate.value as? String != "1시간 15분", Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        XCTAssertEqual(estimate.value as? String, "1시간 15분")
    }

    /// Since B1 a row reads its name, kind, caption, and amount, with its level as the value, and
    /// shows its controls once it is tapped.
    func testWeeklyListVoiceOverLabels() {
        launch()
        let exercise = find("weeklyList.item.\(Fixture.exercise)")
        reveal(exercise)
        XCTAssertTrue(exercise.waitForExistence(timeout: 5))
        XCTAssertEqual(exercise.label, "운동, 루틴, 주 3회")
        XCTAssertEqual(exercise.value as? String, "유지")
        open(Fixture.exercise)
        let level = app.segmentedControls["weeklyList.level.\(Fixture.exercise)"]
        XCTAssertTrue(level.waitForExistence(timeout: 5))
        XCTAssertEqual(level.label, "운동 수준")
        let count = find("weeklyList.count.\(Fixture.exercise)")
        XCTAssertEqual(count.label, "운동 이번 주 횟수")
        XCTAssertEqual(count.value as? String, "3회")

        let career = find("weeklyList.item.\(Fixture.career)")
        reveal(career)
        XCTAssertTrue(career.waitForExistence(timeout: 3))
        XCTAssertEqual(career.label, "취업 준비, 프로젝트, 고른 할 일 3시간")
        XCTAssertEqual(career.value as? String, "유지")
        open(Fixture.career)
        let project = app.segmentedControls["weeklyList.level.\(Fixture.career)"]
        XCTAssertTrue(project.waitForExistence(timeout: 3))
        XCTAssertEqual(project.label, "취업 준비 수준")
        XCTAssertTrue(project.buttons["보류"].exists)
        XCTAssertFalse(project.buttons["쉼"].exists)

        let pick = find("weeklyList.pick.\(Fixture.coverLetter)")
        reveal(pick)
        XCTAssertTrue(pick.waitForExistence(timeout: 3))
        XCTAssertEqual(pick.label, "자기소개서")
        XCTAssertEqual(pick.value as? String, "유지")
        XCTAssertTrue(pick.isSelected)
        pick.tap()
        XCTAssertEqual(pick.value as? String, "쉼")
        XCTAssertFalse(pick.isSelected)
        let reset = find("weeklyList.reset.\(Fixture.coverLetter)")
        XCTAssertTrue(reset.waitForExistence(timeout: 3))
        XCTAssertEqual(reset.label, "자기소개서 기본으로")
    }

    /// Moved in step 1 S5: Iru's text fills the weekly list instead of opening a preview, and
    /// nothing is planned until 계획 세우기.
    func testH2IruFillsTheListAndPlansOnlyAtPlanning() {
        launch()
        let input = find("phase6h.iru.input")
        reveal(input)
        XCTAssertTrue(input.waitForExistence(timeout: 3))
        input.tap()
        input.typeText("취업 준비 이번 주 3시간 집중")
        tap("phase6h.iru.submit")
        let changed = find("weeklyList.thisWeekOnly.\(Fixture.career)")
        reveal(changed)
        XCTAssertTrue(changed.waitForExistence(timeout: 5))
        open(Fixture.career)
        XCTAssertTrue(app.segmentedControls["weeklyList.level.\(Fixture.career)"].buttons["집중"].isSelected)
        XCTAssertFalse(find("phase6h.proposal.review").exists)
        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.proposal.review").waitForExistence(timeout: 5))
    }

    func testH3ResolutionAppearsBeforeAnyProposal() {
        app.launchArguments.append("-phase6hResolution")
        launch()
        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.resolution").waitForExistence(timeout: 5))
        XCTAssertFalse(find("phase6h.proposal.review").exists)
        XCTAssertFalse(find("phase6h.overlay.list").exists)
    }

    func testH3ResolutionWithoutAnActionDoesNotLookTappable() {
        app.launchArguments.append("-phase6hResolution")
        launch()
        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.resolution").waitForExistence(timeout: 5))

        let explanation = find("phase6h.resolution.protected-time")
        reveal(explanation)
        XCTAssertTrue(explanation.exists)
        XCTAssertFalse(app.buttons["phase6h.resolution.protected-time"].exists)
    }

    /// Moved in step 1 S5: "이번 주 목표 줄이기" brings the weekly list into view, where it opened
    /// 목표 수정.
    func testH3ResolutionLeadsToTheWeeklyList() {
        app.launchArguments.append("-phase6hResolution")
        launch()
        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.resolution").waitForExistence(timeout: 5))

        tap("phase6h.resolution.reduce-goals")
        let header = find("weeklyList.header")
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        let deadline = Date().addingTimeInterval(3)
        while !isOnScreen(header), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(isOnScreen(header))
    }

    func testH3ResolutionCanPlanAgain() {
        app.launchArguments.append("-phase6hResolution")
        launch()
        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.resolution").waitForExistence(timeout: 5))

        tap("phase6h.resolution.retry")
        XCTAssertTrue(find("phase6h.proposal.review").waitForExistence(timeout: 5))
    }

    func testH4AmbiguityAsksOneTradeoffAndReplans() {
        app.launchArguments.append("-phase6hAmbiguity")
        launch()
        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.tradeoff").waitForExistence(timeout: 5))
        XCTAssertFalse(find("phase6h.proposal.approve").exists)
        tap("phase6h.tradeoff.choose.0")
        XCTAssertTrue(find("phase6h.proposal.review").waitForExistence(timeout: 5))
    }

    func testH7PlanThatChangesNothingOffersNoApproval() {
        app.launchArguments.append("-phase6hNothingToChange")
        launch()
        tap("phase6h.plan")
        let unchanged = find("phase6h.proposal.unchanged")
        reveal(unchanged)
        XCTAssertTrue(unchanged.waitForExistence(timeout: 5))
        XCTAssertTrue(find("phase6h.proposal.close").exists)
        XCTAssertFalse(find("phase6h.proposal.approve").exists)
        XCTAssertFalse(find("phase6h.proposal.modify").exists)
        XCTAssertFalse(find("phase6h.overlay.list").exists)
    }

    func testAlternativeMenuUsesReviewSummaryInsteadOfInternalProposalID() {
        launch()
        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.proposal.review").waitForExistence(timeout: 5))
        tap("phase6h.proposal.alternatives")

        let alternative = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "대안 1 · 새 일정 1 · 이동")
        ).firstMatch
        XCTAssertTrue(alternative.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["baf2d07b"].exists)
    }

    func testH5StaleDropsOldDraftAndOffersReplan() {
        app.launchArguments.append("-phase6hStale")
        launch()
        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.proposal.review").waitForExistence(timeout: 5))
        tap("phase6h.proposal.approve")
        XCTAssertTrue(find("phase6h.stale").waitForExistence(timeout: 5))
        XCTAssertFalse(find("phase6h.overlay.list").exists)
        XCTAssertTrue(find("phase6h.stale.replan").exists)
    }

    func testH6ProposalEditDiscardsDraftAndReturnsToReplan() {
        app.launchArguments.append("-phase6hEdit")
        launch()
        tap("phase6h.plan")
        XCTAssertTrue(find("phase6h.proposal.review").waitForExistence(timeout: 5))
        tap("phase6h.proposal.modify")
        XCTAssertTrue(find("phase6h.plan").waitForExistence(timeout: 5))
        XCTAssertFalse(find("phase6h.overlay.list").exists)
    }

    private func launch() {
        app.launch()
        XCTAssertTrue(find("phase6h.command").waitForExistence(timeout: 8))
        let ready = find("phase6h.plan")
        reveal(ready)
        XCTAssertTrue(ready.waitForExistence(timeout: 5))
    }

    private func find(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// Taps an item's row in the weekly list, which shows or hides its controls (B1).
    private func open(_ item: String) {
        tap("weeklyList.item.\(item)")
    }

    /// Whether the weekly list shows `item` in the section of `level` ("focus", "rest", …), once a
    /// move there has landed.
    private func isIn(_ level: String, _ item: String) -> Bool {
        find("weeklyList.section.\(level)").descendants(matching: .any)["weeklyList.item.\(item)"]
            .waitForExistence(timeout: 3)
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
        for _ in 0..<12 where !element.exists {
            app.swipeUp()
        }
        for _ in 0..<18 where !element.exists {
            app.swipeDown()
        }
    }

    private func makeHittable(_ element: XCUIElement) {
        for _ in 0..<12 where !element.isHittable {
            app.swipeUp()
        }
        for _ in 0..<18 where !element.isHittable {
            app.swipeDown()
        }
    }

    private func isOnScreen(_ element: XCUIElement) -> Bool {
        element.exists && !element.frame.isEmpty && app.frame.contains(element.frame)
    }
}
