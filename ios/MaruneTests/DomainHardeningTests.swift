import Foundation
import Testing
@testable import Marune

@MainActor
struct DomainHardeningTests {
    @Test("ActivityCategory update succeeds when it remains in the Routine LifeArea")
    func categoryUpdateWithinSameLifeAreaSucceeds() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try lifeService.createLifeArea(name: "건강")
        let category = try lifeService.createActivityCategory(name: "운동", lifeArea: area)
        let routine = try await routineService.createRoutine(
            title: "근력 운동",
            normalMinutes: 60,
            reducedMinutes: 30,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            lifeArea: area,
            activityCategory: category
        )
        let updatedAt = Date(timeIntervalSince1970: 10_000)

        try lifeService.updateActivityCategory(
            category,
            name: "웨이트",
            lifeArea: area,
            at: updatedAt
        )

        #expect(category.name == "웨이트")
        #expect(category.lifeArea?.id == area.id)
        #expect(category.updatedAt == updatedAt)
        #expect(routine.lifeArea?.id == area.id)
        #expect(routine.activityCategory?.id == category.id)
    }

    @Test("ActivityCategory move to a different Routine LifeArea is rejected")
    func categoryMoveToDifferentLifeAreaIsRejected() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let health = try lifeService.createLifeArea(name: "건강")
        let rest = try lifeService.createLifeArea(name: "휴식")
        let category = try lifeService.createActivityCategory(name: "운동", lifeArea: health)
        _ = try await routineService.createRoutine(
            title: "운동",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: health,
            activityCategory: category
        )

        expectDomainError(.activityCategoryMoveWouldInvalidateRoutines(count: 1)) {
            try lifeService.updateActivityCategory(
                category,
                name: category.name,
                lifeArea: rest
            )
        }

        #expect(category.lifeArea?.id == health.id)
    }

    @Test("ActivityCategory move to nil is rejected when a linked Routine has a LifeArea")
    func categoryMoveToNilIsRejected() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try lifeService.createLifeArea(name: "창작")
        let category = try lifeService.createActivityCategory(name: "작곡", lifeArea: area)
        _ = try await routineService.createRoutine(
            title: "작곡 연습",
            normalMinutes: 60,
            reducedMinutes: 30,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 5,
            lifeArea: area,
            activityCategory: category
        )

        expectDomainError(.activityCategoryMoveWouldInvalidateRoutines(count: 1)) {
            try lifeService.updateActivityCategory(
                category,
                name: category.name,
                lifeArea: nil
            )
        }

        #expect(category.lifeArea?.id == area.id)
    }

    @Test("ActivityCategory move is rejected when a linked Routine has no LifeArea")
    func categoryMoveIsRejectedWhenRoutineLifeAreaIsNil() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let originalArea = try lifeService.createLifeArea(name: "생활")
        let destinationArea = try lifeService.createLifeArea(name: "관계")
        let category = try lifeService.createActivityCategory(
            name: "연락",
            lifeArea: originalArea
        )
        let routine = Routine(
            title: "안부 연락",
            normalMinutes: 20,
            reducedMinutes: 10,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 2,
            lifeArea: nil,
            activityCategory: category
        )
        context.insert(routine)
        try context.save()

        expectDomainError(.activityCategoryMoveWouldInvalidateRoutines(count: 1)) {
            try lifeService.updateActivityCategory(
                category,
                name: category.name,
                lifeArea: destinationArea
            )
        }

        #expect(category.lifeArea?.id == originalArea.id)
        #expect(routine.lifeArea == nil)
        #expect(routine.activityCategory?.id == category.id)
    }

    @Test("Rejected ActivityCategory move leaves Category and Routines unchanged")
    func rejectedCategoryMoveIsAtomic() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let originalArea = try lifeService.createLifeArea(name: "커리어·학업")
        let destinationArea = try lifeService.createLifeArea(name: "휴식")
        let originalUpdatedAt = Date(timeIntervalSince1970: 11_000)
        let category = try lifeService.createActivityCategory(
            name: "공부",
            lifeArea: originalArea,
            at: originalUpdatedAt
        )
        let firstRoutine = try await routineService.createRoutine(
            title: "전공 공부",
            normalMinutes: 90,
            reducedMinutes: 45,
            minimumMinutes: 15,
            targetOccurrencesPerWeek: 5,
            lifeArea: originalArea,
            activityCategory: category
        )
        let secondRoutine = try await routineService.createRoutine(
            title: "복습",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: originalArea,
            activityCategory: category
        )

        expectDomainError(.activityCategoryMoveWouldInvalidateRoutines(count: 2)) {
            try lifeService.updateActivityCategory(
                category,
                name: "변경되면 안 됨",
                lifeArea: destinationArea,
                at: Date(timeIntervalSince1970: 12_000)
            )
        }

        #expect(category.name == "공부")
        #expect(category.sortOrder == 0)
        #expect(category.lifeArea?.id == originalArea.id)
        #expect(category.updatedAt == originalUpdatedAt)
        #expect(firstRoutine.lifeArea?.id == originalArea.id)
        #expect(firstRoutine.activityCategory?.id == category.id)
        #expect(secondRoutine.lifeArea?.id == originalArea.id)
        #expect(secondRoutine.activityCategory?.id == category.id)
        #expect(
            try routineService.fetchRoutines(scope: .all)
                .count { $0.activityCategory?.id == category.id } == 2
        )
    }

    @Test("ArchiveScope filters all archive-capable models explicitly")
    func archiveScopesFilterAllArchiveCapableModels() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let projectService = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))

        let activeArea = try lifeService.createLifeArea(name: "활성 영역")
        let archivedArea = try lifeService.createLifeArea(name: "보관 영역")
        try lifeService.archiveLifeArea(archivedArea)

        let activeCategory = try lifeService.createActivityCategory(name: "활성 분류")
        let archivedCategory = try lifeService.createActivityCategory(name: "보관 분류")
        try lifeService.archiveActivityCategory(archivedCategory)

        let activeProject = try await projectService.createProject(title: "활성 프로젝트", lifeArea: activeArea)
        let archivedProject = try await projectService.createProject(title: "보관 프로젝트", lifeArea: activeArea)
        try await projectService.archiveProject(archivedProject)

        let activeRoutine = try await routineService.createRoutine(
            title: "활성 루틴",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: activeArea
        )
        let archivedRoutine = try await routineService.createRoutine(
            title: "보관 루틴",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: activeArea
        )
        try await routineService.archiveRoutine(archivedRoutine)

        #expect(Set(try lifeService.fetchLifeAreas(scope: .activeOnly).map(\.id)) == [activeArea.id])
        #expect(Set(try lifeService.fetchLifeAreas(scope: .archivedOnly).map(\.id)) == [archivedArea.id])
        #expect(Set(try lifeService.fetchLifeAreas(scope: .all).map(\.id)) == [activeArea.id, archivedArea.id])

        #expect(Set(try lifeService.fetchActivityCategories(scope: .activeOnly).map(\.id)) == [activeCategory.id])
        #expect(Set(try lifeService.fetchActivityCategories(scope: .archivedOnly).map(\.id)) == [archivedCategory.id])
        #expect(Set(try lifeService.fetchActivityCategories(scope: .all).map(\.id)) == [activeCategory.id, archivedCategory.id])

        #expect(Set(try projectService.fetchProjects(scope: .activeOnly).map(\.id)) == [activeProject.id])
        #expect(Set(try projectService.fetchProjects(scope: .archivedOnly).map(\.id)) == [archivedProject.id])
        #expect(Set(try projectService.fetchProjects(scope: .all).map(\.id)) == [activeProject.id, archivedProject.id])

        #expect(Set(try routineService.fetchRoutines(scope: .activeOnly).map(\.id)) == [activeRoutine.id])
        #expect(Set(try routineService.fetchRoutines(scope: .archivedOnly).map(\.id)) == [archivedRoutine.id])
        #expect(Set(try routineService.fetchRoutines(scope: .all).map(\.id)) == [activeRoutine.id, archivedRoutine.id])
    }

    @Test("Restore APIs reactivate archived models and are idempotent")
    func restoreAPIsAreIdempotent() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let projectService = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let archivedAt = Date(timeIntervalSince1970: 13_000)
        let restoredAt = Date(timeIntervalSince1970: 14_000)
        let redundantRestoreAt = Date(timeIntervalSince1970: 15_000)

        let area = try lifeService.createLifeArea(name: "영역")
        let category = try lifeService.createActivityCategory(name: "분류")
        let project = try await projectService.createProject(title: "프로젝트", lifeArea: area)
        let routine = try await routineService.createRoutine(
            title: "루틴",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: area
        )
        try await projectService.archiveProject(project, at: archivedAt)
        try await routineService.archiveRoutine(routine, at: archivedAt)
        try lifeService.archiveLifeArea(area, at: archivedAt)
        try lifeService.archiveActivityCategory(category, at: archivedAt)

        try lifeService.restoreLifeArea(area, at: restoredAt)
        try lifeService.restoreActivityCategory(category, at: restoredAt)
        try await projectService.restoreProject(project, at: restoredAt)
        try await routineService.restoreRoutine(routine, at: restoredAt)

        try lifeService.restoreLifeArea(area, at: redundantRestoreAt)
        try lifeService.restoreActivityCategory(category, at: redundantRestoreAt)
        try await projectService.restoreProject(project, at: redundantRestoreAt)
        try await routineService.restoreRoutine(routine, at: redundantRestoreAt)

        #expect(area.archivedAt == nil)
        #expect(category.archivedAt == nil)
        #expect(area.updatedAt == restoredAt)
        #expect(category.updatedAt == restoredAt)
        let restoredProject = try #require(
            try projectService.fetchProjects(scope: .all).first { $0.id == project.id }
        )
        let restoredRoutine = try #require(
            try routineService.fetchRoutines(scope: .all).first { $0.id == routine.id }
        )
        #expect(restoredProject.archivedAt == nil)
        #expect(restoredRoutine.archivedAt == nil)
        #expect(restoredProject.updatedAt == restoredAt)
        #expect(restoredRoutine.updatedAt == restoredAt)
        #expect(try lifeService.fetchLifeAreas(scope: .activeOnly).map(\.id).contains(area.id))
        #expect(try lifeService.fetchActivityCategories(scope: .activeOnly).map(\.id).contains(category.id))
        #expect(try projectService.fetchProjects(scope: .activeOnly).map(\.id).contains(project.id))
        #expect(try routineService.fetchRoutines(scope: .activeOnly).map(\.id).contains(routine.id))
    }

    @Test("Archived default LifeArea does not duplicate during seed")
    func archivedDefaultLifeAreaDoesNotDuplicate() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let initial = try service.seedDefaultLifeAreas()
        let archived = try #require(initial.first)
        try service.archiveLifeArea(archived)

        _ = try service.seedDefaultLifeAreas()
        let all = try service.fetchLifeAreas(scope: .all)

        #expect(all.count == 6)
        #expect(all.filter { $0.id == archived.id }.count == 1)
        #expect(try service.fetchLifeAreas(scope: .archivedOnly).map(\.id) == [archived.id])
    }

    @Test("Partial default seed creates only missing areas and preserves user edits")
    func partialDefaultSeedPreservesExistingValues() async throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let initial = try service.seedDefaultLifeAreas()
        let retainedFirst = try #require(initial.first { $0.id == DefaultLifeAreaDrafts.all[0].id })
        let retainedSecond = try #require(initial.first { $0.id == DefaultLifeAreaDrafts.all[1].id })
        try service.updateLifeArea(
            retainedFirst,
            name: "사용자가 바꾼 창작",
            symbolName: "music.note"
        )

        let retainedIDs = Set([retainedFirst.id, retainedSecond.id])
        for area in initial where !retainedIDs.contains(area.id) {
            try service.archiveLifeArea(area)
            try service.permanentlyDeleteLifeArea(area)
        }

        let seeded = try service.seedDefaultLifeAreas()
        let all = try service.fetchLifeAreas(scope: .all)
        let expectedIDs = Set(DefaultLifeAreaDrafts.all.map(\.id))
        let preserved = try #require(all.first { $0.id == retainedFirst.id })

        #expect(seeded.count == 6)
        #expect(all.count == 6)
        #expect(Set(all.map(\.id)) == expectedIDs)
        #expect(expectedIDs.allSatisfy { id in all.filter { $0.id == id }.count == 1 })
        #expect(preserved.id == retainedFirst.id)
        #expect(preserved.name == "사용자가 바꾼 창작")
        #expect(preserved.symbolName == "music.note")
        #expect(all.contains { $0.id == retainedSecond.id })
    }

    @Test("Deleting ActivityCategory nullifies only the Routine category relationship")
    func deletingCategoryKeepsRoutineAndLifeArea() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try lifeService.createLifeArea(name: "건강")
        let category = try lifeService.createActivityCategory(name: "운동", lifeArea: area)
        let routine = try await routineService.createRoutine(
            title: "운동",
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

        let storedRoutine = try #require(
            routineService.fetchRoutines(scope: .archivedOnly).first
        )
        #expect(storedRoutine.id == routine.id)
        #expect(storedRoutine.activityCategory == nil)
        #expect(storedRoutine.lifeArea?.id == area.id)
    }

    @Test("Direct service deletion cannot orphan a Routine from its LifeArea")
    func deletingLifeAreaRequiresResolutionForRoutine() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try lifeService.createLifeArea(name: "휴식")
        let category = try lifeService.createActivityCategory(name: "회복", lifeArea: area)
        let routine = try await routineService.createRoutine(
            title: "산책",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 4,
            lifeArea: area,
            activityCategory: category
        )

        try await routineService.archiveRoutine(routine)
        try lifeService.archiveActivityCategory(category)
        try lifeService.archiveLifeArea(area)
        expectDomainError(.lifeAreaDeletionRequiresResolution) {
            try lifeService.permanentlyDeleteLifeArea(area)
        }
        #expect(routine.lifeArea?.id == area.id)
        #expect(routine.activityCategory?.id == category.id)
    }
}
