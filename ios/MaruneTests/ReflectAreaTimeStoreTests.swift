import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Reflect area time from the store")
struct ReflectAreaTimeStoreTests {
    private let calendar = ReflectRealityFixture.calendar

    private func date(day: Int, hour: Int = 10) -> Date {
        ReflectRealityFixture.date(day: day, hour: hour)
    }

    private func block(
        _ title: String,
        kind: ScheduledBlockKind,
        approval: ScheduleApprovalSource,
        planState: ScheduledPlanState = .planned,
        day: Int,
        minutes: Int,
        lifeArea: LifeArea? = nil
    ) -> ScheduledBlock {
        let start = date(day: day)
        return ScheduledBlock(
            title: title, kind: kind, planState: planState, constraint: .flexible,
            timeSemantics: .absolute, availability: .busy, approvalSource: approval,
            plannedStart: start, plannedEnd: start.addingTimeInterval(Double(minutes * 60)),
            estimatedMinutes: minutes, timeZoneIdentifier: calendar.timeZone.identifier,
            blocksPlanning: true, approvedAt: date(day: 1), lifeArea: lifeArea,
            createdAt: date(day: 1)
        )
    }

    private func record(
        _ block: ScheduledBlock,
        state: ExecutionState,
        minutes: Int,
        routineID: UUID? = nil,
        stepID: UUID? = nil
    ) -> ExecutionRecord {
        ExecutionRecord(
            executionState: state, source: .manualDuration,
            scheduledBlockIDSnapshot: block.id, actualStart: block.plannedStart,
            actualEnd: block.plannedStart.addingTimeInterval(Double(minutes * 60)),
            actualDurationSeconds: minutes * 60, titleSnapshot: block.title,
            originKind: block.kind, routineIDSnapshot: routineID, projectStepIDSnapshot: stepID,
            plannedStartSnapshot: block.plannedStart, plannedEndSnapshot: block.plannedEnd,
            finalizedAt: block.plannedStart.addingTimeInterval(Double(minutes * 60)),
            scheduledBlock: block, createdAt: block.plannedStart
        )
    }

    @Test("areas, routine areas, and added 일정 reach the review through the read boundary")
    func areaTimeFromTheStore() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        let context = persistence.container.mainContext
        let created = date(day: 1)

        // Each keeps a stored color (2026-11-21); the archived one's is not drawn.
        let work = LifeArea(name: "일", sortOrder: 0, createdAt: created, colorHex: "#1B76E7")
        let health = LifeArea(name: "건강", sortOrder: 1, createdAt: created, colorHex: "#C74007")
        let rest = LifeArea(name: "쉼", sortOrder: 2, createdAt: created, colorHex: "#2A9D8F")
        let archived = LifeArea(
            name: "옛 영역", sortOrder: 3, createdAt: created, archivedAt: date(day: 2),
            colorHex: "#067D4D"
        )
        [work, health, rest, archived].forEach(context.insert)

        // A project step, planned and done (60 planned, 45 observed).
        let project = Project(
            title: "포트폴리오", status: .active, paceState: .frontline,
            lifeArea: work, createdAt: created
        )
        let step = ProjectStep(
            title: "정리", status: .notStarted, estimatedMinutes: 60,
            project: project, createdAt: created
        )
        let stepBlock = block("정리", kind: .projectStepWork, approval: .planningProposal,
                              day: 10, minutes: 60, lifeArea: work)
        context.insert(project)
        context.insert(step)
        context.insert(stepBlock)
        context.insert(ProjectWorkBlock(
            projectIDSnapshot: project.id, projectStepIDSnapshot: step.id,
            projectTitleSnapshot: project.title, stepTitleSnapshot: step.title,
            estimatedMinutesSnapshot: 60, projectStep: step, scheduledBlock: stepBlock,
            createdAt: created
        ))
        context.insert(record(stepBlock, state: .completed, minutes: 45, stepID: step.id))

        // A routine occurrence stored without an area of its own: its routine's area counts.
        let routine = Routine(
            title: "운동", paceState: .maintenance, normalMinutes: 30,
            reducedMinutes: 20, minimumMinutes: 10,
            targetOccurrencesPerWeek: 3, lifeArea: health, createdAt: created
        )
        let routineBlock = block("운동", kind: .routineOccurrence, approval: .planningProposal,
                                 day: 11, minutes: 30)
        context.insert(routine)
        context.insert(routineBlock)
        context.insert(RoutineOccurrence(
            routineIDSnapshot: routine.id, titleSnapshot: routine.title,
            durationVariant: .normal, plannedMinutesSnapshot: 30,
            routine: routine, scheduledBlock: routineBlock, createdAt: created
        ))
        context.insert(record(routineBlock, state: .partial, minutes: 10, routineID: routine.id))

        // Things that are not counted, though they sit in the same week and carry an area.
        let sleep = block("수면", kind: .sleep, approval: .directUser, day: 13,
                          minutes: 480, lifeArea: work)
        let appleEvent = block("치과", kind: .appleFixed, approval: .calendarImport,
                               day: 14, minutes: 120)
        let superseded = block("옮긴 계획", kind: .projectStepWork, approval: .planningProposal,
                               planState: .superseded, day: 15, minutes: 60, lifeArea: work)
        [sleep, appleEvent, superseded].forEach(context.insert)
        context.insert(ProjectWorkBlock(
            projectIDSnapshot: project.id, projectStepIDSnapshot: step.id,
            projectTitleSnapshot: project.title, stepTitleSnapshot: step.title,
            estimatedMinutesSnapshot: 60, projectStep: step, scheduledBlock: superseded,
            createdAt: created
        ))

        // An occurrence of a routine in an archived area still counts as time in the week.
        let oldRoutine = Routine(
            title: "옛 루틴", paceState: .maintenance, normalMinutes: 40,
            reducedMinutes: 30, minimumMinutes: 20,
            targetOccurrencesPerWeek: 1, lifeArea: archived, createdAt: created
        )
        let oldBlock = block("옛 루틴", kind: .routineOccurrence, approval: .planningProposal,
                             day: 16, minutes: 40, lifeArea: archived)
        context.insert(oldRoutine)
        context.insert(oldBlock)
        context.insert(RoutineOccurrence(
            routineIDSnapshot: oldRoutine.id, titleSnapshot: oldRoutine.title,
            durationVariant: .normal, plannedMinutesSnapshot: 40,
            routine: oldRoutine, scheduledBlock: oldBlock, createdAt: created
        ))
        try context.save()

        // A 일정 added through the real Direct Add authority: a standalone 할 일 and a work
        // block approved by `directUser`, 90 minutes, with no record.
        let receipt = try await owner.createDirectScheduledWorkItem(
            workItem: WorkItemWriteValues(
                title: "독주회", notes: nil, status: .notStarted, estimatedMinutes: nil,
                isCritical: false, deadline: .none, placement: .standalone(lifeAreaID: health.id)
            ),
            schedule: DirectScheduleWriteValues(
                plannedStart: date(day: 12),
                plannedEnd: date(day: 12).addingTimeInterval(90 * 60),
                timeZoneIdentifier: calendar.timeZone.identifier
            ),
            conflictSnapshot: PlanningSnapshot(
                capturedAt: ReflectRealityFixture.asOf,
                horizon: ReflectRealityFixture.lastWeek,
                revision: PlanningRevision(rawValue: "reflect-store-test"),
                projects: [], projectSteps: [], routines: [], scheduledBlocks: [],
                executions: [], externalEvents: [], intentInputs: []
            ),
            calendar: calendar,
            at: date(day: 9)
        )

        let review = try await Phase7FReviewService(reader: owner, calendar: calendar)
            .makeReview(selection: .lastCompletedWeek, asOf: ReflectRealityFixture.asOf)

        // The added 일정 is a fact of the period like any other block.
        #expect(review.planExecutionFacts.contains { $0.scheduledBlockID == receipt.scheduledBlockID })
        #expect(review.planExecutionFacts.count == 7)

        let entries = Dictionary(uniqueKeysWithValues: review.areaTime.entries.map {
            ($0.area.name, $0)
        })
        #expect(entries.count == 4)
        #expect(entries["일"]?.plannedMinutes == 60)
        #expect(entries["일"]?.doneMinutes == 60)
        #expect(entries["건강"]?.plannedMinutes == 30 + 90)
        #expect(entries["건강"]?.doneMinutes == 10)
        #expect(entries["쉼"]?.plannedMinutes == 0)
        #expect(entries["옛 영역"]?.plannedMinutes == 40)
        #expect(entries["옛 영역"]?.area.isArchived == true)
        #expect(review.areaTime.entries.map(\.area.name) == ["일", "건강", "쉼", "옛 영역"])

        let presentation = ReviewPresentationMapper(calendar: calendar).map(review)
        let share = presentation.areaShare
        #expect(share.plan.totalText == "3시간 40분")
        // The areas keep their stable order: active ones by sort order, then the archived one.
        #expect(share.rows.map(\.name) == ["일", "건강", "쉼", "옛 영역"])
        #expect(share.rows.map(\.planPercentText) == ["27%", "55%", "0%", "18%"])
        // The archived area has time to plan but nothing done.
        #expect(share.rows.map(\.donePercentText) == ["86%", "14%", "0%", "0%"])
        // The three active areas draw their stored colors, as Plan does, a picked one too. The
        // archived one keeps its color in the store and is neutral here.
        #expect(share.rows.map(\.color?.hex) == ["#1B76E7", "#C74007", "#2A9D8F", nil])

        // Reflect counts the blocks whose minutes are in the rows above, and no others: not
        // the sleep block, the calendar event, or the plan that was moved away.
        let counted: Set<UUID> = [stepBlock.id, routineBlock.id, oldBlock.id, receipt.scheduledBlockID]
        #expect(review.areaTime.countedBlockIDs == counted)
        #expect(Set(presentation.reflectFacts.map(\.id)) == counted)
        #expect(presentation.reflectFacts.count == 4)
        #expect(presentation.executionFacts.count == 7)
        #expect(presentation.records.entries.map(\.text) == ["완료 1", "일부 1", "못 함 0", "기록 없음 2"])
    }

    @Test("areas with the same sort order are listed in the order Plan's timeline uses, each in its color")
    func areasOfEqualSortOrderFollowThePlanOrder() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        let context = persistence.container.mainContext
        let created = date(day: 1)

        // The same sort order, and ids the other way round from the creation dates: the area made
        // first has the higher id, so an order by id alone would list it second. The archived area
        // has the lowest sort order and must still come last and draw no color.
        let first = LifeArea(
            id: UUID(uuidString: "00000000-0000-0000-0000-0000000000F0")!,
            name: "먼저 만든 영역", sortOrder: 1, createdAt: created, colorHex: "#AD51A7"
        )
        let second = LifeArea(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "나중에 만든 영역", sortOrder: 1, createdAt: date(day: 2), colorHex: "#1B76E7"
        )
        let archived = LifeArea(
            name: "옛 영역", sortOrder: 0, createdAt: created, archivedAt: date(day: 3),
            colorHex: "#C74007"
        )
        [first, second, archived].forEach(context.insert)
        // Each area has a routine with one planned occurrence, so that every area has time.
        for (index, area) in [first, second, archived].enumerated() {
            let routine = Routine(
                title: "루틴 \(index)", paceState: .maintenance, normalMinutes: 30,
                reducedMinutes: 20, minimumMinutes: 10,
                targetOccurrencesPerWeek: 1, lifeArea: area, createdAt: created
            )
            let occurrenceBlock = block(
                "루틴 \(index)", kind: .routineOccurrence, approval: .planningProposal,
                day: 10 + index, minutes: 30
            )
            context.insert(routine)
            context.insert(occurrenceBlock)
            context.insert(RoutineOccurrence(
                routineIDSnapshot: routine.id, titleSnapshot: routine.title,
                durationVariant: .normal, plannedMinutesSnapshot: 30,
                routine: routine, scheduledBlock: occurrenceBlock, createdAt: created
            ))
        }
        try context.save()

        // Plan's timeline lists the 카테고리 in this order and draws an active one in its color.
        let list = try await owner.fetchLifeAreaList()
        #expect(list.map(\.name) == ["먼저 만든 영역", "나중에 만든 영역", "옛 영역"])

        let review = try await Phase7FReviewService(reader: owner, calendar: calendar)
            .makeReview(selection: .lastCompletedWeek, asOf: ReflectRealityFixture.asOf)
        let share = ReviewPresentationMapper(calendar: calendar).map(review).areaShare

        #expect(share.rows.map(\.id) == list.map(\.id))
        #expect(share.rows.map(\.color) == list.map { $0.isArchived ? nil : $0.color })
        #expect(share.rows.map(\.color?.hex) == ["#AD51A7", "#1B76E7", nil])
    }

    @Test("a block moved to another time is listed once and counted once")
    func movedBlockIsListedAndCountedOnce() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        let context = persistence.container.mainContext
        let created = date(day: 1)

        let work = LifeArea(name: "일", sortOrder: 0, createdAt: created)
        context.insert(work)
        let project = Project(
            title: "포트폴리오", status: .active, paceState: .frontline,
            lifeArea: work, createdAt: created
        )
        let step = ProjectStep(
            title: "정리", status: .notStarted, estimatedMinutes: 60,
            project: project, createdAt: created
        )
        // A plan of Marune's for Wednesday 10:00, still ahead of the day it is moved on.
        let plan = block("정리", kind: .projectStepWork, approval: .planningProposal,
                         day: 12, minutes: 60, lifeArea: work)
        context.insert(project)
        context.insert(step)
        context.insert(plan)
        context.insert(ProjectWorkBlock(
            projectIDSnapshot: project.id, projectStepIDSnapshot: step.id,
            projectTitleSnapshot: project.title, stepTitleSnapshot: step.title,
            estimatedMinutesSnapshot: 60, projectStep: step, scheduledBlock: plan,
            createdAt: created
        ))
        try context.save()

        // The move leaves the original as superseded history and a planned block in its
        // place, which is the shape applying a proposal's move leaves too.
        let movedAt = date(day: 9)
        let moved = DirectScheduleWriteValues(
            plannedStart: date(day: 13, hour: 14),
            plannedEnd: date(day: 13, hour: 15),
            timeZoneIdentifier: calendar.timeZone.identifier
        )
        let original = try await owner.fetchBlock(id: plan.id)
        let result = try await owner.submitBlockTimeChange(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            schedule: moved,
            conflictContext: try await conflictContext(owner, for: moved, now: movedAt),
            calendar: calendar,
            at: movedAt
        )
        guard case .saved(let successor) = result else {
            Issue.record("Expected a saved move, got \(result)")
            return
        }
        let stored = try ModelContext(persistence.container).fetch(FetchDescriptor<ScheduledBlock>())
        #expect(stored.first { $0.id == plan.id }?.planState == .superseded)
        #expect(stored.first { $0.id == successor.id }?.planState == .planned)

        let review = try await Phase7FReviewService(reader: owner, calendar: calendar)
            .makeReview(selection: .lastCompletedWeek, asOf: ReflectRealityFixture.asOf)
        let presentation = ReviewPresentationMapper(calendar: calendar).map(review)

        // The domain keeps both blocks, and the older review screen lists both.
        #expect(review.planExecutionFacts.count == 2)
        #expect(presentation.executionFacts.count == 2)
        // Reflect counts the block that stands, once, at its new time.
        #expect(review.areaTime.countedBlockIDs == [successor.id])
        #expect(presentation.reflectFacts.map(\.id) == [successor.id])
        #expect(presentation.reflectFacts.map(\.interval) == ["8월 13일 목 14:00–15:00"])
        #expect(presentation.records.entries.map(\.text) == ["완료 0", "일부 0", "못 함 0", "기록 없음 1"])
        #expect(presentation.areaShare.plan.totalText == "1시간")
        #expect(presentation.items.map(\.amountText) == ["계획 1시간"])
        #expect(presentation.items.map(\.figures) == ["기록 없음 1시간"])
    }

    private func conflictContext(
        _ owner: PlanningPersistenceOwner,
        for schedule: DirectScheduleWriteValues,
        now: Date
    ) async throws -> DirectScheduleConflictContext {
        let service = PlanningSnapshotService(sourceReader: owner, calendar: calendar)
        let scope = try service.makeRevisionScope(
            now: now,
            horizon: DirectAddConflictHorizon.interval(for: schedule, now: now, calendar: calendar),
            entityLimit: 100
        )
        let snapshot = try await service.makeSnapshot(scope: scope)
        return DirectScheduleConflictContext(
            snapshot: snapshot, revisionScope: scope, persistenceRevision: snapshot.revision
        )
    }

    @Test("reading the review for Reflect writes nothing")
    func reviewIsReadOnly() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = LifeArea(name: "일", createdAt: date(day: 1))
        context.insert(area)
        try context.save()
        let before = try context.fetch(FetchDescriptor<LifeArea>()).map(\.updatedAt)

        _ = try await Phase7FReviewService(reader: persistence.planningOwner, calendar: calendar)
            .makeReview(selection: .currentWeekToDate, asOf: ReflectRealityFixture.asOf)

        let after = try ModelContext(persistence.container).fetch(FetchDescriptor<LifeArea>()).map(\.updatedAt)
        #expect(after == before)
        #expect(try ModelContext(persistence.container).fetch(FetchDescriptor<ScheduledBlock>()).isEmpty)
    }
}
