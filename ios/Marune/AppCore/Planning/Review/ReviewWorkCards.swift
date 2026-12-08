import Foundation

/// What the 루틴, 프로젝트, and 할 일 cards read of the routines, projects, and standalone tasks as
/// they are now. The store maps them in the same read that returns the period's blocks, so the cards
/// and the lists of 기록 describe one snapshot.
struct ReviewWorkSources: Equatable, Sendable {
    struct RoutineSource: Equatable, Sendable {
        let id: UUID
        let title: String
        let pace: PaceState
        let isArchived: Bool
        let createdAt: Date
        let sortOrder: Int
        /// The project the routine belongs to now, or nil (2026-11-21). Its counted occurrences count
        /// for that project's card too.
        var projectID: UUID? = nil
    }

    struct ProjectSource: Equatable, Sendable {
        let id: UUID
        let title: String
        let pace: PaceState
        let status: ProjectStatus
        let isArchived: Bool
        let createdAt: Date
        let sortOrder: Int
        let deadline: Date?
        /// Every step of the project, whatever its status.
        let stepStatuses: [WorkItemStatus]
    }

    struct TaskSource: Equatable, Sendable {
        let id: UUID
        let title: String
        let status: WorkItemStatus
        let completedAt: Date?
        let deadline: WorkItemDeadline
        /// Whether the task is a + 일정 that made it, so the 할 일 card leaves it out. The store sets
        /// it from the task and its blocks (`ScheduleStoreActor.phase7FIsScheduleEntry`); the
        /// calculator only reads it.
        let isScheduleEntry: Bool

        init(
            id: UUID,
            title: String,
            status: WorkItemStatus,
            completedAt: Date?,
            deadline: WorkItemDeadline,
            isScheduleEntry: Bool = false
        ) {
            self.id = id
            self.title = title
            self.status = status
            self.completedAt = completedAt
            self.deadline = deadline
            self.isScheduleEntry = isScheduleEntry
        }
    }

    var routines: [RoutineSource] = []
    var projects: [ProjectSource] = []
    /// Standalone tasks only: a project's steps are in `ProjectSource.stepStatuses`.
    var tasks: [TaskSource] = []

    static let empty = ReviewWorkSources()
}

/// Whose time a counted block is. A standalone task's block is `.other`.
enum ReviewWorkBlockOwner: Equatable, Sendable {
    case routine(UUID)
    case project(UUID)
    case other
}

struct ReviewWorkBlock: Equatable, Sendable {
    /// The same value the share of time counts.
    let block: AreaTimeBlock
    let owner: ReviewWorkBlockOwner
    /// How big a completed routine occurrence was. Nil for every other block.
    let size: RoutineDurationVariant?
}

/// What the three cards show for one period. Every list is complete and in card order; the view
/// decides how many rows it shows.
struct ReviewWorkCards: Equatable, Sendable {
    struct RoutineEntry: Equatable, Sendable {
        let id: UUID
        let title: String
        /// 쉬는 중 now.
        let isResting: Bool
        /// Counted occurrences in the period.
        let planned: Int
        /// Of those, the ones that ended 완료. 일부 is not among them.
        let completed: Int
        let partial: Int
        /// The size of each completed occurrence; they add up to `completed`.
        let normal: Int
        let reduced: Int
        let minimum: Int
    }

    struct ProjectEntry: Equatable, Sendable {
        let id: UUID
        let title: String
        /// 보류 now.
        let isOnHold: Bool
        let deadline: Date?
        /// 할 일 of the project that are not 보류 (stored 막힘 or 제외), as they are now.
        let stepsCounted: Int
        let stepsDone: Int
        /// The 보류 ones, which the card leaves out of the count and says apart.
        let stepsOnHold: Int
        /// The 한 것 minutes of the project's counted blocks in the period, the occurrences of its
        /// routines among them (2026-11-21).
        let doneMinutes: Int
        let hasBlocks: Bool
    }

    struct NearestDeadline: Equatable, Sendable {
        /// The tasks that share the deadline, by title and then id.
        let titles: [String]
        let deadline: WorkItemDeadline
    }

    struct TaskSummary: Equatable, Sendable {
        /// 완료 in the period, by when the status was set to 완료.
        let completedInPeriod: Int
        /// 시작 전 or 진행 중 now: a 보류 task is not left.
        let left: Int
        let nearest: NearestDeadline?
    }

    let routines: [RoutineEntry]
    let projects: [ProjectEntry]
    let tasks: TaskSummary

    static let empty = ReviewWorkCards(
        routines: [],
        projects: [],
        tasks: TaskSummary(completedInPeriod: 0, left: 0, nearest: nil)
    )
}

/// The counting rules of the three cards. Pure and deterministic. It counts only the blocks that
/// `countedBlockIDs` names, which is the one answer to which blocks Reflect counts, and it asks
/// `AreaTimeShareCalculator` for the minutes a block is worth, so the project time is the 한 것
/// of 카테고리별 시간.
struct ReviewWorkCardsCalculator: Sendable {
    /// How many rows of a list a card shows before 모두 보기.
    static let rowLimit = 5

    func cards(
        sources: ReviewWorkSources,
        blocks: [ReviewWorkBlock],
        countedBlockIDs: Set<UUID>,
        period: DateInterval,
        isCurrentPeriod: Bool,
        asOf: Date
    ) -> ReviewWorkCards {
        let counted = blocks.filter { countedBlockIDs.contains($0.block.blockID) }
        // The end of the current period is `asOf`, an instant that has already happened, so
        // something made at that instant is in the period. A completed period ends where the
        // next one starts, and that instant is the next period's.
        func happened(_ date: Date) -> Bool {
            isCurrentPeriod ? date <= period.end : date < period.end
        }
        return ReviewWorkCards(
            routines: routines(sources.routines, counted: counted, happenedByPeriodEnd: happened),
            projects: projects(
                sources.projects,
                routines: sources.routines,
                counted: counted,
                happenedByPeriodEnd: happened
            ),
            tasks: tasks(sources.tasks, period: period, happened: happened, asOf: asOf)
        )
    }

    // MARK: 루틴

    private func routines(
        _ sources: [ReviewWorkSources.RoutineSource],
        counted: [ReviewWorkBlock],
        happenedByPeriodEnd: (Date) -> Bool
    ) -> [ReviewWorkCards.RoutineEntry] {
        var blocksByRoutine = [UUID: [ReviewWorkBlock]]()
        for block in counted {
            if case .routine(let id) = block.owner { blocksByRoutine[id, default: []].append(block) }
        }
        var entries: [(entry: ReviewWorkCards.RoutineEntry, sortOrder: Int)] = []
        for source in sources {
            let blocks = blocksByRoutine[source.id] ?? []
            // A routine with no occurrence is listed while it could have had one, and an archived
            // one only for the history it has.
            if blocks.isEmpty, source.isArchived || !happenedByPeriodEnd(source.createdAt) { continue }
            let done = blocks.filter { $0.block.outcome == .completed }
            func size(_ value: RoutineDurationVariant) -> Int {
                done.filter { ($0.size ?? .normal) == value }.count
            }
            entries.append((ReviewWorkCards.RoutineEntry(
                id: source.id,
                title: source.title,
                isResting: source.pace == .dormant,
                planned: blocks.count,
                completed: done.count,
                partial: blocks.filter { $0.block.outcome == .partial }.count,
                normal: size(.normal),
                reduced: size(.reduced),
                minimum: size(.minimum)
            ), source.sortOrder))
        }
        // Occurrences first, most first. Then the active ones with none, then the ones at rest.
        func group(_ entry: ReviewWorkCards.RoutineEntry) -> Int {
            entry.planned > 0 ? 0 : (entry.isResting ? 2 : 1)
        }
        return entries.sorted { lhs, rhs in
            if group(lhs.entry) != group(rhs.entry) { return group(lhs.entry) < group(rhs.entry) }
            if group(lhs.entry) == 0 {
                if lhs.entry.planned != rhs.entry.planned { return lhs.entry.planned > rhs.entry.planned }
            } else if lhs.sortOrder != rhs.sortOrder {
                return lhs.sortOrder < rhs.sortOrder
            }
            if lhs.entry.title != rhs.entry.title { return lhs.entry.title < rhs.entry.title }
            return lhs.entry.id.uuidString < rhs.entry.id.uuidString
        }.map(\.entry)
    }

    // MARK: 프로젝트

    private func projects(
        _ sources: [ReviewWorkSources.ProjectSource],
        routines: [ReviewWorkSources.RoutineSource],
        counted: [ReviewWorkBlock],
        happenedByPeriodEnd: (Date) -> Bool
    ) -> [ReviewWorkCards.ProjectEntry] {
        let shareCalculator = AreaTimeShareCalculator()
        // A routine's occurrences count for the project it belongs to now, as they count on the 루틴
        // card (2026-11-21). 보호 일정 are never counted.
        let projectByRoutine = Dictionary(
            routines.compactMap { routine in routine.projectID.map { (routine.id, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        var blocksByProject = [UUID: [ReviewWorkBlock]]()
        for block in counted {
            switch block.owner {
            case .project(let id):
                blocksByProject[id, default: []].append(block)
            case .routine(let id):
                if let projectID = projectByRoutine[id] { blocksByProject[projectID, default: []].append(block) }
            case .other:
                break
            }
        }
        var entries: [(entry: ReviewWorkCards.ProjectEntry, plannedMinutes: Int, sortOrder: Int)] = []
        for source in sources {
            let blocks = blocksByProject[source.id] ?? []
            // A project with no counted block is listed while it is open and could have had one.
            // A project has no completion date, so activity is what lists a finished one.
            let classification = ProjectClassification(status: source.status, pace: source.pace)
            let isListed = !blocks.isEmpty
                || (!source.isArchived && classification.isOpen && happenedByPeriodEnd(source.createdAt))
            guard isListed else { continue }
            entries.append((ReviewWorkCards.ProjectEntry(
                id: source.id,
                title: source.title,
                isOnHold: classification == .onHold,
                deadline: source.deadline,
                stepsCounted: source.stepStatuses.filter { $0.stage != .onHold }.count,
                stepsDone: source.stepStatuses.filter { $0 == .completed }.count,
                stepsOnHold: source.stepStatuses.filter { $0.stage == .onHold }.count,
                doneMinutes: blocks.reduce(0) { $0 + shareCalculator.doneMinutes($1.block) },
                hasBlocks: !blocks.isEmpty
            ), blocks.reduce(0) { $0 + $1.block.plannedMinutes }, source.sortOrder))
        }
        func group(_ entry: ReviewWorkCards.ProjectEntry) -> Int {
            entry.hasBlocks ? 0 : (entry.isOnHold ? 2 : 1)
        }
        return entries.sorted { lhs, rhs in
            if group(lhs.entry) != group(rhs.entry) { return group(lhs.entry) < group(rhs.entry) }
            if group(lhs.entry) == 0 {
                if lhs.entry.doneMinutes != rhs.entry.doneMinutes {
                    return lhs.entry.doneMinutes > rhs.entry.doneMinutes
                }
                if lhs.plannedMinutes != rhs.plannedMinutes { return lhs.plannedMinutes > rhs.plannedMinutes }
            } else if lhs.sortOrder != rhs.sortOrder {
                return lhs.sortOrder < rhs.sortOrder
            }
            if lhs.entry.title != rhs.entry.title { return lhs.entry.title < rhs.entry.title }
            return lhs.entry.id.uuidString < rhs.entry.id.uuidString
        }.map(\.entry)
    }

    // MARK: 할 일

    private func tasks(
        _ sources: [ReviewWorkSources.TaskSource],
        period: DateInterval,
        happened: (Date) -> Bool,
        asOf: Date
    ) -> ReviewWorkCards.TaskSummary {
        // The one filter of the + 일정 rule: a task that + 일정 made is not counted here. Its
        // blocks still count in every other part of Reflect. Removing this line turns the rule off.
        let tasks = sources.filter { !$0.isScheduleEntry }

        let completed = tasks.filter { task in
            guard task.status == .completed, let at = task.completedAt else { return false }
            return period.start <= at && happened(at)
        }
        let left = tasks.filter { $0.status.isRemaining }
        return ReviewWorkCards.TaskSummary(
            completedInPeriod: completed.count,
            left: left.count,
            nearest: nearestDeadline(of: left, asOf: asOf)
        )
    }

    /// The deadline that comes first among the tasks left, going by the instant it passes: an exact
    /// deadline is its instant, and a date-only one is the start of the next local day in its own
    /// zone, never 23:59. The earliest one still ahead wins. When none is ahead, the latest one that
    /// has passed wins, so a past deadline is not hidden. Tasks with the same instant and the same
    /// kind share the line, named by title and then id.
    private func nearestDeadline(
        of tasks: [ReviewWorkSources.TaskSource],
        asOf: Date
    ) -> ReviewWorkCards.NearestDeadline? {
        let dated: [(task: ReviewWorkSources.TaskSource, instant: Date)] = tasks.compactMap { task in
            guard let instant = try? task.deadline.executionBoundary(projectDeadline: nil) else {
                return nil
            }
            return (task, instant)
        }
        let ahead = dated.filter { $0.instant > asOf }
        let pool: [(task: ReviewWorkSources.TaskSource, instant: Date)]
        let chosen: Date
        if let first = ahead.map(\.instant).min() {
            pool = ahead
            chosen = first
        } else if let last = dated.map(\.instant).max() {
            pool = dated
            chosen = last
        } else {
            return nil
        }
        func kindRank(_ task: ReviewWorkSources.TaskSource) -> Int {
            task.deadline.kind == .exactDateTime ? 0 : 1
        }
        let sameInstant = pool.filter { $0.instant == chosen }.map(\.task)
        guard let first = sameInstant.min(by: {
            (kindRank($0), $0.title, $0.id.uuidString) < (kindRank($1), $1.title, $1.id.uuidString)
        }) else { return nil }
        let sharing = sameInstant.filter { kindRank($0) == kindRank(first) }.sorted {
            ($0.title, $0.id.uuidString) < ($1.title, $1.id.uuidString)
        }
        return ReviewWorkCards.NearestDeadline(titles: sharing.map(\.title), deadline: first.deadline)
    }
}
