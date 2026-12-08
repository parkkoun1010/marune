import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Planning LifeArea requirement")
struct PlanningLifeAreaRequirementTests {
    @Test("Only WorkGraph sources without Area become a typed requirement")
    func workGraphSourcesOnly() async throws {
        let fixture = try Phase6GStoreFixture(withLifeArea: false)
        let context = fixture.persistence.container.mainContext
        let unrelated = Routine(
            title: "보관 기록", paceState: .maintenance,
            normalMinutes: nil, reducedMinutes: nil, minimumMinutes: nil,
            targetOccurrencesPerWeek: 0, lifeArea: nil,
            createdAt: fixture.now, archivedAt: fixture.now
        )
        context.insert(unrelated)
        try context.save()

        let built = try await fixture.built()
        #expect(built.lifeAreaRequirement.projectIDs == [fixture.projectID])
        #expect(built.lifeAreaRequirement.routineIDs.isEmpty)
        #expect(!built.lifeAreaRequirement.workItemIDs.isEmpty)
    }

    @Test("Orchestrator returns provideLifeArea before allocation and writes no schedule")
    func typedResolutionNoWrites() async throws {
        let fixture = try Phase6GStoreFixture(withLifeArea: false)
        let before = try fixture.scheduledBlocks()
        let outcome = try await PlanningOrchestrator(
            contextBuilder: fixture.contextBuilder()
        ).plan(request: fixture.request)

        guard case .resolutionRequired(let options) = outcome,
              let option = options.first else {
            Issue.record("Expected typed LifeArea resolution")
            return
        }
        #expect(option.kind == .provideLifeArea)
        #expect(option.projectIDs == [fixture.projectID])
        #expect(option.routineIDs.isEmpty)
        #expect(try fixture.scheduledBlocks().map(\.id) == before.map(\.id))
        #expect(try fixture.freshContext().fetchCount(
            FetchDescriptor<ProjectWorkBlock>()
        ) == 0)
    }
}
