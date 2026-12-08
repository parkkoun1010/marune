import Foundation

protocol ProposalValidating: Sendable {
    func validate(
        candidate: SimulatedScheduleCandidate,
        in context: PlanningContext
    ) -> ProposalValidationResult
}

/// Fail-closed validation. Hard violations are rejected and never converted to
/// ranking penalties or repaired by changing the allocation.
struct ProposalValidator: ProposalValidating, Sendable {
    func validate(
        candidate: SimulatedScheduleCandidate,
        in context: PlanningContext
    ) -> ProposalValidationResult {
        var failures: [ValidationFailure] = []
        if candidate.basedOnRevision != context.revision {
            failures.append(.revisionOriginMismatch)
        }
        let placement = candidate.placement
        let items = Dictionary(uniqueKeysWithValues: context.workGraph.items.map {
            ($0.id, $0)
        })
        let estimates = Dictionary(uniqueKeysWithValues: context.demandEstimates.map {
            ($0.workItemID, $0)
        })
        let commitments = Dictionary(uniqueKeysWithValues: context.commitments.map {
            ($0.id, $0)
        })
        let horizon = context.resources.horizon

        if let request = context.workItemRequest,
           !WorkItemPlanningRequestContract.acceptsEvaluation(
               placement: placement,
               request: request
           ) {
            failures.append(.workItemRequestContractViolation(
                WorkItemPlanningRequestContract.targetID(request)
            ))
        }

        validateAllocationIntegrity(
            placement,
            items: items,
            estimates: estimates,
            failures: &failures
        )
        validateGeometry(
            placement,
            items: items,
            resources: context.resources,
            horizon: horizon,
            failures: &failures
        )
        validateFlexibleProtection(
            placement,
            resources: context.resources,
            failures: &failures
        )
        validateDependencies(
            placement,
            items: items,
            failures: &failures
        )
        validateExistingChanges(
            placement,
            resources: context.resources,
            failures: &failures
        )
        validateExistingCancellations(
            placement,
            context: context,
            failures: &failures
        )
        validateRequiredCoverage(
            placement,
            items: items,
            estimates: estimates,
            commitments: commitments,
            failures: &failures
        )

        let canonical = Array(Set(failures)).sorted {
            String(describing: $0) < String(describing: $1)
        }
        return canonical.isEmpty ? .valid : .invalid(canonical)
    }

    private func validateFlexibleProtection(
        _ placement: PlacementDraft,
        resources: ResourceModel,
        failures: inout [ValidationFailure]
    ) {
        let changes = Dictionary(uniqueKeysWithValues: placement.existingBlockChanges.map {
            ($0.blockID, $0.after)
        })
        let cancelledIDs = Set(placement.existingBlockCancellations.map(\.blockID))
        let existing = resources.existingBlocks.filter {
            $0.occupiesCapacity && !cancelledIDs.contains($0.blockID)
        }.map {
            changes[$0.blockID] ?? $0.interval
        }
        let unavailable = resources.windows.filter {
            $0.kind != .allocatable
        }.map(\.interval)
        let violations = FlexibleProtectedCapacityEvaluator.violations(
            constraints: resources.flexibleProtectedCapacities,
            occupiedIntervals: placement.scheduleCandidates.map(\.interval)
                + existing
                + unavailable
        )
        failures.append(contentsOf: violations.map(
            ValidationFailure.flexibleProtectedCapacityViolated
        ))
    }

    private func validateAllocationIntegrity(
        _ placement: PlacementDraft,
        items: [WorkItemID: PlanningWorkItem],
        estimates: [WorkItemID: DemandEstimate],
        failures: inout [ValidationFailure]
    ) {
        let grants = placement.allocationPlan.grants.sorted(
            by: AllocationParetoFrontier.grantOrder
        )
        var knownKeys = Set<String>()
        for (index, grant) in grants.enumerated() {
            let key = PlacementIdentity.grantKey(
                planKey: placement.allocationPlanKey,
                canonicalIndex: index,
                grant: grant
            )
            knownKeys.insert(key)
            guard let item = items[grant.workItemID],
                  let estimate = estimates[grant.workItemID] else {
                failures.append(.missingReferencedWorkItem(grant.workItemID))
                continue
            }
            let values = placement.scheduleCandidates.filter {
                $0.allocationGrantKey == key
            }
            guard values.allSatisfy({
                $0.commitmentID == grant.commitmentID
                    && $0.workItemID == grant.workItemID
                    && $0.tier == grant.tier
            }) else {
                failures.append(.allocationAmountMismatch(grant.workItemID))
                continue
            }
            switch grant.amount {
            case .duration(let expected):
                let amountMinutes = values.reduce(0) { total, value in
                    guard case .duration(let duration) = value.allocatedAmount else {
                        return Int.min
                    }
                    return total == Int.min ? Int.min : total + duration.minutes
                }
                let intervalMinutes = values.reduce(0) {
                    $0 + $1.interval.durationMinutes
                }
                if amountMinutes != expected.minutes
                    || intervalMinutes != expected.minutes {
                    failures.append(.allocationAmountMismatch(item.id))
                }
            case .occurrences(let expected):
                let count = values.reduce(0) { total, value in
                    guard case .occurrences(let occurrences) = value.allocatedAmount else {
                        return Int.min
                    }
                    return total == Int.min ? Int.min : total + occurrences.value
                }
                if count != expected.value || values.contains(where: {
                    $0.interval.durationMinutes != estimate.planningDuration.minutes
                }) {
                    failures.append(.allocationAmountMismatch(item.id))
                }
            }
            switch item.divisibility {
            case .atomic:
                if values.count != 1 {
                    failures.append(.atomicWorkSplit(item.id))
                }
            case .divisible(let minimumChunk):
                if values.contains(where: {
                    $0.interval.durationMinutes < minimumChunk.minutes
                }) {
                    failures.append(.allocationAmountMismatch(item.id))
                }
            case .pieces:
                // Whole, or pieces of at least 30 minutes in quarter hours, one of which may keep
                // the minutes a length that is not a multiple of 15 leaves (step 1 S11).
                let lengths = values.map(\.interval.durationMinutes)
                if lengths.count > 1,
                   lengths.contains(where: { $0 < TaskPieces.minimumMinutes })
                    || lengths.filter({ $0 % TaskPieces.unitMinutes != 0 }).count > 1 {
                    failures.append(.allocationAmountMismatch(item.id))
                }
            }
        }
        for value in placement.scheduleCandidates
        where !knownKeys.contains(value.allocationGrantKey) {
            failures.append(.allocationAmountMismatch(value.workItemID))
        }
    }

    private func validateGeometry(
        _ placement: PlacementDraft,
        items: [WorkItemID: PlanningWorkItem],
        resources: ResourceModel,
        horizon: PlanningTimeInterval,
        failures: inout [ValidationFailure]
    ) {
        let candidates = placement.scheduleCandidates.sorted(
            by: PlacementIdentity.candidateOrder
        )
        for pair in zip(candidates, candidates.dropFirst())
        where PlacementIntervalGeometry.overlaps(pair.0.interval, pair.1.interval) {
            failures.append(.scheduleOverlap)
        }
        let allocatable = resources.windows.filter {
            $0.kind == .allocatable
        }.map(\.interval)
        let protected = resources.windows.filter {
            $0.kind == .protected
        }.map(\.interval)
        for value in candidates {
            guard let item = items[value.workItemID] else {
                failures.append(.missingReferencedWorkItem(value.workItemID))
                continue
            }
            if !PlacementIntervalGeometry.contains(horizon, value.interval)
                || !allocatable.contains(where: {
                    PlacementIntervalGeometry.contains($0, value.interval)
                }) {
                failures.append(.workSlotUnavailable(value.workItemID))
            }
            if protected.contains(where: {
                PlacementIntervalGeometry.overlaps($0, value.interval)
            }) {
                failures.append(.protectedTimeUsedWithoutConsent(value.workItemID))
            }
            let valid = (try? PlacementIntervalGeometry.validIntervals(
                for: item,
                horizon: horizon
            )) ?? []
            if !valid.contains(where: {
                PlacementIntervalGeometry.contains($0, value.interval)
            }) {
                failures.append(.outsideValidExecutionWindow(value.workItemID))
            }
        }
    }

    private func validateDependencies(
        _ placement: PlacementDraft,
        items: [WorkItemID: PlanningWorkItem],
        failures: inout [ValidationFailure]
    ) {
        let byWork = Dictionary(grouping: placement.scheduleCandidates, by: \.workItemID)
        for item in items.values {
            guard let values = byWork[item.id],
                  let start = values.map(\.interval.start).min() else { continue }
            for dependencyID in item.dependencies.sorted() {
                guard let dependencies = byWork[dependencyID],
                      let end = dependencies.map(\.interval.end).max(),
                      end <= start else {
                    failures.append(.dependencyViolation(
                        workItemID: item.id,
                        dependencyID: dependencyID
                    ))
                    continue
                }
            }
        }
    }

    private func validateExistingChanges(
        _ placement: PlacementDraft,
        resources: ResourceModel,
        failures: inout [ValidationFailure]
    ) {
        let original = Dictionary(uniqueKeysWithValues: resources.existingBlocks.map {
            ($0.blockID, $0)
        })
        let cancelledIDs = Set(placement.existingBlockCancellations.map(\.blockID))
        var changeByID: [UUID: ExistingBlockChange] = [:]
        for change in placement.existingBlockChanges {
            guard changeByID.updateValue(change, forKey: change.blockID) == nil,
                  let block = original[change.blockID],
                  block.interval == change.before,
                  change.before.durationSeconds == change.after.durationSeconds,
                  change.before != change.after else {
                failures.append(.illegalExistingBlockChange(change.blockID))
                continue
            }
            guard case .systemMovable(let expectedCost) = block.policy,
                  expectedCost == change.cost else {
                failures.append(.illegalExistingBlockChange(change.blockID))
                continue
            }
            let insideAllocatable = resources.windows.contains {
                $0.kind == .allocatable
                    && PlacementIntervalGeometry.contains($0.interval, change.after)
            }
            if !insideAllocatable || !block.executionConstraint.allows(change.after) {
                failures.append(.illegalExistingBlockChange(change.blockID))
            }
        }

        let finalBlocks = resources.existingBlocks.filter {
            $0.occupiesCapacity && !cancelledIDs.contains($0.blockID)
        }.map { block in
            (
                id: block.blockID,
                interval: changeByID[block.blockID]?.after ?? block.interval,
                isImmutable: block.policy == .immutable
            )
        }.sorted { lhs, rhs in
            if lhs.interval.start != rhs.interval.start {
                return lhs.interval.start < rhs.interval.start
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        // No proposal can clear an overlap of two immutable blocks, such as one
        // that has already passed, so that overlap does not reject it.
        for (index, block) in finalBlocks.enumerated() {
            for other in finalBlocks[(index + 1)...]
            where !(block.isImmutable && other.isImmutable)
                && PlacementIntervalGeometry.overlaps(block.interval, other.interval) {
                failures.append(.scheduleOverlap)
            }
        }
        for block in finalBlocks where placement.scheduleCandidates.contains(where: {
            PlacementIntervalGeometry.overlaps(block.interval, $0.interval)
        }) {
            failures.append(.scheduleOverlap)
        }
    }

    private func validateExistingCancellations(
        _ placement: PlacementDraft,
        context: PlanningContext,
        failures: inout [ValidationFailure]
    ) {
        let movingIDs = Set(placement.existingBlockChanges.map(\.blockID))
        do {
            try ProposalCancellationEligibilityValidator().validateSelection(
                placement.existingBlockCancellations,
                in: context,
                movingBlockIDs: movingIDs
            )
        } catch let error as ProposalCancellationError {
            switch error {
            case .duplicateBlockID(let id), .ineligibleBlock(let id, _):
                failures.append(.illegalExistingBlockCancellation(id))
            case .mutationOverlap(let id):
                failures.append(.overlappingExistingBlockMutation(id))
            case .coverageFloorViolated(let routineID, _, _),
                 .coverageUnavailable(let routineID):
                failures.append(.routineCancellationCoverageFloor(routineID))
            case .emptySelection, .invalidOverrideIdentity:
                for cancellation in placement.existingBlockCancellations {
                    failures.append(.illegalExistingBlockCancellation(
                        cancellation.blockID
                    ))
                }
            }
        } catch {
            for cancellation in placement.existingBlockCancellations {
                failures.append(.illegalExistingBlockCancellation(cancellation.blockID))
            }
        }
    }

    private func validateRequiredCoverage(
        _ placement: PlacementDraft,
        items: [WorkItemID: PlanningWorkItem],
        estimates: [WorkItemID: DemandEstimate],
        commitments: [CommitmentID: ResolvedCommitment],
        failures: inout [ValidationFailure]
    ) {
        let byWork = Dictionary(grouping: placement.scheduleCandidates, by: \.workItemID)
        for item in items.values where
            commitments[item.commitmentID]?.policy.strength == .required {
            guard let estimate = estimates[item.id] else {
                failures.append(.missingReferencedWorkItem(item.id))
                continue
            }
            let minutes = byWork[item.id, default: []].reduce(0) {
                $0 + $1.interval.durationMinutes
            }
            if minutes != estimate.planningDuration.minutes {
                failures.append(.requiredCommitmentDeficit(item.commitmentID))
            }
        }
    }
}
