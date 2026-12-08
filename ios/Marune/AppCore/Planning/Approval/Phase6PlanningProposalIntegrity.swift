import CryptoKit
import Foundation

enum PlanningProposalContentIdentity {
    static let version = "phase6g-proposal-content-v1"

    static func make(_ proposal: PlanningProposal) -> ProposalFingerprint {
        var components: [String] = [
            proposal.id.rawValue,
            proposal.revision.rawValue,
            proposal.allocationPlanKey,
            PlacementIdentity.allocationPlanKey(proposal.allocationPlan),
        ]
        if let scope = proposal.revisionScope {
            components += [
                scope.canonicalizationVersion,
                date(scope.referenceNow),
                date(scope.horizon.start),
                date(scope.horizon.end),
                date(scope.evidenceStart),
                String(scope.entityLimit),
            ]
            // Preserve the Phase 6G golden for the legacy/default scope while
            // binding the new explicit candidate-time authority into exact
            // approval content identity.
            if scope.capacityAuthority != .explicitFactsOnly {
                components += [
                    "capacity-authority",
                    scope.capacityAuthority.rawValue,
                ]
            }
            if let request = scope.workItemRequest {
                components.append("work-item-planning-request-v1")
                components += request.canonicalComponents
            }
            components += scope.confirmedIntents.map(\.canonicalOrderKey)
        } else {
            components.append("missing-revision-scope")
        }
        components += proposal.scheduleCandidates
            .sorted(by: PlacementIdentity.candidateOrder)
            .flatMap(candidateComponents)
        if let witness = proposal.requestFeasibilityWitness {
            components += [
                "work-item-request-feasibility-v1",
                witness.proposalID.rawValue,
                witness.contentFingerprint,
            ]
        }
        components += proposal.existingBlockChanges
            .sorted(by: PlacementIdentity.changeOrder)
            .flatMap(changeComponents)
        if !proposal.existingBlockCancellations.isEmpty {
            components.append("existing-block-cancellation-v1")
            components += proposal.existingBlockCancellations
                .sorted(by: PlacementIdentity.cancellationOrder)
                .flatMap(PlacementIdentity.cancellationComponents)
        }
        components += proposal.reasons.map(\.rawValue).sorted()
        components += proposal.tradeoffs.sorted(by: tradeoffOrder).flatMap {
            [
                $0.kind.rawValue,
                $0.commitmentIDs.map(\.rawValue).joined(separator: ","),
                $0.workItemIDs.map(\.rawValue).joined(separator: ","),
            ]
        }
        components += qualityComponents(proposal.quality)
        components += [
            String(proposal.searchEvidence.exploredStates),
            String(proposal.searchEvidence.stateLimit),
            String(proposal.searchEvidence.candidateLimit),
            String(proposal.searchEvidence.limitReached),
            String(reflecting: proposal.projectedState),
            String(reflecting: proposal.validation),
        ]
        return ProposalFingerprint(rawValue: digest(components))
    }

    static func expectedProposalID(_ proposal: PlanningProposal) -> PlanningProposalID {
        PlacementIdentity.proposalID(
            revision: proposal.revision,
            placement: PlacementDraft(
                allocationPlanKey: proposal.allocationPlanKey,
                allocationPlan: proposal.allocationPlan,
                scheduleCandidates: proposal.scheduleCandidates,
                existingBlockChanges: proposal.existingBlockChanges,
                existingBlockCancellations: proposal.existingBlockCancellations,
                quality: proposal.quality,
                searchEvidence: proposal.searchEvidence
            ),
            workItemRequest: proposal.revisionScope?.workItemRequest,
            requestFeasibilityFingerprint:
                proposal.requestFeasibilityWitness?.contentFingerprint
        )
    }

    private static func candidateComponents(_ value: ScheduleCandidate) -> [String] {
        [
            value.allocationGrantKey,
            value.commitmentID.rawValue,
            value.workItemID.rawValue,
            String(value.tier.rawValue),
            amount(value.allocatedAmount),
            date(value.interval.start),
            date(value.interval.end),
            value.reasons.map(\.rawValue).sorted().joined(separator: ","),
        ]
    }

    private static func changeComponents(_ value: ExistingBlockChange) -> [String] {
        [
            value.blockID.uuidString.lowercased(),
            date(value.before.start),
            date(value.before.end),
            date(value.after.start),
            date(value.after.end),
            value.cost.rawValue,
        ]
    }

    private static func qualityComponents(_ value: PlacementQualityFacts) -> [String] {
        [
            String(value.criticalWindowsConsumed),
            String(value.remainingAlternativeWindows),
            String(value.lowConfidenceTightPlacements),
            String(value.tightReservePlacements),
            String(value.existingBlockChangeCount),
            String(value.changeCosts.low),
            String(value.changeCosts.medium),
            String(value.changeCosts.high),
            value.planExecutionFit.rawValue,
            value.continuity.rawValue,
        ]
    }

    private static func amount(_ value: TargetAmount) -> String {
        switch value {
        case .duration(let duration): "duration:\(duration.minutes)"
        case .occurrences(let count): "occurrences:\(count.value)"
        }
    }

    private static func tradeoffOrder(
        _ lhs: ProposalTradeoff,
        _ rhs: ProposalTradeoff
    ) -> Bool {
        if lhs.kind != rhs.kind { return lhs.kind.rawValue < rhs.kind.rawValue }
        if lhs.commitmentIDs != rhs.commitmentIDs {
            return lhs.commitmentIDs.lexicographicallyPrecedes(rhs.commitmentIDs)
        }
        return lhs.workItemIDs.lexicographicallyPrecedes(rhs.workItemIDs)
    }

    private static func date(_ value: Date) -> String {
        String(value.timeIntervalSinceReferenceDate.bitPattern)
    }

    private static func digest(_ components: [String]) -> String {
        let payload = Data(([version] + components).joined(separator: "\u{1f}").utf8)
        return SHA256.hash(data: payload)
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

struct PlanningProposalIntegrityValidator: Sendable {
    func validate(
        proposal: PlanningProposal,
        approval: PlanningApproval
    ) throws -> PlanningRevisionScope {
        guard approval.proposalID == proposal.id,
              approval.revision == proposal.revision else {
            throw PlanningApplyError.approvalMismatch
        }
        guard let scope = proposal.revisionScope else {
            throw PlanningApplyError.missingRevisionScope
        }
        guard scope.canonicalizationVersion == PlanningRevisionGenerator.version,
              proposal.allocationPlanKey
                == PlacementIdentity.allocationPlanKey(proposal.allocationPlan),
              proposal.id == PlanningProposalContentIdentity.expectedProposalID(proposal),
              Self.validWitness(proposal),
              approval.proposalFingerprint
                == PlanningProposalContentIdentity.make(proposal),
              proposal.validation == .valid else {
            throw PlanningApplyError.proposalIntegrityMismatch
        }
        return scope
    }

    private static func validWitness(_ proposal: PlanningProposal) -> Bool {
        guard proposal.revisionScope?.workItemRequest != nil else {
            return proposal.requestFeasibilityWitness == nil
        }
        guard let witness = proposal.requestFeasibilityWitness else { return false }
        return witness.proposalID == proposal.id
            && witness.contentFingerprint
                == PlacementIdentity.requestFeasibilityFingerprint(witness.placement)
    }
}
