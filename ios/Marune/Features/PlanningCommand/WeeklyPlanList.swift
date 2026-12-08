import Foundation

/// An item's week as the weekly list sets it (step 1 S4): its level, a routine's count and 최소, and
/// a begun task's 남은 시간. Next week starts from the item's default again.
struct WeeklyPlanListValue: Equatable, Hashable, Sendable {
    var level: PlanningLevel
    /// A routine's occurrences.
    var count: Int? = nil
    /// A routine's 최소, which means something only at 집중 or 유지.
    var minimum: Int? = nil
    /// A begun task's 남은 시간 in minutes; nil while the field is empty.
    var remainingMinutes: Int? = nil
}

/// One row of the weekly list (plan §3.2): what planning will read of the item this week, with the
/// draft's changes, and what the row says about it.
struct WeeklyPlanListRow: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case routine
        case project
        case task
    }

    /// The one caption a row has, the first that applies: a task placed later this week, a task's
    /// 마감 지남, 프로젝트 보류 (its project rests by default or this week, or a routine rests with
    /// its project), its deadline (`deadline`), or 진행 중.
    enum Caption: Equatable, Sendable {
        /// A task whose pieces later this week hold its time (`placedStart`, S11): it is changed in
        /// the calendar, not in the list (S5).
        case placed
        case pastDeadline
        case projectRests
        case due
        case begun
    }

    let source: CommitmentSource
    let kind: Kind
    let title: String
    /// This week's value as planning will read it, with the draft's changes.
    let week: WeeklyPlanListValue
    /// The value with nothing set for this week, the one next week starts from. A task's level here
    /// is the one it joins at by itself (due within 7 days, or begun), else 쉼.
    let defaultWeek: WeeklyPlanListValue
    /// A routine's occurrences; a task's minutes, its 남은 시간 when begun and its 예상 시간
    /// otherwise; a project's, the minutes of its tasks in the week. Nil for an empty 남은 시간.
    let amount: Int?
    /// Whether the list can set its week: not for a task whose project rests, a task past its
    /// deadline, or a task already placed later this week. An item at 쉼 by default can be woken
    /// for this week (S8).
    let canChange: Bool
    let caption: Caption?
    /// A task's deadline, the earlier of its own and its project's, or a project's.
    let deadline: ExecutionConstraint
    let isBegun: Bool
    let estimatedMinutes: Int?
    /// A task's 기록 from every finalized record.
    let recordedMinutes: Int
    /// A placed task's first block later this week: set only when its pieces hold its time, so
    /// the row is placed.
    var placedStart: Date? = nil
    /// The minutes of a task's pieces later this week. A row whose pieces do not yet hold its time
    /// stays in the week with the rest as its amount (S11).
    var placedMinutes = 0
    /// A routine's occurrences of this week already done and already placed, as planning counts
    /// them.
    var doneThisWeek = 0
    var placedThisWeek = 0

    var level: PlanningLevel { week.level }
    var defaultLevel: PlanningLevel { defaultWeek.level }
    var minimum: Int? { week.minimum }

    /// "이번 주만": the week differs from the default in level, or a routine's count or 최소. A
    /// begun task's 남은 시간 belongs to this week alone and is no such change, and neither is a
    /// count at 쉼, which plans nothing (S8: a routine at 쉼 by default keeps its weekly target).
    var isThisWeekOnly: Bool {
        if week.level != defaultWeek.level { return true }
        guard kind == .routine, week.level != .rest else { return false }
        return week.count != defaultWeek.count || week.minimum != defaultWeek.minimum
    }
}

/// What 계획 세우기 stores from the list (plan §1.3, §3.3): a value for Monday to next Monday for
/// each item set apart from its default, and a clear for each one set back. They go in one
/// `ConfirmedIntentConfirmationDraft`, bound to the revision the list was read with.
struct WeeklyPlanListChanges: Equatable, Sendable {
    let upserts: [ConfirmedCommitmentIntent]
    let clears: [PlanningIntentLogicalKey]

    var isEmpty: Bool { upserts.isEmpty && clears.isEmpty }
}

/// The weekly list (plan §3.2), sections in the order shown. Rows keep the places they had when the
/// list was read while the draft changes them; a reload places them again.
struct WeeklyPlanList: Equatable, Sendable {
    struct ProjectSection: Equatable, Sendable {
        let project: WeeklyPlanListRow
        /// Its tasks in the week (deadline, then list order), then the ones already placed later
        /// this week (their first block's start), then its others with a deadline, shown at 쉼 so
        /// they can be picked.
        let tasks: [WeeklyPlanListRow]
        /// Its others with no deadline: "다른 할 일 N개", folded.
        let otherTasks: [WeeklyPlanListRow]
    }

    let week: DateInterval
    /// Routines not at 쉼 by default, and those woken by a value stored for this week (S8): by the
    /// level they were read at this week (반드시 first), then list order.
    let routines: [WeeklyPlanListRow]
    /// Routines at 쉼 by default, 쉬는 중 or resting with their project, that no stored value wakes
    /// this week: "쉬는 항목 N개", folded.
    let restingRoutines: [WeeklyPlanListRow]
    /// 집중 and 유지 projects as 관리 › 프로젝트 orders them, with a 보류 one woken by a value stored
    /// for this week among them (S8), then the other 보류 ones.
    let projects: [ProjectSection]
    /// Standalone tasks in the week, then the ones already placed, then the others with a deadline.
    let tasks: [WeeklyPlanListRow]
    /// Standalone tasks with no deadline not in the week: "다른 할 일 N개", folded.
    let otherTasks: [WeeklyPlanListRow]
    let changes: WeeklyPlanListChanges

    /// Every row in the order the list shows them.
    var rows: [WeeklyPlanListRow] {
        routines + restingRoutines
            + projects.flatMap { [$0.project] + $0.tasks + $0.otherTasks }
            + tasks + otherTasks
    }

    /// 잡힌 할 일 (박건 2026-11-27): the tasks of their own already placed later this week, by their
    /// first block's start, in a card of their own above 쉼. A project's stay under it.
    var placedTasks: [WeeklyPlanListRow] {
        tasks.filter { $0.placedStart != nil }
    }

    /// The list by level (B1, 박건 2026-11-27): a group for each level with something in it, in
    /// `PlanningLevel`'s order, 반드시 first and 쉼 last. A row's level is the draft's, since the list
    /// is built with the draft, so a row is in its new group as soon as its level changes. The
    /// `placedTasks` are in none.
    var levelGroups: [WeeklyPlanListLevelGroup] {
        let entries = (routines + restingRoutines).map(WeeklyPlanListLevelGroup.Entry.routine)
            + projects.map(WeeklyPlanListLevelGroup.Entry.project)
            + (tasks.filter { $0.placedStart == nil } + otherTasks.filter { $0.level != .rest })
                .map(WeeklyPlanListLevelGroup.Entry.task)
        return PlanningLevel.allCases.compactMap { level in
            let group = WeeklyPlanListLevelGroup(
                level: level,
                entries: entries.filter { $0.row.level == level },
                otherTasks: level == .rest ? otherTasks.filter { $0.level == .rest } : []
            )
            return group.count > 0 ? group : nil
        }
    }
}

/// One level of the weekly list (B1). 쉼 holds the 보류 projects too: planning reads 쉼 and 보류
/// as one level.
struct WeeklyPlanListLevelGroup: Equatable, Sendable {
    /// An item of a group. A project's tasks stay under it, at its level: a task of a project has
    /// no level of its own in the list.
    enum Entry: Equatable, Sendable {
        case routine(WeeklyPlanListRow)
        case project(WeeklyPlanList.ProjectSection)
        case task(WeeklyPlanListRow)

        /// The row a level is set on: for a project, its own.
        var row: WeeklyPlanListRow {
            switch self {
            case .routine(let row), .task(let row): row
            case .project(let section): section.project
            }
        }
    }

    let level: PlanningLevel
    /// Routines, then projects, then tasks of their own, each in the list's order.
    let entries: [Entry]
    /// 쉼's tasks of their own with no deadline, "다른 할 일 N개", folded. A level takes one out of
    /// the fold and into that level's group.
    let otherTasks: [WeeklyPlanListRow]

    /// What "쉼 N개" counts: the entries and the tasks under 다른 할 일.
    var count: Int { entries.count + otherTasks.count }
}

/// The changes made in the list before 계획 세우기. Nothing is stored until then; each change starts
/// from the row's week as shown.
struct WeeklyPlanListDraft: Equatable, Sendable {
    private(set) var values: [CommitmentSource: WeeklyPlanListValue] = [:]

    var isEmpty: Bool { values.isEmpty }

    /// A level from the five words. A routine coming back from 쉼 takes its default count again.
    mutating func setLevel(_ level: PlanningLevel, of row: WeeklyPlanListRow) {
        guard row.canChange else { return }
        var value = values[row.source] ?? row.week
        value.level = level
        if row.kind == .routine, level != .rest, (value.count ?? 0) == 0 {
            value.count = row.defaultWeek.count
        }
        values[row.source] = value
    }

    /// A routine's count this week, 0 to 7; 0 is 쉼.
    mutating func setCount(_ count: Int, of row: WeeklyPlanListRow) {
        guard row.canChange, row.kind == .routine, (0...7).contains(count) else { return }
        var value = values[row.source] ?? row.week
        value.count = count
        values[row.source] = value
    }

    /// A routine's 최소 this week; nil or 0 for none.
    mutating func setMinimum(_ minimum: Int?, of row: WeeklyPlanListRow) {
        guard row.canChange, row.kind == .routine else { return }
        var value = values[row.source] ?? row.week
        value.minimum = minimum.flatMap { $0 > 0 ? $0 : nil }
        values[row.source] = value
    }

    /// A begun task's 남은 시간; nil empties the field, which leaves the task out and names it.
    mutating func setRemaining(_ minutes: Int?, of row: WeeklyPlanListRow) {
        guard row.canChange, row.kind == .task, row.isBegun else { return }
        var value = values[row.source] ?? row.week
        value.remainingMinutes = minutes.flatMap { $0 > 0 ? $0 : nil }
        values[row.source] = value
    }

    /// 기본으로: the item's default for this week, which stores no value. A begun task keeps its
    /// 남은 시간.
    mutating func resetToDefault(_ row: WeeklyPlanListRow) {
        guard row.canChange else { return }
        var value = row.defaultWeek
        value.remainingMinutes = (values[row.source] ?? row.week).remainingMinutes
        values[row.source] = value
    }
}

/// Builds the weekly list from its read with `WeeklyLevelResolver`, the reader planning uses, over
/// the items planning reads: routines, open projects, and the tasks that can join. So a row says
/// what planning will do. An item at 쉼 by default (a 쉬는 중 routine, one resting with its project,
/// a 보류 project) is read at 쉼 unless this week's value wakes it, as planning reads it (S8).
///
/// The draft's changes become this week's values (`weekRow`), which replace the stored ones before
/// the levels are read again; the same values are the list's `changes`. A begun task in the week
/// with no 남은 시간 yet starts from 예상 less 기록 when that is above 0, and that value is stored by
/// 계획 세우기 as if typed (plan §3.2). A stored 남은 시간 shows as planning reads it, less the work
/// recorded after it was confirmed (`TaskWorkState.remaining`, after S11).
struct WeeklyPlanListBuilder: Sendable {
    let calendar: Calendar

    func build(
        _ source: WeeklyPlanListSource,
        draft: WeeklyPlanListDraft = WeeklyPlanListDraft()
    ) throws -> WeeklyPlanList {
        let projectByID = Dictionary(source.projects.map { ($0.id, $0) }) { first, _ in first }
        // 쉬는 중, or resting with its project: at 쉼 unless this week's value wakes it (S8).
        func restsByDefault(_ routine: WeeklyPlanListSource.Routine) -> Bool {
            routine.pace == .dormant || routine.restsWithProject
        }
        var deadlines: [UUID: ExecutionConstraint] = [:]
        for task in source.tasks {
            deadlines[task.id] = try WorkGraphResolver.constraint(
                for: task.deadline,
                projectDeadline: task.projectID.flatMap { projectByID[$0]?.deadline }
            )
        }
        var storedWeekRows: [CommitmentSource: ConfirmedCommitmentIntent] = [:]
        for intent in source.intents {
            guard case .horizonOverride = intent.scope, storedWeekRows[intent.commitmentSource] == nil else { continue }
            storedWeekRows[intent.commitmentSource] = intent
        }
        // What a task asks of the week as planning will read it once the list is stored (S11): its
        // 남은 시간 stored this week, counted down by the work recorded since (after S11), else,
        // begun, the 남은 시간 the list fills in, else its 예상 시간.
        func demand(_ task: WeeklyPlanListSource.Task) -> Int? {
            if let stored = Self.remainingMinutes(of: storedWeekRows[.workItem(workItemID: task.id)]) {
                return TaskWorkState.remaining(confirmed: stored, recordedSince: task.recordedSinceRemaining)
            }
            guard task.isBegun else { return task.estimatedMinutes.flatMap { $0 > 0 ? $0 : nil } }
            return Self.filledInRemaining(task)
        }
        // A task whose pieces later this week hold its time is placed: planning does not ask for it
        // again. One they hold in part stays in the week for the rest (S11). A task with no piece is
        // never placed: one whose 남은 시간 counted down to 0 asks nothing of planning, which leaves
        // it out, and stays in the week here so its 남은 시간 can be raised (after S11).
        func isPlaced(_ task: WeeklyPlanListSource.Task) -> Bool {
            task.placedMinutes > 0
                && TaskWorkState.isCovered(demand: demand(task), placedMinutes: task.placedMinutes)
        }
        // The tasks planning reads (`WeeklyLevelInput(snapshot:)`): of an open project, or
        // standalone, not placed, and those at 0 above. One of a 보류 project rests with it until
        // the project is woken (S8).
        let candidates = source.tasks.filter { task in
            guard !isPlaced(task) else { return false }
            guard let projectID = task.projectID else { return true }
            return projectByID[projectID] != nil
        }
        let candidateIDs = Set(candidates.map(\.id))

        // `drafted`: the items whose value the draft sets, confirmed only at 계획 세우기, so no work
        // recorded counts against a 남은 시간 among them yet.
        func levels(
            _ intents: [ConfirmedCommitmentIntent],
            drafted: Set<CommitmentSource> = []
        ) throws -> [CommitmentSource: ItemWeekLevel] {
            let values = try WeeklyLevelResolver().resolve(WeeklyLevelInput(
                week: source.week,
                now: source.now,
                routines: source.routines.map {
                    WeeklyLevelInput.Routine(
                        id: $0.id,
                        pace: $0.pace,
                        targetOccurrencesPerWeek: $0.targetOccurrencesPerWeek,
                        restsByDefault: restsByDefault($0)
                    )
                },
                projects: source.projects.map {
                    WeeklyLevelInput.Project(id: $0.id, classification: $0.classification)
                },
                tasks: candidates.map {
                    WeeklyLevelInput.Task(
                        id: $0.id,
                        projectID: $0.projectID,
                        lifeAreaID: $0.lifeAreaID,
                        deadline: deadlines[$0.id]?.deadlineEnd,
                        estimatedMinutes: $0.estimatedMinutes,
                        isBegun: $0.isBegun,
                        recordedSinceRemaining: drafted.contains(.workItem(workItemID: $0.id))
                            ? 0 : $0.recordedSinceRemaining
                    )
                },
                dueBefore: PlanningWeek(calendar: calendar).dueBefore(now: source.now),
                intents: intents
            ))
            return Dictionary(values.map { ($0.source, $0) }) { first, _ in first }
        }

        let defaults = try levels(source.intents.filter { $0.scope == .persistent })
        let stored = try levels(source.intents)

        func defaultValue(_ item: CommitmentSource) -> WeeklyPlanListValue {
            guard let value = defaults[item] else { return WeeklyPlanListValue(level: .rest) }
            guard case .routine = item else { return WeeklyPlanListValue(level: value.level) }
            return WeeklyPlanListValue(level: value.level, count: value.amount, minimum: value.minimum)
        }
        func isPast(_ task: WeeklyPlanListSource.Task) -> Bool {
            deadlines[task.id]?.deadlineEnd.map { $0 <= source.now } ?? false
        }
        // A project takes the draft's level, a 보류 one woken for this week too (S8).
        func projectLevel(_ id: UUID) -> PlanningLevel {
            guard let level = stored[.project(projectID: id)]?.level else { return .rest }
            return draft.values[.project(projectID: id)]?.level ?? level
        }
        func canChange(_ task: WeeklyPlanListSource.Task) -> Bool {
            guard candidateIDs.contains(task.id), !isPast(task) else { return false }
            return task.projectID.map { projectLevel($0) != .rest } ?? true
        }

        // This week's value of each item the draft changed, or nil for none.
        var weekRows: [CommitmentSource: ConfirmedCommitmentIntent?] = [:]
        let changeable = Set(source.routines.map { CommitmentSource.routine(routineID: $0.id) })
            .union(source.projects.map { .project(projectID: $0.id) })
            .union(source.tasks.filter(canChange).map { .workItem(workItemID: $0.id) })
        for (item, value) in draft.values where changeable.contains(item) {
            weekRows[item] = try weekRow(item, value, default: defaultValue(item), week: source.week)
        }
        func drafted() throws -> [CommitmentSource: ItemWeekLevel] {
            try levels(source.intents.filter { intent in
                guard case .horizonOverride = intent.scope else { return true }
                return weekRows[intent.commitmentSource] == nil
            } + weekRows.values.compactMap { $0 }, drafted: Set(weekRows.keys))
        }
        // A begun task in the week with no 남은 시간 starts from 예상 less 기록.
        let unfilled = try drafted()
        for task in candidates where task.isBegun && canChange(task) {
            let item = CommitmentSource.workItem(workItemID: task.id)
            guard draft.values[item] == nil,
                  let level = unfilled[item]?.level, level != .rest,
                  Self.remainingMinutes(of: storedWeekRows[item]) == nil,
                  let remaining = Self.filledInRemaining(task) else { continue }
            weekRows[item] = try weekRow(
                item,
                WeeklyPlanListValue(level: level, remainingMinutes: remaining),
                default: defaultValue(item),
                week: source.week
            )
        }
        let current = try drafted()

        func row(_ task: WeeklyPlanListSource.Task) -> WeeklyPlanListRow {
            let item = CommitmentSource.workItem(workItemID: task.id)
            let deadline = deadlines[task.id] ?? .unconstrained
            let projectRests = task.projectID.map { projectLevel($0) == .rest } ?? false
            let placed = isPlaced(task)
            let caption: WeeklyPlanListRow.Caption? = if placed {
                .placed
            } else if isPast(task) {
                .pastDeadline
            } else if projectRests {
                .projectRests
            } else if deadline != .unconstrained {
                .due
            } else if task.isBegun {
                .begun
            } else {
                nil
            }
            let level = current[item]
            let amount = level.map(\.amount) ?? (task.isBegun ? nil : task.estimatedMinutes)
            return WeeklyPlanListRow(
                source: item,
                kind: .task,
                title: task.title,
                week: WeeklyPlanListValue(
                    level: level?.level ?? .rest,
                    remainingMinutes: task.isBegun ? level?.amount : nil
                ),
                defaultWeek: defaultValue(item),
                // What planning will place: the rest of a task its pieces hold in part.
                amount: placed ? amount : amount.map { max(0, $0 - task.placedMinutes) },
                canChange: canChange(task),
                caption: caption,
                deadline: deadline,
                isBegun: task.isBegun,
                estimatedMinutes: task.estimatedMinutes,
                recordedMinutes: task.recordedMinutes,
                placedStart: placed ? task.placedStart : nil,
                placedMinutes: task.placedMinutes
            )
        }

        // Tasks keep the group they were read in: in the week, then the ones already placed, then
        // the others with a deadline, then the folded ones.
        func grouped(_ tasks: [WeeklyPlanListSource.Task]) -> (shown: [WeeklyPlanListRow], folded: [WeeklyPlanListRow]) {
            let isIn = { (task: WeeklyPlanListSource.Task) in
                !isPlaced(task)
                    && (stored[.workItem(workItemID: task.id)]?.level ?? .rest) != .rest
            }
            let isWaiting = { (task: WeeklyPlanListSource.Task) in
                !isPlaced(task) && !isIn(task)
            }
            let byDeadline = tasks.sorted { lhs, rhs in
                let left = deadlines[lhs.id]?.deadlineEnd ?? .distantFuture
                let right = deadlines[rhs.id]?.deadlineEnd ?? .distantFuture
                if left != right { return left < right }
                return Self.listOrder(lhs, rhs)
            }
            let joined = byDeadline.filter(isIn)
            let placed = tasks.filter(isPlaced).sorted { lhs, rhs in
                let left = lhs.placedStart ?? .distantFuture
                let right = rhs.placedStart ?? .distantFuture
                if left != right { return left < right }
                return Self.listOrder(lhs, rhs)
            }
            let dated = byDeadline.filter { isWaiting($0) && deadlines[$0.id]?.deadlineEnd != nil }
            let folded = tasks.filter { isWaiting($0) && deadlines[$0.id]?.deadlineEnd == nil }
                .sorted(by: Self.listOrder)
            return ((joined + placed + dated).map(row), folded.map(row))
        }
        // A task with its block later this week already has its time: planning does not ask for
        // it again, so it is a row that says when it is placed, with no level (changed in the
        // calendar). A task of a 보류 project is shown at 쉼 with it.
        let shownTasks = source.tasks.filter { task in
            task.projectID.map { projectByID[$0] != nil } ?? true
        }
        var tasksByProject: [UUID: [WeeklyPlanListSource.Task]] = [:]
        for task in shownTasks {
            if let projectID = task.projectID { tasksByProject[projectID, default: []].append(task) }
        }

        let routineRows = source.routines.map { routine -> WeeklyPlanListRow in
            let item = CommitmentSource.routine(routineID: routine.id)
            let resting = WeeklyPlanListValue(level: .rest, count: routine.targetOccurrencesPerWeek)
            let level = current[item]
            let value = level.map {
                WeeklyPlanListValue(level: $0.level, count: $0.amount, minimum: $0.minimum)
            } ?? resting
            return WeeklyPlanListRow(
                source: item,
                kind: .routine,
                title: routine.title,
                week: value,
                defaultWeek: level == nil ? resting : defaultValue(item),
                // At 쉼 nothing is planned, so a routine at 쉼 by default shows 0 while it keeps its
                // weekly target to wake with (S8).
                amount: value.level == .rest ? 0 : value.count,
                canChange: level != nil,
                // While woken it still says why it rests by default.
                caption: routine.restsWithProject ? .projectRests : nil,
                deadline: .unconstrained,
                isBegun: false,
                estimatedMinutes: nil,
                recordedMinutes: 0,
                doneThisWeek: routine.doneThisWeek,
                placedThisWeek: routine.placedThisWeek
            )
        }
        let routineByID = Dictionary(source.routines.map { ($0.id, $0) }) { first, _ in first }
        let levelOrder = { (row: WeeklyPlanListRow) -> Int in
            PlanningLevel.allCases.firstIndex(of: stored[row.source]?.level ?? .rest) ?? 0
        }
        let routineOrder = { (lhs: WeeklyPlanListRow, rhs: WeeklyPlanListRow) -> Bool in
            guard case .routine(let left) = lhs.source, case .routine(let right) = rhs.source,
                  let leftRoutine = routineByID[left], let rightRoutine = routineByID[right] else { return false }
            if levelOrder(lhs) != levelOrder(rhs) { return levelOrder(lhs) < levelOrder(rhs) }
            if leftRoutine.sortOrder != rightRoutine.sortOrder { return leftRoutine.sortOrder < rightRoutine.sortOrder }
            if leftRoutine.createdAt != rightRoutine.createdAt { return leftRoutine.createdAt < rightRoutine.createdAt }
            return left.uuidString < right.uuidString
        }

        // A 보류 project woken by a value stored for this week sits with this week's projects, as one
        // of its level (S8): 반드시 and 집중 with 집중, 유지 and 여유 with 유지.
        let entries = source.projects.map { project in
            let weekLevel = stored[.project(projectID: project.id)]?.level ?? .rest
            let woken = !project.classification.isInWeeklyPlan && weekLevel != .rest
            return ProjectListEntry(
                id: project.id,
                classification: woken ? ProjectLevel(weekLevel).classification : project.classification,
                deadline: project.deadline,
                sortOrder: project.sortOrder,
                createdAt: project.createdAt
            )
        }
        let projectOrder = ProjectListLayout.weeklyPlanOrder(entries, calendar: calendar)
            + ProjectListLayout.keptOrder(of: .onHold, in: entries)
        let projectSections = projectOrder.compactMap { id -> WeeklyPlanList.ProjectSection? in
            guard let project = projectByID[id] else { return nil }
            let item = CommitmentSource.project(projectID: id)
            let groups = grouped(tasksByProject[id] ?? [])
            let inWeek = (groups.shown + groups.folded).filter { $0.level != .rest }
            let level = current[item]
            return WeeklyPlanList.ProjectSection(
                project: WeeklyPlanListRow(
                    source: item,
                    kind: .project,
                    title: project.title,
                    week: WeeklyPlanListValue(level: level?.level ?? .rest),
                    defaultWeek: defaultValue(item),
                    amount: inWeek.isEmpty ? nil : inWeek.reduce(0) { $0 + ($1.amount ?? 0) },
                    canChange: level != nil,
                    caption: project.deadline == nil ? nil : .due,
                    deadline: project.deadline.map(ExecutionConstraint.mustFinishBy) ?? .unconstrained,
                    isBegun: false,
                    estimatedMinutes: nil,
                    recordedMinutes: 0
                ),
                tasks: groups.shown,
                otherTasks: groups.folded
            )
        }
        let standalone = grouped(shownTasks.filter { $0.projectID == nil })

        // A routine at 쉼 by default sits under 쉬는 항목 until a value stored for this week wakes
        // it; a woken one sits with the others by its level this week (S8).
        let restingIDs = Set(source.routines.compactMap { routine -> CommitmentSource? in
            let item = CommitmentSource.routine(routineID: routine.id)
            return restsByDefault(routine) && (stored[item]?.level ?? .rest) == .rest ? item : nil
        })
        return WeeklyPlanList(
            week: source.week,
            routines: routineRows.filter { !restingIDs.contains($0.source) }.sorted(by: routineOrder),
            restingRoutines: routineRows.filter { restingIDs.contains($0.source) }.sorted(by: routineOrder),
            projects: projectSections,
            tasks: standalone.shown,
            otherTasks: standalone.folded,
            changes: Self.changes(
                weekRows,
                stored: storedWeekRows,
                countedDown: Set(source.tasks.filter { $0.recordedSinceRemaining > 0 }.map {
                    CommitmentSource.workItem(workItemID: $0.id)
                })
            )
        )
    }

    /// This week's row of an item set to `value`, against its `default` (plan §1.3), or nil when
    /// the value is the default and no row is needed.
    ///
    /// - Routine: 쉼 or a count of 0 is a 0, or nothing for one at 쉼 by default; the default level
    ///   with the default 최소 is the count alone; the default level with another 최소 is that band
    ///   alone; else the level with the count or the band (a level row also takes a 최소 off for the
    ///   week), which wakes one at 쉼 by default (S8).
    /// - Project: its level, or a 0 for 쉼; nothing for a 보류 one at 쉼.
    /// - Task: a 0 for 쉼 when it would join by itself; the level it would join at with 남은 시간 is
    ///   that duration alone; another level is picked, with its 남은 시간 if any.
    private func weekRow(
        _ item: CommitmentSource,
        _ value: WeeklyPlanListValue,
        default base: WeeklyPlanListValue,
        week: DateInterval
    ) throws -> ConfirmedCommitmentIntent? {
        let restsTheWeek = CommitmentPolicy(
            strength: .intended, role: .maintain, horizon: .weekly, allocationTarget: .desired(.duration(.zero))
        )
        let policy: CommitmentPolicy?
        switch item {
        case .routine:
            let count = value.count ?? base.count ?? 0
            let floor = value.level == .focus || value.level == .maintain ? value.minimum : nil
            let target: AllocationTargetIntent = if let floor, count > 0 {
                .band(try AllocationTargetBand(
                    minimum: .occurrences(min(floor, count)), desired: .occurrences(count)
                ))
            } else {
                .desired(try .occurrences(count))
            }
            if value.level == .rest || count == 0 {
                // A routine at 쉼 by default needs no value to rest (S8).
                policy = base.level == .rest ? nil : CommitmentPolicy(
                    strength: .intended, role: .unspecified, horizon: .weekly,
                    allocationTarget: .desired(try .occurrences(0))
                )
            } else if value.level == base.level, floor == base.minimum {
                policy = count == base.count ? nil : CommitmentPolicy(
                    strength: .intended, role: .unspecified, horizon: .weekly,
                    allocationTarget: .desired(try .occurrences(count))
                )
            } else if value.level == base.level, floor != nil {
                policy = CommitmentPolicy(
                    strength: .intended, role: .unspecified, horizon: .weekly, allocationTarget: target
                )
            } else if let pair = value.level.commitment {
                policy = CommitmentPolicy(
                    strength: pair.strength, role: pair.role, horizon: .weekly, allocationTarget: target
                )
            } else {
                policy = nil
            }
        case .project:
            if value.level == base.level {
                policy = nil
            } else if let pair = value.level.commitment {
                policy = CommitmentPolicy(
                    strength: pair.strength, role: pair.role, horizon: .weekly, allocationTarget: .none
                )
            } else {
                policy = restsTheWeek
            }
        case .workItem:
            let remaining = try value.remainingMinutes.flatMap {
                $0 > 0 ? AllocationTargetIntent.desired(.duration(try PlanningDuration(minutes: $0))) : nil
            }
            if value.level == .rest {
                policy = base.level == .rest ? nil : restsTheWeek
            } else if value.level == base.level {
                policy = remaining.map {
                    CommitmentPolicy(strength: .intended, role: .unspecified, horizon: .weekly, allocationTarget: $0)
                }
            } else if let pair = value.level.commitment {
                policy = CommitmentPolicy(
                    strength: pair.strength, role: pair.role, horizon: .weekly, allocationTarget: remaining ?? .none
                )
            } else {
                policy = nil
            }
        case .lifeArea, .projectStep, .explicit:
            policy = nil
        }
        return try policy.map {
            try ConfirmedCommitmentIntent(
                commitmentSource: item,
                policy: $0,
                intentSource: .horizonOverride,
                scope: .horizonOverride(week)
            )
        }
    }

    /// Each changed item's row against the one stored this week: a new or different value is an
    /// upsert for Monday to next Monday, and none where one is stored is a clear of that row. A
    /// stored value with the same policy stays as it is, under the key it has, except a 남은 시간
    /// that counted down (`countedDown`): set again as stored, it is confirmed again, and its count
    /// starts again (after S11).
    private static func changes(
        _ weekRows: [CommitmentSource: ConfirmedCommitmentIntent?],
        stored: [CommitmentSource: ConfirmedCommitmentIntent],
        countedDown: Set<CommitmentSource>
    ) -> WeeklyPlanListChanges {
        var upserts: [ConfirmedCommitmentIntent] = []
        var clears: [PlanningIntentLogicalKey] = []
        for (item, row) in weekRows {
            switch (row, stored[item]) {
            case (nil, nil):
                break
            case (nil, let current?):
                guard case .horizonOverride(let period) = current.scope else { break }
                clears.append(PlanningIntentLogicalKey(
                    source: item, scope: .bounded(start: period.start, end: period.end)
                ))
            case (let value?, nil):
                upserts.append(value)
            case (let value?, let current?):
                if value.policy != current.policy || countedDown.contains(item) { upserts.append(value) }
            }
        }
        return WeeklyPlanListChanges(
            upserts: upserts.sorted { $0.canonicalOrderKey < $1.canonicalOrderKey },
            clears: clears.sorted { $0.canonicalOrderKey < $1.canonicalOrderKey }
        )
    }

    /// The 남은 시간 the list fills in for a begun task with no value of this week: 예상 less 기록,
    /// when 기록 is above 0 and below 예상. 기록 counts every piece's record.
    private static func filledInRemaining(_ task: WeeklyPlanListSource.Task) -> Int? {
        guard let estimate = task.estimatedMinutes,
              task.recordedMinutes > 0, estimate > task.recordedMinutes else { return nil }
        return estimate - task.recordedMinutes
    }

    /// The 남은 시간 a stored value of this week gives a task, as confirmed; the work recorded since
    /// counts it down (`TaskWorkState.remaining`), as planning reads it.
    private static func remainingMinutes(of row: ConfirmedCommitmentIntent?) -> Int? {
        guard case .desired(.duration(let minutes))? = row?.policy.allocationTarget,
              minutes.minutes > 0 else { return nil }
        return minutes.minutes
    }

    private static func listOrder(_ lhs: WeeklyPlanListSource.Task, _ rhs: WeeklyPlanListSource.Task) -> Bool {
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
