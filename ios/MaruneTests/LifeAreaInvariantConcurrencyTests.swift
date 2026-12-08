import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("LifeArea invariant actor serialization")
struct LifeAreaInvariantConcurrencyTests {
    private let now = Date(timeIntervalSinceReferenceDate: 810_500_000)

    @Test("Two confirmations from one snapshot commit exactly once")
    func duplicateConfirmationSerializes() async throws {
        let fixture = try makeFixture()
        let snapshot = try await fixture.owner.lifeAreaResolutionSnapshot()
        let batch = LifeAreaAssignmentBatch(
            expectedSnapshotFingerprint: snapshot.fingerprint,
            assignments: [LifeAreaAssignment(
                sourceKind: .project,
                sourceID: fixture.projectID,
                lifeAreaID: fixture.areaID
            )]
        )

        async let first = capture {
            try await fixture.owner.resolveLifeAreaAssignments(batch, at: now)
        }
        async let second = capture {
            try await fixture.owner.resolveLifeAreaAssignments(batch, at: now)
        }
        let outcomes = await [first, second]

        #expect(outcomes.count { if case .success = $0 { true } else { false } } == 1)
        #expect(outcomes.count { if case .failure = $0 { true } else { false } } == 1)
        let fresh = ModelContext(fixture.container)
        #expect(try #require(fresh.fetch(FetchDescriptor<Project>()).first).lifeArea?.id == fixture.areaID)
        #expect(try fresh.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == 1)
    }

    @Test("Backup capture concurrent with resolution sees only a complete before or after state")
    func captureDoesNotObserveMixedAssignment() async throws {
        let fixture = try makeFixture()
        let snapshot = try await fixture.owner.lifeAreaResolutionSnapshot()
        let batch = LifeAreaAssignmentBatch(
            expectedSnapshotFingerprint: snapshot.fingerprint,
            assignments: [LifeAreaAssignment(
                sourceKind: .project,
                sourceID: fixture.projectID,
                lifeAreaID: fixture.areaID
            )]
        )

        async let captured = fixture.owner.captureOperationalReality(at: now)
        async let resolved = fixture.owner.resolveLifeAreaAssignments(batch, at: now)
        let (candidate, _) = try await (captured, resolved)
        let observed = LifeAreaInvariantEvaluator.evaluate(candidate)

        #expect(observed.unresolvedProjectIDs == [fixture.projectID]
                || observed.readiness.readyForUnifiedWorkItemV6)
        #expect(observed.brokenReferences.isEmpty)
        #expect(try await fixture.owner.lifeAreaInvariantStatus(at: now)
            .readiness.readyForUnifiedWorkItemV6)
    }

    private func makeFixture() throws -> ConcurrencyFixture {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = LifeArea(name: "명시 영역", createdAt: now)
        let project = Project(
            title: "Legacy", status: .active, paceState: .frontline,
            lifeArea: nil, createdAt: now
        )
        context.insert(area)
        context.insert(project)
        try context.save()
        return ConcurrencyFixture(
            container: persistence.container,
            owner: persistence.planningOwner,
            areaID: area.id,
            projectID: project.id
        )
    }

    private func capture<T: Sendable>(
        _ operation: @Sendable () async throws -> T
    ) async -> Result<T, Error> {
        do { return .success(try await operation()) }
        catch { return .failure(error) }
    }
}

private struct ConcurrencyFixture {
    let container: ModelContainer
    let owner: ScheduleStoreActor
    let areaID: UUID
    let projectID: UUID
}
