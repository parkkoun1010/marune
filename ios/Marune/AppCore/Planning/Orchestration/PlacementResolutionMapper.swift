import CryptoKit
import Foundation

struct PlacementResolutionMapper: Sendable {
    func resolutions(
        failures: [PlacementFailure],
        plans: [AllocationPlan]
    ) -> [ResolutionOption] {
        let canonical = Array(Set(failures)).sorted {
            failureKey($0) < failureKey($1)
        }
        guard !canonical.isEmpty else {
            return [option(
                kind: .resolvePlacementConflict,
                failures: [.incompleteEvidence],
                commitments: commitmentIDs(plans),
                workItems: []
            )]
        }
        let grouped = Dictionary(grouping: canonical, by: resolutionKind)
        return grouped.keys.sorted { $0.rawValue < $1.rawValue }.map { kind in
            let values = grouped[kind, default: []]
            return option(
                kind: kind,
                failures: values,
                commitments: commitmentIDs(plans),
                workItems: workItemIDs(values)
            )
        }
    }

    private func resolutionKind(_ failure: PlacementFailure) -> ResolutionOptionKind {
        switch failure {
        case .protectedTimeRequired:
            .allowProtectedTime
        case .userAdjustableConstraintMustMove:
            .moveUserAdjustableConstraint
        case .missingDemand:
            .provideMissingInformation
        case .searchLimitReached:
            .searchLimitReached
        default:
            .resolvePlacementConflict
        }
    }

    private func option(
        kind: ResolutionOptionKind,
        failures: [PlacementFailure],
        commitments: [CommitmentID],
        workItems: [WorkItemID]
    ) -> ResolutionOption {
        let components = failures.map(failureKey).sorted()
            + commitments.map(\.rawValue).sorted()
            + workItems.map(\.rawValue).sorted()
        let payload = Data((["phase6g-placement-resolution-v1", kind.rawValue]
            + components).joined(separator: "\u{1f}").utf8)
        let id = SHA256.hash(data: payload)
            .map { String(format: "%02x", $0) }
            .joined()
        return ResolutionOption(
            id: id,
            kind: kind,
            commitmentIDs: commitments,
            workItemIDs: workItems,
            placementFailures: failures
        )
    }

    private func commitmentIDs(_ plans: [AllocationPlan]) -> [CommitmentID] {
        Array(Set(plans.flatMap { plan in
            plan.grants.map(\.commitmentID) + plan.deficits.map(\.commitmentID)
        })).sorted()
    }

    private func workItemIDs(_ failures: [PlacementFailure]) -> [WorkItemID] {
        Array(Set(failures.flatMap { failure -> [WorkItemID] in
            switch failure {
            case .noEligibleWindow(let id),
                 .noValidWindow(let id),
                 .dependencyCannotBeSatisfied(let id),
                 .atomicWorkCannotFit(let id),
                 .allocationAmountCannotBeFullyPlaced(let id),
                 .workItemRequestContractViolation(let id):
                [id]
            case .insufficientContiguousTime(let id, _):
                [id]
            case .missingDemand(let ids):
                ids
            default:
                []
            }
        })).sorted()
    }

    private func failureKey(_ failure: PlacementFailure) -> String {
        switch failure {
        case .insufficientTime(let required, let available):
            "insufficientTime:\(required.minutes):\(available.minutes)"
        case .protectedTimeRequired(let duration):
            "protectedTimeRequired:\(duration.minutes)"
        case .minimumConflict(let ids):
            "minimumConflict:\(ids.map(\.rawValue).sorted().joined(separator: ","))"
        case .noEligibleWindow(let id): "noEligibleWindow:\(id.rawValue)"
        case .sustainabilityConflict: "sustainabilityConflict"
        case .userDecisionRequired: "userDecisionRequired"
        case .allocationCapacityExhausted: "allocationCapacityExhausted"
        case .missingDemand(let ids):
            "missingDemand:\(ids.map(\.rawValue).sorted().joined(separator: ","))"
        case .incompleteEvidence: "incompleteEvidence"
        case .noValidWindow(let id): "noValidWindow:\(id.rawValue)"
        case .insufficientContiguousTime(let id, let duration):
            "insufficientContiguousTime:\(id.rawValue):\(duration.minutes)"
        case .dependencyCannotBeSatisfied(let id):
            "dependencyCannotBeSatisfied:\(id.rawValue)"
        case .atomicWorkCannotFit(let id): "atomicWorkCannotFit:\(id.rawValue)"
        case .userAdjustableConstraintMustMove(let ids):
            "userAdjustableConstraintMustMove:\(ids.map(\.uuidString).sorted().joined(separator: ","))"
        case .allocationAmountCannotBeFullyPlaced(let id):
            "allocationAmountCannotBeFullyPlaced:\(id.rawValue)"
        case .searchLimitReached(let count): "searchLimitReached:\(count)"
        case .workItemRequestContractViolation(let id):
            "workItemRequestContractViolation:\(id.rawValue)"
        }
    }
}
