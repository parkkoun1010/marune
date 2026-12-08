import Observation
import OSLog
import SwiftData
import SwiftUI

@MainActor
@Observable
final class RoutineListViewModel {
    private(set) var activeRoutines: [Routine] = []
    private(set) var archivedRoutines: [Routine] = []
    private(set) var activeLifeAreas: [LifeArea] = []
    private(set) var activeCategories: [ActivityCategory] = []
    /// Every project, in the order the 프로젝트 picker lists them (2026-11-21).
    private(set) var projects: [ProjectLinkEntry] = []
    /// Each routine's stored default row (step 1 S6), read with the routines.
    private(set) var defaultRows: [UUID: ConfirmedCommitmentIntent] = [:]
    var alert: RoutineAlert?

    @ObservationIgnored private let routineService: RoutineService
    @ObservationIgnored private let lifeStructureService: LifeStructureService
    @ObservationIgnored private let projectService: ProjectService
    @ObservationIgnored private let owner: PlanningPersistenceOwner

    init(context: ModelContext, owner: PlanningPersistenceOwner) {
        self.owner = owner
        routineService = RoutineService(context: context, owner: owner)
        lifeStructureService = LifeStructureService(context: context)
        projectService = ProjectService(context: context, owner: owner)
        refresh()
    }

    var lifeAreaOptions: [LifeAreaResolutionArea] {
        activeLifeAreas.map {
            LifeAreaResolutionArea(
                id: $0.id,
                name: $0.name,
                symbolName: $0.symbolName,
                color: $0.colorHex.flatMap(LifeAreaColor.init(hex:))
            )
        }
    }

    func createLifeArea(
        name: String,
        symbolName: String?,
        at date: Date = Date()
    ) async -> UUID? {
        do {
            let area = try await owner.createLifeAreaForAssignment(
                name: name,
                symbolName: symbolName,
                at: date
            )
            guard refresh() else { return nil }
            return area.id
        } catch {
            present(error)
            return nil
        }
    }

    @discardableResult
    func refresh() -> Bool {
        do {
            activeRoutines = try routineService.fetchRoutines(scope: .activeOnly)
            archivedRoutines = try routineService.fetchRoutines(scope: .archivedOnly)
            activeLifeAreas = try lifeStructureService.fetchLifeAreas(scope: .activeOnly)
            activeCategories = try lifeStructureService.fetchActivityCategories(scope: .activeOnly)
            projects = ProjectLinkEntry.list(try projectService.fetchProjects(scope: .all))
            defaultRows = try routineService.fetchPlanningDefaultRows()
            return true
        } catch {
            present(error)
            return false
        }
    }

    func routines(in paceState: PaceState) -> [Routine] {
        activeRoutines.filter { $0.paceState == paceState }
    }

    func categories(in lifeAreaID: UUID?) -> [ActivityCategory] {
        activeCategories.filter { $0.lifeArea?.id == lifeAreaID }
    }

    @discardableResult
    func updateLifeAreaSelection(
        _ lifeAreaID: UUID?,
        in draft: inout RoutineEditorDraft
    ) -> Bool {
        draft.lifeAreaID = lifeAreaID
        guard let categoryID = draft.activityCategoryID,
              !categories(in: lifeAreaID).contains(where: { $0.id == categoryID }) else {
            return false
        }
        draft.activityCategoryID = nil
        return true
    }

    /// What the 프로젝트 picker offers after 없음 for a routine linked to `current`.
    func projectOptions(current: UUID?) -> [ProjectLinkEntry] {
        ProjectLinkEntry.options(in: projects, current: current)
    }

    func project(_ id: UUID?) -> ProjectLinkEntry? {
        guard let id else { return nil }
        return projects.first { $0.id == id }
    }

    /// Picking a project gives the routine the project's 카테고리 and 세부 카테고리, which the editor
    /// then locks; 없음 keeps the 카테고리 the routine has (2026-11-21). A project with no 카테고리
    /// leaves the 카테고리 and the 세부 카테고리 as they are.
    func updateProjectSelection(_ projectID: UUID?, in draft: inout RoutineEditorDraft) {
        draft.projectID = projectID
        guard let project = project(projectID), let areaID = project.lifeAreaID else { return }
        draft.lifeAreaID = areaID
        draft.activityCategoryID = project.activityCategoryID.flatMap { id in
            categories(in: areaID).contains { $0.id == id } ? id : nil
        }
    }

    /// The 카테고리 the routine in `draft` is locked to: its project's (2026-11-21), or nil.
    func lockedLifeAreaID(for draft: RoutineEditorDraft) -> UUID? {
        ProjectLinkEntry.lockedLifeAreaID(of: draft.projectID, in: projects)
    }

    /// A routine's own default level and 최소 (step 1 S6), as planning reads them: its stored default
    /// row's when it has one, else its pace's.
    func storedDefault(of routine: Routine) -> RoutinePlanningDefault {
        PlanningDefaultReader.routine(
            pace: routine.paceState,
            target: routine.targetOccurrencesPerWeek,
            row: defaultRows[routine.id]
        )
    }

    /// The editor's draft of `routine`, with its own default.
    func draft(for routine: Routine) -> RoutineEditorDraft {
        RoutineEditorDraft(routine: routine, planningDefault: storedDefault(of: routine))
    }

    /// The level a routine's row says (step 1 S6): 쉼 while its project rests, as planning reads it,
    /// else its own default.
    func level(of routine: Routine) -> PlanningLevel {
        restsWithProject(routine.projectID) ? .rest : storedDefault(of: routine).level
    }

    /// Whether the level of the routine in `draft` is locked (step 1 S6): it belongs to a project that
    /// rests (보류, 완료, or archived), so it rests too, and its own level stays as stored until
    /// 프로젝트 없음. The store refuses a change of it as well.
    func levelIsLocked(_ draft: RoutineEditorDraft) -> Bool {
        restsWithProject(draft.projectID)
    }

    private func restsWithProject(_ projectID: UUID?) -> Bool {
        project(projectID)?.restsItsRoutines == true
    }

    /// A new routine saves its level and 최소 with it (step 1 S6). One made for a project that rests
    /// starts at 유지, as new routines do, with no default of its own until it is unlinked.
    @discardableResult
    func createRoutine(from draft: RoutineEditorDraft, at date: Date = Date()) async -> Bool {
        let shorter = shorterLengths(for: draft, stored: nil)
        let locked = levelIsLocked(draft)
        return await perform {
            _ = try await routineService.createRoutine(
                title: draft.title,
                notes: draft.notes,
                paceState: locked ? PlanningLevel.maintain.routinePace : draft.paceState,
                normalMinutes: draft.durationIsKnown ? draft.normalMinutes : nil,
                reducedMinutes: shorter?.reduced,
                minimumMinutes: shorter?.minimum,
                targetOccurrencesPerWeek: draft.targetOccurrencesPerWeek,
                lifeArea: lifeArea(for: draft.lifeAreaID),
                activityCategory: category(for: draft.activityCategoryID),
                projectID: draft.projectID,
                planningDefault: locked ? nil : PlanningDefaultValues(
                    level: draft.level, minimum: draft.minimumOccurrences
                ),
                at: date
            )
        }
    }

    /// Saves the routine and, in the same save, its default (step 1 S6), but only when its level,
    /// 최소, or weekly target changed and its level is not locked: any other save leaves a stored
    /// default row and the pace as they are.
    @discardableResult
    func updateRoutine(
        _ routine: Routine,
        from draft: RoutineEditorDraft,
        at date: Date = Date()
    ) async -> Bool {
        let shorter = shorterLengths(for: draft, stored: routine)
        let writesDefault = draft.changesDefault && !levelIsLocked(draft)
        return await perform {
            try await routineService.updateRoutine(
                routine,
                title: draft.title,
                notes: draft.notes,
                paceState: writesDefault ? draft.paceState : routine.paceState,
                normalMinutes: draft.durationIsKnown ? draft.normalMinutes : nil,
                reducedMinutes: shorter?.reduced,
                minimumMinutes: shorter?.minimum,
                targetOccurrencesPerWeek: draft.targetOccurrencesPerWeek,
                lifeArea: lifeArea(for: draft.lifeAreaID),
                activityCategory: category(for: draft.activityCategoryID),
                projectID: draft.projectID,
                planningDefault: writesDefault ? PlanningDefaultValues(
                    level: draft.level, minimum: draft.minimumOccurrences
                ) : nil,
                at: date
            )
        }
    }

    @discardableResult
    func archiveRoutine(_ routine: Routine, at date: Date = Date()) async -> Bool {
        await perform { try await routineService.archiveRoutine(routine, at: date) }
    }

    @discardableResult
    func restoreRoutine(_ routine: Routine, at date: Date = Date()) async -> Bool {
        await perform { try await routineService.restoreRoutine(routine, at: date) }
    }

    @discardableResult
    func permanentlyDeleteRoutine(_ routine: Routine) async -> Bool {
        await perform { try await routineService.permanentlyDeleteRoutine(routine) }
    }

    func moveRoutine(
        _ routine: Routine,
        in paceState: PaceState,
        by offset: Int,
        at date: Date = Date()
    ) async {
        var reordered = routines(in: paceState)
        guard let index = reordered.firstIndex(where: { $0.id == routine.id }) else {
            return
        }
        let destination = index + offset
        guard reordered.indices.contains(destination) else {
            return
        }
        reordered.swapAt(index, destination)
        _ = await perform {
            try await routineService.reorderRoutines(reordered, in: paceState, at: date)
        }
    }

    func deletionImpact(for routine: Routine) -> RoutineDeletionImpact {
        RoutineDeletionImpact(
            deletesRoutineOnly: archivedRoutines.contains { $0.id == routine.id }
        )
    }

    func clearAlert() {
        alert = nil
    }

    /// The reduced and minimum lengths a save stores with the draft's one length, or nil with no
    /// length (2026-11-22): the routine's own, lowered just enough to stay in order, so a save never
    /// fails because of them.
    private func shorterLengths(
        for draft: RoutineEditorDraft,
        stored routine: Routine?
    ) -> (reduced: Int, minimum: Int)? {
        guard draft.durationIsKnown else { return nil }
        return RoutineWriteValues.storedShorterLengths(
            normal: draft.normalMinutes,
            reduced: routine?.reducedMinutes,
            minimum: routine?.minimumMinutes
        )
    }

    private func lifeArea(for id: UUID?) -> LifeArea? {
        guard let id else { return nil }
        return activeLifeAreas.first { $0.id == id }
    }

    private func category(for id: UUID?) -> ActivityCategory? {
        guard let id else { return nil }
        return activeCategories.first { $0.id == id }
    }

    @discardableResult
    private func perform(_ operation: () async throws -> Void) async -> Bool {
        do {
            try await operation()
            return refresh()
        } catch {
            present(error)
            return false
        }
    }

    private func present(_ error: Error) {
        if let domainError = error as? DomainValidationError {
            alert = RoutineAlert(message: RoutineErrorPresentation.message(for: domainError))
        } else {
            AppLogger.routines.error(
                "Failed to change Routine data: \(String(describing: error), privacy: .public)"
            )
            alert = RoutineAlert(message: RoutineErrorPresentation.genericSaveFailure)
        }
    }
}
