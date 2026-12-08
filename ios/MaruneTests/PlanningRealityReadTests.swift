import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct PlanningRealityReadTests {
    @Test("Actor read returns immutable bounded DTOs and no managed models")
    func immutableReadBoundary() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let now = PlanningTestSupport.referenceNow
        let project = Project(
            id: PlanningTestSupport.projectID,
            title: "Private Project",
            status: .active,
            paceState: .frontline,
            createdAt: now
        )
        let step = ProjectStep(
            id: PlanningTestSupport.stepID,
            title: "Private Step",
            estimatedMinutes: 90,
            project: project,
            createdAt: now
        )
        let routine = Routine(
            id: PlanningTestSupport.routineID,
            title: "Private Routine",
            paceState: .maintenance,
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            createdAt: now
        )
        let block = ScheduledBlock(
            id: PlanningTestSupport.blockID,
            title: "Private Block",
            kind: .flexibleWork,
            planState: .planned,
            constraint: .flexible,
            availability: .busy,
            approvalSource: .directUser,
            plannedStart: now.addingTimeInterval(3_600),
            plannedEnd: now.addingTimeInterval(7_200),
            createdAt: now
        )
        context.insert(project)
        context.insert(step)
        context.insert(routine)
        context.insert(block)
        try context.save()

        let actor = ScheduleTestSupport.makeActor(persistence)
        let snapshot = try await actor.fetchPlanningReality(query: PlanningRealityQuery(
            referenceNow: now,
            calendar: PlanningTestSupport.calendar()
        ))
        requireSendable(PlanningRealitySnapshot.self)
        #expect(snapshot.scheduledBlocks.map(\.id) == [block.id])
        #expect(snapshot.projects.map(\.id) == [project.id])
        #expect(snapshot.projects.first?.steps.map(\.id) == [step.id])
        #expect(snapshot.routines.map(\.id) == [routine.id])
        #expect(snapshot.routines.first?.createdAt == routine.createdAt)
        #expect(snapshot.routines.first?.updatedAt == routine.updatedAt)
        #expect(snapshot.horizon.concreteStart == now)
    }

    @Test("Actor read uses exact overlap range and excludes dormant/archived domain values")
    func exactRangeAndDomainFilters() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let now = PlanningTestSupport.referenceNow
        let horizon = try PlanningHorizonCalculator.calculate(
            referenceNow: now,
            calendar: PlanningTestSupport.calendar()
        )
        let before = ScheduledBlock(
            title: "Before",
            plannedStart: now.addingTimeInterval(-7_200),
            plannedEnd: now,
            createdAt: now
        )
        let overlap = ScheduledBlock(
            title: "Overlap",
            plannedStart: now.addingTimeInterval(-60),
            plannedEnd: now.addingTimeInterval(60),
            createdAt: now
        )
        let after = ScheduledBlock(
            title: "After",
            plannedStart: horizon.feasibilityEnd,
            plannedEnd: horizon.feasibilityEnd.addingTimeInterval(60),
            createdAt: now
        )
        let dormant = Routine(
            title: "Dormant",
            paceState: .dormant,
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            createdAt: now
        )
        context.insert(before)
        context.insert(overlap)
        context.insert(after)
        context.insert(dormant)
        try context.save()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let snapshot = try await actor.fetchPlanningReality(query: PlanningRealityQuery(
            referenceNow: now,
            calendar: PlanningTestSupport.calendar()
        ))
        #expect(snapshot.scheduledBlocks.map(\.id) == [overlap.id])
        #expect(snapshot.routines.isEmpty)
    }

    @Test("Actor read rejects entity overflow instead of performing unbounded reads")
    func boundedRead() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let now = PlanningTestSupport.referenceNow
        for index in 0..<3 {
            context.insert(ScheduledBlock(
                title: "Fixture \(index)",
                plannedStart: now.addingTimeInterval(Double(index + 1) * 60),
                plannedEnd: now.addingTimeInterval(Double(index + 2) * 60),
                createdAt: now
            ))
        }
        try context.save()
        let actor = ScheduleTestSupport.makeActor(persistence)
        do {
            _ = try await actor.fetchPlanningReality(query: PlanningRealityQuery(
                referenceNow: now,
                calendar: PlanningTestSupport.calendar(),
                entityLimit: 2
            ))
            Issue.record("Expected bounded read failure")
        } catch let error as PlanningFoundationError {
            #expect(error == .planningRealityLimitExceeded(entity: .scheduledBlocks, limit: 2))
        }
    }

    @Test("Planning read projects exact derived move metadata without managed models")
    func derivedMoveMetadata() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let now = PlanningTestSupport.date(year: 2026, month: 8, day: 12, hour: 9)
        let project = Project(
            id: PlanningTestSupport.projectID,
            title: "PRIVATE PROJECT",
            deadline: now.addingTimeInterval(86_400),
            status: .active,
            paceState: .frontline,
            createdAt: now
        )
        let step = ProjectStep(
            id: PlanningTestSupport.stepID,
            title: "PRIVATE STEP",
            estimatedMinutes: 60,
            project: project,
            createdAt: now
        )
        let block = ScheduledBlock(
            id: PlanningTestSupport.blockID,
            title: "PRIVATE BLOCK",
            kind: .projectStepWork,
            planState: .planned,
            constraint: .flexible,
            approvalSource: .planningProposal,
            plannedStart: now.addingTimeInterval(3_600),
            plannedEnd: now.addingTimeInterval(7_200),
            estimatedMinutes: 60,
            deadline: project.deadline,
            createdAt: now
        )
        let detail = ProjectWorkBlock(
            id: ReplanTestSupport.detailID,
            projectIDSnapshot: project.id,
            projectStepIDSnapshot: step.id,
            stepTitleSnapshot: "PRIVATE STEP",
            estimatedMinutesSnapshot: 60,
            projectStep: step,
            scheduledBlock: block,
            createdAt: now
        )
        context.insert(project)
        context.insert(step)
        context.insert(block)
        context.insert(detail)
        try context.save()

        let snapshot = try await ScheduleTestSupport.makeActor(persistence).fetchPlanningReality(
            query: PlanningRealityQuery(referenceNow: now, calendar: PlanningTestSupport.calendar())
        )
        let value = try #require(snapshot.scheduledBlocks.first)
        #expect(value.estimatedMinutes == 60)
        guard case .project(let source)? = value.moveSource else {
            Issue.record("Expected Project move source")
            return
        }
        #expect(source.detailID == detail.id)
        #expect(source.projectID == project.id)
        #expect(source.projectStepID == step.id)
        #expect(source.allocatedMinutes == 60)
    }
}
