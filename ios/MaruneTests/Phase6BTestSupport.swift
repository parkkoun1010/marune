import Foundation
@testable import Marune

enum Phase6BTestSupport {
    static let now = date(year: 2026, month: 8, day: 12, hour: 9)
    static let horizon = DateInterval(
        start: now,
        end: date(year: 2026, month: 8, day: 19, hour: 9)
    )
    static let projectID = id("00000000-0000-0000-0000-000000000601")
    static let stepID = id("00000000-0000-0000-0000-000000000602")
    static let routineID = id("00000000-0000-0000-0000-000000000603")
    static let blockID = id("00000000-0000-0000-0000-000000000604")
    static let executionID = id("00000000-0000-0000-0000-000000000605")
    static let externalEventID = id("00000000-0000-0000-0000-000000000606")
    static let explicitID = id("00000000-0000-0000-0000-000000000607")

    static func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    static func project(
        id: UUID = projectID,
        pace: PaceState = .frontline,
        sortOrder: Int = 0,
        deadline: Date? = horizon.end
    ) -> PlanningSnapshotProject {
        PlanningSnapshotProject(
            id: id,
            status: .active,
            pace: pace,
            sortOrder: sortOrder,
            deadline: deadline,
            lifeAreaID: nil
        )
    }

    static func step(
        id: UUID = stepID,
        projectID: UUID = projectID,
        status: WorkItemStatus = .notStarted,
        estimatedMinutes: Int? = 90,
        sortOrder: Int = 0,
        deadline: WorkItemDeadline = .none
    ) -> PlanningSnapshotProjectStep {
        PlanningSnapshotProjectStep(
            id: id,
            projectID: projectID,
            status: status,
            estimatedMinutes: estimatedMinutes,
            isCritical: false,
            sortOrder: sortOrder,
            completedAt: nil,
            deadline: deadline
        )
    }

    static func routine(
        id: UUID = routineID,
        target: Int = 3,
        sortOrder: Int = 0,
        normalMinutes: Int = 30,
        reducedMinutes: Int = 20,
        minimumMinutes: Int = 10
    ) -> PlanningSnapshotRoutine {
        PlanningSnapshotRoutine(
            id: id,
            pace: .maintenance,
            normalMinutes: normalMinutes,
            reducedMinutes: reducedMinutes,
            minimumMinutes: minimumMinutes,
            targetOccurrencesPerWeek: target,
            sortOrder: sortOrder,
            lifeAreaID: nil,
            activityCategoryID: nil,
            createdAt: now.addingTimeInterval(-86_400 * 30)
        )
    }

    static func block(
        id: UUID = blockID,
        kind: ScheduledBlockKind? = nil,
        planState: ScheduledPlanState = .planned,
        constraint: ScheduleConstraint = .flexible,
        approvalSource: ScheduleApprovalSource = .planningProposal,
        start: Date = now.addingTimeInterval(3_600),
        minutes: Int = 60,
        isUserLocked: Bool = false,
        blocksPlanning: Bool = true,
        projectID: UUID? = nil,
        projectStepID: UUID? = nil,
        routineID: UUID? = routineID
    ) -> PlanningSnapshotScheduledBlock {
        PlanningSnapshotScheduledBlock(
            id: id,
            kind: kind ?? (routineID == nil ? .projectStepWork : .routineOccurrence),
            planState: planState,
            constraint: constraint,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: approvalSource,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(Double(minutes * 60)),
            estimatedMinutes: minutes,
            timeZoneIdentifier: nil,
            isAllDay: false,
            allDayStartDateKey: nil,
            allDayEndDateKey: nil,
            deadline: nil,
            earliestStart: nil,
            latestEnd: nil,
            isUserLocked: isUserLocked,
            blocksPlanning: blocksPlanning,
            lifeAreaID: nil,
            activityCategoryID: nil,
            projectID: projectID,
            projectStepID: projectStepID,
            routineID: routineID
        )
    }

    static func execution(
        id: UUID = executionID,
        scheduledBlockID: UUID? = nil,
        routineID: UUID? = routineID,
        projectStepID: UUID? = nil,
        state: ExecutionState = .completed,
        actualStart: Date = now.addingTimeInterval(-3_600),
        actualDurationSeconds: Int = 3_600,
        isFinalized: Bool = true,
        hasActiveSession: Bool = false,
        durationVariant: RoutineDurationVariant? = nil
    ) -> PlanningSnapshotExecution {
        PlanningSnapshotExecution(
            id: id,
            scheduledBlockID: scheduledBlockID,
            state: state,
            source: .manualDuration,
            routineID: routineID,
            projectStepID: projectStepID,
            plannedStart: actualStart,
            actualStart: actualStart,
            actualEnd: actualStart.addingTimeInterval(Double(actualDurationSeconds)),
            actualDurationSeconds: actualDurationSeconds,
            isFinalized: isFinalized,
            hasActiveSession: hasActiveSession,
            durationVariant: durationVariant
        )
    }

    static func externalEvent(
        hash: String = "accepted-v1"
    ) -> PlanningSnapshotExternalEvent {
        PlanningSnapshotExternalEvent(
            id: externalEventID,
            scheduledBlockID: blockID,
            provider: .appleCalendar,
            acceptedContentHash: hash,
            sourceFingerprint: "source-v1",
            calendarFingerprint: "calendar-v1",
            isDetachedOccurrence: false,
            sourceMissingAt: nil,
            detachedAt: nil
        )
    }

    static func source(
        projects: [PlanningSnapshotProject] = [project()],
        steps: [PlanningSnapshotProjectStep] = [step()],
        routines: [PlanningSnapshotRoutine] = [routine()],
        blocks: [PlanningSnapshotScheduledBlock] = [block()],
        executions: [PlanningSnapshotExecution] = [execution()],
        externalEvents: [PlanningSnapshotExternalEvent] = [externalEvent()]
    ) -> PlanningSnapshotSource {
        PlanningSnapshotSource(
            projects: projects,
            projectSteps: steps,
            routines: routines,
            scheduledBlocks: blocks,
            executions: executions,
            externalEvents: externalEvents
        )
    }

    static func snapshot(
        source: PlanningSnapshotSource = source(),
        intents: [ConfirmedCommitmentIntent] = []
    ) -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: now,
            horizon: horizon,
            revision: PlanningRevision(fingerprint: "fixture"),
            projects: source.projects,
            projectSteps: source.projectSteps,
            routines: source.routines,
            scheduledBlocks: source.scheduledBlocks,
            executions: source.executions,
            externalEvents: source.externalEvents,
            intentInputs: intents
        )
    }

    static func intent(
        source: CommitmentSource,
        strength: CommitmentStrength = .intended,
        role: CommitmentRole = .maintain,
        horizon: CommitmentHorizon = .weekly,
        target: AllocationTargetIntent,
        provenance: CommitmentIntentSource = .explicitPersistent,
        scope: CommitmentIntentScope = .persistent
    ) throws -> ConfirmedCommitmentIntent {
        try ConfirmedCommitmentIntent(
            commitmentSource: source,
            policy: CommitmentPolicy(
                strength: strength,
                role: role,
                horizon: horizon,
                allocationTarget: target
            ),
            intentSource: provenance,
            scope: scope
        )
    }

    static func date(year: Int, month: Int, day: Int, hour: Int) -> Date {
        calendar().date(from: DateComponents(
            timeZone: calendar().timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour
        ))!
    }

    static func id(_ value: String) -> UUID {
        UUID(uuidString: value)!
    }
}

actor Phase6BSnapshotReader: PlanningSnapshotSourceReading {
    private let source: PlanningSnapshotSource
    private(set) var readCount = 0

    init(source: PlanningSnapshotSource) {
        self.source = source
    }

    func readPlanningSnapshotSource(
        request _: PlanningSnapshotReadRequest
    ) async throws -> PlanningSnapshotSource {
        readCount += 1
        return source
    }
}
