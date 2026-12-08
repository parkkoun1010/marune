import Observation
import OSLog
import SwiftData
import SwiftUI

struct LifeAreaEditorDraft: Equatable, Sendable {
    var name: String
    var symbolName: String
    /// The color the editor shows chosen (2026-11-21): a preset, any color picked, or nil when the
    /// 카테고리 has none.
    var color: LifeAreaColor?

    init(name: String = "", symbolName: String = "circle", color: LifeAreaColor? = nil) {
        self.name = name
        self.symbolName = symbolName
        self.color = color
    }

    init(lifeArea: LifeArea) {
        name = lifeArea.name
        symbolName = lifeArea.symbolName ?? "circle"
        color = lifeArea.colorHex.flatMap(LifeAreaColor.init(hex:))
    }
}

struct ActivityCategoryEditorDraft: Equatable, Sendable {
    var name: String
    var lifeAreaID: UUID?

    init(name: String = "", lifeAreaID: UUID? = nil) {
        self.name = name
        self.lifeAreaID = lifeAreaID
    }

    init(category: ActivityCategory) {
        name = category.name
        lifeAreaID = category.lifeArea?.id
    }
}

struct LifeAreaDeletionCounts: Equatable, Sendable {
    let categories: Int
    let projects: Int
    let routines: Int
    let standaloneWorkItems: Int
}

struct ActivityCategoryDeletionImpact: Equatable, Sendable {
    let routines: Int
    var projects: Int = 0
    /// Standalone tasks; a project's steps use the project's 세부 카테고리.
    var tasks: Int = 0
}

@MainActor
@Observable
final class LifeStructureViewModel {
    private(set) var activeLifeAreas: [LifeArea] = []
    private(set) var archivedLifeAreas: [LifeArea] = []
    private(set) var activeCategories: [ActivityCategory] = []
    private(set) var archivedCategories: [ActivityCategory] = []
    private(set) var itemSources = CategoryItemSources.empty
    /// Whether finished projects, tasks, and routines are listed. It is off each time the screen
    /// opens and is not saved.
    var showsFinished = false
    var alert: LifeStructureAlert?

    @ObservationIgnored private let service: LifeStructureService
    @ObservationIgnored private let planningOwner: PlanningPersistenceOwner

    init(
        context: ModelContext,
        planningOwner: PlanningPersistenceOwner? = nil,
        operationalGate: OperationalRealityGate = OperationalRealityGate()
    ) {
        service = LifeStructureService(context: context, operationalGate: operationalGate)
        self.planningOwner = planningOwner ?? ScheduleStoreActor(
            modelContainer: context.container,
            operationalGate: operationalGate
        )
        refresh()
    }

    @discardableResult
    func refresh() -> Bool {
        do {
            activeLifeAreas = try service.fetchLifeAreas(scope: .activeOnly)
            archivedLifeAreas = try service.fetchLifeAreas(scope: .archivedOnly)
            activeCategories = try service.fetchActivityCategories(scope: .activeOnly)
            archivedCategories = try service.fetchActivityCategories(scope: .archivedOnly)
            itemSources = try service.fetchCategoryItemSources()
            return true
        } catch {
            present(error)
            return false
        }
    }

    func categories(in lifeArea: LifeArea?) -> [ActivityCategory] {
        activeCategories.filter { $0.lifeArea?.id == lifeArea?.id }
    }

    func activeCategoryCount(in lifeArea: LifeArea) -> Int {
        (lifeArea.categories ?? []).count { $0.archivedAt == nil }
    }

    /// The projects, tasks, and routines listed under a 카테고리 and its active 세부 카테고리.
    func items(in lifeArea: LifeArea) -> CategoryItemListing {
        CategoryItemListingCalculator().listing(
            lifeAreaID: lifeArea.id,
            categoryIDs: categories(in: lifeArea).map(\.id),
            sources: itemSources,
            showsFinished: showsFinished
        )
    }

    func activeRoutineCount(in lifeArea: LifeArea) -> Int {
        (try? service.activeRoutineCount(in: lifeArea)) ?? 0
    }

    /// The color a new 카테고리 takes, which the editor shows chosen: the first preset no active
    /// 카테고리 uses, or nil when all eight are in use (2026-11-21).
    var firstUnusedPreset: LifeAreaColor? {
        LifeAreaColor.firstUnusedPreset(activeColorHexes: activeLifeAreas.map(\.colorHex))
    }

    /// The colors the active 카테고리 other than `lifeAreaID` use, which the editor marks with a dot.
    func colorsUsed(byOthersThan lifeAreaID: UUID?) -> Set<LifeAreaColor> {
        Set(activeLifeAreas.filter { $0.id != lifeAreaID }.compactMap {
            $0.colorHex.flatMap(LifeAreaColor.init(hex:))
        })
    }

    @discardableResult
    func createLifeArea(
        from draft: LifeAreaEditorDraft,
        at date: Date = Date()
    ) -> Bool {
        perform {
            _ = try service.createLifeArea(
                name: draft.name,
                symbolName: draft.symbolName,
                color: draft.color,
                at: date
            )
        }
    }

    @discardableResult
    func updateLifeArea(
        _ lifeArea: LifeArea,
        from draft: LifeAreaEditorDraft,
        at date: Date = Date()
    ) -> Bool {
        perform {
            // The editor shows "circle" for a 카테고리 with no icon name, as every screen draws it, so
            // keeping it changes nothing and a change of the color alone stays one (2026-11-21).
            let keepsNoIcon = lifeArea.symbolName == nil
                && draft.symbolName.trimmingCharacters(in: .whitespacesAndNewlines) == "circle"
            try service.updateLifeArea(
                lifeArea,
                name: draft.name,
                symbolName: keepsNoIcon ? nil : draft.symbolName,
                color: draft.color,
                at: date
            )
        }
    }

    @discardableResult
    func archiveLifeArea(_ lifeArea: LifeArea, at date: Date = Date()) -> Bool {
        perform {
            try service.archiveLifeArea(lifeArea, at: date)
        }
    }

    @discardableResult
    func restoreLifeArea(_ lifeArea: LifeArea, at date: Date = Date()) -> Bool {
        perform {
            try service.restoreLifeArea(lifeArea, at: date)
        }
    }

    func preparePermanentDeletion(
        of lifeArea: LifeArea
    ) async -> LifeAreaDeletionImpact? {
        do {
            let impact = try await planningOwner.lifeAreaDeletionImpact(
                lifeAreaID: lifeArea.id
            )
            alert = nil
            return impact
        } catch {
            presentDeletion(error)
            return nil
        }
    }

    @discardableResult
    func confirmPermanentDeletion(
        impact: LifeAreaDeletionImpact,
        targetLifeAreaID: UUID?,
        at date: Date = Date()
    ) async -> Bool {
        do {
            if impact.hasMovableDependents {
                guard let targetLifeAreaID else {
                    alert = LifeStructureAlert(message: "연결된 항목을 옮길 활성 카테고리를 선택해 주세요.")
                    return false
                }
                _ = try await planningOwner.reassignDependentsAndDeleteLifeArea(
                    sourceLifeAreaID: impact.lifeAreaID,
                    targetLifeAreaID: targetLifeAreaID,
                    expectedImpactFingerprint: impact.fingerprint,
                    at: date
                )
            } else {
                _ = try await planningOwner.deleteLifeAreaIfUnreferenced(
                    lifeAreaID: impact.lifeAreaID,
                    expectedImpactFingerprint: impact.fingerprint,
                    at: date
                )
            }
            return refresh()
        } catch {
            presentDeletion(error)
            return false
        }
    }

    func reorderLifeAreas(fromOffsets source: IndexSet, toOffset destination: Int) {
        var reordered = activeLifeAreas
        reordered.move(fromOffsets: source, toOffset: destination)
        _ = perform {
            try service.reorderLifeAreas(reordered)
        }
    }

    @discardableResult
    func createActivityCategory(
        from draft: ActivityCategoryEditorDraft,
        at date: Date = Date()
    ) -> Bool {
        perform {
            let lifeArea = lifeArea(for: draft.lifeAreaID)
            _ = try service.createActivityCategory(
                name: draft.name,
                lifeArea: lifeArea,
                at: date
            )
        }
    }

    @discardableResult
    func updateActivityCategory(
        _ category: ActivityCategory,
        from draft: ActivityCategoryEditorDraft,
        at date: Date = Date()
    ) -> Bool {
        perform {
            let lifeArea = lifeArea(for: draft.lifeAreaID)
            try service.updateActivityCategory(
                category,
                name: draft.name,
                lifeArea: lifeArea,
                at: date
            )
        }
    }

    @discardableResult
    func archiveActivityCategory(
        _ category: ActivityCategory,
        at date: Date = Date()
    ) -> Bool {
        perform {
            try service.archiveActivityCategory(category, at: date)
        }
    }

    @discardableResult
    func restoreActivityCategory(
        _ category: ActivityCategory,
        at date: Date = Date()
    ) -> Bool {
        perform {
            try service.restoreActivityCategory(category, at: date)
        }
    }

    @discardableResult
    func permanentlyDeleteActivityCategory(_ category: ActivityCategory) -> Bool {
        perform {
            try service.permanentlyDeleteActivityCategory(category)
        }
    }

    func reorderActivityCategories(
        in lifeArea: LifeArea?,
        fromOffsets source: IndexSet,
        toOffset destination: Int
    ) {
        var reordered = categories(in: lifeArea)
        reordered.move(fromOffsets: source, toOffset: destination)
        _ = perform {
            try service.reorderActivityCategories(reordered, in: lifeArea)
        }
    }

    func deletionImpact(for lifeArea: LifeArea) -> LifeAreaDeletionCounts {
        LifeAreaDeletionCounts(
            categories: lifeArea.categories?.count ?? 0,
            projects: (try? service.projectCount(in: lifeArea)) ?? 0,
            routines: (try? service.routineCount(in: lifeArea)) ?? 0,
            standaloneWorkItems: (try? service.standaloneWorkItemCount(in: lifeArea)) ?? 0
        )
    }

    func deletionImpact(
        for category: ActivityCategory
    ) -> ActivityCategoryDeletionImpact {
        ActivityCategoryDeletionImpact(
            routines: (try? service.routineCount(in: category)) ?? 0,
            projects: (try? service.projectCount(in: category)) ?? 0,
            tasks: (try? service.standaloneWorkItemCount(in: category)) ?? 0
        )
    }

    func clearAlert() {
        alert = nil
    }

    private func lifeArea(for id: UUID?) -> LifeArea? {
        guard let id else {
            return nil
        }
        return (activeLifeAreas + archivedLifeAreas).first { $0.id == id }
    }

    @discardableResult
    private func perform(_ operation: () throws -> Void) -> Bool {
        do {
            try operation()
            return refresh()
        } catch {
            present(error)
            return false
        }
    }

    private func present(_ error: Error) {
        if let domainError = error as? DomainValidationError {
            alert = LifeStructureAlert(message: DomainErrorPresentation.message(for: domainError))
        } else {
            AppLogger.lifeStructure.error(
                "Failed to change Life Structure data: \(String(describing: error), privacy: .public)"
            )
            alert = LifeStructureAlert(message: DomainErrorPresentation.genericSaveFailure)
        }
    }

    private func presentDeletion(_ error: Error) {
        let message: String
        switch error {
        case LifeAreaDeletionError.staleImpact:
            message = "그사이 연결된 항목이 바뀌었어요. 닫고 삭제를 다시 시작해 주세요."
        case LifeAreaDeletionError.targetUnavailable,
             LifeAreaDeletionError.targetMatchesSource:
            message = "옮길 카테고리를 다시 선택해 주세요. 활성 카테고리만 선택할 수 있어요."
        case LifeAreaDeletionError.sourceMustBeArchived:
            message = "카테고리를 먼저 보관한 뒤 삭제해 주세요."
        default:
            message = DomainErrorPresentation.genericSaveFailure
        }
        alert = LifeStructureAlert(message: message)
    }
}
