import Foundation
import SwiftData
import Testing
@testable import Marune

/// A slot of the usual week (U1, 2026-12-05, `docs/USUAL_WEEK_PLAN.md` §1.1) is time planned with, not
/// protected time: no projection, resource model, 보호 일정 list, project screen, + 일정 check, or
/// calendar row reads one as blocked time, and a 보호 일정 beside it reads as it did.
@MainActor
@Suite("Usual-week slots are not protected time")
struct UsualWeekSlotGuardTests {
    private let calendar = Phase6BTestSupport.calendar()
    /// Wednesday 2026-08-12 09:00 in Seoul.
    private let now = Phase6BTestSupport.now

    private struct Items {
        let area: LifeArea
        let project: Project
        let routine: Routine
        let task: WorkItem
    }

    /// A 보호 일정 item at 12:00 and a slot of each kind after it, every day.
    private func patterns(_ items: Items) throws -> (frame: RecurringTimePatternValue, slots: [RecurringTimePatternValue]) {
        let everyDay = try RecurringWeekdaySet(bitmask: 0x7f)
        func value(
            _ label: String,
            _ treatment: RecurringTimePatternTreatment,
            kind: RecurringTimePatternKind = .custom,
            _ shape: RecurringLocalTimeShape,
            projectID: UUID? = nil,
            routineID: UUID? = nil,
            workItemID: UUID? = nil
        ) throws -> RecurringTimePatternValue {
            try RecurringTimePatternValue(
                label: label, kind: kind, weekdays: everyDay, timeShape: shape, treatment: treatment,
                origin: .manual, projectID: projectID, routineID: routineID, workItemID: workItemID,
                createdAt: now
            )
        }
        let frame = try value(
            "점심 약속", .unavailable, kind: .fixedCommitment, .fixed(startMinute: 12 * 60, durationMinutes: 60),
            projectID: items.project.id
        )
        let slots = [
            try value("운동", .usualFixed, .fixed(startMinute: 14 * 60, durationMinutes: 60), routineID: items.routine.id),
            try value("자료 조사", .usualShortenable, .fixed(startMinute: 15 * 60, durationMinutes: 60), workItemID: items.task.id),
            try value("졸업", .usualFixed, .fixed(startMinute: 16 * 60, durationMinutes: 60), projectID: items.project.id),
            try value("자유", .usualFree, .flexibleProtected(
                windowStartMinute: 18 * 60, windowLengthMinutes: 120, requiredProtectedMinutes: 60
            )),
            try value("완충", .usualBuffer, .fixed(startMinute: 21 * 60, durationMinutes: 60)),
        ]
        return (frame, slots)
    }

    private func makeItems(in context: ModelContext) throws -> Items {
        let area = LifeArea(name: "학업", createdAt: now)
        let project = Project(title: "졸업", status: .active, paceState: .frontline, lifeArea: area, createdAt: now)
        let routine = Routine(
            title: "운동", normalMinutes: 60, reducedMinutes: 60, minimumMinutes: 60,
            targetOccurrencesPerWeek: 3, lifeArea: area, createdAt: now
        )
        let task = WorkItem(title: "자료 조사", estimatedMinutes: 60, project: project, createdAt: now)
        context.insert(area)
        context.insert(project)
        context.insert(routine)
        context.insert(task)
        try context.save()
        return Items(area: area, project: project, routine: routine, task: task)
    }

    private func time(_ hour: Int) -> Date {
        calendar.startOfDay(for: now).addingTimeInterval(Double(hour * 3_600))
    }

    @Test("No slot projects to a constraint or a resource window, and the 보호 일정 beside them reads as before")
    func slotsAreNeverBlockedTime() throws {
        let persistence = try PersistenceController.preview()
        let (frame, slots) = try patterns(makeItems(in: persistence.container.mainContext))
        let horizon = try PlanningTimeInterval(start: time(0), end: time(48))
        let projector = RecurringTimePatternProjector()
        #expect(try projector.project(slots, within: horizon, calendar: calendar).isEmpty)
        let alone = try projector.project([frame], within: horizon, calendar: calendar)
        #expect(!alone.isEmpty)
        #expect(try projector.project([frame] + slots, within: horizon, calendar: calendar) == alone)

        func model(_ patterns: [RecurringTimePatternValue]) throws -> ResourceModel {
            try ResourceModelBuilder(calendar: calendar).build(from: PlanningSnapshot(
                capturedAt: now, horizon: Phase6BTestSupport.horizon,
                revision: PlanningRevision(fingerprint: "usual-week-slots"),
                projects: [], projectSteps: [], routines: [], scheduledBlocks: [], executions: [],
                externalEvents: [], recurringTimePatterns: patterns, intentInputs: []
            ))
        }
        let withSlots = try model([frame] + slots)
        let withoutSlots = try model([frame])
        #expect(!withoutSlots.windows.isEmpty)
        #expect(withSlots.windows == withoutSlots.windows)
        #expect(withSlots.flexibleProtectedCapacities == withoutSlots.flexibleProtectedCapacities)
        #expect(withSlots.blockingRecurringConstraints == withoutSlots.blockingRecurringConstraints)
    }

    @Test("The 보호 일정 list, a project's 보호 일정, and the calendar's rows leave slots out")
    func readersOfProtectedTimeLeaveSlotsOut() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let items = try makeItems(in: context)
        let (frame, slots) = try patterns(items)
        for value in [frame] + slots { context.insert(RecurringTimePattern(value)) }
        try context.save()
        let owner = persistence.planningOwner

        #expect(try await owner.fetchRecurringTimePatterns().map(\.id) == [frame.id])
        let projectService = ProjectService(context: context, owner: owner)
        #expect(try projectService.fetchLifeFrames(linkedTo: items.project).map(\.id) == [frame.id])
        let now = now
        let source = ScheduleCalendarDataSource(scheduleStore: owner, calendar: calendar, now: { now })
        let rows = try #require(try await source.fetchRecurringItems?(
            DateInterval(start: time(0), end: time(24)), calendar
        ))
        #expect(rows.map(\.patternID) == [frame.id])
    }

    @Test("+ 일정 over a slot asks and refuses nothing, and over a 보호 일정 it does")
    func directAddOverASlot() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let items = try makeItems(in: context)
        let (frame, slots) = try patterns(items)
        for value in [frame] + slots { context.insert(RecurringTimePattern(value)) }
        try context.save()
        let owner = persistence.planningOwner
        let values = WorkItemWriteValues(
            title: "병원", notes: nil, status: .notStarted, estimatedMinutes: nil, isCritical: false,
            deadline: .none, placement: .standalone(lifeAreaID: items.area.id)
        )
        func schedule(_ hour: Int, minutes: Int = 60) -> DirectScheduleWriteValues {
            DirectScheduleWriteValues(
                plannedStart: time(hour), plannedEnd: time(hour).addingTimeInterval(Double(minutes * 60)),
                timeZoneIdentifier: calendar.timeZone.identifier
            )
        }
        func conflictContext(for schedule: DirectScheduleWriteValues) async throws -> DirectScheduleConflictContext {
            let service = PlanningSnapshotService(sourceReader: owner, calendar: calendar)
            let scope = try service.makeRevisionScope(
                now: now,
                horizon: DirectAddConflictHorizon.interval(for: schedule, now: now, calendar: calendar),
                entityLimit: 100
            )
            let snapshot = try await service.makeSnapshot(scope: scope)
            return DirectScheduleConflictContext(
                snapshot: snapshot, revisionScope: scope, persistenceRevision: snapshot.revision
            )
        }

        // The 보호 일정 at 12:00 is asked about, as before.
        guard case .review(let review) = try await owner.submitDirectScheduledWorkItem(
            workItem: values, schedule: schedule(12), conflictContext: try await conflictContext(for: schedule(12)),
            calendar: calendar, at: now
        ) else {
            Issue.record("A 보호 일정 must be asked about")
            return
        }
        #expect(review.overlappedLifeFrames.map(\.patternID) == [frame.id])

        // Each fixed slot's hour is saved at once.
        for hour in [14, 15, 16, 21] {
            guard case .saved = try await owner.submitDirectScheduledWorkItem(
                workItem: values, schedule: schedule(hour),
                conflictContext: try await conflictContext(for: schedule(hour)),
                calendar: calendar, at: now
            ) else {
                Issue.record("A slot at \(hour):00 must not be asked about")
                continue
            }
        }
        // The check made from the store alone refuses the 보호 일정, and does not keep 꼭 쉬는 시간 in the
        // 자유 slot's window: 90 minutes of its 120 are taken, and nothing is asked.
        let empty = PlanningSnapshot(
            capturedAt: now, horizon: DateInterval(start: time(0), end: time(24)),
            revision: PlanningRevision(rawValue: "usual-week-slots"), projects: [], projectSteps: [], routines: [],
            scheduledBlocks: [], executions: [], externalEvents: [], recurringTimePatterns: [], intentInputs: []
        )
        await #expect(throws: DirectAddMutationError.scheduleConflict(.exactReality)) {
            _ = try await owner.createDirectScheduledWorkItem(
                workItem: values, schedule: schedule(12), conflictSnapshot: empty, calendar: calendar, at: now
            )
        }
        _ = try await owner.createDirectScheduledWorkItem(
            workItem: values, schedule: schedule(18, minutes: 90), conflictSnapshot: empty, calendar: calendar, at: now
        )
    }
}
