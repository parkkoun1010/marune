import Foundation

protocol ProposalRanking: Sendable {
    func rank(_ proposals: [PlanningProposal]) throws -> RankedProposalSet?
}

/// Compares only hard-valid proposals. Placement quality may resolve geometry
/// alternatives within one allocation plan, but it never resolves Phase 6E
/// policy ambiguity across distinct allocation-plan identities.
struct ProposalRanker: ProposalRanking, Sendable {
    func rank(_ proposals: [PlanningProposal]) throws -> RankedProposalSet? {
        let valid = proposals.filter { $0.validation == .valid }
        guard !valid.isEmpty else { return nil }
        let canonical = try canonicalRepresentatives(valid)
        let groups = Dictionary(grouping: canonical, by: \.allocationPlanKey)
        var survivors: [PlanningProposal] = []
        var placementAmbiguous = false
        for key in groups.keys.sorted() {
            let frontier = placementFrontier(groups[key, default: []])
            survivors.append(contentsOf: frontier)
            if frontier.count > 1 { placementAmbiguous = true }
        }
        survivors = try stabilityOrdered(survivors)

        if groups.count > 1 {
            return try RankedProposalSet(
                primary: nil,
                alternatives: survivors,
                ambiguity: .allocationPreferenceRequired(survivors.map(\.id))
            )
        }
        if survivors.count == 1 {
            return try RankedProposalSet(
                primary: survivors[0],
                alternatives: [],
                ambiguity: nil
            )
        }
        return try RankedProposalSet(
            primary: nil,
            alternatives: survivors,
            ambiguity: placementAmbiguous
                ? .placementPreferenceRequired(survivors.map(\.id))
                : .multipleEquivalentSafePlans(survivors.map(\.id))
        )
    }

    func dominates(_ lhs: PlanningProposal, _ rhs: PlanningProposal) -> Bool {
        guard lhs.allocationPlanKey == rhs.allocationPlanKey else { return false }
        return qualityComparison(lhs.quality, rhs.quality) == .leftDominates
    }

    private func placementFrontier(
        _ proposals: [PlanningProposal]
    ) -> [PlanningProposal] {
        proposals.filter { candidate in
            !proposals.contains { other in
                other.id != candidate.id && dominates(other, candidate)
            }
        }
    }

    private func canonicalRepresentatives(
        _ proposals: [PlanningProposal]
    ) throws -> [PlanningProposal] {
        var values: [ProposalEquivalenceKey: PlanningProposal] = [:]
        for proposal in try stabilityOrdered(proposals) {
            let key = ProposalEquivalenceKey(
                allocationPlanKey: proposal.allocationPlanKey,
                projectedState: proposal.projectedState,
                quality: proposal.quality,
                tradeoffs: proposal.tradeoffs,
                changeCosts: proposal.existingBlockChanges.map(\.cost).sorted {
                    costRank($0) < costRank($1)
                }
            )
            if values[key] == nil { values[key] = proposal }
        }
        return Array(values.values)
    }

    /// Sorts by what each proposal changes. A proposal ID embeds the read time
    /// through its revision, so sorting by ID would redraw the choice on every
    /// read of the same data.
    private func stabilityOrdered(
        _ proposals: [PlanningProposal]
    ) throws -> [PlanningProposal] {
        try proposals.map { (order: try ProposalStabilityOrder($0), proposal: $0) }
            .sorted { $0.order < $1.order }
            .map(\.proposal)
    }

    private func qualityComparison(
        _ lhs: PlacementQualityFacts,
        _ rhs: PlacementQualityFacts
    ) -> ProposalQualityComparison {
        let pairs: [(Int, Int, Bool)] = [
            (lhs.criticalWindowsConsumed, rhs.criticalWindowsConsumed, false),
            (lhs.remainingAlternativeWindows, rhs.remainingAlternativeWindows, true),
            (lhs.lowConfidenceTightPlacements, rhs.lowConfidenceTightPlacements, false),
            (lhs.tightReservePlacements, rhs.tightReservePlacements, false),
            (lhs.existingBlockChangeCount, rhs.existingBlockChangeCount, false),
            (lhs.changeCosts.high, rhs.changeCosts.high, false),
            (lhs.changeCosts.medium, rhs.changeCosts.medium, false),
            (lhs.changeCosts.low, rhs.changeCosts.low, false),
        ]
        var leftBetter = false
        var rightBetter = false
        for (left, right, higherIsBetter) in pairs where left != right {
            let leftWins = higherIsBetter ? left > right : left < right
            if leftWins { leftBetter = true } else { rightBetter = true }
        }
        return switch (leftBetter, rightBetter) {
        case (false, false): .equal
        case (true, false): .leftDominates
        case (false, true): .rightDominates
        case (true, true): .incomparable
        }
    }

    private func costRank(_ value: ScheduleChangeCost) -> Int {
        switch value {
        case .low: 0
        case .medium: 1
        case .high: 2
        }
    }
}

enum ProposalQualityComparison: Equatable, Sendable {
    case equal
    case leftDominates
    case rightDominates
    case incomparable
}

private struct ProposalEquivalenceKey: Hashable {
    let allocationPlanKey: String
    let projectedState: PlanningTimeState?
    let quality: PlacementQualityFacts
    let tradeoffs: [ProposalTradeoff]
    let changeCosts: [ScheduleChangeCost]
}

/// Decision 334's stability cost, then the earlier time, then content that does
/// not change between reads. The ID only separates identical content.
private struct ProposalStabilityOrder: Comparable {
    let cost: ReplanStabilityCost
    let starts: [Date]
    let content: [String]
    let id: PlanningProposalID

    init(_ proposal: PlanningProposal) throws {
        cost = try ReplanStabilityCost.calculate(
            cohort: proposal.existingBlockChanges.map {
                ReplanCohortPlacement(
                    blockID: $0.blockID,
                    originalInterval: $0.before,
                    proposedInterval: $0.after
                )
            }
        )
        starts = proposal.existingBlockChanges.map(\.after.start).sorted()
            + proposal.scheduleCandidates.map(\.interval.start).sorted()
        content = [proposal.allocationPlanKey] + PlacementIdentity.contentComponents(
            scheduleCandidates: proposal.scheduleCandidates,
            existingBlockChanges: proposal.existingBlockChanges,
            existingBlockCancellations: proposal.existingBlockCancellations
        )
        id = proposal.id
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        let left = (
            lhs.cost.movedBlockCount,
            lhs.cost.totalAbsoluteStartDisplacementSeconds,
            lhs.cost.relativeOrderInversionCount
        )
        let right = (
            rhs.cost.movedBlockCount,
            rhs.cost.totalAbsoluteStartDisplacementSeconds,
            rhs.cost.relativeOrderInversionCount
        )
        if left != right { return left < right }
        if lhs.starts != rhs.starts { return lhs.starts.lexicographicallyPrecedes(rhs.starts) }
        if lhs.content != rhs.content { return lhs.content.lexicographicallyPrecedes(rhs.content) }
        return lhs.id < rhs.id
    }
}
