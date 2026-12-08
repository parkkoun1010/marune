import Observation
import OSLog
import SwiftData

@MainActor
@Observable
final class ProjectDetailViewModel {
    private(set) var project: Project
    private(set) var steps: [ProjectStep] = []
    /// The active routines and the 보호 일정 items that belong to the project (2026-11-21).
    private(set) var routines: [Routine] = []
    private(set) var lifeFrames: [RecurringTimePatternValue] = []
    var alert: ProjectAlert?

    @ObservationIgnored private let service: ProjectService

    init(
        context: ModelContext,
        project: Project,
        owner: PlanningPersistenceOwner
    ) {
        self.project = project
        service = ProjectService(context: context, owner: owner)
        refresh()
    }

    @discardableResult
    func refresh() -> Bool {
        do {
            project = try service.fetchProject(id: project.id)
            steps = try service.fetchSteps(in: project)
            routines = try service.fetchRoutines(linkedTo: project)
            lifeFrames = try service.fetchLifeFrames(linkedTo: project)
            return true
        } catch {
            present(error)
            return false
        }
    }

    @discardableResult
    func createStep(
        from draft: ProjectStepEditorDraft,
        at date: Date = Date()
    ) async -> ProjectStep? {
        do {
            let created = try await service.createStep(
                in: project,
                title: draft.title,
                notes: draft.notes,
                estimatedMinutes: draft.estimatedMinutes,
                isCritical: draft.isCritical,
                at: date
            )
            guard refresh() else { return nil }
            return steps.first { $0.id == created.id }
        } catch {
            present(error)
            return nil
        }
    }

    @discardableResult
    func updateStep(
        _ step: ProjectStep,
        from draft: ProjectStepEditorDraft,
        at date: Date = Date()
    ) async -> Bool {
        await perform {
            try await service.updateStep(
                step,
                title: draft.title,
                notes: draft.notes,
                estimatedMinutes: draft.estimatedMinutes,
                isCritical: draft.isCritical,
                at: date
            )
        }
    }

    @discardableResult
    func setStepStatus(
        _ step: ProjectStep,
        to status: WorkItemStatus,
        at date: Date = Date()
    ) async -> Bool {
        await perform {
            try await service.setStepStatus(step, to: status, at: date)
        }
    }

    @discardableResult
    func permanentlyDeleteStep(
        _ step: ProjectStep,
        at date: Date = Date()
    ) async -> Bool {
        await perform {
            try await service.permanentlyDeleteStep(step, at: date)
        }
    }

    func moveStep(_ step: ProjectStep, by offset: Int, at date: Date = Date()) async {
        var reordered = steps
        guard let index = reordered.firstIndex(where: { $0.id == step.id }) else {
            return
        }
        let destination = index + offset
        guard reordered.indices.contains(destination) else {
            return
        }
        reordered.swapAt(index, destination)
        _ = await perform {
            try await service.reorderSteps(reordered, in: project, at: date)
        }
    }

    /// The 보호 일정 rows in the order of 관리 › 보호 일정: 고정, then 유동.
    var lifeFrameRows: [LifeFrameListRow] {
        LifeFrameListPresentation.groups(lifeFrames).flatMap(\.rows)
    }

    func clearAlert() {
        alert = nil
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
                "Failed to change ProjectStep data: \(String(describing: error), privacy: .public)"
            )
            alert = ProjectAlert(message: ProjectErrorPresentation.genericSaveFailure)
        }
    }
}
