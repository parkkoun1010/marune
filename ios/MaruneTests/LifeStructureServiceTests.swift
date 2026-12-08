import Foundation
import Testing
@testable import Marune

@MainActor
struct LifeStructureServiceTests {
    @Test("Default LifeArea seed is idempotent")
    func defaultSeedIsIdempotent() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let date = Date(timeIntervalSince1970: 1_000)

        let firstSeed = try service.seedDefaultLifeAreas(at: date)
        let secondSeed = try service.seedDefaultLifeAreas(at: date)
        let allAreas = try service.fetchLifeAreas(scope: .all)

        #expect(firstSeed.count == 6)
        #expect(secondSeed.count == 6)
        #expect(allAreas.count == 6)
        #expect(Set(allAreas.map(\.id)).count == 6)
        #expect(allAreas.map(\.name) == ["창작", "커리어·학업", "건강", "생활", "관계", "휴식"])
    }

    @Test("LifeArea supports create, update, and archive")
    func createUpdateAndArchiveLifeArea() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let createdAt = Date(timeIntervalSince1970: 2_000)
        let updatedAt = Date(timeIntervalSince1970: 3_000)
        let archivedAt = Date(timeIntervalSince1970: 4_000)

        let area = try service.createLifeArea(
            name: "초기 영역",
            symbolName: "circle",
            at: createdAt
        )
        try service.updateLifeArea(
            area,
            name: "수정된 영역",
            symbolName: "star",
            at: updatedAt
        )
        try service.archiveLifeArea(area, at: archivedAt)

        let stored = try #require(service.fetchLifeAreas(scope: .archivedOnly).first)
        #expect(stored.name == "수정된 영역")
        #expect(stored.sortOrder == 0)
        #expect(stored.symbolName == "star")
        #expect(stored.createdAt == createdAt)
        #expect(stored.updatedAt == archivedAt)
        #expect(stored.archivedAt == archivedAt)
    }

    @Test("ActivityCategory retains its LifeArea relationship")
    func activityCategoryLifeAreaRelationship() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let area = try service.createLifeArea(name: "건강")

        let category = try service.createActivityCategory(
            name: "운동",
            lifeArea: area
        )

        #expect(category.lifeArea?.id == area.id)
        #expect(area.categories?.contains(where: { $0.id == category.id }) == true)
        #expect(try service.fetchActivityCategories(scope: .activeOnly).first?.lifeArea?.id == area.id)
    }

    @Test("LifeStructureService blocks LifeArea deletion when a Category still depends on it")
    func lifeAreaPermanentDeleteRequiresDependencyResolutionForCategory() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let area = try service.createLifeArea(name: "생활")
        let category = try service.createActivityCategory(
            name: "집안일",
            lifeArea: area
        )

        try service.archiveActivityCategory(category)
        try service.archiveLifeArea(area)
        expectDomainError(.lifeAreaDeletionRequiresResolution) {
            try service.permanentlyDeleteLifeArea(area)
        }
        #expect(category.lifeArea?.id == area.id)
    }

    @Test("LifeStructureService blocks LifeArea deletion when a Project still depends on it")
    func lifeAreaPermanentDeleteRequiresDependencyResolutionForProject() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let projectService = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try lifeService.createLifeArea(name: "창작")
        let project = try await projectService.createProject(title: "앨범", lifeArea: area)

        try await projectService.archiveProject(project)
        try lifeService.archiveLifeArea(area)
        expectDomainError(.lifeAreaDeletionRequiresResolution) {
            try lifeService.permanentlyDeleteLifeArea(area)
        }
        #expect(project.lifeArea?.id == area.id)
    }
}
