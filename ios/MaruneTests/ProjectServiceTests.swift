import Foundation
import Testing
@testable import Marune

@MainActor
struct ProjectServiceTests {
    @Test("Project owns its ProjectStep relationship")
    func projectStepRelationship() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let project = try await service.createProject(title: "Marune", lifeArea: area)

        let step = try await service.createStep(
            in: project,
            title: "Domain Foundation",
            estimatedMinutes: 90
        )

        #expect(step.project?.id == project.id)
        #expect(try service.fetchSteps(in: project).contains(where: { $0.id == step.id }))
        #expect(try service.fetchSteps().first?.project?.id == project.id)
    }

    @Test("Legacy zero-minute Step input persists unknown V6 effort instead of zero")
    func projectStepZeroEstimateMeansUnknownEffort() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(
            context: persistence.container.mainContext,
            owner: persistence.planningOwner
        )
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(
            in: persistence.container.mainContext
        )
        let project = try await service.createProject(title: "Marune", lifeArea: area)

        let step = try await service.createStep(in: project, title: "아직 시간 미정")

        #expect(step.estimatedMinutes == nil)
        #expect(try WorkItemDomainValidator.validate(step) == .projectLinked)
    }

    @Test("Permanently deleting a Project cascades to its steps")
    func projectPermanentDeleteCascadesToSteps() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let project = try await service.createProject(title: "삭제할 프로젝트", lifeArea: area)
        _ = try await service.createStep(in: project, title: "삭제될 단계")

        try await service.archiveProject(project)
        try await service.permanentlyDeleteProject(project)

        #expect(try service.fetchProjects(scope: .all).isEmpty)
        #expect(try service.fetchSteps().isEmpty)
    }

    @Test("Archiving a Project keeps its ProjectSteps")
    func projectArchiveKeepsSteps() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let project = try await service.createProject(title: "보관할 프로젝트", lifeArea: area)
        let step = try await service.createStep(in: project, title: "유지될 단계")

        try await service.archiveProject(project)

        #expect(try service.fetchProjects(scope: .activeOnly).isEmpty)
        #expect(try service.fetchProjects(scope: .archivedOnly).map(\.id) == [project.id])
        #expect(try service.fetchSteps().map(\.id) == [step.id])
        #expect(try service.fetchSteps(in: project).contains(where: { $0.id == step.id }))
    }

    @Test("ProjectStep completion state synchronizes completedAt")
    func projectStepCompletionSynchronizesDate() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let project = try await service.createProject(title: "완료 동기화", lifeArea: area)
        let step = try await service.createStep(in: project, title: "단계")
        let completedAt = Date(timeIntervalSince1970: 8_000)
        let reopenedAt = Date(timeIntervalSince1970: 9_000)

        try await service.setStepStatus(step, to: .completed, at: completedAt)

        let completed = try #require(try service.fetchSteps().first { $0.id == step.id })
        #expect(completed.status == .completed)
        #expect(completed.completedAt == completedAt)

        try await service.setStepStatus(step, to: .inProgress, at: reopenedAt)

        let reopened = try #require(try service.fetchSteps().first { $0.id == step.id })
        #expect(reopened.status == .inProgress)
        #expect(reopened.completedAt == nil)
        #expect(reopened.updatedAt == reopenedAt)
    }

    @Test("ProjectStep rejects negative estimated minutes")
    func projectStepRejectsNegativeEstimate() async throws {
        let persistence = try PersistenceController.preview()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let project = try await service.createProject(title: "검증", lifeArea: area)

        await expectDomainError(.projectStepEstimatedMinutesMustBeNonnegative(-1)) {
            _ = try await service.createStep(
                in: project,
                title: "잘못된 단계",
                estimatedMinutes: -1
            )
        }

        #expect(try service.fetchSteps().isEmpty)
    }
}
