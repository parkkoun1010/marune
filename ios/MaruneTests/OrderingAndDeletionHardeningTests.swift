import Foundation
import Testing
@testable import Marune

@MainActor
struct OrderingAndDeletionHardeningTests {
    @Test("Creating a LifeArea after archiving the middle item avoids duplicate order")
    func lifeAreaCreateAfterMiddleArchiveHasUniqueOrder() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let first = try service.createLifeArea(name: "첫째")
        let middle = try service.createLifeArea(name: "둘째")
        let last = try service.createLifeArea(name: "셋째")

        try service.archiveLifeArea(middle)
        let created = try service.createLifeArea(name: "새 영역")

        let active = try service.fetchLifeAreas(scope: .activeOnly)
        #expect(active.map(\.id) == [first.id, last.id, created.id])
        #expect(active.map(\.sortOrder) == [0, 1, 2])
        #expect(Set(active.map(\.sortOrder)).count == active.count)
    }

    @Test("Restoring a LifeArea appends it to the active list")
    func lifeAreaRestoreAppendsToActiveList() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let first = try service.createLifeArea(name: "첫째")
        let middle = try service.createLifeArea(name: "둘째")
        let last = try service.createLifeArea(name: "셋째")

        try service.archiveLifeArea(middle)
        try service.restoreLifeArea(middle)

        let active = try service.fetchLifeAreas(scope: .activeOnly)
        #expect(active.map(\.id) == [first.id, last.id, middle.id])
        #expect(active.map(\.sortOrder) == [0, 1, 2])
    }

    @Test("Archiving a LifeArea normalizes remaining active order")
    func lifeAreaArchiveNormalizesActiveOrder() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let first = try service.createLifeArea(name: "첫째")
        let second = try service.createLifeArea(name: "둘째")
        let third = try service.createLifeArea(name: "셋째")
        let fourth = try service.createLifeArea(name: "넷째")

        try service.archiveLifeArea(second)

        let active = try service.fetchLifeAreas(scope: .activeOnly)
        #expect(active.map(\.id) == [first.id, third.id, fourth.id])
        #expect(active.map(\.sortOrder) == [0, 1, 2])
    }

    @Test("Creating a Category after archiving the middle item avoids duplicate order")
    func categoryCreateAfterMiddleArchiveHasUniqueOrder() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let area = try service.createLifeArea(name: "영역")
        let first = try service.createActivityCategory(name: "첫째", lifeArea: area)
        let middle = try service.createActivityCategory(name: "둘째", lifeArea: area)
        let last = try service.createActivityCategory(name: "셋째", lifeArea: area)

        try service.archiveActivityCategory(middle)
        let created = try service.createActivityCategory(name: "새 분류", lifeArea: area)

        let active = try activeCategories(in: area, using: service)
        #expect(active.map(\.id) == [first.id, last.id, created.id])
        #expect(active.map(\.sortOrder) == [0, 1, 2])
        #expect(Set(active.map(\.sortOrder)).count == active.count)
    }

    @Test("Restoring a Category appends it to its active group")
    func categoryRestoreAppendsToActiveGroup() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let area = try service.createLifeArea(name: "영역")
        let first = try service.createActivityCategory(name: "첫째", lifeArea: area)
        let middle = try service.createActivityCategory(name: "둘째", lifeArea: area)
        let last = try service.createActivityCategory(name: "셋째", lifeArea: area)

        try service.archiveActivityCategory(middle)
        try service.restoreActivityCategory(middle)

        let active = try activeCategories(in: area, using: service)
        #expect(active.map(\.id) == [first.id, last.id, middle.id])
        #expect(active.map(\.sortOrder) == [0, 1, 2])
    }

    @Test("Moving a Category appends it to the destination group")
    func categoryMoveAppendsToDestinationGroup() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let source = try service.createLifeArea(name: "원래 영역")
        let destination = try service.createLifeArea(name: "대상 영역")
        let moving = try service.createActivityCategory(name: "이동", lifeArea: source)
        let destinationFirst = try service.createActivityCategory(
            name: "대상 첫째",
            lifeArea: destination
        )
        let destinationSecond = try service.createActivityCategory(
            name: "대상 둘째",
            lifeArea: destination
        )

        try service.updateActivityCategory(
            moving,
            name: moving.name,
            lifeArea: destination
        )

        let destinationGroup = try activeCategories(in: destination, using: service)
        #expect(destinationGroup.map(\.id) == [
            destinationFirst.id,
            destinationSecond.id,
            moving.id,
        ])
        #expect(destinationGroup.map(\.sortOrder) == [0, 1, 2])
    }

    @Test("Moving a Category normalizes its original group")
    func categoryMoveNormalizesOriginalGroup() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let source = try service.createLifeArea(name: "원래 영역")
        let destination = try service.createLifeArea(name: "대상 영역")
        let first = try service.createActivityCategory(name: "첫째", lifeArea: source)
        let moving = try service.createActivityCategory(name: "둘째", lifeArea: source)
        let last = try service.createActivityCategory(name: "셋째", lifeArea: source)

        try service.updateActivityCategory(
            moving,
            name: moving.name,
            lifeArea: destination
        )

        let originalGroup = try activeCategories(in: source, using: service)
        #expect(originalGroup.map(\.id) == [first.id, last.id])
        #expect(originalGroup.map(\.sortOrder) == [0, 1])
    }

    @Test("Moving a Category to unassigned follows the same ordering rules")
    func categoryMoveToUnassignedAppendsAndNormalizes() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let area = try service.createLifeArea(name: "영역")
        let first = try service.createActivityCategory(name: "첫째", lifeArea: area)
        let moving = try service.createActivityCategory(name: "둘째", lifeArea: area)
        let unassigned = try service.createActivityCategory(name: "기존 미분류")

        try service.updateActivityCategory(moving, name: moving.name, lifeArea: nil)

        let sourceGroup = try activeCategories(in: area, using: service)
        let unassignedGroup = try activeCategories(in: nil, using: service)
        #expect(sourceGroup.map(\.id) == [first.id])
        #expect(sourceGroup.map(\.sortOrder) == [0])
        #expect(unassignedGroup.map(\.id) == [unassigned.id, moving.id])
        #expect(unassignedGroup.map(\.sortOrder) == [0, 1])
    }

    @Test("Rejected Category movement leaves both groups and the relationship unchanged")
    func rejectedCategoryMoveLeavesBothGroupsUnchanged() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let source = try lifeService.createLifeArea(name: "원래 영역")
        let destination = try lifeService.createLifeArea(name: "대상 영역")
        let first = try lifeService.createActivityCategory(name: "첫째", lifeArea: source)
        let moving = try lifeService.createActivityCategory(name: "둘째", lifeArea: source)
        let last = try lifeService.createActivityCategory(name: "셋째", lifeArea: source)
        let destinationFirst = try lifeService.createActivityCategory(
            name: "대상 첫째",
            lifeArea: destination
        )
        let destinationSecond = try lifeService.createActivityCategory(
            name: "대상 둘째",
            lifeArea: destination
        )
        _ = try await routineService.createRoutine(
            title: "연결 루틴",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: source,
            activityCategory: moving
        )
        let sourceIDs = [first, moving, last].map(\.id)
        let sourceOrders = [first, moving, last].map(\.sortOrder)
        let destinationIDs = [destinationFirst, destinationSecond].map(\.id)
        let destinationOrders = [destinationFirst, destinationSecond].map(\.sortOrder)
        let originalUpdatedAt = moving.updatedAt

        expectDomainError(.activityCategoryMoveWouldInvalidateRoutines(count: 1)) {
            try lifeService.updateActivityCategory(
                moving,
                name: "바뀌면 안 됨",
                lifeArea: destination,
                at: Date(timeIntervalSince1970: 90_000)
            )
        }

        #expect(moving.name == "둘째")
        #expect(moving.lifeArea?.id == source.id)
        #expect(moving.updatedAt == originalUpdatedAt)
        #expect([first, moving, last].map(\.id) == sourceIDs)
        #expect([first, moving, last].map(\.sortOrder) == sourceOrders)
        #expect([destinationFirst, destinationSecond].map(\.id) == destinationIDs)
        #expect(
            [destinationFirst, destinationSecond].map(\.sortOrder)
                == destinationOrders
        )
    }

    @Test("Ordering survives closing and reopening a temporary disk store")
    func orderingPersistsAfterDiskReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MaruneOrderingHardening-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = directory.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: directory) }

        let expected = try writeReorderedGraph(to: storeURL)
        let reopened = try readReorderedGraph(from: storeURL)

        #expect(reopened == expected)
    }

    @Test("Active LifeArea permanent deletion is rejected")
    func activeLifeAreaPermanentDeleteIsRejected() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let area = try service.createLifeArea(name: "활성 영역")

        expectDomainError(.lifeAreaPermanentDeleteRequiresArchive) {
            try service.permanentlyDeleteLifeArea(area)
        }

        #expect(try service.fetchLifeAreas(scope: .activeOnly).map(\.id) == [area.id])
        #expect(
            DomainErrorPresentation.message(for: .lifeAreaPermanentDeleteRequiresArchive)
                == "카테고리는 먼저 보관한 뒤 영구 삭제할 수 있어요."
        )
    }

    @Test("Active ActivityCategory permanent deletion is rejected")
    func activeCategoryPermanentDeleteIsRejected() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let category = try service.createActivityCategory(name: "활성 분류")

        expectDomainError(.activityCategoryPermanentDeleteRequiresArchive) {
            try service.permanentlyDeleteActivityCategory(category)
        }

        #expect(
            try service.fetchActivityCategories(scope: .activeOnly).map(\.id)
                == [category.id]
        )
        #expect(
            DomainErrorPresentation.message(
                for: .activityCategoryPermanentDeleteRequiresArchive
            ) == "세부 카테고리는 먼저 보관한 뒤 영구 삭제할 수 있어요."
        )
    }

    @Test("Active Project permanent deletion is rejected")
    func activeProjectPermanentDeleteIsRejected() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let project = try await service.createProject(title: "활성 프로젝트", lifeArea: area)

        await expectDomainError(.projectPermanentDeleteRequiresArchive) {
            try await service.permanentlyDeleteProject(project)
        }

        #expect(try service.fetchProjects(scope: .activeOnly).map(\.id) == [project.id])
        #expect(
            DomainErrorPresentation.message(for: .projectPermanentDeleteRequiresArchive)
                == "프로젝트는 먼저 보관한 뒤 영구 삭제할 수 있어요."
        )
    }

    @Test("Active Routine permanent deletion is rejected")
    func activeRoutinePermanentDeleteIsRejected() async throws {
        let persistence = try PersistenceController.preview()
        let service = RoutineService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let routine = try await service.createRoutine(
            title: "활성 루틴",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: area
        )

        await expectDomainError(.routinePermanentDeleteRequiresArchive) {
            try await service.permanentlyDeleteRoutine(routine)
        }

        #expect(try service.fetchRoutines(scope: .activeOnly).map(\.id) == [routine.id])
        #expect(
            DomainErrorPresentation.message(for: .routinePermanentDeleteRequiresArchive)
                == "루틴은 먼저 보관한 뒤 영구 삭제할 수 있어요."
        )
    }

    @Test("Each archive-capable model can be permanently deleted after archive")
    func archivedModelsCanBePermanentlyDeleted() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let projectService = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try lifeService.createLifeArea(name: "빈 영역")
        let ownerArea = try lifeService.createLifeArea(name: "소유 영역")
        let category = try lifeService.createActivityCategory(name: "분류")
        let project = try await projectService.createProject(title: "프로젝트", lifeArea: ownerArea)
        let routine = try await routineService.createRoutine(
            title: "루틴",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: ownerArea
        )

        try lifeService.archiveLifeArea(area)
        try lifeService.archiveActivityCategory(category)
        try await projectService.archiveProject(project)
        try await routineService.archiveRoutine(routine)
        try lifeService.permanentlyDeleteLifeArea(area)
        try lifeService.permanentlyDeleteActivityCategory(category)
        try await projectService.permanentlyDeleteProject(project)
        try await routineService.permanentlyDeleteRoutine(routine)

        #expect(try lifeService.fetchLifeAreas(scope: .all).map(\.id) == [ownerArea.id])
        #expect(try lifeService.fetchActivityCategories(scope: .all).isEmpty)
        #expect(try projectService.fetchProjects(scope: .all).isEmpty)
        #expect(try routineService.fetchRoutines(scope: .all).isEmpty)
    }

    @Test("Archived deletion preserves nullify rules and ProjectStep cascade")
    func archivedDeletionPreservesRelationships() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let projectService = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try lifeService.createLifeArea(name: "영역")
        let targetArea = try lifeService.createLifeArea(name: "대상 영역")
        let category = try lifeService.createActivityCategory(name: "분류", lifeArea: area)
        let project = try await projectService.createProject(title: "프로젝트", lifeArea: area)
        let step = try await projectService.createStep(in: project, title: "단계")
        let routine = try await routineService.createRoutine(
            title: "루틴",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: area,
            activityCategory: category
        )

        try await routineService.archiveRoutine(routine)
        try lifeService.archiveActivityCategory(category)
        try lifeService.permanentlyDeleteActivityCategory(category)
        let afterCategoryDeletion = try #require(
            try routineService.fetchRoutines(scope: .all).first { $0.id == routine.id }
        )
        #expect(afterCategoryDeletion.activityCategory == nil)
        #expect(afterCategoryDeletion.lifeArea?.id == area.id)

        try await projectService.archiveProject(project)
        try lifeService.archiveLifeArea(area)
        let impact = try await persistence.planningOwner.lifeAreaDeletionImpact(lifeAreaID: area.id)
        _ = try await persistence.planningOwner.reassignDependentsAndDeleteLifeArea(
            sourceLifeAreaID: area.id,
            targetLifeAreaID: targetArea.id,
            expectedImpactFingerprint: impact.fingerprint,
            at: Date(timeIntervalSince1970: 110_000)
        )
        let afterAreaDeletion = try #require(
            try routineService.fetchRoutines(scope: .all).first { $0.id == routine.id }
        )
        let archivedProject = try #require(
            try projectService.fetchProjects(scope: .all).first { $0.id == project.id }
        )
        #expect(afterAreaDeletion.lifeArea?.id == targetArea.id)
        #expect(archivedProject.lifeArea?.id == targetArea.id)
        #expect(try projectService.fetchSteps().map(\.id) == [step.id])

        try await projectService.permanentlyDeleteProject(project)
        #expect(try projectService.fetchSteps().isEmpty)
        #expect(try routineService.fetchRoutines(scope: .archivedOnly).map(\.id) == [routine.id])
    }

    private struct ReorderedGraph: Equatable {
        let lifeAreas: [(UUID, Int)]
        let sourceCategories: [(UUID, Int)]
        let destinationCategories: [(UUID, Int)]

        static func == (lhs: ReorderedGraph, rhs: ReorderedGraph) -> Bool {
            lhs.lifeAreas.elementsEqual(rhs.lifeAreas) { $0.0 == $1.0 && $0.1 == $1.1 }
                && lhs.sourceCategories.elementsEqual(rhs.sourceCategories) {
                    $0.0 == $1.0 && $0.1 == $1.1
                }
                && lhs.destinationCategories.elementsEqual(rhs.destinationCategories) {
                    $0.0 == $1.0 && $0.1 == $1.1
                }
        }
    }

    private func activeCategories(
        in lifeArea: LifeArea?,
        using service: LifeStructureService
    ) throws -> [ActivityCategory] {
        let lifeAreaID = lifeArea?.id
        return try service.fetchActivityCategories(scope: .activeOnly)
            .filter { $0.lifeArea?.id == lifeAreaID }
    }

    private func writeReorderedGraph(to storeURL: URL) throws -> ReorderedGraph {
        let persistence = try PersistenceController.temporaryDisk(at: storeURL)
        let service = LifeStructureService(context: persistence.container.mainContext)
        let source = try service.createLifeArea(name: "원래 영역")
        let archived = try service.createLifeArea(name: "보관할 영역")
        let destination = try service.createLifeArea(name: "대상 영역")
        try service.archiveLifeArea(archived)
        try service.restoreLifeArea(archived)

        let first = try service.createActivityCategory(name: "첫째", lifeArea: source)
        let middle = try service.createActivityCategory(name: "둘째", lifeArea: source)
        _ = try service.createActivityCategory(name: "셋째", lifeArea: source)
        try service.archiveActivityCategory(middle)
        try service.restoreActivityCategory(middle)
        try service.updateActivityCategory(first, name: first.name, lifeArea: destination)

        return ReorderedGraph(
            lifeAreas: try service.fetchLifeAreas(scope: .activeOnly)
                .map { ($0.id, $0.sortOrder) },
            sourceCategories: try activeCategories(in: source, using: service)
                .map { ($0.id, $0.sortOrder) },
            destinationCategories: try activeCategories(in: destination, using: service)
                .map { ($0.id, $0.sortOrder) }
        )
    }

    private func readReorderedGraph(from storeURL: URL) throws -> ReorderedGraph {
        let persistence = try PersistenceController.temporaryDisk(at: storeURL)
        let service = LifeStructureService(context: persistence.container.mainContext)
        let areas = try service.fetchLifeAreas(scope: .activeOnly)
        let source = areas.first { $0.name == "원래 영역" }
        let destination = areas.first { $0.name == "대상 영역" }

        return ReorderedGraph(
            lifeAreas: areas.map { ($0.id, $0.sortOrder) },
            sourceCategories: try activeCategories(in: source, using: service)
                .map { ($0.id, $0.sortOrder) },
            destinationCategories: try activeCategories(in: destination, using: service)
                .map { ($0.id, $0.sortOrder) }
        )
    }
}
