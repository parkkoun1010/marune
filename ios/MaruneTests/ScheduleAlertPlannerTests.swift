import Foundation
import Testing
@testable import Marune

/// 2026-12-03: what 관리 › 알림 sets, from the blocks, the choices, the time, and the calendar.
private enum AlertFixture {
    static let seoul = TimeZone(identifier: "Asia/Seoul")!
    static let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

    static func calendar(
        _ timeZone: TimeZone = seoul,
        identifier: Calendar.Identifier = .gregorian
    ) -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = timeZone
        return calendar
    }

    /// `hour:minute` on `day` December 2026.
    static func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, in timeZone: TimeZone = seoul) -> Date {
        calendar(timeZone).date(from: DateComponents(
            year: 2026, month: 12, day: day, hour: hour, minute: minute
        ))!
    }

    static let now = at(3, 9)

    static func block(
        _ title: String = "팀 회의",
        id: UUID = UUID(),
        kind: ScheduledBlockKind = .maruneFixed,
        source: ScheduleApprovalSource = .directUser,
        state: ScheduledPlanState = .planned,
        start: Date = at(3, 15),
        location: String? = nil,
        hasRecord: Bool = false
    ) -> ScheduleAlertBlock {
        ScheduleAlertBlock(
            id: id, title: title, location: location, kind: kind, approvalSource: source, planState: state,
            plannedStart: start, isAllDay: false, allDayStartDateKey: nil, allDayEndDateKey: nil,
            hasRecord: hasRecord
        )
    }

    /// A 메모 from `first` through `last` of December, made in Seoul.
    static func memo(
        _ title: String = "엄마 생신",
        id: UUID = UUID(),
        from first: Int,
        through last: Int? = nil,
        state: ScheduledPlanState = .planned,
        hasRecord: Bool = false
    ) -> ScheduleAlertBlock {
        ScheduleAlertBlock(
            id: id, title: title, location: nil, kind: .maruneFixed, approvalSource: .directUser, planState: state,
            plannedStart: at(first), isAllDay: true,
            allDayStartDateKey: String(format: "2026-12-%02d", first),
            allDayEndDateKey: String(format: "2026-12-%02d", (last ?? first) + 1),
            hasRecord: hasRecord
        )
    }

    static func alerts(
        _ blocks: [ScheduleAlertBlock],
        schedule: ScheduleAlertLead = .off,
        work: ScheduleAlertLead = .off,
        memo: ScheduleAlertMemoTime = .off,
        now: Date = now,
        calendar: Calendar = calendar()
    ) -> [ScheduleAlert] {
        ScheduleAlertPlanner.alerts(
            for: blocks,
            choices: ScheduleAlertChoices(schedule: schedule, work: work, memo: memo),
            now: now,
            calendar: calendar
        )
    }

    /// The kinds with a time that each choice is for, as the calendar names them.
    static let scheduleBlocks = [
        block("면담", kind: .maruneFixed),
        block("+로 만든 일정", kind: .projectStepWork, source: .directUser),
        block("예전 Apple 일정", kind: .appleFixed, source: .calendarImport),
        block("예전 가져온 일정", kind: .maruneFixed, source: .calendarImport),
    ]
    static let workBlocks = [
        block("할 일", kind: .flexibleWork, source: .planningProposal),
        block("프로젝트 할 일", kind: .projectStepWork, source: .planningProposal),
        block("루틴", kind: .routineOccurrence, source: .planningProposal),
        block("직접 잡은 루틴", kind: .routineOccurrence, source: .directUser),
    ]
    static let protectedKinds: [ScheduledBlockKind] = [
        .sleep, .meal, .transit, .lifeMaintenance, .recovery, .intentionalBuffer,
    ]
}

@Suite("The alerts to set")
struct ScheduleAlertPlannerTests {
    private typealias F = AlertFixture

    @Test("With every choice at 없음, which is how they start, nothing is set")
    func nothingByDefault() {
        #expect(ScheduleAlertChoices().areAllOff)
        #expect(F.alerts(F.scheduleBlocks + F.workBlocks + [F.memo(from: 5)]).isEmpty)
    }

    // MARK: each kind and each time

    @Test("An 일정 alerts at the time its choice says", arguments: [
        (ScheduleAlertLead.off, nil),
        (.atStart, F.at(3, 15)),
        (.minutes5, F.at(3, 14, 55)),
        (.minutes10, F.at(3, 14, 50)),
        (.minutes15, F.at(3, 14, 45)),
        (.minutes30, F.at(3, 14, 30)),
        (.hour1, F.at(3, 14)),
    ])
    func scheduleLead(_ lead: ScheduleAlertLead, _ fireDate: Date?) {
        for block in F.scheduleBlocks {
            #expect(F.alerts([block], schedule: lead).map(\.fireDate) == [fireDate].compactMap(\.self), "\(block.title)")
        }
    }

    @Test("A 할 일 and a 루틴 alert at the time their choice says", arguments: [
        (ScheduleAlertLead.off, nil),
        (.atStart, F.at(3, 15)),
        (.minutes5, F.at(3, 14, 55)),
        (.minutes10, F.at(3, 14, 50)),
        (.minutes15, F.at(3, 14, 45)),
        (.minutes30, F.at(3, 14, 30)),
        (.hour1, F.at(3, 14)),
    ])
    func workLead(_ lead: ScheduleAlertLead, _ fireDate: Date?) {
        for block in F.workBlocks {
            #expect(F.alerts([block], work: lead).map(\.fireDate) == [fireDate].compactMap(\.self), "\(block.title)")
        }
    }

    @Test("A 메모 alerts at 9 in the morning of its day, or of the day before", arguments: [
        (ScheduleAlertMemoTime.off, nil),
        (.sameDay, F.at(5, 9)),
        (.dayBefore, F.at(4, 9)),
    ])
    func memoTime(_ time: ScheduleAlertMemoTime, _ fireDate: Date?) {
        #expect(F.alerts([F.memo(from: 5)], memo: time).map(\.fireDate) == [fireDate].compactMap(\.self))
    }

    @Test("Each kind follows its own choice alone")
    func eachKindFollowsItsOwnChoice() {
        let blocks = F.scheduleBlocks + F.workBlocks + [F.memo(from: 5)]
        #expect(Set(F.alerts(blocks, schedule: .atStart).map(\.title)) == Set(F.scheduleBlocks.map(\.title)))
        #expect(Set(F.alerts(blocks, work: .atStart).map(\.title)) == Set(F.workBlocks.map(\.title)))
        #expect(F.alerts(blocks, memo: .sameDay).map(\.title) == ["엄마 생신"])
    }

    /// The calendar names a block's kind in one place (`ScheduleCalendarBlockCategory`). A change there
    /// that alerts do not follow fails here.
    @Test("The choice a block follows agrees with what the calendar calls it")
    func agreesWithTheCalendar() {
        for kind in ScheduledBlockKind.allCases {
            for source in ScheduleApprovalSource.allCases {
                for isAllDay in [false, true] {
                    let shown = ScheduleCalendarBlockPresentation(
                        block: ScheduleCalendarTestSupport.block(
                            suffix: 1, kind: kind, approvalSource: source, isAllDay: isAllDay
                        ),
                        execution: nil
                    ).category
                    let expected = switch shown {
                    case .fixedEvent, .external: "일정"
                    case .routine, .projectTask, .standaloneTask: "할 일과 루틴"
                    case .memo: "메모"
                    case .lifeFrame: "알림 없음"
                    }
                    let block = isAllDay
                        ? ScheduleAlertBlock(
                            id: UUID(), title: "종일", location: nil, kind: kind, approvalSource: source,
                            planState: .planned, plannedStart: F.at(5), isAllDay: true,
                            allDayStartDateKey: "2026-12-05", allDayEndDateKey: "2026-12-06", hasRecord: false
                        )
                        : F.block(kind: kind, source: source)
                    let followed = [
                        F.alerts([block], schedule: .atStart).isEmpty ? nil : "일정",
                        F.alerts([block], work: .atStart).isEmpty ? nil : "할 일과 루틴",
                        F.alerts([block], memo: .sameDay).isEmpty ? nil : "메모",
                    ].compactMap(\.self)
                    #expect(followed == (expected == "알림 없음" ? [] : [expected]), "\(kind), \(source), 종일 \(isAllDay)")
                }
            }
        }
    }

    // MARK: words

    @Test("The title is the block's, and the body its start time", arguments: [
        (F.at(3, 15), "오후 3:00 시작"),
        (F.at(3, 9, 5), "오전 9:05 시작"),
        (F.at(3, 12), "오후 12:00 시작"),
        (F.at(4, 0, 30), "오전 12:30 시작"),
        (F.at(3, 23, 45), "오후 11:45 시작"),
    ])
    func startTime(_ start: Date, _ body: String) {
        let alerts = F.alerts([F.block("팀 회의", start: start)], schedule: .atStart)
        #expect(alerts.map(\.title) == ["팀 회의"])
        #expect(alerts.map(\.body) == [body])
    }

    @Test("The body gives the place when the block has one", arguments: [
        ("학교 도서관", "오후 3:00 시작, 학교 도서관"),
        ("  학교 도서관 ", "오후 3:00 시작, 학교 도서관"),
        // Apple Calendar keeps a place's name and its address on lines of their own.
        ("시청\n서울 중구 세종대로 110\n", "오후 3:00 시작, 시청, 서울 중구 세종대로 110"),
        ("   ", "오후 3:00 시작"),
        ("", "오후 3:00 시작"),
    ])
    func place(_ location: String, _ body: String) {
        #expect(F.alerts([F.block(location: location)], schedule: .minutes10).map(\.body) == [body])
    }

    @Test("A 메모's body is its date, and one over several days alerts once, for its first day")
    func memoDates() {
        let alerts = F.alerts([F.memo("엄마 생신", from: 5), F.memo("제주 여행", from: 6, through: 8)], memo: .sameDay)
        #expect(alerts.map(\.title) == ["엄마 생신", "제주 여행"])
        #expect(alerts.map(\.body) == ["12월 5일", "12월 6일부터 12월 8일까지"])
        #expect(alerts.map(\.fireDate) == [F.at(5, 9), F.at(6, 9)])
    }

    // MARK: what is left out

    @Test("A cancelled or superseded block has no alert", arguments: [ScheduledPlanState.cancelled, .superseded])
    func notPlanned(_ state: ScheduledPlanState) {
        #expect(F.alerts([F.block(state: state)], schedule: .minutes10).isEmpty)
        #expect(F.alerts([F.memo(from: 5, state: state)], memo: .sameDay).isEmpty)
    }

    @Test("A block with a record has no alert")
    func recorded() {
        #expect(F.alerts([F.block(hasRecord: true)], schedule: .minutes10).isEmpty)
        #expect(F.alerts([F.block(kind: .flexibleWork, hasRecord: true)], work: .minutes10).isEmpty)
        #expect(F.alerts([F.memo(from: 5, hasRecord: true)], memo: .sameDay).isEmpty)
    }

    @Test("A 보호 일정 has no alert, whichever choices are on", arguments: F.protectedKinds)
    func protectedTime(_ kind: ScheduledBlockKind) {
        #expect(F.alerts([F.block(kind: kind)], schedule: .minutes10, work: .minutes10, memo: .sameDay).isEmpty)
    }

    @Test("A block that has started has no alert, and one that starts now has started")
    func started() {
        let blocks = [F.block("지난", start: F.at(3, 8)), F.block("지금", start: F.now), F.block("곧", start: F.at(3, 9, 1))]
        #expect(F.alerts(blocks, schedule: .atStart).map(\.title) == ["곧"])
    }

    @Test("An alert whose time has passed is not set, though its block is still to come")
    func leadHasPassed() {
        let blocks = [
            F.block("5분 뒤", start: F.at(3, 9, 5)),
            F.block("10분 뒤", start: F.at(3, 9, 10)),
            F.block("11분 뒤", start: F.at(3, 9, 11)),
        ]
        #expect(F.alerts(blocks, schedule: .minutes10).map(\.title) == ["11분 뒤"])
    }

    @Test("A 메모 that has begun has no alert, and one that is today has it until 9")
    func memoHasBegun() {
        let blocks = [F.memo("오늘", from: 3), F.memo("어제부터", from: 2, through: 9), F.memo("내일", from: 4)]
        #expect(F.alerts(blocks, memo: .sameDay, now: F.at(3, 8, 59)).map(\.title) == ["오늘", "내일"])
        #expect(F.alerts(blocks, memo: .sameDay, now: F.at(3, 9)).map(\.title) == ["내일"])
        #expect(F.alerts(blocks, memo: .dayBefore, now: F.at(3, 8, 59)).map(\.title) == ["내일"])
        #expect(F.alerts(blocks, memo: .dayBefore, now: F.at(3, 9)).isEmpty)
    }

    @Test("A 메모 without its date, which only damaged data has, has no alert")
    func memoWithoutDates() {
        let block = ScheduleAlertBlock(
            id: UUID(), title: "날짜 없음", location: nil, kind: .maruneFixed, approvalSource: .directUser,
            planState: .planned, plannedStart: F.at(5), isAllDay: true,
            allDayStartDateKey: nil, allDayEndDateKey: "2026-12-06", hasRecord: false
        )
        #expect(F.alerts([block], memo: .sameDay).isEmpty)
    }

    // MARK: 64

    @Test("The 64 nearest alerts are set, the nearest first")
    func keepsTheNearest() {
        let blocks = (0 ..< 100).map { F.block("\($0)", start: F.at(4).addingTimeInterval(Double($0) * 3_600)) }
        let alerts = F.alerts(blocks.shuffled(), schedule: .minutes10)
        #expect(ScheduleAlertPlanner.limit == 64)
        #expect(alerts.map(\.title) == (0 ..< 64).map(String.init))
    }

    @Test("Nearest counts from when the alert comes, across all three choices")
    func nearestIsByAlert() {
        let blocks = [
            F.block("할 일", kind: .flexibleWork, start: F.at(4, 8, 30)),
            F.block("일정", start: F.at(4, 9, 15)),
            F.memo("메모", from: 5),
        ] + (0 ..< 62).map { F.block("뒤 \($0)", start: F.at(6).addingTimeInterval(Double($0) * 3_600)) }
        let alerts = F.alerts(blocks, schedule: .hour1, work: .atStart, memo: .dayBefore)
        #expect(alerts.prefix(3).map(\.title) == ["일정", "할 일", "메모"])
        #expect(alerts.prefix(3).map(\.fireDate) == [F.at(4, 8, 15), F.at(4, 8, 30), F.at(4, 9)])
        #expect(alerts.count == 64)
        #expect(alerts.last?.title == "뒤 60")
    }

    @Test("Alerts at one time keep one order, however the blocks are read")
    func stableOrder() {
        let blocks = (0 ..< 80).map { F.block("\($0)") }
        let first = F.alerts(blocks, schedule: .minutes10)
        #expect(first.count == 64)
        #expect(F.alerts(blocks.reversed(), schedule: .minutes10) == first)
    }

    // MARK: identity

    @Test("The identifier comes from the block, and Marune knows its own")
    func identifier() throws {
        let id = UUID()
        let alert = try #require(F.alerts([F.block(id: id)], schedule: .minutes10).first)
        #expect(alert.identifier == ScheduleAlertPlanner.identifier(forBlockID: id))
        #expect(alert.identifier.contains(id.uuidString))
        #expect(ScheduleAlertPlanner.isMarunes(alert.identifier))
        #expect(!ScheduleAlertPlanner.isMarunes("another"))
        #expect(!ScheduleAlertPlanner.isMarunes(id.uuidString))
    }

    @Test("A block moved in place keeps its identifier and alerts at its new time")
    func movedInPlace() {
        let id = UUID()
        let before = F.alerts([F.block(id: id, start: F.at(3, 15))], schedule: .minutes10)
        let after = F.alerts([F.block(id: id, start: F.at(3, 17))], schedule: .minutes10)
        #expect(before.map(\.identifier) == after.map(\.identifier))
        #expect(after.map(\.fireDate) == [F.at(3, 16, 50)])
        #expect(after.map(\.body) == ["오후 5:00 시작"])
    }

    @Test("A block another took the place of alerts only as the other")
    func movedAsAnother() {
        let successor = UUID()
        let alerts = F.alerts([
            F.block(state: .superseded, start: F.at(3, 15)),
            F.block(id: successor, start: F.at(3, 17)),
        ], schedule: .minutes10)
        #expect(alerts.map(\.identifier) == [ScheduleAlertPlanner.identifier(forBlockID: successor)])
        #expect(alerts.map(\.fireDate) == [F.at(3, 16, 50)])
    }

    // MARK: time zones

    @Test("A time is one instant everywhere, said in the time of where the user is")
    func timeAbroad() {
        let blocks = [F.block(start: F.at(4, 15))]
        let seoul = F.alerts(blocks, schedule: .minutes10)
        let abroad = F.alerts(blocks, schedule: .minutes10, calendar: F.calendar(F.losAngeles))
        #expect(abroad.map(\.fireDate) == seoul.map(\.fireDate))
        #expect(seoul.map(\.body) == ["오후 3:00 시작"])
        #expect(abroad.map(\.body) == ["오후 10:00 시작"])
    }

    @Test("A 메모 is its date wherever the user is, so its 9 in the morning is theirs")
    func memoAbroad() {
        let blocks = [F.memo(from: 5)]
        let abroad = F.calendar(F.losAngeles)
        #expect(F.alerts(blocks, memo: .sameDay, calendar: abroad).map(\.fireDate) == [F.at(5, 9, in: F.losAngeles)])
        #expect(F.alerts(blocks, memo: .dayBefore, calendar: abroad).map(\.fireDate) == [F.at(4, 9, in: F.losAngeles)])
        #expect(F.alerts(blocks, memo: .sameDay, calendar: abroad).map(\.body) == ["12월 5일"])
        // 8 in the morning there, when the day is over in Seoul, where it was made.
        #expect(F.alerts(blocks, memo: .sameDay, now: F.at(5, 8, in: F.losAngeles), calendar: abroad).count == 1)
    }

    @Test("9 in the morning is 9 on both sides of a clock change")
    func clockChange() throws {
        // Clocks in Los Angeles go forward at 2 on 2027-03-14, so that day has 23 hours.
        let abroad = F.calendar(F.losAngeles)
        func on(_ day: Int, _ hour: Int = 0) -> Date {
            abroad.date(from: DateComponents(year: 2027, month: 3, day: day, hour: hour))!
        }
        func memo(_ day: Int) -> ScheduleAlertBlock {
            ScheduleAlertBlock(
                id: UUID(), title: "\(day)", location: nil, kind: .maruneFixed, approvalSource: .directUser,
                planState: .planned, plannedStart: on(day), isAllDay: true,
                allDayStartDateKey: "2027-03-\(day)", allDayEndDateKey: "2027-03-\(day + 1)", hasRecord: false
            )
        }
        let alerts = F.alerts([memo(14), memo(15)], memo: .dayBefore, calendar: abroad)
        try #require(alerts.map(\.fireDate) == [on(13, 9), on(14, 9)])
        #expect(alerts[1].fireDate.timeIntervalSince(alerts[0].fireDate) == 23 * 3_600)
        let same = F.alerts([memo(14), memo(15)], memo: .sameDay, calendar: abroad)
        #expect(same.map(\.fireDate) == [on(14, 9), on(15, 9)])
    }

    @Test("A device on another calendar sets the same alerts")
    func otherCalendar() {
        let buddhist = F.calendar(identifier: .buddhist)
        let blocks = [F.block(), F.memo(from: 5, through: 7)]
        #expect(F.alerts(blocks, schedule: .minutes10, memo: .sameDay, calendar: buddhist)
                == F.alerts(blocks, schedule: .minutes10, memo: .sameDay))
    }
}

@Suite("The choices of 관리 › 알림")
struct ScheduleAlertChoiceTests {
    private func withStore(_ body: (ScheduleAlertChoiceStore) -> Void) {
        let name = "ScheduleAlertChoiceTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        body(ScheduleAlertChoiceStore(defaults: defaults))
    }

    @Test("They start at 없음")
    func startOff() {
        withStore { #expect($0.load() == ScheduleAlertChoices(schedule: .off, work: .off, memo: .off)) }
    }

    @Test("Each is kept, apart from the others")
    func kept() {
        withStore { store in
            for lead in ScheduleAlertLead.allCases {
                for time in ScheduleAlertMemoTime.allCases {
                    let choices = ScheduleAlertChoices(schedule: lead, work: .minutes5, memo: time)
                    store.save(choices)
                    #expect(store.load() == choices)
                }
            }
            store.save(ScheduleAlertChoices(schedule: .off, work: .hour1, memo: .off))
            #expect(store.load() == ScheduleAlertChoices(schedule: .off, work: .hour1, memo: .off))
        }
    }

    @Test("A stored value this build does not know reads as 없음")
    func unknownValue() {
        withStore { store in
            store.save(ScheduleAlertChoices(schedule: .minutes10, work: .minutes10, memo: .dayBefore))
            store.defaults.set("minutes45", forKey: ScheduleAlertChoiceStore.scheduleKey)
            store.defaults.set(10, forKey: ScheduleAlertChoiceStore.workKey)
            #expect(store.load() == ScheduleAlertChoices(schedule: .off, work: .off, memo: .dayBefore))
        }
    }

    @Test("The menus say what the choices are")
    func names() {
        #expect(ScheduleAlertLead.allCases.map(\.koreanName)
                == ["없음", "시작할 때", "5분 전", "10분 전", "15분 전", "30분 전", "1시간 전"])
        #expect(ScheduleAlertMemoTime.allCases.map(\.koreanName) == ["없음", "당일 오전 9시", "하루 전 오전 9시"])
    }
}
