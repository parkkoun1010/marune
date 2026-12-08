import Foundation
@testable import Marune

enum Phase6ETestSupport {
    static func commitment(
        _ suffix: Int,
        strength: CommitmentStrength = .intended,
        role: CommitmentRole = .maintain,
        target: AllocationTargetIntent = .none,
        realized: TargetAmount? = nil,
        scheduled: TargetAmount? = nil
    ) throws -> ResolvedCommitment {
        ResolvedCommitment(
            id: CommitmentID(rawValue: "commitment:\(suffix)"),
            source: .explicit(sourceID: Phase6DTestSupport.uuid(suffix)),
            policy: CommitmentPolicy(
                strength: strength,
                role: role,
                horizon: .weekly,
                allocationTarget: target
            ),
            intentSource: .explicitPersistent,
            coverage: try ResolvedCommitmentCoverage(
                targetIntent: target,
                realized: realized,
                alreadyScheduled: scheduled
            )
        )
    }

    static func durationCommitment(
        _ suffix: Int,
        strength: CommitmentStrength = .intended,
        role: CommitmentRole = .maintain,
        minimum: Int? = nil,
        desired: Int,
        projected: Int = 0
    ) throws -> ResolvedCommitment {
        let target: AllocationTargetIntent
        if let minimum {
            target = try Phase6DTestSupport.bandDuration(
                minimum: minimum,
                desired: desired
            )
        } else {
            target = try Phase6DTestSupport.desiredDuration(desired)
        }
        return try commitment(
            suffix,
            strength: strength,
            role: role,
            target: target,
            realized: try Phase6DTestSupport.targetDuration(projected),
            scheduled: try Phase6DTestSupport.targetDuration(0)
        )
    }

    static func occurrenceCommitment(
        _ suffix: Int,
        strength: CommitmentStrength = .intended,
        role: CommitmentRole = .maintain,
        minimum: Int? = nil,
        desired: Int,
        projected: Int = 0
    ) throws -> ResolvedCommitment {
        let target: AllocationTargetIntent
        if let minimum {
            target = try Phase6DTestSupport.bandOccurrences(
                minimum: minimum,
                desired: desired
            )
        } else {
            target = try Phase6DTestSupport.desiredOccurrences(desired)
        }
        return try commitment(
            suffix,
            strength: strength,
            role: role,
            target: target,
            realized: try Phase6DTestSupport.targetOccurrences(projected),
            scheduled: try Phase6DTestSupport.targetOccurrences(0)
        )
    }

    static func item(
        _ suffix: Int,
        commitment: ResolvedCommitment,
        minutes: Int,
        divisibility: WorkDivisibility = .atomic,
        dependencies: Set<WorkItemID> = [],
        constraint: ExecutionConstraint = .unconstrained,
        source: WorkItemSource? = nil
    ) throws -> (PlanningWorkItem, DemandEstimate) {
        let item = PlanningWorkItem(
            id: WorkItemID(rawValue: "work:\(suffix)"),
            commitmentID: commitment.id,
            source: source ?? .explicit(
                sourceID: Phase6DTestSupport.uuid(1_000 + suffix)
            ),
            kind: .normal,
            dependencies: dependencies,
            divisibility: divisibility,
            executionConstraint: constraint
        )
        return (
            item,
            DemandEstimate(
                workItemID: item.id,
                nominalDuration: try PlanningDuration(minutes: minutes),
                planningDuration: try PlanningDuration(minutes: minutes),
                confidence: .high,
                evidence: [.explicitEstimate(workItemID: item.id)]
            )
        )
    }

    static func context(
        commitments: [ResolvedCommitment],
        items: [PlanningWorkItem],
        estimates: [DemandEstimate],
        allocatableMinutes: Int,
        protectedMinutes: Int = 0,
        sustainability: SustainabilityLevel = .stable,
        existingBlocks: [ExistingBlockResource] = []
    ) throws -> PlanningContext {
        let snapshot = Phase6DTestSupport.snapshot()
        var windows: [ResourceWindow] = []
        var cursor = 0
        if allocatableMinutes > 0 {
            windows.append(try Phase6DTestSupport.window(
                cursor,
                cursor + allocatableMinutes,
                .allocatable
            ))
            cursor += allocatableMinutes
        }
        if protectedMinutes > 0 {
            windows.append(try Phase6DTestSupport.window(
                cursor,
                cursor + protectedMinutes,
                .protected
            ))
        }
        let resources = ResourceModel(
            horizon: try PlanningTimeInterval(
                start: snapshot.horizon.start,
                end: snapshot.horizon.end
            ),
            windows: windows,
            existingBlocks: existingBlocks
        )
        let input = TimeStateEvaluationInput(
            snapshot: snapshot,
            commitments: commitments,
            workGraph: try WorkGraph(items: items),
            resources: resources,
            demandEstimates: estimates
        )
        let evaluated = try TimeStateEvaluator().evaluate(input)
        let state = PlanningTimeState(
            temporalPressure: evaluated.temporalPressure,
            sustainabilityState: SustainabilityState(
                level: sustainability,
                evidence: sustainability == .unknown ? [.insufficientEvidence] : [],
                confidence: sustainability == .unknown ? .low : .high
            ),
            allocationAlignment: evaluated.allocationAlignment
        )
        return PlanningContext(
            revision: snapshot.revision,
            now: snapshot.capturedAt,
            horizon: snapshot.horizon,
            commitments: commitments,
            workGraph: input.workGraph,
            resources: resources,
            demandEstimates: estimates,
            timeState: state
        )
    }

    static func plans(_ outcome: AllocationPolicyOutcome) -> [AllocationPlan] {
        guard case .plans(let plans) = outcome else { return [] }
        return plans
    }

    static func resolutions(
        _ outcome: AllocationPolicyOutcome
    ) -> [ResolutionOption] {
        guard case .resolutionRequired(let values) = outcome else { return [] }
        return values
    }

    static func amount(
        in plan: AllocationPlan,
        commitmentID: CommitmentID,
        tier: AllocationTier
    ) throws -> TargetAmount? {
        let grants = plan.grants.filter {
            $0.commitmentID == commitmentID && $0.tier == tier
        }
        guard let kind = grants.first?.amount.kind else { return nil }
        return try grants.reduce(TargetAmount.zero(kind: kind)) {
            try $0.adding($1.amount)
        }
    }
}
