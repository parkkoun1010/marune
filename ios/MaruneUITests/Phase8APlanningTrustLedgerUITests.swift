import XCTest

final class Phase8APlanningTrustLedgerUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-phase8aTrustLedgerUITestFixture",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
        ]
    }

    func testMigrationEmptyStateExplainsProspectiveHistory() {
        app.launchArguments.append("-phase8aTrustLedgerEmpty")
        app.launch()
        XCTAssertTrue(find("trust-ledger-empty").waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["적용한 계획 변경이 이 기기에 기록돼요."].exists)
    }

    func testEventKindsCorruptionAndReadOnlyDetails() {
        launchLedger()
        for title in [
            "목표 변경", "계획 적용", "다시 세운 계획 적용", "일정 직접 변경",
            "실행 결과 기록", "예상 시간 조정", "계획 기준 변경", "읽을 수 없는 기록",
        ] {
            // The eight rows do not all fit on one screen with the Marune fonts.
            let row = app.staticTexts[title]
            reveal(row)
            XCTAssertTrue(row.waitForExistence(timeout: 3), "Missing \(title)")
        }
        XCTAssertTrue(find("trust-ledger-corrupt-event").exists)

        let replan = app.staticTexts["다시 세운 계획 적용"]
        for _ in 0..<5 where !replan.exists || !replan.isHittable {
            app.swipeDown()
        }
        replan.tap()
        XCTAssertTrue(find("trust-ledger-event-detail").waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["다시 계획한 이유 · 필수 작업 시간 부족"].exists)
        XCTAssertTrue(app.staticTexts["계획을 세운 이유 · 필수 약속 보호"].exists)
        XCTAssertFalse(app.buttons["편집"].exists)
        XCTAssertFalse(app.buttons["삭제"].exists)
        XCTAssertFalse(app.buttons["되돌리기"].exists)
        XCTAssertFalse(app.buttons["다시 적용"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "fingerprint")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "00000000-")).firstMatch.exists)
    }

    func testPaginationLoadsOlderEventsWithoutEagerlyShowingAllRows() {
        launchLedger()
        XCTAssertFalse(app.staticTexts["실행 기록"].exists)
        let loadMore = find("trust-ledger-load-more")
        reveal(loadMore)
        XCTAssertTrue(loadMore.waitForExistence(timeout: 3))
        loadMore.tap()
        for _ in 0..<15 where !app.staticTexts["실행 기록"].exists {
            app.swipeUp()
        }
        XCTAssertTrue(app.staticTexts["실행 기록"].waitForExistence(timeout: 5))
        XCTAssertFalse(find("trust-ledger-load-more").exists)
    }

    private func launchLedger() {
        app.launch()
        XCTAssertTrue(app.navigationBars["변경 기록"].waitForExistence(timeout: 8))
        XCTAssertTrue(find("trust-ledger-list").waitForExistence(timeout: 5))
    }

    private func find(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    private func reveal(_ element: XCUIElement) {
        for _ in 0..<15 where !element.exists || !element.isHittable {
            app.swipeUp()
        }
    }

}
