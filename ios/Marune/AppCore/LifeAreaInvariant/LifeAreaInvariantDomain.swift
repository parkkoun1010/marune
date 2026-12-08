import Foundation

enum LifeAreaInvariantSourceKind: String, Equatable, Hashable, Sendable {
    case project
    case routine
}

struct LifeAreaResolutionArea: Identifiable, Equatable, Hashable, Sendable {
    let id: UUID
    let name: String
    let symbolName: String?
    /// The stored color (2026-11-21), which a choice list draws on its tile, or nil for none.
    var color: LifeAreaColor? = nil
}

struct LifeAreaUnresolvedItem: Identifiable, Equatable, Hashable, Sendable {
    let kind: LifeAreaInvariantSourceKind
    let sourceID: UUID
    let title: String
    let isArchived: Bool

    var id: String {
        "\(kind.rawValue):\(sourceID.uuidString)"
    }
}

struct LifeAreaResolutionSnapshot: Equatable, Sendable {
    let activeAreas: [LifeAreaResolutionArea]
    let activeUnresolved: [LifeAreaUnresolvedItem]
    let archivedUnresolved: [LifeAreaUnresolvedItem]
    let fingerprint: String

    var allUnresolved: [LifeAreaUnresolvedItem] {
        activeUnresolved + archivedUnresolved
    }
}

struct LifeAreaAssignment: Equatable, Hashable, Sendable {
    let sourceKind: LifeAreaInvariantSourceKind
    let sourceID: UUID
    let lifeAreaID: UUID
}

struct LifeAreaAssignmentBatch: Equatable, Sendable {
    let expectedSnapshotFingerprint: String
    let assignments: [LifeAreaAssignment]
}

struct LifeAreaAssignmentReceipt: Equatable, Sendable {
    let assignedProjectCount: Int
    let assignedRoutineCount: Int
    let status: LifeAreaInvariantStatus
}

enum LifeAreaInvariantMutationError: Error, Equatable, Sendable {
    case staleSnapshot
    case incompleteBatch
    case duplicateSource
    case targetUnavailable(UUID)
    case sourceNoLongerUnresolved(LifeAreaInvariantSourceKind, UUID)
    case routineCategoryLifeAreaMismatch(UUID)
    case atomicWriteFailed
}

struct LifeAreaDeletionItem: Identifiable, Equatable, Hashable, Sendable {
    let id: UUID
    let title: String
    let isArchived: Bool
}

struct LifeAreaDeletionCategoryImpact: Identifiable, Equatable, Hashable, Sendable {
    let id: UUID
    let name: String
    let detachedRoutineIDs: [UUID]
    let detachedProjectIDs: [UUID]
    let detachedWorkItemIDs: [UUID]
}

struct LifeAreaDeletionImpact: Equatable, Sendable {
    let lifeAreaID: UUID
    let lifeAreaName: String
    let projectsToMove: [LifeAreaDeletionItem]
    let routinesToMove: [LifeAreaDeletionItem]
    let standaloneWorkItemsToMove: [LifeAreaDeletionItem]
    let categoriesToDetach: [LifeAreaDeletionCategoryImpact]
    /// Blocks of the source 카테고리 that no moving item owns: they lose their 카테고리.
    let scheduledBlockIDsToDetach: [UUID]
    /// Every block of the moving items: on a reassign they follow their item to the target.
    let scheduledBlockIDsToMove: [UUID]
    let sourceIntentCount: Int
    let targetAreas: [LifeAreaResolutionArea]
    let fingerprint: String

    var projects: Int { projectsToMove.count }
    var routines: Int { routinesToMove.count }
    var standaloneWorkItems: Int { standaloneWorkItemsToMove.count }
    var categories: Int { categoriesToDetach.count }
    var hasMovableDependents: Bool {
        !projectsToMove.isEmpty
            || !routinesToMove.isEmpty
            || !standaloneWorkItemsToMove.isEmpty
    }
    var hasAnyDependency: Bool {
        hasMovableDependents
            || !categoriesToDetach.isEmpty
            || !scheduledBlockIDsToDetach.isEmpty
            || sourceIntentCount > 0
    }
}

struct LifeAreaDeletionReceipt: Equatable, Sendable {
    let movedProjectCount: Int
    let movedRoutineCount: Int
    let movedStandaloneWorkItemCount: Int
    let detachedCategoryCount: Int
    let detachedRoutineCategoryCount: Int
    let detachedProjectCategoryCount: Int
    let detachedWorkItemCategoryCount: Int
    let detachedScheduledBlockCount: Int
    let movedScheduledBlockCount: Int
    let clearedIntentCount: Int
}

enum LifeAreaDeletionError: Error, Equatable, Sendable {
    case sourceUnavailable(UUID)
    case sourceMustBeArchived(UUID)
    case targetUnavailable(UUID)
    case targetMatchesSource
    case dependenciesRequireReassignment
    case staleImpact
    case atomicWriteFailed
}

struct LifeAreaInvariantBrokenReference: Equatable, Hashable, Sendable {
    let sourceKind: LifeAreaInvariantSourceKind
    let sourceID: UUID
    let missingLifeAreaID: UUID?
}

struct UnifiedWorkItemV6Readiness: Equatable, Sendable {
    let unresolvedProjectCount: Int
    let unresolvedRoutineCount: Int
    let brokenReferenceCount: Int

    var readyForUnifiedWorkItemV6: Bool {
        unresolvedProjectCount == 0
            && unresolvedRoutineCount == 0
            && brokenReferenceCount == 0
    }
}

struct LifeAreaInvariantStatus: Equatable, Sendable {
    let activeUnresolvedProjectIDs: [UUID]
    let archivedUnresolvedProjectIDs: [UUID]
    let activeUnresolvedRoutineIDs: [UUID]
    let archivedUnresolvedRoutineIDs: [UUID]
    let brokenReferences: [LifeAreaInvariantBrokenReference]

    var unresolvedProjectIDs: [UUID] {
        (activeUnresolvedProjectIDs + archivedUnresolvedProjectIDs)
            .sorted(by: Self.uuidOrder)
    }

    var unresolvedRoutineIDs: [UUID] {
        (activeUnresolvedRoutineIDs + archivedUnresolvedRoutineIDs)
            .sorted(by: Self.uuidOrder)
    }

    var readiness: UnifiedWorkItemV6Readiness {
        UnifiedWorkItemV6Readiness(
            unresolvedProjectCount: unresolvedProjectIDs.count,
            unresolvedRoutineCount: unresolvedRoutineIDs.count,
            brokenReferenceCount: brokenReferences.count
        )
    }

    private static func uuidOrder(_ lhs: UUID, _ rhs: UUID) -> Bool {
        lhs.uuidString < rhs.uuidString
    }
}
