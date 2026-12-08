import Foundation
import SwiftData
import Testing
@testable import Marune

struct ScheduleOriginFixture: Sendable {
    let lifeAreaID: UUID
    let categoryID: UUID
    let routineID: UUID
    let projectID: UUID
    let projectStepID: UUID
}

@MainActor
enum ScheduleTestSupport {
    static let baseDate = Date(timeIntervalSince1970: 1_800_000_000)

    static func makePersistence() throws -> PersistenceController {
        try PersistenceController.preview()
    }

    static func makeActor(
        _ persistence: PersistenceController,
        beforeSave: ScheduleStoreActor.BeforeSaveHook? = nil
    ) -> ScheduleStoreActor {
        if beforeSave == nil {
            return persistence.planningOwner
        }
        return ScheduleStoreActor(
            modelContainer: persistence.container,
            beforeSave: beforeSave
        )
    }

    static func seedOrigins(
        in persistence: PersistenceController,
        stepStatus: WorkItemStatus = .notStarted
    ) async throws -> ScheduleOriginFixture {
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let projectService = ProjectService(context: context, owner: persistence.planningOwner)
        let routineService = RoutineService(context: context, owner: persistence.planningOwner)
        let area = try lifeService.createLifeArea(name: "일정 영역", at: baseDate)
        let category = try lifeService.createActivityCategory(
            name: "일정 분류",
            lifeArea: area,
            at: baseDate
        )
        let routine = try await routineService.createRoutine(
            title: "아침 루틴",
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 5,
            lifeArea: area,
            activityCategory: category,
            at: baseDate
        )
        let project = try await projectService.createProject(
            title: "중요 프로젝트",
            lifeArea: area,
            at: baseDate
        )
        let step = try await projectService.createStep(
            in: project,
            title: "첫 단계",
            status: stepStatus,
            estimatedMinutes: 90,
            at: baseDate
        )
        return ScheduleOriginFixture(
            lifeAreaID: area.id,
            categoryID: category.id,
            routineID: routine.id,
            projectID: project.id,
            projectStepID: step.id
        )
    }

    static func blockDraft(
        title: String = "집중 작업",
        start: Date = baseDate,
        minutes: Int = 60,
        notes: String? = nil,
        location: String? = nil,
        timeSemantics: ScheduleTimeSemantics = .absolute,
        availability: ScheduleAvailability? = nil,
        constraint: ScheduleConstraint? = nil,
        timeZoneIdentifier: String? = nil,
        allDayStartDateKey: String? = nil,
        allDayEndDateKey: String? = nil,
        earliestStart: Date? = nil,
        latestEnd: Date? = nil,
        isUserLocked: Bool? = nil,
        blocksPlanningOverride: Bool? = nil,
        lifeAreaID: UUID? = nil,
        activityCategoryID: UUID? = nil
    ) -> ScheduleBlockDraft {
        ScheduleBlockDraft(
            title: title,
            notes: notes,
            location: location,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(Double(minutes * 60)),
            estimatedMinutes: minutes,
            timeSemantics: timeSemantics,
            availability: availability,
            constraint: constraint,
            timeZoneIdentifier: timeZoneIdentifier,
            allDayStartDateKey: allDayStartDateKey,
            allDayEndDateKey: allDayEndDateKey,
            earliestStart: earliestStart,
            latestEnd: latestEnd,
            isUserLocked: isUserLocked,
            blocksPlanningOverride: blocksPlanningOverride,
            lifeAreaID: lifeAreaID,
            activityCategoryID: activityCategoryID
        )
    }

    static func routineDraft(
        routineID: UUID,
        variant: RoutineDurationVariant = .normal,
        start: Date = baseDate,
        minutes: Int = 30
    ) -> RoutineOccurrenceBlockDraft {
        RoutineOccurrenceBlockDraft(
            routineID: routineID,
            durationVariant: variant,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(Double(minutes * 60))
        )
    }

    static func projectDraft(
        stepID: UUID,
        start: Date = baseDate,
        minutes: Int = 30
    ) -> ProjectWorkBlockDraft {
        ProjectWorkBlockDraft(
            projectStepID: stepID,
            allocatedMinutes: minutes,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(Double(minutes * 60))
        )
    }
}

@MainActor
func expectScheduleError(
    _ expected: ScheduleServiceError,
    _ operation: () async throws -> Void
) async {
    do {
        try await operation()
        Issue.record("Expected ScheduleServiceError: \(expected)")
    } catch let error as ScheduleServiceError {
        #expect(error == expected)
    } catch {
        Issue.record("Unexpected error: \(error)")
    }
}

func requireSendable<T: Sendable>(_: T.Type) {}
