import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("LifeArea invariant write authority")
struct LifeAreaInvariantWriteAuthorityTests {
    private let now = Date(timeIntervalSinceReferenceDate: 810_100_000)

    @Test("Project create and confirmed edit require an existing active Area")
    func projectWriteBoundary() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let active = try lifeService.createLifeArea(name: "활성")
        let archived = try lifeService.createLifeArea(name: "보관")
        try lifeService.archiveLifeArea(archived)

        await expectDomainError(.projectLifeAreaRequired) {
            _ = try await persistence.planningOwner.createProject(
                values: projectValues(lifeAreaID: nil), at: now
            )
        }
        await expectDomainError(.cannotAssignProjectToArchivedLifeArea) {
            _ = try await persistence.planningOwner.createProject(
                values: projectValues(lifeAreaID: UUID()), at: now
            )
        }
        await expectDomainError(.cannotAssignProjectToArchivedLifeArea) {
            _ = try await persistence.planningOwner.createProject(
                values: projectValues(lifeAreaID: archived.id), at: now
            )
        }

        let receipt = try await persistence.planningOwner.createProject(
            values: projectValues(lifeAreaID: active.id), at: now
        )
        await expectDomainError(.projectLifeAreaRequired) {
            _ = try await persistence.planningOwner.updateProject(
                id: receipt.id,
                values: projectValues(title: "바뀌면 안 됨", lifeAreaID: nil),
                at: now.addingTimeInterval(1)
            )
        }

        let project = try #require(context.fetch(FetchDescriptor<Project>()).first)
        #expect(project.title == "프로젝트")
        #expect(project.lifeArea?.id == active.id)
    }

    @Test("Routine create and confirmed edit require an existing active Area")
    func routineWriteBoundary() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let active = try lifeService.createLifeArea(name: "건강")
        let archived = try lifeService.createLifeArea(name: "보관")
        try lifeService.archiveLifeArea(archived)

        await expectDomainError(.routineLifeAreaRequired) {
            _ = try await persistence.planningOwner.createRoutine(
                values: routineValues(lifeAreaID: nil), at: now
            )
        }
        await expectDomainError(.cannotAssignRoutineToArchivedLifeArea) {
            _ = try await persistence.planningOwner.createRoutine(
                values: routineValues(lifeAreaID: UUID()), at: now
            )
        }
        await expectDomainError(.cannotAssignRoutineToArchivedLifeArea) {
            _ = try await persistence.planningOwner.createRoutine(
                values: routineValues(lifeAreaID: archived.id), at: now
            )
        }

        let receipt = try await persistence.planningOwner.createRoutine(
            values: routineValues(lifeAreaID: active.id), at: now
        )
        await expectDomainError(.routineLifeAreaRequired) {
            _ = try await persistence.planningOwner.updateRoutine(
                id: receipt.id,
                values: routineValues(title: "바뀌면 안 됨", lifeAreaID: nil),
                at: now.addingTimeInterval(1)
            )
        }

        let routine = try #require(context.fetch(FetchDescriptor<Routine>()).first)
        #expect(routine.title == "루틴")
        #expect(routine.lifeArea?.id == active.id)
    }

    @Test("First Run rejects an Area-less structure without partial writes")
    func firstRunStructureIsAtomic() async throws {
        let persistence = try PersistenceController.preview()
        let draft = FirstRunLifeStructureDraft(
            areas: [FirstRunAreaDraft(id: "area", name: "건강", symbolName: "heart")],
            projects: [FirstRunProjectDraft(
                id: "project", title: "목표", areaDraftID: "area", existingAreaID: nil
            )],
            routines: [FirstRunRoutineDraft(
                id: "routine", title: "루틴", target: .desired(3),
                areaDraftID: nil, existingAreaID: nil
            )]
        )

        do {
            _ = try await persistence.planningOwner.confirmFirstRunLifeStructure(
                draft, at: now
            )
            Issue.record("Expected First Run to reject an unresolved Routine Area.")
        } catch let error as FirstRunAuthorityError {
            #expect(error == .invalidRoutine)
        }

        let context = persistence.container.mainContext
        #expect(try context.fetchCount(FetchDescriptor<LifeArea>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Project>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Routine>()) == 0)
    }

    private func projectValues(
        title: String = "프로젝트",
        lifeAreaID: UUID?
    ) -> ProjectWriteValues {
        ProjectWriteValues(
            title: title,
            notes: nil,
            outcome: nil,
            completionCriteria: nil,
            deadline: nil,
            status: .active,
            paceState: .frontline,
            lifeAreaID: lifeAreaID,
            activityCategoryID: nil
        )
    }

    private func routineValues(
        title: String = "루틴",
        lifeAreaID: UUID?
    ) -> RoutineWriteValues {
        RoutineWriteValues(
            title: title,
            notes: nil,
            paceState: .maintenance,
            normalMinutes: nil,
            reducedMinutes: nil,
            minimumMinutes: nil,
            targetOccurrencesPerWeek: 3,
            lifeAreaID: lifeAreaID,
            activityCategoryID: nil
        )
    }
}
