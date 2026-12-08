import XCTest

@MainActor
final class LifeFrameEditUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-directAddUITestFixture", "-lifeFrameListUITestFixture"]
        app.launch()
    }

    func testListShowsFixedAndFlexibleAndSavesARenamedCommitment() {
        openLifeFrames()
        XCTAssertTrue(app.staticTexts["고정"].exists)
        XCTAssertTrue(app.staticTexts["유동"].exists)
        XCTAssertFalse(app.staticTexts["정해진 반복 일정"].exists)
        XCTAssertFalse(app.staticTexts["생활 시간"].exists)
        // Sleep is first in 고정 and reads the days it starts, Sunday first: stored Monday to
        // Wednesday, it starts at 00:00, which counts as the day before.
        let sleep = row("수면")
        XCTAssertTrue(sleep.label.contains("일·월·화 00:00–07:30 · 7시간 30분"), sleep.label)
        XCTAssertLessThan(sleep.frame.minY, row("학교").frame.minY)
        XCTAssertGreaterThan(row("저녁").frame.minY, row("학교").frame.minY)
        capture("01-life-frame-list")

        row("학교").tap()
        let label = find("lifeFrames.editor.label")
        XCTAssertTrue(label.waitForExistence(timeout: 3))
        XCTAssertTrue(find("firstRun.weekday.3").exists)
        XCTAssertEqual(find("lifeFrames.editor.levelNote").label, "이 시간을 모두 비워 둬요.")
        XCTAssertFalse(find("lifeFrames.editor.nightNote").exists)
        capture("02-commitment-editor")
        label.tap()
        label.typeText(" 수업")
        reveal("lifeFrames.editor.save")
        find("lifeFrames.editor.save").tap()

        XCTAssertTrue(row("학교 수업").waitForExistence(timeout: 5))
    }

    func testSleepIsEditedByItsNightsAndNoNightLosesItsSleep() {
        openLifeFrames()
        row("수면").tap()
        XCTAssertTrue(find("lifeFrames.editor.save").waitForExistence(timeout: 3))
        // A sleep has the name, days, level, and delete every item has, and its days are nights.
        XCTAssertEqual(find("lifeFrames.editor.label").value as? String, "수면")
        XCTAssertTrue(find("lifeFrames.editor.nightNote").exists)
        XCTAssertTrue(find("firstRun.clock.일어나는 시간").exists)
        XCTAssertFalse(app.switches["기간 정하기"].exists)
        capture("03-sleep-editor")

        // Monday has no other sleep, so taking it off cannot be saved.
        find("firstRun.weekday.2").tap()
        let error = find("lifeFrames.editor.error")
        XCTAssertTrue(error.waitForExistence(timeout: 3))
        XCTAssertTrue(error.label.contains("월에 잠드는 수면이 없어져요."), error.label)
        XCTAssertFalse(find("lifeFrames.editor.save").isEnabled)
        find("firstRun.weekday.2").tap()
        XCTAssertTrue(error.waitForNonExistence(timeout: 3))

        // Its times change.
        reveal("firstRun.clock.일어나는 시간")
        find("firstRun.clock.일어나는 시간").pickerWheels.element(boundBy: 0)
            .adjust(toPickerWheelValue: "08")

        // It cannot be deleted: it is the only sleep of its days.
        reveal("lifeFrames.editor.delete")
        find("lifeFrames.editor.delete").tap()
        XCTAssertTrue(error.waitForExistence(timeout: 3))
        XCTAssertTrue(error.label.contains("일·월·화에 잠드는 수면이 없어져요."), error.label)
        XCTAssertFalse(app.staticTexts["이 보호 일정을 지울까요?"].exists)
        capture("03b-sleep-delete-refused")

        reveal("lifeFrames.editor.save")
        find("lifeFrames.editor.save").tap()

        let edited = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "수면", "일·월·화 00:00–08:30")
        ).firstMatch
        XCTAssertTrue(edited.waitForExistence(timeout: 5))
    }

    /// The + of the list opens one form with no kind to pick. Named 수면, the item is a sleep for
    /// the nights picked: one night is enough, and the list keeps the sleep it had.
    func testPlusFormAddsASleepForOneNight() {
        openLifeFrames()
        find("directAdd.open").tap()
        XCTAssertTrue(find("directAdd.editor.lifeFrame").waitForExistence(timeout: 5))
        XCTAssertFalse(find("directAdd.lifeFrame.kind.sleep").exists, "The form still asks for a kind")
        XCTAssertEqual(find("directAdd.lifeFrame.levelNote").label, "이 시간을 모두 비워 둬요.")
        XCTAssertTrue(app.switches["기간 정하기"].exists)
        XCTAssertFalse(find("firstRun.dayPattern.note").exists)

        let title = find("directAdd.lifeFrame.title")
        title.tap()
        title.typeText("수면")
        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }
        XCTAssertTrue(find("firstRun.dayPattern.note").waitForExistence(timeout: 3))
        XCTAssertTrue(find("firstRun.clock.자는 시간").exists)
        XCTAssertFalse(app.switches["기간 정하기"].exists)

        // A 유동 sleep keeps a length free inside its 시간대, which it always has.
        app.buttons["유동"].tap()
        XCTAssertTrue(find("firstRun.clock.시간대 시작").waitForExistence(timeout: 3))
        XCTAssertTrue(find("firstRun.duration.그 안에서 필요한 시간").exists)
        XCTAssertFalse(find("directAdd.lifeFrame.timeBand").exists, "A 유동 sleep is offered no choice")
        XCTAssertEqual(
            find("directAdd.lifeFrame.levelNote").label,
            "시간대 안에서 정한 시간을 한 번에 이어서 비워 둬요."
        )
        app.buttons["고정"].tap()
        XCTAssertTrue(find("firstRun.clock.자는 시간").waitForExistence(timeout: 3))

        // For sleep, 평일/주말 is 일–목 and 금·토 nights, and each row names its days.
        reveal("firstRun.dayPattern.mode.weekdayWeekend")
        find("firstRun.dayPattern.mode.weekdayWeekend").tap()
        XCTAssertTrue(app.staticTexts["일·월·화·수·목"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["금·토"].exists)
        XCTAssertFalse(app.staticTexts["평일"].exists)

        // Saturday night alone, 01:00 to 10:00.
        reveal("firstRun.dayPattern.mode.custom")
        find("firstRun.dayPattern.mode.custom").tap()
        reveal("firstRun.weekday.7")
        find("firstRun.weekday.7").tap()
        reveal("firstRun.clock.일어나는 시간")
        find("firstRun.clock.자는 시간").pickerWheels.element(boundBy: 0)
            .adjust(toPickerWheelValue: "01")
        find("firstRun.clock.일어나는 시간").pickerWheels.element(boundBy: 0)
            .adjust(toPickerWheelValue: "10")
        capture("05-plus-form-sleep")
        reveal("directAdd.lifeFrame.submit")
        find("directAdd.lifeFrame.submit").tap()
        XCTAssertTrue(find("directAdd.success").waitForExistence(timeout: 5))
        find("directAdd.success.done").tap()

        let added = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "수면", "토 01:00–10:00 · 9시간")
        ).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 5), "The list does not show the new sleep")
        let first = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "수면", "일·월·화 00:00–07:30")
        ).firstMatch
        XCTAssertTrue(first.exists, "The sleep that was there is gone")
        capture("06-list-with-two-sleeps")
    }

    /// A 유동 item has no 시간대 until one is chosen (2026-11-20): with the switch off the form asks
    /// only for the length, and the list reads 하루 중 어딘가. The editor offers the same switch.
    func testPlusFormAddsAFlexibleItemWithoutATimeBand() {
        openLifeFrames()
        find("directAdd.open").tap()
        XCTAssertTrue(find("directAdd.editor.lifeFrame").waitForExistence(timeout: 5))
        // The choice of a 시간대 belongs to 유동, so a 고정 item is not asked.
        XCTAssertFalse(app.switches["directAdd.lifeFrame.timeBand"].exists)

        let title = find("directAdd.lifeFrame.title")
        title.tap()
        title.typeText("운동")
        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }
        app.buttons["유동"].tap()

        // Off by default: the length alone, and no clock to set.
        let timeBand = app.switches["directAdd.lifeFrame.timeBand"]
        XCTAssertTrue(timeBand.waitForExistence(timeout: 3))
        XCTAssertEqual(timeBand.value as? String, "0")
        XCTAssertEqual(
            find("directAdd.lifeFrame.levelNote").label,
            "하루 중 어딘가에 정한 시간을 한 번에 이어서 비워 둬요."
        )
        XCTAssertTrue(find("firstRun.duration.필요한 시간").waitForExistence(timeout: 3))
        XCTAssertFalse(find("firstRun.duration.그 안에서 필요한 시간").exists)
        XCTAssertFalse(find("firstRun.clock.시간대 시작").exists)
        XCTAssertFalse(find("firstRun.clock.시간대 끝").exists)
        XCTAssertFalse(find("firstRun.clock.시작").exists)
        XCTAssertEqual(find("firstRun.dayPattern.row.0").value as? String, "하루 중 어딘가 · 1시간")
        capture("07-plus-form-flexible-without-time-band")

        // Turned on, the 시간대 and the line that goes with it show; turned off, they go.
        timeBand.tap()
        XCTAssertEqual(timeBand.value as? String, "1")
        XCTAssertTrue(find("firstRun.clock.시간대 시작").waitForExistence(timeout: 3))
        XCTAssertTrue(find("firstRun.clock.시간대 끝").exists)
        XCTAssertTrue(find("firstRun.duration.그 안에서 필요한 시간").exists)
        XCTAssertEqual(
            find("directAdd.lifeFrame.levelNote").label,
            "시간대 안에서 정한 시간을 한 번에 이어서 비워 둬요."
        )
        timeBand.tap()
        XCTAssertTrue(find("firstRun.clock.시간대 시작").waitForNonExistence(timeout: 3))
        XCTAssertEqual(find("firstRun.dayPattern.row.0").value as? String, "하루 중 어딘가 · 1시간")

        reveal("directAdd.lifeFrame.submit")
        find("directAdd.lifeFrame.submit").tap()
        XCTAssertTrue(find("directAdd.success").waitForExistence(timeout: 5))
        find("directAdd.success.done").tap()

        let added = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label CONTAINS %@", "운동", "매일 하루 중 어딘가 · 약 1시간"
        )).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 5), "The list does not show the new item")
        capture("08-list-with-an-item-without-a-time-band")

        // The editor opens it with the switch off and the length alone, and a 시간대 can be turned on.
        added.tap()
        let editorTimeBand = app.switches["lifeFrames.editor.timeBand"]
        XCTAssertTrue(editorTimeBand.waitForExistence(timeout: 3))
        for _ in 0..<10 where !editorTimeBand.isHittable { app.swipeUp() }
        XCTAssertTrue(editorTimeBand.isHittable)
        XCTAssertEqual(editorTimeBand.value as? String, "0")
        XCTAssertTrue(find("firstRun.duration.필요한 시간").exists)
        XCTAssertFalse(find("firstRun.clock.시간대 시작").exists)
        XCTAssertFalse(find("lifeFrames.editor.save").isEnabled, "An untouched item saves nothing")
        editorTimeBand.tap()
        XCTAssertTrue(find("firstRun.clock.시간대 시작").waitForExistence(timeout: 3))
        XCTAssertEqual(
            find("lifeFrames.editor.levelNote").label,
            "시간대 안에서 정한 시간을 한 번에 이어서 비워 둬요."
        )
        capture("09-editor-with-a-time-band-turned-on")
        find("lifeFrames.editor.close").tap()
    }

    /// 2026-11-20: a 보호 일정 item may have a 카테고리. The + form picks one (없음 by default), the
    /// editor shows it, and the calendar draws the item's band in that 카테고리's color with the shield.
    func testPlusFormPicksACategoryAndPlanDrawsTheBandInItsColor() throws {
        openLifeFrames()
        find("directAdd.open").tap()
        XCTAssertTrue(find("directAdd.editor.lifeFrame").waitForExistence(timeout: 5))
        let title = find("directAdd.lifeFrame.title")
        title.tap()
        title.typeText("합주")
        if app.keyboards.buttons["Return"].exists { app.keyboards.buttons["Return"].tap() }
        reveal("firstRun.clock.종료")
        find("firstRun.clock.시작").pickerWheels.element(boundBy: 0).adjust(toPickerWheelValue: "11")
        find("firstRun.clock.종료").pickerWheels.element(boundBy: 0).adjust(toPickerWheelValue: "12")

        // 없음 first and chosen, then the active 카테고리 in list order.
        reveal("directAdd.lifeFrame.category.none")
        let none = find("directAdd.lifeFrame.category.none")
        XCTAssertTrue(none.isSelected)
        let options = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'directAdd.lifeFrame.category.' AND identifier != 'directAdd.lifeFrame.category.none'"
        ))
        XCTAssertEqual(options.count, 2)
        XCTAssertTrue(options.element(boundBy: 0).label.hasPrefix("창작"), options.element(boundBy: 0).label)
        XCTAssertTrue(options.element(boundBy: 1).label.hasPrefix("건강"), options.element(boundBy: 1).label)
        let creative = options.element(boundBy: 0)
        creative.tap()
        XCTAssertTrue(creative.isSelected)
        XCTAssertFalse(none.isSelected)
        capture("b17-plus-form-category")
        reveal("directAdd.lifeFrame.submit")
        find("directAdd.lifeFrame.submit").tap()
        XCTAssertTrue(find("directAdd.success").waitForExistence(timeout: 5))
        find("directAdd.success.done").tap()

        // The editor opens with the same 카테고리.
        XCTAssertTrue(row("합주").waitForExistence(timeout: 5))
        row("합주").tap()
        let editorCreative = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'lifeFrames.editor.category.' AND label BEGINSWITH '창작'"
        )).firstMatch
        XCTAssertTrue(editorCreative.waitForExistence(timeout: 3))
        for _ in 0..<10 where !editorCreative.isHittable { app.swipeUp() }
        XCTAssertTrue(editorCreative.isSelected)
        XCTAssertFalse(find("lifeFrames.editor.category.none").isSelected)
        XCTAssertFalse(find("lifeFrames.editor.save").isEnabled, "An untouched item saves nothing")
        capture("b17-editor-category")
        find("lifeFrames.editor.close").tap()

        // The calendar, Today's since 2026-11-28, draws the band in 주, 11:00–12:00, in 창작's color;
        // 아침 산책 has no 카테고리. Both are every day, so the week's other days have them too: take
        // one on screen. A tap on Today, which shows 관리, goes back to the calendar.
        find("core.tab.now").tap()
        let mode = find("scheduleCalendar.mode")
        XCTAssertTrue(mode.waitForExistence(timeout: 8))
        mode.buttons["주"].tap()
        func onScreen(_ prefix: String) -> XCUIElement? {
            app.descendants(matching: .any).matching(NSPredicate(
                format: "identifier == 'scheduleCalendar.recurring' AND label BEGINSWITH %@", prefix
            )).allElementsBoundByIndex.first { $0.frame.minX >= 0 && $0.frame.maxX <= app.frame.maxX + 1 }
        }
        XCTAssertTrue(app.descendants(matching: .any)["scheduleCalendar.recurring"].waitForExistence(timeout: 8))
        sleep(2)
        let band = try XCTUnwrap(onScreen("합주,"))
        XCTAssertEqual(band.label, "합주, 보호 일정, 반복 일정")
        let plain = try XCTUnwrap(onScreen("아침 산책,"))
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = "b17-plan-band-shield"
        attachment.lifetime = .keepAlways
        add(attachment)
        let colored = shot.meanColor(in: band.frame.insetBy(dx: 2, dy: 2))
        let neutral = shot.meanColor(in: plain.frame.insetBy(dx: 2, dy: 2))
        // 창작 stores the first preset, blue (2026-11-21); the band without a 카테고리 is slate.
        XCTAssertGreaterThan(
            (colored.blue - colored.red) - (neutral.blue - neutral.red), 8,
            "The band is not in its 카테고리 color: \(colored) at \(band.frame) against \(neutral) at \(plain.frame)"
        )
    }

    /// Step 1 S12: the editor's times are wheels in quarter hours, so from 13:00 the next start is
    /// 13:15, and the list reads the time saved.
    func testEditorTimesStepByAQuarterHour() {
        openLifeFrames()
        row("학교").tap()
        XCTAssertTrue(find("lifeFrames.editor.save").waitForExistence(timeout: 3))
        reveal("firstRun.clock.종료")
        let start = find("firstRun.clock.시작")
        XCTAssertEqual(start.value as? String, "13:00")
        let minute = start.pickerWheels.element(boundBy: 1)
        XCTAssertEqual(minute.value as? String, "00")
        turnOneRowDown(minute)
        XCTAssertEqual(minute.value as? String, "15", "The minute after 00 is 15")
        XCTAssertEqual(start.value as? String, "13:15")
        capture("s12-editor-times-in-quarter-hours")
        reveal("lifeFrames.editor.save")
        find("lifeFrames.editor.save").tap()

        let saved = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "학교", "13:15–15:30")
        ).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5), "The list does not show the time saved")
    }

    func testDeletingADailyFrameAsksFirst() {
        openLifeFrames()
        row("아침 산책").tap()
        reveal("lifeFrames.editor.delete")
        find("lifeFrames.editor.delete").tap()

        XCTAssertTrue(app.staticTexts["이 보호 일정을 지울까요?"].waitForExistence(timeout: 3))
        capture("04-delete-confirmation")
        app.buttons["지우기"].tap()

        XCTAssertTrue(row("아침 산책").waitForNonExistence(timeout: 5))
        XCTAssertTrue(row("학교").exists)
    }

    private func openLifeFrames() {
        XCTAssertTrue(find("core.now.management").waitForExistence(timeout: 5))
        find("core.now.management").tap()
        XCTAssertTrue(find("management.lifeFrames").waitForExistence(timeout: 5))
        find("management.lifeFrames").tap()
        XCTAssertTrue(row("수면").waitForExistence(timeout: 5))
    }

    private func row(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func find(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", identifier))
            .firstMatch
    }

    private func reveal(_ identifier: String) {
        let element = find(identifier)
        for _ in 0..<10 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

    /// Taps the row under the one a wheel has selected, which turns the wheel to it.
    private func turnOneRowDown(_ wheel: XCUIElement) {
        wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: 0, dy: 32))
            .tap()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
