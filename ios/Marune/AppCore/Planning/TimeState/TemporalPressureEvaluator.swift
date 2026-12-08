import Foundation

struct TemporalPressureEvaluator: Sendable {
    func evaluate(
        snapshot: PlanningSnapshot,
        commitments: [ResolvedCommitment],
        workGraph: WorkGraph,
        resources: ResourceModel,
        demandEstimates: [DemandEstimate]
    ) throws -> TemporalPressure {
        let horizon = try validatedHorizon(snapshot: snapshot, resources: resources)
        let commitmentsByID = try uniqueCommitments(commitments)
        let itemsByID = Dictionary(uniqueKeysWithValues: workGraph.items.map {
            ($0.id, $0)
        })
        let estimatesByID = try uniqueEstimates(
            demandEstimates,
            knownItemIDs: Set(itemsByID.keys)
        )
        for item in workGraph.items where commitmentsByID[item.commitmentID] == nil {
            throw PlanningError.missingCommitmentSource(item.commitmentID)
        }

        var profiles: [PressureProfile] = []
        var bottlenecks: [PressureBottleneck] = []
        for scope in Self.scopeOrder {
            let selection = try selectWork(
                scope: scope,
                commitments: commitmentsByID,
                workGraph: workGraph,
                estimates: estimatesByID
            )
            let evaluation = try evaluateProfile(
                scope: scope,
                selection: selection,
                itemsByID: itemsByID,
                resources: resources,
                horizon: horizon
            )
            profiles.append(evaluation.profile)
            bottlenecks.append(contentsOf: evaluation.bottlenecks)
        }
        return TemporalPressure(
            profiles: profiles,
            bottlenecks: Array(Set(bottlenecks)).sorted(by: Self.bottleneckOrder)
        )
    }

    private func selectWork(
        scope: PressureScope,
        commitments: [CommitmentID: ResolvedCommitment],
        workGraph: WorkGraph,
        estimates: [WorkItemID: DemandEstimate]
    ) throws -> ScopeSelection {
        let itemsByCommitment = Dictionary(grouping: workGraph.items) {
            $0.commitmentID
        }
        let itemsByID = Dictionary(uniqueKeysWithValues: workGraph.items.map {
            ($0.id, $0)
        })
        var minutesByID: [WorkItemID: Int] = [:]
        var missingDemandIDs = Set<WorkItemID>()
        var unknownTargetIDs = Set<CommitmentID>()
        var routineDayShortfalls: [RoutineDayShortfall] = []

        for commitment in commitments.values.sorted(by: { $0.id < $1.id }) {
            let items = itemsByCommitment[commitment.id, default: []]
                .sorted(by: PlanningWorkItem.planningOrder)
            if commitment.policy.strength == .required {
                // The work graph makes one item per occurrence of the deficit, so a required
                // Routine with fewer items lost them to RoutineOccurrenceDayFit: no day left
                // holds them at their length. Every scope plans required work whole, so every
                // scope reports it (2026-11-22).
                if case .routine = commitment.source,
                   case .occurrences(let count)? = commitment.coverage.desiredDeficit,
                   items.count < count.value {
                    routineDayShortfalls.append(RoutineDayShortfall(
                        commitmentID: commitment.id,
                        occurrences: try PlanningOccurrenceCount(count.value - items.count)
                    ))
                }
                includeFull(
                    items,
                    estimates: estimates,
                    minutesByID: &minutesByID,
                    missingDemandIDs: &missingDemandIDs
                )
                continue
            }

            let target: TargetAmount?
            switch (scope, commitment.policy.strength) {
            case (.committedMinimums, .intended):
                target = commitment.coverage.minimumDeficit
                if commitment.policy.allocationTarget.minimum != nil,
                   target == nil {
                    unknownTargetIDs.insert(commitment.id)
                }
            case (.desiredPlan, .intended), (.desiredPlan, .optional):
                target = commitment.coverage.desiredDeficit
                if commitment.policy.allocationTarget.desired != nil,
                   target == nil {
                    unknownTargetIDs.insert(commitment.id)
                }
            default:
                target = nil
            }
            guard let target else { continue }
            try includeTarget(
                target,
                commitment: commitment,
                items: items,
                itemsByID: itemsByID,
                estimates: estimates,
                minutesByID: &minutesByID,
                missingDemandIDs: &missingDemandIDs,
                unknownTargetIDs: &unknownTargetIDs,
                routineDayShortfalls: &routineDayShortfalls
            )
        }

        let selectedIDs = Set(minutesByID.keys).union(missingDemandIDs)
        let dependencyIDs = transitiveDependencies(
            of: selectedIDs,
            itemsByID: itemsByID
        )
        for id in dependencyIDs where !selectedIDs.contains(id) {
            guard let item = itemsByID[id] else {
                throw PlanningError.missingWorkItem(id)
            }
            includeFull(
                [item],
                estimates: estimates,
                minutesByID: &minutesByID,
                missingDemandIDs: &missingDemandIDs
            )
        }

        let selectedWorkIDs = Set(minutesByID.keys).union(missingDemandIDs)
        let work = try selectedWorkIDs.map { id -> ScopedWork in
            guard let item = itemsByID[id] else {
                throw PlanningError.missingWorkItem(id)
            }
            // Zero here is boundary geometry only. The typed completeness field
            // remains authoritative and prevents this unknown demand from being
            // interpreted as a factual zero-duration estimate.
            return ScopedWork(item: item, minutes: minutesByID[id, default: 0])
        }.sorted { $0.item.id < $1.item.id }
        return ScopeSelection(
            work: work,
            missingDemandIDs: missingDemandIDs.sorted(),
            unknownTargetCommitmentIDs: unknownTargetIDs.sorted(),
            routineDayShortfalls: routineDayShortfalls
        )
    }

    private func includeTarget(
        _ target: TargetAmount,
        commitment: ResolvedCommitment,
        items: [PlanningWorkItem],
        itemsByID: [WorkItemID: PlanningWorkItem],
        estimates: [WorkItemID: DemandEstimate],
        minutesByID: inout [WorkItemID: Int],
        missingDemandIDs: inout Set<WorkItemID>,
        unknownTargetIDs: inout Set<CommitmentID>,
        routineDayShortfalls: inout [RoutineDayShortfall]
    ) throws {
        switch target {
        case .occurrences(let count):
            guard count.value > 0 else { return }
            let selected = Array(items.prefix(count.value))
            if selected.count < count.value {
                // Only RoutineOccurrenceDayFit leaves a Routine short of its target,
                // and it does so because the rest have no day to go on.
                if case .routine = commitment.source {
                    routineDayShortfalls.append(RoutineDayShortfall(
                        commitmentID: commitment.id,
                        occurrences: try PlanningOccurrenceCount(count.value - selected.count)
                    ))
                } else {
                    unknownTargetIDs.insert(commitment.id)
                }
            }
            includeFull(
                selected,
                estimates: estimates,
                minutesByID: &minutesByID,
                missingDemandIDs: &missingDemandIDs
            )

        case .duration(let duration):
            var remaining = duration.minutes
            guard remaining > 0 else { return }
            var selectedMissing = false
            for item in items where remaining > 0 {
                guard let estimate = estimates[item.id] else {
                    missingDemandIDs.insert(item.id)
                    selectedMissing = true
                    continue
                }
                let full = estimate.durationForTemporalPressure.minutes
                let selectedMinutes: Int
                switch item.divisibility {
                case .atomic, .pieces:
                    selectedMinutes = full
                case .divisible:
                    selectedMinutes = min(full, remaining)
                }
                minutesByID[item.id] = max(
                    minutesByID[item.id, default: 0],
                    selectedMinutes
                )
                remaining = max(0, remaining - selectedMinutes)
            }
            if remaining > 0, !selectedMissing {
                unknownTargetIDs.insert(commitment.id)
            }
        }

        let selected = Set(minutesByID.keys).union(missingDemandIDs)
        let dependencies = transitiveDependencies(of: selected, itemsByID: itemsByID)
        for id in dependencies where !selected.contains(id) {
            guard let item = itemsByID[id] else {
                throw PlanningError.missingWorkItem(id)
            }
            includeFull(
                [item],
                estimates: estimates,
                minutesByID: &minutesByID,
                missingDemandIDs: &missingDemandIDs
            )
        }
    }

    private func includeFull(
        _ items: [PlanningWorkItem],
        estimates: [WorkItemID: DemandEstimate],
        minutesByID: inout [WorkItemID: Int],
        missingDemandIDs: inout Set<WorkItemID>
    ) {
        for item in items {
            guard let estimate = estimates[item.id] else {
                missingDemandIDs.insert(item.id)
                continue
            }
            minutesByID[item.id] = max(
                minutesByID[item.id, default: 0],
                estimate.durationForTemporalPressure.minutes
            )
        }
    }

    private func evaluateProfile(
        scope: PressureScope,
        selection: ScopeSelection,
        itemsByID: [WorkItemID: PlanningWorkItem],
        resources: ResourceModel,
        horizon: PlanningTimeInterval
    ) throws -> ProfileEvaluation {
        let workByID = Dictionary(uniqueKeysWithValues: selection.work.map {
            ($0.item.id, $0)
        })
        let geometries = Dictionary(uniqueKeysWithValues: try selection.work.map {
            ($0.item.id, try geometry(for: $0.item, horizon: horizon))
        })
        var points: [EvaluationPoint] = []

        let boundaryKeys = Set(geometries.values.map {
            BoundaryKey(boundary: $0.closure, kind: $0.kind)
        })
        for key in boundaryKeys.sorted(by: Self.boundaryKeyOrder) {
            let relevant = selection.work.filter {
                guard let geometry = geometries[$0.item.id] else { return false }
                return geometry.closure <= key.boundary
            }
            points.append(try point(
                boundary: key.boundary,
                kind: key.kind,
                work: relevant,
                geometries: geometries,
                resources: resources,
                horizon: horizon,
                capacityRange: (horizon.start, key.boundary)
            ))
        }

        points.append(try point(
            boundary: horizon.end,
            kind: .horizonEnd,
            work: selection.work,
            geometries: geometries,
            resources: resources,
            horizon: horizon,
            capacityRange: (horizon.start, horizon.end)
        ))

        for scoped in selection.work {
            guard let geometry = geometries[scoped.item.id] else { continue }
            let chainIDs = transitiveDependencies(
                of: [scoped.item.id],
                itemsByID: itemsByID
            ).union([scoped.item.id])
            let chain = chainIDs.compactMap { workByID[$0] }

            if scoped.item.executionConstraint.isWindowBound {
                points.append(try point(
                    boundary: geometry.closure,
                    kind: .validWindowClosure,
                    work: chain,
                    geometries: geometries,
                    resources: resources,
                    horizon: horizon,
                    capacityRange: (horizon.start, geometry.closure)
                ))
            }

            let chainMinutes = try sumMinutes(chain.map(\.minutes))
            if chainMinutes > 0 {
                let latestStart = max(
                    horizon.start,
                    geometry.closure.addingTimeInterval(
                        -Double(chainMinutes) * 60
                    )
                )
                points.append(try point(
                    boundary: latestStart,
                    kind: .latestFeasibleStart,
                    work: chain,
                    geometries: geometries,
                    resources: resources,
                    horizon: horizon,
                    capacityRange: (latestStart, geometry.closure)
                ))
            }

            let dependencyIDs = transitiveDependencies(
                of: scoped.item.dependencies,
                itemsByID: itemsByID
            ).union(scoped.item.dependencies)
            let dependencies = dependencyIDs.compactMap { workByID[$0] }
            if !dependencies.isEmpty {
                let boundary = max(
                    horizon.start,
                    geometry.closure.addingTimeInterval(
                        -Double(scoped.minutes) * 60
                    )
                )
                points.append(try point(
                    boundary: boundary,
                    kind: .dependencyBoundary,
                    work: dependencies,
                    geometries: geometries,
                    resources: resources,
                    horizon: horizon,
                    capacityRange: (horizon.start, boundary)
                ))
            }
        }

        let orderedPoints = Array(Set(points)).sorted(by: Self.pointOrder)
        let checkpoints = orderedPoints.map(\.checkpoint)
        let classified = orderedPoints.filter {
            $0.checkpoint.kind != .latestFeasibleStart
                && $0.checkpoint.cumulativeDemand.minutes > 0
        }
        let hasInfeasible = classified.contains { $0.checkpoint.slack.minutes < 0 }
        let isIncomplete = !selection.missingDemandIDs.isEmpty
            || !selection.unknownTargetCommitmentIDs.isEmpty
        let hasFragile = classified.contains { value in
            let demand = value.checkpoint.cumulativeDemand.minutes
            let reserve = demand / 4 + (demand.isMultiple(of: 4) ? 0 : 1)
            return value.checkpoint.slack.minutes >= 0
                && value.checkpoint.slack.minutes < reserve
        }
        let level: PressureLevel
        if hasInfeasible {
            level = .infeasible
        } else if isIncomplete || !selection.routineDayShortfalls.isEmpty || hasFragile {
            level = .atRisk
        } else {
            level = .normal
        }
        let completeness: PressureCompleteness = isIncomplete
            ? .incomplete(
                missingDemandWorkItemIDs: selection.missingDemandIDs,
                unknownTargetCommitmentIDs: selection.unknownTargetCommitmentIDs
            )
            : .complete
        let profile = PressureProfile(
            scope: scope,
            level: level,
            checkpoints: checkpoints,
            completeness: completeness,
            routineDayShortfalls: selection.routineDayShortfalls
        )
        let bottlenecks = classified.compactMap { value -> PressureBottleneck? in
            let demand = value.checkpoint.cumulativeDemand.minutes
            let reserve = demand / 4 + (demand.isMultiple(of: 4) ? 0 : 1)
            guard value.checkpoint.slack.minutes < reserve else { return nil }
            return PressureBottleneck(
                scope: scope,
                boundary: value.checkpoint.boundary,
                kind: value.checkpoint.kind,
                slack: value.checkpoint.slack,
                workItemIDs: value.checkpoint.workItemIDs
            )
        }
        return ProfileEvaluation(profile: profile, bottlenecks: bottlenecks)
    }

    private func point(
        boundary: Date,
        kind: PressureBoundaryKind,
        work: [ScopedWork],
        geometries: [WorkItemID: WorkGeometry],
        resources: ResourceModel,
        horizon: PlanningTimeInterval,
        capacityRange: (Date, Date)
    ) throws -> EvaluationPoint {
        let demand = try sumMinutes(work.map(\.minutes))
        let capacity = try capacityMinutes(
            for: work,
            geometries: geometries,
            resources: resources,
            horizon: horizon,
            range: capacityRange
        )
        return EvaluationPoint(checkpoint: try PressureCheckpoint(
            boundary: boundary,
            kind: kind,
            cumulativeDemand: PlanningDuration(minutes: demand),
            cumulativeCapacity: PlanningDuration(minutes: capacity),
            workItemIDs: work.map(\.item.id)
        ))
    }

    private func capacityMinutes(
        for work: [ScopedWork],
        geometries: [WorkItemID: WorkGeometry],
        resources: ResourceModel,
        horizon: PlanningTimeInterval,
        range: (Date, Date)
    ) throws -> Int {
        guard range.0 < range.1, !work.isEmpty else { return 0 }
        let rangeInterval = try PlanningTimeInterval(start: range.0, end: range.1)
        let allocatable = resources.windows.compactMap { window -> PlanningTimeInterval? in
            guard window.kind == .allocatable else { return nil }
            return try? window.interval.clipped(to: rangeInterval)
        }.compactMap { $0 }
        let eligible = work.flatMap { geometries[$0.item.id]?.eligibleIntervals ?? [] }
        guard !allocatable.isEmpty, !eligible.isEmpty else { return 0 }
        let intersections = try PlanningIntervalNormalizer.intersections(
            allocatable,
            eligible,
            within: horizon
        )
        return try sumMinutes(intersections.map(\.durationMinutes))
    }

    private func geometry(
        for item: PlanningWorkItem,
        horizon: PlanningTimeInterval
    ) throws -> WorkGeometry {
        switch item.executionConstraint {
        case .unconstrained:
            return WorkGeometry(
                closure: horizon.end,
                kind: .horizonEnd,
                eligibleIntervals: [horizon]
            )
        case .mustFinishBy(let deadline):
            let closure = min(max(deadline, horizon.start), horizon.end)
            let intervals = closure > horizon.start
                ? [try PlanningTimeInterval(start: horizon.start, end: closure)]
                : []
            return WorkGeometry(
                closure: closure,
                kind: .deadline,
                eligibleIntervals: intervals
            )
        case .mustFinishOnLocalDate(let deadline):
            let closure = min(max(deadline.exclusiveEnd, horizon.start), horizon.end)
            let intervals = closure > horizon.start
                ? [try PlanningTimeInterval(start: horizon.start, end: closure)]
                : []
            return WorkGeometry(
                closure: closure,
                kind: .deadline,
                eligibleIntervals: intervals
            )
        case .validWindow(let interval):
            let clipped = try interval.clipped(to: horizon)
            return WorkGeometry(
                closure: min(max(interval.end, horizon.start), horizon.end),
                kind: .validWindowClosure,
                eligibleIntervals: clipped.map { [$0] } ?? []
            )
        case .validWindows(let windows):
            let clipped = try windows.intervals.compactMap {
                try $0.clipped(to: horizon)
            }
            let closure = windows.intervals.map(\.end).max() ?? horizon.start
            return WorkGeometry(
                closure: min(max(closure, horizon.start), horizon.end),
                kind: .validWindowClosure,
                eligibleIntervals: clipped
            )
        }
    }

    private func transitiveDependencies(
        of roots: Set<WorkItemID>,
        itemsByID: [WorkItemID: PlanningWorkItem]
    ) -> Set<WorkItemID> {
        var result = Set<WorkItemID>()
        var pending = roots.sorted()
        while let id = pending.first {
            pending.removeFirst()
            guard let item = itemsByID[id] else { continue }
            for dependency in item.dependencies.sorted()
            where result.insert(dependency).inserted {
                pending.append(dependency)
                pending.sort()
            }
        }
        return result
    }

    private func validatedHorizon(
        snapshot: PlanningSnapshot,
        resources: ResourceModel
    ) throws -> PlanningTimeInterval {
        let horizon = try PlanningTimeInterval(
            start: snapshot.horizon.start,
            end: snapshot.horizon.end
        )
        guard horizon == resources.horizon else {
            throw PlanningError.inconsistentSnapshot("resourceHorizonMismatch")
        }
        return horizon
    }

    private func uniqueCommitments(
        _ commitments: [ResolvedCommitment]
    ) throws -> [CommitmentID: ResolvedCommitment] {
        var result: [CommitmentID: ResolvedCommitment] = [:]
        for commitment in commitments {
            guard result.updateValue(commitment, forKey: commitment.id) == nil else {
                throw PlanningError.inconsistentSnapshot("duplicateCommitmentID")
            }
        }
        return result
    }

    private func uniqueEstimates(
        _ estimates: [DemandEstimate],
        knownItemIDs: Set<WorkItemID>
    ) throws -> [WorkItemID: DemandEstimate] {
        var result: [WorkItemID: DemandEstimate] = [:]
        for estimate in estimates {
            guard knownItemIDs.contains(estimate.workItemID) else {
                throw PlanningError.missingWorkItem(estimate.workItemID)
            }
            guard result.updateValue(estimate, forKey: estimate.workItemID) == nil else {
                throw PlanningError.inconsistentSnapshot("duplicateDemandEstimate")
            }
        }
        return result
    }

    private func sumMinutes(_ values: [Int]) throws -> Int {
        try values.reduce(0) { total, value in
            let (result, overflow) = total.addingReportingOverflow(value)
            guard !overflow else { throw PlanningError.quantityOverflow }
            return result
        }
    }

    private static func boundaryKeyOrder(_ lhs: BoundaryKey, _ rhs: BoundaryKey) -> Bool {
        if lhs.boundary != rhs.boundary { return lhs.boundary < rhs.boundary }
        return boundaryRank(lhs.kind) < boundaryRank(rhs.kind)
    }

    private static func pointOrder(_ lhs: EvaluationPoint, _ rhs: EvaluationPoint) -> Bool {
        let left = lhs.checkpoint
        let right = rhs.checkpoint
        if left.boundary != right.boundary { return left.boundary < right.boundary }
        if left.kind != right.kind {
            return boundaryRank(left.kind) < boundaryRank(right.kind)
        }
        if left.workItemIDs != right.workItemIDs {
            return idListOrder(left.workItemIDs, right.workItemIDs)
        }
        if left.cumulativeDemand != right.cumulativeDemand {
            return left.cumulativeDemand < right.cumulativeDemand
        }
        return left.cumulativeCapacity < right.cumulativeCapacity
    }

    private static func bottleneckOrder(
        _ lhs: PressureBottleneck,
        _ rhs: PressureBottleneck
    ) -> Bool {
        if lhs.scope != rhs.scope { return scopeRank(lhs.scope) < scopeRank(rhs.scope) }
        if lhs.boundary != rhs.boundary { return lhs.boundary < rhs.boundary }
        if lhs.kind != rhs.kind {
            return boundaryRank(lhs.kind) < boundaryRank(rhs.kind)
        }
        return idListOrder(lhs.workItemIDs, rhs.workItemIDs)
    }

    private static func idListOrder(
        _ lhs: [WorkItemID],
        _ rhs: [WorkItemID]
    ) -> Bool {
        for (left, right) in zip(lhs, rhs) where left != right {
            return left < right
        }
        return lhs.count < rhs.count
    }

    private static func scopeRank(_ scope: PressureScope) -> Int {
        switch scope {
        case .requiredOnly: 0
        case .committedMinimums: 1
        case .desiredPlan: 2
        }
    }

    private static func boundaryRank(_ kind: PressureBoundaryKind) -> Int {
        switch kind {
        case .deadline: 0
        case .validWindowClosure: 1
        case .latestFeasibleStart: 2
        case .dependencyBoundary: 3
        case .horizonEnd: 4
        }
    }

    private static let scopeOrder: [PressureScope] = [
        .requiredOnly,
        .committedMinimums,
        .desiredPlan,
    ]
}

private extension ExecutionConstraint {
    var isWindowBound: Bool {
        switch self {
        case .validWindow, .validWindows: true
        case .unconstrained, .mustFinishBy, .mustFinishOnLocalDate: false
        }
    }
}

private struct ScopedWork: Equatable, Hashable {
    let item: PlanningWorkItem
    let minutes: Int
}

private struct ScopeSelection {
    let work: [ScopedWork]
    let missingDemandIDs: [WorkItemID]
    let unknownTargetCommitmentIDs: [CommitmentID]
    let routineDayShortfalls: [RoutineDayShortfall]
}

private struct WorkGeometry: Equatable, Hashable {
    let closure: Date
    let kind: PressureBoundaryKind
    let eligibleIntervals: [PlanningTimeInterval]
}

private struct BoundaryKey: Equatable, Hashable {
    let boundary: Date
    let kind: PressureBoundaryKind
}

private struct EvaluationPoint: Equatable, Hashable {
    let checkpoint: PressureCheckpoint
}

private struct ProfileEvaluation {
    let profile: PressureProfile
    let bottlenecks: [PressureBottleneck]
}
