import XCTest

/// 2026-11-27: a block's detail changes the 카테고리 of the task or the routine the block is for, from a
/// menu on the 카테고리 under its title. In `-directAddPinnedPlanUITestFixture` 자료 조사 is a 할 일 of
/// 창작 (blue), 스트레칭 a routine of 건강 (orange), and 믹스 다듬기 and 독서 연습 are a 할 일 and a
/// routine of 앨범 데모 완성, which decides their 카테고리.
@MainActor
final class ScheduleBlockCategoryUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-directAddUITestFixture", "-directAddTimeChangeUITestFixture",
            "-directAddPinnedPlanUITestFixture",
        ]
        app.launch()
    }

    /// The menu lists 창작 and 건강 in 관리's order, each with its tile, 창작 checked. 건강 moves the task:
    /// the header says 건강 at once, and once the detail closes the block is 건강's orange.
    func testATaskPiecesCategoryChangesInItsDetail() {
        openDetail(of: "자료 조사")
        capture("task-header")
        let category = app.buttons["scheduleCalendar.detail.category"]
        XCTAssertTrue(category.waitForExistence(timeout: 3), "The 카테고리 is a menu")
        XCTAssertEqual(category.value as? String, "창작")
        // The title is edited in place since 2026-12-02, and opens no menu; 취소 ends it.
        let title = app.buttons["scheduleCalendar.detail.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.tap()
        XCTAssertFalse(app.buttons["건강"].waitForExistence(timeout: 1), "Only the 카테고리 opens the menu")
        let field = find("scheduleCalendar.detail.titleEditor.field")
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        app.buttons["scheduleCalendar.detail.titleEditor.cancel"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))

        category.tap()
        let creative = app.buttons["창작"]
        let health = app.buttons["건강"]
        XCTAssertTrue(health.waitForExistence(timeout: 3))
        XCTAssertLessThan(creative.frame.minY, health.frame.minY, "창작, then 건강")
        XCTAssertTrue(creative.isSelected, "The current one is checked")
        XCTAssertFalse(health.isSelected)
        let menu = app.screenshot()
        XCTAssertGreaterThan(
            menu.pixelCount(near: overMidnight(CategoryColors.blue), in: creative.frame), 100, "창작 has its tile"
        )
        XCTAssertGreaterThan(
            menu.pixelCount(near: overMidnight(CategoryColors.orange), in: health.frame), 100, "건강 has its tile"
        )
        capture("menu")
        health.tap()

        waitForValue(category, "건강")
        XCTAssertTrue(app.navigationBars["일정 상세"].exists, "The detail stays open")
        capture("task-header-changed")
        find("scheduleCalendar.detail.close").tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForNonExistence(timeout: 5))
        waitForFill(
            of: "자료 조사",
            overMidnight(CategoryColors.orange, 0.30),
            notOld: overMidnight(CategoryColors.blue, 0.30)
        )
        capture("task-plan-after")
    }

    /// The routine's occurrence: 창작 moves the routine, and the detail closed by a swipe leaves its block
    /// in 창작's blue.
    func testARoutinesCategoryChangesInItsOccurrencesDetail() {
        openDetail(of: "스트레칭")
        capture("routine-header")
        let category = app.buttons["scheduleCalendar.detail.category"]
        XCTAssertTrue(category.waitForExistence(timeout: 3), "The 카테고리 is a menu")
        XCTAssertEqual(category.value as? String, "건강")

        category.tap()
        let creative = app.buttons["창작"]
        XCTAssertTrue(creative.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["건강"].isSelected)
        creative.tap()

        waitForValue(category, "창작")
        capture("routine-header-changed")
        let bar = app.navigationBars["일정 상세"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        bar.press(forDuration: 0.1, thenDragTo: bar.withOffset(CGVector(dx: 0, dy: 600)))
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForNonExistence(timeout: 5))
        waitForFill(
            of: "스트레칭",
            overMidnight(CategoryColors.blue, 0.52),
            notOld: overMidnight(CategoryColors.orange, 0.52)
        )
        capture("routine-plan-after")
    }

    /// A plan whose 카테고리 its project decides shows it with its tile and no menu: 믹스 다듬기, a 할 일 of
    /// 앨범 데모 완성, and 독서 연습, its routine. 자료 조사, a 할 일 of its own, has the menu.
    func testACategoryItsProjectDecidesHasNoMenu() {
        for (title, name) in [("믹스 다듬기", "locked-task"), ("독서 연습", "locked-routine")] {
            openDetail(of: title)
            let category = find("scheduleCalendar.detail.category")
            XCTAssertTrue(category.waitForExistence(timeout: 3), "\(title) shows its 카테고리")
            XCTAssertTrue(category.label.contains("창작"), category.label)
            XCTAssertFalse(
                app.buttons["scheduleCalendar.detail.category"].waitForExistence(timeout: 2),
                "\(title)'s 카테고리 is its project's"
            )
            capture(name)
            find("scheduleCalendar.detail.close").tap()
            XCTAssertTrue(app.navigationBars["일정 상세"].waitForNonExistence(timeout: 5))
        }
        openDetail(of: "자료 조사")
        XCTAssertTrue(
            app.buttons["scheduleCalendar.detail.category"].waitForExistence(timeout: 3),
            "A 할 일 of its own has the menu"
        )
    }

    /// Opens the calendar, Today's since 2026-11-28, in 주, where a block is filled as Plan's calendar
    /// filled it, and the detail of the block whose label starts with `title`.
    private func openDetail(of title: String) {
        let today = find("core.tab.now")
        if today.waitForExistence(timeout: 5), !today.isSelected { today.tap() }
        let week = app.segmentedControls["scheduleCalendar.mode"].buttons["주"]
        XCTAssertTrue(week.waitForExistence(timeout: 5))
        if !week.isSelected { week.tap() }
        let block = planBlock(title)
        XCTAssertTrue(block.waitForExistence(timeout: 5), "No block \(title)")
        block.tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForExistence(timeout: 3))
    }

    private func planBlock(_ title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'scheduleCalendar.block.' AND label BEGINSWITH %@", "\(title),"
        )).firstMatch
    }

    /// Waits for Plan to draw the block of `title` filled with `color` and no longer with `old`.
    private func waitForFill(
        of title: String,
        _ color: (Double, Double, Double),
        notOld old: (Double, Double, Double)
    ) {
        let block = planBlock(title)
        XCTAssertTrue(block.waitForExistence(timeout: 5))
        var counts = (new: 0, old: 0)
        for _ in 0..<12 {
            let frame = block.frame.insetBy(dx: 2, dy: 2)
            let shot = XCUIScreen.main.screenshot()
            counts = (shot.pixelCount(near: color, in: frame), shot.pixelCount(near: old, in: frame))
            if counts.new > 400, counts.old < 50 { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTFail("The \(title) block is not in its new 카테고리's color: \(counts)")
    }

    private func waitForValue(_ element: XCUIElement, _ value: String) {
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", value), object: element
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [changed], timeout: 8), .completed,
            "The 카테고리 is \(element.value as? String ?? "nothing")"
        )
    }

    private func find(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "category-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
