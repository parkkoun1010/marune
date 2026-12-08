import Foundation
import Testing
@testable import Marune

@MainActor
struct ProjectManagementViewModelTests {
    @Test("Project list separates 집중, 유지, 보류, 완료, and archived Projects")
    func projectListSeparation() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let service = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let focus = try await service.createProject(title: "집중", status: .active, paceState: .frontline, lifeArea: area)
        let maintenance = try await service.createProject(title: "유지", status: .active, paceState: .maintenance, lifeArea: area)
        let atRest = try await service.createProject(title: "쉬는 중", status: .active, paceState: .dormant, lifeArea: area)
        let paused = try await service.createProject(title: "일시 중지", status: .paused, paceState: .frontline, lifeArea: area)
        let done = try await service.createProject(title: "완료", status: .completed, paceState: .maintenance, lifeArea: area)
        let archived = try await service.createProject(title: "보관", status: .active, paceState: .frontline, lifeArea: area)
        try await service.archiveProject(archived)

        let viewModel = ProjectListViewModel(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))

        #expect(viewModel.projects(classifiedAs: .focus).map(\.id) == [focus.id])
        #expect(viewModel.projects(classifiedAs: .maintenance).map(\.id) == [maintenance.id])
        #expect(Set(viewModel.projects(classifiedAs: .onHold).map(\.id)) == [atRest.id, paused.id])
        #expect(viewModel.projects(classifiedAs: .completed).map(\.id) == [done.id])
        #expect(viewModel.archivedProjects.map(\.id) == [archived.id])
        // The store still orders each pace on its own.
        #expect(viewModel.projects(in: .frontline).map(\.id) == [focus.id, paused.id])
    }

    @Test("Project list refreshes after create, edit, classification change, archive, and restore")
    func projectMutationRefreshesList() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let viewModel = ProjectListViewModel(context: context, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        _ = viewModel.refresh()
        var draft = ProjectEditorDraft(
            title: "새 프로젝트",
            classification: .focus,
            lifeAreaID: area.id
        )

        #expect(await viewModel.createProject(from: draft))
        let project = try #require(viewModel.projects(classifiedAs: .focus).first)
        let detailViewModel = ProjectDetailViewModel(
            context: context,
            project: project,
            owner: persistence.planningOwner
        )

        draft.title = "수정 프로젝트"
        draft.classification = .onHold
        #expect(await viewModel.updateProject(project, from: draft))
        #expect(viewModel.projects(classifiedAs: .focus).isEmpty)
        #expect(viewModel.projects(classifiedAs: .onHold).map(\.id) == [project.id])
        #expect(viewModel.projects(classifiedAs: .onHold).first?.title == "수정 프로젝트")
        #expect(detailViewModel.refresh())
        #expect(detailViewModel.project.title == "수정 프로젝트")
        #expect(detailViewModel.project.classification == .onHold)

        #expect(await viewModel.archiveProject(project))
        #expect(viewModel.projects(classifiedAs: .onHold).isEmpty)
        #expect(viewModel.archivedProjects.map(\.id) == [project.id])

        #expect(await viewModel.restoreProject(project))
        #expect(viewModel.projects(classifiedAs: .onHold).map(\.id) == [project.id])
        #expect(viewModel.archivedProjects.isEmpty)
    }

    @Test("Failed Project save preserves the editor draft and stored model")
    func failedProjectDraftIsPreserved() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let viewModel = ProjectListViewModel(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let valid = ProjectEditorDraft(title: "원래 프로젝트", lifeAreaID: area.id)
        #expect(await viewModel.createProject(from: valid))
        let project = try #require(viewModel.activeProjects.first)
        let storedTitle = project.title
        let invalid = ProjectEditorDraft(
            title: "  \n ",
            notes: "작성 중인 메모",
            classification: .focus,
            lifeAreaID: area.id
        )

        #expect(!(await viewModel.updateProject(project, from: invalid)))
        #expect(invalid.title == "  \n ")
        #expect(invalid.notes == "작성 중인 메모")
        #expect(project.title == storedTitle)
        #expect(project.paceState == .maintenance)
        #expect(viewModel.alert?.message == "프로젝트 제목을 입력해 주세요.")
    }

    @Test("Project detail refreshes after full Step management flow")
    func projectStepManagementFlow() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let service = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let project = try await service.createProject(title: "프로젝트", lifeArea: area)
        let viewModel = ProjectDetailViewModel(context: context, project: project, owner: PlanningPersistenceOwner(modelContainer: context.container))

        let createdFirst = try #require(
            await viewModel.createStep(from: ProjectStepEditorDraft(title: "첫째"))
        )
        let createdSecond = try #require(
            await viewModel.createStep(
                from: ProjectStepEditorDraft(title: "둘째", isCritical: true)
            )
        )
        let first = try #require(viewModel.steps.first)
        let second = try #require(viewModel.steps.last)
        #expect(createdFirst.id == first.id)
        #expect(createdSecond.id == second.id)

        #expect(
            await viewModel.updateStep(
                first,
                from: ProjectStepEditorDraft(
                    title: "수정 첫째",
                    notes: "메모",
                    estimatedMinutes: 30,
                    isCritical: false
                )
            )
        )
        #expect(await viewModel.setStepStatus(first, to: .completed, at: Date(timeIntervalSince1970: 55)))
        #expect(
            viewModel.steps.first { $0.id == first.id }?.completedAt
                == Date(timeIntervalSince1970: 55)
        )

        await viewModel.moveStep(second, by: -1)
        #expect(viewModel.steps.map(\.id) == [second.id, first.id])
        #expect(await viewModel.permanentlyDeleteStep(second))
        #expect(viewModel.steps.map(\.id) == [first.id])
        #expect(viewModel.steps.first?.sortOrder == 0)
    }

    @Test("Failed Step save preserves draft and Project deletion impact counts Steps")
    func stepDraftAndDeletionImpact() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let service = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let project = try await service.createProject(title: "프로젝트", lifeArea: area)
        _ = try await service.createStep(in: project, title: "첫째")
        _ = try await service.createStep(in: project, title: "둘째")
        let detailViewModel = ProjectDetailViewModel(context: context, project: project, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let invalid = ProjectStepEditorDraft(title: "  ", notes: "작성 중")

        #expect(await detailViewModel.createStep(from: invalid) == nil)
        #expect(invalid.title == "  ")
        #expect(invalid.notes == "작성 중")
        #expect(detailViewModel.steps.count == 2)
        #expect(detailViewModel.alert?.message == "할 일 제목을 입력해 주세요.")

        let listViewModel = ProjectListViewModel(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        #expect(listViewModel.deletionImpact(for: project).steps == 2)
    }

    @Test("Archived LifeArea restore and archived Step errors use Korean presentation")
    func projectDomainErrorsArePresentedInKorean() async throws {
        #expect(
            ProjectErrorPresentation.message(
                for: .cannotRestoreProjectWhileLifeAreaIsArchived
            ) == "프로젝트의 카테고리가 보관돼 있어요. 카테고리를 먼저 복원해 주세요."
        )
        #expect(
            ProjectErrorPresentation.message(for: .cannotModifyStepsOfArchivedProject)
                == "보관된 프로젝트의 할 일은 바꿀 수 없어요. 프로젝트를 먼저 복원해 주세요."
        )
        #expect(
            ProjectErrorPresentation.message(
                for: .projectReorderMustContainEntireActiveGroup
            ) == "순서를 바꾸지 못했어요. 목록을 새로고침한 뒤 다시 시도해 주세요."
        )
        #expect(
            ProjectErrorPresentation.message(
                for: .projectStepEstimatedMinutesMustBeNonnegative(-1)
            ) == "예상 시간은 0분 이상이어야 해요."
        )
        #expect(
            ProjectErrorPresentation.message(for: .projectPermanentDeleteRequiresArchive)
                == "프로젝트는 먼저 보관한 뒤 영구 삭제할 수 있어요."
        )
    }
}
