import Foundation
import SwiftData
import Testing
@testable import Marune

/// A routine and a 보호 일정 item may belong to a project (2026-11-21, schema V10). These are the
/// rules 박건 approved: the 카테고리 follows the project, a routine rests with its project, a 보호 일정
/// item is only labeled, and deleting a project for good clears the links while archiving keeps them.
@MainActor
@Suite("Routines and 보호 일정 that belong to a project")
struct ProjectLinkTests {
    private let t0 = Date(timeIntervalSince1970: 1_788_500_000)

    private func at(_ minutes: Int) -> Date { t0.addingTimeInterval(Double(minutes) * 60) }

    /// Two 카테고리, 학업 with 독서 and an archived 세부 카테고리, and 건강 with 걷기.
    @MainActor
    private struct World {
        let persistence: PersistenceController
        let context: ModelContext
        let owner: ScheduleStoreActor
        let study: LifeArea
        let health: LifeArea
        let reading: ActivityCategory
        let retired: ActivityCategory
        let walking: ActivityCategory

        init(now: Date) throws {
            persistence = try PersistenceController.preview()
            context = persistence.container.mainContext
            owner = persistence.planningOwner
            study = LifeArea(name: "학업", sortOrder: 0, createdAt: now)
            health = LifeArea(name: "건강", sortOrder: 1, createdAt: now)
            reading = ActivityCategory(name: "독서", sortOrder: 0, lifeArea: study, createdAt: now)
            retired = ActivityCategory(name: "옛 세부", sortOrder: 1, lifeArea: study, createdAt: now, archivedAt: now)
            walking = ActivityCategory(name: "걷기", sortOrder: 0, lifeArea: health, createdAt: now)
            [study, health].forEach(context.insert)
            [reading, retired, walking].forEach(context.insert)
            try context.save()
        }

        /// A new context each time, so what is read is what was saved.
        var fresh: ModelContext { ModelContext(persistence.container) }

        func routine(_ id: UUID) throws -> Routine {
            try #require(try fresh.fetch(FetchDescriptor<Routine>()).first { $0.id == id })
        }

        func pattern(_ id: UUID) throws -> RecurringTimePattern {
            try #require(try fresh.fetch(FetchDescriptor<RecurringTimePattern>()).first { $0.id == id })
        }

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

    private func projectValues(
        _ title: String,
        area: LifeArea,
        category: ActivityCategory? = nil,
        _ classification: ProjectClassification = .focus
    ) -> ProjectWriteValues {
        let stored = classification.stored(keepingPace: .frontline)
        return ProjectWriteValues(
            title: title, notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
            status: stored.status, paceState: stored.pace, lifeAreaID: area.id,
            activityCategoryID: category?.id
        )
    }

    private func project(
        _ world: World, _ title: String, area: LifeArea, category: ActivityCategory? = nil,
        _ classification: ProjectClassification = .focus
    ) async throws -> UUID {
        try await world.owner.createProject(
            values: projectValues(title, area: area, category: category, classification), at: t0
        ).id
    }

    private func routineValues(
        _ title: String, area: LifeArea?, category: ActivityCategory? = nil, project: UUID?,
        pace: PaceState = .maintenance
    ) -> RoutineWriteValues {
        RoutineWriteValues(
            title: title, notes: nil, paceState: pace, normalMinutes: 60, reducedMinutes: 30,
            minimumMinutes: 10, targetOccurrencesPerWeek: 3, lifeAreaID: area?.id,
            activityCategoryID: category?.id, projectID: project
        )
    }

    private func patternValues(
        _ label: String, area: LifeArea? = nil, project: UUID?, minute: Int = 600
    ) throws -> RecurringTimePatternWriteValues {
        RecurringTimePatternWriteValues(
            label: label, kind: .fixedCommitment, weekdays: try RecurringWeekdaySet(bitmask: 0b0000100),
            timeShape: .fixed(startMinute: minute, durationMinutes: 90), treatment: .unavailable,
            activeStartDateKey: nil, activeEndDateKey: nil, travelBeforeMinutes: 0, travelAfterMinutes: 0,
            origin: .manual, provenance: nil, lifeAreaID: area?.id, projectID: project
        )
    }

    // MARK: The 카테고리 follows the project

    @Test("A routine of a project takes the project's 카테고리 and 세부 카테고리, and an unlink keeps them")
    func routineTakesTheProjectsCategory() async throws {
        let world = try World(now: t0)
        let capstone = try await project(world, "인공지능종합설계", area: world.study, category: world.reading)

        // The values name another 카테고리; the project's wins.
        let created = try await world.owner.createRoutine(
            values: routineValues("논문 읽기", area: world.health, category: world.walking, project: capstone),
            at: at(1)
        )
        var routine = try world.routine(created.id)
        #expect(routine.projectID == capstone)
        #expect(routine.lifeArea?.id == world.study.id)
        #expect(routine.activityCategory?.id == world.reading.id)

        // An edit that names another 카테고리 while linked keeps the project's.
        _ = try await world.owner.updateRoutine(
            id: created.id,
            values: routineValues("논문 읽기", area: world.health, category: nil, project: capstone),
            at: at(2)
        )
        routine = try world.routine(created.id)
        #expect(routine.lifeArea?.id == world.study.id)
        #expect(routine.activityCategory?.id == world.reading.id)

        // Unlinking keeps the 카테고리 the routine has.
        _ = try await world.owner.updateRoutine(
            id: created.id,
            values: routineValues("논문 읽기", area: world.study, category: world.reading, project: nil),
            at: at(3)
        )
        routine = try world.routine(created.id)
        #expect(routine.projectID == nil)
        #expect(routine.lifeArea?.id == world.study.id)
        #expect(routine.activityCategory?.id == world.reading.id)
    }

    @Test("A project whose 세부 카테고리 is archived gives its routines the 카테고리 and no 세부 카테고리")
    func archivedSubcategoryIsNotGiven() async throws {
        let world = try World(now: t0)
        // An old 중단 project, 보류 now, kept its 세부 카테고리 after that one was archived.
        let old = Project(
            title: "옛 프로젝트", status: .cancelled, paceState: .frontline, lifeArea: world.study,
            activityCategory: world.retired, createdAt: t0
        )
        world.context.insert(old)
        try world.context.save()
        let created = try await world.owner.createRoutine(
            values: routineValues("정리", area: world.study, category: world.retired, project: old.id),
            at: at(1)
        )
        let routine = try world.routine(created.id)
        #expect(routine.projectID == old.id)
        #expect(routine.lifeArea?.id == world.study.id)
        #expect(routine.activityCategory == nil)
    }

    @Test("A 보호 일정 item of a project takes the project's 카테고리, from the + form and the editor, and keeps its version")
    func patternTakesTheProjectsCategory() async throws {
        let world = try World(now: t0)
        let capstone = try await project(world, "인공지능종합설계", area: world.study)

        let created = try await world.owner.createRecurringTimePattern(
            values: patternValues("세미나", area: world.health, project: capstone), at: at(1)
        )
        #expect(try world.pattern(created.id).lifeAreaID == world.study.id)
        #expect(try world.pattern(created.id).projectID == capstone)

        // The + form adds through the first run's path, which takes the project's 카테고리 too.
        _ = try await world.owner.confirmFirstRunReality(
            [try patternValues("면담", project: capstone, minute: 840)], at: at(2)
        )
        let added = try #require(try world.fresh.fetch(FetchDescriptor<RecurringTimePattern>()).first {
            $0.label == "면담"
        })
        #expect(added.projectID == capstone)
        #expect(added.lifeAreaID == world.study.id)

        // The project and the 카테고리 only label an item: changing them keeps its version and
        // records no 변경 기록 entry, so a proposal made before stays valid.
        let trust = try world.trustCount()
        _ = try await world.owner.updateRecurringTimePattern(
            id: created.id, values: try patternValues("세미나", area: world.study, project: nil), at: at(3)
        )
        var pattern = try world.pattern(created.id)
        #expect(pattern.projectID == nil)
        #expect(pattern.lifeAreaID == world.study.id, "Unlinking keeps the 카테고리")
        #expect(pattern.updatedAt == at(1))
        _ = try await world.owner.updateRecurringTimePattern(
            id: created.id, values: try patternValues("세미나", area: world.health, project: capstone), at: at(4)
        )
        pattern = try world.pattern(created.id)
        #expect(pattern.projectID == capstone)
        #expect(pattern.lifeAreaID == world.study.id)
        #expect(pattern.updatedAt == at(1))
        #expect(try world.trustCount() == trust)
    }

    @Test("A new link takes a 집중, 유지, or 보류 project that is not archived, and a link already there stays")
    func newLinksTakeOpenProjects() async throws {
        let world = try World(now: t0)
        let focus = try await project(world, "집중 프로젝트", area: world.study, .focus)
        let maintenance = try await project(world, "유지 프로젝트", area: world.study, .maintenance)
        let onHold = try await project(world, "보류 프로젝트", area: world.study, .onHold)
        let done = try await project(world, "완료 프로젝트", area: world.study, .completed)
        let shelved = try await project(world, "보관한 프로젝트", area: world.study, .focus)
        _ = try await world.owner.archiveProject(id: shelved, at: at(1))

        for open in [focus, maintenance, onHold] {
            _ = try await world.owner.createRoutine(
                values: routineValues("열린 \(open)", area: world.study, project: open), at: at(2)
            )
        }
        for unavailable in [done, shelved, UUID()] {
            await #expect(throws: DomainValidationError.cannotLinkToUnavailableProject) {
                _ = try await world.owner.createRoutine(
                    values: routineValues("닫힌", area: world.study, project: unavailable), at: at(3)
                )
            }
            await #expect(throws: DomainValidationError.cannotLinkToUnavailableProject) {
                _ = try await world.owner.createRecurringTimePattern(
                    values: try patternValues("닫힌", project: unavailable), at: at(3)
                )
            }
        }

        // A routine and an item linked before the project was finished keep the link on an edit.
        let routine = try await world.owner.createRoutine(
            values: routineValues("발표 연습", area: world.study, project: focus), at: at(4)
        )
        let item = try await world.owner.createRecurringTimePattern(
            values: try patternValues("발표 수업", project: focus), at: at(4)
        )
        _ = try await world.owner.updateProject(
            id: focus, values: projectValues("집중 프로젝트", area: world.study, .completed), at: at(5)
        )
        _ = try await world.owner.updateRoutine(
            id: routine.id,
            values: routineValues("발표 연습 2", area: world.study, project: focus),
            at: at(6)
        )
        _ = try await world.owner.updateRecurringTimePattern(
            id: item.id, values: try patternValues("발표 수업 2", project: focus), at: at(6)
        )
        #expect(try world.routine(routine.id).projectID == focus)
        #expect(try world.pattern(item.id).projectID == focus)
        // A routine that may keep its 완료 project may not move to another closed one.
        await #expect(throws: DomainValidationError.cannotLinkToUnavailableProject) {
            _ = try await world.owner.updateRoutine(
                id: routine.id, values: routineValues("발표 연습 2", area: world.study, project: done), at: at(7)
            )
        }
    }

    @Test("A project's 카테고리 change moves its routines, their occurrences, and its 보호 일정 in the same save")
    func projectCategoryChangeMovesItsItems() async throws {
        let world = try World(now: t0)
        let capstone = try await project(world, "인공지능종합설계", area: world.study, category: world.reading)
        let item = try await world.owner.createRecurringTimePattern(
            values: try patternValues("세미나", project: capstone), at: at(1)
        )
        // The routines and two occurrences of the linked one, as a plan leaves them, are written
        // here so the store reads them, links included, when the project changes.
        let routineModel = Routine(
            title: "논문 읽기", normalMinutes: 60, reducedMinutes: 30, minimumMinutes: 10,
            targetOccurrencesPerWeek: 3, lifeArea: world.study, activityCategory: world.reading,
            projectID: capstone, createdAt: at(1)
        )
        let otherModel = Routine(
            title: "다른 루틴", normalMinutes: 60, reducedMinutes: 30, minimumMinutes: 10,
            targetOccurrencesPerWeek: 3, lifeArea: world.study, activityCategory: world.reading,
            createdAt: at(1)
        )
        world.context.insert(routineModel)
        world.context.insert(otherModel)
        let linked = routineModel.id
        let other = otherModel.id
        var occurrenceBlocks: [UUID] = []
        for day in 1...2 {
            let start = t0.addingTimeInterval(Double(day) * 86_400)
            let block = ScheduledBlock(
                title: "논문 읽기", kind: .routineOccurrence, planState: .planned, constraint: .flexible,
                timeSemantics: .absolute, availability: .busy, approvalSource: .planningProposal,
                plannedStart: start, plannedEnd: start.addingTimeInterval(3_600), estimatedMinutes: 60,
                blocksPlanning: true, approvedAt: t0, lifeArea: world.study,
                activityCategory: world.reading, createdAt: t0
            )
            world.context.insert(block)
            world.context.insert(RoutineOccurrence(
                routineIDSnapshot: linked, titleSnapshot: "논문 읽기", durationVariant: .normal,
                plannedMinutesSnapshot: 60, routine: routineModel, scheduledBlock: block, createdAt: t0
            ))
            occurrenceBlocks.append(block.id)
        }
        try world.context.save()
        let trust = try world.trustCount()

        _ = try await world.owner.updateProject(
            id: capstone,
            values: projectValues("인공지능종합설계", area: world.health, category: world.walking),
            at: at(10)
        )

        let moved = try world.routine(linked)
        #expect(moved.lifeArea?.id == world.health.id)
        #expect(moved.activityCategory?.id == world.walking.id)
        #expect(moved.updatedAt == at(10))
        for id in occurrenceBlocks {
            let block = try #require(try world.fresh.fetch(FetchDescriptor<ScheduledBlock>()).first { $0.id == id })
            #expect(block.lifeArea?.id == world.health.id)
            #expect(block.activityCategory?.id == world.walking.id)
            #expect(block.updatedAt == at(10))
        }
        let unmoved = try world.routine(other)
        #expect(unmoved.lifeArea?.id == world.study.id)
        #expect(unmoved.activityCategory?.id == world.reading.id)
        #expect(unmoved.updatedAt == at(1))
        let pattern = try world.pattern(item.id)
        #expect(pattern.lifeAreaID == world.health.id)
        #expect(pattern.updatedAt == at(1), "A 보호 일정 item keeps its version: the 카테고리 only labels it")
        // One save, one 변경 기록 entry, which names the project's change and the routine's.
        #expect(try world.trustCount() == trust + 1)
        #expect(try await world.latestSourceFields() == [
            "projectLifeArea", "projectActivityCategory", "routineLifeArea", "routineActivityCategory",
        ])

        // The 세부 카테고리 alone: the routine takes none when the project takes none.
        _ = try await world.owner.updateProject(
            id: capstone, values: projectValues("인공지능종합설계", area: world.health), at: at(20)
        )
        #expect(try world.routine(linked).activityCategory == nil)
        #expect(try world.routine(linked).lifeArea?.id == world.health.id)
    }

    @Test("Linking a routine is a change of its planning input, and the change log names it")
    func linkingARoutineIsRecorded() async throws {
        let world = try World(now: t0)
        let capstone = try await project(world, "인공지능종합설계", area: world.study)
        let routine = try await world.owner.createRoutine(
            values: routineValues("논문 읽기", area: world.study, project: nil), at: at(1)
        )
        let trust = try world.trustCount()
        _ = try await world.owner.updateRoutine(
            id: routine.id, values: routineValues("논문 읽기", area: world.study, project: capstone), at: at(2)
        )
        #expect(try world.trustCount() == trust + 1)
        #expect(try await world.latestSourceFields() == ["routineProject"])
        #expect(try world.routine(routine.id).updatedAt == at(2))
    }

    // MARK: A routine rests with its project

    @Test("Weekly planning reads a routine of a 보류, 완료, or archived project as it reads a dormant routine")
    func restingProjectsGiveTheirRoutinesNothing() async throws {
        let world = try World(now: t0)
        let focus = try await project(world, "집중", area: world.study, .focus)
        let maintenance = try await project(world, "유지", area: world.study, .maintenance)
        let onHold = try await project(world, "보류", area: world.study, .onHold)
        let done = try await project(world, "완료", area: world.study, .focus)
        let shelved = try await project(world, "보관", area: world.study, .focus)

        func routine(_ title: String, _ project: UUID?, pace: PaceState = .maintenance) async throws -> UUID {
            try await world.owner.createRoutine(
                values: routineValues(title, area: world.study, project: project, pace: pace), at: at(1)
            ).id
        }
        let inFocus = try await routine("집중의 루틴", focus)
        let inMaintenance = try await routine("유지의 루틴", maintenance)
        let inOnHold = try await routine("보류의 루틴", onHold)
        let inDone = try await routine("완료의 루틴", done)
        let inShelved = try await routine("보관의 루틴", shelved)
        let alone = try await routine("혼자인 루틴", nil)
        let dormant = try await routine("쉬는 루틴", nil, pace: .dormant)
        // A link whose project is gone reads as none: the routine plans by its own count. A restored
        // backup can hold one; the app never writes it.
        let orphanModel = Routine(
            title: "주인 없는 루틴", normalMinutes: 60, reducedMinutes: 30, minimumMinutes: 10,
            targetOccurrencesPerWeek: 3, lifeArea: world.study, projectID: UUID(), createdAt: t0
        )
        world.context.insert(orphanModel)
        try world.context.save()
        let orphan = orphanModel.id
        // The projects are finished and archived after their routines were linked.
        _ = try await world.owner.updateProject(id: done, values: projectValues("완료", area: world.study, .completed), at: at(2))
        _ = try await world.owner.archiveProject(id: shelved, at: at(2))

        let calendar = Phase6BTestSupport.calendar()
        let now = at(3)
        let horizon = DateInterval(start: now, end: now.addingTimeInterval(7 * 86_400))
        let service = PlanningSnapshotService(sourceReader: world.owner, calendar: calendar)
        let planned: Set<UUID> = [inFocus, inMaintenance, alone, orphan]

        // The planning snapshot, which weekly planning, Direct Add, and Reflect read.
        let snapshot = try await service.makeSnapshot(now: now, horizon: horizon)
        #expect(Set(snapshot.routines.map(\.id)) == planned)
        // The planning reality, which the planning screen and the older apply path read.
        let reality = try await world.owner.fetchPlanningReality(query: PlanningRealityQuery(
            referenceNow: now, calendar: calendar
        ))
        #expect(Set(reality.routines.map(\.id)) == planned)
        // The routines stay as they were.
        let stored = try world.fresh.fetch(FetchDescriptor<Routine>())
        #expect(Set(stored.map(\.id)) == planned.union([inOnHold, inDone, inShelved, dormant]))
        #expect(try world.routine(inOnHold).projectID == onHold)
        #expect(try world.routine(inOnHold).archivedAt == nil)
        #expect(try world.routine(inOnHold).paceState == .maintenance)
        #expect(try await world.owner.planningRestingProjectIDs() == [onHold, done, shelved])

        // When the project is 집중 again, its routine is planned again, and the revision moves.
        _ = try await world.owner.updateProject(id: onHold, values: projectValues("보류", area: world.study, .focus), at: at(4))
        let after = try await service.makeSnapshot(now: now, horizon: horizon)
        #expect(Set(after.routines.map(\.id)) == planned.union([inOnHold]))
        #expect(after.revision != snapshot.revision)
    }

    // MARK: Deleting and archiving

    @Test("Deleting a project for good clears its links and keeps the 카테고리; archiving keeps them")
    func deletingClearsAndArchivingKeepsTheLinks() async throws {
        let world = try World(now: t0)
        let capstone = try await project(world, "인공지능종합설계", area: world.study, category: world.reading)
        let routine = try await world.owner.createRoutine(
            values: routineValues("논문 읽기", area: world.study, project: capstone), at: at(1)
        )
        let item = try await world.owner.createRecurringTimePattern(
            values: try patternValues("세미나", project: capstone), at: at(1)
        )

        _ = try await world.owner.archiveProject(id: capstone, at: at(2))
        #expect(try world.routine(routine.id).projectID == capstone)
        #expect(try world.pattern(item.id).projectID == capstone)
        #expect(try world.routine(routine.id).updatedAt == at(1))

        try await world.owner.deleteArchivedProject(id: capstone, at: at(3))
        let unlinked = try world.routine(routine.id)
        #expect(unlinked.projectID == nil)
        #expect(unlinked.lifeArea?.id == world.study.id)
        #expect(unlinked.activityCategory?.id == world.reading.id)
        #expect(unlinked.updatedAt == at(3))
        let pattern = try world.pattern(item.id)
        #expect(pattern.projectID == nil)
        #expect(pattern.lifeAreaID == world.study.id)
        #expect(pattern.updatedAt == at(1))
        #expect(try world.fresh.fetch(FetchDescriptor<Project>()).isEmpty)
        // The routine rested while its project was archived and plans by its own count again.
        let calendar = Phase6BTestSupport.calendar()
        let snapshot = try await PlanningSnapshotService(sourceReader: world.owner, calendar: calendar)
            .makeSnapshot(now: at(4), horizon: DateInterval(start: at(4), end: at(4).addingTimeInterval(7 * 86_400)))
        #expect(snapshot.routines.map(\.id) == [routine.id])
    }

    // MARK: The pickers

    @Test("The pickers offer 집중, 유지, then 보류, and the 완료 or archived project an item keeps, last")
    func pickerOptions() async throws {
        let world = try World(now: t0)
        let onHold = try await project(world, "보류", area: world.study, .onHold)
        let maintenance = try await project(world, "유지", area: world.study, .maintenance)
        let focus = try await project(world, "집중", area: world.study, category: world.reading, .focus)
        let done = try await project(world, "완료", area: world.study, .completed)
        let shelved = try await project(world, "보관", area: world.health, .maintenance)
        _ = try await world.owner.archiveProject(id: shelved, at: at(1))

        let list = try await world.owner.fetchProjectLinkList()
        #expect(list.map(\.id) == [focus, maintenance, onHold, done, shelved])
        #expect(ProjectLinkEntry.options(in: list, current: nil).map(\.id) == [focus, maintenance, onHold])
        #expect(ProjectLinkEntry.options(in: list, current: done).map(\.id) == [focus, maintenance, onHold, done])
        #expect(ProjectLinkEntry.options(in: list, current: shelved).map(\.id) == [focus, maintenance, onHold, shelved])
        #expect(ProjectLinkEntry.options(in: list, current: UUID()).map(\.id) == [focus, maintenance, onHold])
        let titles = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0.pickerTitle) })
        #expect(titles[focus] == "집중")
        #expect(titles[onHold] == "보류")
        #expect(titles[done] == "완료 · 완료")
        #expect(titles[shelved] == "보관 · 보관됨")
        #expect(list.first { $0.id == focus }?.activityCategoryID == world.reading.id)

        // The routine editor: picking a project gives the draft its 카테고리 and 세부 카테고리, and
        // 없음 keeps them.
        let viewModel = RoutineListViewModel(context: world.context, owner: world.owner)
        var draft = RoutineEditorDraft(title: "논문 읽기", lifeAreaID: world.health.id, activityCategoryID: world.walking.id)
        viewModel.updateProjectSelection(focus, in: &draft)
        #expect(draft.projectID == focus)
        #expect(draft.lifeAreaID == world.study.id)
        #expect(draft.activityCategoryID == world.reading.id)
        viewModel.updateProjectSelection(nil, in: &draft)
        #expect(draft.projectID == nil)
        #expect(draft.lifeAreaID == world.study.id)
        #expect(draft.activityCategoryID == world.reading.id)
        #expect(viewModel.projectOptions(current: done).map(\.id) == [focus, maintenance, onHold, done])

        // The 보호 일정 drafts: picking a project gives the item its 카테고리, every row its project.
        let entry = try #require(list.first { $0.id == maintenance })
        var newItem = LifeFrameNewItemDraft()
        newItem.label = "세미나"
        newItem.lifeAreaID = world.health.id
        newItem.selectProject(entry)
        #expect(newItem.lifeAreaID == world.study.id)
        let rows = try newItem.writeValues(activeStartDateKey: nil, activeEndDateKey: nil)
        #expect(!rows.isEmpty)
        #expect(rows.allSatisfy { $0.projectID == maintenance && $0.lifeAreaID == world.study.id })
        newItem.selectProject(nil)
        #expect(newItem.projectID == nil)
        #expect(newItem.lifeAreaID == world.study.id)

        let stored = try RecurringTimePatternValue(
            label: "수업", kind: .fixedCommitment, weekdays: RecurringWeekdaySet(bitmask: 0b0000100),
            timeShape: .fixed(startMinute: 600, durationMinutes: 90), treatment: .unavailable,
            origin: .manual, lifeAreaID: world.health.id, projectID: done, createdAt: t0
        )
        var edit = LifeFrameEditDraft(stored)
        #expect(edit.projectID == done)
        #expect(!edit.canSave)
        edit.selectProject(entry)
        #expect(edit.canSave)
        #expect(try edit.writeValues().projectID == maintenance)
        #expect(try edit.writeValues().lifeAreaID == world.study.id)
        // Only the two labels changed: everything else is the stored item.
        #expect(try edit.savedValue().withLabels(lifeAreaID: world.health.id, projectID: done) == stored)
    }
}
