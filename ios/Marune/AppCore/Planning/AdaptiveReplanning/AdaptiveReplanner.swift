import Foundation

/// Routes one revision- and scope-bound Phase 7C assessment into the existing
/// Phase 6 planning pipeline. It owns no clock, persistence, notification,
/// approval, apply, or retry behavior.
struct AdaptiveReplanner: AdaptiveReplanning, Sendable {
    private let contextBuilder: any PlanningContextBuilding
    private let pipeline: any PlanningFromContextPlanning

    init(
        contextBuilder: any PlanningContextBuilding,
        pipeline: any PlanningFromContextPlanning = PlanningFromContextPipeline()
    ) {
        self.contextBuilder = contextBuilder
        self.pipeline = pipeline
    }

    func replan(
        assessment: ReplanNeedAssessment,
        request: AdaptiveReplanRequest
    ) async throws -> AdaptiveReplanResult {
        if request.scope != assessment.evaluatedScope {
            let built = try await buildExactContext(scope: request.scope)
            return AdaptiveReplanResult(
                assessment: assessment,
                disposition: .assessmentStale(
                    currentRevision: built.context.revision
                )
            )
        }

        switch assessment.level {
        case .none, .refreshOnly:
            return AdaptiveReplanResult(
                assessment: assessment,
                disposition: .noAction
            )
        case .suggested, .replanRequired:
            break
        }

        let built = try await buildExactContext(scope: request.scope)
        guard built.context.revision == assessment.basedOnRevision else {
            return AdaptiveReplanResult(
                assessment: assessment,
                disposition: .assessmentStale(
                    currentRevision: built.context.revision
                )
            )
        }

        let clarifications = Self.clarifications(in: assessment)
        if !clarifications.isEmpty {
            return AdaptiveReplanResult(
                assessment: assessment,
                disposition: .clarificationRequired(clarifications)
            )
        }

        let ongoingIDs = Self.ongoingExecutionIDs(in: assessment)
        if !ongoingIDs.isEmpty {
            return AdaptiveReplanResult(
                assessment: assessment,
                disposition: .planningDeferred(
                    .ongoingExecutionActive(scheduledBlockIDs: ongoingIDs)
                )
            )
        }

        let outcome = try pipeline.plan(
            context: built.context,
            scope: built.scope
        )
        try Self.validateOutcome(
            outcome,
            context: built.context,
            scope: built.scope
        )

        if case .proposals(let ranked) = outcome,
           Self.allProposals(in: ranked).allSatisfy(Self.hasZeroScheduleDelta) {
            if assessment.level == .suggested {
                return AdaptiveReplanResult(
                    assessment: assessment,
                    disposition: .noMaterialChange
                )
            }
            if Self.onlyMinimumCoverageRequiresReplan(assessment) {
                return AdaptiveReplanResult(
                    assessment: assessment,
                    disposition: .minimumCoverageUnplaceable
                )
            }
            throw PlanningError.internalInvariantViolation(
                "requiredAdaptiveReplanProducedOnlyZeroDelta"
            )
        }

        return AdaptiveReplanResult(
            assessment: assessment,
            disposition: .planningOutcome(outcome)
        )
    }

    private func buildExactContext(
        scope: PlanningRevisionScope
    ) async throws -> PlanningContextBuildResult {
        let built = try await contextBuilder.build(scope: scope)
        guard built.scope == scope,
              built.context.now == scope.referenceNow,
              built.context.horizon == scope.horizon,
              built.snapshot.capturedAt == scope.referenceNow,
              built.snapshot.horizon == scope.horizon,
              built.snapshot.revision == built.context.revision else {
            throw PlanningError.inconsistentSnapshot("adaptiveContextScopeMismatch")
        }
        return built
    }

    private static func clarifications(
        in assessment: ReplanNeedAssessment
    ) -> [ExecutionClarificationNeed] {
        let values = assessment.reasons.compactMap { reason -> ExecutionClarificationNeed? in
            switch reason {
            case let .executionOutcomeConfirmationRequired(blockID, commitmentID):
                ExecutionClarificationNeed(
                    scheduledBlockID: blockID,
                    commitmentID: commitmentID,
                    kind: .outcomeRequired
                )
            case let .conflictingExecutionEvidence(blockID, commitmentID):
                ExecutionClarificationNeed(
                    scheduledBlockID: blockID,
                    commitmentID: commitmentID,
                    kind: .conflictingEvidence
                )
            default:
                nil
            }
        }
        return Array(Set(values)).sorted {
            $0.canonicalOrderKey < $1.canonicalOrderKey
        }
    }

    private static func ongoingExecutionIDs(
        in assessment: ReplanNeedAssessment
    ) -> [UUID] {
        Array(Set(assessment.reasons.compactMap { reason -> UUID? in
            guard case .ongoingExecutionConflict(let ongoingID, _, _) = reason else {
                return nil
            }
            return ongoingID
        })).sorted { $0.uuidString < $1.uuidString }
    }

    private static func validateOutcome(
        _ outcome: PlanningOutcome,
        context: PlanningContext,
        scope: PlanningRevisionScope
    ) throws {
        guard case .proposals(let ranked) = outcome else { return }
        guard allProposals(in: ranked).allSatisfy({ proposal in
            proposal.revision == context.revision
                && proposal.revisionScope == scope
        }) else {
            throw PlanningError.inconsistentSnapshot(
                "adaptivePlanningOutcomeScopeMismatch"
            )
        }
    }

    private static func allProposals(
        in ranked: RankedProposalSet
    ) -> [PlanningProposal] {
        (ranked.primary.map { [$0] } ?? []) + ranked.alternatives
    }

    /// Phase 6 adds nothing for an unmet minimum when no usable time is left,
    /// and an explicit-facts-only check never sees free time. That is an answer,
    /// not a broken invariant, so only the other required reasons fail closed.
    private static func onlyMinimumCoverageRequiresReplan(
        _ assessment: ReplanNeedAssessment
    ) -> Bool {
        assessment.reasons.allSatisfy { reason in
            if case .minimumCoverageLost = reason { return true }
            return reason.level < .replanRequired
        }
    }

    /// A cancellation counts as a change (2026-11-06).
    private static func hasZeroScheduleDelta(
        _ proposal: PlanningProposal
    ) -> Bool {
        proposal.scheduleCandidates.isEmpty
            && proposal.existingBlockChanges.isEmpty
            && proposal.existingBlockCancellations.isEmpty
    }
}
