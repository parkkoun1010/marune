import Foundation
import SwiftData
import Testing
@testable import Marune

/// A project's detail changes it in place (2026-11-21): each choice or text is the editor's own save
/// with every other field as it is stored, so the rules of the editor hold. These are the rules 박건
/// approved: one change writes one field, the 카테고리 cascades go with a 카테고리 or 세부 카테고리
/// change, an empty name is refused, and a failed save leaves what is stored.
@MainActor
@Suite("A project changes in place from its detail")
struct ProjectInPlaceEditTests {
    private let t0 = Date(timeIntervalSince1970: 1_788_500_000)

    private func at(_ minutes: Int) -> Date { t0.addingTimeInterval(Double(minutes) * 60) }

    /// 학업 with 독서, 글쓰기, and an archived 세부 카테고리, 건강 with 걷기, and an archived 카테고리.
    @MainActor
    private struct World {
        let persistence: PersistenceController
        let context: ModelContext
        let owner: ScheduleStoreActor
        let study: LifeArea
        let health: LifeArea
        let archived: LifeArea
        let reading: ActivityCategory
        let writing: ActivityCategory
        let retired: ActivityCategory
        let walking: ActivityCategory
        let list: ProjectListViewModel

        init(now: Date) throws {
            persistence = try PersistenceController.preview()
            context = persistence.container.mainContext
            owner = persistence.planningOwner
            study = LifeArea(name: "학업", sortOrder: 0, createdAt: now)
            health = LifeArea(name: "건강", sortOrder: 1, createdAt: now)
            archived = LifeArea(name: "옛 카테고리", sortOrder: 2, createdAt: now, archivedAt: now)
            reading = ActivityCategory(name: "독서", sortOrder: 0, lifeArea: study, createdAt: now)
            writing = ActivityCategory(name: "글쓰기", sortOrder: 1, lifeArea: study, createdAt: now)
            retired = ActivityCategory(name: "옛 세부", sortOrder: 2, lifeArea: study, createdAt: now, archivedAt: now)
            walking = ActivityCategory(name: "걷기", sortOrder: 0, lifeArea: health, createdAt: now)
            [study, health, archived].forEach(context.insert)
            [reading, writing, retired, walking].forEach(context.insert)
            try context.save()
            list = ProjectListViewModel(context: context, owner: owner)
        }

        /// A new context each time, so what is read is what was saved.
        var fresh: ModelContext { ModelContext(persistence.container) }

        func project(_ id: UUID) throws -> Project {
            try #require(try fresh.fetch(FetchDescriptor<Project>()).first { $0.id == id })
        }

        func routine(_ id: UUID) throws -> Routine {
            try #require(try fresh.fetch(FetchDescriptor<Routine>()).first { $0.id == id })
        }

        func pattern(_ id: UUID) throws -> RecurringTimePattern {
            try #require(try fresh.fetch(FetchDescriptor<RecurringTimePattern>()).first { $0.id == id })
        }

        func block(_ id: UUID) throws -> ScheduledBlock {
            try #require(try fresh.fetch(FetchDescriptor<ScheduledBlock>()).first { $0.id == id })
        }

        func trustCount() throws -> Int {
            try fresh.fetchCount(FetchDescriptor<PlanningTrustEvent>())
        }
    }

    /// Everything the editor writes of a project, as it is stored.
    private struct Fields: Equatable {
        var title: String
        var notes: String?
        var outcome: String?
        var completionCriteria: String?
        var deadline: Date?
        var status: ProjectStatus
        var pace: PaceState
        var lifeAreaID: UUID?
        var categoryID: UUID?
        var sortOrder: Int

        init(_ project: Project) {
            title = project.title
            notes = project.notes
            outcome = project.outcome
            completionCriteria = project.completionCriteria
            deadline = project.deadline
            status = project.status
            pace = project.paceState
            lifeAreaID = project.lifeArea?.id
            categoryID = project.activityCategory?.id
            sortOrder = project.sortOrder
        }
    }

    private func values(
        _ title: String,
        area: LifeArea,
        category: ActivityCategory? = nil,
        status: ProjectStatus = .active,
        pace: PaceState = .frontline,
        deadline: Date? = nil,
        full: Bool = true
    ) -> ProjectWriteValues {
        ProjectWriteValues(
            title: title,
            notes: full ? "메모" : nil,
            outcome: full ? "기대 결과" : nil,
            completionCriteria: full ? "완료 기준" : nil,
            deadline: deadline,
            status: status,
            paceState: pace,
            lifeAreaID: area.id,
            activityCategoryID: category?.id
        )
    }

    /// 인공지능종합설계: 학업, 독서, 집중, with every text and a deadline.
    private func capstone(_ world: World) async throws -> UUID {
        try await world.owner.createProject(
            values: values(
                "인공지능종합설계", area: world.study, category: world.reading, deadline: at(60 * 24 * 30)
            ),
            at: t0
        ).id
    }

    // MARK: One change writes one field

    @Test("Each change writes only its own field and keeps the others")
    func eachChangeWritesOnlyItsField() async throws {
        let newDay = at(60 * 24 * 40)
        // Each case names its change, what the stored fields become, and whether the 변경 기록 notes
        // it: it keeps the planning fields (분류, 카테고리, 마감), not the texts. 기대 결과 and 완료 기준 are
        // in `Fields` and in no case, so every case checks that it kept them.
        let cases: [(String, Bool, (World) -> ProjectInPlaceEdit, (World, inout Fields) -> Void)] = [
            ("이름", false, { _ in .title("  새 이름 ") }, { _, f in f.title = "새 이름" }),
            ("카테고리", true, { .lifeArea($0.health.id) }, { w, f in f.lifeAreaID = w.health.id; f.categoryID = nil }),
            ("세부 카테고리", true, { .activityCategory($0.writing.id) }, { w, f in f.categoryID = w.writing.id }),
            ("세부 카테고리 없음", true, { _ in .activityCategory(nil) }, { _, f in f.categoryID = nil }),
            ("집중에서 유지", true, { _ in .classification(.maintenance) }, { _, f in f.pace = .maintenance }),
            ("보류", true, { _ in .classification(.onHold) }, { _, f in f.status = .paused }),
            ("완료", true, { _ in .classification(.completed) }, { _, f in f.status = .completed }),
            ("마감 바꾸기", true, { _ in .deadline(newDay) }, { _, f in f.deadline = newDay }),
            ("마감 없애기", true, { _ in .deadline(nil) }, { _, f in f.deadline = nil }),
            ("메모", false, { _ in .notes("새 메모\n둘째 줄") }, { _, f in f.notes = "새 메모\n둘째 줄" }),
        ]

        for (name, recordsChange, change, expectation) in cases {
            let world = try World(now: t0)
            let id = try await capstone(world)
            var expected = Fields(try world.project(id))
            let trust = try world.trustCount()

            let saved = await world.list.edit(try world.project(id), change(world), at: at(100))

            #expect(saved, "\(name) is saved")
            expectation(world, &expected)
            let after = try world.project(id)
            #expect(Fields(after) == expected, "\(name) writes only its field")
            #expect(after.updatedAt == at(100), "\(name) moves the version")
            #expect(try world.trustCount() == trust + (recordsChange ? 1 : 0), "\(name) and the 변경 기록")
            #expect(world.list.alert == nil, "\(name) shows no alert")
        }
    }

    @Test("A change to 분류 alone writes the pair ProjectClassification writes")
    func classificationWritesItsPair() async throws {
        // The stored forms of a project: each read as one classification, with the pace it keeps.
        let stored: [(ProjectStatus, PaceState)] = [
            (.active, .frontline), (.active, .maintenance), (.active, .dormant),
            (.planned, .frontline), (.paused, .maintenance), (.cancelled, .frontline),
            (.completed, .maintenance),
        ]
        for (status, pace) in stored {
            for classification in ProjectClassification.allCases {
                let world = try World(now: t0)
                let id = try await world.owner.createProject(
                    values: values("프로젝트", area: world.study, status: status, pace: pace, deadline: at(5)),
                    at: t0
                ).id
                let before = Fields(try world.project(id))
                let trust = try world.trustCount()
                let reads = try world.project(id).classification

                // The menu offers levels since step 1 S6; each of the four is the level of its own name.
                #expect(await world.list.edit(
                    try world.project(id), .classification(ProjectLevel(classification)), at: at(9)
                ))

                let after = Fields(try world.project(id))
                var expected = before
                if reads != classification {
                    let pair = classification.stored(keepingPace: pace)
                    expected.status = pair.status
                    expected.pace = pair.pace
                    // Only the two classification fields and the order of its pace move; a change of
                    // pace is the store's own regrouping.
                    expected.sortOrder = after.sortOrder
                    #expect(try world.trustCount() == trust + 1, "\(status) \(pace) → \(classification)")
                } else {
                    // What reads as the classification already is left as stored: an old 예정 stays 예정.
                    #expect(try world.trustCount() == trust, "\(status) \(pace) is already \(classification)")
                    #expect(try world.project(id).updatedAt == t0)
                }
                #expect(after == expected, "\(status) \(pace) → \(classification)")
            }
        }
    }

    @Test("The stored 기대 결과 and 완료 기준 stay hidden, and a save from the detail or the editor keeps them")
    func hiddenFieldsAreKept() async throws {
        let world = try World(now: t0)
        let id = try await capstone(world)
        let kept = (outcome: "기대 결과", criteria: "완료 기준")

        // The editor's draft starts from what the project stores, and a save writes it back.
        var draft = ProjectEditorDraft(project: try world.project(id))
        #expect(draft.outcome == kept.outcome)
        #expect(draft.completionCriteria == kept.criteria)
        draft.title = "편집에서 고친 이름"
        draft.classification = .onHold
        #expect(await world.list.updateProject(try world.project(id), from: draft, at: at(10)))
        var stored = try world.project(id)
        #expect(stored.title == "편집에서 고친 이름")
        #expect(stored.outcome == kept.outcome)
        #expect(stored.completionCriteria == kept.criteria)

        // So does every change made on the detail.
        let changes: [ProjectInPlaceEdit] = [
            .title("상세에서 고친 이름"), .lifeArea(world.health.id), .activityCategory(nil),
            .classification(.focus), .deadline(nil), .deadline(at(60 * 24 * 50)), .notes("메모 새로"),
        ]
        for change in changes {
            #expect(await world.list.edit(try world.project(id), change, at: at(20)), "\(change)")
            stored = try world.project(id)
            #expect(stored.outcome == kept.outcome, "\(change) keeps 기대 결과")
            #expect(stored.completionCriteria == kept.criteria, "\(change) keeps 완료 기준")
        }
    }

    @Test("Choosing what is stored writes nothing")
    func choosingTheStoredValueWritesNothing() async throws {
        let world = try World(now: t0)
        let id = try await capstone(world)
        let project = try world.project(id)
        let trust = try world.trustCount()
        let same: [ProjectInPlaceEdit] = [
            .title("인공지능종합설계"), .title("  인공지능종합설계  "), .lifeArea(world.study.id),
            .activityCategory(world.reading.id), .classification(.focus),
            .deadline(project.deadline), .notes("메모"),
        ]

        for change in same {
            #expect(await world.list.edit(project, change, at: at(50)), "\(change)")
        }

        #expect(try world.project(id).updatedAt == t0)
        #expect(try world.trustCount() == trust)
        // No deadline stays none.
        #expect(await world.list.edit(try world.project(id), .deadline(nil), at: at(51)))
        let none = try world.project(id)
        #expect(await world.list.edit(none, .deadline(nil), at: at(52)))
        #expect(try world.project(id).updatedAt == at(51))
    }

    // MARK: The 카테고리 cascades

    /// The project's items and what follows its 카테고리: a 할 일 with a block over and a block ahead,
    /// a linked routine with two occurrences, an unlinked routine, and a linked 보호 일정.
    private struct Linked {
        let projectBlocks: [UUID]
        let linkedRoutine: UUID
        let occurrenceBlocks: [UUID]
        let otherRoutine: UUID
        let otherBlock: UUID
        let pattern: UUID
    }

    private func block(
        _ title: String, kind: ScheduledBlockKind, day: Int, area: LifeArea, category: ActivityCategory?
    ) -> ScheduledBlock {
        let start = t0.addingTimeInterval(Double(day) * 86_400)
        return ScheduledBlock(
            title: title, kind: kind, planState: .planned, constraint: .flexible,
            timeSemantics: .absolute, availability: .busy, approvalSource: .planningProposal,
            plannedStart: start, plannedEnd: start.addingTimeInterval(3_600), estimatedMinutes: 60,
            blocksPlanning: true, approvedAt: t0, lifeArea: area, activityCategory: category,
            createdAt: t0
        )
    }

    /// The same project as `capstone`, written through the test's own context. The items below relate to
    /// it, and a project read from the store by another context and related to from here could lose its
    /// 카테고리 when this context saves.
    private func capstoneInContext(_ world: World) throws -> UUID {
        let project = Project(
            title: "인공지능종합설계", notes: "메모", outcome: "기대 결과", completionCriteria: "완료 기준",
            deadline: at(60 * 24 * 30), status: .active, paceState: .frontline, sortOrder: 0,
            lifeArea: world.study, activityCategory: world.reading, createdAt: t0
        )
        world.context.insert(project)
        try world.context.save()
        return project.id
    }

    private func link(_ world: World, project id: UUID) async throws -> Linked {
        let model = try #require(try world.context.fetch(FetchDescriptor<Project>()).first { $0.id == id })
        let item = WorkItem(title: "초안 쓰기", estimatedMinutes: 60, project: model, createdAt: t0)
        world.context.insert(item)
        var projectBlocks: [UUID] = []
        for day in [-3, 3] {
            let value = block("초안 쓰기", kind: .projectStepWork, day: day, area: world.study, category: world.reading)
            world.context.insert(value)
            world.context.insert(ProjectWorkBlock(
                projectIDSnapshot: id, workItemIDSnapshot: item.id, projectTitleSnapshot: model.title,
                workItemTitleSnapshot: item.title, estimatedMinutesSnapshot: 60, workItem: item,
                scheduledBlock: value, createdAt: t0
            ))
            projectBlocks.append(value.id)
        }
        func makeRoutine(_ title: String, project: UUID?) -> Routine {
            Routine(
                title: title, normalMinutes: 60, reducedMinutes: 30, minimumMinutes: 10,
                targetOccurrencesPerWeek: 3, lifeArea: world.study, activityCategory: world.reading,
                projectID: project, createdAt: t0
            )
        }
        let linked = makeRoutine("논문 읽기", project: id)
        let other = makeRoutine("다른 루틴", project: nil)
        world.context.insert(linked)
        world.context.insert(other)
        var occurrenceBlocks: [UUID] = []
        for day in [1, 2] {
            let value = block("논문 읽기", kind: .routineOccurrence, day: day, area: world.study, category: world.reading)
            world.context.insert(value)
            world.context.insert(RoutineOccurrence(
                routineIDSnapshot: linked.id, titleSnapshot: "논문 읽기", durationVariant: .normal,
                plannedMinutesSnapshot: 60, routine: linked, scheduledBlock: value, createdAt: t0
            ))
            occurrenceBlocks.append(value.id)
        }
        let otherBlock = block("다른 루틴", kind: .routineOccurrence, day: 1, area: world.study, category: world.reading)
        world.context.insert(otherBlock)
        world.context.insert(RoutineOccurrence(
            routineIDSnapshot: other.id, titleSnapshot: "다른 루틴", durationVariant: .normal,
            plannedMinutesSnapshot: 60, routine: other, scheduledBlock: otherBlock, createdAt: t0
        ))
        try world.context.save()
        let pattern = try await world.owner.createRecurringTimePattern(
            values: RecurringTimePatternWriteValues(
                label: "세미나", kind: .fixedCommitment, weekdays: try RecurringWeekdaySet(bitmask: 0b0000100),
                timeShape: .fixed(startMinute: 600, durationMinutes: 90), treatment: .unavailable,
                activeStartDateKey: nil, activeEndDateKey: nil, travelBeforeMinutes: 0, travelAfterMinutes: 0,
                origin: .manual, provenance: nil, lifeAreaID: world.study.id, projectID: id
            ),
            at: t0
        )
        return Linked(
            projectBlocks: projectBlocks, linkedRoutine: linked.id, occurrenceBlocks: occurrenceBlocks,
            otherRoutine: other.id, otherBlock: otherBlock.id, pattern: pattern.id
        )
    }

    @Test("A 카테고리 change from the detail moves the project's blocks, its routines, and its 보호 일정")
    func categoryChangeCascades() async throws {
        let world = try World(now: t0)
        let id = try capstoneInContext(world)
        let linked = try await link(world, project: id)

        #expect(await world.list.edit(try world.project(id), .lifeArea(world.health.id), at: at(10)))

        let project = try world.project(id)
        #expect(project.lifeArea?.id == world.health.id)
        #expect(project.activityCategory == nil, "A new 카테고리 drops the 세부 카테고리, as in the editor")
        for blockID in linked.projectBlocks + linked.occurrenceBlocks {
            let moved = try world.block(blockID)
            #expect(moved.lifeArea?.id == world.health.id, "카테고리 of \(blockID)")
            #expect(moved.activityCategory == nil, "세부 카테고리 of \(blockID)")
            #expect(moved.updatedAt == at(10))
        }
        let routine = try world.routine(linked.linkedRoutine)
        #expect(routine.lifeArea?.id == world.health.id)
        #expect(routine.activityCategory == nil)
        #expect(routine.updatedAt == at(10))
        #expect(try world.pattern(linked.pattern).lifeAreaID == world.health.id)
        // What is not the project's stays where it was.
        let other = try world.routine(linked.otherRoutine)
        #expect(other.lifeArea?.id == world.study.id)
        #expect(other.activityCategory?.id == world.reading.id)
        #expect(other.updatedAt == t0)
        #expect(try world.block(linked.otherBlock).lifeArea?.id == world.study.id)
        #expect(try world.block(linked.otherBlock).updatedAt == t0)
    }

    @Test("A 세부 카테고리 change from the detail moves them to the new 세부 카테고리")
    func activityCategoryChangeCascades() async throws {
        let world = try World(now: t0)
        let id = try capstoneInContext(world)
        let linked = try await link(world, project: id)

        let saved = await world.list.edit(try world.project(id), .activityCategory(world.writing.id), at: at(10))
        #expect(saved, "alert: \(world.list.alert?.message ?? "none")")

        #expect(try world.project(id).activityCategory?.id == world.writing.id)
        for blockID in linked.projectBlocks + linked.occurrenceBlocks {
            let moved = try world.block(blockID)
            #expect(moved.lifeArea?.id == world.study.id)
            #expect(moved.activityCategory?.id == world.writing.id, "세부 카테고리 of \(blockID)")
        }
        let routine = try world.routine(linked.linkedRoutine)
        #expect(routine.lifeArea?.id == world.study.id)
        #expect(routine.activityCategory?.id == world.writing.id)
        #expect(try world.block(linked.otherBlock).activityCategory?.id == world.reading.id)

        // A change that leaves the 카테고리 alone leaves every block alone.
        let before = try world.block(linked.projectBlocks[0]).updatedAt
        #expect(await world.list.edit(try world.project(id), .classification(.maintenance), at: at(20)))
        #expect(try world.block(linked.projectBlocks[0]).updatedAt == before)
        #expect(try world.routine(linked.linkedRoutine).updatedAt == at(10))
    }

    // MARK: Refused and failed

    @Test("An empty name is refused with the editor's message, and the stored name stays")
    func emptyNameIsRefused() async throws {
        let world = try World(now: t0)
        let id = try await capstone(world)
        let before = Fields(try world.project(id))
        let trust = try world.trustCount()
        let detail = ProjectDetailViewModel(context: world.context, project: try world.project(id), owner: world.owner)

        for empty in ["", "  \n "] {
            #expect(!(await world.list.edit(detail.project, .title(empty), at: at(10))))
            #expect(world.list.alert?.message == "프로젝트 제목을 입력해 주세요.")
            world.list.clearAlert()
        }

        detail.refresh()
        #expect(detail.project.title == "인공지능종합설계", "The detail reads the stored name")
        #expect(Fields(try world.project(id)) == before)
        #expect(try world.project(id).updatedAt == t0)
        #expect(try world.trustCount() == trust)
    }

    @Test("A failed save shows the editor's message and leaves what is stored")
    func failedSaveLeavesTheStoredValue() async throws {
        let world = try World(now: t0)
        let id = try await capstone(world)
        let before = Fields(try world.project(id))
        let trust = try world.trustCount()
        let detail = ProjectDetailViewModel(context: world.context, project: try world.project(id), owner: world.owner)
        // 건강 is archived somewhere else while the screen is open, so the menu still lists it.
        world.health.archivedAt = at(5)
        try world.context.save()

        #expect(!(await world.list.edit(detail.project, .lifeArea(world.health.id), at: at(10))))

        #expect(world.list.alert?.message == "보관된 카테고리에는 프로젝트를 둘 수 없어요. 카테고리를 먼저 복원해 주세요.")
        detail.refresh()
        #expect(detail.project.lifeArea?.id == world.study.id, "The detail reads the stored 카테고리")
        #expect(Fields(try world.project(id)) == before)
        #expect(try world.trustCount() == trust)
    }

    // MARK: The level (step 1 S6)

    private func level(_ strength: CommitmentStrength, _ role: CommitmentRole) -> CommitmentPolicy {
        CommitmentPolicy(strength: strength, role: role, horizon: .weekly, allocationTarget: .none)
    }

    @Test("분류 offers the six in order, and each writes the pair and keeps a row only for 반드시 or 여유")
    func eachLevelWritesThePairAndTheRow() async throws {
        #expect(ProjectLevel.allCases.map(\.koreanName) == ["반드시", "집중", "유지", "여유", "보류", "완료"])
        let world = try World(now: t0)
        let id = try await capstone(world)
        let source = CommitmentSource.project(projectID: id)
        // In this order, so each step leaves the one before it.
        let steps: [(ProjectLevel, ProjectStatus, PaceState, CommitmentPolicy?, String)] = [
            (.required, .active, .frontline, level(.required, .focus), "반드시 is 집중's pair with a row"),
            (.focus, .active, .frontline, nil, "Off 반드시 to 집중, the row goes"),
            (.optional, .active, .maintenance, level(.optional, .maintain), "여유 is 유지's pair with a row"),
            (.required, .active, .frontline, level(.required, .focus), "From 여유 to 반드시, the row is replaced"),
            (.onHold, .paused, .frontline, nil, "보류 keeps its pace, and the row goes"),
            (.optional, .active, .maintenance, level(.optional, .maintain), "From 보류 straight to 여유"),
            (.completed, .completed, .maintenance, nil, "완료 keeps its pace, and the row goes"),
            (.maintenance, .active, .maintenance, nil, "From 완료 to 유지"),
        ]
        for (index, (picked, status, pace, policy, note)) in steps.enumerated() {
            let trust = try world.trustCount()
            #expect(await world.list.edit(try world.project(id), .classification(picked), at: at(10 + index)), "\(note)")
            #expect(world.list.alert == nil, "\(note)")
            let project = try world.project(id)
            #expect(project.status == status, "\(note)")
            #expect(project.paceState == pace, "\(note)")
            #expect(try await storedDefaultRow(of: source, in: world.persistence)?.policy == policy, "\(note)")
            #expect(world.list.level(of: project) == picked, "\(note): the detail and the list read it")
            #expect(try world.trustCount() > trust, "\(note): the change is in the 변경 기록")
            // The rest of what the project stores is kept.
            #expect(project.title == "인공지능종합설계", "\(note)")
            #expect(project.outcome == "기대 결과", "\(note)")
        }
    }

    @Test("Choosing the level stored writes nothing, and a change of anything else keeps the row")
    func theRowStaysUntilTheLevelChanges() async throws {
        let world = try World(now: t0)
        let id = try await capstone(world)
        let source = CommitmentSource.project(projectID: id)
        #expect(await world.list.edit(try world.project(id), .classification(.required), at: at(5)))
        let row = try #require(try await storedDefaultRow(of: source, in: world.persistence))
        let trust = try world.trustCount()

        #expect(await world.list.edit(try world.project(id), .classification(.required), at: at(6)))
        #expect(try world.project(id).updatedAt == at(5), "반드시 again writes nothing")
        #expect(try world.trustCount() == trust)

        let others: [ProjectInPlaceEdit] = [
            .title("논문 투고 준비"), .lifeArea(world.health.id), .activityCategory(nil),
            .deadline(nil), .deadline(at(60 * 24 * 40)), .notes("새 메모"),
        ]
        for (index, change) in others.enumerated() {
            #expect(await world.list.edit(try world.project(id), change, at: at(10 + index)), "\(change)")
            #expect(try await storedDefaultRow(of: source, in: world.persistence) == row, "\(change) keeps the row")
            #expect(world.list.level(of: try world.project(id)) == .required, "\(change)")
        }
        // So does the editor's save that leaves the 분류 as it is.
        var draft = world.list.draft(for: try world.project(id))
        #expect(draft.level == .required)
        draft.title = "편집에서 고친 이름"
        #expect(await world.list.updateProject(try world.project(id), from: draft, at: at(30)))
        #expect(try await storedDefaultRow(of: source, in: world.persistence) == row)
        #expect(try world.project(id).paceState == .frontline)
    }

    @Test("A 분류 change that fails writes nothing: not the pair, the row, or the 변경 기록")
    func aFailedLevelChangeWritesNothing() async throws {
        let world = try World(now: t0)
        let id = try await capstone(world)
        let source = CommitmentSource.project(projectID: id)
        #expect(await world.list.edit(try world.project(id), .classification(.required), at: at(5)))
        let row = try #require(try await storedDefaultRow(of: source, in: world.persistence))
        let before = Fields(try world.project(id))
        let trust = try world.trustCount()
        let failing = ProjectListViewModel(
            context: world.context,
            owner: ScheduleStoreActor(modelContainer: world.persistence.container, beforeSave: { throw LevelSaveFailure() })
        )

        for picked in ProjectLevel.allCases where picked != .required {
            #expect(!(await failing.edit(try world.project(id), .classification(picked), at: at(10))), "\(picked)")
            #expect(failing.alert?.message == ProjectErrorPresentation.genericSaveFailure, "\(picked)")
            failing.clearAlert()
            #expect(Fields(try world.project(id)) == before, "\(picked)")
            #expect(try world.project(id).updatedAt == at(5), "\(picked)")
            #expect(try await storedDefaultRow(of: source, in: world.persistence) == row, "\(picked)")
            #expect(try world.trustCount() == trust, "\(picked)")
        }
        // A new project at 반드시 that fails is not made, and neither is its row.
        var draft = ProjectEditorDraft(title: "새 프로젝트", lifeAreaID: world.study.id)
        draft.level = .required
        #expect(!(await failing.createProject(from: draft, at: at(20))))
        #expect(try world.fresh.fetch(FetchDescriptor<Project>()).map(\.title) == ["인공지능종합설계"])
        #expect(try world.trustCount() == trust)
    }

    // MARK: The 세부 카테고리 menu

    @Test("The 세부 카테고리 row is shown when the 카테고리 has any or the project keeps one")
    func activityCategoryMenu() async throws {
        let world = try World(now: t0)
        let owner = world.owner
        let withReading = try await capstone(world)
        let withNone = try await owner.createProject(
            values: values("없는 프로젝트", area: world.study), at: t0
        ).id
        let inHealth = try await owner.createProject(
            values: values("걷기 프로젝트", area: world.health), at: t0
        ).id
        let old = Project(
            title: "옛 프로젝트", status: .active, paceState: .frontline, lifeArea: world.study,
            activityCategory: world.retired, createdAt: t0
        )
        world.context.insert(old)
        try world.context.save()

        // The 카테고리 has active 세부 카테고리: the row is there and says 없음, or the name.
        var menu = ProjectActivityCategoryMenu(
            project: try world.project(withNone), activeChoices: world.list.categories(in: world.study.id)
        )
        #expect(menu.isShown)
        #expect(menu.value == "없음")
        #expect(menu.currentID == nil)
        #expect(menu.choices.map(\.title) == ["독서", "글쓰기"])

        menu = ProjectActivityCategoryMenu(
            project: try world.project(withReading), activeChoices: world.list.categories(in: world.study.id)
        )
        #expect(menu.value == "독서")
        #expect(menu.currentID == world.reading.id)

        // 건강 has one too; take it away and the row goes, with nothing kept.
        menu = ProjectActivityCategoryMenu(
            project: try world.project(inHealth), activeChoices: world.list.categories(in: world.health.id)
        )
        #expect(menu.isShown)
        menu = ProjectActivityCategoryMenu(project: try world.project(inHealth), activeChoices: [])
        #expect(!menu.isShown, "No 세부 카테고리 to pick and none kept")

        // One archived since stays, last, and reads 보관됨. It shows even with nothing else to pick.
        menu = ProjectActivityCategoryMenu(
            project: try world.project(old.id), activeChoices: world.list.categories(in: world.study.id)
        )
        #expect(menu.isShown)
        #expect(menu.value == "옛 세부 · 보관됨")
        #expect(menu.currentID == world.retired.id)
        #expect(menu.choices.map(\.title) == ["독서", "글쓰기", "옛 세부 · 보관됨"])
        menu = ProjectActivityCategoryMenu(project: try world.project(old.id), activeChoices: [])
        #expect(menu.isShown)
        #expect(menu.choices.map(\.title) == ["옛 세부 · 보관됨"])

        // It may stay: choosing it again writes nothing, and choosing another replaces it.
        #expect(await world.list.edit(try world.project(old.id), .activityCategory(world.retired.id), at: at(5)))
        #expect(try world.project(old.id).updatedAt == t0)
        #expect(await world.list.edit(try world.project(old.id), .activityCategory(world.reading.id), at: at(6)))
        #expect(try world.project(old.id).activityCategory?.id == world.reading.id)
    }
}

private struct LevelSaveFailure: Error {}
