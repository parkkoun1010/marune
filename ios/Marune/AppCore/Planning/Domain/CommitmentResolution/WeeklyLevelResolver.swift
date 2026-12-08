import Foundation

/// What one item is this week (step 1): its level, a routine's amount and 최소, and where the level
/// came from. Planning and the weekly list read the same values, so the two cannot disagree.
struct ItemWeekLevel: Equatable, Sendable {
    enum Origin: String, Equatable, Sendable {
        /// A value set for this week.
        case thisWeek
        /// A stored default of the item's own: First Run's 계속, or + 루틴's 최소.
        case itemDefault
        /// The item's own fields: a routine's pace and weekly target, a project's 분류, or 유지 for a
        /// standalone task with nothing else.
        case itemField
        /// A task's project's level.
        case project
        /// A standalone task's 카테고리 goal.
        case categoryGoal
    }

    let source: CommitmentSource
    /// This week's level. A routine set to 0 for this week is 쉼, and so is a task that does not
    /// join the week.
    let level: PlanningLevel
    /// A routine's occurrences this week, or a task's minutes: its 남은 시간 for the week, else its
    /// 예상 시간, and none for a task already begun with no 남은 시간. A project has no amount in
    /// step 1; its tasks have theirs.
    let amount: Int?
    /// A routine's 최소 this week, at most `amount`.
    let minimum: Int?
    let origin: Origin
    /// The level without this week's value, the one next week starts from.
    let defaultLevel: PlanningLevel
}

/// The facts the levels are read from: the planning snapshot for planning, the list's own read for
/// the weekly list.
struct WeeklyLevelInput: Equatable, Sendable {
    struct Routine: Equatable, Sendable {
        let id: UUID
        let pace: PaceState
        let targetOccurrencesPerWeek: Int
        /// 쉬는 중, or resting with its 보류, 완료, or archived project: its default is 쉼 and a
        /// stored default of its own does not apply (S6). Only a value for this week wakes it (S8).
        var restsByDefault = false
    }

    struct Project: Equatable, Sendable {
        let id: UUID
        let classification: ProjectClassification
    }

    /// A task that can join the week: remaining, not an 일정, and not covered by its pieces later
    /// this week (`TaskWorkState.isCovered`).
    struct Task: Equatable, Sendable {
        let id: UUID
        /// Its project, or nil for a standalone task.
        let projectID: UUID?
        /// A standalone task's 카테고리, whose goal is its default level.
        let lifeAreaID: UUID?
        /// When it must be done: the earlier of its own deadline and its project's.
        let deadline: Date?
        let estimatedMinutes: Int?
        /// 진행 중, a running record, an 일부 record, or a piece done, an earlier week's included
        /// (`TaskWorkState.isBegun`).
        let isBegun: Bool
        /// The minutes recorded for it after its stored 남은 시간 was confirmed (after S11), which
        /// lower that 남은 시간 (`TaskWorkState.remaining`). 0 for a value the weekly list's draft
        /// sets, which is confirmed only at 계획 세우기.
        var recordedSinceRemaining = 0
    }

    /// The Monday week the levels are for. It is an input so that next week can be read later.
    let week: DateInterval
    let now: Date
    let routines: [Routine]
    let projects: [Project]
    var tasks: [Task] = []
    /// The end of the seventh day after today: a task due before it joins the week by itself (Q1).
    var dueBefore: Date = .distantPast
    /// Stored defaults (persistent intents) and values for this week (bounded overrides). A value
    /// counts only in the Monday week it starts in.
    let intents: [ConfirmedCommitmentIntent]
}

extension WeeklyLevelInput {
    init(snapshot: PlanningSnapshot, calendar: Calendar) throws {
        week = PlanningWeek(calendar: calendar).interval(containing: snapshot.capturedAt)
        now = snapshot.capturedAt
        routines = snapshot.routines.map {
            Routine(id: $0.id, pace: $0.pace, targetOccurrencesPerWeek: $0.targetOccurrencesPerWeek)
        }
        projects = snapshot.projects.map {
            Project(id: $0.id, classification: ProjectClassification(status: $0.status, pace: $0.pace))
        }
        intents = snapshot.intentInputs
        dueBefore = PlanningWeek(calendar: calendar).dueBefore(now: snapshot.capturedAt)
        // A task whose pieces later this week hold its time is not asked for again
        // (`WorkGraphResolver`, S11).
        let placed = TaskWorkState.placedMinutes(in: snapshot)
        let projectByID = Dictionary(uniqueKeysWithValues: snapshot.projects.map { ($0.id, $0) })
        var tasks: [Task] = []
        // Only the weekly plan's projects bring their tasks, and a 보류 one its value for this week
        // wakes (S8); the snapshot also holds the 보류 project a 시간 잡기 names.
        for step in snapshot.projectSteps where step.isRemainingTask {
            guard let project = projectByID[step.projectID],
                  project.classification.isInWeeklyPlan
                    || snapshot.wakes(.project(projectID: project.id)) else { continue }
            let isBegun = TaskWorkState.isBegun(
                workItemID: step.id,
                status: step.status,
                hasPartialRecord: step.hasPartialRecord,
                hasDonePiece: step.hasDonePiece,
                executions: snapshot.executions
            )
            guard !TaskWorkState.isCovered(
                demand: TaskWorkState.demand(
                    workItemID: step.id, isBegun: isBegun, estimatedMinutes: step.estimatedMinutes, snapshot: snapshot
                ),
                placedMinutes: placed[step.id, default: 0]
            ) else { continue }
            tasks.append(Task(
                id: step.id,
                projectID: project.id,
                lifeAreaID: nil,
                deadline: try WorkGraphResolver.constraint(
                    for: step.deadline, projectDeadline: project.deadline
                ).deadlineEnd,
                estimatedMinutes: step.estimatedMinutes,
                isBegun: isBegun,
                recordedSinceRemaining: step.recordedSinceRemaining
            ))
        }
        for item in snapshot.standaloneWorkItems where item.isRemainingTask {
            let isBegun = TaskWorkState.isBegun(
                workItemID: item.id,
                status: item.status,
                hasPartialRecord: item.hasPartialRecord,
                hasDonePiece: item.hasDonePiece,
                executions: snapshot.executions
            )
            guard !TaskWorkState.isCovered(
                demand: TaskWorkState.demand(
                    workItemID: item.id, isBegun: isBegun, estimatedMinutes: item.estimatedMinutes, snapshot: snapshot
                ),
                placedMinutes: placed[item.id, default: 0]
            ) else { continue }
            tasks.append(Task(
                id: item.id,
                projectID: nil,
                lifeAreaID: item.lifeAreaID,
                deadline: try WorkGraphResolver.constraint(for: item.deadline).deadlineEnd,
                estimatedMinutes: item.estimatedMinutes,
                isBegun: isBegun,
                recordedSinceRemaining: item.recordedSinceRemaining
            ))
        }
        self.tasks = tasks
    }
}

/// Whether a task has begun, the 남은 시간 the user confirmed for it (DECISIONS 2026-11-24 rule 12),
/// and what its pieces placed later this week already hold (S11). Planning never infers what is
/// left from records: only the user's own 남은 시간 is lowered by the work recorded after it was
/// confirmed (`remaining`, after S11).
enum TaskWorkState {
    /// 진행 중, a running record, an 일부 record of this week or a standing one of any week
    /// (`hasPartialRecord`), or a piece done (`hasDonePiece`, S11): the facts
    /// `DemandEstimator.missingDemandReason` reads.
    static func isBegun(
        workItemID: UUID,
        status: WorkItemStatus,
        hasPartialRecord: Bool,
        hasDonePiece: Bool,
        executions: [PlanningSnapshotExecution]
    ) -> Bool {
        status == .inProgress || hasPartialRecord || hasDonePiece || executions.contains {
            $0.projectStepID == workItemID && ($0.state == .inProgress || $0.state == .partial)
        }
    }

    /// What a task asks of the week before its pieces placed later this week: its 남은 시간 for the
    /// week, else its 예상 시간 when it has not begun. Nil when that is not known.
    static func demand(confirmedRemaining: Int?, isBegun: Bool, estimatedMinutes: Int?) -> Int? {
        if let confirmedRemaining { return confirmedRemaining }
        guard !isBegun, let estimatedMinutes, estimatedMinutes > 0 else { return nil }
        return estimatedMinutes
    }

    static func demand(
        workItemID: UUID,
        isBegun: Bool,
        estimatedMinutes: Int?,
        snapshot: PlanningSnapshot
    ) -> Int? {
        demand(
            confirmedRemaining: confirmedRemaining(workItemID: workItemID, snapshot: snapshot),
            isBegun: isBegun,
            estimatedMinutes: estimatedMinutes
        )
    }

    /// Whether a task's pieces placed later this week hold its time (S11): they add up to its
    /// demand, or, when the demand is not known, there is one, as a block later this week did
    /// before pieces.
    static func isCovered(demand: Int?, placedMinutes: Int) -> Bool {
        guard let demand else { return placedMinutes > 0 }
        return placedMinutes >= demand
    }

    /// Each task's planned minutes not over yet in the snapshot: its pieces later this week.
    static func placedMinutes(in snapshot: PlanningSnapshot) -> [UUID: Int] {
        var result: [UUID: Int] = [:]
        for block in snapshot.scheduledBlocks {
            guard block.planState == .planned,
                  block.plannedEnd > snapshot.capturedAt,
                  block.kind == .projectStepWork,
                  let id = block.projectStepID else { continue }
            result[id, default: 0] += Int(block.plannedEnd.timeIntervalSince(block.plannedStart) / 60)
        }
        return result
    }

    /// A 남은 시간 confirmed for this week counts down (박건, 2026-11-26): the figure less the minutes
    /// recorded for the task after it was confirmed, never below 0. At 0 the task asks for nothing
    /// more this week. Planning's demand and the weekly list's 남은 시간 both read it here.
    static func remaining(confirmed minutes: Int, recordedSince: Int) -> Int {
        max(0, minutes - recordedSince)
    }

    /// A task's 남은 시간 for this week, which the weekly list stores, lowered by what was recorded
    /// after it was confirmed (`remaining`).
    static func confirmedRemaining(workItemID: UUID, snapshot: PlanningSnapshot) -> Int? {
        let confirmed = snapshot.intentInputs.lazy.compactMap { intent -> Int? in
            guard intent.commitmentSource == .workItem(workItemID: workItemID),
                  case .horizonOverride = intent.scope,
                  intent.scope.isCurrent(at: snapshot.capturedAt, planningHorizon: snapshot.horizon),
                  case .desired(.duration(let minutes)) = intent.policy.allocationTarget,
                  minutes.minutes > 0 else { return nil }
            return minutes.minutes
        }.first
        guard let confirmed else { return nil }
        let recordedSince = snapshot.projectSteps.first { $0.id == workItemID }?.recordedSinceRemaining
            ?? snapshot.standaloneWorkItems.first { $0.id == workItemID }?.recordedSinceRemaining
            ?? 0
        return remaining(confirmed: confirmed, recordedSince: recordedSince)
    }
}

/// The one reader of each item's level and amount for the week (step 1 plan §1.2, §1.3).
///
/// - A routine's default level is its stored default row's level when the row has one, else its
///   pace. Its amount is always its own weekly target, and its 최소 is the stored row's, clamped to
///   the amount. This week's value wins; a count with no level keeps the default level and 최소.
/// - A project's default level is its stored row's level, else its 분류 (보류 is 쉼).
/// - A task joins as `task(_:rows:projectLevels:input:)` says.
/// - A 카테고리 goal is the default level of a standalone task only: a routine's pace and a
///   project's 분류 are their own direction.
struct WeeklyLevelResolver: Sendable {
    func resolve(_ input: WeeklyLevelInput) throws -> [ItemWeekLevel] {
        let rows = try Rows(input)
        let projects = input.projects.map { project($0, rows: rows) }
        let projectLevels = Dictionary(uniqueKeysWithValues: projects.compactMap {
            value -> (UUID, PlanningLevel)? in
            guard case .project(let id) = value.source else { return nil }
            return (id, value.level)
        })
        return input.routines.map { routine($0, rows: rows) }
            + projects
            + input.tasks.map { task($0, rows: rows, projectLevels: projectLevels, input: input) }
    }

    /// A task joins the week when this week's value gives it a level, when it is begun, or when it
    /// is due within 7 days and not past; never past its deadline, at 쉼 this week, or in a project
    /// at 쉼 (plan §2.3). It joins at this week's level, else its stored row's, its project's, its
    /// 카테고리 goal's, or 유지.
    private func task(
        _ task: WeeklyLevelInput.Task,
        rows: Rows,
        projectLevels: [UUID: PlanningLevel],
        input: WeeklyLevelInput
    ) -> ItemWeekLevel {
        let source = CommitmentSource.workItem(workItemID: task.id)
        let week = rows.thisWeek[source]
        let defaultLevel: PlanningLevel
        let defaultOrigin: ItemWeekLevel.Origin
        if let stored = rows.persistent[source].flatMap(Self.level) {
            (defaultLevel, defaultOrigin) = (stored, .itemDefault)
        } else if let projectID = task.projectID {
            (defaultLevel, defaultOrigin) = (projectLevels[projectID] ?? .rest, .project)
        } else if let goal = task.lifeAreaID.flatMap({ area in
            (rows.thisWeek[.lifeArea(lifeAreaID: area)] ?? rows.persistent[.lifeArea(lifeAreaID: area)])
                .flatMap(Self.level)
        }) {
            (defaultLevel, defaultOrigin) = (goal, .categoryGoal)
        } else {
            (defaultLevel, defaultOrigin) = (.maintain, .itemField)
        }
        let restsThisWeek = week?.policy.allocationTarget.desired == .duration(.zero)
        // Picked: this week's value gives it a level, or a goal of its own with an amount, as an
        // older 목표 수정 stored, still holds.
        let picked = week.flatMap(Self.level)
            ?? rows.persistent[source].flatMap { Self.hasAmount($0) ? Self.level($0) : nil }
        let isPast = task.deadline.map { $0 <= input.now } ?? false
        let isDue = task.deadline.map { $0 <= input.dueBefore } ?? false
        let projectRests = task.projectID.map { projectLevels[$0] == .rest } ?? false
        let joins = !restsThisWeek && !isPast && !projectRests
            && (picked != nil || task.isBegun || isDue)
        let remaining: Int?
        if case .desired(.duration(let minutes))? = week?.policy.allocationTarget, minutes.minutes > 0 {
            remaining = TaskWorkState.remaining(confirmed: minutes.minutes, recordedSince: task.recordedSinceRemaining)
        } else {
            remaining = nil
        }
        let estimate = task.estimatedMinutes.flatMap { $0 > 0 ? $0 : nil }
        return ItemWeekLevel(
            source: source,
            level: joins ? picked ?? defaultLevel : .rest,
            amount: remaining ?? (task.isBegun ? nil : estimate),
            minimum: nil,
            origin: week == nil ? defaultOrigin : .thisWeek,
            defaultLevel: defaultLevel
        )
    }

    private func routine(_ routine: WeeklyLevelInput.Routine, rows: Rows) -> ItemWeekLevel {
        let source = CommitmentSource.routine(routineID: routine.id)
        let stored = routine.restsByDefault ? nil : rows.persistent[source]
        let defaultLevel = routine.restsByDefault
            ? .rest
            : stored.flatMap(Self.level) ?? PlanningLevel(pace: routine.pace)
        let defaultMinimum = Self.occurrences(stored?.policy.allocationTarget.minimum)
        // A routine is counted in occurrences. A row that counts one in time (목표 수정's 시간)
        // has no amount here and keeps its own target: no conversion exists, so planning places
        // none and names it as incomplete, as before step 1.
        if let countedInTime = rows.thisWeek[source] ?? stored, Self.countsTime(countedInTime) {
            return ItemWeekLevel(
                source: source,
                level: Self.level(countedInTime) ?? defaultLevel,
                amount: nil,
                minimum: nil,
                origin: rows.thisWeek[source] == nil ? .itemDefault : .thisWeek,
                defaultLevel: defaultLevel
            )
        }
        guard let week = rows.thisWeek[source] else {
            let amount = routine.targetOccurrencesPerWeek
            return ItemWeekLevel(
                source: source,
                level: defaultLevel,
                amount: amount,
                minimum: Self.clamped(defaultMinimum, to: amount),
                origin: stored == nil ? .itemField : .itemDefault,
                defaultLevel: defaultLevel
            )
        }
        let target = week.policy.allocationTarget
        let amount = Self.occurrences(target.desired) ?? routine.targetOccurrencesPerWeek
        let minimum: Int?
        if let bandMinimum = Self.occurrences(target.minimum) {
            minimum = bandMinimum
        } else if target == .none || week.policy.role == .unspecified {
            // A count alone, or a level with no amount, leaves the default's 최소 as it is.
            minimum = defaultMinimum
        } else {
            minimum = nil
        }
        return ItemWeekLevel(
            source: source,
            level: amount == 0 ? .rest : Self.level(week) ?? defaultLevel,
            amount: amount,
            minimum: Self.clamped(minimum, to: amount),
            origin: .thisWeek,
            defaultLevel: defaultLevel
        )
    }

    private func project(_ project: WeeklyLevelInput.Project, rows: Rows) -> ItemWeekLevel {
        let source = CommitmentSource.project(projectID: project.id)
        // A 보류 project rests by default whatever row is left on it (S6); only a value for this
        // week wakes it (S8).
        let stored = project.classification.isInWeeklyPlan ? rows.persistent[source] : nil
        let defaultLevel = stored.flatMap(Self.level)
            ?? PlanningLevel(classification: project.classification)
        guard let week = rows.thisWeek[source] else {
            return ItemWeekLevel(
                source: source,
                level: defaultLevel,
                amount: nil,
                minimum: nil,
                origin: stored == nil ? .itemField : .itemDefault,
                defaultLevel: defaultLevel
            )
        }
        let rests = week.policy.allocationTarget.desired == .duration(.zero)
        return ItemWeekLevel(
            source: source,
            level: rests ? .rest : Self.level(week) ?? defaultLevel,
            amount: nil,
            minimum: nil,
            origin: .thisWeek,
            defaultLevel: defaultLevel
        )
    }

    private static func level(_ intent: ConfirmedCommitmentIntent) -> PlanningLevel? {
        PlanningLevel(strength: intent.policy.strength, role: intent.policy.role)
    }

    /// A level with an amount other than 0: a goal of its own, as a 목표 수정 of hours stored one.
    static func hasAmount(_ intent: ConfirmedCommitmentIntent) -> Bool {
        guard intent.policy.role != .unspecified else { return false }
        switch intent.policy.allocationTarget.desired {
        case .duration(let value): return value.minutes > 0
        case .occurrences(let value): return value.value > 0
        case nil: return false
        }
    }

    /// Whether a value for this week wakes an item at 쉼 by default (step 1 S8): a 쉬는 중 routine,
    /// one resting with its project, or a 보류 project. It does when it gives the item a level of its
    /// own that is not 쉼: a role, and no amount of 0. A count or a 남은 시간 alone keeps the item's
    /// default, which is 쉼. The store reads such an item only while one applies.
    static func wakesFromRest(_ intent: ConfirmedCommitmentIntent) -> Bool {
        guard case .horizonOverride = intent.scope, level(intent) != nil else { return false }
        switch intent.policy.allocationTarget.desired {
        case .duration(let value): return value.minutes > 0
        case .occurrences(let value): return value.value > 0
        case nil: return true
        }
    }

    private static func countsTime(_ intent: ConfirmedCommitmentIntent) -> Bool {
        intent.policy.allocationTarget.desired?.kind == .duration
    }

    private static func occurrences(_ amount: TargetAmount?) -> Int? {
        guard case .occurrences(let count)? = amount else { return nil }
        return count.value
    }

    /// A 최소 above the amount is the amount, and none is left of a 0.
    private static func clamped(_ minimum: Int?, to amount: Int) -> Int? {
        guard let minimum, minimum > 0, amount > 0 else { return nil }
        return min(minimum, amount)
    }

    /// Each item's stored default and its value for this week.
    private struct Rows {
        var persistent: [CommitmentSource: ConfirmedCommitmentIntent] = [:]
        var thisWeek: [CommitmentSource: ConfirmedCommitmentIntent] = [:]

        init(_ input: WeeklyLevelInput) throws {
            for intent in Set(input.intents) {
                let source = intent.commitmentSource
                switch intent.scope {
                case .persistent:
                    guard persistent.updateValue(intent, forKey: source) == nil else {
                        throw PlanningError.ambiguousCommitmentIntent(source)
                    }
                case .horizonOverride(let interval):
                    guard PlanningWeek.boundedRowIsCurrent(
                        start: interval.start,
                        end: interval.end,
                        at: input.now,
                        weekStart: input.week.start
                    ) else { continue }
                    guard thisWeek.updateValue(intent, forKey: source) == nil else {
                        throw PlanningError.ambiguousCommitmentIntent(source)
                    }
                }
            }
        }
    }
}

extension PlanningSnapshot {
    /// Whether this week's value of `source` wakes it (`WeeklyLevelResolver.wakesFromRest`). The
    /// store reads an item at 쉼 by default only while such a value applies, and reads that value
    /// with it (`planningAwakeItems`), so a 보류 project or a 쉬는 중 routine in the snapshot is in
    /// this week's plan exactly when this says so.
    func wakes(_ source: CommitmentSource) -> Bool {
        intentInputs.contains { intent in
            intent.commitmentSource == source
                && intent.scope.isCurrent(at: capturedAt, planningHorizon: horizon)
                && WeeklyLevelResolver.wakesFromRest(intent)
        }
    }
}
