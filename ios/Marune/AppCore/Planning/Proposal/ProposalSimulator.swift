import Foundation

protocol ProposalSimulating: Sendable {
    func simulate(
        candidate: PlacementDraft,
        in context: PlanningContext
    ) throws -> SimulatedScheduleCandidate
}

/// Projects candidate coverage and remaining geometry without mutating Reality.
/// Pressure and Alignment reuse the Phase 6D evaluators; Sustainability retains
/// the original evidence-based state instead of forecasting human recovery.
struct ProposalSimulator: ProposalSimulating, Sendable {
    func simulate(
        candidate: PlacementDraft,
        in context: PlanningContext
    ) throws -> SimulatedScheduleCandidate {
        if let request = context.workItemRequest,
           !WorkItemPlanningRequestContract.acceptsEvaluation(
               placement: candidate,
               request: request
           ) {
            throw PlanningError.invalidRequest
        }
        try ProposalCancellationEligibilityValidator().validateSelection(
            candidate.existingBlockCancellations,
            in: context,
            movingBlockIDs: Set(candidate.existingBlockChanges.map(\.blockID))
        )
        let projectedCommitments = try commitments(
            after: candidate,
            original: context.commitments
        )
        let remaining = try remainingWork(
            after: candidate,
            context: context
        )
        let projectedResources = try resources(
            after: candidate,
            original: context.resources,
            cancellationModel: context.proposalCancellationReadModel
        )
        let snapshot = PlanningSnapshot(
            capturedAt: context.now,
            horizon: context.horizon,
            revision: context.revision,
            projects: [],
            projectSteps: [],
            routines: [],
            scheduledBlocks: [],
            executions: [],
            externalEvents: [],
            intentInputs: []
        )
        let pressure = try TemporalPressureEvaluator().evaluate(
            snapshot: snapshot,
            commitments: projectedCommitments,
            workGraph: remaining.graph,
            resources: projectedResources,
            demandEstimates: remaining.estimates
        )
        let alignment = try AllocationAlignmentEvaluator().evaluate(
            commitments: projectedCommitments
        )
        let projectedState = PlanningTimeState(
            temporalPressure: pressure,
            sustainabilityState: context.timeState.sustainabilityState,
            allocationAlignment: alignment
        )
        return SimulatedScheduleCandidate(
            placement: candidate,
            basedOnRevision: context.revision,
            projectedCommitments: projectedCommitments,
            projectedWorkGraph: remaining.graph,
            projectedResources: projectedResources,
            projectedDemandEstimates: remaining.estimates,
            projectedState: projectedState
        )
    }

    private func commitments(
        after candidate: PlacementDraft,
        original: [ResolvedCommitment]
    ) throws -> [ResolvedCommitment] {
        let grants = Dictionary(grouping: candidate.allocationPlan.grants, by: \.commitmentID)
        let cancelledByCommitment = Dictionary(grouping:
            candidate.existingBlockCancellations,
            by: {
                CommitmentResolver.commitmentID(
                    for: .routine(routineID: $0.routineID)
                )
            }
        )
        return try original.sorted { $0.id < $1.id }.map { commitment in
            guard commitment.policy.allocationTarget != .none else {
                return commitment
            }
            let targetKind = commitment.policy.allocationTarget.desired?.kind
            guard let targetKind,
                  let realized = commitment.coverage.realized,
                  let scheduled = commitment.coverage.alreadyScheduled,
                  realized.kind == targetKind,
                  scheduled.kind == targetKind else {
                throw PlanningError.inconsistentSnapshot(
                    "projectedCoverageUnavailable"
                )
            }
            let added = try grants[commitment.id, default: []].reduce(
                TargetAmount.zero(kind: targetKind)
            ) { partial, grant in
                guard grant.amount.kind == targetKind else {
                    throw TargetValidationError.kindMismatch
                }
                return try partial.adding(grant.amount)
            }
            let cancellationCount = cancelledByCommitment[commitment.id, default: []].count
            let reducedScheduled = try subtractOccurrences(
                cancellationCount,
                from: scheduled
            )
            let projectedScheduled = try reducedScheduled.adding(added)
            return ResolvedCommitment(
                id: commitment.id,
                source: commitment.source,
                policy: commitment.policy,
                intentSource: commitment.intentSource,
                coverage: try ResolvedCommitmentCoverage(
                    targetIntent: commitment.policy.allocationTarget,
                    realized: realized,
                    alreadyScheduled: projectedScheduled
                )
            )
        }
    }

    private func remainingWork(
        after candidate: PlacementDraft,
        context: PlanningContext
    ) throws -> (graph: WorkGraph, estimates: [DemandEstimate]) {
        let estimates = Dictionary(uniqueKeysWithValues: context.demandEstimates.map {
            ($0.workItemID, $0)
        })
        let candidatesByWork = Dictionary(
            grouping: candidate.scheduleCandidates,
            by: \.workItemID
        )
        var completed = Set<WorkItemID>()
        var remainingMinutes: [WorkItemID: Int] = [:]
        for item in context.workGraph.items {
            guard let estimate = estimates[item.id] else { continue }
            let placed = candidatesByWork[item.id, default: []]
            let placedMinutes = try sumMinutes(placed.map { $0.interval.durationMinutes })
            let remaining = max(0, estimate.planningDuration.minutes - placedMinutes)
            if remaining == 0, !placed.isEmpty {
                completed.insert(item.id)
            } else {
                remainingMinutes[item.id] = remaining
            }
        }

        let projectedItems = context.workGraph.items.compactMap { item -> PlanningWorkItem? in
            guard !completed.contains(item.id) else { return nil }
            return PlanningWorkItem(
                id: item.id,
                commitmentID: item.commitmentID,
                source: item.source,
                kind: item.kind,
                dependencies: item.dependencies.subtracting(completed),
                divisibility: item.divisibility,
                executionConstraint: item.executionConstraint
            )
        }
        let graph = try WorkGraph(items: projectedItems)
        let projectedEstimates = try projectedItems.compactMap { item -> DemandEstimate? in
            guard let original = estimates[item.id],
                  let remaining = remainingMinutes[item.id] else { return nil }
            return DemandEstimate(
                workItemID: item.id,
                nominalDuration: original.nominalDuration,
                planningDuration: try PlanningDuration(minutes: remaining),
                confidence: original.confidence,
                evidence: original.evidence
            )
        }.sorted { $0.workItemID < $1.workItemID }
        return (graph, projectedEstimates)
    }

    private func resources(
        after candidate: PlacementDraft,
        original: ResourceModel,
        cancellationModel: ProposalCancellationReadModel
    ) throws -> ResourceModel {
        let changeByID = Dictionary(uniqueKeysWithValues:
            candidate.existingBlockChanges.map { ($0.blockID, $0) }
        )
        let cancelledIDs = Set(candidate.existingBlockCancellations.map(\.blockID))
        let projectedBlocks: [ExistingBlockResource] = original.existingBlocks.compactMap { block in
            guard !cancelledIDs.contains(block.blockID) else { return nil }
            return ExistingBlockResource(
                blockID: block.blockID,
                interval: changeByID[block.blockID]?.after ?? block.interval,
                policy: block.policy,
                occupiesCapacity: block.occupiesCapacity,
                executionConstraint: block.executionConstraint,
                routineID: block.routineID
            )
        }
        let capacityResources = try capacityResources(
            after: candidate.existingBlockCancellations,
            projectedBlocks: projectedBlocks,
            original: original,
            cancellationModel: cancellationModel
        )
        let baseWindows = capacityResources.windows
        let occupied = projectedBlocks.filter(\.occupiesCapacity).map(\.interval)
            + candidate.scheduleCandidates.map(\.interval)
        let allocatable = try PlanningIntervalNormalizer.subtract(
            occupied: occupied,
            from: baseWindows.filter { $0.kind == .allocatable }.map(\.interval),
            within: original.horizon
        ).map { interval in
            ResourceWindow(
                interval: interval,
                kind: .allocatable,
                source: baseWindows.contains(where: {
                    $0.kind == .allocatable
                        && $0.source == .derivedCandidateTime
                        && PlacementIntervalGeometry.overlaps($0.interval, interval)
                }) ? .derivedCandidateTime : .explicitResourceFact
            )
        }
        let nonAllocatable = baseWindows.filter { $0.kind != .allocatable }
        let windows = (allocatable + nonAllocatable).sorted {
            if $0.interval.start != $1.interval.start {
                return $0.interval.start < $1.interval.start
            }
            if $0.interval.end != $1.interval.end {
                return $0.interval.end < $1.interval.end
            }
            return $0.kind.rawValue < $1.kind.rawValue
        }
        return ResourceModel(
            horizon: original.horizon,
            windows: windows,
            existingBlocks: projectedBlocks.sorted { lhs, rhs in
                if lhs.interval.start != rhs.interval.start {
                    return lhs.interval.start < rhs.interval.start
                }
                return lhs.blockID.uuidString < rhs.blockID.uuidString
            },
            flexibleProtectedCapacities: capacityResources.flexibleProtectedCapacities,
            routineLocalDays: original.routineLocalDays,
            blockingRecurringConstraints: original.blockingRecurringConstraints
        )
    }

    private func capacityResources(
        after cancellations: [ExistingBlockCancellation],
        projectedBlocks: [ExistingBlockResource],
        original: ResourceModel,
        cancellationModel: ProposalCancellationReadModel
    ) throws -> ResourceModel {
        guard !cancellations.isEmpty else {
            return original
        }
        guard let baseReality = cancellationModel.baseRealityResources,
              baseReality.horizon == original.horizon,
              baseReality.existingBlocks.isEmpty else {
            throw PlanningError.inconsistentSnapshot(
                "cancellationBaseRealityUnavailable"
            )
        }

        let blockFactsByID = Dictionary(uniqueKeysWithValues:
            cancellationModel.blocks.map { ($0.blockID, $0) }
        )
        var facts = baseReality.windows.map {
            ResourceWindowFact(interval: $0.interval, kind: $0.kind)
        }
        for block in projectedBlocks where block.occupiesCapacity {
            guard let kind = blockFactsByID[block.blockID]?.resourceWindowKind else {
                throw PlanningError.inconsistentSnapshot(
                    "projectedBlockResourceFactUnavailable"
                )
            }
            facts.append(ResourceWindowFact(interval: block.interval, kind: kind))
        }
        let recombined = ResourceModel(
            horizon: original.horizon,
            windows: try ResourceWindowNormalizer.normalize(
                facts,
                within: original.horizon
            ),
            existingBlocks: projectedBlocks,
            flexibleProtectedCapacities: baseReality.flexibleProtectedCapacities,
            routineLocalDays: original.routineLocalDays,
            blockingRecurringConstraints: original.blockingRecurringConstraints
        )
        return try CandidateTimeCapacityDeriver().derive(
            from: recombined,
            authority: cancellationModel.capacityAuthority
        )
    }

    private func subtractOccurrences(
        _ count: Int,
        from amount: TargetAmount
    ) throws -> TargetAmount {
        guard count > 0 else { return amount }
        guard case .occurrences(let scheduled) = amount,
              scheduled.value >= count else {
            throw PlanningError.inconsistentSnapshot(
                "projectedCancellationCoverageUnavailable"
            )
        }
        return .occurrences(try PlanningOccurrenceCount(scheduled.value - count))
    }

    private func sumMinutes(_ values: [Int]) throws -> Int {
        try values.reduce(0) { total, value in
            let (next, overflow) = total.addingReportingOverflow(value)
            guard !overflow else { throw PlanningError.quantityOverflow }
            return next
        }
    }
}
