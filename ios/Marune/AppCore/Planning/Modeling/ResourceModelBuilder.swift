import Foundation

protocol ResourceModelBuilding: Sendable {
    func build(from snapshot: PlanningSnapshot) throws -> ResourceModel
}

enum ResourceWindowNormalizer {
    /// Canonicalizes explicit facts only. It never creates the complement of
    /// Calendar occupancy as allocatable capacity.
    static func normalize(
        _ facts: [ResourceWindowFact],
        within horizon: PlanningTimeInterval
    ) throws -> [ResourceWindow] {
        let clipped = try facts.compactMap { fact -> ResourceWindowFact? in
            guard let interval = try fact.interval.clipped(to: horizon) else {
                return nil
            }
            return ResourceWindowFact(interval: interval, kind: fact.kind)
        }
        let boundaries = Array(Set(
            clipped.flatMap { [$0.interval.start, $0.interval.end] }
        )).sorted()
        guard boundaries.count >= 2 else { return [] }

        var partitions: [ResourceWindow] = []
        for index in 0 ..< boundaries.count - 1 {
            let start = boundaries[index]
            let end = boundaries[index + 1]
            guard start < end else { continue }
            let activeKinds = clipped.compactMap { fact -> ResourceWindowKind? in
                guard fact.interval.start < end,
                      fact.interval.end > start else { return nil }
                return fact.kind
            }
            guard let kind = activeKinds.max(by: {
                restrictionRank($0) < restrictionRank($1)
            }) else { continue }
            let interval = try PlanningTimeInterval(start: start, end: end)
            if let last = partitions.last,
               last.kind == kind,
               last.interval.end == interval.start {
                partitions[partitions.count - 1] = ResourceWindow(
                    interval: try PlanningTimeInterval(
                        start: last.interval.start,
                        end: interval.end
                    ),
                    kind: kind
                )
            } else {
                partitions.append(ResourceWindow(interval: interval, kind: kind))
            }
        }
        return partitions
    }

    private static func restrictionRank(_ kind: ResourceWindowKind) -> Int {
        switch kind {
        case .allocatable: 0
        case .protected: 1
        case .unavailable: 2
        }
    }
}

struct ResourceModelBuilder: ResourceModelBuilding, Sendable {
    private let calendar: Calendar

    init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    func build(from snapshot: PlanningSnapshot) throws -> ResourceModel {
        guard snapshot.horizon.start < snapshot.horizon.end else {
            throw PlanningError.invalidSnapshotHorizon
        }
        let horizon = try PlanningTimeInterval(
            start: snapshot.horizon.start,
            end: snapshot.horizon.end
        )
        let activeBlockIDs = Set(snapshot.executions.compactMap { execution in
            execution.hasActiveSession ? execution.scheduledBlockID : nil
        })

        var facts: [ResourceWindowFact] = []
        var existingBlocks: [ExistingBlockResource] = []
        let projectsByID = Dictionary(uniqueKeysWithValues: snapshot.projects.map { ($0.id, $0) })
        let stepsByID = Dictionary(uniqueKeysWithValues: snapshot.projectSteps.map { ($0.id, $0) })
        let standaloneByID = Dictionary(uniqueKeysWithValues:
            snapshot.standaloneWorkItems.map { ($0.id, $0) }
        )
        for block in snapshot.scheduledBlocks.sorted(by: Self.blockOrder) {
            guard block.planState == .planned,
                  let rawInterval = try? PlanningTimeInterval(
                      start: block.plannedStart,
                      end: block.plannedEnd
                  ),
                  let interval = try rawInterval.clipped(to: horizon) else {
                continue
            }
            let policy = policy(
                for: block,
                referenceNow: snapshot.capturedAt,
                activeBlockIDs: activeBlockIDs
            )
            existingBlocks.append(ExistingBlockResource(
                blockID: block.id,
                interval: interval,
                policy: policy,
                occupiesCapacity: block.blocksPlanning,
                executionConstraint: try executionConstraint(
                    for: block,
                    projectsByID: projectsByID,
                    stepsByID: stepsByID,
                    standaloneByID: standaloneByID
                ),
                routineID: block.kind == .routineOccurrence ? block.routineID : nil
            ))
            guard block.blocksPlanning else { continue }
            let kind = Self.scheduledBlockWindowKind(for: block)
            facts.append(ResourceWindowFact(interval: interval, kind: kind))
        }
        let projected = try RecurringTimePatternProjector().project(
            snapshot.recurringTimePatterns,
            within: horizon,
            calendar: calendar
        )
        var flexible: [FlexibleProtectedCapacity] = []
        var blockingRecurring: [RecurringPatternConstraint] = []
        for constraint in projected {
            if constraint.constraintKind == .flexibleProtected,
               let required = constraint.requiredProtectedMinutes {
                flexible.append(FlexibleProtectedCapacity(
                    patternID: constraint.patternID,
                    occurrenceDateKey: constraint.occurrenceDateKey,
                    window: constraint.interval,
                    requiredMinutes: required
                ))
            } else {
                blockingRecurring.append(constraint)
                let kind: ResourceWindowKind
                switch constraint.treatment {
                case .unavailable: kind = .unavailable
                case .protected: kind = .protected
                case .usualFixed, .usualShortenable, .usualFree, .usualBuffer:
                    // The projector leaves usual-week slots out.
                    throw PlanningError.internalInvariantViolation("usualWeekSlotProjected")
                }
                facts.append(ResourceWindowFact(interval: constraint.interval, kind: kind))
            }
        }
        return ResourceModel(
            horizon: horizon,
            windows: try ResourceWindowNormalizer.normalize(facts, within: horizon),
            existingBlocks: existingBlocks.sorted(by: Self.resourceOrder),
            flexibleProtectedCapacities: flexible.sorted {
                if $0.window.start != $1.window.start { return $0.window.start < $1.window.start }
                return $0.patternID.uuidString < $1.patternID.uuidString
            },
            routineLocalDays: try RoutineLocalDays(
                snapshot: snapshot,
                horizon: horizon,
                calendar: calendar
            ),
            blockingRecurringConstraints: blockingRecurring
        )
    }

    private func executionConstraint(
        for block: PlanningSnapshotScheduledBlock,
        projectsByID: [UUID: PlanningSnapshotProject],
        stepsByID: [UUID: PlanningSnapshotProjectStep],
        standaloneByID: [UUID: PlanningSnapshotStandaloneWorkItem]
    ) throws -> ExecutionConstraint {
        if block.kind == .routineOccurrence {
            // Decision 335: a moved occurrence stays in its Monday-first week.
            let week = MaruneWeekSemantics.interval(
                containing: block.plannedStart,
                calendar: calendar
            )
            return .validWindow(try PlanningTimeInterval(start: week.start, end: week.end))
        }
        guard block.kind == .projectStepWork,
              let workItemID = block.projectStepID else { return .unconstrained }
        if let projectID = block.projectID,
           let step = stepsByID[workItemID], step.projectID == projectID {
            return try Self.finiteWorkConstraint(
                deadline: step.deadline,
                projectDeadline: projectsByID[projectID]?.deadline
            )
        }
        if block.projectID == nil, let item = standaloneByID[workItemID] {
            return try Self.finiteWorkConstraint(deadline: item.deadline, projectDeadline: nil)
        }
        return .unconstrained
    }

    private static func finiteWorkConstraint(
        deadline: WorkItemDeadline,
        projectDeadline: Date?
    ) throws -> ExecutionConstraint {
        let item: ExecutionConstraint
        switch deadline.kind {
        case .none:
            item = .unconstrained
        case .exactDateTime:
            guard let exact = deadline.exactDate else {
                throw PlanningError.inconsistentSnapshot("invalidWorkItemDeadline")
            }
            item = .mustFinishBy(exact)
        case .dateOnly:
            guard let key = deadline.localDateKey,
                  let zone = deadline.timeZoneIdentifier,
                  let local = PlanningLocalDateDeadline(
                    localDateKey: key, timeZoneIdentifier: zone
                  ) else {
                throw PlanningError.inconsistentSnapshot("invalidWorkItemDeadline")
            }
            item = .mustFinishOnLocalDate(local)
        }
        guard let projectDeadline else { return item }
        switch item {
        case .unconstrained:
            return .mustFinishBy(projectDeadline)
        case .mustFinishBy(let exact):
            return .mustFinishBy(min(exact, projectDeadline))
        case .mustFinishOnLocalDate(let local):
            return projectDeadline < local.exclusiveEnd
                ? .mustFinishBy(projectDeadline) : item
        case .validWindow, .validWindows:
            throw PlanningError.inconsistentSnapshot("invalidFiniteWorkDeadlineConstraint")
        }
    }

    private func policy(
        for block: PlanningSnapshotScheduledBlock,
        referenceNow: Date,
        activeBlockIDs: Set<UUID>
    ) -> ExistingBlockPolicy {
        guard block.plannedStart >= referenceNow,
              block.plannedEnd > referenceNow,
              !activeBlockIDs.contains(block.id),
              block.kind != .appleFixed,
              block.approvalSource != .calendarImport,
              !block.isUserLocked,
              block.constraint == .flexible,
              Self.scheduledBlockWindowKind(for: block) != .protected,
              block.blocksPlanning else {
            return .immutable
        }
        switch block.approvalSource {
        case .directUser:
            return .userAdjustable
        case .planningProposal:
            switch block.kind {
            case .projectStepWork, .routineOccurrence, .flexibleWork:
                return .systemMovable(cost: .low)
            case .maruneFixed:
                return .systemMovable(cost: .medium)
            default:
                return .immutable
            }
        case .calendarImport:
            return .immutable
        }
    }

    static func scheduledBlockWindowKind(
        for block: PlanningSnapshotScheduledBlock
    ) -> ResourceWindowKind {
        block.constraint == .protected || protectedKinds.contains(block.kind)
            ? .protected : .unavailable
    }

    private static func blockOrder(
        _ lhs: PlanningSnapshotScheduledBlock,
        _ rhs: PlanningSnapshotScheduledBlock
    ) -> Bool {
        if lhs.plannedStart != rhs.plannedStart {
            return lhs.plannedStart < rhs.plannedStart
        }
        if lhs.plannedEnd != rhs.plannedEnd { return lhs.plannedEnd < rhs.plannedEnd }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func resourceOrder(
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

    private static let protectedKinds: Set<ScheduledBlockKind> = [
        .sleep,
        .meal,
        .transit,
        .lifeMaintenance,
        .recovery,
        .intentionalBuffer,
    ]
}
