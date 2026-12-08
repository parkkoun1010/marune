import Foundation
import SwiftData
import Testing
@testable import Marune

/// An array of numbers whose type is settled, so that comparing it with a literal is not ambiguous.
private func ints(_ values: Int...) -> [Int] { values }


/// The cards as the real store gives them. A store is seeded with routines, projects, tasks, and
/// blocks whose numbers were worked out by hand, then read through the review service.
///
/// Dates are Asia/Seoul. The review is read on Monday 2026-11-16 at 12:00. The last completed week
/// is Monday 11-09 to Sunday 11-15.
@MainActor
@Suite("Reflect work cards from the store")
struct ReflectWorkCardsStoreTests {
    private let calendar = ReflectRealityFixture.calendar

    private func date(
        _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0
    ) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: 2026, month: month, day: day,
            hour: hour, minute: minute, second: second
        ))!
    }

    private var asOf: Date { date(11, 16, 12) }
    private var created: Date { date(10, 1) }

    private func service(_ persistence: PersistenceController) -> Phase7FReviewService {
        Phase7FReviewService(reader: persistence.planningOwner, calendar: calendar)
    }

    private func dateOnly(_ key: String, _ zone: String) -> WorkItemDeadline {
        try! WorkItemDeadline.dateOnly(localDateKey: key, timeZoneIdentifier: zone)
    }

    // MARK: Seeding

    private func block(
        _ title: String, kind: ScheduledBlockKind, start: Date, minutes: Int,
        planState: ScheduledPlanState = .planned, area: LifeArea?
    ) -> ScheduledBlock {
        ScheduledBlock(
            title: title, kind: kind, planState: planState, constraint: .flexible,
            timeSemantics: .absolute, availability: .busy, approvalSource: .planningProposal,
            plannedStart: start, plannedEnd: start.addingTimeInterval(Double(minutes * 60)),
            estimatedMinutes: minutes, timeZoneIdentifier: calendar.timeZone.identifier,
            blocksPlanning: true, approvedAt: created,
            cancelledAt: planState == .cancelled ? created : nil,
            supersededAt: planState == .superseded ? created : nil,
            lifeArea: area, createdAt: created
        )
    }

    private func record(
        _ block: ScheduledBlock, _ state: ExecutionState, minutes: Int,
        variant: RoutineDurationVariant? = nil, routineID: UUID? = nil, stepID: UUID? = nil
    ) -> ExecutionRecord {
        let end = block.plannedStart.addingTimeInterval(Double(minutes * 60))
        return ExecutionRecord(
            executionState: state, source: .manualDuration, scheduledBlockIDSnapshot: block.id,
            actualStart: block.plannedStart, actualEnd: end, actualDurationSeconds: minutes * 60,
            titleSnapshot: block.title, originKind: block.kind, routineIDSnapshot: routineID,
            projectStepIDSnapshot: stepID, plannedStartSnapshot: block.plannedStart,
            plannedEndSnapshot: block.plannedEnd, durationVariant: variant, finalizedAt: end,
            scheduledBlock: block, createdAt: block.plannedStart
        )
    }

    private func routine(
        _ context: ModelContext, _ title: String, area: LifeArea, pace: PaceState = .maintenance,
        archivedAt: Date? = nil, createdAt: Date? = nil, sortOrder: Int
    ) -> Routine {
        let value = Routine(
            title: title, paceState: pace, normalMinutes: 30, reducedMinutes: 20, minimumMinutes: 10,
            targetOccurrencesPerWeek: 3, sortOrder: sortOrder, lifeArea: area,
            createdAt: createdAt ?? created, archivedAt: archivedAt
        )
        context.insert(value)
        return value
    }

    /// One occurrence of a routine, stored without an area of its own as a plan leaves it.
    private func occurrence(
        _ context: ModelContext, _ routine: Routine, start: Date, minutes: Int = 30,
        variant: RoutineDurationVariant = .normal, planState: ScheduledPlanState = .planned,
        record result: (state: ExecutionState, minutes: Int, variant: RoutineDurationVariant?)? = nil
    ) {
        let value = block(routine.title, kind: .routineOccurrence, start: start, minutes: minutes,
                          planState: planState, area: nil)
        context.insert(value)
        context.insert(RoutineOccurrence(
            routineIDSnapshot: routine.id, titleSnapshot: routine.title, durationVariant: variant,
            plannedMinutesSnapshot: minutes, routine: routine, scheduledBlock: value, createdAt: created
        ))
        if let result {
            context.insert(record(
                value, result.state, minutes: result.minutes, variant: result.variant, routineID: routine.id
            ))
        }
    }

    private func project(
        _ context: ModelContext, _ title: String, area: LifeArea, status: ProjectStatus = .active,
        pace: PaceState = .maintenance, archivedAt: Date? = nil, createdAt: Date? = nil,
        sortOrder: Int, deadline: Date? = nil, steps: [WorkItemStatus] = []
    ) -> (project: Project, steps: [WorkItem]) {
        let value = Project(
            title: title, deadline: deadline, status: status, paceState: pace, sortOrder: sortOrder,
            lifeArea: area, createdAt: createdAt ?? created, archivedAt: archivedAt
        )
        context.insert(value)
        let items = steps.enumerated().map { offset, step in
            WorkItem(
                title: "\(title) 단계 \(offset + 1)", status: step, sortOrder: offset,
                completedAt: step == .completed ? created.addingTimeInterval(3_600) : nil,
                project: value, createdAt: created
            )
        }
        items.forEach(context.insert)
        return (value, items)
    }

    /// A block of a project's step with its detail, and optionally its record.
    private func stepBlock(
        _ context: ModelContext, _ owner: (project: Project, steps: [WorkItem]), step: Int, area: LifeArea,
        start: Date, minutes: Int,
        record result: (state: ExecutionState, minutes: Int)? = nil
    ) {
        let item = owner.steps[step]
        let value = block(item.title, kind: .projectStepWork, start: start, minutes: minutes, area: area)
        context.insert(value)
        context.insert(ProjectWorkBlock(
            projectIDSnapshot: owner.project.id, workItemIDSnapshot: item.id,
            projectTitleSnapshot: owner.project.title, workItemTitleSnapshot: item.title,
            // A minute after the step, as every path but + 일정 writes it: a block made at the
            // instant of its item marks an 일정 (`WorkItem.isScheduleEntry`, 2026-11-23).
            estimatedMinutesSnapshot: minutes, workItem: item, scheduledBlock: value,
            createdAt: created.addingTimeInterval(60)
        ))
        if let result {
            context.insert(record(value, result.state, minutes: result.minutes, stepID: item.id))
        }
    }

    /// The dataset of the hand-worked numbers: seven routines, nine projects, ten tasks.
    private func seed(_ persistence: PersistenceController) async throws {
        let context = persistence.container.mainContext
        let work = LifeArea(name: "일", sortOrder: 0, createdAt: created)
        let health = LifeArea(name: "건강", sortOrder: 1, createdAt: created)
        context.insert(work)
        context.insert(health)

        // 운동: eight counted occurrences, one of them across the start of the week.
        let workout = routine(context, "운동", area: health, sortOrder: 0)
        occurrence(context, workout, start: date(11, 8, 23, 30), minutes: 60,
                   record: (.completed, 60, .normal))
        occurrence(context, workout, start: date(11, 9, 8), record: (.completed, 30, .normal))
        occurrence(context, workout, start: date(11, 10, 8), record: (.completed, 30, .normal))
        // 최소 on the record outranks 평소 on the occurrence.
        occurrence(context, workout, start: date(11, 11, 8), record: (.completed, 30, .minimum))
        // No size on the record, so the occurrence's 줄임 stands.
        occurrence(context, workout, start: date(11, 12, 8), variant: .reduced, record: (.completed, 30, nil))
        occurrence(context, workout, start: date(11, 13, 8), record: (.partial, 10, nil))
        occurrence(context, workout, start: date(11, 14, 8), record: (.notDone, 0, nil))
        occurrence(context, workout, start: date(11, 15, 8))
        // A plan that was moved and one that was cancelled are counted by nothing.
        occurrence(context, workout, start: date(11, 13, 9), planState: .superseded)
        occurrence(context, workout, start: date(11, 14, 9), planState: .cancelled)

        _ = routine(context, "독서", area: health, sortOrder: 1)
        _ = routine(context, "명상", area: health, pace: .dormant, sortOrder: 2)
        let yoga = routine(context, "요가", area: health, pace: .dormant, sortOrder: 3)
        for (day, state) in [(10, ExecutionState.completed), (12, .completed), (14, .notDone)] {
            occurrence(context, yoga, start: date(11, day, 19),
                       record: (state, state == .completed ? 30 : 0, nil))
        }
        let old = routine(context, "옛 루틴", area: health, archivedAt: date(11, 12, 22), sortOrder: 4)
        for day in [10, 12] {
            occurrence(context, old, start: date(11, day, 20), record: (.completed, 30, .normal))
        }
        _ = routine(context, "접어 둔 루틴", area: health, archivedAt: date(11, 1), sortOrder: 5)
        _ = routine(context, "새 루틴", area: health, createdAt: date(11, 16, 8), sortOrder: 6)

        // 취업 준비: 완료 60, 일부 60 with 45 entered, 못 함 30, and no record 120, all on its third
        // step. The statuses of its five steps are what the card counts.
        let job = project(
            context, "취업 준비", area: work, pace: .frontline, sortOrder: 0, deadline: date(11, 30, 10),
            steps: [.completed, .completed, .inProgress, .notStarted, .excluded]
        )
        stepBlock(context, job, step: 2, area: work, start: date(11, 9, 14), minutes: 60, record: (.completed, 60))
        stepBlock(context, job, step: 2, area: work, start: date(11, 10, 14), minutes: 60, record: (.partial, 45))
        stepBlock(context, job, step: 2, area: work, start: date(11, 11, 14), minutes: 30, record: (.notDone, 0))
        stepBlock(context, job, step: 2, area: work, start: date(11, 12, 14), minutes: 120)
        _ = project(context, "빈 프로젝트", area: work, sortOrder: 1)
        let folded = project(
            context, "접은 프로젝트", area: work, status: .completed, archivedAt: date(11, 12, 22),
            sortOrder: 2, steps: [.completed]
        )
        stepBlock(context, folded, step: 0, area: work, start: date(11, 11, 10), minutes: 30, record: (.completed, 30))
        _ = project(context, "접은데 기록 없는", area: work, archivedAt: date(11, 1), sortOrder: 3)
        _ = project(context, "끝난 프로젝트", area: work, status: .completed, sortOrder: 4, steps: [.completed])
        _ = project(context, "일시 중지", area: work, status: .paused, sortOrder: 5, steps: [.notStarted])
        _ = project(context, "새 프로젝트", area: work, createdAt: date(11, 16, 8), sortOrder: 6)
        _ = project(context, "쉬는 프로젝트", area: work, pace: .dormant, sortOrder: 7, steps: [.notStarted, .notStarted])
        let cancelled = project(
            context, "중단한 프로젝트", area: work, status: .cancelled, sortOrder: 8, steps: [.notStarted]
        )
        stepBlock(context, cancelled, step: 0, area: work, start: date(11, 13, 10), minutes: 60, record: (.partial, 15))
        try context.save()

        // The tasks, through the authority that sets a status, at the times the rules turn on.
        let owner = persistence.planningOwner
        func task(_ title: String, deadline: WorkItemDeadline = .none) async throws -> PlanningWriteReceipt {
            try await owner.createWorkItem(
                values: WorkItemWriteValues(
                    title: title, notes: nil, status: .notStarted, estimatedMinutes: nil,
                    isCritical: false, deadline: deadline, placement: .standalone(lifeAreaID: work.id)
                ),
                at: created
            )
        }
        func set(_ receipt: PlanningWriteReceipt, _ status: WorkItemStatus, at when: Date) async throws {
            _ = try await owner.setWorkItemStatus(
                id: receipt.id, expectedUpdatedAt: receipt.updatedAt, status: status, at: when
            )
        }
        try await set(try await task("시작 가장자리"), .completed, at: date(11, 9, 0, 0, 0))
        try await set(try await task("끝 직전"), .completed, at: date(11, 15, 23, 59, 59))
        try await set(try await task("다음 주 첫 순간"), .completed, at: date(11, 16, 0, 0, 0))
        try await set(try await task("전주 끝"), .completed, at: date(11, 8, 23, 59, 59))
        _ = try await task("과제 제출", deadline: dateOnly("2026-11-18", "Asia/Seoul"))
        try await set(try await task("발표 자료", deadline: .exactDateTime(date(11, 17, 15))), .inProgress, at: date(11, 5))
        try await set(try await task("막힌 일"), .blocked, at: date(11, 5))
        try await set(try await task("뺀 일", deadline: dateOnly("2026-11-16", "Asia/Seoul")), .excluded, at: date(11, 5))
        _ = try await task("하와이 마감", deadline: dateOnly("2026-11-16", "Pacific/Honolulu"))
        // Completed on 11-10 and reopened on 11-11: 진행 중 now, with no completion time.
        let reopened = try await task("다시 연 일")
        try await set(reopened, .completed, at: date(11, 10))
        _ = try await owner.setWorkItemStatus(
            id: reopened.id, expectedUpdatedAt: date(11, 10), status: .inProgress, at: date(11, 11)
        )
    }

    private func weekReview(_ persistence: PersistenceController) async throws -> ReviewSnapshot {
        try await service(persistence).makeReview(selection: .lastCompletedWeek, asOf: asOf)
    }

    // MARK: The week

    @Test("the week's cards equal the numbers worked out by hand")
    func weekByHand() async throws {
        let persistence = try PersistenceController.preview()
        try await seed(persistence)
        let cards = try await weekReview(persistence).workCards

        // 루틴: 운동 has eight counted occurrences, 요가 (at rest) three, and the archived 옛 루틴
        // two. 독서 and 명상 have none. 접어 둔 루틴 and 새 루틴 are not listed.
        #expect(cards.routines.map(\.title) == ["운동", "요가", "옛 루틴", "독서", "명상"])
        let workout = cards.routines[0]
        #expect(ints(workout.planned, workout.completed, workout.partial) == [8, 5, 1])
        // 평소 from the block across the edge, Monday, and Tuesday; 최소 from the record on
        // Wednesday; 줄임 from the occurrence on Thursday.
        #expect(ints(workout.normal, workout.reduced, workout.minimum) == [3, 1, 1])
        let yoga = cards.routines[1]
        #expect(ints(yoga.planned, yoga.completed, yoga.normal) == [3, 2, 2])
        #expect(yoga.isResting)
        #expect(ints(cards.routines[2].planned, cards.routines[2].completed) == [2, 2])
        #expect(cards.routines[3].planned == 0)
        #expect(cards.routines[4].isResting)

        // 프로젝트: six are listed, in this order.
        #expect(cards.projects.map(\.title) == [
            "취업 준비", "접은 프로젝트", "중단한 프로젝트", "빈 프로젝트", "일시 중지", "쉬는 프로젝트",
        ])
        let job = cards.projects[0]
        // 완료 60 and 일부 45 entered: 1시간 45분, not the 155 minutes planned.
        #expect(job.doneMinutes == 105)
        #expect(ints(job.stepsCounted, job.stepsDone, job.stepsOnHold) == [4, 2, 1])
        #expect(job.deadline == date(11, 30, 10))
        #expect(cards.projects[1].doneMinutes == 30)
        #expect(cards.projects[2].doneMinutes == 15)
        #expect(cards.projects[3].doneMinutes == 0)
        // A paused project and one at rest both read 보류 now, and the open one before them does not.
        #expect(cards.projects[3].isOnHold == false)
        #expect(cards.projects[4].isOnHold)
        #expect(cards.projects[5].isOnHold)

        // 할 일: two were completed in the week, four are left (막힌 일 and 뺀 일 read 보류, so they are
        // not), and 발표 자료 is nearest.
        #expect(cards.tasks.completedInPeriod == 2)
        #expect(cards.tasks.left == 4)
        #expect(cards.tasks.nearest == ReviewWorkCards.NearestDeadline(
            titles: ["발표 자료"], deadline: .exactDateTime(date(11, 17, 15))
        ))
    }

    @Test("a project's card counts the time of the routines that belong to it, and never a 보호 일정")
    func projectCardCountsItsRoutines() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let study = LifeArea(name: "학업", sortOrder: 0, createdAt: created)
        context.insert(study)
        let capstone = project(context, "인공지능종합설계", area: study, pace: .frontline, sortOrder: 0, steps: [.inProgress])
        stepBlock(context, capstone, step: 0, area: study, start: date(11, 9, 14), minutes: 60, record: (.completed, 60))
        let reading = routine(context, "논문 읽기", area: study, sortOrder: 0)
        reading.projectID = capstone.project.id
        occurrence(context, reading, start: date(11, 10, 8), record: (.completed, 30, .normal))
        occurrence(context, reading, start: date(11, 12, 8), record: (.notDone, 0, nil))
        let alone = routine(context, "산책", area: study, sortOrder: 1)
        occurrence(context, alone, start: date(11, 11, 8), record: (.completed, 30, .normal))
        context.insert(RecurringTimePattern(try RecurringTimePatternValue(
            label: "세미나", kind: .fixedCommitment, weekdays: RecurringWeekdaySet(bitmask: 0b0000100),
            timeShape: .fixed(startMinute: 600, durationMinutes: 90), treatment: .unavailable,
            origin: .manual, lifeAreaID: study.id, projectID: capstone.project.id, createdAt: created
        )))
        try context.save()

        let cards = try await weekReview(persistence).workCards
        let card = try #require(cards.projects.first { $0.title == "인공지능종합설계" })
        // 60 of its 할 일 and 30 of its routine: the 못 함 occurrence and the 보호 일정 count nothing.
        #expect(card.doneMinutes == 90)
        #expect(cards.routines.map(\.title) == ["논문 읽기", "산책"])
    }

    @Test("a project slot's time counts once, for its project, on its card and in the area time")
    func projectSlotCountsOnceForItsProject() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let study = LifeArea(name: "학업", sortOrder: 0, createdAt: created)
        context.insert(study)
        let capstone = project(context, "졸업", area: study, pace: .frontline, sortOrder: 0, steps: [.inProgress])
        stepBlock(context, capstone, step: 0, area: study, start: date(11, 9, 14), minutes: 60, record: (.completed, 60))
        // The project's slot block of the usual week: the project's, and no task's.
        let slot = block("졸업", kind: .projectStepWork, start: date(11, 10, 14), minutes: 90, area: study)
        context.insert(slot)
        context.insert(ProjectWorkBlock(
            projectIDSnapshot: capstone.project.id, workItemIDSnapshot: nil,
            projectTitleSnapshot: capstone.project.title, workItemTitleSnapshot: "", estimatedMinutesSnapshot: 90,
            workItem: nil, scheduledBlock: slot, createdAt: created.addingTimeInterval(60)
        ))
        context.insert(record(slot, .completed, minutes: 90))
        try context.save()

        let review = try await weekReview(persistence)
        let card = try #require(review.workCards.projects.first { $0.title == "졸업" })
        // 60 of its 할 일 and 90 of its slot; a slot counted for a task too would give more.
        #expect(card.doneMinutes == 150)
        let area = try #require(review.areaTime.entries.first { $0.area.name == "학업" })
        #expect(area.plannedMinutes == 150)
        #expect(area.doneMinutes == 150)
        #expect(review.workCards.tasks.completedInPeriod == 0)
        #expect(review.workCards.tasks.left == 0)
    }

    @Test("the texts of the week's cards")
    func weekTexts() async throws {
        let persistence = try PersistenceController.preview()
        try await seed(persistence)
        let presentation = ReviewPresentationMapper(calendar: calendar).map(try await weekReview(persistence))

        #expect(presentation.routines.rows.map(\.amountText) == [
            "8회 중 5회", "3회 중 2회", "2회 중 2회", "이 기간에 계획이 없어요", "쉬는 중",
        ])
        #expect(presentation.routines.rows.map(\.detailText) == [
            "평소 3 · 줄임 1 · 최소 1 · 일부 1회", "지금 쉬는 중 · 평소 2", "평소 2", "", "",
        ])
        // Six projects: the card shows five and 모두 보기 opens six.
        #expect(presentation.projects.shown.count == 5)
        #expect(presentation.projects.totalWhenCapped == 6)
        let job = presentation.projects.rows[0]
        #expect(job.deadlineText == "마감 11월 30일")
        #expect(job.stepsText == "할 일 4개 중 2개 끝")
        #expect(job.timeText == "1시간 45분")
        #expect(job.extraText == "보류 1개")
        #expect(presentation.tasks.doneText == "끝낸 할 일 2개")
        #expect(presentation.tasks.leftText == "남은 할 일 4개")
        #expect(presentation.tasks.deadlineText == "마감 가까운 것 · 발표 자료 11월 17일 15:00")
    }

    @Test("the cards count the blocks that 기록 and 일정별 기록 count")
    func cardsAndFactsCountTheSameBlocks() async throws {
        let persistence = try PersistenceController.preview()
        try await seed(persistence)
        let review = try await weekReview(persistence)
        // 운동 8, 요가 3, 옛 루틴 2, and the four blocks of 취업 준비, one of 접은 프로젝트, and one
        // of 중단한 프로젝트: nineteen blocks, and the superseded and cancelled ones are not among them.
        let planned = review.workCards.routines.reduce(0) { $0 + $1.planned }
        let projectsWithBlocks = review.workCards.projects.filter(\.hasBlocks).count
        #expect(planned == 13)
        #expect(projectsWithBlocks == 3)
        #expect(review.areaTime.countedBlockIDs.count == 19)
        #expect(ReviewPresentationMapper(calendar: calendar).map(review).reflectFacts.count == 19)
    }

    @Test("a block across the start of the week counts in that week and in the week before")
    func aBlockAcrossAnEdge() async throws {
        let persistence = try PersistenceController.preview()
        try await seed(persistence)
        let before = try await service(persistence).makeReview(
            selection: .completedWeek(weeksBack: 2), asOf: asOf
        ).workCards
        // The week of 11-02 to 11-08 holds only the block that ends at 00:30 on 11-09.
        let workout = try #require(before.routines.first)
        #expect(workout.title == "운동")
        #expect(ints(workout.planned, workout.completed, workout.normal) == [1, 1, 1])
    }

    @Test("a longer period counts its own completions, and what is left and nearest is today's")
    func longerPeriods() async throws {
        let persistence = try PersistenceController.preview()
        try await seed(persistence)
        let week = try await weekReview(persistence).workCards.tasks
        let month = try await service(persistence).makeReview(
            selection: ReviewPeriodSelection(unit: .month, periodsBack: 0), asOf: asOf
        ).workCards.tasks
        // November so far also holds the one at the start of 11-16, and the one before the week.
        #expect(month.completedInPeriod == 4)
        for unit in [ReviewPeriodUnit.quarter, .half, .year] {
            let result = try await service(persistence).makeReview(
                selection: ReviewPeriodSelection(unit: unit, periodsBack: 0), asOf: asOf
            ).workCards.tasks
            #expect(result.completedInPeriod == 4, "\(unit)")
            #expect(result.left == week.left)
            #expect(result.nearest == week.nearest)
        }
        #expect(month.left == week.left)
        #expect(month.nearest == week.nearest)
    }

    @Test("a task that is reopened stops being counted, and counts again when it is completed again")
    func reopenedTasks() async throws {
        let persistence = try PersistenceController.preview()
        try await seed(persistence)
        let owner = persistence.planningOwner
        let context = ModelContext(persistence.container)
        let submit = try #require(context.fetch(FetchDescriptor<WorkItem>()).first { $0.title == "과제 제출" })

        let done = try await owner.setWorkItemStatus(
            id: submit.id, expectedUpdatedAt: submit.updatedAt, status: .completed, at: date(11, 10, 9)
        )
        var tasks = try await weekReview(persistence).workCards.tasks
        #expect(ints(tasks.completedInPeriod, tasks.left) == [3, 3])

        let reopened = try await owner.setWorkItemStatus(
            id: submit.id, expectedUpdatedAt: done.updatedAt, status: .notStarted, at: date(11, 11, 9)
        )
        tasks = try await weekReview(persistence).workCards.tasks
        #expect(ints(tasks.completedInPeriod, tasks.left) == [2, 4])

        _ = try await owner.setWorkItemStatus(
            id: submit.id, expectedUpdatedAt: reopened.updatedAt, status: .completed, at: date(11, 12, 9)
        )
        tasks = try await weekReview(persistence).workCards.tasks
        #expect(ints(tasks.completedInPeriod, tasks.left) == [3, 3])
    }

    // MARK: The store is only read

    private func fingerprint(_ context: ModelContext) throws -> [String] {
        var values: [String] = []
        func add<T: PersistentModel>(_ type: T.Type, _ describe: (T) -> String) throws {
            let all = try context.fetch(FetchDescriptor<T>())
            values.append("\(type)|\(all.count)")
            values += all.map(describe).sorted()
        }
        try add(LifeArea.self) { "\($0.id)|\($0.updatedAt.timeIntervalSinceReferenceDate)" }
        try add(Project.self) { "\($0.id)|\($0.updatedAt.timeIntervalSinceReferenceDate)" }
        try add(Routine.self) { "\($0.id)|\($0.updatedAt.timeIntervalSinceReferenceDate)" }
        try add(WorkItem.self) { "\($0.id)|\($0.statusRaw)|\($0.completedAt.map { "\($0.timeIntervalSinceReferenceDate)" } ?? "-")|\($0.updatedAt.timeIntervalSinceReferenceDate)" }
        try add(ScheduledBlock.self) { "\($0.id)|\($0.planStateRaw)|\($0.updatedAt.timeIntervalSinceReferenceDate)" }
        try add(ProjectWorkBlock.self) { "\($0.id)" }
        try add(RoutineOccurrence.self) { "\($0.id)|\($0.durationVariantRaw)" }
        try add(ExecutionRecord.self) { "\($0.id)|\($0.updatedAt.timeIntervalSinceReferenceDate)" }
        try add(PlanningTrustEvent.self) { "\($0.id)" }
        return values
    }

    @Test("reading every unit of the period writes nothing")
    func readingWritesNothing() async throws {
        let persistence = try PersistenceController.preview()
        try await seed(persistence)
        let before = try fingerprint(ModelContext(persistence.container))
        for unit in ReviewPeriodUnit.allCases {
            for back in [0, 1, 2] {
                _ = try await service(persistence).makeReview(
                    selection: ReviewPeriodSelection(unit: unit, periodsBack: back), asOf: asOf
                )
            }
        }
        #expect(try fingerprint(ModelContext(persistence.container)) == before)
    }

    @Test("more projects than the entity limit fail the review as they did before the cards")
    func overTheLimit() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = LifeArea(name: "일", sortOrder: 0, createdAt: created)
        context.insert(area)
        // Archived projects are not part of the planning read, so the source fetch is what counts them.
        for index in 0..<3 {
            context.insert(Project(
                title: "보관 \(index)", status: .active, lifeArea: area, createdAt: created,
                archivedAt: date(11, 1)
            ))
        }
        try context.save()
        await #expect(throws: PlanningFoundationError.inconsistentRealitySnapshot) {
            _ = try await service(persistence).makeReview(
                selection: .lastCompletedWeek, asOf: asOf, entityLimit: 2
            )
        }
    }

    // MARK: + 일정

    private func emptySnapshot() -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: asOf, horizon: DateInterval(start: date(11, 9), end: date(11, 16)),
            revision: PlanningRevision(rawValue: "reflect-work-cards-test"),
            projects: [], projectSteps: [], routines: [], scheduledBlocks: [],
            executions: [], externalEvents: [], intentInputs: []
        )
    }

    private func schedule(_ start: Date, minutes: Int = 60) -> DirectScheduleWriteValues {
        DirectScheduleWriteValues(
            plannedStart: start, plannedEnd: start.addingTimeInterval(Double(minutes * 60)),
            timeZoneIdentifier: calendar.timeZone.identifier
        )
    }

    private func values(
        _ title: String, area: LifeArea, deadline: WorkItemDeadline = .none
    ) -> WorkItemWriteValues {
        WorkItemWriteValues(
            title: title, notes: nil, status: .notStarted, estimatedMinutes: nil, isCritical: false,
            deadline: deadline, placement: .standalone(lifeAreaID: area.id)
        )
    }

    /// A store with one area and the clock of the review.
    private func emptyStore() throws -> (persistence: PersistenceController, area: LifeArea) {
        let persistence = try PersistenceController.preview()
        let area = LifeArea(name: "일", sortOrder: 0, createdAt: created)
        persistence.container.mainContext.insert(area)
        try persistence.container.mainContext.save()
        return (persistence, area)
    }

    @Test("a + 일정 made through Direct Add is left out of 끝낸 할 일, 남은 할 일, and the nearest deadline")
    func aScheduleEntryIsLeftOutOfAllThreeNumbers() async throws {
        let (persistence, area) = try emptyStore()
        let owner = persistence.planningOwner
        // The 일정 is in the week, 11-12 at 10:00, and its deadline would be the nearest one.
        let receipt = try await owner.createDirectScheduledWorkItem(
            workItem: values("병원 예약", area: area, deadline: dateOnly("2026-11-16", "Asia/Seoul")),
            schedule: schedule(date(11, 12, 10)),
            conflictSnapshot: emptySnapshot(), calendar: calendar, at: date(11, 10, 9)
        )
        // A 할 일 someone typed stays in, and has a later deadline.
        _ = try await owner.createWorkItem(
            values: values("과제 제출", area: area, deadline: dateOnly("2026-11-20", "Asia/Seoul")),
            at: date(11, 10, 9, 30)
        )

        var review = try await weekReview(persistence)
        #expect(review.workCards.tasks.left == 1)
        #expect(review.workCards.tasks.completedInPeriod == 0)
        #expect(review.workCards.tasks.nearest?.titles == ["과제 제출"])

        // Completing the 일정 in the week does not count it either.
        let scheduled = try #require(ModelContext(persistence.container).fetch(FetchDescriptor<WorkItem>())
            .first { $0.id == receipt.workItemID })
        _ = try await owner.setWorkItemStatus(
            id: scheduled.id, expectedUpdatedAt: scheduled.updatedAt, status: .completed, at: date(11, 12, 12)
        )
        review = try await weekReview(persistence)
        #expect(review.workCards.tasks.completedInPeriod == 0)
        #expect(review.workCards.tasks.left == 1)

        // Its block still counts everywhere else: the share of time and the list of blocks.
        #expect(review.areaTime.countedBlockIDs.contains(receipt.scheduledBlockID))
        #expect(review.planExecutionFacts.contains { $0.scheduledBlockID == receipt.scheduledBlockID })
    }

    @Test("a + 일정 whose time was changed in its detail is still left out")
    func aMovedScheduleEntryKeepsTheMark() async throws {
        let (persistence, area) = try emptyStore()
        let owner = persistence.planningOwner
        let receipt = try await owner.createDirectScheduledWorkItem(
            workItem: values("병원 예약", area: area), schedule: schedule(date(11, 12, 10)),
            conflictSnapshot: emptySnapshot(), calendar: calendar, at: date(11, 10, 9)
        )
        let original = try #require(ModelContext(persistence.container).fetch(FetchDescriptor<ScheduledBlock>())
            .first { $0.id == receipt.scheduledBlockID })
        let newStart = date(11, 13, 10)
        _ = try await owner.supersedeDerivedBlock(
            id: original.id, expectedUpdatedAt: original.updatedAt,
            replacement: DerivedScheduleBlockEditDraft(
                plannedStart: newStart, plannedEnd: newStart.addingTimeInterval(3_600), constraint: .hard,
                timeZoneIdentifier: calendar.timeZone.identifier, isUserLocked: true
            ),
            at: date(11, 11, 9)
        )
        let tasks = try await weekReview(persistence).workCards.tasks
        // The replacement's detail was made later, but the original block keeps its own.
        #expect(tasks.left == 0)
    }

    @Test("a + 할 일 that is scheduled later from + stays in the cards")
    func aTaskScheduledLaterFromPlusStaysIn() async throws {
        let (persistence, area) = try emptyStore()
        let owner = persistence.planningOwner
        let made = try await owner.createWorkItem(
            values: values("과제 제출", area: area, deadline: dateOnly("2026-11-18", "Asia/Seoul")),
            at: date(11, 10, 9)
        )
        _ = try await owner.scheduleDirectWorkItem(
            id: made.id, schedule: schedule(date(11, 12, 10)), conflictSnapshot: emptySnapshot(),
            calendar: calendar, at: date(11, 10, 9, 30)
        )
        let tasks = try await weekReview(persistence).workCards.tasks
        #expect(tasks.left == 1)
        #expect(tasks.nearest?.titles == ["과제 제출"])
    }

    @Test("a + 할 일 that a Proposal scheduled stays in the cards")
    func aTaskScheduledByPlanningApplyStaysIn() async throws {
        let now = Date()
        let fixture = try WorkItemRequestTestFixture(now: now, estimatedMinutes: nil)
        let period = fixture.period(start: now.addingTimeInterval(-3_600), end: now.addingTimeInterval(6 * 3_600))
        let proposal = try await fixture.proposal(durationMinutes: 60, period: period)
        let result = try await PlanningApplyService(contextBuilder: fixture.builder, writer: fixture.owner).apply(
            proposal: proposal,
            approval: PlanningApproval(
                proposalID: proposal.id, proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
                revision: proposal.revision, approvedAt: Date()
            )
        )
        guard case .applied(let success) = result else {
            Issue.record("Expected the Proposal to apply")
            return
        }
        #expect(success.createdBlockIDs.count == 1)

        let review = try await Phase7FReviewService(reader: fixture.owner, calendar: fixture.calendar)
            .makeReview(selection: .currentWeekToDate, asOf: Date())
        #expect(review.workCards.tasks.left == 1)
    }

    @Test("limit of the rule: where one instant is both when a task is made and when it is scheduled, the task looks like a + 일정")
    func frozenClockMakesALaterScheduledTaskLookLikeAScheduleEntry() async throws {
        let (persistence, area) = try emptyStore()
        let owner = persistence.planningOwner
        let instant = date(11, 10, 9)
        let made = try await owner.createWorkItem(values: values("과제 제출", area: area), at: instant)
        // The same instant for the block: a clock that does not move, as the UI fixtures have.
        _ = try await owner.scheduleDirectWorkItem(
            id: made.id, schedule: schedule(date(11, 12, 10)), conflictSnapshot: emptySnapshot(),
            calendar: calendar, at: instant
        )
        let tasks = try await weekReview(persistence).workCards.tasks
        // The task is an open 할 일, and the card leaves it out all the same. Nothing in the data
        // tells it from a + 일정 there.
        #expect(tasks.left == 0)
    }
}
