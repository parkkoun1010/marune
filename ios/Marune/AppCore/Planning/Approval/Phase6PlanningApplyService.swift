import Foundation

protocol Phase6PlanningAtomicWriting: Sendable {
    func applyPhase6PlanningMutationPlan(
        _ plan: Phase6PlanningMutationPlan
    ) async throws -> PlanningApplySuccess
}

protocol PlanningApplying: Sendable {
    func apply(
        proposal: PlanningProposal,
        approval: PlanningApproval
    ) async throws -> PlanningApplyResult
}

/// Phase 6G write-side coordinator. It never allocates, places, repairs, merges,
/// or approves. Every check completes before the actor-owned CAS transaction.
struct PlanningApplyService: PlanningApplying, Sendable {
    typealias CurrentTimeProvider = @Sendable () -> Date

    private let contextBuilder: any PlanningContextBuilding
    private let writer: any Phase6PlanningAtomicWriting
    private let simulator: any ProposalSimulating
    private let validator: any ProposalValidating
    private let proposalBuilder: any PlanningProposalBuilding
    private let currentTimeProvider: CurrentTimeProvider

    init(
        contextBuilder: any PlanningContextBuilding,
        writer: any Phase6PlanningAtomicWriting,
        simulator: any ProposalSimulating = ProposalSimulator(),
        validator: any ProposalValidating = ProposalValidator(),
        proposalBuilder: any PlanningProposalBuilding = PlanningProposalBuilder(),
        currentTimeProvider: @escaping CurrentTimeProvider = Date.init
    ) {
        self.contextBuilder = contextBuilder
        self.writer = writer
        self.simulator = simulator
        self.validator = validator
        self.proposalBuilder = proposalBuilder
        self.currentTimeProvider = currentTimeProvider
    }

    init(
        store: ScheduleStoreActor,
        calendar: Calendar
    ) {
        self.init(
            contextBuilder: PlanningContextBuilder(
                sourceReader: store,
                calendar: calendar
            ),
            writer: store
        )
    }

    func apply(
        proposal: PlanningProposal,
        approval: PlanningApproval
    ) async throws -> PlanningApplyResult {
        let scope = try PlanningProposalIntegrityValidator().validate(
            proposal: proposal,
            approval: approval
        )
        let currentNow = currentTimeProvider()
        let currentRevision = try await contextBuilder.currentRevision(scope: scope)
        guard currentRevision == proposal.revision else {
            throw PlanningApplyError.staleProposal(
                proposal: proposal.revision,
                current: currentRevision
            )
        }
        let fresh = try await contextBuilder.build(scope: scope)
        guard fresh.context.revision == proposal.revision else {
            throw PlanningApplyError.staleProposal(
                proposal: proposal.revision,
                current: fresh.context.revision
            )
        }
        try revalidate(proposal: proposal, in: fresh.context, currentNow: currentNow)

        guard !proposal.scheduleCandidates.isEmpty
                || !proposal.existingBlockChanges.isEmpty
                || !proposal.existingBlockCancellations.isEmpty else {
            return .noChanges(
                proposalID: proposal.id,
                revision: proposal.revision
            )
        }
        let plan = try Phase6PlanningMutationPlanBuilder().build(
            proposal: proposal,
            approval: approval,
            context: fresh.context,
            persistenceRevision: fresh.persistenceRevision
        )
        do {
            return .applied(try await writer.applyPhase6PlanningMutationPlan(plan))
        } catch let error as PlanningApplyError {
            throw error
        } catch {
            throw PlanningApplyError.atomicWriteFailed
        }
    }

    private func revalidate(
        proposal: PlanningProposal,
        in context: PlanningContext,
        currentNow: Date
    ) throws {
        if let request = context.workItemRequest {
            try revalidateRequest(
                proposal: proposal,
                request: request,
                context: context,
                currentNow: currentNow
            )
            return
        }
        for cancellation in proposal.existingBlockCancellations {
            guard Self.isCurrentBoundedOverride(
                cancellation.overrideIdentity,
                at: currentNow
            ) else {
                throw PlanningApplyError.proposalRejected([
                    .illegalExistingBlockCancellation(cancellation.blockID),
                ])
            }
        }
        do {
            try ProposalCancellationEligibilityValidator().validateSelection(
                proposal.existingBlockCancellations,
                in: context,
                movingBlockIDs: Set(proposal.existingBlockChanges.map(\.blockID)),
                referenceNow: currentNow
            )
        } catch let error as ProposalCancellationError {
            throw PlanningApplyError.proposalRejected(
                Self.cancellationFailures(error)
            )
        }
        let placement = PlacementDraft(
            allocationPlanKey: proposal.allocationPlanKey,
            allocationPlan: proposal.allocationPlan,
            scheduleCandidates: proposal.scheduleCandidates,
            existingBlockChanges: proposal.existingBlockChanges,
            existingBlockCancellations: proposal.existingBlockCancellations,
            quality: proposal.quality,
            searchEvidence: proposal.searchEvidence
        )
        let simulated = try simulator.simulate(candidate: placement, in: context)
        let result = validator.validate(candidate: simulated, in: context)
        if case .invalid(let failures) = result {
            throw PlanningApplyError.proposalRejected(failures)
        }
        guard let rebuilt = proposalBuilder.build(
            from: simulated,
            validation: result
        ), let scope = proposal.revisionScope else {
            throw PlanningApplyError.proposalIntegrityMismatch
        }
        let rebuiltPlacement = PlacementDraft(
            allocationPlanKey: rebuilt.allocationPlanKey,
            allocationPlan: rebuilt.allocationPlan,
            scheduleCandidates: rebuilt.scheduleCandidates,
            existingBlockChanges: rebuilt.existingBlockChanges,
            existingBlockCancellations: rebuilt.existingBlockCancellations,
            quality: rebuilt.quality,
            searchEvidence: rebuilt.searchEvidence
        )
        let rebound = PlanningProposal(
            id: PlacementIdentity.proposalID(
                revision: rebuilt.revision,
                placement: rebuiltPlacement,
                workItemRequest: scope.workItemRequest
            ),
            revision: rebuilt.revision,
            allocationPlanKey: rebuilt.allocationPlanKey,
            allocationPlan: rebuilt.allocationPlan,
            scheduleCandidates: rebuilt.scheduleCandidates,
            existingBlockChanges: rebuilt.existingBlockChanges,
            existingBlockCancellations: rebuilt.existingBlockCancellations,
            projectedState: rebuilt.projectedState,
            tradeoffs: rebuilt.tradeoffs,
            quality: rebuilt.quality,
            searchEvidence: rebuilt.searchEvidence,
            reasons: rebuilt.reasons,
            validation: rebuilt.validation,
            revisionScope: scope
        )
        guard rebound == proposal else {
            throw PlanningApplyError.proposalIntegrityMismatch
        }
    }

    private func revalidateRequest(
        proposal: PlanningProposal,
        request: WorkItemPlanningRequest,
        context: PlanningContext,
        currentNow: Date
    ) throws {
        guard let scope = proposal.revisionScope,
              let witness = proposal.requestFeasibilityWitness,
              witness.proposalID == proposal.id,
              witness.contentFingerprint
                == PlacementIdentity.requestFeasibilityFingerprint(witness.placement),
              WorkItemPlanningRequestContract.acceptsMutationProjection(
                  allocationPlan: proposal.allocationPlan,
                  scheduleCandidates: proposal.scheduleCandidates,
                  existingBlockChanges: proposal.existingBlockChanges,
                  existingBlockCancellations: proposal.existingBlockCancellations,
                  request: request
              ),
              WorkItemPlanningRequestContract.acceptsFeasibility(
                  placement: witness.placement,
                  request: request
              ),
              witness.placement.scheduleCandidates.allSatisfy({
                  $0.interval.start > currentNow
              }) else {
            throw PlanningApplyError.proposalRejected([
                .workItemRequestContractViolation(
                    WorkItemPlanningRequestContract.targetID(request)
                ),
            ])
        }
        let simulated = try simulator.simulate(
            candidate: witness.placement,
            in: context
        )
        let validation = validator.validate(candidate: simulated, in: context)
        if case .invalid(let failures) = validation {
            throw PlanningApplyError.proposalRejected(failures)
        }
        guard let full = proposalBuilder.build(
            from: simulated,
            validation: validation
        ), let rebuilt = WorkItemPlanningRequestProjection.project(
            full,
            scope: scope
        ), rebuilt == proposal else {
            throw PlanningApplyError.proposalIntegrityMismatch
        }
    }

    private static func cancellationFailures(
        _ error: ProposalCancellationError
    ) -> [ValidationFailure] {
        switch error {
        case .mutationOverlap(let id):
            return [.overlappingExistingBlockMutation(id)]
        case .coverageFloorViolated(let routineID, _, _),
             .coverageUnavailable(let routineID):
            return [.routineCancellationCoverageFloor(routineID)]
        case .ineligibleBlock(let id, _), .duplicateBlockID(let id):
            return [.illegalExistingBlockCancellation(id)]
        case .emptySelection, .invalidOverrideIdentity:
            return [.userResolutionRequired]
        }
    }

    private static func isCurrentBoundedOverride(
        _ key: PlanningIntentLogicalKey,
        at date: Date
    ) -> Bool {
        guard case .bounded(let start, let end) = key.scope else { return false }
        return start <= date && date < end
    }
}
