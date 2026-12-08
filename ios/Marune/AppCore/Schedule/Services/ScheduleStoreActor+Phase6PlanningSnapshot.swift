import Foundation
import SwiftData

extension ScheduleStoreActor: PlanningSnapshotSourceReading {
    func readPlanningSnapshotSource(
        request: PlanningSnapshotReadRequest
    ) async throws -> PlanningSnapshotSource {
        try phase6PlanningSnapshotSource(request: request)
    }

    /// Synchronous actor-isolated projection used by the Phase 6G CAS writer.
    /// Keeping this non-suspending prevents actor reentrancy between revision
    /// comparison and the atomic mutation transaction.
    func phase6PlanningSnapshotSource(
        request: PlanningSnapshotReadRequest
    ) throws -> PlanningSnapshotSource {
        guard request.entityLimit > 0,
              request.horizon.start <= request.now,
              request.now < request.horizon.end,
              request.evidenceStart <= request.now else {
            throw PlanningError.invalidSnapshotHorizon
        }

        let lifeAreas = try phase6LifeAreas(limit: request.entityLimit)
        let activityCategories = try phase6ActivityCategories(limit: request.entityLimit)
        let awake = try planningAwakeItems(request: request)
        let projects = try phase6Projects(request: request, awake: awake.projects)
        // Read before the standalone tasks: an 일정 one of these records names is read too, so leaving
        // out the 일정 outside the window drops no record below.
        let records = try phase6Executions(request: request)
        let standalone = try planningStandaloneWorkItems(
            overlapping: request.horizon.start,
            request.horizon.end,
            named: Set(records.compactMap(\.workItemIDSnapshot)),
            limit: request.entityLimit
        )
        let standaloneWorkItems = standalone.items
        let projectedWorkItems = projects.flatMap { $0.steps ?? [] }
            + standaloneWorkItems
        guard Set(projectedWorkItems.map(\.id)).count == projectedWorkItems.count else {
            throw PlanningError.inconsistentSnapshot("duplicateWorkItemID")
        }
        guard projectedWorkItems.allSatisfy(\.hasValidPersistedStatus) else {
            throw PlanningError.inconsistentSnapshot("invalidWorkItemStatus")
        }
        guard projectedWorkItems.allSatisfy(\.hasValidPersistedDeadline) else {
            throw PlanningError.inconsistentSnapshot("invalidWorkItemDeadline")
        }
        guard projectedWorkItems.allSatisfy({
            (try? WorkItemDomainValidator.validate($0)) != nil
        }) else {
            throw PlanningError.inconsistentSnapshot("invalidWorkItemDomain")
        }
        let routineRead = try phase6Routines(limit: request.entityLimit, awake: awake.routines)
        let routines = routineRead.values
        let recurringPatterns = try phase6RecurringTimePatterns(limit: request.entityLimit)
        let projectIDs = Set(projects.map(\.id))
        let stepIDs = Set(projects.flatMap { ($0.steps ?? []).map(\.id) })
            .union(standaloneWorkItems.map(\.id))
        // An 일정 that + 일정 made is no 할 일, so no goal names it (2026-11-23).
        let eligibleIntentStepIDs = Set(projects.flatMap { project in
            (project.steps ?? []).compactMap { step in
                step.status.isRemaining && !step.isScheduleEntry ? step.id : nil
            }
        })
        let eligibleIntentWorkItemIDs = Set(standaloneWorkItems.compactMap { item in
            item.status.isRemaining && !standalone.scheduleEntryIDs.contains(item.id) ? item.id : nil
        }).union(eligibleIntentStepIDs)
        let routineIDs = Set(routines.map(\.id))
        let lifeAreaIDs = Set(lifeAreas.map(\.id))
        // An item read because its value for this week wakes it rests by default: that value
        // applies to it, and a stored default of its own does not (S6 keeps one for when its
        // project is back).
        let wokenFromRest = Set(routineRead.wokenFromRest.map { CommitmentSource.routine(routineID: $0) })
            .union(projects.compactMap { project in
                awake.projects.contains(project.id) && !project.classification.isInWeeklyPlan
                    ? .project(projectID: project.id) : nil
            })
        let persistedIntents = try phase7ApplicableConfirmedIntents(
            request: request,
            activeLifeAreaIDs: lifeAreaIDs,
            activeProjectIDs: projectIDs,
            activeStepIDs: eligibleIntentStepIDs,
            activeWorkItemIDs: eligibleIntentWorkItemIDs,
            activeRoutineIDs: routineIDs
        ).filter { $0.scope != .persistent || !wokenFromRest.contains($0.commitmentSource) }
        let executions = records.filter { record in
            record.executionState == .inProgress
                || record.projectStepIDSnapshot.map(stepIDs.contains) == true
                || record.routineIDSnapshot.map(routineIDs.contains) == true
        }
        let partialRecordTaskIDs = try planningPartialRecordWorkItemIDs(limit: request.entityLimit)
        let donePieceTaskIDs = try planningDonePieceWorkItemIDs(
            estimates: Dictionary(projectedWorkItems.compactMap { item in
                item.estimatedMinutes.map { (item.id, $0) }
            }) { first, _ in first },
            limit: request.entityLimit
        )
        let recordedSinceRemaining = try planningRecordedSinceRemaining(
            persistedIntents,
            limit: request.entityLimit
        )
        let activeBlocks = executions.compactMap { record -> ScheduledBlock? in
            guard record.executionState == .inProgress
                    || (record.sessions ?? []).contains(where: { $0.endedAt == nil }) else {
                return nil
            }
            return record.scheduledBlock
        }
        let blocks = try phase6Blocks(
            horizon: request.horizon,
            activeBlocks: activeBlocks,
            limit: request.entityLimit
        )

        let lifeAreaSnapshots = lifeAreas.map {
            PlanningSnapshotLifeArea(id: $0.id, sortOrder: $0.sortOrder)
        }
        let activityCategorySnapshots = activityCategories.compactMap { category in
            category.lifeArea.map {
                PlanningSnapshotActivityCategory(
                    id: category.id,
                    lifeAreaID: $0.id
                )
            }
        }
        let projectSnapshots = projects.map { project in
            PlanningSnapshotProject(
                id: project.id,
                status: project.status,
                pace: project.paceState,
                sortOrder: project.sortOrder,
                deadline: project.deadline,
                lifeAreaID: project.lifeArea?.id
            )
        }
        let stepSnapshots = projects.flatMap { project in
            (project.steps ?? []).map { step in
                PlanningSnapshotProjectStep(
                    id: step.id,
                    projectID: project.id,
                    status: step.status,
                    estimatedMinutes: step.estimatedMinutes,
                    isCritical: step.isCritical,
                    sortOrder: step.sortOrder,
                    completedAt: step.completedAt,
                    deadline: step.deadline,
                    isScheduleEntry: step.isScheduleEntry,
                    hasPartialRecord: partialRecordTaskIDs.contains(step.id),
                    hasDonePiece: donePieceTaskIDs.contains(step.id),
                    recordedSinceRemaining: recordedSinceRemaining[step.id, default: 0]
                )
            }
        }
        let standaloneSnapshots = standaloneWorkItems.compactMap { item -> PlanningSnapshotStandaloneWorkItem? in
            guard let areaID = item.standaloneLifeArea?.id else { return nil }
            return PlanningSnapshotStandaloneWorkItem(
                id: item.id,
                lifeAreaID: areaID,
                status: item.status,
                estimatedMinutes: item.estimatedMinutes,
                isCritical: item.isCritical,
                sortOrder: item.sortOrder,
                completedAt: item.completedAt,
                deadline: item.deadline,
                isScheduleEntry: standalone.scheduleEntryIDs.contains(item.id),
                hasPartialRecord: partialRecordTaskIDs.contains(item.id),
                hasDonePiece: donePieceTaskIDs.contains(item.id),
                recordedSinceRemaining: recordedSinceRemaining[item.id, default: 0]
            )
        }
        let routineSnapshots = routines.map { routine in
            PlanningSnapshotRoutine(
                id: routine.id,
                pace: routine.paceState,
                normalMinutes: routine.normalMinutes,
                reducedMinutes: routine.reducedMinutes,
                minimumMinutes: routine.minimumMinutes,
                targetOccurrencesPerWeek: routine.targetOccurrencesPerWeek,
                sortOrder: routine.sortOrder,
                lifeAreaID: routine.lifeArea?.id,
                activityCategoryID: routine.activityCategory?.id,
                createdAt: routine.createdAt
            )
        }
        let blockSnapshots = blocks.map(Self.phase6BlockSnapshot)
        let executionSnapshots = executions.map(Self.phase6ExecutionSnapshot).sorted {
            $0.id.uuidString < $1.id.uuidString
        }
        let blockIDs = Set(blocks.map(\.id))
        let externalSnapshots = blocks.compactMap { block -> PlanningSnapshotExternalEvent? in
            guard let link = block.externalEventLink,
                  blockIDs.contains(block.id) else { return nil }
            return PlanningSnapshotExternalEvent(
                id: link.id,
                scheduledBlockID: block.id,
                provider: link.provider,
                acceptedContentHash: link.acceptedContentHash,
                sourceFingerprint: link.sourceFingerprint,
                calendarFingerprint: link.calendarFingerprint,
                isDetachedOccurrence: link.isDetachedOccurrence,
                sourceMissingAt: link.sourceMissingAt,
                detachedAt: link.detachedAt
            )
        }

        guard lifeAreaSnapshots.count <= request.entityLimit,
              activityCategorySnapshots.count <= request.entityLimit,
              projectSnapshots.count <= request.entityLimit,
              stepSnapshots.count <= request.entityLimit,
              standaloneSnapshots.count == standaloneWorkItems.count,
              standaloneSnapshots.count <= request.entityLimit,
              routineSnapshots.count <= request.entityLimit,
              blockSnapshots.count <= request.entityLimit,
              executionSnapshots.count <= request.entityLimit,
              externalSnapshots.count <= request.entityLimit,
              recurringPatterns.count <= request.entityLimit,
              projectIDs.count == projectSnapshots.count else {
            throw PlanningFoundationError.inconsistentRealitySnapshot
        }

        return PlanningSnapshotSource(
            lifeAreas: lifeAreaSnapshots,
            activityCategories: activityCategorySnapshots,
            projects: projectSnapshots,
            projectSteps: stepSnapshots,
            standaloneWorkItems: standaloneSnapshots,
            routines: routineSnapshots,
            scheduledBlocks: blockSnapshots,
            executions: executionSnapshots,
            externalEvents: externalSnapshots,
            recurringTimePatterns: try recurringPatterns.map { try $0.value() },
            persistedIntents: persistedIntents
        )
    }

    private func phase6LifeAreas(limit: Int) throws -> [LifeArea] {
        var descriptor = FetchDescriptor<LifeArea>(
            predicate: #Predicate<LifeArea> { $0.archivedAt == nil },
            sortBy: [SortDescriptor(\.id)]
        )
        descriptor.fetchLimit = limit + 1
        let values = try modelContext.fetch(descriptor)
        guard values.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .lifeAreas,
                limit: limit
            )
        }
        return values
    }

    private func phase6ActivityCategories(limit: Int) throws -> [ActivityCategory] {
        var descriptor = FetchDescriptor<ActivityCategory>(
            predicate: #Predicate<ActivityCategory> { $0.archivedAt == nil },
            sortBy: [SortDescriptor(\.id)]
        )
        descriptor.fetchLimit = limit + 1
        let values = try modelContext.fetch(descriptor)
        guard values.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .activityCategories,
                limit: limit
            )
        }
        return values
    }

    private func phase6RecurringTimePatterns(limit: Int) throws -> [RecurringTimePattern] {
        var descriptor = FetchDescriptor<RecurringTimePattern>(
            sortBy: [SortDescriptor(\.id)]
        )
        descriptor.fetchLimit = limit + 1
        let values = try modelContext.fetch(descriptor)
        guard values.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .recurringTimePatterns,
                limit: limit
            )
        }
        return values
    }

    /// The projects planning reads: 집중 and 유지, the one an explicit 시간 잡기 names, and a 보류 one
    /// in `awake`, which its value for this week wakes (step 1 S8). Each counts toward the limit.
    private func phase6Projects(
        request: PlanningSnapshotReadRequest,
        awake: Set<UUID>
    ) throws -> [Project] {
        let requestedProjectID = request.workItemRequest?.source.projectID
        var descriptor: FetchDescriptor<Project>
        if let requestedProjectID {
            // 집중 and 유지 are always read (active and not dormant, as below). The project an
            // explicit 시간 잡기 names is read too unless it is 완료, so an item of a 보류 project can
            // still be given time. These raw strings are `ProjectClassification` written out for
            // the predicate, which cannot call it.
            descriptor = FetchDescriptor<Project>(
                predicate: #Predicate<Project> {
                    $0.archivedAt == nil
                        && (($0.statusRaw == "active" && $0.paceStateRaw != "dormant")
                            || ($0.id == requestedProjectID && $0.statusRaw != "completed"))
                }
            )
        } else {
            descriptor = FetchDescriptor<Project>(
                predicate: #Predicate<Project> {
                    $0.archivedAt == nil
                        && $0.statusRaw == "active"
                        && $0.paceStateRaw != "dormant"
                }
            )
        }
        descriptor.fetchLimit = request.entityLimit + 1
        var values = try modelContext.fetch(descriptor)
        guard values.count <= request.entityLimit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .projects,
                limit: request.entityLimit
            )
        }
        let woken = Array(awake.subtracting(values.map(\.id)))
        if !woken.isEmpty {
            // As the predicates above, "completed" is `ProjectClassification.completed` written out.
            var wokenDescriptor = FetchDescriptor<Project>(
                predicate: #Predicate<Project> {
                    $0.archivedAt == nil && $0.statusRaw != "completed" && woken.contains($0.id)
                }
            )
            wokenDescriptor.fetchLimit = request.entityLimit + 1
            values += try modelContext.fetch(wokenDescriptor)
            guard values.count <= request.entityLimit else {
                throw PlanningFoundationError.planningRealityLimitExceeded(
                    entity: .projects,
                    limit: request.entityLimit
                )
            }
        }
        return values
    }

    /// The routines weekly planning takes: active, not dormant, and not resting with a 보류, 완료, or
    /// archived project (2026-11-21), and a dormant or resting one in `awake`, which its value for
    /// this week wakes (step 1 S8); `wokenFromRest` names those. A routine left out gets nothing.
    /// Each read routine counts toward the limit.
    private func phase6Routines(
        limit: Int,
        awake: Set<UUID>
    ) throws -> (values: [Routine], wokenFromRest: Set<UUID>) {
        var descriptor = FetchDescriptor<Routine>(
            predicate: #Predicate<Routine> {
                $0.archivedAt == nil && $0.paceStateRaw != "dormant"
            }
        )
        descriptor.fetchLimit = limit + 1
        let values = try modelContext.fetch(descriptor)
        guard values.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .routines,
                limit: limit
            )
        }
        let resting = try planningRestingProjectIDs()
        var wokenFromRest = Set<UUID>()
        var routines = values.filter { routine in
            guard routine.projectID.map(resting.contains) == true else { return true }
            guard awake.contains(routine.id) else { return false }
            wokenFromRest.insert(routine.id)
            return true
        }
        let woken = Array(awake)
        if !woken.isEmpty {
            var dormantDescriptor = FetchDescriptor<Routine>(
                predicate: #Predicate<Routine> {
                    $0.archivedAt == nil && $0.paceStateRaw == "dormant" && woken.contains($0.id)
                }
            )
            dormantDescriptor.fetchLimit = limit + 1
            let dormant = try modelContext.fetch(dormantDescriptor)
            routines += dormant
            wokenFromRest.formUnion(dormant.map(\.id))
            guard routines.count <= limit else {
                throw PlanningFoundationError.planningRealityLimitExceeded(
                    entity: .routines,
                    limit: limit
                )
            }
        }
        return (routines, wokenFromRest)
    }

    /// The items at 쉼 by default that their value for this week wakes (step 1 S8): of each routine
    /// that is not archived and project that is not archived or 완료, the value for this week that
    /// applies at `request.now`, read as every planning read reads rows
    /// (`phase7ApplicableConfirmedIntents`: current, counted only in the Monday week it starts in,
    /// and the one confirmed last where two overlap), when it gives a level other than 쉼
    /// (`WeeklyLevelResolver.wakesFromRest`). Defaults and the rows of other items stay inert here,
    /// as in the planning read. The IDs can name an item that is not at rest; the reads that use
    /// them take only the ones at rest.
    func planningAwakeItems(
        request: PlanningSnapshotReadRequest
    ) throws -> (routines: Set<UUID>, projects: Set<UUID>) {
        var routines = Set<UUID>()
        var projects = Set<UUID>()
        let values = try phase7ApplicableConfirmedIntents(request: request) { source, scope in
            guard case .horizonOverride = scope else { return false }
            switch source {
            case .routine(let id):
                var descriptor = FetchDescriptor<Routine>(
                    predicate: #Predicate { $0.id == id && $0.archivedAt == nil }
                )
                descriptor.fetchLimit = 1
                return try modelContext.fetchCount(descriptor) > 0
            case .project(let id):
                var descriptor = FetchDescriptor<Project>(
                    predicate: #Predicate { $0.id == id && $0.archivedAt == nil && $0.statusRaw != "completed" }
                )
                descriptor.fetchLimit = 1
                return try modelContext.fetchCount(descriptor) > 0
            case .lifeArea, .projectStep, .workItem, .explicit:
                return false
            }
        }
        for value in values where WeeklyLevelResolver.wakesFromRest(value) {
            switch value.commitmentSource {
            case .routine(let id): routines.insert(id)
            case .project(let id): projects.insert(id)
            case .lifeArea, .projectStep, .workItem, .explicit: break
            }
        }
        return (routines, projects)
    }

    /// The standalone tasks a planning read takes (the copy-once plan, slice 4c): every 할 일, and an
    /// 일정 only when one of its blocks overlaps `start ..< end`, as the read's blocks do, or `named`
    /// holds it. A copied year of Apple Calendar is thousands of 일정 that no read uses outside its
    /// window, so they are neither read nor counted toward the limit. Each fetch decides which items
    /// are 일정 by the rule of `WorkItem.isScheduleEntry` (a work block made at the item's own
    /// `createdAt`), so no item's blocks are read one by one. Returns the items, 할 일 first, with the
    /// IDs of the 일정 among them.
    func planningStandaloneWorkItems(
        overlapping start: Date,
        _ end: Date,
        named: Set<UUID> = [],
        limit: Int
    ) throws -> (items: [WorkItem], scheduleEntryIDs: Set<UUID>) {
        var taskDescriptor = FetchDescriptor<WorkItem>(
            predicate: #Predicate<WorkItem> { item in
                item.project == nil
                    && item.standaloneLifeArea?.archivedAt == nil
                    && !(item.workBlocks.flatMap { details in
                        details.contains { $0.createdAt == item.createdAt }
                    } ?? false)
            }
        )
        taskDescriptor.fetchLimit = limit + 1
        let tasks = try modelContext.fetch(taskDescriptor)
        guard tasks.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(entity: .workItems, limit: limit)
        }
        let namedIDs = Array(named)
        let noStart = Date.distantFuture
        let noEnd = Date.distantPast
        var entryDescriptor = FetchDescriptor<WorkItem>(
            predicate: #Predicate<WorkItem> { item in
                item.project == nil
                    && item.standaloneLifeArea?.archivedAt == nil
                    && (item.workBlocks.flatMap { details in
                        details.contains { $0.createdAt == item.createdAt }
                    } ?? false)
                    && (namedIDs.contains(item.id)
                        || (item.workBlocks.flatMap { details in
                            details.contains { detail in
                                (detail.scheduledBlock?.plannedStart ?? noStart) < end
                                    && (detail.scheduledBlock?.plannedEnd ?? noEnd) > start
                            }
                        } ?? false))
            }
        )
        entryDescriptor.fetchLimit = limit + 1 - tasks.count
        let entries = try modelContext.fetch(entryDescriptor)
        guard tasks.count + entries.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(entity: .workItems, limit: limit)
        }
        return (tasks + entries, Set(entries.map(\.id)))
    }

    /// The records planning reads: each running one, and each that stands and was planned or started
    /// from `evidenceStart` to the horizon's end. The snapshot keeps the running ones and those of the
    /// tasks and routines it reads.
    private func phase6Executions(
        request: PlanningSnapshotReadRequest
    ) throws -> [ExecutionRecord] {
        let missingDate = Date.distantPast
        let evidenceStart = request.evidenceStart
        let horizonEnd = request.horizon.end
        var descriptor = FetchDescriptor<ExecutionRecord>(
            predicate: #Predicate<ExecutionRecord> {
                $0.voidedAt == nil
                    && (
                        $0.executionStateRaw == "inProgress"
                        || (
                            ($0.plannedStartSnapshot ?? missingDate) >= evidenceStart
                            && ($0.plannedStartSnapshot ?? missingDate) < horizonEnd
                        )
                        || (
                            ($0.actualStart ?? missingDate) >= evidenceStart
                            && ($0.actualStart ?? missingDate) < horizonEnd
                        )
                    )
            }
        )
        descriptor.fetchLimit = request.entityLimit + 1
        let values = try modelContext.fetch(descriptor)
        guard values.count <= request.entityLimit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .executionRecords,
                limit: request.entityLimit
            )
        }
        return values
    }

    /// The tasks with a finalized 일부 record that stands (not voided), from any week: the one fact
    /// of records before this week that planning reads, so a task begun in an earlier week is begun
    /// (DECISIONS 2026-11-24 rule 12). The weekly list reads it here too. The records stay out of
    /// `executions`, so they count toward no coverage, calibration, or review, and their minutes
    /// never become demand. Bounded as the other reads: past the limit the read fails.
    func planningPartialRecordWorkItemIDs(limit: Int) throws -> Set<UUID> {
        var descriptor = FetchDescriptor<ExecutionRecord>(
            predicate: #Predicate<ExecutionRecord> {
                $0.voidedAt == nil
                    && $0.finalizedAt != nil
                    && $0.executionStateRaw == "partial"
                    && $0.workItemIDSnapshot != nil
            }
        )
        descriptor.fetchLimit = limit + 1
        let values = try modelContext.fetch(descriptor)
        guard values.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .executionRecords,
                limit: limit
            )
        }
        return Set(values.compactMap(\.workItemIDSnapshot))
    }

    /// The tasks with a piece done (step 1 S11): a finalized 완료 record that stands, from any week,
    /// of a block shorter than the task's 예상 시간, measured as 기록 measures a 완료 (its block's
    /// planned length). Part of the task is done, so it is begun, as an 일부 makes it (rule 12). A
    /// whole block done is no piece, and its task is not begun by it (after S5, call 1). The
    /// weekly list reads it here too, and the records count toward nothing else. Bounded as the
    /// other reads.
    func planningDonePieceWorkItemIDs(estimates: [UUID: Int], limit: Int) throws -> Set<UUID> {
        var descriptor = FetchDescriptor<ExecutionRecord>(
            predicate: #Predicate<ExecutionRecord> {
                $0.voidedAt == nil
                    && $0.finalizedAt != nil
                    && $0.executionStateRaw == "completed"
                    && $0.workItemIDSnapshot != nil
            }
        )
        descriptor.fetchLimit = limit + 1
        let values = try modelContext.fetch(descriptor)
        guard values.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .executionRecords,
                limit: limit
            )
        }
        return Set(values.compactMap { record -> UUID? in
            guard let id = record.workItemIDSnapshot,
                  let estimate = estimates[id],
                  let start = record.scheduledBlock?.plannedStart ?? record.plannedStartSnapshot,
                  let end = record.scheduledBlock?.plannedEnd ?? record.plannedEndSnapshot,
                  start < end,
                  Int(end.timeIntervalSince(start)) / 60 < estimate else { return nil }
            return id
        })
    }

    /// The minutes recorded for each task after its 남은 시간 for this week (in `intents`) was
    /// confirmed (박건, 2026-11-26): the 기록 of every finalized record that stands and was first
    /// finalized after that confirmation, a 완료 at its block's planned length and an 일부 at its
    /// entered minutes (`weeklyListRecordedMinutes`). A correction is the record it replaces, so it
    /// counts only when that record was first finalized after the confirmation; one made after its
    /// block's day counts as made on that day (박건, 2026-12-03: a missed record can be made later); a
    /// voided record counts for nothing. `TaskWorkState.remaining` lowers the 남은 시간 by these minutes, in
    /// planning and in the weekly list, which reads them here too. Bounded as the other reads.
    func planningRecordedSinceRemaining(
        _ intents: [ConfirmedCommitmentIntent],
        limit: Int
    ) throws -> [UUID: Int] {
        try planningRecordedSince(confirmedAt: phase7RemainingConfirmationTimes(intents), limit: limit)
    }

    /// The minutes recorded for each task after its time in `confirmedAt`, as
    /// `planningRecordedSinceRemaining` counts them.
    func planningRecordedSince(confirmedAt: [UUID: Date], limit: Int) throws -> [UUID: Int] {
        guard let earliest = confirmedAt.values.min() else { return [:] }
        let missingDate = Date.distantPast
        var descriptor = FetchDescriptor<ExecutionRecord>(
            predicate: #Predicate<ExecutionRecord> {
                $0.voidedAt == nil
                    && $0.workItemIDSnapshot != nil
                    && ($0.finalizedAt ?? missingDate) > earliest
            }
        )
        descriptor.fetchLimit = limit + 1
        let values = try modelContext.fetch(descriptor)
        guard values.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .executionRecords,
                limit: limit
            )
        }
        var result: [UUID: Int] = [:]
        for record in values {
            guard let id = record.workItemIDSnapshot,
                  let confirmed = confirmedAt[id],
                  let finalized = try planningFirstFinalization(of: record, limit: limit),
                  min(finalized, Self.planningEndOfBlockDay(record) ?? finalized) > confirmed else { continue }
            let minutes = Self.weeklyListRecordedMinutes(record)
            if minutes > 0 { result[id, default: 0] += minutes }
        }
        return result
    }

    /// The end of the day the record's block ended on, in the block's time zone.
    private static func planningEndOfBlockDay(_ record: ExecutionRecord) -> Date? {
        guard let end = record.plannedEndSnapshot else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = record.scheduledBlock?.timeZoneIdentifier
            .flatMap(TimeZone.init(identifier:)) ?? .current
        return calendar.dateInterval(of: .day, for: end)?.end
    }

    /// When the record was first finalized: for a correction, when the record it replaced was,
    /// back to the first of the chain.
    private func planningFirstFinalization(of record: ExecutionRecord, limit: Int) throws -> Date? {
        var current = record
        var steps = 0
        while let earlierID = current.supersedesRecordID, steps < limit {
            var descriptor = FetchDescriptor<ExecutionRecord>(predicate: #Predicate { $0.id == earlierID })
            descriptor.fetchLimit = 1
            guard let earlier = try modelContext.fetch(descriptor).first else { break }
            current = earlier
            steps += 1
        }
        return current.finalizedAt
    }

    private func phase6Blocks(
        horizon: DateInterval,
        activeBlocks: [ScheduledBlock],
        limit: Int
    ) throws -> [ScheduledBlock] {
        let start = horizon.start
        let end = horizon.end
        var descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate<ScheduledBlock> {
                $0.plannedStart < end && $0.plannedEnd > start
            }
        )
        descriptor.fetchLimit = limit + 1
        var values = try modelContext.fetch(descriptor)
        guard values.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .scheduledBlocks,
                limit: limit
            )
        }
        let ids = Set(values.map(\.id))
        values.append(contentsOf: activeBlocks.filter { !ids.contains($0.id) })
        guard values.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .scheduledBlocks,
                limit: limit
            )
        }
        return values
    }

    static func phase6BlockSnapshot(
        _ block: ScheduledBlock
    ) -> PlanningSnapshotScheduledBlock {
        PlanningSnapshotScheduledBlock(
            id: block.id,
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
            lifeAreaID: block.semanticLifeArea?.id,
            activityCategoryID: block.activityCategory?.id,
            projectID: block.semanticProjectID,
            projectStepID: block.semanticWorkItemID,
            routineID: block.routineOccurrence?.routineIDSnapshot,
            hasLinkedExecutionEvidence: !(block.executionRecords ?? []).isEmpty
        )
    }

    static func phase6ExecutionSnapshot(
        _ record: ExecutionRecord
    ) -> PlanningSnapshotExecution {
        PlanningSnapshotExecution(
            id: record.id,
            scheduledBlockID: record.scheduledBlockIDSnapshot,
            state: record.executionState,
            source: record.source,
            routineID: record.routineIDSnapshot,
            projectStepID: record.projectStepIDSnapshot,
            plannedStart: record.plannedStartSnapshot,
            actualStart: record.actualStart,
            actualEnd: record.actualEnd,
            actualDurationSeconds: record.actualDurationSeconds,
            isFinalized: record.finalizedAt != nil,
            hasActiveSession: (record.sessions ?? []).contains { $0.endedAt == nil },
            sessions: (record.sessions ?? []).sorted {
                if $0.startedAt != $1.startedAt { return $0.startedAt < $1.startedAt }
                return $0.id.uuidString < $1.id.uuidString
            }.map {
                PlanningSnapshotExecutionSession(
                    id: $0.id,
                    startedAt: $0.startedAt,
                    endedAt: $0.endedAt,
                    durationSeconds: $0.durationSeconds,
                    source: $0.source
                )
            },
            durationVariant: record.durationVariant
        )
    }
}
