import Foundation

/// The projects, standalone tasks, and routines that 관리 › 카테고리 lists, as they are now. The
/// service maps them in one read, so the screen shows one snapshot of them.
struct CategoryItemSources: Equatable, Sendable {
    struct ProjectSource: Equatable, Sendable {
        let id: UUID
        let title: String
        let lifeAreaID: UUID?
        var activityCategoryID: UUID? = nil
        let status: ProjectStatus
        let isArchived: Bool
        let sortOrder: Int
        /// 할 일 of the project that are not 보류 (stored 막힘 or 제외).
        let stepCount: Int
    }

    struct TaskSource: Equatable, Sendable {
        let id: UUID
        let title: String
        let lifeAreaID: UUID?
        var activityCategoryID: UUID? = nil
        let status: WorkItemStatus
        let sortOrder: Int
    }

    struct RoutineSource: Equatable, Sendable {
        let id: UUID
        let title: String
        let lifeAreaID: UUID?
        let activityCategoryID: UUID?
        let isArchived: Bool
        let sortOrder: Int
        let targetOccurrencesPerWeek: Int
        let normalMinutes: Int?
    }

    var projects: [ProjectSource] = []
    /// Standalone tasks only: a project's steps are in `ProjectSource.stepCount`.
    var tasks: [TaskSource] = []
    var routines: [RoutineSource] = []

    static let empty = CategoryItemSources()
}

/// One item under a 카테고리 or a 세부 카테고리, as its row shows it.
struct CategoryItemRow: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case project
        case task
        case routine
    }

    let id: UUID
    let kind: Kind
    let title: String
    /// 할 일 N개 for a project and 주 N회 · M분 for a routine. A task has none.
    let detail: String?
    /// The word on a finished item (완료 or 보관됨) and on a task that is on hold (보류, 2026-11-22). Nil
    /// on every other item, so that neither a finished item nor a task on hold rests on color alone.
    let badge: String?
    /// Whether the item is finished, which a switch of 끝난 것 shows or hides. A task on hold has its
    /// word and is not finished.
    let isFinished: Bool
}

/// What one 카테고리 lists: its own items, the routines under each of its 세부 카테고리, and what
/// it says when it lists no item.
struct CategoryItemListing: Equatable, Sendable {
    struct Group: Equatable, Sendable {
        let categoryID: UUID
        let items: [CategoryItemRow]
    }

    enum Empty: Equatable, Sendable {
        /// No 세부 카테고리 and no item at all, finished ones included.
        case noItems
        /// Items exist, they are all finished, and the switch is off. `count` is how many the
        /// switch would show.
        case allFinished(count: Int)
    }

    /// The items directly under the 카테고리: projects, then tasks, then routines.
    let items: [CategoryItemRow]
    /// One group per active 세부 카테고리 that was given, in the order given, with its projects, then
    /// tasks, then routines.
    let groups: [Group]
    /// The items listed, so they follow the switch.
    let projectCount: Int
    let taskCount: Int
    let routineCount: Int
    let empty: Empty?

    /// The items listed under a 세부 카테고리.
    func items(inCategory categoryID: UUID) -> [CategoryItemRow] {
        groups.first { $0.categoryID == categoryID }?.items ?? []
    }
}

/// The listing rules of 관리 › 카테고리. Pure and deterministic: the same sources give the same
/// listing in any order.
///
/// A 카테고리 lists the projects and standalone tasks that belong to it and its routines. An item
/// whose 세부 카테고리 is one of the active ones given is listed under that 세부 카테고리, and every
/// other item, including one whose 세부 카테고리 is archived or of another 카테고리, is listed under
/// the 카테고리. Inside a block the order is projects, tasks, routines, and inside a type it is
/// `sortOrder`, title, id.
///
/// A finished item is a project that is completed or archived, a task that is completed, or an
/// archived routine. A project that is on hold is not finished, so it is listed with the rest (an
/// old 중단 now reads 보류), and neither is a task on hold, stored 막힘 or 제외, which is listed with
/// the rest and says 보류. A finished item is listed only when `showsFinished` is on.
struct CategoryItemListingCalculator: Sendable {
    func listing(
        lifeAreaID: UUID,
        categoryIDs: [UUID],
        sources: CategoryItemSources,
        showsFinished: Bool
    ) -> CategoryItemListing {
        let projects = sources.projects
            .filter { $0.lifeAreaID == lifeAreaID }
            .sorted {
                ($0.sortOrder, $0.title, $0.id.uuidString) < ($1.sortOrder, $1.title, $1.id.uuidString)
            }
        let tasks = sources.tasks
            .filter { $0.lifeAreaID == lifeAreaID }
            .sorted {
                ($0.sortOrder, $0.title, $0.id.uuidString) < ($1.sortOrder, $1.title, $1.id.uuidString)
            }
        let routines = sources.routines
            .filter { $0.lifeAreaID == lifeAreaID }
            .sorted {
                ($0.sortOrder, $0.title, $0.id.uuidString) < ($1.sortOrder, $1.title, $1.id.uuidString)
            }
        let nestedIDs = Set(categoryIDs)
        func isNested(_ categoryID: UUID?) -> Bool {
            categoryID.map { nestedIDs.contains($0) } ?? false
        }
        func rows(where belongs: (UUID?) -> Bool) -> [CategoryItemRow] {
            let projectRows: [CategoryItemRow] = projects.filter { belongs($0.activityCategoryID) }.map(row)
            let taskRows: [CategoryItemRow] = tasks.filter { belongs($0.activityCategoryID) }.map(row)
            let routineRows: [CategoryItemRow] = routines.filter { belongs($0.activityCategoryID) }.map(row)
            return projectRows + taskRows + routineRows
        }
        let own = rows { !isNested($0) }
        let nested: [(categoryID: UUID, items: [CategoryItemRow])] = categoryIDs.map { categoryID in
            (categoryID: categoryID, items: rows { $0 == categoryID })
        }

        let finishedCount = (own + nested.flatMap(\.items)).count { $0.isFinished }
        func shown(_ rows: [CategoryItemRow]) -> [CategoryItemRow] {
            showsFinished ? rows : rows.filter { !$0.isFinished }
        }
        let items = shown(own)
        let groups = nested.map { CategoryItemListing.Group(categoryID: $0.categoryID, items: shown($0.items)) }
        let listed = items + groups.flatMap(\.items)

        let hiddenCount = showsFinished ? 0 : finishedCount
        let empty: CategoryItemListing.Empty?
        if !listed.isEmpty {
            empty = nil
        } else if hiddenCount > 0 {
            empty = .allFinished(count: hiddenCount)
        } else if categoryIDs.isEmpty {
            empty = .noItems
        } else {
            empty = nil
        }
        return CategoryItemListing(
            items: items,
            groups: groups,
            projectCount: listed.count { $0.kind == .project },
            taskCount: listed.count { $0.kind == .task },
            routineCount: listed.count { $0.kind == .routine },
            empty: empty
        )
    }

    private func row(_ project: CategoryItemSources.ProjectSource) -> CategoryItemRow {
        let badge: String?
        if project.isArchived {
            badge = "보관됨"
        } else {
            switch project.status {
            case .completed: badge = "완료"
            case .planned, .active, .paused, .cancelled: badge = nil
            }
        }
        return CategoryItemRow(
            id: project.id,
            kind: .project,
            title: project.title,
            detail: "할 일 \(project.stepCount)개",
            badge: badge,
            isFinished: badge != nil
        )
    }

    private func row(_ task: CategoryItemSources.TaskSource) -> CategoryItemRow {
        let badge: String?
        switch task.status.stage {
        case .completed: badge = "완료"
        case .onHold: badge = "보류"
        case .notStarted, .inProgress: badge = nil
        }
        return CategoryItemRow(
            id: task.id,
            kind: .task,
            title: task.title,
            detail: nil,
            badge: badge,
            isFinished: task.status.stage.isFinished
        )
    }

    /// 주 N회 · M분. A routine with no weekly target or no time yet says so in the words the routine
    /// list and editor already use.
    private func row(_ routine: CategoryItemSources.RoutineSource) -> CategoryItemRow {
        let target = routine.targetOccurrencesPerWeek == 0
            ? "주간 목표 없음"
            : "주 \(routine.targetOccurrencesPerWeek)회"
        let minutes = routine.normalMinutes.map { "\($0)분" } ?? "시간 미정"
        return CategoryItemRow(
            id: routine.id,
            kind: .routine,
            title: routine.title,
            detail: "\(target) · \(minutes)",
            badge: routine.isArchived ? "보관됨" : nil,
            isFinished: routine.isArchived
        )
    }
}
