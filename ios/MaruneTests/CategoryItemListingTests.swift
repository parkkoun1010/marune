import Foundation
import SwiftData
import Testing
@testable import Marune

/// What 관리 › 카테고리 lists under each 카테고리: the grouping, the order, the finished filter, the
/// badge words, the counts, and the two empty states. The rules are pure, so the sources here are
/// plain values.
@Suite("Category item listing")
struct CategoryItemListingTests {
    private let area = UUID()
    private let otherArea = UUID()
    private let composing = UUID()
    private let recording = UUID()

    private func project(
        _ title: String,
        area: UUID? = nil,
        category: UUID? = nil,
        status: ProjectStatus = .active,
        isArchived: Bool = false,
        sortOrder: Int = 0,
        steps: Int = 0
    ) -> CategoryItemSources.ProjectSource {
        CategoryItemSources.ProjectSource(
            id: UUID(), title: title, lifeAreaID: area ?? self.area, activityCategoryID: category,
            status: status, isArchived: isArchived, sortOrder: sortOrder, stepCount: steps
        )
    }

    private func task(
        _ title: String,
        area: UUID? = nil,
        category: UUID? = nil,
        status: WorkItemStatus = .notStarted,
        sortOrder: Int = 0
    ) -> CategoryItemSources.TaskSource {
        CategoryItemSources.TaskSource(
            id: UUID(), title: title, lifeAreaID: area ?? self.area, activityCategoryID: category,
            status: status, sortOrder: sortOrder
        )
    }

    private func routine(
        _ title: String,
        area: UUID? = nil,
        category: UUID? = nil,
        isArchived: Bool = false,
        sortOrder: Int = 0,
        perWeek: Int = 3,
        minutes: Int? = 30
    ) -> CategoryItemSources.RoutineSource {
        CategoryItemSources.RoutineSource(
            id: UUID(), title: title, lifeAreaID: area ?? self.area, activityCategoryID: category,
            isArchived: isArchived, sortOrder: sortOrder, targetOccurrencesPerWeek: perWeek,
            normalMinutes: minutes
        )
    }

    private func listing(
        _ sources: CategoryItemSources,
        categories: [UUID] = [],
        showsFinished: Bool = false
    ) -> CategoryItemListing {
        CategoryItemListingCalculator().listing(
            lifeAreaID: area, categoryIDs: categories, sources: sources, showsFinished: showsFinished
        )
    }

    private func titles(_ rows: [CategoryItemRow]) -> [String] { rows.map(\.title) }

    // MARK: what belongs to a 카테고리

    @Test("a 카테고리 lists its own projects, tasks, and routines: projects first, then tasks, then routines")
    func blockOrderIsProjectsTasksRoutines() {
        let sources = CategoryItemSources(
            projects: [project("프로젝트 나"), project("프로젝트 가")],
            tasks: [task("할 일 나"), task("할 일 가")],
            routines: [routine("루틴 나"), routine("루틴 가")]
        )
        let result = listing(sources)
        #expect(titles(result.items) == [
            "프로젝트 가", "프로젝트 나", "할 일 가", "할 일 나", "루틴 가", "루틴 나",
        ])
        #expect(result.items.map(\.kind) == [.project, .project, .task, .task, .routine, .routine])
    }

    @Test("an item of another 카테고리, and an item with none, is not listed")
    func otherAreasItemsAreLeftOut() {
        let sources = CategoryItemSources(
            projects: [project("여기"), project("저기", area: otherArea)],
            tasks: [task("여기 할 일"), task("저기 할 일", area: otherArea)],
            routines: [routine("여기 루틴"), routine("저기 루틴", area: otherArea)]
        )
        #expect(titles(listing(sources).items) == ["여기", "여기 할 일", "여기 루틴"])

        var unassigned = sources
        unassigned.projects.append(CategoryItemSources.ProjectSource(
            id: UUID(), title: "카테고리 없음", lifeAreaID: nil, status: .active,
            isArchived: false, sortOrder: 0, stepCount: 0
        ))
        #expect(titles(listing(unassigned).items) == ["여기", "여기 할 일", "여기 루틴"])
    }

    @Test("inside a type the order is sortOrder, then title, then id")
    func orderInsideAType() {
        let low = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let high = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        func source(_ id: UUID, _ title: String, _ order: Int) -> CategoryItemSources.ProjectSource {
            CategoryItemSources.ProjectSource(
                id: id, title: title, lifeAreaID: area, status: .active, isArchived: false,
                sortOrder: order, stepCount: 0
            )
        }
        let sources = CategoryItemSources(projects: [
            source(high, "같은 이름", 1),
            source(low, "같은 이름", 1),
            source(UUID(), "나", 1),
            source(UUID(), "가", 2),
            source(UUID(), "다", 0),
        ])
        let result = listing(sources).items
        #expect(titles(result) == ["다", "같은 이름", "같은 이름", "나", "가"])
        #expect(result[1].id == low)
        #expect(result[2].id == high)
    }

    // MARK: 세부 카테고리

    @Test("a routine whose 세부 카테고리 is an active one of the 카테고리 is listed under it, and every other item is not")
    func routinesNestUnderTheirCategory() {
        let archivedCategory = UUID()
        let foreignCategory = UUID()
        let sources = CategoryItemSources(
            projects: [project("프로젝트")],
            tasks: [task("할 일")],
            routines: [
                routine("작곡 루틴 나", category: composing, sortOrder: 1),
                routine("작곡 루틴 가", category: composing, sortOrder: 0),
                routine("녹음 루틴", category: recording),
                routine("보관한 세부 카테고리의 루틴", category: archivedCategory),
                routine("다른 카테고리의 세부 카테고리 루틴", category: foreignCategory),
                routine("세부 카테고리 없는 루틴"),
            ]
        )
        // Only the two given categories are active ones of this 카테고리.
        let result = listing(sources, categories: [recording, composing])

        #expect(titles(result.items) == [
            "프로젝트", "할 일",
            "다른 카테고리의 세부 카테고리 루틴", "보관한 세부 카테고리의 루틴", "세부 카테고리 없는 루틴",
        ])
        // The groups follow the order the categories were given.
        #expect(result.groups.map(\.categoryID) == [recording, composing])
        #expect(titles(result.items(inCategory: composing)) == ["작곡 루틴 가", "작곡 루틴 나"])
        #expect(titles(result.items(inCategory: recording)) == ["녹음 루틴"])
        #expect(result.items(inCategory: UUID()).isEmpty)
    }

    @Test("a routine of another 카테고리 stays out of this one's 세부 카테고리")
    func aForeignRoutineIsNotNested() {
        let sources = CategoryItemSources(routines: [
            routine("남의 루틴", area: otherArea, category: composing),
        ])
        let result = listing(sources, categories: [composing])
        #expect(result.items.isEmpty)
        #expect(result.items(inCategory: composing).isEmpty)
        #expect(result.routineCount == 0)
    }

    @Test("projects and tasks of an active 세부 카테고리 nest under it too: projects, then tasks, then routines")
    func projectsAndTasksNestUnderTheirCategory() {
        let sources = CategoryItemSources(
            projects: [
                project("작곡 프로젝트 나", category: composing, sortOrder: 1),
                project("작곡 프로젝트 가", category: composing, sortOrder: 0),
                project("녹음 프로젝트", category: recording),
                project("그냥 프로젝트"),
            ],
            tasks: [
                task("작곡 할 일", category: composing),
                task("그냥 할 일"),
            ],
            routines: [routine("작곡 루틴", category: composing)]
        )
        let result = listing(sources, categories: [composing, recording])

        #expect(titles(result.items) == ["그냥 프로젝트", "그냥 할 일"])
        #expect(titles(result.items(inCategory: composing)) == [
            "작곡 프로젝트 가", "작곡 프로젝트 나", "작곡 할 일", "작곡 루틴",
        ])
        #expect(titles(result.items(inCategory: recording)) == ["녹음 프로젝트"])
        #expect(result.projectCount == 4)
        #expect(result.taskCount == 2)
        #expect(result.routineCount == 1)
    }

    @Test("a project or task whose 세부 카테고리 is archived or of another 카테고리 stays under the 카테고리")
    func projectsAndTasksOfAnInactiveCategoryStayAtTheTop() {
        let archivedCategory = UUID()
        let foreignCategory = UUID()
        let sources = CategoryItemSources(
            projects: [
                project("보관한 세부 카테고리의 프로젝트", category: archivedCategory),
                project("다른 카테고리의 세부 카테고리 프로젝트", category: foreignCategory),
                project("남의 프로젝트", area: otherArea, category: composing),
            ],
            tasks: [
                task("보관한 세부 카테고리의 할 일", category: archivedCategory),
                task("남의 할 일", area: otherArea, category: composing),
            ]
        )
        let result = listing(sources, categories: [composing])

        #expect(titles(result.items) == [
            "다른 카테고리의 세부 카테고리 프로젝트", "보관한 세부 카테고리의 프로젝트",
            "보관한 세부 카테고리의 할 일",
        ])
        #expect(result.items(inCategory: composing).isEmpty)
    }

    @Test("finished projects and tasks under a 세부 카테고리 hide behind the switch and count as finished")
    func finishedNestedItemsFollowTheSwitch() {
        let sources = CategoryItemSources(
            projects: [project("끝난 프로젝트", category: composing, status: .completed)],
            tasks: [task("끝난 할 일", category: composing, status: .completed)]
        )
        let hidden = listing(sources, categories: [composing])
        #expect(hidden.items(inCategory: composing).isEmpty)
        #expect(hidden.empty == .allFinished(count: 2))

        let shown = listing(sources, categories: [composing], showsFinished: true)
        #expect(titles(shown.items(inCategory: composing)) == ["끝난 프로젝트", "끝난 할 일"])
        #expect(shown.items(inCategory: composing).map(\.badge) == ["완료", "완료"])
        #expect(shown.empty == nil)
    }

    // MARK: finished

    @Test("finished items are hidden until the switch is on, and then they are listed in place")
    func finishedItemsFollowTheSwitch() {
        let sources = CategoryItemSources(
            projects: [
                project("진행 프로젝트", sortOrder: 0),
                project("끝난 프로젝트", status: .completed, sortOrder: 1),
                project("취소한 프로젝트", status: .cancelled, sortOrder: 2),
                project("보관한 프로젝트", isArchived: true, sortOrder: 3),
                project("일시 중지 프로젝트", status: .paused, sortOrder: 4),
            ],
            tasks: [
                task("할 일", sortOrder: 0),
                task("완료한 할 일", status: .completed, sortOrder: 1),
                task("제외한 할 일", status: .excluded, sortOrder: 2),
                task("막힌 할 일", status: .blocked, sortOrder: 3),
            ],
            routines: [
                routine("루틴", sortOrder: 0),
                routine("보관한 루틴", isArchived: true, sortOrder: 1),
                routine("보관한 작곡 루틴", category: composing, isArchived: true),
                routine("작곡 루틴", category: composing, sortOrder: 1),
            ]
        )

        // 취소한 프로젝트 is 보류 now, not finished, so it is listed with the rest.
        let hidden = listing(sources, categories: [composing])
        // A task on hold, stored 제외 or 막힘, is not finished either (2026-11-22).
        #expect(titles(hidden.items) == [
            "진행 프로젝트", "취소한 프로젝트", "일시 중지 프로젝트", "할 일", "제외한 할 일", "막힌 할 일", "루틴",
        ])
        #expect(titles(hidden.items(inCategory: composing)) == ["작곡 루틴"])

        let shown = listing(sources, categories: [composing], showsFinished: true)
        #expect(titles(shown.items) == [
            "진행 프로젝트", "끝난 프로젝트", "취소한 프로젝트", "보관한 프로젝트", "일시 중지 프로젝트",
            "할 일", "완료한 할 일", "제외한 할 일", "막힌 할 일",
            "루틴", "보관한 루틴",
        ])
        #expect(titles(shown.items(inCategory: composing)) == ["보관한 작곡 루틴", "작곡 루틴"])
    }

    @Test("a finished item says why in a word, 보관됨 or 완료, and a task on hold says 보류")
    func badgesAreWords() throws {
        let sources = CategoryItemSources(
            projects: [
                project("계획", status: .planned),
                project("진행", status: .active),
                project("중지", status: .paused),
                project("완료", status: .completed),
                project("취소", status: .cancelled),
                project("보관", isArchived: true),
                // A project that is archived says 보관됨 whatever its status was.
                project("보관된 완료", status: .completed, isArchived: true),
                project("보관된 취소", status: .cancelled, isArchived: true),
            ],
            tasks: WorkItemStatus.allCases.map { task($0.rawValue, status: $0) },
            routines: [routine("활성"), routine("보관", isArchived: true)]
        )
        let rows = listing(sources, showsFinished: true).items
        func badge(_ title: String, _ kind: CategoryItemRow.Kind) throws -> String? {
            try #require(rows.first { $0.title == title && $0.kind == kind }, "\(title)").badge
        }
        // An old 중단 reads 보류 now, so it is open like 예정 and 일시 중지 and has no word.
        for open in ["계획", "진행", "중지", "취소"] { #expect(try badge(open, .project) == nil, "\(open)") }
        #expect(try badge("완료", .project) == "완료")
        #expect(try badge("보관", .project) == "보관됨")
        #expect(try badge("보관된 완료", .project) == "보관됨")
        #expect(try badge("보관된 취소", .project) == "보관됨")

        for open in [WorkItemStatus.notStarted, .inProgress] {
            #expect(try badge(open.rawValue, .task) == nil, "\(open)")
        }
        #expect(try badge(WorkItemStatus.completed.rawValue, .task) == "완료")
        // 막힘 and 제외 both read 보류: they have the word and are not finished.
        #expect(try badge(WorkItemStatus.blocked.rawValue, .task) == "보류")
        #expect(try badge(WorkItemStatus.excluded.rawValue, .task) == "보류")

        #expect(try badge("활성", .routine) == nil)
        #expect(try badge("보관", .routine) == "보관됨")
        // A finished row always has its word, and a task on hold has its word without being finished.
        #expect(rows.allSatisfy { !$0.isFinished || $0.badge != nil })
        #expect(rows.filter { $0.badge == "보류" }.allSatisfy { !$0.isFinished && $0.kind == .task })
    }

    @Test("a task on hold stays listed while the switch is off, and only 완료 hides behind it")
    func aTaskOnHoldIsNotFinished() {
        let sources = CategoryItemSources(tasks: [
            task("시작 전", sortOrder: 0),
            task("막힌 일", status: .blocked, sortOrder: 1),
            task("뺀 일", status: .excluded, sortOrder: 2),
            task("끝낸 일", status: .completed, sortOrder: 3),
        ])
        let hidden = listing(sources)
        #expect(titles(hidden.items) == ["시작 전", "막힌 일", "뺀 일"])
        #expect(hidden.items.map(\.badge) == [nil, "보류", "보류"])
        #expect(hidden.items.allSatisfy { !$0.isFinished })
        #expect(hidden.taskCount == 3)
        #expect(hidden.empty == nil)

        // Only the finished one is counted by the button that shows it.
        let onlyHold = listing(CategoryItemSources(tasks: [
            task("막힌 일", status: .blocked), task("끝낸 일", status: .completed, sortOrder: 1),
        ]))
        #expect(titles(onlyHold.items) == ["막힌 일"])
        let allDone = listing(CategoryItemSources(tasks: [task("끝낸 일", status: .completed)]))
        #expect(allDone.empty == .allFinished(count: 1))
    }

    // MARK: rows

    @Test("a project says 할 일 N개, a routine says 주 N회 · M분, and a task says nothing")
    func rowDetails() {
        let sources = CategoryItemSources(
            projects: [project("프로젝트", steps: 3), project("빈 프로젝트", sortOrder: 1)],
            tasks: [task("할 일")],
            routines: [
                routine("루틴", sortOrder: 0, perWeek: 3, minutes: 45),
                routine("목표 없는 루틴", sortOrder: 1, perWeek: 0, minutes: 20),
                routine("시간 없는 루틴", sortOrder: 2, perWeek: 5, minutes: nil),
            ]
        )
        let details = Dictionary(uniqueKeysWithValues: listing(sources).items.map { ($0.title, $0.detail) })
        #expect(details["프로젝트"] == "할 일 3개")
        #expect(details["빈 프로젝트"] == "할 일 0개")
        #expect(details["할 일"] == .some(nil))
        #expect(details["루틴"] == "주 3회 · 45분")
        // The two gaps use the words the routine list and the editor already use.
        #expect(details["목표 없는 루틴"] == "주간 목표 없음 · 20분")
        #expect(details["시간 없는 루틴"] == "주 5회 · 시간 미정")
    }

    // MARK: counts

    @Test("the counts are the items listed, so they follow the switch, and 세부 카테고리 items count too")
    func countsFollowTheListing() {
        let sources = CategoryItemSources(
            projects: [project("가"), project("끝난 프로젝트", status: .completed)],
            tasks: [task("가"), task("나"), task("끝난 할 일", status: .completed)],
            routines: [
                routine("가"),
                routine("작곡", category: composing),
                routine("보관한 작곡", category: composing, isArchived: true),
                routine("보관한 루틴", isArchived: true),
            ]
        )
        let hidden = listing(sources, categories: [composing])
        #expect((hidden.projectCount, hidden.taskCount, hidden.routineCount) == (1, 2, 2))
        #expect(hidden.projectCount + hidden.taskCount + hidden.routineCount
            == hidden.items.count + hidden.items(inCategory: composing).count)

        let shown = listing(sources, categories: [composing], showsFinished: true)
        #expect((shown.projectCount, shown.taskCount, shown.routineCount) == (2, 3, 4))
        #expect(shown.projectCount + shown.taskCount + shown.routineCount
            == shown.items.count + shown.items(inCategory: composing).count)
    }

    // MARK: empty states

    @Test("a 카테고리 with no 세부 카테고리 and no item at all says 아직 항목이 없어요")
    func nothingAtAll() {
        #expect(listing(.empty).empty == .noItems)
        // Another 카테고리's items do not count.
        let elsewhere = CategoryItemSources(
            projects: [project("저기", area: otherArea)], tasks: [task("저기", area: otherArea)]
        )
        #expect(listing(elsewhere).empty == .noItems)
        #expect(listing(elsewhere, showsFinished: true).empty == .noItems)
    }

    @Test("a 카테고리 whose 세부 카테고리 are all it has says nothing, since the rows speak")
    func categoriesButNoItems() {
        #expect(listing(.empty, categories: [composing]).empty == nil)
        #expect(listing(.empty, categories: [composing], showsFinished: true).empty == nil)
    }

    @Test("items that are all finished say 진행 중인 항목이 없어요 and how many the switch would show")
    func allFinishedWhileTheSwitchIsOff() {
        let sources = CategoryItemSources(
            projects: [project("끝난 프로젝트", status: .completed)],
            tasks: [task("완료한 할 일", status: .completed)],
            routines: [
                routine("보관한 루틴", isArchived: true),
                routine("보관한 작곡 루틴", category: composing, isArchived: true),
            ]
        )
        let off = listing(sources)
        #expect(off.empty == .allFinished(count: 4))
        #expect(off.items.isEmpty)
        #expect((off.projectCount, off.taskCount, off.routineCount) == (0, 0, 0))

        // With 세부 카테고리, the finished ones under them count too.
        #expect(listing(sources, categories: [composing]).empty == .allFinished(count: 4))

        // Once the switch is on they are listed, and there is nothing to say.
        let on = listing(sources, categories: [composing], showsFinished: true)
        #expect(on.empty == nil)
        #expect(on.items.count + on.items(inCategory: composing).count == 4)
    }

    @Test("one open item is enough: the 카테고리 says nothing even when finished ones are hidden")
    func anOpenItemMeansNoEmptyState() {
        let sources = CategoryItemSources(
            tasks: [task("할 일"), task("완료한 할 일", status: .completed)]
        )
        #expect(listing(sources).empty == nil)
        #expect(listing(sources).items.count == 1)
    }
}

/// The sources as the service reads them from a real store, and the view model that lists them.
@MainActor
@Suite("Category items from the store")
struct CategoryItemStoreTests {
    private let t0 = Date(timeIntervalSince1970: 1_788_500_000)

    private func at(_ minutes: Int) -> Date { t0.addingTimeInterval(Double(minutes) * 60) }

    @Test("the sources hold projects with their steps, standalone tasks without steps, and routines")
    func sourcesMapTheStore() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let owner = persistence.planningOwner
        let service = LifeStructureService(context: context)
        let area = try service.createLifeArea(name: "창작", at: t0)
        let category = try service.createActivityCategory(name: "작곡", lifeArea: area, at: t0)

        let project = try await owner.createProject(
            values: ProjectWriteValues(
                title: "앨범", notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
                status: .completed, paceState: .frontline, lifeAreaID: area.id,
                activityCategoryID: nil
            ),
            at: at(1)
        )
        for (title, status) in [("가", WorkItemStatus.notStarted), ("나", .completed), ("다", .excluded)] {
            _ = try await owner.createWorkItem(
                values: WorkItemWriteValues(
                    title: title, notes: nil, status: status, estimatedMinutes: nil, isCritical: false,
                    deadline: .none, placement: .project(projectID: project.id)
                ),
                at: at(2)
            )
        }
        let task = try await owner.createWorkItem(
            values: WorkItemWriteValues(
                title: "가사", notes: nil, status: .inProgress, estimatedMinutes: nil, isCritical: false,
                deadline: .none, placement: .standalone(lifeAreaID: area.id)
            ),
            at: at(3)
        )
        let routine = try await owner.createRoutine(
            values: RoutineWriteValues(
                title: "연습", notes: nil, paceState: .maintenance, normalMinutes: 40,
                reducedMinutes: 20, minimumMinutes: 10, targetOccurrencesPerWeek: 4,
                lifeAreaID: area.id, activityCategoryID: category.id
            ),
            at: at(4)
        )
        _ = try await owner.archiveRoutine(id: routine.id, at: at(5))

        let sources = try service.fetchCategoryItemSources()
        let projectSource = try #require(sources.projects.first)
        #expect(sources.projects.count == 1)
        #expect(projectSource.id == project.id)
        #expect(projectSource.title == "앨범")
        #expect(projectSource.lifeAreaID == area.id)
        #expect(projectSource.status == .completed)
        #expect(projectSource.isArchived == false)
        // The excluded step is not counted.
        #expect(projectSource.stepCount == 2)

        // The project's three steps are not tasks.
        #expect(sources.tasks.map(\.id) == [task.id])
        #expect(sources.tasks.first?.lifeAreaID == area.id)
        #expect(sources.tasks.first?.status == .inProgress)
        #expect(projectSource.activityCategoryID == nil)
        #expect(sources.tasks.first?.activityCategoryID == nil)

        let routineSource = try #require(sources.routines.first)
        #expect(sources.routines.count == 1)
        #expect(routineSource.id == routine.id)
        #expect(routineSource.lifeAreaID == area.id)
        #expect(routineSource.activityCategoryID == category.id)
        #expect(routineSource.isArchived)
        #expect(routineSource.targetOccurrencesPerWeek == 4)
        #expect(routineSource.normalMinutes == 40)
    }

    @Test("the sources carry the 세부 카테고리 of projects and standalone tasks")
    func sourcesCarryTheSubcategory() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let area = try service.createLifeArea(name: "창작", at: t0)
        let category = try service.createActivityCategory(name: "작곡", lifeArea: area, at: t0)
        let owner = persistence.planningOwner
        let project = try await owner.createProject(
            values: ProjectWriteValues(
                title: "앨범", notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
                status: .active, paceState: .frontline, lifeAreaID: area.id, activityCategoryID: category.id
            ),
            at: at(1)
        )
        let task = try await owner.createWorkItem(
            values: WorkItemWriteValues(
                title: "가사", notes: nil, status: .notStarted, estimatedMinutes: nil, isCritical: false,
                deadline: .none, placement: .standalone(lifeAreaID: area.id)
            ),
            standaloneActivityCategoryID: category.id,
            at: at(2)
        )

        let sources = try service.fetchCategoryItemSources()
        #expect(sources.projects.first { $0.id == project.id }?.activityCategoryID == category.id)
        #expect(sources.tasks.first { $0.id == task.id }?.activityCategoryID == category.id)
        let result = CategoryItemListingCalculator().listing(
            lifeAreaID: area.id, categoryIDs: [category.id], sources: sources, showsFinished: false
        )
        #expect(result.items.isEmpty)
        #expect(result.items(inCategory: category.id).map(\.title) == ["앨범", "가사"])
    }

    @Test("the view model lists what is under a 카테고리, follows the switch, and reads what the owner saved after it")
    func viewModelListsAndRefreshes() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let owner = persistence.planningOwner
        let service = LifeStructureService(context: context)
        let area = try service.createLifeArea(name: "창작", at: t0)
        let other = try service.createLifeArea(name: "건강", at: t0)
        let category = try service.createActivityCategory(name: "작곡", lifeArea: area, at: t0)
        let viewModel = LifeStructureViewModel(context: context)

        // Nothing yet, and the switch is off. 창작 has a 세부 카테고리 to show, and 건강 has nothing.
        #expect(viewModel.showsFinished == false)
        #expect(viewModel.items(in: area).empty == nil)
        #expect(viewModel.items(in: other).empty == .noItems)

        let task = try await owner.createWorkItem(
            values: WorkItemWriteValues(
                title: "가사", notes: nil, status: .notStarted, estimatedMinutes: nil, isCritical: false,
                deadline: .none, placement: .standalone(lifeAreaID: area.id)
            ),
            at: at(1)
        )
        let routine = try await owner.createRoutine(
            values: RoutineWriteValues(
                title: "연습", notes: nil, paceState: .maintenance, normalMinutes: 30,
                reducedMinutes: 20, minimumMinutes: 10, targetOccurrencesPerWeek: 3,
                lifeAreaID: area.id, activityCategoryID: category.id
            ),
            at: at(2)
        )
        // The view model has not read again, so it does not know them.
        #expect(viewModel.items(in: area).items.isEmpty)
        #expect(viewModel.items(in: area).items(inCategory: category.id).isEmpty)
        #expect(viewModel.refresh())

        var listing = viewModel.items(in: area)
        #expect(listing.items.map(\.id) == [task.id])
        #expect(listing.items(inCategory: category.id).map(\.id) == [routine.id])
        #expect((listing.projectCount, listing.taskCount, listing.routineCount) == (0, 1, 1))
        #expect(viewModel.items(in: other).items.isEmpty)

        // 완료 and 보관됨 hide the two, and the switch brings them back.
        _ = try await owner.setWorkItemStatus(
            id: task.id, expectedUpdatedAt: task.updatedAt, status: .completed, at: at(3)
        )
        _ = try await owner.archiveRoutine(id: routine.id, at: at(4))
        #expect(viewModel.refresh())
        listing = viewModel.items(in: area)
        #expect(listing.empty == .allFinished(count: 2))
        #expect((listing.projectCount, listing.taskCount, listing.routineCount) == (0, 0, 0))

        viewModel.showsFinished = true
        listing = viewModel.items(in: area)
        #expect(listing.empty == nil)
        #expect(listing.items.map(\.badge) == ["완료"])
        #expect(listing.items(inCategory: category.id).map(\.badge) == ["보관됨"])
        #expect((listing.projectCount, listing.taskCount, listing.routineCount) == (0, 1, 1))

        // A new view model starts with the switch off again.
        #expect(LifeStructureViewModel(context: context).showsFinished == false)
    }

    @Test("an archived 세부 카테고리 does not hold its routines: they are listed under the 카테고리")
    func archivedCategoryDoesNotNest() throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let service = LifeStructureService(context: context)
        let area = try service.createLifeArea(name: "창작", at: t0)
        let category = try service.createActivityCategory(name: "작곡", lifeArea: area, at: t0)
        let routine = Routine(
            title: "연습", normalMinutes: 30, reducedMinutes: 20, minimumMinutes: 10,
            targetOccurrencesPerWeek: 3, lifeArea: area, activityCategory: category, createdAt: t0
        )
        context.insert(routine)
        try context.save()
        // A category with an archived routine cannot be archived through the service, so the
        // routine is archived first, and then the 세부 카테고리.
        routine.archivedAt = at(1)
        try context.save()
        try service.archiveActivityCategory(category, at: at(2))

        let viewModel = LifeStructureViewModel(context: context)
        viewModel.showsFinished = true
        let listing = viewModel.items(in: area)
        #expect(listing.groups.isEmpty)
        #expect(listing.items.map(\.id) == [routine.id])
    }
}
