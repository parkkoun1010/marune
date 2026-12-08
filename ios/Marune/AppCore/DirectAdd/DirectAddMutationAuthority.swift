import Foundation
import SwiftData

struct DirectScheduleWriteValues: Equatable, Sendable {
    let plannedStart: Date
    let plannedEnd: Date
    let timeZoneIdentifier: String?
}

struct DirectAddScheduleReceipt: Equatable, Sendable {
    let workItemID: UUID?
    let routineID: UUID?
    let scheduledBlockID: UUID
}

struct DirectScheduleConflictContext: Equatable, Sendable {
    let snapshot: PlanningSnapshot
    let revisionScope: PlanningRevisionScope
    let persistenceRevision: PlanningRevision
}

enum DirectAddScheduleSubmissionResult: Equatable, Sendable {
    case saved(DirectAddScheduleReceipt)
    case review(DirectScheduleConflictReview)

    var receipt: DirectAddScheduleReceipt? {
        guard case .saved(let receipt) = self else { return nil }
        return receipt
    }

    var review: DirectScheduleConflictReview? {
        guard case .review(let review) = self else { return nil }
        return review
    }
}

enum DirectAddMutationError: Error, Equatable, Sendable {
    case scheduleConflict(DirectScheduleConflict)
    case staleRealityReview
    case invalidRealityReview
    case persistenceFailure
}

extension ScheduleStoreActor {
    func createDirectScheduledWorkItem(
        workItem values: WorkItemWriteValues,
        schedule: DirectScheduleWriteValues,
        conflictSnapshot: PlanningSnapshot,
        calendar: Calendar,
        at date: Date
    ) throws -> DirectAddScheduleReceipt {
        try validateDirectSchedule(
            schedule,
            conflictSnapshot: conflictSnapshot,
            calendar: calendar
        )
        return try createDirectScheduledWorkItemAfterValidation(
            workItem: values,
            schedule: schedule,
            at: date
        )
    }

    func submitDirectScheduledWorkItem(
        workItem values: WorkItemWriteValues,
        schedule: DirectScheduleWriteValues,
        conflictContext: DirectScheduleConflictContext,
        calendar: Calendar,
        at date: Date
    ) throws -> DirectAddScheduleSubmissionResult {
        if let review = try directScheduleReview(
            schedule,
            conflictContext: conflictContext,
            calendar: calendar
        ) {
            return .review(review)
        }
        return .saved(try createDirectScheduledWorkItemAfterValidation(
            workItem: values,
            schedule: schedule,
            at: date
        ))
    }

    func confirmDirectScheduledWorkItem(
        workItem values: WorkItemWriteValues,
        schedule: DirectScheduleWriteValues,
        review: DirectScheduleConflictReview,
        conflictContext: DirectScheduleConflictContext,
        calendar: Calendar,
        at date: Date
    ) throws -> DirectAddScheduleReceipt {
        try validateRealityConfirmation(
            schedule,
            review: review,
            conflictContext: conflictContext,
            calendar: calendar
        )
        return try createDirectScheduledWorkItemAfterValidation(
            workItem: values,
            schedule: schedule,
            at: date
        )
    }

    /// `pushingOut` names the plans the 일정 pushes out in the same save (USUAL_WEEK_PLAN §2.2).
    func createDirectScheduledWorkItemAfterValidation(
        workItem values: WorkItemWriteValues,
        schedule: DirectScheduleWriteValues,
        location: String? = nil,
        pushingOut: [UUID] = [],
        at date: Date
    ) throws -> DirectAddScheduleReceipt {
        do {
            let normalized = try validatedWorkItemValues(values)
            let relationships = try workItemRelationships(normalized.placement)
            let trustBaseline = try planningTrustSourceBaseline()
            let item = WorkItem(
                title: normalized.title,
                notes: normalized.notes,
                status: normalized.status,
                estimatedMinutes: normalized.estimatedMinutes,
                isCritical: normalized.isCritical,
                sortOrder: try nextWorkItemSortOrder(for: normalized.placement),
                completedAt: normalized.status == .completed ? date : nil,
                deadline: normalized.deadline,
                project: relationships.project,
                standaloneLifeArea: relationships.lifeArea,
                createdAt: date
            )
            _ = try WorkItemDomainValidator.validate(item)
            let (block, detail) = try makeDirectWorkItemBlock(
                item: item,
                schedule: schedule,
                at: date
            )
            block.location = location
            modelContext.insert(item)
            modelContext.insert(block)
            modelContext.insert(detail)
            relationships.project?.updatedAt = date
            relationships.lifeArea?.updatedAt = date
            try directAddSaveOrRollback(
                trustBaseline: trustBaseline,
                blocks: [block],
                pushedOut: try pushOutPlans(pushingOut, by: block.id, at: date),
                occurredAt: date
            )
            return DirectAddScheduleReceipt(
                workItemID: item.id,
                routineID: nil,
                scheduledBlockID: block.id
            )
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        }
    }

    func scheduleDirectWorkItem(
        id: UUID,
        schedule: DirectScheduleWriteValues,
        conflictSnapshot: PlanningSnapshot,
        calendar: Calendar,
        at date: Date
    ) throws -> DirectAddScheduleReceipt {
        try validateDirectSchedule(
            schedule,
            conflictSnapshot: conflictSnapshot,
            calendar: calendar
        )
        return try scheduleDirectWorkItemAfterValidation(
            id: id,
            schedule: schedule,
            at: date
        )
    }

    func submitDirectWorkItemSchedule(
        id: UUID,
        schedule: DirectScheduleWriteValues,
        conflictContext: DirectScheduleConflictContext,
        calendar: Calendar,
        at date: Date
    ) throws -> DirectAddScheduleSubmissionResult {
        if let review = try directScheduleReview(
            schedule,
            conflictContext: conflictContext,
            calendar: calendar
        ) {
            return .review(review)
        }
        return .saved(try scheduleDirectWorkItemAfterValidation(
            id: id,
            schedule: schedule,
            at: date
        ))
    }

    func confirmDirectWorkItemSchedule(
        id: UUID,
        schedule: DirectScheduleWriteValues,
        review: DirectScheduleConflictReview,
        conflictContext: DirectScheduleConflictContext,
        calendar: Calendar,
        at date: Date
    ) throws -> DirectAddScheduleReceipt {
        try validateRealityConfirmation(
            schedule,
            review: review,
            conflictContext: conflictContext,
            calendar: calendar
        )
        return try scheduleDirectWorkItemAfterValidation(
            id: id,
            schedule: schedule,
            at: date
        )
    }

    func scheduleDirectWorkItemAfterValidation(
        id: UUID,
        schedule: DirectScheduleWriteValues,
        at date: Date
    ) throws -> DirectAddScheduleReceipt {
        let item = try workItem(id: id)
        _ = try WorkItemDomainValidator.validate(item)
        guard item.status.isRemaining else {
            throw ScheduleServiceError.cannotCreateWorkBlockForUnavailableStep
        }
        let (block, detail) = try makeDirectWorkItemBlock(
            item: item,
            schedule: schedule,
            at: date
        )
        modelContext.insert(block)
        modelContext.insert(detail)
        try directAddSaveOrRollback(
            trustBaseline: try planningTrustSourceBaseline(),
            blocks: [block],
            occurredAt: date
        )
        return DirectAddScheduleReceipt(
            workItemID: item.id,
            routineID: nil,
            scheduledBlockID: block.id
        )
    }

    func scheduleDirectRoutine(
        id: UUID,
        schedule: DirectScheduleWriteValues,
        conflictSnapshot: PlanningSnapshot,
        calendar: Calendar,
        at date: Date
    ) throws -> DirectAddScheduleReceipt {
        try validateDirectSchedule(
            schedule,
            conflictSnapshot: conflictSnapshot,
            calendar: calendar
        )
        return try scheduleDirectRoutineAfterValidation(
            id: id,
            schedule: schedule,
            at: date
        )
    }

    func submitDirectRoutineSchedule(
        id: UUID,
        schedule: DirectScheduleWriteValues,
        conflictContext: DirectScheduleConflictContext,
        calendar: Calendar,
        at date: Date
    ) throws -> DirectAddScheduleSubmissionResult {
        if let review = try directScheduleReview(
            schedule,
            conflictContext: conflictContext,
            calendar: calendar
        ) {
            return .review(review)
        }
        return .saved(try scheduleDirectRoutineAfterValidation(
            id: id,
            schedule: schedule,
            at: date
        ))
    }

    func confirmDirectRoutineSchedule(
        id: UUID,
        schedule: DirectScheduleWriteValues,
        review: DirectScheduleConflictReview,
        conflictContext: DirectScheduleConflictContext,
        calendar: Calendar,
        at date: Date
    ) throws -> DirectAddScheduleReceipt {
        try validateRealityConfirmation(
            schedule,
            review: review,
            conflictContext: conflictContext,
            calendar: calendar
        )
        return try scheduleDirectRoutineAfterValidation(
            id: id,
            schedule: schedule,
            at: date
        )
    }

    private func scheduleDirectRoutineAfterValidation(
        id: UUID,
        schedule: DirectScheduleWriteValues,
        at date: Date
    ) throws -> DirectAddScheduleReceipt {
        let routine = try fetchRoutine(id: id)
        guard routine.archivedAt == nil else {
            throw ScheduleServiceError.cannotCreateOccurrenceFromArchivedRoutine
        }
        guard let lifeArea = routine.lifeArea else {
            throw DomainValidationError.routineLifeAreaRequired
        }
        try validateClassification(
            lifeArea: lifeArea,
            activityCategory: routine.activityCategory,
            requiresActiveParents: true
        )
        let timing = try directTiming(schedule)
        let title = try ScheduleValueValidator.normalizeTitle(routine.title)
        let block = directBlock(
            title: title,
            timing: timing,
            kind: .routineOccurrence,
            lifeArea: lifeArea,
            activityCategory: routine.activityCategory,
            at: date
        )
        let occurrence = RoutineOccurrence(
            routineIDSnapshot: routine.id,
            titleSnapshot: title,
            durationVariant: .normal,
            plannedMinutesSnapshot: timing.estimatedMinutes ?? timingDuration(schedule),
            routine: routine,
            scheduledBlock: block,
            createdAt: date
        )
        modelContext.insert(block)
        modelContext.insert(occurrence)
        try directAddSaveOrRollback(
            trustBaseline: try planningTrustSourceBaseline(),
            blocks: [block],
            occurredAt: date
        )
        return DirectAddScheduleReceipt(
            workItemID: nil,
            routineID: routine.id,
            scheduledBlockID: block.id
        )
    }

    func makeDirectWorkItemBlock(
        item: WorkItem,
        schedule: DirectScheduleWriteValues,
        at date: Date
    ) throws -> (ScheduledBlock, ProjectWorkBlock) {
        guard let lifeArea = item.effectiveLifeArea,
              lifeArea.archivedAt == nil else {
            throw DomainValidationError.workItemLifeAreaRequired
        }
        if let project = item.project {
            guard project.archivedAt == nil else {
                throw ScheduleServiceError.cannotCreateWorkBlockFromArchivedProject
            }
            guard project.classification.isOpen else {
                throw ScheduleServiceError.cannotCreateWorkBlockForInactiveProject(project.status)
            }
        }
        let deadline = try projectWorkDeadline(for: item, proposedEnd: schedule.plannedEnd)
        let timing = try directTiming(schedule, deadline: deadline)
        let title = try ScheduleValueValidator.normalizeTitle(item.title)
        let block = directBlock(
            title: title,
            timing: timing,
            kind: .projectStepWork,
            lifeArea: lifeArea,
            activityCategory: item.effectiveActivityCategory,
            at: date
        )
        let detail = ProjectWorkBlock(
            projectIDSnapshot: item.project?.id,
            workItemIDSnapshot: item.id,
            projectTitleSnapshot: item.project?.title,
            workItemTitleSnapshot: title,
            estimatedMinutesSnapshot: timing.estimatedMinutes ?? timingDuration(schedule),
            workItem: item,
            scheduledBlock: block,
            createdAt: date
        )
        return (block, detail)
    }

    private func validateDirectSchedule(
        _ schedule: DirectScheduleWriteValues,
        conflictSnapshot: PlanningSnapshot,
        calendar: Calendar
    ) throws {
        let candidate = DirectScheduleCandidate(interval: try PlanningTimeInterval(
            start: schedule.plannedStart,
            end: schedule.plannedEnd
        ))
        if let conflict = try DirectScheduleConflictValidator.evaluate(
            candidate: candidate,
            snapshot: conflictSnapshot,
            calendar: calendar
        ) {
            throw DirectAddMutationError.scheduleConflict(conflict)
        }
        if let conflict = try directLocalConflict(
            candidate: candidate,
            calendar: calendar
        ) {
            throw DirectAddMutationError.scheduleConflict(conflict)
        }
    }

    func directScheduleReview(
        _ schedule: DirectScheduleWriteValues,
        conflictContext: DirectScheduleConflictContext,
        calendar: Calendar,
        excludingBlockID: UUID? = nil,
        overlapRule: ScheduleBlockOverlapRule = .ask
    ) throws -> DirectScheduleConflictReview? {
        let candidate = try directScheduleCandidate(schedule)
        let presented = try DirectScheduleConflictValidator.preflight(
            candidate: candidate,
            snapshot: conflictSnapshot(conflictContext.snapshot, excluding: excludingBlockID),
            revisionScope: conflictContext.revisionScope,
            basedOnRevision: conflictContext.persistenceRevision,
            overlapRule: overlapRule,
            calendar: calendar
        )
        try rejectBlockedPreflight(presented)

        let persistedSnapshot = try directSchedulePersistenceSnapshot(
            scope: conflictContext.revisionScope
        )
        let persisted = try DirectScheduleConflictValidator.preflight(
            candidate: candidate,
            snapshot: conflictSnapshot(persistedSnapshot, excluding: excludingBlockID),
            revisionScope: conflictContext.revisionScope,
            basedOnRevision: conflictContext.persistenceRevision,
            overlapRule: overlapRule,
            calendar: calendar
        )
        try rejectBlockedPreflight(persisted)
        guard persistedSnapshot.revision == conflictContext.persistenceRevision else {
            throw DirectAddMutationError.staleRealityReview
        }

        switch (presented, persisted) {
        case (.clear, .clear):
            return nil
        case (.review(let shown), .review(let local)) where shown.hasSameTargets(as: local):
            return local
        default:
            throw DirectAddMutationError.staleRealityReview
        }
    }

    func validateRealityConfirmation(
        _ schedule: DirectScheduleWriteValues,
        review: DirectScheduleConflictReview,
        conflictContext: DirectScheduleConflictContext,
        calendar: Calendar,
        excludingBlockID: UUID? = nil,
        overlapRule: ScheduleBlockOverlapRule = .ask
    ) throws {
        let candidate = try directScheduleCandidate(schedule)
        guard candidate.interval == review.candidateInterval,
              conflictContext.revisionScope == review.revisionScope else {
            throw DirectAddMutationError.invalidRealityReview
        }

        let presented = try DirectScheduleConflictValidator.preflight(
            candidate: candidate,
            snapshot: conflictSnapshot(conflictContext.snapshot, excluding: excludingBlockID),
            revisionScope: review.revisionScope,
            basedOnRevision: conflictContext.persistenceRevision,
            overlapRule: overlapRule,
            calendar: calendar
        )
        try rejectBlockedPreflight(presented)

        let persistedSnapshot = try directSchedulePersistenceSnapshot(scope: review.revisionScope)
        let persisted = try DirectScheduleConflictValidator.preflight(
            candidate: candidate,
            snapshot: conflictSnapshot(persistedSnapshot, excluding: excludingBlockID),
            revisionScope: review.revisionScope,
            basedOnRevision: persistedSnapshot.revision,
            overlapRule: overlapRule,
            calendar: calendar
        )
        try rejectBlockedPreflight(persisted)
        guard persistedSnapshot.revision == conflictContext.persistenceRevision,
              persistedSnapshot.revision == review.basedOnRevision else {
            throw DirectAddMutationError.staleRealityReview
        }

        guard case .review(let shown) = presented,
              case .review(let local) = persisted,
              shown.hasSameTargets(as: review),
              local.hasSameTargets(as: review) else {
            throw DirectAddMutationError.invalidRealityReview
        }
    }

    /// A block that is moving must not conflict with its own new time.
    private func conflictSnapshot(
        _ snapshot: PlanningSnapshot,
        excluding blockID: UUID?
    ) -> PlanningSnapshot {
        blockID.map(snapshot.excludingScheduledBlock) ?? snapshot
    }

    func directSchedulePersistenceSnapshot(
        scope: PlanningRevisionScope
    ) throws -> PlanningSnapshot {
        let source = try phase6PlanningSnapshotSource(request: scope.readRequest)
        return try PlanningSnapshotService.assemble(scope: scope, source: source)
    }

    private func directScheduleCandidate(
        _ schedule: DirectScheduleWriteValues
    ) throws -> DirectScheduleCandidate {
        DirectScheduleCandidate(interval: try PlanningTimeInterval(
            start: schedule.plannedStart,
            end: schedule.plannedEnd
        ))
    }

    private func rejectBlockedPreflight(
        _ preflight: DirectScheduleConflictPreflight
    ) throws {
        guard case .blocked(let conflict) = preflight else { return }
        throw DirectAddMutationError.scheduleConflict(conflict)
    }

    private func directLocalConflict(
        candidate: DirectScheduleCandidate,
        calendar: Calendar
    ) throws -> DirectScheduleConflict? {
        let blocks = try modelContext.fetch(FetchDescriptor<ScheduledBlock>()).filter {
            $0.planState == .planned && $0.blocksPlanning
        }
        if blocks.contains(where: {
            $0.plannedStart < candidate.interval.end
                && $0.plannedEnd > candidate.interval.start
        }) {
            return .exactReality
        }

        let horizon = try PlanningTimeInterval(
            start: calendar.startOfDay(for: candidate.interval.start),
            end: calendar.date(
                byAdding: .day,
                value: 1,
                to: calendar.startOfDay(for: candidate.interval.end)
            ) ?? candidate.interval.end
        )
        let patterns = try modelContext.fetch(FetchDescriptor<RecurringTimePattern>())
            .map { try $0.value() }
        let projected = try RecurringTimePatternProjector().project(
            patterns,
            within: horizon,
            calendar: calendar
        )
        for value in projected where PlacementIntervalGeometry.overlaps(
            value.interval,
            candidate.interval
        ) {
            if value.constraintKind != .flexibleProtected {
                return .exactReality
            }
            guard let required = value.requiredProtectedMinutes else { continue }
            let occupied = try PlanningIntervalNormalizer.normalize(
                blocks.compactMap {
                    try? PlanningTimeInterval(start: $0.plannedStart, end: $0.plannedEnd)
                } + [candidate.interval],
                clippedTo: value.interval
            )
            let remaining = value.interval.durationMinutes
                - (try PlacementIntervalGeometry.minutes(occupied))
            if remaining < required { return .flexibleProtectedTime }
        }
        return nil
    }

    private func directTiming(
        _ schedule: DirectScheduleWriteValues,
        deadline: Date? = nil
    ) throws -> ScheduleValueValidator.TimingValues {
        try ScheduleValueValidator.normalizeTiming(
            plannedStart: schedule.plannedStart,
            plannedEnd: schedule.plannedEnd,
            estimatedMinutes: timingDuration(schedule),
            timeSemantics: .absolute,
            timeZoneIdentifier: schedule.timeZoneIdentifier,
            allDayStartDateKey: nil,
            allDayEndDateKey: nil,
            deadline: deadline,
            earliestStart: nil,
            latestEnd: nil
        )
    }

    private func timingDuration(_ schedule: DirectScheduleWriteValues) -> Int {
        Int(schedule.plannedEnd.timeIntervalSince(schedule.plannedStart) / 60)
    }

    private func directBlock(
        title: String,
        timing: ScheduleValueValidator.TimingValues,
        kind: ScheduledBlockKind,
        lifeArea: LifeArea,
        activityCategory: ActivityCategory?,
        at date: Date
    ) -> ScheduledBlock {
        ScheduledBlock(
            title: title,
            kind: kind,
            planState: .planned,
            constraint: .hard,
            timeSemantics: timing.timeSemantics,
            availability: .busy,
            approvalSource: .directUser,
            plannedStart: timing.plannedStart,
            plannedEnd: timing.plannedEnd,
            estimatedMinutes: timing.estimatedMinutes,
            timeZoneIdentifier: timing.timeZoneIdentifier,
            isAllDay: false,
            allDayStartDateKey: nil,
            allDayEndDateKey: nil,
            deadline: timing.deadline,
            earliestStart: nil,
            latestEnd: nil,
            isUserLocked: true,
            blocksPlanning: true,
            approvedAt: date,
            lifeArea: lifeArea,
            activityCategory: activityCategory,
            createdAt: date,
            updatedAt: date
        )
    }

    /// One planningSource event for what the save changes in planning's sources, one manualSchedule
    /// event that creates `blocks`, and one gated save; any failure rolls all of it back. A copy writes
    /// all its blocks through it at once (`copyScheduleEntries`).
    func directAddSaveOrRollback(
        trustBaseline: PlanningTrustSourceBaseline,
        blocks: [ScheduledBlock],
        pushedOut: [ScheduledBlock] = [],
        occurredAt date: Date
    ) throws {
        do {
            let after = try planningTrustSourceBaseline()
            let sourceMutations = PlanningTrustBuilder.sourceMutations(
                before: trustBaseline,
                after: after
            )
            if !sourceMutations.isEmpty {
                try insertTrustEvent(draft: PlanningTrustEventDraft(
                    payload: .planningSource(PlanningTrustPlanningSourcePayload(
                        mutations: sourceMutations
                    )),
                    consentBoundary: .manualPlanningSourceEdit,
                    occurredAt: date,
                    correlationKind: .planningSource,
                    correlationID: sourceMutations.count == 1
                        ? sourceMutations[0].source.id.uuidString
                        : PlanningTrustCodec.semanticFingerprint(
                            sourceMutations.map(String.init(reflecting:))
                        )
                ))
            }
            let schedulePayload = PlanningTrustManualSchedulePayload(mutations: blocks.map { block in
                PlanningTrustBuilder.manualScheduleMutation(
                    operation: .create,
                    block: block,
                    beforeInterval: nil,
                    afterInterval: PlanningTrustInterval(
                        start: block.plannedStart,
                        end: block.plannedEnd
                    ),
                    beforeLocked: nil,
                    afterLocked: block.isUserLocked,
                    semanticFieldCodes: ["create"]
                )
            } + pushedOut.map { block in
                usualWeekMutation(.cancel, block, before: PlanningTrustInterval(
                    start: block.plannedStart, end: block.plannedEnd
                ), after: nil)
            })
            try insertTrustEvent(draft: PlanningTrustEventDraft(
                payload: .manualSchedule(schedulePayload),
                consentBoundary: .manualScheduleEdit,
                occurredAt: date,
                correlationKind: .scheduledBlock,
                correlationID: blocks.count == 1
                    ? blocks[0].id.uuidString
                    : PlanningTrustCodec.semanticFingerprint(
                        schedulePayload.mutations.map(String.init(reflecting:))
                    )
            ))
            try beforeSave?()
            try operationalGate.withWriteAccess {
                try modelContext.save()
            }
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw DirectAddMutationError.persistenceFailure
        }
    }
}

extension ScheduleStoreActor {
    /// A time typed in a block's detail follows the Direct Add conflict rules:
    /// fixed reality and protected time block it, life frames and other plans
    /// need a review, and the block itself never counts as its own conflict.
    /// Under `.allow`, a move on the calendar, only 보호 일정 is left to ask or refuse.
    func submitBlockTimeChange(
        id: UUID,
        expectedUpdatedAt: Date,
        schedule: DirectScheduleWriteValues,
        overlapRule: ScheduleBlockOverlapRule = .ask,
        conflictContext: DirectScheduleConflictContext,
        calendar: Calendar,
        at date: Date
    ) throws -> ScheduleBlockTimeChangeResult {
        let mode = try validatedBlockTimeChange(
            id: id,
            expectedUpdatedAt: expectedUpdatedAt,
            schedule: schedule,
            now: date
        )
        if let review = try directScheduleReview(
            schedule,
            conflictContext: conflictContext,
            calendar: calendar,
            excludingBlockID: id,
            overlapRule: overlapRule
        ) {
            return .review(review)
        }
        return .saved(try changeBlockTimeAfterValidation(
            id: id,
            expectedUpdatedAt: expectedUpdatedAt,
            schedule: schedule,
            mode: mode,
            at: date
        ))
    }

    func confirmBlockTimeChange(
        id: UUID,
        expectedUpdatedAt: Date,
        schedule: DirectScheduleWriteValues,
        overlapRule: ScheduleBlockOverlapRule = .ask,
        review: DirectScheduleConflictReview,
        conflictContext: DirectScheduleConflictContext,
        calendar: Calendar,
        at date: Date
    ) throws -> ScheduleBlockSnapshot {
        let mode = try validatedBlockTimeChange(
            id: id,
            expectedUpdatedAt: expectedUpdatedAt,
            schedule: schedule,
            now: date
        )
        try validateRealityConfirmation(
            schedule,
            review: review,
            conflictContext: conflictContext,
            calendar: calendar,
            excludingBlockID: id,
            overlapRule: overlapRule
        )
        return try changeBlockTimeAfterValidation(
            id: id,
            expectedUpdatedAt: expectedUpdatedAt,
            schedule: schedule,
            mode: mode,
            at: date
        )
    }
}
