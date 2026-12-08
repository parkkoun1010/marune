import Foundation

protocol PlanningProposalBuilding: Sendable {
    func build(
        from candidate: SimulatedScheduleCandidate,
        validation: ProposalValidationResult
    ) -> PlanningProposal?
}

struct PlanningProposalBuilder: PlanningProposalBuilding, Sendable {
    func build(
        from candidate: SimulatedScheduleCandidate,
        validation: ProposalValidationResult
    ) -> PlanningProposal? {
        guard validation == .valid else { return nil }
        let placement = candidate.placement
        let reasons = Array(Set(
            placement.allocationPlan.grants.flatMap(\.reasons)
                + placement.scheduleCandidates.flatMap(\.reasons)
                + (placement.existingBlockChanges.isEmpty
                    && placement.existingBlockCancellations.isEmpty
                    ? [] : [.reducesScheduleDisruption])
        )).sorted { $0.rawValue < $1.rawValue }
        let tradeoffs = proposalTradeoffs(candidate)
        return PlanningProposal(
            id: PlacementIdentity.proposalID(
                revision: candidate.basedOnRevision,
                placement: placement
            ),
            revision: candidate.basedOnRevision,
            allocationPlanKey: placement.allocationPlanKey,
            allocationPlan: placement.allocationPlan,
            scheduleCandidates: placement.scheduleCandidates,
            existingBlockChanges: placement.existingBlockChanges,
            existingBlockCancellations: placement.existingBlockCancellations,
            projectedState: candidate.projectedState,
            tradeoffs: tradeoffs,
            quality: placement.quality,
            searchEvidence: placement.searchEvidence,
            reasons: reasons,
            validation: validation
        )
    }

    private func proposalTradeoffs(
        _ candidate: SimulatedScheduleCandidate
    ) -> [ProposalTradeoff] {
        let placement = candidate.placement
        var values: [ProposalTradeoff] = []
        let desiredDeficitIDs = candidate.projectedState.allocationAlignment.commitments
            .filter { $0.desiredDeficit?.isPositive == true }
            .map(\.commitmentID)
        if !desiredDeficitIDs.isEmpty {
            values.append(ProposalTradeoff(
                kind: .leavesDesiredUnmet,
                commitmentIDs: desiredDeficitIDs
            ))
        }
        if !placement.existingBlockChanges.isEmpty
            || !placement.existingBlockCancellations.isEmpty {
            values.append(ProposalTradeoff(kind: .usesSystemMovableBlock))
        }
        if placement.quality.remainingAlternativeWindows == 0,
           placement.scheduleCandidates.contains(where: {
               $0.reasons.contains(.usesScarceExecutionWindow)
           }) {
            values.append(ProposalTradeoff(
                kind: .lowManeuverability,
                workItemIDs: placement.scheduleCandidates.map(\.workItemID)
            ))
        }
        if placement.quality.tightReservePlacements > 0 {
            values.append(ProposalTradeoff(
                kind: .tightReserve,
                workItemIDs: placement.scheduleCandidates.map(\.workItemID)
            ))
        }
        let early = placement.scheduleCandidates.filter {
            $0.reasons.contains(.usesScarceExecutionWindow)
        }.map(\.workItemID)
        if !early.isEmpty {
            values.append(ProposalTradeoff(
                kind: .requiresEarlyCriticalWork,
                workItemIDs: early
            ))
        }
        let lowConfidence = placement.scheduleCandidates.filter {
            $0.reasons.contains(.compensatesForLowEstimateConfidence)
        }.map(\.workItemID)
        if !lowConfidence.isEmpty {
            values.append(ProposalTradeoff(
                kind: .lowEstimateConfidence,
                workItemIDs: lowConfidence
            ))
        }
        return Array(Set(values)).sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind.rawValue < rhs.kind.rawValue }
            if lhs.commitmentIDs != rhs.commitmentIDs {
                return lhs.commitmentIDs.lexicographicallyPrecedes(rhs.commitmentIDs)
            }
            return lhs.workItemIDs.lexicographicallyPrecedes(rhs.workItemIDs)
        }
    }
}

private extension TargetAmount {
    var isPositive: Bool {
        switch self {
        case .duration(let duration): duration.minutes > 0
        case .occurrences(let count): count.value > 0
        }
    }
}
