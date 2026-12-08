import Foundation

enum Phase6PlanningCreateSource: Equatable, Hashable, Sendable {
    case project(projectID: UUID, stepID: UUID)
    case standaloneWorkItem(workItemID: UUID, lifeAreaID: UUID)
    case routine(
        routineID: UUID,
        weekIdentity: RoutineWeekIdentity,
        ordinal: Int
    )
}

struct Phase6PlanningCreateMutation: Equatable, Hashable, Sendable {
    let workItemID: WorkItemID
    let source: Phase6PlanningCreateSource
    let interval: PlanningTimeInterval
    let plannedMinutes: Int
}

struct Phase6PlanningMoveMutation: Equatable, Hashable, Sendable {
    let blockID: UUID
    let before: PlanningTimeInterval
    let after: PlanningTimeInterval
    let cost: ScheduleChangeCost
}

struct Phase6PlanningCancellationMutation: Equatable, Hashable, Sendable {
    let approved: ExistingBlockCancellation

    var blockID: UUID { approved.blockID }
}

struct Phase6PlanningMutationPlan: Equatable, Sendable {
    let proposalID: PlanningProposalID
    let proposalFingerprint: ProposalFingerprint
    let expectedRevision: PlanningRevision
    let expectedPersistenceRevision: PlanningRevision
    let revisionScope: PlanningRevisionScope
    let approvedAt: Date
    let approvalContext: PlanningApprovalContext
    let planningReasons: [PlanningReason]
    let tradeoffCodes: [String]
    let requestFeasibilityValidUntil: Date?
    let creates: [Phase6PlanningCreateMutation]
    let moves: [Phase6PlanningMoveMutation]
    let cancellations: [Phase6PlanningCancellationMutation]

    init(
        proposalID: PlanningProposalID,
        proposalFingerprint: ProposalFingerprint,
        expectedRevision: PlanningRevision,
        expectedPersistenceRevision: PlanningRevision? = nil,
        revisionScope: PlanningRevisionScope,
        approvedAt: Date,
        approvalContext: PlanningApprovalContext,
        planningReasons: [PlanningReason],
        tradeoffCodes: [String],
        requestFeasibilityValidUntil: Date? = nil,
        creates: [Phase6PlanningCreateMutation],
        moves: [Phase6PlanningMoveMutation],
        cancellations: [ExistingBlockCancellation] = []
    ) {
        self.proposalID = proposalID
        self.proposalFingerprint = proposalFingerprint
        self.expectedRevision = expectedRevision
        self.expectedPersistenceRevision = expectedPersistenceRevision ?? expectedRevision
        self.revisionScope = revisionScope
        self.approvedAt = approvedAt
        self.approvalContext = approvalContext
        self.planningReasons = planningReasons
        self.tradeoffCodes = tradeoffCodes
        self.requestFeasibilityValidUntil = requestFeasibilityValidUntil
        self.creates = creates
        self.moves = moves
        self.cancellations = cancellations
            .map(Phase6PlanningCancellationMutation.init(approved:))
            .sorted { PlacementIdentity.cancellationOrder($0.approved, $1.approved) }
    }
}

struct Phase6PlanningMutationPlanBuilder: Sendable {
    func build(
        proposal: PlanningProposal,
        approval: PlanningApproval,
        context: PlanningContext,
        persistenceRevision: PlanningRevision? = nil
    ) throws -> Phase6PlanningMutationPlan {
        guard let scope = proposal.revisionScope else {
            throw PlanningApplyError.missingRevisionScope
        }
        let items = Dictionary(uniqueKeysWithValues: context.workGraph.items.map {
            ($0.id, $0)
        })
        let creates = try proposal.scheduleCandidates.map { candidate in
            guard let item = items[candidate.workItemID] else {
                throw PlanningApplyError.proposalRejected([
                    .missingReferencedWorkItem(candidate.workItemID),
                ])
            }
            let source: Phase6PlanningCreateSource
            switch item.source {
            case .projectStep(let projectID, let stepID):
                source = .project(projectID: projectID, stepID: stepID)
            case .routineOccurrence(let routineID, let weekIdentity, let ordinal):
                source = .routine(
                    routineID: routineID,
                    weekIdentity: weekIdentity,
                    ordinal: ordinal
                )
            case .standaloneWorkItem(let workItemID, let lifeAreaID):
                source = .standaloneWorkItem(
                    workItemID: workItemID,
                    lifeAreaID: lifeAreaID
                )
            case .projectStepUnblock, .explicit:
                throw PlanningApplyError.unsupportedScheduleChange(item.id)
            }
            return Phase6PlanningCreateMutation(
                workItemID: item.id,
                source: source,
                interval: candidate.interval,
                plannedMinutes: candidate.interval.durationMinutes
            )
        }.sorted(by: createOrder)
        let moves = proposal.existingBlockChanges.map {
            Phase6PlanningMoveMutation(
                blockID: $0.blockID,
                before: $0.before,
                after: $0.after,
                cost: $0.cost
            )
        }.sorted(by: moveOrder)
        guard Set(moves.map(\.blockID)).count == moves.count else {
            throw PlanningApplyError.proposalIntegrityMismatch
        }
        let cancellations = proposal.existingBlockCancellations.sorted(
            by: PlacementIdentity.cancellationOrder
        )
        let cancellationIDs = Set(cancellations.map(\.blockID))
        guard cancellationIDs.count == cancellations.count,
              cancellationIDs.isDisjoint(with: Set(moves.map(\.blockID))) else {
            throw PlanningApplyError.proposalIntegrityMismatch
        }
        if let request = scope.workItemRequest,
           !WorkItemPlanningRequestContract.accepts(
               creates: creates,
               moves: moves,
               cancellations: cancellations.map(
                   Phase6PlanningCancellationMutation.init(approved:)
               ),
               request: request
           ) {
            throw PlanningApplyError.proposalRejected([
                .workItemRequestContractViolation(
                    WorkItemPlanningRequestContract.targetID(request)
                ),
            ])
        }
        let requestFeasibilityValidUntil: Date?
        if scope.workItemRequest != nil {
            guard let witness = proposal.requestFeasibilityWitness,
                  let earliestStart = witness.placement.scheduleCandidates
                    .map(\.interval.start).min() else {
                throw PlanningApplyError.proposalIntegrityMismatch
            }
            requestFeasibilityValidUntil = earliestStart
        } else {
            requestFeasibilityValidUntil = nil
        }
        return Phase6PlanningMutationPlan(
            proposalID: proposal.id,
            proposalFingerprint: approval.proposalFingerprint,
            expectedRevision: proposal.revision,
            expectedPersistenceRevision: persistenceRevision,
            revisionScope: scope,
            approvedAt: approval.approvedAt,
            approvalContext: approval.context,
            planningReasons: proposal.reasons.sorted { $0.rawValue < $1.rawValue },
            tradeoffCodes: proposal.tradeoffs.map(\.kind.rawValue).sorted(),
            requestFeasibilityValidUntil: requestFeasibilityValidUntil,
            creates: creates,
            moves: moves,
            cancellations: cancellations
        )
    }

    private func createOrder(
        _ lhs: Phase6PlanningCreateMutation,
        _ rhs: Phase6PlanningCreateMutation
    ) -> Bool {
        if lhs.interval.start != rhs.interval.start {
            return lhs.interval.start < rhs.interval.start
        }
        if lhs.interval.end != rhs.interval.end {
            return lhs.interval.end < rhs.interval.end
        }
        return lhs.workItemID < rhs.workItemID
    }

    private func moveOrder(
        _ lhs: Phase6PlanningMoveMutation,
        _ rhs: Phase6PlanningMoveMutation
    ) -> Bool {
        if lhs.before.start != rhs.before.start {
            return lhs.before.start < rhs.before.start
        }
        return lhs.blockID.uuidString < rhs.blockID.uuidString
    }
}
