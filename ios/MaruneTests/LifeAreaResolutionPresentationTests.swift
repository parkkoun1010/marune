import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("LifeArea resolution presentation")
struct LifeAreaResolutionPresentationTests {
    private let now = Date(timeIntervalSinceReferenceDate: 810_300_000)

    @Test("Presentation separates active and archived, keeps taps draft-only, and confirms once")
    func groupedDraftAndConfirmation() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = LifeArea(name: "건강", createdAt: now)
        let active = Project(
            title: "목표", status: .active, paceState: .frontline,
            lifeArea: nil, createdAt: now
        )
        let archived = Routine(
            title: "루틴", paceState: .maintenance,
            normalMinutes: nil, reducedMinutes: nil, minimumMinutes: nil,
            targetOccurrencesPerWeek: 3, lifeArea: nil,
            createdAt: now, archivedAt: now
        )
        context.insert(area)
        context.insert(active)
        context.insert(archived)
        try context.save()

        let viewModel = LifeAreaResolutionViewModel(owner: persistence.planningOwner)
        await viewModel.load()
        #expect(viewModel.activeItems.map(\.sourceID) == [active.id])
        #expect(viewModel.archivedItems.map(\.sourceID) == [archived.id])
        #expect(!viewModel.canConfirm)

        viewModel.select(areaID: area.id, for: viewModel.activeItems[0])
        #expect(active.lifeArea == nil)
        #expect(!viewModel.canConfirm)
        viewModel.select(areaID: area.id, for: viewModel.archivedItems[0])
        #expect(viewModel.canConfirm)

        #expect(await viewModel.confirm(at: now.addingTimeInterval(1)))
        #expect(viewModel.isResolved)
        let fresh = ModelContext(persistence.container)
        #expect(try fresh.fetch(FetchDescriptor<Project>()).first?.lifeArea?.id == area.id)
        #expect(try fresh.fetch(FetchDescriptor<Routine>()).first?.lifeArea?.id == area.id)
    }

    @Test("Inline Area creation preserves every pending assignment")
    func inlineCreationPreservesDraft() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = LifeArea(name: "기존", createdAt: now)
        let first = Project(
            title: "첫째", status: .active, paceState: .frontline,
            lifeArea: nil, createdAt: now
        )
        let second = Project(
            title: "둘째", status: .active, paceState: .maintenance,
            lifeArea: nil, createdAt: now
        )
        context.insert(area)
        context.insert(first)
        context.insert(second)
        try context.save()

        let viewModel = LifeAreaResolutionViewModel(owner: persistence.planningOwner)
        await viewModel.load()
        viewModel.select(areaID: area.id, for: viewModel.activeItems[0])
        let firstKey = viewModel.activeItems[0].id

        let created = await viewModel.createArea(
            name: "연구",
            symbolName: "flask",
            selectingFor: viewModel.activeItems[1],
            at: now.addingTimeInterval(1)
        )

        #expect(created)
        #expect(viewModel.selection(forID: firstKey) == area.id)
        #expect(viewModel.selection(forID: viewModel.activeItems[1].id) != nil)
        #expect(viewModel.areas.map(\.name) == ["기존", "연구"])
        #expect(first.lifeArea == nil)
        #expect(second.lifeArea == nil)
    }
}
