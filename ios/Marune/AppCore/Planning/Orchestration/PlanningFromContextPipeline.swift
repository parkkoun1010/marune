import CryptoKit
import Foundation

protocol PlanningFromContextPlanning: Sendable {
    func plan(
        context: PlanningContext,
        scope: PlanningRevisionScope
    ) throws -> PlanningOutcome
}

/// Policy-neutral Phase 6E–6F composition over one immutable context. It owns
/// no Reality reader, clock, persistence handle, adaptive rule, or apply path.
struct PlanningFromContextPipeline: PlanningFromContextPlanning, Sendable {
    private let allocationEngine: any AllocationPolicyEvaluating
    private let placementEngine: any SchedulePlacementEngineProtocol
    private let simulator: any ProposalSimulating
    private let validator: any ProposalValidating
    private let proposalBuilder: any PlanningProposalBuilding
    private let ranker: any ProposalRanking
    private let resolutionMapper: PlacementResolutionMapper

    init(
        allocationEngine: any AllocationPolicyEvaluating = AllocationPolicyEngine(),
        placementEngine: any SchedulePlacementEngineProtocol = SchedulePlacementEngine(),
        simulator: any ProposalSimulating = ProposalSimulator(),
        validator: any ProposalValidating = ProposalValidator(),
        proposalBuilder: any PlanningProposalBuilding = PlanningProposalBuilder(),
        ranker: any ProposalRanking = ProposalRanker(),
        resolutionMapper: PlacementResolutionMapper = PlacementResolutionMapper()
    ) {
        self.allocationEngine = allocationEngine
        self.placementEngine = placementEngine
        self.simulator = simulator
        self.validator = validator
        self.proposalBuilder = proposalBuilder
        self.ranker = ranker
        self.resolutionMapper = resolutionMapper
    }

    func plan(
        context: PlanningContext,
        scope: PlanningRevisionScope
    ) throws -> PlanningOutcome {
        if context.workItemRequest != nil || scope.workItemRequest != nil {
            guard let request = context.workItemRequest ?? scope.workItemRequest,
                  context.workItemRequest == scope.workItemRequest,
                  context.now == scope.referenceNow,
                  context.horizon == scope.horizon else {
                return requestMismatch(
                    context.workItemRequest ?? scope.workItemRequest!
                )
            }
            guard context.workItemRequest == request else {
                return requestMismatch(request)
            }
        }
        switch try allocationEngine.allocate(context: context) {
        case .resolutionRequired(let options):
            return .resolutionRequired(options)

        case .plans(let plans):
            let probeResult = try allocationEngine.requestTradeoffProbePlans(
                context: context,
                plans: plans
            )
            return try placeAndRank(
                plans: Array(Set(plans + probeResult.plans)),
                fullPlanKeys: Set(plans.map(PlacementIdentity.allocationPlanKey)),
                probeSearchEvidence: probeResult.searchEvidence,
                context: context,
                scope: scope
            )
        }
    }

    private func placeAndRank(
        plans: [AllocationPlan],
        fullPlanKeys: Set<String> = [],
        probeSearchEvidence: RequestTradeoffProbeSearchEvidence? = nil,
        context: PlanningContext,
        scope: PlanningRevisionScope
    ) throws -> PlanningOutcome {
        let canonicalPlans = plans.sorted {
            PlacementIdentity.allocationPlanKey($0)
                < PlacementIdentity.allocationPlanKey($1)
        }
        var failures: [PlacementFailure] = []
        var proposals: [PlanningProposal] = []
        var requestEvidence: [PlanningProposal] = []
        var discardedExpiredRequestGeometry = false
        var unplacedPlans: [AllocationPlan] = []

        for plan in canonicalPlans {
            if let request = context.workItemRequest,
               !WorkItemPlanningRequestContract.acceptsEvaluation(
                   plan: plan,
                   request: request
               ) {
                failures.append(.workItemRequestContractViolation(
                    WorkItemPlanningRequestContract.targetID(request)
                ))
                continue
            }
            var placement = try placementEngine.place(plan: plan, in: context)
            if let request = context.workItemRequest,
               request.mode == .buffer,
               context.workItemRequestParentAggregate != nil {
                let granted = targetGrantedMinutes(plan, request: request)
                if granted > 0, granted < request.planningDuration.minutes {
                    placement = try projectBufferPlacementResult(
                        minutes: granted,
                        request: request,
                        context: context
                    )
                }
            }
            failures.append(contentsOf: placement.failures)
            var placementCandidates = placement.candidates
            if let request = context.workItemRequest,
               request.mode == .buffer {
                placementCandidates = placementCandidates.filter {
                    WorkItemPlanningRequestContract.acceptsEvaluation(
                        placement: $0,
                        request: request
                    )
                }
            }
            if let request = context.workItemRequest,
               request.mode == .buffer,
               placementCandidates.isEmpty {
                let fallback = try maximumPlaceableBufferResult(
                    plan: plan,
                    request: request,
                    context: context
                )
                failures.append(contentsOf: fallback.failures)
                placementCandidates = fallback.candidates
            }
            if placementCandidates.isEmpty {
                unplacedPlans.append(plan)
            }
            for draft in placementCandidates {
                if let request = context.workItemRequest,
                   !WorkItemPlanningRequestContract.acceptsEvaluation(
                       placement: draft,
                       request: request
                   ) {
                    failures.append(.workItemRequestContractViolation(
                        WorkItemPlanningRequestContract.targetID(request)
                    ))
                    continue
                }
                if context.workItemRequest != nil,
                   draft.scheduleCandidates.contains(where: {
                       $0.interval.start <= context.now
                   }) {
                    discardedExpiredRequestGeometry = true
                    continue
                }
                let simulated = try simulator.simulate(candidate: draft, in: context)
                let validation = validator.validate(candidate: simulated, in: context)
                guard let proposal = proposalBuilder.build(
                    from: simulated,
                    validation: validation
                ) else { continue }
                if context.workItemRequest != nil {
                    requestEvidence.append(proposal)
                } else {
                    proposals.append(bind(proposal, to: scope))
                }
            }
        }

        if let request = context.workItemRequest {
            if requestEvidence.isEmpty, discardedExpiredRequestGeometry {
                failures.append(.allocationAmountCannotBeFullyPlaced(
                    WorkItemPlanningRequestContract.targetID(request)
                ))
            }
            return try requestOutcome(
                request: request,
                evidence: requestEvidence,
                failures: failures,
                plans: canonicalPlans,
                fullPlanKeys: fullPlanKeys,
                probeSearchEvidence: probeSearchEvidence,
                context: context,
                scope: scope
            )
        }

        if proposals.isEmpty,
           scope.capacityAuthority == .userRequestedCandidateTime,
           let fitted = try routinesFittedToTheWeek(of: unplacedPlans, in: context) {
            var fittedProposals: [PlanningProposal] = []
            for draft in fitted.candidates {
                let simulated = try simulator.simulate(candidate: draft, in: context)
                let validation = validator.validate(candidate: simulated, in: context)
                if let proposal = proposalBuilder.build(from: simulated, validation: validation) {
                    fittedProposals.append(bind(proposal, to: scope))
                }
            }
            if !fittedProposals.isEmpty {
                proposals = fittedProposals
                failures = fitted.failures
            }
        }

        return try rankedOutcome(
            proposals: proposals,
            failures: failures,
            plans: canonicalPlans
        )
    }

    /// Keeps as much desired work as fits when no plan can be placed whole.
    /// Each Routine occurrence keeps its one length or is left out, and none is shortened
    /// (2026-11-22). The allocator counts minutes, so only placement can find this out, and
    /// Decision 315 lets work stay unplaced in a Proposal. Required and minimum amounts are
    /// never left out. This works from one plan: the one that reaches the most commitments,
    /// which is the balanced one when several exist.
    ///
    /// Work is kept in the plan's order (`LeaveOutOrder`), so a tier below gets only the places
    /// the work above leaves, and the Routines of a tier share them in turn.
    ///
    /// Each piece goes first into the free time the layout so far leaves, moving nothing in it
    /// (2026-11-25). Only a piece with no place there starts a full search for a layout that holds
    /// it with all that is kept. Searching for every piece left out work that an open stretch
    /// could hold whenever a search stopped at its state limit, as in a busy week. A grant no
    /// easier to place than one that found no place is left out without a search of its own,
    /// since such a search runs to the state limit. A layout a search finds may leave room for
    /// work left out before it, so that work gets the free time once more at the end.
    private func routinesFittedToTheWeek(
        of plans: [AllocationPlan],
        in context: PlanningContext
    ) throws -> PlacementResult? {
        func reach(_ plan: AllocationPlan) -> [Int] {
            [Set(plan.grants.map(\.commitmentID)).count, plan.grants.count]
        }
        guard let plan = plans.max(by: {
            reach($0).lexicographicallyPrecedes(reach($1))
        }) else { return nil }

        let optional = plan.grants.filter { isDesiredTier($0.tier) }
        guard !optional.isEmpty else { return nil }

        var leftOut = optional
        var best = try placementEngine.placeLongestWorkFirst(
            plan: try planLeavingOut(leftOut, from: plan),
            in: context
        )
        guard !best.candidates.isEmpty else { return nil }
        let order = LeaveOutOrder(context: context)
        let difficulty = try PlacementDifficulty(context: context)
        var keptOccurrences: [UUID: Int] = [:]
        for grant in plan.grants where !optional.contains(grant) {
            if let routineID = difficulty.routineID(of: grant) { keptOccurrences[routineID, default: 0] += 1 }
        }
        var unplaced: [PlacementDifficulty.Unplaced] = []

        func keep(_ grant: AllocationGrant, in result: PlacementResult) {
            leftOut.removeAll { $0 == grant }
            best = result
            if let routineID = difficulty.routineID(of: grant) { keptOccurrences[routineID, default: 0] += 1 }
        }
        func keepInOrder(_ grants: [AllocationGrant], searching: Bool) throws {
            var pending = grants
            while let grant = order.next(in: pending, keptOccurrences: keptOccurrences) {
                pending.removeAll { $0 == grant }
                let next = try planLeavingOut(leftOut.filter { $0 != grant }, from: plan)
                let filled = try placementEngine.placeInFreeTime(
                    of: best.candidates,
                    plan: next,
                    in: context
                )
                if !filled.isEmpty {
                    keep(grant, in: PlacementResult(
                        candidates: filled,
                        failures: best.failures,
                        searchEvidence: best.searchEvidence
                    ))
                    continue
                }
                let routineID = difficulty.routineID(of: grant)
                if searching, !unplaced.contains(where: {
                    difficulty.isNoEasier(grant, than: $0, keptOccurrences: keptOccurrences)
                }) {
                    let result = try placementEngine.placeLongestWorkFirst(plan: next, in: context)
                    if !result.candidates.isEmpty {
                        keep(grant, in: result)
                        continue
                    }
                    unplaced.append(PlacementDifficulty.Unplaced(
                        grant: grant,
                        keptOccurrences: routineID.map { keptOccurrences[$0, default: 0] } ?? 0
                    ))
                }
                // Its Routine's other occurrences, the same work, find no place either.
                if let routineID { pending.removeAll { difficulty.routineID(of: $0) == routineID } }
            }
        }

        try keepInOrder(optional, searching: true)
        try keepInOrder(leftOut, searching: false)
        return best
    }

    private func planLeavingOut(
        _ grants: [AllocationGrant],
        from plan: AllocationPlan
    ) throws -> AllocationPlan {
        var deficits = plan.deficits
        for grant in grants {
            let index = deficits.firstIndex {
                $0.commitmentID == grant.commitmentID && $0.tier == grant.tier
            }
            let amount = try index.map { try deficits[$0].amount.adding(grant.amount) } ?? grant.amount
            let deficit = AllocationDeficit(
                commitmentID: grant.commitmentID,
                tier: grant.tier,
                amount: amount,
                failure: .allocationCapacityExhausted
            )
            if let index {
                deficits[index] = deficit
            } else {
                deficits.append(deficit)
            }
        }
        let tradeoffs = plan.tradeoffs.filter { $0.kind != .capacity }
        let capacityIDs = Set(grants.map(\.commitmentID)).union(
            plan.tradeoffs.filter { $0.kind == .capacity }.flatMap(\.commitmentIDs)
        )
        return AllocationPlan(
            grants: plan.grants.filter { !grants.contains($0) },
            deficits: deficits,
            tradeoffs: tradeoffs + (capacityIDs.isEmpty ? [] : [AllocationTradeoff(
                kind: .capacity,
                commitmentIDs: capacityIDs.sorted(),
                reasons: [.preservesHigherTier]
            )])
        )
    }

    private func requestOutcome(
        request: WorkItemPlanningRequest,
        evidence: [PlanningProposal],
        failures: [PlacementFailure],
        plans: [AllocationPlan],
        fullPlanKeys: Set<String>,
        probeSearchEvidence: RequestTradeoffProbeSearchEvidence?,
        context: PlanningContext,
        scope: PlanningRevisionScope
    ) throws -> PlanningOutcome {
        let targetCommitmentID = WorkItemPlanningRequestContract
            .targetCommitmentID(request)
        let protectedDeficits = plans.flatMap(\.deficits).filter {
            $0.tier == .required || $0.tier == .intendedMinimum
        }
        if !protectedDeficits.isEmpty {
            guard request.choice == .undecided else {
                return requestMismatch(request)
            }
            let minimumIDs = Array(Set(protectedDeficits.compactMap {
                $0.tier == .intendedMinimum ? $0.commitmentID : nil
            })).sorted()
            let protectedFailures = protectedDeficits.compactMap {
                $0.tier == .required ? $0.failure : nil
            } + (minimumIDs.isEmpty ? [] : [.minimumConflict(minimumIDs)])
            return .resolutionRequired(resolutionMapper.resolutions(
                failures: protectedFailures,
                plans: plans
            ))
        }
        if request.mode == .buffer,
           plans.allSatisfy({ plan in
               !plan.grants.contains {
                   $0.commitmentID == targetCommitmentID
               }
           }),
           plans.contains(where: { plan in
               plan.deficits.contains {
                   $0.commitmentID == targetCommitmentID
                       && $0.amount == .duration(request.planningDuration)
               }
           }) {
            return .noAdditionalTime(try WorkItemPlanningNoAdditionalTime(
                request: request,
                revision: context.revision
            ))
        }

        let rawTargetEvidence = evidence.filter { proposal in
            WorkItemPlanningRequestContract.acceptsFeasibility(
                plan: proposal.allocationPlan,
                request: request
            )
                && WorkItemPlanningRequestContract.acceptsFeasibility(
                    placement: PlacementDraft(
                        allocationPlanKey: proposal.allocationPlanKey,
                        allocationPlan: proposal.allocationPlan,
                        scheduleCandidates: proposal.scheduleCandidates,
                        existingBlockChanges: proposal.existingBlockChanges,
                        existingBlockCancellations: proposal.existingBlockCancellations,
                        quality: proposal.quality,
                        searchEvidence: proposal.searchEvidence
                    ),
                    request: request
                )
        }
        let targetEvidence: [PlanningProposal]
        do {
            targetEvidence = try minimalDesiredDeficitEvidence(
                rawTargetEvidence,
                excluding: targetCommitmentID
            )
        } catch {
            return incompleteRequestEvidence(plans: plans)
        }
        let neutral = context.commitments.contains {
            $0.id == targetCommitmentID
                && $0.intentSource == .workItemPlanningRequest
                && $0.policy.role == .unspecified
        }
        let jointlyFeasible = targetEvidence.filter { proposal in
            fullPlanKeys.contains(proposal.allocationPlanKey)
                && !proposal.allocationPlan.deficits.contains {
                    $0.commitmentID != targetCommitmentID
                        && isDesiredTier($0.tier)
                }
        }
        if !jointlyFeasible.isEmpty {
            guard request.choice == .undecided else {
                return requestMismatch(request)
            }
            return try rankedOutcome(
                proposals: jointlyFeasible.compactMap {
                    WorkItemPlanningRequestProjection.project($0, scope: scope)
                },
                failures: failures,
                plans: plans
            )
        }

        var relevantFailures = failures
        if let probeSearchEvidence, probeSearchEvidence.limitReached {
            relevantFailures.append(.searchLimitReached(
                exploredStates: probeSearchEvidence.exploredBranches
            ))
        }
        if relevantFailures.contains(where: {
            if case .searchLimitReached = $0 { return true }
            return false
        }) {
            guard request.choice == .undecided else {
                return requestMismatch(request)
            }
            return .resolutionRequired(resolutionMapper.resolutions(
                failures: relevantFailures,
                plans: plans
            ))
        }
        if request.mode == .buffer,
           targetEvidence.isEmpty,
           relevantFailures.contains(where: { failure in
               switch failure {
               case .noValidWindow,
                    .noEligibleWindow,
                    .allocationAmountCannotBeFullyPlaced,
                    .insufficientContiguousTime,
                    .atomicWorkCannotFit:
                   return true
               default:
                   return false
               }
           }) {
            return .noAdditionalTime(try WorkItemPlanningNoAdditionalTime(
                request: request,
                revision: context.revision
            ))
        }

        let rawPreservingEvidence = evidence.filter { proposal in
            !WorkItemPlanningRequestContract.acceptsFeasibility(
                plan: proposal.allocationPlan,
                request: request
            ) && proposal.allocationPlan.deficits.contains {
                $0.commitmentID == targetCommitmentID
                    && $0.amount == .duration(request.planningDuration)
            }
        }
        let preservingEvidence: [PlanningProposal]
        do {
            preservingEvidence = try minimalDesiredDeficitEvidence(
                rawPreservingEvidence,
                excluding: targetCommitmentID
            )
        } catch {
            return incompleteRequestEvidence(plans: plans)
        }
        let targetTier = targetEvidence.lazy.compactMap { proposal in
            proposal.allocationPlan.grants.first {
                $0.commitmentID == targetCommitmentID
            }?.tier
        }.first ?? desiredTier(context.commitments.first {
            $0.id == targetCommitmentID
        })

        let baselineProfiles: [DesiredDeficitProfile]
        do {
            baselineProfiles = try uniqueDesiredProfiles(
                preservingEvidence,
                excluding: targetCommitmentID
            )
        } catch {
            return incompleteRequestEvidence(plans: plans)
        }
        if baselineProfiles.count > 1, !targetEvidence.isEmpty {
            guard request.choice == .undecided else {
                return requestMismatch(request)
            }
            return unresolvedExistingDesired(plans: plans)
        }

        let baseline = baselineProfiles.first
        let targetWithDeltas: [(proposal: PlanningProposal, delta: DesiredDeficitProfile)]
        do {
            let values = try targetEvidence.map { proposal in
                let profile = try desiredDeficitProfile(
                    proposal.allocationPlan,
                    excluding: targetCommitmentID
                )
                return (
                    proposal,
                    try positiveDeficitDelta(
                        profile,
                        from: baseline ?? .empty
                    )
                )
            }
            targetWithDeltas = try minimalDeltaEvidence(values)
        } catch {
            return incompleteRequestEvidence(plans: plans)
        }
        let uniqueTargetDeltaProfiles = Set(
            targetWithDeltas.map { profileKey($0.delta) }
        )
        if uniqueTargetDeltaProfiles.count > 1 {
            guard request.choice == .undecided else {
                return requestMismatch(request)
            }
            return unresolvedExistingDesired(plans: plans)
        }
        if targetWithDeltas.contains(where: { $0.delta.isEmpty() }) {
            guard request.choice == .undecided else {
                return requestMismatch(request)
            }
            return try rankedOutcome(
                proposals: targetWithDeltas.filter { $0.delta.isEmpty() }.compactMap {
                    WorkItemPlanningRequestProjection.project($0.proposal, scope: scope)
                },
                failures: failures,
                plans: plans
            )
        }

        let displacedIDs = Array(Set(targetWithDeltas.flatMap {
            $0.delta.entries.keys.map(\.commitmentID)
        })).sorted()
        let conflictIDs = neutral ? displacedIDs : displacedIDs.filter { id in
            guard let tier = desiredTier(context.commitments.first(where: {
                $0.id == id
            })) else { return false }
            return tier == targetTier
        }

        if !targetEvidence.isEmpty,
           baseline == nil,
           !conflictIDs.isEmpty {
            guard request.choice == .undecided else {
                return requestMismatch(request)
            }
            return unresolvedExistingDesired(plans: plans)
        }
        let choiceEvidenceID = requestChoiceEvidenceID(
            request: request,
            conflictIDs: conflictIDs,
            plans: plans,
            evidence: evidence,
            failures: failures,
            revision: context.revision,
            scope: scope
        )

        if !targetWithDeltas.isEmpty,
           !preservingEvidence.isEmpty,
           !conflictIDs.isEmpty {
            let impacts = try conflictImpacts(
                conflictIDs,
                deltas: targetWithDeltas.map(\.delta),
                context: context
            )
            switch request.choice {
            case .undecided:
                let workItemIDs = context.workGraph.items.filter {
                    conflictIDs.contains($0.commitmentID)
                }.map(\.id)
                return .resolutionRequired([ResolutionOption(
                    id: requestResolutionID(
                        kind: .chooseWorkItemRequestTradeoff,
                        request: request,
                        conflictIDs: conflictIDs,
                        evidenceID: choiceEvidenceID
                    ),
                    kind: .chooseWorkItemRequestTradeoff,
                    commitmentIDs: conflictIDs,
                    workItemIDs: workItemIDs,
                    commitmentImpacts: impacts
                )])
            case .preferRequest(let selected, let resolutionID):
                guard selected == conflictIDs,
                      resolutionID == requestResolutionID(
                          kind: .chooseWorkItemRequestTradeoff,
                          request: request,
                          conflictIDs: conflictIDs,
                          evidenceID: choiceEvidenceID
                      ) else { return requestMismatch(request) }
                let selectedProposals = targetWithDeltas.compactMap { value in
                    WorkItemPlanningRequestProjection.project(
                        value.proposal,
                        scope: scope
                    )
                }
                return try rankedOutcome(
                    proposals: selectedProposals,
                    failures: failures,
                    plans: plans
                )
            case .preserveExistingDesired(let selected, let resolutionID):
                guard selected == conflictIDs,
                      resolutionID == requestResolutionID(
                          kind: .chooseWorkItemRequestTradeoff,
                          request: request,
                          conflictIDs: conflictIDs,
                          evidenceID: choiceEvidenceID
                      ) else { return requestMismatch(request) }
                return .resolutionRequired([ResolutionOption(
                    id: requestResolutionID(
                        kind: .preserveExistingDesired,
                        request: request,
                        conflictIDs: conflictIDs,
                        evidenceID: choiceEvidenceID
                    ),
                    kind: .preserveExistingDesired,
                    commitmentIDs: conflictIDs,
                    workItemIDs: context.workGraph.items.filter {
                        conflictIDs.contains($0.commitmentID)
                    }.map(\.id),
                    commitmentImpacts: impacts
                )])
            }
        }

        guard request.choice == .undecided else {
            return requestMismatch(request)
        }

        if !targetWithDeltas.isEmpty {
            return try rankedOutcome(
                proposals: targetWithDeltas.compactMap {
                    WorkItemPlanningRequestProjection.project($0.proposal, scope: scope)
                },
                failures: failures,
                plans: plans
            )
        }
        if !neutral, !preservingEvidence.isEmpty {
            let preservingValues: [CommitmentID] = preservingEvidence.flatMap { proposal in
                proposal.allocationPlan.grants.compactMap { grant in
                    guard grant.commitmentID != targetCommitmentID,
                          isDesiredTier(grant.tier),
                          targetTier.map({ grant.tier >= $0 }) ?? true else { return nil }
                    return grant.commitmentID
                }
            }
            let preservingIDs = Array(Set(preservingValues)).sorted()
            if !preservingIDs.isEmpty {
                return .resolutionRequired([ResolutionOption(
                    id: requestResolutionID(
                        kind: .preserveExistingDesired,
                        request: request,
                        conflictIDs: preservingIDs,
                        evidenceID: choiceEvidenceID
                    ),
                    kind: .preserveExistingDesired,
                    commitmentIDs: preservingIDs,
                    workItemIDs: context.workGraph.items.filter {
                        preservingIDs.contains($0.commitmentID)
                    }.map(\.id)
                )])
            }
        }
        if plans.contains(where: {
            WorkItemPlanningRequestContract.acceptsFeasibility(
                plan: $0,
                request: request
            )
        }) {
            return .resolutionRequired(resolutionMapper.resolutions(
                failures: failures,
                plans: plans
            ))
        }
        let targetDeficits = plans.flatMap(\.deficits).filter {
            $0.commitmentID == targetCommitmentID
        }
        if !targetDeficits.isEmpty {
            let targetFailures = Array(Set(targetDeficits.map(\.failure)))
            guard targetFailures.allSatisfy({ $0 == .allocationCapacityExhausted }) else {
                return .resolutionRequired(resolutionMapper.resolutions(
                    failures: targetFailures,
                    plans: plans
                ))
            }
            let expectedHorizon = DateInterval(
                start: min(context.now, request.selectedPeriod.start),
                end: request.selectedPeriod.end
            )
            guard context.horizon == expectedHorizon,
                  scope.horizon == expectedHorizon else {
                return requestMismatch(request)
            }
            let protectedMinutes = try plans.map { plan in
                try plan.grants.filter {
                    $0.tier == .required || $0.tier == .intendedMinimum
                }.reduce(0) { total, grant in
                    total + (try grantCapacityMinutes(grant, context: context))
                }
            }.max() ?? 0
            let horizon = try PlanningTimeInterval(
                start: expectedHorizon.start,
                end: expectedHorizon.end
            )
            let allocatable = try PlanningIntervalNormalizer.intersections(
                context.resources.windows.compactMap {
                    $0.kind == .allocatable ? $0.interval : nil
                },
                [horizon],
                within: horizon
            ).reduce(0) { $0 + $1.durationMinutes }
            let available = max(0, allocatable - protectedMinutes)
            return .resolutionRequired([ResolutionOption(
                id: requestResolutionID(
                    kind: .resolvePlacementConflict,
                    request: request,
                    conflictIDs: [],
                    evidenceID: nil
                ),
                kind: .resolvePlacementConflict,
                commitmentIDs: [targetCommitmentID],
                workItemIDs: [WorkItemPlanningRequestContract.targetID(request)],
                placementFailures: [.insufficientTime(
                    required: request.planningDuration,
                    available: try PlanningDuration(minutes: available)
                )]
            )])
        }
        return .resolutionRequired(resolutionMapper.resolutions(
            failures: failures.isEmpty ? [.incompleteEvidence] : failures,
            plans: plans
        ))
    }

    private func rankedOutcome(
        proposals: [PlanningProposal],
        failures: [PlacementFailure],
        plans: [AllocationPlan]
    ) throws -> PlanningOutcome {
        guard let ranked = try ranker.rank(proposals) else {
            return .resolutionRequired(resolutionMapper.resolutions(
                failures: failures.isEmpty ? [.incompleteEvidence] : failures,
                plans: plans
            ))
        }
        return .proposals(try RankedProposalSet(
            primary: ranked.primary,
            alternatives: ranked.alternatives,
            ambiguity: ranked.ambiguity,
            placementFailures: failures
        ))
    }

    private func maximumPlaceableBufferResult(
        plan: AllocationPlan,
        request: WorkItemPlanningRequest,
        context: PlanningContext
    ) throws -> PlacementResult {
        let targetID = WorkItemPlanningRequestContract.targetID(request)
        let targetCommitmentID = WorkItemPlanningRequestContract
            .targetCommitmentID(request)
        let targetGrants = plan.grants.filter {
            $0.commitmentID == targetCommitmentID && $0.workItemID == targetID
        }
        guard targetGrants.count == 1,
              let targetGrant = targetGrants.first,
              case .duration(let fullDuration) = targetGrant.amount,
              fullDuration.minutes > 1 else {
            return PlacementResult(
                candidates: [],
                failures: [],
                searchEvidence: .none
            )
        }

        var lower = 1
        var upper = min(fullDuration.minutes - 1, request.planningDuration.minutes)
        var best: PlacementResult?
        var uncertainty: [PlacementFailure] = []
        while lower <= upper {
            let middle = lower + (upper - lower) / 2
            let result: PlacementResult
            if context.workItemRequestParentAggregate != nil {
                result = try projectBufferPlacementResult(
                    minutes: middle,
                    request: request,
                    context: context
                )
            } else {
                let reduced = try bufferPlan(
                    plan,
                    replacing: targetGrant,
                    withMinutes: middle,
                    request: request
                )
                result = try placementEngine.place(plan: reduced, in: context)
            }
            if result.searchEvidence.limitReached {
                uncertainty.append(.searchLimitReached(
                    exploredStates: result.searchEvidence.exploredStates
                ))
                break
            }
            let acceptedCandidates = result.candidates.filter {
                WorkItemPlanningRequestContract.acceptsEvaluation(
                    placement: $0,
                    request: request
                )
            }
            if acceptedCandidates.isEmpty {
                upper = middle - 1
            } else {
                best = PlacementResult(
                    candidates: acceptedCandidates,
                    failures: result.failures,
                    searchEvidence: result.searchEvidence
                )
                lower = middle + 1
            }
        }
        if let best { return best }
        return PlacementResult(
            candidates: [],
            failures: uncertainty,
            searchEvidence: .none
        )
    }

    private func bufferPlan(
        _ plan: AllocationPlan,
        replacing targetGrant: AllocationGrant,
        withMinutes minutes: Int,
        request: WorkItemPlanningRequest
    ) throws -> AllocationPlan {
        let targetCommitmentID = WorkItemPlanningRequestContract
            .targetCommitmentID(request)
        let grant = AllocationGrant(
            commitmentID: targetGrant.commitmentID,
            workItemID: targetGrant.workItemID,
            tier: targetGrant.tier,
            amount: .duration(try PlanningDuration(minutes: minutes)),
            scheduleCandidate: nil,
            reasons: targetGrant.reasons
        )
        let residualMinutes = request.planningDuration.minutes - minutes
        let deficit = AllocationDeficit(
            commitmentID: targetCommitmentID,
            tier: targetGrant.tier,
            amount: .duration(try PlanningDuration(minutes: residualMinutes)),
            failure: .allocationCapacityExhausted
        )
        return AllocationPlan(
            grants: plan.grants.filter {
                $0.commitmentID != targetCommitmentID
            } + [grant],
            deficits: plan.deficits.filter {
                $0.commitmentID != targetCommitmentID
            } + [deficit],
            tradeoffs: plan.tradeoffs
        )
    }

    private func projectBufferPlacementResult(
        minutes: Int,
        request: WorkItemPlanningRequest,
        context: PlanningContext
    ) throws -> PlacementResult {
        guard minutes > 0,
              minutes <= request.planningDuration.minutes,
              context.workItemRequestParentAggregate != nil else {
            return PlacementResult(
                candidates: [],
                failures: [],
                searchEvidence: .none
            )
        }
        let adjustedContext = try projectBufferContext(
            minutes: minutes,
            request: request,
            context: context
        )
        let plans: [AllocationPlan]
        switch try allocationEngine.allocate(context: adjustedContext) {
        case .resolutionRequired:
            return PlacementResult(
                candidates: [],
                failures: [],
                searchEvidence: .none
            )
        case .plans(let values):
            plans = values
        }

        var candidates: [PlacementDraft] = []
        var failures: [PlacementFailure] = []
        var exploredStates = 0
        var stateLimit = 0
        var candidateLimit = 0
        var limitReached = false
        for value in plans {
            guard targetGrantedMinutes(value, request: request) == minutes,
                  let normalized = try bufferContractPlan(
                      value,
                      requestedMinutes: request.planningDuration.minutes,
                      actualMinutes: minutes,
                      request: request
                  ),
                  WorkItemPlanningRequestContract.acceptsEvaluation(
                      plan: normalized,
                      request: request
                  ) else { continue }
            let result = try placementEngine.place(
                plan: normalized,
                in: adjustedContext
            )
            candidates.append(contentsOf: result.candidates)
            failures.append(contentsOf: result.failures)
            exploredStates += result.searchEvidence.exploredStates
            stateLimit = max(stateLimit, result.searchEvidence.stateLimit)
            candidateLimit = max(candidateLimit, result.searchEvidence.candidateLimit)
            limitReached = limitReached || result.searchEvidence.limitReached
        }
        return PlacementResult(
            candidates: candidates,
            failures: failures,
            searchEvidence: PlacementSearchEvidence(
                exploredStates: exploredStates,
                stateLimit: stateLimit,
                candidateLimit: candidateLimit,
                limitReached: limitReached
            )
        )
    }

    private func projectBufferContext(
        minutes: Int,
        request: WorkItemPlanningRequest,
        context: PlanningContext
    ) throws -> PlanningContext {
        guard let evidence = context.workItemRequestParentAggregate else {
            throw PlanningError.inconsistentSnapshot(
                "missingProjectAggregateEvidence"
            )
        }
        let targetID = WorkItemPlanningRequestContract.targetCommitmentID(request)
        let adjustedDuration = try PlanningDuration(minutes: minutes)
        let commitments = try context.commitments.map { commitment in
            if commitment.id == targetID {
                let target: AllocationTargetIntent
                switch commitment.policy.allocationTarget {
                case .none:
                    throw PlanningError.inconsistentSnapshot(
                        "missingRequestAllocationTarget"
                    )
                case .desired:
                    target = .desired(.duration(adjustedDuration))
                case .band(let band):
                    guard case .duration(let minimum) = band.minimum,
                          minimum.minutes <= minutes else {
                        throw PlanningError.invalidRequest
                    }
                    target = .band(try AllocationTargetBand(
                        minimum: .duration(minimum),
                        desired: .duration(adjustedDuration)
                    ))
                }
                return try replacingTarget(
                    commitment,
                    replacing: target
                )
            }
            if commitment.id == evidence.commitmentID {
                let desired = try PlanningDuration(minutes: max(
                    0,
                    evidence.desiredDeficit.minutes - minutes
                ))
                let minimum = try PlanningDuration(minutes: max(
                    0,
                    (evidence.minimumDeficit?.minutes ?? 0) - minutes
                ))
                let target: AllocationTargetIntent
                switch commitment.policy.allocationTarget {
                case .none:
                    throw PlanningError.inconsistentSnapshot(
                        "missingProjectAggregateTarget"
                    )
                case .desired:
                    target = .desired(.duration(desired))
                case .band:
                    target = .band(try AllocationTargetBand(
                        minimum: .duration(minimum),
                        desired: .duration(desired)
                    ))
                }
                return try replacingTarget(
                    commitment,
                    replacing: target
                )
            }
            return commitment
        }
        let demandEstimates = context.demandEstimates.map { estimate in
            guard estimate.workItemID == WorkItemPlanningRequestContract.targetID(request)
            else { return estimate }
            return DemandEstimate(
                workItemID: estimate.workItemID,
                nominalDuration: adjustedDuration,
                planningDuration: adjustedDuration,
                confidence: estimate.confidence,
                evidence: estimate.evidence
            )
        }
        let requestWorkItemID = WorkItemPlanningRequestContract.targetID(request)
        let workGraph = try WorkGraph(items: context.workGraph.items.map { item in
            guard item.id == requestWorkItemID,
                  request.placement == .singleBlock else { return item }
            return PlanningWorkItem(
                id: item.id,
                commitmentID: item.commitmentID,
                source: item.source,
                kind: item.kind,
                dependencies: item.dependencies,
                divisibility: .atomic,
                executionConstraint: item.executionConstraint
            )
        })
        let timeState = PlanningTimeState(
            temporalPressure: context.timeState.temporalPressure,
            sustainabilityState: context.timeState.sustainabilityState,
            allocationAlignment: try AllocationAlignmentEvaluator().evaluate(
                commitments: commitments
            )
        )
        return PlanningContext(
            revision: context.revision,
            now: context.now,
            horizon: context.horizon,
            commitments: commitments,
            workGraph: workGraph,
            resources: context.resources,
            demandEstimates: demandEstimates,
            timeState: timeState,
            routinePeriodTargetEvidence: context.routinePeriodTargetEvidence,
            proposalCancellationReadModel: context.proposalCancellationReadModel,
            workItemRequest: context.workItemRequest,
            workItemRequestParentAggregate: evidence
        )
    }

    private func replacingTarget(
        _ commitment: ResolvedCommitment,
        replacing target: AllocationTargetIntent
    ) throws -> ResolvedCommitment {
        let policy = CommitmentPolicy(
            strength: commitment.policy.strength,
            role: commitment.policy.role,
            horizon: commitment.policy.horizon,
            allocationTarget: target
        )
        return ResolvedCommitment(
            id: commitment.id,
            source: commitment.source,
            policy: policy,
            intentSource: commitment.intentSource,
            coverage: try ResolvedCommitmentCoverage(
                targetIntent: target,
                realized: .zero(kind: .duration),
                alreadyScheduled: .zero(kind: .duration)
            )
        )
    }

    private func bufferContractPlan(
        _ plan: AllocationPlan,
        requestedMinutes: Int,
        actualMinutes: Int,
        request: WorkItemPlanningRequest
    ) throws -> AllocationPlan? {
        let targetID = WorkItemPlanningRequestContract.targetCommitmentID(request)
        guard let grant = plan.grants.first(where: {
            $0.commitmentID == targetID
        }) else { return nil }
        let missing = requestedMinutes - actualMinutes
        let targetDeficits = missing > 0 ? [AllocationDeficit(
            commitmentID: targetID,
            tier: grant.tier,
            amount: .duration(try PlanningDuration(minutes: missing)),
            failure: .allocationCapacityExhausted
        )] : []
        return AllocationPlan(
            grants: plan.grants,
            deficits: plan.deficits.filter {
                $0.commitmentID != targetID
            } + targetDeficits,
            tradeoffs: plan.tradeoffs
        )
    }

    private func targetGrantedMinutes(
        _ plan: AllocationPlan,
        request: WorkItemPlanningRequest
    ) -> Int {
        let targetID = WorkItemPlanningRequestContract.targetCommitmentID(request)
        return plan.grants.reduce(0) { total, grant in
            guard grant.commitmentID == targetID,
                  case .duration(let duration) = grant.amount else { return total }
            return total + duration.minutes
        }
    }

    private struct DesiredDeficitKey: Equatable, Hashable {
        let commitmentID: CommitmentID
        let tier: AllocationTier
    }

    private struct DesiredDeficitProfile: Equatable {
        let entries: [DesiredDeficitKey: TargetAmount]

        static let empty = DesiredDeficitProfile(entries: [:])
        func isEmpty() -> Bool { entries.isEmpty }
    }

    private func desiredDeficitProfile(
        _ plan: AllocationPlan,
        excluding target: CommitmentID
    ) throws -> DesiredDeficitProfile {
        var entries: [DesiredDeficitKey: TargetAmount] = [:]
        for deficit in plan.deficits where deficit.commitmentID != target
            && isDesiredTier(deficit.tier) {
            let key = DesiredDeficitKey(
                commitmentID: deficit.commitmentID,
                tier: deficit.tier
            )
            if let existing = entries[key] {
                entries[key] = try existing.adding(deficit.amount)
            } else {
                entries[key] = deficit.amount
            }
        }
        return DesiredDeficitProfile(entries: entries.filter {
            amountValue($0.value) > 0
        })
    }

    private func minimalDesiredDeficitEvidence(
        _ evidence: [PlanningProposal],
        excluding target: CommitmentID
    ) throws -> [PlanningProposal] {
        let profiles = try evidence.map {
            try desiredDeficitProfile($0.allocationPlan, excluding: target)
        }
        return try evidence.enumerated().compactMap { index, proposal in
            let current = profiles[index]
            guard try !profiles.enumerated().contains(where: { otherIndex, other in
                guard otherIndex != index else { return false }
                return try profile(other, dominates: current)
            }) else { return nil }
            return proposal
        }
    }

    private func uniqueDesiredProfiles(
        _ evidence: [PlanningProposal],
        excluding target: CommitmentID
    ) throws -> [DesiredDeficitProfile] {
        let profiles = try evidence.map {
            try desiredDeficitProfile($0.allocationPlan, excluding: target)
        }
        return Dictionary(grouping: profiles, by: profileKey)
            .keys.sorted().compactMap { key in
                profiles.first { profileKey($0) == key }
            }
    }

    private func minimalDeltaEvidence(
        _ evidence: [(proposal: PlanningProposal, delta: DesiredDeficitProfile)]
    ) throws -> [(proposal: PlanningProposal, delta: DesiredDeficitProfile)] {
        try evidence.enumerated().compactMap { index, value in
            guard try !evidence.enumerated().contains(where: { otherIndex, other in
                guard otherIndex != index else { return false }
                return try profile(other.delta, dominates: value.delta)
            }) else { return nil }
            return value
        }
    }

    private func positiveDeficitDelta(
        _ value: DesiredDeficitProfile,
        from baseline: DesiredDeficitProfile
    ) throws -> DesiredDeficitProfile {
        var result: [DesiredDeficitKey: TargetAmount] = [:]
        for (key, amount) in value.entries {
            let baselineAmount = baseline.entries[key] ?? .zero(kind: amount.kind)
            guard baselineAmount.kind == amount.kind else {
                throw TargetValidationError.kindMismatch
            }
            let delta: TargetAmount
            switch (amount, baselineAmount) {
            case let (.duration(current), .duration(previous)):
                delta = .duration(try PlanningDuration(
                    minutes: max(0, current.minutes - previous.minutes)
                ))
            case let (.occurrences(current), .occurrences(previous)):
                delta = .occurrences(try PlanningOccurrenceCount(
                    max(0, current.value - previous.value)
                ))
            default:
                throw TargetValidationError.kindMismatch
            }
            if amountValue(delta) > 0 { result[key] = delta }
        }
        return DesiredDeficitProfile(entries: result)
    }

    private func profile(
        _ lhs: DesiredDeficitProfile,
        dominates rhs: DesiredDeficitProfile
    ) throws -> Bool {
        let keys = Set(lhs.entries.keys).union(rhs.entries.keys)
        var strictlyLess = false
        for key in keys {
            let kind = lhs.entries[key]?.kind ?? rhs.entries[key]!.kind
            let left = lhs.entries[key] ?? .zero(kind: kind)
            let right = rhs.entries[key] ?? .zero(kind: kind)
            guard left.kind == right.kind else {
                throw TargetValidationError.kindMismatch
            }
            let leftValue = amountValue(left)
            let rightValue = amountValue(right)
            guard leftValue <= rightValue else { return false }
            strictlyLess = strictlyLess || leftValue < rightValue
        }
        return strictlyLess
    }

    private func amountValue(_ amount: TargetAmount) -> Int {
        switch amount {
        case .duration(let value): value.minutes
        case .occurrences(let value): value.value
        }
    }

    private func profileKey(_ profile: DesiredDeficitProfile) -> String {
        profile.entries.map { key, amount in
            "\(key.commitmentID.rawValue):\(key.tier.rawValue):\(amount.kind.rawValue):\(amountValue(amount))"
        }.sorted().joined(separator: "|")
    }

    private func desiredTier(_ commitment: ResolvedCommitment?) -> AllocationTier? {
        guard let commitment else { return nil }
        switch commitment.policy.strength {
        case .required:
            return .required
        case .optional:
            return .optional
        case .intended:
            switch commitment.policy.role {
            case .focus: return .focusDesired
            case .maintain: return .maintainDesired
            case .unspecified: return .requestedDesired
            }
        }
    }

    private func isDesiredTier(_ tier: AllocationTier) -> Bool {
        tier == .focusDesired
            || tier == .maintainDesired
            || tier == .requestedDesired
            || tier == .optional
    }

    private func conflictImpacts(
        _ ids: [CommitmentID],
        deltas: [DesiredDeficitProfile],
        context: PlanningContext
    ) throws -> [ResolutionCommitmentImpact] {
        let estimates = Dictionary(uniqueKeysWithValues: context.demandEstimates.map {
            ($0.workItemID, $0)
        })
        return try ids.compactMap { id in
            let values = try deltas.compactMap { profile -> Int? in
                let amounts = profile.entries.filter {
                    $0.key.commitmentID == id
                }.map(\.value)
                guard !amounts.isEmpty else { return nil }
                return try amounts.reduce(0) { total, amount in
                    switch amount {
                    case .duration(let duration):
                        return total + duration.minutes
                    case .occurrences(let count):
                        let work = context.workGraph.items.filter {
                            $0.commitmentID == id
                        }.sorted { $0.id < $1.id }
                        guard work.count >= count.value else {
                            throw PlanningError.inconsistentSnapshot(
                                "requestConflictOccurrenceEvidenceMissing"
                            )
                        }
                        let occurrenceMinutes = try work.prefix(count.value).reduce(0) {
                            subtotal, item in
                            guard let estimate = estimates[item.id] else {
                                throw PlanningError.demandEstimateMissing(item.id)
                            }
                            return subtotal + estimate.planningDuration.minutes
                        }
                        return total + occurrenceMinutes
                    }
                }
            }
            guard let minutes = values.min() else { return nil }
            return ResolutionCommitmentImpact(
                commitmentID: id,
                unmetDuration: try PlanningDuration(minutes: minutes)
            )
        }
    }

    private func grantCapacityMinutes(
        _ grant: AllocationGrant,
        context: PlanningContext
    ) throws -> Int {
        try WorkItemRequestShortageCalculator.capacityMinutes(
            grant: grant,
            estimates: context.demandEstimates
        )
    }

    private func incompleteRequestEvidence(
        plans: [AllocationPlan]
    ) -> PlanningOutcome {
        .resolutionRequired(resolutionMapper.resolutions(
            failures: [.incompleteEvidence],
            plans: plans
        ))
    }

    private func unresolvedExistingDesired(
        plans: [AllocationPlan]
    ) -> PlanningOutcome {
        .resolutionRequired(resolutionMapper.resolutions(
            failures: [.userDecisionRequired],
            plans: plans
        ))
    }

    private func requestMismatch(
        _ request: WorkItemPlanningRequest
    ) -> PlanningOutcome {
        .resolutionRequired([ResolutionOption(
            id: requestResolutionID(
                kind: .resolvePlacementConflict,
                request: request,
                conflictIDs: request.choice.conflictIDs,
                evidenceID: request.choice.resolutionID
            ),
            kind: .resolvePlacementConflict,
            commitmentIDs: request.choice.conflictIDs,
            workItemIDs: [WorkItemPlanningRequestContract.targetID(request)],
            placementFailures: [.workItemRequestContractViolation(
                WorkItemPlanningRequestContract.targetID(request)
            )]
        )])
    }

    private func requestResolutionID(
        kind: ResolutionOptionKind,
        request: WorkItemPlanningRequest,
        conflictIDs: [CommitmentID],
        evidenceID: String?
    ) -> String {
        digest(["work-item-request-resolution-v2", kind.rawValue]
            + request.conditionCanonicalComponents
            + conflictIDs.map(\.rawValue)
            + [evidenceID ?? "none"])
    }

    private func requestChoiceEvidenceID(
        request: WorkItemPlanningRequest,
        conflictIDs: [CommitmentID],
        plans: [AllocationPlan],
        evidence: [PlanningProposal],
        failures: [PlacementFailure],
        revision: PlanningRevision,
        scope: PlanningRevisionScope
    ) -> String {
        let planKeys = plans.map(PlacementIdentity.allocationPlanKey).sorted()
        let placementKeys = evidence.map { proposal in
            PlacementIdentity.requestFeasibilityFingerprint(PlacementDraft(
                allocationPlanKey: proposal.allocationPlanKey,
                allocationPlan: proposal.allocationPlan,
                scheduleCandidates: proposal.scheduleCandidates,
                existingBlockChanges: proposal.existingBlockChanges,
                existingBlockCancellations: proposal.existingBlockCancellations,
                quality: proposal.quality,
                searchEvidence: proposal.searchEvidence
            ))
        }.sorted()
        return digest(
            ["work-item-request-choice-evidence-v1", revision.rawValue]
                + request.conditionCanonicalComponents
                + scopeCanonicalComponents(scope)
                + conflictIDs.map(\.rawValue)
                + planKeys
                + placementKeys
                + failures.map { String(reflecting: $0) }.sorted()
        )
    }

    private func scopeCanonicalComponents(
        _ scope: PlanningRevisionScope
    ) -> [String] {
        [
            String(scope.referenceNow.timeIntervalSinceReferenceDate.bitPattern),
            String(scope.horizon.start.timeIntervalSinceReferenceDate.bitPattern),
            String(scope.horizon.end.timeIntervalSinceReferenceDate.bitPattern),
            String(scope.evidenceStart.timeIntervalSinceReferenceDate.bitPattern),
            String(scope.entityLimit),
            scope.canonicalizationVersion,
            scope.capacityAuthority.rawValue,
        ] + scope.confirmedIntents.map(\.canonicalOrderKey)
            + (scope.workItemRequest?.conditionCanonicalComponents ?? ["no-request"])
    }

    private func digest(_ components: [String]) -> String {
        let payload = Data(components.joined(separator: "\u{1f}").utf8)
        return SHA256.hash(data: payload)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private func bind(
        _ proposal: PlanningProposal,
        to scope: PlanningRevisionScope
    ) -> PlanningProposal {
        let placement = PlacementDraft(
            allocationPlanKey: proposal.allocationPlanKey,
            allocationPlan: proposal.allocationPlan,
            scheduleCandidates: proposal.scheduleCandidates,
            existingBlockChanges: proposal.existingBlockChanges,
            existingBlockCancellations: proposal.existingBlockCancellations,
            quality: proposal.quality,
            searchEvidence: proposal.searchEvidence
        )
        return PlanningProposal(
            id: PlacementIdentity.proposalID(
                revision: proposal.revision,
                placement: placement,
                workItemRequest: scope.workItemRequest
            ),
            revision: proposal.revision,
            allocationPlanKey: proposal.allocationPlanKey,
            allocationPlan: proposal.allocationPlan,
            scheduleCandidates: proposal.scheduleCandidates,
            existingBlockChanges: proposal.existingBlockChanges,
            existingBlockCancellations: proposal.existingBlockCancellations,
            projectedState: proposal.projectedState,
            tradeoffs: proposal.tradeoffs,
            quality: proposal.quality,
            searchEvidence: proposal.searchEvidence,
            reasons: proposal.reasons,
            validation: proposal.validation,
            revisionScope: scope,
            requestFeasibilityWitness: proposal.requestFeasibilityWitness
        )
    }
}

enum WorkItemRequestShortageCalculator {
    static func capacityMinutes(
        grant: AllocationGrant,
        estimates: [DemandEstimate]
    ) throws -> Int {
        switch grant.amount {
        case .duration(let duration):
            return duration.minutes
        case .occurrences(let count):
            guard let estimate = estimates.first(where: {
                $0.workItemID == grant.workItemID
            }) else {
                throw PlanningError.demandEstimateMissing(grant.workItemID)
            }
            let (minutes, overflow) = estimate.planningDuration.minutes
                .multipliedReportingOverflow(by: count.value)
            guard !overflow else { throw PlanningError.quantityOverflow }
            return minutes
        }
    }
}

/// The order the leave-out step keeps work in, the plan's own (2026-11-25): the higher tier first;
/// within a tier a task before the Routines' occurrences (2026-11-24); tasks earliest deadline
/// first, as the allocator takes a commitment's work; occurrences in turn, as the allocator gives
/// them (`allocateInTurn`): the Routine with the fewest this week, done, placed, or kept, then the
/// one earlier in the list.
private struct LeaveOutOrder {
    private let items: [WorkItemID: PlanningWorkItem]
    private let listOrder: [UUID: Int]
    /// The occurrences each Routine commitment had done or placed this week before this plan.
    private let earlier: [CommitmentID: Int]

    init(context: PlanningContext) {
        items = Dictionary(uniqueKeysWithValues: context.workGraph.items.map { ($0.id, $0) })
        listOrder = context.resources.routineLocalDays.listOrder
        earlier = Dictionary(uniqueKeysWithValues: context.commitments.compactMap { commitment in
            guard case .occurrences(let count)? = commitment.coverage.projected else { return nil }
            return (commitment.id, count.value)
        })
    }

    /// The grant of `pending` to keep next, given the occurrences each Routine keeps so far.
    func next(
        in pending: [AllocationGrant],
        keptOccurrences: [UUID: Int]
    ) -> AllocationGrant? {
        guard let tier = pending.map(\.tier).max() else { return nil }
        return pending.filter { $0.tier == tier }.min { lhs, rhs in
            switch (occurrence(lhs), occurrence(rhs)) {
            case (nil, nil):
                guard let left = items[lhs.workItemID], let right = items[rhs.workItemID] else {
                    return lhs.workItemID < rhs.workItemID
                }
                return PlanningWorkItem.planningOrder(left, right)
            case (nil, _?):
                return true
            case (_?, nil):
                return false
            case let (left?, right?):
                let leftKey = [
                    earlier[lhs.commitmentID, default: 0] + keptOccurrences[left.routineID, default: 0],
                    listOrder[left.routineID] ?? 0,
                    left.ordinal,
                ]
                let rightKey = [
                    earlier[rhs.commitmentID, default: 0] + keptOccurrences[right.routineID, default: 0],
                    listOrder[right.routineID] ?? 0,
                    right.ordinal,
                ]
                return leftKey != rightKey
                    ? leftKey.lexicographicallyPrecedes(rightKey)
                    : lhs.workItemID < rhs.workItemID
            }
        }
    }

    private func occurrence(_ grant: AllocationGrant) -> (routineID: UUID, ordinal: Int)? {
        guard case .routineOccurrence(let routineID, _, let ordinal)? = items[grant.workItemID]?.source else {
            return nil
        }
        return (routineID, ordinal)
    }
}

/// Whether a grant is no easier to place than one that already found no place, given that the
/// kept work only grows (2026-11-25). Were there a place for it, the earlier one could take that
/// place: the earlier one is no longer, may go everywhere this one may, and is a task (no one-a-day
/// rule), an occurrence of the same Routine, or an occurrence of a Routine that held no days of its
/// own and no more occurrences than this one's Routine holds now. Work with dependencies or in
/// pieces is not compared.
///
/// Nothing is compared while the plan holds a task that can go in pieces (step 1 S11). The search
/// places such a task whole wherever it fits whole and splits it only where it does not, so whether
/// it splits depends on what the search placed before it, not on the work alone. The earlier
/// search could keep it whole and find no place, while a search for longer work, placed first,
/// leaves it no whole place and splits it into room that work fits. Skipping that search would
/// leave out work that has a place.
private struct PlacementDifficulty {
    struct Unplaced {
        let grant: AllocationGrant
        /// The occurrences its Routine kept when it found no place.
        let keptOccurrences: Int
    }

    private let items: [WorkItemID: PlanningWorkItem]
    private let minutes: [WorkItemID: Int]
    private let horizon: PlanningTimeInterval
    private let reservedDays: [UUID: [PlanningTimeInterval]]
    private let comparable: Bool

    init(context: PlanningContext) throws {
        items = Dictionary(uniqueKeysWithValues: context.workGraph.items.map { ($0.id, $0) })
        minutes = Dictionary(uniqueKeysWithValues: context.demandEstimates.map {
            ($0.workItemID, $0.planningDuration.minutes)
        })
        horizon = try PlanningTimeInterval(start: context.horizon.start, end: context.horizon.end)
        reservedDays = context.resources.routineLocalDays.reservedByRoutine
        comparable = context.workGraph.items.allSatisfy {
            $0.dependencies.isEmpty && $0.divisibility != .pieces
        }
    }

    func routineID(of grant: AllocationGrant) -> UUID? {
        guard case .routineOccurrence(let routineID, _, _)? = items[grant.workItemID]?.source else {
            return nil
        }
        return routineID
    }

    func isNoEasier(
        _ grant: AllocationGrant,
        than unplaced: Unplaced,
        keptOccurrences: [UUID: Int]
    ) -> Bool {
        guard comparable,
              let item = items[grant.workItemID],
              let other = items[unplaced.grant.workItemID],
              item.divisibility == .atomic,
              other.divisibility == .atomic,
              let length = minutes[item.id],
              let otherLength = minutes[other.id],
              length >= otherLength,
              let valid = try? PlacementIntervalGeometry.validIntervals(for: item, horizon: horizon),
              let otherValid = try? PlacementIntervalGeometry.validIntervals(for: other, horizon: horizon),
              valid.allSatisfy({ interval in
                  otherValid.contains { PlacementIntervalGeometry.contains($0, interval) }
              }) else { return false }
        switch (routineID(of: unplaced.grant), routineID(of: grant)) {
        case (nil, _):
            return true
        case (let otherRoutine?, let routine?):
            return otherRoutine == routine
                || (reservedDays[otherRoutine, default: []].isEmpty
                    && keptOccurrences[routine, default: 0] >= unplaced.keptOccurrences)
        case (_?, nil):
            return false
        }
    }
}
