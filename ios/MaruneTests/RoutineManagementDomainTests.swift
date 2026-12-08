import Foundation
import Testing
@testable import Marune

@MainActor
struct RoutineManagementDomainTests {
    @Test("Routine title and notes normalize, and invalid update is atomic")
    func textNormalizationAndAtomicity() async throws {
        let persistence = try PersistenceController.preview()
        let service = RoutineService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)

        await expectDomainError(.routineTitleMustNotBeEmpty) {
            _ = try await service.createRoutine(
                title: " \n ", normalMinutes: 30, reducedMinutes: 15,
                minimumMinutes: 5, targetOccurrencesPerWeek: 3,
                lifeArea: area
            )
        }
        #expect(try service.fetchRoutines(scope: .all).isEmpty)

        let routine = try await service.createRoutine(
            title: "  아침 스트레칭 \n",
            notes: "  몸 상태 확인  ",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: area
        )
        #expect(routine.title == "아침 스트레칭")
        #expect(routine.notes == "몸 상태 확인")

        try await service.updateRoutine(
            routine,
            title: " 스트레칭 ",
            notes: " \n ",
            paceState: .maintenance,
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3,
            lifeArea: area,
            activityCategory: nil
        )
        let refreshedRoutine = try #require(
            try service.fetchRoutines(scope: .all).first { $0.id == routine.id }
        )
        #expect(refreshedRoutine.title == "스트레칭")
        #expect(refreshedRoutine.notes == nil)

        let snapshot = RoutineSnapshot(refreshedRoutine)
        await expectDomainError(.routineTitleMustNotBeEmpty) {
            try await service.updateRoutine(
                routine,
                title: "   ",
                notes: "변경",
                paceState: .frontline,
                normalMinutes: 100,
                reducedMinutes: 50,
                minimumMinutes: 10,
                targetOccurrencesPerWeek: 7,
                lifeArea: area,
                activityCategory: nil,
                at: Date(timeIntervalSince1970: 99)
            )
        }
        let afterFailure = try #require(
            try service.fetchRoutines(scope: .all).first { $0.id == routine.id }
        )
        #expect(RoutineSnapshot(afterFailure) == snapshot)
    }

    @Test("Routine duration and weekly target rules remain explicit")
    func durationAndTargetRules() async throws {
        let persistence = try PersistenceController.preview()
        let service = RoutineService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)

        await expectDomainError(.routineDurationsOutOfOrder) {
            _ = try await service.createRoutine(
                title: "순서", normalMinutes: 10, reducedMinutes: 20,
                minimumMinutes: 5, targetOccurrencesPerWeek: 3,
                lifeArea: area
            )
        }
        await expectDomainError(.routineMinimumMinutesMustBePositive) {
            _ = try await service.createRoutine(
                title: "최소", normalMinutes: 10, reducedMinutes: 5,
                minimumMinutes: 0, targetOccurrencesPerWeek: 3,
                lifeArea: area
            )
        }
        await expectDomainError(.routineTargetOccurrencesOutOfRange(-1)) {
            _ = try await service.createRoutine(
                title: "횟수", normalMinutes: 10, reducedMinutes: 5,
                minimumMinutes: 1, targetOccurrencesPerWeek: -1,
                lifeArea: area
            )
        }
        let noTarget = try await service.createRoutine(
            title: "목표 없음", normalMinutes: 10, reducedMinutes: 5,
            minimumMinutes: 1, targetOccurrencesPerWeek: 0,
            lifeArea: area
        )
        #expect(noTarget.targetOccurrencesPerWeek == 0)
    }

    @Test("Routine LifeArea and ActivityCategory use exact optional matching")
    func exactOptionalRelationshipRules() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let service = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let health = try lifeService.createLifeArea(name: "건강")
        let rest = try lifeService.createLifeArea(name: "휴식")
        let exercise = try lifeService.createActivityCategory(name: "운동", lifeArea: health)
        let unassigned = try lifeService.createActivityCategory(name: "미분류")

        let matched = try await service.createRoutine(
            title: "운동", normalMinutes: 30, reducedMinutes: 15,
            minimumMinutes: 5, targetOccurrencesPerWeek: 3,
            lifeArea: health, activityCategory: exercise
        )
        #expect(matched.lifeArea?.id == health.id)
        #expect(matched.activityCategory?.id == exercise.id)

        await expectDomainError(.routineCategoryLifeAreaMismatch) {
            _ = try await service.createRoutine(
                title: "다른 영역", normalMinutes: 30, reducedMinutes: 15,
                minimumMinutes: 5, targetOccurrencesPerWeek: 3,
                lifeArea: rest, activityCategory: exercise
            )
        }
        await expectDomainError(.routineLifeAreaRequired) {
            _ = try await service.createRoutine(
                title: "영역 없음", normalMinutes: 30, reducedMinutes: 15,
                minimumMinutes: 5, targetOccurrencesPerWeek: 3,
                lifeArea: nil, activityCategory: exercise
            )
        }
        await expectDomainError(.routineCategoryLifeAreaMismatch) {
            _ = try await service.createRoutine(
                title: "영역만 불일치", normalMinutes: 30, reducedMinutes: 15,
                minimumMinutes: 5, targetOccurrencesPerWeek: 3,
                lifeArea: health, activityCategory: unassigned
            )
        }
        let areaOnly = try await service.createRoutine(
            title: "영역만", normalMinutes: 30, reducedMinutes: 15,
            minimumMinutes: 5, targetOccurrencesPerWeek: 3,
            lifeArea: health
        )
        #expect(areaOnly.activityCategory == nil)
    }

    @Test("Archived parents reject Routine assignment without partial update")
    func archivedParentAssignmentProtection() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let service = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let activeArea = try lifeService.createLifeArea(name: "활성 영역")
        let archivedArea = try lifeService.createLifeArea(name: "보관 영역")
        let archivedCategory = try lifeService.createActivityCategory(name: "보관 분류", lifeArea: activeArea)
        try lifeService.archiveLifeArea(archivedArea)
        try lifeService.archiveActivityCategory(archivedCategory)

        await expectDomainError(.cannotAssignRoutineToArchivedLifeArea) {
            _ = try await service.createRoutine(
                title: "거부", normalMinutes: 30, reducedMinutes: 15,
                minimumMinutes: 5, targetOccurrencesPerWeek: 3,
                lifeArea: archivedArea
            )
        }
        await expectDomainError(.cannotAssignRoutineToArchivedActivityCategory) {
            _ = try await service.createRoutine(
                title: "거부", normalMinutes: 30, reducedMinutes: 15,
                minimumMinutes: 5, targetOccurrencesPerWeek: 3,
                lifeArea: activeArea,
                activityCategory: archivedCategory
            )
        }

        let routine = try await service.createRoutine(
            title: "원래", normalMinutes: 30, reducedMinutes: 15,
            minimumMinutes: 5, targetOccurrencesPerWeek: 3,
            lifeArea: activeArea
        )
        let snapshot = RoutineSnapshot(routine)
        await expectDomainError(.cannotAssignRoutineToArchivedLifeArea) {
            try await service.updateRoutine(
                routine, title: "변경", notes: "변경", paceState: .frontline,
                normalMinutes: 60, reducedMinutes: 30, minimumMinutes: 10,
                targetOccurrencesPerWeek: 7, lifeArea: archivedArea,
                activityCategory: nil
            )
        }
        #expect(RoutineSnapshot(routine) == snapshot)
    }

    @Test("Routine restore requires active parents and exact relationship")
    func restoreParentProtection() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let service = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try lifeService.createLifeArea(name: "건강")
        let category = try lifeService.createActivityCategory(name: "운동", lifeArea: area)
        let routine = try await service.createRoutine(
            title: "운동", normalMinutes: 30, reducedMinutes: 15,
            minimumMinutes: 5, targetOccurrencesPerWeek: 3,
            lifeArea: area, activityCategory: category
        )
        try await service.archiveRoutine(routine)
        try lifeService.archiveActivityCategory(category)
        try lifeService.archiveLifeArea(area)
        let archivedAt = try #require(
            try service.fetchRoutines(scope: .all).first { $0.id == routine.id }
        ).archivedAt

        await expectDomainError(.cannotRestoreRoutineWhileLifeAreaIsArchived) {
            try await service.restoreRoutine(routine)
        }
        #expect(
            try #require(
                service.fetchRoutines(scope: .all).first { $0.id == routine.id }
            ).archivedAt == archivedAt
        )

        try lifeService.restoreLifeArea(area)
        await expectDomainError(.cannotRestoreRoutineWhileActivityCategoryIsArchived) {
            try await service.restoreRoutine(routine)
        }
        #expect(
            try #require(
                service.fetchRoutines(scope: .all).first { $0.id == routine.id }
            ).archivedAt == archivedAt
        )

        try lifeService.restoreActivityCategory(category)
        try await service.restoreRoutine(routine)
        #expect(
            try #require(
                service.fetchRoutines(scope: .all).first { $0.id == routine.id }
            ).archivedAt == nil
        )
    }

    @Test("Routine creation appends independently in each PaceState")
    func creationAppendsByPace() async throws {
        let persistence = try PersistenceController.preview()
        let service = RoutineService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let first = try await makeRoutine(service, "첫째", pace: .frontline, area: area)
        let maintenance = try await makeRoutine(service, "유지", pace: .maintenance, area: area)
        let second = try await makeRoutine(service, "둘째", pace: .frontline, area: area)

        #expect([first.sortOrder, second.sortOrder].elementsEqual([0, 1]))
        #expect(maintenance.sortOrder == 0)
    }

    @Test("Routine pace movement appends destination and normalizes origin")
    func paceMovementMaintainsBothGroups() async throws {
        let persistence = try PersistenceController.preview()
        let service = RoutineService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let sourceFirst = try await makeRoutine(service, "원래 첫째", pace: .frontline, area: area)
        let moving = try await makeRoutine(service, "이동", pace: .frontline, area: area)
        let sourceLast = try await makeRoutine(service, "원래 셋째", pace: .frontline, area: area)
        let destination = try await makeRoutine(service, "대상", pace: .maintenance, area: area)

        try await service.updateRoutine(
            moving, title: "이동", notes: nil, paceState: .maintenance,
            normalMinutes: 30, reducedMinutes: 15, minimumMinutes: 5,
            targetOccurrencesPerWeek: 3, lifeArea: area, activityCategory: nil
        )

        let routines = try service.fetchRoutines(scope: .all)
        let refreshedMoving = try #require(routines.first { $0.id == moving.id })
        let refreshedDestination = try #require(routines.first { $0.id == destination.id })
        let refreshedSource = routines
            .filter { $0.id == sourceFirst.id || $0.id == sourceLast.id }
            .sorted { $0.sortOrder < $1.sortOrder }
        #expect(refreshedMoving.paceState == .maintenance)
        #expect(refreshedMoving.sortOrder == 1)
        #expect(refreshedDestination.sortOrder == 0)
        #expect(refreshedSource.map(\.sortOrder) == [0, 1])
    }

    @Test("Failed Routine validation preserves both pace groups and every field")
    func failedPaceMovementIsAtomic() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let service = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let health = try lifeService.createLifeArea(name: "건강")
        let rest = try lifeService.createLifeArea(name: "휴식")
        let exercise = try lifeService.createActivityCategory(name: "운동", lifeArea: health)
        let first = try await makeRoutine(service, "첫째", pace: .frontline, area: health)
        let moving = try await makeRoutine(service, "이동", pace: .frontline, area: health)
        let destination = try await makeRoutine(service, "대상", pace: .maintenance, area: health)
        let movingSnapshot = RoutineSnapshot(moving)
        let orders = [first.sortOrder, moving.sortOrder, destination.sortOrder]

        await expectDomainError(.routineCategoryLifeAreaMismatch) {
            try await service.updateRoutine(
                moving, title: "바뀌면 안 됨", notes: "변경", paceState: .maintenance,
                normalMinutes: 60, reducedMinutes: 30, minimumMinutes: 10,
                targetOccurrencesPerWeek: 7, lifeArea: rest, activityCategory: exercise
            )
        }

        #expect(RoutineSnapshot(moving) == movingSnapshot)
        #expect([first.sortOrder, moving.sortOrder, destination.sortOrder] == orders)
    }

    @Test("Routine archive normalizes origin and restore appends to the saved pace")
    func archiveAndRestoreOrdering() async throws {
        let persistence = try PersistenceController.preview()
        let service = RoutineService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let first = try await makeRoutine(service, "첫째", pace: .frontline, area: area)
        let middle = try await makeRoutine(service, "둘째", pace: .frontline, area: area)
        let last = try await makeRoutine(service, "셋째", pace: .frontline, area: area)

        try await service.archiveRoutine(middle)
        let afterArchive = try service.fetchRoutines(scope: .all)
        #expect(
            afterArchive
                .filter { $0.id == first.id || $0.id == last.id }
                .sorted { $0.sortOrder < $1.sortOrder }
                .map(\.sortOrder) == [0, 1]
        )
        let archivedAt = try #require(afterArchive.first { $0.id == middle.id }).archivedAt
        try await service.archiveRoutine(middle, at: Date(timeIntervalSince1970: 999))
        #expect(
            try #require(
                service.fetchRoutines(scope: .all).first { $0.id == middle.id }
            ).archivedAt == archivedAt
        )

        try await service.restoreRoutine(middle)
        let afterRestore = try service.fetchRoutines(scope: .all)
        #expect(
            afterRestore
                .filter { $0.id == first.id || $0.id == last.id || $0.id == middle.id }
                .sorted { $0.sortOrder < $1.sortOrder }
                .map(\.sortOrder) == [0, 1, 2]
        )
        let updatedAt = try #require(afterRestore.first { $0.id == middle.id }).updatedAt
        try await service.restoreRoutine(middle, at: Date(timeIntervalSince1970: 1_000))
        #expect(
            try #require(
                service.fetchRoutines(scope: .all).first { $0.id == middle.id }
            ).updatedAt == updatedAt
        )
    }

    @Test("Routine reorder validates the complete active pace group atomically")
    func reorderValidationAndSuccess() async throws {
        let persistence = try PersistenceController.preview()
        let service = RoutineService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let first = try await makeRoutine(service, "첫째", pace: .frontline, area: area)
        let second = try await makeRoutine(service, "둘째", pace: .frontline, area: area)
        let third = try await makeRoutine(service, "셋째", pace: .frontline, area: area)
        let maintenance = try await makeRoutine(service, "유지", pace: .maintenance, area: area)
        let archived = try await makeRoutine(service, "보관", pace: .frontline, area: area)
        try await service.archiveRoutine(archived)

        try await service.reorderRoutines([third, second, first], in: .frontline)
        let reordered = try service.fetchRoutines(scope: .all)
        #expect(
            [third.id, second.id, first.id].map { id in
                reordered.first { $0.id == id }?.sortOrder
            } == [0, 1, 2]
        )
        let snapshot = [first.id, second.id, third.id, maintenance.id].map { id in
            reordered.first { $0.id == id }?.sortOrder
        }

        await expectDomainError(.routineReorderMustContainEntireActiveGroup) {
            try await service.reorderRoutines([first, third], in: .frontline)
        }
        await expectDomainError(.routineReorderContainsDuplicateID) {
            try await service.reorderRoutines([first, first, third], in: .frontline)
        }
        await expectDomainError(.routineReorderContainsArchivedRoutine) {
            try await service.reorderRoutines([first, second, third, archived], in: .frontline)
        }
        await expectDomainError(.routineReorderContainsDifferentPaceState) {
            try await service.reorderRoutines([first, second, maintenance], in: .frontline)
        }
        let afterFailures = try service.fetchRoutines(scope: .all)
        #expect(
            [first.id, second.id, third.id, maintenance.id].map { id in
                afterFailures.first { $0.id == id }?.sortOrder
            } == snapshot
        )
    }

    @Test("Routine order, relationships, and durations survive disk reopen")
    func diskReopenPersistence() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MaruneRoutine-\(UUID().uuidString)", isDirectory: true
        )
        let storeURL = directory.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: directory) }

        let expected: RoutineDiskSnapshot = try await {
            let persistence = try PersistenceController.temporaryDisk(at: storeURL)
            let context = persistence.container.mainContext
            let lifeService = LifeStructureService(context: context)
            let service = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
            let area = try lifeService.createLifeArea(name: "건강")
            let category = try lifeService.createActivityCategory(name: "운동", lifeArea: area)
            let first = try await service.createRoutine(
                title: "첫째", paceState: .frontline, normalMinutes: 45,
                reducedMinutes: 25, minimumMinutes: 10, targetOccurrencesPerWeek: 4,
                lifeArea: area, activityCategory: category
            )
            let second = try await service.createRoutine(
                title: "둘째", paceState: .frontline, normalMinutes: 30,
                reducedMinutes: 15, minimumMinutes: 5, targetOccurrencesPerWeek: 2,
                lifeArea: area, activityCategory: category
            )
            try await service.reorderRoutines([second, first], in: .frontline)
            return RoutineDiskSnapshot(
                areaID: area.id, categoryID: category.id,
                routines: [(second.id, 0, 30, 15, 5, 2), (first.id, 1, 45, 25, 10, 4)]
            )
        }()

        let reopened: RoutineDiskSnapshot = try {
            let persistence = try PersistenceController.temporaryDisk(at: storeURL)
            let service = RoutineService(context: persistence.container.mainContext, owner: persistence.planningOwner)
            let routines = try service.fetchRoutines(scope: .activeOnly)
                .filter { $0.paceState == .frontline }
            return RoutineDiskSnapshot(
                areaID: routines.first?.lifeArea?.id,
                categoryID: routines.first?.activityCategory?.id,
                routines: routines.map {
                    ($0.id, $0.sortOrder, $0.normalMinutes, $0.reducedMinutes,
                     $0.minimumMinutes, $0.targetOccurrencesPerWeek)
                }
            )
        }()

        #expect(reopened == expected)
    }

    @Test("Routine permanent delete requires archive and succeeds afterward")
    func permanentDeleteBoundary() async throws {
        let persistence = try PersistenceController.preview()
        let service = RoutineService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let routine = try await makeRoutine(service, "삭제", area: area)

        await expectDomainError(.routinePermanentDeleteRequiresArchive) {
            try await service.permanentlyDeleteRoutine(routine)
        }
        try await service.archiveRoutine(routine)
        try await service.permanentlyDeleteRoutine(routine)
        #expect(try service.fetchRoutines(scope: .all).isEmpty)
    }

    @Test("Category movement uses exact Routine LifeArea matching")
    func categoryMovementRegression() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let service = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let health = try lifeService.createLifeArea(name: "건강")
        let rest = try lifeService.createLifeArea(name: "휴식")
        let category = try lifeService.createActivityCategory(name: "운동", lifeArea: health)
        let routine = try await service.createRoutine(
            title: "운동", normalMinutes: 30, reducedMinutes: 15,
            minimumMinutes: 5, targetOccurrencesPerWeek: 3,
            lifeArea: health, activityCategory: category
        )
        let snapshot = RoutineSnapshot(routine)

        await expectDomainError(.activityCategoryMoveWouldInvalidateRoutines(count: 1)) {
            try lifeService.updateActivityCategory(category, name: "변경", lifeArea: rest)
        }
        #expect(category.name == "운동")
        #expect(category.lifeArea?.id == health.id)
        #expect(RoutineSnapshot(routine) == snapshot)

        let unlinked = try lifeService.createActivityCategory(name: "이동 가능", lifeArea: health)
        try lifeService.updateActivityCategory(unlinked, name: "이동 완료", lifeArea: rest)
        #expect(unlinked.name == "이동 완료")
        #expect(unlinked.lifeArea?.id == rest.id)
    }

    @Test("Routine archive and restore update Life Structure counts and parent guards")
    func lifeStructureCountIntegration() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try lifeService.createLifeArea(name: "건강")
        let category = try lifeService.createActivityCategory(name: "운동", lifeArea: area)
        let routine = try await routineService.createRoutine(
            title: "운동", normalMinutes: 30, reducedMinutes: 15,
            minimumMinutes: 5, targetOccurrencesPerWeek: 3,
            lifeArea: area, activityCategory: category
        )
        let viewModel = LifeStructureViewModel(context: context)

        #expect(viewModel.activeRoutineCount(in: area) == 1)
        #expect(
            try routineService.fetchRoutines(scope: .activeOnly)
                .count { $0.activityCategory?.id == category.id } == 1
        )
        await expectDomainError(.activityCategoryArchiveBlocked(activeRoutines: 1)) {
            try lifeService.archiveActivityCategory(category)
        }

        try await routineService.archiveRoutine(routine)
        _ = viewModel.refresh()
        #expect(viewModel.activeRoutineCount(in: area) == 0)
        #expect(
            try routineService.fetchRoutines(scope: .activeOnly)
                .count { $0.activityCategory?.id == category.id } == 0
        )
        try lifeService.archiveActivityCategory(category)
        try lifeService.archiveLifeArea(area)

        try lifeService.restoreLifeArea(area)
        try lifeService.restoreActivityCategory(category)
        try await routineService.restoreRoutine(routine)
        _ = viewModel.refresh()
        #expect(viewModel.activeRoutineCount(in: area) == 1)
        #expect(
            try routineService.fetchRoutines(scope: .activeOnly)
                .count { $0.activityCategory?.id == category.id } == 1
        )
        await expectDomainError(.lifeAreaArchiveBlocked(activeCategories: 1, activeProjects: 0, activeRoutines: 1, activeStandaloneWorkItems: 0)) {
            try lifeService.archiveLifeArea(area)
        }
    }
}

@MainActor
private func makeRoutine(
    _ service: RoutineService,
    _ title: String,
    pace: PaceState = .maintenance,
    area: LifeArea
) async throws -> Routine {
    try await service.createRoutine(
        title: title,
        paceState: pace,
        normalMinutes: 30,
        reducedMinutes: 15,
        minimumMinutes: 5,
        targetOccurrencesPerWeek: 3,
        lifeArea: area
    )
}

private struct RoutineSnapshot: Equatable {
    let title: String
    let notes: String?
    let paceState: PaceState
    let normalMinutes: Int?
    let reducedMinutes: Int?
    let minimumMinutes: Int?
    let targetOccurrencesPerWeek: Int
    let sortOrder: Int
    let lifeAreaID: UUID?
    let categoryID: UUID?
    let updatedAt: Date
    let archivedAt: Date?

    init(_ routine: Routine) {
        title = routine.title
        notes = routine.notes
        paceState = routine.paceState
        normalMinutes = routine.normalMinutes
        reducedMinutes = routine.reducedMinutes
        minimumMinutes = routine.minimumMinutes
        targetOccurrencesPerWeek = routine.targetOccurrencesPerWeek
        sortOrder = routine.sortOrder
        lifeAreaID = routine.lifeArea?.id
        categoryID = routine.activityCategory?.id
        updatedAt = routine.updatedAt
        archivedAt = routine.archivedAt
    }
}

private struct RoutineDiskSnapshot: Equatable {
    let areaID: UUID?
    let categoryID: UUID?
    let routines: [(UUID, Int, Int?, Int?, Int?, Int)]

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.areaID == rhs.areaID
            && lhs.categoryID == rhs.categoryID
            && lhs.routines.elementsEqual(rhs.routines) {
                $0.0 == $1.0 && $0.1 == $1.1 && $0.2 == $1.2
                    && $0.3 == $1.3 && $0.4 == $1.4 && $0.5 == $1.5
            }
    }
}
