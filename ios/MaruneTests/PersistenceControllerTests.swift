import Foundation
import Testing
@testable import Marune

@MainActor
struct PersistenceControllerTests {
    private struct RelationshipGraphIDs {
        let lifeArea: UUID
        let category: UUID
        let project: UUID
        let step: UUID
        let routine: UUID
    }

    private struct RelationshipGraphSnapshot {
        let lifeAreas: Set<UUID>
        let categories: Set<UUID>
        let projects: Set<UUID>
        let steps: Set<UUID>
        let routines: Set<UUID>
        let projectLifeArea: UUID?
        let stepProject: UUID?
        let routineLifeArea: UUID?
        let routineCategory: UUID?
        let lifeAreaCategories: Set<UUID>
        let lifeAreaProjects: Set<UUID>
        let lifeAreaRoutines: Set<UUID>
        let categoryRoutines: Set<UUID>
        let projectSteps: Set<UUID>
    }

    @Test("In-memory store supports service CRUD")
    func inMemoryStoreCRUD() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let area = try service.createLifeArea(name: "임시 영역")

        #expect(try service.fetchLifeAreas(scope: .activeOnly).map(\.id) == [area.id])

        try service.updateLifeArea(
            area,
            name: "수정된 임시 영역",
            symbolName: nil
        )
        #expect(
            try service.fetchLifeAreas(scope: .activeOnly).first?.name == "수정된 임시 영역"
        )

        try service.archiveLifeArea(area)
        try service.permanentlyDeleteLifeArea(area)
        #expect(try service.fetchLifeAreas(scope: .all).isEmpty)
    }

    @Test("Temporary on-disk store retains data after reopening")
    func temporaryDiskStorePersistsAcrossReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MaruneTests-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = directory.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: directory) }

        let expectedID = try writeLifeArea(to: storeURL)
        let reopened = try readLifeAreas(from: storeURL)

        #expect(reopened.count == 1)
        #expect(reopened.first?.id == expectedID)
        #expect(reopened.first?.name == "디스크 유지 영역")
    }

    @Test("Temporary disk reopen preserves the complete Phase 2A relationship graph")
    func temporaryDiskReopenPreservesRelationshipGraph() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MaruneRelationshipTests-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = directory.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: directory) }

        let expected = try await writeRelationshipGraph(to: storeURL)
        let reopened = try readRelationshipGraph(from: storeURL, expected: expected)

        #expect(reopened.lifeAreas == [expected.lifeArea])
        #expect(reopened.categories == [expected.category])
        #expect(reopened.projects == [expected.project])
        #expect(reopened.steps == [expected.step])
        #expect(reopened.routines == [expected.routine])
        #expect(reopened.projectLifeArea == expected.lifeArea)
        #expect(reopened.stepProject == expected.project)
        #expect(reopened.routineLifeArea == expected.lifeArea)
        #expect(reopened.routineCategory == expected.category)
        #expect(reopened.lifeAreaCategories == [expected.category])
        #expect(reopened.lifeAreaProjects == [expected.project])
        #expect(reopened.lifeAreaRoutines == [expected.routine])
        #expect(reopened.categoryRoutines == [expected.routine])
        #expect(reopened.projectSteps == [expected.step])
    }

    private func writeLifeArea(to storeURL: URL) throws -> UUID {
        let persistence = try PersistenceController.temporaryDisk(at: storeURL)
        let service = LifeStructureService(context: persistence.container.mainContext)
        let lifeArea = try service.createLifeArea(name: "디스크 유지 영역")
        let id = lifeArea.id
        return id
    }

    private func readLifeAreas(from storeURL: URL) throws -> [(id: UUID, name: String)] {
        let persistence = try PersistenceController.temporaryDisk(at: storeURL)
        let service = LifeStructureService(context: persistence.container.mainContext)
        return try service.fetchLifeAreas(scope: .all).map { (id: $0.id, name: $0.name) }
    }

    private func writeRelationshipGraph(to storeURL: URL) async throws -> RelationshipGraphIDs {
        let persistence = try PersistenceController.temporaryDisk(at: storeURL)
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let projectService = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try lifeService.createLifeArea(name: "관계 저장 영역")
        let category = try lifeService.createActivityCategory(
            name: "관계 저장 분류",
            lifeArea: area
        )
        let project = try await projectService.createProject(
            title: "관계 저장 프로젝트",
            lifeArea: area
        )
        let step = try await projectService.createStep(in: project, title: "관계 저장 단계")
        let routine = try await routineService.createRoutine(
            title: "관계 저장 루틴",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: area,
            activityCategory: category
        )

        let ids = RelationshipGraphIDs(
            lifeArea: area.id,
            category: category.id,
            project: project.id,
            step: step.id,
            routine: routine.id
        )
        return ids
    }

    private func readRelationshipGraph(
        from storeURL: URL,
        expected: RelationshipGraphIDs
    ) throws -> RelationshipGraphSnapshot {
        let persistence = try PersistenceController.temporaryDisk(at: storeURL)
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let projectService = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let areas = try lifeService.fetchLifeAreas(scope: .all)
        let categories = try lifeService.fetchActivityCategories(scope: .all)
        let projects = try projectService.fetchProjects(scope: .all)
        let steps = try projectService.fetchSteps()
        let routines = try routineService.fetchRoutines(scope: .all)
        let area = areas.first { $0.id == expected.lifeArea }
        let category = categories.first { $0.id == expected.category }
        let project = projects.first { $0.id == expected.project }
        let step = steps.first { $0.id == expected.step }
        let routine = routines.first { $0.id == expected.routine }

        return RelationshipGraphSnapshot(
            lifeAreas: Set(areas.map(\.id)),
            categories: Set(categories.map(\.id)),
            projects: Set(projects.map(\.id)),
            steps: Set(steps.map(\.id)),
            routines: Set(routines.map(\.id)),
            projectLifeArea: project?.lifeArea?.id,
            stepProject: step?.project?.id,
            routineLifeArea: routine?.lifeArea?.id,
            routineCategory: routine?.activityCategory?.id,
            lifeAreaCategories: Set(area?.categories?.map(\.id) ?? []),
            lifeAreaProjects: Set(area?.projects?.map(\.id) ?? []),
            lifeAreaRoutines: Set(area?.routines?.map(\.id) ?? []),
            categoryRoutines: Set(category?.routines?.map(\.id) ?? []),
            projectSteps: Set(project?.steps?.map(\.id) ?? [])
        )
    }
}
