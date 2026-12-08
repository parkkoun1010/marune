import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct ScheduleCreationTests {
    @Test("Marune fixed and flexible work use deterministic defaults")
    func internalDefaultsAndApproval() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let approvedAt = ScheduleTestSupport.baseDate.addingTimeInterval(10)
        let fixed = try await actor.createMaruneFixedBlock(
            ScheduleTestSupport.blockDraft(title: "고정"),
            at: approvedAt
        )
        let flexible = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "유동"),
            at: approvedAt
        )
        #expect(fixed.kind == .maruneFixed)
        #expect(fixed.constraint == .hard)
        #expect(fixed.availability == .busy)
        #expect(fixed.isUserLocked)
        #expect(fixed.approvalSource == .directUser)
        #expect(fixed.approvedAt == approvedAt)
        #expect(flexible.kind == .flexibleWork)
        #expect(flexible.constraint == .flexible)
        #expect(!flexible.isUserLocked)
        #expect(flexible.approvedAt == approvedAt)
    }

    @Test("Every supported life block kind is created without details")
    func lifeBlockKinds() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let kinds: [ScheduledBlockKind] = [
            .sleep, .meal, .transit, .lifeMaintenance, .recovery, .intentionalBuffer,
        ]
        for (index, kind) in kinds.enumerated() {
            let block = try await actor.createLifeBlock(
                kind: kind,
                draft: ScheduleTestSupport.blockDraft(
                    title: kind.rawValue,
                    start: ScheduleTestSupport.baseDate.addingTimeInterval(Double(index * 4_000))
                )
            )
            #expect(block.kind == kind)
            #expect(block.constraint == .protected)
            #expect(block.blocksPlanning)
            #expect(block.routineOccurrence == nil)
            #expect(block.projectWorkBlock == nil)
            #expect(!block.hasExternalEventLink)
        }
    }

    @Test("Apple and derived kinds cannot enter through internal creation")
    func unsupportedCreationKinds() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        await expectScheduleError(.appleFixedRequiresImportService) {
            _ = try await actor.createLifeBlock(
                kind: .appleFixed,
                draft: ScheduleTestSupport.blockDraft()
            )
        }
        await expectScheduleError(.unsupportedInternalBlockKind(.routineOccurrence)) {
            _ = try await actor.createLifeBlock(
                kind: .routineOccurrence,
                draft: ScheduleTestSupport.blockDraft()
            )
        }
    }

    @Test("Routine variants produce exact immutable snapshots and classification")
    func routineVariantSnapshots() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let cases: [(RoutineDurationVariant, Int)] = [(.normal, 30), (.reduced, 20), (.minimum, 10)]
        for (index, item) in cases.enumerated() {
            let snapshot = try await actor.createRoutineOccurrenceBlock(
                ScheduleTestSupport.routineDraft(
                    routineID: origin.routineID,
                    variant: item.0,
                    start: ScheduleTestSupport.baseDate.addingTimeInterval(Double(index * 4_000)),
                    minutes: item.1
                )
            )
            #expect(snapshot.kind == .routineOccurrence)
            #expect(snapshot.title == "아침 루틴")
            #expect(snapshot.estimatedMinutes == item.1)
            #expect(snapshot.lifeAreaID == origin.lifeAreaID)
            #expect(snapshot.activityCategoryID == origin.categoryID)
            #expect(snapshot.routineOccurrence?.routineIDSnapshot == origin.routineID)
            #expect(snapshot.routineOccurrence?.durationVariant == item.0)
            #expect(snapshot.routineOccurrence?.plannedMinutesSnapshot == item.1)
        }
    }

    @Test("Routine duration mismatch, missing, and archived origins are rejected")
    func routineOriginValidation() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let context = persistence.container.mainContext
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let routine = try #require(
            try routineService.fetchRoutines(scope: .all).first { $0.id == origin.routineID }
        )
        try await routineService.archiveRoutine(routine)
        let actor = ScheduleTestSupport.makeActor(persistence)
        await expectScheduleError(.cannotCreateOccurrenceFromArchivedRoutine) {
            _ = try await actor.createRoutineOccurrenceBlock(
                ScheduleTestSupport.routineDraft(routineID: origin.routineID)
            )
        }
        let missing = UUID()
        await expectScheduleError(.routineNotFound(missing)) {
            _ = try await actor.createRoutineOccurrenceBlock(
                ScheduleTestSupport.routineDraft(routineID: missing)
            )
        }

        let activePersistence = try ScheduleTestSupport.makePersistence()
        let activeOrigin = try await ScheduleTestSupport.seedOrigins(in: activePersistence)
        let activeActor = ScheduleTestSupport.makeActor(activePersistence)
        await expectScheduleError(.routineOccurrenceDurationMismatch(expectedMinutes: 30)) {
            _ = try await activeActor.createRoutineOccurrenceBlock(
                ScheduleTestSupport.routineDraft(
                    routineID: activeOrigin.routineID,
                    minutes: 29
                )
            )
        }
    }

    /// Since 2026-11-27 a routine's name is the one change that reaches its existing occurrences: 박건's
    /// rule that a rename reaches every block of the item replaces, for names, item 74 of DECISIONS.md.
    @Test("A routine's rename reaches its existing occurrences; its other changes and its deletion do not rewrite them")
    func routineSnapshotStabilityAndDeletion() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let block = try await actor.createRoutineOccurrenceBlock(
            ScheduleTestSupport.routineDraft(routineID: origin.routineID)
        )
        let context = persistence.container.mainContext
        let service = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let routine = try #require(
            try service.fetchRoutines(scope: .all).first { $0.id == origin.routineID }
        )
        try await service.updateRoutine(
            routine,
            title: "바뀐 루틴",
            notes: nil,
            paceState: routine.paceState,
            normalMinutes: 40,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 5,
            lifeArea: routine.lifeArea,
            activityCategory: routine.activityCategory
        )
        let changed = try await actor.fetchBlock(id: block.id)
        #expect(changed.title == "바뀐 루틴")
        #expect(changed.routineOccurrence?.titleSnapshot == "바뀐 루틴")
        #expect(changed.routineOccurrence?.plannedMinutesSnapshot == 30)
        try await service.archiveRoutine(routine)
        try await service.permanentlyDeleteRoutine(routine)
        let preserved = try await actor.fetchBlock(id: block.id)
        #expect(preserved.routineOccurrence?.routineIDSnapshot == origin.routineID)
        #expect(preserved.routineOccurrence?.titleSnapshot == "바뀐 루틴")
    }

    @Test("Project work captures origin snapshots and permits split allocation")
    func projectSnapshotsAndSplits() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let first = try await actor.createProjectWorkBlock(
            ScheduleTestSupport.projectDraft(stepID: origin.projectStepID, minutes: 30)
        )
        let second = try await actor.createProjectWorkBlock(
            ScheduleTestSupport.projectDraft(
                stepID: origin.projectStepID,
                start: ScheduleTestSupport.baseDate.addingTimeInterval(4_000),
                minutes: 70
            )
        )
        #expect(first.projectWorkBlock?.projectIDSnapshot == origin.projectID)
        #expect(first.projectWorkBlock?.projectStepIDSnapshot == origin.projectStepID)
        #expect(first.projectWorkBlock?.projectTitleSnapshot == "중요 프로젝트")
        #expect(first.projectWorkBlock?.stepTitleSnapshot == "첫 단계")
        #expect(first.projectWorkBlock?.allocatedMinutesSnapshot == 30)
        #expect(second.projectWorkBlock?.allocatedMinutesSnapshot == 70)
    }

    @Test("Project work rejects invalid duration and unavailable Steps")
    func projectWorkValidation() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        await expectScheduleError(.allocatedMinutesMustBePositive) {
            _ = try await actor.createProjectWorkBlock(
                ScheduleTestSupport.projectDraft(stepID: origin.projectStepID, minutes: 0)
            )
        }
        let mismatch = ProjectWorkBlockDraft(
            projectStepID: origin.projectStepID,
            allocatedMinutes: 30,
            plannedStart: ScheduleTestSupport.baseDate,
            plannedEnd: ScheduleTestSupport.baseDate.addingTimeInterval(29 * 60)
        )
        await expectScheduleError(.projectWorkBlockDurationMismatch(expectedMinutes: 30)) {
            _ = try await actor.createProjectWorkBlock(mismatch)
        }

        for status in [WorkItemStatus.completed, .excluded, .blocked] {
            let statusPersistence = try ScheduleTestSupport.makePersistence()
            let statusOrigin = try await ScheduleTestSupport.seedOrigins(
                in: statusPersistence,
                stepStatus: status
            )
            let statusActor = ScheduleTestSupport.makeActor(statusPersistence)
            await expectScheduleError(.cannotCreateWorkBlockForUnavailableStep) {
                _ = try await statusActor.createProjectWorkBlock(
                    ScheduleTestSupport.projectDraft(stepID: statusOrigin.projectStepID)
                )
            }
        }
    }

    @Test("Project work derives and enforces the live typed WorkItem deadline")
    func projectWorkDeadlineAuthority() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let context = persistence.container.mainContext
        let workItemID = origin.projectStepID
        var descriptor = FetchDescriptor<WorkItem>(
            predicate: #Predicate<WorkItem> { $0.id == workItemID }
        )
        descriptor.fetchLimit = 1
        let item = try #require(try context.fetch(descriptor).first)
        let boundary = ScheduleTestSupport.baseDate.addingTimeInterval(20 * 60)
        item.deadline = .exactDateTime(boundary)
        item.project?.deadline = ScheduleTestSupport.baseDate.addingTimeInterval(25 * 60)
        try context.save()

        let actor = ScheduleTestSupport.makeActor(persistence)
        let accepted = try await actor.createProjectWorkBlock(ProjectWorkBlockDraft(
            projectStepID: origin.projectStepID,
            allocatedMinutes: 10,
            plannedStart: ScheduleTestSupport.baseDate,
            plannedEnd: ScheduleTestSupport.baseDate.addingTimeInterval(10 * 60),
            deadline: ScheduleTestSupport.baseDate.addingTimeInterval(10_000)
        ))
        #expect(accepted.deadline == boundary)

        await expectScheduleError(.projectWorkBlockExceedsDeadline(workItemID)) {
            _ = try await actor.createProjectWorkBlock(ProjectWorkBlockDraft(
                projectStepID: origin.projectStepID,
                allocatedMinutes: 30,
                plannedStart: ScheduleTestSupport.baseDate,
                plannedEnd: ScheduleTestSupport.baseDate.addingTimeInterval(30 * 60)
            ))
        }
    }

    @Test("Archived Project and missing ProjectStep reject new work")
    func projectOriginAvailability() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let context = persistence.container.mainContext
        let service = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let project = try #require(
            try service.fetchProjects(scope: .all).first { $0.id == origin.projectID }
        )
        try await service.archiveProject(project)
        let actor = ScheduleTestSupport.makeActor(persistence)
        await expectScheduleError(.cannotCreateWorkBlockFromArchivedProject) {
            _ = try await actor.createProjectWorkBlock(
                ScheduleTestSupport.projectDraft(stepID: origin.projectStepID)
            )
        }
        let missing = UUID()
        await expectScheduleError(.projectStepNotFound(missing)) {
            _ = try await actor.createProjectWorkBlock(
                ScheduleTestSupport.projectDraft(stepID: missing)
            )
        }
    }

    @Test("Project deletion preserves the planned work snapshot")
    func projectDeletionPreservesWorkSnapshot() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let block = try await actor.createProjectWorkBlock(
            ScheduleTestSupport.projectDraft(stepID: origin.projectStepID)
        )
        let context = persistence.container.mainContext
        let service = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let project = try #require(
            try service.fetchProjects(scope: .all).first { $0.id == origin.projectID }
        )
        try await service.archiveProject(project)
        try await service.permanentlyDeleteProject(project)
        let preserved = try await actor.fetchBlock(id: block.id)
        #expect(preserved.projectWorkBlock?.projectIDSnapshot == origin.projectID)
        #expect(preserved.projectWorkBlock?.projectStepIDSnapshot == origin.projectStepID)
        #expect(preserved.projectWorkBlock?.stepTitleSnapshot == "첫 단계")
    }
}
