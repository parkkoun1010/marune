import XCTest

@MainActor
final class ScheduleBlockTimeChangeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-directAddUITestFixture", "-directAddTimeChangeUITestFixture"]
        app.launch()
    }

    func testPlannedTimeChangesFromTheBlockDetail() {
        // The calendar is Today's since 2026-11-28, where the app opens: its 일 lists the block.
        let block = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", "소개 글 교정,")
        ).firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        block.tap()

        XCTAssertTrue(app.navigationBars["일정 상세"].waitForExistence(timeout: 3))
        let editTime = find("scheduleCalendar.detail.editTime")
        XCTAssertTrue(editTime.waitForExistence(timeout: 3))
        editTime.tap()

        let save = app.buttons["scheduleCalendar.detail.timeEditor.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        XCTAssertFalse(save.isEnabled, "Nothing changed yet")
        capture("01-time-editor-open")

        // Since step 1 S12 the times are two wheels each, hour and minute, in quarter hours.
        let hour = find("scheduleCalendar.detail.timeEditor.start").pickerWheels.element(boundBy: 0)
        XCTAssertTrue(hour.waitForExistence(timeout: 3))
        hour.adjust(toPickerWheelValue: "10")
        // The end follows the start, so 24 minutes stay (2026-12-03).
        XCTAssertEqual(find("scheduleCalendar.detail.timeEditor.end").value as? String, "10:24")

        let preview = find("scheduleCalendar.detail.timeEditor.preview")
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "10:00")).firstMatch.exists,
            "The preview shows the new start"
        )
        XCTAssertTrue(save.isEnabled)
        capture("02-time-editor-changed")
        save.tap()

        XCTAssertTrue(app.navigationBars["일정 상세"].waitForNonExistence(timeout: 5))
        // The calendar's row carries its time in its label (2026-11-20).
        let movedTime = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "소개 글 교정,", "10:00–10:24")
        ).firstMatch
        XCTAssertTrue(movedTime.waitForExistence(timeout: 5), "The calendar shows the moved block")
        capture("03-plan-after-change")
    }

    func testCancellingTheEditKeepsTheTime() {
        // The calendar is Today's since 2026-11-28, where the app opens.
        let block = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", "소개 글 교정,")
        ).firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        block.tap()

        find("scheduleCalendar.detail.editDate").tap()
        XCTAssertTrue(find("scheduleCalendar.detail.timeEditor.date").waitForExistence(timeout: 3))
        find("scheduleCalendar.detail.timeEditor.cancel").tap()

        XCTAssertTrue(find("scheduleCalendar.detail.editTime").waitForExistence(timeout: 3))
        XCTAssertTrue(find("scheduleCalendar.detail.close").exists)
    }

    /// Step 1 S12: 소개 글 교정 stored at 13:08–13:32 opens with 08 and 32 on its minute wheels and
    /// nothing to save; moved an hour it keeps its minutes; and its start's minute steps to 15, the
    /// next quarter hour.
    func testAStoredOffQuarterTimeOpensAndSavesUnchanged() {
        app.terminate()
        app.launchArguments = [
            "-directAddUITestFixture", "-directAddTimeChangeUITestFixture",
            "-directAddOffQuarterTimeChangeUITestFixture",
        ]
        app.launch()
        openTimeEditor(at: "13:08–13:32")

        let start = find("scheduleCalendar.detail.timeEditor.start")
        let end = find("scheduleCalendar.detail.timeEditor.end")
        XCTAssertTrue(start.waitForExistence(timeout: 3))
        XCTAssertEqual(start.pickerWheels.element(boundBy: 0).value as? String, "13")
        XCTAssertEqual(start.pickerWheels.element(boundBy: 1).value as? String, "08")
        XCTAssertEqual(end.pickerWheels.element(boundBy: 1).value as? String, "32")
        let save = app.buttons["scheduleCalendar.detail.timeEditor.save"]
        XCTAssertFalse(save.isEnabled, "A stored time opens as it is, with nothing to save")
        capture("04-off-quarter-time-opens")

        start.pickerWheels.element(boundBy: 0).adjust(toPickerWheelValue: "14")
        end.pickerWheels.element(boundBy: 0).adjust(toPickerWheelValue: "14")
        XCTAssertEqual(start.value as? String, "14:08", "Moved an hour, the start keeps its minutes")
        XCTAssertEqual(end.value as? String, "14:32")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForNonExistence(timeout: 5))

        openTimeEditor(at: "14:08–14:32")
        let minute = find("scheduleCalendar.detail.timeEditor.start").pickerWheels.element(boundBy: 1)
        XCTAssertEqual(minute.value as? String, "08")
        turnOneRowDown(minute)
        XCTAssertEqual(minute.value as? String, "15", "From 08 the next minute is the next quarter hour")
        XCTAssertEqual(find("scheduleCalendar.detail.timeEditor.start").value as? String, "14:15")
        XCTAssertTrue(find("scheduleCalendar.detail.timeEditor.preview").exists)
        capture("05-off-quarter-minute-steps-to-a-quarter")
        find("scheduleCalendar.detail.timeEditor.cancel").tap()
    }

    /// Step 2 S3: a Marune plan the user moved is pinned (`-directAddPinnedPlanUITestFixture`). Its detail
    /// has one button that lets Marune move it again, and no line explaining it (박건, 2026-11-27).
    func testAPinnedPlanIsHandedBackToMarune() {
        relaunchWithPinnedPlans()
        openDetail(of: "자료 조사")
        XCTAssertTrue(find("scheduleCalendar.detail.releasePin").waitForExistence(timeout: 3))
        XCTAssertEqual(find("scheduleCalendar.detail.releasePin").label, "Marune에게 다시 맡기기")
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "직접 옮긴")).firstMatch.exists,
            "No line explains the button"
        )
        XCTAssertTrue(find("scheduleCalendar.detail.editTime").exists, "The time still changes as before")
        capture("06-pinned-task")
        find("scheduleCalendar.detail.close").tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForNonExistence(timeout: 5))

        openDetail(of: "스트레칭")
        let release = find("scheduleCalendar.detail.releasePin")
        XCTAssertTrue(release.waitForExistence(timeout: 3))
        capture("07-pinned-routine")
        release.tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForNonExistence(timeout: 5))

        openDetail(of: "스트레칭")
        XCTAssertTrue(find("scheduleCalendar.detail.editTime").waitForExistence(timeout: 3))
        XCTAssertFalse(find("scheduleCalendar.detail.releasePin").exists, "Handed back, it is no longer pinned")
    }

    /// Step 2 S3: a Marune plan's time editor has 시작 and 종료, so its length changes too, and the plan the
    /// user changed is pinned.
    func testAPlanBlockTakesANewStartAndEndAndIsPinned() {
        relaunchWithPinnedPlans()
        openDetail(of: "발표 연습")
        XCTAssertTrue(find("scheduleCalendar.detail.editTime").waitForExistence(timeout: 3))
        XCTAssertFalse(find("scheduleCalendar.detail.releasePin").exists, "Nobody moved it yet")
        find("scheduleCalendar.detail.editTime").tap()

        let end = find("scheduleCalendar.detail.timeEditor.end")
        XCTAssertTrue(end.waitForExistence(timeout: 3))
        XCTAssertTrue(find("scheduleCalendar.detail.timeEditor.start").exists)
        XCTAssertEqual(end.value as? String, "15:30")
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "그대로")).firstMatch.exists,
            "No length is kept as it is"
        )
        XCTAssertFalse(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "다음 날로 이어져요")).firstMatch.exists,
            "바뀔 시간 says 다음 날 itself, so no caption explains it"
        )
        capture("08-plan-time-editor")

        end.pickerWheels.element(boundBy: 0).adjust(toPickerWheelValue: "16")
        XCTAssertEqual(end.value as? String, "16:30")
        let save = app.buttons["scheduleCalendar.detail.timeEditor.save"]
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForNonExistence(timeout: 5))

        let longer = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "발표 연습,", "14:30–16:30")
        ).firstMatch
        XCTAssertTrue(longer.waitForExistence(timeout: 5), "The calendar shows the longer plan")
        longer.tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForExistence(timeout: 3))
        XCTAssertTrue(find("scheduleCalendar.detail.releasePin").waitForExistence(timeout: 3))
    }

    /// Step 2 S3: an 일정 is the user's own and is not pinned, so its detail has no release button.
    func testAScheduleEntrysDetailHasNoReleaseButton() {
        relaunchWithPinnedPlans()
        openDetail(of: "소개 글 교정")
        XCTAssertTrue(find("scheduleCalendar.detail.editTime").waitForExistence(timeout: 3))
        XCTAssertFalse(find("scheduleCalendar.detail.releasePin").exists)
        capture("09-schedule-entry")
    }

    private func relaunchWithPinnedPlans() {
        app.terminate()
        app.launchArguments = [
            "-directAddUITestFixture", "-directAddTimeChangeUITestFixture",
            "-directAddPinnedPlanUITestFixture",
        ]
        app.launch()
    }

    /// Opens the calendar, Today's since 2026-11-28, and the detail of the block whose label starts
    /// with `title`, a row of its 일.
    private func openDetail(of title: String) {
        let today = find("core.tab.now")
        if today.waitForExistence(timeout: 5), !today.isSelected { today.tap() }
        let block = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", "\(title),")
        ).firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 5), "No block \(title)")
        block.tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForExistence(timeout: 3))
    }

    /// Opens the calendar, Today's since 2026-11-28, the 소개 글 교정 block whose label has `time`, and
    /// its time editor.
    private func openTimeEditor(at time: String) {
        let today = find("core.tab.now")
        if today.waitForExistence(timeout: 5), !today.isSelected { today.tap() }
        let block = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "소개 글 교정,", time)
        ).firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 5), "No block at \(time)")
        block.tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForExistence(timeout: 3))
        let editTime = find("scheduleCalendar.detail.editTime")
        XCTAssertTrue(editTime.waitForExistence(timeout: 3))
        editTime.tap()
    }

    /// Taps the row under the one a wheel has selected, which turns the wheel to it.
    private func turnOneRowDown(_ wheel: XCUIElement) {
        wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: 32))
            .tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    }

    private func find(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "time-change-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
