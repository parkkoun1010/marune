import Observation
import OSLog
import SwiftData
import SwiftUI

@MainActor
@Observable
final class LifeAreaSetupViewModel {
    var drafts: [LifeAreaSetupDraft]
    var alert: LifeStructureAlert?

    @ObservationIgnored private let service: LifeStructureService

    init(
        context: ModelContext,
        operationalGate: OperationalRealityGate = OperationalRealityGate(),
        drafts: [LifeAreaSetupDraft] = LifeAreaSetupDraft.defaults
    ) {
        service = LifeStructureService(context: context, operationalGate: operationalGate)
        self.drafts = drafts
    }

    var includedCount: Int {
        drafts.count(where: \.isIncluded)
    }

    var canComplete: Bool {
        includedCount > 0
    }

    /// The color a draft will have once the setup is saved (2026-11-21): the first preset no
    /// earlier 카테고리 takes, in the order `createInitialLifeAreas` creates them, so it follows the
    /// drafts that are included and their order. None for a draft that is left out, which makes no
    /// 카테고리, and none past the eighth. The setup shows only while no 카테고리 exists, so no other
    /// 카테고리 holds a preset.
    func color(of draft: LifeAreaSetupDraft) -> LifeAreaColor? {
        guard draft.isIncluded else { return nil }
        var taken: [String?] = []
        for earlier in drafts.filter(\.isIncluded).sorted(by: LifeAreaSetupDraft.creationOrder) {
            let color = LifeAreaColor.firstUnusedPreset(activeColorHexes: taken)
            if earlier.id == draft.id { return color }
            taken.append(color?.hex)
        }
        return nil
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        drafts.move(fromOffsets: source, toOffset: destination)
        normalizeSortOrders()
    }

    @discardableResult
    func complete(at date: Date = Date()) -> Bool {
        do {
            _ = try service.createInitialLifeAreas(from: drafts, at: date)
            return true
        } catch {
            present(error)
            return false
        }
    }

    func clearAlert() {
        alert = nil
    }

    private func normalizeSortOrders() {
        for index in drafts.indices {
            drafts[index].sortOrder = index
        }
    }

    private func present(_ error: Error) {
        if let domainError = error as? DomainValidationError {
            alert = LifeStructureAlert(message: DomainErrorPresentation.message(for: domainError))
        } else {
            AppLogger.lifeStructure.error(
                "Failed to complete LifeArea setup: \(String(describing: error), privacy: .public)"
            )
            alert = LifeStructureAlert(message: DomainErrorPresentation.genericSaveFailure)
        }
    }
}
