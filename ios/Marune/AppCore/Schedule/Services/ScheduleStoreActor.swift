import Foundation
import OSLog
import SwiftData

actor ScheduleStoreActor {
    typealias BeforeSaveHook = @Sendable () throws -> Void
    typealias CurrentTimeProvider = @Sendable () -> Date

    struct KindDefaults {
        let constraint: ScheduleConstraint
        let availability: ScheduleAvailability
        let isUserLocked: Bool
    }

    struct ValidatedBlockValues {
        let title: String
        let notes: String?
        let location: String?
        let timing: ScheduleValueValidator.TimingValues
        let availability: ScheduleAvailability
        let constraint: ScheduleConstraint
        let isUserLocked: Bool
        let blocksPlanning: Bool
        let lifeArea: LifeArea?
        let activityCategory: ActivityCategory?
    }

    private struct ValidatedDerivedValues {
        let timing: ScheduleValueValidator.TimingValues
        let availability: ScheduleAvailability
        let constraint: ScheduleConstraint
        let isUserLocked: Bool
        let blocksPlanning: Bool
    }

    let modelContainer: ModelContainer
    let operationalGate: OperationalRealityGate
    // Internal only so actor-isolated read extensions can build immutable DTOs.
    // Managed models never cross the actor boundary.
    lazy var modelContext: ModelContext = {
        let context = ModelContext(modelContainer)
        context.autosaveEnabled = false
        return context
    }()
    // Shared with the planning-apply extension so its one transaction can use
    // the same deterministic persistence-failure seam as existing commands.
    let beforeSave: BeforeSaveHook?
    let currentTimeProvider: CurrentTimeProvider
    // Actor-local acceleration only. It is rebuilt from persisted rows on
    // first use/restart and invalidated with every ModelContext rollback.
    var planningTrustLedgerPositionCache: (epoch: UUID, ordinal: Int64)? = nil

    init(
        modelContainer: ModelContainer,
        operationalGate: OperationalRealityGate = OperationalRealityGate(),
        beforeSave: BeforeSaveHook? = nil,
        currentTimeProvider: @escaping CurrentTimeProvider = Date.init
    ) {
        self.modelContainer = modelContainer
        self.operationalGate = operationalGate
        self.beforeSave = beforeSave
        self.currentTimeProvider = currentTimeProvider
    }

    @discardableResult
    func createMaruneFixedBlock(
        _ draft: ScheduleBlockDraft,
        at date: Date = Date()
    ) throws -> ScheduleBlockSnapshot {
        try createInternalBlock(
            kind: .maruneFixed,
            draft: draft,
            defaults: KindDefaults(
                constraint: .hard,
                availability: .busy,
                isUserLocked: true
            ),
            at: date
        )
    }

    @discardableResult
    func createFlexibleWorkBlock(
        _ draft: ScheduleBlockDraft,
        at date: Date = Date()
    ) throws -> ScheduleBlockSnapshot {
        try createInternalBlock(
            kind: .flexibleWork,
            draft: draft,
            defaults: KindDefaults(
                constraint: .flexible,
                availability: .busy,
                isUserLocked: false
            ),
            at: date
        )
    }

    @discardableResult
    func createLifeBlock(
        kind: ScheduledBlockKind,
        draft: ScheduleBlockDraft,
        at date: Date = Date()
    ) throws -> ScheduleBlockSnapshot {
        if kind == .appleFixed {
            throw ScheduleServiceError.appleFixedRequiresImportService
        }
        let supported: Set<ScheduledBlockKind> = [
            .sleep,
            .meal,
            .transit,
            .lifeMaintenance,
            .recovery,
            .intentionalBuffer,
        ]
        guard supported.contains(kind) else {
            throw ScheduleServiceError.unsupportedInternalBlockKind(kind)
        }
        return try createInternalBlock(
            kind: kind,
            draft: draft,
            defaults: KindDefaults(
                constraint: .protected,
                availability: .busy,
                isUserLocked: false
            ),
            at: date
        )
    }

    @discardableResult
    func createRoutineOccurrenceBlock(
        _ draft: RoutineOccurrenceBlockDraft,
        at date: Date = Date()
    ) throws -> ScheduleBlockSnapshot {
        guard draft.timeSemantics != .allDay else {
            throw ScheduleServiceError.durationBoundBlockCannotBeAllDay
        }
        let routine = try fetchRoutine(id: draft.routineID)
        guard routine.archivedAt == nil else {
            throw ScheduleServiceError.cannotCreateOccurrenceFromArchivedRoutine
        }
        try validateClassification(
            lifeArea: routine.lifeArea,
            activityCategory: routine.activityCategory,
            requiresActiveParents: true
        )

        let plannedMinutes: Int?
        switch draft.durationVariant {
        case .normal:
            plannedMinutes = routine.normalMinutes
        case .reduced:
            plannedMinutes = routine.reducedMinutes
        case .minimum:
            plannedMinutes = routine.minimumMinutes
        }
        guard let plannedMinutes else {
            throw ScheduleServiceError.routineDurationMissing(routine.id)
        }
        try ScheduleValueValidator.validateExactDuration(
            start: draft.plannedStart,
            end: draft.plannedEnd,
            expectedMinutes: plannedMinutes,
            mismatch: .routineOccurrenceDurationMismatch(expectedMinutes: plannedMinutes)
        )
        let values = try validatedDerivedValues(
            kind: .routineOccurrence,
            plannedStart: draft.plannedStart,
            plannedEnd: draft.plannedEnd,
            estimatedMinutes: plannedMinutes,
            timeSemantics: draft.timeSemantics,
            availability: draft.availability,
            constraint: draft.constraint,
            timeZoneIdentifier: draft.timeZoneIdentifier,
            allDayStartDateKey: draft.allDayStartDateKey,
            allDayEndDateKey: draft.allDayEndDateKey,
            deadline: draft.deadline,
            earliestStart: draft.earliestStart,
            latestEnd: draft.latestEnd,
            isUserLocked: draft.isUserLocked,
            blocksPlanningOverride: draft.blocksPlanningOverride
        )
        let title = try ScheduleValueValidator.normalizeTitle(routine.title)
        let block = makeBlock(
            id: UUID(),
            title: title,
            notes: nil,
            location: nil,
            kind: .routineOccurrence,
            timing: values.timing,
            availability: values.availability,
            constraint: values.constraint,
            isUserLocked: values.isUserLocked,
            blocksPlanning: values.blocksPlanning,
            lifeArea: routine.lifeArea,
            activityCategory: routine.activityCategory,
            at: date
        )
        let occurrence = RoutineOccurrence(
            routineIDSnapshot: routine.id,
            titleSnapshot: title,
            durationVariant: draft.durationVariant,
            plannedMinutesSnapshot: plannedMinutes,
            generationKey: ScheduleValueValidator.normalizeOptionalText(draft.generationKey),
            routine: routine,
            scheduledBlock: block,
            createdAt: date
        )
        modelContext.insert(block)
        modelContext.insert(occurrence)
        let mutation = PlanningTrustBuilder.manualScheduleMutation(
            operation: .create,
            block: block,
            beforeInterval: nil,
            afterInterval: PlanningTrustInterval(start: block.plannedStart, end: block.plannedEnd),
            beforeLocked: nil,
            afterLocked: block.isUserLocked,
            semanticFieldCodes: ["create"]
        )
        try saveOrRollback(trustDraft: manualScheduleTrustDraft([mutation], at: date))
        return try snapshot(for: block)
    }

    @discardableResult
    func createProjectWorkBlock(
        _ draft: ProjectWorkBlockDraft,
        at date: Date = Date()
    ) throws -> ScheduleBlockSnapshot {
        guard draft.allocatedMinutes > 0 else {
            throw ScheduleServiceError.allocatedMinutesMustBePositive
        }
        let step = try fetchProjectStep(id: draft.projectStepID)
        guard let project = step.project else {
            throw ScheduleServiceError.cannotCreateWorkBlockForUnavailableStep
        }
        guard project.archivedAt == nil else {
            throw ScheduleServiceError.cannotCreateWorkBlockFromArchivedProject
        }
        guard project.classification.isOpen else {
            throw ScheduleServiceError.cannotCreateWorkBlockForInactiveProject(project.status)
        }
        guard draft.timeSemantics != .allDay else {
            throw ScheduleServiceError.durationBoundBlockCannotBeAllDay
        }
        guard step.status.isRemaining else {
            throw ScheduleServiceError.cannotCreateWorkBlockForUnavailableStep
        }
        try validateClassification(
            lifeArea: project.lifeArea,
            activityCategory: nil,
            requiresActiveParents: true
        )
        try ScheduleValueValidator.validateExactDuration(
            start: draft.plannedStart,
            end: draft.plannedEnd,
            expectedMinutes: draft.allocatedMinutes,
            mismatch: .projectWorkBlockDurationMismatch(
                expectedMinutes: draft.allocatedMinutes
            )
        )
        let authoritativeDeadline = try projectWorkDeadline(
            for: step,
            proposedEnd: draft.plannedEnd
        )
        let values = try validatedDerivedValues(
            kind: .projectStepWork,
            plannedStart: draft.plannedStart,
            plannedEnd: draft.plannedEnd,
            estimatedMinutes: draft.allocatedMinutes,
            timeSemantics: draft.timeSemantics,
            availability: draft.availability,
            constraint: draft.constraint,
            timeZoneIdentifier: draft.timeZoneIdentifier,
            allDayStartDateKey: draft.allDayStartDateKey,
            allDayEndDateKey: draft.allDayEndDateKey,
            deadline: authoritativeDeadline,
            earliestStart: draft.earliestStart,
            latestEnd: draft.latestEnd,
            isUserLocked: draft.isUserLocked,
            blocksPlanningOverride: draft.blocksPlanningOverride
        )
        let title = try ScheduleValueValidator.normalizeTitle(step.title)
        let block = makeBlock(
            id: UUID(),
            title: title,
            notes: nil,
            location: nil,
            kind: .projectStepWork,
            timing: values.timing,
            availability: values.availability,
            constraint: values.constraint,
            isUserLocked: values.isUserLocked,
            blocksPlanning: values.blocksPlanning,
            lifeArea: project.lifeArea,
            activityCategory: step.effectiveActivityCategory,
            at: date
        )
        let workBlock = ProjectWorkBlock(
            projectIDSnapshot: project.id,
            projectStepIDSnapshot: step.id,
            projectTitleSnapshot: project.title,
            stepTitleSnapshot: title,
            estimatedMinutesSnapshot: draft.allocatedMinutes,
            projectStep: step,
            scheduledBlock: block,
            createdAt: date
        )
        modelContext.insert(block)
        modelContext.insert(workBlock)
        let mutation = PlanningTrustBuilder.manualScheduleMutation(
            operation: .create,
            block: block,
            beforeInterval: nil,
            afterInterval: PlanningTrustInterval(start: block.plannedStart, end: block.plannedEnd),
            beforeLocked: nil,
            afterLocked: block.isUserLocked,
            semanticFieldCodes: ["create"]
        )
        try saveOrRollback(trustDraft: manualScheduleTrustDraft([mutation], at: date))
        return try snapshot(for: block)
    }

    func fetchBlock(id: UUID) throws -> ScheduleBlockSnapshot {
        try snapshot(for: fetchBlockModel(id: id))
    }

    func fetchBlocks(query: ScheduleQuery) throws -> [ScheduleBlockSnapshot] {
        guard query.start < query.end else {
            throw ScheduleServiceError.invalidQueryRange
        }
        let start = query.start
        let end = query.end
        let descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate<ScheduledBlock> {
                $0.plannedStart < end && $0.plannedEnd > start
            }
        )
        let blocks = try modelContext.fetch(descriptor).filter { block in
            query.planStates.contains(block.planState)
                && (query.kinds?.contains(block.kind) ?? true)
                && (query.lifeAreaID.map { block.semanticLifeArea?.id == $0 } ?? true)
                && (query.blocksPlanning.map { block.blocksPlanning == $0 } ?? true)
        }
        return try stableSort(blocks).map(snapshot)
    }

    func fetchFutureBlocks(
        forRoutineID routineID: UUID,
        after date: Date
    ) throws -> [FutureBlockImpactSnapshot] {
        try futureBlocks(after: date) { block in
            block.routineOccurrence?.routineIDSnapshot == routineID
        }.map { try impactSnapshot(for: $0, originID: routineID) }
    }

    func fetchFutureBlocks(
        forProjectID projectID: UUID,
        after date: Date
    ) throws -> [FutureBlockImpactSnapshot] {
        try futureBlocks(after: date) { block in
            block.semanticProjectID == projectID
        }.map { try impactSnapshot(for: $0, originID: projectID) }
    }

    func fetchFutureBlocks(
        forProjectStepID projectStepID: UUID,
        after date: Date
    ) throws -> [FutureBlockImpactSnapshot] {
        try futureBlocks(after: date) { block in
            block.semanticWorkItemID == projectStepID
        }.map { try impactSnapshot(for: $0, originID: projectStepID) }
    }

    @discardableResult
    func updateInternalBlock(
        id: UUID,
        expectedUpdatedAt: Date,
        draft: ScheduleBlockDraft,
        at date: Date = Date()
    ) throws -> ScheduleBlockSnapshot {
        let block = try fetchBlockModel(id: id)
        _ = try snapshot(for: block)
        try requireVersion(block, expected: expectedUpdatedAt)
        try requireModifiable(block)
        guard block.kind != .routineOccurrence, block.kind != .projectStepWork else {
            throw ScheduleServiceError.unsupportedInternalBlockKind(block.kind)
        }
        let trustBefore = PlanningTrustScheduleState(block)
        let defaults = KindDefaults(
            constraint: block.constraint,
            availability: block.availability,
            isUserLocked: block.isUserLocked
        )
        let values = try validatedGeneralValues(
            draft,
            kind: block.kind,
            defaults: defaults
        )
        apply(values, to: block, at: date)
        let trustAfter = PlanningTrustScheduleState(block)
        let fields = trustAfter.changedFieldCodes(from: trustBefore)
        let mutation = fields.isEmpty ? nil : PlanningTrustBuilder.manualScheduleMutation(
            operation: fields == ["isUserLocked"] ? .lockChange : (fields.contains("interval") ? .move : .update),
            block: block,
            beforeInterval: fields.contains("interval") ? trustBefore.interval : nil,
            afterInterval: fields.contains("interval") ? trustAfter.interval : nil,
            beforeLocked: fields.contains("isUserLocked") ? trustBefore.isUserLocked : nil,
            afterLocked: fields.contains("isUserLocked") ? trustAfter.isUserLocked : nil,
            semanticFieldCodes: fields
        )
        try saveOrRollback(trustDraft: mutation.flatMap { manualScheduleTrustDraft([$0], at: date) })
        return try snapshot(for: block)
    }

    @discardableResult
    func updateDerivedBlock(
        id: UUID,
        expectedUpdatedAt: Date,
        draft: DerivedScheduleBlockEditDraft,
        at date: Date = Date()
    ) throws -> ScheduleBlockSnapshot {
        let block = try fetchBlockModel(id: id)
        _ = try snapshot(for: block)
        try requireVersion(block, expected: expectedUpdatedAt)
        try requireModifiable(block)
        let trustBefore = PlanningTrustScheduleState(block)
        let expectedMinutes = try derivedDuration(for: block)
        try ScheduleValueValidator.validateExactDuration(
            start: draft.plannedStart,
            end: draft.plannedEnd,
            expectedMinutes: expectedMinutes,
            mismatch: durationMismatch(for: block.kind, minutes: expectedMinutes)
        )
        let authoritativeDeadline: Date?
        if block.kind == .projectStepWork {
            authoritativeDeadline = try projectWorkDeadline(
                for: block,
                proposedEnd: draft.plannedEnd
            )
        } else {
            authoritativeDeadline = draft.deadline
        }
        let values = try validatedDerivedValues(
            kind: block.kind,
            plannedStart: draft.plannedStart,
            plannedEnd: draft.plannedEnd,
            estimatedMinutes: expectedMinutes,
            timeSemantics: draft.timeSemantics,
            availability: draft.availability,
            constraint: draft.constraint,
            timeZoneIdentifier: draft.timeZoneIdentifier,
            allDayStartDateKey: draft.allDayStartDateKey,
            allDayEndDateKey: draft.allDayEndDateKey,
            deadline: authoritativeDeadline,
            earliestStart: draft.earliestStart,
            latestEnd: draft.latestEnd,
            isUserLocked: draft.isUserLocked,
            blocksPlanningOverride: draft.blocksPlanningOverride
        )
        apply(values, to: block, at: date)
        let trustAfter = PlanningTrustScheduleState(block)
        let fields = trustAfter.changedFieldCodes(from: trustBefore)
        let mutation = fields.isEmpty ? nil : PlanningTrustBuilder.manualScheduleMutation(
            operation: fields == ["isUserLocked"] ? .lockChange : (fields.contains("interval") ? .move : .update),
            block: block,
            beforeInterval: fields.contains("interval") ? trustBefore.interval : nil,
            afterInterval: fields.contains("interval") ? trustAfter.interval : nil,
            beforeLocked: fields.contains("isUserLocked") ? trustBefore.isUserLocked : nil,
            afterLocked: fields.contains("isUserLocked") ? trustAfter.isUserLocked : nil,
            semanticFieldCodes: fields
        )
        try saveOrRollback(trustDraft: mutation.flatMap { manualScheduleTrustDraft([$0], at: date) })
        return try snapshot(for: block)
    }

    @discardableResult
    func cancelBlock(
        id: UUID,
        expectedUpdatedAt: Date,
        at date: Date = Date()
    ) throws -> ScheduleBlockSnapshot {
        let block = try fetchBlockModel(id: id)
        _ = try snapshot(for: block)
        if block.planState == .cancelled {
            return try snapshot(for: block)
        }
        try requireVersion(block, expected: expectedUpdatedAt)
        if block.planState == .superseded {
            throw ScheduleServiceError.blockAlreadySuperseded
        }
        try requireInternalOwnership(block)
        try requireNoActiveExecution(for: block)
        let trustBefore = PlanningTrustScheduleState(block)
        block.planState = .cancelled
        block.cancelledAt = date
        block.updatedAt = date
        let mutation = PlanningTrustBuilder.manualScheduleMutation(
            operation: .cancel,
            block: block,
            beforeInterval: trustBefore.interval,
            afterInterval: nil,
            beforeLocked: trustBefore.isUserLocked,
            afterLocked: nil,
            semanticFieldCodes: ["planState"]
        )
        // Plans this block pushed out come back in the same save (USUAL_WEEK_PLAN §1.5).
        let restored = (try? restorePlansPushedOut(by: block, at: date)) ?? []
        try saveOrRollback(trustDraft: manualScheduleTrustDraft([mutation] + restored, at: date))
        return try snapshot(for: block)
    }

    @discardableResult
    func supersedeInternalBlock(
        id: UUID,
        expectedUpdatedAt: Date,
        replacement: ScheduleBlockDraft,
        at date: Date = Date()
    ) throws -> ScheduleBlockSnapshot {
        let original = try fetchBlockModel(id: id)
        _ = try snapshot(for: original)
        try requireVersion(original, expected: expectedUpdatedAt)
        try requireModifiable(original)
        guard original.kind != .routineOccurrence,
              original.kind != .projectStepWork else {
            throw ScheduleServiceError.unsupportedInternalBlockKind(original.kind)
        }
        let trustBefore = PlanningTrustScheduleState(original)
        let defaults = KindDefaults(
            constraint: original.constraint,
            availability: original.availability,
            isUserLocked: original.isUserLocked
        )
        let values = try validatedGeneralValues(
            replacement,
            kind: original.kind,
            defaults: defaults
        )
        let newBlock = makeBlock(
            id: UUID(),
            title: values.title,
            notes: values.notes,
            location: values.location,
            kind: original.kind,
            timing: values.timing,
            availability: values.availability,
            constraint: values.constraint,
            isUserLocked: values.isUserLocked,
            blocksPlanning: values.blocksPlanning,
            lifeArea: values.lifeArea,
            activityCategory: values.activityCategory,
            at: date
        )
        modelContext.insert(newBlock)
        markSuperseded(original, by: newBlock.id, at: date)
        let mutation = PlanningTrustBuilder.manualScheduleMutation(
            operation: .supersede,
            block: original,
            beforeInterval: trustBefore.interval,
            afterInterval: PlanningTrustInterval(start: newBlock.plannedStart, end: newBlock.plannedEnd),
            beforeLocked: trustBefore.isUserLocked,
            afterLocked: newBlock.isUserLocked,
            successorBlockID: newBlock.id,
            semanticFieldCodes: ["planState", "successor"]
        )
        try saveOrRollback(trustDraft: manualScheduleTrustDraft([mutation], at: date))
        return try snapshot(for: newBlock)
    }

    @discardableResult
    func supersedeDerivedBlock(
        id: UUID,
        expectedUpdatedAt: Date,
        replacement: DerivedScheduleBlockEditDraft,
        allowsNewDuration: Bool = false,
        at date: Date = Date()
    ) throws -> ScheduleBlockSnapshot {
        let original = try fetchBlockModel(id: id)
        _ = try snapshot(for: original)
        try requireVersion(original, expected: expectedUpdatedAt)
        try requireModifiable(original)
        let trustBefore = PlanningTrustScheduleState(original)
        let expectedMinutes: Int
        if allowsNewDuration {
            // A user's change owns its length, a Marune plan's and a Routine
            // occurrence's too (step 2 S3, rule 8). The routine keeps its 한 회 시간.
            expectedMinutes = Int(
                replacement.plannedEnd.timeIntervalSince(replacement.plannedStart) / 60
            )
        } else {
            expectedMinutes = try derivedDuration(for: original)
        }
        try ScheduleValueValidator.validateExactDuration(
            start: replacement.plannedStart,
            end: replacement.plannedEnd,
            expectedMinutes: expectedMinutes,
            mismatch: durationMismatch(for: original.kind, minutes: expectedMinutes)
        )
        let authoritativeDeadline: Date?
        if original.kind == .projectStepWork {
            authoritativeDeadline = try projectWorkDeadline(
                for: original,
                proposedEnd: replacement.plannedEnd
            )
        } else {
            authoritativeDeadline = replacement.deadline
        }
        let values = try validatedDerivedValues(
            kind: original.kind,
            plannedStart: replacement.plannedStart,
            plannedEnd: replacement.plannedEnd,
            estimatedMinutes: expectedMinutes,
            timeSemantics: replacement.timeSemantics,
            availability: replacement.availability,
            constraint: replacement.constraint,
            timeZoneIdentifier: replacement.timeZoneIdentifier,
            allDayStartDateKey: replacement.allDayStartDateKey,
            allDayEndDateKey: replacement.allDayEndDateKey,
            deadline: authoritativeDeadline,
            earliestStart: replacement.earliestStart,
            latestEnd: replacement.latestEnd,
            isUserLocked: replacement.isUserLocked,
            blocksPlanningOverride: replacement.blocksPlanningOverride
        )
        let newBlock = makeBlock(
            id: UUID(),
            title: original.title,
            notes: original.notes,
            location: original.location,
            kind: original.kind,
            approvalSource: original.approvalSource,
            timing: values.timing,
            availability: values.availability,
            constraint: values.constraint,
            isUserLocked: values.isUserLocked,
            blocksPlanning: values.blocksPlanning,
            lifeArea: original.semanticLifeArea,
            activityCategory: original.activityCategory,
            at: date
        )
        modelContext.insert(newBlock)
        switch original.kind {
        case .routineOccurrence:
            guard let detail = original.routineOccurrence else {
                try throwCorruption(.scheduleKindDetailMismatch(original.id), for: original.id)
            }
            let copy = RoutineOccurrence(
                routineIDSnapshot: detail.routineIDSnapshot,
                titleSnapshot: detail.titleSnapshot,
                durationVariant: detail.durationVariant,
                plannedMinutesSnapshot: allowsNewDuration
                    ? expectedMinutes
                    : detail.plannedMinutesSnapshot,
                generationKey: detail.generationKey,
                routine: detail.routine,
                scheduledBlock: newBlock,
                createdAt: date
            )
            modelContext.insert(copy)
        case .projectStepWork:
            guard let detail = original.projectWorkBlock else {
                try throwCorruption(.scheduleKindDetailMismatch(original.id), for: original.id)
            }
            // A project slot's block names its project and no task (USUAL_WEEK_PLAN §1.4) and stays
            // so. A block whose task was deleted keeps the task's ID and is refused, as before.
            let workItem = detail.workItem
            guard workItem != nil || detail.workItemIDSnapshot == nil else {
                try throwCorruption(.projectWorkItemIsCorrupted(detail.workItemIDSnapshot ?? original.id), for: original.id)
            }
            let copy = ProjectWorkBlock(
                projectIDSnapshot: workItem == nil ? detail.projectIDSnapshot : workItem?.project?.id,
                workItemIDSnapshot: workItem?.id,
                projectTitleSnapshot: workItem == nil ? detail.projectTitleSnapshot : workItem?.project?.title,
                workItemTitleSnapshot: workItem?.title ?? "",
                estimatedMinutesSnapshot: allowsNewDuration
                    ? expectedMinutes
                    : detail.estimatedMinutesSnapshot,
                generationKey: detail.generationKey,
                workItem: workItem,
                scheduledBlock: newBlock,
                createdAt: date
            )
            modelContext.insert(copy)
        default:
            throw ScheduleServiceError.unsupportedInternalBlockKind(original.kind)
        }
        markSuperseded(original, by: newBlock.id, at: date)
        let mutation = PlanningTrustBuilder.manualScheduleMutation(
            operation: .supersede,
            block: original,
            beforeInterval: trustBefore.interval,
            afterInterval: PlanningTrustInterval(start: newBlock.plannedStart, end: newBlock.plannedEnd),
            beforeLocked: trustBefore.isUserLocked,
            afterLocked: newBlock.isUserLocked,
            successorBlockID: newBlock.id,
            semanticFieldCodes: ["planState", "successor"]
        )
        try saveOrRollback(trustDraft: manualScheduleTrustDraft([mutation], at: date))
        return try snapshot(for: newBlock)
    }

    /// Checks a time the user typed in a block's detail against the stored
    /// block, before any conflict review or write.
    func validatedBlockTimeChange(
        id: UUID,
        expectedUpdatedAt: Date,
        schedule: DirectScheduleWriteValues,
        now: Date
    ) throws -> ScheduleBlockTimeChangeMode {
        let block = try fetchBlockModel(id: id)
        let current = try snapshot(for: block)
        try requireVersion(block, expected: expectedUpdatedAt)
        guard let mode = ScheduleBlockTimeChangePolicy.mode(for: current, now: now) else {
            throw ScheduleBlockTimeChangeError.notChangeable
        }
        guard schedule.plannedStart >= now else {
            throw ScheduleBlockTimeChangeError.startsBeforeNow
        }
        return mode
    }

    /// Writes a validated time change as a successor block, so the original
    /// stays as superseded history (decision 78) with its trust record. The
    /// successor keeps the original's kind and source, and a Marune plan the user
    /// changed is pinned (step 2 S3): planning leaves it where it is. Only an undo
    /// says what the lock is.
    func changeBlockTimeAfterValidation(
        id: UUID,
        expectedUpdatedAt: Date,
        schedule: DirectScheduleWriteValues,
        mode: ScheduleBlockTimeChangeMode,
        isUserLocked: Bool? = nil,
        at date: Date
    ) throws -> ScheduleBlockSnapshot {
        let current = try snapshot(for: try fetchBlockModel(id: id))
        let replacement = DerivedScheduleBlockEditDraft(
            plannedStart: schedule.plannedStart,
            plannedEnd: schedule.plannedEnd,
            constraint: current.constraint,
            timeSemantics: current.timeSemantics,
            availability: current.availability,
            timeZoneIdentifier: schedule.timeZoneIdentifier ?? current.timeZoneIdentifier,
            deadline: current.deadline,
            earliestStart: current.earliestStart,
            latestEnd: current.latestEnd,
            isUserLocked: isUserLocked
                ?? (current.isUserLocked || current.approvalSource == .planningProposal),
            blocksPlanningOverride: current.blocksPlanning
        )
        return try supersedeDerivedBlock(
            id: id,
            expectedUpdatedAt: expectedUpdatedAt,
            replacement: replacement,
            allowsNewDuration: mode == .startAndEnd,
            at: date
        )
    }

    /// Puts a block just moved on the calendar back (박건, 2026-12-03): one more successor,
    /// with the time and the lock it had before. `id` is the block the move left. It asks
    /// nothing about other blocks or 보호 일정, since the block stood there before.
    func undoBlockTimeChange(
        id: UUID,
        expectedUpdatedAt: Date,
        original: DateInterval,
        wasPinned: Bool,
        at date: Date
    ) throws -> ScheduleBlockSnapshot {
        let block = try fetchBlockModel(id: id)
        let current = try snapshot(for: block)
        try requireVersion(block, expected: expectedUpdatedAt)
        // Either start may have passed since the move, so the policy is not asked about now.
        guard let mode = ScheduleBlockTimeChangePolicy.mode(for: current, now: .distantPast) else {
            throw ScheduleBlockTimeChangeError.notChangeable
        }
        return try changeBlockTimeAfterValidation(
            id: id,
            expectedUpdatedAt: expectedUpdatedAt,
            schedule: DirectScheduleWriteValues(
                plannedStart: original.start,
                plannedEnd: original.end,
                timeZoneIdentifier: current.timeZoneIdentifier
            ),
            mode: mode,
            // A move pins only a Marune plan, so the lock of any other block is still its own.
            isUserLocked: current.approvalSource == .planningProposal ? wasPinned : current.isUserLocked,
            at: date
        )
    }

    /// Makes an 일정 again at the same time, as Apple Calendar's 복제 does (박건, 2026-12-03): one made
    /// with + or copied from a calendar gets an item of its own, and a 할 일 placed by hand a second block.
    /// Nothing is asked about overlap, since the copy stands on the original until it is dragged away.
    func duplicateSchedule(
        id: UUID,
        expectedUpdatedAt: Date,
        at date: Date
    ) throws -> ScheduleBlockSnapshot {
        let original = try fetchBlockModel(id: id)
        let current = try snapshot(for: original)
        try requireVersion(original, expected: expectedUpdatedAt)
        guard current.planState == .planned,
              current.kind == .projectStepWork,
              current.approvalSource == .directUser,
              let item = original.projectWorkBlock?.workItem else {
            throw ScheduleBlockTimeChangeError.notChangeable
        }
        let schedule = DirectScheduleWriteValues(
            plannedStart: current.plannedStart,
            plannedEnd: current.plannedEnd,
            timeZoneIdentifier: current.timeZoneIdentifier
        )
        let receipt: DirectAddScheduleReceipt
        if item.isScheduleEntry {
            guard let placement = item.project.map({ WorkItemPlacement.project(projectID: $0.id) })
                ?? item.standaloneLifeArea.map({ .standalone(lifeAreaID: $0.id) }) else {
                throw ScheduleBlockTimeChangeError.notChangeable
            }
            receipt = try createDirectScheduledWorkItemAfterValidation(
                workItem: WorkItemWriteValues(
                    title: item.title,
                    notes: item.notes,
                    status: .notStarted,
                    estimatedMinutes: item.estimatedMinutes,
                    isCritical: item.isCritical,
                    deadline: item.deadline,
                    placement: placement
                ),
                schedule: schedule,
                location: original.location,
                at: date
            )
        } else {
            receipt = try scheduleDirectWorkItemAfterValidation(id: item.id, schedule: schedule, at: date)
        }
        return try snapshot(for: try fetchBlockModel(id: receipt.scheduledBlockID))
    }

    /// What the detail's "Marune에게 다시 맡기기" writes (step 2 S3): only a pinned
    /// plan's lock clears, in place, so the Trust ledger records a `.lockChange`. Any
    /// other block refuses, so an 일정 never loses its lock here.
    @discardableResult
    func releasePinnedBlock(
        id: UUID,
        expectedUpdatedAt: Date,
        at date: Date = Date()
    ) throws -> ScheduleBlockSnapshot {
        let current = try snapshot(for: try fetchBlockModel(id: id))
        guard current.isPinnedPlan else {
            throw ScheduleBlockTimeChangeError.notChangeable
        }
        return try updateDerivedBlock(
            id: id,
            expectedUpdatedAt: expectedUpdatedAt,
            draft: DerivedScheduleBlockEditDraft(
                plannedStart: current.plannedStart,
                plannedEnd: current.plannedEnd,
                constraint: current.constraint,
                timeSemantics: current.timeSemantics,
                availability: current.availability,
                timeZoneIdentifier: current.timeZoneIdentifier,
                deadline: current.deadline,
                earliestStart: current.earliestStart,
                latestEnd: current.latestEnd,
                isUserLocked: false,
                blocksPlanningOverride: current.blocksPlanning
            ),
            at: date
        )
    }

    /// Puts a 메모 in one of Marune's 카테고리 (박건, 2026-12-01). The 카테고리 is the block's own, on
    /// Marune's side: an update from Apple Calendar rewrites only the event's own values, so it stays,
    /// and the event in Apple Calendar is not touched.
    func setMemoCategory(
        id: UUID,
        lifeAreaID: UUID,
        expectedUpdatedAt: Date,
        at date: Date = Date()
    ) throws -> ScheduleBlockSnapshot {
        let block = try fetchBlockModel(id: id)
        _ = try snapshot(for: block)
        try requireVersion(block, expected: expectedUpdatedAt)
        // Not `requireModifiable`, which keeps Apple's events out of this service's edits: the
        // 카테고리 is Marune's value, not the event's.
        guard block.planState == .planned else {
            throw ScheduleServiceError.cancelledBlockCannotBeModified
        }
        guard block.isAllDay else {
            throw ScheduleBlockTimeChangeError.notChangeable
        }
        let lifeArea = try fetchLifeArea(id: lifeAreaID)
        try validateClassification(lifeArea: lifeArea, activityCategory: nil, requiresActiveParents: true)
        block.lifeArea = lifeArea
        block.updatedAt = date
        try saveOrRollback()
        return try snapshot(for: block)
    }

    @discardableResult
    func cancelBlocks(
        ids: [UUID],
        expectedVersions: [UUID: Date],
        at date: Date = Date()
    ) throws -> [ScheduleBlockSnapshot] {
        guard Set(ids).count == ids.count else {
            throw ScheduleServiceError.scheduleBatchContainsDuplicateID
        }
        let blocks = try ids.map(fetchBlockModel)
        let trustBefore = Dictionary(uniqueKeysWithValues: blocks.map {
            ($0.id, PlanningTrustScheduleState($0))
        })
        for block in blocks {
            _ = try snapshot(for: block)
            guard let expected = expectedVersions[block.id] else {
                throw ScheduleServiceError.staleScheduleBlock(block.id)
            }
            try requireVersion(block, expected: expected)
            guard block.planState == .planned else {
                throw ScheduleServiceError.scheduleBatchContainsUnavailableBlock(block.id)
            }
            do {
                try requireInternalOwnership(block)
            } catch {
                throw ScheduleServiceError.scheduleBatchContainsUnavailableBlock(block.id)
            }
            try requireNoActiveExecution(for: block)
        }
        for block in blocks {
            block.planState = .cancelled
            block.cancelledAt = date
            block.updatedAt = date
        }
        if !blocks.isEmpty {
            let mutations = blocks.compactMap { block -> PlanningTrustManualScheduleMutation? in
                guard let before = trustBefore[block.id] else { return nil }
                return PlanningTrustBuilder.manualScheduleMutation(
                    operation: .cancel,
                    block: block,
                    beforeInterval: before.interval,
                    afterInterval: nil,
                    beforeLocked: before.isUserLocked,
                    afterLocked: nil,
                    semanticFieldCodes: ["planState"]
                )
            }
            try saveOrRollback(trustDraft: manualScheduleTrustDraft(mutations, at: date))
        }
        return try blocks.map(snapshot)
    }

    private func createInternalBlock(
        kind: ScheduledBlockKind,
        draft: ScheduleBlockDraft,
        defaults: KindDefaults,
        at date: Date
    ) throws -> ScheduleBlockSnapshot {
        guard kind != .appleFixed else {
            throw ScheduleServiceError.appleFixedRequiresImportService
        }
        guard kind != .routineOccurrence, kind != .projectStepWork else {
            throw ScheduleServiceError.unsupportedInternalBlockKind(kind)
        }
        let values = try validatedGeneralValues(draft, kind: kind, defaults: defaults)
        let block = makeBlock(
            id: UUID(),
            title: values.title,
            notes: values.notes,
            location: values.location,
            kind: kind,
            timing: values.timing,
            availability: values.availability,
            constraint: values.constraint,
            isUserLocked: values.isUserLocked,
            blocksPlanning: values.blocksPlanning,
            lifeArea: values.lifeArea,
            activityCategory: values.activityCategory,
            at: date
        )
        modelContext.insert(block)
        let mutation = PlanningTrustBuilder.manualScheduleMutation(
            operation: .create,
            block: block,
            beforeInterval: nil,
            afterInterval: PlanningTrustInterval(start: block.plannedStart, end: block.plannedEnd),
            beforeLocked: nil,
            afterLocked: block.isUserLocked,
            semanticFieldCodes: ["create"]
        )
        try saveOrRollback(trustDraft: manualScheduleTrustDraft([mutation], at: date))
        return try snapshot(for: block)
    }

    func validatedGeneralValues(
        _ draft: ScheduleBlockDraft,
        kind: ScheduledBlockKind,
        defaults: KindDefaults
    ) throws -> ValidatedBlockValues {
        let title = try ScheduleValueValidator.normalizeTitle(draft.title)
        let timing = try ScheduleValueValidator.normalizeTiming(
            plannedStart: draft.plannedStart,
            plannedEnd: draft.plannedEnd,
            estimatedMinutes: draft.estimatedMinutes,
            timeSemantics: draft.timeSemantics,
            timeZoneIdentifier: draft.timeZoneIdentifier,
            allDayStartDateKey: draft.allDayStartDateKey,
            allDayEndDateKey: draft.allDayEndDateKey,
            deadline: draft.deadline,
            earliestStart: draft.earliestStart,
            latestEnd: draft.latestEnd
        )
        let availability = draft.availability ?? defaults.availability
        let constraint = draft.constraint ?? defaults.constraint
        let isUserLocked = draft.isUserLocked ?? defaults.isUserLocked
        let parents = try resolveClassification(
            lifeAreaID: draft.lifeAreaID,
            activityCategoryID: draft.activityCategoryID
        )
        let blocksPlanning = draft.blocksPlanningOverride
            ?? ScheduleValueValidator.defaultBlocksPlanning(
                kind: kind,
                timeSemantics: timing.timeSemantics,
                availability: availability
            )
        return ValidatedBlockValues(
            title: title,
            notes: ScheduleValueValidator.normalizeOptionalText(draft.notes),
            location: ScheduleValueValidator.normalizeOptionalText(draft.location),
            timing: timing,
            availability: availability,
            constraint: constraint,
            isUserLocked: isUserLocked,
            blocksPlanning: blocksPlanning,
            lifeArea: parents.lifeArea,
            activityCategory: parents.activityCategory
        )
    }

    private func validatedDerivedValues(
        kind: ScheduledBlockKind,
        plannedStart: Date,
        plannedEnd: Date,
        estimatedMinutes: Int,
        timeSemantics: ScheduleTimeSemantics,
        availability: ScheduleAvailability,
        constraint: ScheduleConstraint,
        timeZoneIdentifier: String?,
        allDayStartDateKey: String?,
        allDayEndDateKey: String?,
        deadline: Date?,
        earliestStart: Date?,
        latestEnd: Date?,
        isUserLocked: Bool,
        blocksPlanningOverride: Bool?
    ) throws -> ValidatedDerivedValues {
        guard timeSemantics != .allDay else {
            throw ScheduleServiceError.durationBoundBlockCannotBeAllDay
        }
        let timing = try ScheduleValueValidator.normalizeTiming(
            plannedStart: plannedStart,
            plannedEnd: plannedEnd,
            estimatedMinutes: estimatedMinutes,
            timeSemantics: timeSemantics,
            timeZoneIdentifier: timeZoneIdentifier,
            allDayStartDateKey: allDayStartDateKey,
            allDayEndDateKey: allDayEndDateKey,
            deadline: deadline,
            earliestStart: earliestStart,
            latestEnd: latestEnd
        )
        return ValidatedDerivedValues(
            timing: timing,
            availability: availability,
            constraint: constraint,
            isUserLocked: isUserLocked,
            blocksPlanning: blocksPlanningOverride
                ?? ScheduleValueValidator.defaultBlocksPlanning(
                    kind: kind,
                    timeSemantics: timeSemantics,
                    availability: availability
                )
        )
    }

    private func resolveClassification(
        lifeAreaID: UUID?,
        activityCategoryID: UUID?
    ) throws -> (lifeArea: LifeArea?, activityCategory: ActivityCategory?) {
        let lifeArea = try lifeAreaID.map(fetchLifeArea)
        let category = try activityCategoryID.map(fetchActivityCategory)
        try validateClassification(
            lifeArea: lifeArea,
            activityCategory: category,
            requiresActiveParents: true
        )
        return (lifeArea, category)
    }

    func validateClassification(
        lifeArea: LifeArea?,
        activityCategory: ActivityCategory?,
        requiresActiveParents: Bool
    ) throws {
        if requiresActiveParents {
            guard lifeArea?.archivedAt == nil else {
                throw ScheduleServiceError.cannotAssignScheduleToArchivedLifeArea
            }
            guard activityCategory?.archivedAt == nil else {
                throw ScheduleServiceError.cannotAssignScheduleToArchivedCategory
            }
        }
        if let activityCategory,
           activityCategory.lifeArea?.id != lifeArea?.id {
            throw ScheduleServiceError.scheduleCategoryLifeAreaMismatch
        }
    }

    /// What the user makes is `.directUser`; a successor passes its original's source.
    func makeBlock(
        id: UUID,
        title: String,
        notes: String?,
        location: String?,
        kind: ScheduledBlockKind,
        approvalSource: ScheduleApprovalSource = .directUser,
        timing: ScheduleValueValidator.TimingValues,
        availability: ScheduleAvailability,
        constraint: ScheduleConstraint,
        isUserLocked: Bool,
        blocksPlanning: Bool,
        lifeArea: LifeArea?,
        activityCategory: ActivityCategory?,
        at date: Date
    ) -> ScheduledBlock {
        ScheduledBlock(
            id: id,
            title: title,
            notes: notes,
            location: location,
            kind: kind,
            planState: .planned,
            constraint: constraint,
            timeSemantics: timing.timeSemantics,
            availability: availability,
            approvalSource: approvalSource,
            plannedStart: timing.plannedStart,
            plannedEnd: timing.plannedEnd,
            estimatedMinutes: timing.estimatedMinutes,
            timeZoneIdentifier: timing.timeZoneIdentifier,
            isAllDay: timing.isAllDay,
            allDayStartDateKey: timing.allDayStartDateKey,
            allDayEndDateKey: timing.allDayEndDateKey,
            deadline: timing.deadline,
            earliestStart: timing.earliestStart,
            latestEnd: timing.latestEnd,
            isUserLocked: isUserLocked,
            blocksPlanning: blocksPlanning,
            approvedAt: date,
            lifeArea: lifeArea,
            activityCategory: activityCategory,
            createdAt: date,
            updatedAt: date
        )
    }

    private func apply(
        _ values: ValidatedBlockValues,
        to block: ScheduledBlock,
        at date: Date
    ) {
        block.title = values.title
        block.notes = values.notes
        block.location = values.location
        block.plannedStart = values.timing.plannedStart
        block.plannedEnd = values.timing.plannedEnd
        block.estimatedMinutes = values.timing.estimatedMinutes
        block.timeSemantics = values.timing.timeSemantics
        block.availability = values.availability
        block.constraint = values.constraint
        block.timeZoneIdentifier = values.timing.timeZoneIdentifier
        block.isAllDay = values.timing.isAllDay
        block.allDayStartDateKey = values.timing.allDayStartDateKey
        block.allDayEndDateKey = values.timing.allDayEndDateKey
        block.deadline = values.timing.deadline
        block.earliestStart = values.timing.earliestStart
        block.latestEnd = values.timing.latestEnd
        block.isUserLocked = values.isUserLocked
        block.blocksPlanning = values.blocksPlanning
        block.lifeArea = values.lifeArea
        block.activityCategory = values.activityCategory
        block.updatedAt = date
    }

    private func apply(
        _ values: ValidatedDerivedValues,
        to block: ScheduledBlock,
        at date: Date
    ) {
        block.plannedStart = values.timing.plannedStart
        block.plannedEnd = values.timing.plannedEnd
        block.estimatedMinutes = values.timing.estimatedMinutes
        block.timeSemantics = values.timing.timeSemantics
        block.availability = values.availability
        block.constraint = values.constraint
        block.timeZoneIdentifier = values.timing.timeZoneIdentifier
        block.isAllDay = values.timing.isAllDay
        block.allDayStartDateKey = values.timing.allDayStartDateKey
        block.allDayEndDateKey = values.timing.allDayEndDateKey
        block.deadline = values.timing.deadline
        block.earliestStart = values.timing.earliestStart
        block.latestEnd = values.timing.latestEnd
        block.isUserLocked = values.isUserLocked
        block.blocksPlanning = values.blocksPlanning
        block.updatedAt = date
    }

    private func requireVersion(_ block: ScheduledBlock, expected: Date) throws {
        guard block.updatedAt == expected else {
            throw ScheduleServiceError.staleScheduleBlock(block.id)
        }
    }

    private func requireModifiable(_ block: ScheduledBlock) throws {
        switch block.planState {
        case .planned:
            break
        case .cancelled:
            throw ScheduleServiceError.cancelledBlockCannotBeModified
        case .superseded:
            throw ScheduleServiceError.supersededBlockCannotBeModified
        }
        try requireInternalOwnership(block)
        try requireNoActiveExecution(for: block)
    }

    private func requireInternalOwnership(_ block: ScheduledBlock) throws {
        guard block.kind != .appleFixed,
              block.approvalSource != .calendarImport else {
            throw ScheduleServiceError.externalBlockCannotBeEditedByScheduleService
        }
    }

    private func markSuperseded(
        _ original: ScheduledBlock,
        by replacementID: UUID,
        at date: Date
    ) {
        original.planState = .superseded
        original.supersededAt = date
        original.supersededByBlockID = replacementID
        original.updatedAt = date
    }

    private func derivedDuration(for block: ScheduledBlock) throws -> Int {
        switch block.kind {
        case .routineOccurrence:
            guard let minutes = block.routineOccurrence?.plannedMinutesSnapshot else {
                try throwCorruption(.scheduleKindDetailMismatch(block.id), for: block.id)
            }
            return minutes
        case .projectStepWork:
            guard let minutes = block.projectWorkBlock?.estimatedMinutesSnapshot else {
                try throwCorruption(.scheduleKindDetailMismatch(block.id), for: block.id)
            }
            return minutes
        default:
            throw ScheduleServiceError.unsupportedInternalBlockKind(block.kind)
        }
    }

    private func durationMismatch(
        for kind: ScheduledBlockKind,
        minutes: Int
    ) -> ScheduleServiceError {
        if kind == .routineOccurrence {
            return .routineOccurrenceDurationMismatch(expectedMinutes: minutes)
        }
        return .projectWorkBlockDurationMismatch(expectedMinutes: minutes)
    }

    private func snapshot(for block: ScheduledBlock) throws -> ScheduleBlockSnapshot {
        do {
            try validateStoredBlock(block)
            return ScheduleBlockSnapshot(
                id: block.id,
                title: block.title,
                notes: block.notes,
                location: block.location,
                kind: block.kind,
                planState: block.planState,
                constraint: block.constraint,
                timeSemantics: block.timeSemantics,
                availability: block.availability,
                approvalSource: block.approvalSource,
                plannedStart: block.plannedStart,
                plannedEnd: block.plannedEnd,
                estimatedMinutes: block.estimatedMinutes,
                timeZoneIdentifier: block.timeZoneIdentifier,
                isAllDay: block.isAllDay,
                allDayStartDateKey: block.allDayStartDateKey,
                allDayEndDateKey: block.allDayEndDateKey,
                deadline: block.deadline,
                earliestStart: block.earliestStart,
                latestEnd: block.latestEnd,
                isUserLocked: block.isUserLocked,
                blocksPlanning: block.blocksPlanning,
                approvedAt: block.approvedAt,
                cancelledAt: block.cancelledAt,
                supersededAt: block.supersededAt,
                supersededByBlockID: block.supersededByBlockID,
                lifeAreaID: block.semanticLifeArea?.id,
                lifeAreaName: block.lifeArea?.name,
                activityCategoryID: block.activityCategory?.id,
                activityCategoryName: block.activityCategory?.name,
                routineOccurrence: block.routineOccurrence.map {
                    RoutineOccurrenceSnapshot(
                        id: $0.id,
                        routineIDSnapshot: $0.routineIDSnapshot,
                        titleSnapshot: $0.titleSnapshot,
                        durationVariant: $0.durationVariant,
                        plannedMinutesSnapshot: $0.plannedMinutesSnapshot,
                        generationKey: $0.generationKey,
                        createdAt: $0.createdAt
                    )
                },
                projectWorkBlock: block.projectWorkBlock.map {
                    ProjectWorkBlockSnapshot(
                        id: $0.id,
                        projectIDSnapshot: $0.projectIDSnapshot,
                        projectStepIDSnapshot: $0.projectStepIDSnapshot,
                        projectTitleSnapshot: $0.projectTitleSnapshot,
                        stepTitleSnapshot: $0.stepTitleSnapshot,
                        allocatedMinutesSnapshot: $0.estimatedMinutesSnapshot,
                        createdAt: $0.createdAt
                    )
                },
                hasExternalEventLink: block.externalEventLink != nil,
                externalCalendarTitle: block.externalEventLink?.calendarTitleSnapshot,
                externalSourceTitle: block.externalEventLink?.sourceTitleSnapshot,
                executionRecordCount: block.executionRecords?.count ?? 0,
                createdAt: block.createdAt,
                updatedAt: block.updatedAt
            )
        } catch let error as ScheduleServiceError {
            AppLogger.schedule.error(
                "ScheduledBlock corruption id=\(block.id.uuidString, privacy: .private) errorType=\(String(reflecting: type(of: error)), privacy: .public)"
            )
            throw error
        }
    }

    func validateStoredBlock(_ block: ScheduledBlock) throws {
        if (block.kind == .routineOccurrence || block.kind == .projectStepWork),
           block.timeSemantics == .allDay {
            throw ScheduleServiceError.durationBoundBlockCannotBeAllDay
        }
        do {
            _ = try ScheduleValueValidator.normalizeTitle(block.title)
            _ = try ScheduleValueValidator.normalizeTiming(
                plannedStart: block.plannedStart,
                plannedEnd: block.plannedEnd,
                estimatedMinutes: block.estimatedMinutes,
                timeSemantics: block.timeSemantics,
                timeZoneIdentifier: block.timeZoneIdentifier,
                allDayStartDateKey: block.allDayStartDateKey,
                allDayEndDateKey: block.allDayEndDateKey,
                deadline: block.deadline,
                earliestStart: block.earliestStart,
                latestEnd: block.latestEnd
            )
        } catch {
            throw ScheduleServiceError.scheduleValueIsCorrupted(block.id)
        }
        guard block.isAllDay == (block.timeSemantics == .allDay) else {
            throw ScheduleServiceError.scheduleValueIsCorrupted(block.id)
        }
        do {
            try validateClassification(
                lifeArea: block.lifeArea,
                activityCategory: block.activityCategory,
                requiresActiveParents: false
            )
        } catch {
            throw ScheduleServiceError.scheduleClassificationIsCorrupted(block.id)
        }

        try ScheduleDetailValidator.validate(
            kind: block.kind,
            blockID: block.id,
            hasExternalDetail: block.externalEventLink != nil,
            externalOwnerID: block.externalEventLink?.scheduledBlock?.id,
            hasRoutineDetail: block.routineOccurrence != nil,
            routineOwnerID: block.routineOccurrence?.scheduledBlock?.id,
            hasProjectDetail: block.projectWorkBlock != nil,
            projectOwnerID: block.projectWorkBlock?.scheduledBlock?.id,
            externalDetachedAt: block.externalEventLink?.detachedAt
        )
    }

    private func impactSnapshot(
        for block: ScheduledBlock,
        originID: UUID?
    ) throws -> FutureBlockImpactSnapshot {
        let value = try snapshot(for: block)
        return FutureBlockImpactSnapshot(
            blockID: value.id,
            title: value.title,
            kind: value.kind,
            plannedStart: value.plannedStart,
            plannedEnd: value.plannedEnd,
            planState: value.planState,
            originIDSnapshot: originID,
            updatedAt: value.updatedAt
        )
    }

    private func futureBlocks(
        after date: Date,
        matching: (ScheduledBlock) -> Bool
    ) throws -> [ScheduledBlock] {
        let descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate<ScheduledBlock> {
                $0.plannedStart >= date
            }
        )
        let blocks = try modelContext.fetch(descriptor).filter {
            $0.planState == .planned && matching($0)
        }
        return stableSort(blocks)
    }

    private func stableSort(_ blocks: [ScheduledBlock]) -> [ScheduledBlock] {
        blocks.sorted {
            if $0.plannedStart != $1.plannedStart {
                return $0.plannedStart < $1.plannedStart
            }
            if $0.plannedEnd != $1.plannedEnd {
                return $0.plannedEnd < $1.plannedEnd
            }
            if $0.createdAt != $1.createdAt {
                return $0.createdAt < $1.createdAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private func fetchBlockModel(id: UUID) throws -> ScheduledBlock {
        var descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate<ScheduledBlock> { $0.id == id }
        )
        descriptor.fetchLimit = 1
        guard let block = try modelContext.fetch(descriptor).first else {
            throw ScheduleServiceError.scheduleBlockNotFound(id)
        }
        return block
    }

    private func fetchLifeArea(id: UUID) throws -> LifeArea {
        var descriptor = FetchDescriptor<LifeArea>(
            predicate: #Predicate<LifeArea> { $0.id == id }
        )
        descriptor.fetchLimit = 1
        guard let value = try modelContext.fetch(descriptor).first else {
            throw ScheduleServiceError.lifeAreaSelectionNotFound(id)
        }
        return value
    }

    private func fetchActivityCategory(id: UUID) throws -> ActivityCategory {
        var descriptor = FetchDescriptor<ActivityCategory>(
            predicate: #Predicate<ActivityCategory> { $0.id == id }
        )
        descriptor.fetchLimit = 1
        guard let value = try modelContext.fetch(descriptor).first else {
            throw ScheduleServiceError.activityCategorySelectionNotFound(id)
        }
        return value
    }

    func fetchRoutine(id: UUID) throws -> Routine {
        var descriptor = FetchDescriptor<Routine>(
            predicate: #Predicate<Routine> { $0.id == id }
        )
        descriptor.fetchLimit = 1
        guard let value = try modelContext.fetch(descriptor).first else {
            throw ScheduleServiceError.routineNotFound(id)
        }
        return value
    }

    private func fetchProjectStep(id: UUID) throws -> ProjectStep {
        var descriptor = FetchDescriptor<ProjectStep>(
            predicate: #Predicate<ProjectStep> { $0.id == id }
        )
        descriptor.fetchLimit = 2
        let values = try modelContext.fetch(descriptor)
        guard let value = values.first else {
            throw ScheduleServiceError.projectStepNotFound(id)
        }
        guard values.count == 1,
              value.hasValidPersistedStatus,
              value.hasValidPersistedDeadline,
              (try? WorkItemDomainValidator.validate(value)) != nil else {
            throw ScheduleServiceError.projectWorkItemIsCorrupted(id)
        }
        return value
    }

    func projectWorkDeadline(
        for item: WorkItem,
        proposedEnd: Date
    ) throws -> Date? {
        guard item.hasValidPersistedStatus,
              item.hasValidPersistedDeadline,
              (try? WorkItemDomainValidator.validate(item)) != nil else {
            throw ScheduleServiceError.projectWorkItemIsCorrupted(item.id)
        }
        let boundary: Date
        do {
            guard let value = try item.deadline.executionBoundary(
                projectDeadline: item.project?.deadline
            ) else {
                return nil
            }
            boundary = value
        } catch {
            throw ScheduleServiceError.projectWorkItemIsCorrupted(item.id)
        }
        guard proposedEnd <= boundary else {
            throw ScheduleServiceError.projectWorkBlockExceedsDeadline(item.id)
        }
        return boundary
    }

    private func projectWorkDeadline(
        for block: ScheduledBlock,
        proposedEnd: Date
    ) throws -> Date? {
        guard let detail = block.projectWorkBlock,
              let item = detail.workItem else {
            // A project slot's block has no task, so no task deadline bounds it.
            if let detail = block.projectWorkBlock, detail.workItemIDSnapshot == nil { return nil }
            throw ScheduleServiceError.projectWorkItemIsCorrupted(
                block.projectWorkBlock?.workItemIDSnapshot ?? block.id
            )
        }
        return try projectWorkDeadline(for: item, proposedEnd: proposedEnd)
    }

    private func throwCorruption(
        _ error: ScheduleServiceError,
        for id: UUID
    ) throws -> Never {
        AppLogger.schedule.error(
            "ScheduledBlock corruption id=\(id.uuidString, privacy: .private) errorType=\(String(reflecting: type(of: error)), privacy: .public)"
        )
        throw error
    }

    private func manualScheduleTrustDraft(
        _ mutations: [PlanningTrustManualScheduleMutation],
        at date: Date,
        consentBoundary: PlanningTrustConsentBoundary? = .manualScheduleEdit,
        correlationID: String? = nil
    ) -> PlanningTrustEventDraft? {
        guard !mutations.isEmpty else { return nil }
        let stable = mutations.sorted { $0.blockID.uuidString < $1.blockID.uuidString }
        return PlanningTrustEventDraft(
            payload: .manualSchedule(PlanningTrustManualSchedulePayload(
                mutations: stable
            )),
            consentBoundary: consentBoundary,
            occurredAt: date,
            correlationKind: .scheduledBlock,
            correlationID: correlationID ?? (stable.count == 1
                ? stable[0].blockID.uuidString
                : PlanningTrustCodec.semanticFingerprint(stable.map(String.init(reflecting:))))
        )
    }

    private func saveOrRollback(
        trustDraft: PlanningTrustEventDraft? = nil
    ) throws {
        do {
            if let trustDraft {
                try insertTrustEvent(draft: trustDraft)
            }
            try beforeSave?()
            try operationalGate.withWriteAccess {
                try modelContext.save()
            }
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            AppLogger.schedule.error(
                "Schedule persistence save failed errorType=\(String(reflecting: type(of: error)), privacy: .public)"
            )
            throw ScheduleServiceError.persistenceFailure
        }
    }
}

// Execution logging intentionally lives on the same actor and ModelContext as
// schedule mutation. No SwiftData model crosses this boundary.
extension ScheduleStoreActor {
    @discardableResult
    func startTimer(
        blockID: UUID,
        expectedBlockUpdatedAt: Date,
        deviceID: String,
        at date: Date = Date()
    ) throws -> ExecutionRecordSnapshot {
        let normalizedDeviceID = try ExecutionValueValidator.normalizedDeviceID(deviceID)
        let block = try fetchBlockModel(id: blockID)
        _ = try snapshot(for: block)
        try requireVersion(block, expected: expectedBlockUpdatedAt)
        guard block.planState == .planned else {
            throw ExecutionServiceError.scheduleBlockMustBePlanned(block.id)
        }
        if let current = try currentExecutionRecord(forBlockID: block.id) {
            throw ExecutionServiceError.currentExecutionRecordAlreadyExists(current.id)
        }
        try requireNoOpenTimer(forDeviceID: normalizedDeviceID)

        let record = makeExecutionRecord(
            from: block,
            state: .inProgress,
            source: .exactTimer,
            actualStart: date,
            actualEnd: nil,
            actualDurationSeconds: 0,
            plannedPercentage: nil,
            finalizedAt: nil,
            supersedesRecordID: nil,
            at: date
        )
        let session = ExecutionSession(
            startedAt: date,
            endedAt: nil,
            durationSeconds: 0,
            source: .exactTimer,
            deviceID: normalizedDeviceID,
            record: record,
            createdAt: date
        )
        modelContext.insert(record)
        modelContext.insert(session)
        try saveExecutionOrRollback(trustDraft: executionSessionTrustDraft(
            operation: .start,
            session: session,
            record: record,
            beforeStart: nil,
            beforeEnd: nil,
            afterStart: session.startedAt,
            afterEnd: session.endedAt,
            observedDurationSeconds: 0,
            at: date
        ))
        return try executionSnapshot(for: record)
    }

    @discardableResult
    func pauseTimer(
        recordID: UUID,
        expectedRecordUpdatedAt: Date,
        at date: Date = Date()
    ) throws -> ExecutionRecordSnapshot {
        let record = try fetchExecutionRecordModel(id: recordID)
        _ = try executionSnapshot(for: record)
        try requireCurrentInProgressTimer(record)
        try requireExecutionVersion(record, expected: expectedRecordUpdatedAt)
        let open = try exactlyOneOpenSession(in: record)
        let beforeStart = open.startedAt
        let beforeEnd = open.endedAt
        let duration = try ExecutionValueValidator.wholeSeconds(
            from: open.startedAt,
            to: date
        )

        open.endedAt = date
        open.durationSeconds = duration
        open.updatedAt = date
        record.actualDurationSeconds = closedDuration(in: record)
        record.actualEnd = date
        record.updatedAt = date
        try saveExecutionOrRollback(trustDraft: executionSessionTrustDraft(
            operation: .pause,
            session: open,
            record: record,
            beforeStart: beforeStart,
            beforeEnd: beforeEnd,
            afterStart: open.startedAt,
            afterEnd: open.endedAt,
            observedDurationSeconds: duration,
            at: date
        ))
        return try executionSnapshot(for: record)
    }

    @discardableResult
    func resumeTimer(
        recordID: UUID,
        expectedRecordUpdatedAt: Date,
        deviceID: String,
        at date: Date = Date()
    ) throws -> ExecutionRecordSnapshot {
        let normalizedDeviceID = try ExecutionValueValidator.normalizedDeviceID(deviceID)
        let record = try fetchExecutionRecordModel(id: recordID)
        _ = try executionSnapshot(for: record)
        try requireCurrentInProgressTimer(record)
        try requireExecutionVersion(record, expected: expectedRecordUpdatedAt)
        let open = openSessions(in: record)
        guard open.isEmpty else {
            if open.count > 1 {
                throw ExecutionServiceError.multipleOpenTimerSessions(record.id)
            }
            throw ExecutionServiceError.timerMustBePausedBeforeResume(record.id)
        }
        if let latestEnd = sessions(in: record).compactMap(\.endedAt).max(), date < latestEnd {
            throw ExecutionServiceError.invalidTimerTimestamp
        }
        try requireNoOpenTimer(forDeviceID: normalizedDeviceID)

        let session = ExecutionSession(
            startedAt: date,
            endedAt: nil,
            durationSeconds: 0,
            source: .exactTimer,
            deviceID: normalizedDeviceID,
            record: record,
            createdAt: date
        )
        modelContext.insert(session)
        record.updatedAt = date
        try saveExecutionOrRollback(trustDraft: executionSessionTrustDraft(
            operation: .resume,
            session: session,
            record: record,
            beforeStart: nil,
            beforeEnd: nil,
            afterStart: session.startedAt,
            afterEnd: session.endedAt,
            observedDurationSeconds: 0,
            at: date
        ))
        return try executionSnapshot(for: record)
    }

    @discardableResult
    func finalizeTimer(
        recordID: UUID,
        expectedRecordUpdatedAt: Date,
        finalState: ExecutionState,
        at date: Date = Date()
    ) throws -> ExecutionRecordSnapshot {
        guard finalState == .completed || finalState == .partial else {
            throw ExecutionServiceError.timerFinalizeStateNotAllowed(finalState)
        }
        let record = try fetchExecutionRecordModel(id: recordID)
        _ = try executionSnapshot(for: record)
        try requireCurrentInProgressTimer(record)
        try requireExecutionVersion(record, expected: expectedRecordUpdatedAt)
        let allSessions = sessions(in: record)
        guard !allSessions.isEmpty else {
            throw ExecutionServiceError.timerHasNoActivity(record.id)
        }
        let open = openSessions(in: record)
        if open.count > 1 {
            throw ExecutionServiceError.multipleOpenTimerSessions(record.id)
        }
        let openDuration: Int
        let trustSession = open.first ?? allSessions.sorted {
            if $0.startedAt != $1.startedAt { return $0.startedAt < $1.startedAt }
            return $0.id.uuidString < $1.id.uuidString
        }.last!
        let trustBeforeStart = trustSession.startedAt
        let trustBeforeEnd = trustSession.endedAt
        if let session = open.first {
            openDuration = try ExecutionValueValidator.wholeSeconds(
                from: session.startedAt,
                to: date
            )
        } else if let latestEnd = allSessions.compactMap(\.endedAt).max(), date < latestEnd {
            throw ExecutionServiceError.invalidTimerTimestamp
        } else {
            openDuration = 0
        }

        let total = closedDuration(in: record) + openDuration
        guard total > 0 else {
            throw ExecutionServiceError.timerHasNoActivity(record.id)
        }
        guard let firstStart = allSessions.map(\.startedAt).min() else {
            throw ExecutionServiceError.timerHasNoActivity(record.id)
        }
        let lastEnd: Date
        if let session = open.first {
            session.endedAt = date
            session.durationSeconds = openDuration
            session.updatedAt = date
            lastEnd = date
        } else if let storedLastEnd = allSessions.compactMap(\.endedAt).max() {
            lastEnd = storedLastEnd
        } else {
            throw ExecutionServiceError.timerHasNoActivity(record.id)
        }
        record.executionState = finalState
        record.actualStart = firstStart
        record.actualEnd = lastEnd
        record.actualDurationSeconds = total
        record.finalizedAt = date
        record.updatedAt = date
        try saveExecutionOrRollback(trustDraft: executionSessionTrustDraft(
            operation: .finalize,
            session: trustSession,
            record: record,
            beforeStart: trustBeforeStart,
            beforeEnd: trustBeforeEnd,
            afterStart: trustSession.startedAt,
            afterEnd: trustSession.endedAt,
            observedDurationSeconds: total,
            at: date
        ))
        return try executionSnapshot(for: record)
    }

    @discardableResult
    func logManualExecution(
        draft: ManualExecutionDraft,
        expectedBlockUpdatedAt: Date,
        at date: Date = Date()
    ) throws -> ExecutionRecordSnapshot {
        let block = try fetchBlockModel(id: draft.blockID)
        _ = try snapshot(for: block)
        try requireVersion(block, expected: expectedBlockUpdatedAt)
        if block.kind == .appleFixed || block.approvalSource == .calendarImport {
            throw ExecutionServiceError.appleExecutionRequiresAttendanceAPI
        }
        if let current = try currentExecutionRecord(forBlockID: block.id) {
            throw ExecutionServiceError.currentExecutionRecordAlreadyExists(current.id)
        }
        let values = try ExecutionValueValidator.validateManual(draft)
        let record = makeExecutionRecord(
            from: block,
            state: values.state,
            source: .manualDuration,
            actualStart: values.actualStart,
            actualEnd: values.actualEnd,
            actualDurationSeconds: values.durationSeconds,
            plannedPercentage: nil,
            finalizedAt: date,
            supersedesRecordID: try clearedExecutionID(forBlockID: block.id),
            at: date
        )
        modelContext.insert(record)
        try saveExecutionOrRollback(trustDraft: executionOutcomeTrustDraft(
            operation: .finalize,
            originRaw: "explicitConfirmation",
            before: nil,
            after: record,
            at: date
        ))
        return try executionSnapshot(for: record)
    }

    @discardableResult
    func logPercentageExecution(
        draft: PercentageExecutionDraft,
        expectedBlockUpdatedAt: Date,
        at date: Date = Date()
    ) throws -> ExecutionRecordSnapshot {
        let block = try fetchBlockModel(id: draft.blockID)
        _ = try snapshot(for: block)
        try requireVersion(block, expected: expectedBlockUpdatedAt)
        if block.kind == .appleFixed || block.approvalSource == .calendarImport {
            throw ExecutionServiceError.appleExecutionRequiresAttendanceAPI
        }
        guard !block.isAllDay, block.timeSemantics != .allDay else {
            throw ExecutionServiceError.percentageExecutionCannotBeAllDay
        }
        if let current = try currentExecutionRecord(forBlockID: block.id) {
            throw ExecutionServiceError.currentExecutionRecordAlreadyExists(current.id)
        }
        let values = try ExecutionValueValidator.percentageValues(
            percentage: draft.percentage,
            plannedStart: block.plannedStart,
            plannedEnd: block.plannedEnd
        )
        let record = makeExecutionRecord(
            from: block,
            state: values.state,
            source: .plannedPercentageEstimate,
            actualStart: nil,
            actualEnd: nil,
            actualDurationSeconds: values.durationSeconds,
            plannedPercentage: values.percentage,
            finalizedAt: date,
            supersedesRecordID: try clearedExecutionID(forBlockID: block.id),
            at: date
        )
        modelContext.insert(record)
        try saveExecutionOrRollback(trustDraft: executionOutcomeTrustDraft(
            operation: .finalize,
            originRaw: "explicitConfirmation",
            before: nil,
            after: record,
            at: date
        ))
        return try executionSnapshot(for: record)
    }

    @discardableResult
    func logImportedAttendance(
        draft: AttendanceExecutionDraft,
        expectedBlockUpdatedAt: Date,
        at date: Date = Date()
    ) throws -> ExecutionRecordSnapshot {
        let block = try fetchBlockModel(id: draft.blockID)
        _ = try snapshot(for: block)
        try requireVersion(block, expected: expectedBlockUpdatedAt)
        guard block.kind == .appleFixed,
              block.externalEventLink != nil,
              block.approvalSource == .calendarImport else {
            throw ExecutionServiceError.importedAttendanceRequiresAppleFixed
        }
        if let current = try currentExecutionRecord(forBlockID: block.id) {
            throw ExecutionServiceError.currentExecutionRecordAlreadyExists(current.id)
        }
        let state: ExecutionState = draft.attended ? .completed : .notDone
        let duration: Int?
        if !draft.attended {
            duration = 0
        } else if block.isAllDay || block.timeSemantics == .allDay {
            duration = nil
        } else {
            duration = ExecutionValueValidator.wholeSecondsUnchecked(
                from: block.plannedStart,
                to: block.plannedEnd
            )
        }
        let record = makeExecutionRecord(
            from: block,
            state: state,
            source: .importedFixedEventAttendance,
            actualStart: nil,
            actualEnd: nil,
            actualDurationSeconds: duration,
            plannedPercentage: nil,
            finalizedAt: date,
            supersedesRecordID: nil,
            at: date
        )
        modelContext.insert(record)
        try saveExecutionOrRollback(trustDraft: executionOutcomeTrustDraft(
            operation: .finalize,
            originRaw: "explicitConfirmation",
            before: nil,
            after: record,
            at: date
        ))
        return try executionSnapshot(for: record)
    }

    @discardableResult
    func replaceFinalizedExecution(
        recordID: UUID,
        expectedRecordUpdatedAt: Date,
        replacement: ExecutionReplacementDraft,
        at date: Date = Date()
    ) throws -> ExecutionRecordSnapshot {
        let (original, blockID) = try correctableExecution(
            id: recordID,
            expectedUpdatedAt: expectedRecordUpdatedAt,
            at: date
        )
        guard replacement.blockID == blockID else {
            throw ExecutionServiceError.replacementBlockMismatch
        }

        let replacementValues = try validatedReplacementValues(
            replacement,
            original: original
        )
        let trustBefore = PlanningTrustExecutionOutcomeState(original)
        let newRecord = makeReplacementRecord(
            from: original,
            values: replacementValues,
            at: date
        )
        original.voidedAt = date
        original.updatedAt = date
        modelContext.insert(newRecord)
        try saveExecutionOrRollback(trustDraft: executionOutcomeTrustDraft(
            operation: .correct,
            originRaw: "correction",
            before: trustBefore,
            after: newRecord,
            at: date
        ))
        return try executionSnapshot(for: newRecord)
    }

    func fetchExecutionRecord(id: UUID) throws -> ExecutionRecordSnapshot {
        try executionSnapshot(for: fetchExecutionRecordModel(id: id))
    }

    func fetchCurrentExecution(
        forBlockID blockID: UUID
    ) throws -> ExecutionRecordSnapshot? {
        try currentExecutionRecord(forBlockID: blockID).map(executionSnapshot)
    }

    func fetchExecutionRecords(
        forBlockID blockID: UUID,
        includeVoided: Bool
    ) throws -> [ExecutionRecordSnapshot] {
        let records = try executionRecords(forBlockID: blockID).filter {
            includeVoided || $0.voidedAt == nil
        }
        return try stableExecutionOrder(records).map(executionSnapshot)
    }

    func fetchActiveTimer(
        deviceID: String,
        referenceDate: Date
    ) throws -> ActiveTimerSnapshot? {
        let normalizedDeviceID = try ExecutionValueValidator.normalizedDeviceID(deviceID)
        let open = try openSessions(forDeviceID: normalizedDeviceID)
        guard open.count <= 1 else {
            throw ExecutionServiceError.multipleOpenTimersForDevice(normalizedDeviceID)
        }
        guard let session = open.first else {
            return nil
        }
        guard let record = session.record else {
            throw ExecutionServiceError.executionSessionIsCorrupted(session.id)
        }
        _ = try executionSnapshot(for: record)
        let openElapsed = try ExecutionValueValidator.wholeSeconds(
            from: session.startedAt,
            to: referenceDate
        )
        return ActiveTimerSnapshot(
            recordID: record.id,
            scheduledBlockIDSnapshot: record.scheduledBlockIDSnapshot,
            titleSnapshot: record.titleSnapshot,
            deviceID: normalizedDeviceID,
            accumulatedClosedSeconds: closedDuration(in: record),
            openSessionID: session.id,
            openSessionStartedAt: session.startedAt,
            effectiveElapsedSecondsAtReferenceDate: closedDuration(in: record) + openElapsed,
            recordUpdatedAt: record.updatedAt
        )
    }

    private struct ReplacementValues {
        let state: ExecutionState
        let source: ExecutionSource
        let actualStart: Date?
        let actualEnd: Date?
        let durationSeconds: Int?
        let percentage: Double?
    }

    /// Takes back a finalized record, so its block has no record (박건, 2026-12-03). It stays as voided
    /// history, as one that a correction replaced does.
    func clearFinalizedExecution(
        recordID: UUID,
        expectedRecordUpdatedAt: Date,
        at date: Date = Date()
    ) throws {
        let original = try correctableExecution(
            id: recordID,
            expectedUpdatedAt: expectedRecordUpdatedAt,
            at: date
        ).record
        let trustBefore = PlanningTrustExecutionOutcomeState(original)
        original.voidedAt = date
        original.updatedAt = date
        try saveExecutionOrRollback(trustDraft: executionClearedTrustDraft(
            original,
            before: trustBefore,
            at: date
        ))
    }

    /// The finalized record that stands and is the version read, and the block it is of.
    private func correctableExecution(
        id: UUID,
        expectedUpdatedAt: Date,
        at date: Date
    ) throws -> (record: ExecutionRecord, blockID: UUID) {
        let original = try fetchExecutionRecordModel(id: id)
        _ = try executionSnapshot(for: original)
        guard original.voidedAt == nil else {
            throw ExecutionServiceError.executionRecordIsVoided(original.id)
        }
        guard original.executionState != .inProgress, original.finalizedAt != nil else {
            throw ExecutionServiceError.finalizedExecutionRequired(original.id)
        }
        guard openSessions(in: original).isEmpty else {
            throw ExecutionServiceError.finalizedRecordHasOpenSession(original.id)
        }
        try requireExecutionVersion(original, expected: expectedUpdatedAt)
        guard let finalizedAt = original.finalizedAt, date >= finalizedAt else {
            throw ExecutionServiceError.invalidReplacementTimestamp
        }
        guard let blockID = original.scheduledBlockIDSnapshot else {
            throw ExecutionServiceError.replacementBlockMismatch
        }
        _ = try currentExecutionRecord(forBlockID: blockID)
        return (original, blockID)
    }

    /// The record a new one of the block takes the place of: the last one taken back, when the block has
    /// no record. A record made again counts as first made then, as a correction does.
    func clearedExecutionID(forBlockID blockID: UUID) throws -> UUID? {
        try executionRecords(forBlockID: blockID)
            .filter { $0.voidedAt != nil }
            .max {
                let first = ($0.voidedAt ?? .distantPast, $0.createdAt, $0.id.uuidString)
                let second = ($1.voidedAt ?? .distantPast, $1.createdAt, $1.id.uuidString)
                return first < second
            }?
            .id
    }

    private func validatedReplacementValues(
        _ replacement: ExecutionReplacementDraft,
        original: ExecutionRecord
    ) throws -> ReplacementValues {
        switch replacement {
        case .manual(let draft):
            let values = try ExecutionValueValidator.validateManual(draft)
            return ReplacementValues(
                state: values.state,
                source: .manualDuration,
                actualStart: values.actualStart,
                actualEnd: values.actualEnd,
                durationSeconds: values.durationSeconds,
                percentage: nil
            )
        case .percentage(let draft):
            if let block = original.scheduledBlock {
                _ = try snapshot(for: block)
                guard !block.isAllDay, block.timeSemantics != .allDay else {
                    throw ExecutionServiceError.percentageExecutionCannotBeAllDay
                }
            } else {
                throw ExecutionServiceError.replacementRequiresScheduledBlockContext
            }
            guard let start = original.plannedStartSnapshot,
                  let end = original.plannedEndSnapshot else {
                throw ExecutionServiceError.executionValueIsCorrupted(original.id)
            }
            let values = try ExecutionValueValidator.percentageValues(
                percentage: draft.percentage,
                plannedStart: start,
                plannedEnd: end
            )
            return ReplacementValues(
                state: values.state,
                source: .plannedPercentageEstimate,
                actualStart: nil,
                actualEnd: nil,
                durationSeconds: values.durationSeconds,
                percentage: values.percentage
            )
        case .importedAttendance(let draft):
            guard original.originKind == .appleFixed else {
                throw ExecutionServiceError.importedAttendanceRequiresAppleFixed
            }
            guard let block = original.scheduledBlock else {
                throw ExecutionServiceError.replacementRequiresScheduledBlockContext
            }
            _ = try snapshot(for: block)
            guard block.kind == .appleFixed,
                  block.externalEventLink != nil,
                  block.approvalSource == .calendarImport else {
                throw ExecutionServiceError.importedAttendanceRequiresAppleFixed
            }
            let isAllDay = block.isAllDay || block.timeSemantics == .allDay
            guard let start = original.plannedStartSnapshot,
                  let end = original.plannedEndSnapshot else {
                throw ExecutionServiceError.executionValueIsCorrupted(original.id)
            }
            let duration = draft.attended
                ? (isAllDay ? nil : ExecutionValueValidator.wholeSecondsUnchecked(
                    from: start,
                    to: end
                ))
                : 0
            return ReplacementValues(
                state: draft.attended ? .completed : .notDone,
                source: .importedFixedEventAttendance,
                actualStart: nil,
                actualEnd: nil,
                durationSeconds: duration,
                percentage: nil
            )
        }
    }

    private func makeExecutionRecord(
        from block: ScheduledBlock,
        state: ExecutionState,
        source: ExecutionSource,
        actualStart: Date?,
        actualEnd: Date?,
        actualDurationSeconds: Int?,
        plannedPercentage: Double?,
        finalizedAt: Date?,
        supersedesRecordID: UUID?,
        at date: Date
    ) -> ExecutionRecord {
        ExecutionRecord(
            executionState: state,
            source: source,
            scheduledBlockIDSnapshot: block.id,
            actualStart: actualStart,
            actualEnd: actualEnd,
            actualDurationSeconds: actualDurationSeconds,
            plannedPercentage: plannedPercentage,
            titleSnapshot: block.title,
            originKind: block.kind,
            routineIDSnapshot: block.routineOccurrence?.routineIDSnapshot,
            projectStepIDSnapshot: block.semanticWorkItemID,
            lifeAreaIDSnapshot: block.semanticLifeArea?.id,
            categoryIDSnapshot: block.activityCategory?.id,
            plannedStartSnapshot: block.plannedStart,
            plannedEndSnapshot: block.plannedEnd,
            durationVariant: block.routineOccurrence?.durationVariant,
            finalizedAt: finalizedAt,
            supersedesRecordID: supersedesRecordID,
            scheduledBlock: block,
            createdAt: date
        )
    }

    private func makeReplacementRecord(
        from original: ExecutionRecord,
        values: ReplacementValues,
        at date: Date
    ) -> ExecutionRecord {
        ExecutionRecord(
            executionState: values.state,
            source: values.source,
            scheduledBlockIDSnapshot: original.scheduledBlockIDSnapshot,
            actualStart: values.actualStart,
            actualEnd: values.actualEnd,
            actualDurationSeconds: values.durationSeconds,
            plannedPercentage: values.percentage,
            titleSnapshot: original.titleSnapshot,
            originKind: original.originKind,
            routineIDSnapshot: original.routineIDSnapshot,
            projectStepIDSnapshot: original.projectStepIDSnapshot,
            lifeAreaIDSnapshot: original.lifeAreaIDSnapshot,
            categoryIDSnapshot: original.categoryIDSnapshot,
            plannedStartSnapshot: original.plannedStartSnapshot,
            plannedEndSnapshot: original.plannedEndSnapshot,
            durationVariant: original.durationVariant,
            finalizedAt: date,
            supersedesRecordID: original.id,
            scheduledBlock: original.scheduledBlock,
            createdAt: date
        )
    }

    private func requireNoActiveExecution(for block: ScheduledBlock) throws {
        guard let current = try currentExecutionRecord(forBlockID: block.id) else {
            return
        }
        if current.executionState == .inProgress {
            throw ScheduleServiceError.scheduleBlockHasActiveExecution(block.id)
        }
    }

    private func requireCurrentInProgressTimer(_ record: ExecutionRecord) throws {
        guard record.voidedAt == nil else {
            throw ExecutionServiceError.executionRecordIsVoided(record.id)
        }
        guard record.executionState == .inProgress else {
            throw ExecutionServiceError.executionRecordMustBeInProgress(record.id)
        }
        guard record.source == .exactTimer else {
            throw ExecutionServiceError.executionRecordMustUseExactTimer(record.id)
        }
    }

    private func requireExecutionVersion(_ record: ExecutionRecord, expected: Date) throws {
        guard record.updatedAt == expected else {
            throw ExecutionServiceError.staleExecutionRecord(record.id)
        }
    }

    private func exactlyOneOpenSession(in record: ExecutionRecord) throws -> ExecutionSession {
        let open = openSessions(in: record)
        guard open.count == 1 else {
            if open.count > 1 {
                throw ExecutionServiceError.multipleOpenTimerSessions(record.id)
            }
            throw ExecutionServiceError.timerSessionNotFound(record.id)
        }
        return open[0]
    }

    private func sessions(in record: ExecutionRecord) -> [ExecutionSession] {
        (record.sessions ?? []).sorted {
            if $0.startedAt != $1.startedAt {
                return $0.startedAt < $1.startedAt
            }
            if $0.createdAt != $1.createdAt {
                return $0.createdAt < $1.createdAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private func openSessions(in record: ExecutionRecord) -> [ExecutionSession] {
        sessions(in: record).filter { $0.endedAt == nil }
    }

    private func closedDuration(in record: ExecutionRecord) -> Int {
        sessions(in: record)
            .filter { $0.endedAt != nil }
            .reduce(0) { $0 + $1.durationSeconds }
    }

    private func openSessions(forDeviceID deviceID: String) throws -> [ExecutionSession] {
        let descriptor = FetchDescriptor<ExecutionSession>(
            predicate: #Predicate<ExecutionSession> {
                $0.endedAt == nil && $0.deviceID == deviceID
            }
        )
        return try modelContext.fetch(descriptor)
    }

    private func requireNoOpenTimer(forDeviceID deviceID: String) throws {
        let open = try openSessions(forDeviceID: deviceID)
        guard open.count <= 1 else {
            throw ExecutionServiceError.multipleOpenTimersForDevice(deviceID)
        }
        guard open.isEmpty else {
            throw ExecutionServiceError.openTimerAlreadyExistsForDevice(deviceID)
        }
    }

    private func executionRecords(forBlockID blockID: UUID) throws -> [ExecutionRecord] {
        let descriptor = FetchDescriptor<ExecutionRecord>(
            predicate: #Predicate<ExecutionRecord> {
                $0.scheduledBlockIDSnapshot == blockID
            }
        )
        return try modelContext.fetch(descriptor)
    }

    private func currentExecutionRecord(forBlockID blockID: UUID) throws -> ExecutionRecord? {
        let current = try executionRecords(forBlockID: blockID).filter { $0.voidedAt == nil }
        guard current.count <= 1 else {
            throw ExecutionServiceError.multipleCurrentExecutionRecords(blockID)
        }
        if let record = current.first {
            _ = try executionSnapshot(for: record)
        }
        return current.first
    }

    private func fetchExecutionRecordModel(id: UUID) throws -> ExecutionRecord {
        var descriptor = FetchDescriptor<ExecutionRecord>(
            predicate: #Predicate<ExecutionRecord> { $0.id == id }
        )
        descriptor.fetchLimit = 1
        guard let record = try modelContext.fetch(descriptor).first else {
            throw ExecutionServiceError.executionRecordNotFound(id)
        }
        return record
    }

    private func stableExecutionOrder(_ records: [ExecutionRecord]) -> [ExecutionRecord] {
        records.sorted {
            if $0.createdAt != $1.createdAt {
                return $0.createdAt < $1.createdAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    func executionSnapshot(
        for record: ExecutionRecord
    ) throws -> ExecutionRecordSnapshot {
        do {
            try validateStoredExecution(record)
            return ExecutionRecordSnapshot(
                id: record.id,
                executionState: record.executionState,
                source: record.source,
                scheduledBlockID: record.scheduledBlock?.id,
                scheduledBlockIDSnapshot: record.scheduledBlockIDSnapshot,
                actualStart: record.actualStart,
                actualEnd: record.actualEnd,
                actualDurationSeconds: record.actualDurationSeconds,
                plannedPercentage: record.plannedPercentage,
                titleSnapshot: record.titleSnapshot,
                originKind: record.originKind,
                routineIDSnapshot: record.routineIDSnapshot,
                projectStepIDSnapshot: record.projectStepIDSnapshot,
                lifeAreaIDSnapshot: record.lifeAreaIDSnapshot,
                categoryIDSnapshot: record.categoryIDSnapshot,
                plannedStartSnapshot: record.plannedStartSnapshot,
                plannedEndSnapshot: record.plannedEndSnapshot,
                durationVariant: record.durationVariant,
                finalizedAt: record.finalizedAt,
                voidedAt: record.voidedAt,
                supersedesRecordID: record.supersedesRecordID,
                sessions: try sessions(in: record).map(sessionSnapshot),
                createdAt: record.createdAt,
                updatedAt: record.updatedAt
            )
        } catch let error as ExecutionServiceError {
            AppLogger.schedule.error(
                "ExecutionRecord corruption id=\(record.id.uuidString, privacy: .public) error=\(String(describing: error), privacy: .public)"
            )
            throw error
        }
    }

    private func sessionSnapshot(
        for session: ExecutionSession
    ) throws -> ExecutionSessionSnapshot {
        try validateStoredSession(session)
        return ExecutionSessionSnapshot(
            id: session.id,
            startedAt: session.startedAt,
            endedAt: session.endedAt,
            durationSeconds: session.durationSeconds,
            source: session.source,
            deviceID: session.deviceID,
            createdAt: session.createdAt,
            updatedAt: session.updatedAt
        )
    }

    private func validateStoredSession(_ session: ExecutionSession) throws {
        guard session.source == .exactTimer,
              session.durationSeconds >= 0,
              let deviceID = session.deviceID,
              (try? ExecutionValueValidator.normalizedDeviceID(deviceID)) == deviceID,
              session.record != nil else {
            throw ExecutionServiceError.executionSessionIsCorrupted(session.id)
        }
        if let endedAt = session.endedAt {
            guard endedAt >= session.startedAt,
                  ExecutionValueValidator.wholeSecondsUnchecked(
                    from: session.startedAt,
                    to: endedAt
                  ) == session.durationSeconds else {
                throw ExecutionServiceError.executionSessionIsCorrupted(session.id)
            }
        } else if session.durationSeconds != 0 {
            throw ExecutionServiceError.executionSessionIsCorrupted(session.id)
        }
    }

    private func validateStoredExecution(_ record: ExecutionRecord) throws {
        let normalizedTitle = record.titleSnapshot.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !normalizedTitle.isEmpty,
              record.actualDurationSeconds.map({ $0 >= 0 }) ?? true,
              record.plannedPercentage.map({ $0.isFinite && (0...1).contains($0) }) ?? true else {
            throw ExecutionServiceError.executionValueIsCorrupted(record.id)
        }
        if let start = record.actualStart, let end = record.actualEnd, start > end {
            throw ExecutionServiceError.executionValueIsCorrupted(record.id)
        }
        if let voidedAt = record.voidedAt {
            guard let finalizedAt = record.finalizedAt, voidedAt >= finalizedAt else {
                throw ExecutionServiceError.executionValueIsCorrupted(record.id)
            }
        }
        let plannedSnapshots = try requiredPlanningSnapshots(for: record)

        let recordSessions = sessions(in: record)
        for session in recordSessions {
            guard session.record?.id == record.id else {
                throw ExecutionServiceError.executionSessionIsCorrupted(session.id)
            }
            try validateStoredSession(session)
        }
        let open = recordSessions.filter { $0.endedAt == nil }
        guard open.count <= 1 else {
            throw ExecutionServiceError.multipleOpenTimerSessions(record.id)
        }

        switch record.source {
        case .exactTimer:
            guard !recordSessions.isEmpty, record.plannedPercentage == nil else {
                throw ExecutionServiceError.executionSourceStateIsCorrupted(record.id)
            }
            try validateExactTimerTimeline(record, sessions: recordSessions)
            let total = closedDuration(in: record)
            guard record.actualDurationSeconds == total else {
                throw ExecutionServiceError.executionDurationIsCorrupted(record.id)
            }
            if record.executionState == .inProgress {
                guard record.finalizedAt == nil else {
                    throw ExecutionServiceError.executionSourceStateIsCorrupted(record.id)
                }
            } else {
                guard record.executionState == .completed || record.executionState == .partial,
                      record.finalizedAt != nil else {
                    throw ExecutionServiceError.executionSourceStateIsCorrupted(record.id)
                }
                guard open.isEmpty else {
                    throw ExecutionServiceError.finalizedRecordHasOpenSession(record.id)
                }
            }
        case .manualDuration:
            guard recordSessions.isEmpty else {
                throw ExecutionServiceError.nonTimerRecordHasSessions(record.id)
            }
            guard record.plannedPercentage == nil,
                  record.finalizedAt != nil,
                  record.executionState != .inProgress else {
                throw ExecutionServiceError.executionSourceStateIsCorrupted(record.id)
            }
            try validateStoredFinalDuration(record)
            switch (record.actualStart, record.actualEnd) {
            case (nil, nil), (_?, _?):
                break
            default:
                throw ExecutionServiceError.executionValueIsCorrupted(record.id)
            }
        case .plannedPercentageEstimate:
            guard recordSessions.isEmpty else {
                throw ExecutionServiceError.nonTimerRecordHasSessions(record.id)
            }
            guard let percentage = record.plannedPercentage,
                  record.finalizedAt != nil,
                  record.executionState != .inProgress else {
                throw ExecutionServiceError.executionSourceStateIsCorrupted(record.id)
            }
            let values = try ExecutionValueValidator.percentageValues(
                percentage: percentage,
                plannedStart: plannedSnapshots.start,
                plannedEnd: plannedSnapshots.end
            )
            guard record.executionState == values.state,
                  record.actualDurationSeconds == values.durationSeconds else {
                throw ExecutionServiceError.executionDurationIsCorrupted(record.id)
            }
        case .importedFixedEventAttendance:
            guard recordSessions.isEmpty else {
                throw ExecutionServiceError.nonTimerRecordHasSessions(record.id)
            }
            guard record.finalizedAt != nil,
                  record.originKind == .appleFixed,
                  record.plannedPercentage == nil,
                  record.executionState == .completed || record.executionState == .notDone else {
                throw ExecutionServiceError.executionSourceStateIsCorrupted(record.id)
            }
            if record.executionState == .notDone {
                guard record.actualDurationSeconds == 0 else {
                    throw ExecutionServiceError.executionDurationIsCorrupted(record.id)
                }
            } else if let block = record.scheduledBlock {
                if block.isAllDay || block.timeSemantics == .allDay {
                    guard record.actualDurationSeconds == nil else {
                        throw ExecutionServiceError.executionDurationIsCorrupted(record.id)
                    }
                } else {
                    let plannedDuration = ExecutionValueValidator.wholeSecondsUnchecked(
                        from: plannedSnapshots.start,
                        to: plannedSnapshots.end
                    )
                    guard record.actualDurationSeconds == plannedDuration else {
                        throw ExecutionServiceError.executionDurationIsCorrupted(record.id)
                    }
                }
            }
        case .unknown:
            throw ExecutionServiceError.executionSourceStateIsCorrupted(record.id)
        }
    }

    private func requiredPlanningSnapshots(
        for record: ExecutionRecord
    ) throws -> (blockID: UUID, start: Date, end: Date) {
        guard let blockID = record.scheduledBlockIDSnapshot else {
            throw ExecutionServiceError.missingScheduledBlockIDSnapshot(record.id)
        }
        guard let start = record.plannedStartSnapshot else {
            throw ExecutionServiceError.missingPlannedStartSnapshot(record.id)
        }
        guard let end = record.plannedEndSnapshot else {
            throw ExecutionServiceError.missingPlannedEndSnapshot(record.id)
        }
        guard start < end else {
            throw ExecutionServiceError.invalidPlannedSnapshotRange(record.id)
        }
        return (blockID, start, end)
    }

    private func validateExactTimerTimeline(
        _ record: ExecutionRecord,
        sessions recordSessions: [ExecutionSession]
    ) throws {
        guard let first = recordSessions.first,
              record.actualStart == first.startedAt else {
            throw ExecutionServiceError.executionActualStartIsCorrupted(record.id)
        }

        for index in recordSessions.indices {
            let session = recordSessions[index]
            if session.endedAt == nil {
                guard index == recordSessions.index(before: recordSessions.endIndex) else {
                    throw ExecutionServiceError.openExecutionSessionMustBeLast(record.id)
                }
                continue
            }
            guard index < recordSessions.index(before: recordSessions.endIndex) else {
                continue
            }
            let next = recordSessions[recordSessions.index(after: index)]
            if let endedAt = session.endedAt, next.startedAt < endedAt {
                throw ExecutionServiceError.executionSessionsOverlap(record.id)
            }
        }

        let latestClosedEnd = recordSessions.compactMap(\.endedAt).max()
        guard record.actualEnd == latestClosedEnd else {
            throw ExecutionServiceError.executionActualEndIsCorrupted(record.id)
        }
    }

    private func validateStoredFinalDuration(_ record: ExecutionRecord) throws {
        switch record.executionState {
        case .completed, .partial:
            guard let duration = record.actualDurationSeconds, duration > 0 else {
                throw ExecutionServiceError.executionDurationIsCorrupted(record.id)
            }
        case .notDone:
            guard record.actualDurationSeconds == 0 else {
                throw ExecutionServiceError.executionDurationIsCorrupted(record.id)
            }
        case .inProgress:
            throw ExecutionServiceError.executionSourceStateIsCorrupted(record.id)
        }
    }

    private func executionSessionTrustDraft(
        operation: PlanningTrustMutationOperation,
        session: ExecutionSession,
        record: ExecutionRecord,
        beforeStart: Date?,
        beforeEnd: Date?,
        afterStart: Date?,
        afterEnd: Date?,
        observedDurationSeconds: Int,
        at date: Date
    ) -> PlanningTrustEventDraft {
        PlanningTrustEventDraft(
            payload: .executionSession(PlanningTrustExecutionSessionPayload(
                operation: operation,
                sessionID: session.id,
                recordID: record.id,
                blockID: record.scheduledBlockIDSnapshot,
                source: PlanningTrustBuilder.executionSource(record),
                beforeStart: beforeStart,
                beforeEnd: beforeEnd,
                afterStart: afterStart,
                afterEnd: afterEnd,
                observedDurationSeconds: observedDurationSeconds
            )),
            consentBoundary: .executionAction,
            occurredAt: date,
            correlationKind: .executionSession,
            correlationID: session.id.uuidString
        )
    }

    func executionOutcomeTrustDraft(
        operation: PlanningTrustMutationOperation,
        originRaw: String,
        before: PlanningTrustExecutionOutcomeState?,
        after: ExecutionRecord,
        confirmationFingerprint: String? = nil,
        observationFingerprint: String? = nil,
        revisionBinding: PlanningTrustRevisionBinding? = nil,
        at date: Date
    ) -> PlanningTrustEventDraft {
        PlanningTrustEventDraft(
            payload: .executionOutcome(PlanningTrustExecutionOutcomePayload(
                operation: operation,
                recordID: after.id,
                blockID: after.scheduledBlockIDSnapshot,
                source: PlanningTrustBuilder.executionSource(after),
                originRaw: originRaw,
                beforeEvidenceRaw: before?.evidenceRaw,
                beforeStateRaw: before?.stateRaw,
                afterStateRaw: after.executionState.rawValue,
                beforeStart: before?.start,
                beforeEnd: before?.end,
                beforeDurationSeconds: before?.durationSeconds,
                afterEvidenceRaw: after.source.rawValue,
                afterStart: after.actualStart,
                afterEnd: after.actualEnd,
                afterDurationSeconds: after.actualDurationSeconds,
                confirmationFingerprint: confirmationFingerprint,
                observationFingerprint: observationFingerprint
            )),
            consentBoundary: .executionAction,
            occurredAt: date,
            revisionBinding: revisionBinding,
            correlationKind: .executionRecord,
            correlationID: after.id.uuidString
        )
    }

    /// A record taken back: its outcome before, and none after.
    private func executionClearedTrustDraft(
        _ record: ExecutionRecord,
        before: PlanningTrustExecutionOutcomeState,
        at date: Date
    ) -> PlanningTrustEventDraft {
        PlanningTrustEventDraft(
            payload: .executionOutcome(PlanningTrustExecutionOutcomePayload(
                operation: .clear,
                recordID: record.id,
                blockID: record.scheduledBlockIDSnapshot,
                source: PlanningTrustBuilder.executionSource(record),
                originRaw: "correction",
                beforeEvidenceRaw: before.evidenceRaw,
                beforeStateRaw: before.stateRaw,
                afterStateRaw: PlanningTrustExecutionOutcomePayload.noRecordStateRaw,
                beforeStart: before.start,
                beforeEnd: before.end,
                beforeDurationSeconds: before.durationSeconds,
                afterEvidenceRaw: before.evidenceRaw,
                afterStart: nil,
                afterEnd: nil,
                afterDurationSeconds: nil,
                confirmationFingerprint: nil,
                observationFingerprint: nil
            )),
            consentBoundary: .executionAction,
            occurredAt: date,
            revisionBinding: nil,
            correlationKind: .executionRecord,
            correlationID: record.id.uuidString
        )
    }

    private func saveExecutionOrRollback(
        trustDraft: PlanningTrustEventDraft? = nil
    ) throws {
        do {
            if let trustDraft {
                try insertTrustEvent(draft: trustDraft)
            }
            try beforeSave?()
            try operationalGate.withWriteAccess {
                try modelContext.save()
            }
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            AppLogger.schedule.error(
                "Execution persistence save failed: \(String(describing: error), privacy: .public)"
            )
            throw ExecutionServiceError.persistenceFailure
        }
    }
}
