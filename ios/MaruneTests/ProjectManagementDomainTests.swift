import Foundation
import Testing
@testable import Marune

@MainActor
struct ProjectManagementDomainTests {
    @Test("Project title validation and optional text normalization are atomic")
    func projectTextValidationAndNormalization() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)

        await expectDomainError(.projectTitleMustNotBeEmpty) {
            _ = try await service.createProject(title: "  \n ")
        }
        #expect(try service.fetchProjects(scope: .all).isEmpty)

        let project = try await service.createProject(
            title: "  새 프로젝트 \n",
            notes: "  메모  ",
            outcome: " \n ",
            completionCriteria: "  완료 기준\n",
            lifeArea: area
        )
        #expect(project.title == "새 프로젝트")
        #expect(project.notes == "메모")
        #expect(project.outcome == nil)
        #expect(project.completionCriteria == "완료 기준")

        let original = ProjectSnapshot(project)
        await expectDomainError(.projectTitleMustNotBeEmpty) {
            try await service.updateProject(
                project,
                title: "   ",
                notes: "변경",
                outcome: "변경",
                completionCriteria: "변경",
                deadline: Date(timeIntervalSince1970: 1),
                status: .active,
                paceState: .frontline,
                lifeArea: nil,
                activityCategoryID: nil
            )
        }
        #expect(ProjectSnapshot(project) == original)
    }

    @Test("Archived LifeArea blocks Project assignment and restore")
    func archivedLifeAreaProtection() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let projectService = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let archivedArea = try lifeService.createLifeArea(name: "보관 영역")
        let activeArea = try lifeService.createLifeArea(name: "활성 영역")
        try lifeService.archiveLifeArea(archivedArea)

        await expectDomainError(.cannotAssignProjectToArchivedLifeArea) {
            _ = try await projectService.createProject(title: "거부", lifeArea: archivedArea)
        }

        let activeProject = try await projectService.createProject(title: "활성", lifeArea: activeArea)
        let activeSnapshot = ProjectSnapshot(activeProject)
        await expectDomainError(.cannotAssignProjectToArchivedLifeArea) {
            try await projectService.updateProject(
                activeProject,
                title: "변경되면 안 됨",
                notes: nil,
                outcome: nil,
                completionCriteria: nil,
                deadline: nil,
                status: .planned,
                paceState: .maintenance,
                lifeArea: archivedArea,
                activityCategoryID: nil
            )
        }
        #expect(ProjectSnapshot(activeProject) == activeSnapshot)

        try lifeService.restoreLifeArea(archivedArea)
        let linked = try await projectService.createProject(title: "연결", lifeArea: archivedArea)
        try await projectService.archiveProject(linked)
        try lifeService.archiveLifeArea(archivedArea)
        let archivedAt = linked.archivedAt
        await expectDomainError(.cannotRestoreProjectWhileLifeAreaIsArchived) {
            try await projectService.restoreProject(linked)
        }
        #expect(linked.archivedAt == archivedAt)
        #expect(linked.lifeArea?.id == archivedArea.id)
    }

    @Test("Project creation appends inside each PaceState group")
    func projectCreationAppendsByPace() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let first = try await service.createProject(title: "첫째", paceState: .frontline, lifeArea: area)
        let maintenance = try await service.createProject(title: "유지", paceState: .maintenance, lifeArea: area)
        let second = try await service.createProject(title: "둘째", paceState: .frontline, lifeArea: area)

        #expect([first.sortOrder, second.sortOrder].elementsEqual([0, 1]))
        #expect(maintenance.sortOrder == 0)
    }

    @Test("Changing Project pace appends to destination and normalizes origin")
    func projectPaceMovementMaintainsBothGroups() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let sourceFirst = try await service.createProject(title: "원래 첫째", paceState: .frontline, lifeArea: area)
        let moving = try await service.createProject(title: "이동", paceState: .frontline, lifeArea: area)
        let sourceLast = try await service.createProject(title: "원래 셋째", paceState: .frontline, lifeArea: area)
        let destination = try await service.createProject(title: "대상", paceState: .maintenance, lifeArea: area)

        try await service.updateProject(
            moving,
            title: "  이동 완료  ",
            notes: " ",
            outcome: nil,
            completionCriteria: nil,
            deadline: nil,
            status: .active,
            paceState: .maintenance,
            lifeArea: area,
            activityCategoryID: nil
        )

        let projects = try service.fetchProjects(scope: .all)
        let refreshedMoving = try #require(projects.first { $0.id == moving.id })
        let refreshedDestination = try #require(projects.first { $0.id == destination.id })
        let refreshedSource = projects
            .filter { $0.id == sourceFirst.id || $0.id == sourceLast.id }
            .sorted { $0.sortOrder < $1.sortOrder }
        #expect(refreshedMoving.title == "이동 완료")
        #expect(refreshedMoving.paceState == .maintenance)
        #expect(refreshedMoving.sortOrder == 1)
        #expect(refreshedDestination.sortOrder == 0)
        #expect(refreshedSource.map(\.sortOrder) == [0, 1])
    }

    @Test("Project archive normalizes origin and restore appends to pace end")
    func projectArchiveAndRestoreOrdering() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let first = try await service.createProject(title: "첫째", paceState: .frontline, lifeArea: area)
        let middle = try await service.createProject(title: "둘째", paceState: .frontline, lifeArea: area)
        let last = try await service.createProject(title: "셋째", paceState: .frontline, lifeArea: area)

        try await service.archiveProject(middle)
        let afterArchive = try service.fetchProjects(scope: .all)
        #expect(
            afterArchive
                .filter { $0.id == first.id || $0.id == last.id }
                .sorted { $0.sortOrder < $1.sortOrder }
                .map(\.sortOrder) == [0, 1]
        )
        #expect(try #require(afterArchive.first { $0.id == middle.id }).steps?.isEmpty ?? true)

        try await service.restoreProject(middle)
        #expect(
            try service.fetchProjects(scope: .activeOnly)
                .filter { $0.id == first.id || $0.id == last.id || $0.id == middle.id }
                .sorted { $0.sortOrder < $1.sortOrder }
                .map(\.sortOrder) == [0, 1, 2]
        )
    }

    @Test("Project reorder requires the complete active pace group atomically")
    func projectReorderValidationAndSuccess() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let first = try await service.createProject(title: "첫째", paceState: .frontline, lifeArea: area)
        let second = try await service.createProject(title: "둘째", paceState: .frontline, lifeArea: area)
        let third = try await service.createProject(title: "셋째", paceState: .frontline, lifeArea: area)
        let maintenance = try await service.createProject(title: "유지", paceState: .maintenance, lifeArea: area)

        try await service.reorderProjects([third, second, first], in: .frontline)
        let reordered = try service.fetchProjects(scope: .activeOnly)
        #expect(
            [third.id, second.id, first.id].map { id in
                reordered.first { $0.id == id }?.sortOrder
            } == [0, 1, 2]
        )
        let snapshot = [first.id, second.id, third.id, maintenance.id].map { id in
            reordered.first { $0.id == id }?.sortOrder
        }

        await expectDomainError(.projectReorderMustContainEntireActiveGroup) {
            try await service.reorderProjects([first, third], in: .frontline)
        }
        await expectDomainError(.projectReorderContainsDuplicateID) {
            try await service.reorderProjects([first, first, third], in: .frontline)
        }
        await expectDomainError(.projectReorderContainsDifferentPaceState) {
            try await service.reorderProjects([first, second, maintenance], in: .frontline)
        }

        let afterFailures = try service.fetchProjects(scope: .activeOnly)
        #expect(
            [first.id, second.id, third.id, maintenance.id].map { id in
                afterFailures.first { $0.id == id }?.sortOrder
            } == snapshot
        )
    }

    @Test("Project ordering and LifeArea relationship survive disk reopen")
    func projectOrderingPersistsAfterDiskReopen() async throws {
        let directory = temporaryDirectory(prefix: "MaruneProjectOrdering")
        let storeURL = directory.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: directory) }

        let expected: ProjectDiskSnapshot = try await {
            let persistence = try PersistenceController.temporaryDisk(at: storeURL)
            let context = persistence.container.mainContext
            let lifeService = LifeStructureService(context: context)
            let service = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
            let area = try lifeService.createLifeArea(name: "창작")
            let first = try await service.createProject(title: "첫째", paceState: .frontline, lifeArea: area)
            let second = try await service.createProject(title: "둘째", paceState: .frontline, lifeArea: area)
            try await service.reorderProjects([second, first], in: .frontline)
            return ProjectDiskSnapshot(
                areaID: area.id,
                projects: [(second.id, 0), (first.id, 1)]
            )
        }()

        let reopened: ProjectDiskSnapshot = try {
            let persistence = try PersistenceController.temporaryDisk(at: storeURL)
            let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
            let projects = try service.fetchProjects(scope: .activeOnly)
                .filter { $0.paceState == .frontline }
            return ProjectDiskSnapshot(
                areaID: projects.first?.lifeArea?.id,
                projects: projects.map { ($0.id, $0.sortOrder) }
            )
        }()

        #expect(reopened == expected)
    }

    @Test("ProjectStep title, notes, append order, and update order are service-owned")
    func stepTextAndOrderingRules() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let project = try await service.createProject(title: "프로젝트", lifeArea: area)

        await expectDomainError(.projectStepTitleMustNotBeEmpty) {
            _ = try await service.createStep(in: project, title: " \n ")
        }
        let first = try await service.createStep(in: project, title: " 첫째 ", notes: " 메모 ")
        let second = try await service.createStep(in: project, title: "둘째")
        #expect([first.sortOrder, second.sortOrder].elementsEqual([0, 1]))
        #expect(first.title == "첫째")
        #expect(first.notes == "메모")

        try await service.updateStep(
            first,
            title: " 수정 ",
            notes: " \n ",
            estimatedMinutes: 20,
            isCritical: true
        )
        let refreshedFirst = try #require(try service.fetchSteps().first { $0.id == first.id })
        #expect(refreshedFirst.title == "수정")
        #expect(refreshedFirst.notes == nil)
        #expect(refreshedFirst.sortOrder == 0)
        #expect(refreshedFirst.estimatedMinutes == 20)
        #expect(refreshedFirst.isCritical)

        let snapshot = (refreshedFirst.title, refreshedFirst.notes, refreshedFirst.sortOrder)
        await expectDomainError(.projectStepTitleMustNotBeEmpty) {
            try await service.updateStep(
                first,
                title: " ",
                notes: "변경",
                estimatedMinutes: 10,
                isCritical: false
            )
        }
        let afterFailure = try #require(try service.fetchSteps().first { $0.id == first.id })
        #expect(afterFailure.title == snapshot.0)
        #expect(afterFailure.notes == snapshot.1)
        #expect(afterFailure.sortOrder == snapshot.2)
    }

    @Test("Deleting a Step normalizes remaining order and updates Project")
    func stepDeletionNormalizesOrder() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let project = try await service.createProject(title: "프로젝트", lifeArea: area)
        let first = try await service.createStep(in: project, title: "첫째")
        let middle = try await service.createStep(in: project, title: "둘째")
        let last = try await service.createStep(in: project, title: "셋째")
        let deletedAt = Date(timeIntervalSince1970: 100_000)

        try await service.permanentlyDeleteStep(middle, at: deletedAt)

        let remaining = try service.fetchSteps(in: project)
        #expect(remaining.map(\.id) == [first.id, last.id])
        #expect(remaining.map(\.sortOrder) == [0, 1])
        let refreshedProject = try #require(
            try service.fetchProjects(scope: .all).first { $0.id == project.id }
        )
        #expect(refreshedProject.updatedAt == deletedAt)
    }

    @Test("Step reorder succeeds and rejects partial, duplicate, and foreign lists atomically")
    func stepReorderValidationAndSuccess() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let project = try await service.createProject(title: "프로젝트", lifeArea: area)
        let otherProject = try await service.createProject(title: "다른 프로젝트", lifeArea: area)
        let first = try await service.createStep(in: project, title: "첫째")
        let second = try await service.createStep(in: project, title: "둘째")
        let third = try await service.createStep(in: project, title: "셋째")
        let foreign = try await service.createStep(in: otherProject, title: "외부")

        try await service.reorderSteps([third, first, second], in: project)
        let reordered = try service.fetchSteps()
        #expect(
            [third.id, first.id, second.id].map { id in
                reordered.first { $0.id == id }?.sortOrder
            } == [0, 1, 2]
        )
        let snapshot = [first.id, second.id, third.id, foreign.id].map { id in
            reordered.first { $0.id == id }?.sortOrder
        }

        await expectDomainError(.projectStepReorderMustContainEntireProject) {
            try await service.reorderSteps([first, third], in: project)
        }
        await expectDomainError(.projectStepReorderContainsDuplicateID) {
            try await service.reorderSteps([first, first, third], in: project)
        }
        await expectDomainError(.projectStepReorderContainsDifferentProject) {
            try await service.reorderSteps([first, second, foreign], in: project)
        }

        let afterFailures = try service.fetchSteps()
        #expect(
            [first.id, second.id, third.id, foreign.id].map { id in
                afterFailures.first { $0.id == id }?.sortOrder
            } == snapshot
        )
    }

    @Test("Every individual Step mutation is rejected for an archived Project")
    func archivedProjectRejectsAllStepMutations() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let project = try await service.createProject(title: "프로젝트", lifeArea: area)
        let first = try await service.createStep(in: project, title: "첫째")
        let second = try await service.createStep(in: project, title: "둘째")
        try await service.archiveProject(project)
        let snapshot = (first.title, first.status, first.sortOrder, second.sortOrder)

        await expectDomainError(.cannotModifyStepsOfArchivedProject) {
            _ = try await service.createStep(in: project, title: "추가")
        }
        await expectDomainError(.cannotModifyStepsOfArchivedProject) {
            try await service.updateStep(
                first,
                title: "변경",
                notes: nil,
                estimatedMinutes: 0,
                isCritical: false
            )
        }
        await expectDomainError(.cannotModifyStepsOfArchivedProject) {
            try await service.setStepStatus(first, to: .completed)
        }
        await expectDomainError(.cannotModifyStepsOfArchivedProject) {
            try await service.reorderSteps([second, first], in: project)
        }
        await expectDomainError(.cannotModifyStepsOfArchivedProject) {
            try await service.permanentlyDeleteStep(first)
        }

        #expect(try service.fetchSteps(in: project).count == 2)
        #expect(first.title == snapshot.0)
        #expect(first.status == snapshot.1)
        #expect(first.sortOrder == snapshot.2)
        #expect(second.sortOrder == snapshot.3)
    }

    @Test("Step order, status, and Project relationship survive disk reopen")
    func stepGraphPersistsAfterDiskReopen() async throws {
        let directory = temporaryDirectory(prefix: "MaruneStepOrdering")
        let storeURL = directory.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: directory) }

        let expected: StepDiskSnapshot = try await {
            let persistence = try PersistenceController.temporaryDisk(at: storeURL)
            let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
            let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
            let project = try await service.createProject(title: "프로젝트", lifeArea: area)
            let first = try await service.createStep(in: project, title: "첫째")
            let second = try await service.createStep(in: project, title: "둘째")
            try await service.setStepStatus(second, to: .completed, at: Date(timeIntervalSince1970: 50))
            try await service.reorderSteps([second, first], in: project)
            let steps = try service.fetchSteps(in: project)
            return StepDiskSnapshot(
                projectID: project.id,
                steps: steps.map { ($0.id, $0.sortOrder, $0.status, $0.completedAt) }
            )
        }()

        let reopened: StepDiskSnapshot = try {
            let persistence = try PersistenceController.temporaryDisk(at: storeURL)
            let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
            let project = try #require(service.fetchProjects(scope: .all).first)
            let steps = try service.fetchSteps(in: project)
            return StepDiskSnapshot(
                projectID: project.id,
                steps: steps.map { ($0.id, $0.sortOrder, $0.status, $0.completedAt) }
            )
        }()

        #expect(reopened == expected)
    }
}

private struct ProjectSnapshot: Equatable {
    let title: String
    let notes: String?
    let outcome: String?
    let completionCriteria: String?
    let deadline: Date?
    let status: ProjectStatus
    let paceState: PaceState
    let sortOrder: Int
    let lifeAreaID: UUID?
    let updatedAt: Date

    init(_ project: Project) {
        title = project.title
        notes = project.notes
        outcome = project.outcome
        completionCriteria = project.completionCriteria
        deadline = project.deadline
        status = project.status
        paceState = project.paceState
        sortOrder = project.sortOrder
        lifeAreaID = project.lifeArea?.id
        updatedAt = project.updatedAt
    }
}

private struct ProjectDiskSnapshot: Equatable {
    let areaID: UUID?
    let projects: [(UUID, Int)]

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.areaID == rhs.areaID
            && lhs.projects.elementsEqual(rhs.projects) { $0.0 == $1.0 && $0.1 == $1.1 }
    }
}

private struct StepDiskSnapshot: Equatable {
    let projectID: UUID
    let steps: [(UUID, Int, WorkItemStatus, Date?)]

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.projectID == rhs.projectID
            && lhs.steps.elementsEqual(rhs.steps) {
                $0.0 == $1.0 && $0.1 == $1.1 && $0.2 == $1.2 && $0.3 == $1.3
            }
    }
}

private func temporaryDirectory(prefix: String) -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(
        "\(prefix)-\(UUID().uuidString)",
        isDirectory: true
    )
}
