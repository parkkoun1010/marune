import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct ScheduleExecutionInvariantTests {
    @Test("Duration-bound derived blocks reject all-day creation")
    func derivedCreationRejectsAllDay() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let start = ScheduleTestSupport.baseDate

        await expectScheduleError(.durationBoundBlockCannotBeAllDay) {
            _ = try await actor.createRoutineOccurrenceBlock(
                RoutineOccurrenceBlockDraft(
                    routineID: origin.routineID,
                    durationVariant: .normal,
                    plannedStart: start,
                    plannedEnd: start.addingTimeInterval(1_800),
                    timeSemantics: .allDay,
                    allDayStartDateKey: "2028-02-29",
                    allDayEndDateKey: "2028-03-01"
                )
            )
        }
        await expectScheduleError(.durationBoundBlockCannotBeAllDay) {
            _ = try await actor.createProjectWorkBlock(
                ProjectWorkBlockDraft(
                    projectStepID: origin.projectStepID,
                    allocatedMinutes: 30,
                    plannedStart: start,
                    plannedEnd: start.addingTimeInterval(1_800),
                    timeSemantics: .allDay,
                    allDayStartDateKey: "2028-02-29",
                    allDayEndDateKey: "2028-03-01"
                )
            )
        }
    }

    @Test("Derived update and supersede reject all-day values")
    func derivedMutationRejectsAllDay() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let occurrence = try await actor.createRoutineOccurrenceBlock(
            ScheduleTestSupport.routineDraft(routineID: origin.routineID)
        )
        let start = ScheduleTestSupport.baseDate.addingTimeInterval(4_000)
        let allDay = DerivedScheduleBlockEditDraft(
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(1_800),
            constraint: .protected,
            timeSemantics: .allDay,
            allDayStartDateKey: "2028-02-29",
            allDayEndDateKey: "2028-03-01"
        )
        await expectScheduleError(.durationBoundBlockCannotBeAllDay) {
            _ = try await actor.updateDerivedBlock(
                id: occurrence.id,
                expectedUpdatedAt: occurrence.updatedAt,
                draft: allDay
            )
        }
        await expectScheduleError(.durationBoundBlockCannotBeAllDay) {
            _ = try await actor.supersedeDerivedBlock(
                id: occurrence.id,
                expectedUpdatedAt: occurrence.updatedAt,
                replacement: allDay
            )
        }
        #expect(try await actor.fetchBlock(id: occurrence.id) == occurrence)
    }

    @Test("Stored all-day derived data is rejected as a typed violation")
    func storedDerivedAllDayIsRejected() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let start = ScheduleTestSupport.baseDate
        let block = ScheduledBlock(
            title: "잘못된 종일 루틴",
            kind: .routineOccurrence,
            timeSemantics: .allDay,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(1_800),
            estimatedMinutes: 30,
            isAllDay: true,
            allDayStartDateKey: "2028-02-29",
            allDayEndDateKey: "2028-03-01"
        )
        let detail = RoutineOccurrence(
            titleSnapshot: "잘못된 종일 루틴",
            plannedMinutesSnapshot: 30,
            scheduledBlock: block
        )
        context.insert(block)
        context.insert(detail)
        try context.save()

        let actor = ScheduleTestSupport.makeActor(persistence)
        await expectScheduleError(.durationBoundBlockCannotBeAllDay) {
            _ = try await actor.fetchBlock(id: block.id)
        }
    }

    @Test("Project work is allowed for every Project that is not 완료")
    func projectStatusGate() async throws {
        // 집중, 유지, and every stored form of 보류: 예정, 일시 중지, 중단, and an active project at rest.
        let open: [(ProjectStatus, PaceState)] = [
            (.active, .frontline), (.active, .maintenance), (.active, .dormant),
            (.planned, .maintenance), (.paused, .frontline), (.cancelled, .maintenance),
        ]
        for (status, pace) in open {
            let fixture = try await makeProjectFixture(status: status, pace: pace)
            let actor = ScheduleTestSupport.makeActor(fixture.persistence)
            let block = try await actor.createProjectWorkBlock(
                ScheduleTestSupport.projectDraft(stepID: fixture.stepID)
            )
            #expect(block.kind == .projectStepWork, "\(status) \(pace)")
        }

        for pace in PaceState.allCases {
            let fixture = try await makeProjectFixture(status: .completed, pace: pace)
            let actor = ScheduleTestSupport.makeActor(fixture.persistence)
            await expectScheduleError(.cannotCreateWorkBlockForInactiveProject(.completed)) {
                _ = try await actor.createProjectWorkBlock(
                    ScheduleTestSupport.projectDraft(stepID: fixture.stepID)
                )
            }
        }
    }

    @Test("Derived duration compares rounded whole seconds")
    func wholeSecondDurationRule() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let start = ScheduleTestSupport.baseDate
        let accepted = try await actor.createRoutineOccurrenceBlock(
            RoutineOccurrenceBlockDraft(
                routineID: origin.routineID,
                durationVariant: .normal,
                plannedStart: start,
                plannedEnd: start.addingTimeInterval(1_800.4)
            )
        )
        #expect(accepted.routineOccurrence?.plannedMinutesSnapshot == 30)

        await expectScheduleError(.routineOccurrenceDurationMismatch(expectedMinutes: 30)) {
            _ = try await actor.createRoutineOccurrenceBlock(
                RoutineOccurrenceBlockDraft(
                    routineID: origin.routineID,
                    durationVariant: .normal,
                    plannedStart: start.addingTimeInterval(4_000),
                    plannedEnd: start.addingTimeInterval(4_000 + 1_801)
                )
            )
        }
    }

    @Test("Cancelled block returns idempotently even with a stale version")
    func cancelledBlockIgnoresStaleRetryVersion() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let original = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "멱등 취소")
        )
        let cancelledAt = original.updatedAt.addingTimeInterval(10)
        let cancelled = try await actor.cancelBlock(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            at: cancelledAt
        )
        let retried = try await actor.cancelBlock(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            at: cancelledAt.addingTimeInterval(100)
        )
        #expect(retried == cancelled)
    }

    private func makeProjectFixture(
        status: ProjectStatus,
        pace: PaceState = .maintenance
    ) async throws -> (persistence: PersistenceController, stepID: UUID) {
        let persistence = try ScheduleTestSupport.makePersistence()
        let service = ProjectService(context: persistence.container.mainContext, owner: persistence.planningOwner)
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: persistence.container.mainContext)
        let project = try await service.createProject(
            title: "상태 프로젝트",
            status: status,
            paceState: pace,
            lifeArea: area
        )
        let step = try await service.createStep(in: project, title: "상태 단계", estimatedMinutes: 30)
        return (persistence, step.id)
    }
}
