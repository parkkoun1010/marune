import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct PlanningPersistenceOwnershipTests {
    private static let lifeAreaID = UUID(uuidString: "A0000000-0000-0000-0000-000000000001")!

    @Test("Project, Step, Routine, Schedule, and Execution writes share one owner")
    func allPlanningWritersUseSharedOwner() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let owner = persistence.planningOwner
        let projectService = ProjectService(context: context, owner: owner)
        let routineService = RoutineService(context: context, owner: owner)
        let createdAt = ScheduleTestSupport.baseDate
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(
            in: context,
            id: Self.lifeAreaID
        )

        let project = try await projectService.createProject(
            title: "공유 소유자 프로젝트",
            status: .active,
            lifeArea: area,
            at: createdAt
        )
        let step = try await projectService.createStep(
            in: project,
            title: "공유 소유자 단계",
            estimatedMinutes: 45,
            at: createdAt.addingTimeInterval(1)
        )
        let routine = try await routineService.createRoutine(
            title: "공유 소유자 루틴",
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            lifeArea: area,
            at: createdAt.addingTimeInterval(2)
        )
        let block = try await owner.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "공유 소유자 일정",
                start: createdAt.addingTimeInterval(3_600)
            ),
            at: createdAt.addingTimeInterval(3)
        )
        let record = try await ExecutionLoggingService(store: owner).logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 600,
                state: .partial
            ),
            expectedBlockUpdatedAt: block.updatedAt,
            at: createdAt.addingTimeInterval(4)
        )

        let readContext = ModelContext(persistence.container)
        let projectID = project.id
        let storedProject = try #require(try readContext.fetch(FetchDescriptor<Project>(
            predicate: #Predicate { $0.id == projectID }
        )).first)
        #expect(storedProject.updatedAt == createdAt.addingTimeInterval(1))
        #expect(step.updatedAt == createdAt.addingTimeInterval(1))
        #expect(routine.updatedAt == createdAt.addingTimeInterval(2))
        #expect(try await owner.fetchBlock(id: block.id).id == block.id)
        #expect(record.scheduledBlockIDSnapshot == block.id)
    }

    @Test("MainActor read facade refetch observes owner mutations")
    func readContextObservesOwnerWrite() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let owner = persistence.planningOwner
        let service = ProjectService(context: context, owner: owner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(
            in: context,
            id: Self.lifeAreaID
        )
        let createdAt = ScheduleTestSupport.baseDate
        let updatedAt = createdAt.addingTimeInterval(60)
        let project = try await service.createProject(
            title: "변경 전",
            status: .active,
            lifeArea: area,
            at: createdAt
        )

        try await service.updateProject(
            project,
            title: "변경 후",
            notes: nil,
            outcome: nil,
            completionCriteria: nil,
            deadline: nil,
            status: .active,
            paceState: .maintenance,
            lifeArea: area,
            activityCategoryID: nil,
            at: updatedAt
        )

        let fetched = try #require(try service.fetchProjects(scope: .all).first)
        #expect(fetched.id == project.id)
        #expect(fetched.title == "변경 후")
        #expect(fetched.updatedAt == updatedAt)
    }

    @Test("Project and Routine commands serialize without lost ordering")
    func projectRoutineConcurrencyIsSerializable() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        let base = ScheduleTestSupport.baseDate
        _ = try LifeAreaInvariantTestSupport.insertActiveArea(
            in: persistence.container.mainContext,
            id: Self.lifeAreaID
        )

        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<250 {
                group.addTask {
                    _ = try await owner.createProject(
                        values: Self.projectValues(title: "P\(index)"),
                        at: base.addingTimeInterval(Double(index))
                    )
                }
                group.addTask {
                    _ = try await owner.createRoutine(
                        values: Self.routineValues(title: "R\(index)"),
                        at: base.addingTimeInterval(Double(index))
                    )
                }
            }
            try await group.waitForAll()
        }

        let context = persistence.container.mainContext
        let projects = try ProjectService(context: context, owner: owner)
            .fetchProjects(scope: .activeOnly)
        let routines = try RoutineService(context: context, owner: owner)
            .fetchRoutines(scope: .activeOnly)
        #expect(projects.count == 250)
        #expect(routines.count == 250)
        #expect(Set(projects.map(\.sortOrder)) == Set(0..<250))
        #expect(Set(routines.map(\.sortOrder)) == Set(0..<250))
    }

    @Test("Project and Schedule writes have a coherent serial result")
    func projectScheduleConcurrencyIsSerializable() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        let base = ScheduleTestSupport.baseDate
        _ = try LifeAreaInvariantTestSupport.insertActiveArea(
            in: persistence.container.mainContext,
            id: Self.lifeAreaID
        )
        let project = try await owner.createProject(
            values: Self.projectValues(title: "초기"),
            at: base
        )

        async let update = owner.updateProject(
            id: project.id,
            values: Self.projectValues(title: "직렬 업데이트"),
            at: base.addingTimeInterval(1)
        )
        async let schedule = owner.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "직렬 일정",
                start: base.addingTimeInterval(3_600)
            ),
            at: base.addingTimeInterval(2)
        )
        let (_, block) = try await (update, schedule)

        let context = persistence.container.mainContext
        let storedProject = try #require(
            try ProjectService(context: context, owner: owner).fetchProjects(scope: .all).first
        )
        #expect(storedProject.title == "직렬 업데이트")
        #expect(try await owner.fetchBlock(id: block.id).title == "직렬 일정")
    }

    @Test("Routine update and related Execution write serialize coherently")
    func routineExecutionConcurrencyIsSerializable() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        let base = ScheduleTestSupport.baseDate
        _ = try LifeAreaInvariantTestSupport.insertActiveArea(
            in: persistence.container.mainContext,
            id: Self.lifeAreaID
        )
        let routine = try await owner.createRoutine(
            values: Self.routineValues(title: "실행 루틴"),
            at: base
        )
        let block = try await owner.createRoutineOccurrenceBlock(
            ScheduleTestSupport.routineDraft(
                routineID: routine.id,
                start: base.addingTimeInterval(3_600)
            ),
            at: base.addingTimeInterval(1)
        )

        async let update = owner.updateRoutine(
            id: routine.id,
            values: RoutineWriteValues(
                title: "실행 루틴 갱신",
                notes: nil,
                paceState: .maintenance,
                normalMinutes: 30,
                reducedMinutes: 20,
                minimumMinutes: 10,
                targetOccurrencesPerWeek: 4,
                lifeAreaID: Self.lifeAreaID,
                activityCategoryID: nil
            ),
            at: base.addingTimeInterval(2)
        )
        let execution = Task {
            try await ExecutionLoggingService(store: owner).logManualExecution(
                draft: ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: 600,
                    state: .partial
                ),
                expectedBlockUpdatedAt: block.updatedAt,
                at: base.addingTimeInterval(3)
            )
        }
        _ = try await update

        let context = persistence.container.mainContext
        let storedRoutine = try #require(
            try RoutineService(context: context, owner: owner).fetchRoutines(scope: .all).first
        )
        #expect(storedRoutine.targetOccurrencesPerWeek == 4)
        let result = await execution.result
        let stored = try await owner.fetchCurrentExecution(forBlockID: block.id)
        switch result {
        case .success(let record):
            #expect(record.routineIDSnapshot == routine.id)
            #expect(stored?.id == record.id)
        case .failure(let error):
            // The rename came first and rewrote the block (2026-11-27), so a record of the block as it
            // was is refused whole.
            guard case ScheduleServiceError.staleScheduleBlock(block.id) = error else { throw error }
            #expect(stored == nil)
        }
        #expect(try await owner.fetchBlock(id: block.id).title == "실행 루틴 갱신")
    }

    @Test("Concurrent whole-row Project commands cannot produce a hybrid lost update")
    func sameProjectUpdatesRemainWholeAndSerializable() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        let base = ScheduleTestSupport.baseDate
        _ = try LifeAreaInvariantTestSupport.insertActiveArea(
            in: persistence.container.mainContext,
            id: Self.lifeAreaID
        )
        let receipt = try await owner.createProject(
            values: Self.projectValues(title: "초기"),
            at: base
        )
        let first = ProjectWriteValues(
            title: "A",
            notes: "A",
            outcome: "A",
            completionCriteria: "A",
            deadline: base.addingTimeInterval(10_000),
            status: .active,
            paceState: .frontline,
            lifeAreaID: Self.lifeAreaID,
            activityCategoryID: nil
        )
        let second = ProjectWriteValues(
            title: "B",
            notes: "B",
            outcome: "B",
            completionCriteria: "B",
            deadline: base.addingTimeInterval(20_000),
            status: .paused,
            paceState: .maintenance,
            lifeAreaID: Self.lifeAreaID,
            activityCategoryID: nil
        )

        async let updateA = owner.updateProject(
            id: receipt.id,
            values: first,
            at: base.addingTimeInterval(1)
        )
        async let updateB = owner.updateProject(
            id: receipt.id,
            values: second,
            at: base.addingTimeInterval(2)
        )
        _ = try await (updateA, updateB)

        let context = persistence.container.mainContext
        let stored = try #require(
            try ProjectService(context: context, owner: owner).fetchProjects(scope: .all).first
        )
        let isA = stored.title == "A"
            && stored.notes == "A"
            && stored.outcome == "A"
            && stored.completionCriteria == "A"
            && stored.deadline == first.deadline
            && stored.status == first.status
            && stored.paceState == first.paceState
        let isB = stored.title == "B"
            && stored.notes == "B"
            && stored.outcome == "B"
            && stored.completionCriteria == "B"
            && stored.deadline == second.deadline
            && stored.status == second.status
            && stored.paceState == second.paceState
        #expect(isA || isB)
    }

    private static func projectValues(title: String) -> ProjectWriteValues {
        ProjectWriteValues(
            title: title,
            notes: nil,
            outcome: nil,
            completionCriteria: nil,
            deadline: nil,
            status: .active,
            paceState: .maintenance,
            lifeAreaID: lifeAreaID,
            activityCategoryID: nil
        )
    }

    private static func routineValues(title: String) -> RoutineWriteValues {
        RoutineWriteValues(
            title: title,
            notes: nil,
            paceState: .maintenance,
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            lifeAreaID: lifeAreaID,
            activityCategoryID: nil
        )
    }
}
