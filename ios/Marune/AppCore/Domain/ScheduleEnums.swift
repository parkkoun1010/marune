enum ScheduledBlockKind: String, CaseIterable, Codable, Sendable {
    case appleFixed
    case maruneFixed
    case flexibleWork
    case routineOccurrence
    case projectStepWork
    case sleep
    case meal
    case transit
    case lifeMaintenance
    case recovery
    case intentionalBuffer

    static let fallback: ScheduledBlockKind = .maruneFixed
}

enum ScheduledPlanState: String, CaseIterable, Codable, Sendable {
    case planned
    case cancelled
    case superseded

    static let fallback: ScheduledPlanState = .planned
}

/// Why a block was cancelled (U1, 2026-12-05, `docs/USUAL_WEEK_PLAN.md` §1.5), stored as its raw value
/// in `ScheduledBlock.cancellationReasonRaw`. A cancelled block with none was cancelled for a reason
/// not recorded.
enum ScheduledBlockCancellationReason: String, CaseIterable, Codable, Sendable {
    /// A new 일정 took its time; `pushedOutByBlockID` names that block.
    case pushedOut
    case userCancelled
    case proposalRemoved
    /// 오늘은 쉬기, or this week's 쉼.
    case rested
}

enum ScheduleConstraint: String, CaseIterable, Codable, Sendable {
    case hard
    case protected
    case flexible

    static let fallback: ScheduleConstraint = .flexible
}

enum ScheduleTimeSemantics: String, CaseIterable, Codable, Sendable {
    case absolute
    case zoned
    case floating
    case allDay

    static let fallback: ScheduleTimeSemantics = .absolute
}

enum ScheduleAvailability: String, CaseIterable, Codable, Sendable {
    case busy
    case free
    case tentative
    case unavailable
    case unknown

    static let fallback: ScheduleAvailability = .unknown
}

enum ScheduleApprovalSource: String, CaseIterable, Codable, Sendable {
    case directUser
    case calendarImport
    case planningProposal

    static let fallback: ScheduleApprovalSource = .directUser
}

enum RoutineDurationVariant: String, CaseIterable, Codable, Sendable {
    case normal
    case reduced
    case minimum

    static let fallback: RoutineDurationVariant = .normal
}

enum ExecutionState: String, CaseIterable, Codable, Sendable {
    case inProgress
    case completed
    case partial
    case notDone

    static let fallback: ExecutionState = .inProgress
}

enum ExecutionSource: String, CaseIterable, Codable, Sendable {
    case exactTimer
    case manualDuration
    case plannedPercentageEstimate
    case importedFixedEventAttendance
    case unknown

    static let fallback: ExecutionSource = .unknown
}

enum ExternalEventProvider: String, CaseIterable, Codable, Sendable {
    case appleCalendar

    static let fallback: ExternalEventProvider = .appleCalendar
}
