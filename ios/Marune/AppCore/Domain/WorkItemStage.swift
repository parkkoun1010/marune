import Foundation

/// How 박건 reads and sets a task's 상태: 시작 전, 진행 중, 보류, or 완료 (2026-11-22). The screens show
/// and ask for these four in place of the five statuses a task stores. The task still stores one of
/// `WorkItemStatus`, so no schema changes, and this type is the one place that reads a stored status
/// as a stage, writes a stage as a status, and says what each stage means to planning and to the
/// counts, as `ProjectClassification` does for a project.
///
/// - 시작 전 and 진행 중: the task is still to be done. Planning places time for it, and it is one of
///   the 남은 할 일 that every count reads.
/// - 보류: the task is set aside for now, whether it is stored 막힘 or 제외. Planning places nothing for
///   it, an explicit 시간 잡기 is refused, and no count reads it as 남은 할 일 or as a failure. It is
///   not finished, so a list keeps it visible and marks it 보류.
/// - 완료: the task is finished.
enum WorkItemStage: CaseIterable, Hashable, Sendable {
    case notStarted
    case inProgress
    case onHold
    case completed

    /// The stage a stored status reads as. 막힘 and 제외 both read as 보류.
    init(status: WorkItemStatus) {
        switch status {
        case .notStarted: self = .notStarted
        case .inProgress: self = .inProgress
        case .blocked, .excluded: self = .onHold
        case .completed: self = .completed
        }
    }

    /// The status to store when 박건 picks this stage for a task stored as `current`. 보류 stores 막힘,
    /// except for a task that already reads as 보류, which keeps the status it has (막힘 or 제외), so
    /// picking the stage a task already reads as changes nothing.
    func stored(replacing current: WorkItemStatus) -> WorkItemStatus {
        switch self {
        case .notStarted: .notStarted
        case .inProgress: .inProgress
        case .completed: .completed
        case .onHold: WorkItemStage(status: current) == .onHold ? current : .blocked
        }
    }

    /// Whether the task is still to be done: 시작 전 and 진행 중. Planning places time only for these
    /// (the weekly plan, a replan, an explicit 시간 잡기, and the tasks Direct Add can give a time),
    /// and these are the 남은 할 일 that Reflect, 관리, and the checks before an archive count.
    var isRemaining: Bool {
        self == .notStarted || self == .inProgress
    }

    /// Whether the task is finished: 완료 only. A list hides it behind its switch of 끝난 것, and a
    /// task on hold is not behind it.
    var isFinished: Bool {
        self == .completed
    }

    /// What 시간 잡기 says to a task that is on hold, in the words a refusal and a detail screen both
    /// use.
    static let onHoldFindingTimeMessage = "보류인 할 일이에요. 상태를 바꾼 뒤 시간을 잡아 주세요."
}

extension WorkItemStatus {
    var stage: WorkItemStage {
        WorkItemStage(status: self)
    }

    /// Whether the task is still to be done, as `WorkItemStage.isRemaining` says it.
    var isRemaining: Bool {
        stage.isRemaining
    }
}
