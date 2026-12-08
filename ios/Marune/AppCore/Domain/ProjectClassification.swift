import Foundation

/// How 박건 sorts a Project: 집중, 유지, 보류, or 완료 (2026-11-21). The screens show and ask for this
/// one thing in place of the Project's status and pace. The Project still stores those two fields,
/// so no schema changes, and this type is the one place that reads the pair and writes it.
///
/// - 집중 and 유지: the weekly plan takes the project's items, 집중 first.
/// - 보류: the weekly plan takes nothing. An explicit 시간 잡기 on one item still works.
/// - 완료: the weekly plan takes nothing, and 시간 잡기 does not work.
enum ProjectClassification: CaseIterable, Hashable, Sendable {
    case focus
    case maintenance
    case onHold
    case completed

    /// The classification a stored pair reads as. Only an active project with a pace that is not
    /// dormant is 집중 or 유지; 예정, 일시 중지, 중단, and an active project at rest all mean a
    /// project nobody is working on now, which is 보류.
    init(status: ProjectStatus, pace: PaceState) {
        switch (status, pace) {
        case (.completed, _):
            self = .completed
        case (.planned, _), (.paused, _), (.cancelled, _), (.active, .dormant):
            self = .onHold
        case (.active, .frontline):
            self = .focus
        case (.active, .maintenance):
            self = .maintenance
        }
    }

    /// The pair to store when 박건 picks this classification. 집중 and 유지 set both fields. 보류 and
    /// 완료 keep the pace the project has, so the project keeps its place in the order of that pace.
    func stored(keepingPace pace: PaceState) -> (status: ProjectStatus, pace: PaceState) {
        switch self {
        case .focus: (.active, .frontline)
        case .maintenance: (.active, .maintenance)
        case .onHold: (.paused, pace)
        case .completed: (.completed, pace)
        }
    }

    /// What a Project starts as, wherever it is made: 유지, so the weekly plan reads it and it does
    /// not outrank anything.
    static let initial: ProjectClassification = .maintenance

    /// The pair a new Project is stored as.
    static var initialStored: (status: ProjectStatus, pace: PaceState) {
        initial.stored(keepingPace: .maintenance)
    }

    /// Whether the weekly plan takes the project's items: 집중 and 유지.
    var isInWeeklyPlan: Bool {
        self == .focus || self == .maintenance
    }

    /// Whether the project can still take work: 집중, 유지, and 보류. It decides whether an explicit
    /// 시간 잡기 on one of its items works, whether a block can be made for one of its items, and
    /// whether a picker offers the project.
    var isOpen: Bool {
        self != .completed
    }
}

/// A project's level in 관리 (step 1 S6, 박건's Q2 of 2026-11-25): the five words of the week, a
/// project saying 보류 where a routine says 쉼, and 완료 apart. 반드시 and 여유 are kept as a default
/// row beside the pair of 집중 and of 유지 (`updatePlanningDefault`); the other four are the stored
/// pair alone (`ProjectClassification`). The four keep their names, so `.focus` is 집중 in both.
enum ProjectLevel: CaseIterable, Hashable, Sendable {
    case required
    case focus
    case maintenance
    case optional
    case onHold
    case completed

    /// The level of a project with no default row: its 분류.
    init(_ classification: ProjectClassification) {
        switch classification {
        case .focus: self = .focus
        case .maintenance: self = .maintenance
        case .onHold: self = .onHold
        case .completed: self = .completed
        }
    }

    /// A level of the week as a project's: 쉼 is 보류.
    init(_ level: PlanningLevel) {
        switch level {
        case .required: self = .required
        case .focus: self = .focus
        case .maintain: self = .maintenance
        case .optional: self = .optional
        case .rest: self = .onHold
        }
    }

    /// The 분류 its stored pair reads as: 반드시 is stored as 집중, 여유 as 유지.
    var classification: ProjectClassification {
        switch self {
        case .required, .focus: .focus
        case .maintenance, .optional: .maintenance
        case .onHold: .onHold
        case .completed: .completed
        }
    }

    /// The level planning reads, or nil for 완료, which is no part of a week.
    var planningLevel: PlanningLevel? {
        switch self {
        case .required: .required
        case .focus: .focus
        case .maintenance: .maintain
        case .optional: .optional
        case .onHold: .rest
        case .completed: nil
        }
    }
}

extension Project {
    var classification: ProjectClassification {
        ProjectClassification(status: status, pace: paceState)
    }
}

extension PlanningSnapshotProject {
    var classification: ProjectClassification {
        ProjectClassification(status: status, pace: pace)
    }
}
