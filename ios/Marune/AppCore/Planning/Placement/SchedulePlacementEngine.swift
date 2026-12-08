import Foundation

protocol SchedulePlacementEngineProtocol: Sendable {
    func place(
        plan: AllocationPlan,
        in context: PlanningContext
    ) throws -> PlacementResult

    /// For a plan that may well not fit: uses only the search order that settles
    /// that quickly, so each attempt costs far less than `place`.
    func placeLongestWorkFirst(
        plan: AllocationPlan,
        in context: PlanningContext
    ) throws -> PlacementResult

    /// Places the work `plan` grants beyond each layout in the free time that layout leaves,
    /// moving nothing the layout holds, each where the usual search order tries first. Returns,
    /// as drafts of `plan`, the layouts that hold it all.
    func placeInFreeTime(
        of layouts: [PlacementDraft],
        plan: AllocationPlan,
        in context: PlanningContext
    ) throws -> [PlacementDraft]
}

extension SchedulePlacementEngineProtocol {
    func placeLongestWorkFirst(
        plan: AllocationPlan,
        in context: PlanningContext
    ) throws -> PlacementResult {
        try place(plan: plan, in: context)
    }

    func placeInFreeTime(
        of layouts: [PlacementDraft],
        plan: AllocationPlan,
        in context: PlanningContext
    ) throws -> [PlacementDraft] {
        []
    }
}

/// Deterministic bounded placement of an immutable Phase 6E allocation plan.
/// The search chooses geometry only; it never changes amounts, tiers, or intent.
struct SchedulePlacementEngine: SchedulePlacementEngineProtocol, Sendable {
    static let maximumExploredStates = 20_000
    static let maximumPlacementCandidates = 64

    func place(
        plan: AllocationPlan,
        in context: PlanningContext
    ) throws -> PlacementResult {
        try place(plan: plan, in: context, usualOrderFirst: true)
    }

    func placeLongestWorkFirst(
        plan: AllocationPlan,
        in context: PlanningContext
    ) throws -> PlacementResult {
        try place(plan: plan, in: context, usualOrderFirst: false)
    }

    /// A search of the usual order over the work a layout does not hold, from the state where the
    /// layout stands, that keeps its first result: each piece tries its earliest place first.
    func placeInFreeTime(
        of layouts: [PlacementDraft],
        plan: AllocationPlan,
        in context: PlanningContext
    ) throws -> [PlacementDraft] {
        let input = try PlacementInput(plan: plan, context: context)
        guard input.preparationFailures.isEmpty else { return [] }
        return try layouts.compactMap { layout in
            guard let kept = try input.keeping(layout) else { return nil }
            var budget = PlacementSearchBudget(stopsAtFirstResult: true)
            var results: [SearchState] = []
            try placeObligations(
                at: 0,
                state: kept.state,
                input: kept.input,
                releasedBlocks: [],
                budget: &budget,
                results: &results
            )
            guard let first = results.first else { return nil }
            let draft = try makeDraft(state: first, input: kept.input)
            return PlacementDraft(
                allocationPlanKey: draft.allocationPlanKey,
                allocationPlan: draft.allocationPlan,
                scheduleCandidates: draft.scheduleCandidates,
                existingBlockChanges: draft.existingBlockChanges,
                existingBlockCancellations: draft.existingBlockCancellations,
                quality: draft.quality,
                searchEvidence: layout.searchEvidence
            )
        }
    }

    private func place(
        plan: AllocationPlan,
        in context: PlanningContext,
        usualOrderFirst: Bool
    ) throws -> PlacementResult {
        let input = try PlacementInput(plan: plan, context: context)
        if !input.preparationFailures.isEmpty {
            return PlacementResult(
                candidates: [],
                failures: input.preparationFailures,
                searchEvidence: .none
            )
        }

        // Validation rejects any plan that keeps an existing overlap, so a
        // subset that leaves one movable would only use up the candidate cap.
        let subsets = releaseSubsets(input.movableBlocks.count).filter { subset in
            let released = Set(subset.map { input.movableBlocks[$0].blockID })
            return input.movableOverlaps.allSatisfy { !released.isDisjoint(with: $0) }
        }
        var budget = PlacementSearchBudget()
        var drafts = usualOrderFirst
            ? try search(subsets: subsets, input: input, budget: &budget)
            : []
        // The usual order can spend the whole budget below one early choice. A
        // second order runs only then, so a plan it can already place is unchanged.
        // A flexible protection's cut can end that search with nothing before the
        // budget runs out, so a cut lets the second order run too.
        if drafts.isEmpty,
           budget.limitReached || budget.cutByFlexibleProtection || !usualOrderFirst {
            budget = PlacementSearchBudget()
            drafts = try search(
                subsets: subsets,
                input: try input.longestWorkFirst(),
                budget: &budget
            )
        }

        let evidence = PlacementSearchEvidence(
            exploredStates: budget.exploredStates,
            stateLimit: Self.maximumExploredStates,
            candidateLimit: Self.maximumPlacementCandidates,
            limitReached: budget.limitReached
        )
        let canonical = canonicalDrafts(drafts, revision: context.revision).map {
            PlacementDraft(
                allocationPlanKey: $0.allocationPlanKey,
                allocationPlan: $0.allocationPlan,
                scheduleCandidates: $0.scheduleCandidates,
                existingBlockChanges: $0.existingBlockChanges,
                existingBlockCancellations: $0.existingBlockCancellations,
                quality: $0.quality,
                searchEvidence: evidence
            )
        }

        var failures: [PlacementFailure] = []
        if canonical.isEmpty {
            failures = input.geometryFailures
            if !input.userAdjustableBlocks.isEmpty {
                failures.append(.userAdjustableConstraintMustMove(
                    input.userAdjustableBlocks.map(\.blockID).sorted(by: uuidOrder)
                ))
            }
            if input.protectedMinutes > 0 {
                failures.append(.protectedTimeRequired(
                    try PlanningDuration(minutes: input.totalRequiredMinutes)
                ))
            }
            if let required = input.flexibleProtectedCapacities
                .map(\.requiredMinutes)
                .max(), required > 0 {
                failures.append(.protectedTimeRequired(
                    try PlanningDuration(minutes: required)
                ))
            }
            if failures.isEmpty, let first = input.obligations.first {
                failures.append(.allocationAmountCannotBeFullyPlaced(first.item.id))
            }
        }
        if budget.limitReached {
            failures.append(.searchLimitReached(exploredStates: budget.exploredStates))
        }
        return PlacementResult(
            candidates: canonical,
            failures: deduplicatedFailures(failures),
            searchEvidence: evidence
        )
    }

    private func search(
        subsets: [[Int]],
        input: PlacementInput,
        budget: inout PlacementSearchBudget
    ) throws -> [PlacementDraft] {
        var drafts: [PlacementDraft] = []
        for subset in subsets {
            guard !budget.limitReached,
                  drafts.count < Self.maximumPlacementCandidates else {
                budget.limitReached = true
                break
            }
            let released = Set(subset.map { input.movableBlocks[$0].blockID })
            let fixed = input.capacityBlocks.filter {
                !released.contains($0.blockID)
            }.map(\.interval)
            let free = try PlacementIntervalGeometry.subtract(
                fixed,
                from: input.allocatable,
                horizon: input.horizon
            )
            let root = SearchState(
                free: free,
                routineDays: input.routineLocalDays.reservedByRoutine,
                settledOccupancy: fixed + input.nonAllocatableWindows
            )
            // What cannot move in this subset already breaks a flexible protection.
            guard root.keepsFlexibleProtections(input.flexibleProtectedCapacities) else {
                budget.cutByFlexibleProtection = true
                continue
            }
            var results: [SearchState] = []
            try placeObligations(
                at: 0,
                state: root,
                input: input,
                releasedBlocks: input.movableBlocks.filter {
                    released.contains($0.blockID)
                },
                budget: &budget,
                results: &results
            )
            for state in results {
                drafts.append(try makeDraft(state: state, input: input))
                if drafts.count >= Self.maximumPlacementCandidates {
                    budget.limitReached = true
                    break
                }
            }
        }
        return drafts
    }

    private func placeObligations(
        at index: Int,
        state: SearchState,
        input: PlacementInput,
        releasedBlocks: [ExistingBlockResource],
        budget: inout PlacementSearchBudget,
        results: inout [SearchState]
    ) throws {
        guard !budget.limitReached,
              results.count < Self.maximumPlacementCandidates else {
            budget.limitReached = true
            return
        }
        guard index < input.obligations.count else {
            try rehome(
                releasedBlocks,
                at: 0,
                state: state,
                input: input,
                budget: &budget,
                results: &results
            )
            return
        }

        if input.searchesLongestFirst,
           try !remainingRoutinesHaveDates(from: index, state: state, input: input) {
            return
        }

        let obligation = input.obligations[index]
        let dependencyEnd = obligation.item.dependencies.compactMap {
            state.completionByWorkItem[$0]
        }.max()
        var eligible = try PlacementIntervalGeometry.eligibleFreeIntervals(
            free: state.free,
            valid: obligation.validIntervals,
            horizon: input.horizon,
            notBefore: max(dependencyEnd ?? input.earliestStart, input.earliestStart)
        )
        if let routineID = obligation.routineID,
           let takenDays = state.routineDays[routineID] {
            eligible = try PlacementIntervalGeometry.subtract(
                takenDays,
                from: eligible,
                horizon: input.horizon
            )
        }
        if input.searchesLongestFirst,
           let routineWeek = obligation.routineWeek,
           let earliest = state.latestRoutineDayEnd[routineWeek] {
            eligible = try PlacementIntervalGeometry.subtract(
                [try PlanningTimeInterval(start: input.horizon.start, end: earliest)],
                from: eligible,
                horizon: input.horizon
            )
        }
        let packings: [[PlanningTimeInterval]]
        switch obligation.item.divisibility {
        case .atomic:
            packings = try PlacementPackingGenerator.atomic(
                durationMinutes: obligation.durationMinutes,
                windows: eligible
            )
        case .divisible(let minimumChunk):
            packings = try PlacementPackingGenerator.divisible(
                totalMinutes: obligation.durationMinutes,
                minimumChunkMinutes: minimumChunk.minutes,
                windows: eligible
            )
        case .pieces:
            packings = try PlacementPackingGenerator.pieces(
                totalMinutes: obligation.durationMinutes,
                windows: eligible
            )
        }

        for packing in packings {
            guard !budget.stopsAtFirstResult || results.isEmpty,
                  budget.consumeState() else { return }
            var next = state
            let chunks = try makeScheduleCandidates(
                obligation: obligation,
                packing: packing
            )
            next.scheduleCandidates.append(contentsOf: chunks)
            next.free = try PlacementIntervalGeometry.subtract(
                packing,
                from: next.free,
                horizon: input.horizon
            )
            if let end = packing.map(\.end).max() {
                next.completionByWorkItem[obligation.item.id] = max(
                    next.completionByWorkItem[obligation.item.id] ?? end,
                    end
                )
            }
            if let routineID = obligation.routineID {
                next.routineDays[routineID, default: []] += packing.compactMap {
                    input.routineLocalDays.day(containing: $0.start)
                }
            }
            if input.searchesLongestFirst,
               let routineWeek = obligation.routineWeek,
               let last = packing.last,
               let day = input.routineLocalDays.day(containing: last.start) {
                next.latestRoutineDayEnd[routineWeek] = day.end
            }
            let touched = input.flexibleProtections(overlapping: packing)
            if !touched.isEmpty {
                next.settledOccupancy += packing
                guard next.keepsFlexibleProtections(touched) else {
                    budget.cutByFlexibleProtection = true
                    continue
                }
            }
            try placeObligations(
                at: index + 1,
                state: next,
                input: input,
                releasedBlocks: releasedBlocks,
                budget: &budget,
                results: &results
            )
        }
    }

    /// A branch where a Routine has more occurrences left than dates left cannot
    /// succeed, however the other work is placed.
    ///
    /// This runs at every state of the second search order and took most of its time
    /// (2026-11-25). So the Routine weeks left from each position are listed once per search,
    /// and each day's longest free stretch is measured once per state for each set of valid
    /// windows. The answer is the one each Routine week measuring each day itself gave.
    private func remainingRoutinesHaveDates(
        from index: Int,
        state: SearchState,
        input: PlacementInput
    ) throws -> Bool {
        let days = input.routineLocalDays.days
        guard !days.isEmpty else { return true }
        var longest = [[Int]?](repeating: nil, count: input.routineWindows.count)
        for remaining in input.routineWeeksFrom[index] {
            let taken = state.routineDays[remaining.routineWeek.routineID] ?? []
            let earliest = state.latestRoutineDayEnd[remaining.routineWeek]
            var openDays = 0
            for (dayIndex, day) in days.enumerated() where !taken.contains(day) {
                if let earliest, day.start < earliest { continue }
                let stretches: [Int]
                if let known = longest[remaining.window] {
                    stretches = known
                } else {
                    stretches = try longestStretches(
                        within: input.routineWindows[remaining.window],
                        days: days,
                        state: state,
                        input: input
                    )
                    longest[remaining.window] = stretches
                }
                if stretches[dayIndex] >= remaining.minutes {
                    openDays += 1
                }
            }
            if openDays < remaining.count { return false }
        }
        return true
    }

    /// Each day's longest stretch of free time inside `valid` and after the earliest start, in
    /// whole minutes from its first quarter hour (step 1 S12): the most an occurrence starting on
    /// one can take in an interval `eligibleFreeIntervals` gives for that day alone.
    private func longestStretches(
        within valid: [PlanningTimeInterval],
        days: [PlanningTimeInterval],
        state: SearchState,
        input: PlacementInput
    ) throws -> [Int] {
        let eligible = try PlacementIntervalGeometry.eligibleFreeIntervals(
            free: state.free,
            valid: valid,
            horizon: input.horizon,
            notBefore: input.earliestStart
        )
        return days.map { day in
            eligible.compactMap { interval -> Int? in
                let start = PlacementGrid.roundedUp(max(interval.start, day.start))
                let end = min(interval.end, day.end)
                return start < end ? Int(floor(end.timeIntervalSince(start) / 60)) : nil
            }.max() ?? Int.min
        }
    }

    private func rehome(
        _ blocks: [ExistingBlockResource],
        at index: Int,
        state: SearchState,
        input: PlacementInput,
        budget: inout PlacementSearchBudget,
        results: inout [SearchState]
    ) throws {
        guard !budget.limitReached,
              results.count < Self.maximumPlacementCandidates else {
            budget.limitReached = true
            return
        }
        guard index < blocks.count else {
            if flexibleProtectionViolations(state: state, input: input).isEmpty {
                results.append(state)
            }
            return
        }
        let block = blocks[index]
        guard case .systemMovable(let cost) = block.policy else {
            throw PlanningError.internalInvariantViolation("releasedNonMovableBlock")
        }
        let ordered = try ExistingBlockRehome.destinations(
            of: block,
            free: state.free,
            routineDays: state.routineDays,
            localDays: input.routineLocalDays,
            horizon: input.horizon,
            earliestStart: input.earliestStart
        )
        // No branch has a place for it, even with every other movable block out of
        // the way, so a cancellation never replaces a move. Its interval stays
        // unavailable, so the cancellation makes no room for other work.
        if ordered.isEmpty, let cancellation = input.unplaceableCancellations[block.blockID] {
            guard budget.consumeState() else { return }
            var next = state
            next.existingBlockCancellations.append(cancellation)
            try rehome(
                blocks,
                at: index + 1,
                state: next,
                input: input,
                budget: &budget,
                results: &results
            )
            return
        }

        for destination in ordered {
            guard budget.consumeState() else { return }
            var next = state
            next.free = try PlacementIntervalGeometry.subtract(
                [destination],
                from: next.free,
                horizon: input.horizon
            )
            if destination != block.interval {
                next.existingBlockChanges.append(ExistingBlockChange(
                    blockID: block.blockID,
                    before: block.interval,
                    after: destination,
                    cost: cost
                ))
                if let routineID = block.routineID,
                   let day = input.routineLocalDays.day(containing: destination.start) {
                    next.routineDays[routineID, default: []].append(day)
                }
            }
            let touched = input.flexibleProtections(overlapping: [destination])
            if !touched.isEmpty {
                next.settledOccupancy.append(destination)
                guard next.keepsFlexibleProtections(touched) else {
                    budget.cutByFlexibleProtection = true
                    continue
                }
            }
            try rehome(
                blocks,
                at: index + 1,
                state: next,
                input: input,
                budget: &budget,
                results: &results
            )
        }
    }

    private func flexibleProtectionViolations(
        state: SearchState,
        input: PlacementInput
    ) -> [UUID] {
        let changes = Dictionary(uniqueKeysWithValues: state.existingBlockChanges.map {
            ($0.blockID, $0.after)
        })
        let cancelled = Set(state.existingBlockCancellations.map(\.blockID))
        let finalExisting = input.capacityBlocks.filter {
            !cancelled.contains($0.blockID)
        }.map {
            changes[$0.blockID] ?? $0.interval
        }
        return FlexibleProtectedCapacityEvaluator.violations(
            constraints: input.flexibleProtectedCapacities,
            occupiedIntervals: state.scheduleCandidates.map(\.interval)
                + finalExisting
                + input.nonAllocatableWindows
        )
    }

    private func makeScheduleCandidates(
        obligation: PlacementObligation,
        packing: [PlanningTimeInterval]
    ) throws -> [ScheduleCandidate] {
        let scarce = obligation.item.executionConstraint.isHardWindowBound
        let baseReasons = obligation.grant.reasons
            + (scarce ? [.usesScarceExecutionWindow, .preservesCriticalWindow] : [])
            + (!obligation.item.dependencies.isEmpty ? [.satisfiesDependencyOrder] : [])
            + (obligation.estimate.confidence == .low
                || obligation.estimate.confidence == .unknown
                ? [.compensatesForLowEstimateConfidence] : [])
        return try packing.map { interval in
            let amount: TargetAmount
            switch obligation.grant.amount {
            case .duration:
                amount = .duration(try PlanningDuration(
                    minutes: interval.durationMinutes
                ))
            case .occurrences:
                amount = try .occurrences(1)
            }
            return ScheduleCandidate(
                commitmentID: obligation.grant.commitmentID,
                workItemID: obligation.item.id,
                allocationGrantKey: obligation.grantKey,
                allocatedAmount: amount,
                interval: interval,
                tier: obligation.grant.tier,
                reasons: Array(Set(baseReasons)).sorted { $0.rawValue < $1.rawValue }
            )
        }
    }

    private func makeDraft(
        state: SearchState,
        input: PlacementInput
    ) throws -> PlacementDraft {
        let candidates = state.scheduleCandidates.sorted(
            by: PlacementIdentity.candidateOrder
        )
        let changes = state.existingBlockChanges.sorted(
            by: PlacementIdentity.changeOrder
        )
        let quality = qualityFacts(
            candidates: candidates,
            changes: changes,
            input: input
        )
        return PlacementDraft(
            allocationPlanKey: input.planKey,
            allocationPlan: input.plan,
            scheduleCandidates: candidates,
            existingBlockChanges: changes,
            existingBlockCancellations: state.existingBlockCancellations.sorted(
                by: PlacementIdentity.cancellationOrder
            ),
            quality: quality,
            searchEvidence: .none
        )
    }

    private func qualityFacts(
        candidates: [ScheduleCandidate],
        changes: [ExistingBlockChange],
        input: PlacementInput
    ) -> PlacementQualityFacts {
        let candidatesByWork = Dictionary(grouping: candidates, by: \.workItemID)
        var criticalConsumed = 0
        var alternatives = 0
        var tight = 0
        var lowConfidenceTight = 0
        for item in input.items.values {
            let placed = candidatesByWork[item.id, default: []]
            guard !placed.isEmpty else { continue }
            let valid = (try? PlacementIntervalGeometry.validIntervals(
                for: item,
                horizon: input.horizon
            )) ?? []
            let touched = valid.filter { window in
                placed.contains { PlacementIntervalGeometry.overlaps($0.interval, window) }
            }.count
            alternatives += max(0, valid.count - touched)
            if item.executionConstraint.isHardWindowBound { criticalConsumed += touched }
            let itemIsTight = placed.contains { value in
                valid.contains { $0.end == value.interval.end }
                    || input.allocatable.contains { $0.end == value.interval.end }
            }
            if itemIsTight {
                tight += 1
                if input.estimates[item.id]?.confidence == .low
                    || input.estimates[item.id]?.confidence == .unknown {
                    lowConfidenceTight += 1
                }
            }
        }
        let counts = ScheduleChangeCostCounts(
            low: changes.filter { $0.cost == .low }.count,
            medium: changes.filter { $0.cost == .medium }.count,
            high: changes.filter { $0.cost == .high }.count
        )
        return PlacementQualityFacts(
            criticalWindowsConsumed: criticalConsumed,
            remainingAlternativeWindows: alternatives,
            lowConfidenceTightPlacements: lowConfidenceTight,
            tightReservePlacements: tight,
            existingBlockChangeCount: changes.count,
            changeCosts: counts,
            planExecutionFit: .evidenceUnavailable,
            continuity: .evidenceUnavailable
        )
    }

    private func canonicalDrafts(
        _ drafts: [PlacementDraft],
        revision: PlanningRevision
    ) -> [PlacementDraft] {
        var values: [PlanningProposalID: PlacementDraft] = [:]
        for draft in drafts {
            values[PlacementIdentity.proposalID(
                revision: revision,
                placement: draft
            )] = draft
        }
        return values.keys.sorted().compactMap { values[$0] }
    }

    private func releaseSubsets(_ count: Int) -> [[Int]] {
        guard count > 0 else { return [[]] }
        var result: [[Int]] = [[]]
        var cursor = 0
        while cursor < result.count, result.count < Self.maximumExploredStates {
            let subset = result[cursor]
            cursor += 1
            let start = (subset.last ?? -1) + 1
            guard start < count else { continue }
            for value in start ..< count {
                result.append(subset + [value])
                if result.count >= Self.maximumExploredStates { break }
            }
        }
        return result
    }

    private func deduplicatedFailures(
        _ failures: [PlacementFailure]
    ) -> [PlacementFailure] {
        Array(Set(failures)).sorted {
            String(describing: $0) < String(describing: $1)
        }
    }

    private func uuidOrder(_ lhs: UUID, _ rhs: UUID) -> Bool {
        lhs.uuidString < rhs.uuidString
    }
}

private struct PlacementInput {
    let plan: AllocationPlan
    let planKey: String
    let horizon: PlanningTimeInterval
    /// New or moved work never starts before the first quarter hour at or after now (step 1 S12).
    let earliestStart: Date
    let items: [WorkItemID: PlanningWorkItem]
    let estimates: [WorkItemID: DemandEstimate]
    private(set) var obligations: [PlacementObligation]
    /// The second search order. Occurrences of one Routine are interchangeable,
    /// so this order also takes their dates in sequence and drops any branch
    /// that runs out of dates, which the first order leaves to plain search.
    private(set) var searchesLongestFirst = false
    /// For the second order: from each position, the Routine weeks with occurrences left.
    private(set) var routineWeeksFrom: [[RemainingRoutineWeek]] = []
    /// The valid windows of those Routine weeks, each once.
    private(set) var routineWindows: [[PlanningTimeInterval]] = []
    let allocatable: [PlanningTimeInterval]
    let capacityBlocks: [ExistingBlockResource]
    let movableBlocks: [ExistingBlockResource]
    let userAdjustableBlocks: [ExistingBlockResource]
    /// For each overlap a move could clear, the movable blocks involved. An
    /// overlap of two fixed blocks is not listed.
    let movableOverlaps: [Set<UUID>]
    /// Movable Routine occurrences that must move and have no legal place left,
    /// already validated as a set, so each is cancelled instead (2026-11-08).
    let unplaceableCancellations: [UUID: ExistingBlockCancellation]
    let flexibleProtectedCapacities: [FlexibleProtectedCapacity]
    let nonAllocatableWindows: [PlanningTimeInterval]
    let routineLocalDays: RoutineLocalDays
    let protectedMinutes: Int
    let totalRequiredMinutes: Int
    let preparationFailures: [PlacementFailure]
    let geometryFailures: [PlacementFailure]

    init(plan: AllocationPlan, context: PlanningContext) throws {
        let canonicalPlan = AllocationPlan(
            grants: plan.grants.sorted(by: AllocationParetoFrontier.grantOrder),
            deficits: plan.deficits.sorted(by: AllocationParetoFrontier.deficitOrder),
            tradeoffs: plan.tradeoffs.sorted(by: AllocationParetoFrontier.tradeoffOrder)
        )
        self.plan = canonicalPlan
        planKey = PlacementIdentity.allocationPlanKey(canonicalPlan)
        horizon = try PlanningTimeInterval(
            start: context.horizon.start,
            end: context.horizon.end
        )
        guard horizon == context.resources.horizon else {
            throw PlanningError.inconsistentSnapshot("resourceHorizonMismatch")
        }
        earliestStart = ExistingBlockRehome.earliestStart(after: context.now)
        items = try Self.unique(context.workGraph.items, key: \.id, label: "work")
        estimates = try Self.unique(
            context.demandEstimates,
            key: \.workItemID,
            label: "demand"
        )
        let commitments = try Self.unique(
            context.commitments,
            key: \.id,
            label: "commitment"
        )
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
        allocatable = try PlanningIntervalNormalizer.normalize(
            orderedWindows.filter { $0.kind == .allocatable }.map(\.interval),
            clippedTo: horizon
        )
        flexibleProtectedCapacities = context.resources.flexibleProtectedCapacities
        routineLocalDays = context.resources.routineLocalDays
        nonAllocatableWindows = orderedWindows.filter {
            $0.kind != .allocatable
        }.map(\.interval)
        protectedMinutes = try orderedWindows.filter {
            $0.kind == .protected
        }.reduce(0) { total, value in
            let (next, overflow) = total.addingReportingOverflow(
                value.interval.durationMinutes
            )
            guard !overflow else { throw PlanningError.quantityOverflow }
            return next
        }
        capacityBlocks = context.resources.existingBlocks.filter(\.occupiesCapacity)
        movableBlocks = context.workItemRequest == nil
            ? capacityBlocks.filter {
                if case .systemMovable = $0.policy { return true }
                return false
            }.sorted(by: Self.blockOrder)
            : []
        userAdjustableBlocks = capacityBlocks.filter {
            if case .userAdjustable = $0.policy { return true }
            return false
        }.sorted(by: Self.blockOrder)
        let movableIDs = Set(movableBlocks.map(\.blockID))
        var overlaps: [Set<UUID>] = []
        for (index, block) in capacityBlocks.enumerated() {
            for other in capacityBlocks[(index + 1)...]
            where PlacementIntervalGeometry.overlaps(block.interval, other.interval) {
                let movable = movableIDs.intersection([block.blockID, other.blockID])
                if !movable.isEmpty { overlaps.append(movable) }
            }
        }
        for block in movableBlocks
        where context.resources.blockingRecurringConstraints.contains(where: {
            PlacementIntervalGeometry.overlaps(block.interval, $0.interval)
        }) {
            overlaps.append([block.blockID])
        }
        movableOverlaps = overlaps
        unplaceableCancellations = try Self.unplaceableCancellations(
            movableBlocks: movableBlocks,
            context: context
        )

        var failures: [PlacementFailure] = []
        var raw: [PlacementObligation] = []
        let sortedGrants = canonicalPlan.grants
        var seenGrantSignatures = Set<String>()
        var durationByItem: [WorkItemID: Int] = [:]
        for (index, grant) in sortedGrants.enumerated() {
            guard grant.scheduleCandidate == nil else {
                throw PlanningError.invalidRequest
            }
            guard let item = items[grant.workItemID] else {
                throw PlanningError.missingWorkItem(grant.workItemID)
            }
            guard item.commitmentID == grant.commitmentID,
                  commitments[grant.commitmentID] != nil else {
                throw PlanningError.missingCommitmentSource(grant.commitmentID)
            }
            guard let estimate = estimates[item.id] else {
                failures.append(.missingDemand([item.id]))
                continue
            }
            let grantKey = PlacementIdentity.grantKey(
                planKey: planKey,
                canonicalIndex: index,
                grant: grant
            )
            guard seenGrantSignatures.insert(grantKey).inserted else {
                throw PlanningError.inconsistentSnapshot("duplicateAllocationGrant")
            }
            let duration: Int
            switch grant.amount {
            case .duration(let value):
                guard value.minutes > 0 else { throw PlanningError.invalidRequest }
                duration = value.minutes
                if item.divisibility.grantsWhole,
                   value.minutes != estimate.planningDuration.minutes {
                    throw TargetValidationError.kindMismatch
                }
            case .occurrences(let count):
                guard count.value == 1,
                      item.divisibility == .atomic else {
                    throw TargetValidationError.kindMismatch
                }
                duration = estimate.planningDuration.minutes
            }
            let (total, overflow) = durationByItem[item.id, default: 0]
                .addingReportingOverflow(duration)
            guard !overflow else { throw PlanningError.quantityOverflow }
            durationByItem[item.id] = total
            raw.append(PlacementObligation(
                grant: grant,
                grantKey: grantKey,
                item: item,
                estimate: estimate,
                durationMinutes: duration,
                validIntervals: try PlacementIntervalGeometry.validIntervals(
                    for: item,
                    horizon: horizon
                )
            ))
        }
        for (id, minutes) in durationByItem {
            guard let item = items[id], let estimate = estimates[id] else { continue }
            if minutes > estimate.planningDuration.minutes {
                throw PlanningError.inconsistentSnapshot("allocationExceedsDemand")
            }
            if item.divisibility.grantsWhole,
               minutes != estimate.planningDuration.minutes {
                throw PlanningError.inconsistentSnapshot("atomicAllocationMismatch")
            }
        }

        let selectedIDs = Set(raw.map { $0.item.id })
        for obligation in raw {
            let missing = obligation.item.dependencies.subtracting(selectedIDs)
            if !missing.isEmpty {
                failures.append(.dependencyCannotBeSatisfied(obligation.item.id))
            }
        }
        obligations = try Self.ordered(raw, items: items)
        preparationFailures = Array(Set(failures)).sorted {
            String(describing: $0) < String(describing: $1)
        }

        var geometry: [PlacementFailure] = []
        for obligation in obligations {
            let eligible = try PlanningIntervalNormalizer.intersections(
                allocatable,
                obligation.validIntervals,
                within: horizon
            )
            if eligible.isEmpty {
                geometry.append(.noValidWindow(obligation.item.id))
            } else {
                switch obligation.item.divisibility {
                case .atomic:
                    if !eligible.contains(where: {
                        PlacementGrid.usableMinutes(of: $0) >= obligation.durationMinutes
                    }) {
                        geometry.append(.atomicWorkCannotFit(obligation.item.id))
                    }
                case .divisible:
                    let available = try PlacementGrid.usableMinutes(eligible)
                    if available < obligation.durationMinutes {
                        geometry.append(.allocationAmountCannotBeFullyPlaced(
                            obligation.item.id
                        ))
                    }
                case .pieces:
                    if try PlacementPackingGenerator.pieces(
                        totalMinutes: obligation.durationMinutes,
                        windows: eligible
                    ).isEmpty {
                        geometry.append(.allocationAmountCannotBeFullyPlaced(
                            obligation.item.id
                        ))
                    }
                }
            }
        }
        geometryFailures = Array(Set(geometry)).sorted {
            String(describing: $0) < String(describing: $1)
        }
        totalRequiredMinutes = try obligations.reduce(0) { total, value in
            let (next, overflow) = total.addingReportingOverflow(value.durationMinutes)
            guard !overflow else { throw PlanningError.quantityOverflow }
            return next
        }
    }

    func longestWorkFirst() throws -> PlacementInput {
        var copy = self
        copy.obligations = try Self.ordered(obligations, items: items, longestFirst: true)
        copy.searchesLongestFirst = true
        var windows: [[PlanningTimeInterval]] = []
        var remaining: [RoutineWeek: RemainingRoutineWeek] = [:]
        var table = [[RemainingRoutineWeek]](repeating: [], count: copy.obligations.count + 1)
        for (index, obligation) in copy.obligations.enumerated().reversed() {
            if let routineWeek = obligation.routineWeek {
                let window = windows.firstIndex(of: obligation.validIntervals) ?? windows.count
                if window == windows.count { windows.append(obligation.validIntervals) }
                // Counted from the end, so the last one written is the week's first from here.
                remaining[routineWeek] = RemainingRoutineWeek(
                    routineWeek: routineWeek,
                    count: (remaining[routineWeek]?.count ?? 0) + 1,
                    minutes: obligation.durationMinutes,
                    window: window
                )
            }
            table[index] = Array(remaining.values)
        }
        copy.routineWeeksFrom = table
        copy.routineWindows = windows
        return copy
    }

    /// For placing in the free time `layout` leaves: this input with only the work `layout` holds
    /// no block for, and the state of a search that has placed what `layout` holds, keyed to this
    /// plan. Its time, the days its Routines hold, and its moved and cancelled blocks are as the
    /// search that found `layout` left them. Nil when `layout` holds work this plan does not grant.
    func keeping(_ layout: PlacementDraft) throws -> (input: PlacementInput, state: SearchState)? {
        var held = Dictionary(grouping: layout.scheduleCandidates) {
            GrantSlot(workItemID: $0.workItemID, tier: $0.tier)
        }
        var kept: [ScheduleCandidate] = []
        var open: [PlacementObligation] = []
        for obligation in obligations {
            guard let candidates = held.removeValue(forKey: GrantSlot(
                workItemID: obligation.item.id,
                tier: obligation.grant.tier
            )) else {
                open.append(obligation)
                continue
            }
            guard candidates.reduce(0, { $0 + $1.interval.durationMinutes })
                == obligation.durationMinutes else { return nil }
            kept += candidates.map {
                ScheduleCandidate(
                    commitmentID: $0.commitmentID,
                    workItemID: $0.workItemID,
                    allocationGrantKey: obligation.grantKey,
                    allocatedAmount: $0.allocatedAmount,
                    interval: $0.interval,
                    tier: $0.tier,
                    reasons: $0.reasons
                )
            }
        }
        guard held.isEmpty else { return nil }

        let moved = Dictionary(uniqueKeysWithValues: layout.existingBlockChanges.map {
            ($0.blockID, $0.after)
        })
        let cancelled = Set(layout.existingBlockCancellations.map(\.blockID))
        let blocks = capacityBlocks.filter { !cancelled.contains($0.blockID) }
        let occupied = blocks.map { moved[$0.blockID] ?? $0.interval } + kept.map(\.interval)
        var routineDays = routineLocalDays.reservedByRoutine
        for block in blocks {
            guard let routineID = block.routineID,
                  let after = moved[block.blockID],
                  let day = routineLocalDays.day(containing: after.start) else { continue }
            routineDays[routineID, default: []].append(day)
        }
        var state = SearchState(
            free: try PlacementIntervalGeometry.subtract(occupied, from: allocatable, horizon: horizon),
            routineDays: routineDays,
            settledOccupancy: occupied + nonAllocatableWindows
        )
        for candidate in kept {
            if case .routineOccurrence(let routineID, _, _)? = items[candidate.workItemID]?.source,
               let day = routineLocalDays.day(containing: candidate.interval.start) {
                state.routineDays[routineID, default: []].append(day)
            }
            state.completionByWorkItem[candidate.workItemID] = max(
                state.completionByWorkItem[candidate.workItemID] ?? candidate.interval.end,
                candidate.interval.end
            )
        }
        state.scheduleCandidates = kept
        state.existingBlockChanges = layout.existingBlockChanges
        state.existingBlockCancellations = layout.existingBlockCancellations
        var copy = self
        copy.obligations = open
        return (copy, state)
    }

    /// The flexible protections whose window `intervals` overlap. Occupying
    /// `intervals` can take a stretch only from these, so a state that kept every
    /// protection still keeps the others.
    func flexibleProtections(
        overlapping intervals: [PlanningTimeInterval]
    ) -> [FlexibleProtectedCapacity] {
        flexibleProtectedCapacities.filter { protection in
            intervals.contains { PlacementIntervalGeometry.overlaps($0, protection.window) }
        }
    }

    /// Empty unless every such occurrence may be cancelled. One that may not still
    /// has nowhere to go, so the plan stops as before.
    private static func unplaceableCancellations(
        movableBlocks: [ExistingBlockResource],
        context: PlanningContext
    ) throws -> [UUID: ExistingBlockCancellation] {
        var cancellations: [ExistingBlockCancellation] = []
        for block in movableBlocks {
            guard let routineID = block.routineID,
                  case .validWindow(let week) = block.executionConstraint,
                  try ExistingBlockRehome.hasNoLegalPlacement(
                      block,
                      in: context,
                      notBefore: context.now
                  ) else { continue }
            cancellations.append(ExistingBlockCancellation(
                blockID: block.blockID,
                routineID: routineID,
                sourceKind: .routineOccurrence,
                before: block.interval,
                beforePlanState: .planned,
                overrideIdentity: PlanningIntentLogicalKey(
                    source: .routine(routineID: routineID),
                    scope: .bounded(start: week.start, end: week.end)
                ),
                reason: .noLegalPlacement
            ))
        }
        guard !cancellations.isEmpty,
              (try? ProposalCancellationEligibilityValidator().validateSelection(
                  cancellations,
                  in: context,
                  movingBlockIDs: []
              )) != nil else { return [:] }
        return Dictionary(uniqueKeysWithValues: cancellations.map { ($0.blockID, $0) })
    }

    private static func ordered(
        _ values: [PlacementObligation],
        items: [WorkItemID: PlanningWorkItem],
        longestFirst: Bool = false
    ) throws -> [PlacementObligation] {
        let byItem = Dictionary(grouping: values, by: { $0.item.id })
        var remaining = Set(byItem.keys)
        var completed = Set(items.keys).subtracting(remaining)
        var result: [PlacementObligation] = []
        while !remaining.isEmpty {
            let ready = remaining.compactMap { id -> PlanningWorkItem? in
                guard let item = items[id], item.dependencies.isSubset(of: completed) else {
                    return nil
                }
                return item
            }.sorted { lhs, rhs in
                if longestFirst {
                    let left = byItem[lhs.id, default: []].reduce(0) { $0 + $1.durationMinutes }
                    let right = byItem[rhs.id, default: []].reduce(0) { $0 + $1.durationMinutes }
                    return left != right ? left > right : lhs.id < rhs.id
                }
                let left = scarcity(lhs, values: byItem[lhs.id, default: []])
                let right = scarcity(rhs, values: byItem[rhs.id, default: []])
                if left != right { return left.lexicographicallyPrecedes(right) }
                return lhs.id < rhs.id
            }
            guard let item = ready.first else {
                throw PlanningError.internalInvariantViolation("placementDependencyOrder")
            }
            result.append(contentsOf: byItem[item.id, default: []].sorted {
                if $0.grant.tier != $1.grant.tier {
                    return $0.grant.tier > $1.grant.tier
                }
                return $0.grantKey < $1.grantKey
            })
            remaining.remove(item.id)
            completed.insert(item.id)
        }
        return result
    }

    private static func scarcity(
        _ item: PlanningWorkItem,
        values: [PlacementObligation]
    ) -> [Int] {
        let windows = values.first?.validIntervals ?? []
        let total = windows.reduce(0) { $0 + $1.durationMinutes }
        let closure = windows.map(\.end).max()?.timeIntervalSinceReferenceDate ?? 0
        return [total, windows.count, Int(closure.rounded(.down))]
    }

    private static func unique<Value, Key: Hashable>(
        _ values: [Value],
        key: KeyPath<Value, Key>,
        label: String
    ) throws -> [Key: Value] {
        var result: [Key: Value] = [:]
        for value in values {
            guard result.updateValue(value, forKey: value[keyPath: key]) == nil else {
                throw PlanningError.inconsistentSnapshot("duplicate\(label)")
            }
        }
        return result
    }

    private static func blockOrder(
        _ lhs: ExistingBlockResource,
        _ rhs: ExistingBlockResource
    ) -> Bool {
        if lhs.interval.start != rhs.interval.start {
            return lhs.interval.start < rhs.interval.start
        }
        if lhs.interval.end != rhs.interval.end {
            return lhs.interval.end < rhs.interval.end
        }
        return lhs.blockID.uuidString < rhs.blockID.uuidString
    }
}

private struct PlacementObligation {
    let grant: AllocationGrant
    let grantKey: String
    let item: PlanningWorkItem
    let estimate: DemandEstimate
    let durationMinutes: Int
    let validIntervals: [PlanningTimeInterval]

    var routineID: UUID? {
        guard case .routineOccurrence(let routineID, _, _) = item.source else { return nil }
        return routineID
    }

    var routineWeek: RoutineWeek? {
        guard case .routineOccurrence(let routineID, let week, _) = item.source else { return nil }
        return RoutineWeek(routineID: routineID, week: week)
    }
}

private struct RoutineWeek: Hashable {
    let routineID: UUID
    let week: RoutineWeekIdentity
}

/// One grant's blocks: its work at its tier.
private struct GrantSlot: Hashable {
    let workItemID: WorkItemID
    let tier: AllocationTier
}

/// A Routine week's occurrences from one position of the search order on: how many, the
/// length of the first, and its valid windows as an index into `routineWindows`.
private struct RemainingRoutineWeek {
    let routineWeek: RoutineWeek
    let count: Int
    let minutes: Int
    let window: Int
}

private struct SearchState {
    var free: [PlanningTimeInterval]
    /// The local days each Routine holds in this branch, so another occurrence
    /// of it stays off them (Decision 312).
    var routineDays: [UUID: [PlanningTimeInterval]]
    /// Time that every finished draft below this state occupies: unavailable time,
    /// blocks the subset does not release, and what the branch has placed or
    /// rehomed so far. A released block not yet rehomed may still move or be
    /// cancelled, so it is not here. Work that touches no flexible protection's
    /// window may be left out, since the check never reads it.
    var settledOccupancy: [PlanningTimeInterval]
    /// Where each Routine week's dates have reached in the second search order.
    var latestRoutineDayEnd: [RoutineWeek: Date] = [:]
    var scheduleCandidates: [ScheduleCandidate] = []
    var existingBlockChanges: [ExistingBlockChange] = []
    var existingBlockCancellations: [ExistingBlockCancellation] = []
    var completionByWorkItem: [WorkItemID: Date] = [:]

    /// False when one of `protections` already lacks its stretch here. Later steps
    /// only add occupancy, so every finished draft below would fail the same check
    /// at the end of the search, and the branch can stop now.
    func keepsFlexibleProtections(_ protections: [FlexibleProtectedCapacity]) -> Bool {
        protections.isEmpty || FlexibleProtectedCapacityEvaluator.violations(
            constraints: protections,
            occupiedIntervals: settledOccupancy
        ).isEmpty
    }
}

private struct PlacementSearchBudget {
    var exploredStates = 0
    var limitReached = false
    /// Set when a flexible protection ended a branch or skipped a release subset.
    /// Without the cut, such a search might have reached its limit instead.
    var cutByFlexibleProtection = false
    /// Set for a search that keeps only its first result.
    var stopsAtFirstResult = false

    mutating func consumeState() -> Bool {
        guard exploredStates < SchedulePlacementEngine.maximumExploredStates else {
            limitReached = true
            return false
        }
        exploredStates += 1
        return true
    }
}

private extension ExecutionConstraint {
    var isHardWindowBound: Bool {
        switch self {
        case .validWindow, .validWindows: true
        case .unconstrained, .mustFinishBy, .mustFinishOnLocalDate: false
        }
    }
}

/// Where a released existing block may go, shared by the search and by the check
/// that lets Planning cancel an occurrence with no place left (2026-11-08).
enum ExistingBlockRehome {
    /// An atomic place in free time starting on a quarter hour from the first one at or after now
    /// (step 1 S12), inside the block's execution constraint and, for a Routine occurrence, off every
    /// date its Routine holds except its own (Decision 312). Where the block already is stays a place,
    /// on a quarter hour or not.
    static func destinations(
        of block: ExistingBlockResource,
        free: [PlanningTimeInterval],
        routineDays: [UUID: [PlanningTimeInterval]],
        localDays: RoutineLocalDays,
        horizon: PlanningTimeInterval,
        earliestStart: Date
    ) throws -> [PlanningTimeInterval] {
        let ownDay = localDays.day(containing: block.interval.start)
        let takenDays = block.routineID.flatMap { routineDays[$0] } ?? []
        let options = try PlacementPackingGenerator.atomic(
            durationMinutes: block.interval.durationMinutes,
            windows: PlacementIntervalGeometry.subtract(
                takenDays.filter { $0 != ownDay },
                from: PlacementIntervalGeometry.eligibleFreeIntervals(
                    free: free,
                    valid: [horizon],
                    horizon: horizon,
                    notBefore: earliestStart
                ),
                horizon: horizon
            )
        ).compactMap(\.first)
        return Array(Set(options + [block.interval])).filter { candidate in
            free.contains { PlacementIntervalGeometry.contains($0, candidate) }
                && block.executionConstraint.allows(candidate)
        }.sorted { lhs, rhs in
            if lhs == block.interval { return true }
            if rhs == block.interval { return false }
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.end < rhs.end
        }
    }

    /// True for a movable block that overlaps an immutable block or a blocking
    /// recurring pattern, overlaps no block the user can adjust, and has no
    /// destination even with every other movable block out of the way. The dates
    /// its Routine holds stay held, one occurrence per date. No branch frees more
    /// time or holds fewer dates than that, so no branch has a place for it.
    static func hasNoLegalPlacement(
        _ block: ExistingBlockResource,
        in context: PlanningContext,
        notBefore now: Date
    ) throws -> Bool {
        let resources = context.resources
        guard case .systemMovable = block.policy, block.occupiesCapacity else { return false }
        let fixed = resources.existingBlocks.filter { other in
            guard other.blockID != block.blockID, other.occupiesCapacity else { return false }
            if case .systemMovable = other.policy { return false }
            return true
        }
        let overlapping = fixed.filter {
            PlacementIntervalGeometry.overlaps(block.interval, $0.interval)
        }
        // An overlap with a block the user can adjust still reaches the user (2026-11-05).
        guard !overlapping.contains(where: { $0.policy == .userAdjustable }) else { return false }
        guard !overlapping.isEmpty || resources.blockingRecurringConstraints.contains(where: {
            PlacementIntervalGeometry.overlaps(block.interval, $0.interval)
        }) else { return false }
        guard let free = try freeTime(withOnly: fixed, in: context) else { return false }
        return try destinations(
            of: block,
            free: free,
            routineDays: resources.routineLocalDays.reservedByRoutine,
            localDays: resources.routineLocalDays,
            horizon: resources.horizon,
            earliestStart: earliestStart(after: now)
        ).isEmpty
    }

    /// Capacity recomposed from base Reality with only `fixed` occupying it, as the
    /// simulator recomposes it. Nil, so nothing is cancelled, when that Reality is
    /// not known.
    private static func freeTime(
        withOnly fixed: [ExistingBlockResource],
        in context: PlanningContext
    ) throws -> [PlanningTimeInterval]? {
        let model = context.proposalCancellationReadModel
        guard let base = model.baseRealityResources,
              base.horizon == context.resources.horizon else { return nil }
        let facts = base.windows.map {
            ResourceWindowFact(interval: $0.interval, kind: $0.kind)
        } + fixed.map {
            ResourceWindowFact(interval: $0.interval, kind: .unavailable)
        }
        let capacity = try CandidateTimeCapacityDeriver().derive(
            from: ResourceModel(
                horizon: base.horizon,
                windows: try ResourceWindowNormalizer.normalize(facts, within: base.horizon),
                existingBlocks: []
            ),
            authority: model.capacityAuthority
        )
        return try PlanningIntervalNormalizer.normalize(
            capacity.windows.filter { $0.kind == .allocatable }.map(\.interval),
            clippedTo: base.horizon
        )
    }

    /// New or moved work never starts before the first quarter hour at or after now (step 1 S12;
    /// before, the first whole minute), so a plan made at 13:07 starts at 13:15.
    static func earliestStart(after now: Date) -> Date {
        PlacementGrid.roundedUp(now)
    }
}
