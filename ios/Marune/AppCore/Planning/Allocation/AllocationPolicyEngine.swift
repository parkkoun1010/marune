import Foundation

protocol AllocationPolicyEvaluating: Sendable {
    func allocate(context: PlanningContext) throws -> AllocationPolicyOutcome
    func requestTradeoffProbePlans(
        context: PlanningContext,
        plans: [AllocationPlan]
    ) throws -> RequestTradeoffProbeResult
}

extension AllocationPolicyEvaluating {
    func requestTradeoffProbePlans(
        context _: PlanningContext,
        plans _: [AllocationPlan]
    ) throws -> RequestTradeoffProbeResult {
        .none
    }
}

struct RequestTradeoffProbeSearchEvidence: Equatable, Hashable, Sendable {
    let exploredBranches: Int
    let branchLimit: Int
    let limitReached: Bool
}

struct RequestTradeoffProbeResult: Equatable, Hashable, Sendable {
    let plans: [AllocationPlan]
    let searchEvidence: RequestTradeoffProbeSearchEvidence

    static let none = RequestTradeoffProbeResult(
        plans: [],
        searchEvidence: RequestTradeoffProbeSearchEvidence(
            exploredBranches: 0,
            branchLimit: AllocationPolicyEngine.maximumRequestTradeoffProbeBranches,
            limitReached: false
        )
    )
}

/// Deterministic Phase 6E amount allocator.
///
/// This engine selects no Date or DateInterval, creates no ScheduleCandidate,
/// ranks no proposal, and owns no persistence or clock. Phase 6F remains the
/// authority for concrete placement and simulation.
struct AllocationPolicyEngine: AllocationPolicyEvaluating, Sendable {
    /// V1 explores one commitment-first extreme per same-tier contender plus a
    /// balanced round-robin alternative. Cross-tier frontiers are kept to a
    /// deterministic technical ceiling; ordering never denotes a winner.
    static let maximumPlanBranches = 128
    static let maximumRequestTradeoffProbeBranches = 64

    private let pareto = AllocationParetoFrontier()

    func allocate(context: PlanningContext) throws -> AllocationPolicyOutcome {
        let input = try ValidatedInput(context: context)
        let missingRoutineIDs = Array(Set(input.items.values.compactMap { item -> UUID? in
            guard input.estimates[item.id] == nil,
                  case .routineOccurrence(let routineID, _, _) = item.source else {
                return nil
            }
            return routineID
        })).sorted { $0.uuidString < $1.uuidString }
        if !missingRoutineIDs.isEmpty {
            return .resolutionRequired([
                resolution(
                    kind: .provideRoutineDuration,
                    commitmentIDs: input.items.values.compactMap {
                        guard case .routineOccurrence(let routineID, _, _) = $0.source,
                              missingRoutineIDs.contains(routineID) else { return nil }
                        return $0.commitmentID
                    },
                    workItemIDs: input.items.values.compactMap {
                        guard case .routineOccurrence(let routineID, _, _) = $0.source,
                              missingRoutineIDs.contains(routineID) else { return nil }
                        return $0.id
                    },
                    routineIDs: missingRoutineIDs
                ),
            ])
        }
        // Only required work without demand stops the plan (Phase 6E). Other such work gets no
        // grant, and an unmet target it belongs to stays a `.missingDemand` deficit (2026-11-24).
        let requiredIDs = requiredWorkClosure(input: input)
        let missingRequired = requiredIDs.filter { input.estimates[$0] == nil }
        let requiredProfile = input.profile(.requiredOnly)
        let pressureMissing = requiredProfile.completeness.missingWorkItemIDs
        let missingEvidence = Array(Set(missingRequired).union(pressureMissing)).sorted()
        let unknownRequired = requiredProfile.completeness.unknownTargetCommitmentIDs

        if !missingEvidence.isEmpty || !unknownRequired.isEmpty {
            return .resolutionRequired([
                resolution(
                    kind: .provideMissingInformation,
                    commitmentIDs: unknownRequired + requiredIDs.compactMap {
                        input.items[$0]?.commitmentID
                    },
                    workItemIDs: missingEvidence
                ),
            ])
        }

        if requiredProfile.level == .infeasible {
            return .resolutionRequired(requiredResolutionOptions(
                input: input,
                requiredWorkItemIDs: requiredIDs
            ))
        }

        var initial = AllocationState(
            remainingCapacityMinutes: input.allocatableMinutes
        )
        try allocateRequired(requiredIDs, input: input, state: &initial)

        let states = try allocationStates(initial: initial, input: input)

        let branchLimitIDs = Array(Set(states.flatMap(
            \.branchLimitCommitmentIDs
        ))).sorted()
        if !branchLimitIDs.isEmpty {
            return .resolutionRequired([
                resolution(
                    kind: .chooseTradeoff,
                    commitmentIDs: branchLimitIDs,
                    workItemIDs: []
                ),
            ])
        }

        var plans: [AllocationPlan] = []
        for family in Set(states.map(\.family)).sorted() {
            let familyPlans = try states.filter { $0.family == family }.map {
                try makePlan(state: $0, input: input)
            }
            plans += try pareto.frontier(familyPlans)
        }
        plans = Array(Set(plans))
        if plans.count > 1 {
            plans = addAmbiguityTradeoffs(to: plans)
        }
        plans = try plans.sorted { try pareto.signature($0) < pareto.signature($1) }
        return .plans(plans)
    }

    /// Transient placement probes for a request whose amount frontier is fully
    /// grantable but whose shared execution geometry may still force a desired
    /// tradeoff. Required and intended-minimum grants are never removed.
    func requestTradeoffProbePlans(
        context: PlanningContext,
        plans: [AllocationPlan]
    ) throws -> RequestTradeoffProbeResult {
        guard let request = context.workItemRequest else { return .none }
        let targetID = WorkItemPlanningRequestContract.targetCommitmentID(request)
        let neutral = context.commitments.contains {
            $0.id == targetID
                && $0.intentSource == .workItemPlanningRequest
                && $0.policy.role == .unspecified
        }
        var probes = Set<AllocationPlan>()
        var exploredBranches = 0
        var limitReached = false
        let canonicalPlans = plans.sorted {
            PlacementIdentity.allocationPlanKey($0)
                < PlacementIdentity.allocationPlanKey($1)
        }
        probeSearch: for plan in canonicalPlans where !plan.deficits.contains(where: {
            $0.tier == .required || $0.tier == .intendedMinimum
        }) {
            guard let targetGrant = plan.grants.first(where: {
                $0.commitmentID == targetID
                    && $0.workItemID == WorkItemPlanningRequestContract.targetID(request)
                    && $0.amount == .duration(request.planningDuration)
            }) else { continue }
            let existingDesired = plan.grants.filter {
                $0.commitmentID != targetID && Self.isDesiredTier($0.tier)
            }
            let requestCanDisplace = existingDesired.filter {
                neutral || $0.tier <= targetGrant.tier
            }
            let existingCanDisplace = existingDesired.filter {
                neutral || $0.tier >= targetGrant.tier
            }
            let requestDropIDs = Array(Set(requestCanDisplace.map(\.commitmentID))).sorted()
            var requestBranches = requestDropIDs.map { [$0] }
            if requestDropIDs.count > 1 {
                requestBranches.append(requestDropIDs)
            }
            for ids in requestBranches {
                guard exploredBranches < Self.maximumRequestTradeoffProbeBranches else {
                    limitReached = true
                    break probeSearch
                }
                exploredBranches += 1
                probes.insert(try dropping(
                    ids,
                    from: plan,
                    ambiguity: neutral || requestCanDisplace.contains {
                        ids.contains($0.commitmentID) && $0.tier == targetGrant.tier
                    }
                ))
            }
            if !existingCanDisplace.isEmpty {
                guard exploredBranches < Self.maximumRequestTradeoffProbeBranches else {
                    limitReached = true
                    break probeSearch
                }
                exploredBranches += 1
                probes.insert(try dropping(
                    [targetID],
                    from: plan,
                    ambiguity: neutral || existingCanDisplace.contains {
                        $0.tier == targetGrant.tier
                    }
                ))
            }
        }
        return RequestTradeoffProbeResult(
            plans: probes.sorted {
                PlacementIdentity.allocationPlanKey($0)
                    < PlacementIdentity.allocationPlanKey($1)
            },
            searchEvidence: RequestTradeoffProbeSearchEvidence(
                exploredBranches: exploredBranches,
                branchLimit: Self.maximumRequestTradeoffProbeBranches,
                limitReached: limitReached
            )
        )
    }

    private func dropping(
        _ commitmentIDs: [CommitmentID],
        from plan: AllocationPlan,
        ambiguity: Bool
    ) throws -> AllocationPlan {
        let ids = Set(commitmentIDs)
        let removed = plan.grants.filter {
            ids.contains($0.commitmentID) && Self.isDesiredTier($0.tier)
        }
        var deficits = plan.deficits
        for grant in removed {
            if let index = deficits.firstIndex(where: {
                $0.commitmentID == grant.commitmentID && $0.tier == grant.tier
            }) {
                deficits[index] = AllocationDeficit(
                    commitmentID: grant.commitmentID,
                    tier: grant.tier,
                    amount: try deficits[index].amount.adding(grant.amount),
                    failure: .userDecisionRequired
                )
            } else {
                deficits.append(AllocationDeficit(
                    commitmentID: grant.commitmentID,
                    tier: grant.tier,
                    amount: grant.amount,
                    failure: .userDecisionRequired
                ))
            }
        }
        var tradeoffs = plan.tradeoffs
        let kind: AllocationTradeoffKind = ambiguity ? .sameTierAmbiguity : .capacity
        let affected = Array(Set(removed.map(\.commitmentID))).sorted()
        if !affected.isEmpty {
            tradeoffs.removeAll { $0.kind == kind }
            tradeoffs.append(AllocationTradeoff(
                kind: kind,
                commitmentIDs: affected,
                reasons: [.preservesHigherTier]
            ))
        }
        return AllocationPlan(
            grants: plan.grants.filter {
                !ids.contains($0.commitmentID) || !Self.isDesiredTier($0.tier)
            }
                .sorted(by: AllocationParetoFrontier.grantOrder),
            deficits: deficits.sorted(by: AllocationParetoFrontier.deficitOrder),
            tradeoffs: tradeoffs.sorted(by: AllocationParetoFrontier.tradeoffOrder)
        )
    }

    private static func isDesiredTier(_ tier: AllocationTier) -> Bool {
        tier == .focusDesired
            || tier == .maintainDesired
            || tier == .requestedDesired
            || tier == .optional
    }

    private func allocationStates(
        initial: AllocationState,
        input: ValidatedInput
    ) throws -> [AllocationState] {
        if input.hasNeutralRequest {
            var base = [initial]
            if tierAllowed(.intendedMinimum, input: input) {
                base = try allocateTier(.intendedMinimum, states: base, input: input)
            }
            var requestFirst = base.map { state in
                var value = state
                value.family = .requestFirst
                return value
            }
            var existingFirst = base.map { state in
                var value = state
                value.family = .existingDesiredFirst
                return value
            }
            for tier in [
                AllocationTier.requestedDesired,
                .focusDesired,
                .maintainDesired,
                .optional,
            ] where tierAllowed(tier, input: input) {
                requestFirst = try allocateTier(
                    tier,
                    states: requestFirst,
                    input: input
                )
            }
            for tier in [
                AllocationTier.focusDesired,
                .maintainDesired,
                .optional,
                .requestedDesired,
            ] where tierAllowed(tier, input: input) {
                existingFirst = try allocateTier(
                    tier,
                    states: existingFirst,
                    input: input
                )
            }
            return requestFirst + existingFirst
        }

        var states = [initial]
        for tier in Self.discretionaryTierOrder where tierAllowed(tier, input: input) {
            states = try allocateTier(tier, states: states, input: input)
        }
        return states
    }

    private func allocateRequired(
        _ ids: [WorkItemID],
        input: ValidatedInput,
        state: inout AllocationState
    ) throws {
        for id in ids {
            guard let item = input.items[id] else {
                throw PlanningError.missingWorkItem(id)
            }
            guard let estimate = input.estimates[id] else {
                throw PlanningError.demandEstimateMissing(id)
            }
            let minutes = estimate.planningDuration.minutes
            guard minutes <= state.remainingCapacityMinutes else {
                throw PlanningError.inconsistentSnapshot(
                    "requiredPressureCapacityMismatch"
                )
            }
            guard minutes > 0 else { continue }
            let commitment = input.commitments[item.commitmentID]!
            let amount = try requiredAmount(
                item: item,
                commitment: commitment,
                estimate: estimate
            )
            try state.addGrant(
                item: item,
                tier: .required,
                amount: amount,
                capacityMinutes: minutes,
                consumesWholeItem: true,
                reasons: [.protectsRequiredCommitment, .reducesTemporalPressure]
            )
        }
    }

    private func requiredAmount(
        item: PlanningWorkItem,
        commitment: ResolvedCommitment,
        estimate: DemandEstimate
    ) throws -> TargetAmount {
        if commitment.policy.allocationTarget.desired?.kind == .occurrences {
            return try .occurrences(1)
        }
        return .duration(estimate.planningDuration)
    }

    private func allocateTier(
        _ tier: AllocationTier,
        states: [AllocationState],
        input: ValidatedInput
    ) throws -> [AllocationState] {
        var generated: [AllocationState] = []
        var contestedIDs = Set<CommitmentID>()
        for state in states {
            guard !state.lowerTiersBlocked else {
                generated.append(state)
                continue
            }
            let obligations = try obligations(for: tier, state: state, input: input)
            guard !obligations.isEmpty else {
                generated.append(state)
                continue
            }

            let canonical = obligations.sorted { $0.commitmentID < $1.commitmentID }
            let contenders = contenders(canonical, input: input)
            if contenders.count > 1 {
                contestedIDs.formUnion(canonical.map(\.commitmentID))
            }
            for pivot in contenders.indices {
                var branch = state
                for index in [pivot] + contenders.indices.filter({ $0 != pivot }) {
                    try allocateMaximum(contenders[index], input: input, state: &branch)
                }
                branch.lowerTiersBlocked = try holdsLowerTiers(tier, state: branch, input: input)
                generated.append(branch)
            }

            var balanced = state
            var madeProgress = true
            while madeProgress && balanced.remainingCapacityMinutes >= 0 {
                madeProgress = false
                // A round gives every obligation one quantum, the tier's routines one occurrence each.
                for contender in contenders {
                    for _ in contender.obligations {
                        if try allocateQuantum(
                            contender,
                            input: input,
                            state: &balanced
                        ) {
                            madeProgress = true
                        }
                    }
                }
            }
            balanced.lowerTiersBlocked = try holdsLowerTiers(tier, state: balanced, input: input)
            generated.append(balanced)
        }

        let unique = try deduplicatedStates(generated)
        let frontierPlans = try pareto.frontier(unique.map {
            AllocationPlan(grants: $0.grants, deficits: [], tradeoffs: [])
        })
        let signatures = Set(try frontierPlans.map(pareto.signature))
        let frontierStates = try unique.filter {
            signatures.contains(try pareto.signature(AllocationPlan(
                grants: $0.grants,
                deficits: [],
                tradeoffs: []
            )))
        }.sorted { lhs, rhs in
            try stateSignature(lhs) < stateSignature(rhs)
        }
        guard frontierStates.count > Self.maximumPlanBranches else {
            return frontierStates
        }
        return Array(frontierStates.prefix(Self.maximumPlanBranches)).map { value in
            var state = value
            state.branchLimitCommitmentIDs.formUnion(contestedIDs)
            return state
        }
    }

    /// A tier's contenders in commitment order. Its routines that count occurrences are one
    /// contender, at the place of the first of them: they share the tier evenly, so no branch
    /// offers one routine against another (박건, 2026-11-25).
    private func contenders(
        _ canonical: [AllocationObligation],
        input: ValidatedInput
    ) -> [AllocationContender] {
        let routines = canonical.filter {
            guard case .routine = input.commitments[$0.commitmentID]?.source else { return false }
            return $0.target.kind == .occurrences
        }
        let routineIDs = Set(routines.map(\.commitmentID))
        return canonical.compactMap { obligation in
            guard routineIDs.contains(obligation.commitmentID) else { return .one(obligation) }
            return obligation.commitmentID == routines.first?.commitmentID
                ? .routinesInTurn(routines) : nil
        }
    }

    private func allocateMaximum(
        _ contender: AllocationContender,
        input: ValidatedInput,
        state: inout AllocationState
    ) throws {
        switch contender {
        case .one(let obligation):
            try allocateMaximum(obligation, input: input, state: &state)
        case .routinesInTurn(let routines):
            while try allocateInTurn(routines, input: input, state: &state) {}
        }
    }

    private func allocateQuantum(
        _ contender: AllocationContender,
        input: ValidatedInput,
        state: inout AllocationState
    ) throws -> Bool {
        switch contender {
        case .one(let obligation):
            try allocateQuantum(obligation, input: input, state: &state)
        case .routinesInTurn(let routines):
            try allocateInTurn(routines, input: input, state: &state)
        }
    }

    /// Gives one occurrence to the routine with the fewest this week, done, placed, or granted, the
    /// earlier in the list on a tie, among those that want one and have room for it. So every
    /// routine gets its first before any gets its second, and an odd one left goes by list order.
    private func allocateInTurn(
        _ routines: [AllocationObligation],
        input: ValidatedInput,
        state: inout AllocationState
    ) throws -> Bool {
        let turn = routines.map { obligation in
            (key: [
                weekOccurrences(obligation.commitmentID, input: input, state: state),
                input.listOrder(of: obligation.commitmentID),
            ], obligation: obligation)
        }.sorted { lhs, rhs in
            lhs.key != rhs.key
                ? lhs.key.lexicographicallyPrecedes(rhs.key)
                : lhs.obligation.commitmentID < rhs.obligation.commitmentID
        }
        for entry in turn {
            if try allocateQuantum(entry.obligation, input: input, state: &state) {
                return true
            }
        }
        return false
    }

    private func weekOccurrences(
        _ commitmentID: CommitmentID,
        input: ValidatedInput,
        state: AllocationState
    ) -> Int {
        var count = 0
        if case .occurrences(let covered)? = input.commitments[commitmentID]?.coverage.projected {
            count = covered.value
        }
        for grant in state.grants where grant.commitmentID == commitmentID {
            if case .occurrences(let granted) = grant.amount { count += granted.value }
        }
        return count
    }

    private func allocateMaximum(
        _ obligation: AllocationObligation,
        input: ValidatedInput,
        state: inout AllocationState
    ) throws {
        while state.remainingCapacityMinutes >= 0,
              try remaining(obligation, state: state).isPositive {
            let progressed = try allocateOne(
                obligation,
                mode: .maximum,
                input: input,
                state: &state
            )
            if !progressed { break }
        }
    }

    private func allocateQuantum(
        _ obligation: AllocationObligation,
        input: ValidatedInput,
        state: inout AllocationState
    ) throws -> Bool {
        guard try remaining(obligation, state: state).isPositive else { return false }
        return try allocateOne(
            obligation,
            mode: .quantum,
            input: input,
            state: &state
        )
    }

    private func allocateOne(
        _ obligation: AllocationObligation,
        mode: AllocationMode,
        input: ValidatedInput,
        state: inout AllocationState
    ) throws -> Bool {
        let remainingTarget = try remaining(obligation, state: state)
        for item in obligation.items {
            guard let estimate = input.estimates[item.id] else { continue }
            let totalMinutes = estimate.planningDuration.minutes
            let used = state.fullyConsumedItemIDs.contains(item.id)
                ? totalMinutes
                : state.consumedMinutes[item.id, default: 0]
            let availableMinutes = max(0, totalMinutes - used)

            switch remainingTarget {
            case .occurrences(let count):
                guard count.value > 0,
                      used == 0,
                      totalMinutes <= state.remainingCapacityMinutes else {
                    continue
                }
                try state.addGrant(
                    item: item,
                    tier: obligation.tier,
                    amount: try .occurrences(1),
                    capacityMinutes: totalMinutes,
                    consumesWholeItem: true,
                    reasons: reasons(for: obligation.tier)
                )
                return true

            case .duration(let duration):
                guard duration.minutes > 0,
                      availableMinutes > 0,
                      state.remainingCapacityMinutes > 0 else {
                    continue
                }
                let selected: Int
                switch item.divisibility {
                case .atomic, .pieces:
                    guard used == 0,
                          totalMinutes <= duration.minutes,
                          totalMinutes <= state.remainingCapacityMinutes else {
                        continue
                    }
                    selected = totalMinutes

                case .divisible(let minimumChunk):
                    let maximum = min(
                        availableMinutes,
                        duration.minutes,
                        state.remainingCapacityMinutes
                    )
                    let alreadyGranted = state.hasGrant(
                        itemID: item.id,
                        tier: obligation.tier
                    )
                    switch mode {
                    case .maximum:
                        selected = maximum
                    case .quantum:
                        selected = min(max(minimumChunk.minutes, 1), maximum)
                    }
                    guard selected > 0,
                          selected >= minimumChunk.minutes || alreadyGranted else {
                        continue
                    }
                }
                try state.addGrant(
                    item: item,
                    tier: obligation.tier,
                    amount: .duration(try PlanningDuration(minutes: selected)),
                    capacityMinutes: selected,
                    consumesWholeItem: item.divisibility.grantsWhole
                        || used + selected == totalMinutes,
                    reasons: reasons(for: obligation.tier)
                )
                return true
            }
        }
        return false
    }

    private func obligations(
        for tier: AllocationTier,
        state: AllocationState,
        input: ValidatedInput
    ) throws -> [AllocationObligation] {
        var values: [AllocationObligation] = []
        for commitment in input.commitments.values.sorted(by: { $0.id < $1.id }) {
            guard let target = targetDeficit(
                tier: tier,
                commitment: commitment,
                alignment: input.alignments[commitment.id]!,
                input: input
            ) else { continue }
            let granted = try state.grantedAmount(
                commitmentID: commitment.id,
                kind: target.kind,
                upTo: tier
            )
            let residual = try target.deficit(after: granted)
            guard residual.isPositive else { continue }
            values.append(AllocationObligation(
                commitmentID: commitment.id,
                tier: tier,
                target: residual,
                items: input.workByCommitment[commitment.id, default: []]
            ))
        }
        return values
    }

    private func remaining(
        _ obligation: AllocationObligation,
        state: AllocationState
    ) throws -> TargetAmount {
        let allocated = try state.grantedAmount(
            commitmentID: obligation.commitmentID,
            kind: obligation.target.kind,
            exactly: obligation.tier
        )
        return try obligation.target.deficit(after: allocated)
    }

    /// A tier has first claim on capacity, and the tiers below get what it could not use, even
    /// when its target stays unmet (2026-11-24). A target of unknown size still holds them back,
    /// since what this tier could use is then not known. A neutral 시간 잡기 keeps the earlier
    /// rule: its existing-first family is the plan where the request yields to every unmet
    /// target, and its choice between the two families is measured against that plan.
    private func holdsLowerTiers(
        _ tier: AllocationTier,
        state: AllocationState,
        input: ValidatedInput
    ) throws -> Bool {
        if input.hasNeutralRequest,
           try !obligations(for: tier, state: state, input: input).isEmpty {
            return true
        }
        return !unknownCommitments(tier: tier, input: input).isEmpty
    }

    private func makePlan(
        state: AllocationState,
        input: ValidatedInput
    ) throws -> AllocationPlan {
        var deficits: [AllocationDeficit] = []
        var tradeoffIDs: [AllocationTradeoffKind: Set<CommitmentID>] = [:]

        for tier in Self.discretionaryTierOrder {
            let incomplete = incompleteCommitmentIDs(tier: tier, input: input)
            for id in unknownCommitments(tier: tier, input: input) {
                tradeoffIDs[.incompleteEvidence, default: []].insert(id)
            }
            for commitment in input.commitments.values.sorted(by: { $0.id < $1.id }) {
                guard let target = targetDeficit(
                    tier: tier,
                    commitment: commitment,
                    alignment: input.alignments[commitment.id]!,
                    input: input
                ) else { continue }
                let granted = try state.grantedAmount(
                    commitmentID: commitment.id,
                    kind: target.kind,
                    upTo: tier
                )
                let residual = try target.deficit(after: granted)
                guard residual.isPositive else { continue }

                let missing = input.workByCommitment[commitment.id, default: []]
                    .map(\.id)
                    .filter { input.estimates[$0] == nil }
                    .sorted()
                let failure: PlacementFailure
                if !sustainabilityAllows(tier, input: input) {
                    failure = .sustainabilityConflict
                    tradeoffIDs[.sustainability, default: []].insert(commitment.id)
                } else if incomplete.contains(commitment.id) {
                    failure = .incompleteEvidence
                    tradeoffIDs[.incompleteEvidence, default: []].insert(commitment.id)
                } else if !missing.isEmpty {
                    failure = .missingDemand(missing)
                    tradeoffIDs[.missingDemand, default: []].insert(commitment.id)
                } else {
                    failure = .allocationCapacityExhausted
                    tradeoffIDs[.capacity, default: []].insert(commitment.id)
                    if tier == .intendedMinimum {
                        tradeoffIDs[.minimumConflict, default: []].insert(commitment.id)
                    }
                }
                deficits.append(AllocationDeficit(
                    commitmentID: commitment.id,
                    tier: tier,
                    amount: residual,
                    failure: failure
                ))
            }
        }

        for scope in [PressureScope.requiredOnly, .committedMinimums, .desiredPlan]
        where input.profile(scope).level == .atRisk {
            let ids = state.grants.map(\.commitmentID)
            tradeoffIDs[.temporalRisk, default: []].formUnion(ids)
        }

        let tradeoffs = tradeoffIDs.keys.sorted(by: {
            $0.rawValue < $1.rawValue
        }).map { kind in
            AllocationTradeoff(
                kind: kind,
                commitmentIDs: Array(tradeoffIDs[kind, default: []]).sorted(),
                reasons: tradeoffReasons(kind)
            )
        }
        return AllocationPlan(
            grants: state.grants.sorted(by: AllocationParetoFrontier.grantOrder),
            deficits: deficits.sorted(by: AllocationParetoFrontier.deficitOrder),
            tradeoffs: tradeoffs
        )
    }

    private func targetDeficit(
        tier: AllocationTier,
        commitment: ResolvedCommitment,
        alignment: CommitmentAlignment,
        input: ValidatedInput
    ) -> TargetAmount? {
        let target: TargetAmount?
        switch tier {
        case .required:
            target = nil
        case .intendedMinimum:
            target = commitment.policy.strength == .intended
                ? alignment.minimumDeficit : nil
        case .focusDesired:
            target = commitment.policy.strength == .intended
                && commitment.policy.role == .focus
                ? alignment.desiredDeficit : nil
        case .maintainDesired:
            target = commitment.policy.strength == .intended
                && commitment.policy.role == .maintain
                ? alignment.desiredDeficit : nil
        case .requestedDesired:
            target = commitment.intentSource == .workItemPlanningRequest
                && commitment.policy.role == .unspecified
                ? alignment.desiredDeficit : nil
        case .optional:
            target = commitment.policy.strength == .optional
                ? alignment.desiredDeficit : nil
        }
        guard tier == .intendedMinimum,
              commitment.intentSource == .workItemPlanningRequest,
              case .duration(let minimum)? = target else {
            return target
        }
        let hasLargerAtomicRequest = input.workByCommitment[
            commitment.id,
            default: []
        ].contains { item in
            guard item.divisibility == .atomic,
                  let estimate = input.estimates[item.id] else { return false }
            return estimate.planningDuration.minutes > minimum.minutes
        }
        return hasLargerAtomicRequest ? nil : target
    }

    private func unknownCommitments(
        tier: AllocationTier,
        input: ValidatedInput
    ) -> [CommitmentID] {
        input.commitments.values.compactMap { commitment in
            let alignment = input.alignments[commitment.id]!
            let eligibleTarget: TargetAmount?
            switch tier {
            case .required:
                eligibleTarget = nil
            case .intendedMinimum:
                eligibleTarget = commitment.policy.strength == .intended
                    ? commitment.policy.allocationTarget.minimum : nil
                if eligibleTarget != nil, alignment.minimumDeficit == nil {
                    return commitment.id
                }
            case .focusDesired:
                eligibleTarget = commitment.policy.strength == .intended
                    && commitment.policy.role == .focus
                    ? commitment.policy.allocationTarget.desired : nil
                if eligibleTarget != nil, alignment.desiredDeficit == nil {
                    return commitment.id
                }
            case .maintainDesired:
                eligibleTarget = commitment.policy.strength == .intended
                    && commitment.policy.role == .maintain
                    ? commitment.policy.allocationTarget.desired : nil
                if eligibleTarget != nil, alignment.desiredDeficit == nil {
                    return commitment.id
                }
            case .requestedDesired:
                eligibleTarget = commitment.intentSource == .workItemPlanningRequest
                    && commitment.policy.role == .unspecified
                    ? commitment.policy.allocationTarget.desired : nil
                if eligibleTarget != nil, alignment.desiredDeficit == nil {
                    return commitment.id
                }
            case .optional:
                eligibleTarget = commitment.policy.strength == .optional
                    ? commitment.policy.allocationTarget.desired : nil
                if eligibleTarget != nil, alignment.desiredDeficit == nil {
                    return commitment.id
                }
            }
            return nil
        }.sorted()
    }

    private func incompleteCommitmentIDs(
        tier: AllocationTier,
        input: ValidatedInput
    ) -> Set<CommitmentID> {
        let scope: PressureScope
        switch tier {
        case .required:
            scope = .requiredOnly
        case .intendedMinimum:
            scope = .committedMinimums
        case .focusDesired, .maintainDesired, .requestedDesired, .optional:
            scope = .desiredPlan
        }
        return Set(input.profile(scope).completeness.unknownTargetCommitmentIDs)
    }

    private func tierAllowed(
        _ tier: AllocationTier,
        input: ValidatedInput
    ) -> Bool {
        sustainabilityAllows(tier, input: input)
    }

    private func sustainabilityAllows(
        _ tier: AllocationTier,
        input: ValidatedInput
    ) -> Bool {
        switch tier {
        case .required:
            return true
        case .intendedMinimum:
            return input.sustainability != .recoveryNeeded
        // 여유가 되면 gets the time left as 집중 and 유지 do: the app records no sustainability, so
        // it is always unknown, and only a running recovery block or strain holds it back (step 1, Q5).
        case .focusDesired, .maintainDesired, .requestedDesired, .optional:
            return input.sustainability == .stable || input.sustainability == .unknown
        }
    }

    private func reasons(for tier: AllocationTier) -> [PlanningReason] {
        switch tier {
        case .required:
            [.protectsRequiredCommitment, .reducesTemporalPressure]
        case .intendedMinimum:
            [.restoresMinimum, .preservesHigherTier]
        case .focusDesired:
            [.advancesFocusDesired]
        case .maintainDesired:
            [.advancesMaintainDesired]
        case .requestedDesired:
            []
        case .optional:
            [.usesRemainingOptionalCapacity]
        }
    }

    private func tradeoffReasons(_ kind: AllocationTradeoffKind) -> [PlanningReason] {
        switch kind {
        case .sustainability:
            [.respectsSustainabilityGuard, .protectsRecovery]
        case .protectedTime:
            [.preservesProtectedTime]
        case .minimumConflict, .capacity, .sameTierAmbiguity:
            [.preservesHigherTier]
        case .temporalRisk:
            [.reducesTemporalPressure]
        case .missingDemand, .incompleteEvidence, .scheduleDisruption:
            []
        }
    }

    private func requiredWorkClosure(input: ValidatedInput) -> [WorkItemID] {
        let roots = input.items.values.filter {
            input.commitments[$0.commitmentID]?.policy.strength == .required
        }.map(\.id)
        var selected = Set(roots)
        var pending = roots.sorted()
        while let id = pending.first {
            pending.removeFirst()
            guard let item = input.items[id] else { continue }
            for dependency in item.dependencies.sorted()
            where selected.insert(dependency).inserted {
                pending.append(dependency)
                pending.sort()
            }
        }
        return selected.sorted()
    }

    private func requiredResolutionOptions(
        input: ValidatedInput,
        requiredWorkItemIDs: [WorkItemID]
    ) -> [ResolutionOption] {
        let commitmentIDs = requiredWorkItemIDs.compactMap {
            input.items[$0]?.commitmentID
        }
        var options: [ResolutionOption] = []
        if input.protectedMinutes > 0 {
            options.append(resolution(
                kind: .allowProtectedTime,
                commitmentIDs: commitmentIDs,
                workItemIDs: requiredWorkItemIDs
            ))
        }
        if input.hasUserAdjustableCapacityBlock {
            options.append(resolution(
                kind: .moveUserAdjustableConstraint,
                commitmentIDs: commitmentIDs,
                workItemIDs: requiredWorkItemIDs
            ))
        }
        if requiredWorkItemIDs.contains(where: {
            guard let item = input.items[$0] else { return false }
            switch item.executionConstraint {
            case .mustFinishBy, .mustFinishOnLocalDate:
                return true
            case .unconstrained, .validWindow, .validWindows:
                return false
            }
        }) {
            options.append(resolution(
                kind: .changeDeadline,
                commitmentIDs: commitmentIDs,
                workItemIDs: requiredWorkItemIDs
            ))
        }
        options.append(resolution(
            kind: .changeScope,
            commitmentIDs: commitmentIDs,
            workItemIDs: requiredWorkItemIDs
        ))
        return options.sorted { lhs, rhs in
            if lhs.kind != rhs.kind { return lhs.kind.rawValue < rhs.kind.rawValue }
            return lhs.id < rhs.id
        }
    }

    private func resolution(
        kind: ResolutionOptionKind,
        commitmentIDs: [CommitmentID],
        workItemIDs: [WorkItemID],
        routineIDs: [UUID] = []
    ) -> ResolutionOption {
        let commitments = Array(Set(commitmentIDs)).sorted()
        let work = Array(Set(workItemIDs)).sorted()
        let id = [
            "phase6e",
            kind.rawValue,
            commitments.map(\.rawValue).joined(separator: ","),
            work.map(\.rawValue).joined(separator: ","),
            routineIDs.map(\.uuidString).sorted().joined(separator: ","),
        ].joined(separator: ":")
        return ResolutionOption(
            id: id,
            kind: kind,
            commitmentIDs: commitments,
            workItemIDs: work,
            routineIDs: routineIDs
        )
    }

    private func addAmbiguityTradeoffs(
        to plans: [AllocationPlan]
    ) -> [AllocationPlan] {
        let differing = differingCommitmentIDs(plans)
        guard !differing.isEmpty else { return plans }
        return plans.map { plan in
            var tradeoffs = plan.tradeoffs.filter { $0.kind != .sameTierAmbiguity }
            tradeoffs.append(AllocationTradeoff(
                kind: .sameTierAmbiguity,
                commitmentIDs: differing,
                reasons: [.preservesHigherTier]
            ))
            tradeoffs.sort(by: AllocationParetoFrontier.tradeoffOrder)
            return AllocationPlan(
                grants: plan.grants,
                deficits: plan.deficits,
                tradeoffs: tradeoffs
            )
        }
    }

    private func differingCommitmentIDs(_ plans: [AllocationPlan]) -> [CommitmentID] {
        let ids = Set(plans.flatMap { $0.grants.map(\.commitmentID) }).sorted()
        return ids.filter { id in
            let signatures = Set(plans.map { plan in
                plan.grants.filter { $0.commitmentID == id }.map { grant in
                    "\(grant.tier.rawValue):\(grant.workItemID.rawValue):\(grant.amount.signature)"
                }.sorted().joined(separator: "|")
            })
            return signatures.count > 1
        }
    }

    private func deduplicatedStates(
        _ states: [AllocationState]
    ) throws -> [AllocationState] {
        var values: [String: AllocationState] = [:]
        for state in states {
            values[try stateSignature(state)] = state
        }
        return values.keys.sorted().compactMap { values[$0] }
    }

    private func stateSignature(_ state: AllocationState) throws -> String {
        let plan = AllocationPlan(grants: state.grants, deficits: [], tradeoffs: [])
        return "\(state.family.rawValue)#\(try pareto.signature(plan))#\(state.remainingCapacityMinutes)#\(state.lowerTiersBlocked)"
    }

    private static let discretionaryTierOrder: [AllocationTier] = [
        .intendedMinimum,
        .focusDesired,
        .maintainDesired,
        .requestedDesired,
        .optional,
    ]
}

private enum AllocationMode {
    case maximum
    case quantum
}

private struct AllocationObligation {
    let commitmentID: CommitmentID
    let tier: AllocationTier
    let target: TargetAmount
    let items: [PlanningWorkItem]
}

private enum AllocationContender {
    case one(AllocationObligation)
    /// The tier's routines, which take their occurrences in turn.
    case routinesInTurn([AllocationObligation])

    var obligations: [AllocationObligation] {
        switch self {
        case .one(let obligation): [obligation]
        case .routinesInTurn(let routines): routines
        }
    }
}

private struct AllocationState {
    var family: AllocationFamily = .standard
    var remainingCapacityMinutes: Int
    var consumedMinutes: [WorkItemID: Int] = [:]
    var fullyConsumedItemIDs: Set<WorkItemID> = []
    var grants: [AllocationGrant] = []
    var lowerTiersBlocked = false
    var branchLimitCommitmentIDs: Set<CommitmentID> = []

    mutating func addGrant(
        item: PlanningWorkItem,
        tier: AllocationTier,
        amount: TargetAmount,
        capacityMinutes: Int,
        consumesWholeItem: Bool,
        reasons: [PlanningReason]
    ) throws {
        guard capacityMinutes >= 0,
              capacityMinutes <= remainingCapacityMinutes else {
            throw PlanningError.internalInvariantViolation(
                "allocationCapacityUnderflow"
            )
        }
        let (consumed, overflow) = consumedMinutes[item.id, default: 0]
            .addingReportingOverflow(capacityMinutes)
        guard !overflow else { throw PlanningError.quantityOverflow }
        consumedMinutes[item.id] = consumed
        if consumesWholeItem {
            fullyConsumedItemIDs.insert(item.id)
        }
        remainingCapacityMinutes -= capacityMinutes

        if let index = grants.firstIndex(where: {
            $0.workItemID == item.id && $0.tier == tier
        }) {
            let existing = grants[index]
            grants[index] = AllocationGrant(
                commitmentID: existing.commitmentID,
                workItemID: existing.workItemID,
                tier: existing.tier,
                amount: try existing.amount.adding(amount),
                scheduleCandidate: nil,
                reasons: Array(Set(existing.reasons + reasons)).sorted {
                    $0.rawValue < $1.rawValue
                }
            )
        } else {
            grants.append(AllocationGrant(
                commitmentID: item.commitmentID,
                workItemID: item.id,
                tier: tier,
                amount: amount,
                scheduleCandidate: nil,
                reasons: Array(Set(reasons)).sorted { $0.rawValue < $1.rawValue }
            ))
        }
    }

    func hasGrant(itemID: WorkItemID, tier: AllocationTier) -> Bool {
        grants.contains { $0.workItemID == itemID && $0.tier == tier }
    }

    func grantedAmount(
        commitmentID: CommitmentID,
        kind: TargetAmountKind,
        upTo tier: AllocationTier
    ) throws -> TargetAmount {
        let allowed: Set<AllocationTier> = switch tier {
        case .required: [.required]
        case .intendedMinimum: [.required, .intendedMinimum]
        case .focusDesired: [.required, .intendedMinimum, .focusDesired]
        case .maintainDesired: [.required, .intendedMinimum, .maintainDesired]
        case .requestedDesired: [.required, .intendedMinimum, .requestedDesired]
        case .optional: [.required, .intendedMinimum, .optional]
        }
        return try amount(
            commitmentID: commitmentID,
            kind: kind,
            tiers: allowed
        )
    }

    func grantedAmount(
        commitmentID: CommitmentID,
        kind: TargetAmountKind,
        exactly tier: AllocationTier
    ) throws -> TargetAmount {
        try amount(commitmentID: commitmentID, kind: kind, tiers: [tier])
    }

    private func amount(
        commitmentID: CommitmentID,
        kind: TargetAmountKind,
        tiers: Set<AllocationTier>
    ) throws -> TargetAmount {
        var result = TargetAmount.zero(kind: kind)
        for grant in grants where grant.commitmentID == commitmentID
            && tiers.contains(grant.tier)
            && grant.amount.kind == kind {
            result = try result.adding(grant.amount)
        }
        return result
    }
}

private enum AllocationFamily: String, Comparable, Hashable {
    case standard
    case requestFirst
    case existingDesiredFirst

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

private struct ValidatedInput {
    let context: PlanningContext
    let commitments: [CommitmentID: ResolvedCommitment]
    let items: [WorkItemID: PlanningWorkItem]
    let workByCommitment: [CommitmentID: [PlanningWorkItem]]
    let estimates: [WorkItemID: DemandEstimate]
    let alignments: [CommitmentID: CommitmentAlignment]
    let profiles: [PressureScope: PressureProfile]
    let allocatableMinutes: Int
    let protectedMinutes: Int
    let hasUserAdjustableCapacityBlock: Bool
    let sustainability: SustainabilityLevel
    let hasNeutralRequest: Bool

    init(context: PlanningContext) throws {
        self.context = context
        hasNeutralRequest = context.workItemRequest != nil
            && context.commitments.contains {
                $0.intentSource == .workItemPlanningRequest
                    && $0.policy.role == .unspecified
            }
        guard context.horizon.start == context.resources.horizon.start,
              context.horizon.end == context.resources.horizon.end else {
            throw PlanningError.inconsistentSnapshot("resourceHorizonMismatch")
        }

        commitments = try Self.unique(
            context.commitments,
            key: \.id,
            duplicate: "duplicateCommitmentID"
        )
        items = Dictionary(uniqueKeysWithValues: context.workGraph.items.map {
            ($0.id, $0)
        })
        for item in context.workGraph.items where commitments[item.commitmentID] == nil {
            throw PlanningError.missingCommitmentSource(item.commitmentID)
        }
        // A commitment's work is taken earliest deadline first, then in list order (step 1).
        workByCommitment = Dictionary(grouping: context.workGraph.items) {
            $0.commitmentID
        }.mapValues { $0.sorted(by: PlanningWorkItem.planningOrder) }

        estimates = try Self.unique(
            context.demandEstimates,
            key: \.workItemID,
            duplicate: "duplicateDemandEstimate"
        )
        for id in estimates.keys where items[id] == nil {
            throw PlanningError.missingWorkItem(id)
        }

        alignments = try Self.unique(
            context.timeState.allocationAlignment.commitments,
            key: \.commitmentID,
            duplicate: "duplicateCommitmentAlignment"
        )
        guard Set(alignments.keys) == Set(commitments.keys) else {
            throw PlanningError.inconsistentSnapshot("alignmentCommitmentMismatch")
        }

        profiles = try Self.unique(
            context.timeState.temporalPressure.profiles,
            key: \.scope,
            duplicate: "duplicatePressureScope"
        )
        guard Set(profiles.keys) == Set([
            PressureScope.requiredOnly,
            .committedMinimums,
            .desiredPlan,
        ]) else {
            throw PlanningError.inconsistentSnapshot("missingPressureScope")
        }

        let orderedWindows = context.resources.windows.sorted {
            if $0.interval.start != $1.interval.start {
                return $0.interval.start < $1.interval.start
            }
            return $0.interval.end < $1.interval.end
        }
        for pair in zip(orderedWindows, orderedWindows.dropFirst())
        where pair.0.interval.end > pair.1.interval.start {
            throw PlanningError.inconsistentSnapshot("overlappingResourceWindows")
        }
        allocatableMinutes = try Self.sumMinutes(
            orderedWindows.filter { $0.kind == .allocatable }
                .map(\.interval.durationMinutes)
        )
        protectedMinutes = try Self.sumMinutes(
            orderedWindows.filter { $0.kind == .protected }
                .map(\.interval.durationMinutes)
        )
        hasUserAdjustableCapacityBlock = context.resources.existingBlocks.contains {
            guard $0.occupiesCapacity else { return false }
            if case .userAdjustable = $0.policy { return true }
            return false
        }
        sustainability = context.timeState.sustainabilityState.level
    }

    func profile(_ scope: PressureScope) -> PressureProfile {
        profiles[scope]!
    }

    /// A routine commitment's place in the user's list of routines.
    func listOrder(of commitmentID: CommitmentID) -> Int {
        guard case .routine(let routineID)? = commitments[commitmentID]?.source else { return 0 }
        return context.resources.routineLocalDays.listOrder[routineID] ?? 0
    }

    private static func unique<Value, Key: Hashable>(
        _ values: [Value],
        key: KeyPath<Value, Key>,
        duplicate: String
    ) throws -> [Key: Value] {
        var result: [Key: Value] = [:]
        for value in values {
            guard result.updateValue(value, forKey: value[keyPath: key]) == nil else {
                throw PlanningError.inconsistentSnapshot(duplicate)
            }
        }
        return result
    }

    private static func sumMinutes(_ values: [Int]) throws -> Int {
        try values.reduce(0) { total, value in
            let (next, overflow) = total.addingReportingOverflow(value)
            guard !overflow else { throw PlanningError.quantityOverflow }
            return next
        }
    }
}

private extension PressureCompleteness {
    var missingWorkItemIDs: [WorkItemID] {
        switch self {
        case .complete: []
        case .incomplete(let ids, _): ids
        }
    }

    var unknownTargetCommitmentIDs: [CommitmentID] {
        switch self {
        case .complete: []
        case .incomplete(_, let ids): ids
        }
    }
}

private extension TargetAmount {
    var isPositive: Bool {
        switch self {
        case .duration(let duration): duration.minutes > 0
        case .occurrences(let count): count.value > 0
        }
    }

    var signature: String {
        switch self {
        case .duration(let duration): "duration:\(duration.minutes)"
        case .occurrences(let count): "occurrences:\(count.value)"
        }
    }
}
