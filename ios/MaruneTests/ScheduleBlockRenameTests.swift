import Foundation
import SwiftData
import Testing
@testable import Marune

/// 박건, 2026-11-27: renaming a task, an 일정, or a routine renames every block of it, past ones
/// included, wherever the rename comes from ("응, 모두 따라"). A block of the item and its record of the
/// item take the new name, in the same save, and only that and the block's version move. No other
/// block changes.
@MainActor
@Suite("Blocks follow a rename")
struct ScheduleBlockRenameTests {
    private let t0 = Date(timeIntervalSince1970: 1_788_500_000)

    private func at(_ minutes: Int) -> Date { t0.addingTimeInterval(Double(minutes) * 60) }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    @MainActor
    private struct World {
        let persistence: PersistenceController
        let context: ModelContext
        let owner: ScheduleStoreActor
        let creative: LifeArea
        let health: LifeArea

        init(now: Date) throws {
            persistence = try PersistenceController.preview()
            context = persistence.container.mainContext
            owner = persistence.planningOwner
            creative = LifeArea(name: "창작", sortOrder: 0, createdAt: now)
            health = LifeArea(name: "건강", sortOrder: 1, createdAt: now)
            [creative, health].forEach(context.insert)
            try context.save()
        }

        /// A new context each time, so what is read is what was saved.
        var fresh: ModelContext { ModelContext(persistence.container) }

        func workItem(_ id: UUID) throws -> WorkItem {
            try #require(try fresh.fetch(FetchDescriptor<WorkItem>()).first { $0.id == id })
        }

        func routine(_ id: UUID) throws -> Routine {
            try #require(try fresh.fetch(FetchDescriptor<Routine>()).first { $0.id == id })
        }
    }

    /// What is stored of a block: `frozen` is everything but its name, its record's name, and its version.
    private struct Stored: Equatable {
        let frozen: String
        let title: String
        let recordTitle: String?
        let updatedAt: Date
    }

    private func stored(_ context: ModelContext) throws -> [UUID: Stored] {
        Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<ScheduledBlock>()).map { block in
            (block.id, Stored(
                frozen: [
                    block.kindRaw, block.planStateRaw, block.constraintRaw, block.availabilityRaw,
                    block.approvalSourceRaw,
                    "\(block.plannedStart.timeIntervalSinceReferenceDate)",
                    "\(block.plannedEnd.timeIntervalSinceReferenceDate)",
                    "\(block.estimatedMinutes ?? -1)", "\(block.isUserLocked)",
                    "\(block.cancelledAt?.timeIntervalSinceReferenceDate ?? -1)",
                    "\(block.supersededAt?.timeIntervalSinceReferenceDate ?? -1)",
                    "\(block.createdAt.timeIntervalSinceReferenceDate)",
                    block.lifeArea?.id.uuidString ?? "-",
                    block.activityCategory?.id.uuidString ?? "-",
                    block.projectWorkBlock?.projectTitleSnapshot ?? "-",
                    "\(block.executionRecords?.count ?? 0)",
                ].joined(separator: "|"),
                title: block.title,
                recordTitle: block.projectWorkBlock?.stepTitleSnapshot ?? block.routineOccurrence?.titleSnapshot,
                updatedAt: block.updatedAt
            ))
        })
    }

    /// The item's blocks carry `name`, on themselves and on their records, at the version `date`, and
    /// differ in nothing else; every other block is as it was.
    private func expectRenamed(
        before: [UUID: Stored],
        after: [UUID: Stored],
        renamed: [UUID],
        to name: String,
        at date: Date,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(!renamed.isEmpty, sourceLocation: sourceLocation)
        #expect(Set(after.keys) == Set(before.keys), sourceLocation: sourceLocation)
        for (id, was) in before {
            guard let now = after[id] else { continue }
            if renamed.contains(id) {
                #expect(now.frozen == was.frozen, "only the name of \(id) moves", sourceLocation: sourceLocation)
                #expect(now.title == name, "name of \(id)", sourceLocation: sourceLocation)
                #expect(now.recordTitle == name, "record's name of \(id)", sourceLocation: sourceLocation)
                #expect(now.updatedAt == date, "version of \(id)", sourceLocation: sourceLocation)
            } else {
                #expect(now == was, "a block that is not the item's: \(id)", sourceLocation: sourceLocation)
            }
        }
    }

    /// Four blocks of the time of a task, an 일정, or a project's 할 일, named as it is: one over and done,
    /// one still ahead, one cancelled, and one superseded.
    @discardableResult
    private func addWorkBlocks(_ world: World, for item: WorkItem, area: LifeArea) -> [UUID] {
        let ids = shapes.map { time, state in
            let value = block(item.title, kind: .projectStepWork, start: time, state: state, area: area)
            world.context.insert(value)
            world.context.insert(ProjectWorkBlock(
                projectIDSnapshot: item.project?.id, workItemIDSnapshot: item.id,
                projectTitleSnapshot: item.project?.title, workItemTitleSnapshot: item.title,
                estimatedMinutesSnapshot: 60, workItem: item, scheduledBlock: value, createdAt: t0
            ))
            if state == .planned, time < t0 {
                world.context.insert(ExecutionRecord(
                    executionState: .completed, source: .manualDuration, scheduledBlockIDSnapshot: value.id,
                    actualDurationSeconds: 3_600, titleSnapshot: item.title, originKind: .projectStepWork,
                    projectStepIDSnapshot: item.id, lifeAreaIDSnapshot: area.id, scheduledBlock: value,
                    createdAt: time
                ))
            }
            return value.id
        }
        return ids
    }

    /// Four occurrences of a routine, in the same shapes.
    @discardableResult
    private func addOccurrences(_ world: World, of routine: Routine) -> [UUID] {
        shapes.map { time, state in
            let value = block(
                routine.title, kind: .routineOccurrence, start: time, state: state, area: routine.lifeArea!
            )
            world.context.insert(value)
            world.context.insert(RoutineOccurrence(
                routineIDSnapshot: routine.id, titleSnapshot: routine.title, durationVariant: .normal,
                plannedMinutesSnapshot: 60, routine: routine, scheduledBlock: value, createdAt: t0
            ))
            return value.id
        }
    }

    private var shapes: [(Date, ScheduledPlanState)] {
        [
            (t0.addingTimeInterval(-3 * 86_400), .planned),
            (t0.addingTimeInterval(86_400), .planned),
            (t0.addingTimeInterval(2 * 86_400), .cancelled),
            (t0.addingTimeInterval(3 * 86_400), .superseded),
        ]
    }

    private func block(
        _ title: String,
        kind: ScheduledBlockKind,
        start: Date,
        state: ScheduledPlanState,
        area: LifeArea
    ) -> ScheduledBlock {
        ScheduledBlock(
            title: title, kind: kind, planState: state, constraint: .flexible,
            timeSemantics: .absolute, availability: .busy, approvalSource: .planningProposal,
            plannedStart: start, plannedEnd: start.addingTimeInterval(3_600), estimatedMinutes: 60,
            blocksPlanning: true, approvedAt: t0, cancelledAt: state == .cancelled ? t0 : nil,
            supersededAt: state == .superseded ? t0 : nil, lifeArea: area, createdAt: t0
        )
    }

    private func makeRoutine(_ title: String, area: LifeArea, sortOrder: Int = 0) -> Routine {
        Routine(
            title: title, paceState: .maintenance, normalMinutes: 60, reducedMinutes: 60,
            minimumMinutes: 60, targetOccurrencesPerWeek: 3, sortOrder: sortOrder, lifeArea: area,
            createdAt: t0
        )
    }

    private func routineValues(_ title: String, area: LifeArea, minutes: Int = 60) -> RoutineWriteValues {
        RoutineWriteValues(
            title: title, notes: nil, paceState: .maintenance, normalMinutes: minutes,
            reducedMinutes: minutes, minimumMinutes: minutes, targetOccurrencesPerWeek: 3,
            lifeAreaID: area.id, activityCategoryID: nil
        )
    }

    private func taskValues(_ title: String, area: LifeArea, notes: String? = nil) -> WorkItemWriteValues {
        WorkItemWriteValues(
            title: title, notes: notes, status: .notStarted, estimatedMinutes: nil, isCritical: false,
            deadline: .none, placement: .standalone(lifeAreaID: area.id)
        )
    }

    // MARK: 할 일과 일정

    @Test("a task's rename reaches every block of it, the one done and the cancelled one too, and no other block")
    func taskRenameReachesEveryBlock() async throws {
        let world = try World(now: t0)
        let task = WorkItem(title: "자료 조사", standaloneLifeArea: world.creative, createdAt: t0)
        let other = WorkItem(title: "발표 연습", sortOrder: 1, standaloneLifeArea: world.creative, createdAt: t0)
        let routine = makeRoutine("자료 조사", area: world.health)
        [task, other].forEach(world.context.insert)
        world.context.insert(routine)
        let renamed = addWorkBlocks(world, for: task, area: world.creative)
        addWorkBlocks(world, for: other, area: world.creative)
        // A routine of the same name is another item.
        addOccurrences(world, of: routine)
        try world.context.save()

        let before = try stored(world.fresh)
        let receipt = try await world.owner.updateWorkItem(
            id: task.id, expectedUpdatedAt: t0, values: taskValues(" 자료 정리 ", area: world.creative), at: at(10)
        )

        #expect(receipt.updatedAt == at(10))
        #expect(try world.workItem(task.id).title == "자료 정리")
        expectRenamed(before: before, after: try stored(world.fresh), renamed: renamed, to: "자료 정리", at: at(10))
    }

    @Test("an edit of a task that keeps its name leaves every block alone")
    func taskEditKeepingTheNameLeavesBlocksAlone() async throws {
        let world = try World(now: t0)
        let task = WorkItem(title: "자료 조사", standaloneLifeArea: world.creative, createdAt: t0)
        world.context.insert(task)
        addWorkBlocks(world, for: task, area: world.creative)
        try world.context.save()

        let before = try stored(world.fresh)
        let receipt = try await world.owner.updateWorkItem(
            id: task.id, expectedUpdatedAt: t0,
            values: taskValues("  자료 조사  ", area: world.creative, notes: "논문 세 편"), at: at(10)
        )

        #expect(receipt.updatedAt == at(10), "The 메모 was saved")
        #expect(try stored(world.fresh) == before)
    }

    @Test("a refused rename leaves the task and every block as they were")
    func refusedTaskRenameWritesNothing() async throws {
        let world = try World(now: t0)
        let task = WorkItem(title: "자료 조사", standaloneLifeArea: world.creative, createdAt: t0)
        world.context.insert(task)
        addWorkBlocks(world, for: task, area: world.creative)
        try world.context.save()

        let before = try stored(world.fresh)
        await #expect(throws: DomainValidationError.workItemTitleMustNotBeEmpty) {
            _ = try await world.owner.updateWorkItem(
                id: task.id, expectedUpdatedAt: t0, values: taskValues("   ", area: world.creative), at: at(10)
            )
        }

        #expect(try world.workItem(task.id).title == "자료 조사")
        #expect(try stored(world.fresh) == before)
    }

    // MARK: 루틴

    @Test("a routine's rename reaches every block of its occurrences and their records, and no other block")
    func routineRenameReachesEveryOccurrence() async throws {
        let world = try World(now: t0)
        let routine = makeRoutine("스트레칭", area: world.health)
        let other = makeRoutine("달리기", area: world.health, sortOrder: 1)
        let task = WorkItem(title: "스트레칭", standaloneLifeArea: world.health, createdAt: t0)
        world.context.insert(routine)
        world.context.insert(other)
        world.context.insert(task)
        let renamed = addOccurrences(world, of: routine)
        addOccurrences(world, of: other)
        // A task of the same name is another item.
        addWorkBlocks(world, for: task, area: world.health)
        try world.context.save()

        let before = try stored(world.fresh)
        _ = try await world.owner.updateRoutine(
            id: routine.id, values: routineValues("목 스트레칭", area: world.health), at: at(10)
        )

        #expect(try world.routine(routine.id).title == "목 스트레칭")
        expectRenamed(before: before, after: try stored(world.fresh), renamed: renamed, to: "목 스트레칭", at: at(10))

        // An edit that keeps the name leaves every block alone.
        let kept = try stored(world.fresh)
        _ = try await world.owner.updateRoutine(
            id: routine.id, values: routineValues("목 스트레칭", area: world.health, minutes: 45), at: at(20)
        )
        #expect(try world.routine(routine.id).normalMinutes == 45)
        #expect(try stored(world.fresh) == kept)
    }

    // MARK: 관리

    /// The screens of 관리 that rename a task or a project's 할 일.
    enum TaskRenamePath: String, CaseIterable, Sendable, CustomTestStringConvertible {
        /// The title of a task's detail (이름 바꾸기).
        case detailTitle
        /// The task detail's 할 일 편집.
        case detailEditor
        /// The editor a project's detail opens for one of its 할 일.
        case projectStepEditor

        var testDescription: String { rawValue }
    }

    @Test("a rename from 관리 reaches every block of the 할 일, and no other block", arguments: TaskRenamePath.allCases)
    func renameFromManagement(_ path: TaskRenamePath) async throws {
        let world = try World(now: t0)
        let project = Project(
            title: "앨범 데모 완성", status: .active, paceState: .frontline, lifeArea: world.creative, createdAt: t0
        )
        let step = WorkItem(title: "믹스 다듬기", estimatedMinutes: 60, project: project, createdAt: t0)
        let sibling = WorkItem(title: "독서 녹음", sortOrder: 1, project: project, createdAt: t0)
        world.context.insert(project)
        [step, sibling].forEach(world.context.insert)
        let renamed = addWorkBlocks(world, for: step, area: world.creative)
        addWorkBlocks(world, for: sibling, area: world.creative)
        try world.context.save()

        let before = try stored(world.fresh)
        switch path {
        case .detailTitle, .detailEditor:
            let reader = StandaloneWorkItemManagementReader(container: world.persistence.container)
            let writer = WorkItemDetailWriter(owner: world.owner, calendar: calendar)
            let detail = try #require(try reader.detail(for: step.id, now: t0))
            if path == .detailTitle {
                try await writer.apply(.title("믹스 마무리"), to: detail, id: step.id, at: at(10))
            } else {
                try await writer.saveEditor(
                    WorkItemEditorValues(title: "믹스 마무리", notes: "", estimatedMinutes: 60, isCritical: false),
                    over: detail, id: step.id, at: at(10)
                )
            }
        case .projectStepEditor:
            let service = ProjectService(context: world.context, owner: world.owner)
            try await service.updateStep(
                step, title: "믹스 마무리", notes: nil, estimatedMinutes: 60, isCritical: false, at: at(10)
            )
        }

        #expect(try world.workItem(step.id).title == "믹스 마무리")
        expectRenamed(before: before, after: try stored(world.fresh), renamed: renamed, to: "믹스 마무리", at: at(10))
    }

    @Test("the routine editor's rename reaches every block of the routine, and no other block")
    func renameFromTheRoutineEditor() async throws {
        let world = try World(now: t0)
        let routine = makeRoutine("스트레칭", area: world.health)
        let other = makeRoutine("달리기", area: world.health, sortOrder: 1)
        world.context.insert(routine)
        world.context.insert(other)
        let renamed = addOccurrences(world, of: routine)
        addOccurrences(world, of: other)
        try world.context.save()

        let before = try stored(world.fresh)
        let service = RoutineService(context: world.context, owner: world.owner)
        try await service.updateRoutine(
            routine, title: "목 스트레칭", notes: nil, paceState: .maintenance, normalMinutes: 60,
            reducedMinutes: 60, minimumMinutes: 60, targetOccurrencesPerWeek: 3, lifeArea: world.health,
            activityCategory: nil, at: at(10)
        )

        #expect(try world.routine(routine.id).title == "목 스트레칭")
        expectRenamed(before: before, after: try stored(world.fresh), renamed: renamed, to: "목 스트레칭", at: at(10))
    }

    // MARK: 일정 상세

    @Test("a block's detail renames its task or its routine, and a block with no stored owner has no name to change")
    func detailRenamesTheOwner() async throws {
        let world = try World(now: t0)
        let task = WorkItem(title: "자료 조사", standaloneLifeArea: world.creative, createdAt: t0)
        let deleted = WorkItem(title: "지운 할 일", sortOrder: 1, standaloneLifeArea: world.creative, createdAt: t0)
        let routine = Routine(
            title: "스트레칭", notes: "목부터", paceState: .frontline, normalMinutes: 30, reducedMinutes: 30,
            minimumMinutes: 30, targetOccurrencesPerWeek: 4, sortOrder: 2, lifeArea: world.health, createdAt: t0
        )
        [task, deleted].forEach(world.context.insert)
        world.context.insert(routine)
        let taskBlocks = addWorkBlocks(world, for: task, area: world.creative)
        let deletedBlocks = addWorkBlocks(world, for: deleted, area: world.creative)
        let occurrences = addOccurrences(world, of: routine)
        let event = ScheduledBlock(
            title: "팀 회의", kind: .appleFixed, constraint: .hard, availability: .busy,
            approvalSource: .calendarImport, plannedStart: at(60), plannedEnd: at(120), approvedAt: t0, createdAt: t0
        )
        world.context.insert(event)
        world.context.insert(ExternalEventLink(
            externalIdentifier: "team-meeting", acceptedContentHash: "hash", scheduledBlock: event, createdAt: t0
        ))
        let sleep = ScheduledBlock(
            title: "수면", kind: .sleep, constraint: .hard, availability: .busy, approvalSource: .directUser,
            plannedStart: at(600), plannedEnd: at(1_080), approvedAt: t0, createdAt: t0
        )
        world.context.insert(sleep)
        try world.context.save()
        try await world.owner.deleteWorkItem(id: deleted.id, expectedUpdatedAt: t0, at: at(5))
        let handler = ScheduleBlockRenameHandler(scheduleStore: world.owner, calendar: calendar)
        func fetched(_ id: UUID) async throws -> ScheduleBlockSnapshot { try await world.owner.fetchBlock(id: id) }

        #expect(try await handler.canRename(fetched(taskBlocks[1])))
        #expect(try await handler.canRename(fetched(occurrences[1])))
        #expect(try await handler.canRename(fetched(deletedBlocks[1])) == false, "Its task was deleted")
        #expect(try await handler.canRename(fetched(event.id)) == false, "An Apple Calendar event")
        #expect(try await handler.canRename(fetched(sleep.id)) == false, "A 보호 일정")

        let task1 = try await handler.rename(fetched(taskBlocks[1]), "자료 정리", at(10))
        #expect(task1.title == "자료 정리")
        #expect(task1.updatedAt == at(10), "A later change in the detail is made against this version")
        #expect(try world.workItem(task.id).title == "자료 정리")
        #expect(try await fetched(taskBlocks[0]).title == "자료 정리", "The one that is over takes it too")

        let occurrence1 = try await handler.rename(fetched(occurrences[1]), "목 스트레칭", at(20))
        #expect(occurrence1.title == "목 스트레칭")
        #expect(occurrence1.updatedAt == at(20))
        // The routine editor's save writes the whole routine, so the rest of it comes back as stored.
        let stored = try world.routine(routine.id)
        #expect(stored.title == "목 스트레칭")
        #expect(stored.notes == "목부터")
        #expect(stored.paceState == .frontline)
        #expect([stored.normalMinutes, stored.reducedMinutes, stored.minimumMinutes] == [30, 30, 30])
        #expect(stored.targetOccurrencesPerWeek == 4)
        #expect(stored.sortOrder == 2)
        #expect(stored.lifeArea?.id == world.health.id)

        // A name of only spaces is refused by each owner's own rule, and the names stay.
        await #expect(throws: DomainValidationError.workItemTitleMustNotBeEmpty) {
            _ = try await handler.rename(task1, "  ", at(30))
        }
        await #expect(throws: DomainValidationError.routineTitleMustNotBeEmpty) {
            _ = try await handler.rename(occurrence1, "  ", at(30))
        }
        #expect(try await fetched(taskBlocks[1]).title == "자료 정리")
        #expect(try await fetched(occurrences[1]).title == "목 스트레칭")
    }
}
