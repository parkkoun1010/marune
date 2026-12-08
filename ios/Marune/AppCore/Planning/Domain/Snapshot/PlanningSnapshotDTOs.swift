import Foundation

struct PlanningSnapshotLifeArea: Equatable, Sendable {
    let id: UUID
    let sortOrder: Int
}

/// Active, PII-free category ownership used only by planning read models.
/// Persistence remains owned by the existing V6 ActivityCategory model.
struct PlanningSnapshotActivityCategory: Equatable, Sendable {
    let id: UUID
    let lifeAreaID: UUID
}

struct PlanningSnapshotProject: Equatable, Sendable {
    let id: UUID
    let status: ProjectStatus
    let pace: PaceState
    let sortOrder: Int
    let deadline: Date?
    let lifeAreaID: UUID?
}

struct PlanningSnapshotProjectStep: Equatable, Sendable {
    let id: UUID
    let projectID: UUID
    let status: WorkItemStatus
    let estimatedMinutes: Int?
    let isCritical: Bool
    let sortOrder: Int
    let completedAt: Date?
    let deadline: WorkItemDeadline
    /// Whether `+` › 일정 made this item (`WorkItem.isScheduleEntry`). An 일정 is never a 할 일 to
    /// plan: it is no commitment, no work, and no target of 시간 잡기, while its block stays a block
    /// planning works around and points at it (2026-11-23).
    let isScheduleEntry: Bool
    /// Whether a finalized 일부 record of the task stands (not voided), from any week. It is the one
    /// fact planning reads of records outside `executions`, so a task begun in an earlier week is
    /// begun (DECISIONS 2026-11-24 rule 12); those records count toward nothing else.
    let hasPartialRecord: Bool
    /// Whether a piece of it is done (step 1 S11): a finalized 완료 record that stands, from any
    /// week, of a block shorter than its 예상 시간. Part of the task is done, so it is begun, as with
    /// an 일부 record; the record counts toward nothing else.
    let hasDonePiece: Bool
    /// The minutes recorded for it after its 남은 시간 for this week was confirmed, as 기록 counts
    /// them (after S11): `TaskWorkState.remaining` lowers the 남은 시간 by them. 0 with no 남은 시간.
    let recordedSinceRemaining: Int

    init(
        id: UUID,
        projectID: UUID,
        status: WorkItemStatus,
        estimatedMinutes: Int?,
        isCritical: Bool,
        sortOrder: Int,
        completedAt: Date?,
        deadline: WorkItemDeadline = .none,
        isScheduleEntry: Bool = false,
        hasPartialRecord: Bool = false,
        hasDonePiece: Bool = false,
        recordedSinceRemaining: Int = 0
    ) {
        self.id = id
        self.projectID = projectID
        self.status = status
        self.estimatedMinutes = estimatedMinutes
        self.isCritical = isCritical
        self.sortOrder = sortOrder
        self.completedAt = completedAt
        self.deadline = deadline
        self.isScheduleEntry = isScheduleEntry
        self.hasPartialRecord = hasPartialRecord
        self.hasDonePiece = hasDonePiece
        self.recordedSinceRemaining = recordedSinceRemaining
    }

    /// A 할 일 still to do: not finished, not on hold, and not an 일정.
    var isRemainingTask: Bool { status.isRemaining && !isScheduleEntry }
}

/// A finite WorkItem whose owner is a LifeArea rather than a Project. This is
/// a read-side adapter only; V6 persists a single WorkItem model for both
/// ownership shapes.
struct PlanningSnapshotStandaloneWorkItem: Equatable, Sendable {
    let id: UUID
    let lifeAreaID: UUID
    let status: WorkItemStatus
    let estimatedMinutes: Int?
    let isCritical: Bool
    let sortOrder: Int
    let completedAt: Date?
    let deadline: WorkItemDeadline
    /// Whether `+` › 일정 made this item, as on `PlanningSnapshotProjectStep` (2026-11-23).
    var isScheduleEntry = false
    /// Whether a finalized 일부 record of it stands, from any week, as on `PlanningSnapshotProjectStep`.
    var hasPartialRecord = false
    /// Whether a piece of it is done, as on `PlanningSnapshotProjectStep` (S11).
    var hasDonePiece = false
    /// The minutes recorded for it after its 남은 시간 was confirmed, as on
    /// `PlanningSnapshotProjectStep` (after S11).
    var recordedSinceRemaining = 0

    /// A 할 일 still to do: not finished, not on hold, and not an 일정.
    var isRemainingTask: Bool { status.isRemaining && !isScheduleEntry }
}

struct PlanningSnapshotRoutine: Equatable, Sendable {
    let id: UUID
    let pace: PaceState
    let normalMinutes: Int?
    let reducedMinutes: Int?
    let minimumMinutes: Int?
    let targetOccurrencesPerWeek: Int
    let sortOrder: Int
    let lifeAreaID: UUID?
    let activityCategoryID: UUID?
    let createdAt: Date
}

struct PlanningSnapshotScheduledBlock: Equatable, Sendable {
    let id: UUID
    let kind: ScheduledBlockKind
    let planState: ScheduledPlanState
    let constraint: ScheduleConstraint
    let timeSemantics: ScheduleTimeSemantics
    let availability: ScheduleAvailability
    let approvalSource: ScheduleApprovalSource
    let plannedStart: Date
    let plannedEnd: Date
    let estimatedMinutes: Int?
    let timeZoneIdentifier: String?
    let isAllDay: Bool
    let allDayStartDateKey: String?
    let allDayEndDateKey: String?
    let deadline: Date?
    let earliestStart: Date?
    let latestEnd: Date?
    let isUserLocked: Bool
    let blocksPlanning: Bool
    let lifeAreaID: UUID?
    let activityCategoryID: UUID?
    let projectID: UUID?
    let projectStepID: UUID?
    let routineID: UUID?
    /// Conservative presence bit for any retained execution history linked to
    /// this block, including voided rows outside the ordinary evidence window.
    var hasLinkedExecutionEvidence: Bool = false
}

struct PlanningSnapshotExecutionSession: Equatable, Hashable, Sendable {
    let id: UUID
    let startedAt: Date
    let endedAt: Date?
    let durationSeconds: Int
    let source: ExecutionSource
}

struct PlanningSnapshotExecution: Equatable, Sendable {
    let id: UUID
    let scheduledBlockID: UUID?
    let state: ExecutionState
    let source: ExecutionSource
    let routineID: UUID?
    let projectStepID: UUID?
    let plannedStart: Date?
    let actualStart: Date?
    let actualEnd: Date?
    let actualDurationSeconds: Int?
    let isFinalized: Bool
    let hasActiveSession: Bool
    let sessions: [PlanningSnapshotExecutionSession]
    /// The length the occurrence was planned at. Nil when none was recorded.
    let durationVariant: RoutineDurationVariant?

    init(
        id: UUID,
        scheduledBlockID: UUID?,
        state: ExecutionState,
        source: ExecutionSource,
        routineID: UUID?,
        projectStepID: UUID?,
        plannedStart: Date?,
        actualStart: Date?,
        actualEnd: Date?,
        actualDurationSeconds: Int?,
        isFinalized: Bool,
        hasActiveSession: Bool,
        sessions: [PlanningSnapshotExecutionSession] = [],
        durationVariant: RoutineDurationVariant? = nil
    ) {
        self.id = id
        self.scheduledBlockID = scheduledBlockID
        self.state = state
        self.source = source
        self.routineID = routineID
        self.projectStepID = projectStepID
        self.plannedStart = plannedStart
        self.actualStart = actualStart
        self.actualEnd = actualEnd
        self.actualDurationSeconds = actualDurationSeconds
        self.isFinalized = isFinalized
        self.hasActiveSession = hasActiveSession
        self.sessions = sessions
        self.durationVariant = durationVariant
    }
}

struct PlanningSnapshotExternalEvent: Equatable, Sendable {
    let id: UUID
    let scheduledBlockID: UUID
    let provider: ExternalEventProvider
    let acceptedContentHash: String
    let sourceFingerprint: String?
    let calendarFingerprint: String?
    let isDetachedOccurrence: Bool
    let sourceMissingAt: Date?
    let detachedAt: Date?
}

struct PlanningSnapshotSource: Equatable, Sendable {
    let lifeAreas: [PlanningSnapshotLifeArea]
    let activityCategories: [PlanningSnapshotActivityCategory]
    let projects: [PlanningSnapshotProject]
    let projectSteps: [PlanningSnapshotProjectStep]
    let standaloneWorkItems: [PlanningSnapshotStandaloneWorkItem]
    let routines: [PlanningSnapshotRoutine]
    let scheduledBlocks: [PlanningSnapshotScheduledBlock]
    let executions: [PlanningSnapshotExecution]
    let externalEvents: [PlanningSnapshotExternalEvent]
    let recurringTimePatterns: [RecurringTimePatternValue]
    let persistedIntents: [ConfirmedCommitmentIntent]

    init(
        lifeAreas: [PlanningSnapshotLifeArea] = [],
        activityCategories: [PlanningSnapshotActivityCategory] = [],
        projects: [PlanningSnapshotProject],
        projectSteps: [PlanningSnapshotProjectStep],
        standaloneWorkItems: [PlanningSnapshotStandaloneWorkItem] = [],
        routines: [PlanningSnapshotRoutine],
        scheduledBlocks: [PlanningSnapshotScheduledBlock],
        executions: [PlanningSnapshotExecution],
        externalEvents: [PlanningSnapshotExternalEvent],
        recurringTimePatterns: [RecurringTimePatternValue] = [],
        persistedIntents: [ConfirmedCommitmentIntent] = []
    ) {
        self.lifeAreas = lifeAreas
        self.activityCategories = activityCategories
        self.projects = projects
        self.projectSteps = projectSteps
        self.standaloneWorkItems = standaloneWorkItems
        self.routines = routines
        self.scheduledBlocks = scheduledBlocks
        self.executions = executions
        self.externalEvents = externalEvents
        self.recurringTimePatterns = recurringTimePatterns
        self.persistedIntents = persistedIntents
    }
}

struct PlanningSnapshot: Equatable, Sendable {
    let capturedAt: Date
    let horizon: DateInterval
    let revision: PlanningRevision
    let lifeAreas: [PlanningSnapshotLifeArea]
    let activityCategories: [PlanningSnapshotActivityCategory]
    let projects: [PlanningSnapshotProject]
    let projectSteps: [PlanningSnapshotProjectStep]
    let standaloneWorkItems: [PlanningSnapshotStandaloneWorkItem]
    let routines: [PlanningSnapshotRoutine]
    let scheduledBlocks: [PlanningSnapshotScheduledBlock]
    let executions: [PlanningSnapshotExecution]
    let externalEvents: [PlanningSnapshotExternalEvent]
    let recurringTimePatterns: [RecurringTimePatternValue]
    let intentInputs: [ConfirmedCommitmentIntent]

    init(
        capturedAt: Date,
        horizon: DateInterval,
        revision: PlanningRevision,
        lifeAreas: [PlanningSnapshotLifeArea] = [],
        activityCategories: [PlanningSnapshotActivityCategory] = [],
        projects: [PlanningSnapshotProject],
        projectSteps: [PlanningSnapshotProjectStep],
        standaloneWorkItems: [PlanningSnapshotStandaloneWorkItem] = [],
        routines: [PlanningSnapshotRoutine],
        scheduledBlocks: [PlanningSnapshotScheduledBlock],
        executions: [PlanningSnapshotExecution],
        externalEvents: [PlanningSnapshotExternalEvent],
        recurringTimePatterns: [RecurringTimePatternValue] = [],
        intentInputs: [ConfirmedCommitmentIntent]
    ) {
        self.capturedAt = capturedAt
        self.horizon = horizon
        self.revision = revision
        self.lifeAreas = lifeAreas
        self.activityCategories = activityCategories
        self.projects = projects
        self.projectSteps = projectSteps
        self.standaloneWorkItems = standaloneWorkItems
        self.routines = routines
        self.scheduledBlocks = scheduledBlocks
        self.executions = executions
        self.externalEvents = externalEvents
        self.recurringTimePatterns = recurringTimePatterns
        self.intentInputs = intentInputs
    }
}

/// Exact Phase 6B revision scope carried by a Phase 6G proposal. Freshness
/// reuses this scope instead of substituting a later clock or a different
/// horizon. The canonicalization version remains the Phase 6B contract.
struct PlanningRevisionScope: Equatable, Hashable, Sendable {
    let referenceNow: Date
    let horizon: DateInterval
    let evidenceStart: Date
    let entityLimit: Int
    let canonicalizationVersion: String
    let capacityAuthority: PlanningCapacityAuthority
    let confirmedIntents: [ConfirmedCommitmentIntent]
    let workItemRequest: WorkItemPlanningRequest?

    init(
        referenceNow: Date,
        horizon: DateInterval,
        evidenceStart: Date,
        entityLimit: Int,
        canonicalizationVersion: String = PlanningRevisionGenerator.version,
        capacityAuthority: PlanningCapacityAuthority = .explicitFactsOnly,
        confirmedIntents: [ConfirmedCommitmentIntent],
        workItemRequest: WorkItemPlanningRequest? = nil
    ) throws {
        guard horizon.start <= referenceNow,
              referenceNow < horizon.end,
              evidenceStart <= referenceNow,
              entityLimit > 0,
              canonicalizationVersion == PlanningRevisionGenerator.version else {
            throw PlanningError.invalidSnapshotHorizon
        }
        if let workItemRequest {
            let requiredHorizon = DateInterval(
                start: min(referenceNow, workItemRequest.selectedPeriod.start),
                end: workItemRequest.selectedPeriod.end
            )
            guard horizon == requiredHorizon else {
                throw PlanningError.invalidSnapshotHorizon
            }
        }
        self.referenceNow = referenceNow
        self.horizon = horizon
        self.evidenceStart = evidenceStart
        self.entityLimit = entityLimit
        self.canonicalizationVersion = canonicalizationVersion
        self.capacityAuthority = capacityAuthority
        self.workItemRequest = workItemRequest
        self.confirmedIntents = Array(Set(confirmedIntents)).sorted {
            $0.canonicalOrderKey < $1.canonicalOrderKey
        }
    }

    var readRequest: PlanningSnapshotReadRequest {
        PlanningSnapshotReadRequest(
            now: referenceNow,
            horizon: horizon,
            evidenceStart: evidenceStart,
            entityLimit: entityLimit,
            workItemRequest: workItemRequest
        )
    }
}

struct PlanningSnapshotReadRequest: Equatable, Hashable, Sendable {
    static let defaultEntityLimit = 10_000

    let now: Date
    let horizon: DateInterval
    let evidenceStart: Date
    let entityLimit: Int
    let workItemRequest: WorkItemPlanningRequest?

    init(
        now: Date,
        horizon: DateInterval,
        evidenceStart: Date,
        entityLimit: Int,
        workItemRequest: WorkItemPlanningRequest? = nil
    ) {
        self.now = now
        self.horizon = horizon
        self.evidenceStart = evidenceStart
        self.entityLimit = entityLimit
        self.workItemRequest = workItemRequest
    }
}

protocol PlanningSnapshotSourceReading: Sendable {
    func readPlanningSnapshotSource(
        request: PlanningSnapshotReadRequest
    ) async throws -> PlanningSnapshotSource
}
