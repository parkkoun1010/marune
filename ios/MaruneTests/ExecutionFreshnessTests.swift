import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct ExecutionFreshnessTests {
    @Test("Schedule actor observes a Routine archived by the main context")
    func routineArchiveFreshness() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        _ = try await actor.createRoutineOccurrenceBlock(
            ScheduleTestSupport.routineDraft(routineID: origin.routineID)
        )

        let service = RoutineService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let routine = try #require(
            try service.fetchRoutines(scope: .all).first { $0.id == origin.routineID }
        )
        try await service.archiveRoutine(routine, at: ScheduleTestSupport.baseDate.addingTimeInterval(10))

        await expectScheduleError(.cannotCreateOccurrenceFromArchivedRoutine) {
            _ = try await actor.createRoutineOccurrenceBlock(
                ScheduleTestSupport.routineDraft(
                    routineID: origin.routineID,
                    start: ScheduleTestSupport.baseDate.addingTimeInterval(4_000)
                )
            )
        }
    }

    @Test("Schedule actor observes a Project archived by the main context")
    func projectArchiveFreshness() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        _ = try await actor.createProjectWorkBlock(
            ScheduleTestSupport.projectDraft(stepID: origin.projectStepID)
        )

        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let project = try #require(
            try service.fetchProjects(scope: .all).first { $0.id == origin.projectID }
        )
        try await service.archiveProject(project, at: ScheduleTestSupport.baseDate.addingTimeInterval(10))

        await expectScheduleError(.cannotCreateWorkBlockFromArchivedProject) {
            _ = try await actor.createProjectWorkBlock(
                ScheduleTestSupport.projectDraft(
                    stepID: origin.projectStepID,
                    start: ScheduleTestSupport.baseDate.addingTimeInterval(4_000)
                )
            )
        }
    }

    @Test("Schedule actor observes LifeArea and Category archives")
    func classificationArchiveFreshness() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let service = LifeStructureService(context: context)
        let area = try service.createLifeArea(name: "최신 영역")
        let category = try service.createActivityCategory(name: "최신 분류")
        let actor = ScheduleTestSupport.makeActor(persistence)

        _ = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "영역 캐시", lifeAreaID: area.id)
        )
        _ = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "분류 캐시",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(4_000),
                activityCategoryID: category.id
            )
        )
        try service.archiveLifeArea(area, at: ScheduleTestSupport.baseDate.addingTimeInterval(10))
        try service.archiveActivityCategory(
            category,
            at: ScheduleTestSupport.baseDate.addingTimeInterval(10)
        )

        await expectScheduleError(.cannotAssignScheduleToArchivedLifeArea) {
            _ = try await actor.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(
                    title: "영역 최신성",
                    start: ScheduleTestSupport.baseDate.addingTimeInterval(8_000),
                    lifeAreaID: area.id
                )
            )
        }
        await expectScheduleError(.cannotAssignScheduleToArchivedCategory) {
            _ = try await actor.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(
                    title: "분류 최신성",
                    start: ScheduleTestSupport.baseDate.addingTimeInterval(12_000),
                    activityCategoryID: category.id
                )
            )
        }
    }

    @Test("Schedule actor observes a block version saved by the main context")
    func blockVersionFreshness() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let block = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "버전 캐시")
        )

        let context = persistence.container.mainContext
        let blockID = block.id
        var descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate<ScheduledBlock> { $0.id == blockID }
        )
        descriptor.fetchLimit = 1
        let stored = try #require(try context.fetch(descriptor).first)
        stored.updatedAt = block.updatedAt.addingTimeInterval(10)
        try context.save()

        await expectScheduleError(.staleScheduleBlock(block.id)) {
            _ = try await actor.updateInternalBlock(
                id: block.id,
                expectedUpdatedAt: block.updatedAt,
                draft: ScheduleTestSupport.blockDraft(title: "오래된 수정")
            )
        }
    }
}
