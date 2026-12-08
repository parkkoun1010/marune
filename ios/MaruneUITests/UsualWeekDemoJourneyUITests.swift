import XCTest

/// The submission demo's path (USUAL_WEEK_PLAN §9) on the seeded week (`-usualWeekDemoSeed`) at the real time:
/// Today filled from the usual week; Plan › 관리 › 보통 주 and a slot's sheet; + 일정 "가족 행사" over at least
/// three plans, its 되돌리기 left alone; Plan's 이번 주 card and 이번 주 맞추기; 이대로 바꾸기; and 되돌리기.
/// Run it on a fresh install (`xcrun simctl uninstall <device> com.parkgeon.Marune` first): the seed writes
/// only into an empty store, and the store is the app's own, as in the demo. Every screen is kept as an
/// attachment and, when the runner has `JOURNEY_SHOTS` (`TEST_RUNNER_JOURNEY_SHOTS=<dir> xcodebuild test …`),
/// written there as a numbered PNG.
@MainActor
final class UsualWeekDemoJourneyUITests: XCTestCase {
    private var app: XCUIApplication!
    private var shots = 0

    func testDemoJourney() throws {
        continueAfterFailure = true
        let calendar = Calendar.current
        let event = try DemoEvent(now: Date(), calendar: calendar)
        app = XCUIApplication()
        app.launchArguments = ["-usualWeekDemoSeed", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        app.launch()

        // 1. Today: this week, stamped from the usual week, 독서 on each weekday.
        try require("core.tab.now", "the tab bar", timeout: 30)
        capture("today-day")
        try showWeekOnToday()
        let stamped = try calendarBlocks()
        XCTAssertEqual(stamped.filter { $0.hasPrefix("독서,") }.count, 5, "Today's week shows 독서 on Monday to Friday")
        capture("today-week-from-usual-week")

        // 2. Plan › 관리 › 보통 주: the editor and its totals, and one slot's sheet, opened and closed.
        find("core.tab.plan").tap()
        try require("core.plan.management", "Plan's 관리").tap()
        try require("management.usualWeek", "관리's 보통 주").tap()
        try require("usualWeek.screen", "the usual-week editor")
        let vocal = slot("독서, 월 08:30–09:30")
        XCTAssertTrue(vocal.waitForExistence(timeout: 10), "The editor shows the seeded week")
        capture("usual-week-editor")
        reveal(find("usualWeek.total.완충"))
        capture("usual-week-totals")
        for _ in 0 ..< 3 { app.swipeDown() }
        vocal.tap()
        XCTAssertTrue(app.navigationBars["독서"].waitForExistence(timeout: 10), "독서's sheet opens")
        capture("usual-week-slot-sheet")
        try require("usualWeek.sheet.close", "the sheet's 닫기").tap()
        XCTAssertTrue(app.navigationBars["독서"].waitForNonExistence(timeout: 10), "The sheet closes")
        // A tap on the shown tab takes Plan back to its root; one made while the sheet still closes can be lost, and
        // the editor has a + of its own.
        find("core.tab.plan").tap()
        if !find("weekBalance.card.open").waitForExistence(timeout: 5) { find("core.tab.plan").tap() }
        try require("weekBalance.card.open", "Plan's root")

        // 3. + 일정 over the usual week: saved with the plans it covers pushed out, and 되돌리기 for six seconds.
        find("directAdd.open").tap()
        try require("directAdd.menu.schedule", "+'s 일정").tap()
        let title = try require("directAdd.schedule.title", "the 일정 name")
        title.tap()
        title.typeText(DemoEvent.title + "\n")
        XCTAssertEqual(title.value as? String, DemoEvent.title)
        try pickDay(event.day, calendar: calendar)
        try setClock("firstRun.clock.시작", hour: event.startHour)
        try setClock("firstRun.clock.종료", hour: event.endHour)
        try makeCategory(DemoEvent.category)
        capture("schedule-form")
        let submit = find("directAdd.schedule.submit")
        reveal(submit)
        submit.tap()

        let review = find("directAdd.schedule.conflictReview")
        let pushedOut = find("directAdd.schedule.pushedOut")
        XCTAssertTrue(review.waitForExistence(timeout: 15) || pushedOut.exists, "The 일정 is saved or asked about")
        if review.exists {
            // The 일정 covers 보호 일정 (아침, 점심), which keep today's one question.
            capture("schedule-protected-time-question")
            let confirm = find("directAdd.schedule.confirmReality")
            reveal(confirm)
            confirm.tap()
        }
        try require("directAdd.schedule.pushedOut", "the pushed-out count", timeout: 15)
        let undoSchedule = find("directAdd.schedule.undo")
        XCTAssertTrue(undoSchedule.exists, "되돌리기 shows right after the save")
        capture("schedule-saved-plans-pushed-out-with-undo")
        let pushedCount = count(in: pushedOut.label, pattern: #"^계획 (\d+)개가 빠졌어요$"#)
        XCTAssertGreaterThanOrEqual(pushedCount ?? 0, 3, "The 일정 pushes out at least three plans: \(pushedOut.label)")
        XCTAssertTrue(undoSchedule.waitForNonExistence(timeout: 9), "되돌리기 leaves after six seconds")
        capture("schedule-saved-after-six-seconds")
        find("directAdd.success.done").tap()

        // The calendar with the 일정 in place of the plans it pushed out.
        find("core.tab.now").tap()
        let afterEvent = try calendarBlocks()
        XCTAssertTrue(afterEvent.contains { $0.hasPrefix("\(DemoEvent.title),") }, "Today's week shows the 일정")
        XCTAssertEqual(stamped.count - afterEvent.count + 1, pushedCount, "The calendar loses as many plans as were pushed out")
        capture("today-week-with-event")

        // 4. Plan's 이번 주 card names what fell; 이번 주 맞추기 shows the bars, the pushed-out plans, the deadlines,
        // the proposal, and what is left.
        find("core.tab.plan").tap()
        let card = try require("weekBalance.card.pushedOut", "Plan's 이번 주 card")
        XCTAssertEqual(card.label, "\(event.dayName) 일정으로 계획 \(pushedCount ?? -1)개가 빠졌어요")
        capture("plan-card-pushed-out")
        try require("weekBalance.card.open", "이번 주 맞춰 보기").tap()
        try require("weekBalance.close", "이번 주 맞추기", timeout: 20)
        let bars = elements(prefix: "weekBalance.bar.")
        XCTAssertTrue(bars.firstMatch.waitForExistence(timeout: 20), "The sheet shows the bars")
        // The 일정's new 카테고리 has no slot of the usual week: its row shows the 일정 alone.
        let family = bars.matching(NSPredicate(format: "label == %@",
                                               "\(DemoEvent.category), 일정 \(event.endHour - event.startHour)시간"))
        XCTAssertEqual(family.count, 1, "The 일정's 카테고리 has a row of its own: \(bars.allElementsBoundByIndex.map(\.label))")
        capture("sheet-bars")
        let fell = elements(matching: #".+, \((월|화|수|목|금|토|일)\) \d\d:\d\d–\d\d:\d\d"#)
        if show(fell.firstMatch) { capture("sheet-pushed-out") }
        XCTAssertEqual(fell.count, pushedCount, "빠진 계획 lists each plan the 일정 pushed out")
        // Each row keeps its own identifier: "B과목 시험, 일 23:59까지, 1시간 모자라요"; one already due says so.
        let deadlines = elements(prefix: "weekBalance.deadline.")
        if show(deadlines.firstMatch) { capture("sheet-deadlines") }
        XCTAssertGreaterThan(deadlines.count, 0, "마감 shows the task whose slot the 일정 took")
        var passed: [XCUIElement] = []
        for row in deadlines.allElementsBoundByIndex {
            let due = try XCTUnwrap(dueDate(of: row.label, calendar: calendar), "A deadline row says when: \(row.label)")
            if due <= Date() {
                passed.append(row)
                XCTAssertNotNil(row.label.firstMatch(of: try Regex(#", 마감 지남( · \d+(시간|분)( \d+분)? 남음)?$"#)),
                                "A deadline already past is marked so: \(row.label)")
                XCTAssertFalse(row.label.contains("모자라요"), "A past deadline is no shortfall: \(row.label)")
            } else {
                XCTAssertFalse(row.label.contains("마감 지남"), row.label)
            }
            if row.label.contains("모자라요") {
                XCTAssertNotNil(count(in: row.label, pattern: #"(\d+)(시간|분)( \d+분)? 모자라요"#), "A shortfall says how much: \(row.label)")
            }
        }
        // The seed's first deadline is Thursday 23:59, so a Friday or Saturday run has one already past.
        if [6, 7].contains(calendar.component(.weekday, from: Date())) {
            XCTAssertFalse(passed.isEmpty, "마감 shows the deadlines already past")
        }
        if let first = passed.first, show(first) { capture("sheet-deadlines-passed") }
        let changes = elements(prefix: "weekBalance.change.")
        if show(changes.firstMatch) { capture("sheet-proposals") }
        if show(app.staticTexts["이번 주에는 못 채워요"]) { capture("sheet-left") }
        let short = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "모자라요"))
        XCTAssertTrue(changes.count > 0 || find("weekBalance.left").exists || short.count > 0,
                      "The sheet proposes changes or says plainly what cannot be met")
        let apply = find("weekBalance.apply")
        reveal(apply)
        capture("sheet-buttons")

        // 5. 이대로 바꾸기 changes the calendar; 되돌리기 brings the week back.
        XCTAssertTrue(apply.exists && apply.isEnabled, "이대로 바꾸기 is offered")
        guard apply.exists, apply.isEnabled else { return }
        apply.tap()
        let applied = try require("weekBalance.card.applied", "the card of what changed", timeout: 20)
        XCTAssertTrue(find("weekBalance.card.undo").exists, "The card offers 되돌리기")
        XCTAssertFalse(applied.label.isEmpty)
        capture("plan-card-applied")
        find("core.tab.now").tap()
        let afterApply = try calendarBlocks()
        XCTAssertNotEqual(afterApply, afterEvent, "이대로 바꾸기 changes the calendar")
        capture("today-week-after-apply")
        // The changed plans on their day, when it is today: the day scrolled to the first of them, then the week again.
        if let first = afterApply.first(where: { !afterEvent.contains($0) }) {
            app.buttons["일"].firstMatch.tap()
            let changed = elements(prefix: "scheduleCalendar.block.")
                .matching(NSPredicate(format: "label BEGINSWITH %@", first)).firstMatch
            if show(changed) { capture("today-day-after-apply") }
            app.buttons["주"].firstMatch.tap()
        }
        find("core.tab.plan").tap()
        try require("weekBalance.card.undo", "되돌리기 on the card").tap()
        XCTAssertTrue(find("weekBalance.card.pushedOut").waitForExistence(timeout: 20), "The card is back to what fell")
        XCTAssertFalse(find("weekBalance.card.applied").exists)
        capture("plan-card-after-undo")
        find("core.tab.now").tap()
        XCTAssertEqual(try calendarBlocks(), afterEvent, "되돌리기 brings the week back")
        capture("today-week-after-undo")
    }

    // MARK: - Steps

    private func showWeekOnToday() throws {
        let week = app.buttons["주"].firstMatch
        XCTAssertTrue(week.waitForExistence(timeout: 10))
        week.tap()
        let block = elements(prefix: "scheduleCalendar.block.").firstMatch
        if !block.waitForExistence(timeout: 20) { throw blocked("Today's week shows no plan") }
    }

    /// The 일정's day in the form's calendar, in Korean or in English.
    private func pickDay(_ day: Date, calendar: Calendar) throws {
        let parts = calendar.dateComponents([.month, .day], from: day)
        let english = DateFormatter()
        english.locale = Locale(identifier: "en_US_POSIX")
        english.dateFormat = "MMMM d"
        let button = app.datePickers.buttons.matching(NSPredicate(
            format: "label CONTAINS %@ OR label ENDSWITH %@",
            "\(parts.month!)월 \(parts.day!)일", " \(english.string(from: day))"
        )).firstMatch
        try require("directAdd.schedule.date", "the 일정's date").tap()
        if !button.waitForExistence(timeout: 5), app.buttons["DatePicker.NextMonth"].exists {
            app.buttons["DatePicker.NextMonth"].tap()
        }
        if !button.waitForExistence(timeout: 5) { throw blocked("The date picker has no \(parts.month!)/\(parts.day!)") }
        button.tap()
        // The calendar opens over the top of the form, so a tap on the form's last line, under its dimming, closes
        // it; one above the sheet would close the form.
        if app.buttons["DatePicker.NextMonth"].exists {
            app.staticTexts["종료가 시작보다 이르면 다음 날로 이어져요."].firstMatch
                .coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(app.buttons["DatePicker.NextMonth"].waitForNonExistence(timeout: 5), "The calendar closes")
        let shown = find("directAdd.schedule.date").buttons.firstMatch
        XCTAssertTrue(((shown.value as? String) ?? shown.label).contains("\(parts.month!). \(parts.day!)."),
                      "The form shows the picked day: \(shown.label) \(String(describing: shown.value))")
    }

    private func setClock(_ identifier: String, hour: Int) throws {
        let clock = try require(identifier, identifier)
        reveal(clock)
        clock.pickerWheels.element(boundBy: 0).adjust(toPickerWheelValue: String(format: "%02d", hour))
        XCTAssertEqual(clock.value as? String, String(format: "%02d:00", hour), identifier)
    }

    /// No seeded 카테고리 fits a family event, so the form's 새 카테고리 makes one.
    private func makeCategory(_ name: String) throws {
        let new = try require("directAdd.area.new", "새 카테고리 만들기")
        reveal(new)
        new.tap()
        let field = try require("directAdd.area.new.name", "the new 카테고리's name")
        field.tap()
        field.typeText(name)
        try require("directAdd.area.new.submit", "이 카테고리 만들기").tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "The 카테고리 sheet closes")
    }

    // MARK: - Reading the screen

    /// The name and time of each plan and 일정 Today's calendar shows, in one read. The rest of a label, such as a
    /// record's state, can change while the test runs.
    private func calendarBlocks() throws -> [String] {
        try showWeekOnToday()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        var labels: [String] = []
        func walk(_ element: XCUIElementSnapshot) {
            if element.identifier.hasPrefix("scheduleCalendar.block.") {
                labels.append(element.label.components(separatedBy: ", ").prefix(2).joined(separator: ", "))
            }
            element.children.forEach(walk)
        }
        walk(try app.snapshot())
        return labels.sorted()
    }

    /// The deadline a 마감 row names ("목 23:59까지"), in this week from Monday.
    private func dueDate(of label: String, calendar: Calendar) -> Date? {
        guard let match = label.firstMatch(of: try! Regex(#"(월|화|수|목|금|토|일) (\d\d):(\d\d)까지"#)),
              let name = match[1].substring, let day = ["월", "화", "수", "목", "금", "토", "일"].firstIndex(of: String(name)),
              let hour = match[2].substring.flatMap({ Int($0) }), let minute = match[3].substring.flatMap({ Int($0) })
        else { return nil }
        let today = calendar.startOfDay(for: Date())
        let monday = calendar.date(byAdding: .day, value: -((calendar.component(.weekday, from: today) + 5) % 7), to: today)!
        return calendar.date(byAdding: DateComponents(day: day, hour: hour, minute: minute), to: monday)
    }

    private func count(in text: String, pattern: String) -> Int? {
        guard let match = text.firstMatch(of: try! Regex(pattern)), match.count > 1,
              let value = match[1].substring else { return nil }
        return Int(value)
    }

    private func slot(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", "usualWeek.slot", label)).firstMatch
    }

    private func find(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func elements(prefix: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
    }

    private func elements(matching pattern: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", pattern))
    }

    private func require(_ identifier: String, _ what: String, timeout: TimeInterval = 10) throws -> XCUIElement {
        let element = find(identifier)
        if !element.waitForExistence(timeout: timeout) { throw blocked("\(what) (\(identifier)) did not appear") }
        return element
    }

    /// Scrolls until the element is wholly on screen above the bottom bar. False when it is not there.
    @discardableResult
    private func reveal(_ element: XCUIElement) -> Bool {
        guard element.waitForExistence(timeout: 3) else { return false }
        let limit = app.frame.height - 110
        for _ in 0 ..< 12 where !element.isHittable || element.frame.maxY > limit {
            app.swipeUp()
        }
        return element.isHittable
    }

    /// Drags the sheet a fifth of the screen at a time, holding at the end so it does not fling, until the element's
    /// top sits under the bar in the screen's upper third; a capture then shows it with what follows. A swipe can
    /// fling a row under the bar, where it never counts as hittable. False when it is not there.
    @discardableResult
    private func show(_ element: XCUIElement) -> Bool {
        guard element.waitForExistence(timeout: 3) else { return false }
        let top = 150.0, upper = app.frame.height / 3
        func drag(from: Double, to: Double) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: from)).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: to)),
                withVelocity: .slow, thenHoldForDuration: 0.3
            )
        }
        for _ in 0 ..< 30 {
            let y = element.frame.minY
            if y < top {
                drag(from: 0.45, to: 0.65)
            } else if y > upper {
                drag(from: 0.65, to: 0.45)
                if element.frame.minY == y { break }
            } else {
                break
            }
        }
        return element.isHittable
    }

    private func blocked(_ reason: String) -> Error {
        capture("blocked")
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "blocked-tree"
        tree.lifetime = .keepAlways
        add(tree)
        return JourneyBlocked(reason: reason)
    }

    private func capture(_ name: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        shots += 1
        let name = String(format: "%02d-%@", shots, name)
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["JOURNEY_SHOTS"] {
            let url = URL(fileURLWithPath: folder).appendingPathComponent("\(name).png")
            XCTAssertNoThrow(try screenshot.pngRepresentation.write(to: url), "Writing \(url.path)")
        }
    }
}

private struct JourneyBlocked: Error, CustomStringConvertible {
    let reason: String
    var description: String { "The journey stopped: \(reason)" }
}

/// The demo's 일정, after now in this week: on a Saturday, Sunday 08:00–18:00; on another day before Sunday,
/// the next day 08:00–22:00; before 10:00 on a Sunday, that day 11:00–18:00. A later Sunday has no day left.
private struct DemoEvent {
    static let title = "가족 행사"
    static let category = "가족"

    let day: Date
    let startHour: Int
    let endHour: Int
    let dayName: String

    init(now: Date, calendar: Calendar) throws {
        let weekday = calendar.component(.weekday, from: now)
        let sundayMorning = weekday == 1 && calendar.component(.hour, from: now) < 10
        if weekday == 1, !sundayMorning { throw XCTSkip("A Sunday has no whole day left in this week") }
        day = calendar.date(byAdding: .day, value: sundayMorning ? 0 : 1, to: calendar.startOfDay(for: now))!
        startHour = sundayMorning ? 11 : 8
        endHour = weekday == 7 || sundayMorning ? 18 : 22
        dayName = ["일요일", "월요일", "화요일", "수요일", "목요일", "금요일", "토요일"][calendar.component(.weekday, from: day) - 1]
    }
}
