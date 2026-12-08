import Foundation
import Testing
@testable import Marune

/// The weekly list's facts on Thursday 2026-11-05 09:00, Asia/Seoul, in the Monday week of 2 to 9
/// November (step 1 S4). Saturday the 7th is within 7 days, the 26th is not, and Monday the 2nd has
/// passed.
enum WeeklyPlanListFixture {
    static let calendar = PersonalMVPJourney.calendar
    static let now = PersonalMVPJourney.date(day: 5, hour: 9)
    static let week = DateInterval(
        start: PersonalMVPJourney.date(day: 2, hour: 0),
        end: PersonalMVPJourney.date(day: 9, hour: 0)
    )
    static let areaID = UUID(uuidString: "5C000000-0000-4000-8000-0000000000A1")!

    static func routine(
        _ title: String,
        pace: PaceState = .maintenance,
        target: Int = 3,
        order: Int = 0,
        restsWithProject: Bool = false,
        done: Int = 0,
        placed: Int = 0
    ) -> WeeklyPlanListSource.Routine {
        WeeklyPlanListSource.Routine(
            id: UUID(),
            title: title,
            pace: pace,
            targetOccurrencesPerWeek: target,
            sortOrder: order,
            createdAt: now.addingTimeInterval(-30 * 86_400),
            restsWithProject: restsWithProject,
            doneThisWeek: done,
            placedThisWeek: placed
        )
    }

    static func project(
        _ title: String,
        _ classification: ProjectClassification = .maintenance,
        order: Int = 0
    ) -> WeeklyPlanListSource.Project {
        WeeklyPlanListSource.Project(
            id: UUID(),
            title: title,
            classification: classification,
            deadline: nil,
            sortOrder: order,
            createdAt: now.addingTimeInterval(-30 * 86_400)
        )
    }

    /// A task of `project`, or a standalone task of the fixture's 카테고리 with none.
    static func task(
        _ title: String,
        of project: WeeklyPlanListSource.Project? = nil,
        minutes: Int? = 60,
        dueDay: Int? = nil,
        begun: Bool = false,
        recorded: Int = 0,
        order: Int = 0,
        placedAt: Date? = nil,
        placedMinutes: Int? = nil
    ) throws -> WeeklyPlanListSource.Task {
        WeeklyPlanListSource.Task(
            id: UUID(),
            title: title,
            projectID: project?.id,
            lifeAreaID: project == nil ? areaID : nil,
            estimatedMinutes: minutes,
            deadline: try dueDay.map {
                try WorkItemDeadline.dateOnly(on: PersonalMVPJourney.date(day: $0, hour: 12), calendar: calendar)
            } ?? .none,
            sortOrder: order,
            createdAt: now.addingTimeInterval(-86_400),
            isBegun: begun,
            recordedMinutes: recorded,
            placedStart: placedAt,
            // A task placed later this week is placed whole unless the test says how much (S11).
            placedMinutes: placedMinutes ?? (placedAt == nil ? 0 : minutes ?? 60)
        )
    }

    static func source(
        routines: [WeeklyPlanListSource.Routine] = [],
        projects: [WeeklyPlanListSource.Project] = [],
        tasks: [WeeklyPlanListSource.Task] = [],
        intents: [ConfirmedCommitmentIntent] = []
    ) -> WeeklyPlanListSource {
        WeeklyPlanListSource(
            now: now,
            week: week,
            routines: routines,
            projects: projects,
            tasks: tasks,
            intents: intents
        )
    }

    /// A value for this week, stored for Monday to next Monday unless `period` says otherwise.
    static func weekValue(
        _ source: CommitmentSource,
        strength: CommitmentStrength = .intended,
        role: CommitmentRole,
        target: AllocationTargetIntent,
        period: DateInterval = week
    ) throws -> ConfirmedCommitmentIntent {
        try ConfirmedCommitmentIntent(
            commitmentSource: source,
            policy: CommitmentPolicy(
                strength: strength, role: role, horizon: .weekly, allocationTarget: target
            ),
            intentSource: .horizonOverride,
            scope: .horizonOverride(period)
        )
    }

    static func build(
        _ source: WeeklyPlanListSource,
        draft: WeeklyPlanListDraft = WeeklyPlanListDraft()
    ) throws -> WeeklyPlanList {
        try WeeklyPlanListBuilder(calendar: calendar).build(source, draft: draft)
    }
}

extension WeeklyPlanList {
    /// The row titled `title`, wherever the list shows it.
    func row(_ title: String) -> WeeklyPlanListRow? {
        rows.first { $0.title == title }
    }
}

/// What each row of the weekly list says (step 1 S4, plan §3.2): its level and amount as planning
/// reads them, where it sits, and its caption.
@Suite("Weekly list rows")
struct WeeklyPlanListBuilderTests {
    private typealias Fixture = WeeklyPlanListFixture

    /// Changed in S8: a routine at 쉼 by default can be woken for this week, so its row can change
    /// (it could not before S8), and at 쉼 its count reads 0, as an active routine set to 쉼 does.
    @Test("A 쉬는 중 routine and one resting with its project are at 쉼, apart from the others")
    func restingRoutinesAreAtRest() throws {
        let list = try Fixture.build(Fixture.source(routines: [
            Fixture.routine("운동", target: 3, order: 0),
            Fixture.routine("독서", pace: .dormant, target: 2, order: 0),
            Fixture.routine("밴드 연습", pace: .frontline, target: 1, order: 1, restsWithProject: true),
        ]))

        #expect(list.routines.map(\.title) == ["운동"])
        let exercise = try #require(list.row("운동"))
        #expect(exercise.level == .maintain)
        #expect(exercise.amount == 3)
        #expect(exercise.canChange)
        #expect(Set(list.restingRoutines.map(\.title)) == ["독서", "밴드 연습"])
        for row in list.restingRoutines {
            #expect(row.level == .rest, "\(row.title)")
            #expect(row.defaultLevel == .rest, "\(row.title)")
            #expect(row.canChange, "\(row.title)")
            #expect(row.amount == 0, "\(row.title)")
            #expect(!row.isThisWeekOnly, "\(row.title)")
        }
        #expect(list.row("밴드 연습")?.caption == .projectRests)
    }

    /// Changed in S8: a 보류 project can be woken for this week, so its row can change (it could not
    /// before S8); its tasks still rest with it until it is.
    @Test("A 보류 project is at 쉼, after the projects of the week, and its tasks rest with it")
    func anOnHoldProjectIsAtRest() throws {
        let club = Fixture.project("동아리", .onHold)
        let capstone = Fixture.project("캡스톤", .maintenance)
        let list = try Fixture.build(Fixture.source(
            projects: [club, capstone],
            tasks: [try Fixture.task("발표 준비", of: club, dueDay: 7)]
        ))

        #expect(list.projects.map(\.project.title) == ["캡스톤", "동아리"])
        let section = try #require(list.projects.last)
        #expect(section.project.level == .rest)
        #expect(section.project.defaultLevel == .rest)
        #expect(section.project.canChange)
        #expect(section.tasks.map(\.title) == ["발표 준비"])
        let task = try #require(section.tasks.first)
        #expect(task.level == .rest)
        #expect(task.caption == .projectRests)
        #expect(!task.canChange)
    }

    /// Changed in S5 (Claude's call 3 given to S5): 설문, whose block is later this week, is a row
    /// after the tasks in the week, where S4 left it out.
    @Test("A project's tasks in the week come first, then the ones already placed, then its others with a deadline at 쉼, and the rest are counted in 다른 할 일")
    func projectTasksAreGrouped() throws {
        let capstone = Fixture.project("캡스톤", .maintenance)
        let list = try Fixture.build(Fixture.source(
            projects: [capstone],
            tasks: [
                try Fixture.task("발표", of: capstone, dueDay: 26, order: 0),
                try Fixture.task("참고 문헌", of: capstone, order: 1),
                try Fixture.task("자료 정리", of: capstone, begun: true, order: 2),
                try Fixture.task("보고서", of: capstone, minutes: 120, dueDay: 7, order: 3),
                try Fixture.task(
                    "설문", of: capstone, dueDay: 6, order: 4,
                    placedAt: PersonalMVPJourney.date(day: 6, hour: 14)
                ),
            ]
        ))

        let section = try #require(list.projects.first)
        #expect(section.tasks.map(\.title) == ["보고서", "자료 정리", "설문", "발표"])
        #expect(section.tasks.map(\.level) == [.maintain, .maintain, .rest, .rest])
        #expect(section.otherTasks.map(\.title) == ["참고 문헌"])
        #expect(section.otherTasks.first?.level == .rest)
        #expect(list.row("발표")?.caption == .due)
        #expect(list.row("발표")?.canChange == true)
        #expect(list.row("자료 정리")?.caption == .begun)
        // A task with its block later this week already has its time; planning does not ask for
        // it, so the list says when it is placed and offers no level.
        #expect(list.row("설문")?.caption == .placed)
        #expect(list.row("설문")?.canChange == false)
        // The project has no amount of its own: it shows the minutes of its tasks in the week.
        #expect(section.project.amount == 120)
    }

    @Test("A task placed later this week says when, has no level control, and is not in its project's sum")
    func aPlacedTaskSaysWhen() throws {
        let capstone = Fixture.project("캡스톤", .maintenance)
        let friday = PersonalMVPJourney.date(day: 6, hour: 14)
        let saturday = PersonalMVPJourney.date(day: 7, hour: 10)
        let list = try Fixture.build(Fixture.source(
            projects: [capstone],
            tasks: [
                try Fixture.task("보고서", of: capstone, minutes: 120, dueDay: 7, order: 0),
                try Fixture.task("설문", of: capstone, minutes: 60, order: 1, placedAt: friday),
                try Fixture.task("발표", of: capstone, minutes: 60, dueDay: 26, order: 2),
                try Fixture.task("장보기", minutes: 30, placedAt: saturday),
                try Fixture.task("서류", minutes: 30, dueDay: 6),
            ]
        ))

        let section = try #require(list.projects.first)
        #expect(section.tasks.map(\.title) == ["보고서", "설문", "발표"])
        #expect(section.otherTasks.isEmpty)
        let survey = try #require(list.row("설문"))
        #expect(survey.caption == .placed)
        #expect(survey.placedStart == friday)
        #expect(survey.level == .rest)
        #expect(!survey.canChange)
        #expect(section.project.amount == 120)
        #expect(list.tasks.map(\.title) == ["서류", "장보기"])
        #expect(list.row("장보기")?.placedStart == saturday)
        #expect(list.row("장보기")?.canChange == false)
        #expect(list.otherTasks.isEmpty)

        // The draft cannot give a placed task a level: it is changed in the calendar.
        var draft = WeeklyPlanListDraft()
        draft.setLevel(.focus, of: survey)
        #expect(draft.isEmpty)
    }

    @Test("A routine's row carries how many of its occurrences are done and placed this week")
    func aRoutineCarriesItsWeekSoFar() throws {
        let list = try Fixture.build(Fixture.source(routines: [
            Fixture.routine("운동", target: 3, done: 1, placed: 1),
            Fixture.routine("독서", target: 2, order: 1),
        ]))

        let exercise = try #require(list.row("운동"))
        #expect(exercise.doneThisWeek == 1)
        #expect(exercise.placedThisWeek == 1)
        #expect(exercise.amount == 3)
        #expect(list.row("독서")?.doneThisWeek == 0)
        #expect(list.row("독서")?.placedThisWeek == 0)
    }

    @Test("A begun task's 남은 시간 starts as 예상 less 기록, and is empty with no 기록 or 기록 at or above 예상")
    func remainingTimeStartsFromTheRecords() throws {
        let list = try Fixture.build(Fixture.source(tasks: [
            try Fixture.task("보고서", minutes: 180, begun: true, recorded: 60),
            try Fixture.task("발표 자료", minutes: 180, begun: true, recorded: 0),
            try Fixture.task("설문 정리", minutes: 60, begun: true, recorded: 90),
            try Fixture.task("코드 정리", minutes: 60, begun: true, recorded: 60),
        ]))

        let report = try #require(list.row("보고서"))
        #expect(report.level == .maintain)
        #expect(report.amount == 120)
        #expect(report.estimatedMinutes == 180)
        #expect(report.recordedMinutes == 60)
        #expect(list.row("발표 자료")?.amount == nil)
        #expect(list.row("설문 정리")?.amount == nil)
        #expect(list.row("코드 정리")?.amount == nil)
    }

    @Test("A task past its deadline is at 쉼 with 마감 지남, and cannot be picked")
    func aPastDeadlineIsShown() throws {
        let list = try Fixture.build(Fixture.source(tasks: [
            try Fixture.task("신청서", minutes: 30, dueDay: 2),
        ]))

        #expect(list.tasks.map(\.title) == ["신청서"])
        let row = try #require(list.row("신청서"))
        #expect(row.level == .rest)
        #expect(row.caption == .pastDeadline)
        #expect(!row.canChange)
    }

    @Test("A value for this week reads 이번 주만, and a row with none does not")
    func aWeekValueIsThisWeekOnly() throws {
        let exercise = Fixture.routine("운동", target: 3)
        let reading = Fixture.routine("독서", target: 2, order: 1)
        let list = try Fixture.build(Fixture.source(
            routines: [exercise, reading],
            intents: [try Fixture.weekValue(
                .routine(routineID: exercise.id), role: .focus, target: .desired(try .occurrences(2))
            )]
        ))

        let changed = try #require(list.row("운동"))
        #expect(changed.level == .focus)
        #expect(changed.defaultLevel == .maintain)
        #expect(changed.amount == 2)
        #expect(changed.isThisWeekOnly)
        #expect(list.row("독서")?.isThisWeekOnly == false)
    }

    @Test("A change in the draft shows at once: a project at 쉼 rests its tasks")
    func theDraftShowsAtOnce() throws {
        let capstone = Fixture.project("캡스톤", .maintenance)
        let source = Fixture.source(
            projects: [capstone],
            tasks: [try Fixture.task("보고서", of: capstone, minutes: 120, dueDay: 7)]
        )
        var draft = WeeklyPlanListDraft()
        draft.setLevel(.rest, of: try #require(try Fixture.build(source).row("캡스톤")))

        let list = try Fixture.build(source, draft: draft)

        let project = try #require(list.row("캡스톤"))
        #expect(project.level == .rest)
        #expect(project.isThisWeekOnly)
        let report = try #require(list.row("보고서"))
        #expect(report.level == .rest)
        #expect(report.caption == .projectRests)
        #expect(!report.canChange)
    }

    // MARK: - Waking a 쉼 item for this week (S8)

    @Test("A routine at 쉼 by default takes a level and its count in the draft at once, stays under 쉬는 항목 until a reload, and then sits with the routines by its level this week")
    func aRestingRoutineWakes() throws {
        let english = Fixture.routine("영어 공부", pace: .frontline, target: 4, order: 0)
        let exercise = Fixture.routine("운동", target: 3, order: 1)
        let reading = Fixture.routine("독서", pace: .dormant, target: 2, order: 3)
        let band = Fixture.routine("밴드 연습", pace: .frontline, target: 1, order: 4, restsWithProject: true)
        let source = Fixture.source(routines: [english, exercise, reading, band])
        var draft = WeeklyPlanListDraft()
        draft.setLevel(.focus, of: try #require(try Fixture.build(source).row("독서")))
        draft.setLevel(.maintain, of: try #require(try Fixture.build(source).row("밴드 연습")))

        let drafted = try Fixture.build(source, draft: draft)

        let woken = try #require(drafted.row("독서"))
        #expect(woken.level == .focus)
        #expect(woken.amount == 2)
        #expect(woken.isThisWeekOnly)
        #expect(woken.defaultLevel == .rest)
        // Nothing moves under a tap.
        #expect(drafted.routines.map(\.title) == ["영어 공부", "운동"])
        #expect(Set(drafted.restingRoutines.map(\.title)) == ["독서", "밴드 연습"])
        // While woken, a routine resting with its project still says why it rests by default.
        #expect(drafted.row("밴드 연습")?.caption == .projectRests)
        #expect(drafted.row("밴드 연습")?.level == .maintain)

        let reloaded = try Fixture.build(Fixture.source(
            routines: [english, exercise, reading, band],
            intents: drafted.changes.upserts
        ))

        #expect(reloaded.routines.map(\.title) == ["영어 공부", "독서", "운동", "밴드 연습"])
        #expect(reloaded.restingRoutines.isEmpty)
        #expect(reloaded.row("독서")?.level == .focus)
        #expect(reloaded.row("독서")?.isThisWeekOnly == true)
        #expect(reloaded.row("밴드 연습")?.caption == .projectRests)
        #expect(reloaded.changes.isEmpty)
    }

    @Test("A 보류 project set to a level in the draft rests no longer: its tasks can be picked and its due ones join at once, and after a reload it sits with this week's projects by its deadline")
    func anOnHoldProjectWakes() throws {
        let capstone = Fixture.project("캡스톤", .maintenance)
        let club = WeeklyPlanListSource.Project(
            id: UUID(),
            title: "동아리",
            classification: .onHold,
            deadline: PersonalMVPJourney.date(day: 20, hour: 12),
            sortOrder: 0,
            createdAt: Fixture.now.addingTimeInterval(-30 * 86_400)
        )
        let tasks = [
            try Fixture.task("발표 준비", of: club, minutes: 60, dueDay: 7, order: 0),
            try Fixture.task("회의록", of: club, minutes: 30, order: 1),
            try Fixture.task("보고서", of: capstone, minutes: 60, order: 0),
        ]
        let source = Fixture.source(projects: [capstone, club], tasks: tasks)
        let before = try Fixture.build(source)
        #expect(before.projects.map(\.project.title) == ["캡스톤", "동아리"])
        var draft = WeeklyPlanListDraft()
        draft.setLevel(.maintain, of: try #require(before.row("동아리")))

        let drafted = try Fixture.build(source, draft: draft)

        #expect(drafted.row("동아리")?.level == .maintain)
        #expect(drafted.row("동아리")?.isThisWeekOnly == true)
        #expect(drafted.row("동아리")?.amount == 60)
        let talk = try #require(drafted.row("발표 준비"))
        #expect(talk.level == .maintain)
        #expect(talk.canChange)
        #expect(talk.caption == .due)
        let notes = try #require(drafted.row("회의록"))
        #expect(notes.level == .rest)
        #expect(notes.canChange)
        #expect(drafted.projects.map(\.project.title) == ["캡스톤", "동아리"])

        let reloaded = try Fixture.build(Fixture.source(
            projects: [capstone, club], tasks: tasks, intents: drafted.changes.upserts
        ))

        #expect(reloaded.projects.map(\.project.title) == ["동아리", "캡스톤"])
        #expect(reloaded.row("동아리")?.level == .maintain)
        #expect(reloaded.projects.first?.tasks.map(\.title) == ["발표 준비", "회의록"])
        #expect(reloaded.row("발표 준비")?.level == .maintain)
    }

    @Test("A stored default of an item at 쉼 by default does not apply: it reads 쉼 whatever row is left on it")
    func aRestingItemsOwnDefaultDoesNotApply() throws {
        let club = Fixture.project("동아리", .onHold)
        let band = Fixture.routine("밴드 연습", pace: .frontline, target: 2, restsWithProject: true)
        let reading = Fixture.routine("독서", pace: .dormant, target: 2, order: 1)
        func persistent(_ source: CommitmentSource, _ strength: CommitmentStrength, _ role: CommitmentRole, _ target: AllocationTargetIntent) throws -> ConfirmedCommitmentIntent {
            try ConfirmedCommitmentIntent(
                commitmentSource: source,
                policy: CommitmentPolicy(strength: strength, role: role, horizon: .weekly, allocationTarget: target),
                intentSource: .explicitPersistent,
                scope: .persistent
            )
        }
        let list = try Fixture.build(Fixture.source(
            routines: [band, reading],
            projects: [club],
            tasks: [try Fixture.task("발표 준비", of: club, dueDay: 7)],
            intents: [
                try persistent(.project(projectID: club.id), .required, .focus, .none),
                try persistent(.routine(routineID: band.id), .required, .focus, .desired(try .occurrences(2))),
                try persistent(.routine(routineID: reading.id), .intended, .unspecified, .band(try AllocationTargetBand(
                    minimum: .occurrences(1), desired: .occurrences(2)
                ))),
            ]
        ))

        for title in ["동아리", "밴드 연습", "독서", "발표 준비"] {
            #expect(list.row(title)?.level == .rest, "\(title)")
            #expect(list.row(title)?.defaultLevel == .rest, "\(title)")
        }
        #expect(list.row("독서")?.minimum == nil)
        #expect(Set(list.restingRoutines.map(\.title)) == ["밴드 연습", "독서"])
        #expect(list.changes.isEmpty)
    }
}
