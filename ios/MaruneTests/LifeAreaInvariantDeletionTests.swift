import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("LifeArea reassignment and deletion authority")
struct LifeAreaInvariantDeletionTests {
    private let now = Date(timeIntervalSinceReferenceDate: 810_300_000)

    @Test("Deletion impact shows every move and detach before confirmation")
    func impactIsComplete() async throws {
        let fixture = try makeFixture()

        let impact = try await fixture.owner.lifeAreaDeletionImpact(
            lifeAreaID: fixture.source.id
        )

        #expect(impact.projectsToMove.map(\.id) == [fixture.project.id])
        #expect(impact.routinesToMove.map(\.id) == [fixture.routine.id])
        #expect(impact.standaloneWorkItemsToMove.map(\.id) == [fixture.workItem.id])
        #expect(impact.categoriesToDetach.map(\.id) == [fixture.category.id])
        #expect(impact.categoriesToDetach.first?.detachedRoutineIDs == [fixture.routine.id])
        #expect(impact.scheduledBlockIDsToDetach == [fixture.block.id])
        #expect(impact.sourceIntentCount == 1)
        #expect(impact.targetAreas.map(\.id) == [fixture.target.id])
        #expect(impact.hasAnyDependency)
    }

    @Test("Reviewed reassignment, category detach, intent clear, and delete are one transaction")
    func reassignAndDeleteIsAtomic() async throws {
        let fixture = try makeFixture()
        let snapshotService = PlanningSnapshotService(
            sourceReader: fixture.owner,
            calendar: Phase6BTestSupport.calendar()
        )
        let horizon = DateInterval(
            start: now,
            end: now.addingTimeInterval(7 * 86_400)
        )
        let beforeRevision = try await snapshotService.makeSnapshot(
            now: now,
            horizon: horizon
        ).revision
        let impact = try await fixture.owner.lifeAreaDeletionImpact(
            lifeAreaID: fixture.source.id
        )

        let receipt = try await fixture.owner.reassignDependentsAndDeleteLifeArea(
            sourceLifeAreaID: fixture.source.id,
            targetLifeAreaID: fixture.target.id,
            expectedImpactFingerprint: impact.fingerprint,
            at: now
        )

        #expect(receipt.movedProjectCount == 1)
        #expect(receipt.movedRoutineCount == 1)
        #expect(receipt.movedStandaloneWorkItemCount == 1)
        #expect(receipt.detachedCategoryCount == 1)
        #expect(receipt.detachedRoutineCategoryCount == 1)
        #expect(receipt.detachedScheduledBlockCount == 1)
        #expect(receipt.clearedIntentCount == 1)

        let fresh = ModelContext(fixture.context.container)
        #expect(try fresh.fetch(FetchDescriptor<LifeArea>()).contains { $0.id == fixture.source.id } == false)
        #expect(try #require(fresh.fetch(FetchDescriptor<Project>()).first).lifeArea?.id == fixture.target.id)
        let routine = try #require(fresh.fetch(FetchDescriptor<Routine>()).first)
        #expect(routine.lifeArea?.id == fixture.target.id)
        #expect(routine.activityCategory == nil)
        let workItem = try #require(fresh.fetch(FetchDescriptor<WorkItem>()).first)
        #expect(workItem.project == nil)
        #expect(workItem.standaloneLifeArea?.id == fixture.target.id)
        #expect(try WorkItemDomainValidator.validate(workItem) == .standalone)
        #expect(try #require(fresh.fetch(FetchDescriptor<ActivityCategory>()).first).lifeArea == nil)
        let block = try #require(fresh.fetch(FetchDescriptor<ScheduledBlock>()).first)
        #expect(block.lifeArea == nil)
        #expect(block.activityCategory?.id == fixture.category.id)
        #expect(try fresh.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 0)
        #expect(try fresh.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == 2)
        let afterRevision = try await snapshotService.makeSnapshot(
            now: now,
            horizon: horizon
        ).revision
        #expect(afterRevision != beforeRevision)

        let trustPage = try await fixture.owner.fetchPlanningTrustEvents(limit: 10)
        let sourcePayloads: [PlanningTrustPlanningSourcePayload] = trustPage.events.compactMap { event in
            guard case .valid(.planningSource(let payload)) = event.decoded else { return nil }
            return payload
        }
        let sourcePayload = try #require(sourcePayloads.first)
        let workItemMutation = try #require(sourcePayload.mutations.first {
            $0.source == PlanningTrustSourceIdentity(kind: .workItem, id: fixture.workItem.id)
        })
        #expect(workItemMutation.deltas.map(\.field) == [
            PlanningTrustPlanningSourceField.workItemStandaloneLifeArea,
        ])
    }

    @Test("Stale review and injected failure leave the graph and Trust ledger unchanged")
    func staleAndFailureRollback() async throws {
        let staleFixture = try makeFixture()
        await #expect(throws: LifeAreaDeletionError.staleImpact) {
            _ = try await staleFixture.owner.reassignDependentsAndDeleteLifeArea(
                sourceLifeAreaID: staleFixture.source.id,
                targetLifeAreaID: staleFixture.target.id,
                expectedImpactFingerprint: "stale",
                at: now
            )
        }
        try assertUnchanged(staleFixture)

        let failingFixture = try makeFixture(useFailingOwner: true)
        let impact = try await failingFixture.owner.lifeAreaDeletionImpact(
            lifeAreaID: failingFixture.source.id
        )
        await #expect(throws: LifeAreaDeletionError.atomicWriteFailed) {
            _ = try await failingFixture.owner.reassignDependentsAndDeleteLifeArea(
                sourceLifeAreaID: failingFixture.source.id,
                targetLifeAreaID: failingFixture.target.id,
                expectedImpactFingerprint: impact.fingerprint,
                at: now
            )
        }
        try assertUnchanged(failingFixture)
    }

    @Test("Ordinary delete cannot silently nullify linked Area relationships")
    func ordinaryDeleteIsBlocked() throws {
        let fixture = try makeFixture()
        let service = LifeStructureService(context: fixture.context)

        #expect(throws: DomainValidationError.lifeAreaDeletionRequiresResolution) {
            try service.permanentlyDeleteLifeArea(fixture.source)
        }
        #expect(try fixture.context.fetchCount(FetchDescriptor<LifeArea>()) == 2)
    }

    @Test("Area without Project or Routine deletes directly while other links clear atomically")
    func directDeleteCleansNonChildDependencies() async throws {
        let fixture = try makeFixture()
        fixture.context.delete(fixture.project)
        fixture.context.delete(fixture.routine)
        fixture.context.delete(fixture.workItem)
        try fixture.context.save()
        let impact = try await fixture.owner.lifeAreaDeletionImpact(
            lifeAreaID: fixture.source.id
        )
        #expect(!impact.hasMovableDependents)
        #expect(impact.hasAnyDependency)

        let receipt = try await fixture.owner.deleteLifeAreaIfUnreferenced(
            lifeAreaID: fixture.source.id,
            expectedImpactFingerprint: impact.fingerprint,
            at: now
        )

        #expect(receipt.detachedCategoryCount == 1)
        #expect(receipt.detachedScheduledBlockCount == 1)
        #expect(receipt.clearedIntentCount == 1)
        let fresh = ModelContext(fixture.context.container)
        #expect(try fresh.fetch(FetchDescriptor<LifeArea>()).contains { $0.id == fixture.source.id } == false)
        #expect(try #require(fresh.fetch(FetchDescriptor<ActivityCategory>()).first).lifeArea == nil)
        #expect(try #require(fresh.fetch(FetchDescriptor<ScheduledBlock>()).first).lifeArea == nil)
        #expect(try fresh.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 0)
        #expect(try fresh.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == 1)
    }

    private func makeFixture(useFailingOwner: Bool = false) throws -> DeletionFixture {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let source = LifeArea(
            name: "보관 영역", sortOrder: 1, createdAt: now.addingTimeInterval(-100),
            archivedAt: now.addingTimeInterval(-10)
        )
        let target = LifeArea(
            name: "이동 대상", sortOrder: 0, createdAt: now.addingTimeInterval(-100)
        )
        let category = ActivityCategory(
            name: "해제될 분류", lifeArea: source,
            createdAt: now.addingTimeInterval(-90)
        )
        let project = Project(
            title: "옮길 프로젝트", status: .active, paceState: .frontline,
            lifeArea: source, createdAt: now.addingTimeInterval(-80)
        )
        let routine = Routine(
            title: "옮길 루틴", paceState: .maintenance,
            normalMinutes: nil, reducedMinutes: nil, minimumMinutes: nil,
            targetOccurrencesPerWeek: 3, lifeArea: source,
            activityCategory: category, createdAt: now.addingTimeInterval(-70)
        )
        let workItem = WorkItem(
            title: "옮길 할 일",
            estimatedMinutes: 30,
            standaloneLifeArea: source,
            createdAt: now.addingTimeInterval(-65)
        )
        let block = ScheduledBlock(
            title: "연결 블록", kind: .routineOccurrence, planState: .planned,
            constraint: .hard, plannedStart: now.addingTimeInterval(3_600),
            plannedEnd: now.addingTimeInterval(5_400), lifeArea: source,
            activityCategory: category, createdAt: now.addingTimeInterval(-60)
        )
        let intent = ConfirmedPlanningIntent(
            sourceKindRaw: ConfirmedPlanningIntentSourceKind.lifeArea.rawValue,
            sourceStableID: source.id,
            scopeRaw: ConfirmedPlanningIntentScopeKind.persistent.rawValue,
            strengthRaw: CommitmentStrength.intended.rawValue,
            roleRaw: CommitmentRole.focus.rawValue,
            targetModeRaw: ConfirmedPlanningIntentTargetMode.none.rawValue,
            targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue,
            confirmationOriginRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue,
            confirmedAt: now.addingTimeInterval(-50),
            createdAt: now.addingTimeInterval(-50)
        )
        context.insert(source)
        context.insert(target)
        context.insert(category)
        context.insert(project)
        context.insert(routine)
        context.insert(workItem)
        context.insert(block)
        context.insert(intent)
        try context.save()
        let owner = useFailingOwner
            ? ScheduleStoreActor(
                modelContainer: persistence.container,
                beforeSave: { throw InjectedDeletionFailure() }
            )
            : persistence.planningOwner
        return DeletionFixture(
            context: context, owner: owner, source: source, target: target,
            category: category, project: project, routine: routine,
            workItem: workItem, block: block
        )
    }

    private func assertUnchanged(_ fixture: DeletionFixture) throws {
        let fresh = ModelContext(fixture.context.container)
        #expect(try fresh.fetch(FetchDescriptor<LifeArea>()).contains { $0.id == fixture.source.id })
        #expect(try #require(fresh.fetch(FetchDescriptor<Project>()).first).lifeArea?.id == fixture.source.id)
        let routine = try #require(fresh.fetch(FetchDescriptor<Routine>()).first)
        #expect(routine.lifeArea?.id == fixture.source.id)
        #expect(routine.activityCategory?.id == fixture.category.id)
        let workItem = try #require(fresh.fetch(FetchDescriptor<WorkItem>()).first)
        #expect(workItem.standaloneLifeArea?.id == fixture.source.id)
        #expect(workItem.project == nil)
        #expect(try #require(fresh.fetch(FetchDescriptor<ActivityCategory>()).first).lifeArea?.id == fixture.source.id)
        #expect(try #require(fresh.fetch(FetchDescriptor<ScheduledBlock>()).first).lifeArea?.id == fixture.source.id)
        #expect(try fresh.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 1)
        #expect(try fresh.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == 0)
    }
}

private struct DeletionFixture {
    let context: ModelContext
    let owner: ScheduleStoreActor
    let source: LifeArea
    let target: LifeArea
    let category: ActivityCategory
    let project: Project
    let routine: Routine
    let workItem: WorkItem
    let block: ScheduledBlock
}

private struct InjectedDeletionFailure: Error {}
