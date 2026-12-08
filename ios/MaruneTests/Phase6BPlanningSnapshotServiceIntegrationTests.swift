import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct Phase6BPlanningSnapshotServiceIntegrationTests {
    @Test("SwiftData read includes active planning Reality and excludes archived or dormant domain values")
    func lifecycleFiltering() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let now = Phase6BTestSupport.now
        let active = Project(
            id: Phase6BTestSupport.projectID,
            title: "PRIVATE ACTIVE",
            deadline: Phase6BTestSupport.horizon.end,
            status: .active,
            paceState: .frontline,
            createdAt: now
        )
        let activeStep = ProjectStep(
            id: Phase6BTestSupport.stepID,
            title: "PRIVATE STEP",
            estimatedMinutes: 90,
            project: active,
            createdAt: now
        )
        let archived = Project(
            title: "PRIVATE ARCHIVED",
            status: .active,
            createdAt: now,
            archivedAt: now
        )
        let paused = Project(
            title: "PRIVATE PAUSED",
            status: .paused,
            createdAt: now
        )
        let routine = Routine(
            id: Phase6BTestSupport.routineID,
            title: "PRIVATE ROUTINE",
            paceState: .maintenance,
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            createdAt: now
        )
        let dormant = Routine(
            title: "PRIVATE DORMANT",
            paceState: .dormant,
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            createdAt: now
        )
        let archivedRoutine = Routine(
            title: "PRIVATE ARCHIVED ROUTINE",
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            createdAt: now,
            archivedAt: now
        )
        let inside = ScheduledBlock(
            id: Phase6BTestSupport.blockID,
            title: "PRIVATE INSIDE",
            plannedStart: now.addingTimeInterval(3_600),
            plannedEnd: now.addingTimeInterval(7_200),
            createdAt: now
        )
        let outside = ScheduledBlock(
            title: "PRIVATE OUTSIDE",
            plannedStart: Phase6BTestSupport.horizon.end,
            plannedEnd: Phase6BTestSupport.horizon.end.addingTimeInterval(3_600),
            createdAt: now
        )
        [active, archived, paused].forEach(context.insert)
        context.insert(activeStep)
        [routine, dormant, archivedRoutine].forEach(context.insert)
        [inside, outside].forEach(context.insert)
        try context.save()

        let snapshot = try await service(persistence).makeSnapshot(
            now: now,
            horizon: Phase6BTestSupport.horizon
        )

        #expect(snapshot.projects.map(\.id) == [active.id])
        #expect(snapshot.projectSteps.map(\.id) == [activeStep.id])
        #expect(snapshot.routines.map(\.id) == [routine.id])
        #expect(snapshot.scheduledBlocks.map(\.id) == [inside.id])
    }

    @Test("Display-only title and updatedAt changes do not invalidate planning revision")
    func displayMetadataIsRevisionNeutral() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let project = Project(
            id: Phase6BTestSupport.projectID,
            title: "PRIVATE BEFORE",
            deadline: Phase6BTestSupport.horizon.end,
            status: .active,
            createdAt: Phase6BTestSupport.now
        )
        context.insert(project)
        try context.save()

        let first = try await service(persistence).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon
        )
        project.title = "PRIVATE AFTER"
        project.notes = "PRIVATE DISPLAY NOTE"
        project.updatedAt = Phase6BTestSupport.now.addingTimeInterval(60)
        try context.save()
        let second = try await service(persistence).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon
        )

        #expect(first.revision == second.revision)
        #expect(first == second)
    }

    @Test("Captured snapshot stays immutable after Reality changes and a fresh snapshot observes the change")
    func immutableSnapshotBoundary() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let routine = Routine(
            id: Phase6BTestSupport.routineID,
            title: "PRIVATE ROUTINE",
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            createdAt: Phase6BTestSupport.now
        )
        context.insert(routine)
        try context.save()

        let snapshot = try await service(persistence).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon
        )
        let originalResolved = try resolver.resolve(snapshot: snapshot)
        routine.targetOccurrencesPerWeek = 5
        routine.updatedAt = Phase6BTestSupport.now.addingTimeInterval(60)
        try context.save()
        let fresh = try await service(persistence).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon
        )
        let originalAfterMutation = try resolver.resolve(snapshot: snapshot)
        let freshResolved = try resolver.resolve(snapshot: fresh)
        let source = CommitmentSource.routine(routineID: routine.id)
        let originalTarget = try TargetAmount.occurrences(3)
        let freshTarget = try TargetAmount.occurrences(5)

        #expect(snapshot.routines.first?.targetOccurrencesPerWeek == 3)
        #expect(fresh.routines.first?.targetOccurrencesPerWeek == 5)
        #expect(snapshot.revision != fresh.revision)
        #expect(originalResolved == originalAfterMutation)
        #expect(originalResolved.first { $0.source == source }?.policy.allocationTarget.desired
            == originalTarget)
        #expect(freshResolved.first { $0.source == source }?.policy.allocationTarget.desired
            == freshTarget)
    }

    @Test("Snapshot and resolution perform zero persistence writes")
    func zeroPersistenceWrites() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let project = Project(
            id: Phase6BTestSupport.projectID,
            title: "PRIVATE PROJECT",
            deadline: Phase6BTestSupport.horizon.end,
            status: .active,
            paceState: .frontline,
            createdAt: Phase6BTestSupport.now
        )
        let routine = Routine(
            id: Phase6BTestSupport.routineID,
            title: "PRIVATE ROUTINE",
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            createdAt: Phase6BTestSupport.now
        )
        let block = ScheduledBlock(
            id: Phase6BTestSupport.blockID,
            title: "PRIVATE BLOCK",
            plannedStart: Phase6BTestSupport.now.addingTimeInterval(3_600),
            plannedEnd: Phase6BTestSupport.now.addingTimeInterval(7_200),
            createdAt: Phase6BTestSupport.now
        )
        context.insert(project)
        context.insert(routine)
        context.insert(block)
        try context.save()
        let beforeCounts = try modelCounts(context)
        let beforeProjectDeadline = project.deadline
        let beforeRoutineTarget = routine.targetOccurrencesPerWeek
        let beforeBlockInterval = DateInterval(start: block.plannedStart, end: block.plannedEnd)

        let snapshot = try await service(persistence).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon
        )
        _ = try resolver.resolve(snapshot: snapshot)

        #expect(try modelCounts(context) == beforeCounts)
        #expect(project.deadline == beforeProjectDeadline)
        #expect(routine.targetOccurrencesPerWeek == beforeRoutineTarget)
        #expect(DateInterval(start: block.plannedStart, end: block.plannedEnd) == beforeBlockInterval)
        #expect(context.hasChanges == false)
    }

    @Test("Unknown persisted WorkItem deadline kind fails closed")
    func unknownPersistedWorkItemDeadlineFailsClosed() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let area = LifeArea(name: "테스트 영역", createdAt: Phase6BTestSupport.now)
        let project = Project(
            title: "테스트 프로젝트",
            status: .active,
            paceState: .frontline,
            lifeArea: area,
            createdAt: Phase6BTestSupport.now
        )
        let item = WorkItem(
            title: "테스트 작업",
            estimatedMinutes: 30,
            project: project,
            createdAt: Phase6BTestSupport.now
        )
        item.deadlineKindRaw = "future-deadline-kind"
        context.insert(area)
        context.insert(project)
        context.insert(item)
        try context.save()

        await #expect(throws: PlanningError.self) {
            try await service(persistence).makeSnapshot(
                now: Phase6BTestSupport.now,
                horizon: Phase6BTestSupport.horizon
            )
        }
    }

    @Test("Standalone WorkItem limit is independent from linked WorkItem count")
    func standaloneLimitIsScopedToStandaloneSubset() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let projectArea = LifeArea(name: "프로젝트 영역", createdAt: Phase6BTestSupport.now)
        let standaloneArea = LifeArea(name: "독립 영역", createdAt: Phase6BTestSupport.now)
        let project = Project(
            title: "프로젝트",
            status: .active,
            paceState: .frontline,
            lifeArea: projectArea,
            createdAt: Phase6BTestSupport.now
        )
        let linked = (0..<3).map { index in
            WorkItem(
                title: "연결 작업 \(index)",
                estimatedMinutes: 30,
                sortOrder: index,
                project: project,
                createdAt: Phase6BTestSupport.now
            )
        }
        let standalone = WorkItem(
            title: "독립 작업",
            estimatedMinutes: 30,
            standaloneLifeArea: standaloneArea,
            createdAt: Phase6BTestSupport.now
        )
        context.insert(projectArea)
        context.insert(standaloneArea)
        context.insert(project)
        linked.forEach(context.insert)
        context.insert(standalone)
        try context.save()

        let snapshot = try await service(persistence).makeSnapshot(
            now: Phase6BTestSupport.now,
            horizon: Phase6BTestSupport.horizon,
            entityLimit: 3
        )

        let snapshotLinkedIDs = snapshot.projectSteps.map(\.id).sorted {
            $0.uuidString < $1.uuidString
        }
        let expectedLinkedIDs = linked.map(\.id).sorted {
            $0.uuidString < $1.uuidString
        }
        #expect(snapshotLinkedIDs == expectedLinkedIDs)
        #expect(snapshot.standaloneWorkItems.map(\.id) == [standalone.id])
    }

    @Test("Unknown linked WorkItem status fails closed")
    func unknownLinkedWorkItemStatusFailsClosed() async throws {
        let fixture = try persistedWorkItemFixture(standalone: false)
        fixture.item.statusRaw = "future-work-item-status"
        try fixture.context.save()

        await #expect(throws: PlanningError.self) {
            try await service(fixture.persistence).makeSnapshot(
                now: Phase6BTestSupport.now,
                horizon: Phase6BTestSupport.horizon
            )
        }
    }

    @Test("Unknown standalone WorkItem status fails closed")
    func unknownStandaloneWorkItemStatusFailsClosed() async throws {
        let fixture = try persistedWorkItemFixture(standalone: true)
        fixture.item.statusRaw = "future-work-item-status"
        try fixture.context.save()

        await #expect(throws: PlanningError.self) {
            try await service(fixture.persistence).makeSnapshot(
                now: Phase6BTestSupport.now,
                horizon: Phase6BTestSupport.horizon
            )
        }
    }

    @Test("Completed linked WorkItem without completedAt fails closed")
    func completedLinkedWorkItemWithoutDateFailsClosed() async throws {
        let fixture = try persistedWorkItemFixture(standalone: false)
        fixture.item.statusRaw = WorkItemStatus.completed.rawValue
        fixture.item.completedAt = nil
        try fixture.context.save()

        await #expect(throws: PlanningError.self) {
            try await service(fixture.persistence).makeSnapshot(
                now: Phase6BTestSupport.now,
                horizon: Phase6BTestSupport.horizon
            )
        }
    }

    @Test("Non-completed standalone WorkItem with completedAt fails closed")
    func incompleteStandaloneWorkItemWithDateFailsClosed() async throws {
        let fixture = try persistedWorkItemFixture(standalone: true)
        fixture.item.statusRaw = WorkItemStatus.notStarted.rawValue
        fixture.item.completedAt = Phase6BTestSupport.now
        try fixture.context.save()

        await #expect(throws: PlanningError.self) {
            try await service(fixture.persistence).makeSnapshot(
                now: Phase6BTestSupport.now,
                horizon: Phase6BTestSupport.horizon
            )
        }
    }

    @Test("Linked and standalone WorkItems cannot share one persisted UUID")
    func crossOwnerDuplicateWorkItemIDFailsClosed() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let projectArea = LifeArea(name: "프로젝트 영역", createdAt: Phase6BTestSupport.now)
        let standaloneArea = LifeArea(name: "독립 영역", createdAt: Phase6BTestSupport.now)
        let project = Project(
            title: "프로젝트",
            status: .active,
            paceState: .frontline,
            lifeArea: projectArea,
            createdAt: Phase6BTestSupport.now
        )
        let duplicatedID = UUID()
        let linked = WorkItem(
            id: duplicatedID,
            title: "연결 작업",
            estimatedMinutes: 30,
            project: project,
            createdAt: Phase6BTestSupport.now
        )
        let standalone = WorkItem(
            id: duplicatedID,
            title: "독립 작업",
            estimatedMinutes: 30,
            standaloneLifeArea: standaloneArea,
            createdAt: Phase6BTestSupport.now
        )
        context.insert(projectArea)
        context.insert(standaloneArea)
        context.insert(project)
        context.insert(linked)
        context.insert(standalone)
        try context.save()

        await #expect(throws: PlanningError.self) {
            try await service(persistence).makeSnapshot(
                now: Phase6BTestSupport.now,
                horizon: Phase6BTestSupport.horizon
            )
        }
    }

    private var resolver: CommitmentResolver {
        CommitmentResolver(calendar: Phase6BTestSupport.calendar())
    }

    private func service(_ persistence: PersistenceController) -> PlanningSnapshotService {
        PlanningSnapshotService(
            sourceReader: ScheduleTestSupport.makeActor(persistence),
            calendar: Phase6BTestSupport.calendar()
        )
    }

    private func persistedWorkItemFixture(
        standalone: Bool
    ) throws -> (
        persistence: PersistenceController,
        context: ModelContext,
        item: WorkItem
    ) {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let area = LifeArea(name: "테스트 영역", createdAt: Phase6BTestSupport.now)
        let project = standalone ? nil : Project(
            title: "테스트 프로젝트",
            status: .active,
            paceState: .frontline,
            lifeArea: area,
            createdAt: Phase6BTestSupport.now
        )
        let item = WorkItem(
            title: "테스트 작업",
            estimatedMinutes: 30,
            project: project,
            standaloneLifeArea: standalone ? area : nil,
            createdAt: Phase6BTestSupport.now
        )
        context.insert(area)
        if let project { context.insert(project) }
        context.insert(item)
        try context.save()
        return (persistence, context, item)
    }

    private func modelCounts(_ context: ModelContext) throws -> [Int] {
        [
            try context.fetchCount(FetchDescriptor<Project>()),
            try context.fetchCount(FetchDescriptor<ProjectStep>()),
            try context.fetchCount(FetchDescriptor<Routine>()),
            try context.fetchCount(FetchDescriptor<ScheduledBlock>()),
            try context.fetchCount(FetchDescriptor<ExecutionRecord>())
        ]
    }
}
