import Foundation
import SwiftData
import Testing
@testable import Marune

/// A project's, a routine's, or a task's 카테고리 changes, and every block of it follows, in the
/// same save: the ones that are over and the ones still ahead. The 카테고리 and the version of a
/// block are the only things that move.
@MainActor
@Suite("Blocks follow a category change")
struct CategoryChangeBlocksTests {
    private let t0 = Date(timeIntervalSince1970: 1_788_500_000)

    private func at(_ minutes: Int) -> Date { t0.addingTimeInterval(Double(minutes) * 60) }

    private struct InjectedFailure: Error {}

    /// Two active 카테고리 with a 세부 카테고리 each (창작 has two), and one archived 카테고리.
    @MainActor
    private struct World {
        let persistence: PersistenceController
        let context: ModelContext
        let owner: ScheduleStoreActor
        let creative: LifeArea
        let health: LifeArea
        let archived: LifeArea
        let composing: ActivityCategory
        let recording: ActivityCategory
        let walking: ActivityCategory

        init(now: Date) throws {
            persistence = try PersistenceController.preview()
            context = persistence.container.mainContext
            owner = persistence.planningOwner
            creative = LifeArea(name: "창작", sortOrder: 0, createdAt: now)
            health = LifeArea(name: "건강", sortOrder: 1, createdAt: now)
            archived = LifeArea(name: "옛 카테고리", sortOrder: 2, createdAt: now, archivedAt: now)
            composing = ActivityCategory(name: "작곡", sortOrder: 0, lifeArea: creative, createdAt: now)
            recording = ActivityCategory(name: "녹음", sortOrder: 1, lifeArea: creative, createdAt: now)
            walking = ActivityCategory(name: "걷기", sortOrder: 0, lifeArea: health, createdAt: now)
            [creative, health, archived].forEach(context.insert)
            [composing, recording, walking].forEach(context.insert)
            try context.save()
        }

        /// A new context each time, so what is read is what was saved.
        var fresh: ModelContext { ModelContext(persistence.container) }

        func trustCount() throws -> Int {
            try fresh.fetchCount(FetchDescriptor<PlanningTrustEvent>())
        }

        /// The fields of the latest planning-source Trust event.
        func latestSourceFields() async throws -> Set<String> {
            let page = try await owner.fetchPlanningTrustEvents(limit: 5)
            guard case .valid(.planningSource(let payload)) = page.events.first?.decoded else { return [] }
            return Set(payload.mutations.flatMap(\.deltas).map { "\($0.field)" })
        }
    }

    /// What is stored of a block. `frozen` is everything but the 카테고리 and the version.
    private struct Stored: Equatable {
        let frozen: String
        let lifeAreaID: UUID?
        let categoryID: UUID?
        let updatedAt: Date
    }

    private func stored(_ context: ModelContext) throws -> [UUID: Stored] {
        Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<ScheduledBlock>()).map { block in
            (block.id, Stored(
                frozen: [
                    block.title, block.kindRaw, block.planStateRaw, block.constraintRaw,
                    block.timeSemanticsRaw, block.availabilityRaw, block.approvalSourceRaw,
                    "\(block.plannedStart.timeIntervalSinceReferenceDate)",
                    "\(block.plannedEnd.timeIntervalSinceReferenceDate)",
                    "\(block.estimatedMinutes ?? -1)", "\(block.isUserLocked)", "\(block.blocksPlanning)",
                    "\(block.approvedAt?.timeIntervalSinceReferenceDate ?? -1)",
                    "\(block.cancelledAt?.timeIntervalSinceReferenceDate ?? -1)",
                    "\(block.supersededAt?.timeIntervalSinceReferenceDate ?? -1)",
                    "\(block.createdAt.timeIntervalSinceReferenceDate)",
                    block.projectWorkBlock?.id.uuidString ?? "-",
                    block.routineOccurrence?.id.uuidString ?? "-",
                ].joined(separator: "|"),
                lifeAreaID: block.lifeArea?.id,
                categoryID: block.activityCategory?.id,
                updatedAt: block.updatedAt
            ))
        })
    }

    private func block(
        _ title: String,
        kind: ScheduledBlockKind,
        start: Date,
        state: ScheduledPlanState = .planned,
        area: LifeArea,
        category: ActivityCategory? = nil,
        created: Date? = nil
    ) -> ScheduledBlock {
        let made = created ?? t0
        return ScheduledBlock(
            title: title, kind: kind, planState: state, constraint: .flexible,
            timeSemantics: .absolute, availability: .busy, approvalSource: .planningProposal,
            plannedStart: start, plannedEnd: start.addingTimeInterval(3_600), estimatedMinutes: 60,
            blocksPlanning: true, approvedAt: made, cancelledAt: state == .cancelled ? made : nil,
            supersededAt: state == .superseded ? made : nil,
            lifeArea: area, activityCategory: category, createdAt: made
        )
    }

    /// Four blocks of a work item: over and done, still ahead, cancelled, and superseded.
    @discardableResult
    private func addWorkBlocks(_ world: World, for item: WorkItem, area: LifeArea) -> [UUID] {
        let shapes: [(String, Date, ScheduledPlanState)] = [
            ("지난 시간", t0.addingTimeInterval(-3 * 86_400), .planned),
            ("앞으로의 시간", t0.addingTimeInterval(86_400), .planned),
            ("취소한 시간", t0.addingTimeInterval(2 * 86_400), .cancelled),
            ("옮긴 시간", t0.addingTimeInterval(3 * 86_400), .superseded),
        ]
        return shapes.map { title, time, state in
            let value = block("\(item.title) \(title)", kind: .projectStepWork, start: time, state: state, area: area)
            world.context.insert(value)
            world.context.insert(ProjectWorkBlock(
                projectIDSnapshot: item.project?.id, workItemIDSnapshot: item.id,
                projectTitleSnapshot: item.project?.title, workItemTitleSnapshot: item.title,
                estimatedMinutesSnapshot: 60, workItem: item, scheduledBlock: value, createdAt: t0
            ))
            return value.id
        }
    }

    /// Two blocks of a project's slot of the usual week, one over and one ahead, with a detail that
    /// names the project and no task (`docs/USUAL_WEEK_PLAN.md` §1.4).
    @discardableResult
    private func addSlotBlocks(
        _ world: World, for project: Project, area: LifeArea, category: ActivityCategory? = nil
    ) -> [UUID] {
        [t0.addingTimeInterval(-2 * 86_400), t0.addingTimeInterval(86_400 + 7_200)].map { start in
            let value = block(project.title, kind: .projectStepWork, start: start, area: area, category: category)
            world.context.insert(value)
            world.context.insert(ProjectWorkBlock(
                projectIDSnapshot: project.id, workItemIDSnapshot: nil, projectTitleSnapshot: project.title,
                workItemTitleSnapshot: "", estimatedMinutesSnapshot: 60, workItem: nil, scheduledBlock: value,
                createdAt: t0
            ))
            return value.id
        }
    }

    /// Four blocks of a routine, with the 카테고리 and 세부 카테고리 it had when they were made.
    @discardableResult
    private func addOccurrences(_ world: World, of routine: Routine) -> [UUID] {
        let shapes: [(String, Date, ScheduledPlanState)] = [
            ("지난 시간", t0.addingTimeInterval(-3 * 86_400), .planned),
            ("앞으로의 시간", t0.addingTimeInterval(86_400), .planned),
            ("취소한 시간", t0.addingTimeInterval(2 * 86_400), .cancelled),
            ("옮긴 시간", t0.addingTimeInterval(3 * 86_400), .superseded),
        ]
        return shapes.map { title, time, state in
            let value = block(
                "\(routine.title) \(title)", kind: .routineOccurrence, start: time, state: state,
                area: routine.lifeArea!, category: routine.activityCategory
            )
            world.context.insert(value)
            world.context.insert(RoutineOccurrence(
                routineIDSnapshot: routine.id, titleSnapshot: routine.title, durationVariant: .normal,
                plannedMinutesSnapshot: 60, routine: routine, scheduledBlock: value, createdAt: t0
            ))
            return value.id
        }
    }

    private func makeRoutine(
        _ title: String, area: LifeArea, category: ActivityCategory? = nil, created: Date? = nil
    ) -> Routine {
        Routine(
            title: title, paceState: .maintenance, normalMinutes: 60, reducedMinutes: 30,
            minimumMinutes: 10, targetOccurrencesPerWeek: 3, lifeArea: area, activityCategory: category,
            createdAt: created ?? t0
        )
    }

    private func routineValues(
        _ title: String, area: LifeArea?, category: ActivityCategory?, minutes: Int = 60
    ) -> RoutineWriteValues {
        RoutineWriteValues(
            title: title, notes: nil, paceState: .maintenance, normalMinutes: minutes,
            reducedMinutes: 30, minimumMinutes: 10, targetOccurrencesPerWeek: 3,
            lifeAreaID: area?.id, activityCategoryID: category?.id
        )
    }

    private func projectValues(
        _ title: String,
        area: LifeArea,
        category: ActivityCategory? = nil,
        status: ProjectStatus = .active
    ) -> ProjectWriteValues {
        ProjectWriteValues(
            title: title, notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
            status: status, paceState: .frontline, lifeAreaID: area.id,
            activityCategoryID: category?.id
        )
    }

    /// The blocks that did not move are as they were, and the ones that did differ only in their
    /// 카테고리 and version.
    private func expectOnlyClassificationMoved(
        before: [UUID: Stored], after: [UUID: Stored], moved: [UUID],
        lifeAreaID: UUID?, categoryID: UUID?, at date: Date,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(Set(before.keys) == Set(after.keys), sourceLocation: sourceLocation)
        for (id, was) in before {
            guard let now = after[id] else { continue }
            #expect(now.frozen == was.frozen, "time, state, and links of \(id)", sourceLocation: sourceLocation)
            if moved.contains(id) {
                #expect(now.lifeAreaID == lifeAreaID, "카테고리 of \(id)", sourceLocation: sourceLocation)
                #expect(now.categoryID == categoryID, "세부 카테고리 of \(id)", sourceLocation: sourceLocation)
                #expect(now.updatedAt == date, "version of \(id)", sourceLocation: sourceLocation)
            } else {
                #expect(now == was, "a block that is not the item's: \(id)", sourceLocation: sourceLocation)
            }
        }
    }

    // MARK: 프로젝트

    @Test("a project's 카테고리 change moves every block of its steps, past and future, and no other block")
    func projectBlocksFollow() async throws {
        let world = try World(now: t0)
        let project = Project(title: "앨범", status: .active, paceState: .frontline, lifeArea: world.creative, createdAt: t0)
        let other = Project(title: "다른 프로젝트", status: .active, paceState: .maintenance, lifeArea: world.creative, createdAt: t0)
        let first = WorkItem(title: "작곡", estimatedMinutes: 60, project: project, createdAt: t0)
        let second = WorkItem(title: "녹음", sortOrder: 1, project: project, createdAt: t0)
        let foreign = WorkItem(title: "다른 단계", project: other, createdAt: t0)
        let task = WorkItem(title: "할 일", standaloneLifeArea: world.creative, createdAt: t0)
        let sibling = makeRoutine("연습", area: world.creative, category: world.composing)
        [project, other].forEach(world.context.insert)
        [first, second, foreign, task].forEach(world.context.insert)
        world.context.insert(sibling)
        let moved = addWorkBlocks(world, for: first, area: world.creative)
            + addWorkBlocks(world, for: second, area: world.creative)
        let others = addWorkBlocks(world, for: foreign, area: world.creative)
            + addWorkBlocks(world, for: task, area: world.creative)
            + addOccurrences(world, of: sibling)
        try world.context.save()
        #expect(moved.count == 8)
        #expect(others.count == 12)

        // An edit that leaves the 카테고리 alone leaves every block alone.
        let untouched = try stored(world.fresh)
        _ = try await world.owner.updateProject(
            id: project.id, values: projectValues("앨범 새 이름", area: world.creative), at: at(5)
        )
        #expect(try stored(world.fresh) == untouched)

        let before = try stored(world.fresh)
        let trust = try world.trustCount()
        let receipt = try await world.owner.updateProject(
            id: project.id, values: projectValues("앨범 새 이름", area: world.health), at: at(10)
        )

        #expect(receipt.updatedAt == at(10))
        let after = try stored(world.fresh)
        expectOnlyClassificationMoved(
            before: before, after: after, moved: moved,
            lifeAreaID: world.health.id, categoryID: nil, at: at(10)
        )
        // One Trust event says what the project moved from and to, and nothing about the blocks.
        #expect(try world.trustCount() == trust + 1)
        #expect(try await world.latestSourceFields() == ["projectLifeArea"])
        let storedProject = try #require(world.fresh.fetch(FetchDescriptor<Project>()).first { $0.id == project.id })
        #expect(storedProject.lifeArea?.id == world.health.id)
    }

    @Test("a project's slot blocks take its new name and 카테고리 with its steps' blocks, and a deleted task's block stays as before")
    func projectSlotBlocksFollow() async throws {
        let world = try World(now: t0)
        let project = Project(
            title: "앨범", status: .active, paceState: .frontline, lifeArea: world.creative,
            activityCategory: world.composing, createdAt: t0
        )
        let step = WorkItem(title: "작곡", estimatedMinutes: 60, project: project, createdAt: t0)
        world.context.insert(project)
        world.context.insert(step)
        let stepBlocks = addWorkBlocks(world, for: step, area: world.creative)
        let slots = addSlotBlocks(world, for: project, area: world.creative, category: world.composing)
        // The block of a task deleted since keeps the task's ID and name, and no task's list holds it.
        let orphan = block(
            "지운 단계", kind: .projectStepWork, start: t0.addingTimeInterval(4 * 86_400), area: world.creative,
            category: world.composing
        )
        world.context.insert(orphan)
        world.context.insert(ProjectWorkBlock(
            projectIDSnapshot: project.id, workItemIDSnapshot: UUID(), projectTitleSnapshot: project.title,
            workItemTitleSnapshot: "지운 단계", estimatedMinutesSnapshot: 60, workItem: nil, scheduledBlock: orphan,
            createdAt: t0
        ))
        try world.context.save()

        // A new name reaches the slot blocks and their details, and no other block.
        let before = try stored(world.fresh)
        _ = try await world.owner.updateProject(
            id: project.id, values: projectValues("새 앨범", area: world.creative, category: world.composing), at: at(5)
        )
        let renamed = world.fresh
        for id in slots {
            let value = try block(id, in: renamed)
            #expect(value.title == "새 앨범")
            #expect(value.projectWorkBlock?.projectTitleSnapshot == "새 앨범")
            #expect(value.updatedAt == at(5))
        }
        let after = try stored(renamed)
        for (id, was) in before where !slots.contains(id) {
            #expect(after[id] == was, "a block that is not a slot: \(id)")
        }
        #expect(try block(orphan.id, in: renamed).projectWorkBlock?.projectTitleSnapshot == "앨범")

        // A new 카테고리 moves the slot blocks with the steps' blocks, and not the deleted task's.
        let moving = try stored(world.fresh)
        _ = try await world.owner.updateProject(
            id: project.id, values: projectValues("새 앨범", area: world.health, category: world.walking), at: at(10)
        )
        expectOnlyClassificationMoved(
            before: moving, after: try stored(world.fresh), moved: stepBlocks + slots,
            lifeAreaID: world.health.id, categoryID: world.walking.id, at: at(10)
        )
    }

    @Test("a reassign-delete moves a project's slot blocks with it, as its impact says")
    func reassignDeleteMovesSlotBlocks() async throws {
        let world = try World(now: t0)
        let source = world.archived
        let project = Project(title: "옛 앨범", status: .active, paceState: .frontline, lifeArea: source, createdAt: t0)
        let step = WorkItem(title: "옛 단계", project: project, createdAt: t0)
        world.context.insert(project)
        world.context.insert(step)
        let owned = addWorkBlocks(world, for: step, area: source) + addSlotBlocks(world, for: project, area: source)
        try world.context.save()

        let impact = try await world.owner.lifeAreaDeletionImpact(lifeAreaID: source.id)
        #expect(Set(impact.scheduledBlockIDsToMove) == Set(owned))
        #expect(impact.scheduledBlockIDsToDetach.isEmpty)
        let receipt = try await world.owner.reassignDependentsAndDeleteLifeArea(
            sourceLifeAreaID: source.id,
            targetLifeAreaID: world.health.id,
            expectedImpactFingerprint: impact.fingerprint,
            at: at(10)
        )
        #expect(receipt.movedScheduledBlockCount == owned.count)
        #expect(receipt.detachedScheduledBlockCount == 0)
        let fresh = world.fresh
        for id in owned {
            let moved = try block(id, in: fresh)
            #expect(moved.lifeArea?.id == world.health.id, "the block follows its project")
            #expect(moved.updatedAt == at(10))
        }
    }

    @Test("an archived 카테고리 is refused for a project, and no block moves")
    func projectRefusesAnArchivedArea() async throws {
        let world = try World(now: t0)
        let project = Project(title: "앨범", status: .active, paceState: .frontline, lifeArea: world.creative, createdAt: t0)
        let step = WorkItem(title: "작곡", project: project, createdAt: t0)
        world.context.insert(project)
        world.context.insert(step)
        addWorkBlocks(world, for: step, area: world.creative)
        try world.context.save()

        let before = try stored(world.fresh)
        let trust = try world.trustCount()
        await #expect(throws: DomainValidationError.cannotAssignProjectToArchivedLifeArea) {
            _ = try await world.owner.updateProject(
                id: project.id, values: projectValues("앨범", area: world.archived), at: at(10)
            )
        }
        #expect(try stored(world.fresh) == before)
        #expect(try world.trustCount() == trust)
    }

    // MARK: 루틴

    @Test("a routine's 카테고리 and 세부 카테고리 changes move every block of its occurrences, and no other block")
    func routineBlocksFollow() async throws {
        let world = try World(now: t0)
        let routine = makeRoutine("연습", area: world.creative, category: world.composing)
        let sibling = makeRoutine("다른 연습", area: world.creative, category: world.composing)
        let step = WorkItem(title: "단계", project: Project(
            title: "프로젝트", status: .active, paceState: .frontline, lifeArea: world.creative, createdAt: t0
        ), createdAt: t0)
        world.context.insert(routine)
        world.context.insert(sibling)
        world.context.insert(step.project!)
        world.context.insert(step)
        let moved = addOccurrences(world, of: routine)
        addOccurrences(world, of: sibling)
        addWorkBlocks(world, for: step, area: world.creative)
        try world.context.save()
        #expect(moved.count == 4)

        // The 세부 카테고리 alone: the 카테고리 stays, and the blocks take the new 세부 카테고리.
        var before = try stored(world.fresh)
        var trust = try world.trustCount()
        _ = try await world.owner.updateRoutine(
            id: routine.id, values: routineValues("연습", area: world.creative, category: world.recording),
            at: at(10)
        )
        expectOnlyClassificationMoved(
            before: before, after: try stored(world.fresh), moved: moved,
            lifeAreaID: world.creative.id, categoryID: world.recording.id, at: at(10)
        )
        #expect(try world.trustCount() == trust + 1)
        #expect(try await world.latestSourceFields() == ["routineActivityCategory"])

        // The 카테고리 and the 세부 카테고리 together.
        before = try stored(world.fresh)
        trust = try world.trustCount()
        _ = try await world.owner.updateRoutine(
            id: routine.id, values: routineValues("연습", area: world.health, category: world.walking),
            at: at(20)
        )
        expectOnlyClassificationMoved(
            before: before, after: try stored(world.fresh), moved: moved,
            lifeAreaID: world.health.id, categoryID: world.walking.id, at: at(20)
        )
        #expect(try world.trustCount() == trust + 1)
        #expect(try await world.latestSourceFields() == ["routineLifeArea", "routineActivityCategory"])

        // Dropping the 세부 카테고리 clears it on the blocks too.
        before = try stored(world.fresh)
        _ = try await world.owner.updateRoutine(
            id: routine.id, values: routineValues("연습", area: world.health, category: nil), at: at(30)
        )
        expectOnlyClassificationMoved(
            before: before, after: try stored(world.fresh), moved: moved,
            lifeAreaID: world.health.id, categoryID: nil, at: at(30)
        )

        // An edit that leaves both and the name alone leaves every block alone. A new name reaches the
        // blocks since 2026-11-27 (`ScheduleBlockRenameTests`).
        before = try stored(world.fresh)
        _ = try await world.owner.updateRoutine(
            id: routine.id, values: routineValues("연습", area: world.health, category: nil, minutes: 45),
            at: at(40)
        )
        #expect(try stored(world.fresh) == before)
    }

    @Test("an archived 카테고리, or a 세부 카테고리 of another one, is refused for a routine, and no block moves")
    func routineRefusesAnInvalidCategory() async throws {
        let world = try World(now: t0)
        let routine = makeRoutine("연습", area: world.creative, category: world.composing)
        world.context.insert(routine)
        addOccurrences(world, of: routine)
        try world.context.save()

        let before = try stored(world.fresh)
        let trust = try world.trustCount()
        await #expect(throws: DomainValidationError.cannotAssignRoutineToArchivedLifeArea) {
            _ = try await world.owner.updateRoutine(
                id: routine.id, values: routineValues("연습", area: world.archived, category: nil), at: at(10)
            )
        }
        // 작곡 belongs to 창작, so it cannot go with 건강.
        await #expect(throws: DomainValidationError.routineCategoryLifeAreaMismatch) {
            _ = try await world.owner.updateRoutine(
                id: routine.id, values: routineValues("연습", area: world.health, category: world.composing),
                at: at(11)
            )
        }
        #expect(try stored(world.fresh) == before)
        #expect(try world.trustCount() == trust)
    }

    // MARK: 할 일

    @Test("a task's 카테고리 change is versioned, goes to the end of the new 카테고리, and moves every block of the task")
    func taskBlocksFollow() async throws {
        let world = try World(now: t0)
        // Everything goes into one context, so that no later write of it can rewrite what the
        // authority wrote.
        let first = WorkItem(title: "가", sortOrder: 0, standaloneLifeArea: world.creative, createdAt: t0)
        let middle = WorkItem(title: "나", sortOrder: 1, standaloneLifeArea: world.creative, createdAt: t0)
        let last = WorkItem(title: "다", sortOrder: 2, standaloneLifeArea: world.creative, createdAt: t0)
        let resident = WorkItem(title: "건강 할 일", sortOrder: 0, standaloneLifeArea: world.health, createdAt: t0)
        [first, middle, last, resident].forEach(world.context.insert)
        let moved = addWorkBlocks(world, for: middle, area: world.creative)
        addWorkBlocks(world, for: first, area: world.creative)
        addWorkBlocks(world, for: resident, area: world.health)
        try world.context.save()

        let before = try stored(world.fresh)
        let trust = try world.trustCount()
        let creativeBefore = try #require(world.fresh.fetch(FetchDescriptor<LifeArea>()).first { $0.id == world.creative.id })
        #expect(creativeBefore.updatedAt == t0)

        let receipt = try await world.owner.setWorkItemLifeArea(
            id: middle.id, expectedUpdatedAt: t0, lifeAreaID: world.health.id, at: at(10)
        )

        #expect(receipt.id == middle.id)
        #expect(receipt.updatedAt == at(10))
        let fresh = world.fresh
        let tasks = try fresh.fetch(FetchDescriptor<WorkItem>())
        let storedMiddle = try #require(tasks.first { $0.id == middle.id })
        #expect(storedMiddle.standaloneLifeArea?.id == world.health.id)
        #expect(storedMiddle.project == nil)
        #expect(storedMiddle.updatedAt == at(10))
        // It goes after the task that was already in 건강, and the ones it left close the gap.
        #expect(storedMiddle.sortOrder == 1)
        #expect(try #require(tasks.first { $0.id == resident.id }).sortOrder == 0)
        #expect(try #require(tasks.first { $0.id == first.id }).sortOrder == 0)
        #expect(try #require(tasks.first { $0.id == last.id }).sortOrder == 1)
        // The two 카테고리 are the ones whose version moves.
        let areas = try fresh.fetch(FetchDescriptor<LifeArea>())
        #expect(try #require(areas.first { $0.id == world.creative.id }).updatedAt == at(10))
        #expect(try #require(areas.first { $0.id == world.health.id }).updatedAt == at(10))

        expectOnlyClassificationMoved(
            before: before, after: try stored(world.fresh), moved: moved,
            lifeAreaID: world.health.id, categoryID: nil, at: at(10)
        )
        // One Trust event, which says the task moved and its order changed.
        #expect(try world.trustCount() == trust + 1)
        #expect(try await world.latestSourceFields() == ["workItemStandaloneLifeArea", "workItemSortOrder"])

        // The version it returned is the one the next change is checked against.
        _ = try await world.owner.setWorkItemLifeArea(
            id: middle.id, expectedUpdatedAt: receipt.updatedAt, lifeAreaID: world.creative.id, at: at(20)
        )
        let back = try #require(world.fresh.fetch(FetchDescriptor<WorkItem>()).first { $0.id == middle.id })
        #expect(back.standaloneLifeArea?.id == world.creative.id)
        #expect(back.sortOrder == 2)
    }

    @Test("a task is not moved by a stale version, an archived or unknown 카테고리, or a step, and nothing is written")
    func taskRefusals() async throws {
        let world = try World(now: t0)
        let project = Project(title: "프로젝트", status: .active, paceState: .frontline, lifeArea: world.creative, createdAt: t0)
        let step = WorkItem(title: "단계", project: project, createdAt: t0)
        let task = WorkItem(title: "할 일", standaloneLifeArea: world.creative, createdAt: t0)
        world.context.insert(project)
        world.context.insert(step)
        world.context.insert(task)
        addWorkBlocks(world, for: task, area: world.creative)
        addWorkBlocks(world, for: step, area: world.creative)
        try world.context.save()
        // Someone else changed the task after it was read, so the version in hand is old.
        let created = (id: task.id, updatedAt: t0)
        let current = try await world.owner.setWorkItemStatus(
            id: created.id, expectedUpdatedAt: created.updatedAt, status: .inProgress, at: at(1)
        )

        let before = try stored(world.fresh)
        let trust = try world.trustCount()
        let areaVersion = try #require(world.fresh.fetch(FetchDescriptor<LifeArea>()).first { $0.id == world.creative.id }).updatedAt

        await #expect(throws: DomainValidationError.staleWorkItem(created.id)) {
            _ = try await world.owner.setWorkItemLifeArea(
                id: created.id, expectedUpdatedAt: created.updatedAt, lifeAreaID: world.health.id, at: at(10)
            )
        }
        await #expect(throws: DomainValidationError.cannotAssignWorkItemToArchivedLifeArea) {
            _ = try await world.owner.setWorkItemLifeArea(
                id: created.id, expectedUpdatedAt: current.updatedAt, lifeAreaID: world.archived.id, at: at(10)
            )
        }
        await #expect(throws: DomainValidationError.workItemLifeAreaRequired) {
            _ = try await world.owner.setWorkItemLifeArea(
                id: created.id, expectedUpdatedAt: current.updatedAt, lifeAreaID: UUID(), at: at(10)
            )
        }
        // A step has the 카테고리 of its project, so it has none of its own to change.
        await #expect(throws: WorkItemDomainError.invalidOwnership) {
            _ = try await world.owner.setWorkItemLifeArea(
                id: step.id, expectedUpdatedAt: step.updatedAt, lifeAreaID: world.health.id, at: at(10)
            )
        }
        let unknown = UUID()
        await #expect(throws: DomainValidationError.workItemNotFound(unknown)) {
            _ = try await world.owner.setWorkItemLifeArea(
                id: unknown, expectedUpdatedAt: t0, lifeAreaID: world.health.id, at: at(10)
            )
        }

        #expect(try stored(world.fresh) == before)
        #expect(try world.trustCount() == trust)
        let fresh = world.fresh
        let storedTask = try #require(fresh.fetch(FetchDescriptor<WorkItem>()).first { $0.id == created.id })
        #expect(storedTask.standaloneLifeArea?.id == world.creative.id)
        #expect(storedTask.updatedAt == current.updatedAt)
        #expect(try #require(fresh.fetch(FetchDescriptor<LifeArea>()).first { $0.id == world.creative.id }).updatedAt == areaVersion)
    }

    @Test("the same 카테고리 is no change: no version, no Trust event, and no block moves")
    func theSameCategoryIsNoChange() async throws {
        let world = try World(now: t0)
        let task = WorkItem(title: "할 일", standaloneLifeArea: world.creative, createdAt: t0)
        world.context.insert(task)
        addWorkBlocks(world, for: task, area: world.creative)
        try world.context.save()

        let before = try stored(world.fresh)
        let trust = try world.trustCount()
        let receipt = try await world.owner.setWorkItemLifeArea(
            id: task.id, expectedUpdatedAt: t0, lifeAreaID: world.creative.id, at: at(10)
        )
        #expect(receipt.updatedAt == t0)
        #expect(try stored(world.fresh) == before)
        #expect(try world.trustCount() == trust)
    }

    // MARK: all or nothing

    @Test("when the save fails, the item and its blocks are as they were")
    func aFailedSaveMovesNothing() async throws {
        let world = try World(now: t0)
        let project = Project(title: "앨범", status: .active, paceState: .frontline, lifeArea: world.creative, createdAt: t0)
        let step = WorkItem(title: "작곡", project: project, createdAt: t0)
        let routine = makeRoutine("연습", area: world.creative, category: world.composing)
        let task = WorkItem(title: "할 일", standaloneLifeArea: world.creative, createdAt: t0)
        world.context.insert(project)
        world.context.insert(step)
        world.context.insert(routine)
        world.context.insert(task)
        addWorkBlocks(world, for: step, area: world.creative)
        addOccurrences(world, of: routine)
        addWorkBlocks(world, for: task, area: world.creative)
        try world.context.save()
        let created = (id: task.id, updatedAt: t0)

        let before = try stored(world.fresh)
        let trust = try world.trustCount()
        let failing = ScheduleStoreActor(
            modelContainer: world.persistence.container, beforeSave: { throw InjectedFailure() }
        )

        await #expect(throws: InjectedFailure.self) {
            _ = try await failing.updateProject(
                id: project.id, values: projectValues("앨범", area: world.health), at: at(10)
            )
        }
        await #expect(throws: InjectedFailure.self) {
            _ = try await failing.updateRoutine(
                id: routine.id, values: routineValues("연습", area: world.health, category: world.walking),
                at: at(10)
            )
        }
        await #expect(throws: InjectedFailure.self) {
            _ = try await failing.setWorkItemLifeArea(
                id: created.id, expectedUpdatedAt: created.updatedAt, lifeAreaID: world.health.id, at: at(10)
            )
        }

        #expect(try stored(world.fresh) == before)
        #expect(try world.trustCount() == trust)
        let fresh = world.fresh
        #expect(try #require(fresh.fetch(FetchDescriptor<Project>()).first).lifeArea?.id == world.creative.id)
        #expect(try #require(fresh.fetch(FetchDescriptor<Routine>()).first).lifeArea?.id == world.creative.id)
        #expect(try #require(fresh.fetch(FetchDescriptor<WorkItem>()).first { $0.id == created.id })
            .standaloneLifeArea?.id == world.creative.id)
    }

    // MARK: the plan and Reflect

    @Test("a change of 카테고리 moves the planning revision, so an open Proposal goes stale")
    func theRevisionMoves() async throws {
        let world = try World(now: t0)
        let project = Project(title: "앨범", status: .active, paceState: .frontline, lifeArea: world.creative, createdAt: t0)
        let step = WorkItem(title: "작곡", estimatedMinutes: 60, project: project, createdAt: t0)
        let routine = makeRoutine("연습", area: world.creative, category: world.composing)
        let task = WorkItem(title: "할 일", estimatedMinutes: 30, standaloneLifeArea: world.creative, createdAt: t0)
        world.context.insert(project)
        world.context.insert(step)
        world.context.insert(routine)
        world.context.insert(task)
        addWorkBlocks(world, for: step, area: world.creative)
        addOccurrences(world, of: routine)
        addWorkBlocks(world, for: task, area: world.creative)
        try world.context.save()

        let service = PlanningSnapshotService(
            sourceReader: world.owner, calendar: ReflectRealityFixture.calendar
        )
        let horizon = DateInterval(start: t0, end: t0.addingTimeInterval(7 * 86_400))
        func revision() async throws -> PlanningRevision {
            try await service.makeSnapshot(now: at(5), horizon: horizon, intentEvidence: []).revision
        }

        var last = try await revision()
        _ = try await world.owner.updateProject(
            id: project.id, values: projectValues("앨범", area: world.health), at: at(10)
        )
        var next = try await revision()
        #expect(next != last, "project")
        last = next
        _ = try await world.owner.updateRoutine(
            id: routine.id, values: routineValues("연습", area: world.creative, category: world.recording),
            at: at(20)
        )
        next = try await revision()
        #expect(next != last, "routine 세부 카테고리")
        last = next
        _ = try await world.owner.setWorkItemLifeArea(
            id: task.id, expectedUpdatedAt: t0, lifeAreaID: world.health.id, at: at(30)
        )
        next = try await revision()
        #expect(next != last, "task")
    }

    @Test("Reflect counts the time of earlier weeks under the new 카테고리 once an item moves")
    func reflectCountsEarlierWeeksUnderTheNewCategory() async throws {
        let calendar = ReflectRealityFixture.calendar
        let created = ReflectRealityFixture.date(day: 1)
        let world = try World(now: created)
        let lastWeek = ReflectRealityFixture.date(day: 11, hour: 10)

        let project = Project(title: "앨범", status: .active, paceState: .frontline, lifeArea: world.creative, createdAt: created)
        let step = WorkItem(title: "작곡", estimatedMinutes: 60, project: project, createdAt: created)
        let routine = makeRoutine("연습", area: world.creative, category: world.composing, created: created)
        let stay = makeRoutine("남는 연습", area: world.creative, category: world.recording, created: created)
        world.context.insert(project)
        world.context.insert(step)
        world.context.insert(routine)
        world.context.insert(stay)
        let task = WorkItem(title: "할 일", estimatedMinutes: 60, standaloneLifeArea: world.creative, createdAt: created)
        world.context.insert(task)

        // One planned hour of each in the last completed week, 08-10 through 08-16.
        let stepBlock = block(
            "작곡", kind: .projectStepWork, start: lastWeek, area: world.creative, created: created
        )
        let taskBlock = block(
            "할 일", kind: .projectStepWork, start: lastWeek.addingTimeInterval(86_400),
            area: world.creative, created: created
        )
        let routineBlock = block(
            "연습", kind: .routineOccurrence, start: lastWeek.addingTimeInterval(2 * 86_400),
            area: world.creative, category: world.composing, created: created
        )
        let stayBlock = block(
            "남는 연습", kind: .routineOccurrence, start: lastWeek.addingTimeInterval(3 * 86_400),
            area: world.creative, category: world.recording, created: created
        )
        [stepBlock, taskBlock, routineBlock, stayBlock].forEach(world.context.insert)
        for (value, item) in [(stepBlock, step), (taskBlock, task)] {
            world.context.insert(ProjectWorkBlock(
                projectIDSnapshot: item.project?.id, workItemIDSnapshot: item.id,
                projectTitleSnapshot: item.project?.title, workItemTitleSnapshot: item.title,
                estimatedMinutesSnapshot: 60, workItem: item, scheduledBlock: value, createdAt: created
            ))
        }
        for (value, source) in [(routineBlock, routine), (stayBlock, stay)] {
            world.context.insert(RoutineOccurrence(
                routineIDSnapshot: source.id, titleSnapshot: source.title, durationVariant: .normal,
                plannedMinutesSnapshot: 60, routine: source, scheduledBlock: value, createdAt: created
            ))
        }
        try world.context.save()

        func minutes() async throws -> [String: Int] {
            let review = try await Phase7FReviewService(reader: world.owner, calendar: calendar)
                .makeReview(selection: .lastCompletedWeek, asOf: ReflectRealityFixture.asOf)
            return Dictionary(uniqueKeysWithValues: review.areaTime.entries.map { ($0.area.name, $0.plannedMinutes) })
        }
        let before = try await minutes()
        #expect(before["창작"] == 240)
        #expect(before["건강"] == 0)

        let changedAt = ReflectRealityFixture.date(day: 18)
        _ = try await world.owner.updateProject(
            id: project.id, values: projectValues("앨범", area: world.health), at: changedAt
        )
        _ = try await world.owner.updateRoutine(
            id: routine.id, values: routineValues("연습", area: world.health, category: world.walking),
            at: changedAt
        )
        _ = try await world.owner.setWorkItemLifeArea(
            id: task.id, expectedUpdatedAt: created, lifeAreaID: world.health.id, at: changedAt
        )

        // The three that moved bring their earlier hours with them. The routine that did not stays.
        let after = try await minutes()
        #expect(after["건강"] == 180)
        #expect(after["창작"] == 60)
    }

    // MARK: 세부 카테고리 of projects and tasks

    private func block(_ id: UUID, in context: ModelContext) throws -> ScheduledBlock {
        try #require(context.fetch(FetchDescriptor<ScheduledBlock>()).first { $0.id == id })
    }

    @Test("a project takes a 세부 카테고리 of its own 카테고리, active when chosen, or none")
    func projectSubcategoryRules() async throws {
        let world = try World(now: t0)
        let receipt = try await world.owner.createProject(
            values: projectValues("앨범", area: world.creative, category: world.composing), at: at(1)
        )
        let created = try #require(world.fresh.fetch(FetchDescriptor<Project>()).first { $0.id == receipt.id })
        #expect(created.activityCategory?.id == world.composing.id)
        #expect(try await world.latestSourceFields().contains("projectActivityCategory"))

        let retired = ActivityCategory(name: "옛 세부", sortOrder: 2, lifeArea: world.creative, createdAt: t0, archivedAt: t0)
        world.context.insert(retired)
        try world.context.save()
        let projects = try world.fresh.fetchCount(FetchDescriptor<Project>())
        let trust = try world.trustCount()
        await #expect(throws: DomainValidationError.cannotAssignArchivedActivityCategory) {
            _ = try await world.owner.createProject(
                values: projectValues("가", area: world.creative, category: retired), at: at(2)
            )
        }
        await #expect(throws: DomainValidationError.activityCategoryLifeAreaMismatch) {
            _ = try await world.owner.createProject(
                values: projectValues("나", area: world.creative, category: world.walking), at: at(2)
            )
        }
        await #expect(throws: DomainValidationError.activityCategoryNotFound) {
            _ = try await world.owner.createProject(
                values: ProjectWriteValues(
                    title: "다", notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
                    status: .active, paceState: .frontline, lifeAreaID: world.creative.id,
                    activityCategoryID: UUID()
                ),
                at: at(2)
            )
        }
        #expect(try world.fresh.fetchCount(FetchDescriptor<Project>()) == projects)
        #expect(try world.trustCount() == trust)
    }

    @Test("a project's 세부 카테고리 change moves every block of its steps, and a 카테고리 change takes the new one")
    func projectSubcategoryBlocksFollow() async throws {
        let world = try World(now: t0)
        let project = Project(title: "앨범", status: .active, paceState: .frontline, lifeArea: world.creative, createdAt: t0)
        let first = WorkItem(title: "작곡", estimatedMinutes: 60, project: project, createdAt: t0)
        let second = WorkItem(title: "녹음", sortOrder: 1, project: project, createdAt: t0)
        let task = WorkItem(title: "할 일", standaloneLifeArea: world.creative, createdAt: t0)
        world.context.insert(project)
        [first, second, task].forEach(world.context.insert)
        let moved = addWorkBlocks(world, for: first, area: world.creative)
            + addWorkBlocks(world, for: second, area: world.creative)
        addWorkBlocks(world, for: task, area: world.creative)
        try world.context.save()

        var before = try stored(world.fresh)
        var trust = try world.trustCount()
        _ = try await world.owner.updateProject(
            id: project.id, values: projectValues("앨범", area: world.creative, category: world.composing), at: at(10)
        )
        expectOnlyClassificationMoved(
            before: before, after: try stored(world.fresh), moved: moved,
            lifeAreaID: world.creative.id, categoryID: world.composing.id, at: at(10)
        )
        #expect(try world.trustCount() == trust + 1)
        #expect(try await world.latestSourceFields() == ["projectActivityCategory"])

        // A 카테고리 and a 세부 카테고리 of it, chosen together, move together in one save.
        before = try stored(world.fresh)
        trust = try world.trustCount()
        _ = try await world.owner.updateProject(
            id: project.id, values: projectValues("앨범", area: world.health, category: world.walking), at: at(20)
        )
        expectOnlyClassificationMoved(
            before: before, after: try stored(world.fresh), moved: moved,
            lifeAreaID: world.health.id, categoryID: world.walking.id, at: at(20)
        )
        #expect(try world.trustCount() == trust + 1)
        #expect(try await world.latestSourceFields() == ["projectActivityCategory", "projectLifeArea"])

        // Another 카테고리 with the old 세부 카테고리 is refused, and nothing moves.
        before = try stored(world.fresh)
        await #expect(throws: DomainValidationError.activityCategoryLifeAreaMismatch) {
            _ = try await world.owner.updateProject(
                id: project.id, values: projectValues("앨범", area: world.creative, category: world.walking), at: at(30)
            )
        }
        #expect(try stored(world.fresh) == before)

        // 없음 clears it on the project and on every block, and each block still reads.
        _ = try await world.owner.updateProject(
            id: project.id, values: projectValues("앨범", area: world.health), at: at(40)
        )
        expectOnlyClassificationMoved(
            before: before, after: try stored(world.fresh), moved: moved,
            lifeAreaID: world.health.id, categoryID: nil, at: at(40)
        )
        for id in moved { _ = try await world.owner.fetchBlock(id: id) }
    }

    @Test("an archived 세부 카테고리 a project already has stays when the project is edited again")
    func anArchivedSubcategoryIsKeptOnEdit() async throws {
        let world = try World(now: t0)
        let receipt = try await world.owner.createProject(
            values: projectValues("앨범", area: world.creative, category: world.composing), at: at(1)
        )
        // A finished project does not hold the 세부 카테고리 back from being archived.
        _ = try await world.owner.updateProject(
            id: receipt.id,
            values: projectValues("앨범", area: world.creative, category: world.composing, status: .completed),
            at: at(2)
        )
        let service = LifeStructureService(context: world.context, operationalGate: world.persistence.operationalGate)
        try service.archiveActivityCategory(world.composing, at: at(3))

        // A new actor, so the edit reads the 세부 카테고리 as archived.
        let owner = ScheduleStoreActor(modelContainer: world.persistence.container)
        _ = try await owner.updateProject(
            id: receipt.id,
            values: projectValues("앨범 다시", area: world.creative, category: world.composing, status: .active),
            at: at(4)
        )
        let project = try #require(world.fresh.fetch(FetchDescriptor<Project>()).first { $0.id == receipt.id })
        #expect(project.title == "앨범 다시")
        #expect(project.activityCategory?.id == world.composing.id)
        #expect(project.activityCategory?.archivedAt != nil)
    }

    @Test("a task's 세부 카테고리 change is versioned, moves every block of the task, and 없음 clears it")
    func taskSubcategoryBlocksFollow() async throws {
        let world = try World(now: t0)
        let task = WorkItem(title: "가사", standaloneLifeArea: world.creative, createdAt: t0)
        let other = WorkItem(title: "다른 할 일", sortOrder: 1, standaloneLifeArea: world.creative, createdAt: t0)
        [task, other].forEach(world.context.insert)
        let moved = addWorkBlocks(world, for: task, area: world.creative)
        addWorkBlocks(world, for: other, area: world.creative)
        let logged = ExecutionRecord(
            executionState: .completed, source: .manualDuration, scheduledBlockIDSnapshot: moved[0],
            titleSnapshot: "가사", originKind: .projectStepWork,
            lifeAreaIDSnapshot: world.creative.id, scheduledBlock: try block(moved[0], in: world.context),
            createdAt: t0
        )
        world.context.insert(logged)
        try world.context.save()

        var before = try stored(world.fresh)
        var trust = try world.trustCount()
        let receipt = try await world.owner.setWorkItemActivityCategory(
            id: task.id, expectedUpdatedAt: t0, activityCategoryID: world.composing.id, at: at(10)
        )
        #expect(receipt.updatedAt == at(10))
        expectOnlyClassificationMoved(
            before: before, after: try stored(world.fresh), moved: moved,
            lifeAreaID: world.creative.id, categoryID: world.composing.id, at: at(10)
        )
        #expect(try world.trustCount() == trust + 1)
        #expect(try await world.latestSourceFields() == ["workItemStandaloneActivityCategory"])
        // What was recorded keeps the 세부 카테고리 it was logged with.
        let record = try #require(world.fresh.fetch(FetchDescriptor<ExecutionRecord>()).first)
        #expect(record.categoryIDSnapshot == nil)

        // The same 세부 카테고리 again is no change.
        before = try stored(world.fresh)
        trust = try world.trustCount()
        let same = try await world.owner.setWorkItemActivityCategory(
            id: task.id, expectedUpdatedAt: receipt.updatedAt, activityCategoryID: world.composing.id, at: at(20)
        )
        #expect(same.updatedAt == at(10))
        #expect(try stored(world.fresh) == before)
        #expect(try world.trustCount() == trust)

        _ = try await world.owner.setWorkItemActivityCategory(
            id: task.id, expectedUpdatedAt: receipt.updatedAt, activityCategoryID: nil, at: at(30)
        )
        expectOnlyClassificationMoved(
            before: before, after: try stored(world.fresh), moved: moved,
            lifeAreaID: world.creative.id, categoryID: nil, at: at(30)
        )
    }

    @Test("a task's 세부 카테고리 is refused for a stale version, a step, or one archived, elsewhere, or unknown")
    func taskSubcategoryRefusals() async throws {
        let world = try World(now: t0)
        let project = Project(title: "프로젝트", status: .active, paceState: .frontline, lifeArea: world.creative, createdAt: t0)
        let step = WorkItem(title: "단계", project: project, createdAt: t0)
        let task = WorkItem(title: "할 일", standaloneLifeArea: world.creative, createdAt: t0)
        let retired = ActivityCategory(name: "옛 세부", sortOrder: 2, lifeArea: world.creative, createdAt: t0, archivedAt: t0)
        world.context.insert(project)
        [step, task].forEach(world.context.insert)
        world.context.insert(retired)
        addWorkBlocks(world, for: task, area: world.creative)
        try world.context.save()
        let before = try stored(world.fresh)
        let trust = try world.trustCount()

        await #expect(throws: DomainValidationError.staleWorkItem(task.id)) {
            _ = try await world.owner.setWorkItemActivityCategory(
                id: task.id, expectedUpdatedAt: at(99), activityCategoryID: world.composing.id, at: at(10)
            )
        }
        await #expect(throws: WorkItemDomainError.invalidOwnership) {
            _ = try await world.owner.setWorkItemActivityCategory(
                id: step.id, expectedUpdatedAt: t0, activityCategoryID: world.composing.id, at: at(10)
            )
        }
        await #expect(throws: DomainValidationError.cannotAssignArchivedActivityCategory) {
            _ = try await world.owner.setWorkItemActivityCategory(
                id: task.id, expectedUpdatedAt: t0, activityCategoryID: retired.id, at: at(10)
            )
        }
        await #expect(throws: DomainValidationError.activityCategoryLifeAreaMismatch) {
            _ = try await world.owner.setWorkItemActivityCategory(
                id: task.id, expectedUpdatedAt: t0, activityCategoryID: world.walking.id, at: at(10)
            )
        }
        await #expect(throws: DomainValidationError.activityCategoryNotFound) {
            _ = try await world.owner.setWorkItemActivityCategory(
                id: task.id, expectedUpdatedAt: t0, activityCategoryID: UUID(), at: at(10)
            )
        }
        // A step is not created with one either: it uses its project's.
        await #expect(throws: WorkItemDomainError.invalidActivityCategory) {
            _ = try await world.owner.createWorkItem(
                values: WorkItemWriteValues(
                    title: "새 단계", notes: nil, status: .notStarted, estimatedMinutes: nil,
                    isCritical: false, deadline: .none, placement: .project(projectID: project.id)
                ),
                standaloneActivityCategoryID: world.composing.id,
                at: at(10)
            )
        }
        #expect(try stored(world.fresh) == before)
        #expect(try world.trustCount() == trust)
        #expect(try world.fresh.fetchCount(FetchDescriptor<WorkItem>()) == 2)
    }

    @Test("a task's 카테고리 change clears its 세부 카테고리, on the task and on every block, in one save")
    func aCategoryChangeClearsTheSubcategory() async throws {
        let world = try World(now: t0)
        let task = WorkItem(title: "가사", standaloneLifeArea: world.creative, createdAt: t0)
        world.context.insert(task)
        let moved = addWorkBlocks(world, for: task, area: world.creative)
        try world.context.save()
        let given = try await world.owner.setWorkItemActivityCategory(
            id: task.id, expectedUpdatedAt: t0, activityCategoryID: world.composing.id, at: at(10)
        )
        let before = try stored(world.fresh)
        let trust = try world.trustCount()

        _ = try await world.owner.setWorkItemLifeArea(
            id: task.id, expectedUpdatedAt: given.updatedAt, lifeAreaID: world.health.id, at: at(20)
        )

        let stored = try #require(world.fresh.fetch(FetchDescriptor<WorkItem>()).first { $0.id == task.id })
        #expect(stored.standaloneLifeArea?.id == world.health.id)
        #expect(stored.standaloneActivityCategory == nil)
        expectOnlyClassificationMoved(
            before: before, after: try self.stored(world.fresh), moved: moved,
            lifeAreaID: world.health.id, categoryID: nil, at: at(20)
        )
        #expect(try world.trustCount() == trust + 1)
        let fields = try await world.latestSourceFields()
        #expect(fields.contains("workItemStandaloneLifeArea"))
        #expect(fields.contains("workItemStandaloneActivityCategory"))
        // Both fields moved together, so every block still reads.
        for id in moved { _ = try await world.owner.fetchBlock(id: id) }
    }

    @Test("a new block of a step or task carries the 세부 카테고리, and a change of it moves the revision")
    func newBlocksCarryTheSubcategory() async throws {
        let world = try World(now: t0)
        let projectReceipt = try await world.owner.createProject(
            values: projectValues("앨범", area: world.creative, category: world.composing), at: at(1)
        )
        let step = try await world.owner.createWorkItem(
            values: WorkItemWriteValues(
                title: "작곡", notes: nil, status: .notStarted, estimatedMinutes: 30,
                isCritical: false, deadline: .none, placement: .project(projectID: projectReceipt.id)
            ),
            at: at(2)
        )
        let block = try await world.owner.createProjectWorkBlock(
            ScheduleTestSupport.projectDraft(stepID: step.id, start: t0.addingTimeInterval(86_400)),
            at: at(3)
        )
        #expect(block.activityCategoryID == world.composing.id)
        #expect(try self.block(block.id, in: world.fresh).activityCategory?.id == world.composing.id)

        let service = PlanningSnapshotService(sourceReader: world.owner, calendar: ReflectRealityFixture.calendar)
        let horizon = DateInterval(start: t0, end: t0.addingTimeInterval(7 * 86_400))
        let before = try await service.makeSnapshot(now: at(5), horizon: horizon, intentEvidence: []).revision
        _ = try await world.owner.updateProject(
            id: projectReceipt.id, values: projectValues("앨범", area: world.creative, category: world.recording), at: at(10)
        )
        let after = try await service.makeSnapshot(now: at(5), horizon: horizon, intentEvidence: []).revision
        #expect(after != before)
        #expect(try self.block(block.id, in: world.fresh).activityCategory?.id == world.recording.id)
    }

    @Test("a 세부 카테고리 used by an unfinished project or task is not archived or moved, and deleting one keeps every item and block")
    func subcategoryArchiveMoveAndDelete() async throws {
        let world = try World(now: t0)
        let project = Project(
            title: "앨범", status: .active, paceState: .frontline, lifeArea: world.creative,
            activityCategory: world.composing, createdAt: t0
        )
        let step = WorkItem(title: "작곡", project: project, createdAt: t0)
        let task = WorkItem(
            title: "가사", standaloneLifeArea: world.creative, standaloneActivityCategory: world.composing,
            createdAt: t0
        )
        world.context.insert(project)
        [step, task].forEach(world.context.insert)
        let blocks = addWorkBlocks(world, for: step, area: world.creative)
            + addWorkBlocks(world, for: task, area: world.creative)
        for id in blocks { try block(id, in: world.context).activityCategory = world.composing }
        try world.context.save()
        let service = LifeStructureService(context: world.context, operationalGate: world.persistence.operationalGate)

        #expect(throws: DomainValidationError.activityCategoryInUse(activeProjects: 1, activeTasks: 1, activeRoutines: 0)) {
            try service.archiveActivityCategory(world.composing, at: at(10))
        }
        #expect(throws: DomainValidationError.activityCategoryMoveWouldInvalidateItems(projects: 1, tasks: 1, routines: 0)) {
            try service.updateActivityCategory(world.composing, name: "작곡", lifeArea: world.health, at: at(10))
        }
        #expect(try #require(world.fresh.fetch(FetchDescriptor<ActivityCategory>()).first { $0.id == world.composing.id }).archivedAt == nil)

        // Finished, they no longer hold it back.
        _ = try await world.owner.updateProject(
            id: project.id,
            values: projectValues("앨범", area: world.creative, category: world.composing, status: .completed),
            at: at(20)
        )
        _ = try await world.owner.setWorkItemStatus(
            id: task.id, expectedUpdatedAt: t0, status: .completed, at: at(20)
        )
        try service.archiveActivityCategory(world.composing, at: at(30))

        let counts = (
            projects: try world.fresh.fetchCount(FetchDescriptor<Project>()),
            items: try world.fresh.fetchCount(FetchDescriptor<WorkItem>()),
            blocks: try world.fresh.fetchCount(FetchDescriptor<ScheduledBlock>())
        )
        try service.permanentlyDeleteActivityCategory(world.composing)

        let fresh = world.fresh
        #expect(try fresh.fetchCount(FetchDescriptor<Project>()) == counts.projects)
        #expect(try fresh.fetchCount(FetchDescriptor<WorkItem>()) == counts.items)
        #expect(try fresh.fetchCount(FetchDescriptor<ScheduledBlock>()) == counts.blocks)
        #expect(try #require(fresh.fetch(FetchDescriptor<Project>()).first { $0.id == project.id }).activityCategory == nil)
        #expect(try #require(fresh.fetch(FetchDescriptor<WorkItem>()).first { $0.id == task.id }).standaloneActivityCategory == nil)
        for id in blocks {
            #expect(try self.block(id, in: fresh).activityCategory == nil)
            #expect(try self.block(id, in: fresh).lifeArea?.id == world.creative.id)
        }
    }

    @Test("deleting a 카테고리 into another one moves its items' blocks along and clears a 세부 카테고리 of the deleted one")
    func reassignDeleteMovesBlocksAndClearsSubcategories() async throws {
        let world = try World(now: t0)
        let source = world.archived
        let retired = ActivityCategory(name: "옛 세부", lifeArea: source, createdAt: t0)
        let project = Project(title: "옛 앨범", status: .active, paceState: .frontline, lifeArea: source, activityCategory: retired, createdAt: t0)
        let step = WorkItem(title: "옛 단계", project: project, createdAt: t0)
        let task = WorkItem(title: "옛 할 일", standaloneLifeArea: source, standaloneActivityCategory: retired, createdAt: t0)
        let routine = makeRoutine("옛 루틴", area: source, category: retired)
        world.context.insert(retired)
        world.context.insert(project)
        [step, task].forEach(world.context.insert)
        world.context.insert(routine)
        let owned = addWorkBlocks(world, for: step, area: source)
            + addWorkBlocks(world, for: task, area: source)
            + addOccurrences(world, of: routine)
        for id in owned { try block(id, in: world.context).activityCategory = retired }
        let loose = block("남은 일정", kind: .maruneFixed, start: t0.addingTimeInterval(86_400), area: source, category: retired)
        world.context.insert(loose)
        try world.context.save()

        let impact = try await world.owner.lifeAreaDeletionImpact(lifeAreaID: source.id)
        let categoryImpact = try #require(impact.categoriesToDetach.first)
        #expect(categoryImpact.detachedProjectIDs == [project.id])
        #expect(categoryImpact.detachedWorkItemIDs == [task.id])
        #expect(categoryImpact.detachedRoutineIDs == [routine.id])
        #expect(Set(impact.scheduledBlockIDsToMove) == Set(owned))
        #expect(impact.scheduledBlockIDsToDetach == [loose.id])

        let receipt = try await world.owner.reassignDependentsAndDeleteLifeArea(
            sourceLifeAreaID: source.id,
            targetLifeAreaID: world.health.id,
            expectedImpactFingerprint: impact.fingerprint,
            at: at(10)
        )

        #expect(receipt.detachedProjectCategoryCount == 1)
        #expect(receipt.detachedWorkItemCategoryCount == 1)
        #expect(receipt.detachedRoutineCategoryCount == 1)
        #expect(receipt.movedScheduledBlockCount == owned.count)
        #expect(receipt.detachedScheduledBlockCount == 1)
        let fresh = world.fresh
        let movedProject = try #require(fresh.fetch(FetchDescriptor<Project>()).first { $0.id == project.id })
        #expect(movedProject.lifeArea?.id == world.health.id)
        #expect(movedProject.activityCategory == nil)
        let movedTask = try #require(fresh.fetch(FetchDescriptor<WorkItem>()).first { $0.id == task.id })
        #expect(movedTask.standaloneLifeArea?.id == world.health.id)
        #expect(movedTask.standaloneActivityCategory == nil)
        #expect(try #require(fresh.fetch(FetchDescriptor<Routine>()).first { $0.id == routine.id }).activityCategory == nil)
        for id in owned {
            let moved = try block(id, in: fresh)
            #expect(moved.lifeArea?.id == world.health.id, "the block follows its item")
            #expect(moved.activityCategory == nil)
            #expect(moved.updatedAt == at(10))
            _ = try await world.owner.fetchBlock(id: id)
        }
        // A block no moving item owns loses its 카테고리, as before.
        let left = try block(loose.id, in: fresh)
        #expect(left.lifeArea == nil)
        #expect(left.activityCategory?.id == retired.id)
    }
}
