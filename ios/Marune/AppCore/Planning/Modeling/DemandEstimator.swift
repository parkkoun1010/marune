import Foundation

/// Deterministic V1 estimator. It uses source estimates and sufficiently
/// repeated, source-linked completed execution evidence. It never invents a
/// generic duration or applies an arbitrary multiplier.
struct DemandEstimator: Sendable {
    func estimate(
        workGraph: WorkGraph,
        snapshot: PlanningSnapshot,
        commitments _: [ResolvedCommitment]
    ) throws -> [DemandEstimate] {
        let stepsByID = try uniqueDictionary(
            snapshot.projectSteps,
            key: \.id,
            duplicateLabel: "duplicateProjectStepID"
        )
        let routinesByID = try uniqueDictionary(
            snapshot.routines,
            key: \.id,
            duplicateLabel: "duplicateRoutineID"
        )
        let standaloneByID = try uniqueDictionary(
            snapshot.standaloneWorkItems,
            key: \.id,
            duplicateLabel: "duplicateWorkItemID"
        )
        let placed = TaskWorkState.placedMinutes(in: snapshot)
        return try workGraph.items.compactMap { item -> DemandEstimate? in
            // An unblock node represents missing prerequisite information or
            // action. It must never inherit the finite item's effort and turn
            // into schedulable work.
            guard item.kind != .unblock else { return nil }
            switch item.source {
            case .projectStep(_, let stepID):
                guard let step = stepsByID[stepID] else {
                    throw PlanningError.missingWorkItem(item.id)
                }
                if let rest = try Self.restAfterPieces(
                    item.id,
                    workItemID: stepID,
                    status: step.status,
                    estimatedMinutes: step.estimatedMinutes,
                    hasPartialRecord: step.hasPartialRecord,
                    hasDonePiece: step.hasDonePiece,
                    placedMinutes: placed[stepID, default: 0],
                    snapshot: snapshot
                ) {
                    return rest
                }
                if let remaining = try Self.confirmedRemaining(item.id, workItemID: stepID, snapshot: snapshot) {
                    return remaining
                }
                guard Self.missingDemandReason(
                    workItemID: stepID,
                    status: step.status,
                    estimatedMinutes: step.estimatedMinutes,
                    hasPartialRecord: step.hasPartialRecord,
                    hasDonePiece: step.hasDonePiece,
                    executions: snapshot.executions
                ) == nil, let estimatedMinutes = step.estimatedMinutes else {
                    return nil
                }
                return try calibratedEstimate(
                    itemID: item.id,
                    nominalMinutes: estimatedMinutes,
                    nominalEvidence: .projectStepEstimate(
                        stepID: stepID,
                        minutes: estimatedMinutes
                    ),
                    executions: relevantExecutions(
                        snapshot.executions,
                        matching: { $0.projectStepID == stepID }
                    )
                )

            case .routineOccurrence(let routineID, _, _):
                guard let routine = routinesByID[routineID] else {
                    throw PlanningError.missingWorkItem(item.id)
                }
                guard let normalMinutes = routine.normalMinutes else {
                    return nil
                }
                return try calibratedEstimate(
                    itemID: item.id,
                    nominalMinutes: normalMinutes,
                    nominalEvidence: .routineNormalEstimate(
                        routineID: routineID,
                        minutes: normalMinutes
                    ),
                    executions: relevantExecutions(
                        snapshot.executions,
                        // An occurrence shortened before 2026-11-22 says nothing
                        // about how long a whole one takes.
                        matching: {
                            $0.routineID == routineID
                                && ($0.durationVariant ?? .normal) == .normal
                        }
                    )
                )

            case .standaloneWorkItem(let workItemID, _):
                guard let workItem = standaloneByID[workItemID] else {
                    throw PlanningError.missingWorkItem(item.id)
                }
                if let rest = try Self.restAfterPieces(
                    item.id,
                    workItemID: workItemID,
                    status: workItem.status,
                    estimatedMinutes: workItem.estimatedMinutes,
                    hasPartialRecord: workItem.hasPartialRecord,
                    hasDonePiece: workItem.hasDonePiece,
                    placedMinutes: placed[workItemID, default: 0],
                    snapshot: snapshot
                ) {
                    return rest
                }
                if let remaining = try Self.confirmedRemaining(item.id, workItemID: workItemID, snapshot: snapshot) {
                    return remaining
                }
                guard Self.missingDemandReason(
                    workItemID: workItemID,
                    status: workItem.status,
                    estimatedMinutes: workItem.estimatedMinutes,
                    hasPartialRecord: workItem.hasPartialRecord,
                    hasDonePiece: workItem.hasDonePiece,
                    executions: snapshot.executions
                ) == nil, let estimatedMinutes = workItem.estimatedMinutes else {
                    return nil
                }
                return try calibratedEstimate(
                    itemID: item.id,
                    nominalMinutes: estimatedMinutes,
                    nominalEvidence: .projectStepEstimate(
                        stepID: workItemID,
                        minutes: estimatedMinutes
                    ),
                    executions: relevantExecutions(
                        snapshot.executions,
                        matching: { $0.projectStepID == workItemID }
                    )
                )

            case .projectStepUnblock, .explicit:
                // The graph preserves this unresolved work so Allocation can
                // return the typed missing-information resolution. No duration
                // is invented and no item is silently discarded.
                return nil
            }
        }.sorted { $0.workItemID < $1.workItemID }
    }

    /// The 남은 시간 the user confirmed for a task this week, less the work recorded after it was
    /// confirmed (after S11), is its demand, whatever its status and 예상 시간 say (step 1, rule 12).
    private static func confirmedRemaining(
        _ itemID: WorkItemID,
        workItemID: UUID,
        snapshot: PlanningSnapshot
    ) throws -> DemandEstimate? {
        guard let minutes = TaskWorkState.confirmedRemaining(workItemID: workItemID, snapshot: snapshot) else {
            return nil
        }
        let duration = try PlanningDuration(minutes: minutes)
        return DemandEstimate(
            workItemID: itemID,
            nominalDuration: duration,
            planningDuration: duration,
            confidence: .high,
            evidence: [.confirmedRemaining(workItemID: workItemID, minutes: minutes)]
        )
    }

    /// What is left to place of a task whose pieces later this week hold part of its time (S11):
    /// its demand (`TaskWorkState.demand`) less those pieces, as given, never calibrated. Nil for a
    /// task with no piece later this week, which the other paths estimate. A task they hold whole
    /// is not in the graph.
    private static func restAfterPieces(
        _ itemID: WorkItemID,
        workItemID: UUID,
        status: WorkItemStatus,
        estimatedMinutes: Int?,
        hasPartialRecord: Bool,
        hasDonePiece: Bool,
        placedMinutes: Int,
        snapshot: PlanningSnapshot
    ) throws -> DemandEstimate? {
        guard placedMinutes > 0 else { return nil }
        let remaining = TaskWorkState.confirmedRemaining(workItemID: workItemID, snapshot: snapshot)
        guard let demand = TaskWorkState.demand(
            confirmedRemaining: remaining,
            isBegun: TaskWorkState.isBegun(
                workItemID: workItemID,
                status: status,
                hasPartialRecord: hasPartialRecord,
                hasDonePiece: hasDonePiece,
                executions: snapshot.executions
            ),
            estimatedMinutes: estimatedMinutes
        ), demand > placedMinutes else { return nil }
        let rest = try PlanningDuration(minutes: demand - placedMinutes)
        let source: DemandEvidence = remaining.map {
            .confirmedRemaining(workItemID: workItemID, minutes: $0)
        } ?? .projectStepEstimate(stepID: workItemID, minutes: demand)
        return DemandEstimate(
            workItemID: itemID,
            nominalDuration: rest,
            planningDuration: rest,
            confidence: remaining == nil ? .low : .high,
            evidence: [source, .alreadyPlaced(minutes: placedMinutes)]
        )
    }

    /// Why a task has no demand, or nil when its 예상 시간 is its demand. Work already begun needs
    /// the 남은 시간 the user gives it for the week (step 1); with none it has no demand, even with
    /// an estimate. An 일부 of an earlier week counts (`hasPartialRecord`, rule 12), and so does a
    /// piece done (`hasDonePiece`, S11).
    static func missingDemandReason(
        workItemID: UUID,
        status: WorkItemStatus,
        estimatedMinutes: Int?,
        hasPartialRecord: Bool,
        hasDonePiece: Bool,
        executions: [PlanningSnapshotExecution]
    ) -> MissingDemandReason? {
        let records = executions.filter { $0.projectStepID == workItemID }
        if status == .inProgress || records.contains(where: { $0.state == .inProgress }) {
            return .inProgress
        }
        if hasPartialRecord || hasDonePiece || records.contains(where: { $0.state == .partial }) {
            return .partlyDone
        }
        guard let estimatedMinutes, estimatedMinutes > 0 else { return .noEstimate }
        return nil
    }

    private func calibratedEstimate(
        itemID: WorkItemID,
        nominalMinutes: Int,
        nominalEvidence: DemandEvidence,
        executions: [(id: UUID, minutes: Int)]
    ) throws -> DemandEstimate {
        let nominal = try PlanningDuration(minutes: nominalMinutes)
        var evidence = [nominalEvidence]
        evidence.append(contentsOf: executions.map {
            .actualExecution(executionID: $0.id, minutes: $0.minutes)
        })
        let calibration = try DurationCalibrationPolicy().evaluate(
            nominal: nominal,
            samples: try executions.map {
                DurationCalibrationSample(
                    evidenceID: $0.id,
                    duration: try PlanningDuration(minutes: $0.minutes)
                )
            }
        )
        if let median = calibration.medianDuration {
            evidence.append(.medianCalibration(
                sampleCount: calibration.samples.count,
                medianMinutes: median.minutes
            ))
        }
        return DemandEstimate(
            workItemID: itemID,
            nominalDuration: nominal,
            planningDuration: calibration.planningDuration,
            confidence: calibration.confidence,
            evidence: evidence
        )
    }

    private func relevantExecutions(
        _ executions: [PlanningSnapshotExecution],
        matching: (PlanningSnapshotExecution) -> Bool
    ) -> [(id: UUID, minutes: Int)] {
        executions.compactMap { execution in
            guard matching(execution),
                  execution.isFinalized,
                  execution.state == .completed,
                  !execution.hasActiveSession,
                  let seconds = execution.actualDurationSeconds,
                  seconds > 0 else { return nil }
            return (execution.id, seconds / 60)
        }
        .filter { $0.minutes > 0 }
        .sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private func uniqueDictionary<Value, Key: Hashable>(
        _ values: [Value],
        key: KeyPath<Value, Key>,
        duplicateLabel: String
    ) throws -> [Key: Value] {
        var result: [Key: Value] = [:]
        for value in values {
            guard result.updateValue(value, forKey: value[keyPath: key]) == nil else {
                throw PlanningError.inconsistentSnapshot(duplicateLabel)
            }
        }
        return result
    }

}

struct PlanningModelingService: Sendable {
    private let workGraphResolver: WorkGraphResolver
    private let resourceModelBuilder: ResourceModelBuilder
    private let demandEstimator = DemandEstimator()

    init(calendar: Calendar) {
        workGraphResolver = WorkGraphResolver(calendar: calendar)
        resourceModelBuilder = ResourceModelBuilder(calendar: calendar)
    }

    func model(
        snapshot: PlanningSnapshot,
        commitments: [ResolvedCommitment]
    ) throws -> PlanningModelingResult {
        let workGraph = try workGraphResolver.resolve(
            snapshot: snapshot,
            commitments: commitments
        )
        return PlanningModelingResult(
            workGraph: workGraph,
            resourceModel: try resourceModelBuilder.build(from: snapshot),
            demandEstimates: try demandEstimator.estimate(
                workGraph: workGraph,
                snapshot: snapshot,
                commitments: commitments
            )
        )
    }
}
