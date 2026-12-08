import Foundation

enum ExecutionClarificationKind: String, Equatable, Hashable, Sendable {
    case outcomeRequired
    case conflictingEvidence
}

struct ExecutionClarificationNeed: Equatable, Hashable, Sendable {
    let scheduledBlockID: UUID
    let commitmentID: CommitmentID?
    let kind: ExecutionClarificationKind

    var canonicalOrderKey: String {
        [
            kind.rawValue,
            scheduledBlockID.uuidString.lowercased(),
            commitmentID?.rawValue ?? "",
        ].joined(separator: "|")
    }
}

enum AdaptivePlanningDeferral: Equatable, Hashable, Sendable {
    case ongoingExecutionActive(scheduledBlockIDs: [UUID])
}

enum AdaptiveReplanDisposition: Equatable, Hashable, Sendable {
    case noAction
    case clarificationRequired([ExecutionClarificationNeed])
    case planningDeferred(AdaptivePlanningDeferral)
    case planningOutcome(PlanningOutcome)
    case noMaterialChange
    case minimumCoverageUnplaceable
    case assessmentStale(currentRevision: PlanningRevision)
}

struct AdaptiveReplanRequest: Equatable, Hashable, Sendable {
    let scope: PlanningRevisionScope

    var asOf: Date { scope.referenceNow }
    var horizon: DateInterval { scope.horizon }
}

struct AdaptiveReplanResult: Equatable, Hashable, Sendable {
    let assessment: ReplanNeedAssessment
    let disposition: AdaptiveReplanDisposition
}

protocol AdaptiveReplanning: Sendable {
    func replan(
        assessment: ReplanNeedAssessment,
        request: AdaptiveReplanRequest
    ) async throws -> AdaptiveReplanResult
}
