import Foundation
@testable import Marune

enum Phase6FTestSupport {
    static func context(
        commitments: [ResolvedCommitment],
        items: [PlanningWorkItem],
        estimates: [DemandEstimate],
        windows: [ResourceWindow],
        existingBlocks: [ExistingBlockResource] = [],
        flexibleProtectedCapacities: [FlexibleProtectedCapacity] = [],
        sustainability: SustainabilityLevel = .stable
    ) throws -> PlanningContext {
        let snapshot = Phase6DTestSupport.snapshot()
        let resources = ResourceModel(
            horizon: try PlanningTimeInterval(
                start: snapshot.horizon.start,
                end: snapshot.horizon.end
            ),
            windows: windows.sorted { lhs, rhs in
                if lhs.interval.start != rhs.interval.start {
                    return lhs.interval.start < rhs.interval.start
                }
                return lhs.interval.end < rhs.interval.end
            },
            existingBlocks: existingBlocks,
            flexibleProtectedCapacities: flexibleProtectedCapacities
        )
        let input = TimeStateEvaluationInput(
            snapshot: snapshot,
            commitments: commitments,
            workGraph: try WorkGraph(items: items),
            resources: resources,
            demandEstimates: estimates
        )
        let evaluated = try TimeStateEvaluator().evaluate(input)
        return PlanningContext(
            revision: snapshot.revision,
            now: snapshot.capturedAt,
            horizon: snapshot.horizon,
            commitments: commitments,
            workGraph: input.workGraph,
            resources: resources,
            demandEstimates: estimates,
            timeState: PlanningTimeState(
                temporalPressure: evaluated.temporalPressure,
                sustainabilityState: SustainabilityState(
                    level: sustainability,
                    evidence: sustainability == .unknown
                        ? [.insufficientEvidence] : [],
                    confidence: sustainability == .unknown ? .low : .high
                ),
                allocationAlignment: evaluated.allocationAlignment
            )
        )
    }

    static func commitment(
        _ suffix: Int,
        strength: CommitmentStrength = .intended,
        role: CommitmentRole = .maintain,
        desiredMinutes: Int? = nil,
        projectedMinutes: Int = 0
    ) throws -> ResolvedCommitment {
        if let desiredMinutes {
            return try Phase6ETestSupport.durationCommitment(
                suffix,
                strength: strength,
                role: role,
                desired: desiredMinutes,
                projected: projectedMinutes
            )
        }
        return try Phase6ETestSupport.commitment(
            suffix,
            strength: strength,
            role: role
        )
    }

    static func item(
        _ suffix: Int,
        commitment: ResolvedCommitment,
        minutes: Int,
        divisibility: WorkDivisibility = .atomic,
        dependencies: Set<WorkItemID> = [],
        constraint: ExecutionConstraint = .unconstrained,
        confidence: EstimateConfidence = .high,
        planningMinutes: Int? = nil
    ) throws -> (PlanningWorkItem, DemandEstimate) {
        let (item, base) = try Phase6ETestSupport.item(
            suffix,
            commitment: commitment,
            minutes: minutes,
            divisibility: divisibility,
            dependencies: dependencies,
            constraint: constraint
        )
        return (
            item,
            DemandEstimate(
                workItemID: item.id,
                nominalDuration: base.nominalDuration,
                planningDuration: try PlanningDuration(
                    minutes: planningMinutes ?? base.planningDuration.minutes
                ),
                confidence: confidence,
                evidence: base.evidence
            )
        )
    }

    static func window(
        _ start: Int,
        _ end: Int,
        kind: ResourceWindowKind = .allocatable
    ) throws -> ResourceWindow {
        try Phase6DTestSupport.window(start, end, kind)
    }

    static func block(
        _ suffix: Int,
        _ start: Int,
        _ end: Int,
        policy: ExistingBlockPolicy,
        executionConstraint: ExecutionConstraint = .unconstrained
    ) throws -> ExistingBlockResource {
        ExistingBlockResource(
            blockID: Phase6DTestSupport.uuid(8_000 + suffix),
            interval: try Phase6DTestSupport.interval(start, end),
            policy: policy,
            occupiesCapacity: true,
            executionConstraint: executionConstraint
        )
    }

    static func durationGrant(
        commitment: ResolvedCommitment,
        item: PlanningWorkItem,
        tier: AllocationTier,
        minutes: Int
    ) throws -> AllocationGrant {
        AllocationGrant(
            commitmentID: commitment.id,
            workItemID: item.id,
            tier: tier,
            amount: .duration(try PlanningDuration(minutes: minutes)),
            scheduleCandidate: nil,
            reasons: tier == .required
                ? [.protectsRequiredCommitment]
                : [.advancesMaintainDesired]
        )
    }

    static func occurrenceGrant(
        commitment: ResolvedCommitment,
        item: PlanningWorkItem,
        tier: AllocationTier
    ) throws -> AllocationGrant {
        AllocationGrant(
            commitmentID: commitment.id,
            workItemID: item.id,
            tier: tier,
            amount: try .occurrences(1),
            scheduleCandidate: nil,
            reasons: [.advancesMaintainDesired]
        )
    }

    static func plan(_ grants: [AllocationGrant]) -> AllocationPlan {
        AllocationPlan(grants: grants, deficits: [], tradeoffs: [])
    }

    static func candidate(
        plan: AllocationPlan,
        grant: AllocationGrant,
        start: Int,
        end: Int,
        amount: TargetAmount? = nil
    ) throws -> ScheduleCandidate {
        let sorted = plan.grants.sorted(by: AllocationParetoFrontier.grantOrder)
        let index = sorted.firstIndex(of: grant)!
        return ScheduleCandidate(
            commitmentID: grant.commitmentID,
            workItemID: grant.workItemID,
            allocationGrantKey: PlacementIdentity.grantKey(
                planKey: PlacementIdentity.allocationPlanKey(plan),
                canonicalIndex: index,
                grant: grant
            ),
            allocatedAmount: amount ?? grant.amount,
            interval: try Phase6DTestSupport.interval(start, end),
            tier: grant.tier,
            reasons: grant.reasons
        )
    }

    static func draft(
        plan: AllocationPlan,
        candidates: [ScheduleCandidate],
        changes: [ExistingBlockChange] = [],
        quality: PlacementQualityFacts = .neutral
    ) -> PlacementDraft {
        PlacementDraft(
            allocationPlanKey: PlacementIdentity.allocationPlanKey(plan),
            allocationPlan: plan,
            scheduleCandidates: candidates,
            existingBlockChanges: changes,
            quality: quality,
            searchEvidence: .none
        )
    }

    static func proposal(
        _ suffix: String,
        planKey: String,
        quality: PlacementQualityFacts,
        changes: [ExistingBlockChange] = [],
        validation: ProposalValidationResult = .valid
    ) -> PlanningProposal {
        PlanningProposal(
            id: PlanningProposalID(rawValue: "proposal:\(suffix)"),
            revision: PlanningRevision(fingerprint: "revision"),
            allocationPlanKey: planKey,
            allocationPlan: plan([]),
            scheduleCandidates: [],
            existingBlockChanges: changes,
            quality: quality,
            reasons: [],
            validation: validation
        )
    }

    static func quality(
        alternatives: Int = 0,
        tight: Int = 0,
        lowConfidenceTight: Int = 0,
        changes: Int = 0,
        low: Int = 0,
        medium: Int = 0,
        high: Int = 0
    ) -> PlacementQualityFacts {
        PlacementQualityFacts(
            criticalWindowsConsumed: 0,
            remainingAlternativeWindows: alternatives,
            lowConfidenceTightPlacements: lowConfidenceTight,
            tightReservePlacements: tight,
            existingBlockChangeCount: changes,
            changeCosts: ScheduleChangeCostCounts(
                low: low,
                medium: medium,
                high: high
            ),
            planExecutionFit: .evidenceUnavailable,
            continuity: .evidenceUnavailable
        )
    }
}
