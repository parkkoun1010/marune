import Foundation
import Testing
@testable import Marune

/// An array of numbers whose type is settled, so that comparing it with a literal is not ambiguous.
private func ints(_ values: Int...) -> [Int] { values }


/// The counting rules of the 루틴, 프로젝트, and 할 일 cards, on hand-built inputs. Every expected
/// number was worked out by hand and checked against a stand-alone model of the rules.
///
/// Dates are Asia/Seoul. The completed week is Monday 2026-11-09 to Sunday 11-15, read on Monday
/// 11-16 at 12:00.
@Suite("Reflect work cards: counting rules")
struct ReflectWorkCardsCalculatorTests {
    private let calendar = ReflectRealityFixture.calendar
    private let calculator = ReviewWorkCardsCalculator()

    private func date(
        _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0
    ) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: 2026, month: month, day: day,
            hour: hour, minute: minute, second: second
        ))!
    }

    private var asOf: Date { date(11, 16, 12) }
    private var week: DateInterval { DateInterval(start: date(11, 9), end: date(11, 16)) }
    private var created: Date { date(10, 1) }

    // MARK: Building blocks

    /// Blocks and the ids that are counted, built in order so their ids are stable.
    private struct Blocks {
        var all: [ReviewWorkBlock] = []
        var counted: Set<UUID> = []

        mutating func routine(
            _ id: Int, _ outcome: PlanExecutionReviewOutcome,
            size: RoutineDurationVariant? = nil, observed: Int? = nil, counted isCounted: Bool = true
        ) {
            add(.routine(ReflectShareFixture.id(id)), .routineOccurrence, outcome, 30, observed, size, isCounted)
        }

        mutating func project(
            _ id: Int, _ outcome: PlanExecutionReviewOutcome,
            planned: Int, observed: Int? = nil, counted isCounted: Bool = true
        ) {
            add(.project(ReflectShareFixture.id(id)), .projectStepWork, outcome, planned, observed, nil, isCounted)
        }

        mutating func other(_ outcome: PlanExecutionReviewOutcome, planned: Int) {
            add(.other, .projectStepWork, outcome, planned, nil, nil, true)
        }

        private mutating func add(
            _ owner: ReviewWorkBlockOwner, _ kind: ScheduledBlockKind,
            _ outcome: PlanExecutionReviewOutcome, _ planned: Int, _ observed: Int?,
            _ size: RoutineDurationVariant?, _ isCounted: Bool
        ) {
            let blockID = ReflectShareFixture.id(50_000 + all.count)
            all.append(ReviewWorkBlock(
                block: ReflectShareFixture.block(
                    ReflectShareFixture.area(1, "일", order: 0), minutes: planned, kind: kind,
                    outcome: outcome, observed: observed, blockID: blockID
                ),
                owner: owner,
                size: size
            ))
            if isCounted { counted.insert(blockID) }
        }
    }

    private func routine(
        _ id: Int, _ title: String, pace: PaceState = .maintenance, archived: Bool = false,
        createdAt: Date? = nil, sortOrder: Int = 0
    ) -> ReviewWorkSources.RoutineSource {
        ReviewWorkSources.RoutineSource(
            id: ReflectShareFixture.id(id), title: title, pace: pace, isArchived: archived,
            createdAt: createdAt ?? created, sortOrder: sortOrder
        )
    }

    private func project(
        _ id: Int, _ title: String, pace: PaceState = .maintenance, status: ProjectStatus = .active,
        archived: Bool = false, createdAt: Date? = nil, sortOrder: Int = 0, deadline: Date? = nil,
        steps: [WorkItemStatus] = []
    ) -> ReviewWorkSources.ProjectSource {
        ReviewWorkSources.ProjectSource(
            id: ReflectShareFixture.id(id), title: title, pace: pace, status: status,
            isArchived: archived, createdAt: createdAt ?? created, sortOrder: sortOrder,
            deadline: deadline, stepStatuses: steps
        )
    }

    private func task(
        _ id: Int, _ title: String, _ status: WorkItemStatus, completed: Date? = nil,
        deadline: WorkItemDeadline = .none, scheduleEntry: Bool = false
    ) -> ReviewWorkSources.TaskSource {
        ReviewWorkSources.TaskSource(
            id: ReflectShareFixture.id(id), title: title, status: status, completedAt: completed,
            deadline: deadline, isScheduleEntry: scheduleEntry
        )
    }

    private func dateOnly(_ key: String, _ zone: String) -> WorkItemDeadline {
        try! WorkItemDeadline.dateOnly(localDateKey: key, timeZoneIdentifier: zone)
    }

    private func cards(
        _ sources: ReviewWorkSources, _ blocks: Blocks = Blocks(),
        period: DateInterval? = nil, current: Bool = false, asOf: Date? = nil
    ) -> ReviewWorkCards {
        calculator.cards(
            sources: sources, blocks: blocks.all, countedBlockIDs: blocks.counted,
            period: period ?? week, isCurrentPeriod: current, asOf: asOf ?? self.asOf
        )
    }

    // MARK: 루틴

    @Test("routines are counted, sized, listed, and ordered by the rules")
    func routinesByTheRules() {
        var blocks = Blocks()
        // 운동: eight counted occurrences. 완료 at 평소 ×3, 줄임, and 최소, then 일부 (10 minutes
        // entered), 못 함, and 기록 없음.
        for _ in 0..<3 { blocks.routine(1, .completed, size: .normal) }
        blocks.routine(1, .completed, size: .reduced)
        blocks.routine(1, .completed, size: .minimum)
        blocks.routine(1, .partial, observed: 10)
        blocks.routine(1, .explicitlyNotDone)
        blocks.routine(1, .unknown)
        // 요가 is at rest now, and had three occurrences in the period.
        blocks.routine(4, .completed, size: .normal)
        blocks.routine(4, .completed, size: .normal)
        blocks.routine(4, .explicitlyNotDone)
        // 옛 루틴 is archived, and its history stays.
        blocks.routine(5, .completed, size: .normal)
        blocks.routine(5, .completed, size: .normal)

        let result = cards(ReviewWorkSources(routines: [
            routine(1, "운동", sortOrder: 0),
            routine(2, "독서", sortOrder: 1),
            routine(3, "명상", pace: .dormant, sortOrder: 2),
            routine(4, "요가", pace: .dormant, sortOrder: 3),
            routine(5, "옛 루틴", archived: true, sortOrder: 4),
            routine(6, "접어 둔 루틴", archived: true, sortOrder: 5),
            // Made after the period ended, so it was not there to be planned.
            routine(7, "새 루틴", createdAt: date(11, 16, 8), sortOrder: 6),
        ]), blocks)

        // Occurrences first, most first. Then the active ones with none, then the ones at rest.
        #expect(result.routines.map(\.title) == ["운동", "요가", "옛 루틴", "독서", "명상"])
        let byTitle = Dictionary(uniqueKeysWithValues: result.routines.map { ($0.title, $0) })

        let workout = byTitle["운동"]!
        #expect(workout.planned == 8)
        #expect(workout.completed == 5)
        #expect(workout.partial == 1)
        #expect(ints(workout.normal, workout.reduced, workout.minimum) == [3, 1, 1])
        #expect(workout.isResting == false)

        let yoga = byTitle["요가"]!
        #expect(ints(yoga.planned, yoga.completed, yoga.partial) == [3, 2, 0])
        #expect(ints(yoga.normal, yoga.reduced, yoga.minimum) == [2, 0, 0])
        #expect(yoga.isResting)

        let old = byTitle["옛 루틴"]!
        #expect(ints(old.planned, old.completed, old.normal) == [2, 2, 2])

        // No occurrence: the active one is listed as planned nothing, and the one at rest rests.
        let reading = byTitle["독서"]!
        #expect(ints(reading.planned, reading.completed) == [0, 0])
        #expect(reading.isResting == false)
        #expect(byTitle["명상"]!.planned == 0)
        #expect(byTitle["명상"]!.isResting)

        #expect(byTitle["접어 둔 루틴"] == nil)
        #expect(byTitle["새 루틴"] == nil)
    }

    @Test("routines with the same number of occurrences go by title, then by id")
    func routineTies() {
        var blocks = Blocks()
        for id in [20, 10, 30] {
            blocks.routine(id, .completed, size: .normal)
            blocks.routine(id, .completed, size: .normal)
        }
        let result = cards(ReviewWorkSources(routines: [
            routine(20, "스트레칭"), routine(10, "스트레칭"), routine(30, "걷기"),
        ]), blocks)
        #expect(result.routines.map(\.id) == [30, 10, 20].map(ReflectShareFixture.id))
    }

    @Test("a block that is not among the counted ones counts for nothing")
    func uncountedBlocksAreLeftOut() {
        var blocks = Blocks()
        blocks.routine(1, .completed, size: .normal)
        blocks.routine(1, .completed, size: .normal, counted: false)
        blocks.routine(1, .partial, observed: 5, counted: false)
        blocks.project(8, .completed, planned: 60, counted: false)
        let result = cards(ReviewWorkSources(
            routines: [routine(1, "운동")],
            projects: [project(8, "취업 준비")]
        ), blocks)
        #expect(result.routines.first?.planned == 1)
        #expect(result.routines.first?.partial == 0)
        #expect(result.projects.first?.doneMinutes == 0)
        #expect(result.projects.first?.hasBlocks == false)
    }

    @Test("a size that was never given is 평소")
    func aMissingSizeIsNormal() {
        var blocks = Blocks()
        blocks.routine(1, .completed, size: nil)
        let result = cards(ReviewWorkSources(routines: [routine(1, "운동")]), blocks)
        let routine = result.routines[0]
        #expect(ints(routine.normal, routine.reduced, routine.minimum) == [1, 0, 0])
    }

    // MARK: 프로젝트

    @Test("projects are timed by the 한 것 rule, counted by their steps now, listed, and ordered")
    func projectsByTheRules() {
        var blocks = Blocks()
        // 취업 준비: 완료 plans 60, 일부 plans 60 and entered 45, 못 함 30, and no record 120.
        blocks.project(10, .completed, planned: 60, observed: 150)
        blocks.project(10, .partial, planned: 60, observed: 45)
        blocks.project(10, .explicitlyNotDone, planned: 30)
        blocks.project(10, .unknown, planned: 120)
        blocks.project(12, .completed, planned: 30)
        blocks.project(18, .partial, planned: 60, observed: 15)

        let result = cards(ReviewWorkSources(projects: [
            project(10, "취업 준비", pace: .frontline, sortOrder: 0, deadline: date(11, 30, 10),
                    steps: [.completed, .completed, .inProgress, .notStarted, .excluded]),
            project(11, "빈 프로젝트", sortOrder: 1),
            project(12, "접은 프로젝트", status: .completed, archived: true, sortOrder: 2, steps: [.completed]),
            project(13, "접은데 기록 없는", archived: true, sortOrder: 3),
            project(14, "끝난 프로젝트", status: .completed, sortOrder: 4, steps: [.completed]),
            project(15, "일시 중지", status: .paused, sortOrder: 5, steps: [.notStarted]),
            project(16, "새 프로젝트", createdAt: date(11, 16, 8), sortOrder: 6),
            project(17, "쉬는 프로젝트", pace: .dormant, sortOrder: 7, steps: [.notStarted, .notStarted]),
            project(18, "중단한 프로젝트", status: .cancelled, sortOrder: 8, steps: [.notStarted]),
        ]), blocks)

        #expect(result.projects.map(\.title) == [
            "취업 준비", "접은 프로젝트", "중단한 프로젝트", "빈 프로젝트", "일시 중지", "쉬는 프로젝트",
        ])
        let byTitle = Dictionary(uniqueKeysWithValues: result.projects.map { ($0.title, $0) })

        // 완료 counts the plan (60, not the 150 observed) and 일부 the 45 entered: 105 minutes.
        let job = byTitle["취업 준비"]!
        #expect(job.doneMinutes == 105)
        #expect(ints(job.stepsCounted, job.stepsDone, job.stepsOnHold) == [4, 2, 1])
        #expect(job.deadline == date(11, 30, 10))
        #expect(job.hasBlocks)
        #expect(byTitle["접은 프로젝트"]!.doneMinutes == 30)
        #expect(byTitle["중단한 프로젝트"]!.doneMinutes == 15)

        // With nothing in the period the time is 0, and the steps are today's.
        let empty = byTitle["빈 프로젝트"]!
        #expect(ints(empty.doneMinutes, empty.stepsCounted, empty.stepsDone) == [0, 0, 0])
        #expect(empty.hasBlocks == false)
        // A project at rest and a paused one both read 보류 now; an active one does not.
        #expect(byTitle["쉬는 프로젝트"]!.isOnHold)
        #expect(byTitle["일시 중지"]!.isOnHold)
        #expect(byTitle["빈 프로젝트"]!.isOnHold == false)
        #expect(byTitle["일시 중지"]!.stepsCounted == 1)

        // An archived project with no history, a finished one with none, and one made after the
        // period ended are not listed.
        for name in ["접은데 기록 없는", "끝난 프로젝트", "새 프로젝트"] {
            #expect(byTitle[name] == nil, "\(name)")
        }
    }

    @Test("a project's time takes in the occurrences of the routines that belong to it, counted as the 루틴 card counts them")
    func projectTimeTakesInItsRoutines() {
        var blocks = Blocks()
        // 인공지능종합설계: one 할 일 block, 완료 at 60. Its routine 논문 읽기 has two 완료 occurrences
        // of 30, a 못 함 one, and one that is not counted. 산책 belongs to no project.
        blocks.project(30, .completed, planned: 60)
        blocks.routine(31, .completed)
        blocks.routine(31, .completed)
        blocks.routine(31, .explicitlyNotDone)
        blocks.routine(31, .completed, counted: false)
        blocks.routine(32, .completed)
        // 체력 기르기 is 보류 and has no block of its own; its routine has one 일부 of 20 entered.
        blocks.routine(33, .partial, observed: 20)
        var reading = routine(31, "논문 읽기")
        reading.projectID = ReflectShareFixture.id(30)
        var workout = routine(33, "근력 운동", sortOrder: 2)
        workout.projectID = ReflectShareFixture.id(34)

        let result = cards(ReviewWorkSources(
            routines: [reading, routine(32, "산책", sortOrder: 1), workout],
            projects: [
                project(30, "인공지능종합설계", pace: .frontline, sortOrder: 0),
                project(34, "체력 기르기", status: .paused, sortOrder: 1),
                project(35, "빈 프로젝트", sortOrder: 2),
            ]
        ), blocks)

        let byTitle = Dictionary(uniqueKeysWithValues: result.projects.map { ($0.title, $0) })
        // 60 + 30 + 30: 완료 counts the plan, and 못 함 and the block not counted count nothing.
        #expect(byTitle["인공지능종합설계"]!.doneMinutes == 120)
        #expect(byTitle["인공지능종합설계"]!.hasBlocks)
        // A project with only its routine's time is timed and listed with the ones that have time.
        #expect(byTitle["체력 기르기"]!.doneMinutes == 20)
        #expect(byTitle["체력 기르기"]!.hasBlocks)
        #expect(byTitle["체력 기르기"]!.isOnHold)
        #expect(result.projects.map(\.title) == ["인공지능종합설계", "체력 기르기", "빈 프로젝트"])
        // The 루틴 card counts the occurrences as before.
        let card = Dictionary(uniqueKeysWithValues: result.routines.map { ($0.title, $0) })
        #expect(ints(card["논문 읽기"]!.planned, card["논문 읽기"]!.completed) == [3, 2])
        #expect(card["산책"]!.planned == 1)
    }

    @Test("a project is listed and marked by its classification: 보류 while open, 완료 only with activity")
    func projectsByClassification() {
        var blocks = Blocks()
        blocks.project(24, .completed, planned: 60)
        let result = cards(ReviewWorkSources(projects: [
            project(20, "집중", pace: .frontline, sortOrder: 0),
            project(21, "유지", pace: .maintenance, sortOrder: 1),
            // 예정 and 중단 are old words for a project not worked on now: 보류.
            project(22, "예정", status: .planned, sortOrder: 2),
            project(23, "중단", status: .cancelled, sortOrder: 3),
            // 완료 is not listed without activity, and is not 보류 with it.
            project(24, "완료한 일", status: .completed, sortOrder: 4),
            project(25, "완료한 빈 것", status: .completed, sortOrder: 5),
        ]), blocks)

        #expect(result.projects.map(\.title) == ["완료한 일", "집중", "유지", "예정", "중단"])
        let byTitle = Dictionary(uniqueKeysWithValues: result.projects.map { ($0.title, $0) })
        #expect(byTitle["집중"]!.isOnHold == false)
        #expect(byTitle["유지"]!.isOnHold == false)
        #expect(byTitle["예정"]!.isOnHold)
        #expect(byTitle["중단"]!.isOnHold)
        #expect(byTitle["완료한 일"]!.isOnHold == false)
    }

    @Test("a project of only 보류 steps, stored 막힘 or 제외, has no steps, and says how many were left out")
    func onlyOnHoldSteps() {
        let result = cards(ReviewWorkSources(projects: [
            project(1, "다 미룬 프로젝트", steps: [.excluded, .blocked]),
        ]))
        let entry = result.projects[0]
        #expect(ints(entry.stepsCounted, entry.stepsDone, entry.stepsOnHold) == [0, 0, 2])
    }

    @Test("something made at the instant a period ends is in the current period and not in a completed one")
    func madeAtTheEndOfThePeriod() {
        let sources = ReviewWorkSources(
            routines: [routine(1, "방금 만든 루틴", createdAt: asOf)],
            projects: [project(2, "방금 만든 프로젝트", status: .planned, createdAt: asOf)]
        )
        let current = cards(
            sources, period: DateInterval(start: date(11, 16), end: asOf), current: true
        )
        #expect(current.routines.count == 1)
        #expect(current.projects.count == 1)

        let completed = cards(
            ReviewWorkSources(
                routines: [routine(1, "다음 주의 루틴", createdAt: week.end)],
                projects: [project(2, "다음 주의 프로젝트", createdAt: week.end)]
            )
        )
        #expect(completed.routines.isEmpty)
        #expect(completed.projects.isEmpty)
    }

    // MARK: 할 일

    private var weekTasks: [ReviewWorkSources.TaskSource] {
        [
            task(1, "시작 가장자리", .completed, completed: date(11, 9, 0, 0, 0)),
            task(2, "끝 직전", .completed, completed: date(11, 15, 23, 59, 59)),
            task(3, "다음 주 첫 순간", .completed, completed: date(11, 16, 0, 0, 0)),
            task(4, "전주 끝", .completed, completed: date(11, 8, 23, 59, 59)),
            task(5, "과제 제출", .notStarted, deadline: dateOnly("2026-11-18", "Asia/Seoul")),
            task(6, "발표 자료", .inProgress, deadline: .exactDateTime(date(11, 17, 15))),
            // 막힘 and 제외 both read 보류 (2026-11-22): a task on hold is not left, whatever its deadline.
            task(7, "막힌 일", .blocked),
            task(8, "뺀 일", .excluded, deadline: dateOnly("2026-11-16", "Asia/Seoul")),
            // A civil date in a zone far west of Seoul ends at 11-17 19:00 Seoul time.
            task(9, "하와이 마감", .notStarted, deadline: dateOnly("2026-11-16", "Pacific/Honolulu")),
            // Reopened: 완료 once, 진행 중 now, and no completion time.
            task(10, "다시 연 일", .inProgress),
        ]
    }

    @Test("끝낸 할 일 counts a completed period by when the status became 완료, half open")
    func tasksOfACompletedWeek() {
        let result = cards(ReviewWorkSources(tasks: weekTasks))
        // The first and the last second of the week are in. The last second before the week and
        // the first of the next are out.
        #expect(result.tasks.completedInPeriod == 2)
        #expect(result.tasks.left == 4)
        // Honolulu's 11-16 passes at 11-17 19:00 Seoul, after 발표 자료 at 15:00, so a compare of
        // civil dates would name the wrong task.
        #expect(result.tasks.nearest == ReviewWorkCards.NearestDeadline(
            titles: ["발표 자료"], deadline: .exactDateTime(date(11, 17, 15))
        ))
    }

    @Test("the current period includes its end, which is now")
    func tasksOfTheCurrentWeek() {
        var tasks = weekTasks
        tasks.append(task(11, "지금 끝냄", .completed, completed: asOf))
        tasks.append(task(12, "시계가 앞선 일", .completed, completed: asOf.addingTimeInterval(1)))
        let result = cards(
            ReviewWorkSources(tasks: tasks),
            period: DateInterval(start: date(11, 16), end: asOf), current: true
        )
        // 11-16 00:00:00 and the instant of now are in. One second later is not.
        #expect(result.tasks.completedInPeriod == 2)
    }

    @Test("a month so far and the month before count their own completions")
    func tasksOfAMonth() {
        var tasks = weekTasks
        tasks.append(task(13, "10월 마지막", .completed, completed: date(10, 31, 23, 59, 59)))
        let sources = ReviewWorkSources(tasks: tasks)

        let november = cards(
            sources, period: DateInterval(start: date(11, 1), end: asOf), current: true
        )
        #expect(november.tasks.completedInPeriod == 4)
        #expect(november.tasks.left == 4)

        let october = cards(sources, period: DateInterval(start: date(10, 1), end: date(11, 1)))
        #expect(october.tasks.completedInPeriod == 1)
        // What is left, and the nearest deadline, are today's in every period.
        #expect(october.tasks.left == 4)
        #expect(october.tasks.nearest == november.tasks.nearest)
    }

    @Test("when no deadline is ahead the latest past one shows, and a deadline at this instant has passed")
    func pastDeadlines() {
        let sources = ReviewWorkSources(tasks: weekTasks)
        // 과제 제출 passes 11-19 00:00, 하와이 마감 11-17 19:00, 발표 자료 11-17 15:00.
        let late = cards(sources, asOf: date(11, 20, 9))
        #expect(late.tasks.nearest?.titles == ["과제 제출"])

        let atTheInstant = cards(sources, asOf: date(11, 17, 15))
        #expect(atTheInstant.tasks.nearest?.titles == ["하와이 마감"])
    }

    @Test("tasks that share a deadline share the line, and a task is named by title then id")
    func tiesAndYears() {
        let tied = cards(ReviewWorkSources(tasks: [
            task(1, "보고서", .notStarted, deadline: dateOnly("2026-11-18", "Asia/Seoul")),
            task(2, "과제 제출", .notStarted, deadline: dateOnly("2026-11-18", "Asia/Seoul")),
            task(3, "다른 날", .notStarted, deadline: dateOnly("2026-11-19", "Asia/Seoul")),
        ]))
        #expect(tied.tasks.nearest?.titles == ["과제 제출", "보고서"])

        // The same instant in a different kind of deadline is not the same deadline.
        let kinds = cards(ReviewWorkSources(tasks: [
            task(1, "날짜만", .notStarted, deadline: dateOnly("2026-11-18", "Asia/Seoul")),
            task(2, "정확한 시각", .notStarted, deadline: .exactDateTime(date(11, 19, 0))),
        ]))
        #expect(kinds.tasks.nearest?.titles == ["정확한 시각"])
    }

    @Test("no source and no block gives empty cards")
    func emptyCards() {
        for (period, current) in [
            (week, false),
            (DateInterval(start: date(11, 1), end: asOf), true),
            (DateInterval(start: date(1, 1), end: asOf), true),
        ] {
            let result = cards(.empty, period: period, current: current)
            #expect(result == .empty)
        }
    }

    // MARK: + 일정

    @Test("a task that + 일정 made is left out of the three numbers, and other tasks are not")
    func scheduleEntriesAreLeftOut() {
        // One + 일정 would lead the deadline line, one was completed in the week, and one is open.
        let entries = [
            task(31, "병원", .notStarted, deadline: .exactDateTime(date(11, 16, 18)), scheduleEntry: true),
            task(32, "약속", .completed, completed: date(11, 10, 12), scheduleEntry: true),
            task(33, "면담", .inProgress, scheduleEntry: true),
        ]
        let with = cards(ReviewWorkSources(tasks: weekTasks + entries))
        let without = cards(ReviewWorkSources(tasks: weekTasks))
        #expect(with.tasks == without.tasks)
        #expect(with.tasks.completedInPeriod == 2)
        #expect(with.tasks.left == 4)
        #expect(with.tasks.nearest?.titles == ["발표 자료"])

        // Only tasks are filtered: the cards of routines and projects do not look at the mark.
        var blocks = Blocks()
        blocks.other(.completed, planned: 60)
        #expect(cards(ReviewWorkSources(tasks: entries), blocks).tasks == ReviewWorkCards.empty.tasks)
    }

    @Test("a block that belongs to no routine and no project changes no card")
    func otherBlocksAreIgnored() {
        var blocks = Blocks()
        blocks.other(.completed, planned: 90)
        blocks.routine(1, .completed, size: .normal)
        let result = cards(ReviewWorkSources(
            routines: [routine(1, "운동")], projects: [project(2, "취업 준비")]
        ), blocks)
        #expect(result.routines.first?.planned == 1)
        #expect(result.projects.first?.doneMinutes == 0)
    }
}
