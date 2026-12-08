import Foundation
import SwiftData
import Testing
@testable import Marune

/// A standalone task's status, set through the authority the app's status menu calls, and the
/// management reader that lists and opens tasks in every status.
@MainActor
@Suite("Standalone task status")
struct StandaloneWorkItemStatusTests {
    private let t0 = Date(timeIntervalSince1970: 1_788_500_000)

    private func at(_ minutes: Int) -> Date { t0.addingTimeInterval(Double(minutes) * 60) }

    @MainActor
    private struct Store {
        let persistence: PersistenceController
        let context: ModelContext
        let owner: ScheduleStoreActor
        let area: LifeArea

        init(now: Date) throws {
            persistence = try PersistenceController.preview()
            context = persistence.container.mainContext
            owner = persistence.planningOwner
            area = LifeArea(name: "창작", sortOrder: 0, createdAt: now)
            context.insert(area)
            try context.save()
        }

        /// A new context each time, so what is read is what was saved.
        var fresh: ModelContext { ModelContext(persistence.container) }

        func task(_ title: String, at date: Date, deadline: WorkItemDeadline = .none) async throws -> PlanningWriteReceipt {
            try await owner.createWorkItem(
                values: WorkItemWriteValues(
                    title: title, notes: nil, status: .notStarted, estimatedMinutes: nil,
                    isCritical: false, deadline: deadline, placement: .standalone(lifeAreaID: area.id)
                ),
                at: date
            )
        }

        func item(_ id: UUID) throws -> WorkItem {
            try #require(fresh.fetch(FetchDescriptor<WorkItem>()).first { $0.id == id })
        }

        func trustCount() throws -> Int {
            try fresh.fetchCount(FetchDescriptor<PlanningTrustEvent>())
        }

        func areaUpdatedAt() throws -> Date {
            try #require(fresh.fetch(FetchDescriptor<LifeArea>()).first { $0.id == area.id }).updatedAt
        }
    }

    // MARK: completedAt

    @Test("완료 sets completedAt to the time it was set, 시작 전 clears it, and the same status writes nothing")
    func completedAtIsSetAndCleared() async throws {
        let store = try Store(now: t0)
        let created = try await store.task("과제", at: t0)

        let completed = try await store.owner.setWorkItemStatus(
            id: created.id, expectedUpdatedAt: created.updatedAt, status: .completed, at: at(1)
        )
        var item = try store.item(created.id)
        #expect(item.status == .completed)
        #expect(item.completedAt == at(1))
        #expect(item.updatedAt == at(1))
        #expect(completed.updatedAt == at(1))

        let reopened = try await store.owner.setWorkItemStatus(
            id: created.id, expectedUpdatedAt: completed.updatedAt, status: .notStarted, at: at(2)
        )
        item = try store.item(created.id)
        #expect(item.status == .notStarted)
        #expect(item.completedAt == nil)
        #expect(item.updatedAt == at(2))

        // Completing it again counts from the new time.
        let again = try await store.owner.setWorkItemStatus(
            id: created.id, expectedUpdatedAt: reopened.updatedAt, status: .completed, at: at(3)
        )
        #expect(try store.item(created.id).completedAt == at(3))

        // The same status again is no change: no new time, no new version, no Trust event.
        let trust = try store.trustCount()
        let same = try await store.owner.setWorkItemStatus(
            id: created.id, expectedUpdatedAt: again.updatedAt, status: .completed, at: at(4)
        )
        item = try store.item(created.id)
        #expect(same.updatedAt == at(3))
        #expect(item.completedAt == at(3))
        #expect(item.updatedAt == at(3))
        #expect(try store.trustCount() == trust)
    }

    @Test("제외 clears completedAt, and 완료 from 제외 sets it")
    func excludedAndCompleted() async throws {
        let store = try Store(now: t0)
        let created = try await store.task("과제", at: t0)
        let completed = try await store.owner.setWorkItemStatus(
            id: created.id, expectedUpdatedAt: created.updatedAt, status: .completed, at: at(1)
        )
        let excluded = try await store.owner.setWorkItemStatus(
            id: created.id, expectedUpdatedAt: completed.updatedAt, status: .excluded, at: at(2)
        )
        #expect(try store.item(created.id).status == .excluded)
        #expect(try store.item(created.id).completedAt == nil)

        _ = try await store.owner.setWorkItemStatus(
            id: created.id, expectedUpdatedAt: excluded.updatedAt, status: .completed, at: at(3)
        )
        #expect(try store.item(created.id).completedAt == at(3))
    }

    // MARK: the version

    @Test("a stale version is refused and writes nothing")
    func aStaleVersionWritesNothing() async throws {
        let store = try Store(now: t0)
        let created = try await store.task("과제", at: t0)
        _ = try await store.owner.setWorkItemStatus(
            id: created.id, expectedUpdatedAt: created.updatedAt, status: .inProgress, at: at(1)
        )
        let trust = try store.trustCount()
        let areaVersion = try store.areaUpdatedAt()

        do {
            // The detail was loaded before the change above, so its version is the old one.
            _ = try await store.owner.setWorkItemStatus(
                id: created.id, expectedUpdatedAt: created.updatedAt, status: .completed, at: at(2)
            )
            Issue.record("Expected a stale version")
        } catch let error as DomainValidationError {
            #expect(error == .staleWorkItem(created.id))
        }
        let item = try store.item(created.id)
        #expect(item.status == .inProgress)
        #expect(item.completedAt == nil)
        #expect(item.updatedAt == at(1))
        #expect(try store.areaUpdatedAt() == areaVersion)
        #expect(try store.trustCount() == trust)
    }

    // MARK: the schedule

    /// Every stored value of the blocks, their details, and the records, as one string each.
    private func scheduleFingerprint(_ context: ModelContext) throws -> [String] {
        var values: [String] = []
        for block in try context.fetch(FetchDescriptor<ScheduledBlock>()) {
            values.append([
                "block", block.id.uuidString, block.title, block.kindRaw, block.planStateRaw,
                block.constraintRaw, block.timeSemanticsRaw, block.availabilityRaw,
                block.approvalSourceRaw, "\(block.plannedStart.timeIntervalSinceReferenceDate)",
                "\(block.plannedEnd.timeIntervalSinceReferenceDate)", "\(block.estimatedMinutes ?? -1)",
                "\(block.isUserLocked)", "\(block.blocksPlanning)",
                "\(block.approvedAt?.timeIntervalSinceReferenceDate ?? -1)",
                "\(block.cancelledAt?.timeIntervalSinceReferenceDate ?? -1)",
                "\(block.supersededAt?.timeIntervalSinceReferenceDate ?? -1)",
                block.supersededByBlockID?.uuidString ?? "-",
                "\(block.createdAt.timeIntervalSinceReferenceDate)",
                "\(block.updatedAt.timeIntervalSinceReferenceDate)",
                block.lifeArea?.id.uuidString ?? "-", block.projectWorkBlock?.id.uuidString ?? "-",
            ].joined(separator: "|"))
        }
        for detail in try context.fetch(FetchDescriptor<ProjectWorkBlock>()) {
            values.append([
                "detail", detail.id.uuidString, detail.workItemIDSnapshot?.uuidString ?? "-",
                "\(detail.estimatedMinutesSnapshot)", "\(detail.createdAt.timeIntervalSinceReferenceDate)",
                detail.workItem?.id.uuidString ?? "-", detail.scheduledBlock?.id.uuidString ?? "-",
            ].joined(separator: "|"))
        }
        for record in try context.fetch(FetchDescriptor<ExecutionRecord>()) {
            values.append([
                "record", record.id.uuidString, record.executionStateRaw, record.sourceRaw,
                "\(record.actualDurationSeconds ?? -1)",
                "\(record.finalizedAt?.timeIntervalSinceReferenceDate ?? -1)",
                "\(record.voidedAt?.timeIntervalSinceReferenceDate ?? -1)",
                "\(record.createdAt.timeIntervalSinceReferenceDate)",
                "\(record.updatedAt.timeIntervalSinceReferenceDate)",
                record.scheduledBlock?.id.uuidString ?? "-",
            ].joined(separator: "|"))
        }
        for session in try context.fetch(FetchDescriptor<ExecutionSession>()) {
            values.append("session|\(session.id.uuidString)|\(session.durationSeconds)")
        }
        return values.sorted()
    }

    @Test("a status change moves no block, no detail, and no record, and writes one Trust event")
    func aStatusChangeMovesNoScheduleData() async throws {
        let store = try Store(now: t0)
        // The task and its blocks go into one context, so that no later write of that context can
        // rewrite what the authority wrote.
        let item = WorkItem(title: "과제", standaloneLifeArea: store.area, createdAt: t0)
        store.context.insert(item)

        func block(_ title: String, start: Date, state: ScheduledPlanState) -> ScheduledBlock {
            let value = ScheduledBlock(
                title: title, kind: .projectStepWork, planState: state, constraint: .flexible,
                timeSemantics: .absolute, availability: .busy, approvalSource: .planningProposal,
                plannedStart: start, plannedEnd: start.addingTimeInterval(3_600), estimatedMinutes: 60,
                blocksPlanning: true, approvedAt: t0, cancelledAt: state == .cancelled ? t0 : nil,
                lifeArea: store.area, createdAt: t0
            )
            store.context.insert(value)
            store.context.insert(ProjectWorkBlock(
                projectIDSnapshot: nil, workItemIDSnapshot: item.id, projectTitleSnapshot: nil,
                workItemTitleSnapshot: title, estimatedMinutesSnapshot: 60,
                workItem: item, scheduledBlock: value, createdAt: t0
            ))
            return value
        }
        // One block that is over and done, one still ahead, and one that was cancelled.
        let past = block("지난 시간", start: t0.addingTimeInterval(-7_200), state: .planned)
        let future = block("앞으로의 시간", start: t0.addingTimeInterval(86_400), state: .planned)
        _ = block("취소한 시간", start: t0.addingTimeInterval(2 * 86_400), state: .cancelled)
        store.context.insert(ExecutionRecord(
            executionState: .completed, source: .manualDuration, scheduledBlockIDSnapshot: past.id,
            actualDurationSeconds: 3_600, titleSnapshot: past.title, originKind: .projectStepWork,
            projectStepIDSnapshot: item.id, plannedStartSnapshot: past.plannedStart,
            plannedEndSnapshot: past.plannedEnd, finalizedAt: t0, scheduledBlock: past, createdAt: t0
        ))
        try store.context.save()

        let before = try scheduleFingerprint(store.fresh)
        #expect(before.count == 7)

        var version = item.updatedAt
        var trust = try store.trustCount()
        var areaVersion = try store.areaUpdatedAt()
        for (minute, status) in [(1, WorkItemStatus.completed), (2, .inProgress), (3, .excluded), (4, .notStarted)] {
            let receipt = try await store.owner.setWorkItemStatus(
                id: item.id, expectedUpdatedAt: version, status: status, at: at(minute)
            )
            version = receipt.updatedAt
            #expect(try scheduleFingerprint(store.fresh) == before, "after \(status)")
            // The item and its category are the only things that move, and one Trust event is written.
            #expect(try store.item(item.id).updatedAt == at(minute))
            #expect(try store.areaUpdatedAt() == at(minute))
            #expect(try store.areaUpdatedAt() != areaVersion)
            #expect(try store.trustCount() == trust + 1)
            trust += 1
            areaVersion = at(minute)
        }
        // The block that was still ahead is as it was planned.
        let stored = try #require(store.fresh.fetch(FetchDescriptor<ScheduledBlock>()).first { $0.id == future.id })
        #expect(stored.planState == .planned)
        #expect(stored.updatedAt == future.updatedAt)
    }

    @Test("a status change moves the planning revision, so an open Proposal goes stale")
    func aStatusChangeMovesThePlanningRevision() async throws {
        let store = try Store(now: t0)
        let created = try await store.task("과제", at: t0)
        let service = PlanningSnapshotService(
            sourceReader: store.owner, calendar: ReflectRealityFixture.calendar
        )
        let horizon = DateInterval(start: t0, end: t0.addingTimeInterval(7 * 86_400))
        let before = try await service.makeSnapshot(now: at(5), horizon: horizon, intentEvidence: []).revision
        _ = try await store.owner.setWorkItemStatus(
            id: created.id, expectedUpdatedAt: created.updatedAt, status: .completed, at: at(1)
        )
        let after = try await service.makeSnapshot(now: at(5), horizon: horizon, intentEvidence: []).revision
        #expect(before != after)
    }

    // MARK: the reader

    @Test("the list holds the tasks that are not finished, 보류 among them, and the done ones come as 완료 by when")
    func readerRows() async throws {
        let store = try Store(now: t0)
        let reader = StandaloneWorkItemManagementReader(container: store.persistence.container)
        // A project's step is not a task. It is made before the tasks, so that no write of this
        // context comes after theirs.
        let project = Project(title: "프로젝트", status: .active, lifeArea: store.area, createdAt: t0)
        store.context.insert(project)
        let step = WorkItem(title: "단계", project: project, createdAt: t0)
        store.context.insert(step)
        try store.context.save()

        _ = try await store.task("시작 전", at: t0)
        let b = try await store.task("진행 중", at: t0.addingTimeInterval(1))
        let c = try await store.task("막힘", at: t0.addingTimeInterval(2))
        let d = try await store.task("먼저 끝낸 일", at: t0.addingTimeInterval(3))
        let e = try await store.task("나중에 끝낸 일", at: t0.addingTimeInterval(4))
        let f = try await store.task("먼저 뺀 일", at: t0.addingTimeInterval(5))
        let g = try await store.task("나중에 뺀 일", at: t0.addingTimeInterval(6))
        _ = try await store.owner.setWorkItemStatus(id: b.id, expectedUpdatedAt: b.updatedAt, status: .inProgress, at: at(10))
        _ = try await store.owner.setWorkItemStatus(id: c.id, expectedUpdatedAt: c.updatedAt, status: .blocked, at: at(10))
        _ = try await store.owner.setWorkItemStatus(id: d.id, expectedUpdatedAt: d.updatedAt, status: .completed, at: at(11))
        _ = try await store.owner.setWorkItemStatus(id: e.id, expectedUpdatedAt: e.updatedAt, status: .completed, at: at(13))
        _ = try await store.owner.setWorkItemStatus(id: f.id, expectedUpdatedAt: f.updatedAt, status: .excluded, at: at(12))
        _ = try await store.owner.setWorkItemStatus(id: g.id, expectedUpdatedAt: g.updatedAt, status: .excluded, at: at(14))

        // 막힘 and 제외 both read 보류: they stay in the list of the tasks that are not finished, in
        // the order they were made, and only 완료 is in the done ones (2026-11-22).
        #expect(try reader.rows().map(\.title) == ["시작 전", "진행 중", "막힘", "먼저 뺀 일", "나중에 뺀 일"])
        #expect(try reader.rows().map(\.status) == [.notStarted, .inProgress, .blocked, .excluded, .excluded])
        #expect(try reader.doneRows().map(\.title) == ["나중에 끝낸 일", "먼저 끝낸 일"])
        #expect(try reader.doneRows().map(\.status) == [.completed, .completed])
        #expect(try reader.rows().allSatisfy { $0.lifeAreaName == "창작" })
        #expect(try reader.rows().contains { $0.id == step.id } == false)
        #expect(try reader.doneRows().contains { $0.id == step.id } == false)
    }

    @Test("a task opens in every status, with the version and the completion time, and a project's 할 일 opens with its project")
    func readerDetail() async throws {
        let store = try Store(now: t0)
        let reader = StandaloneWorkItemManagementReader(container: store.persistence.container)
        let project = Project(title: "프로젝트", status: .active, lifeArea: store.area, createdAt: t0)
        store.context.insert(project)
        let step = WorkItem(title: "단계", project: project, createdAt: t0)
        store.context.insert(step)
        try store.context.save()
        let created = try await store.task("과제", at: t0)
        var version = created.updatedAt

        for (minute, status) in [
            (1, WorkItemStatus.inProgress), (2, .blocked), (3, .completed), (4, .excluded), (5, .notStarted),
        ] {
            let receipt = try await store.owner.setWorkItemStatus(
                id: created.id, expectedUpdatedAt: version, status: status, at: at(minute)
            )
            version = receipt.updatedAt
            let detail = try #require(try reader.detail(for: created.id, now: at(10)), "\(status)")
            #expect(detail.status == status)
            #expect(detail.title == "과제")
            #expect(detail.lifeAreaName == "창작")
            #expect(detail.updatedAt == at(minute))
            #expect(detail.completedAt == (status == .completed ? at(minute) : nil))
        }

        // A project's 할 일 opens the same detail (2026-11-22), with its project.
        let stepDetail = try #require(try reader.detail(for: step.id, now: at(10)))
        #expect(stepDetail.title == "단계")
        #expect(stepDetail.projectID == project.id && stepDetail.projectTitle == "프로젝트")
        #expect(try reader.rows().contains { $0.id == step.id } == false)
        #expect(try reader.detail(for: UUID(), now: at(10)) == nil)
    }

    @Test("the future blocks of a finished task stay listed on its detail")
    func detailKeepsTheFutureBlocks() async throws {
        let store = try Store(now: t0)
        let reader = StandaloneWorkItemManagementReader(container: store.persistence.container)
        let item = WorkItem(title: "과제", standaloneLifeArea: store.area, createdAt: t0)
        store.context.insert(item)
        let start = t0.addingTimeInterval(86_400)
        let block = ScheduledBlock(
            title: "과제", kind: .projectStepWork, planState: .planned, constraint: .flexible,
            timeSemantics: .absolute, availability: .busy, approvalSource: .planningProposal,
            plannedStart: start, plannedEnd: start.addingTimeInterval(3_600), estimatedMinutes: 60,
            blocksPlanning: true, approvedAt: t0, lifeArea: store.area, createdAt: t0
        )
        store.context.insert(block)
        store.context.insert(ProjectWorkBlock(
            projectIDSnapshot: nil, workItemIDSnapshot: item.id, projectTitleSnapshot: nil,
            workItemTitleSnapshot: "과제", estimatedMinutesSnapshot: 60,
            workItem: item, scheduledBlock: block, createdAt: t0
        ))
        try store.context.save()

        _ = try await store.owner.setWorkItemStatus(
            id: item.id, expectedUpdatedAt: item.updatedAt, status: .completed, at: at(1)
        )
        let detail = try #require(try reader.detail(for: item.id, now: at(2)))
        #expect(detail.status == .completed)
        #expect(detail.futureBlocks.map(\.id) == [block.id])
    }

    // MARK: 시간 잡기

    @Test("time can be found only for a task that is 시작 전 or 진행 중")
    func findingTimeIsForOpenStatuses() {
        let expected: [WorkItemStatus: Bool] = [
            .notStarted: true, .inProgress: true, .blocked: false, .completed: false, .excluded: false,
        ]
        for status in WorkItemStatus.allCases {
            #expect(status.isRemaining == expected[status], "\(status)")
        }
    }
}
