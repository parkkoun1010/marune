import Foundation

/// The target a week's carrier needs (step 1, plan §2.6): a project that carries the tasks that
/// joined at its level, or a task that joined at a level of its own, plans the demand of the tasks
/// it holds. Coverage counts nothing, since a task with planned time ahead is not in the work. A
/// goal stored with an amount keeps it.
///
/// It runs after demand estimation and the 시간 잡기 overlay, which takes the requested task out of
/// its project's work, and before time state reads the targets.
struct WeeklyTargetOverlay: Sendable {
    func apply(
        commitments: [ResolvedCommitment],
        workGraph: WorkGraph,
        demandEstimates: [DemandEstimate]
    ) throws -> [ResolvedCommitment] {
        let minutesByItem = Dictionary(uniqueKeysWithValues: demandEstimates.map {
            ($0.workItemID, $0.planningDuration.minutes)
        })
        let itemsByCommitment = Dictionary(grouping: workGraph.items, by: \.commitmentID)
        return try commitments.map { commitment in
            switch commitment.source {
            case .project, .workItem:
                guard commitment.policy.allocationTarget == .none else { return commitment }
            case .lifeArea, .projectStep, .routine, .explicit:
                return commitment
            }
            let minutes = try itemsByCommitment[commitment.id, default: []].reduce(0) { total, item in
                let (sum, overflow) = total.addingReportingOverflow(minutesByItem[item.id] ?? 0)
                guard !overflow else { throw PlanningError.quantityOverflow }
                return sum
            }
            // Work with no demand is named and left out; it adds nothing to plan.
            guard minutes > 0 else { return commitment }
            let target = AllocationTargetIntent.desired(.duration(try PlanningDuration(minutes: minutes)))
            return ResolvedCommitment(
                id: commitment.id,
                source: commitment.source,
                policy: CommitmentPolicy(
                    strength: commitment.policy.strength,
                    role: commitment.policy.role,
                    horizon: commitment.policy.horizon,
                    allocationTarget: target
                ),
                intentSource: commitment.intentSource,
                coverage: try ResolvedCommitmentCoverage(
                    targetIntent: target,
                    realized: .duration(.zero),
                    alreadyScheduled: .duration(.zero)
                )
            )
        }
    }
}
