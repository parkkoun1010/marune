#if DEBUG
import SwiftData
import SwiftUI

// MVP (submission 2026-12-08): the screenshot and UI-test week of this flow; the demo seed is built elsewhere.
/// A small usual week in an in-memory store, with a Saturday 일정 that the week's stamp meets, so Plan opens on the
/// 이번 주 card and 이번 주 맞추기 has deadlines and changes to show. The app's clock stands at this week's
/// Wednesday 09:05, so a new 일정 opens on 10:00. Launch with `-weekBalanceUITestFixture`.
enum WeekBalanceFixture {
    static let argument = "-weekBalanceUITestFixture"

    @MainActor
    static func makeView() -> some View {
        let persistence = try! PersistenceController.preview()
        let calendar = Calendar.current
        let monday = MaruneWeekSemantics.interval(containing: Date(), calendar: calendar).start
        let wednesday = calendar.date(byAdding: DateComponents(day: 2, hour: 9, minute: 5), to: monday)!
        seed(persistence.container.mainContext, monday: monday, calendar: calendar)
        let now: @Sendable () -> Date = { wednesday }
        let planning = PlanningCommandDataSource(
            store: persistence.planningOwner, calendar: calendar, currentTimeProvider: now
        )
        return PlanningInteractionCoreHost(persistence: persistence, planningDataSource: planning, calendar: calendar, now: now)
            .modelContainer(persistence.container)
    }

    @MainActor
    private static func seed(_ context: ModelContext, monday: Date, calendar: Calendar) {
        let made = calendar.date(byAdding: .day, value: -14, to: monday)!
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(byAdding: DateComponents(day: day, hour: hour, minute: minute), to: monday)!
        }
        let hobby = LifeArea(name: "취미", sortOrder: 0, createdAt: made, colorHex: "#AD51A7")
        let fitness = LifeArea(name: "운동", sortOrder: 1, createdAt: made, colorHex: "#067D4D")
        let dev = LifeArea(name: "개발", sortOrder: 2, createdAt: made, colorHex: "#C74007")
        let job = LifeArea(name: "시험", sortOrder: 3, createdAt: made, colorHex: "#1B76E7")
        let life = LifeArea(name: "생활", sortOrder: 4, createdAt: made, colorHex: "#9B852B")
        for area in [hobby, fitness, dev, job, life] { context.insert(area) }

        func routine(_ title: String, _ area: LifeArea, _ minutes: Int, anytime: Bool) -> Routine {
            let routine = Routine(
                title: title, normalMinutes: minutes, reducedMinutes: minutes, minimumMinutes: minutes,
                targetOccurrencesPerWeek: 3, lifeArea: area, createdAt: made
            )
            if anytime { routine.availableWindowsData = try? UsualWeekAvailability.anytime.encoded() }
            context.insert(routine)
            return routine
        }
        let reading = routine("독서", hobby, 60, anytime: false)
        let knitting = routine("뜨개질", hobby, 45, anytime: true)
        let drawing = routine("드로잉", hobby, 90, anytime: true)
        let workout = routine("운동", fitness, 105, anytime: false)
        let team = Project(title: "팀 프로젝트", status: .active, paceState: .frontline, lifeArea: dev, createdAt: made)
        team.availableWindowsData = try? UsualWeekAvailability.anytime.encoded()
        let applications = Project(title: "문제집", status: .active, paceState: .frontline, lifeArea: job, createdAt: made)
        context.insert(team)
        context.insert(applications)
        context.insert(WorkItem(
            title: "API 설계", estimatedMinutes: 360,
            deadline: WorkItemDeadline(kind: .exactDateTime, localDateKey: nil, timeZoneIdentifier: nil, exactDate: at(4, 18)),
            project: team, createdAt: made
        ))
        context.insert(WorkItem(
            title: "A과목 시험", estimatedMinutes: 120,
            deadline: WorkItemDeadline(kind: .exactDateTime, localDateKey: nil, timeZoneIdentifier: nil, exactDate: at(3, 23, 59)),
            project: applications, createdAt: made
        ))

        let (mon, tue, wed, thu, fri, sat, sun) = (1 << 1, 1 << 2, 1 << 3, 1 << 4, 1 << 5, 1 << 6, 1)
        let weekdays = mon | tue | wed | thu | fri
        func slot(_ label: String, _ days: Int, _ treatment: RecurringTimePatternTreatment, _ start: Int, _ minutes: Int,
                  routine: Routine? = nil, project: Project? = nil, rest: Int? = nil) {
            let shape: RecurringLocalTimeShape = treatment == .usualFree
                ? .flexibleProtected(windowStartMinute: start, windowLengthMinutes: minutes, requiredProtectedMinutes: rest ?? 0)
                : .fixed(startMinute: start, durationMinutes: minutes)
            context.insert(RecurringTimePattern(try! RecurringTimePatternValue(
                label: label, kind: .custom, weekdays: RecurringWeekdaySet(bitmask: days), timeShape: shape,
                treatment: treatment, origin: .manual, projectID: project?.id, routineID: routine?.id, createdAt: made
            )))
        }
        slot("독서", weekdays, .usualFixed, 8 * 60 + 30, 60, routine: reading)
        slot("팀 프로젝트", mon | wed | fri, .usualFixed, 10 * 60, 150, project: team)
        slot("문제집", tue | thu, .usualFixed, 14 * 60, 90, project: applications)
        slot("드로잉", tue | thu, .usualShortenable, 17 * 60, 90, routine: drawing)
        slot("뜨개질", mon | wed | fri, .usualFixed, 17 * 60 + 45, 45, routine: knitting)
        slot("완충", weekdays, .usualBuffer, 18 * 60 + 30, 60)
        slot("자유", weekdays, .usualFree, 19 * 60 + 30, 90)
        slot("운동", mon | tue | thu | fri, .usualFixed, 21 * 60, 105, routine: workout)
        slot("팀 프로젝트", sat, .usualFixed, 9 * 60 + 30, 180, project: team)
        slot("자유", sat, .usualFree, 13 * 60 + 30, 360, rest: 360)
        slot("뜨개질", sat | sun, .usualFixed, 19 * 60 + 30, 45, routine: knitting)
        slot("드로잉", sat | sun, .usualShortenable, 20 * 60 + 30, 120, routine: drawing)
        slot("문제집", sun, .usualFixed, 10 * 60 + 30, 120, project: applications)
        slot("운동", sun, .usualFixed, 17 * 60 + 30, 105, routine: workout)
        slot("자유", sun, .usualFree, 13 * 60 + 30, 120, rest: 120)
        context.insert(RecurringTimePattern(try! RecurringTimePatternValue(
            label: "수면", kind: .sleep, weekdays: RecurringWeekdaySet(bitmask: 0b111_1111),
            timeShape: .fixed(startMinute: 23 * 60 + 30, durationMinutes: 8 * 60), treatment: .unavailable,
            origin: .manual, createdAt: made
        )))
        context.insert(RecurringTimePattern(try! RecurringTimePatternValue(
            label: "점심", kind: .meal, weekdays: RecurringWeekdaySet(bitmask: 0b111_1111),
            timeShape: .fixed(startMinute: 12 * 60 + 30, durationMinutes: 60), treatment: .unavailable,
            origin: .manual, createdAt: made
        )))

        // Saturday's family day, an 일정 put down with + before the week was stamped.
        let outing = WorkItem(title: "가족 행사", standaloneLifeArea: life, createdAt: made)
        let block = ScheduledBlock(
            title: "가족 행사", kind: .projectStepWork, constraint: .hard, availability: .busy, approvalSource: .directUser,
            plannedStart: at(5, 8, 30), plannedEnd: at(5, 22, 30), estimatedMinutes: 840, isUserLocked: true,
            lifeArea: life, createdAt: made
        )
        context.insert(outing)
        context.insert(block)
        context.insert(ProjectWorkBlock(
            workItemIDSnapshot: outing.id, workItemTitleSnapshot: "가족 행사", estimatedMinutesSnapshot: 840,
            workItem: outing, scheduledBlock: block, createdAt: made
        ))
        try? context.save()
    }
}
#endif
