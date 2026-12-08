import Foundation
import SwiftData
import Testing
@testable import Marune

/// A task's detail changes it in place (2026-11-22): each row is the store path that already owns
/// that change, made against the version the detail read, so the rules of the editor, the status,
/// the 카테고리, and the project move hold. One change writes one field, picking what is stored writes
/// nothing, a stale detail is refused, and a failed write leaves what is stored.
@MainActor
@Suite("A task changes in place from its detail")
struct WorkItemInPlaceEditTests {
    private let t0 = Date(timeIntervalSince1970: 1_788_500_000)

    private func at(_ minutes: Int) -> Date { t0.addingTimeInterval(Double(minutes) * 60) }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    private func date(_ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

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
        let reader: StandaloneWorkItemManagementReader
        let writer: WorkItemDetailWriter

        init(now: Date, calendar: Calendar) throws {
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
            reader = StandaloneWorkItemManagementReader(container: persistence.container)
            writer = WorkItemDetailWriter(owner: owner, calendar: calendar)
        }

        /// A new context each time, so what is read is what was saved.
        var fresh: ModelContext { ModelContext(persistence.container) }

        func item(_ id: UUID) throws -> WorkItem {
            try #require(try fresh.fetch(FetchDescriptor<WorkItem>()).first { $0.id == id })
        }

        func trustCount() throws -> Int {
            try fresh.fetchCount(FetchDescriptor<PlanningTrustEvent>())
        }

        func detail(_ id: UUID, now: Date) throws -> StandaloneWorkItemManagementReader.Detail {
            try #require(try reader.detail(for: id, now: now))
        }
    }

    /// Everything the editor path of a task writes, as it is stored.
    private struct Fields: Equatable {
        var title: String
        var notes: String?
        var status: WorkItemStatus
        var completedAt: Date?
        var estimatedMinutes: Int?
        var isCritical: Bool
        var deadline: WorkItemDeadline
        var projectID: UUID?
        var lifeAreaID: UUID?
        var categoryID: UUID?
        var sortOrder: Int
        var updatedAt: Date

        init(_ item: WorkItem) {
            title = item.title
            notes = item.notes
            status = item.status
            completedAt = item.completedAt
            estimatedMinutes = item.estimatedMinutes
            isCritical = item.isCritical
            deadline = item.deadline
            projectID = item.project?.id
            lifeAreaID = item.effectiveLifeArea?.id
            categoryID = item.effectiveActivityCategory?.id
            sortOrder = item.sortOrder
            updatedAt = item.updatedAt
        }
    }

    private func task(
        _ world: World,
        _ title: String = "과제",
        in area: LifeArea? = nil,
        category: ActivityCategory? = nil,
        status: WorkItemStatus = .notStarted,
        minutes: Int? = nil,
        critical: Bool = false,
        notes: String? = nil,
        deadline: WorkItemDeadline = .none
    ) async throws -> UUID {
        try await world.owner.createWorkItem(
            values: WorkItemWriteValues(
                title: title, notes: notes, status: status, estimatedMinutes: minutes,
                isCritical: critical, deadline: deadline,
                placement: .standalone(lifeAreaID: (area ?? world.study).id)
            ),
            standaloneActivityCategoryID: category?.id,
            at: t0
        ).id
    }

    private func project(
        _ world: World,
        _ title: String,
        in area: LifeArea? = nil,
        category: ActivityCategory? = nil,
        status: ProjectStatus = .active,
        pace: PaceState = .frontline
    ) async throws -> UUID {
        try await world.owner.createProject(
            values: ProjectWriteValues(
                title: title, notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
                status: status, paceState: pace, lifeAreaID: (area ?? world.study).id,
                activityCategoryID: category?.id
            ),
            at: t0
        ).id
    }

    private func step(
        _ world: World, _ title: String = "단계", in projectID: UUID, status: WorkItemStatus = .notStarted
    ) async throws -> UUID {
        try await world.owner.createWorkItem(
            values: WorkItemWriteValues(
                title: title, notes: nil, status: status, estimatedMinutes: nil, isCritical: false,
                deadline: .none, placement: .project(projectID: projectID)
            ),
            at: t0
        ).id
    }

    /// Reads the detail as it is stored now and makes `edit` on it, as the screen does.
    private func edit(
        _ world: World, _ edit: WorkItemInPlaceEdit, on id: UUID, minutes: Int = 10
    ) async throws {
        let detail = try world.detail(id, now: at(minutes))
        try await world.writer.apply(edit, to: detail, id: id, at: at(minutes))
    }

    // MARK: One change writes one field

    @Test("Each change writes only its own field and keeps the others")
    func eachChangeWritesOnlyItsField() async throws {
        let world = try World(now: t0, calendar: calendar)
        let day = date(9, 20)
        let table: [(String, WorkItemInPlaceEdit, (inout Fields) -> Void)] = [
            ("이름", .title(" 새 이름 "), { $0.title = "새 이름" }),
            ("시작 전", .stage(.notStarted), { $0.status = .notStarted }),
            ("보류", .stage(.onHold), { $0.status = .blocked }),
            ("완료", .stage(.completed), { $0.status = .completed; $0.completedAt = self.at(10) }),
            ("마감 날", .deadlineDay(day), {
                $0.deadline = (try? WorkItemDeadline.dateOnly(localDateKey: "2026-09-20", timeZoneIdentifier: "Asia/Seoul"))!
            }),
            ("예상 시간", .estimatedMinutes(90), { $0.estimatedMinutes = 90 }),
            ("예상 시간 없음", .estimatedMinutes(nil), { $0.estimatedMinutes = nil }),
            ("핵심 할 일", .isCritical(false), { $0.isCritical = false }),
            ("메모", .notes(" 새 메모\n"), { $0.notes = "새 메모" }),
            ("메모 비우기", .notes("  "), { $0.notes = nil }),
            ("세부 카테고리", .activityCategory(world.writing.id), { $0.categoryID = world.writing.id }),
            ("세부 카테고리 없음", .activityCategory(nil), { $0.categoryID = nil }),
        ]
        for (name, change, expectation) in table {
            let id = try await task(
                world, "과제", category: world.reading, status: .inProgress, minutes: 45, critical: true,
                notes: "메모"
            )
            let before = Fields(try world.item(id))
            try await edit(world, change, on: id)
            var expected = before
            expectation(&expected)
            expected.updatedAt = at(10)
            #expect(Fields(try world.item(id)) == expected, "\(name)")
        }
    }

    @Test("Picking what is stored writes nothing: no new version and no Trust event")
    func pickingWhatIsStoredWritesNothing() async throws {
        let world = try World(now: t0, calendar: calendar)
        let day = date(9, 20)
        let stored = try WorkItemDeadline.dateOnly(localDateKey: "2026-09-20", timeZoneIdentifier: "Asia/Seoul")
        let id = try await task(
            world, "과제", category: world.reading, status: .inProgress, minutes: 45, critical: true,
            notes: "메모", deadline: stored
        )
        let before = Fields(try world.item(id))
        let trust = try world.trustCount()
        for same: WorkItemInPlaceEdit in [
            .title("과제"), .title("  과제  "), .stage(.inProgress), .lifeArea(world.study.id),
            .activityCategory(world.reading.id), .project(nil), .deadlineDay(day),
            .deadlineDay(date(9, 20, 23, 30)), .estimatedMinutes(45), .isCritical(true), .notes("메모"),
        ] {
            try await edit(world, same, on: id)
            #expect(Fields(try world.item(id)) == before, "\(same)")
        }
        #expect(try world.trustCount() == trust)
    }

    // MARK: 상태

    @Test("The four stages go through the status path, and 보류 keeps a stored 막힘 or 제외")
    func theFourStages() async throws {
        let world = try World(now: t0, calendar: calendar)
        let id = try await task(world)

        try await edit(world, .stage(.inProgress), on: id, minutes: 1)
        #expect(try world.item(id).status == .inProgress)
        try await edit(world, .stage(.onHold), on: id, minutes: 2)
        #expect(try world.item(id).status == .blocked, "보류 stores 막힘")
        try await edit(world, .stage(.completed), on: id, minutes: 3)
        let completed = try world.item(id)
        #expect(completed.status == .completed && completed.completedAt == at(3))
        try await edit(world, .stage(.notStarted), on: id, minutes: 4)
        let reopened = try world.item(id)
        #expect(reopened.status == .notStarted && reopened.completedAt == nil)

        // A task stored as 제외 reads 보류, and picking 보류 for it writes nothing.
        let excluded = try await task(world, "뺀 일", status: .excluded)
        let trust = try world.trustCount()
        let version = try world.item(excluded).updatedAt
        try await edit(world, .stage(.onHold), on: excluded, minutes: 5)
        #expect(try world.item(excluded).status == .excluded)
        #expect(try world.item(excluded).updatedAt == version)
        #expect(try world.trustCount() == trust)
        // Any other stage reopens it.
        try await edit(world, .stage(.inProgress), on: excluded, minutes: 6)
        #expect(try world.item(excluded).status == .inProgress)
    }

    // MARK: 카테고리 and 세부 카테고리

    @Test("A task with no project changes its 카테고리 and 세부 카테고리 through their own paths")
    func categoryAndSubcategory() async throws {
        let world = try World(now: t0, calendar: calendar)
        let id = try await task(world, category: world.reading)

        try await edit(world, .activityCategory(world.writing.id), on: id, minutes: 1)
        #expect(try world.item(id).standaloneActivityCategory?.id == world.writing.id)

        // A new 카테고리 drops the 세부 카테고리, which belonged to the old one.
        try await edit(world, .lifeArea(world.health.id), on: id, minutes: 2)
        let moved = try world.item(id)
        #expect(moved.standaloneLifeArea?.id == world.health.id)
        #expect(moved.standaloneActivityCategory == nil)

        // An archived 카테고리 is refused, and nothing is written.
        let inHealth = Fields(try world.item(id))
        await #expect(throws: DomainValidationError.cannotAssignWorkItemToArchivedLifeArea) {
            try await edit(world, .lifeArea(world.archived.id), on: id, minutes: 3)
        }
        #expect(Fields(try world.item(id)) == inHealth)

        // So are an archived 세부 카테고리 and one of another 카테고리.
        try await edit(world, .lifeArea(world.study.id), on: id, minutes: 4)
        let inStudy = Fields(try world.item(id))
        await #expect(throws: DomainValidationError.cannotAssignArchivedActivityCategory) {
            try await edit(world, .activityCategory(world.retired.id), on: id, minutes: 5)
        }
        await #expect(throws: DomainValidationError.activityCategoryLifeAreaMismatch) {
            try await edit(world, .activityCategory(world.walking.id), on: id, minutes: 6)
        }
        #expect(Fields(try world.item(id)) == inStudy)
    }

    @Test("A task in a project shows its project's 카테고리 and 세부 카테고리, with nothing to pick")
    func aProjectTasksCategoryIsItsProjects() async throws {
        let world = try World(now: t0, calendar: calendar)
        let capstone = try await project(world, "인공지능종합설계", category: world.reading)
        let id = try await step(world, in: capstone)
        let detail = try world.detail(id, now: at(1))

        #expect(detail.projectID == capstone)
        #expect(detail.projectTitle == "인공지능종합설계")
        #expect(detail.lifeAreaID == world.study.id)
        #expect(detail.lifeArea?.name == "학업")
        #expect(detail.activityCategoryID == world.reading.id)
        #expect(detail.activityCategoryName == "독서")
        #expect(detail.activityCategoryChoices.isEmpty, "A project's 할 일 has no 세부 카테고리 of its own")
        #expect(detail.placement == .project(projectID: capstone))

        // The store refuses what the screen does not offer.
        await #expect(throws: WorkItemDomainError.invalidOwnership) {
            try await edit(world, .lifeArea(world.health.id), on: id)
        }
        await #expect(throws: WorkItemDomainError.invalidOwnership) {
            try await edit(world, .activityCategory(world.writing.id), on: id)
        }

        // A task of its own reads its own.
        let own = try await task(world, "혼자", category: world.writing)
        let ownDetail = try world.detail(own, now: at(1))
        #expect(ownDetail.projectID == nil && ownDetail.placement == .standalone(lifeAreaID: world.study.id))
        #expect(ownDetail.activityCategoryID == world.writing.id)
        #expect(ownDetail.activityCategoryChoices.map(\.name) == ["독서", "글쓰기"])
    }

    // MARK: 프로젝트

    @Test("The 프로젝트 menu offers 없음, the projects a new link may take, and the one the task keeps")
    func projectChoices() async throws {
        let world = try World(now: t0, calendar: calendar)
        let focus = try await project(world, "집중 프로젝트")
        let maintenance = try await project(world, "유지 프로젝트", pace: .maintenance)
        let onHold = try await project(world, "보류 프로젝트", status: .paused)
        let done = try await project(world, "끝난 프로젝트", status: .completed)
        let gone = try await project(world, "보관한 프로젝트")
        _ = try await world.owner.archiveProject(id: gone, at: t0)

        let own = try await task(world)
        #expect(try world.detail(own, now: at(1)).projectChoices.map(\.id) == [focus, maintenance, onHold])

        // A task that keeps a 완료 project is offered it last, so it can stay.
        let finished = try await step(world, in: done)
        let choices = try world.detail(finished, now: at(1)).projectChoices
        #expect(choices.map(\.id) == [focus, maintenance, onHold, done])
        #expect(choices.last?.pickerTitle == "끝난 프로젝트 · 완료")
    }

    @Test("Moving a task into a project, to another, and out goes through the move path")
    func movingBetweenProjects() async throws {
        let world = try World(now: t0, calendar: calendar)
        let capstone = try await project(world, "인공지능종합설계", category: world.reading)
        let walks = try await project(world, "걷기 계획", in: world.health, category: world.walking)
        let id = try await task(world, in: world.study, category: world.writing)

        // Into a project: its 카테고리 and 세부 카테고리 are the project's, and the task keeps its id.
        try await edit(world, .project(capstone), on: id, minutes: 1)
        var moved = try world.item(id)
        #expect(moved.project?.id == capstone && moved.standaloneLifeArea == nil)
        #expect(moved.effectiveLifeArea?.id == world.study.id)
        #expect(moved.effectiveActivityCategory?.id == world.reading.id)
        #expect(moved.standaloneActivityCategory == nil)

        // To another project, in another 카테고리.
        try await edit(world, .project(walks), on: id, minutes: 2)
        moved = try world.item(id)
        #expect(moved.project?.id == walks)
        #expect(moved.effectiveLifeArea?.id == world.health.id)
        #expect(moved.effectiveActivityCategory?.id == world.walking.id)

        // Out of the project: a task of its own in the 카테고리 it has, without the project's 세부 카테고리.
        try await edit(world, .project(nil), on: id, minutes: 3)
        moved = try world.item(id)
        #expect(moved.project == nil)
        #expect(moved.standaloneLifeArea?.id == world.health.id)
        #expect(moved.standaloneActivityCategory == nil)
        #expect(moved.status == .notStarted)
    }

    @Test("A project that is archived is refused, and the task stays where it is")
    func movingIntoAnArchivedProjectIsRefused() async throws {
        let world = try World(now: t0, calendar: calendar)
        let gone = try await project(world, "보관한 프로젝트")
        _ = try await world.owner.archiveProject(id: gone, at: t0)
        let id = try await task(world)
        let before = Fields(try world.item(id))
        await #expect(throws: DomainValidationError.cannotAssignWorkItemToArchivedProject) {
            try await edit(world, .project(gone), on: id)
        }
        #expect(Fields(try world.item(id)) == before)
    }

    // MARK: 마감

    @Test("A day picked on the 마감 row gives a date-only deadline, and a deadline with a time keeps its time")
    func deadlineKinds() async throws {
        let world = try World(now: t0, calendar: calendar)

        // No deadline, then a date-only one, then another day, then none.
        let id = try await task(world)
        try await edit(world, .deadlineDay(date(9, 20, 3, 0)), on: id, minutes: 1)
        #expect(try world.item(id).deadline
            == (try WorkItemDeadline.dateOnly(localDateKey: "2026-09-20", timeZoneIdentifier: "Asia/Seoul")))
        try await edit(world, .deadlineDay(date(9, 25)), on: id, minutes: 2)
        #expect(try world.item(id).deadline
            == (try WorkItemDeadline.dateOnly(localDateKey: "2026-09-25", timeZoneIdentifier: "Asia/Seoul")))
        try await edit(world, .deadlineDay(nil), on: id, minutes: 3)
        #expect(try world.item(id).deadline == .none)

        // A deadline with a time keeps the time when the day changes, and 마감 없애기 takes it away.
        let exact = try await task(world, "시각 마감", deadline: .exactDateTime(date(9, 18, 14, 30)))
        try await edit(world, .deadlineDay(date(9, 22, 9, 0)), on: exact, minutes: 4)
        #expect(try world.item(exact).deadline == .exactDateTime(date(9, 22, 14, 30)))
        try await edit(world, .deadlineDay(nil), on: exact, minutes: 5)
        #expect(try world.item(exact).deadline == .none)
    }

    @Test("The picker's day is the deadline's own day, and a deadline reads as its date, with its time when it has one")
    func theCalendarsDayAndTheRowsText() throws {
        let calendar = self.calendar
        let dateOnly = try WorkItemDeadline.dateOnly(localDateKey: "2026-12-15", timeZoneIdentifier: "Asia/Seoul")
        #expect(WorkItemDeadlineEditing.selectedDay(of: .none, calendar: calendar) == nil)
        #expect(WorkItemDeadlineEditing.selectedDay(of: dateOnly, calendar: calendar) == date(12, 15))
        let exact = WorkItemDeadline.exactDateTime(date(12, 15, 14, 30))
        #expect(WorkItemDeadlineEditing.selectedDay(of: exact, calendar: calendar) == date(12, 15, 14, 30))

        #expect(ReflectDateText.deadline(dateOnly, calendar: calendar, referenceYear: 2026) == "12월 15일")
        #expect(ReflectDateText.deadline(exact, calendar: calendar, referenceYear: 2026) == "12월 15일 14:30")
        #expect(ReflectDateText.deadline(.none, calendar: calendar, referenceYear: 2026) == nil)

        // The date-only deadline of a day is the one the + form makes, in the zone of the calendar.
        #expect(try WorkItemDeadline.dateOnly(on: date(12, 15, 23, 59), calendar: calendar) == dateOnly)
        #expect(try WorkItemDeadlineEditing.picking(date(12, 20), over: .none, calendar: calendar)
            == (try WorkItemDeadline.dateOnly(localDateKey: "2026-12-20", timeZoneIdentifier: "Asia/Seoul")))
        #expect(try WorkItemDeadlineEditing.picking(date(12, 20, 1, 0), over: exact, calendar: calendar)
            == .exactDateTime(date(12, 20, 14, 30)))
    }

    // MARK: 예상 시간

    /// Every quarter hour from 15 minutes to 4 hours since step 1 S12 (the eight of 2026-11-22 were 15,
    /// 30, 45, 60, 90, 120, 180, and 240).
    @Test("The 예상 시간 menu lists the lengths, and the stored one when it is not among them")
    func estimateChoices() {
        let quarters = Array(stride(from: 15, through: 240, by: 15))
        #expect(WorkItemEstimateChoices.standard == quarters)
        #expect(WorkItemEstimateChoices.lengths(including: nil) == WorkItemEstimateChoices.standard)
        #expect(WorkItemEstimateChoices.lengths(including: 60) == WorkItemEstimateChoices.standard)
        #expect(WorkItemEstimateChoices.lengths(including: 75) == WorkItemEstimateChoices.standard)
        #expect(WorkItemEstimateChoices.lengths(including: 50) == [15, 30, 45, 50] + quarters.dropFirst(3))
        #expect(WorkItemEstimateChoices.lengths(including: 5) == [5] + quarters)
        #expect(WorkItemEstimateChoices.lengths(including: 300) == quarters + [300])
        #expect(WorkItemEstimateChoices.text(nil) == "없음")
        #expect(WorkItemEstimateChoices.text(90) == "90분")
    }

    // MARK: The full editor, 삭제, and a stale detail

    @Test("The full editor saves its four fields in one write and keeps the rest of the task")
    func theEditorSaves() async throws {
        let world = try World(now: t0, calendar: calendar)
        let stored = try WorkItemDeadline.dateOnly(localDateKey: "2026-09-20", timeZoneIdentifier: "Asia/Seoul")
        let id = try await task(
            world, "과제", category: world.reading, status: .inProgress, minutes: 45, critical: true,
            notes: "메모", deadline: stored
        )
        let detail = try world.detail(id, now: at(1))
        try await world.writer.saveEditor(
            WorkItemEditorValues(title: " 새 과제 ", notes: "새 메모", estimatedMinutes: 90, isCritical: false),
            over: detail, id: id, at: at(1)
        )
        let after = try world.item(id)
        #expect(after.title == "새 과제" && after.notes == "새 메모")
        #expect(after.estimatedMinutes == 90 && after.isCritical == false)
        #expect(after.status == .inProgress && after.deadline == stored)
        #expect(after.standaloneActivityCategory?.id == world.reading.id && after.updatedAt == at(1))

        // An empty name is refused with the rename's words, and nothing is written.
        let before = Fields(try world.item(id))
        await #expect(throws: DomainValidationError.workItemTitleMustNotBeEmpty) {
            try await edit(world, .title("   "), on: id, minutes: 2)
        }
        #expect(Fields(try world.item(id)) == before)
        #expect(DomainErrorPresentation.message(for: .workItemTitleMustNotBeEmpty) == "할 일 제목을 입력해 주세요.")
    }

    @Test("삭제 deletes the task, and a stale detail is refused and writes nothing")
    func deleteAndAStaleDetail() async throws {
        let world = try World(now: t0, calendar: calendar)
        let id = try await task(world, "지울 과제")
        let stale = try world.detail(id, now: at(1))
        // Another change lands first, so the detail the screen holds is the old version.
        try await edit(world, .isCritical(true), on: id, minutes: 2)
        let before = Fields(try world.item(id))
        await #expect(throws: DomainValidationError.staleWorkItem(id)) {
            try await world.writer.apply(.estimatedMinutes(30), to: stale, id: id, at: at(3))
        }
        await #expect(throws: DomainValidationError.staleWorkItem(id)) {
            try await world.writer.delete(stale, id: id, at: at(3))
        }
        #expect(Fields(try world.item(id)) == before)

        try await world.writer.delete(try world.detail(id, now: at(4)), id: id, at: at(4))
        #expect(try world.fresh.fetch(FetchDescriptor<WorkItem>()).contains { $0.id == id } == false)
    }

    // MARK: The lists

    @Test("관리 › 할 일 keeps a task on hold in the open list, marked 보류, and only 완료 is in the done one")
    func theListsKeepATaskOnHold() async throws {
        let world = try World(now: t0, calendar: calendar)
        _ = try await task(world, "시작 전 과제")
        _ = try await task(world, "막힌 과제", status: .blocked)
        _ = try await task(world, "뺀 과제", status: .excluded)
        _ = try await task(world, "끝낸 과제", status: .completed)

        let rows = try world.reader.rows()
        #expect(Set(rows.map(\.title)) == ["시작 전 과제", "막힌 과제", "뺀 과제"])
        #expect(rows.first { $0.title == "막힌 과제" }?.status.koreanName == "보류")
        #expect(rows.first { $0.title == "뺀 과제" }?.status.koreanName == "보류")
        #expect(try world.reader.doneRows().map(\.title) == ["끝낸 과제"])
    }
}
