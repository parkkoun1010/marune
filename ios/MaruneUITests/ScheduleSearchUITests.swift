import XCTest

/// 박건, 2026-12-03: Today's search finds an 일정, a 계획, a 루틴's occurrence, or a 메모 by a part of its
/// name. In the showcase 보고서 초안 is past (twice), 보고서 마무리 and 보고서 제출 are still to come, and
/// 제주 여행 is a 메모 of three days.
@MainActor
final class ScheduleSearchUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-uiTestingInMemoryStore", "-todayShowcase", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR",
        ]
        app.launch()
    }

    func testSearchFindsABlockAndOpensItsDetail() {
        let search = app.buttons["core.now.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        XCTAssertEqual(search.label, "검색")
        let add = app.buttons["directAdd.open"]
        XCTAssertTrue(add.exists)
        XCTAssertLessThanOrEqual(search.frame.maxX, add.frame.minX + 1, "The search is left of +")
        capture("today")
        search.tap()

        let field = app.textFields["scheduleSearch.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.placeholderValue, "일정, 할 일, 메모 찾기")
        XCTAssertFalse(app.buttons["scheduleSearch.clear"].exists, "An empty field has nothing to clear")
        capture("opened")

        // The field has the focus, so typing needs no tap on it.
        app.typeText("보고서")
        let closing = result("보고서 마무리")
        let handIn = result("보고서 제출")
        let draft = result("보고서 초안")
        XCTAssertTrue(closing.waitForExistence(timeout: 5))
        XCTAssertTrue(handIn.exists)
        XCTAssertTrue(draft.exists)
        XCTAssertEqual(results("보고서 초안").count, 2)
        XCTAssertFalse(result("친구 저녁").exists, "A block without the word is left out")
        let past = app.staticTexts["지난 일정"]
        XCTAssertTrue(app.staticTexts["다가오는 일정"].exists)
        XCTAssertTrue(past.exists)
        let order = [closing.frame.minY, handIn.frame.minY, past.frame.minY, draft.frame.minY]
        XCTAssertEqual(order, order.sorted(), "What is to come, nearest first, is above what is past")
        capture("results")

        app.buttons["scheduleSearch.clear"].tap()
        XCTAssertTrue(closing.waitForNonExistence(timeout: 5), "A cleared field lists nothing")
        XCTAssertFalse(past.exists)
        XCTAssertFalse(app.staticTexts["찾은 것이 없어요"].exists, "Nothing typed says nothing")
        capture("empty")
        // Clearing keeps the focus, so the next word is typed at once.
        app.typeText("보고서")
        XCTAssertTrue(handIn.waitForExistence(timeout: 5))

        handIn.tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForExistence(timeout: 5), "A tap opens the detail")
        XCTAssertEqual(find("scheduleCalendar.detail.title").label, "보고서 제출")
        capture("detail")

        // After a change the results read again, under the same word.
        app.buttons["scheduleCalendar.detail.cancelPlan"].tap()
        app.alerts.buttons["계획 취소"].tap()
        XCTAssertTrue(app.navigationBars["일정 상세"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(handIn.waitForNonExistence(timeout: 5), "A cancelled block is no longer found")
        XCTAssertTrue(closing.exists, "The rest stays")
        XCTAssertEqual(field.value as? String, "보고서")

        // A 메모 gives its dates.
        app.buttons["scheduleSearch.clear"].tap()
        app.typeText("제주")
        let trip = result("제주 여행")
        XCTAssertTrue(trip.waitForExistence(timeout: 5))
        XCTAssertTrue(trip.label.hasPrefix("제주 여행, 메모, "), trip.label)
        XCTAssertFalse(app.staticTexts["다가오는 일정"].exists, "One part alone has no header above it")
        capture("memo")

        app.typeText(" 없는말")
        XCTAssertTrue(app.staticTexts["찾은 것이 없어요"].waitForExistence(timeout: 5))
        XCTAssertFalse(trip.exists)
        capture("nothing")

        app.buttons["scheduleSearch.close"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertTrue(search.isHittable, "Today is back")
    }

    private func results(_ title: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'scheduleSearch.result.' AND label BEGINSWITH %@", "\(title),"
        ))
    }

    private func result(_ title: String) -> XCUIElement { results(title).firstMatch }

    private func find(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "search-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
