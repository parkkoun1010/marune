import XCTest

@MainActor
final class Phase8CA1CoreExperienceUITests: XCTestCase {
    nonisolated(unsafe) private var app: XCUIApplication!

    nonisolated override func setUpWithError() throws {
        continueAfterFailure = false
        app = MainActor.assumeIsolated {
            let application = XCUIApplication()
            application.launchArguments = [
                "-phase8ca1CoreExperienceUITestFixture",
                "-today.dayStyle", "list",
                "-AppleLanguages", "(ko)",
                "-AppleLocale", "ko_KR",
                "-AppleInterfaceStyle", "Dark",
            ]
            application.launch()
            XCTAssertTrue(
                application.descendants(matching: .any)["core.tab.now"].firstMatch
                    .waitForExistence(timeout: 8)
            )
            return application
        }
    }

    func testPrimaryNavigationIsExactlyNowPlanReflect() {
        // Now is Today since 2026-11-28.
        XCTAssertTrue(app.buttons["Today"].exists)
        XCTAssertTrue(app.buttons["Plan"].exists)
        XCTAssertTrue(app.buttons["Reflect"].exists)
        XCTAssertFalse(app.buttons["Iru"].exists)

        // Today is the calendar since 2026-11-28 and opens on today's day; Plan opens on the
        // planning screen.
        XCTAssertTrue(element("scheduleCalendar.dateTitle").waitForExistence(timeout: 5))
        XCTAssertEqual(element("scheduleCalendar.dateTitle").label, "8월 9일 일요일")
        tap("core.tab.plan")
        XCTAssertTrue(element("phase6h.command").waitForExistence(timeout: 5))
        tap("core.tab.reflect")
        XCTAssertTrue(element("core.reflect.period").waitForExistence(timeout: 5))
        XCTAssertEqual(element("core.reflect.period").label, "8월 3일–9일 · 진행 중")
        tap("core.tab.now")
        XCTAssertTrue(element("core.now.block.in-progress").waitForExistence(timeout: 5))
    }

    func testNowShowsSemanticExecutionStatesWithoutProgressDashboard() {
        XCTAssertTrue(element("core.now.block.in-progress").waitForExistence(timeout: 5))
        // Now no longer narrates the day: Iru has no bubble here, as on Reflect.
        XCTAssertFalse(element("core.iru.message").exists)
        XCTAssertTrue(element("core.now.block.unconfirmed").exists)
        XCTAssertTrue(element("core.now.block.in-progress").exists)
        XCTAssertTrue(element("core.now.block.completed").exists)
        XCTAssertTrue(element("core.now.block.not-done").exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'core.now.repair.'")
        ).firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'core.now.replan.'")
        ).firstMatch.exists)
        capture("01-now")
    }

    func testNowExecutionControlConfirmsDoneThroughFixtureAuthority() {
        let control = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'core.now.execution.done.'")
        ).firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        revealAndTap(control)
        XCTAssertTrue(control.waitForNonExistence(timeout: 5))
        XCTAssertTrue(element("core.now.block.completed").waitForExistence(timeout: 5))
        capture("01b-now-done")
    }

    /// 박건, 2026-12-02: a mistaken 완료 could not be changed to anything else.
    func testARecordChangesFromItsMark() {
        let done = "core.now.execution.done."
        let circle = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", done)
        ).firstMatch
        XCTAssertTrue(circle.waitForExistence(timeout: 5))
        let block = String(circle.identifier.dropFirst(done.count))
        revealAndTap(circle)
        let mark = element("core.now.execution.change.\(block)")
        XCTAssertTrue(mark.waitForExistence(timeout: 5))
        XCTAssertEqual(mark.value as? String, "완료")
        mark.tap()
        let notDone = app.buttons["못 함"]
        XCTAssertTrue(notDone.waitForExistence(timeout: 3))
        notDone.tap()
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "못 함"),
            object: mark
        )
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
        // And back to 기록 없음 (2026-12-03), where the circle records again.
        mark.tap()
        let noRecord = app.buttons["기록 없음"]
        XCTAssertTrue(noRecord.waitForExistence(timeout: 3))
        noRecord.tap()
        XCTAssertTrue(element("\(done)\(block)").waitForExistence(timeout: 5))
        XCTAssertFalse(mark.exists)
    }

    /// 박건, 2026-12-02: let go at its end, the list stayed with its last row under the bottom bar.
    func testTheLastRowOfTodayAndTheLastCardOfPlanScrollClearOfTheBottomBar() {
        let rows = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'core.now.block.' OR identifier == 'core.today.protected'"
        ))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        let lastRow = rows.element(boundBy: rows.count - 1)
        for _ in 0 ..< 4 { app.swipeUp() }
        XCTAssertLessThanOrEqual(lastRow.frame.maxY, element("core.tab.now").frame.minY)
        tap("core.tab.plan")
        XCTAssertTrue(element("phase6h.command").waitForExistence(timeout: 5))
        for _ in 0 ..< 6 { app.swipeUp() }
        XCTAssertLessThanOrEqual(element("phase6h.iru.submit").frame.maxY, element("core.tab.plan").frame.minY)
    }

    func testNowNotDoneRemainsASecondaryExplicitAction() {
        let notDoneRows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == 'core.now.block.not-done'")
        )
        let before = notDoneRows.count
        // Since 2026-11-28 a tap on the record circle is 완료, and 일부 and 못 함 are held behind it.
        let circle = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'core.now.execution.done.'")
        ).firstMatch
        XCTAssertTrue(circle.waitForExistence(timeout: 5))
        reveal(circle)
        XCTAssertTrue(circle.isHittable, "Not hittable \(circle.identifier)")
        circle.press(forDuration: 1.2)
        let action = app.buttons["못 함"]
        XCTAssertTrue(action.waitForExistence(timeout: 3))
        action.tap()

        let increased = NSPredicate { _, _ in
            notDoneRows.count > before
        }
        let expectation = XCTNSPredicateExpectation(predicate: increased, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed)
        capture("01c-now-not-done")
    }

    func testNowRepairOpensFixedRequestThenReachesRealProposal() {
        launchRecoveryJourney()

        let repair = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'core.now.repair.'")
        ).firstMatch
        XCTAssertTrue(repair.waitForExistence(timeout: 10))
        revealAndTap(repair)

        let target = element("planningInteraction.target")
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertEqual(element("planningInteraction.currentAmount").label, "1시간 15분")
        XCTAssertFalse(element("planningInteraction.mode.완수형").exists)

        tap("planningInteraction.period.threeDays")
        XCTAssertTrue(element("planningInteraction.period.threeDays").isSelected)
        tap("planningInteraction.submit")

        XCTAssertTrue(element("planningInteraction.proposalReview")
            .waitForExistence(timeout: 15))
        XCTAssertTrue(element("planningInteraction.proposalDuration").exists)
    }

    func testNowGeneralReplanOpensFreshOrdinaryRequest() {
        launchRecoveryJourney()

        let replan = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'core.now.replan.'")
        ).firstMatch
        XCTAssertTrue(replan.waitForExistence(timeout: 10))
        revealAndTap(replan)

        XCTAssertTrue(element("planningInteraction.target").waitForExistence(timeout: 5))
        XCTAssertTrue(element("planningInteraction.mode.완수형").exists)
        XCTAssertTrue(element("planningInteraction.mode.할당형").exists)
        XCTAssertTrue(element("planningInteraction.mode.여유형").exists)
        XCTAssertTrue(element("planningInteraction.directSetting").exists)
    }

    /// The calendar, Plan's from 2026-11-20 (it was 관리 › 캘린더), is Today's since 2026-11-28 (the
    /// name is from Plan): its controls and its 일, 주, and 월. Plan is the planning screen, where
    /// 계획 세우기 reaches the proposal's card. The proposal was drawn dashed on the calendar too, until
    /// 박건 had that removed (2026-12-02, "없애자"), so the calendar shows none. The 7-day strip and
    /// the 2-day timeline are gone.
    func testPlanShowsTheCalendarWithItsControlsTheProposalAndPlanCommand() {
        let title = element("scheduleCalendar.dateTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "8월 9일 일요일")
        XCTAssertFalse(element("core.plan.day.2026-08-09").exists, "The 7-day strip is still there")
        let mode = element("scheduleCalendar.mode")
        XCTAssertTrue(mode.exists)
        XCTAssertTrue(mode.buttons["일"].isSelected, "Today does not open on 일")
        XCTAssertTrue(mode.buttons["주"].exists)
        XCTAssertTrue(mode.buttons["월"].exists)
        XCTAssertTrue(element("scheduleCalendar.previous").exists)
        XCTAssertTrue(element("scheduleCalendar.next").exists)
        // 일 is the flow of the day, where the calendar's Day had its timeline.
        XCTAssertTrue(element("core.now.timeline.now").waitForExistence(timeout: 5))
        capture("02-plan-day")

        // Away from today there is 오늘. The applied block of the 10th has no word of a proposal, and
        // nothing else on the calendar has.
        let proposalOnCalendar = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS '제안'")
        ).firstMatch
        tap("scheduleCalendar.next")
        waitForLabel(of: "scheduleCalendar.dateTitle", toBe: "8월 10일 월요일")
        XCTAssertTrue(element("scheduleCalendar.today").exists)
        let planned = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "주간 기획,")).firstMatch
        XCTAssertTrue(planned.waitForExistence(timeout: 5), "No applied block on the 10th")
        XCTAssertFalse(planned.label.contains("제안"), planned.label)
        XCTAssertFalse(proposalOnCalendar.exists, "일 shows a proposal")
        capture("02b-plan-next-day")

        // 주 shows the week, its applied blocks drawn as the calendar draws them; 월 shows the month.
        mode.buttons["주"].tap()
        XCTAssertTrue(element("scheduleCalendar.week.horizontalScroll").waitForExistence(timeout: 5))
        waitForLabel(of: "scheduleCalendar.dateTitle", toBe: "8월 10일 – 8월 16일")
        XCTAssertTrue(element("scheduleCalendar.week.day.2026-08-10").exists)
        // It opens at the hour the Day view opens on: an hour before 주간 기획 at 08:00.
        let weekMorning = element("scheduleCalendar.week.hour.7")
        XCTAssertTrue(weekMorning.waitForExistence(timeout: 5))
        XCTAssertLessThan(
            abs(weekMorning.frame.minY - element("scheduleCalendar.week.timedVerticalScroll").frame.minY), 12,
            "The week did not open at 07:00"
        )
        let applied = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH 'scheduleCalendar.block.' AND label BEGINSWITH %@",
            "주간 기획,"
        )).firstMatch
        XCTAssertTrue(applied.exists, "No applied block in the week")
        XCTAssertTrue(applied.isHittable, "The applied block is not shown in the week")
        XCTAssertFalse(applied.label.contains("제안"), applied.label)
        XCTAssertFalse(proposalOnCalendar.exists, "주 shows a proposal")
        capture("02c-plan-week")
        mode.buttons["월"].tap()
        XCTAssertTrue(element("scheduleCalendar.month.grid").waitForExistence(timeout: 5))
        waitForLabel(of: "scheduleCalendar.dateTitle", toBe: "2026년 8월")
        capture("02d-plan-month")

        // Plan has 계획 세우기 and shows no calendar. Today stays built behind it, so its title is still
        // found there, and cannot be tapped.
        tap("core.tab.plan")
        let planCommand = element("phase6h.plan")
        XCTAssertTrue(planCommand.waitForExistence(timeout: 5))
        XCTAssertFalse(
            app.descendants(matching: .any).matching(identifier: "scheduleCalendar.dateTitle")
                .allElementsBoundByIndex.contains(where: \.isHittable),
            "Plan shows a calendar"
        )
        reveal(planCommand)
        XCTAssertTrue(planCommand.isHittable)
        planCommand.tap()

        // The proposal is in the card it reaches. A row says that it is one, and its time reads HH:mm,
        // as the blocks' does (2026-11-20), not the device's "3:00 PM". Nothing is applied yet.
        XCTAssertTrue(element("phase6h.proposal.review").waitForExistence(timeout: 10))
        let proposal = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH 'phase6h.overlay.draftAdded.'")
        ).firstMatch
        XCTAssertTrue(proposal.waitForExistence(timeout: 5))
        XCTAssertNotNil(
            proposal.label.range(
                of: ", \\([월화수목금토일]\\) [0-9]{2}:[0-9]{2}–[0-9]{2}:[0-9]{2}, 새 계획 제안$",
                options: .regularExpression
            ),
            proposal.label
        )
        XCTAssertFalse(proposal.label.contains("AM") || proposal.label.contains("PM"), proposal.label)
        reveal(proposal)
        XCTAssertTrue(proposal.isHittable)
        XCTAssertTrue(element("phase6h.proposal.approve").exists)
        XCTAssertFalse(element("phase6h.applied").exists)
        capture("02e-plan-proposal-card")
    }

    func testReflectIsEvidenceBasedAndRetainsUnknown() {
        tap("core.tab.reflect")
        XCTAssertTrue(element("core.reflect.period").waitForExistence(timeout: 8))
        XCTAssertEqual(element("core.reflect.period").label, "8월 3일–9일 · 진행 중")
        // No bubble narrates the week; the 기록 card counts what happened.
        XCTAssertFalse(element("core.iru.message").exists)
        // The tab has one row for the 기록 card and the two lists. None of them is on the tab itself.
        XCTAssertTrue(element("core.reflect.records").waitForExistence(timeout: 5))
        XCTAssertEqual(element("core.reflect.records").label, "기록, 항목별, 일정별")
        for moved in ["core.reflect.unknown", "core.reflect.completed", "core.reflect.facts", "core.reflect.items"] {
            XCTAssertFalse(element(moved).exists, "\(moved) is still on the tab")
        }

        // A percent sign belongs to the shares of time only: no rate or score anywhere else.
        // The two bars and every area row are one element each, and the texts inside them are the
        // only others with a percent.
        let shareIdentifiers = ["core.reflect.share.plan", "core.reflect.share.done", "core.reflect.share.row"]
        let shareElements = shareIdentifiers.flatMap {
            app.descendants(matching: .any).matching(identifier: $0).allElementsBoundByIndex
        }
        XCTAssertFalse(shareElements.isEmpty)
        let percentLabels = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS '%'")
        ).allElementsBoundByIndex
        XCTAssertFalse(percentLabels.isEmpty)
        for element in percentLabels where !shareIdentifiers.contains(element.identifier) {
            XCTAssertTrue(
                shareElements.contains { $0.frame.insetBy(dx: -2, dy: -2).contains(element.frame) },
                "A percent outside the shares of time: \(element.label) at \(element.frame) in \(shareElements.map(\.frame))"
            )
        }
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS '달성' OR label CONTAINS '점수'")
        ).firstMatch.exists)
        capture("03-reflect")

        // The 기록 screen keeps the card as it was. Unknown results stay visible, next to the other
        // outcomes and counted on their own, and no percent is on it.
        openRecords()
        let unknown = element("core.reflect.unknown")
        XCTAssertTrue(unknown.waitForExistence(timeout: 5))
        XCTAssertEqual(unknown.label, "기록 없음 1")
        XCTAssertEqual(element("core.reflect.completed").label, "완료 1")
        XCTAssertEqual(element("core.reflect.partial").label, "일부 1")
        XCTAssertEqual(element("core.reflect.not-done").label, "못 함 1")
        XCTAssertTrue(element("core.reflect.conflicting").exists)
        XCTAssertEqual(element("core.reflect.conflicting").label, "기록 확인 필요 1")
        XCTAssertEqual(element("core.reflect.ongoing").label, "진행 중 1")
        for identifier in [
            "core.reflect.completed", "core.reflect.partial", "core.reflect.not-done",
            "core.reflect.unknown", "core.reflect.conflicting", "core.reflect.ongoing",
            "core.reflect.items", "core.reflect.facts",
        ] {
            XCTAssertFalse(element(identifier).label.contains("%"), "A percent in \(identifier)")
        }

        // Every counted block stays reachable one by one, with the outcome it ended in. The count
        // on the row is the number of blocks the list then shows.
        XCTAssertTrue(
            element("core.reflect.facts").label.contains("6건"),
            "The row says \(element("core.reflect.facts").label)"
        )
        tapAboveTheBar("core.reflect.facts")
        XCTAssertTrue(element("core.reflect.fact.row").waitForExistence(timeout: 5))
        let factRows = app.descendants(matching: .any).matching(identifier: "core.reflect.fact.row")
        for outcome in ["완료", "일부", "못 함", "기록 없음", "기록 확인 필요", "진행 중"] {
            XCTAssertTrue(
                factRows.matching(NSPredicate(format: "label CONTAINS %@", outcome)).firstMatch.exists,
                "No block row says \(outcome)"
            )
        }
        XCTAssertTrue(element("core.reflect.unlinked").exists)

        // 일부 carries the minutes that were entered, and a block with no start and end in its
        // record shows no actual time. The dates are Korean on a 24-hour clock.
        XCTAssertTrue(
            factRows.matching(NSPredicate(format: "label CONTAINS %@", "일부 30분")).firstMatch.exists,
            "일부 does not carry its minutes"
        )
        XCTAssertFalse(
            factRows.matching(NSPredicate(format: "label CONTAINS %@", "실제 시간 기록 없음")).firstMatch.exists
        )
        let intervalPattern = try? NSRegularExpression(
            pattern: "[0-9]{1,2}월 [0-9]{1,2}일 [월화수목금토일] [0-9]{2}:[0-9]{2}–[0-9]{2}:[0-9]{2}"
        )
        for row in factRows.allElementsBoundByIndex {
            let label = row.label
            let range = NSRange(label.startIndex..., in: label)
            XCTAssertNotNil(
                intervalPattern?.firstMatch(in: label, range: range),
                "No Korean 24-hour interval in the row: \(label)"
            )
            XCTAssertFalse(label.contains("AM") || label.contains("PM") || label.contains("오전") || label.contains("오후"),
                           "A 12-hour clock in the row: \(label)")
        }
        // The fixture's six blocks are each listed once.
        XCTAssertEqual(factRows.count, 6)
        capture("03b-reflect-facts")
    }

    func testReflectShowsPlanAndDoneAsTwoBarsWithBothColumns() {
        tap("core.tab.reflect")
        let plan = element("core.reflect.share.plan")
        let done = element("core.reflect.share.done")
        XCTAssertTrue(plan.waitForExistence(timeout: 8))
        // Both are on the screen at once, each bar with its own total and the share of every
        // area that has time in it. There is no toggle between them.
        XCTAssertTrue(done.exists)
        XCTAssertFalse(element("core.reflect.share.basis").exists)
        XCTAssertFalse(element("core.reflect.share.basis.planned").exists)
        XCTAssertFalse(element("core.reflect.share.basis.done").exists)
        XCTAssertEqual(plan.label, "계획 6시간, 일·커리어 67%, 건강 33%")
        XCTAssertEqual(done.label, "한 것 1시간 30분, 일·커리어 67%, 건강 33%")
        XCTAssertFalse(element("core.reflect.share.empty").exists)

        // One row per area, in the stable order and not by minutes, each with both columns.
        let rows = app.descendants(matching: .any).matching(identifier: "core.reflect.share.row")
            .allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(rows, [
            "일·커리어, 계획 67%, 한 것 67%",
            "건강, 계획 33%, 한 것 33%",
            "창작, 계획 0%, 한 것 0%",
            "관계, 계획 0%, 한 것 0%",
            "쉼, 계획 0%, 한 것 0%",
        ])
        let planColumn = sharePercents(column: "계획")
        let doneColumn = sharePercents(column: "한 것")
        XCTAssertEqual(planColumn.count, 5)
        XCTAssertEqual(doneColumn.count, 5)
        XCTAssertEqual(planColumn.reduce(0, +), 100, "plan \(planColumn)")
        XCTAssertEqual(doneColumn.reduce(0, +), 100, "done \(doneColumn)")

        // The screen says that a completed block counts at its planned length.
        XCTAssertTrue(
            app.staticTexts["완료는 계획한 길이로 셈 · 보호 일정과 캘린더 일정은 빼고 계산"].exists
        )
        capture("03c-reflect-area-share")
    }

    // MARK: 루틴, 프로젝트, 할 일

    /// Every card reads a period the same way. In the week 운동 had two occurrences and one was done
    /// in part, and the project's 완료 block was planned for an hour and observed for two and a half,
    /// so the card says an hour. Two tasks were finished in the week, four are left, and the nearest
    /// deadline is the exact one on 08-11: ahead of the date-only 08-12, and not the 병원 예약 that
    /// + 일정 made, which the card leaves out together with the 미용실 it finished. The 지금 lines do
    /// not move with the period; the others do.
    func testReflectCardsCountWhatEachPeriodHolds() {
        tap("core.tab.reflect")
        let unit = app.segmentedControls["core.reflect.unit"]
        XCTAssertTrue(element("core.reflect.routines").waitForExistence(timeout: 8))
        XCTAssertTrue(element("core.reflect.share.plan").waitForExistence(timeout: 8))
        XCTAssertEqual(element("core.reflect.period").label, "8월 3일–9일 · 진행 중")
        let notPlanned = ["독서, 이 기간에 계획이 없어요", "명상, 쉬는 중"]
        let project = "취업 준비, 마감 8월 31일, 지금 할 일 3개 중 1개 끝, 이 기간 1시간"
        // 견적 문의 is stored 막힘, which reads 보류 and is not left (2026-11-22), so three are left.
        let left = "지금 남은 할 일 3개"
        let deadline = "지금 마감 가까운 것, 자격증 접수, 8월 11일 15:00"

        // The week.
        XCTAssertEqual(rowLabels("core.reflect.routine.row"), ["운동, 2회 중 0회, 일부 1회"] + notPlanned)
        XCTAssertEqual(rowLabels("core.reflect.project.row"), [project])
        assertTasks(done: "이 기간 끝낸 할 일 2개", left: left, deadline: deadline)
        XCTAssertFalse(element("core.reflect.routines.all").exists)
        XCTAssertFalse(element("core.reflect.projects.all").exists)
        // The cards say what is counted, and nothing else about it.
        XCTAssertTrue(app.staticTexts["완료는 계획한 길이로 셈"].exists)
        XCTAssertTrue(app.staticTexts["상태를 완료로 바꾼 할 일만 셈"].exists)
        var cardTexts = rowLabels("core.reflect.routine.row")
        cardTexts += rowLabels("core.reflect.project.row")
        for identifier in ["core.reflect.tasks.done", "core.reflect.tasks.left", "core.reflect.tasks.deadline"] {
            cardTexts.append(element(identifier).label)
        }
        assertNoScoreWords(in: cardTexts)
        capture("03m-reflect-cards-week")

        // The month so far has two more done occurrences of 운동, one 평소 and one 줄임.
        unit.buttons["월"].tap()
        waitForLabel(of: "core.reflect.period", toBe: "2026년 8월 · 진행 중")
        waitForLabel(of: "core.reflect.routine.row", toBe: "운동, 4회 중 2회, 평소 1, 줄임 1, 일부 1회")
        XCTAssertEqual(rowLabels("core.reflect.routine.row"), [
            "운동, 4회 중 2회, 평소 1, 줄임 1, 일부 1회",
        ] + notPlanned)
        XCTAssertEqual(rowLabels("core.reflect.project.row"), [project])
        assertTasks(done: "이 기간 끝낸 할 일 2개", left: left, deadline: deadline)
        capture("03n-reflect-cards-month")

        // The month before has one occurrence, done, and the one task that was finished in it. The
        // project has no step done differently: its steps are today's.
        element("core.reflect.period.previous").tap()
        waitForLabel(of: "core.reflect.period", toBe: "2026년 7월")
        waitForLabel(of: "core.reflect.routine.row", toBe: "운동, 1회 중 1회, 평소 1")
        XCTAssertEqual(rowLabels("core.reflect.routine.row"), ["운동, 1회 중 1회, 평소 1"] + notPlanned)
        XCTAssertEqual(rowLabels("core.reflect.project.row"), [project])
        assertTasks(done: "이 기간 끝낸 할 일 1개", left: left, deadline: deadline)
        capture("03o-reflect-cards-july")

        // A week in July where nothing was finished says 0개, and the same 지금 lines.
        unit.buttons["주"].tap()
        waitForLabel(of: "core.reflect.period", toBe: "6월 29일–7월 5일")
        waitForLabel(of: "core.reflect.tasks.done", toBe: "이 기간 끝낸 할 일 0개")
        assertTasks(done: "이 기간 끝낸 할 일 0개", left: left, deadline: deadline)
    }

    /// The tab is the share of time, the three cards, and the one row for 기록 and the two lists, in
    /// that order.
    func testReflectCardsAreInOrderBetweenTheShareOfTimeAndTheRecordsRow() {
        tap("core.tab.reflect")
        XCTAssertTrue(element("core.reflect.records").waitForExistence(timeout: 8))
        let order = [
            "core.reflect.share.plan", "core.reflect.routines", "core.reflect.projects",
            "core.reflect.tasks", "core.reflect.records",
        ]
        let tops = order.map { element($0).frame.minY }
        XCTAssertEqual(tops, tops.sorted(), "The order on the tab is \(tops) for \(order)")
        XCTAssertEqual(Set(tops).count, tops.count, "Two of \(order) start at the same place: \(tops)")
        // Each card ends before the next one starts.
        for (upper, lower) in zip(order, order.dropFirst()) {
            XCTAssertLessThanOrEqual(
                element(upper).frame.maxY, element(lower).frame.minY, "\(upper) runs into \(lower)"
            )
        }
    }

    /// The tab's last row is the one row for 기록 and the lists: it opens the 기록 screen, which holds
    /// the card the tab used to have and the two rows for 항목별 and 일정별 기록, and back goes one
    /// screen at a time.
    func testReflectRecordsRowOpensTheRecordsScreenWithBothListsBehindIt() {
        tap("core.tab.reflect")
        let row = element("core.reflect.records")
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertEqual(row.label, "기록, 항목별, 일정별")
        XCTAssertFalse(row.label.contains("건"), "The row carries a count: \(row.label)")

        openRecords()
        XCTAssertTrue(element("core.reflect.records.screen").exists, "The 기록 screen has no identifier")
        XCTAssertEqual(element("core.reflect.items").label, "항목별로 보기")
        XCTAssertTrue(element("core.reflect.facts").label.contains("일정별 기록"), element("core.reflect.facts").label)
        XCTAssertTrue(element("core.reflect.facts").label.contains("6건"), element("core.reflect.facts").label)
        capture("03p-reflect-records-screen")

        tapAboveTheBar("core.reflect.items")
        XCTAssertTrue(app.navigationBars["항목별"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["기록"].waitForExistence(timeout: 5), "Back from 항목별 did not reach 기록")

        tapAboveTheBar("core.reflect.facts")
        XCTAssertTrue(app.navigationBars["일정별 기록"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["기록"].waitForExistence(timeout: 5), "Back from 일정별 기록 did not reach 기록")

        closeRecords()
        XCTAssertEqual(element("core.reflect.period").label, "8월 3일–9일 · 진행 중")
    }

    /// More routines and projects than a card shows: five rows and a row that opens all of them. The
    /// list behind it has every row, follows the period the tab shows, and ends above the bottom bar.
    func testReflectShowAllOpensEveryRowAndFollowsThePeriodShown() {
        relaunch(adding: ["-phase8ca1ManyWorkRows"])
        tap("core.tab.reflect")
        XCTAssertTrue(element("core.reflect.routines").waitForExistence(timeout: 8))
        let noPlan = "이 기간에 계획이 없어요"
        let noSteps = "지금 할 일 없음, 이 기간 0분"
        let project = "취업 준비, 마감 8월 31일, 지금 할 일 3개 중 1개 끝, 이 기간 1시간"

        XCTAssertEqual(rowLabels("core.reflect.routine.row"), [
            "운동, 2회 중 0회, 일부 1회", "독서, \(noPlan)", "스트레칭, \(noPlan)", "걷기, \(noPlan)", "일기, \(noPlan)",
        ])
        XCTAssertEqual(element("core.reflect.routines.all").label, "루틴 모두 보기, 7개")
        XCTAssertEqual(rowLabels("core.reflect.project.row"), [
            project, "앨범 준비, \(noSteps)", "여행 계획, \(noSteps)", "포트폴리오, \(noSteps)", "블로그, \(noSteps)",
        ])
        XCTAssertEqual(element("core.reflect.projects.all").label, "프로젝트 모두 보기, 7개")
        capture("03q-reflect-cards-capped")

        // 루틴: the two the card left out, and the one at rest last.
        tapAboveTheBar("core.reflect.routines.all")
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 5))
        let routines = element("core.reflect.routines.screen")
        XCTAssertTrue(routines.waitForExistence(timeout: 5))
        XCTAssertEqual(rowLabels("core.reflect.routine.row", in: routines), [
            "운동, 2회 중 0회, 일부 1회", "독서, \(noPlan)", "스트레칭, \(noPlan)", "걷기, \(noPlan)", "일기, \(noPlan)",
            "악기 연습, \(noPlan)", "명상, 쉬는 중",
        ])
        assertLastRowClearsTheBottomBar(
            routines.descendants(matching: .any).matching(identifier: "core.reflect.routine.row")
                .matching(NSPredicate(format: "label BEGINSWITH %@", "명상")).firstMatch
        )
        capture("03r-reflect-all-routines")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element("core.reflect.routines.all").waitForExistence(timeout: 5), "Back did not reach the tab")

        // 프로젝트: every project, after the one that has time.
        tapAboveTheBar("core.reflect.projects.all")
        XCTAssertTrue(app.navigationBars["프로젝트"].waitForExistence(timeout: 5))
        let projects = element("core.reflect.projects.screen")
        XCTAssertTrue(projects.waitForExistence(timeout: 5))
        XCTAssertEqual(rowLabels("core.reflect.project.row", in: projects), [
            project, "앨범 준비, \(noSteps)", "여행 계획, \(noSteps)", "포트폴리오, \(noSteps)", "블로그, \(noSteps)",
            "자격증, \(noSteps)", "이사, \(noSteps)",
        ])
        assertLastRowClearsTheBottomBar(
            projects.descendants(matching: .any).matching(identifier: "core.reflect.project.row")
                .matching(NSPredicate(format: "label BEGINSWITH %@", "이사")).firstMatch
        )
        capture("03s-reflect-all-projects")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element("core.reflect.projects.all").waitForExistence(timeout: 5), "Back did not reach the tab")

        // The list follows the period of the tab: the week before has one occurrence, done.
        for _ in 0..<8 where element("core.reflect.period").frame.minY < 150 { app.swipeDown() }
        element("core.reflect.period.previous").tap()
        waitForLabel(of: "core.reflect.period", toBe: "7월 20일–26일")
        tapAboveTheBar("core.reflect.routines.all")
        XCTAssertTrue(app.navigationBars["루틴"].waitForExistence(timeout: 5))
        let earlier = element("core.reflect.routines.screen")
        XCTAssertTrue(earlier.waitForExistence(timeout: 5))
        XCTAssertEqual(
            rowLabels("core.reflect.routine.row", in: earlier).first, "운동, 1회 중 1회, 평소 1",
            "The list did not follow the week of the tab"
        )
    }

    /// The cards at AccessibilityL: every row, container, and line is inside the screen and has a
    /// height, and rows of one card do not overlap.
    func testReflectCardsStayInsideTheScreenAtLargeText() {
        relaunchWithLargeText()
        tap("core.tab.reflect")
        XCTAssertTrue(element("core.reflect.routines").waitForExistence(timeout: 8))
        assertCardsAreInsideTheScreen()
        for _ in 0..<2 { app.swipeUp() }
        capture("03t-reflect-cards-large-text")
        for _ in 0..<3 { app.swipeUp() }
        capture("03u-reflect-cards-large-text-end")
    }

    /// The same at the standard text size, and the last row of the tab clears the bottom bar.
    func testReflectCardsStayInsideTheScreenAtTheStandardSize() {
        tap("core.tab.reflect")
        XCTAssertTrue(element("core.reflect.routines").waitForExistence(timeout: 8))
        assertCardsAreInsideTheScreen()
        for _ in 0..<2 { app.swipeUp() }
        capture("03w-reflect-cards-standard-below")
        assertLastRowClearsTheBottomBar(element("core.reflect.records"))
        capture("03x-reflect-cards-standard-end")
    }

    /// Every row, container, and line of the three cards and the folded row is inside the screen and
    /// has a height, rows of one card do not overlap, and the project row has all of its text.
    private func assertCardsAreInsideTheScreen(file: StaticString = #filePath, line: UInt = #line) {
        let screenWidth = app.frame.width
        let identifiers = [
            "core.reflect.routines", "core.reflect.routine.row",
            "core.reflect.projects", "core.reflect.project.row",
            "core.reflect.tasks", "core.reflect.tasks.done", "core.reflect.tasks.left",
            "core.reflect.tasks.deadline", "core.reflect.records",
        ]
        for identifier in identifiers {
            let found = app.descendants(matching: .any).matching(identifier: identifier).allElementsBoundByIndex
            XCTAssertFalse(found.isEmpty, "Missing \(identifier)", file: file, line: line)
            for item in found {
                XCTAssertGreaterThanOrEqual(item.frame.minX, 0, "\(identifier): \(item.label)", file: file, line: line)
                XCTAssertLessThanOrEqual(
                    item.frame.maxX, screenWidth, "\(identifier): \(item.label)", file: file, line: line
                )
                XCTAssertGreaterThan(item.frame.height, 20, "\(identifier): \(item.label)", file: file, line: line)
            }
        }
        for identifier in ["core.reflect.routine.row", "core.reflect.project.row"] {
            let rows = app.descendants(matching: .any).matching(identifier: identifier).allElementsBoundByIndex
            for (upper, lower) in zip(rows, rows.dropFirst()) {
                XCTAssertLessThanOrEqual(
                    upper.frame.maxY, lower.frame.minY + 1,
                    "\(identifier): \(upper.label) runs into \(lower.label)", file: file, line: line
                )
            }
        }
        // Each row is the whole of its text: the project's steps and time are in its label.
        XCTAssertEqual(
            rowLabels("core.reflect.project.row"),
            ["취업 준비, 마감 8월 31일, 지금 할 일 3개 중 1개 끝, 이 기간 1시간"],
            file: file, line: line
        )
    }

    func testReflectAreaShareAndStepperStayInsideTheScreenAtLargeText() {
        relaunchWithLargeText()
        tap("core.tab.reflect")
        let plan = element("core.reflect.share.plan")
        XCTAssertTrue(plan.waitForExistence(timeout: 8))
        let screenWidth = app.frame.width
        for identifier in [
            "core.reflect.unit",
            "core.reflect.period", "core.reflect.period.previous", "core.reflect.period.next",
            "core.reflect.share.plan", "core.reflect.share.done",
        ] {
            let frame = element(identifier).frame
            XCTAssertGreaterThanOrEqual(frame.minX, 0, identifier)
            XCTAssertLessThanOrEqual(frame.maxX, screenWidth, identifier)
        }
        // Every area row is still there, each inside the screen, and nothing is cut to nothing.
        let rows = app.descendants(matching: .any).matching(identifier: "core.reflect.share.row")
            .allElementsBoundByIndex
        XCTAssertEqual(rows.count, 5)
        for row in rows {
            XCTAssertGreaterThanOrEqual(row.frame.minX, 0, row.label)
            XCTAssertLessThanOrEqual(row.frame.maxX, screenWidth, row.label)
            XCTAssertGreaterThan(row.frame.height, 20, row.label)
        }
        XCTAssertTrue(element("core.reflect.period.previous").isEnabled)
        capture("03i-reflect-large-text")
    }

    func testReflectStepperStepsBetweenTheWeeksThatHaveAreaTime() {
        tap("core.tab.reflect")
        let period = element("core.reflect.period")
        let previous = element("core.reflect.period.previous")
        let next = element("core.reflect.period.next")
        XCTAssertTrue(period.waitForExistence(timeout: 8))
        XCTAssertTrue(element("core.reflect.share.plan").waitForExistence(timeout: 5))

        // It opens on the current week, which runs from Monday 08-03 on. There is nothing
        // later to step to, and an earlier week to step back to.
        XCTAssertEqual(period.label, "8월 3일–9일 · 진행 중")
        XCTAssertEqual(previous.label, "이전 주")
        XCTAssertEqual(next.label, "다음 주")
        XCTAssertTrue(previous.isEnabled)
        XCTAssertFalse(next.isEnabled)
        let currentPlan = element("core.reflect.share.plan").label
        XCTAssertEqual(currentPlan, "계획 6시간, 일·커리어 67%, 건강 33%")
        XCTAssertEqual(recordsLabel("core.reflect.completed"), "완료 1")
        capture("03g-reflect-stepper-current")

        // Back goes to the nearest earlier week that has area time. The fixture has none in the
        // week of 07-27, so that week is skipped. Both the label and the content change.
        previous.tap()
        waitForLabel(of: "core.reflect.period", toBe: "7월 20일–26일")
        waitForLabel(of: "core.reflect.share.plan", toBe: "계획 2시간, 일·커리어 50%, 건강 50%")
        XCTAssertEqual(element("core.reflect.share.done").label, "한 것 2시간, 일·커리어 50%, 건강 50%")
        XCTAssertEqual(recordsLabel("core.reflect.completed"), "완료 2")
        XCTAssertFalse(recordsHas("core.reflect.conflicting"))
        XCTAssertTrue(previous.isEnabled)
        XCTAssertTrue(next.isEnabled)
        capture("03h-reflect-stepper-earlier")

        // The block list and the item list follow the week that is shown.
        let factsRow = recordsLabel("core.reflect.facts")
        XCTAssertTrue(factsRow.contains("2건"), factsRow)

        // No week before 07-06 has area time, so the back arrow goes off.
        previous.tap()
        waitForLabel(of: "core.reflect.period", toBe: "7월 6일–12일")
        XCTAssertFalse(previous.isEnabled)
        XCTAssertTrue(next.isEnabled)

        // Forward skips the empty week again, and the last step is the current week.
        next.tap()
        waitForLabel(of: "core.reflect.period", toBe: "7월 20일–26일")
        next.tap()
        waitForLabel(of: "core.reflect.period", toBe: "8월 3일–9일 · 진행 중")
        waitForLabel(of: "core.reflect.share.plan", toBe: currentPlan)
        XCTAssertFalse(next.isEnabled)
        XCTAssertTrue(previous.isEnabled)
    }

    func testReflectPushedScreensFollowTheWeekThatIsShown() {
        tap("core.tab.reflect")
        XCTAssertTrue(element("core.reflect.share.plan").waitForExistence(timeout: 8))
        element("core.reflect.period.previous").tap()
        waitForLabel(of: "core.reflect.period", toBe: "7월 20일–26일")

        openRecords()
        tapAboveTheBar("core.reflect.items")
        XCTAssertTrue(app.navigationBars["항목별"].waitForExistence(timeout: 5))
        let items = app.descendants(matching: .any).matching(identifier: "core.reflect.item.row")
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 5))
        // The week has two blocks, a project's and a routine's, so there are two rows, and
        // every block of the week is done.
        XCTAssertEqual(items.count, 2)
        XCTAssertFalse(items.allElementsBoundByIndex.contains { $0.label.contains("기록 없음") })
        app.navigationBars.buttons.firstMatch.tap()

        tapAboveTheBar("core.reflect.facts")
        XCTAssertTrue(app.navigationBars["일정별 기록"].waitForExistence(timeout: 5))
        let facts = app.descendants(matching: .any).matching(identifier: "core.reflect.fact.row")
        XCTAssertTrue(facts.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(facts.count, 2)
        XCTAssertTrue(facts.allElementsBoundByIndex.allSatisfy { $0.label.contains("7월 20일 월") })
        app.navigationBars.buttons.firstMatch.tap()
        closeRecords()

        // Back on the tab it is still that week.
        XCTAssertEqual(element("core.reflect.period").label, "7월 20일–26일")
    }

    func testReflectUnitSelectorSwitchesToMonthAndCountsItsPeriod() {
        tap("core.tab.reflect")
        let unit = app.segmentedControls["core.reflect.unit"]
        let period = element("core.reflect.period")
        let previous = element("core.reflect.period.previous")
        let next = element("core.reflect.period.next")
        XCTAssertTrue(unit.waitForExistence(timeout: 8))
        XCTAssertTrue(element("core.reflect.share.plan").waitForExistence(timeout: 5))

        // Five units, in this order, and the week is the one that is shown.
        XCTAssertEqual(unit.label, "기간")
        XCTAssertEqual(unit.buttons.allElementsBoundByIndex.map(\.label), ["주", "월", "분기", "반기", "년"])
        XCTAssertTrue(unit.buttons["주"].isSelected)
        XCTAssertEqual(period.label, "8월 3일–9일 · 진행 중")
        XCTAssertEqual(recordsLabel("core.reflect.completed"), "완료 1")
        capture("03j-reflect-unit-week")

        // 월 opens this month, counted over the month: more blocks than the week has.
        unit.buttons["월"].tap()
        waitForLabel(of: "core.reflect.period", toBe: "2026년 8월 · 진행 중")
        XCTAssertTrue(unit.buttons["월"].isSelected)
        XCTAssertEqual(previous.label, "이전 달")
        XCTAssertEqual(next.label, "다음 달")
        XCTAssertTrue(previous.isEnabled)
        XCTAssertFalse(next.isEnabled)
        waitForLabel(of: "core.reflect.share.plan", toBe: "계획 8시간, 일·커리어 50%, 건강 50%")
        XCTAssertEqual(element("core.reflect.share.done").label, "한 것 3시간 30분, 일·커리어 29%, 건강 71%")
        openRecords()
        XCTAssertEqual(element("core.reflect.completed").label, "완료 3")
        XCTAssertEqual(element("core.reflect.partial").label, "일부 1")
        XCTAssertTrue(element("core.reflect.facts").label.contains("8건"), element("core.reflect.facts").label)
        closeRecords()
        capture("03k-reflect-unit-month")

        // The item list is the month's too. A routine has no weekly target there: 계획 N회, and a bar.
        openRecords()
        tapAboveTheBar("core.reflect.items")
        XCTAssertTrue(app.navigationBars["항목별"].waitForExistence(timeout: 5))
        let items = app.descendants(matching: .any).matching(identifier: "core.reflect.item.row")
        XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(items.count, 2)
        let routine = items.matching(NSPredicate(format: "label BEGINSWITH %@", "운동")).firstMatch
        XCTAssertEqual(routine.label, "운동, 계획 4회, 완료 2회 · 일부 1회 · 진행 중 1회")
        XCTAssertFalse(items.allElementsBoundByIndex.contains { $0.label.contains("목표") })
        app.navigationBars.buttons.firstMatch.tap()
        closeRecords()
        // The tab may still be scrolled down: bring the selector and the arrows back.
        for _ in 0..<6 where unit.frame.minY < 150 { app.swipeDown() }

        // Back goes to the nearest earlier month that has area time, skipping June.
        previous.tap()
        waitForLabel(of: "core.reflect.period", toBe: "2026년 7월")
        waitForLabel(of: "core.reflect.share.plan", toBe: "계획 2시간, 일·커리어 50%, 건강 50%")
        XCTAssertEqual(recordsLabel("core.reflect.completed"), "완료 2")
        XCTAssertTrue(next.isEnabled)

        // 주 shows the week that holds July 1, which starts on Monday 06-29.
        unit.buttons["주"].tap()
        waitForLabel(of: "core.reflect.period", toBe: "6월 29일–7월 5일")
        XCTAssertEqual(previous.label, "이전 주")
        XCTAssertEqual(next.label, "다음 주")

        // 년 shows the year that holds that week's start. The fixture has no earlier year.
        unit.buttons["년"].tap()
        waitForLabel(of: "core.reflect.period", toBe: "2026년 · 진행 중")
        XCTAssertEqual(previous.label, "이전 해")
        XCTAssertEqual(next.label, "다음 해")
        XCTAssertFalse(previous.isEnabled)
        XCTAssertFalse(next.isEnabled)

        // From the current period, 주 is this week again, and 분기 and 반기 are the current ones.
        unit.buttons["분기"].tap()
        waitForLabel(of: "core.reflect.period", toBe: "2026년 3분기 · 진행 중")
        XCTAssertEqual(previous.label, "이전 분기")
        unit.buttons["반기"].tap()
        waitForLabel(of: "core.reflect.period", toBe: "2026년 하반기 · 진행 중")
        XCTAssertEqual(previous.label, "이전 반기")
        unit.buttons["주"].tap()
        waitForLabel(of: "core.reflect.period", toBe: "8월 3일–9일 · 진행 중")
        waitForLabel(of: "core.reflect.share.plan", toBe: "계획 6시간, 일·커리어 67%, 건강 33%")
    }

    func testReflectCalibrationAppliesFromTheItemsScreenAndStaysThere() {
        tap("core.tab.reflect")
        openRecords()
        tapAboveTheBar("core.reflect.items")
        XCTAssertTrue(app.navigationBars["항목별"].waitForExistence(timeout: 5))
        let apply = element("core.reflect.calibration-apply")
        XCTAssertTrue(apply.waitForExistence(timeout: 5))
        XCTAssertEqual(apply.label, "3시간 6분으로 바꾸기")
        apply.tap()

        // The review reloads under the pushed screen, which must not close.
        XCTAssertTrue(apply.waitForNonExistence(timeout: 8))
        XCTAssertTrue(element("core.reflect.item.row").waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["항목별"].exists)
        XCTAssertTrue(app.staticTexts["변경 제안 없음 · 현재 예상과 같아요"].waitForExistence(timeout: 5))
    }

    func testReflectTabLastRowClearsTheBottomBar() {
        tap("core.tab.reflect")
        XCTAssertTrue(element("core.reflect.records").waitForExistence(timeout: 8))
        // The last row of the tab, the one row for the 기록 card and the two lists, scrolls clear of
        // the bar, where it can be tapped.
        assertLastRowClearsTheBottomBar(element("core.reflect.records"))
        capture("03d-reflect-bottom")
    }

    func testReflectPushedScreensOpenAndTheirLastRowClearsTheBottomBar() {
        // Larger text makes both lists taller than the screen, so the last row has to scroll
        // clear of the bar.
        relaunchWithLargeText()
        tap("core.tab.reflect")
        XCTAssertTrue(element("core.reflect.records").waitForExistence(timeout: 8))

        // The 기록 screen holds the card and the two rows, and its last row clears the bar.
        tapAboveTheBar("core.reflect.records")
        XCTAssertTrue(app.navigationBars["기록"].waitForExistence(timeout: 5))
        assertLastRowClearsTheBottomBar(element("core.reflect.facts"))
        capture("03d-reflect-records-bottom")

        tapAboveTheBar("core.reflect.items")
        XCTAssertTrue(app.navigationBars["항목별"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("core.reflect.item.row").waitForExistence(timeout: 5))
        let apply = element("core.reflect.calibration-apply")
        assertLastRowClearsTheBottomBar(apply)
        capture("03d-reflect-items-bottom")
        app.navigationBars.buttons.firstMatch.tap()

        tapAboveTheBar("core.reflect.facts")
        XCTAssertTrue(app.navigationBars["일정별 기록"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("core.reflect.fact.row").waitForExistence(timeout: 5))
        assertLastRowClearsTheBottomBar(element("core.reflect.unlinked"))
        capture("03e-reflect-facts-bottom")
    }

    /// 항목별 and 일정별 기록 push onto the navigation stack, and their rows scroll up under the
    /// status bar and the navigation bar. DESIGN.md says scrolled content never shows there, so
    /// the top bar covers it, as Reflect's own bar does.
    func testReflectPushedScreensHideScrolledRowsBehindAnOpaqueTopBar() throws {
        // Larger text makes both lists taller than the screen, so rows go up under the bar.
        relaunchWithLargeText()
        tap("core.tab.reflect")
        XCTAssertTrue(element("core.reflect.records").waitForExistence(timeout: 8))
        openRecords()
        XCTAssertTrue(element("core.reflect.items").waitForExistence(timeout: 8))

        tapAboveTheBar("core.reflect.items")
        try assertScrolledRowsAreHiddenBehindTheTopBar(
            title: "항목별", rows: "core.reflect.item.row", capture: "03f-reflect-items-scrolled"
        )
        app.navigationBars.buttons.firstMatch.tap()

        tapAboveTheBar("core.reflect.facts")
        try assertScrolledRowsAreHiddenBehindTheTopBar(
            title: "일정별 기록", rows: "core.reflect.fact.row", capture: "03g-reflect-facts-scrolled"
        )
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element("core.reflect.items").waitForExistence(timeout: 5), "The back button did not go back")
    }

    /// 모두 보기 pushes the whole list of a card, and its rows scroll up under the status bar and the
    /// navigation bar like those of the other pushed screens: the opaque top bar covers them.
    func testReflectWorkListsHideScrolledRowsBehindAnOpaqueTopBar() throws {
        // More projects than a card shows, at a text size that makes the list taller than the screen.
        relaunch(adding: [
            "-phase8ca1ManyWorkRows",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL",
        ])
        tap("core.tab.reflect")
        XCTAssertTrue(element("core.reflect.projects").waitForExistence(timeout: 8))
        tapAboveTheBar("core.reflect.projects.all")
        try assertScrolledRowsAreHiddenBehindTheTopBar(
            title: "프로젝트", rows: "core.reflect.project.row", capture: "03v-reflect-all-projects-scrolled"
        )
    }

    func testSecondaryManagementCapabilitiesRemainReachable() {
        tap("core.tab.plan")
        tap("core.plan.management")
        XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("management.lifeStructure").exists)
        XCTAssertTrue(element("management.calendarConnection").exists)
        XCTAssertTrue(element("management.dataSafety").exists)
        XCTAssertTrue(element("management.trustLedger").exists)
    }

    func testPlanCommandPreservesExistingReviewAndApprovalDestination() {
        // Plan opens on the planning screen itself since 2026-11-28.
        tap("core.tab.plan")
        XCTAssertTrue(element("phase6h.command").waitForExistence(timeout: 8))
        XCTAssertFalse(element("phase6h.applied").exists)
    }

    func testNowMarksThePresentBetweenEndedAndRemainingBlocks() {
        let marker = element("core.now.timeline.now")
        XCTAssertTrue(marker.waitForExistence(timeout: 5))
        XCTAssertEqual(marker.label, "지금 11:15")

        // At 11:15 the morning blocks have ended and the lunch block has not started.
        for title in ["레이블 정기 미팅", "아침 연습 Routine"] {
            XCTAssertLessThanOrEqual(block(titled: title).frame.maxY, marker.frame.minY, title)
        }
        XCTAssertGreaterThanOrEqual(block(titled: "점심과 산책").frame.minY, marker.frame.maxY)
    }

    /// The date stays in view while the timeline scrolls: the calendar's date row sits above its
    /// own scroll, where the pinned day row of the old timeline was held (2026-11-14, 2026-11-20).
    /// The calendar is Today's since 2026-11-28 (the name is from Plan), and its 일 is a flow with no
    /// rail, so the rail and its current time are 주's.
    func testPlanDrawsTheCurrentTimeOnTheRailAndKeepsTheDateInView() {
        showWeek()
        let currentTime = element("scheduleCalendar.week.currentTime")
        XCTAssertTrue(currentTime.waitForExistence(timeout: 5))
        XCTAssertEqual(currentTime.label, "현재 시간 11:15")

        let title = element("scheduleCalendar.dateTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let restingY = title.frame.minY
        let evening = element("scheduleCalendar.week.hour.18")
        let eveningY = evening.frame.minY
        for _ in 0..<3 { element("scheduleCalendar.week.timedVerticalScroll").swipeUp() }

        // The timeline moved under one date row, which stayed where it was, in view.
        XCTAssertLessThan(evening.frame.minY, eveningY, "The timeline did not scroll")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "scheduleCalendar.dateTitle").count, 1)
        XCTAssertEqual(title.frame.minY, restingY, accuracy: 1)
        XCTAssertGreaterThan(title.frame.minY, element("core.now.management").frame.maxY)
        XCTAssertLessThan(title.frame.maxY, bottomBarTop())
        XCTAssertTrue(currentTime.exists)
    }

    /// At large text the calendar's rail keeps each time on one line (2026-11-20): "09:00" wrapped
    /// into "09:" over "00", and the amber current time wrapped over the hour label. The calendar is
    /// Today's since 2026-11-28 (the name is from Plan's 일), and its rail is 주's.
    func testPlanDayRailKeepsItsTimesOnOneLineAtLargeText() {
        relaunchWithLargeText()
        showWeek()
        let currentTime = element("scheduleCalendar.week.currentTime")
        XCTAssertTrue(currentTime.waitForExistence(timeout: 5))
        XCTAssertEqual(currentTime.label, "현재 시간 11:15")
        let rail = element("scheduleCalendar.week.hourRail")
        XCTAssertTrue(rail.exists)
        // One line of the scaled caption is about 21pt; two lines would be over 40.
        XCTAssertLessThan(currentTime.frame.height, 34, "The current time wraps: \(currentTime.frame)")
        XCTAssertLessThanOrEqual(currentTime.frame.maxX, rail.frame.maxX + 1)
        sleep(1)
        capture("b17-large-text-day-rail")
    }

    /// Shows Today's calendar in 주.
    private func showWeek() {
        let mode = element("scheduleCalendar.mode")
        XCTAssertTrue(mode.waitForExistence(timeout: 8))
        mode.buttons["주"].tap()
        XCTAssertTrue(element("scheduleCalendar.week.horizontalScroll").waitForExistence(timeout: 5))
    }

    func testTopBarTitleIsNotASecondAccessibleTitleAndLeavesToolbarButtonsTappable() {
        // Plan is the planning screen since 2026-11-28, a list that scrolls under its large
        // title, here at large text.
        relaunchWithLargeText()
        tap("core.tab.plan")
        XCTAssertTrue(element("phase6h.command").waitForExistence(timeout: 5))
        // The static texts "Plan" over the bottom bar, whose tab has a "Plan" of its own.
        func titles() -> [XCUIElement] {
            app.staticTexts.matching(identifier: "Plan").allElementsBoundByIndex.filter {
                $0.frame.maxY < bottomBarTop()
            }
        }
        XCTAssertEqual(titles().count, 1)
        let menu = element("core.plan.management")
        // One slow drag from the large title, below the bar: a drag that starts on the bar does
        // not scroll (2026-11-14).
        let start = titles()[0].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: 0, dy: -220)),
            withVelocity: .slow,
            thenHoldForDuration: 0.4
        )
        sleep(1)

        // The large title is under the bar now, which shows. The bar's own title is not an
        // accessibility element, so "Plan" is still one static text there, the large title.
        let shown = titles()
        XCTAssertEqual(shown.count, 1, "The top bar's title is a second static text")
        XCTAssertLessThanOrEqual(shown.first?.frame.maxY ?? .infinity, menu.frame.maxY, "Plan did not scroll its title away")
        capture("04b-plan-top-bar-large-text")

        tap("core.plan.management")
        XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 5))
    }

    func testReflectTopBarTakesTheTouchInsteadOfTheContentItCovers() {
        tap("core.tab.reflect")
        let period = element("core.reflect.period")
        let previous = element("core.reflect.period.previous")
        XCTAssertTrue(period.waitForExistence(timeout: 8))
        XCTAssertEqual(period.label, "8월 3일–9일 · 진행 중")
        XCTAssertTrue(previous.isEnabled)
        let restingY = previous.frame.midY

        // Reflect has the toolbar of Now and Plan: the bar covers the status bar and the toolbar
        // row. Aim just below the toolbar's buttons, still inside the bar, at the right edge of the
        // arrow and clear of the menu button above its left part. Scroll until the arrow's frame
        // holds that point, where a touch would reach the arrow if the bar let it through. The
        // bar shows once the content has scrolled 52pt.
        let aim = element("core.reflect.management").frame.maxY + 5
        func isUnderTheAim() -> Bool {
            previous.frame.minY < aim - 4 && previous.frame.maxY > aim + 4
                && restingY - previous.frame.midY > 56
        }
        for _ in 0..<10 where !isUnderTheAim() {
            scroll(by: previous.frame.midY - aim)
        }
        sleep(1)
        XCTAssertTrue(isUnderTheAim(), "the back arrow is not under the toolbar row: \(previous.frame)")
        let center = CGPoint(x: previous.frame.maxX - 3, y: aim)

        // A real touch, not isHittable: the bar is hidden from accessibility, which that ignores.
        app.coordinate(withNormalizedOffset: CGVector(
            dx: center.x / app.frame.width,
            dy: center.y / app.frame.height
        )).tap()
        sleep(1)

        XCTAssertEqual(
            period.label, "8월 3일–9일 · 진행 중",
            "the week stepped back: the touch went through the bar"
        )
    }

    /// With `-phase8ca1ReloadProbe` every read of the schedule adds a block named for how many reads
    /// there have been, and every read of Plan's weekly list a routine named the same way (Plan is
    /// the list since 2026-11-28). A pull on Now and on Plan makes the screen read again, so the
    /// number it shows goes up, without a ↻ and without leaving the screen.
    func testPullingNowAndPlanDownReadsThemAgain() {
        relaunch(adding: ["-phase8ca1ReloadProbe"])

        XCTAssertTrue(element("core.now.block.in-progress").waitForExistence(timeout: 8))
        let nowBefore = readsShown()
        XCTAssertFalse(element("core.now.refresh").exists)
        pullDown()
        waitForReads(above: nowBefore, on: "Now")
        // The screen still works after it: its blocks are there and a tab opens.
        XCTAssertTrue(element("core.now.block.in-progress").waitForExistence(timeout: 5))
        capture("05a-now-after-pull")

        tap("core.tab.plan")
        XCTAssertTrue(element("phase6h.plan").waitForExistence(timeout: 8))
        let planBefore = readsShown(Self.listProbe)
        pullDown()
        waitForReads(above: planBefore, on: "Plan", probe: Self.listProbe)
        XCTAssertTrue(element("phase6h.plan").waitForExistence(timeout: 5))
        // The week's proposal still comes after it: 계획 세우기 reaches its card. It was drawn dashed on
        // the calendar too, until 박건 had that removed (2026-12-02, "없애자").
        tap("phase6h.plan")
        XCTAssertTrue(element("phase6h.proposal.review").waitForExistence(timeout: 8))
        capture("05b-plan-after-pull")
    }

    /// A day with one block does not fill the screen, and the pull still reads it again.
    func testPullingAShortDayDownReadsNowAgain() {
        relaunch(adding: ["-phase8ca1ReloadProbe", "-phase8ca1ReloadProbeAlone"])

        XCTAssertTrue(element("core.now.block.unconfirmed").waitForExistence(timeout: 8))
        XCTAssertFalse(element("core.now.block.in-progress").exists, "The day is not short")
        let before = readsShown()
        pullDown()
        waitForReads(above: before, on: "a short Now")
        capture("05c-short-now-after-pull")
    }

    /// The ↻ was the only retry of a screen that could not be read. With the first read failing,
    /// Now and Plan say so and offer 다시 시도, which reads again.
    func testNowAndPlanOfferARetryWhenTheyCannotBeRead() {
        relaunch(adding: ["-phase8ca1FirstReadFails"])
        XCTAssertTrue(app.staticTexts["일정을 불러오지 못했어요"].waitForExistence(timeout: 8))
        XCTAssertFalse(element("core.now.block.in-progress").exists)
        capture("05d-now-cannot-be-read")
        app.buttons["다시 시도"].tap()
        XCTAssertTrue(element("core.now.block.in-progress").waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["일정을 불러오지 못했어요"].exists)

        // Plan says so in its list, with the list's 다시 시도: Plan is the weekly list since
        // 2026-11-28, and the calendar it held (2026-11-20) is Today's.
        relaunch(adding: ["-phase8ca1FirstReadFails", "-phase8ca1StartPlan"])
        XCTAssertTrue(app.staticTexts["계획을 불러오지 못했어요"].waitForExistence(timeout: 8))
        XCTAssertFalse(element("phase6h.plan").exists)
        capture("05e-plan-cannot-be-read")
        app.buttons["다시 시도"].tap()
        XCTAssertTrue(element("phase6h.plan").waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["계획을 불러오지 못했어요"].exists)
    }

    private func waitForReads(above before: Int, on screen: String, probe: String = scheduleProbe) {
        let more = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in (self.probedReads(probe) ?? 0) > before }, object: nil
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [more], timeout: 8), .completed,
            "\(screen) read \(probedReads(probe) ?? 0) times after the pull, as before it (\(before))"
        )
    }

    func testReflectToolbarOpensManagementAndRefreshesTheWeekThatIsShown() {
        tap("core.tab.reflect")
        XCTAssertTrue(element("core.reflect.period").waitForExistence(timeout: 8))

        // The menu button opens Management, as Plan's does.
        tap("core.reflect.management")
        XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 5))
        XCTAssertTrue(element("management.lifeStructure").exists)
        app.navigationBars.buttons.firstMatch.tap()

        // Pulling the screen down reads the week that is shown again, not the current one.
        XCTAssertFalse(element("core.reflect.refresh").exists, "The ↻ is gone: the pull replaces it")
        element("core.reflect.period.previous").tap()
        waitForLabel(of: "core.reflect.period", toBe: "7월 20일–26일")
        waitForLabel(of: "core.reflect.share.plan", toBe: "계획 2시간, 일·커리어 50%, 건강 50%")
        pullDown()
        waitForLabel(of: "core.reflect.share.plan", toBe: "계획 2시간, 일·커리어 50%, 건강 50%")
        XCTAssertEqual(element("core.reflect.period").label, "7월 20일–26일")
        openRecords()
        XCTAssertTrue(element("core.reflect.completed").waitForExistence(timeout: 5))
        closeRecords()
    }

    func testReflectToolbarLooksLikeTheToolbarOfNowAndPlan() {
        tap("core.tab.now")
        XCTAssertTrue(element("core.now.management").waitForExistence(timeout: 5))
        let nowMenu = element("core.now.management").frame
        let nowPlus = element("directAdd.open").frame
        tap("core.tab.plan")
        XCTAssertTrue(element("core.plan.management").waitForExistence(timeout: 5))
        let planMenu = element("core.plan.management").frame
        tap("core.tab.reflect")
        XCTAssertTrue(element("core.reflect.management").waitForExistence(timeout: 5))
        let reflectMenu = element("core.reflect.management").frame
        let reflectPlus = element("directAdd.open").frame

        // The same place and the same size on the three tabs.
        func assertSame(_ frame: CGRect, as expected: CGRect, _ name: String) {
            XCTAssertEqual(frame.minX, expected.minX, accuracy: 0.5, name)
            XCTAssertEqual(frame.minY, expected.minY, accuracy: 0.5, name)
            XCTAssertEqual(frame.width, expected.width, accuracy: 0.5, name)
            XCTAssertEqual(frame.height, expected.height, accuracy: 0.5, name)
        }
        assertSame(planMenu, as: nowMenu, "Plan menu")
        assertSame(reflectMenu, as: nowMenu, "Reflect menu")
        assertSame(reflectPlus, as: nowPlus, "Reflect +")
        // They are the buttons the labels say, and no tab has a ↻ any more.
        XCTAssertEqual(element("core.reflect.management").label, "관리")
        XCTAssertEqual(element("directAdd.open").label, "추가")
        XCTAssertFalse(element("core.reflect.refresh").exists)
    }

    func testReflectToolbarButtonsStayTappableUnderTheTopBar() {
        tap("core.tab.reflect")
        XCTAssertTrue(element("core.reflect.share.plan").waitForExistence(timeout: 8))
        for _ in 0..<2 { app.swipeUp() }

        tap("core.reflect.management")
        XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 5))
    }

    func testPlusIsTheOnlyItemAtTheTopRightOfEveryTab() {
        // On each tab the + is the only item at the top right: on the row of that tab's ≡, at the
        // right edge, with no ↻ beside it. Pulling the screen down reads it again instead.
        func plusAtTheTopRight(on tab: String, menu: String, refresh: String) -> CGRect {
            tap(tab)
            XCTAssertTrue(element(menu).waitForExistence(timeout: 8), "No ≡ on \(tab)")
            let plus = element("directAdd.open")
            XCTAssertTrue(plus.waitForExistence(timeout: 5), "No + on \(tab)")
            XCTAssertEqual(plus.label, "추가", tab)
            XCTAssertTrue(plus.isHittable, "The + cannot be tapped on \(tab)")
            XCTAssertFalse(element(refresh).exists, "\(tab) still has a ↻")
            XCTAssertEqual(
                plus.frame.midY, element(menu).frame.midY, accuracy: 1,
                "\(tab): the + is not on the row of the ≡"
            )
            XCTAssertGreaterThan(
                plus.frame.minX, app.frame.width / 2,
                "\(tab): the + is not at the right"
            )
            XCTAssertEqual(
                app.buttons.matching(identifier: "directAdd.open").count, 1,
                "\(tab): more than one +"
            )
            return plus.frame
        }
        let nowPlus = plusAtTheTopRight(
            on: "core.tab.now", menu: "core.now.management", refresh: "core.now.refresh"
        )
        let planPlus = plusAtTheTopRight(
            on: "core.tab.plan", menu: "core.plan.management", refresh: "계획 새로고침"
        )
        let reflectPlus = plusAtTheTopRight(
            on: "core.tab.reflect", menu: "core.reflect.management", refresh: "core.reflect.refresh"
        )

        // The same place and the same size on the three tabs.
        func assertSame(_ frame: CGRect, as expected: CGRect, _ name: String) {
            XCTAssertEqual(frame.minX, expected.minX, accuracy: 0.5, name)
            XCTAssertEqual(frame.minY, expected.minY, accuracy: 0.5, name)
            XCTAssertEqual(frame.width, expected.width, accuracy: 0.5, name)
            XCTAssertEqual(frame.height, expected.height, accuracy: 0.5, name)
        }
        assertSame(planPlus, as: nowPlus, "Plan +")
        assertSame(reflectPlus, as: nowPlus, "Reflect +")

        // The bottom bar holds only the three tabs: equal columns across the bar, which keeps its
        // 18pt side padding.
        let tabs = ["core.tab.now", "core.tab.plan", "core.tab.reflect"].map { element($0) }
        let widths = tabs.map(\.frame.width)
        for width in widths {
            XCTAssertEqual(width, widths[0], accuracy: 2, "the tabs are not equal columns: \(widths)")
        }
        XCTAssertEqual(tabs[0].frame.minX, 18, accuracy: 1)
        XCTAssertEqual(tabs[2].frame.maxX, app.frame.width - 18, accuracy: 1)
        capture("04-top-bar-with-add")

        // It still opens the Direct Add sheet.
        element("directAdd.open").tap()
        XCTAssertTrue(app.staticTexts["추가"].waitForExistence(timeout: 5))
    }

    func testBottomBarHasOnlyTheThreeTabsWhenThereIsNothingToAdd() {
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = [
            "-phase8ca1CoreExperienceUITestFixture",
                "-today.dayStyle", "list",
            "-phase8ca1WithoutDirectAdd",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()
        XCTAssertTrue(element("core.tab.now").waitForExistence(timeout: 8))
        XCTAssertFalse(element("directAdd.open").exists, "the + shows although there is nothing to add")

        // Three equal columns across the bar, which keeps its 18pt side padding.
        let tabs = ["core.tab.now", "core.tab.plan", "core.tab.reflect"].map { element($0) }
        let widths = tabs.map(\.frame.width)
        for width in widths {
            XCTAssertEqual(width, widths[0], accuracy: 2, "the tabs are not equal columns: \(widths)")
        }
        XCTAssertEqual(tabs[0].frame.minX, 18, accuracy: 1)
        XCTAssertEqual(tabs[2].frame.maxX, app.frame.width - 18, accuracy: 1)
    }

    /// A tap on the tab that is shown takes it back to its root from 관리 and a screen under it. At
    /// the root the tap does nothing: Now and Plan read nothing again (the probe block says how
    /// often they read), and Reflect keeps the week it shows.
    func testTappingTheShownTabTakesItBackToItsRoot() {
        relaunch(adding: ["-phase8ca1ReloadProbe"])
        // Plan's root is the planning screen since 2026-11-28.
        for (tab, menu, root) in [
            ("core.tab.now", "core.now.management", "core.now.block.in-progress"),
            ("core.tab.plan", "core.plan.management", "phase6h.plan"),
            ("core.tab.reflect", "core.reflect.management", "core.reflect.period"),
        ] {
            tap(tab)
            XCTAssertTrue(element(root).waitForExistence(timeout: 8), "\(tab) did not open")
            if tab == "core.tab.reflect" {
                element("core.reflect.period.previous").tap()
                waitForLabel(of: "core.reflect.period", toBe: "7월 20일–26일")
                tap(tab)
                sleep(2)
                XCTAssertEqual(element("core.reflect.period").label, "7월 20일–26일", "Reflect started over")
            } else {
                // Plan reads its weekly list since 2026-11-28, so its probe is the list's.
                let probe = tab == "core.tab.plan" ? Self.listProbe : Self.scheduleProbe
                _ = readsShown(probe)
                sleep(2)
                let settled = probedReads(probe)
                tap(tab)
                sleep(2)
                XCTAssertEqual(probedReads(probe), settled, "\(tab) read again on a tap at its root")
            }

            tap(menu)
            XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 5), "\(tab): no 관리")
            tap("management.lifeStructure")
            XCTAssertTrue(app.staticTexts["가상 카테고리"].waitForExistence(timeout: 5), "\(tab): no screen under 관리")
            XCTAssertTrue(element(root).waitForNonExistence(timeout: 5), "\(tab): the root shows under the pushed screens")
            capture("06-\(tab)-under-management")

            tap(tab)
            XCTAssertTrue(element(root).waitForExistence(timeout: 5), "\(tab) did not go back to its root")
            XCTAssertTrue(
                app.staticTexts["가상 카테고리"].waitForNonExistence(timeout: 5),
                "\(tab): the screen under 관리 is still open"
            )
            XCTAssertTrue(app.navigationBars["관리"].waitForNonExistence(timeout: 5), "\(tab): 관리 is still open")
        }
        // Reflect still shows the week it showed before 관리.
        XCTAssertEqual(element("core.reflect.period").label, "7월 20일–26일")
    }

    func testNowToolbarButtonStaysTappableUnderTheTopBar() {
        XCTAssertTrue(element("core.now.block.in-progress").waitForExistence(timeout: 8))
        for _ in 0..<2 { app.swipeUp() }

        tap("core.now.management")
        XCTAssertTrue(app.navigationBars["관리"].waitForExistence(timeout: 5))
    }

    /// The labels of the rows with an identifier, in the order they are on screen, in the whole
    /// screen or in one container of it.
    private func rowLabels(_ identifier: String, in container: XCUIElement? = nil) -> [String] {
        let scope = container?.descendants(matching: .any) ?? app.descendants(matching: .any)
        return scope.matching(identifier: identifier).allElementsBoundByIndex.map(\.label)
    }

    /// The three lines of the 할 일 card: what was finished in the period, and what is left now.
    private func assertTasks(
        done: String, left: String, deadline: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(element("core.reflect.tasks.done").label, done, file: file, line: line)
        XCTAssertEqual(element("core.reflect.tasks.left").label, left, file: file, line: line)
        XCTAssertEqual(element("core.reflect.tasks.deadline").label, deadline, file: file, line: line)
    }

    /// The cards show no score, no rate, and no streak.
    private func assertNoScoreWords(in texts: [String], file: StaticString = #filePath, line: UInt = #line) {
        for text in texts {
            for word in ["%", "달성", "점수", "연속"] {
                XCTAssertFalse(text.contains(word), "\(word) in \(text)", file: file, line: line)
            }
        }
    }

    /// Launches again with more arguments than the fixture's own.
    private func relaunch(adding arguments: [String]) {
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = [
            "-phase8ca1CoreExperienceUITestFixture",
                "-today.dayStyle", "list",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
        ] + arguments
        app.launch()
        XCTAssertTrue(element("core.tab.now").waitForExistence(timeout: 8))
    }

    /// Opens the 기록 screen from the tab. The 기록 card and the rows 항목별 and 일정별 are on it.
    private func openRecords() {
        tapAboveTheBar("core.reflect.records")
        XCTAssertTrue(app.navigationBars["기록"].waitForExistence(timeout: 5), "The 기록 screen did not open")
    }

    /// Goes back from the 기록 screen to the tab, and up to its top, where the selector is.
    private func closeRecords() {
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(element("core.reflect.records").waitForExistence(timeout: 5), "Back did not reach the tab")
        for _ in 0..<8 where element("core.reflect.period").frame.minY < 150 { app.swipeDown() }
    }

    /// The label of an element of the 기록 screen, read from the tab and back.
    private func recordsLabel(_ identifier: String) -> String {
        openRecords()
        let label = element(identifier).label
        closeRecords()
        return label
    }

    /// Whether an element of the 기록 screen exists, from the tab and back.
    private func recordsHas(_ identifier: String) -> Bool {
        openRecords()
        let exists = element(identifier).exists
        closeRecords()
        return exists
    }

    /// The percent each area row gives in one column, "계획" or "한 것", read from its label.
    private func sharePercents(column: String) -> [Int] {
        app.descendants(matching: .any).matching(identifier: "core.reflect.share.row")
            .allElementsBoundByIndex.compactMap { row in
                row.label.components(separatedBy: ", ").first { $0.hasPrefix("\(column) ") }.flatMap {
                    Int($0.dropFirst(column.count + 1).dropLast())
                }
            }
    }

    private func waitForLabel(of identifier: String, toBe label: String) {
        let matches = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", label),
            object: element(identifier)
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [matches], timeout: 5), .completed,
            "\(identifier) is \"\(element(identifier).label)\", not \"\(label)\""
        )
    }

    private func relaunchWithLargeText() {
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = [
            "-phase8ca1CoreExperienceUITestFixture",
                "-today.dayStyle", "list",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL",
        ]
        app.launch()
        XCTAssertTrue(element("core.tab.now").waitForExistence(timeout: 8))
    }

    /// The top of the bottom bar: the highest of its three tabs.
    private func bottomBarTop() -> CGFloat {
        ["core.tab.now", "core.tab.plan", "core.tab.reflect"]
            .map { element($0) }.filter(\.exists).map { $0.frame.minY }.min() ?? app.frame.maxY
    }

    /// Scrolls until the element ends above the bottom bar, then taps it. A row whose frame
    /// is still under the bar counts as hittable, but the tap would land on the bar.
    private func tapAboveTheBar(_ identifier: String) {
        let target = element(identifier)
        for _ in 0..<10 where !target.exists || target.frame.maxY > bottomBarTop() {
            app.swipeUp()
        }
        XCTAssertTrue(target.exists, "Missing \(identifier)")
        XCTAssertLessThanOrEqual(target.frame.maxY, bottomBarTop(), "\(identifier) is under the bar")
        target.tap()
    }

    /// Scrolls to the end of a pushed list and checks that `last` ends above the bottom bar.
    private func assertLastRowClearsTheBottomBar(
        _ last: XCUIElement,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // A lazy list builds its last row only once it is near the screen.
        for _ in 0..<15 where !last.exists { app.swipeUp() }
        XCTAssertTrue(last.waitForExistence(timeout: 5), "Missing the last row", file: file, line: line)
        var previousY: CGFloat = -1
        for _ in 0..<12 where last.frame.minY != previousY || !last.isHittable {
            previousY = last.frame.minY
            app.swipeUp()
        }
        let barTop = bottomBarTop()
        XCTAssertLessThanOrEqual(
            last.frame.maxY, barTop,
            "The last row ends at \(last.frame.maxY), under the bar that starts at \(barTop)",
            file: file, line: line
        )
        XCTAssertTrue(last.isHittable, "The last row cannot be tapped", file: file, line: line)
    }

    private func tap(_ identifier: String) {
        let target = element(identifier)
        XCTAssertTrue(target.waitForExistence(timeout: 5), "Missing \(identifier)")
        revealAndTap(target)
    }

    private func launchRecoveryJourney() {
        app.terminate()
        app = XCUIApplication()
        app.launchArguments = [
            "-phase8ca1CoreExperienceUITestFixture",
                "-today.dayStyle", "list",
            "-phase8ca1RecoveryJourney",
            "-AppleLanguages", "(ko)",
            "-AppleLocale", "ko_KR",
            "-AppleInterfaceStyle", "Dark",
        ]
        app.launch()
    }

    private func revealAndTap(_ target: XCUIElement) {
        reveal(target)
        XCTAssertTrue(target.isHittable, "Not hittable \(target.identifier)")
        target.tap()
    }

    private func reveal(_ target: XCUIElement) {
        var attempts = 0
        while !target.isHittable, attempts < 6 {
            app.swipeUp()
            attempts += 1
        }
    }

    /// Scrolls the content up by `points` (down when negative) with one slow drag.
    private func scroll(by points: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        let end = app.coordinate(withNormalizedOffset: CGVector(
            dx: 0.5,
            dy: 0.6 - points / app.frame.height
        ))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.4)
    }

    /// Pulls the screen down from its top and lets go, as a finger does to read it again.
    private func pullDown() {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// What the probes of `-phase8ca1ReloadProbe` start with: the block of the schedule, which Today
    /// shows, and the routine of Plan's weekly list.
    private static let scheduleProbe = "읽은 횟수 "
    private static let listProbe = "목록 읽은 횟수 "

    /// How many times the fixture's schedule, or with `listProbe` Plan's list, has been read, which
    /// the probe says in its title: nil until a screen has shown it.
    private func probedReads(_ prefix: String = scheduleProbe) -> Int? {
        let probe = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", prefix)
        ).firstMatch
        guard probe.exists else { return nil }
        return Int(probe.label.dropFirst(prefix.count).prefix { $0.isNumber })
    }

    /// Waits for a screen to show the probe, and returns how many reads it says.
    private func readsShown(_ prefix: String = scheduleProbe) -> Int {
        let shown = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in self.probedReads(prefix) != nil }, object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [shown], timeout: 8), .completed, "The probe is not shown")
        return probedReads(prefix) ?? 0
    }

    /// The row of a block in Today's 일, found by its title. Since 2026-11-28 the row holds the
    /// identifier and the button in it the title.
    private func block(titled title: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'core.now.block.'"
        )).containing(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Opens at the top, where nothing is under the top bar, then scrolls to the end, where rows
    /// are. The top bar (the status bar and the navigation bar, down to the line under it) must
    /// look the same at both: if it did not cover the rows, they would show in it. It is the
    /// midnight of the bottom bar with a border line under it, as Reflect's own top bar is. The
    /// clock is left out of the comparison, since it changes on the minute. The title and the
    /// back button stay put and work.
    private func assertScrolledRowsAreHiddenBehindTheTopBar(
        title: String,
        rows identifier: String,
        capture name: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let bar = app.navigationBars[title]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "No \(title) bar", file: file, line: line)
        XCTAssertTrue(element(identifier).waitForExistence(timeout: 5), "No rows", file: file, line: line)
        let screenWidth = app.frame.width
        let band = CGRect(x: 0, y: 0, width: screenWidth, height: bar.frame.maxY)
        sleep(1)
        let resting = try XCTUnwrap(ScreenPixels(XCUIScreen.main.screenshot()), file: file, line: line)

        for _ in 0..<8 { app.swipeUp() }
        sleep(1)
        capture(name)
        let scrolled = try XCTUnwrap(ScreenPixels(XCUIScreen.main.screenshot()), file: file, line: line)

        // Some row is under the bar, or there is nothing here to hide.
        let underTheBar = app.descendants(matching: .any).matching(identifier: identifier)
            .allElementsBoundByIndex.filter { $0.frame.minY < band.maxY && $0.frame.maxY > band.minY }
        XCTAssertFalse(
            underTheBar.isEmpty,
            "No row of \(title) is under the top bar (down to \(band.maxY))",
            file: file, line: line
        )

        // The clock sits at the left of the status bar, above the navigation bar.
        let clock = CGRect(x: 0, y: 0, width: screenWidth * 0.35, height: bar.frame.minY)
        let difference = ScreenPixels.difference(
            resting, scrolled, in: band, excluding: [clock], pointWidth: screenWidth, tolerance: 8
        )
        XCTAssertLessThanOrEqual(
            Double(difference.differing) / Double(max(difference.total, 1)), 0.001,
            "\(difference.differing) of \(difference.total) pixels of the top bar of \(title) changed under the scrolled rows",
            file: file, line: line
        )

        // Midnight in the status bar and the navigation bar, away from the clock and the back
        // button, and the border line right under the bar. The colors are those of
        // MaruneVisualFoundation.midnight and .border.
        let statusFill = scrolled.color(at: CGPoint(x: 8, y: bar.frame.minY - 10), pointWidth: screenWidth)
        let barFill = scrolled.color(at: CGPoint(x: 8, y: bar.frame.midY), pointWidth: screenWidth)
        let borderLine = scrolled.color(at: CGPoint(x: 8, y: bar.frame.maxY + 0.5), pointWidth: screenWidth)
        for (what, color) in [("status bar", statusFill), ("navigation bar", barFill)] {
            XCTAssertTrue(
                color.isNear(red: 5, green: 8, blue: 26, tolerance: 3),
                "The \(what) of \(title) is \(color), not midnight", file: file, line: line
            )
        }
        XCTAssertTrue(
            borderLine.isNear(red: 48, green: 51, blue: 87, tolerance: 6),
            "The line under the bar of \(title) is \(borderLine), not the border color", file: file, line: line
        )

        XCTAssertTrue(bar.staticTexts[title].exists, "The title is gone", file: file, line: line)
        XCTAssertTrue(bar.buttons.firstMatch.isHittable, "The back button cannot be tapped", file: file, line: line)
    }

    /// The pixels of a screenshot, to compare two of them.
    private struct ScreenPixels {
        struct Color: CustomStringConvertible {
            let red: Int
            let green: Int
            let blue: Int

            var description: String { "(\(red), \(green), \(blue))" }

            func isNear(red: Int, green: Int, blue: Int, tolerance: Int) -> Bool {
                abs(self.red - red) <= tolerance && abs(self.green - green) <= tolerance
                    && abs(self.blue - blue) <= tolerance
            }
        }

        let width: Int
        let height: Int
        private let bytes: [UInt8]

        init?(_ screenshot: XCUIScreenshot) {
            guard let image = screenshot.image.cgImage else { return nil }
            let width = image.width
            let height = image.height
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }
            self.width = width
            self.height = height
            self.bytes = bytes
        }

        /// The color of the pixel under a point of the screen.
        func color(at point: CGPoint, pointWidth: CGFloat) -> Color {
            let scale = CGFloat(width) / pointWidth
            let x = min(max(Int(point.x * scale), 0), width - 1)
            let y = min(max(Int(point.y * scale), 0), height - 1)
            let index = (y * width + x) * 4
            return Color(red: Int(bytes[index]), green: Int(bytes[index + 1]), blue: Int(bytes[index + 2]))
        }

        /// How many pixels of `band` (in points) differ by more than `tolerance` in a color
        /// channel, out of all of them, leaving out the `masks`.
        static func difference(
            _ first: ScreenPixels,
            _ second: ScreenPixels,
            in band: CGRect,
            excluding masks: [CGRect],
            pointWidth: CGFloat,
            tolerance: Int
        ) -> (differing: Int, total: Int) {
            let scale = CGFloat(first.width) / pointWidth
            func pixels(_ rect: CGRect) -> (x: Range<Int>, y: Range<Int>) {
                let minX = max(0, Int(rect.minX * scale))
                let maxX = min(first.width, Int((rect.maxX * scale).rounded(.up)))
                let minY = max(0, Int(rect.minY * scale))
                let maxY = min(first.height, Int((rect.maxY * scale).rounded(.up)))
                return (minX..<max(minX, maxX), minY..<max(minY, maxY))
            }
            let area = pixels(band)
            let left = masks.map(pixels)
            var differing = 0
            var total = 0
            for y in area.y {
                for x in area.x where !left.contains(where: { $0.x.contains(x) && $0.y.contains(y) }) {
                    total += 1
                    let index = (y * first.width + x) * 4
                    let changed = (0..<3).contains {
                        abs(Int(first.bytes[index + $0]) - Int(second.bytes[index + $0])) > tolerance
                    }
                    if changed { differing += 1 }
                }
            }
            return (differing, total)
        }
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Phase8C-A1-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
