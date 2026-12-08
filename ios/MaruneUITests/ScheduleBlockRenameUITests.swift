import XCTest

/// 박건, 2026-11-27: a block's detail renames the task, 일정, or routine the block is for from its title
/// ("응, 바로 고치게"), and every block of it takes the new name ("응, 모두 따라"). Since 2026-12-02 the
/// title itself is the field, and no sheet comes up. In `-directAddPinnedPlanUITestFixture` 자료 조사 is
/// a 할 일 and 스트레칭 a routine, and `-directAddAppleEventUITestFixture` adds 팀 회의, an Apple Calendar
/// event.
@MainActor
final class ScheduleBlockRenameUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-directAddUITestFixture", "-directAddPinnedPlanUITestFixture", "-directAddAppleEventUITestFixture",
            "-today.dayStyle", "list",
        ]
        app.launch()
    }

    /// The title turns into a field on the current name, right in the detail, with the keyboard up and
    /// the cursor at the end, and the rest of the detail waits. 취소 gives the old name back, and 저장
    /// renames the task: the header says the new name at once, and once the detail closes the calendar
    /// and Now do.
    func testATaskPieceIsRenamedFromItsDetail() {
        openDetail(of: "자료 조사")
        capture("task-header")
        let title = app.buttons["scheduleCalendar.detail.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3), "The title of a task's time is a button")
        XCTAssertEqual(title.label, "자료 조사")
        let titleFrame = title.frame
        title.tap()

        XCTAssertTrue(field.waitForExistence(timeout: 3), "A tap edits the title")
        XCTAssertFalse(title.exists, "The field is in the title's place")
        XCTAssertTrue(app.navigationBars["일정 상세"].exists, "No sheet comes up")
        XCTAssertFalse(app.navigationBars["이름"].exists, "No sheet comes up")
        XCTAssertEqual(field.frame.minX, titleFrame.minX, accuracy: 2)
        XCTAssertEqual(field.frame.minY, titleFrame.minY, accuracy: 6)
        XCTAssertEqual(field.value as? String, "자료 조사", "The field opens on the current name")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "The keyboard is up")
        let date = app.buttons["scheduleCalendar.detail.editDate"]
        let close = app.buttons["scheduleCalendar.detail.close"]
        XCTAssertFalse(date.isEnabled, "The rest of the detail waits")
        XCTAssertFalse(close.isEnabled)
        capture("title-field")
        // The field has the keyboard without a tap on it, and the cursor is at the end.
        field.typeText(" 둘")
        XCTAssertEqual(field.value as? String, "자료 조사 둘", "The cursor is at the end")
        app.buttons["scheduleCalendar.detail.titleEditor.cancel"].tap()
        waitForTheEditingToEnd()
        XCTAssertEqual(title.label, "자료 조사", "취소 gives the old name back")
        XCTAssertTrue(date.isEnabled)
        XCTAssertTrue(close.isEnabled)
        XCTAssertTrue(app.buttons["scheduleCalendar.detail.category"].isEnabled)

        // 저장 on the same name only ends the editing.
        title.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, "자료 조사", "What 취소 dropped is gone")
        app.buttons["scheduleCalendar.detail.titleEditor.save"].tap()
        waitForTheEditingToEnd()
        XCTAssertEqual(title.label, "자료 조사")

        title.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        replaceName(with: "자료 정리")
        app.buttons["scheduleCalendar.detail.titleEditor.save"].tap()
        waitForTheEditingToEnd()

        waitForLabel(title, "자료 정리")
        XCTAssertTrue(app.navigationBars["일정 상세"].exists, "The detail stays open")
        capture("task-header-renamed")
        find("scheduleCalendar.detail.close").tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(planBlock("자료 정리").waitForExistence(timeout: 5), "The calendar shows the new name")
        XCTAssertFalse(planBlock("자료 조사").exists)
        bringIntoView(planBlock("자료 정리"))
        capture("task-calendar-renamed")

        // Now is Today's 일 since 2026-11-28.
        app.segmentedControls["scheduleCalendar.mode"].buttons["일"].tap()
        XCTAssertTrue(nowBlock("자료 정리").waitForExistence(timeout: 5), "Now shows the new name")
        XCTAssertFalse(nowBlock("자료 조사").exists)
    }

    /// The routine's occurrence: the keyboard's return renames the routine. A name of only spaces is
    /// refused with the routine editor's words under the field, which stays open with the keyboard up.
    /// The detail closed by a swipe leaves the calendar with the new name.
    func testARoutineOccurrenceIsRenamedFromItsDetail() {
        openDetail(of: "스트레칭")
        capture("routine-header")
        let title = app.buttons["scheduleCalendar.detail.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3), "The title of a routine's occurrence is a button")
        title.tap()

        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertEqual(field.value as? String, "스트레칭")
        replaceName(with: "목 스트레칭")
        field.typeText("\n")
        waitForTheEditingToEnd()
        waitForLabel(title, "목 스트레칭")
        capture("routine-header-renamed")

        let refusal = find("scheduleCalendar.detail.titleEditor.error")
        title.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        replaceName(with: "  ")
        app.buttons["scheduleCalendar.detail.titleEditor.save"].tap()
        XCTAssertTrue(refusal.waitForExistence(timeout: 5), "A name of only spaces is refused")
        XCTAssertEqual(refusal.label, "루틴 제목을 입력해 주세요.")
        XCTAssertFalse(app.alerts.firstMatch.exists, "The words are in the detail")
        XCTAssertTrue(field.exists, "The title stays a field")
        capture("routine-name-refused")
        // The keyboard's return is refused the same way, and the field has the keyboard again after it.
        field.typeText("\n")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertTrue(refusal.exists)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "The keyboard is up")
        field.typeText("목")
        XCTAssertTrue(refusal.waitForNonExistence(timeout: 3), "Typing takes the words away")
        app.buttons["scheduleCalendar.detail.titleEditor.cancel"].tap()
        waitForTheEditingToEnd()
        XCTAssertEqual(title.label, "목 스트레칭", "The name stays")

        let bar = app.navigationBars["일정 상세"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        bar.press(forDuration: 0.1, thenDragTo: bar.withOffset(CGVector(dx: 0, dy: 600)))
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(planBlock("목 스트레칭").waitForExistence(timeout: 5), "The calendar shows the new name")
        XCTAssertFalse(planBlock("스트레칭").exists)
        bringIntoView(planBlock("목 스트레칭"))
        capture("routine-calendar-renamed")
    }

    /// An Apple Calendar event's name is not Marune's: its title is plain text, and a tap on it opens
    /// nothing. A task's time in the same calendar has the button.
    func testAnAppleCalendarEventKeepsAPlainTitle() {
        openDetail(of: "팀 회의")
        let title = find("scheduleCalendar.detail.title")
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertEqual(title.label, "팀 회의")
        XCTAssertFalse(app.buttons["scheduleCalendar.detail.title"].waitForExistence(timeout: 2))
        capture("apple-header")
        title.tap()
        XCTAssertFalse(field.waitForExistence(timeout: 1), "A tap opens nothing")
        find("scheduleCalendar.detail.close").tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForNonExistence(timeout: 5))

        openDetail(of: "자료 조사")
        XCTAssertTrue(app.buttons["scheduleCalendar.detail.title"].waitForExistence(timeout: 3))
    }

    /// The title while it is edited.
    private var field: XCUIElement { find("scheduleCalendar.detail.titleEditor.field") }

    /// Replaces the field's text with `name`, from its end, and saves nothing.
    private func replaceName(with name: String) {
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 16))
        field.typeText(name)
    }

    /// The field is the title again, and the keyboard is gone.
    private func waitForTheEditingToEnd() {
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "The title is a title again")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "The keyboard closes")
    }

    /// Opens the calendar, Today's since 2026-11-28, in 주, where a block reads as Plan's calendar's
    /// did, and the detail of the block whose label starts with `title`.
    private func openDetail(of title: String) {
        let today = find("core.tab.now")
        if today.waitForExistence(timeout: 5), !today.isSelected { today.tap() }
        let week = app.segmentedControls["scheduleCalendar.mode"].buttons["주"]
        XCTAssertTrue(week.waitForExistence(timeout: 5))
        if !week.isSelected { week.tap() }
        let block = planBlock(title)
        XCTAssertTrue(block.waitForExistence(timeout: 5), "No block \(title)")
        // 주 opens two hours before now, so a block late in the day can sit under the tab bar.
        bringIntoView(block)
        block.tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForExistence(timeout: 3))
    }

    /// Drags the week up, from the middle of its timeline (its hour rail is outside its scroll), until
    /// `block` sits above the tab bar, so a capture shows it.
    private func bringIntoView(_ block: XCUIElement) {
        let bottom = app.windows.firstMatch.frame.maxY - 160
        for _ in 0..<6 where block.frame.maxY > bottom {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.7))
            start.press(
                forDuration: 0.05,
                thenDragTo: start.withOffset(CGVector(dx: 0, dy: -200)),
                withVelocity: .slow,
                thenHoldForDuration: 0.2
            )
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        XCTAssertLessThanOrEqual(block.frame.maxY, bottom, "The block is on screen")
    }

    private func planBlock(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'scheduleCalendar.block.' AND label BEGINSWITH %@", "\(title),"
        )).firstMatch
    }

    /// A row of Today's 일, the old Now: since 2026-11-28 the row holds the identifier and the button
    /// in it the label.
    private func nowBlock(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'core.now.block.'"
        )).containing(NSPredicate(format: "label BEGINSWITH %@", "\(title),")).firstMatch
    }

    private func waitForLabel(_ element: XCUIElement, _ label: String) {
        let renamed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [renamed], timeout: 8), .completed, "The title is \(element.label)")
    }

    private func find(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "rename-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
