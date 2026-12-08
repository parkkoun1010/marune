import Foundation
import SwiftData
import Testing
@testable import Marune

/// A task on hold, stored 막힘 or 제외, is read alike by every reader (2026-11-22): planning places
/// nothing for it, an explicit 시간 잡기 is refused in words that say 보류, an intent cannot name it, and
/// no count or check reads it as a task that is still to be done. `WorkItemStage` is the one rule.
@MainActor
@Suite("A task on hold is read alike by every reader")
struct WorkItemOnHoldReadersTests {
    private let t0 = Date(timeIntervalSince1970: 1_788_500_000)

    // MARK: An explicit 시간 잡기

    @Test(
        "An explicit 시간 잡기 on a task on hold is refused with its own error and writes no block",
        arguments: [WorkItemStatus.blocked, .excluded]
    )
    func anExplicitRequestIsRefused(status: WorkItemStatus) async throws {
        for projectLinked in [false, true] {
            let now = Date()
            let fixture = try WorkItemRequestTestFixture(
                now: now,
                projectLinked: projectLinked,
                estimatedMinutes: 45,
                status: status
            )
            let period = fixture.period(
                start: now.addingTimeInterval(3_600),
                end: now.addingTimeInterval(8 * 3_600)
            )
            await #expect(throws: PlanningError.workItemOnHold, "\(status) linked \(projectLinked)") {
                _ = try await fixture.outcome(durationMinutes: 60, period: period)
            }
            #expect(try fixture.context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
        }
    }

    @Test("A task that is still to be done is not refused for its status")
    func aTaskStillToBeDoneIsNotRefused() async throws {
        for status in [WorkItemStatus.notStarted, .inProgress] {
            let now = Date()
            let fixture = try WorkItemRequestTestFixture(now: now, estimatedMinutes: 45, status: status)
            let period = fixture.period(
                start: now.addingTimeInterval(3_600),
                end: now.addingTimeInterval(8 * 3_600)
            )
            _ = try await fixture.outcome(durationMinutes: 60, period: period)
        }
    }

    // MARK: A confirmed intent

    @Test("An intent can name a task only while it is still to be done, for all five stored statuses")
    func intentsFollowTheRule() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let owner = persistence.planningOwner
        for status in WorkItemStatus.allCases {
            let item = WorkItem(
                title: "할 일 \(status.rawValue)", status: status,
                completedAt: status == .completed ? t0 : nil,
                standaloneLifeArea: area, createdAt: t0
            )
            context.insert(item)
            try context.save()
            let source = CommitmentSource.workItem(workItemID: item.id)
            let intent = try ConfirmedCommitmentIntent(
                commitmentSource: source,
                policy: CommitmentPolicy(
                    strength: .intended,
                    role: .maintain,
                    horizon: .until(t0.addingTimeInterval(7 * 86_400)),
                    allocationTarget: .desired(.duration(try PlanningDuration(minutes: 60)))
                ),
                intentSource: .explicitPersistent,
                scope: .persistent
            )
            let batch = try ConfirmedIntentMutationBatch(mutations: [.upsert(try ValidatedConfirmedIntent(
                intent: intent, confirmationOrigin: .structuredUI, confirmedAt: t0
            ))])
            if status.isRemaining {
                let result = try await owner.apply(batch: batch)
                #expect(result.inserted == 1, "\(status)")
            } else {
                await #expect(throws: ConfirmedIntentStoreError.sourceUnavailable(source), "\(status)") {
                    _ = try await owner.apply(batch: batch)
                }
            }
        }
    }

    // MARK: Archiving a 카테고리 or a 세부 카테고리

    @Test("A task on hold does not keep a 카테고리 from being archived, and one still to be done does")
    func archivingAnArea() throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let service = LifeStructureService(context: context)
        let area = try service.createLifeArea(name: "창작", at: t0)
        for (title, status) in [("막힌 일", WorkItemStatus.blocked), ("뺀 일", .excluded)] {
            context.insert(WorkItem(title: title, status: status, standaloneLifeArea: area, createdAt: t0))
        }
        let open = WorkItem(title: "할 일", standaloneLifeArea: area, createdAt: t0)
        context.insert(open)
        try context.save()

        #expect(throws: DomainValidationError.lifeAreaArchiveBlocked(
            activeCategories: 0, activeProjects: 0, activeRoutines: 0, activeStandaloneWorkItems: 1
        )) {
            try service.archiveLifeArea(area, at: t0)
        }

        open.status = .inProgress
        try context.save()
        #expect(throws: DomainValidationError.lifeAreaArchiveBlocked(
            activeCategories: 0, activeProjects: 0, activeRoutines: 0, activeStandaloneWorkItems: 1
        )) {
            try service.archiveLifeArea(area, at: t0)
        }

        open.status = .completed
        open.completedAt = t0
        try context.save()
        try service.archiveLifeArea(area, at: t0)
        #expect(area.archivedAt == t0)
    }

    @Test("A task on hold does not keep a 세부 카테고리 from being archived, and one still to be done does")
    func archivingASubcategory() throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let service = LifeStructureService(context: context)
        let area = try service.createLifeArea(name: "창작", at: t0)
        let category = try service.createActivityCategory(name: "작곡", lifeArea: area, at: t0)
        for (title, status) in [("막힌 일", WorkItemStatus.blocked), ("뺀 일", .excluded)] {
            context.insert(WorkItem(
                title: title, status: status, standaloneLifeArea: area,
                standaloneActivityCategory: category, createdAt: t0
            ))
        }
        let open = WorkItem(
            title: "할 일", standaloneLifeArea: area, standaloneActivityCategory: category, createdAt: t0
        )
        context.insert(open)
        try context.save()

        #expect(throws: DomainValidationError.activityCategoryInUse(
            activeProjects: 0, activeTasks: 1, activeRoutines: 0
        )) {
            try service.archiveActivityCategory(category, at: t0)
        }

        open.status = .completed
        open.completedAt = t0
        try context.save()
        try service.archiveActivityCategory(category, at: t0)
        #expect(category.archivedAt == t0)
    }

    // MARK: 관리 › 카테고리

    @Test("A project's 할 일 on hold are left out of the count its row in 관리 › 카테고리 says")
    func theCountOfAProjectsTasks() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let owner = persistence.planningOwner
        let service = LifeStructureService(context: context)
        let area = try service.createLifeArea(name: "창작", at: t0)
        let project = try await owner.createProject(
            values: ProjectWriteValues(
                title: "앨범", notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
                status: .active, paceState: .frontline, lifeAreaID: area.id, activityCategoryID: nil
            ),
            at: t0
        )
        for status in WorkItemStatus.allCases {
            _ = try await owner.createWorkItem(
                values: WorkItemWriteValues(
                    title: status.rawValue, notes: nil, status: status, estimatedMinutes: nil,
                    isCritical: false, deadline: .none, placement: .project(projectID: project.id)
                ),
                at: t0
            )
        }
        let sources = try service.fetchCategoryItemSources()
        // 시작 전, 진행 중, and 완료 are counted. 막힘 and 제외 both read 보류, so neither is.
        #expect(sources.projects.first { $0.id == project.id }?.stepCount == 3)
    }
}
