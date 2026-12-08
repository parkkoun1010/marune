import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Marune

@Suite("Direct Add transient drafts")
struct DirectAddDraftTests {
    @Test("The menu exposes exactly the six agreed user meanings, 메모 right after 일정")
    func menuMeanings() {
        #expect(DirectAddKind.allCases == [.schedule, .memo, .task, .project, .routine, .lifeFrame])
        #expect(DirectAddKind.allCases.map(\.title) == ["일정", "메모", "할 일", "프로젝트", "루틴", "보호 일정"])
        #expect(DirectAddKind.memo.symbolName == ScheduleCalendarBlockCategory.memo.systemImage)
    }

    @Test("Creating an Area inline preserves the current item draft and selects it")
    func inlineAreaPreservesDraft() {
        let areaID = UUID()
        var session = DirectAddSessionDraft()
        session.begin(.task)
        session.task.title = "지원서 제출"
        session.task.estimatedMinutes = 50
        session.task.deadlineMode = .dateOnly

        session.selectInlineArea(areaID)

        #expect(session.task.title == "지원서 제출")
        #expect(session.task.estimatedMinutes == 50)
        #expect(session.task.deadlineMode == .dateOnly)
        #expect(session.task.lifeAreaID == areaID)
    }

    @Test("Beginning a new addition cannot leak a previous draft")
    func newAdditionStartsClean() {
        var session = DirectAddSessionDraft()
        session.begin(.schedule)
        session.schedule.title = "이전 일정"
        session.schedule.lifeAreaID = UUID()
        session.schedule.projectID = UUID()
        session.schedule.estimatedMinutes = 75
        session.memo.title = "이전 메모"
        session.memo.lifeAreaID = UUID()

        session.begin(.routine)

        #expect(session.schedule.title.isEmpty)
        #expect(session.schedule.lifeAreaID == nil)
        #expect(session.schedule.projectID == nil)
        #expect(session.schedule.estimatedMinutes == nil)
        #expect(session.memo.title.isEmpty)
        #expect(session.memo.lifeAreaID == nil)
        #expect(session.task.title.isEmpty)
        #expect(session.task.lifeAreaID == nil)
        #expect(session.project == DirectAddProjectDraft())
        #expect(session.routine == DirectAddRoutineDraft())
        #expect(session.selectedKind == .routine)
    }

    @Test("Date-only task deadline has no fabricated time")
    func dateOnlyDeadlineRemainsDateOnly() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = 2026
        components.month = 9
        components.day = 18
        components.hour = 16
        components.minute = 30
        let date = try #require(components.date)
        var draft = DirectAddTaskDraft()
        draft.deadlineMode = .dateOnly
        draft.deadlineDate = date

        let deadline = try draft.deadline(calendar: calendar)

        #expect(deadline.kind == .dateOnly)
        #expect(deadline.localDateKey == "2026-09-18")
        #expect(deadline.timeZoneIdentifier == "Asia/Seoul")
        #expect(deadline.exactDate == nil)
    }

    // MARK: - The time a new 일정 begins with (2026-12-03)

    /// A day and time of September 2026 in Seoul.
    private func seoul(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
        seoulCalendar.date(from: DateComponents(
            year: 2026, month: 9, day: day, hour: hour, minute: minute, second: second
        ))!
    }

    private var seoulCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    @Test("A new 일정 begins at the next whole hour, for one hour")
    func scheduleBeginsAtTheNextWholeHour() {
        for (now, day, start, end) in [
            (seoul(18, 9), seoul(18, 0), 9 * 60, 10 * 60),
            (seoul(18, 9, 1), seoul(18, 0), 10 * 60, 11 * 60),
            (seoul(18, 13, 59), seoul(18, 0), 14 * 60, 15 * 60),
            (seoul(18, 14, 0, 30), seoul(18, 0), 15 * 60, 16 * 60),
            (seoul(18, 0), seoul(18, 0), 0, 60),
            // The last hour of the day ends at midnight.
            (seoul(18, 22, 10), seoul(18, 0), 23 * 60, 0),
            (seoul(18, 23), seoul(18, 0), 23 * 60, 0),
            // Past 23:00 it is the next day, over the end of a month too.
            (seoul(18, 23, 0, 1), seoul(19, 0), 0, 60),
            (seoul(18, 23, 45), seoul(19, 0), 0, 60),
            (seoul(30, 23, 45), seoul(31, 0), 0, 60),
        ] {
            var session = DirectAddSessionDraft()
            session.begin(.schedule, referenceDate: now, calendar: seoulCalendar)
            #expect(seoulCalendar.startOfDay(for: session.schedule.date) == day, "\(now)")
            #expect(session.schedule.startMinute == start, "\(now)")
            #expect(session.schedule.endMinute == end, "\(now)")
            #expect(session.task.deadlineDate == now, "A 할 일's deadline still begins at the time itself")
        }
    }

    @Test("The hour and the day are those of the calendar given")
    func scheduleBeginsInTheCalendarGiven() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        var session = DirectAddSessionDraft()
        // 03:20 in Seoul is 18:20 of the day before in UTC.
        session.begin(.schedule, referenceDate: seoul(18, 3, 20), calendar: utc)
        #expect(utc.component(.day, from: session.schedule.date) == 17)
        #expect(session.schedule.startMinute == 19 * 60)
        #expect(session.schedule.endMinute == 20 * 60)
    }

    @Test("An 일정 opened on a time has its day, start, and end, and another one begins afresh")
    func scheduleOpensOnATime() {
        var session = DirectAddSessionDraft()
        session.begin(
            .schedule,
            referenceDate: seoul(18, 9, 1),
            interval: DateInterval(start: seoul(21, 14, 30), end: seoul(21, 15, 15)),
            calendar: seoulCalendar
        )
        #expect(session.selectedKind == .schedule)
        #expect(seoulCalendar.startOfDay(for: session.schedule.date) == seoul(21, 0))
        #expect(session.schedule.startMinute == 14 * 60 + 30)
        #expect(session.schedule.endMinute == 15 * 60 + 15)

        // Over midnight, the day is the start's.
        session.begin(
            .schedule,
            referenceDate: seoul(18, 9, 1),
            interval: DateInterval(start: seoul(21, 23, 30), end: seoul(22, 0, 30)),
            calendar: seoulCalendar
        )
        #expect(seoulCalendar.startOfDay(for: session.schedule.date) == seoul(21, 0))
        #expect(session.schedule.startMinute == 23 * 60 + 30)
        #expect(session.schedule.endMinute == 30)

        session.begin(.schedule, referenceDate: seoul(18, 9, 1), calendar: seoulCalendar)
        #expect(seoulCalendar.startOfDay(for: session.schedule.date) == seoul(18, 0))
        #expect(session.schedule.startMinute == 10 * 60)
    }

    /// The form as the app shows it, in a sheet over another screen.
    @MainActor
    @Test(
        "An 일정 or 메모 form opened on a time has the keyboard in its name, and one without a time does not",
        .serialized,
        arguments: [DirectAddKind.schedule, .memo], [true, false]
    )
    func formOpenedOnATimeTakesItsName(kind: DirectAddKind, opensOnTime: Bool) async throws {
        let persistence = try PersistenceController.preview()
        let calendar = seoulCalendar
        let now = seoul(18, 9, 1)
        let form = DirectAddFlowView(
            scheduleStore: persistence.planningOwner,
            planningDataSource: PlanningCommandDataSource(store: persistence.planningOwner, calendar: calendar),
            operationalGate: persistence.operationalGate,
            initialKind: kind,
            initialInterval: opensOnTime
                ? DateInterval(start: seoul(21, 14, 30), end: seoul(21, 15, 15)) : nil,
            calendar: calendar,
            now: { now }
        )
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        )
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Color.black
            .sheet(isPresented: .constant(true)) {
                form.presentationDetents([.height(530), .large])
            }
            .modelContainer(persistence.container))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        /// The name, the form's one field, once the sheet shows it.
        func name(in view: UIView) -> UITextField? {
            (view as? UITextField) ?? view.subviews.lazy.compactMap(name).first
        }
        func wait(_ seconds: TimeInterval, until condition: () -> Bool) async throws {
            let deadline = Date().addingTimeInterval(seconds)
            while !condition(), Date() < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        try await wait(20) { name(in: window) != nil }
        try await wait(opensOnTime ? 20 : 1) { name(in: window)?.isFirstResponder == true }
        #expect(name(in: window)?.isFirstResponder == opensOnTime)

        guard kind == .memo else { return }
        /// 시작 날짜 and 종료 날짜, in this order.
        func pickers(in view: UIView) -> [UIDatePicker] {
            (view as? UIDatePicker).map { [$0] } ?? view.subviews.flatMap(pickers)
        }
        let day = opensOnTime ? seoul(21, 0) : seoul(18, 0)
        #expect(pickers(in: window).map(\.date) == [day, day])
        #expect(pickers(in: window).map(\.minimumDate) == [nil, day], "The last day is not picked before the first")
    }

    @Test("Moving the start of a new 일정 moves its end as much, and the end alone changes the length")
    func scheduleEndFollowsItsStart() {
        var draft = DirectAddScheduleDraft()
        draft.moveStart(to: 13 * 60 + 15)
        #expect(draft.startMinute == 13 * 60 + 15)
        #expect(draft.endMinute == 14 * 60 + 15)

        // The end alone: the start stays, and the next move keeps the new 90 minutes.
        draft.endMinute = 14 * 60 + 45
        #expect(draft.startMinute == 13 * 60 + 15)
        draft.moveStart(to: 23 * 60)
        #expect(draft.startMinute == 23 * 60)
        #expect(draft.endMinute == 30, "Past midnight")
        draft.moveStart(to: 8 * 60)
        #expect(draft.endMinute == 9 * 60 + 30, "And back")

        // The same start and end are a whole day, and stay one.
        draft.endMinute = 8 * 60
        draft.moveStart(to: 17 * 60 + 45)
        #expect(draft.endMinute == 17 * 60 + 45)
    }

    // MARK: - The days of a new 메모 (2026-12-03)

    @Test("A new 메모 is on today alone, in no 카테고리")
    func memoBeginsToday() {
        for now in [seoul(18, 0), seoul(18, 9, 1), seoul(18, 23, 59, 59)] {
            var session = DirectAddSessionDraft()
            session.begin(.memo, referenceDate: now, calendar: seoulCalendar)
            #expect(session.selectedKind == .memo)
            #expect(session.memo.title.isEmpty)
            #expect(session.memo.lifeAreaID == nil)
            #expect(session.memo.firstDay == seoul(18, 0), "\(now)")
            #expect(session.memo.lastDay == seoul(18, 0), "\(now)")
        }
        // The day is the one of the calendar given: 03:20 in Seoul is the day before in UTC.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        var session = DirectAddSessionDraft()
        session.begin(.memo, referenceDate: seoul(18, 3, 20), calendar: utc)
        #expect(utc.component(.day, from: session.memo.firstDay) == 17)
        #expect(utc.component(.day, from: session.memo.lastDay) == 17)
    }

    @Test("A 메모 opened on an interval has its first and last day, and an end at midnight is the day before")
    func memoOpensOnDays() {
        for (start, end, first, last) in [
            // A day held on the calendar.
            (seoul(21, 0), seoul(21, 0, 0, 1), 21, 21),
            (seoul(21, 0), seoul(22, 0), 21, 21),
            (seoul(21, 14, 30), seoul(21, 15, 15), 21, 21),
            (seoul(21, 0), seoul(24, 0), 21, 23),
            (seoul(21, 18), seoul(23, 9), 21, 23),
            (seoul(21, 23, 30), seoul(22, 0, 0, 1), 21, 22),
            // No length at all, at midnight too.
            (seoul(21, 0), seoul(21, 0), 21, 21),
            (seoul(21, 9), seoul(21, 9), 21, 21),
        ] {
            var session = DirectAddSessionDraft()
            session.begin(
                .memo,
                referenceDate: seoul(18, 9, 1),
                interval: DateInterval(start: start, end: end),
                calendar: seoulCalendar
            )
            #expect(session.memo.firstDay == seoul(first, 0), "\(start) – \(end)")
            #expect(session.memo.lastDay == seoul(last, 0), "\(start) – \(end)")
        }

        // Another one begins afresh, on today.
        var session = DirectAddSessionDraft()
        session.begin(
            .memo, referenceDate: seoul(18, 9), interval: DateInterval(start: seoul(21, 0), end: seoul(24, 0)),
            calendar: seoulCalendar
        )
        session.memo.title = "제주 여행"
        session.begin(.memo, referenceDate: seoul(18, 9), calendar: seoulCalendar)
        #expect(session.memo.title.isEmpty)
        #expect([session.memo.firstDay, session.memo.lastDay] == [seoul(18, 0), seoul(18, 0)])
    }

    @Test("Moving the first day of a 메모 moves its last as much, and the last never comes before the first")
    func memoLastDayFollowsTheFirst() {
        var draft = DirectAddMemoDraft()
        draft.setDays(DateInterval(start: seoul(18, 9), duration: 0), calendar: seoulCalendar)

        // One day stays one day, forward and back, whatever the time picked has.
        draft.moveFirstDay(to: seoul(21, 15, 30), calendar: seoulCalendar)
        #expect([draft.firstDay, draft.lastDay] == [seoul(21, 0), seoul(21, 0)])
        draft.moveFirstDay(to: seoul(10, 23, 59), calendar: seoulCalendar)
        #expect([draft.firstDay, draft.lastDay] == [seoul(10, 0), seoul(10, 0)])

        // Three days stay three, over the end of a month too.
        draft.moveLastDay(to: seoul(12, 15), calendar: seoulCalendar)
        #expect([draft.firstDay, draft.lastDay] == [seoul(10, 0), seoul(12, 0)])
        draft.moveFirstDay(to: seoul(29, 8), calendar: seoulCalendar)
        #expect([draft.firstDay, draft.lastDay] == [seoul(29, 0), seoul(31, 0)])

        // The last day alone changes the length, and stops at the first.
        draft.moveLastDay(to: seoul(30, 8), calendar: seoulCalendar)
        #expect([draft.firstDay, draft.lastDay] == [seoul(29, 0), seoul(30, 0)])
        draft.moveLastDay(to: seoul(3, 8), calendar: seoulCalendar)
        #expect([draft.firstDay, draft.lastDay] == [seoul(29, 0), seoul(29, 0)])
    }

    @Test("A 메모 is saved on the days picked, the day after its last as the end, a day of 23 hours too")
    func memoDatesToSave() throws {
        var draft = DirectAddMemoDraft()
        draft.setDays(DateInterval(start: seoul(21, 0), end: seoul(24, 0)), calendar: seoulCalendar)
        let trip = try draft.dates(calendar: seoulCalendar)
        #expect([trip.startDateKey, trip.endDateKeyExclusive] == ["2026-09-21", "2026-09-24"])
        #expect([trip.start, trip.endExclusive] == [seoul(21, 0), seoul(24, 0)])
        #expect(trip.timeZoneIdentifier == "Asia/Seoul")

        // New York moves its clocks forward on March 8, 2026.
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        func march(_ day: Int, _ hour: Int = 0) -> Date {
            newYork.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
        }
        draft.setDays(DateInterval(start: march(7), end: march(8)), calendar: newYork)
        draft.moveFirstDay(to: march(8, 12), calendar: newYork)
        #expect([draft.firstDay, draft.lastDay] == [march(8), march(8)])
        draft.moveLastDay(to: march(9, 12), calendar: newYork)
        draft.moveFirstDay(to: march(7, 12), calendar: newYork)
        #expect([draft.firstDay, draft.lastDay] == [march(7), march(8)], "Two days stay two over the short day")
        let dates = try draft.dates(calendar: newYork)
        #expect([dates.startDateKey, dates.endDateKeyExclusive] == ["2026-03-07", "2026-03-09"])
    }

    @Test("Reality review binds the complete mutation payload before confirmation awaits")
    func realityReviewBindsMutationPayload() throws {
        let reviewedAreaID = UUID()
        let editedAreaID = UUID()
        let reviewedSchedule = DirectScheduleWriteValues(
            plannedStart: Date(timeIntervalSince1970: 1_800_000_000),
            plannedEnd: Date(timeIntervalSince1970: 1_800_003_600),
            timeZoneIdentifier: "Asia/Seoul"
        )
        let reviewedWorkItem = WorkItemWriteValues(
            title: "검토한 일정",
            notes: nil,
            status: .notStarted,
            estimatedMinutes: 60,
            isCritical: false,
            deadline: .none,
            placement: .standalone(lifeAreaID: reviewedAreaID)
        )
        let pendingPayload = DirectAddScheduleMutationPayload.newWorkItem(
            workItem: reviewedWorkItem,
            schedule: reviewedSchedule
        )
        let referenceNow = reviewedSchedule.plannedStart.addingTimeInterval(-3_600)
        let scope = try PlanningRevisionScope(
            referenceNow: referenceNow,
            horizon: DateInterval(
                start: referenceNow,
                end: reviewedSchedule.plannedEnd.addingTimeInterval(86_400)
            ),
            evidenceStart: referenceNow,
            entityLimit: 10,
            confirmedIntents: []
        )
        let pendingReview = DirectAddPendingScheduleReview(
            review: DirectScheduleConflictReview(
                candidateInterval: try PlanningTimeInterval(
                    start: reviewedSchedule.plannedStart,
                    end: reviewedSchedule.plannedEnd
                ),
                conflictingPlannedBlockIDs: [UUID()],
                basedOnRevision: PlanningRevision(rawValue: "reviewed-payload"),
                revisionScope: scope
            ),
            mutation: pendingPayload,
            scheduleTitle: reviewedWorkItem.title,
            conflictingPlanTitles: ["겹치는 계획"]
        )

        let editedPayload = DirectAddScheduleMutationPayload.newWorkItem(
            workItem: WorkItemWriteValues(
                title: "나중에 편집한 일정",
                notes: nil,
                status: .notStarted,
                estimatedMinutes: 30,
                isCritical: false,
                deadline: .none,
                placement: .standalone(lifeAreaID: editedAreaID)
            ),
            schedule: DirectScheduleWriteValues(
                plannedStart: reviewedSchedule.plannedStart.addingTimeInterval(7_200),
                plannedEnd: reviewedSchedule.plannedEnd.addingTimeInterval(7_200),
                timeZoneIdentifier: "Asia/Seoul"
            )
        )

        let confirmationPayload = pendingReview.mutation
        #expect(confirmationPayload != editedPayload)
        #expect(confirmationPayload.schedule == reviewedSchedule)
        #expect(pendingReview.scheduleTitle == "검토한 일정")
        guard case .newWorkItem(let boundWorkItem, let boundSchedule) = confirmationPayload else {
            Issue.record("Expected the reviewed new-WorkItem payload")
            return
        }
        #expect(boundWorkItem == reviewedWorkItem)
        #expect(boundSchedule == reviewedSchedule)
    }
}
