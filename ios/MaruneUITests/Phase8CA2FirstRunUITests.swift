import XCTest

@MainActor
final class Phase8CA2FirstRunUITests: XCTestCase {
    private struct ScreenFixture {
        let name: String
        let variant: String
        let expectedIdentifier: String
    }

    private let screens: [ScreenFixture] = [
        .init(name: "01-chapter-0", variant: "introduction", expectedIdentifier: "firstRun.introduction"),
        .init(name: "02-acquisition-choice", variant: "acquisitionChoice", expectedIdentifier: "firstRun.acquisitionChoice"),
        .init(name: "03-sleep-every-day", variant: "sleepEvery", expectedIdentifier: "firstRun.sleepEditor"),
        .init(name: "04-sleep-weekday-weekend", variant: "sleepWeekdayWeekend", expectedIdentifier: "firstRun.sleepEditor"),
        .init(name: "05-sleep-custom", variant: "sleepCustom", expectedIdentifier: "firstRun.sleepEditor"),
        .init(name: "06-weekly-frame-after-sleep", variant: "weeklyAfterSleep", expectedIdentifier: "firstRun.fixedCommitmentPrompt"),
        .init(name: "07-fixed-commitment-travel-editor", variant: "fixedTravelEditor", expectedIdentifier: "firstRun.fixedCommitmentEditor"),
        .init(name: "08-weekly-frame-travel-gradient", variant: "weeklyAfterTravel", expectedIdentifier: "firstRun.fixedCommitmentPrompt"),
        .init(name: "09-life-maintenance-editor", variant: "dailyLifeEditor", expectedIdentifier: "firstRun.dailyPatternEditor"),
        .init(name: "10-weekly-frame-flexible-dinner", variant: "weeklyAfterDinner", expectedIdentifier: "firstRun.dailyPatternPrompt"),
        .init(name: "11-reality-review", variant: "realityReview", expectedIdentifier: "firstRun.realityReview"),
        .init(name: "12-life-area", variant: "lifeArea", expectedIdentifier: "firstRun.lifeArea"),
        .init(name: "13-project", variant: "project", expectedIdentifier: "firstRun.project"),
        .init(name: "14-routine", variant: "routine", expectedIdentifier: "firstRun.routine"),
        .init(name: "15-growing-life-structure", variant: "lifeMapGrowing", expectedIdentifier: "firstRun.routine"),
        .init(name: "16-life-structure-review", variant: "lifeStructureReview", expectedIdentifier: "firstRun.lifeStructureReview"),
        .init(name: "20-ready", variant: "ready", expectedIdentifier: "firstRun.ready"),
        .init(name: "21-now", variant: "now", expectedIdentifier: "core.tab.now"),
    ]

    func testControlledScreenshotSet() {
        for screen in screens {
            let app = launch(
                screen: screen.variant,
                expectedIdentifier: screen.expectedIdentifier
            )
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "Phase8C-A2-UXv2-\(screen.name)"
            attachment.lifetime = .keepAlways
            add(attachment)
            app.terminate()
        }
    }

    func testSmallPhoneRepresentativeScreenshot() {
        let app = launch(screen: "smallPhone", expectedIdentifier: "firstRun.sleepEditor")
        XCTAssertTrue(element("firstRun.dayPattern.mode", in: app).exists)
        XCTAssertTrue(element("firstRun.weeklyFrame", in: app).exists)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Phase8C-A2-UXv2-22-small-iphone"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testDayPatternModeUsesThreeExplicitSelectableButtons() {
        let app = launch(screen: "sleepEvery", expectedIdentifier: "firstRun.sleepEditor")
        let everyDay = app.buttons["firstRun.dayPattern.mode.everyDay"]
        let weekdayWeekend = app.buttons["firstRun.dayPattern.mode.weekdayWeekend"]
        let custom = app.buttons["firstRun.dayPattern.mode.custom"]

        XCTAssertTrue(everyDay.exists)
        XCTAssertTrue(weekdayWeekend.exists)
        XCTAssertTrue(custom.exists)
        XCTAssertEqual(everyDay.value as? String, "선택됨")

        weekdayWeekend.tap()
        XCTAssertEqual(weekdayWeekend.value as? String, "선택됨")
        XCTAssertEqual(everyDay.value as? String, "선택 안 됨")
    }

    func testFixedCommitmentWeekdayWeekendToCustomKeepsEditorAlive() {
        let app = launch(
            screen: "weeklyAfterSleep",
            expectedIdentifier: "firstRun.fixedCommitmentPrompt"
        )
        app.buttons["추가하기"].tap()
        waitFor("firstRun.fixedCommitmentEditor", in: app)

        app.buttons["firstRun.dayPattern.mode.weekdayWeekend"].tap()
        XCTAssertTrue(element("firstRun.dayPattern.row.1", in: app).waitForExistence(timeout: 3))
        app.buttons["firstRun.dayPattern.mode.custom"].tap()

        XCTAssertTrue(app.buttons["firstRun.weekday.2"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertFalse(element("firstRun.dayPattern.row.1", in: app).exists)
    }

    func testCalendarDenialContinuesWithOnlyMissingLifeFacts() {
        let app = launch(
            screen: "calendarPermission",
            additionalArguments: ["-phase8ca2CalendarDenied"]
        )
        tap("캘린더에서 시작", in: app)
        waitFor("firstRun.fixedCommitmentPrompt", in: app)
        XCTAssertFalse(element("firstRun.sleepEditor", in: app).exists)
        XCTAssertTrue(element("firstRun.weeklyFrame", in: app).exists)
        XCTAssertTrue(element("firstRun.weeklyFrame.entry.sleep.2", in: app).exists)
    }

    func testNonRecurringCalendarEventRequiresExplicitWeekdays() {
        let app = launch(
            screen: "calendarEventConfirmation",
            additionalArguments: ["-phase8ca2NonRecurringEvent"]
        )
        tap("평소에도 반복돼요", in: app)
        waitFor("firstRun.calendarEventRecurrenceEditor", in: app)
        tap(identifier: "firstRun.weekday.2", in: app)
        tap("이 반복 확인", in: app)
        waitFor("firstRun.fixedCommitmentPrompt", in: app)
        XCTAssertTrue(element("firstRun.weeklyFrame", in: app).exists)
        XCTAssertTrue(element("firstRun.weeklyFrame.entry.sleep.2", in: app).exists)
    }

    /// Slice 7 of the copy-once plan: after the life structure on the calendar path, First Run copies
    /// the calendars it chose, each into its 카테고리, and leaves out the series made into a 보호 일정.
    func testCalendarCopyStepCopiesTheChosenCalendarsThenReady() {
        let app = launch(screen: "calendarCopy")
        let next = app.buttons["calendarCopy.continue"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertTrue(element(containingLabel: "캘린더마다 카테고리를 골라 주세요", in: app).exists)
        XCTAssertFalse(next.isEnabled, "Each calendar needs a 카테고리")
        capture("calendar-copy-choose")

        tap(identifier: "calendarCopy.calendar.study.category", in: app)
        tap("학교", in: app)
        tap(identifier: "calendarCopy.calendar.life.category", in: app)
        tap("건강", in: app)
        XCTAssertTrue(next.isEnabled)
        tapElement(next, in: app, description: "다음")

        XCTAssertTrue(element(containingLabel: "보호 일정으로 만든 일정", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(element(containingLabel: "이대로 가져올까요?", in: app).exists)
        capture("calendar-copy-summary")
        tap(identifier: "calendarCopy.import", in: app)
        waitFor("calendarCopy.done", in: app)
        capture("calendar-copy-done")
        tap(identifier: "firstRun.calendarCopy.next", in: app)
        waitFor("firstRun.ready", in: app)
    }

    func testCalendarCopyStepCanBeLeftForLater() {
        let app = launch(screen: "calendarCopy")
        tap(identifier: "firstRun.calendarCopy.skip", in: app)
        waitFor("firstRun.ready", in: app)
        XCTAssertTrue(app.staticTexts["준비가 끝났어요."].exists)
    }

    func testSleepCustomModeHasThreeMultiDayRowsAndPreciseTimeValues() {
        let app = launch(screen: "sleepCustom", expectedIdentifier: "firstRun.sleepEditor")
        XCTAssertTrue(element("firstRun.dayPattern.row.0", in: app).exists)
        XCTAssertTrue(element("firstRun.dayPattern.row.1", in: app).exists)
        XCTAssertTrue(element("firstRun.dayPattern.row.2", in: app).exists)
        XCTAssertEqual(
            element("firstRun.dayPattern.row.0", in: app).value as? String,
            "01:00–08:00"
        )
        XCTAssertTrue(app.staticTexts["월·화·목"].exists)
        XCTAssertTrue(app.staticTexts["수·금"].exists)
        XCTAssertTrue(app.staticTexts["토·일"].exists)
    }

    func testLivingWeeklyFrameGrowsWithSemanticKinds() {
        let sleep = launch(screen: "weeklyAfterSleep", expectedIdentifier: "firstRun.fixedCommitmentPrompt")
        XCTAssertTrue(element("firstRun.weeklyFrame.entry.sleep.2", in: sleep).exists)
        XCTAssertFalse(element("firstRun.weeklyFrame.entry.fixedCommitment.2", in: sleep).exists)
        sleep.terminate()

        let travel = launch(screen: "weeklyAfterTravel", expectedIdentifier: "firstRun.fixedCommitmentPrompt")
        let commitment = element("firstRun.weeklyFrame.entry.fixedCommitment.2", in: travel)
        XCTAssertTrue(commitment.exists)
        XCTAssertTrue(commitment.label.contains("가기 전 이동 40분"))
        XCTAssertTrue(commitment.label.contains("끝난 뒤 이동 40분"))
        travel.terminate()

        let dinner = launch(screen: "weeklyAfterDinner", expectedIdentifier: "firstRun.dailyPatternPrompt")
        let flexible = element("firstRun.weeklyFrame.entry.flexibleLife.2", in: dinner)
        XCTAssertTrue(flexible.exists)
        XCTAssertTrue(flexible.label.contains("범위 안에서 1시간"))
    }

    func testFixedCommitmentTravelUsesInlineDurationPickers() {
        let app = launch(screen: "fixedTravelEditor", expectedIdentifier: "firstRun.fixedCommitmentEditor")
        XCTAssertEqual(app.textFields["firstRun.fixed.label"].value as? String, "수업")
        let startDate = element("firstRun.fixed.activeStartDate", in: app)
        XCTAssertTrue(startDate.exists)
        var revealAttempts = 0
        while !startDate.isHittable, revealAttempts < 8 {
            app.swipeUp()
            revealAttempts += 1
        }
        XCTAssertTrue(startDate.isHittable)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "FirstRun-fixed-active-period-dark-controls"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(element("firstRun.dayPattern.row.0.travelBefore", in: app).exists)
        XCTAssertEqual(
            element("firstRun.dayPattern.row.0.travelBefore", in: app).value as? String,
            "40분"
        )
        XCTAssertTrue(element("firstRun.dayPattern.row.1.travelAfter", in: app).exists)
        XCTAssertTrue(element("firstRun.weeklyFrame.entry.fixedCommitment.3", in: app).exists)
    }

    func testFixedCommitmentTravelBelongsToEachDayPatternRow() {
        let app = launch(
            screen: "fixedTravelEditor",
            expectedIdentifier: "firstRun.fixedCommitmentEditor"
        )

        let firstBefore = element("firstRun.dayPattern.row.0.travelBefore", in: app)
        let firstAfter = element("firstRun.dayPattern.row.0.travelAfter", in: app)
        let secondBefore = element("firstRun.dayPattern.row.1.travelBefore", in: app)
        let secondAfter = element("firstRun.dayPattern.row.1.travelAfter", in: app)

        XCTAssertTrue(firstBefore.waitForExistence(timeout: 5))
        XCTAssertEqual(firstBefore.value as? String, "40분")
        XCTAssertEqual(firstAfter.value as? String, "0분")
        XCTAssertEqual(secondBefore.value as? String, "0분")
        XCTAssertEqual(secondAfter.value as? String, "40분")
    }

    func testFlexibleLifeEditorIsExplicitAndNotFlattened() {
        let app = launch(screen: "dailyLifeEditor", expectedIdentifier: "firstRun.dailyPatternEditor")
        XCTAssertEqual(app.textFields["firstRun.daily.label"].value as? String, "저녁")
        XCTAssertTrue(app.buttons["범위 안 어디든"].exists)
        XCTAssertEqual(
            element("firstRun.dayPattern.row.0", in: app).value as? String,
            "18:30–20:00 · 범위 안에서 1시간"
        )
        XCTAssertTrue(element("firstRun.weeklyFrame.entry.flexibleLife.2", in: app).exists)
    }

    func testExactRealityOverlapWarningExplainsTravelCollisionWithoutBlocking() {
        let app = launch(screen: "overlapWarning", expectedIdentifier: "firstRun.dailyPatternPrompt")
        let warning = element("firstRun.realityOverlapWarning", in: app)

        XCTAssertTrue(warning.exists)
        XCTAssertTrue(warning.label.contains("화요일 12:00–13:00"))
        XCTAssertTrue(warning.label.contains("목요일 08:00–08:30"))
        var revealAttempts = 0
        while !warning.isHittable, revealAttempts < 8 {
            app.swipeUp()
            revealAttempts += 1
        }
        XCTAssertTrue(warning.isHittable)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "FirstRun-exact-Reality-overlap-warning"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertTrue(app.buttons["더 없어요"].exists)
    }

    func testRealityReviewItemOpensDetailAndDeletesInPlace() {
        let app = launch(screen: "realityReview", expectedIdentifier: "firstRun.realityReview")
        let dinner = element("firstRun.reality.item.meal.저녁", in: app)
        tapElement(dinner, in: app, description: "저녁 생활시간")
        XCTAssertTrue(app.navigationBars["생활시간 자세히 보기"].waitForExistence(timeout: 5))
        tap("삭제", in: app)
        waitFor("firstRun.realityReview", in: app)
        XCTAssertFalse(element("firstRun.reality.item.meal.저녁", in: app).exists)
    }

    func testRealityReviewEditSavesBackToTheSameReview() {
        let app = launch(screen: "realityReview", expectedIdentifier: "firstRun.realityReview")
        tapElement(
            element("firstRun.reality.item.fixedCommitment.수업", in: app),
            in: app,
            description: "수업 고정 일정"
        )
        XCTAssertTrue(app.navigationBars["생활시간 자세히 보기"].waitForExistence(timeout: 5))
        tap("수정", in: app)
        waitFor("firstRun.fixedCommitmentEditor", in: app)
        XCTAssertEqual(app.textFields["firstRun.fixed.label"].value as? String, "수업")
        tap(identifier: "firstRun.fixed.confirm", in: app)
        waitFor("firstRun.realityReview", in: app)
        XCTAssertTrue(element("firstRun.reality.item.fixedCommitment.수업", in: app).exists)
    }

    func testLifeStructureReviewRoutineOpensDirectEditorAndDeletesInPlace() {
        let app = launch(
            screen: "lifeStructureReview",
            expectedIdentifier: "firstRun.lifeStructureReview"
        )
        let routine = element("firstRun.lifeStructure.루틴.draft:exercise", in: app)
        tapElement(routine, in: app, description: "운동 루틴")
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 5))
        XCTAssertEqual(
            app.textFields["firstRun.lifeStructure.edit.title"].value as? String,
            "운동"
        )
        tap("이 항목 삭제", in: app)
        waitFor("firstRun.lifeStructureReview", in: app)
        XCTAssertFalse(element("firstRun.lifeStructure.루틴.draft:exercise", in: app).exists)
    }

    /// A device that stopped after its life structure, at or inside the goal chapter an older
    /// build had, opens Ready (step 1 S7).
    func testResumeAfterTheLifeStructureOpensReady() {
        let app = launch(screen: "resumeAfterLifeStructure", expectedIdentifier: "firstRun.ready")
        XCTAssertTrue(app.staticTexts["준비가 끝났어요."].exists)
        XCTAssertTrue(element("firstRun.ready.start", in: app).exists)
        XCTAssertFalse(element("firstRun.planningDirection", in: app).exists)
        XCTAssertFalse(element("firstRun.planningDirectionReview", in: app).exists)
    }

    /// A length kept free in a 생활 시간's range is at least 15 minutes, the one unit of
    /// 2026-11-25: set to 0 hours, it reads 15 minutes.
    func testFlexibleLengthIsAtLeastAQuarterHour() {
        let app = launch(screen: "dailyLifeEditor", expectedIdentifier: "firstRun.dailyPatternEditor")
        let length = element("firstRun.duration.그 안에서 필요한 시간", in: app)
        XCTAssertTrue(length.waitForExistence(timeout: 5))
        XCTAssertEqual(length.value as? String, "1시간")
        // The range's length comes before its clocks, so its hours are the first wheel.
        let hours = app.pickerWheels.element(boundBy: 0)
        var attempts = 0
        while !isWellInside(hours, in: app), attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        hours.adjust(toPickerWheelValue: "0")
        XCTAssertEqual(
            element("firstRun.dayPattern.row.0", in: app).value as? String,
            "18:30–20:00 · 범위 안에서 15분"
        )
    }

    func testStartingNewCommitmentClearsPreviousEditorDraft() {
        let app = launch(screen: "fixedDraftLeakEditor", expectedIdentifier: "firstRun.fixedCommitmentEditor")
        XCTAssertEqual(app.textFields["firstRun.fixed.label"].value as? String, "테스트 수업")
        tap(identifier: "firstRun.fixed.confirm", in: app)
        waitFor("firstRun.fixedCommitmentPrompt", in: app)
        tap("추가하기", in: app)
        waitFor("firstRun.fixedCommitmentEditor", in: app)

        let field = app.textFields["firstRun.fixed.label"]
        XCTAssertTrue(field.exists)
        XCTAssertNotEqual(field.value as? String, "테스트 수업")
        XCTAssertTrue(element("firstRun.dayPattern.row.0.travelToggle", in: app).exists)
        XCTAssertFalse(element("firstRun.dayPattern.row.0.travelBefore", in: app).exists)
        XCTAssertFalse(element("firstRun.weekday.2", in: app).exists)
    }

    func testCustomLifeAreaBecomesASelectedGridChip() {
        let app = launch(screen: "lifeArea", expectedIdentifier: "firstRun.lifeArea")
        let field = app.textFields["firstRun.area.custom"]
        field.tap()
        field.typeText("창작")
        tap(identifier: "firstRun.area.addCustom", in: app)

        let custom = app.buttons["firstRun.area.choice.창작"]
        XCTAssertTrue(custom.exists)
        XCTAssertEqual(custom.value as? String, "선택됨")
        XCTAssertTrue(app.buttons["선택 완료"].exists)

        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "FirstRun-custom-LifeArea-grid-chip"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testNewRealityEditorsCanCancelBackToTheirPrompt() {
        let fixed = launch(
            screen: "weeklyAfterSleep",
            expectedIdentifier: "firstRun.fixedCommitmentPrompt"
        )
        tap("추가하기", in: fixed)
        waitFor("firstRun.fixedCommitmentEditor", in: fixed)
        tap("추가 취소", in: fixed)
        waitFor("firstRun.fixedCommitmentPrompt", in: fixed)
        fixed.terminate()

        let daily = launch(
            screen: "weeklyAfterDinner",
            expectedIdentifier: "firstRun.dailyPatternPrompt"
        )
        tap("추가하기", in: daily)
        waitFor("firstRun.dailyPatternShape", in: daily)
        tap("생활시간 입력하기", in: daily)
        waitFor("firstRun.dailyPatternEditor", in: daily)
        tap("추가 취소", in: daily)
        waitFor("firstRun.dailyPatternPrompt", in: daily)
    }

    func testMissingFixedLabelExplainsAndFocusesTheInput() {
        let app = launch(
            screen: "fixedCommitmentEditor",
            expectedIdentifier: "firstRun.fixedCommitmentEditor"
        )

        tap(identifier: "firstRun.fixed.confirm", in: app)

        let error = element("firstRun.input.error.fixedLabel", in: app)
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertTrue(error.label.contains("일정 이름을 입력"))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    }

    func testUncommittedProjectAndRoutineTextCannotBeSilentlyDiscarded() {
        let project = launch(
            screen: "project",
            expectedIdentifier: "firstRun.project",
            additionalArguments: ["-phase8ca2FreshJourney"]
        )
        tap("지금은 없어요", in: project)
        waitFor("firstRun.project", in: project)
        XCTAssertTrue(element("firstRun.input.error.projectTitle", in: project).exists)
        project.terminate()

        let routine = launch(
            screen: "routine",
            expectedIdentifier: "firstRun.routine",
            additionalArguments: ["-phase8ca2FreshJourney"]
        )
        tap("지금은 없어요", in: routine)
        waitFor("firstRun.routine", in: routine)
        XCTAssertTrue(element("firstRun.input.error.routineTitle", in: routine).exists)
    }

    func testControlledQAResetStartsFreshManualJourneyAtSleepEditor() {
        let app = launch(screen: "introduction")
        tap("아직 잘 모르겠어요", in: app)
        waitFor("firstRun.reflection", in: app)
        tap("맞아요, 그런 적 있어요", in: app)
        waitFor("firstRun.promise", in: app)
        tap("내 생활 알려주기", in: app)
        waitFor("firstRun.acquisitionChoice", in: app)
        tap(identifier: "firstRun.acquisition.manual", in: app)

        waitFor("firstRun.sleepEditor", in: app)
        XCTAssertFalse(element("firstRun.weeklyFrame.entry.sleep.2", in: app).exists)
        XCTAssertFalse(element("firstRun.weeklyFrame.entry.calendarContext.4", in: app).exists)
        XCTAssertFalse(element("firstRun.fixedCommitmentPrompt", in: app).exists)
    }

    func testFreshSleepEditorAddsSleepToWeeklyFrameOnlyAfterConfirmation() {
        let app = launch(
            screen: "sleepEvery",
            expectedIdentifier: "firstRun.sleepEditor",
            additionalArguments: ["-phase8ca2FreshJourney"]
        )

        XCTAssertFalse(element("firstRun.weeklyFrame.entry.sleep.2", in: app).exists)
        tap(identifier: "firstRun.sleep.confirm", in: app)
        waitFor("firstRun.fixedCommitmentPrompt", in: app)
        XCTAssertTrue(element("firstRun.weeklyFrame.entry.sleep.2", in: app).exists)
    }

    func testManualFirstRunV2JourneyContinuesIntoHonestSameSessionCore() {
        let sessionID = UUID().uuidString.lowercased()
        let app = launch(
            screen: "introduction",
            additionalArguments: [
                "-phase8ca2FreshJourney",
                "-phase8ca2StoredJourney",
                "-phase8ca2QAStoreID", sessionID,
            ]
        )
        tap("아직 잘 모르겠어요", in: app)
        waitFor("firstRun.reflection", in: app)
        tap("맞아요, 그런 적 있어요", in: app)
        waitFor("firstRun.promise", in: app)
        tap("내 생활 알려주기", in: app)
        waitFor("firstRun.acquisitionChoice", in: app)
        tap(identifier: "firstRun.acquisition.manual", in: app)
        waitFor("firstRun.sleepEditor", in: app)
        tap(identifier: "firstRun.sleep.confirm", in: app)
        waitFor("firstRun.fixedCommitmentPrompt", in: app)
        tap("추가하기", in: app)
        waitFor("firstRun.fixedCommitmentEditor", in: app)
        let commitmentTitle = app.textFields["firstRun.fixed.label"]
        commitmentTitle.tap()
        commitmentTitle.typeText("테스트 수업")
        // With the taller Marune type the day controls sit under the keyboard.
        if app.keyboards.buttons["Return"].exists {
            app.keyboards.buttons["Return"].tap()
        }
        tap(identifier: "firstRun.dayPattern.mode.custom", in: app)
        tap(identifier: "firstRun.weekday.2", in: app)
        tap(identifier: "firstRun.weekday.4", in: app)
        tap(identifier: "firstRun.fixed.confirm", in: app)
        waitFor("firstRun.fixedCommitmentPrompt", in: app)
        tap("더 없어요", in: app)
        waitFor("firstRun.dailyPatternPrompt", in: app)
        tap("추가하기", in: app)
        waitFor("firstRun.dailyPatternShape", in: app)
        tap("생활시간 입력하기", in: app)
        waitFor("firstRun.dailyPatternEditor", in: app)
        let dinnerTitle = app.textFields["firstRun.daily.label"]
        dinnerTitle.tap()
        dinnerTitle.typeText("저녁")
        tap("범위 안 어디든", in: app)
        tap(identifier: "firstRun.daily.confirm", in: app)
        waitFor("firstRun.dailyPatternPrompt", in: app)
        tap("더 없어요", in: app)
        waitFor("firstRun.realityReview", in: app)
        tap(identifier: "firstRun.reality.confirm", in: app)
        waitFor("firstRun.lifeArea", in: app)
        tap("일·커리어", in: app)
        tap("건강", in: app)
        tap("선택 완료", in: app)
        waitFor("firstRun.project", in: app)
        let projectTitle = app.textFields["firstRun.project.title"]
        projectTitle.tap()
        projectTitle.typeText("포트폴리오 완성")
        tap(identifier: "firstRun.project.area", in: app)
        tap("일·커리어", in: app)
        tap("프로젝트 추가", in: app)
        tap("프로젝트 입력 마치기", in: app)
        waitFor("firstRun.routine", in: app)
        let routineTitle = app.textFields["firstRun.routine.title"]
        routineTitle.tap()
        routineTitle.typeText("운동")
        tap(identifier: "firstRun.routine.desired.4", in: app)
        tap(identifier: "firstRun.routine.area", in: app)
        tap("건강", in: app)
        // 최소 2회, where the menu starts.
        tapSwitch("최소 횟수 정하기", in: app)
        tap("루틴 추가", in: app)
        tap("루틴 입력 마치기", in: app)
        waitFor("firstRun.lifeStructureReview", in: app)
        tap(identifier: "firstRun.lifeStructure.confirm", in: app)
        // Since step 1 S7 the life structure is the last confirmation before Ready.
        waitFor("firstRun.ready", in: app)
        XCTAssertFalse(element("firstRun.planningDirection", in: app).exists)
        tap(identifier: "firstRun.ready.start", in: app)
        waitFor("core.tab.now", in: app)
        capture("08-post-ready-now-honest-empty")

        // Today's 일 lists the 보호 일정 First Run saved (since 2026-11-28) and no block of
        // Marune's: nothing is planned yet.
        XCTAssertTrue(element("core.today.protected", in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'core.now.block.'")
        ).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["싱글 믹스 피드백"].exists)
        XCTAssertFalse(app.staticTexts["아침 기록 정리"].exists)

        tap(identifier: "core.tab.plan", in: app)
        waitFor("phase8ca2.postCompletion.reality", in: app)
        XCTAssertTrue(element("firstRun.weeklyFrame.entry.sleep.2", in: app).exists)
        XCTAssertTrue(element("firstRun.weeklyFrame.entry.fixedCommitment.2", in: app).exists)
        XCTAssertTrue(element("firstRun.weeklyFrame.entry.flexibleLife.2", in: app).exists)
        XCTAssertFalse(element("core.plan.proposal", in: app).exists)
        // Plan's own proposal is the planning screen's since 2026-11-28: none before 계획 세우기.
        XCTAssertFalse(element("phase6h.proposal.review", in: app).exists)
        XCTAssertFalse(app.staticTexts["포트폴리오 정리"].exists)
        capture("09-post-ready-plan-confirmed-reality-only")

        // Plan is the planning screen (2026-11-28), so its weekly list shows: 운동 at 유지 with First
        // Run's 최소. The list reads by level, and a row shows its controls once it is tapped.
        waitFor("weeklyList.section.maintain", in: app)
        let routine = element("weeklyList.section.maintain", in: app).buttons
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "weeklyList.item.routine.")).firstMatch
        XCTAssertTrue(routine.waitForExistence(timeout: 5))
        XCTAssertTrue(routine.label.hasPrefix("운동, "), routine.label)
        XCTAssertEqual(routine.value as? String, "유지")
        tapElement(routine, in: app, description: "운동")
        let routineLevel = app.segmentedControls
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "weeklyList.level.routine.")).firstMatch
        XCTAssertTrue(routineLevel.waitForExistence(timeout: 5))
        XCTAssertTrue(routineLevel.buttons["유지"].isSelected)
        let routineMinimum = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "weeklyList.minimum.routine.")).firstMatch
        XCTAssertTrue(routineMinimum.waitForExistence(timeout: 5))
        XCTAssertEqual(routineMinimum.value as? String, "2회")
        capture("09b-post-ready-first-planning-weekly-list")

        tap(identifier: "core.tab.reflect", in: app)
        // Nothing is planned, so the share has no rows, and no block is listed.
        waitFor("core.reflect.share.empty", in: app)
        XCTAssertFalse(element("core.reflect.share.row", in: app).exists)
        // The cards say the same of nothing planned: the routine has no occurrence, the project has
        // no step and no time, no task is done or left, and no card has more rows than it shows.
        func labels(_ identifier: String) -> [String] {
            app.descendants(matching: .any).matching(identifier: identifier)
                .allElementsBoundByIndex.map(\.label)
        }
        waitFor("core.reflect.routines", in: app)
        XCTAssertEqual(labels("core.reflect.routine.row"), ["운동, 이 기간에 계획이 없어요"])
        XCTAssertEqual(labels("core.reflect.project.row"), ["포트폴리오 완성, 지금 할 일 없음, 이 기간 0분"])
        XCTAssertEqual(element("core.reflect.tasks.done", in: app).label, "이 기간 끝낸 할 일 0개")
        XCTAssertEqual(element("core.reflect.tasks.left", in: app).label, "지금 남은 할 일 0개")
        XCTAssertEqual(element("core.reflect.tasks.deadline", in: app).label, "지금 마감 가까운 것, 없음")
        XCTAssertFalse(element("core.reflect.routines.all", in: app).exists)
        XCTAssertFalse(element("core.reflect.projects.all", in: app).exists)
        capture("11-post-ready-reflect-honest-empty")

        // A month, a quarter, a half, and a year of nothing keep the same empty state. Each is named
        // by the real clock and is the one that is still running.
        let unit = app.segmentedControls["core.reflect.unit"]
        XCTAssertTrue(unit.waitForExistence(timeout: 5), "Missing the period unit selector")
        let names = [
            "월": "[0-9]{4}년 [0-9]{1,2}월 · 진행 중",
            "분기": "[0-9]{4}년 [1-4]분기 · 진행 중",
            "반기": "[0-9]{4}년 (상반기|하반기) · 진행 중",
            "년": "[0-9]{4}년 · 진행 중",
        ]
        for title in ["월", "분기", "반기", "년"] {
            unit.buttons[title].tap()
            let named = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label MATCHES %@", names[title]!),
                object: element("core.reflect.period", in: app)
            )
            XCTAssertEqual(
                XCTWaiter.wait(for: [named], timeout: 5), .completed,
                "\(title): the period reads \"\(element("core.reflect.period", in: app).label)\""
            )
            waitFor("core.reflect.share.empty", in: app)
            XCTAssertFalse(element("core.reflect.share.row", in: app).exists, title)
        }
        unit.buttons["주"].tap()
        waitFor("core.reflect.share.empty", in: app)

        // The list of blocks is behind the tab's one row for the 기록 card and the two lists.
        tap(identifier: "core.reflect.records", in: app)
        tap(identifier: "core.reflect.facts", in: app)
        waitFor("core.reflect.empty-execution", in: app)
        XCTAssertFalse(app.staticTexts["집중 작곡"].exists)

        tap(identifier: "core.tab.now", in: app)
        tap("관리", in: app)
        waitFor("phase8ca2.postCompletion.management", in: app)
        tap(identifier: "management.lifeStructure", in: app)
        waitFor("phase8ca2.postCompletion.lifeStructure", in: app)
        XCTAssertTrue(element(containingLabel: "카테고리, 일·커리어", in: app).exists)
        XCTAssertTrue(element(containingLabel: "카테고리, 건강", in: app).exists)
        XCTAssertTrue(element(containingLabel: "프로젝트, 포트폴리오 완성", in: app).exists)
        XCTAssertTrue(element(containingLabel: "루틴, 운동", in: app).exists)
        capture("10-post-ready-life-structure")

        app.terminate()
        app.launch()
        waitFor("core.tab.now", in: app)
        capture("12-post-completion-relaunch")
        tap(identifier: "core.tab.plan", in: app)
        waitFor("phase8ca2.postCompletion.reality", in: app)
        XCTAssertTrue(element("firstRun.weeklyFrame.entry.sleep.2", in: app).exists)
        XCTAssertFalse(element("core.plan.proposal", in: app).exists)
        XCTAssertFalse(element("phase6h.proposal.review", in: app).exists)

        app.terminate()
        var freshArguments = app.launchArguments
        let storeArgumentIndex = try! XCTUnwrap(
            freshArguments.firstIndex(of: "-phase8ca2QAStoreID")
        )
        freshArguments[storeArgumentIndex + 1] = UUID().uuidString.lowercased()
        app.launchArguments = freshArguments
        app.launch()
        waitFor("firstRun.introduction", in: app)
        XCTAssertFalse(element("firstRun.weeklyFrame", in: app).exists)
        capture("13-fresh-debug-qa-reset")
    }

    private func element(containingLabel label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", label))
            .firstMatch
    }

    private func launch(
        screen: String,
        expectedIdentifier: String? = nil,
        additionalArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-phase8ca2FirstRunUITestFixture", "-phase8ca2Screen", screen,
            "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark", "-today.dayStyle", "list",
        ] + additionalArguments
        app.launch()
        waitFor(expectedIdentifier ?? "firstRun.\(screen)", in: app)
        return app
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    private func waitFor(_ identifier: String, in app: XCUIApplication) {
        XCTAssertTrue(
            element(identifier, in: app).waitForExistence(timeout: 10),
            "Expected accessibility identifier \(identifier)\n\(app.debugDescription)"
        )
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Phase8C-A2-PhysicalConvergence-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func tap(identifier: String, in app: XCUIApplication) {
        tapElement(element(identifier, in: app), in: app, description: identifier)
    }

    private func tap(_ label: String, in app: XCUIApplication) {
        tapElement(app.buttons[label].firstMatch, in: app, description: label)
    }

    /// Turns a switch on. Its element spans its name too, so the tap goes to its right end, where
    /// the switch is.
    private func tapSwitch(_ label: String, in app: XCUIApplication) {
        let control = app.switches[label].firstMatch
        guard control.waitForExistence(timeout: 8) else {
            XCTFail("Missing switch \(label)")
            return
        }
        var attempts = 0
        while !isWellInside(control, in: app), attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        if attempts > 0 {
            Thread.sleep(forTimeInterval: 1.0)
        }
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(control.value as? String, "1", "\(label) turns on")
    }

    private func tapElement(
        _ element: XCUIElement,
        in app: XCUIApplication,
        description: String
    ) {
        guard element.waitForExistence(timeout: 8) else {
            XCTFail("Missing element \(description)")
            return
        }
        var attempts = 0
        while !isWellInside(element, in: app), attempts < 8 {
            app.swipeUp()
            attempts += 1
        }
        guard element.isHittable else {
            XCTFail("Element was not hittable: \(description)")
            return
        }
        if attempts > 0 {
            // A tap during deceleration only stops the scroll.
            Thread.sleep(forTimeInterval: 1.0)
        }
        element.tap()
    }

    /// `isHittable` is also true for a row that only touches the bottom edge,
    /// where a tap lands off screen; the taller Marune type puts rows there.
    private func isWellInside(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        element.isHittable
            && element.frame.maxY <= app.windows.firstMatch.frame.maxY - 40
    }
}
