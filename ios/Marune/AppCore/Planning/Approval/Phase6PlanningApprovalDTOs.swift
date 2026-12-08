import Foundation

struct ProposalFingerprint: RawRepresentable, Equatable, Hashable, Sendable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }
}

enum PlanningApprovalContext: Equatable, Hashable, Sendable {
    case initial
    case adaptive(ReplanNeedAssessment)
}

/// Explicit approval for one exact proposal content at one Reality revision.
/// No production convenience creates this value automatically.
struct PlanningApproval: Equatable, Hashable, Sendable {
    let proposalID: PlanningProposalID
    let proposalFingerprint: ProposalFingerprint
    let revision: PlanningRevision
    let approvedAt: Date
    let context: PlanningApprovalContext

    init(
        proposalID: PlanningProposalID,
        proposalFingerprint: ProposalFingerprint,
        revision: PlanningRevision,
        approvedAt: Date,
        context: PlanningApprovalContext = .initial
    ) {
        self.proposalID = proposalID
        self.proposalFingerprint = proposalFingerprint
        self.revision = revision
        self.approvedAt = approvedAt
        self.context = context
    }
}

enum PlanningApplyError: Error, Equatable, Sendable {
    case approvalMismatch
    case proposalIntegrityMismatch
    case missingRevisionScope
    case staleProposal(proposal: PlanningRevision, current: PlanningRevision)
    case proposalRejected([ValidationFailure])
    case unsupportedScheduleChange(WorkItemID)
    case atomicWriteFailed
    case postconditionFailed
}

struct PlanningApplySuccess: Equatable, Sendable {
    let proposalID: PlanningProposalID
    let previousRevision: PlanningRevision
    let newRevision: PlanningRevision
    let createdBlockIDs: [UUID]
    let movedBlockIDs: [UUID]
    let cancelledBlockIDs: [UUID]
    let appliedAt: Date

    init(
        proposalID: PlanningProposalID,
        previousRevision: PlanningRevision,
        newRevision: PlanningRevision,
        createdBlockIDs: [UUID],
        movedBlockIDs: [UUID],
        cancelledBlockIDs: [UUID] = [],
        appliedAt: Date
    ) {
        self.proposalID = proposalID
        self.previousRevision = previousRevision
        self.newRevision = newRevision
        self.createdBlockIDs = createdBlockIDs
        self.movedBlockIDs = movedBlockIDs
        self.cancelledBlockIDs = cancelledBlockIDs.sorted { $0.uuidString < $1.uuidString }
        self.appliedAt = appliedAt
    }
}

enum PlanningApplyResult: Equatable, Sendable {
    case applied(PlanningApplySuccess)
    case noChanges(
        proposalID: PlanningProposalID,
        revision: PlanningRevision
    )
}
