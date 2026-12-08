import Foundation

struct CurrentPlanHealthEvaluator: CurrentPlanHealthEvaluating, Sendable {
    func evaluate(
        snapshot: PlanningSnapshot,
        context: PlanningContext,
        observations: PlanExecutionObservationSet,
        asOf: Date
    ) throws -> CurrentPlanHealth {
        try Self.validateFreshness(
            snapshot: snapshot,
            context: context,
            observations: observations,
            asOf: asOf
        )

        let blocks = snapshot.scheduledBlocks.sorted(by: Self.blockOrder)
        let planBlocks = blocks.filter { Self.isFutureApprovedPlan($0, asOf: asOf) }
        let planIDs = Set(planBlocks.map(\.id))
        let policyByID = Dictionary(uniqueKeysWithValues:
            context.resources.existingBlocks.map { ($0.blockID, $0.policy) }
        )
        var issues: [CurrentPlanIssue] = []

        for (index, block) in planBlocks.enumerated() {
            guard let interval = try? Self.interval(block) else {
                throw PlanningError.inconsistentSnapshot("invalidFuturePlanInterval")
            }
            for other in blocks where other.id != block.id
                && other.planState == .planned
                && other.blocksPlanning
                && other.plannedEnd > asOf {
                if planIDs.contains(other.id),
                   let otherIndex = planBlocks.firstIndex(where: { $0.id == other.id }),
                   otherIndex <= index {
                    continue
                }
                let otherInterval = try Self.interval(other)
                guard PlacementIntervalGeometry.overlaps(interval, otherInterval) else {
                    continue
                }
                // Nothing a plan may change can clear an overlap of two
                // immutable blocks, so it asks for no adjustment.
                guard policyByID[block.id] != .immutable || policyByID[other.id] != .immutable else {
                    continue
                }
                let overlap = try PlanningTimeInterval(
                    start: max(max(interval.start, otherInterval.start), asOf),
                    end: min(interval.end, otherInterval.end)
                )
                issues.append(.futureUnavailableConflict(
                    blockID: block.id,
                    conflictingBlockID: other.id,
                    overlap: overlap
                ))
            }
            if case .systemMovable = policyByID[block.id] {
                for constraint in context.resources.blockingRecurringConstraints
                where PlacementIntervalGeometry.overlaps(interval, constraint.interval) {
                    issues.append(.futureRecurringConflict(
                        blockID: block.id,
                        patternID: constraint.patternID,
                        overlap: try PlanningTimeInterval(
                            start: max(max(interval.start, constraint.interval.start), asOf),
                            end: min(interval.end, constraint.interval.end)
                        )
                    ))
                }
            }
        }

        try Self.validateCoveredWorkConstraints(
            planBlocks: planBlocks,
            snapshot: snapshot,
            context: context,
            issues: &issues
        )

        let assignments = try Self.assignWorkItems(
            planBlocks: planBlocks,
            snapshot: snapshot,
            context: context,
            issues: &issues
        )
        try Self.validateDependencies(
            assignments: assignments,
            blocks: planBlocks,
            context: context,
            issues: &issues
        )
        Self.validateOngoing(
            observations: observations.observations,
            planBlocks: planBlocks,
            asOf: asOf,
            issues: &issues
        )

        return CurrentPlanHealth(
            basedOnRevision: context.revision,
            evaluatedAsOf: asOf,
            issues: issues
        )
    }

    private static func validateCoveredWorkConstraints(
        planBlocks: [PlanningSnapshotScheduledBlock],
        snapshot: PlanningSnapshot,
        context: PlanningContext,
        issues: inout [CurrentPlanIssue]
    ) throws {
        let resourcesByID = Dictionary(uniqueKeysWithValues:
            context.resources.existingBlocks.map { ($0.blockID, $0) }
        )
        for block in planBlocks {
            guard requiresExecutableSource(block),
                  sourceCandidates(for: block, items: context.workGraph.items).isEmpty,
                  sourceExists(for: block, snapshot: snapshot),
                  let resource = resourcesByID[block.id],
                  let workItemID = workItemID(for: block) else { continue }
            let interval = try Self.interval(block)
            guard !resource.executionConstraint.allows(interval) else { continue }
            issues.append(.coveredWorkOutsideValidExecutionWindow(
                blockID: block.id,
                workItemID: workItemID,
                commitmentID: commitmentID(for: block, context: context)
            ))
        }
    }

    private static func workItemID(
        for block: PlanningSnapshotScheduledBlock
    ) -> WorkItemID? {
        guard block.kind == .projectStepWork,
              let id = block.projectStepID else { return nil }
        return WorkItemID(rawValue: block.projectID == nil
            ? "work-item:\(id.uuidString.lowercased())"
            : "project-step:\(id.uuidString.lowercased())")
    }

    private static func commitmentID(
        for block: PlanningSnapshotScheduledBlock,
        context: PlanningContext
    ) -> CommitmentID? {
        guard let workItemID = block.projectStepID else { return nil }
        let directSources: [CommitmentSource] = [
            .workItem(workItemID: workItemID),
            .projectStep(projectStepID: workItemID),
        ]
        for source in directSources {
            if let commitment = context.commitments.first(where: { $0.source == source }) {
                return commitment.id
            }
        }
        guard let projectID = block.projectID else { return nil }
        return context.commitments.first {
            $0.source == .project(projectID: projectID)
        }?.id
    }

    private static func validateFreshness(
        snapshot: PlanningSnapshot,
        context: PlanningContext,
        observations: PlanExecutionObservationSet,
        asOf: Date
    ) throws {
        guard snapshot.revision == context.revision,
              observations.revision == context.revision,
              snapshot.capturedAt == context.now,
              context.now == asOf,
              observations.asOf == asOf,
              observations.observations.allSatisfy({ $0.observedAsOf == asOf }) else {
            throw PlanningError.inconsistentSnapshot("replanNeedFreshnessMismatch")
        }
        let blockIDs = Set(snapshot.scheduledBlocks.map(\.id))
        guard Set(observations.observations.map(\.scheduledBlockID)).count
                == observations.observations.count,
              observations.observations.allSatisfy({ blockIDs.contains($0.scheduledBlockID) }) else {
            throw PlanningError.inconsistentSnapshot("replanNeedObservationMismatch")
        }
    }

    private static func assignWorkItems(
        planBlocks: [PlanningSnapshotScheduledBlock],
        snapshot: PlanningSnapshot,
        context: PlanningContext,
        issues: inout [CurrentPlanIssue]
    ) throws -> [UUID: WorkItemID] {
        var result: [UUID: WorkItemID] = [:]
        for block in planBlocks {
            let candidates = sourceCandidates(for: block, items: context.workGraph.items)
            guard Self.requiresExecutableSource(block) else { continue }
            guard !candidates.isEmpty else {
                if !Self.sourceExists(for: block, snapshot: snapshot) {
                    issues.append(.sourceNoLongerExecutable(blockID: block.id))
                }
                continue
            }
            let interval = try Self.interval(block)
            let containing = try candidates.filter { item in
                try PlacementIntervalGeometry.validIntervals(
                    for: item,
                    horizon: context.resources.horizon
                ).contains { PlacementIntervalGeometry.contains($0, interval) }
            }
            guard let selected = (containing.isEmpty ? candidates : containing)
                .sorted(by: Self.workItemOrder)
                .first else {
                throw PlanningError.internalInvariantViolation("emptyWorkItemAssignment")
            }
            result[block.id] = selected.id
            if containing.isEmpty {
                issues.append(.outsideValidExecutionWindow(
                    blockID: block.id,
                    workItemID: selected.id
                ))
            }
        }
        return result
    }

    private static func validateDependencies(
        assignments: [UUID: WorkItemID],
        blocks: [PlanningSnapshotScheduledBlock],
        context: PlanningContext,
        issues: inout [CurrentPlanIssue]
    ) throws {
        let items = Dictionary(uniqueKeysWithValues: context.workGraph.items.map {
            ($0.id, $0)
        })
        let blocksByID = Dictionary(uniqueKeysWithValues: blocks.map { ($0.id, $0) })
        let assignedBlocks = Dictionary(grouping: assignments.keys) { assignments[$0]! }

        for (blockID, itemID) in assignments.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            guard let item = items[itemID], let block = blocksByID[blockID] else {
                throw PlanningError.missingWorkItem(itemID)
            }
            for dependencyID in item.dependencies.sorted() {
                let satisfied = assignedBlocks[dependencyID, default: []].contains { dependencyBlockID in
                    guard let dependencyBlock = blocksByID[dependencyBlockID] else { return false }
                    return dependencyBlock.plannedEnd <= block.plannedStart
                }
                if !satisfied {
                    issues.append(.dependencyViolation(
                        blockID: blockID,
                        workItemID: itemID,
                        dependencyID: dependencyID
                    ))
                }
            }
        }
    }

    private static func validateOngoing(
        observations: [PlanExecutionObservation],
        planBlocks: [PlanningSnapshotScheduledBlock],
        asOf: Date,
        issues: inout [CurrentPlanIssue]
    ) {
        let ongoingIDs = observations.compactMap { observation -> UUID? in
            guard case .observed(let evidence) = observation.executionEvidence,
                  evidence.isOngoing else { return nil }
            return observation.scheduledBlockID
        }.sorted { $0.uuidString < $1.uuidString }
        for ongoingID in ongoingIDs {
            for block in planBlocks where block.id != ongoingID
                && block.plannedStart <= asOf
                && asOf < block.plannedEnd {
                issues.append(.ongoingExecutionOverlap(
                    ongoingBlockID: ongoingID,
                    futureBlockID: block.id
                ))
            }
        }
    }

    private static func sourceCandidates(
        for block: PlanningSnapshotScheduledBlock,
        items: [PlanningWorkItem]
    ) -> [PlanningWorkItem] {
        switch block.kind {
        case .projectStepWork:
            guard let stepID = block.projectStepID else { return [] }
            if block.projectID == nil {
                return items.filter { item in
                    guard case .standaloneWorkItem(let workItemID, let lifeAreaID) = item.source,
                          workItemID == stepID else { return false }
                    return block.lifeAreaID == nil || block.lifeAreaID == lifeAreaID
                }
            }
            let projectID = block.projectID!
            return items.filter { item in
                switch item.source {
                case .projectStep(let itemProjectID, let itemStepID),
                     .projectStepUnblock(let itemProjectID, let itemStepID):
                    itemProjectID == projectID && itemStepID == stepID
                default:
                    false
                }
            }
        case .routineOccurrence:
            guard let routineID = block.routineID else { return [] }
            return items.filter { item in
                guard case .routineOccurrence(let itemRoutineID, _, _) = item.source else {
                    return false
                }
                return itemRoutineID == routineID
            }
        default:
            return []
        }
    }

    private static func requiresExecutableSource(
        _ block: PlanningSnapshotScheduledBlock
    ) -> Bool {
        block.kind == .projectStepWork || block.kind == .routineOccurrence
    }

    private static func sourceExists(
        for block: PlanningSnapshotScheduledBlock,
        snapshot: PlanningSnapshot
    ) -> Bool {
        switch block.kind {
        case .projectStepWork:
            guard let stepID = block.projectStepID else { return false }
            if block.projectID == nil {
                guard let item = snapshot.standaloneWorkItems.first(where: {
                    $0.id == stepID
                }), item.status.isRemaining,
                snapshot.lifeAreas.contains(where: { $0.id == item.lifeAreaID }) else {
                    return false
                }
                return block.lifeAreaID == nil || block.lifeAreaID == item.lifeAreaID
            }
            let projectID = block.projectID!
            // A 보류 project its value for this week wakes is in this week's plan (S8).
            guard
                  snapshot.projects.contains(where: {
                      $0.id == projectID
                          && ($0.status == .active || snapshot.wakes(.project(projectID: projectID)))
                  }),
                  let step = snapshot.projectSteps.first(where: {
                      $0.id == stepID && $0.projectID == projectID
                  }) else { return false }
            return step.status.isRemaining
        case .routineOccurrence:
            guard let routineID = block.routineID else { return false }
            return snapshot.routines.contains { $0.id == routineID }
        default:
            return true
        }
    }

    private static func isFutureApprovedPlan(
        _ block: PlanningSnapshotScheduledBlock,
        asOf: Date
    ) -> Bool {
        block.planState == .planned
            && block.approvalSource != .calendarImport
            && block.kind != .appleFixed
            && block.plannedEnd > asOf
            && block.blocksPlanning
    }

    private static func interval(
        _ block: PlanningSnapshotScheduledBlock
    ) throws -> PlanningTimeInterval {
        try PlanningTimeInterval(start: block.plannedStart, end: block.plannedEnd)
    }

    private static func workItemOrder(_ lhs: PlanningWorkItem, _ rhs: PlanningWorkItem) -> Bool {
        if lhs.kind != rhs.kind { return lhs.kind == .normal }
        return lhs.id < rhs.id
    }

    private static func blockOrder(
        _ lhs: PlanningSnapshotScheduledBlock,
        _ rhs: PlanningSnapshotScheduledBlock
    ) -> Bool {
        if lhs.plannedStart != rhs.plannedStart { return lhs.plannedStart < rhs.plannedStart }
        if lhs.plannedEnd != rhs.plannedEnd { return lhs.plannedEnd < rhs.plannedEnd }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
