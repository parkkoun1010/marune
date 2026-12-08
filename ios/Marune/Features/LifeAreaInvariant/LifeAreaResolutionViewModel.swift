import Foundation
import Observation

@MainActor
@Observable
final class LifeAreaResolutionViewModel {
    private(set) var snapshot: LifeAreaResolutionSnapshot?
    private(set) var assignments: [String: UUID] = [:]
    private(set) var isLoading = false
    private(set) var isSaving = false
    private(set) var isResolved = false
    var errorMessage: String?

    @ObservationIgnored private let owner: PlanningPersistenceOwner

    init(owner: PlanningPersistenceOwner) {
        self.owner = owner
    }

    var areas: [LifeAreaResolutionArea] { snapshot?.activeAreas ?? [] }
    var activeItems: [LifeAreaUnresolvedItem] { snapshot?.activeUnresolved ?? [] }
    var archivedItems: [LifeAreaUnresolvedItem] { snapshot?.archivedUnresolved ?? [] }
    var unresolvedCount: Int { activeItems.count + archivedItems.count }

    var canConfirm: Bool {
        !isSaving
            && unresolvedCount > 0
            && (snapshot?.allUnresolved.allSatisfy { assignments[$0.id] != nil } ?? false)
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            snapshot = try await owner.lifeAreaResolutionSnapshot()
            retainSelectionsForCurrentItems()
            isResolved = snapshot?.allUnresolved.isEmpty == true
            errorMessage = nil
        } catch {
            errorMessage = "카테고리 정보를 불러오지 못했어요. 다시 시도해 주세요."
        }
    }

    func selection(for item: LifeAreaUnresolvedItem) -> UUID? {
        assignments[item.id]
    }

    func selection(forID itemID: String) -> UUID? {
        assignments[itemID]
    }

    func select(areaID: UUID, for item: LifeAreaUnresolvedItem) {
        guard areas.contains(where: { $0.id == areaID }) else { return }
        assignments[item.id] = areaID
    }

    func createArea(
        name: String,
        symbolName: String?,
        selectingFor item: LifeAreaUnresolvedItem,
        at date: Date = Date()
    ) async -> Bool {
        do {
            let created = try await owner.createLifeAreaForAssignment(
                name: name,
                symbolName: symbolName,
                at: date
            )
            snapshot = try await owner.lifeAreaResolutionSnapshot()
            retainSelectionsForCurrentItems()
            assignments[item.id] = created.id
            errorMessage = nil
            return true
        } catch {
            errorMessage = "새 카테고리를 만들지 못했어요. 이름을 확인해 주세요."
            return false
        }
    }

    func confirm(at date: Date = Date()) async -> Bool {
        guard let snapshot, canConfirm else { return false }
        isSaving = true
        defer { isSaving = false }
        do {
            let batch = LifeAreaAssignmentBatch(
                expectedSnapshotFingerprint: snapshot.fingerprint,
                assignments: snapshot.allUnresolved.compactMap { item in
                    guard let areaID = assignments[item.id] else { return nil }
                    return LifeAreaAssignment(
                        sourceKind: item.kind,
                        sourceID: item.sourceID,
                        lifeAreaID: areaID
                    )
                }
            )
            _ = try await owner.resolveLifeAreaAssignments(batch, at: date)
            self.snapshot = try await owner.lifeAreaResolutionSnapshot()
            assignments.removeAll()
            isResolved = true
            errorMessage = nil
            return true
        } catch LifeAreaInvariantMutationError.staleSnapshot {
            errorMessage = "그사이 항목이 바뀌었어요. 최신 상태를 다시 확인해 주세요."
            await load()
            return false
        } catch {
            errorMessage = "카테고리 연결을 저장하지 못했어요. 다시 시도해 주세요."
            return false
        }
    }

    private func retainSelectionsForCurrentItems() {
        let validItemIDs = Set(snapshot?.allUnresolved.map(\.id) ?? [])
        let validAreaIDs = Set(snapshot?.activeAreas.map(\.id) ?? [])
        assignments = assignments.filter {
            validItemIDs.contains($0.key) && validAreaIDs.contains($0.value)
        }
    }
}
