import XCTest

/// One 15-minute unit for 박건's review (step 1 S12): the pickers that set a time or a length in quarter
/// hours, and a plan whose blocks start on them, on the app's own screens and in-memory fixtures. Each
/// capture is a kept attachment named for what it shows.
@MainActor
final class QuarterHourScreenshotUITests: XCTestCase {
    private var app: XCUIApplication!

    /// + › 일정's 시작 and 종료 (`-directAddUITestFixture`, 2026-09-07 09:00), the start moved to 09:30 by two
    /// taps on the row below, as a finger turns it: `adjust(toPickerWheelValue:)` leaves the wheel between
    /// rows, which draws its minute twice.
    func testCaptureDirectAddTimes() {
        launch(["-directAddUITestFixture"])
        tap(element("directAdd.open"))
        tap(element("directAdd.menu.schedule"))
        XCTAssertTrue(element("directAdd.editor.schedule").waitForExistence(timeout: 3))
        let end = element("firstRun.clock.종료")
        bringIntoView(end)
        let minute = element("firstRun.clock.시작").pickerWheels.element(boundBy: 1)
        for _ in 0 ..< 2 {
            minute.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: 0, dy: 32))
                .tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        }
        XCTAssertEqual(element("firstRun.clock.시작").value as? String, "09:30")
        capture("01-direct-add-schedule-times")
    }

    /// The block detail's time change on 소개 글 교정, stored at 13:08–13:32: its minute wheels keep 08 and
    /// 32 among the quarter hours.
    func testCaptureTheBlockDetailTimeChange() {
        launch([
            "-directAddUITestFixture", "-directAddTimeChangeUITestFixture",
            "-directAddOffQuarterTimeChangeUITestFixture",
        ])
        // The calendar is Today's since 2026-11-28, and the app opens on it: its 일 lists the block.
        tap(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "소개 글 교정,")).firstMatch)
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForExistence(timeout: 3))
        tap(element("scheduleCalendar.detail.editTime"))
        let start = element("scheduleCalendar.detail.timeEditor.start")
        XCTAssertTrue(start.waitForExistence(timeout: 3))
        XCTAssertEqual(start.pickerWheels.element(boundBy: 1).value as? String, "08")
        capture("02-block-detail-time-change")
    }

    /// 관리 › 보호 일정's editor on 학교, 13:00–15:30 (`-lifeFrameListUITestFixture`).
    func testCaptureTheProtectedTimeEditor() {
        launch(["-directAddUITestFixture", "-lifeFrameListUITestFixture"])
        tap(element("core.now.management"))
        tap(element("management.lifeFrames"))
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "학교")).firstMatch)
        XCTAssertTrue(element("lifeFrames.editor.save").waitForExistence(timeout: 3))
        bringIntoView(element("firstRun.clock.종료"))
        capture("03-life-frame-editor-times")
    }

    /// Over the weekly list's fixture at 09:07, with an 일정 to 16:40 on Wednesday
    /// (`-weeklyListJourneyOffQuarterClock`): 관리 › 루틴's 한 회 on 명상 (stored at 20 minutes) and on 운동,
    /// the list's 예상 menu, then 계획 세우기, its proposal, and Today's day after 적용.
    func testCaptureTheRoutineLengthTheListAndAPlanDay() {
        launch(["-weeklyListJourneyUITestFixture", "-weeklyListJourneyOffQuarterClock"])
        tap(element("core.now.management"))
        tap(element("management.routines"))
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 5))
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "명상,")).firstMatch)
        XCTAssertTrue(app.navigationBars["루틴 편집"].waitForExistence(timeout: 5))
        let length = element("routineEditor.normal")
        bringIntoView(length)
        XCTAssertEqual(length.value as? String, "20분")
        capture("04-routine-editor-length-stored-20")
        length.buttons.element(boundBy: 1).tap()
        XCTAssertEqual(length.value as? String, "30분")
        capture("05-routine-editor-length-one-step-up")
        tap(app.buttons["취소"])
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 5))

        // Plan opens on the planning screen itself since 2026-11-28.
        tap(element("core.tab.plan"))
        XCTAssertTrue(element("weeklyList.header").waitForExistence(timeout: 15))
        let estimate = app.buttons.matching(NSPredicate(format: "label == %@", "자기소개서 예상 시간")).firstMatch
        bringIntoView(estimate)
        tap(estimate)
        XCTAssertTrue(app.buttons["1시간 15분"].waitForExistence(timeout: 3))
        capture("06-weekly-list-estimate-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(app.buttons["1시간 15분"].waitForNonExistence(timeout: 3))

        tap(element("phase6h.plan"))
        let review = element("phase6h.proposal.review")
        let deadline = Date().addingTimeInterval(60)
        while !review.exists, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(review.exists, "Expected a proposal after 계획 세우기")
        bringIntoView(element("phase6h.overlay.list"))
        capture("07-proposal-schedule-on-quarter-hours")
        tap(element("phase6h.proposal.approve"))
        XCTAssertTrue(element("phase6h.applied").waitForExistence(timeout: 20))
        // The applied card's identifier covers its button, so 닫기 is found by its label.
        tap(app.buttons["닫기"].firstMatch)
        XCTAssertTrue(element("weeklyList.header").waitForExistence(timeout: 10))
        // The day after 적용 is Today's 일 since 2026-11-28. Today still shows 관리's 루틴 from the
        // start, and a tap on the shown tab takes it back to its root (2026-11-19).
        element("core.tab.now").tap()
        element("core.tab.now").tap()
        XCTAssertTrue(element("scheduleCalendar.dateTitle").waitForExistence(timeout: 10))
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        capture("08-plan-day-after-applying")
        // The day scrolled to its end: the block after 동아리 회의, which ends at 16:40, starts at 16:45,
        // and the evening's blocks on quarter hours after it.
        for _ in 0 ..< 8 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        capture("09-plan-day-evening")
    }

    // MARK: - Helpers

    private func launch(_ arguments: [String]) {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = arguments + ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        app.launch()
        XCTAssertTrue(element("core.tab.plan").waitForExistence(timeout: 20))
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func tap(_ target: XCUIElement) {
        XCTAssertTrue(target.waitForExistence(timeout: 10), "Missing \(target)")
        bringIntoView(target)
        XCTAssertTrue(target.isHittable, "Not hittable \(target)")
        target.tap()
    }

    /// Scrolls until `target` is hittable and clear of the bottom bar, toward wherever it is.
    private func bringIntoView(_ target: XCUIElement) {
        XCTAssertTrue(target.waitForExistence(timeout: 10), "Missing \(target)")
        let bottom = app.frame.height - 110
        for _ in 0 ..< 10 {
            if target.isHittable, target.frame.maxY <= bottom, target.frame.minY >= 90 { break }
            drag(up: target.frame.minY > app.frame.height / 2)
        }
    }

    /// Drags near the leading edge, outside the forms' cards, so it scrolls and never turns a wheel.
    private func drag(up: Bool) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: up ? 0.7 : 0.45))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: up ? 0.45 : 0.7))
        from.press(forDuration: 0.05, thenDragTo: to)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    }

    /// Lets a wheel or a scroll come to rest before a capture.
    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    private func capture(_ name: String) {
        settle()
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "S12-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
