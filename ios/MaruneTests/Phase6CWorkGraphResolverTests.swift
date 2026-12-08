import Foundation
import Testing
@testable import Marune

struct Phase6CWorkGraphResolverTests {
    @Test("No supported planning work produces a valid empty graph")
    func emptyGraph() throws {
        let snapshot = makeSnapshot()
        let graph = try resolve(snapshot)
        #expect(graph.isEmpty)
    }

    /// Step 1 S11: a step of an hour or more may go in pieces; this one is 90 minutes.
    @Test("An unfinished active ProjectStep becomes one stable work item, in pieces from an hour")
    func projectStep() throws {
        let snapshot = makeSnapshot(
            projects: [.init(
                id: Phase6BTestSupport.projectID,
                status: .active,
                pace: .frontline,
                sortOrder: 0,
                deadline: Phase6BTestSupport.horizon.end,
                lifeAreaID: nil
            )],
            steps: [Phase6BTestSupport.step()]
        )
        let graph = try resolve(snapshot)

        #expect(graph.items.count == 1)
        #expect(graph.items[0].id == WorkItemID(
            rawValue: "project-step:\(Phase6BTestSupport.stepID.uuidString.lowercased())"
        ))
        #expect(graph.items[0].source == .projectStep(
            projectID: Phase6BTestSupport.projectID,
            stepID: Phase6BTestSupport.stepID
        ))
        #expect(graph.items[0].dependencies.isEmpty)
        #expect(graph.items[0].divisibility == .pieces)
        #expect(graph.items[0].executionConstraint == .mustFinishBy(
            Phase6BTestSupport.horizon.end
        ))
    }

    @Test("Step sort order is not fabricated into dependency evidence")
    func noInferredDependency() throws {
        let other = Phase6BTestSupport.id(
            "00000000-0000-0000-0000-000000000608"
        )
        let snapshot = makeSnapshot(
            projects: [Phase6BTestSupport.project()],
            steps: [
                Phase6BTestSupport.step(id: other, sortOrder: 1),
                Phase6BTestSupport.step(sortOrder: 0),
            ]
        )
        let graph = try resolve(snapshot)
        #expect(graph.items.count == 2)
        #expect(graph.items.allSatisfy { $0.dependencies.isEmpty })
    }

    @Test("A step on hold, stored 막힘 or 제외, puts nothing in the graph (2026-11-22, replaces MAR-ALLOC-007)")
    func stepOnHold() throws {
        for status in [WorkItemStatus.blocked, .excluded] {
            let snapshot = makeSnapshot(
                projects: [Phase6BTestSupport.project()],
                steps: [Phase6BTestSupport.step(status: status)]
            )
            #expect(try resolve(snapshot).isEmpty, "\(status)")
        }
    }

    @Test("Ordinary unfinished step does not receive invented unblock work")
    func noBlockerInvented() throws {
        let snapshot = makeSnapshot(
            projects: [Phase6BTestSupport.project()],
            steps: [Phase6BTestSupport.step(status: .notStarted)]
        )
        let graph = try resolve(snapshot)
        #expect(graph.items.count == 1)
        #expect(graph.items[0].kind == .normal)
    }

    /// Step 1 S11: coverage is by amount. A block as long as the step's 90 minutes holds it; a
    /// shorter one holds part, and the step enters for the rest.
    @Test("Existing future ProjectStep coverage suppresses duplicate work, and part of it leaves the rest")
    func plannedCoverage() throws {
        let snapshot = makeSnapshot(
            projects: [Phase6BTestSupport.project()],
            steps: [Phase6BTestSupport.step()],
            blocks: [Phase6BTestSupport.block(
                minutes: 90,
                projectStepID: Phase6BTestSupport.stepID,
                routineID: nil
            )]
        )
        #expect(try resolve(snapshot).isEmpty)

        let part = makeSnapshot(
            projects: [Phase6BTestSupport.project()],
            steps: [Phase6BTestSupport.step()],
            blocks: [Phase6BTestSupport.block(
                minutes: 60,
                projectStepID: Phase6BTestSupport.stepID,
                routineID: nil
            )]
        )
        let rest = try resolve(part)
        #expect(rest.items.count == 1)
        // The rest, 30 minutes, goes whole.
        #expect(rest.items.first?.divisibility == .atomic)
    }

    /// Step 1 S3: a task joins the week when it is due within 7 days or already begun, with no goal.
    @Test("A step enters when due within 7 days or begun, and not when undated, past its deadline, or done")
    func whoEnters() throws {
        let calendar = Phase6BTestSupport.calendar()
        func step(_ ordinal: Int, status: WorkItemStatus = .notStarted, dueDay: Int?) throws -> PlanningSnapshotProjectStep {
            Phase6BTestSupport.step(
                id: Phase6BTestSupport.id(String(format: "00000000-0000-0000-0000-0000000006%02d", 40 + ordinal)),
                status: status,
                sortOrder: ordinal,
                deadline: try dueDay.map {
                    try WorkItemDeadline.dateOnly(
                        on: Phase6BTestSupport.date(year: 2026, month: 8, day: $0, hour: 12), calendar: calendar
                    )
                } ?? .none
            )
        }
        let due = try step(1, dueDay: 15)
        let undated = try step(2, dueDay: nil)
        let begun = try step(3, status: .inProgress, dueDay: nil)
        let past = try step(4, dueDay: 11)
        let later = try step(5, dueDay: 31)
        let done = try step(6, status: .completed, dueDay: 14)
        let snapshot = makeSnapshot(
            projects: [Phase6BTestSupport.project(pace: .maintenance, deadline: nil)],
            steps: [due, undated, begun, past, later, done]
        )

        let graph = try resolve(snapshot)

        let entered = Set(graph.items.compactMap { item -> UUID? in
            guard case .projectStep(_, let id) = item.source else { return nil }
            return id
        })
        #expect(entered == [due.id, begun.id])
        #expect(graph.items.allSatisfy {
            $0.commitmentID == CommitmentResolver.commitmentID(for: .project(projectID: Phase6BTestSupport.projectID))
        })
    }

    @Test("Routine desired deficit becomes atomic weekly occurrence nodes")
    func routineOccurrences() throws {
        let snapshot = makeSnapshot(routines: [Phase6BTestSupport.routine(target: 3)])
        let graph = try resolve(snapshot)

        #expect(graph.items.count == 3)
        #expect(graph.items.allSatisfy { $0.divisibility == .atomic })
        #expect(graph.items.allSatisfy {
            if case .routineOccurrence(
                routineID: Phase6BTestSupport.routineID,
                weekIdentity: _,
                ordinal: 1 ... 3
            ) = $0.source { return true }
            return false
        })
        #expect(graph.items.allSatisfy {
            if case .validWindow = $0.executionConstraint { return true }
            return false
        })
    }

    @Test("Input permutation preserves logical IDs and canonical graph order")
    func deterministicPermutation() throws {
        let other = Phase6BTestSupport.id(
            "00000000-0000-0000-0000-000000000609"
        )
        let projects = [Phase6BTestSupport.project()]
        let steps = [
            Phase6BTestSupport.step(),
            Phase6BTestSupport.step(id: other, sortOrder: 1),
        ]
        let first = makeSnapshot(projects: projects, steps: steps)
        let second = makeSnapshot(
            projects: Array(projects.reversed()),
            steps: Array(steps.reversed())
        )

        #expect(try resolve(first) == resolve(second))
        #expect(try resolve(first) == resolve(first))
    }

    private func resolve(_ snapshot: PlanningSnapshot) throws -> WorkGraph {
        let commitments = try CommitmentResolver(
            calendar: Phase6BTestSupport.calendar()
        ).resolve(snapshot: snapshot)
        return try WorkGraphResolver(
            calendar: Phase6BTestSupport.calendar()
        ).resolve(snapshot: snapshot, commitments: commitments)
    }

    private func makeSnapshot(
        projects: [PlanningSnapshotProject] = [],
        steps: [PlanningSnapshotProjectStep] = [],
        routines: [PlanningSnapshotRoutine] = [],
        blocks: [PlanningSnapshotScheduledBlock] = [],
        executions: [PlanningSnapshotExecution] = []
    ) -> PlanningSnapshot {
        Phase6BTestSupport.snapshot(source: .init(
            projects: Array(projects),
            projectSteps: Array(steps),
            routines: Array(routines),
            scheduledBlocks: blocks,
            executions: executions,
            externalEvents: []
        ))
    }
}
