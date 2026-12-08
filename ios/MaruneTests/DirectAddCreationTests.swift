import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Direct Add creation boundaries")
@MainActor
struct DirectAddCreationTests {
    @Test("A standalone task creates one WorkItem and no schedule")
    func standaloneTaskOnly() async throws {
        let fixture = try Fixture()
        let area = try fixture.area("일·커리어")

        _ = try await fixture.owner.createWorkItem(
            values: WorkItemWriteValues(
                title: "계약서 검토",
                notes: nil,
                status: .notStarted,
                estimatedMinutes: nil,
                isCritical: false,
                deadline: .none,
                placement: .standalone(lifeAreaID: area.id)
            ),
            at: fixture.now
        )

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 1)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
    }

    @Test("A goal creates one Project and no WorkItem or schedule")
    func projectOnly() async throws {
        let fixture = try Fixture()
        let area = try fixture.area("창작")

        // The values + › 프로젝트 submits: a new project starts as 유지.
        let started = ProjectClassification.initialStored
        _ = try await fixture.owner.createProject(
            values: ProjectWriteValues(
                title: "전시 포트폴리오 완성",
                notes: nil,
                outcome: nil,
                completionCriteria: nil,
                deadline: nil,
                status: started.status,
                paceState: started.pace,
                lifeAreaID: area.id,
                activityCategoryID: nil
            ),
            at: fixture.now
        )

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<Project>()) == 1)
        #expect(try verification.fetch(FetchDescriptor<Project>()).first?.classification == .maintenance)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Life-frame addition uses RecurringTimePattern and no work models")
    func lifeFrameOnly() async throws {
        let fixture = try Fixture()
        let values = try FirstRunPatternFactory.sleep(
            from: .everyDay(startMinute: 23 * 60, endMinute: 7 * 60)
        )

        _ = try await fixture.owner.confirmFirstRunReality(values, at: fixture.now)

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<RecurringTimePattern>()) == 1)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<Routine>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Inline Area creation is the only write before the original item confirms")
    func inlineAreaBoundary() throws {
        let fixture = try Fixture()

        _ = try LifeStructureService(context: fixture.context)
            .createLifeArea(name: "연구", at: fixture.now)

        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<LifeArea>()) == 1)
        #expect(try verification.fetchCount(FetchDescriptor<Project>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<Routine>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Direct Add does not expose an EventKit write path")
    func eventKitWriteZero() async {
        let counts = await Phase8CEventKitRuntimeAudit.shared.snapshot()
        #expect(counts.eventCreateAttempts == 0)
        #expect(counts.eventSaveOrUpdateAttempts == 0)
        #expect(counts.eventDeleteAttempts == 0)
        #expect(counts.writeOnlyAuthorizationRequests == 0)
    }

    @Test("A confirmed task survives a disk-store relaunch")
    func relaunchPersistence() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MaruneDirectAdd-\(UUID().uuidString)", isDirectory: true)
        let storeURL = directory.appendingPathComponent("Marune.store", isDirectory: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        do {
            let persistence = try PersistenceController.temporaryDisk(at: storeURL)
            let context = persistence.container.mainContext
            let area = LifeArea(name: "재정", createdAt: Date())
            context.insert(area)
            try context.save()
            _ = try await persistence.planningOwner.createWorkItem(
                values: WorkItemWriteValues(
                    title: "월간 결산",
                    notes: nil,
                    status: .notStarted,
                    estimatedMinutes: nil,
                    isCritical: false,
                    deadline: .none,
                    placement: .standalone(lifeAreaID: area.id)
                ),
                at: Date()
            )
        }

        let reopened = try PersistenceController.temporaryDisk(at: storeURL)
        #expect(try reopened.container.mainContext.fetchCount(FetchDescriptor<WorkItem>()) == 1)
        #expect(try reopened.container.mainContext.fetchCount(FetchDescriptor<LifeArea>()) == 1)
    }
}

@MainActor
private final class Fixture {
    let container: ModelContainer
    let context: ModelContext
    let owner: ScheduleStoreActor
    let now = Date(timeIntervalSince1970: 1_788_700_000)

    init() throws {
        let schema = Schema(versionedSchema: MaruneSchemaV11.self)
        let configuration = ModelConfiguration(
            "DirectAddCreation",
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        container = try ModelContainer(for: schema, configurations: [configuration])
        context = container.mainContext
        context.autosaveEnabled = false
        owner = ScheduleStoreActor(modelContainer: container)
    }

    func area(_ name: String) throws -> LifeArea {
        let area = LifeArea(name: name, createdAt: now)
        context.insert(area)
        try context.save()
        return area
    }
}
