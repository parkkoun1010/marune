import Foundation
import Testing
@testable import Marune

@MainActor
struct LifeStructureViewModelTests {
    @Test("Root enters setup when no LifeArea exists")
    func rootStartsInSetup() async throws {
        let persistence = try PersistenceController.preview()
        let viewModel = LifeStructureRootViewModel(
            context: persistence.container.mainContext
        )

        #expect(viewModel.destination == .setup)
    }

    @Test("Completing initial setup switches Root to management")
    func setupCompletionSwitchesToManagement() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let rootViewModel = LifeStructureRootViewModel(context: context)
        let setupViewModel = LifeAreaSetupViewModel(
            context: context,
            drafts: [LifeAreaSetupDraft.defaults[0]]
        )

        #expect(setupViewModel.complete())
        #expect(rootViewModel.refresh())
        #expect(rootViewModel.destination == .management)
    }

    @Test("Management separates active and archived data")
    func managementSeparatesArchiveScopes() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let service = LifeStructureService(context: context)
        let activeArea = try service.createLifeArea(name: "활성 영역")
        let archivedArea = try service.createLifeArea(name: "보관 영역")
        try service.archiveLifeArea(archivedArea)
        let activeCategory = try service.createActivityCategory(name: "활성 분류")
        let archivedCategory = try service.createActivityCategory(name: "보관 분류")
        try service.archiveActivityCategory(archivedCategory)

        let viewModel = LifeStructureViewModel(context: context)

        #expect(viewModel.activeLifeAreas.map(\.id) == [activeArea.id])
        #expect(viewModel.archivedLifeAreas.map(\.id) == [archivedArea.id])
        #expect(viewModel.activeCategories.map(\.id) == [activeCategory.id])
        #expect(viewModel.archivedCategories.map(\.id) == [archivedCategory.id])
    }

    @Test("Management refreshes after create, edit, archive, and restore")
    func managementRefreshesAfterMutations() async throws {
        let persistence = try PersistenceController.preview()
        let viewModel = LifeStructureViewModel(
            context: persistence.container.mainContext
        )

        #expect(
            viewModel.createLifeArea(
                from: LifeAreaEditorDraft(name: "  창작  ", symbolName: "paintpalette")
            )
        )
        let area = try #require(viewModel.activeLifeAreas.first)
        #expect(area.name == "창작")

        #expect(
            viewModel.updateLifeArea(
                area,
                from: LifeAreaEditorDraft(name: "음악 창작", symbolName: "music.note")
            )
        )
        #expect(viewModel.activeLifeAreas.first?.name == "음악 창작")

        #expect(
            viewModel.createActivityCategory(
                from: ActivityCategoryEditorDraft(
                    name: "작곡",
                    lifeAreaID: area.id
                )
            )
        )
        let category = try #require(viewModel.activeCategories.first)
        #expect(viewModel.archiveActivityCategory(category))
        #expect(viewModel.activeCategories.isEmpty)
        #expect(viewModel.archivedCategories.map(\.id) == [category.id])

        #expect(viewModel.restoreActivityCategory(category))
        #expect(viewModel.activeCategories.map(\.id) == [category.id])

        #expect(viewModel.archiveActivityCategory(category))
        #expect(viewModel.archiveLifeArea(area))
        #expect(viewModel.activeLifeAreas.isEmpty)
        #expect(viewModel.archivedLifeAreas.map(\.id) == [area.id])

        #expect(viewModel.restoreLifeArea(area))
        #expect(viewModel.activeLifeAreas.map(\.id) == [area.id])
    }

    @Test("Domain archive errors become Korean presentation messages")
    func domainErrorBecomesKoreanMessage() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try lifeService.createLifeArea(name: "건강")
        let category = try lifeService.createActivityCategory(name: "운동", lifeArea: area)
        _ = try await routineService.createRoutine(
            title: "운동 루틴",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: area,
            activityCategory: category
        )
        context.insert(WorkItem(
            title: "독립 할 일",
            estimatedMinutes: 20,
            standaloneLifeArea: area
        ))
        try context.save()
        let viewModel = LifeStructureViewModel(context: context)

        #expect(!viewModel.archiveActivityCategory(category))
        #expect(
            viewModel.alert?.message
                == "이 세부 카테고리를 쓰는 루틴이 1개 있어요. 루틴을 먼저 다른 세부 카테고리로 옮기거나 보관해 주세요."
        )
        #expect(category.archivedAt == nil)
    }

    @Test("Failed edit preserves its draft and stored model")
    func failedEditPreservesDraft() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let service = LifeStructureService(context: context)
        let area = try service.createLifeArea(name: "건강")
        let viewModel = LifeStructureViewModel(context: context)
        let draft = LifeAreaEditorDraft(name: " \n ", symbolName: "heart.fill")
        let originalDraft = draft

        #expect(!viewModel.updateLifeArea(area, from: draft))
        #expect(draft == originalDraft)
        #expect(area.name == "건강")
        #expect(area.sortOrder == 0)
        #expect(area.symbolName == nil)
        #expect(
            viewModel.alert?.message
                == DomainErrorPresentation.message(for: .lifeAreaNameMustNotBeEmpty)
        )
    }

    @Test("Permanent deletion impact counts every linked object")
    func permanentDeletionImpactCountsRelationships() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let owner = PlanningPersistenceOwner(modelContainer: context.container)
        let projectService = ProjectService(context: context, owner: owner)
        let routineService = RoutineService(context: context, owner: owner)
        let area = try lifeService.createLifeArea(name: "영역")
        let category = try lifeService.createActivityCategory(name: "분류", lifeArea: area)
        _ = try await projectService.createProject(title: "프로젝트", lifeArea: area)
        _ = try await routineService.createRoutine(
            title: "루틴",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: area,
            activityCategory: category
        )
        _ = try await owner.createWorkItem(
            values: WorkItemWriteValues(
                title: "독립 할 일",
                notes: nil,
                status: .notStarted,
                estimatedMinutes: 20,
                isCritical: false,
                deadline: .none,
                placement: .standalone(lifeAreaID: area.id)
            ),
            at: Date(timeIntervalSince1970: 1_800_000_000)
        )
        let viewModel = LifeStructureViewModel(context: context)

        #expect(
            viewModel.deletionImpact(for: area)
            == LifeAreaDeletionCounts(
                categories: 1,
                projects: 1,
                routines: 1,
                standaloneWorkItems: 1
            )
        )
        #expect(
            viewModel.deletionImpact(for: category)
                == ActivityCategoryDeletionImpact(routines: 1)
        )
    }
}
