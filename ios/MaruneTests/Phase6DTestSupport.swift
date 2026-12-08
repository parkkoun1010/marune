import Foundation
@testable import Marune

enum Phase6DTestSupport {
    static let now = Phase6BTestSupport.now
    static let horizon = Phase6BTestSupport.horizon

    static func commitment(
        _ suffix: Int,
        strength: CommitmentStrength = .required,
        target: AllocationTargetIntent = .none,
        realized: TargetAmount? = nil,
        scheduled: TargetAmount? = nil,
        intentSource: CommitmentIntentSource = .explicitPersistent,
        horizon: CommitmentHorizon = .weekly
    ) throws -> ResolvedCommitment {
        let sourceID = uuid(suffix)
        return ResolvedCommitment(
            id: CommitmentID(rawValue: "commitment:\(suffix)"),
            source: .explicit(sourceID: sourceID),
            policy: CommitmentPolicy(
                strength: strength,
                role: .maintain,
                horizon: horizon,
                allocationTarget: target
            ),
            intentSource: intentSource,
            coverage: try ResolvedCommitmentCoverage(
                targetIntent: target,
                realized: realized,
                alreadyScheduled: scheduled
            )
        )
    }

    static func item(
        _ suffix: Int,
        commitment: ResolvedCommitment,
        dependencies: Set<WorkItemID> = [],
        divisibility: WorkDivisibility = .atomic,
        constraint: ExecutionConstraint = .unconstrained
    ) -> PlanningWorkItem {
        PlanningWorkItem(
            id: WorkItemID(rawValue: "work:\(suffix)"),
            commitmentID: commitment.id,
            source: .explicit(sourceID: uuid(1_000 + suffix)),
            kind: .normal,
            dependencies: dependencies,
            divisibility: divisibility,
            executionConstraint: constraint
        )
    }

    static func estimate(
        _ item: PlanningWorkItem,
        nominal: Int,
        planning: Int? = nil
    ) throws -> DemandEstimate {
        DemandEstimate(
            workItemID: item.id,
            nominalDuration: try PlanningDuration(minutes: nominal),
            planningDuration: try PlanningDuration(minutes: planning ?? nominal),
            confidence: .high,
            evidence: [.explicitEstimate(workItemID: item.id)]
        )
    }

    static func targetDuration(_ minutes: Int) throws -> TargetAmount {
        .duration(try PlanningDuration(minutes: minutes))
    }

    static func targetOccurrences(_ count: Int) throws -> TargetAmount {
        try .occurrences(count)
    }

    static func desiredDuration(_ minutes: Int) throws -> AllocationTargetIntent {
        .desired(try targetDuration(minutes))
    }

    static func desiredOccurrences(_ count: Int) throws -> AllocationTargetIntent {
        .desired(try targetOccurrences(count))
    }

    static func bandDuration(
        minimum: Int,
        desired: Int
    ) throws -> AllocationTargetIntent {
        .band(try AllocationTargetBand(
            minimum: targetDuration(minimum),
            desired: targetDuration(desired)
        ))
    }

    static func bandOccurrences(
        minimum: Int,
        desired: Int
    ) throws -> AllocationTargetIntent {
        .band(try AllocationTargetBand(
            minimum: targetOccurrences(minimum),
            desired: targetOccurrences(desired)
        ))
    }

    static func interval(
        _ startMinutes: Int,
        _ endMinutes: Int
    ) throws -> PlanningTimeInterval {
        try PlanningTimeInterval(
            start: date(startMinutes),
            end: date(endMinutes)
        )
    }

    static func date(_ minutes: Int) -> Date {
        now.addingTimeInterval(Double(minutes) * 60)
    }

    static func resources(
        _ windows: [ResourceWindow]
    ) throws -> ResourceModel {
        ResourceModel(
            horizon: try PlanningTimeInterval(
                start: horizon.start,
                end: horizon.end
            ),
            windows: windows,
            existingBlocks: []
        )
    }

    static func window(
        _ startMinutes: Int,
        _ endMinutes: Int,
        _ kind: ResourceWindowKind = .allocatable
    ) throws -> ResourceWindow {
        ResourceWindow(
            interval: try interval(startMinutes, endMinutes),
            kind: kind
        )
    }

    static func snapshot(
        blocks: [PlanningSnapshotScheduledBlock] = [],
        executions: [PlanningSnapshotExecution] = [],
        steps: [PlanningSnapshotProjectStep] = []
    ) -> PlanningSnapshot {
        Phase6BTestSupport.snapshot(source: .init(
            projects: [],
            projectSteps: steps,
            routines: [],
            scheduledBlocks: blocks,
            executions: executions,
            externalEvents: []
        ))
    }

    static func pressure(
        commitments: [ResolvedCommitment],
        items: [PlanningWorkItem],
        estimates: [DemandEstimate],
        windows: [ResourceWindow]
    ) throws -> TemporalPressure {
        try TemporalPressureEvaluator().evaluate(
            snapshot: snapshot(),
            commitments: commitments,
            workGraph: WorkGraph(items: items),
            resources: resources(windows),
            demandEstimates: estimates
        )
    }

    static func profile(
        _ pressure: TemporalPressure,
        _ scope: PressureScope
    ) -> PressureProfile {
        pressure.profiles.first { $0.scope == scope }!
    }

    static func horizonCheckpoint(
        _ profile: PressureProfile
    ) -> PressureCheckpoint {
        profile.checkpoints.first { $0.kind == .horizonEnd }!
    }

    static func uuid(_ suffix: Int) -> UUID {
        UUID(uuidString: String(
            format: "00000000-0000-0000-0000-%012d",
            suffix
        ))!
    }
}
