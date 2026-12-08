import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct Phase3BMigrationTests {
    private struct Fixture {
        let activeAreaID: UUID
        let archivedAreaID: UUID
        let categoryID: UUID
        let projectID: UUID
        let firstStepID: UUID
        let secondStepID: UUID
        let routineID: UUID
        let createdAt: Date
        let updatedAt: Date
        let deadline: Date
        let archivedAt: Date
    }

    @Test("MaruneSchemaV1 remains the frozen five-model Phase 2 schema")
    func v1SchemaRemainsFrozen() {
        #expect(MaruneSchemaV1.versionIdentifier == Schema.Version(1, 0, 0))
        #expect(MaruneSchemaV1.models.count == 5)
        #expect(MaruneSchemaV2.versionIdentifier == Schema.Version(2, 0, 0))
        #expect(MaruneSchemaV2.models.count == 11)
        #expect(MaruneSchemaV3.versionIdentifier == Schema.Version(3, 0, 0))
        #expect(MaruneSchemaV3.models.count == 12)
        #expect(MaruneMigrationPlan.schemas.count == 5)
        #expect(MaruneMigrationPlan.stages.count == 4)
    }

    @Test("A closed V1 fixture reaches a validated V6 generation and reopens without data loss")
    func v1FixtureMigratesAndReopens() async throws {
        let directory = temporaryDirectory(prefix: "MaruneV1ToV2")
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: directory) }

        let bootstrap = StoreGenerationBootstrap(maruneRoot: directory)
        guard case .active(let source, _) = try bootstrap.bootstrap() else {
            Issue.record("Expected a source generation")
            return
        }
        let storeURL = try bootstrap.storeURL(source)
        let fixture = try writeV1Fixture(to: storeURL)
        try upgradeLegacyFixtureToV5(at: storeURL)
        // The marker identifies the source stack that may migrate any frozen
        // fixture to V5 before the separate V6 candidate is created.
        try bootstrap.writeSchemaVersion(.v5, for: source)
        // The frozen fixture goes V5 → V6 → V7 → V8 → V9 → V10 → V11, the generation the current stack opens.
        let migrated = try V11StoreGenerationMigrationCoordinator(
            bootstrap: bootstrap
        ).prepareActiveGeneration(source)
        let migratedURL = try bootstrap.storeURL(migrated.activeGeneration)

        try await verifyMigratedV2Store(at: migratedURL, fixture: fixture, exerciseServices: true)
        try await verifyMigratedV2Store(at: migratedURL, fixture: fixture, exerciseServices: false)
    }

    private func writeV1Fixture(to storeURL: URL) throws -> Fixture {
        let schema = Schema(versionedSchema: MaruneSchemaV1.self)
        let configuration = ModelConfiguration(
            "Marune",
            schema: schema,
            url: storeURL,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext

        let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        let updatedAt = Date(timeIntervalSince1970: 1_700_000_100)
        let archivedAt = Date(timeIntervalSince1970: 1_700_000_200)
        let deadline = Date(timeIntervalSince1970: 1_710_000_000)

        let activeArea = MaruneSchemaV1.LifeArea(
            name: "이전 창작 영역",
            sortOrder: 4,
            symbolName: "paintpalette",
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        let archivedArea = MaruneSchemaV1.LifeArea(
            name: "이전 보관 영역",
            sortOrder: 9,
            symbolName: nil,
            createdAt: createdAt,
            updatedAt: archivedAt,
            archivedAt: archivedAt
        )
        let category = MaruneSchemaV1.ActivityCategory(
            name: "작곡",
            sortOrder: 3,
            lifeArea: activeArea,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        let project = MaruneSchemaV1.Project(
            title: "앨범 완성",
            notes: "기존 메모",
            outcome: "발매",
            completionCriteria: "마스터 승인",
            deadline: deadline,
            status: .active,
            paceState: .frontline,
            sortOrder: 7,
            lifeArea: activeArea,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        let firstStep = MaruneSchemaV1.ProjectStep(
            title: "편곡",
            notes: "스트링 포함",
            status: .inProgress,
            estimatedMinutes: 180,
            isCritical: true,
            sortOrder: 2,
            project: project,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        let secondStep = MaruneSchemaV1.ProjectStep(
            title: "믹스",
            status: .notStarted,
            estimatedMinutes: 240,
            sortOrder: 5,
            project: project,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        let routine = MaruneSchemaV1.Routine(
            title: "발성 연습",
            notes: "기존 루틴 메모",
            paceState: .maintenance,
            normalMinutes: 40,
            reducedMinutes: 20,
            minimumMinutes: 8,
            targetOccurrencesPerWeek: 4,
            sortOrder: 6,
            lifeArea: activeArea,
            activityCategory: category,
            createdAt: createdAt,
            updatedAt: updatedAt
        )

        [activeArea, archivedArea].forEach(context.insert)
        context.insert(category)
        context.insert(project)
        context.insert(firstStep)
        context.insert(secondStep)
        context.insert(routine)
        try context.save()

        return Fixture(
            activeAreaID: activeArea.id,
            archivedAreaID: archivedArea.id,
            categoryID: category.id,
            projectID: project.id,
            firstStepID: firstStep.id,
            secondStepID: secondStep.id,
            routineID: routine.id,
            createdAt: createdAt,
            updatedAt: updatedAt,
            deadline: deadline,
            archivedAt: archivedAt
        )
    }

    private func verifyMigratedV2Store(
        at storeURL: URL,
        fixture: Fixture,
        exerciseServices: Bool
    ) async throws {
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
        let blocks = try context.fetch(FetchDescriptor<ScheduledBlock>())

        let activeArea = try #require(areas.first { $0.id == fixture.activeAreaID })
        let archivedArea = try #require(areas.first { $0.id == fixture.archivedAreaID })
        let category = try #require(categories.first { $0.id == fixture.categoryID })
        let project = try #require(projects.first { $0.id == fixture.projectID })
        let firstStep = try #require(steps.first { $0.id == fixture.firstStepID })
        let secondStep = try #require(steps.first { $0.id == fixture.secondStepID })
        let routine = try #require(routines.first { $0.id == fixture.routineID })
        let areaCategoryIDs = Set((activeArea.categories ?? []).map(\.id))
        let areaProjectIDs = Set((activeArea.projects ?? []).map(\.id))
        let areaRoutineIDs = Set((activeArea.routines ?? []).map(\.id))
        let categoryRoutineIDs = Set((category.routines ?? []).map(\.id))

        #expect(Set(areas.map(\.id)).isSuperset(of: [fixture.activeAreaID, fixture.archivedAreaID]))
        #expect(activeArea.name == "이전 창작 영역")
        #expect(activeArea.sortOrder == 4)
        #expect(activeArea.symbolName == "paintpalette")
        #expect(activeArea.createdAt == fixture.createdAt)
        #expect(activeArea.updatedAt == fixture.updatedAt)
        #expect(activeArea.archivedAt == nil)
        #expect(archivedArea.name == "이전 보관 영역")
        #expect(archivedArea.sortOrder == 9)
        #expect(archivedArea.symbolName == nil)
        #expect(archivedArea.createdAt == fixture.createdAt)
        #expect(archivedArea.updatedAt == fixture.archivedAt)
        #expect(archivedArea.archivedAt == fixture.archivedAt)
        #expect(category.name == "작곡")
        #expect(category.sortOrder == 3)
        #expect(category.createdAt == fixture.createdAt)
        #expect(category.updatedAt == fixture.updatedAt)
        #expect(category.archivedAt == nil)
        #expect(category.lifeArea?.id == fixture.activeAreaID)
        #expect(project.lifeArea?.id == fixture.activeAreaID)
        #expect(project.title == "앨범 완성")
        #expect(project.deadline == fixture.deadline)
        #expect(project.notes == "기존 메모")
        #expect(project.outcome == "발매")
        #expect(project.completionCriteria == "마스터 승인")
        #expect(project.status == .active)
        #expect(project.paceState == .frontline)
        #expect(project.sortOrder == 7)
        #expect(project.createdAt == fixture.createdAt)
        #expect(project.updatedAt == fixture.updatedAt)
        #expect(project.archivedAt == nil)
        #expect(Set(steps.map(\.id)).isSuperset(of: [fixture.firstStepID, fixture.secondStepID]))
        #expect(Set(project.steps?.map(\.id) ?? []) == [fixture.firstStepID, fixture.secondStepID])
        #expect(firstStep.title == "편곡")
        #expect(firstStep.notes == "스트링 포함")
        #expect(firstStep.status == .inProgress)
        #expect(firstStep.estimatedMinutes == 180)
        #expect(firstStep.isCritical)
        #expect(firstStep.sortOrder == 2)
        #expect(firstStep.completedAt == nil)
        #expect(firstStep.createdAt == fixture.createdAt)
        #expect(firstStep.updatedAt == fixture.updatedAt)
        #expect(firstStep.project?.id == fixture.projectID)
        #expect(secondStep.title == "믹스")
        #expect(secondStep.notes == nil)
        #expect(secondStep.status == .notStarted)
        #expect(secondStep.estimatedMinutes == 240)
        #expect(!secondStep.isCritical)
        #expect(secondStep.sortOrder == 5)
        #expect(secondStep.completedAt == nil)
        #expect(secondStep.createdAt == fixture.createdAt)
        #expect(secondStep.updatedAt == fixture.updatedAt)
        #expect(secondStep.project?.id == fixture.projectID)
        #expect(routine.title == "발성 연습")
        #expect(routine.notes == "기존 루틴 메모")
        #expect(routine.paceState == .maintenance)
        #expect(routine.lifeArea?.id == fixture.activeAreaID)
        #expect(routine.activityCategory?.id == fixture.categoryID)
        #expect(routine.normalMinutes == 40)
        #expect(routine.reducedMinutes == 20)
        #expect(routine.minimumMinutes == 8)
        #expect(routine.targetOccurrencesPerWeek == 4)
        #expect(routine.sortOrder == 6)
        #expect(routine.createdAt == fixture.createdAt)
        #expect(routine.updatedAt == fixture.updatedAt)
        #expect(routine.archivedAt == nil)
        #expect(areaCategoryIDs.contains(fixture.categoryID))
        #expect(areaProjectIDs.contains(fixture.projectID))
        #expect(areaRoutineIDs.contains(fixture.routineID))
        #expect(categoryRoutineIDs.contains(fixture.routineID))
        #expect(activeArea.scheduledBlocks?.isEmpty ?? true)
        #expect(routine.occurrences?.isEmpty ?? true)
        #expect(project.steps?.allSatisfy { $0.workBlocks?.isEmpty ?? true } == true)
        #expect(blocks.isEmpty)

        guard exerciseServices else { return }

        let newArea = try lifeService.createLifeArea(name: "마이그레이션 후 영역")
        let newCategory = try lifeService.createActivityCategory(name: "새 분류", lifeArea: newArea)
        let newProject = try await projectService.createProject(title: "새 프로젝트", lifeArea: newArea)
        _ = try await projectService.createStep(in: newProject, title: "새 단계")
        _ = try await routineService.createRoutine(
            title: "새 루틴",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 2,
            lifeArea: newArea,
            activityCategory: newCategory
        )

        let lifeViewModel = LifeStructureViewModel(context: context)
        let projectViewModel = ProjectListViewModel(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let routineViewModel = RoutineListViewModel(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        #expect(lifeViewModel.refresh())
        #expect(projectViewModel.refresh())
        #expect(routineViewModel.refresh())
        #expect(lifeViewModel.activeLifeAreas.contains { $0.id == newArea.id })
        #expect(projectViewModel.activeProjects.contains { $0.id == newProject.id })
    }

    private func temporaryDirectory(prefix: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(
            "\(prefix)-\(UUID().uuidString)",
            isDirectory: true
        )
    }

    private func upgradeLegacyFixtureToV5(at storeURL: URL) throws {
        let schema = Schema(versionedSchema: MaruneSchemaV5.self)
        let configuration = ModelConfiguration(
            "MaruneV5RegressionSource",
            schema: schema,
            url: storeURL,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        _ = try ModelContainer(
            for: schema,
            migrationPlan: MaruneMigrationPlan.self,
            configurations: [configuration]
        )
    }
}
