import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("LifeArea invariant mutation authority")
struct LifeAreaInvariantMutationTests {
    private let now = Date(timeIntervalSinceReferenceDate: 810_200_000)

    @Test("Resolution snapshot separates active and archived unresolved items")
    func resolutionSnapshotSeparatesArchiveState() async throws {
        let fixture = try makeFixture()

        let snapshot = try await fixture.owner.lifeAreaResolutionSnapshot()

        #expect(snapshot.activeAreas.map(\.id) == [fixture.target.id])
        #expect(snapshot.activeUnresolved.map(\.sourceID) == [fixture.activeProject.id])
        #expect(snapshot.archivedUnresolved.map(\.sourceID) == [fixture.archivedRoutine.id])
        #expect(snapshot.activeUnresolved.first?.kind == .project)
        #expect(snapshot.archivedUnresolved.first?.kind == .routine)
    }

    @Test("A complete explicit batch assigns exact Areas and preserves all other fields")
    func completeBatchSucceeds() async throws {
        let fixture = try makeFixture()
        let snapshot = try await fixture.owner.lifeAreaResolutionSnapshot()
        let projectBefore = ProjectInvariantSnapshot(fixture.activeProject)
        let routineBefore = RoutineInvariantSnapshot(fixture.archivedRoutine)

        let receipt = try await fixture.owner.resolveLifeAreaAssignments(
            LifeAreaAssignmentBatch(
                expectedSnapshotFingerprint: snapshot.fingerprint,
                assignments: snapshot.allUnresolved.map {
                    LifeAreaAssignment(
                        sourceKind: $0.kind,
                        sourceID: $0.sourceID,
                        lifeAreaID: fixture.target.id
                    )
                }
            ),
            at: now
        )

        #expect(receipt.assignedProjectCount == 1)
        #expect(receipt.assignedRoutineCount == 1)
        #expect(receipt.status.readiness.readyForUnifiedWorkItemV6)
        let fresh = ModelContext(fixture.context.container)
        let project = try #require(
            try fresh.fetch(FetchDescriptor<Project>()).first { $0.id == projectBefore.id }
        )
        let routine = try #require(
            try fresh.fetch(FetchDescriptor<Routine>()).first { $0.id == routineBefore.id }
        )
        #expect(project.id == projectBefore.id)
        #expect(project.title == projectBefore.title)
        #expect(project.notes == projectBefore.notes)
        #expect(project.lifeArea?.id == fixture.target.id)
        #expect(project.updatedAt == now)
        #expect(routine.id == routineBefore.id)
        #expect(routine.title == routineBefore.title)
        #expect(routine.notes == routineBefore.notes)
        #expect(routine.archivedAt == routineBefore.archivedAt)
        #expect(routine.lifeArea?.id == fixture.target.id)
        #expect(routine.updatedAt == now)

        let events = try fresh.fetch(FetchDescriptor<PlanningTrustEvent>())
        #expect(events.count == 1)
        #expect(
            events[0].eventKindRaw
                == PlanningTrustEventKind.planningSourceMutationApplied.rawValue
        )
    }

    @Test("Incomplete, duplicate, stale, and archived-target batches fail without writes")
    func invalidBatchesFailClosed() async throws {
        let fixture = try makeFixture()
        let snapshot = try await fixture.owner.lifeAreaResolutionSnapshot()
        let projectUpdatedAt = fixture.activeProject.updatedAt
        let routineUpdatedAt = fixture.archivedRoutine.updatedAt

        await expectMutationError(.incompleteBatch) {
            _ = try await fixture.owner.resolveLifeAreaAssignments(
                LifeAreaAssignmentBatch(
                    expectedSnapshotFingerprint: snapshot.fingerprint,
                    assignments: [LifeAreaAssignment(
                        sourceKind: .project,
                        sourceID: fixture.activeProject.id,
                        lifeAreaID: fixture.target.id
                    )]
                ),
                at: now
            )
        }
        let duplicate = LifeAreaAssignment(
            sourceKind: .project,
            sourceID: fixture.activeProject.id,
            lifeAreaID: fixture.target.id
        )
        await expectMutationError(.duplicateSource) {
            _ = try await fixture.owner.resolveLifeAreaAssignments(
                LifeAreaAssignmentBatch(
                    expectedSnapshotFingerprint: snapshot.fingerprint,
                    assignments: [duplicate, duplicate]
                ),
                at: now
            )
        }
        await expectMutationError(.targetUnavailable(fixture.archivedTarget.id)) {
            _ = try await fixture.owner.resolveLifeAreaAssignments(
                LifeAreaAssignmentBatch(
                    expectedSnapshotFingerprint: snapshot.fingerprint,
                    assignments: snapshot.allUnresolved.map {
                        LifeAreaAssignment(
                            sourceKind: $0.kind,
                            sourceID: $0.sourceID,
                            lifeAreaID: fixture.archivedTarget.id
                        )
                    }
                ),
                at: now
            )
        }
        await expectMutationError(.staleSnapshot) {
            _ = try await fixture.owner.resolveLifeAreaAssignments(
                LifeAreaAssignmentBatch(
                    expectedSnapshotFingerprint: "stale",
                    assignments: snapshot.allUnresolved.map {
                        LifeAreaAssignment(
                            sourceKind: $0.kind,
                            sourceID: $0.sourceID,
                            lifeAreaID: fixture.target.id
                        )
                    }
                ),
                at: now
            )
        }

        #expect(fixture.activeProject.lifeArea == nil)
        #expect(fixture.archivedRoutine.lifeArea == nil)
        #expect(fixture.activeProject.updatedAt == projectUpdatedAt)
        #expect(fixture.archivedRoutine.updatedAt == routineUpdatedAt)
        #expect(try fixture.context.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == 0)
    }

    @Test("Injected persistence failure rolls back every assignment and Trust event")
    func injectedFailureRollsBack() async throws {
        let fixture = try makeFixture(useFailingOwner: true)
        let snapshot = try await fixture.owner.lifeAreaResolutionSnapshot()

        await #expect(throws: LifeAreaInvariantMutationError.atomicWriteFailed) {
            _ = try await fixture.owner.resolveLifeAreaAssignments(
                LifeAreaAssignmentBatch(
                    expectedSnapshotFingerprint: snapshot.fingerprint,
                    assignments: snapshot.allUnresolved.map {
                        LifeAreaAssignment(
                            sourceKind: $0.kind,
                            sourceID: $0.sourceID,
                            lifeAreaID: fixture.target.id
                        )
                    }
                ),
                at: now
            )
        }

        let fresh = ModelContext(fixture.context.container)
        #expect(try fresh.fetch(FetchDescriptor<Project>()).first?.lifeArea == nil)
        #expect(try fresh.fetch(FetchDescriptor<Routine>()).first?.lifeArea == nil)
        #expect(try fresh.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == 0)
    }

    @Test("Explicit Area creation trims input and an empty resolution is a write-zero no-op")
    func explicitAreaCreationAndNoOp() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext

        let created = try await persistence.planningOwner.createLifeAreaForAssignment(
            name: "  연구  ",
            symbolName: "  flask  ",
            at: now
        )
        #expect(created.name == "연구")
        #expect(created.symbolName == "flask")

        let snapshot = try await persistence.planningOwner.lifeAreaResolutionSnapshot()
        let receipt = try await persistence.planningOwner.resolveLifeAreaAssignments(
            LifeAreaAssignmentBatch(
                expectedSnapshotFingerprint: snapshot.fingerprint,
                assignments: []
            ),
            at: now.addingTimeInterval(1)
        )

        #expect(receipt.assignedProjectCount == 0)
        #expect(receipt.assignedRoutineCount == 0)
        #expect(receipt.status.readiness.readyForUnifiedWorkItemV6)
        #expect(try context.fetchCount(FetchDescriptor<LifeArea>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == 0)
    }

    private func makeFixture(useFailingOwner: Bool = false) throws -> Fixture {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let target = LifeArea(name: "대상", sortOrder: 0, createdAt: now)
        let archivedTarget = LifeArea(
            name: "보관 대상", sortOrder: 1, createdAt: now, archivedAt: now
        )
        let activeProject = Project(
            title: "목표", notes: "project-note", status: .active,
            paceState: .frontline, lifeArea: nil, createdAt: now.addingTimeInterval(-10)
        )
        let archivedRoutine = Routine(
            title: "루틴", notes: "routine-note", paceState: .maintenance,
            normalMinutes: nil, reducedMinutes: nil, minimumMinutes: nil,
            targetOccurrencesPerWeek: 3, lifeArea: nil,
            createdAt: now.addingTimeInterval(-10), archivedAt: now.addingTimeInterval(-5)
        )
        context.insert(target)
        context.insert(archivedTarget)
        context.insert(activeProject)
        context.insert(archivedRoutine)
        try context.save()
        let owner = useFailingOwner
            ? ScheduleStoreActor(
                modelContainer: persistence.container,
                beforeSave: { throw InjectedLifeAreaMutationFailure() }
            )
            : persistence.planningOwner
        return Fixture(
            context: context,
            owner: owner,
            target: target,
            archivedTarget: archivedTarget,
            activeProject: activeProject,
            archivedRoutine: archivedRoutine
        )
    }

    private func expectMutationError(
        _ expected: LifeAreaInvariantMutationError,
        operation: () async throws -> Void
    ) async {
        do {
            try await operation()
            Issue.record("Expected mutation error \(expected).")
        } catch let error as LifeAreaInvariantMutationError {
            #expect(error == expected)
        } catch {
            Issue.record("Expected mutation error \(expected), received \(error).")
        }
    }
}

private struct Fixture {
    let context: ModelContext
    let owner: ScheduleStoreActor
    let target: LifeArea
    let archivedTarget: LifeArea
    let activeProject: Project
    let archivedRoutine: Routine
}

private struct ProjectInvariantSnapshot {
    let id: UUID
    let title: String
    let notes: String?

    init(_ value: Project) {
        id = value.id
        title = value.title
        notes = value.notes
    }
}

private struct RoutineInvariantSnapshot {
    let id: UUID
    let title: String
    let notes: String?
    let archivedAt: Date?

    init(_ value: Routine) {
        id = value.id
        title = value.title
        notes = value.notes
        archivedAt = value.archivedAt
    }
}

private struct InjectedLifeAreaMutationFailure: Error {}
