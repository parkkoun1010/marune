import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("WorkItem V6 authoritative mutations")
struct WorkItemV6MutationAuthorityTests {
    @Test("Standalone creation requires one explicit active LifeArea")
    func standaloneCreationInvariant() async throws {
        let fixture = try Fixture()
        let active = fixture.area("활성")
        let archived = fixture.area("보관", archivedAt: fixture.now)
        try fixture.save()

        let receipt = try await fixture.owner.createWorkItem(
            values: fixture.values(placement: .standalone(lifeAreaID: active.id)),
            at: fixture.now
        )
        let created = try fixture.workItem(receipt.id)
        #expect(created.project == nil)
        #expect(created.standaloneLifeArea?.id == active.id)
        #expect(created.effectiveLifeArea?.id == active.id)

        await fixture.expectError(.cannotAssignWorkItemToArchivedLifeArea) {
            _ = try await fixture.owner.createWorkItem(
                values: fixture.values(placement: .standalone(lifeAreaID: archived.id)),
                at: fixture.now
            )
        }
    }

    @Test("Reparenting preserves identity and enforces XOR atomically")
    func reparenting() async throws {
        let fixture = try Fixture()
        let areaA = fixture.area("A")
        let areaB = fixture.area("B")
        let projectA = fixture.project("프로젝트 A", area: areaA)
        let projectB = fixture.project("프로젝트 B", area: areaB)
        try fixture.save()

        let created = try await fixture.owner.createWorkItem(
            values: fixture.values(placement: .standalone(lifeAreaID: areaA.id)),
            at: fixture.now
        )
        let movedToA = try await fixture.owner.reparentWorkItem(
            id: created.id,
            expectedUpdatedAt: created.updatedAt,
            to: .project(projectID: projectA.id),
            at: fixture.now.addingTimeInterval(1)
        )
        var item = try fixture.workItem(created.id)
        #expect(item.id == created.id)
        #expect(item.project?.id == projectA.id)
        #expect(item.standaloneLifeArea == nil)
        #expect(item.effectiveLifeArea?.id == areaA.id)

        let movedToB = try await fixture.owner.reparentWorkItem(
            id: created.id,
            expectedUpdatedAt: movedToA.updatedAt,
            to: .project(projectID: projectB.id),
            at: fixture.now.addingTimeInterval(2)
        )
        item = try fixture.workItem(created.id)
        #expect(item.project?.id == projectB.id)
        #expect(item.effectiveLifeArea?.id == areaB.id)

        _ = try await fixture.owner.reparentWorkItem(
            id: created.id,
            expectedUpdatedAt: movedToB.updatedAt,
            to: .standalone(lifeAreaID: areaA.id),
            at: fixture.now.addingTimeInterval(3)
        )
        item = try fixture.workItem(created.id)
        #expect(item.project == nil)
        #expect(item.standaloneLifeArea?.id == areaA.id)
        #expect(try WorkItemDomainValidator.validate(item) == .standalone)

        let page = try await fixture.owner.fetchPlanningTrustEvents(limit: 10)
        guard case .valid(.planningSource(let detachPayload)) = page.events.first?.decoded else {
            Issue.record("expected detach Trust payload")
            return
        }
        #expect(detachPayload.mutations.first?.source == PlanningTrustSourceIdentity(
            kind: .workItem, id: created.id
        ))
        let payloads = page.events.compactMap { event -> PlanningTrustPlanningSourcePayload? in
            guard case .valid(.planningSource(let payload)) = event.decoded else { return nil }
            return payload
        }
        #expect(payloads.count == 4)
        #expect(payloads.flatMap(\.mutations).allSatisfy { mutation in
            mutation.source.id == created.id
                && !mutation.deltas.isEmpty
                && mutation.deltas.allSatisfy { $0.field.rawValue.hasPrefix("workItem") }
        })
        #expect(payloads.flatMap(\.mutations).contains { mutation in
            mutation.source.kind == .workItem
                && mutation.deltas.contains { $0.field == .workItemStandaloneLifeArea }
        })
        #expect(payloads.flatMap(\.mutations).contains { mutation in
            mutation.source.kind == .workItem
                && mutation.source.parentID == projectA.id
                && mutation.deltas.contains { $0.field == .workItemProject }
        })
    }

    @Test("Reparent preserves historical block snapshots but live planning and execution use current ownership")
    func reparentedBlockUsesCurrentSemanticSource() async throws {
        let fixture = try Fixture()
        let areaA = fixture.area("A")
        let areaB = fixture.area("B")
        let projectA = fixture.project("프로젝트 A", area: areaA)
        let exactDeadline = fixture.now.addingTimeInterval(8 * 3_600)
        let deadline = WorkItemDeadline.exactDateTime(exactDeadline)
        let item = WorkItem(
            title: "이동할 작업",
            estimatedMinutes: 60,
            deadline: deadline,
            project: projectA,
            createdAt: fixture.now
        )
        let block = ScheduledBlock(
            title: "기존 일정",
            kind: .projectStepWork,
            planState: .planned,
            constraint: .flexible,
            approvalSource: .planningProposal,
            plannedStart: fixture.now.addingTimeInterval(2 * 3_600),
            plannedEnd: fixture.now.addingTimeInterval(3 * 3_600),
            estimatedMinutes: 60,
            lifeArea: areaA,
            createdAt: fixture.now
        )
        let history = ProjectWorkBlock(
            projectIDSnapshot: projectA.id,
            workItemIDSnapshot: item.id,
            projectTitleSnapshot: projectA.title,
            workItemTitleSnapshot: item.title,
            estimatedMinutesSnapshot: 60,
            workItem: item,
            scheduledBlock: block,
            createdAt: fixture.now
        )
        block.projectWorkBlock = history
        fixture.context.insert(item)
        fixture.context.insert(block)
        fixture.context.insert(history)
        try fixture.save()

        _ = try await fixture.owner.reparentWorkItem(
            id: item.id,
            expectedUpdatedAt: item.updatedAt,
            to: .standalone(lifeAreaID: areaB.id),
            at: fixture.now.addingTimeInterval(60)
        )

        let service = PlanningSnapshotService(
            sourceReader: fixture.owner,
            calendar: Phase6BTestSupport.calendar()
        )
        let snapshot = try await service.makeSnapshot(
            now: fixture.now,
            horizon: DateInterval(
                start: fixture.now,
                end: fixture.now.addingTimeInterval(24 * 3_600)
            )
        )
        let liveBlock = try #require(snapshot.scheduledBlocks.first { $0.id == block.id })
        #expect(liveBlock.projectID == nil)
        #expect(liveBlock.projectStepID == item.id)
        #expect(liveBlock.lifeAreaID == areaB.id)

        let resource = try ResourceModelBuilder().build(from: snapshot)
        #expect(resource.existingBlocks.first { $0.blockID == block.id }?.executionConstraint
            == .mustFinishBy(exactDeadline))

        let execution = try await fixture.owner.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 3_600,
                state: .completed
            ),
            expectedBlockUpdatedAt: block.updatedAt,
            at: fixture.now.addingTimeInterval(4 * 3_600)
        )
        #expect(execution.lifeAreaIDSnapshot == areaB.id)

        #expect(history.projectIDSnapshot == projectA.id)
        #expect(block.lifeArea?.id == areaA.id)
    }

    @Test("Deadline never promotes commitment and no-op update writes no Trust event")
    func deadlineAndNoOp() async throws {
        let fixture = try Fixture()
        let area = fixture.area("학업")
        try fixture.save()
        let deadline = try WorkItemDeadline.dateOnly(
            localDateKey: "2026-09-08",
            timeZoneIdentifier: "Asia/Seoul"
        )
        let values = fixture.values(
            status: .notStarted,
            deadline: deadline,
            placement: .standalone(lifeAreaID: area.id)
        )
        let created = try await fixture.owner.createWorkItem(values: values, at: fixture.now)
        #expect(try fixture.workItem(created.id).status == .notStarted)
        #expect(try fixture.workItem(created.id).deadline == deadline)
        #expect(try fixture.trustCount() == 1)

        let page = try await fixture.owner.fetchPlanningTrustEvents(limit: 10)
        guard case .valid(.planningSource(let payload)) = page.events.first?.decoded else {
            Issue.record("expected WorkItem planning source Trust payload")
            return
        }
        let mutation = try #require(payload.mutations.first)
        #expect(mutation.source == PlanningTrustSourceIdentity(kind: .workItem, id: created.id))
        #expect(Set(mutation.deltas.map(\.field)).isSuperset(of: [
            .workItemStatus,
            .workItemStandaloneLifeArea,
            .workItemDeadlineKind,
            .workItemDeadlineLocalDateKey,
            .workItemDeadlineTimeZoneIdentifier,
        ]))
        let encoded = try PlanningTrustCodec.encode(.planningSource(payload))
        #expect(!String(decoding: encoded.data, as: UTF8.self).contains("유한 작업"))

        let unchanged = try await fixture.owner.updateWorkItem(
            id: created.id,
            expectedUpdatedAt: created.updatedAt,
            values: values,
            at: fixture.now.addingTimeInterval(30)
        )
        #expect(unchanged.updatedAt == created.updatedAt)
        #expect(try fixture.trustCount() == 1)
    }

    @Test("Mutation authority rejects a non-finite exact deadline before writes")
    func nonFiniteDeadlineWriteZero() async throws {
        let fixture = try Fixture()
        let area = fixture.area("학업")
        try fixture.save()

        await #expect(throws: WorkItemDomainError.invalidDeadline) {
            _ = try await fixture.owner.createWorkItem(
                values: fixture.values(
                    deadline: .exactDateTime(
                        Date(timeIntervalSinceReferenceDate: .infinity)
                    ),
                    placement: .standalone(lifeAreaID: area.id)
                ),
                at: fixture.now
            )
        }
        #expect(try fixture.context.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        #expect(try fixture.trustCount() == 0)
    }

    @Test("WorkItem completion is independent from ScheduledBlock execution")
    func completionDoesNotExecuteSchedule() async throws {
        let fixture = try Fixture()
        let area = fixture.area("창작")
        let project = fixture.project("앨범", area: area)
        let item = WorkItem(title: "믹스", estimatedMinutes: 60, project: project, createdAt: fixture.now)
        let block = ScheduledBlock(
            title: "믹스 시간",
            kind: .projectStepWork,
            planState: .planned,
            plannedStart: fixture.now.addingTimeInterval(3_600),
            plannedEnd: fixture.now.addingTimeInterval(7_200),
            estimatedMinutes: 60,
            lifeArea: area,
            createdAt: fixture.now
        )
        let origin = ProjectWorkBlock(
            projectIDSnapshot: project.id,
            workItemIDSnapshot: item.id,
            projectTitleSnapshot: project.title,
            workItemTitleSnapshot: item.title,
            estimatedMinutesSnapshot: 60,
            workItem: item,
            scheduledBlock: block,
            createdAt: fixture.now
        )
        block.projectWorkBlock = origin
        let futureBlock = ScheduledBlock(
            title: "다음 믹스 시간",
            kind: .projectStepWork,
            planState: .planned,
            plannedStart: fixture.now.addingTimeInterval(10_800),
            plannedEnd: fixture.now.addingTimeInterval(14_400),
            estimatedMinutes: 60,
            lifeArea: area,
            createdAt: fixture.now
        )
        let futureOrigin = ProjectWorkBlock(
            projectIDSnapshot: project.id,
            workItemIDSnapshot: item.id,
            projectTitleSnapshot: project.title,
            workItemTitleSnapshot: item.title,
            estimatedMinutesSnapshot: 60,
            workItem: item,
            scheduledBlock: futureBlock,
            createdAt: fixture.now
        )
        futureBlock.projectWorkBlock = futureOrigin
        let completedExecution = ExecutionRecord(
            executionState: .completed,
            source: .manualDuration,
            scheduledBlockIDSnapshot: block.id,
            actualStart: block.plannedStart,
            actualEnd: block.plannedEnd,
            actualDurationSeconds: 3_600,
            titleSnapshot: item.title,
            originKind: .projectStepWork,
            projectStepIDSnapshot: item.id,
            lifeAreaIDSnapshot: area.id,
            plannedStartSnapshot: block.plannedStart,
            plannedEndSnapshot: block.plannedEnd,
            finalizedAt: block.plannedEnd,
            scheduledBlock: block,
            createdAt: fixture.now
        )
        fixture.context.insert(item)
        fixture.context.insert(block)
        fixture.context.insert(origin)
        fixture.context.insert(futureBlock)
        fixture.context.insert(futureOrigin)
        fixture.context.insert(completedExecution)
        try fixture.save()

        #expect(try fixture.workItem(item.id).status == .notStarted)
        #expect(try fixture.context.fetchCount(FetchDescriptor<ExecutionRecord>()) == 1)

        _ = try await fixture.owner.setWorkItemStatus(
            id: item.id,
            expectedUpdatedAt: item.updatedAt,
            status: .completed,
            at: fixture.now.addingTimeInterval(60)
        )

        let refreshedItem = try fixture.workItem(item.id)
        let refreshedBlocks = try fixture.context.fetch(FetchDescriptor<ScheduledBlock>())
        let refreshedBlock = try #require(refreshedBlocks.first { $0.id == block.id })
        let refreshedFuture = try #require(refreshedBlocks.first { $0.id == futureBlock.id })
        #expect(refreshedItem.status == .completed)
        #expect(refreshedItem.completedAt == fixture.now.addingTimeInterval(60))
        #expect(refreshedBlock.planState == .planned)
        #expect(refreshedBlock.cancelledAt == nil)
        #expect(refreshedBlock.projectWorkBlock?.workItem?.id == item.id)
        #expect(refreshedFuture.planState == .planned)
        #expect(refreshedFuture.cancelledAt == nil)
        #expect(refreshedFuture.projectWorkBlock?.workItem?.id == item.id)
        #expect(try fixture.context.fetchCount(FetchDescriptor<ExecutionRecord>()) == 1)
    }

    @Test("Archived Project deletion cascades WorkItems but preserves schedule history")
    func projectDeleteCascade() async throws {
        let fixture = try Fixture()
        let area = fixture.area("학업")
        let project = Project(
            title: "지난 프로젝트",
            status: .completed,
            lifeArea: area,
            createdAt: fixture.now,
            archivedAt: fixture.now
        )
        let item = WorkItem(
            title: "지난 단계",
            estimatedMinutes: 45,
            project: project,
            createdAt: fixture.now
        )
        let block = ScheduledBlock(
            title: "과거 일정",
            kind: .projectStepWork,
            planState: .planned,
            plannedStart: fixture.now.addingTimeInterval(-7_200),
            plannedEnd: fixture.now.addingTimeInterval(-3_600),
            estimatedMinutes: 45,
            lifeArea: area,
            createdAt: fixture.now
        )
        let history = ProjectWorkBlock(
            projectIDSnapshot: project.id,
            workItemIDSnapshot: item.id,
            projectTitleSnapshot: project.title,
            workItemTitleSnapshot: item.title,
            estimatedMinutesSnapshot: 45,
            workItem: item,
            scheduledBlock: block,
            createdAt: fixture.now
        )
        block.projectWorkBlock = history
        fixture.context.insert(project)
        fixture.context.insert(item)
        fixture.context.insert(block)
        fixture.context.insert(history)
        try fixture.save()

        try await fixture.owner.deleteArchivedProject(id: project.id, at: fixture.now)

        #expect(try fixture.context.fetchCount(FetchDescriptor<Project>()) == 0)
        #expect(try fixture.context.fetchCount(FetchDescriptor<WorkItem>()) == 0)
        let preserved = try #require(
            try fixture.context.fetch(FetchDescriptor<ProjectWorkBlock>()).first
        )
        #expect(preserved.workItem == nil)
        #expect(preserved.workItemIDSnapshot == item.id)
        #expect(preserved.projectIDSnapshot == project.id)
        #expect(preserved.scheduledBlock?.id == block.id)

        let snapshot = try await fixture.owner.captureOperationalReality(at: fixture.now)
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot).level == .healthy)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "marune-v6-history-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let restoredURL = root.appendingPathComponent("restored.store")
        try OperationalSnapshotImporter().importSnapshot(snapshot, to: restoredURL)
        let restored = try PersistenceController.temporaryDisk(at: restoredURL)
        let restoredHistory = try #require(
            try restored.container.mainContext.fetch(FetchDescriptor<ProjectWorkBlock>()).first
        )
        #expect(restoredHistory.workItem == nil)
        #expect(restoredHistory.workItemIDSnapshot == item.id)
        #expect(restoredHistory.workItemTitleSnapshot == item.title)
    }

    @Test("Authoritative standalone WorkItem reaches planning snapshot and revision")
    func standalonePlanningReadSide() async throws {
        let fixture = try Fixture()
        let area = fixture.area("연구")
        try fixture.save()
        let exact = WorkItemDeadline.exactDateTime(
            fixture.now.addingTimeInterval(3 * 86_400)
        )
        let created = try await fixture.owner.createWorkItem(
            values: fixture.values(
                estimatedMinutes: 80,
                deadline: exact,
                placement: .standalone(lifeAreaID: area.id)
            ),
            at: fixture.now
        )
        let horizon = DateInterval(
            start: fixture.now,
            end: fixture.now.addingTimeInterval(7 * 86_400)
        )
        let direction = try ConfirmedCommitmentIntent(
            commitmentSource: .lifeArea(lifeAreaID: area.id),
            policy: CommitmentPolicy(
                strength: .intended,
                role: .focus,
                horizon: .weekly,
                allocationTarget: .none
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        )
        let service = PlanningSnapshotService(
            sourceReader: fixture.owner,
            calendar: Phase6BTestSupport.calendar()
        )
        let snapshot = try await service.makeSnapshot(
            now: fixture.now,
            horizon: horizon,
            intentEvidence: [.confirmed(direction)]
        )
        #expect(snapshot.standaloneWorkItems.map(\.id) == [created.id])
        #expect(snapshot.standaloneWorkItems.first?.deadline == exact)

        let commitments = try CommitmentResolver(
            calendar: Phase6BTestSupport.calendar()
        ).resolve(snapshot: snapshot)
        let graph = try WorkGraphResolver(
            calendar: Phase6BTestSupport.calendar()
        ).resolve(snapshot: snapshot, commitments: commitments)
        #expect(graph.items.first?.source == .standaloneWorkItem(
            workItemID: created.id,
            lifeAreaID: area.id
        ))
        #expect(graph.items.first?.executionConstraint == .mustFinishBy(
            exact.exactDate!
        ))
    }

    @Test("Archived standalone owner cannot reactivate completed WorkItem")
    func archivedStandaloneOwnerCannotReactivate() async throws {
        let fixture = try Fixture()
        let area = fixture.area("보관될 영역")
        let item = WorkItem(
            title: "완료 작업",
            status: .completed,
            completedAt: fixture.now,
            standaloneLifeArea: area,
            createdAt: fixture.now
        )
        fixture.context.insert(item)
        try fixture.save()
        area.archivedAt = fixture.now.addingTimeInterval(1)
        try fixture.save()
        let beforeUpdatedAt = item.updatedAt
        let beforeTrust = try fixture.trustCount()

        await fixture.expectError(.cannotAssignWorkItemToArchivedLifeArea) {
            _ = try await fixture.owner.setWorkItemStatus(
                id: item.id,
                expectedUpdatedAt: beforeUpdatedAt,
                status: .notStarted,
                at: fixture.now.addingTimeInterval(2)
            )
        }

        let unchanged = try fixture.workItem(item.id)
        #expect(unchanged.status == .completed)
        #expect(unchanged.completedAt == fixture.now)
        #expect(unchanged.updatedAt == beforeUpdatedAt)
        #expect(try fixture.trustCount() == beforeTrust)
    }

    @Test("Malformed XOR WorkItem is rejected before status delete or Trust writes")
    func malformedOwnershipFailsClosed() async throws {
        let fixture = try Fixture()
        let area = fixture.area("영역")
        let project = fixture.project("프로젝트", area: area)
        let item = WorkItem(
            title: "잘못된 작업",
            project: project,
            standaloneLifeArea: area,
            createdAt: fixture.now
        )
        fixture.context.insert(item)
        try fixture.save()
        let beforeTrust = try fixture.trustCount()

        await #expect(throws: WorkItemDomainError.invalidOwnership) {
            _ = try await fixture.owner.setWorkItemStatus(
                id: item.id,
                expectedUpdatedAt: item.updatedAt,
                status: .inProgress,
                at: fixture.now.addingTimeInterval(1)
            )
        }
        await #expect(throws: WorkItemDomainError.invalidOwnership) {
            try await fixture.owner.deleteWorkItem(
                id: item.id,
                expectedUpdatedAt: item.updatedAt,
                at: fixture.now.addingTimeInterval(2)
            )
        }

        #expect(try fixture.workItem(item.id).status == .notStarted)
        #expect(try fixture.trustCount() == beforeTrust)
    }

    @Test("A stale WorkItem draft cannot overwrite a newer authoritative edit")
    func staleDraftIsRejected() async throws {
        let fixture = try Fixture()
        let area = fixture.area("연구")
        try fixture.save()
        let created = try await fixture.owner.createWorkItem(
            values: fixture.values(
                title: "초안",
                placement: .standalone(lifeAreaID: area.id)
            ),
            at: fixture.now
        )
        let first = try await fixture.owner.updateWorkItem(
            id: created.id,
            expectedUpdatedAt: created.updatedAt,
            values: fixture.values(
                title: "먼저 저장된 편집",
                placement: .standalone(lifeAreaID: area.id)
            ),
            at: fixture.now.addingTimeInterval(1)
        )
        let trustAfterFirst = try fixture.trustCount()

        await fixture.expectError(.staleWorkItem(created.id)) {
            _ = try await fixture.owner.updateWorkItem(
                id: created.id,
                expectedUpdatedAt: created.updatedAt,
                values: fixture.values(
                    title: "뒤늦은 초안",
                    placement: .standalone(lifeAreaID: area.id)
                ),
                at: fixture.now.addingTimeInterval(2)
            )
        }

        let current = try fixture.workItem(created.id)
        #expect(current.title == "먼저 저장된 편집")
        #expect(current.updatedAt == first.updatedAt)
        #expect(try fixture.trustCount() == trustAfterFirst)
    }

    @Test("Injected persistence failure rolls WorkItem, owner order, and Trust back")
    func persistenceFailureRollsBackAtomically() async throws {
        let fixture = try Fixture(beforeSave: { throw InjectedFailure.save })
        let area = fixture.area("영역")
        let first = WorkItem(
            title: "첫째",
            sortOrder: 0,
            standaloneLifeArea: area,
            createdAt: fixture.now
        )
        let second = WorkItem(
            title: "둘째",
            sortOrder: 1,
            standaloneLifeArea: area,
            createdAt: fixture.now
        )
        fixture.context.insert(first)
        fixture.context.insert(second)
        try fixture.save()

        await #expect(throws: InjectedFailure.save) {
            try await fixture.owner.deleteWorkItem(
                id: first.id,
                expectedUpdatedAt: first.updatedAt,
                at: fixture.now.addingTimeInterval(1)
            )
        }

        let verification = ModelContext(fixture.container)
        let items = try verification.fetch(FetchDescriptor<WorkItem>()).sorted {
            $0.sortOrder < $1.sortOrder
        }
        #expect(items.map(\.id) == [first.id, second.id])
        #expect(items.map(\.sortOrder) == [0, 1])
        #expect(try verification.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == 0)
    }
}

private enum InjectedFailure: Error {
    case save
}

@MainActor
private final class Fixture {
    let container: ModelContainer
    let context: ModelContext
    let owner: ScheduleStoreActor
    let now = Date(timeIntervalSince1970: 1_788_500_000)

    init(beforeSave: ScheduleStoreActor.BeforeSaveHook? = nil) throws {
        let configuration = ModelConfiguration(
            "WorkItemV6MutationAuthority",
            schema: Schema(versionedSchema: MaruneSchemaV11.self),
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        container = try ModelContainer(
            for: Schema(versionedSchema: MaruneSchemaV11.self),
            configurations: [configuration]
        )
        context = container.mainContext
        context.autosaveEnabled = false
        owner = ScheduleStoreActor(modelContainer: container, beforeSave: beforeSave)
    }

    func area(_ name: String, archivedAt: Date? = nil) -> LifeArea {
        let value = LifeArea(name: name, createdAt: now, archivedAt: archivedAt)
        context.insert(value)
        return value
    }

    func project(_ title: String, area: LifeArea) -> Project {
        let value = Project(title: title, status: .active, lifeArea: area, createdAt: now)
        context.insert(value)
        return value
    }

    func values(
        title: String = "유한 작업",
        status: WorkItemStatus = .notStarted,
        estimatedMinutes: Int? = nil,
        deadline: WorkItemDeadline = .none,
        placement: WorkItemPlacement
    ) -> WorkItemWriteValues {
        WorkItemWriteValues(
            title: title,
            notes: nil,
            status: status,
            estimatedMinutes: estimatedMinutes,
            isCritical: false,
            deadline: deadline,
            placement: placement
        )
    }

    func save() throws { try context.save() }

    func workItem(_ id: UUID) throws -> WorkItem {
        let id = id
        return try #require(context.fetch(FetchDescriptor<WorkItem>(
            predicate: #Predicate { $0.id == id }
        )).first)
    }

    func trustCount() throws -> Int {
        try context.fetchCount(FetchDescriptor<PlanningTrustEvent>())
    }

    func expectError(
        _ expected: DomainValidationError,
        operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            Issue.record("Expected \(expected)")
        } catch let error as DomainValidationError {
            #expect(error == expected)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }
}
