import XCTest

@MainActor
final class Phase8BDataSafetyUITests: XCTestCase {
    nonisolated(unsafe) private var app: XCUIApplication!

    nonisolated override func setUpWithError() throws {
        continueAfterFailure = false
        app = MainActor.assumeIsolated {
            let application = XCUIApplication()
            application.launchArguments = [
                "-uiTestingInMemoryStore",
                "-phase8bDataSafetyUITestFixture",
                "-AppleLanguages", "(ko)",
                "-AppleLocale", "ko_KR",
            ]
            return application
        }
    }

    func testHealthyDataSafetySurfaceAndReadOnlyDiagnostics() {
        app.launch()

        XCTAssertTrue(app.navigationBars["백업"].waitForExistence(timeout: 8))
        XCTAssertTrue(find("data-safety.screen").exists)
        XCTAssertTrue(find("data-safety.status").exists)
        XCTAssertTrue(find("data-safety.checkpoint").exists)
        XCTAssertTrue(find("data-safety.export").exists)
        XCTAssertTrue(find("data-safety.restore").exists)
        XCTAssertFalse(find("data-safety.recovery-capture").exists)

        find("data-safety.show-status").tap()
        XCTAssertTrue(app.navigationBars["데이터 상태"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Marune은 진단 중 데이터를 자동으로 수정하거나 추측하지 않습니다."].exists)
        XCTAssertFalse(app.buttons["자동 복구"].exists)
    }

    func testInternalCheckpointSuccess() {
        app.launch()
        let button = find("data-safety.checkpoint")
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        button.tap()
        XCTAssertTrue(app.staticTexts["백업을 만들었어요."].waitForExistence(timeout: 8))
    }

    func testPortableBackupUsesSystemExporter() {
        app.launch()
        let button = find("data-safety.export")
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        button.tap()
        XCTAssertTrue(app.buttons["저장"].waitForExistence(timeout: 8))
        app.buttons["저장"].tap()

        XCTAssertTrue(button.waitForExistence(timeout: 8))
        button.tap()
        XCTAssertTrue(
            app.buttons["저장"].waitForExistence(timeout: 8),
            "A second portable backup must not collide with the first staged package."
        )
    }

    func testRestoreImportUsesSystemImporter() {
        app.launch()
        let button = find("data-safety.restore")
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        button.tap()
        XCTAssertTrue(app.searchFields["검색"].waitForExistence(timeout: 8))
    }

    func testEligibleRestoreCandidateReviewAndApprovalBoundary() {
        launch(with: "-phase8bDataSafetyEligibleCandidate")
        XCTAssertTrue(app.navigationBars["백업 검토"].waitForExistence(timeout: 8))
        app.swipeUp()
        XCTAssertTrue(find("data-safety.restore-replace-warning").exists)
        XCTAssertTrue(app.buttons["data-safety.approve-restore"].isEnabled)
    }

    func testRestoreCandidateShowsRequiredRecordCounts() {
        launch(with: "-phase8bDataSafetyEligibleCandidate")
        XCTAssertTrue(app.navigationBars["백업 검토"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["프로젝트"].exists)
        XCTAssertTrue(app.staticTexts["할 일"].exists)
        XCTAssertTrue(app.staticTexts["루틴"].exists)
        XCTAssertTrue(app.staticTexts["일정"].exists)
        XCTAssertTrue(app.staticTexts["실행 기록"].exists)
        XCTAssertTrue(app.staticTexts["실행 세션"].exists)
        XCTAssertTrue(app.staticTexts["목표"].exists)
        XCTAssertTrue(app.staticTexts["변경 기록"].exists)
    }

    func testIneligibleRestoreCandidateDisablesApproval() {
        launch(with: "-phase8bDataSafetyIneligibleCandidate")
        XCTAssertTrue(app.navigationBars["백업 검토"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["불가"].exists)
        XCTAssertFalse(app.buttons["data-safety.approve-restore"].isEnabled)
    }

    func testStaleRestoreExplainsFreshReview() {
        launch(with: "-phase8bDataSafetyStale")
        XCTAssertTrue(app.staticTexts["백업을 검토한 뒤 데이터가 바뀌었어요. 다시 검토해 주세요."].waitForExistence(timeout: 8))
    }

    func testPreparedRestoreRequiresRestartAndOffersCancel() {
        launch(with: "-phase8bDataSafetyPrepared")
        XCTAssertTrue(find("data-safety.restore-prepared").waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["앱을 완전히 닫았다가 다시 열면 복원돼요. 그때까지는 데이터를 바꿀 수 없어요."].exists)
        XCTAssertTrue(find("data-safety.cancel-restore").exists)
    }

    func testRestoreSuccessShowsCountsIntegrityAndRetention() {
        launch(with: "-phase8bDataSafetyRestoreSuccess")
        XCTAssertTrue(find("data-safety.restore-success").waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["복원 전 데이터는 따로 보관돼 있어요."].exists)
        let count = find("data-safety.restore-count")
        XCTAssertTrue(count.exists)
        XCTAssertEqual(count.value as? String, "17개")
    }

    func testRestoreFailureExplainsPreviousRealityWasKept() {
        launch(with: "-phase8bDataSafetyRestoreFailure")
        XCTAssertTrue(find("data-safety.restore-failure").waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["기존 데이터는 그대로예요. 다른 백업을 선택하거나 데이터 상태를 확인해 주세요."].exists)
        XCTAssertTrue(find("data-safety.restore-after-failure").exists)
    }

    func testWarningIntegrityStateRemainsReadable() {
        launch(with: "-phase8bDataSafetyWarning")
        XCTAssertTrue(app.staticTexts["확인 필요"].waitForExistence(timeout: 8))
        XCTAssertTrue(find("data-safety.checkpoint").isEnabled)
        XCTAssertTrue(find("data-safety.show-status").isEnabled)
    }

    func testSafeModeDisablesNormalBackupAndOffersRecoveryCapture() {
        app.launchArguments.append("-phase8bDataSafetySafeMode")
        app.launch()

        XCTAssertTrue(app.navigationBars["백업"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["복구 필요"].waitForExistence(timeout: 3))
        XCTAssertFalse(find("data-safety.checkpoint").isEnabled)
        XCTAssertFalse(find("data-safety.export").isEnabled)
        XCTAssertTrue(find("data-safety.recovery-capture").isEnabled)
        XCTAssertTrue(find("data-safety.restore").isEnabled)
    }

    func testSafeModePreservesReadOnlyDiagnosticsAndRestore() {
        app.launchArguments.append("-phase8bDataSafetySafeMode")
        app.launch()
        XCTAssertTrue(find("data-safety.show-status").waitForExistence(timeout: 8))
        XCTAssertTrue(find("data-safety.show-status").isEnabled)
        XCTAssertTrue(find("data-safety.restore").isEnabled)
    }

    func testRecoveryCaptureWarnsThatItIsNotRestorable() {
        app.launchArguments.append("-phase8bDataSafetySafeMode")
        app.launch()
        let button = find("data-safety.recovery-capture")
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        button.tap()
        XCTAssertTrue(app.staticTexts["복구 보관본을 만들었어요. 일반 복원에는 쓸 수 없어요."].waitForExistence(timeout: 8))
    }

    func testBlockedWriteExplanationIsUserFacing() {
        app.launchArguments.append(contentsOf: [
            "-phase8bDataSafetySafeMode",
            "-phase8bDataSafetyBlockedWrite",
        ])
        app.launch()
        XCTAssertTrue(app.staticTexts["지금은 데이터를 바꿀 수 없어요."].waitForExistence(timeout: 8))
    }

    func testBootstrapRecoveryIsFailClosedAndHidesInternalPaths() {
        app.launchArguments = [
            "-uiTestingInMemoryStore",
            "-phase8bBootstrapRecoveryUITestFixture",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
        ]
        app.launch()
        XCTAssertTrue(find("bootstrap-recovery.screen").waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["저장된 데이터를 확인하지 못해서 지금은 데이터를 바꿀 수 없어요."].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '/private/'")).firstMatch.exists)
    }

    func testCandidateReviewHidesInternalIdentifiersDigestsAndPaths() {
        launch(with: "-phase8bDataSafetyEligibleCandidate")
        XCTAssertTrue(app.navigationBars["백업 검토"].waitForExistence(timeout: 8))
        for forbidden in ["fixture-package-root", "fixture-content-root", "/private/fixture", "00000000-0000"] {
            XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", forbidden)).firstMatch.exists)
        }
    }

    private func launch(with argument: String) {
        app.launchArguments.append(argument)
        app.launch()
    }

    private func find(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }
}
