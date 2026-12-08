import Foundation
import Testing
@testable import Marune

@MainActor
struct RoutineServiceTests {
    @Test("Routine validates duration ordering, positive minimum, and weekly target")
    func routineTimeRules() async throws {
        let persistence = try PersistenceController.preview()
        let service = RoutineService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)

        await expectDomainError(.routineDurationsOutOfOrder) {
            _ = try await service.createRoutine(
                title: "순서 오류",
                normalMinutes: 20,
                reducedMinutes: 30,
                minimumMinutes: 10,
                targetOccurrencesPerWeek: 3,
                lifeArea: area
            )
        }
        await expectDomainError(.routineDurationsOutOfOrder) {
            _ = try await service.createRoutine(
                title: "순서 오류 2",
                normalMinutes: 30,
                reducedMinutes: 5,
                minimumMinutes: 10,
                targetOccurrencesPerWeek: 3,
                lifeArea: area
            )
        }
        await expectDomainError(.routineMinimumMinutesMustBePositive) {
            _ = try await service.createRoutine(
                title: "최소 오류",
                normalMinutes: 30,
                reducedMinutes: 10,
                minimumMinutes: 0,
                targetOccurrencesPerWeek: 3,
                lifeArea: area
            )
        }
        await expectDomainError(.routineTargetOccurrencesOutOfRange(8)) {
            _ = try await service.createRoutine(
                title: "주간 횟수 오류",
                normalMinutes: 30,
                reducedMinutes: 10,
                minimumMinutes: 5,
                targetOccurrencesPerWeek: 8,
                lifeArea: area
            )
        }

        let valid = try await service.createRoutine(
            title: "유효한 루틴",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 7,
            lifeArea: area
        )
        #expect(valid.minimumMinutes == 5)
        #expect(try service.fetchRoutines(scope: .activeOnly).count == 1)
    }

    @Test("Routine rejects a category from a different LifeArea")
    func routineRejectsMismatchedCategoryAndArea() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let health = try lifeService.createLifeArea(name: "건강")
        let creation = try lifeService.createLifeArea(name: "창작")
        let exercise = try lifeService.createActivityCategory(
            name: "운동",
            lifeArea: health
        )

        await expectDomainError(.routineCategoryLifeAreaMismatch) {
            _ = try await routineService.createRoutine(
                title: "잘못 연결된 루틴",
                normalMinutes: 30,
                reducedMinutes: 15,
                minimumMinutes: 5,
                targetOccurrencesPerWeek: 3,
                lifeArea: creation,
                activityCategory: exercise
            )
        }

        #expect(try routineService.fetchRoutines(scope: .all).isEmpty)
    }
}
