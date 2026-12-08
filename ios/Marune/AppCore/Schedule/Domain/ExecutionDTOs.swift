import Foundation

struct ExecutionSessionSnapshot: Equatable, Sendable {
    let id: UUID
    let startedAt: Date
    let endedAt: Date?
    let durationSeconds: Int
    let source: ExecutionSource
    let deviceID: String?
    let createdAt: Date
    let updatedAt: Date
}

struct ExecutionRecordSnapshot: Equatable, Sendable {
    let id: UUID
    let executionState: ExecutionState
    let source: ExecutionSource
    let scheduledBlockID: UUID?
    let scheduledBlockIDSnapshot: UUID?
    let actualStart: Date?
    let actualEnd: Date?
    let actualDurationSeconds: Int?
    let plannedPercentage: Double?
    let titleSnapshot: String
    let originKind: ScheduledBlockKind
    let routineIDSnapshot: UUID?
    let projectStepIDSnapshot: UUID?
    let lifeAreaIDSnapshot: UUID?
    let categoryIDSnapshot: UUID?
    let plannedStartSnapshot: Date?
    let plannedEndSnapshot: Date?
    let durationVariant: RoutineDurationVariant?
    let finalizedAt: Date?
    let voidedAt: Date?
    let supersedesRecordID: UUID?
    let sessions: [ExecutionSessionSnapshot]
    let createdAt: Date
    let updatedAt: Date
}

struct ActiveTimerSnapshot: Equatable, Sendable {
    let recordID: UUID
    let scheduledBlockIDSnapshot: UUID?
    let titleSnapshot: String
    let deviceID: String
    let accumulatedClosedSeconds: Int
    let openSessionID: UUID
    let openSessionStartedAt: Date
    let effectiveElapsedSecondsAtReferenceDate: Int
    let recordUpdatedAt: Date
}

struct ManualExecutionDraft: Equatable, Sendable {
    let blockID: UUID
    let durationSeconds: Int
    let state: ExecutionState
    let actualStart: Date?
    let actualEnd: Date?

    init(
        blockID: UUID,
        durationSeconds: Int,
        state: ExecutionState,
        actualStart: Date? = nil,
        actualEnd: Date? = nil
    ) {
        self.blockID = blockID
        self.durationSeconds = durationSeconds
        self.state = state
        self.actualStart = actualStart
        self.actualEnd = actualEnd
    }
}

struct PercentageExecutionDraft: Equatable, Sendable {
    let blockID: UUID
    let percentage: Double
}

struct AttendanceExecutionDraft: Equatable, Sendable {
    let blockID: UUID
    let attended: Bool
}

enum ExecutionReplacementDraft: Equatable, Sendable {
    case manual(ManualExecutionDraft)
    case percentage(PercentageExecutionDraft)
    case importedAttendance(AttendanceExecutionDraft)

    var blockID: UUID {
        switch self {
        case .manual(let draft):
            draft.blockID
        case .percentage(let draft):
            draft.blockID
        case .importedAttendance(let draft):
            draft.blockID
        }
    }
}
