import Foundation

/// How a user may change the time of a block they look at in its detail.
enum ScheduleBlockTimeChangeMode: Equatable, Sendable {
    /// Start and end both move freely, so the length changes too: an 일정, a Marune plan, and a
    /// Routine occurrence alike (step 2 S3). Until then a plan or an occurrence kept its length.
    case startAndEnd
}

enum ScheduleBlockTimeChangePolicy {
    /// Nil means the time stays read-only: Apple Calendar and imported blocks,
    /// cancelled or superseded history, all-day blocks, blocks that already
    /// started or carry an execution record, and kinds with no derived detail.
    static func mode(
        for block: ScheduleBlockSnapshot,
        now: Date
    ) -> ScheduleBlockTimeChangeMode? {
        guard block.planState == .planned,
              block.kind == .projectStepWork || block.kind == .routineOccurrence,
              block.approvalSource != .calendarImport,
              !block.hasExternalEventLink,
              !block.isAllDay,
              block.executionRecordCount == 0,
              block.plannedStart > now else {
            return nil
        }
        return .startAndEnd
    }
}

enum ScheduleBlockTimeChangeError: Error, Equatable, Sendable {
    case notChangeable
    case startsBeforeNow
}

extension ScheduleBlockSnapshot {
    /// A Marune plan the user moved or resized (step 2 S3, rule 8): planning leaves it where it is
    /// until the user hands it back. An 일정 and a block placed with + 일정 › 기존 항목 are stored
    /// locked too, but they are the user's own, not pinned plans.
    var isPinnedPlan: Bool {
        approvalSource == .planningProposal && isUserLocked
    }
}

enum ScheduleBlockTimeChangeResult: Equatable, Sendable {
    case saved(ScheduleBlockSnapshot)
    case review(DirectScheduleConflictReview)
}

extension PlanningSnapshot {
    /// The same reality without one block, so a block that moves is never
    /// counted as a conflict with its own new time. The revision is unchanged
    /// because staleness is still judged against the stored reality.
    func excludingScheduledBlock(_ id: UUID) -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: capturedAt,
            horizon: horizon,
            revision: revision,
            lifeAreas: lifeAreas,
            activityCategories: activityCategories,
            projects: projects,
            projectSteps: projectSteps,
            standaloneWorkItems: standaloneWorkItems,
            routines: routines,
            scheduledBlocks: scheduledBlocks.filter { $0.id != id },
            executions: executions,
            externalEvents: externalEvents,
            recurringTimePatterns: recurringTimePatterns,
            intentInputs: intentInputs
        )
    }
}
