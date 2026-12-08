import Foundation

struct CommitmentResolver: Sendable {
    private let calendar: Calendar

    init(calendar: Calendar) {
        self.calendar = calendar
    }

    func resolve(snapshot: PlanningSnapshot) throws -> [ResolvedCommitment] {
        let intentsBySource = Dictionary(grouping: snapshot.intentInputs) {
            $0.commitmentSource
        }
        let activeLifeAreaIDs = Set(snapshot.lifeAreas.map(\.id))
        for source in intentsBySource.keys {
            if case .lifeArea(let areaID) = source,
               !activeLifeAreaIDs.contains(areaID) {
                throw PlanningError.missingCommitmentSource(
                    Self.commitmentID(for: source)
                )
            }
        }
        var projectByID: [UUID: PlanningSnapshotProject] = [:]
        for project in snapshot.projects {
            guard projectByID.updateValue(project, forKey: project.id) == nil else {
                throw PlanningError.inconsistentSnapshot("duplicateProjectID")
            }
        }
        var routineByID: [UUID: PlanningSnapshotRoutine] = [:]
        for routine in snapshot.routines {
            guard routineByID.updateValue(routine, forKey: routine.id) == nil else {
                throw PlanningError.inconsistentSnapshot("duplicateRoutineID")
            }
        }
        let stepByID = Dictionary(uniqueKeysWithValues:
            snapshot.projectSteps.map { ($0.id, $0) }
        )
        let standaloneByID = Dictionary(uniqueKeysWithValues:
            snapshot.standaloneWorkItems.map { ($0.id, $0) }
        )
        let weekLevels = Dictionary(uniqueKeysWithValues: try WeeklyLevelResolver().resolve(
            try WeeklyLevelInput(snapshot: snapshot, calendar: calendar)
        ).map { ($0.source, $0) })
        let ownLevelTaskIDs = Self.tasksWithTheirOwnLevel(snapshot: snapshot, levels: weekLevels)
        let carryingProjectIDs = Self.projectsCarryingTasks(
            snapshot: snapshot, levels: weekLevels, ownLevelTaskIDs: ownLevelTaskIDs
        )

        var sources = Set(intentsBySource.keys.filter {
            if case .lifeArea = $0 { return false }
            return true
        })
        sources.formUnion(snapshot.routines.map { .routine(routineID: $0.id) })
        sources.formUnion(ownLevelTaskIDs.map { .workItem(workItemID: $0) })
        sources.formUnion(carryingProjectIDs.map { .project(projectID: $0) })

        var resolved: [ResolvedCommitment] = []
        for source in sources.sorted(by: Self.sourceOrder) {
            let inputs = intentsBySource[source, default: []]
            let selected = try selectIntent(inputs: inputs, source: source, snapshot: snapshot)
            let storedRow = inputs.first { $0.scope == .persistent }
            let policy: CommitmentPolicy
            let intentSource: CommitmentIntentSource
            switch source {
            case .routine(let routineID):
                guard routineByID[routineID] != nil, let level = weekLevels[source] else {
                    throw PlanningError.missingCommitmentSource(Self.commitmentID(for: source))
                }
                guard let value = try routinePolicy(
                    level,
                    weekRow: level.origin == .thisWeek ? selected : nil,
                    storedRow: storedRow
                ) else { continue }
                policy = value
                intentSource = Self.intentSource(level.origin, selected: selected, routine: true)

            case .project(let projectID):
                guard projectByID[projectID] != nil else {
                    throw PlanningError.missingCommitmentSource(Self.commitmentID(for: source))
                }
                // A goal of hours from 목표 수정 keeps its own path until its week ends: its target
                // as stored, and every remaining task of the project as its work.
                if let selected, WeeklyLevelResolver.hasAmount(selected) {
                    policy = selected.policy
                    intentSource = selected.intentSource
                } else if carryingProjectIDs.contains(projectID), let level = weekLevels[source],
                          let direction = Self.direction(level, weekRow: selected, storedRow: storedRow) {
                    // The project carries its tasks that joined at its level; their demand becomes
                    // its target after estimation (`WeeklyTargetOverlay`).
                    policy = CommitmentPolicy(
                        strength: direction.strength, role: direction.role,
                        horizon: .weekly, allocationTarget: .none
                    )
                    intentSource = Self.intentSource(level.origin, selected: selected, routine: false)
                } else {
                    continue
                }

            case .workItem(let workItemID):
                guard standaloneByID[workItemID] != nil || stepByID[workItemID] != nil else {
                    throw PlanningError.missingCommitmentSource(Self.commitmentID(for: source))
                }
                guard ownLevelTaskIDs.contains(workItemID), let level = weekLevels[source] else {
                    continue
                }
                // A goal with an amount keeps its target as stored, as a project's does; this
                // week's amount is also the task's demand (`TaskWorkState.confirmedRemaining`).
                if let selected, WeeklyLevelResolver.hasAmount(selected) {
                    policy = selected.policy
                    intentSource = selected.intentSource
                } else if let direction = Self.direction(level, weekRow: selected, storedRow: storedRow) {
                    // Otherwise its demand becomes its target after estimation.
                    policy = CommitmentPolicy(
                        strength: direction.strength, role: direction.role,
                        horizon: .weekly, allocationTarget: .none
                    )
                    intentSource = Self.intentSource(level.origin, selected: selected, routine: false)
                } else {
                    continue
                }

            case .projectStep(let stepID):
                guard stepByID[stepID] != nil else {
                    throw PlanningError.missingCommitmentSource(Self.commitmentID(for: source))
                }
                guard let selected else { continue }
                guard selected.policy.role != .unspecified else {
                    throw PlanningError.inconsistentSnapshot("invalidQuantityOnlyIntent")
                }
                policy = selected.policy
                intentSource = selected.intentSource

            case .explicit:
                guard let selected else { continue }
                guard selected.policy.role != .unspecified else {
                    throw PlanningError.inconsistentSnapshot("invalidQuantityOnlyIntent")
                }
                policy = selected.policy
                intentSource = selected.intentSource

            case .lifeArea:
                continue
            }
            resolved.append(ResolvedCommitment(
                id: Self.commitmentID(for: source),
                source: source,
                policy: policy,
                intentSource: intentSource,
                coverage: try coverage(
                    source: source,
                    policy: policy,
                    snapshot: snapshot,
                    projectByID: projectByID,
                    stepByID: stepByID,
                    standaloneByID: standaloneByID,
                    routineByID: routineByID
                )
            ))
        }
        return resolved
    }

    /// A routine plans at its level for the week with its own amount and 최소 (step 1). A stored
    /// row keeps its own strength and role, which plan at the same tier as its level. A 0 for this
    /// week keeps a commitment of 0 at the default level, so nothing is planned and the blocks
    /// already placed can still be cancelled; a routine resting by default (쉬는 중) has none. A
    /// count in time keeps its row as stored.
    private func routinePolicy(
        _ level: ItemWeekLevel,
        weekRow: ConfirmedCommitmentIntent?,
        storedRow: ConfirmedCommitmentIntent?
    ) throws -> CommitmentPolicy? {
        guard let amount = level.amount else { return (weekRow ?? storedRow)?.policy }
        guard level.level != .rest || level.origin == .thisWeek else { return nil }
        let direction = Self.direction(weekRow)
            ?? Self.direction(storedRow)
            ?? (level.level == .rest ? level.defaultLevel : level.level).commitment
        guard let direction else { return nil }
        let target: AllocationTargetIntent
        if amount > 0, let minimum = level.minimum {
            target = .band(try AllocationTargetBand(
                minimum: .occurrences(minimum),
                desired: .occurrences(amount)
            ))
        } else if amount > 0 {
            target = .desired(try .occurrences(amount))
        } else {
            target = level.origin == .thisWeek ? .desired(try .occurrences(0)) : .none
        }
        return CommitmentPolicy(
            strength: direction.strength,
            role: direction.role,
            horizon: .weekly,
            allocationTarget: target
        )
    }

    /// Tasks that joined the week at a level of their own: a standalone task, or a project's task
    /// whose own value sets a level other than its project's (plan §2.6).
    private static func tasksWithTheirOwnLevel(
        snapshot: PlanningSnapshot,
        levels: [CommitmentSource: ItemWeekLevel]
    ) -> Set<UUID> {
        var ids = Set<UUID>()
        for step in snapshot.projectSteps {
            guard let level = levels[.workItem(workItemID: step.id)]?.level, level != .rest,
                  level != levels[.project(projectID: step.projectID)]?.level else { continue }
            ids.insert(step.id)
        }
        for item in snapshot.standaloneWorkItems {
            guard let level = levels[.workItem(workItemID: item.id)]?.level, level != .rest else { continue }
            ids.insert(item.id)
        }
        return ids
    }

    /// Projects with tasks that joined at the project's level, which share its one commitment so
    /// the allocator's branches do not grow with the number of tasks (call 15).
    private static func projectsCarryingTasks(
        snapshot: PlanningSnapshot,
        levels: [CommitmentSource: ItemWeekLevel],
        ownLevelTaskIDs: Set<UUID>
    ) -> Set<UUID> {
        Set(snapshot.projectSteps.compactMap { step in
            guard let level = levels[.workItem(workItemID: step.id)]?.level, level != .rest,
                  !ownLevelTaskIDs.contains(step.id) else { return nil }
            return step.projectID
        })
    }

    /// The strength and role an item's level plans at: the stored pair of the row that set it, or
    /// the level's own pair.
    private static func direction(
        _ level: ItemWeekLevel,
        weekRow: ConfirmedCommitmentIntent?,
        storedRow: ConfirmedCommitmentIntent?
    ) -> CommitmentLevelPolicy? {
        if level.origin == .thisWeek, let pair = direction(weekRow) { return pair }
        if level.origin == .itemDefault || level.origin == .thisWeek, let pair = direction(storedRow) {
            return pair
        }
        return level.level.commitment
    }

    private static func direction(_ row: ConfirmedCommitmentIntent?) -> CommitmentLevelPolicy? {
        guard let row, row.policy.role != .unspecified else { return nil }
        return CommitmentLevelPolicy(strength: row.policy.strength, role: row.policy.role)
    }

    private static func intentSource(
        _ origin: ItemWeekLevel.Origin,
        selected: ConfirmedCommitmentIntent?,
        routine: Bool
    ) -> CommitmentIntentSource {
        switch origin {
        case .thisWeek: selected?.intentSource ?? .horizonOverride
        case .itemDefault: .explicitPersistent
        case .categoryGoal: .lifeAreaDirection
        case .itemField, .project: routine ? .routineTarget : .itemLevel
        }
    }

    private func selectIntent(
        inputs: [ConfirmedCommitmentIntent],
        source: CommitmentSource,
        snapshot: PlanningSnapshot
    ) throws -> ConfirmedCommitmentIntent? {
        let currentInputs = inputs.filter {
            $0.scope.isCurrent(
                at: snapshot.capturedAt,
                planningHorizon: snapshot.horizon
            )
        }
        let currentOverrides = unique(currentInputs.filter {
            if case .horizonOverride = $0.scope { return true }
            return false
        })
        if currentOverrides.count > 1 {
            throw PlanningError.ambiguousCommitmentIntent(source)
        }
        if let override = currentOverrides.first { return override }

        let persistent = unique(currentInputs.filter { $0.scope == .persistent })
        if persistent.count > 1 {
            throw PlanningError.ambiguousCommitmentIntent(source)
        }
        return persistent.first
    }

    private func unique(
        _ values: [ConfirmedCommitmentIntent]
    ) -> [ConfirmedCommitmentIntent] {
        values.reduce(into: []) { result, value in
            if !result.contains(value) { result.append(value) }
        }
    }

    private func coverage(
        source: CommitmentSource,
        policy: CommitmentPolicy,
        snapshot: PlanningSnapshot,
        projectByID: [UUID: PlanningSnapshotProject],
        stepByID: [UUID: PlanningSnapshotProjectStep],
        standaloneByID: [UUID: PlanningSnapshotStandaloneWorkItem],
        routineByID: [UUID: PlanningSnapshotRoutine]
    ) throws -> ResolvedCommitmentCoverage {
        guard let kind = policy.allocationTarget.desired?.kind else {
            return .none
        }
        guard let interval = coverageInterval(
            for: policy.horizon,
            snapshot: snapshot
        ) else {
            return try ResolvedCommitmentCoverage(
                targetIntent: policy.allocationTarget,
                realized: .zero(kind: kind),
                alreadyScheduled: .zero(kind: kind)
            )
        }

        switch source {
        case .lifeArea:
            return .none
        case .project(let projectID):
            guard projectByID[projectID] != nil else {
                throw PlanningError.missingCommitmentSource(Self.commitmentID(for: source))
            }
            let stepIDs = Set(snapshot.projectSteps
                .filter { $0.projectID == projectID }
                .map(\.id))
            return try linkedCoverage(
                kind: kind,
                targetIntent: policy.allocationTarget,
                interval: interval,
                snapshot: snapshot,
                executionMatches: { execution in
                    execution.projectStepID.map(stepIDs.contains) == true
                },
                blockMatches: { block in
                    block.projectID == projectID
                        || block.projectStepID.map(stepIDs.contains) == true
                }
            )
        case .routine(let routineID):
            guard routineByID[routineID] != nil else {
                throw PlanningError.missingCommitmentSource(Self.commitmentID(for: source))
            }
            return try linkedCoverage(
                kind: kind,
                targetIntent: policy.allocationTarget,
                interval: interval,
                snapshot: snapshot,
                executionMatches: { $0.routineID == routineID },
                blockMatches: { $0.routineID == routineID }
            )
        case .projectStep(let stepID):
            guard stepByID[stepID] != nil else {
                throw PlanningError.missingCommitmentSource(Self.commitmentID(for: source))
            }
            return try linkedCoverage(
                kind: kind,
                targetIntent: policy.allocationTarget,
                interval: interval,
                snapshot: snapshot,
                executionMatches: { $0.projectStepID == stepID },
                blockMatches: { $0.projectStepID == stepID }
            )
        case .workItem(let workItemID):
            guard standaloneByID[workItemID] != nil || stepByID[workItemID] != nil else {
                throw PlanningError.missingCommitmentSource(Self.commitmentID(for: source))
            }
            return try linkedCoverage(
                kind: kind,
                targetIntent: policy.allocationTarget,
                interval: interval,
                snapshot: snapshot,
                executionMatches: { $0.projectStepID == workItemID },
                blockMatches: { $0.projectStepID == workItemID }
            )
        case .explicit:
            return try ResolvedCommitmentCoverage(
                targetIntent: policy.allocationTarget,
                realized: nil,
                alreadyScheduled: nil
            )
        }
    }

    private func linkedCoverage(
        kind: TargetAmountKind,
        targetIntent: AllocationTargetIntent,
        interval: DateInterval,
        snapshot: PlanningSnapshot,
        executionMatches: (PlanningSnapshotExecution) -> Bool,
        blockMatches: (PlanningSnapshotScheduledBlock) -> Bool
    ) throws -> ResolvedCommitmentCoverage {
        let executions = snapshot.executions.filter { execution in
            executionMatches(execution)
                && Self.isWithinCoverage(execution: execution, interval: interval)
        }
        let completedBlockIDs = Set(executions.compactMap { execution in
            execution.isFinalized ? execution.scheduledBlockID : nil
        })
        let blocks = snapshot.scheduledBlocks.filter { block in
            blockMatches(block)
                && block.planState == .planned
                && block.plannedEnd > snapshot.capturedAt
                && block.plannedStart < interval.end
                && block.plannedEnd > interval.start
                && !completedBlockIDs.contains(block.id)
        }

        let realized: TargetAmount
        let scheduled: TargetAmount
        switch kind {
        case .occurrences:
            let realizedIDs = Set(executions.compactMap { execution -> String? in
                guard execution.isFinalized,
                      execution.state == .completed else { return nil }
                return execution.scheduledBlockID?.uuidString ?? execution.id.uuidString
            })
            realized = try .occurrences(realizedIDs.count)
            scheduled = try .occurrences(Set(blocks.map(\.id)).count)
        case .duration:
            let realizedMinutes = try executions.reduce(0) { total, execution in
                guard execution.isFinalized,
                      let minutes = Self.actualMinutes(execution) else { return total }
                return try Self.checkedAdd(total, minutes)
            }
            let scheduledMinutes = try blocks.reduce(0) { total, block in
                let minutes = Self.scheduledMinutes(block, clippedTo: interval)
                return try Self.checkedAdd(total, minutes)
            }
            realized = .duration(try PlanningDuration(minutes: realizedMinutes))
            scheduled = .duration(try PlanningDuration(minutes: scheduledMinutes))
        }
        return try ResolvedCommitmentCoverage(
            targetIntent: targetIntent,
            realized: realized,
            alreadyScheduled: scheduled
        )
    }

    private func coverageInterval(
        for horizon: CommitmentHorizon,
        snapshot: PlanningSnapshot
    ) -> DateInterval? {
        let interval: DateInterval
        switch horizon {
        case .daily:
            let start = calendar.startOfDay(for: snapshot.capturedAt)
            guard let end = calendar.date(byAdding: .day, value: 1, to: start),
                  end > start else { return nil }
            interval = DateInterval(start: start, end: end)
        case .weekly:
            interval = MaruneWeekSemantics.interval(
                containing: snapshot.capturedAt,
                calendar: calendar
            )
        case .until(let end):
            guard end > snapshot.horizon.start else { return nil }
            interval = DateInterval(
                start: snapshot.horizon.start,
                end: min(end, snapshot.horizon.end)
            )
        }
        let start: Date
        switch horizon {
        case .daily, .weekly:
            start = interval.start
        case .until:
            start = max(interval.start, snapshot.horizon.start)
        }
        let end = min(interval.end, snapshot.horizon.end)
        guard start < end else { return nil }
        return DateInterval(start: start, end: end)
    }

    private static func isWithinCoverage(
        execution: PlanningSnapshotExecution,
        interval: DateInterval
    ) -> Bool {
        guard let date = execution.actualStart ?? execution.plannedStart else { return false }
        return date >= interval.start && date < interval.end
    }

    private static func actualMinutes(
        _ execution: PlanningSnapshotExecution
    ) -> Int? {
        if let seconds = execution.actualDurationSeconds, seconds >= 0 {
            return seconds / 60
        }
        guard let start = execution.actualStart,
              let end = execution.actualEnd,
              end >= start else { return nil }
        return Int(end.timeIntervalSince(start)) / 60
    }

    private static func scheduledMinutes(
        _ block: PlanningSnapshotScheduledBlock,
        clippedTo interval: DateInterval
    ) -> Int {
        if let minutes = block.estimatedMinutes, minutes >= 0 {
            return minutes
        }
        let start = max(block.plannedStart, interval.start)
        let end = min(block.plannedEnd, interval.end)
        guard end >= start else { return 0 }
        return Int(end.timeIntervalSince(start)) / 60
    }

    private static func checkedAdd(_ lhs: Int, _ rhs: Int) throws -> Int {
        let (value, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else { throw PlanningError.quantityOverflow }
        return value
    }

    static func commitmentID(for source: CommitmentSource) -> CommitmentID {
        switch source {
        case .lifeArea(let id):
            CommitmentID(rawValue: "life-area:\(id.uuidString.lowercased())")
        case .project(let id):
            CommitmentID(rawValue: "project:\(id.uuidString.lowercased())")
        case .projectStep(let id):
            CommitmentID(rawValue: "project-step:\(id.uuidString.lowercased())")
        case .workItem(let id):
            CommitmentID(rawValue: "work-item:\(id.uuidString.lowercased())")
        case .routine(let id):
            CommitmentID(rawValue: "routine:\(id.uuidString.lowercased())")
        case .explicit(let id):
            CommitmentID(rawValue: "explicit:\(id.uuidString.lowercased())")
        }
    }

    private static func sourceOrder(_ lhs: CommitmentSource, _ rhs: CommitmentSource) -> Bool {
        commitmentID(for: lhs) < commitmentID(for: rhs)
    }
}
