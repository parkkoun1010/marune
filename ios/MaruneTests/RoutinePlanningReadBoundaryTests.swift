import Foundation
import SwiftData
import Testing
@testable import Marune

private enum RoutineMultiWeekTestSupport {
    static func uuid(_ value: Int, prefix: String = "81") -> UUID {
        UUID(uuidString: String(format: "%@000000-0000-0000-0000-%012d", prefix, value))!
    }
}

@MainActor
@Suite("Phase 5D-1 bounded planning read")
struct RoutinePlanningReadBoundaryTests {
    @Test("Sunday read includes next-week Friday Routine coverage inside bounded lookahead")
    func fridayReadCoverage() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let sunday = PlanningTestSupport.date(year: 2026, month: 8, day: 16, hour: 20)
        let friday = PlanningTestSupport.date(year: 2026, month: 8, day: 21, hour: 18)
        let routine = Routine(
            id: PlanningTestSupport.routineID,
            title: "Private Routine",
            paceState: .maintenance,
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            createdAt: sunday
        )
        let block = ScheduledBlock(
            id: RoutineMultiWeekTestSupport.uuid(400),
            title: "Private Friday Plan",
            kind: .routineOccurrence,
            planState: .planned,
            constraint: .flexible,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: friday,
            plannedEnd: friday.addingTimeInterval(1_800),
            createdAt: sunday
        )
        let occurrence = RoutineOccurrence(
            id: RoutineMultiWeekTestSupport.uuid(401),
            routineIDSnapshot: routine.id,
            titleSnapshot: routine.title,
            durationVariant: .normal,
            plannedMinutesSnapshot: 30,
            routine: routine,
            scheduledBlock: block,
            createdAt: sunday
        )
        block.routineOccurrence = occurrence
        context.insert(routine)
        context.insert(block)
        context.insert(occurrence)
        try context.save()

        let actor = ScheduleTestSupport.makeActor(persistence)
        let reality = try await actor.fetchPlanningReality(query: PlanningRealityQuery(
            referenceNow: sunday,
            calendar: PlanningTestSupport.calendar()
        ))
        #expect(reality.scheduledBlocks.map(\.id).contains(block.id))
        #expect(reality.scheduledBlocks.count < PlanningRealityQuery.defaultEntityLimit)
    }

    @Test("Historical Routine execution outside touched weeks is not fetched before filtering")
    func historicalRoutineReadIsBounded() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let sunday = PlanningTestSupport.date(year: 2026, month: 8, day: 16, hour: 20)
        let routine = Routine(
            id: PlanningTestSupport.routineID,
            title: "Private Routine",
            paceState: .maintenance,
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            createdAt: sunday
        )
        context.insert(routine)
        for index in 0..<20 {
            let plannedStart = sunday.addingTimeInterval(Double(-30 - index) * 86_400)
            context.insert(ExecutionRecord(
                id: RoutineMultiWeekTestSupport.uuid(index, prefix: "87"),
                executionState: .completed,
                source: .manualDuration,
                scheduledBlockIDSnapshot: RoutineMultiWeekTestSupport.uuid(index, prefix: "88"),
                actualDurationSeconds: 1_800,
                titleSnapshot: "Private Historical Routine",
                originKind: .routineOccurrence,
                routineIDSnapshot: routine.id,
                plannedStartSnapshot: plannedStart,
                plannedEndSnapshot: plannedStart.addingTimeInterval(1_800),
                durationVariant: .normal,
                finalizedAt: plannedStart.addingTimeInterval(1_800),
                createdAt: plannedStart
            ))
        }
        try context.save()

        let actor = ScheduleTestSupport.makeActor(persistence)
        let reality = try await actor.fetchPlanningReality(query: PlanningRealityQuery(
            referenceNow: sunday,
            calendar: PlanningTestSupport.calendar(),
            entityLimit: 2
        ))
        #expect(reality.executions.isEmpty)
        #expect(reality.routines.map(\.id) == [routine.id])
    }
}
