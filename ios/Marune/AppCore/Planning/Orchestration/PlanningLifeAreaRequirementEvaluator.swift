import Foundation

struct PlanningLifeAreaRequirement: Equatable, Sendable {
    let projectIDs: [UUID]
    let routineIDs: [UUID]
    let workItemIDs: [WorkItemID]

    var isEmpty: Bool {
        projectIDs.isEmpty && routineIDs.isEmpty && workItemIDs.isEmpty
    }
}

enum PlanningLifeAreaRequirementEvaluator {
    static func evaluate(
        snapshot: PlanningSnapshot,
        workGraph: WorkGraph
    ) -> PlanningLifeAreaRequirement {
        let unresolvedProjectIDs = Set(
            snapshot.projects.filter { $0.lifeAreaID == nil }.map(\.id)
        )
        let unresolvedRoutineIDs = Set(
            snapshot.routines.filter { $0.lifeAreaID == nil }.map(\.id)
        )
        var projectIDs = Set<UUID>()
        var routineIDs = Set<UUID>()
        var workItemIDs = Set<WorkItemID>()

        for item in workGraph.items {
            switch item.source {
            case .projectStep(let projectID, _),
                 .projectStepUnblock(let projectID, _):
                guard unresolvedProjectIDs.contains(projectID) else { continue }
                projectIDs.insert(projectID)
                workItemIDs.insert(item.id)
            case .routineOccurrence(let routineID, _, _):
                guard unresolvedRoutineIDs.contains(routineID) else { continue }
                routineIDs.insert(routineID)
                workItemIDs.insert(item.id)
            case .standaloneWorkItem:
                // Standalone V6 WorkItems have an explicit active LifeArea by
                // construction, so they cannot contribute an unresolved gate.
                continue
            case .explicit:
                continue
            }
        }

        return PlanningLifeAreaRequirement(
            projectIDs: projectIDs.sorted { $0.uuidString < $1.uuidString },
            routineIDs: routineIDs.sorted { $0.uuidString < $1.uuidString },
            workItemIDs: workItemIDs.sorted()
        )
    }
}
