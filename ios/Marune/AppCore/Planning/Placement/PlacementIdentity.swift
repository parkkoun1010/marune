import CryptoKit
import Foundation

enum PlacementIdentity {
    static let planVersion = "phase6f-allocation-plan-v1"
    static let proposalVersion = "phase6f-planning-proposal-v1"

    static func allocationPlanKey(_ plan: AllocationPlan) -> String {
        digest(version: planVersion, components: canonicalPlan(plan))
    }

    static func grantKey(
        planKey: String,
        canonicalIndex: Int,
        grant: AllocationGrant
    ) -> String {
        digest(version: "phase6f-allocation-grant-v1", components: [
            planKey,
            String(canonicalIndex),
            grant.commitmentID.rawValue,
            grant.workItemID.rawValue,
            String(grant.tier.rawValue),
            amount(grant.amount),
        ])
    }

    static func proposalID(
        revision: PlanningRevision,
        placement: PlacementDraft,
        workItemRequest: WorkItemPlanningRequest? = nil,
        requestFeasibilityFingerprint: String? = nil
    ) -> PlanningProposalID {
        var components = [revision.rawValue, placement.allocationPlanKey]
        if let workItemRequest {
            components.append("work-item-planning-request-v1")
            components += workItemRequest.canonicalComponents
        }
        if let requestFeasibilityFingerprint {
            components += [
                "work-item-request-feasibility-v1",
                requestFeasibilityFingerprint,
            ]
        }
        components += contentComponents(
            scheduleCandidates: placement.scheduleCandidates,
            existingBlockChanges: placement.existingBlockChanges,
            existingBlockCancellations: placement.existingBlockCancellations
        )
        return PlanningProposalID(rawValue: digest(
            version: proposalVersion,
            components: components
        ))
    }

    /// What a proposal changes, without the revision. The revision embeds the
    /// read time, so this stays the same across reads of the same data while
    /// the proposal ID does not.
    static func contentComponents(
        scheduleCandidates: [ScheduleCandidate],
        existingBlockChanges: [ExistingBlockChange],
        existingBlockCancellations: [ExistingBlockCancellation]
    ) -> [String] {
        var components: [String] = scheduleCandidates.sorted(by: candidateOrder).flatMap {
            [
                $0.allocationGrantKey,
                $0.commitmentID.rawValue,
                $0.workItemID.rawValue,
                amount($0.allocatedAmount),
                date($0.interval.start),
                date($0.interval.end),
            ]
        }
        components += existingBlockChanges.sorted(by: changeOrder).flatMap {
            [
                $0.blockID.uuidString.lowercased(),
                date($0.before.start),
                date($0.before.end),
                date($0.after.start),
                date($0.after.end),
                $0.cost.rawValue,
            ]
        }
        if !existingBlockCancellations.isEmpty {
            components.append("existing-block-cancellation-v1")
            components += existingBlockCancellations
                .sorted(by: cancellationOrder)
                .flatMap(cancellationComponents)
        }
        return components
    }

    static func requestFeasibilityFingerprint(
        _ placement: PlacementDraft
    ) -> String {
        var components = [placement.allocationPlanKey]
        components += canonicalPlan(placement.allocationPlan)
        components += placement.scheduleCandidates.sorted(by: candidateOrder).flatMap {
            [
                $0.allocationGrantKey,
                $0.commitmentID.rawValue,
                $0.workItemID.rawValue,
                String($0.tier.rawValue),
                amount($0.allocatedAmount),
                date($0.interval.start),
                date($0.interval.end),
                $0.reasons.map(\.rawValue).sorted().joined(separator: ","),
            ]
        }
        components += placement.existingBlockChanges.sorted(by: changeOrder).flatMap {
            [
                $0.blockID.uuidString.lowercased(),
                date($0.before.start),
                date($0.before.end),
                date($0.after.start),
                date($0.after.end),
                $0.cost.rawValue,
            ]
        }
        components += placement.existingBlockCancellations
            .sorted(by: cancellationOrder)
            .flatMap(cancellationComponents)
        components += [
            String(placement.quality.criticalWindowsConsumed),
            String(placement.quality.remainingAlternativeWindows),
            String(placement.quality.lowConfidenceTightPlacements),
            String(placement.quality.tightReservePlacements),
            String(placement.quality.existingBlockChangeCount),
            String(placement.searchEvidence.exploredStates),
            String(placement.searchEvidence.stateLimit),
            String(placement.searchEvidence.candidateLimit),
            String(placement.searchEvidence.limitReached),
        ]
        return digest(
            version: "work-item-request-feasibility-v1",
            components: components
        )
    }

    static func candidateOrder(_ lhs: ScheduleCandidate, _ rhs: ScheduleCandidate) -> Bool {
        if lhs.interval.start != rhs.interval.start {
            return lhs.interval.start < rhs.interval.start
        }
        if lhs.interval.end != rhs.interval.end { return lhs.interval.end < rhs.interval.end }
        if lhs.workItemID != rhs.workItemID { return lhs.workItemID < rhs.workItemID }
        return lhs.allocationGrantKey < rhs.allocationGrantKey
    }

    static func changeOrder(_ lhs: ExistingBlockChange, _ rhs: ExistingBlockChange) -> Bool {
        if lhs.before.start != rhs.before.start { return lhs.before.start < rhs.before.start }
        if lhs.before.end != rhs.before.end { return lhs.before.end < rhs.before.end }
        return lhs.blockID.uuidString < rhs.blockID.uuidString
    }

    static func cancellationOrder(
        _ lhs: ExistingBlockCancellation,
        _ rhs: ExistingBlockCancellation
    ) -> Bool {
        if lhs.before.start != rhs.before.start { return lhs.before.start < rhs.before.start }
        if lhs.before.end != rhs.before.end { return lhs.before.end < rhs.before.end }
        if lhs.routineID != rhs.routineID {
            return lhs.routineID.uuidString < rhs.routineID.uuidString
        }
        return lhs.blockID.uuidString < rhs.blockID.uuidString
    }

    /// An override cancellation keeps the identity it had before reasons existed.
    static func cancellationComponents(
        _ value: ExistingBlockCancellation
    ) -> [String] {
        [
            value.blockID.uuidString.lowercased(),
            value.routineID.uuidString.lowercased(),
            value.sourceKind.rawValue,
            date(value.before.start),
            date(value.before.end),
            value.beforePlanState.rawValue,
            value.overrideIdentity.canonicalOrderKey,
        ] + (value.reason == .routinePeriodTargetOverride ? [] : [value.reason.rawValue])
    }

    private static func canonicalPlan(_ plan: AllocationPlan) -> [String] {
        let grants = plan.grants.map {
            [
                "grant",
                $0.commitmentID.rawValue,
                $0.workItemID.rawValue,
                String($0.tier.rawValue),
                amount($0.amount),
            ].joined(separator: ":")
        }.sorted()
        let deficits = plan.deficits.map {
            [
                "deficit",
                $0.commitmentID.rawValue,
                String($0.tier.rawValue),
                amount($0.amount),
                String(describing: $0.failure),
            ].joined(separator: ":")
        }.sorted()
        let tradeoffs = plan.tradeoffs.map {
            [
                "tradeoff",
                $0.kind.rawValue,
                $0.commitmentIDs.map(\.rawValue).sorted().joined(separator: ","),
            ].joined(separator: ":")
        }.sorted()
        return grants + deficits + tradeoffs
    }

    private static func amount(_ value: TargetAmount) -> String {
        switch value {
        case .duration(let duration): "duration:\(duration.minutes)"
        case .occurrences(let count): "occurrences:\(count.value)"
        }
    }

    private static func date(_ value: Date) -> String {
        String(value.timeIntervalSinceReferenceDate.bitPattern)
    }

    private static func digest(version: String, components: [String]) -> String {
        let payload = Data(([version] + components).joined(separator: "\u{1f}").utf8)
        return SHA256.hash(data: payload)
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
