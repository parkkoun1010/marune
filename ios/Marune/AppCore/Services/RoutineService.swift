import Foundation
import SwiftData

/// Main-actor read facade plus UUID/DTO command bridge to the shared planning writer.
@MainActor
final class RoutineService {
    private let context: ModelContext
    private let owner: PlanningPersistenceOwner

    init(context: ModelContext, owner: PlanningPersistenceOwner) {
        self.context = context
        self.owner = owner
    }

    @discardableResult
    func createRoutine(
        title: String,
        notes: String? = nil,
        paceState: PaceState = .maintenance,
        normalMinutes: Int?,
        reducedMinutes: Int?,
        minimumMinutes: Int?,
        targetOccurrencesPerWeek: Int,
        lifeArea: LifeArea? = nil,
        activityCategory: ActivityCategory? = nil,
        projectID: UUID? = nil,
        planningDefault: PlanningDefaultValues? = nil,
        at date: Date = Date()
    ) async throws -> Routine {
        let receipt = try await owner.createRoutine(
            values: RoutineWriteValues(
                title: title,
                notes: notes,
                paceState: paceState,
                normalMinutes: normalMinutes,
                reducedMinutes: reducedMinutes,
                minimumMinutes: minimumMinutes,
                targetOccurrencesPerWeek: targetOccurrencesPerWeek,
                lifeAreaID: lifeArea?.id,
                activityCategoryID: activityCategory?.id,
                projectID: projectID
            ),
            planningDefault: planningDefault,
            at: date
        )
        return try fetchRoutine(id: receipt.id)
    }

    func updateRoutine(
        _ routine: Routine,
        title: String,
        notes: String?,
        paceState: PaceState,
        normalMinutes: Int?,
        reducedMinutes: Int?,
        minimumMinutes: Int?,
        targetOccurrencesPerWeek: Int,
        lifeArea: LifeArea?,
        activityCategory: ActivityCategory?,
        // The whole new value, as in `RoutineWriteValues`: the routine editor passes the one it shows.
        projectID: UUID? = nil,
        planningDefault: PlanningDefaultValues? = nil,
        at date: Date = Date()
    ) async throws {
        _ = try await owner.updateRoutine(
            id: routine.id,
            values: RoutineWriteValues(
                title: title,
                notes: notes,
                paceState: paceState,
                normalMinutes: normalMinutes,
                reducedMinutes: reducedMinutes,
                minimumMinutes: minimumMinutes,
                targetOccurrencesPerWeek: targetOccurrencesPerWeek,
                lifeAreaID: lifeArea?.id,
                activityCategoryID: activityCategory?.id,
                projectID: projectID
            ),
            planningDefault: planningDefault,
            at: date
        )
    }

    func archiveRoutine(_ routine: Routine, at date: Date = Date()) async throws {
        _ = try await owner.archiveRoutine(id: routine.id, at: date)
    }

    func restoreRoutine(_ routine: Routine, at date: Date = Date()) async throws {
        _ = try await owner.restoreRoutine(id: routine.id, at: date)
    }

    func permanentlyDeleteRoutine(_ routine: Routine) async throws {
        try await owner.deleteArchivedRoutine(id: routine.id)
    }

    func fetchRoutines(scope: ArchiveScope) throws -> [Routine] {
        let context = makeReadContext()
        let sortBy = [SortDescriptor(\Routine.sortOrder), SortDescriptor(\Routine.createdAt)]
        switch scope {
        case .activeOnly:
            return try context.fetch(FetchDescriptor(
                predicate: #Predicate<Routine> { $0.archivedAt == nil },
                sortBy: sortBy
            ))
        case .archivedOnly:
            return try context.fetch(FetchDescriptor(
                predicate: #Predicate<Routine> { $0.archivedAt != nil },
                sortBy: sortBy
            ))
        case .all:
            return try context.fetch(FetchDescriptor(sortBy: sortBy))
        }
    }

    /// Each routine's stored default row (step 1 S6), by routine.
    func fetchPlanningDefaultRows() throws -> [UUID: ConfirmedCommitmentIntent] {
        try PlanningDefaultReader.rows(of: .routine, in: makeReadContext())
    }

    func reorderRoutines(
        _ orderedRoutines: [Routine],
        in paceState: PaceState,
        at date: Date = Date()
    ) async throws {
        try await owner.reorderRoutines(
            ids: orderedRoutines.map(\.id),
            paceState: paceState,
            at: date
        )
    }

    private func fetchRoutine(id: UUID) throws -> Routine {
        let id = id
        let context = makeReadContext()
        var descriptor = FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 2
        let matches = try context.fetch(descriptor)
        guard matches.count == 1, let routine = matches.first else {
            throw DomainValidationError.routinePermanentDeleteRequiresArchive
        }
        return routine
    }

    private func makeReadContext() -> ModelContext {
        let readContext = ModelContext(context.container)
        readContext.autosaveEnabled = false
        return readContext
    }
}
