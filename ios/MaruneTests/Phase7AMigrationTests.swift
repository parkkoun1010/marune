import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Phase 7A V3 migration")
struct Phase7AMigrationTests {
    private struct Fixture {
        let projectID: UUID
        let stepID: UUID
        let routineID: UUID
        let projectBlockID: UUID
        let routineBlockID: UUID
        let projectDetailID: UUID
        let routineDetailID: UUID
        let executionID: UUID
        let sessionID: UUID
    }

    @Test("A1-A4 V2 reaches V6, preserves Reality, starts intent-empty, and keeps Routine fallback")
    func v2ToV3PreservesRealityWithoutBackfill() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarunePhase7A-\(UUID().uuidString)", isDirectory: true)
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
        let fixture = try writeV2Fixture(to: storeURL)
        try upgradeLegacyFixtureToV5(at: storeURL)
        try bootstrap.writeSchemaVersion(.v5, for: source)
        // The frozen fixture goes V5 → V6 → V7 → V8 → V9 → V10 → V11, the generation the current stack opens.
        let migrated = try V11StoreGenerationMigrationCoordinator(
            bootstrap: bootstrap
        ).prepareActiveGeneration(source)
        let persistence = try PersistenceController.temporaryDisk(
            at: bootstrap.storeURL(migrated.activeGeneration)
        )
        let context = ModelContext(persistence.container)
        context.autosaveEnabled = false

        #expect(try context.fetchCount(FetchDescriptor<Project>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ProjectStep>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<Routine>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 2)
        #expect(try context.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<RoutineOccurrence>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ExecutionRecord>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ExecutionSession>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 0)

        #expect(try context.fetch(FetchDescriptor<Project>()).first?.id == fixture.projectID)
        #expect(try context.fetch(FetchDescriptor<ProjectStep>()).first?.id == fixture.stepID)
        #expect(try context.fetch(FetchDescriptor<Routine>()).first?.id == fixture.routineID)
        #expect(Set(try context.fetch(FetchDescriptor<ScheduledBlock>()).map(\.id)) == [
            fixture.projectBlockID,
            fixture.routineBlockID,
        ])
        #expect(try context.fetch(FetchDescriptor<ProjectWorkBlock>()).first?.id == fixture.projectDetailID)
        #expect(try context.fetch(FetchDescriptor<RoutineOccurrence>()).first?.id == fixture.routineDetailID)
        #expect(try context.fetch(FetchDescriptor<ExecutionRecord>()).first?.id == fixture.executionID)
        #expect(try context.fetch(FetchDescriptor<ExecutionSession>()).first?.id == fixture.sessionID)

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let horizon = DateInterval(start: now, end: now.addingTimeInterval(7 * 86_400))
        let service = PlanningSnapshotService(
            sourceReader: persistence.planningOwner,
            calendar: Phase6BTestSupport.calendar()
        )
        let snapshot = try await service.makeSnapshot(now: now, horizon: horizon)
        let resolved = try CommitmentResolver(
            calendar: Phase6BTestSupport.calendar()
        ).resolve(snapshot: snapshot)
        let routine = try #require(resolved.first {
            $0.source == .routine(routineID: fixture.routineID)
        })
        #expect(routine.intentSource == .routineTarget)
        #expect(routine.policy.allocationTarget == .desired(try .occurrences(3)))
    }

    @Test("A1 schema stack is V1 five, V2 eleven, V3 twelve with two migration stages")
    func schemaStack() {
        #expect(MaruneSchemaV1.models.count == 5)
        #expect(MaruneSchemaV2.models.count == 11)
        #expect(MaruneSchemaV3.models.count == 12)
        #expect(MaruneMigrationPlan.schemas.count == 5)
        #expect(MaruneMigrationPlan.stages.count == 4)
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

    private func writeV2Fixture(to storeURL: URL) throws -> Fixture {
        let schema = Schema(versionedSchema: MaruneSchemaV2.self)
        let configuration = ModelConfiguration(
            "Marune",
            schema: schema,
            url: storeURL,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let area = MaruneSchemaV2.LifeArea(
            name: "V2 Area",
            createdAt: now.addingTimeInterval(-86_400)
        )
        let project = MaruneSchemaV2.Project(
            title: "V2 Project",
            deadline: now.addingTimeInterval(10 * 86_400),
            status: .active,
            paceState: .frontline,
            lifeArea: area,
            createdAt: now.addingTimeInterval(-86_400)
        )
        let step = MaruneSchemaV2.ProjectStep(
            title: "V2 Step",
            status: .inProgress,
            estimatedMinutes: 90,
            project: project,
            createdAt: now.addingTimeInterval(-86_400)
        )
        let routine = MaruneSchemaV2.Routine(
            title: "V2 Routine",
            paceState: .maintenance,
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            lifeArea: area,
            createdAt: now.addingTimeInterval(-86_400)
        )
        let projectBlock = MaruneSchemaV2.ScheduledBlock(
            title: "V2 Project Block",
            kind: .projectStepWork,
            approvalSource: .planningProposal,
            plannedStart: now.addingTimeInterval(3_600),
            plannedEnd: now.addingTimeInterval(5_400),
            estimatedMinutes: 30,
            createdAt: now
        )
        let routineBlock = MaruneSchemaV2.ScheduledBlock(
            title: "V2 Routine Block",
            kind: .routineOccurrence,
            approvalSource: .planningProposal,
            plannedStart: now.addingTimeInterval(7_200),
            plannedEnd: now.addingTimeInterval(9_000),
            estimatedMinutes: 30,
            createdAt: now
        )
        let projectDetail = MaruneSchemaV2.ProjectWorkBlock(
            projectIDSnapshot: project.id,
            projectStepIDSnapshot: step.id,
            projectTitleSnapshot: project.title,
            stepTitleSnapshot: step.title,
            estimatedMinutesSnapshot: 30,
            projectStep: step,
            scheduledBlock: projectBlock,
            createdAt: now
        )
        let routineDetail = MaruneSchemaV2.RoutineOccurrence(
            routineIDSnapshot: routine.id,
            titleSnapshot: routine.title,
            durationVariant: .normal,
            plannedMinutesSnapshot: 30,
            generationKey: "v2-routine-occurrence",
            routine: routine,
            scheduledBlock: routineBlock,
            createdAt: now
        )
        let execution = MaruneSchemaV2.ExecutionRecord(
            executionState: .completed,
            source: .exactTimer,
            scheduledBlockIDSnapshot: projectBlock.id,
            actualStart: projectBlock.plannedStart,
            actualEnd: projectBlock.plannedEnd,
            actualDurationSeconds: 1_800,
            titleSnapshot: projectBlock.title,
            originKind: .projectStepWork,
            projectStepIDSnapshot: step.id,
            plannedStartSnapshot: projectBlock.plannedStart,
            plannedEndSnapshot: projectBlock.plannedEnd,
            finalizedAt: projectBlock.plannedEnd,
            scheduledBlock: projectBlock,
            createdAt: now
        )
        let session = MaruneSchemaV2.ExecutionSession(
            startedAt: projectBlock.plannedStart,
            endedAt: projectBlock.plannedEnd,
            durationSeconds: 1_800,
            source: .exactTimer,
            record: execution,
            createdAt: now
        )

        context.insert(area)
        context.insert(project)
        context.insert(step)
        context.insert(routine)
        context.insert(projectBlock)
        context.insert(routineBlock)
        context.insert(projectDetail)
        context.insert(routineDetail)
        context.insert(execution)
        context.insert(session)
        try context.save()
        return Fixture(
            projectID: project.id,
            stepID: step.id,
            routineID: routine.id,
            projectBlockID: projectBlock.id,
            routineBlockID: routineBlock.id,
            projectDetailID: projectDetail.id,
            routineDetailID: routineDetail.id,
            executionID: execution.id,
            sessionID: session.id
        )
    }
}
