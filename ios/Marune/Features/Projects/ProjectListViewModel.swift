import Observation
import OSLog
import SwiftData
import SwiftUI

@MainActor
@Observable
final class ProjectListViewModel {
    private(set) var activeProjects: [Project] = []
    private(set) var archivedProjects: [Project] = []
    private(set) var activeLifeAreas: [LifeArea] = []
    private(set) var activeCategories: [ActivityCategory] = []
    /// Each project's stored default row (step 1 S6), read with the projects.
    private(set) var defaultRows: [UUID: ConfirmedCommitmentIntent] = [:]
    var alert: ProjectAlert?

    @ObservationIgnored private let projectService: ProjectService
    @ObservationIgnored private let lifeStructureService: LifeStructureService
    @ObservationIgnored private let owner: PlanningPersistenceOwner

    init(context: ModelContext, owner: PlanningPersistenceOwner) {
        self.owner = owner
        projectService = ProjectService(context: context, owner: owner)
        lifeStructureService = LifeStructureService(context: context)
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
            activeProjects = try projectService.fetchProjects(scope: .activeOnly)
            archivedProjects = try projectService.fetchProjects(scope: .archivedOnly)
            activeLifeAreas = try lifeStructureService.fetchLifeAreas(scope: .activeOnly)
            activeCategories = try lifeStructureService.fetchActivityCategories(scope: .activeOnly)
            defaultRows = try projectService.fetchPlanningDefaultRows()
            return true
        } catch {
            present(error)
            return false
        }
    }

    /// The active projects that store one pace, whatever their status. The store orders each pace
    /// on its own.
    func projects(in paceState: PaceState) -> [Project] {
        activeProjects.filter { $0.paceState == paceState }
    }

    /// The active projects of one classification, in the order the app keeps them.
    func projects(classifiedAs classification: ProjectClassification) -> [Project] {
        ordered(
            ProjectListLayout.keptOrder(
                of: classification,
                in: activeProjects.map(ProjectListEntry.init)
            )
        )
    }

    /// 집중 and 유지 in one list, the nearest deadline first, then the ones with none.
    func weeklyPlanProjects(calendar: Calendar = .current) -> [Project] {
        ordered(
            ProjectListLayout.weeklyPlanOrder(
                activeProjects.map(ProjectListEntry.init),
                calendar: calendar
            )
        )
    }

    /// A project's level as 관리 shows it (step 1 S6): 반드시 or 여유 for an open project whose
    /// default row says so, else its 분류.
    func level(of project: Project) -> ProjectLevel {
        PlanningDefaultReader.project(classification: project.classification, row: defaultRows[project.id])
    }

    /// The editor's draft of `project`, at its level.
    func draft(for project: Project) -> ProjectEditorDraft {
        ProjectEditorDraft(project: project, level: level(of: project))
    }

    private func ordered(_ ids: [UUID]) -> [Project] {
        let byID = Dictionary(uniqueKeysWithValues: activeProjects.map { ($0.id, $0) })
        return ids.compactMap { byID[$0] }
    }

    /// The active 세부 카테고리 of a 카테고리, in their order.
    func categories(in lifeAreaID: UUID?) -> [ActivityCategory] {
        activeCategories.filter { $0.lifeArea?.id == lifeAreaID }
    }

    /// A 세부 카테고리 belongs to one 카테고리, so choosing another 카테고리 resets it to 없음.
    func updateLifeAreaSelection(_ lifeAreaID: UUID?, in draft: inout ProjectEditorDraft) {
        if draft.lifeAreaID != lifeAreaID {
            draft.activityCategoryID = nil
        }
        draft.lifeAreaID = lifeAreaID
    }

    @discardableResult
    func createProject(
        from draft: ProjectEditorDraft,
        at date: Date = Date()
    ) async -> Bool {
        await perform {
            _ = try await projectService.createProject(
                title: draft.title,
                notes: draft.notes,
                outcome: draft.outcome,
                completionCriteria: draft.completionCriteria,
                deadline: draft.usesDeadline ? draft.deadline : nil,
                status: draft.storedValues.status,
                paceState: draft.storedValues.pace,
                lifeArea: lifeArea(for: draft.lifeAreaID),
                activityCategoryID: draft.activityCategoryID,
                planningDefault: PlanningDefaultValues(level: draft.level.planningLevel),
                at: date
            )
        }
    }

    /// Saves the project and, in the same save, its level when it changed (step 1 S6): any other save
    /// leaves a stored default row as it is.
    @discardableResult
    func updateProject(
        _ project: Project,
        from draft: ProjectEditorDraft,
        at date: Date = Date()
    ) async -> Bool {
        await perform {
            try await projectService.updateProject(
                project,
                title: draft.title,
                notes: draft.notes,
                outcome: draft.outcome,
                completionCriteria: draft.completionCriteria,
                deadline: draft.usesDeadline ? draft.deadline : nil,
                status: draft.storedValues.status,
                paceState: draft.storedValues.pace,
                lifeArea: lifeArea(for: draft.lifeAreaID),
                activityCategoryID: draft.activityCategoryID,
                planningDefault: draft.changesLevel
                    ? PlanningDefaultValues(level: draft.level.planningLevel)
                    : nil,
                at: date
            )
        }
    }

    /// Changes one thing of a project from its detail screen (2026-11-21). It is the editor's save
    /// with every other field as the project stores it, so validation, the Trust record, and the
    /// cascades of a 카테고리 or 세부 카테고리 change are the editor's. Choosing what is already stored
    /// writes nothing, so the project's version stays. A new 카테고리 drops the 세부 카테고리, as in
    /// the editor.
    @discardableResult
    func edit(
        _ project: Project,
        _ change: ProjectInPlaceEdit,
        at date: Date = Date()
    ) async -> Bool {
        let stored = self.draft(for: project)
        var draft = stored
        switch change {
        case .title(let text):
            draft.title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .lifeArea(let id):
            updateLifeAreaSelection(id, in: &draft)
        case .activityCategory(let id):
            draft.activityCategoryID = id
        case .classification(let level):
            draft.level = level
        case .deadline(let day):
            draft.usesDeadline = day != nil
            if let day { draft.deadline = day }
        case .notes(let text):
            draft.notes = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard draft != stored else { return true }
        return await updateProject(project, from: draft, at: date)
    }

    @discardableResult
    func archiveProject(_ project: Project, at date: Date = Date()) async -> Bool {
        await perform {
            try await projectService.archiveProject(project, at: date)
        }
    }

    @discardableResult
    func restoreProject(_ project: Project, at date: Date = Date()) async -> Bool {
        await perform {
            try await projectService.restoreProject(project, at: date)
        }
    }

    @discardableResult
    func permanentlyDeleteProject(_ project: Project) async -> Bool {
        await perform {
            try await projectService.permanentlyDeleteProject(project)
        }
    }

    /// Moves a 집중 or 유지 project one place up (-1) or down (1) among the projects of its
    /// classification. The store takes the whole pace in one list, so the rest of the pace keeps
    /// its places (`ProjectListLayout.reorderedPace`).
    func moveProject(
        _ project: Project,
        by offset: Int,
        at date: Date = Date()
    ) async {
        let paceState = project.paceState
        let pace = projects(in: paceState)
        guard let ids = ProjectListLayout.reorderedPace(
            pace.map(ProjectListEntry.init),
            moving: project.id,
            by: offset
        ) else {
            return
        }
        let byID = Dictionary(uniqueKeysWithValues: pace.map { ($0.id, $0) })
        let reordered = ids.compactMap { byID[$0] }
        _ = await perform {
            try await projectService.reorderProjects(reordered, in: paceState, at: date)
        }
    }

    func deletionImpact(for project: Project) -> ProjectDeletionImpact {
        do {
            return ProjectDeletionImpact(steps: try projectService.fetchSteps(in: project).count)
        } catch {
            present(error)
            return ProjectDeletionImpact(steps: 0)
        }
    }

    func clearAlert() {
        alert = nil
    }

    private func lifeArea(for id: UUID?) -> LifeArea? {
        guard let id else {
            return nil
        }
        return activeLifeAreas.first { $0.id == id }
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
            alert = ProjectAlert(message: ProjectErrorPresentation.message(for: domainError))
        } else {
            AppLogger.projects.error(
                "Failed to change Project data: \(String(describing: error), privacy: .public)"
            )
            alert = ProjectAlert(message: ProjectErrorPresentation.genericSaveFailure)
        }
    }
}
