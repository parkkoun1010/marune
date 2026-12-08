import Foundation

protocol WorkGraphResolving: Sendable {
    func resolve(
        snapshot: PlanningSnapshot,
        commitments: [ResolvedCommitment]
    ) throws -> WorkGraph
}

/// Converts only explicit snapshot facts into deterministic work nodes.
/// Project sort order is not dependency evidence, and no implicit work item is
/// manufactured for commitments without a supported production source.
struct WorkGraphResolver: WorkGraphResolving, Sendable {
    private let calendar: Calendar

    init(calendar: Calendar) {
        self.calendar = calendar
    }

    func resolve(
        snapshot: PlanningSnapshot,
        commitments: [ResolvedCommitment]
    ) throws -> WorkGraph {
        try validate(snapshot: snapshot, commitments: commitments)
        let commitmentsBySource = Dictionary(
            uniqueKeysWithValues: commitments.map { ($0.source, $0) }
        )
        let projectsByID = Dictionary(
            uniqueKeysWithValues: snapshot.projects.map { ($0.id, $0) }
        )
        let routinesByID = Dictionary(
            uniqueKeysWithValues: snapshot.routines.map { ($0.id, $0) }
        )
        // A task's pieces placed later this week hold its time, or part of it (S11).
        let placed = TaskWorkState.placedMinutes(in: snapshot)
        /// What is left to place of a task's time, nil when its pieces already hold it, and 0 when
        /// its demand is not known (it enters with none and is named).
        func rest(
            of id: UUID,
            status: WorkItemStatus,
            estimatedMinutes: Int?,
            hasPartialRecord: Bool,
            hasDonePiece: Bool
        ) -> Int? {
            let demand = TaskWorkState.demand(
                workItemID: id,
                isBegun: TaskWorkState.isBegun(
                    workItemID: id,
                    status: status,
                    hasPartialRecord: hasPartialRecord,
                    hasDonePiece: hasDonePiece,
                    executions: snapshot.executions
                ),
                estimatedMinutes: estimatedMinutes,
                snapshot: snapshot
            )
            let placedMinutes = placed[id, default: 0]
            guard !TaskWorkState.isCovered(demand: demand, placedMinutes: placedMinutes) else { return nil }
            return (demand ?? 0) - placedMinutes
        }

        // A task enters when it joins the week (step 1, plan §2.3): under a level of its own, else
        // under its project. A project with a goal of hours from 목표 수정 still takes every
        // remaining task.
        let joinedTaskIDs = Set(try WeeklyLevelResolver().resolve(
            try WeeklyLevelInput(snapshot: snapshot, calendar: calendar)
        ).compactMap { level -> UUID? in
            guard case .workItem(let id) = level.source, level.level != .rest else { return nil }
            return id
        })

        var items: [PlanningWorkItem] = []
        for step in snapshot.projectSteps.sorted(by: Self.stepOrder) {
            // Only the weekly plan's projects put their steps in the graph, and a 보류 one its value
            // for this week wakes (S8). The snapshot also holds the one 보류 project an explicit
            // 시간 잡기 names, which is not one of them even when it is stored active and at rest.
            guard let project = projectsByID[step.projectID],
                  project.classification.isInWeeklyPlan
                    || snapshot.wakes(.project(projectID: project.id)),
                  // A step on hold (stored 막힘 or 제외) puts nothing in the graph, and neither
                  // does an 일정 that + 일정 made, whose block is all there is to it (2026-11-23).
                  step.isRemainingTask else {
                continue
            }
            let projectCommitment = commitmentsBySource[.project(projectID: project.id)]
            let commitment: ResolvedCommitment
            if let own = commitmentsBySource[.workItem(workItemID: step.id)]
                ?? commitmentsBySource[.projectStep(projectStepID: step.id)] {
                commitment = own
            } else if let projectCommitment,
                      projectCommitment.policy.allocationTarget != .none
                        || joinedTaskIDs.contains(step.id) {
                commitment = projectCommitment
            } else {
                continue
            }
            // A step whose pieces later this week already hold its time is not asked for again;
            // one they hold in part asks for the rest.
            guard let rest = rest(
                of: step.id,
                status: step.status,
                estimatedMinutes: step.estimatedMinutes,
                hasPartialRecord: step.hasPartialRecord,
                hasDonePiece: step.hasDonePiece
            ) else { continue }

            let originalID = Self.projectStepID(step.id)
            items.append(PlanningWorkItem(
                id: originalID,
                commitmentID: commitment.id,
                source: .projectStep(projectID: project.id, stepID: step.id),
                kind: .normal,
                dependencies: [],
                // A task of an hour or more may go in pieces (박건, 2026-11-25); a shorter one goes
                // whole.
                divisibility: TaskPieces.divisibility(minutes: rest),
                executionConstraint: try Self.constraint(
                    for: step.deadline,
                    projectDeadline: project.deadline
                ),
                listOrder: step.sortOrder
            ))
        }

        for item in snapshot.standaloneWorkItems.sorted(by: Self.standaloneOrder) {
            guard let commitment = commitmentsBySource[.workItem(workItemID: item.id)],
                  item.isRemainingTask,
                  let rest = rest(
                      of: item.id,
                      status: item.status,
                      estimatedMinutes: item.estimatedMinutes,
                      hasPartialRecord: item.hasPartialRecord,
                      hasDonePiece: item.hasDonePiece
                  ) else {
                continue
            }
            items.append(PlanningWorkItem(
                id: Self.standaloneWorkItemID(item.id),
                commitmentID: commitment.id,
                source: .standaloneWorkItem(
                    workItemID: item.id,
                    lifeAreaID: item.lifeAreaID
                ),
                kind: .normal,
                dependencies: [],
                divisibility: TaskPieces.divisibility(minutes: rest),
                executionConstraint: try Self.constraint(for: item.deadline),
                listOrder: item.sortOrder
            ))
        }

        for commitment in commitments.sorted(by: { $0.id < $1.id }) {
            guard case .routine(let routineID) = commitment.source,
                  routinesByID[routineID] != nil else { continue }
            let remaining = try remainingRoutineOccurrences(commitment)
            guard remaining > 0 else { continue }
            let week = MaruneWeekSemantics.interval(
                containing: snapshot.capturedAt,
                calendar: calendar
            )
            let start = max(week.start, snapshot.horizon.start)
            let end = min(week.end, snapshot.horizon.end)
            guard start < end else { continue }
            let interval = try PlanningTimeInterval(start: start, end: end)
            let identity = RoutineWeekIdentity(
                weekStart: week.start,
                calendar: calendar
            )
            for ordinal in 1 ... remaining {
                items.append(PlanningWorkItem(
                    id: Self.routineOccurrenceID(
                        routineID: routineID,
                        weekIdentity: identity,
                        ordinal: ordinal
                    ),
                    commitmentID: commitment.id,
                    source: .routineOccurrence(
                        routineID: routineID,
                        weekIdentity: identity,
                        ordinal: ordinal
                    ),
                    kind: .normal,
                    dependencies: [],
                    divisibility: .atomic,
                    executionConstraint: .validWindow(interval)
                ))
            }
        }
        return try WorkGraph(items: items)
    }

    private func remainingRoutineOccurrences(
        _ commitment: ResolvedCommitment
    ) throws -> Int {
        guard let desired = commitment.policy.allocationTarget.desired else {
            return 0
        }
        guard case .occurrences = desired else {
            // No duration-to-occurrence conversion is evidenced by V1 schema.
            return 0
        }
        guard let deficit = commitment.coverage.desiredDeficit else {
            return 0
        }
        guard case .occurrences(let count) = deficit else {
            throw PlanningError.inconsistentSnapshot("routineDeficitKindMismatch")
        }
        guard count.value <= 7 else {
            throw PlanningError.inconsistentSnapshot("routineWeeklyDeficitExceedsSeven")
        }
        return count.value
    }

    private func validate(
        snapshot: PlanningSnapshot,
        commitments: [ResolvedCommitment]
    ) throws {
        try requireUnique(snapshot.projects.map(\.id), label: "duplicateProjectID")
        try requireUnique(snapshot.projectSteps.map(\.id), label: "duplicateProjectStepID")
        try requireUnique(snapshot.standaloneWorkItems.map(\.id), label: "duplicateWorkItemID")
        try requireUnique(snapshot.routines.map(\.id), label: "duplicateRoutineID")
        try requireUnique(commitments.map(\.id), label: "duplicateCommitmentID")
        try requireUnique(commitments.map(\.source), label: "duplicateCommitmentSource")
        let projectIDs = Set(snapshot.projects.map(\.id))
        guard snapshot.projectSteps.allSatisfy({ projectIDs.contains($0.projectID) }) else {
            throw PlanningError.inconsistentSnapshot("projectStepMissingProject")
        }
        for commitment in commitments {
            switch commitment.source {
            case .lifeArea:
                throw PlanningError.missingCommitmentSource(commitment.id)
            case .project(let id) where !projectIDs.contains(id):
                throw PlanningError.missingCommitmentSource(commitment.id)
            case .projectStep(let id) where !snapshot.projectSteps.contains(where: { $0.id == id }):
                throw PlanningError.missingCommitmentSource(commitment.id)
            case .workItem(let id) where
                !snapshot.standaloneWorkItems.contains(where: { $0.id == id })
                    && !snapshot.projectSteps.contains(where: { $0.id == id }):
                throw PlanningError.missingCommitmentSource(commitment.id)
            case .routine(let id) where !snapshot.routines.contains(where: { $0.id == id }):
                throw PlanningError.missingCommitmentSource(commitment.id)
            default:
                break
            }
        }
    }

    private func requireUnique<Value: Hashable>(
        _ values: [Value],
        label: String
    ) throws {
        guard Set(values).count == values.count else {
            throw PlanningError.inconsistentSnapshot(label)
        }
    }

    private static func projectStepID(_ id: UUID) -> WorkItemID {
        WorkItemID(rawValue: "project-step:\(id.uuidString.lowercased())")
    }

    private static func standaloneWorkItemID(_ id: UUID) -> WorkItemID {
        WorkItemID(rawValue: "work-item:\(id.uuidString.lowercased())")
    }

    static func constraint(
        for deadline: WorkItemDeadline
    ) throws -> ExecutionConstraint {
        switch deadline.kind {
        case .exactDateTime:
            guard let exactDate = deadline.exactDate,
                  deadline.isValidShape else {
                throw PlanningError.inconsistentSnapshot("invalidWorkItemDeadline")
            }
            return .mustFinishBy(exactDate)
        case .dateOnly:
            guard let localDateKey = deadline.localDateKey,
                  let timeZoneIdentifier = deadline.timeZoneIdentifier,
                  let localDeadline = PlanningLocalDateDeadline(
                    localDateKey: localDateKey,
                    timeZoneIdentifier: timeZoneIdentifier
                  ) else {
                throw PlanningError.inconsistentSnapshot("invalidWorkItemDeadline")
            }
            return .mustFinishOnLocalDate(localDeadline)
        case .none:
            return .unconstrained
        }
    }

    /// A Project-linked WorkItem must satisfy both its own typed deadline and
    /// its parent Project deadline. The earlier temporal boundary wins. A
    /// date-only boundary remains date-only instead of being coerced to 23:59.
    static func constraint(
        for deadline: WorkItemDeadline,
        projectDeadline: Date?
    ) throws -> ExecutionConstraint {
        let itemConstraint = try constraint(for: deadline)
        guard let projectDeadline else { return itemConstraint }
        switch itemConstraint {
        case .unconstrained:
            return .mustFinishBy(projectDeadline)
        case .mustFinishBy(let itemDeadline):
            return .mustFinishBy(min(itemDeadline, projectDeadline))
        case .mustFinishOnLocalDate(let localDeadline):
            return projectDeadline < localDeadline.exclusiveEnd
                ? .mustFinishBy(projectDeadline)
                : itemConstraint
        case .validWindow, .validWindows:
            throw PlanningError.inconsistentSnapshot(
                "invalidFiniteWorkDeadlineConstraint"
            )
        }
    }

    private static func routineOccurrenceID(
        routineID: UUID,
        weekIdentity: RoutineWeekIdentity,
        ordinal: Int
    ) -> WorkItemID {
        WorkItemID(rawValue: [
            "routine-occurrence",
            routineID.uuidString.lowercased(),
            weekIdentity.localMondayDateKey.canonicalValue,
            weekIdentity.timeZoneIdentifier,
            weekIdentity.calendarIdentifier,
            String(ordinal),
        ].joined(separator: ":"))
    }

    private static func stepOrder(
        _ lhs: PlanningSnapshotProjectStep,
        _ rhs: PlanningSnapshotProjectStep
    ) -> Bool {
        if lhs.projectID != rhs.projectID {
            return lhs.projectID.uuidString < rhs.projectID.uuidString
        }
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func standaloneOrder(
        _ lhs: PlanningSnapshotStandaloneWorkItem,
        _ rhs: PlanningSnapshotStandaloneWorkItem
    ) -> Bool {
        if lhs.lifeAreaID != rhs.lifeAreaID {
            return lhs.lifeAreaID.uuidString < rhs.lifeAreaID.uuidString
        }
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
