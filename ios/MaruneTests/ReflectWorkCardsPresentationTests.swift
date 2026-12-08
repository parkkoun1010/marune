import Foundation
import Testing
@testable import Marune

/// The words and numbers of the three cards, from cards that were counted by hand. The clock is
/// Wednesday 2026-08-19 15:00, so a deadline in another year names its year.
@Suite("Reflect work cards: presentation")
struct ReflectWorkCardsPresentationTests {
    private let calendar = ReflectRealityFixture.calendar

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, calendar: Calendar? = nil) -> Date {
        let calendar = calendar ?? self.calendar
        return calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: year, month: month, day: day, hour: hour
        ))!
    }

    private func routine(
        _ n: Int, _ title: String, resting: Bool = false, planned: Int = 0, completed: Int = 0,
        partial: Int = 0, normal: Int = 0, reduced: Int = 0, minimum: Int = 0
    ) -> ReviewWorkCards.RoutineEntry {
        ReviewWorkCards.RoutineEntry(
            id: ReflectShareFixture.id(n), title: title, isResting: resting, planned: planned,
            completed: completed, partial: partial, normal: normal, reduced: reduced, minimum: minimum
        )
    }

    private func project(
        _ n: Int, _ title: String, onHold: Bool = false, deadline: Date? = nil,
        counted: Int = 0, done: Int = 0, stepsOnHold: Int = 0, minutes: Int = 0
    ) -> ReviewWorkCards.ProjectEntry {
        ReviewWorkCards.ProjectEntry(
            id: ReflectShareFixture.id(n), title: title, isOnHold: onHold, deadline: deadline,
            stepsCounted: counted, stepsDone: done, stepsOnHold: stepsOnHold, doneMinutes: minutes,
            hasBlocks: minutes > 0
        )
    }

    private func presentation(
        _ cards: ReviewWorkCards, calendar: Calendar? = nil
    ) throws -> ReviewPresentation {
        var snapshot = try ReflectRealityFixture.mixedWeek().review()
        snapshot.workCards = cards
        return ReviewPresentationMapper(calendar: calendar ?? self.calendar).map(snapshot)
    }

    private func tasks(
        done: Int = 0, left: Int = 0, nearest: ReviewWorkCards.NearestDeadline? = nil
    ) -> ReviewWorkCards.TaskSummary {
        ReviewWorkCards.TaskSummary(completedInPeriod: done, left: left, nearest: nearest)
    }

    // MARK: 루틴

    @Test("a routine row says its count, its sizes, and 일부, and a routine at rest says so")
    func routineRows() throws {
        let result = try presentation(ReviewWorkCards(
            routines: [
                routine(1, "운동", planned: 8, completed: 5, partial: 1, normal: 3, reduced: 1, minimum: 1),
                routine(2, "요가", resting: true, planned: 3, completed: 2, normal: 2),
                routine(3, "필라테스", planned: 2, partial: 1),
                routine(4, "독서"),
                routine(5, "명상", resting: true),
            ],
            projects: [], tasks: tasks()
        )).routines.rows

        #expect(result.map(\.amountText) == [
            "8회 중 5회", "3회 중 2회", "2회 중 0회", "이 기간에 계획이 없어요", "쉬는 중",
        ])
        #expect(result.map(\.detailText) == [
            "평소 3 · 줄임 1 · 최소 1 · 일부 1회", "지금 쉬는 중 · 평소 2", "일부 1회", "", "",
        ])
        #expect(result.map(\.accessibilityLabel) == [
            "운동, 8회 중 5회, 평소 3, 줄임 1, 최소 1, 일부 1회",
            "요가, 3회 중 2회, 지금 쉬는 중, 평소 2",
            "필라테스, 2회 중 0회, 일부 1회",
            "독서, 이 기간에 계획이 없어요",
            "명상, 쉬는 중",
        ])
        // 2026-11-22: 쉬는 중 has no mark before it any more, so the row has no mark to carry.
    }

    @Test("a size with none is left out, and nothing says a miss")
    func routineRowsNameNoMiss() throws {
        let rows = try presentation(ReviewWorkCards(
            routines: [routine(1, "운동", planned: 12, completed: 0)], projects: [], tasks: tasks()
        )).routines.rows
        #expect(rows[0].amountText == "12회 중 0회")
        #expect(rows[0].detailText.isEmpty)
    }

    // MARK: 프로젝트

    @Test("a project row names its deadline, its 할 일 now, its time in the period, and what is extra")
    func projectRows() throws {
        let result = try presentation(ReviewWorkCards(
            routines: [],
            projects: [
                project(1, "취업 준비", deadline: date(2026, 11, 30, 10), counted: 4, done: 2, stepsOnHold: 1, minutes: 105),
                // A deadline in another year names the year, and no deadline names nothing.
                project(2, "신년 계획", onHold: true, deadline: date(2027, 1, 5, 10)),
                project(3, "마감 없는 일", counted: 3, done: 3, minutes: 360),
                // A deadline that has passed reads like any other.
                project(4, "지난 마감", deadline: date(2026, 3, 1, 10), counted: 1, done: 0, minutes: 30),
            ],
            tasks: tasks()
        )).projects.rows

        #expect(result.map(\.deadlineText) == ["마감 11월 30일", "마감 2027년 1월 5일", nil, "마감 3월 1일"])
        #expect(result.map(\.stepsText) == ["할 일 4개 중 2개 끝", "할 일 없음", "할 일 3개 중 3개 끝", "할 일 1개 중 0개 끝"])
        #expect(result.map(\.timeText) == ["1시간 45분", "0분", "6시간", "30분"])
        #expect(result.map(\.extraText) == ["보류 1개", "지금 보류", nil, nil])
        #expect(result[0].accessibilityLabel
            == "취업 준비, 마감 11월 30일, 지금 할 일 4개 중 2개 끝, 이 기간 1시간 45분, 보류 1개")
        #expect(result[1].accessibilityLabel
            == "신년 계획, 마감 2027년 1월 5일, 지금 할 일 없음, 이 기간 0분, 지금 보류")
        #expect(result[2].accessibilityLabel == "마감 없는 일, 지금 할 일 3개 중 3개 끝, 이 기간 6시간")
    }

    @Test("a project's deadline is its calendar date in the device's calendar")
    func projectDeadlineDate() throws {
        // 23:30 in Seoul on 11-30 is 09:30 on 11-30 in New York, so both say 11-30.
        let late = calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: 2026, month: 11, day: 30, hour: 23, minute: 30
        ))!
        let rows = try presentation(ReviewWorkCards(
            routines: [], projects: [project(1, "마감", deadline: late)], tasks: tasks()
        )).projects.rows
        #expect(rows[0].deadlineText == "마감 11월 30일")

        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let inNewYork = try presentation(ReviewWorkCards(
            routines: [], projects: [project(1, "마감", deadline: date(2026, 12, 1, 3, calendar: calendar))],
            tasks: tasks()
        ), calendar: newYork).projects.rows
        // 03:00 on 12-01 in Seoul is 13:00 on 11-30 in New York.
        #expect(inNewYork[0].deadlineText == "마감 11월 30일")
    }

    // MARK: 할 일

    @Test("the task lines name the period's count, today's count, and the nearest deadline")
    func taskLines() throws {
        let exact = try presentation(ReviewWorkCards(
            routines: [], projects: [],
            tasks: tasks(done: 2, left: 5, nearest: ReviewWorkCards.NearestDeadline(
                titles: ["발표 자료"], deadline: .exactDateTime(date(2026, 8, 20, 15))
            ))
        )).tasks
        #expect(exact.doneText == "끝낸 할 일 2개")
        #expect(exact.leftText == "남은 할 일 5개")
        #expect(exact.deadlineText == "마감 가까운 것 · 발표 자료 8월 20일 15:00")
        #expect(exact.doneLabel == "이 기간 끝낸 할 일 2개")
        #expect(exact.leftLabel == "지금 남은 할 일 5개")
        #expect(exact.deadlineLabel == "지금 마감 가까운 것, 발표 자료, 8월 20일 15:00")
        #expect(exact.footnote == "상태를 완료로 바꾼 할 일만 셈")

        let tied = try presentation(ReviewWorkCards(
            routines: [], projects: [],
            tasks: tasks(left: 2, nearest: ReviewWorkCards.NearestDeadline(
                titles: ["과제 제출", "보고서"],
                deadline: try! WorkItemDeadline.dateOnly(
                    localDateKey: "2026-08-21", timeZoneIdentifier: "Asia/Seoul"
                )
            ))
        )).tasks
        #expect(tied.deadlineText == "마감 가까운 것 · 과제 제출 외 1개 8월 21일")
        #expect(tied.deadlineLabel == "지금 마감 가까운 것, 과제 제출 외 1개, 8월 21일")

        let otherYear = try presentation(ReviewWorkCards(
            routines: [], projects: [],
            tasks: tasks(left: 1, nearest: ReviewWorkCards.NearestDeadline(
                titles: ["신년 계획"],
                deadline: try! WorkItemDeadline.dateOnly(
                    localDateKey: "2027-01-05", timeZoneIdentifier: "Asia/Seoul"
                )
            ))
        )).tasks
        #expect(otherYear.deadlineText == "마감 가까운 것 · 신년 계획 2027년 1월 5일")
    }

    @Test("an empty part says it is empty")
    func emptyParts() throws {
        let result = try presentation(.empty)
        #expect(result.routines.rows.isEmpty)
        #expect(result.routines.emptyText == "이 기간에 루틴이 없어요.")
        #expect(result.projects.rows.isEmpty)
        #expect(result.projects.emptyText == "이 기간에 프로젝트가 없어요.")
        // No rows, so no footnote about rows.
        #expect(result.projects.footnote == nil)
        #expect(result.tasks.doneText == "끝낸 할 일 0개")
        #expect(result.tasks.leftText == "남은 할 일 0개")
        #expect(result.tasks.deadlineText == "마감 가까운 것 · 없음")
        #expect(result.tasks.deadlineLabel == "지금 마감 가까운 것, 없음")
    }

    @Test("a date-only deadline keeps its own date and an exact one is shown in the device's zone")
    func deadlineZones() throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let cards = ReviewWorkCards(
            routines: [], projects: [],
            tasks: tasks(left: 1, nearest: ReviewWorkCards.NearestDeadline(
                titles: ["발표 자료"], deadline: .exactDateTime(date(2026, 8, 20, 15))
            ))
        )
        // 15:00 on 08-20 in Seoul is 02:00 the same day in New York.
        #expect(try presentation(cards, calendar: newYork).tasks.deadlineText
            == "마감 가까운 것 · 발표 자료 8월 20일 02:00")

        let civil = ReviewWorkCards(
            routines: [], projects: [],
            tasks: tasks(left: 1, nearest: ReviewWorkCards.NearestDeadline(
                titles: ["하와이 마감"],
                deadline: try! WorkItemDeadline.dateOnly(
                    localDateKey: "2026-08-21", timeZoneIdentifier: "Pacific/Honolulu"
                )
            ))
        )
        for zone in [calendar, newYork] {
            #expect(try presentation(civil, calendar: zone).tasks.deadlineText
                == "마감 가까운 것 · 하와이 마감 8월 21일")
        }
    }

    // MARK: 모두 보기

    @Test("a card shows five rows, and a longer list says how many 모두 보기 opens")
    func rowLimit() throws {
        func routines(_ count: Int) -> [ReviewWorkCards.RoutineEntry] {
            (1...count).map { routine($0, "루틴 \($0)", planned: 1, completed: 1, normal: 1) }
        }
        let five = try presentation(ReviewWorkCards(routines: routines(5), projects: [], tasks: tasks())).routines
        #expect(five.shown.count == 5)
        #expect(five.totalWhenCapped == nil)

        let six = try presentation(ReviewWorkCards(routines: routines(6), projects: [], tasks: tasks())).routines
        #expect(six.shown.map(\.title) == (1...5).map { "루틴 \($0)" })
        #expect(six.rows.count == 6)
        #expect(six.totalWhenCapped == 6)
    }

    @Test("the project card carries its footnote only with rows")
    func projectFootnote() throws {
        let result = try presentation(ReviewWorkCards(
            routines: [], projects: [project(1, "취업 준비", minutes: 60)], tasks: tasks()
        )).projects
        #expect(result.footnote == "완료는 계획한 길이로 셈")
    }

    // MARK: 말

    @Test("no string of the cards has a percent, a score, or a streak")
    func noRatesOrJudgment() throws {
        let result = try presentation(ReviewWorkCards(
            routines: [
                routine(1, "운동", planned: 8, completed: 5, partial: 1, normal: 3, reduced: 1, minimum: 1),
                routine(2, "요가", resting: true, planned: 3, completed: 2, normal: 2),
                routine(3, "독서"), routine(4, "명상", resting: true),
            ],
            projects: [project(1, "취업 준비", deadline: date(2026, 3, 1), counted: 4, done: 2, stepsOnHold: 1, minutes: 105)],
            tasks: tasks(done: 2, left: 5, nearest: ReviewWorkCards.NearestDeadline(
                titles: ["발표 자료"], deadline: .exactDateTime(date(2026, 8, 20, 15))
            ))
        ))
        var strings = result.routines.rows.flatMap { [$0.amountText, $0.detailText, $0.accessibilityLabel] }
        strings += result.projects.rows.flatMap {
            [$0.stepsText, $0.timeText, $0.deadlineText ?? "", $0.extraText ?? "", $0.accessibilityLabel]
        }
        strings += [
            result.tasks.doneText, result.tasks.leftText, result.tasks.deadlineText,
            result.tasks.doneLabel, result.tasks.leftLabel, result.tasks.deadlineLabel, result.tasks.footnote,
            result.routines.emptyText, result.projects.emptyText, result.projects.footnote ?? "",
        ]
        for text in strings {
            for word in ["%", "달성", "점수", "연속", "실패", "놓친", "밀린", "못 함"] {
                #expect(!text.contains(word), "\"\(text)\" says \(word)")
            }
        }
    }

    // MARK: 날짜

    @Test("the dates of the task detail and the cards read in Korean on a 24-hour clock")
    func dateText() {
        #expect(ReflectDateText.dateTime(date(2026, 9, 5, 9), calendar: calendar, referenceYear: 2026) == "9월 5일 09:00")
        #expect(ReflectDateText.dateTime(date(2027, 1, 5, 15), calendar: calendar, referenceYear: 2026) == "2027년 1월 5일 15:00")
        #expect(ReflectDateText.date(date(2026, 11, 30, 10), calendar: calendar, referenceYear: 2026) == "11월 30일")
        #expect(ReflectDateText.monthDay(year: 2026, month: 8, day: 1, referenceYear: 2026) == "8월 1일")
        #expect(ReflectDateText.deadline(.none, calendar: calendar, referenceYear: 2026) == nil)
    }
}
