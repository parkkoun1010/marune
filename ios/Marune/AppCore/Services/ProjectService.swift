import Foundation
import SwiftData

/// Main-actor read facade plus UUID/DTO command bridge to the shared planning writer.
/// Managed Project values never cross into `PlanningPersistenceOwner`.
@MainActor
final class ProjectService {
    private let context: ModelContext
    private let owner: PlanningPersistenceOwner

    init(context: ModelContext, owner: PlanningPersistenceOwner) {
        self.context = context
        self.owner = owner
    }

    @discardableResult
    func createProject(
        title: String,
        notes: String? = nil,
        outcome: String? = nil,
        completionCriteria: String? = nil,
        deadline: Date? = nil,
        status: ProjectStatus = ProjectClassification.initialStored.status,
        paceState: PaceState = ProjectClassification.initialStored.pace,
        lifeArea: LifeArea? = nil,
        activityCategoryID: UUID? = nil,
        planningDefault: PlanningDefaultValues? = nil,
        at date: Date = Date()
    ) async throws -> Project {
        let receipt = try await owner.createProject(
            values: ProjectWriteValues(
                title: title,
                notes: notes,
                outcome: outcome,
                completionCriteria: completionCriteria,
                deadline: deadline,
                status: status,
                paceState: paceState,
                lifeAreaID: lifeArea?.id,
                activityCategoryID: activityCategoryID
            ),
            planningDefault: planningDefault,
            at: date
        )
        return try fetchProject(id: receipt.id)
    }

    func updateProject(
        _ project: Project,
        title: String,
        notes: String?,
        outcome: String?,
        completionCriteria: String?,
        deadline: Date?,
        status: ProjectStatus,
        paceState: PaceState,
        lifeArea: LifeArea?,
        activityCategoryID: UUID?,
        planningDefault: PlanningDefaultValues? = nil,
        at date: Date = Date()
    ) async throws {
        _ = try await owner.updateProject(
            id: project.id,
            values: ProjectWriteValues(
                title: title,
                notes: notes,
                outcome: outcome,
                completionCriteria: completionCriteria,
                deadline: deadline,
                status: status,
                paceState: paceState,
                lifeAreaID: lifeArea?.id,
                activityCategoryID: activityCategoryID
            ),
            planningDefault: planningDefault,
            at: date
        )
    }

    func archiveProject(_ project: Project, at date: Date = Date()) async throws {
        _ = try await owner.archiveProject(id: project.id, at: date)
    }

    func restoreProject(_ project: Project, at date: Date = Date()) async throws {
        _ = try await owner.restoreProject(id: project.id, at: date)
    }

    func permanentlyDeleteProject(_ project: Project) async throws {
        try await owner.deleteArchivedProject(id: project.id)
    }

    func fetchProjects(scope: ArchiveScope) throws -> [Project] {
        let context = makeReadContext()
        let sortBy = [SortDescriptor(\Project.sortOrder), SortDescriptor(\Project.createdAt)]
        switch scope {
        case .activeOnly:
            return try context.fetch(FetchDescriptor(
                predicate: #Predicate<Project> { $0.archivedAt == nil },
                sortBy: sortBy
            ))
        case .archivedOnly:
            return try context.fetch(FetchDescriptor(
                predicate: #Predicate<Project> { $0.archivedAt != nil },
                sortBy: sortBy
            ))
        case .all:
            return try context.fetch(FetchDescriptor(sortBy: sortBy))
        }
    }

    /// Each project's stored default row (step 1 S6), by project.
    func fetchPlanningDefaultRows() throws -> [UUID: ConfirmedCommitmentIntent] {
        try PlanningDefaultReader.rows(of: .project, in: makeReadContext())
    }

    func reorderProjects(
        _ orderedProjects: [Project],
        in paceState: PaceState,
        at date: Date = Date()
    ) async throws {
        try await owner.reorderProjects(
            ids: orderedProjects.map(\.id),
            paceState: paceState,
            at: date
        )
    }

    @discardableResult
    func createStep(
        in project: Project,
        title: String,
        notes: String? = nil,
        status: WorkItemStatus = .notStarted,
        estimatedMinutes: Int = 0,
        isCritical: Bool = false,
        at date: Date = Date()
    ) async throws -> ProjectStep {
        let receipt = try await owner.createProjectStep(
            projectID: project.id,
            values: ProjectStepWriteValues(
                title: title,
                notes: notes,
                status: status,
                estimatedMinutes: estimatedMinutes,
                isCritical: isCritical
            ),
            at: date
        )
        return try fetchStep(id: receipt.id)
    }

    func updateStep(
        _ step: ProjectStep,
        title: String,
        notes: String?,
        estimatedMinutes: Int,
        isCritical: Bool,
        at date: Date = Date()
    ) async throws {
        _ = try await owner.updateProjectStep(
            id: step.id,
            title: title,
            notes: notes,
            estimatedMinutes: estimatedMinutes,
            isCritical: isCritical,
            at: date
        )
    }

    func setStepStatus(
        _ step: ProjectStep,
        to status: WorkItemStatus,
        at date: Date = Date()
    ) async throws {
        _ = try await owner.setProjectStepStatus(id: step.id, status: status, at: date)
    }

    func permanentlyDeleteStep(
        _ step: ProjectStep,
        at date: Date = Date()
    ) async throws {
        try await owner.deleteProjectStep(id: step.id, at: date)
    }

    func reorderSteps(
        _ orderedSteps: [ProjectStep],
        in project: Project,
        at date: Date = Date()
    ) async throws {
        try await owner.reorderProjectSteps(
            ids: orderedSteps.map(\.id),
            projectID: project.id,
            at: date
        )
    }

    /// The active routines that belong to the project (2026-11-21), in the routine list's order.
    func fetchRoutines(linkedTo project: Project) throws -> [Routine] {
        let projectID: UUID? = project.id
        return try makeReadContext().fetch(FetchDescriptor<Routine>(
            predicate: #Predicate<Routine> { $0.projectID == projectID && $0.archivedAt == nil },
            sortBy: [SortDescriptor(\Routine.sortOrder), SortDescriptor(\Routine.createdAt)]
        ))
    }

    /// The 보호 일정 items that belong to the project (2026-11-21), without its usual-week slots.
    func fetchLifeFrames(linkedTo project: Project) throws -> [RecurringTimePatternValue] {
        let projectID: UUID? = project.id
        return try makeReadContext().fetch(FetchDescriptor<RecurringTimePattern>(
            predicate: #Predicate<RecurringTimePattern> { $0.projectID == projectID }
        )).map { try $0.value() }.filter { !$0.treatment.isUsualWeekSlot }
    }

    func fetchSteps(in project: Project) throws -> [ProjectStep] {
        let projectID = project.id
        let context = makeReadContext()
        return try context.fetch(FetchDescriptor<ProjectStep>(
            predicate: #Predicate<ProjectStep> { $0.project?.id == projectID },
            sortBy: [SortDescriptor(\ProjectStep.sortOrder), SortDescriptor(\ProjectStep.createdAt)]
        ))
    }

    func fetchSteps() throws -> [ProjectStep] {
        try makeReadContext().fetch(FetchDescriptor<ProjectStep>(
            sortBy: [SortDescriptor(\ProjectStep.sortOrder), SortDescriptor(\ProjectStep.createdAt)]
        ))
    }

    func fetchProject(id: UUID) throws -> Project {
        let id = id
        let context = makeReadContext()
        var descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 2
        let matches = try context.fetch(descriptor)
        guard matches.count == 1, let project = matches.first else {
            throw DomainValidationError.cannotModifyStepsOfArchivedProject
        }
        return project
    }

    private func fetchStep(id: UUID) throws -> ProjectStep {
        let id = id
        let context = makeReadContext()
        var descriptor = FetchDescriptor<ProjectStep>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 2
        let matches = try context.fetch(descriptor)
        guard matches.count == 1, let step = matches.first else {
            throw DomainValidationError.cannotModifyStepsOfArchivedProject
        }
        return step
    }

    private func makeReadContext() -> ModelContext {
        let readContext = ModelContext(context.container)
        readContext.autosaveEnabled = false
        return readContext
    }
}
