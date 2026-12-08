import Foundation

struct ReplanNeedEvaluator: ReplanNeedEvaluating, Sendable {
    func evaluate(
        context: PlanningContext,
        observations: PlanExecutionObservationSet,
        planHealth: CurrentPlanHealth,
        scope: PlanningRevisionScope,
        asOf: Date
    ) throws -> ReplanNeedAssessment {
        try Self.validateFreshness(
            context: context,
            observations: observations,
            planHealth: planHealth,
            scope: scope,
            asOf: asOf
        )

        let commitments = Dictionary(uniqueKeysWithValues: context.commitments.map {
            ($0.id, $0)
        })
        let alignments = Dictionary(uniqueKeysWithValues:
            context.timeState.allocationAlignment.commitments.map {
                ($0.commitmentID, $0)
            }
        )
        var reasons = try Self.structuralReasons(planHealth.issues, context: context)
        reasons.append(contentsOf: Self.routineTargetExceededReasons(context: context))
        reasons.append(contentsOf: try Self.incompleteEvidenceReasons(context: context))
        reasons.append(contentsOf: Self.minimumDeficitReasons(
            context: context,
            commitments: commitments,
            alignments: alignments
        ))
        reasons.append(contentsOf: Self.blockedWorkReasons(
            context: context,
            commitments: commitments
        ))

        for observation in Self.meaningfulObservations(
            observations.observations,
            context: context,
            asOf: asOf
        ) {
            let commitment = Self.commitment(
                for: observation.source,
                commitments: context.commitments
            )
            reasons.append(contentsOf: Self.observationReasons(
                observation,
                commitment: commitment,
                alignment: commitment.flatMap { alignments[$0.id] },
                context: context
            ))
        }

        return try ReplanNeedAssessment(
            basedOnRevision: context.revision,
            observedAsOf: asOf,
            evaluatedScope: scope,
            reasons: reasons
        )
    }

    private static func validateFreshness(
        context: PlanningContext,
        observations: PlanExecutionObservationSet,
        planHealth: CurrentPlanHealth,
        scope: PlanningRevisionScope,
        asOf: Date
    ) throws {
        guard context.now == asOf,
              observations.revision == context.revision,
              observations.asOf == asOf,
              planHealth.basedOnRevision == context.revision,
              planHealth.evaluatedAsOf == asOf,
              scope.referenceNow == asOf,
              scope.horizon == context.horizon,
              scope.canonicalizationVersion == PlanningRevisionGenerator.version,
              observations.observations.allSatisfy({ $0.observedAsOf == asOf }) else {
            throw PlanningError.inconsistentSnapshot("replanNeedFreshnessMismatch")
        }
    }

    private static func structuralReasons(
        _ issues: [CurrentPlanIssue],
        context: PlanningContext
    ) throws -> [ReplanNeedReason] {
        let itemCommitments = Dictionary(uniqueKeysWithValues: context.workGraph.items.map {
            ($0.id, $0.commitmentID)
        })
        return try issues.map { issue in
            switch issue {
            case let .futureUnavailableConflict(blockID, conflictingID, overlap):
                return .futureScheduleConflict(
                    blockID: blockID,
                    conflictingBlockID: conflictingID,
                    overlap: overlap,
                    commitmentID: nil
                )
            case let .futureRecurringConflict(blockID, patternID, overlap):
                return .futureRecurringConflict(
                    blockID: blockID,
                    patternID: patternID,
                    overlap: overlap
                )
            case let .outsideValidExecutionWindow(blockID, workItemID):
                guard let commitmentID = itemCommitments[workItemID] else {
                    throw PlanningError.missingWorkItem(workItemID)
                }
                return .futureScheduleOutsideValidWindow(
                    blockID: blockID,
                    workItemID: workItemID,
                    commitmentID: commitmentID
                )
            case let .coveredWorkOutsideValidExecutionWindow(
                blockID, workItemID, commitmentID
            ):
                return .futureScheduleOutsideValidWindow(
                    blockID: blockID,
                    workItemID: workItemID,
                    commitmentID: commitmentID
                )
            case let .dependencyViolation(blockID, workItemID, dependencyID):
                guard let commitmentID = itemCommitments[workItemID] else {
                    throw PlanningError.missingWorkItem(workItemID)
                }
                return .dependencyInvalidated(
                    blockID: blockID,
                    workItemID: workItemID,
                    dependencyID: dependencyID,
                    commitmentID: commitmentID
                )
            case let .ongoingExecutionOverlap(ongoingID, futureID):
                return .ongoingExecutionConflict(
                    ongoingBlockID: ongoingID,
                    futureBlockID: futureID,
                    commitmentID: nil
                )
            case .sourceNoLongerExecutable(let blockID):
                return .futureSourceNoLongerExecutable(
                    blockID: blockID,
                    commitmentID: nil
                )
            }
        }
    }

    private static func incompleteEvidenceReasons(
        context: PlanningContext
    ) throws -> [ReplanNeedReason] {
        var result: [ReplanNeedReason] = []
        for scope in [PressureScope.requiredOnly, .committedMinimums] {
            guard let profile = context.timeState.temporalPressure.profiles.first(where: {
                $0.scope == scope
            }) else {
                throw PlanningError.inconsistentSnapshot("missingPressureProfile")
            }
            guard case let .incomplete(_, unknownCommitmentIDs) = profile.completeness else {
                continue
            }
            if unknownCommitmentIDs.isEmpty {
                result.append(.planningEvidenceIncomplete(commitmentID: nil))
            } else {
                result.append(contentsOf: unknownCommitmentIDs.map {
                    .planningEvidenceIncomplete(commitmentID: $0)
                })
            }
        }
        return result
    }

    private static func minimumDeficitReasons(
        context: PlanningContext,
        commitments: [CommitmentID: ResolvedCommitment],
        alignments: [CommitmentID: CommitmentAlignment]
    ) -> [ReplanNeedReason] {
        let feasibility = recoveryFeasibility(
            scope: .committedMinimums,
            context: context
        )
        return alignments.values.compactMap { alignment in
            guard let commitment = commitments[alignment.commitmentID],
                  commitment.policy.strength == .intended,
                  commitment.policy.allocationTarget.minimum != nil,
                  Self.isPositive(alignment.minimumDeficit) else { return nil }
            return .minimumCoverageLost(
                commitmentID: alignment.commitmentID,
                feasibility: feasibility
            )
        }
    }

    private static func blockedWorkReasons(
        context: PlanningContext,
        commitments: [CommitmentID: ResolvedCommitment]
    ) -> [ReplanNeedReason] {
        let blocked = Dictionary(grouping: context.workGraph.items.filter {
            $0.kind == .unblock
        }, by: \.commitmentID)
        return blocked.keys.sorted().compactMap { id in
            guard let commitment = commitments[id],
                  commitment.policy.strength == .required else { return nil }
            return .requiredWorkAtRisk(commitmentID: id, blockID: nil)
        }
    }

    private static func routineTargetExceededReasons(
        context: PlanningContext
    ) -> [ReplanNeedReason] {
        context.routinePeriodTargetEvidence.compactMap { evidence in
            let remainingCapacity = max(0, evidence.desired.value - evidence.realized.value)
            guard evidence.futureScheduled.value > remainingCapacity else {
                return nil
            }
            return .routinePeriodTargetExceeded(evidence: evidence)
        }
    }

    private static func meaningfulObservations(
        _ observations: [PlanExecutionObservation],
        context: PlanningContext,
        asOf: Date
    ) -> [PlanExecutionObservation] {
        observations.filter { observation in
            let inCurrentHorizon = observation.plannedInterval.end > context.horizon.start
            let appliesToCurrentRoutinePeriod: Bool = {
                guard case let .routine(routineID) = observation.source,
                      let routineID else { return false }
                return context.routinePeriodTargetEvidence.contains {
                    $0.routineID == routineID
                        && observation.plannedInterval.start < $0.period.end
                        && observation.plannedInterval.end > $0.period.start
                }
            }()
            let shouldConsider = inCurrentHorizon || appliesToCurrentRoutinePeriod
            let ended = observation.plannedInterval.end <= asOf
            let ongoing: Bool
            if case .observed(let evidence) = observation.executionEvidence {
                ongoing = evidence.isOngoing
            } else {
                ongoing = false
            }
            return shouldConsider && (ended || ongoing)
        }.sorted { lhs, rhs in
            if lhs.plannedInterval.start != rhs.plannedInterval.start {
                return lhs.plannedInterval.start < rhs.plannedInterval.start
            }
            return lhs.scheduledBlockID.uuidString < rhs.scheduledBlockID.uuidString
        }
    }

    private static func observationReasons(
        _ observation: PlanExecutionObservation,
        commitment: ResolvedCommitment?,
        alignment: CommitmentAlignment?,
        context: PlanningContext
    ) -> [ReplanNeedReason] {
        switch observation.executionEvidence {
        case .none:
            return unknownOutcomeReasons(
                observation,
                commitment: commitment,
                alignment: alignment,
                context: context
            )

        case .conflicting:
            guard let commitment else {
                return [.executionObservedWithoutPlanningImpact(
                    blockID: observation.scheduledBlockID
                )]
            }
            if commitment.policy.strength == .required
                || (commitment.policy.allocationTarget.minimum != nil
                    && (Self.isPositive(alignment?.minimumDeficit)
                        || alignment?.minimumDeficit == nil)) {
                return [.conflictingExecutionEvidence(
                    blockID: observation.scheduledBlockID,
                    commitmentID: commitment.id
                )]
            }
            return [.executionObservedWithoutPlanningImpact(
                blockID: observation.scheduledBlockID
            )]

        case .explicitlyNotExecuted:
            return confirmedLossReasons(
                observation,
                commitment: commitment,
                alignment: alignment,
                context: context
            )

        case .observed:
            if case .explicitlyPartial = observation.completion {
                return confirmedLossReasons(
                    observation,
                    commitment: commitment,
                    alignment: alignment,
                    context: context
                )
            }
            return [.executionObservedWithoutPlanningImpact(
                blockID: observation.scheduledBlockID
            )]
        }
    }

    private static func unknownOutcomeReasons(
        _ observation: PlanExecutionObservation,
        commitment: ResolvedCommitment?,
        alignment: CommitmentAlignment?,
        context: PlanningContext
    ) -> [ReplanNeedReason] {
        guard let commitment else { return [] }
        if commitment.policy.strength == .required,
           pressureLevel(.requiredOnly, context: context) != .normal {
            return [.executionOutcomeConfirmationRequired(
                blockID: observation.scheduledBlockID,
                commitmentID: commitment.id
            )]
        }
        if commitment.policy.allocationTarget.minimum != nil,
           (Self.isPositive(alignment?.minimumDeficit) || alignment?.minimumDeficit == nil) {
            return [.executionOutcomeConfirmationRequired(
                blockID: observation.scheduledBlockID,
                commitmentID: commitment.id
            )]
        }
        return []
    }

    private static func confirmedLossReasons(
        _ observation: PlanExecutionObservation,
        commitment: ResolvedCommitment?,
        alignment: CommitmentAlignment?,
        context: PlanningContext
    ) -> [ReplanNeedReason] {
        guard let commitment else {
            return [.executionObservedWithoutPlanningImpact(
                blockID: observation.scheduledBlockID
            )]
        }
        if commitment.policy.strength == .required {
            if pressureLevel(.requiredOnly, context: context) == .infeasible {
                return [.requiredWorkInfeasible(
                    commitmentID: commitment.id,
                    blockID: observation.scheduledBlockID
                )]
            }
            return [.requiredWorkAtRisk(
                commitmentID: commitment.id,
                blockID: observation.scheduledBlockID
            )]
        }
        if commitment.policy.allocationTarget.minimum != nil,
           Self.isPositive(alignment?.minimumDeficit) {
            return [.minimumCoverageLost(
                commitmentID: commitment.id,
                feasibility: recoveryFeasibility(
                    scope: .committedMinimums,
                    context: context
                )
            )]
        }
        if Self.isPositive(alignment?.desiredDeficit) {
            return [.targetCoverageLost(commitmentID: commitment.id)]
        }
        return [.executionObservedWithoutPlanningImpact(
            blockID: observation.scheduledBlockID
        )]
    }

    private static func commitment(
        for source: PlanExecutionSourceSnapshot,
        commitments: [ResolvedCommitment]
    ) -> ResolvedCommitment? {
        let matches: [ResolvedCommitment]
        switch source {
        case let .project(projectID, stepID):
            // A task's own commitment is `.workItem`, which stored rows canonicalize to (step 1).
            let step = stepID.flatMap { id in
                commitments.first { $0.source == .workItem(workItemID: id) }
                    ?? commitments.first { $0.source == .projectStep(projectStepID: id) }
            }
            if let step { return step }
            guard let projectID else { return nil }
            matches = commitments.filter { $0.source == .project(projectID: projectID) }
        case .routine(let routineID):
            guard let routineID else { return nil }
            matches = commitments.filter { $0.source == .routine(routineID: routineID) }
        case .scheduledBlock:
            return nil
        }
        return matches.sorted { $0.id < $1.id }.first
    }

    private static func recoveryFeasibility(
        scope: PressureScope,
        context: PlanningContext
    ) -> CoverageRecoveryFeasibility {
        guard let profile = context.timeState.temporalPressure.profiles.first(where: {
            $0.scope == scope
        }) else { return .incomplete }
        if case .incomplete = profile.completeness { return .incomplete }
        guard profile.routineDayShortfalls.isEmpty else { return .infeasible }
        return profile.level == .infeasible ? .infeasible : .recoverable
    }

    private static func pressureLevel(
        _ scope: PressureScope,
        context: PlanningContext
    ) -> PressureLevel? {
        context.timeState.temporalPressure.profiles.first { $0.scope == scope }?.level
    }

    private static func isPositive(_ value: TargetAmount?) -> Bool {
        switch value {
        case .duration(let duration): duration.minutes > 0
        case .occurrences(let count): count.value > 0
        case nil: false
        }
    }
}
