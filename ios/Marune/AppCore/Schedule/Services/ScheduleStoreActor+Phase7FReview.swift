import Foundation
import SwiftData

extension ScheduleStoreActor: Phase7FReviewRealityReading {
    func readPhase7FReviewReality(
        request: Phase7FReviewReadRequest
    ) async throws -> Phase7FReviewReality {
        guard request.entityLimit > 0,
              request.period.start < request.period.end,
              request.period.end <= request.asOf else {
            throw PlanningError.invalidSnapshotHorizon
        }
        return try phase7FReviewReality(request: request)
    }

    func readPhase7FAreaTimeHistory(
        before cutoff: Date,
        entityLimit: Int
    ) async throws -> Phase7FAreaTimeHistory {
        guard entityLimit > 0 else { throw PlanningError.invalidSnapshotHorizon }
        return try phase7FAreaTimeHistory(before: cutoff, limit: entityLimit)
    }

    /// The blocks before the cutoff, with the minutes and the area each would count for. Whether
    /// one counts is the calculator's rule, not decided here.
    func phase7FAreaTimeHistory(
        before cutoff: Date,
        limit: Int
    ) throws -> Phase7FAreaTimeHistory {
        var descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate { $0.plannedStart < cutoff }
        )
        descriptor.fetchLimit = limit + 1
        let blocks = try modelContext.fetch(descriptor)
        guard blocks.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .scheduledBlocks,
                limit: limit
            )
        }
        let areaIDs = phase7FLifeAreaIDs(of: blocks)
        return Phase7FAreaTimeHistory(
            lifeAreas: try phase7FLifeAreas(limit: limit),
            blocks: blocks.map { block in
                Phase7FDatedAreaTimeBlock(
                    block: AreaTimeBlock(
                        blockID: block.id,
                        kind: block.kind,
                        planState: block.planState,
                        approvalSource: block.approvalSource,
                        lifeAreaID: areaIDs[block.id],
                        plannedMinutes: max(
                            0, Int(block.plannedEnd.timeIntervalSince(block.plannedStart)) / 60
                        ),
                        outcome: .unknown,
                        observedMinutes: nil
                    ),
                    interval: DateInterval(
                        start: block.plannedStart,
                        end: max(block.plannedStart, block.plannedEnd)
                    )
                )
            }
        )
    }

    func phase7FReviewReality(
        request: Phase7FReviewReadRequest
    ) throws -> Phase7FReviewReality {
        let currentSource = try phase6PlanningSnapshotSource(
            request: request.planningRevisionScope.readRequest
        )
        let planningSnapshot = try PlanningSnapshotService.assemble(
            scope: request.planningRevisionScope,
            source: currentSource
        )
        let periodBlocks = try phase7FBlocks(
            intersecting: request.period,
            limit: request.entityLimit
        )
        let records = try phase7FExecutionRecords(limit: request.entityLimit)
        let periodBlockIDs = Set(periodBlocks.map(\.id))
        let periodRecords = records.filter {
            if let blockID = $0.scheduledBlockIDSnapshot, periodBlockIDs.contains(blockID) {
                return true
            }
            let date = $0.actualStart ?? $0.plannedStartSnapshot
            return date.map { request.period.start <= $0 && $0 < request.period.end } == true
        }
        let calibrationRecords = records.filter { record in
            record.finalizedAt != nil
                && record.executionState == .completed
                && record.actualDurationSeconds.map { $0 > 0 } == true
                && record.scheduledBlock != nil
                && (record.projectStepIDSnapshot != nil || record.routineIDSnapshot != nil)
        }
        let calibrationBlocks = uniqueBlocks(calibrationRecords.compactMap(\.scheduledBlock))
        let calibrationStart = calibrationBlocks.map(\.plannedStart).min() ?? request.period.start
        // One fetch of the projects, routines, and work items serves the calibration metadata and
        // the cards.
        let sourceModels = try phase7FSourceModels(limit: request.entityLimit)
        return Phase7FReviewReality(
            periodSnapshot: phase7FObservationSnapshot(
                blocks: periodBlocks,
                records: periodRecords,
                horizon: request.period,
                asOf: request.asOf,
                revision: planningSnapshot.revision
            ),
            calibrationSnapshot: phase7FObservationSnapshot(
                blocks: calibrationBlocks,
                records: calibrationRecords,
                horizon: DateInterval(
                    start: min(calibrationStart, request.period.start),
                    end: max(request.asOf, request.period.end)
                ),
                asOf: request.asOf,
                revision: planningSnapshot.revision
            ),
            planningSnapshot: planningSnapshot,
            planningRevisionScope: request.planningRevisionScope,
            persistedIntents: try phase7FConfirmedIntentSnapshots(limit: request.entityLimit),
            sources: phase7FSourceMetadata(sourceModels),
            titlesByBlockID: Dictionary(uniqueKeysWithValues: periodBlocks.map {
                ($0.id, $0.title)
            }),
            lifeAreas: try phase7FLifeAreas(limit: request.entityLimit),
            lifeAreaIDsByBlockID: phase7FLifeAreaIDs(of: periodBlocks),
            workSources: phase7FWorkSources(sourceModels),
            routineVariantsByBlockID: phase7FRoutineVariants(of: periodBlocks)
        )
    }

    private func phase7FBlocks(
        intersecting period: DateInterval,
        limit: Int
    ) throws -> [ScheduledBlock] {
        let start = period.start
        let end = period.end
        var descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate { $0.plannedStart < end && $0.plannedEnd > start }
        )
        descriptor.fetchLimit = limit + 1
        let values = try modelContext.fetch(descriptor)
        guard values.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .scheduledBlocks,
                limit: limit
            )
        }
        return values.sorted(by: phase7FBlockOrder)
    }

    private func phase7FExecutionRecords(limit: Int) throws -> [ExecutionRecord] {
        var descriptor = FetchDescriptor<ExecutionRecord>(
            predicate: #Predicate { $0.voidedAt == nil }
        )
        descriptor.fetchLimit = limit + 1
        let values = try modelContext.fetch(descriptor)
        guard values.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .executionRecords,
                limit: limit
            )
        }
        return values.sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private func phase7FLifeAreas(limit: Int) throws -> [ReviewLifeAreaMetadata] {
        var descriptor = FetchDescriptor<LifeArea>()
        descriptor.fetchLimit = limit + 1
        let areas = try modelContext.fetch(descriptor)
        guard areas.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .lifeAreas,
                limit: limit
            )
        }
        return areas.map {
            ReviewLifeAreaMetadata(
                id: $0.id,
                name: $0.name,
                sortOrder: $0.sortOrder,
                isArchived: $0.archivedAt != nil,
                createdAt: $0.createdAt,
                color: $0.colorHex.flatMap(LifeAreaColor.init(hex:))
            )
        }.sorted(by: ReviewLifeAreaMetadata.areInListOrder)
    }

    /// The area of a block's item as it is now: a work block follows its WorkItem, and a
    /// routine occurrence stored without an area of its own falls back to its routine's.
    private func phase7FLifeAreaIDs(of blocks: [ScheduledBlock]) -> [UUID: UUID] {
        var values: [UUID: UUID] = [:]
        for block in blocks {
            if let area = block.semanticLifeArea ?? block.routineOccurrence?.routine?.lifeArea {
                values[block.id] = area.id
            }
        }
        return values
    }

    /// Every project, routine, and work item, active or not, under the review read's entity limit.
    private struct Phase7FSourceModels {
        let projects: [Project]
        let routines: [Routine]
        let workItems: [WorkItem]
    }

    private func phase7FSourceModels(limit: Int) throws -> Phase7FSourceModels {
        var projectDescriptor = FetchDescriptor<Project>()
        projectDescriptor.fetchLimit = limit + 1
        let projects = try modelContext.fetch(projectDescriptor)
        var routineDescriptor = FetchDescriptor<Routine>()
        routineDescriptor.fetchLimit = limit + 1
        let routines = try modelContext.fetch(routineDescriptor)
        var workItemDescriptor = FetchDescriptor<WorkItem>()
        workItemDescriptor.fetchLimit = limit + 1
        let workItems = try modelContext.fetch(workItemDescriptor)
        guard projects.count <= limit, routines.count <= limit,
              workItems.count <= limit else {
            throw PlanningFoundationError.inconsistentRealitySnapshot
        }
        return Phase7FSourceModels(projects: projects, routines: routines, workItems: workItems)
    }

    /// What the 루틴, 프로젝트, and 할 일 cards read, mapped from the arrays the calibration
    /// metadata is built from, so the cards cost no fetch of their own.
    private func phase7FWorkSources(_ models: Phase7FSourceModels) -> ReviewWorkSources {
        ReviewWorkSources(
            routines: models.routines.map {
                ReviewWorkSources.RoutineSource(
                    id: $0.id,
                    title: $0.title,
                    pace: $0.paceState,
                    isArchived: $0.archivedAt != nil,
                    createdAt: $0.createdAt,
                    sortOrder: $0.sortOrder,
                    projectID: $0.projectID
                )
            },
            projects: models.projects.map {
                ReviewWorkSources.ProjectSource(
                    id: $0.id,
                    title: $0.title,
                    pace: $0.paceState,
                    status: $0.status,
                    isArchived: $0.archivedAt != nil,
                    createdAt: $0.createdAt,
                    sortOrder: $0.sortOrder,
                    deadline: $0.deadline,
                    // An 일정 that + 일정 made is no 할 일 of the project (2026-11-23).
                    stepStatuses: ($0.steps ?? []).filter { !$0.isScheduleEntry }.map(\.status)
                )
            },
            // The same standalone tasks the calibration metadata lists: no project, and an area.
            tasks: models.workItems.compactMap { item in
                guard item.project == nil, item.standaloneLifeArea != nil else { return nil }
                return ReviewWorkSources.TaskSource(
                    id: item.id,
                    title: item.title,
                    status: item.status,
                    completedAt: item.completedAt,
                    deadline: item.deadline,
                    isScheduleEntry: phase7FIsScheduleEntry(item)
                )
            }
        )
    }

    /// Whether a standalone task is a + 일정 that made, which the 할 일 card leaves out.
    ///
    /// The mark is exact equality: the task's `createdAt` is the `createdAt` of one of its
    /// `ProjectWorkBlock`s. `DirectAddMutationAuthority.createDirectScheduledWorkItemAfterValidation`
    /// writes the task, its block, and the block's detail in one transaction with one `date`, so
    /// the three are equal to the bit. Every other path that gives a standalone task a block
    /// writes the block for a task that already exists, at a later instant: scheduling an existing
    /// task from +, a Proposal applied (시간 잡기), a block's time changed in its detail, and a
    /// replan move. A backup stores dates as exact bit patterns, so a restore keeps the mark. First
    /// Run and the calendar import make no work item and no work block.
    ///
    /// The limit: a clock that does not move. Where one instant is both when the task is made and
    /// when it is scheduled (the frozen clocks of the UI fixtures and the QA store), a task that
    /// was scheduled later looks like a + 일정. Nothing in the data tells the two apart there.
    /// `ReflectWorkCardsStoreTests` pins both cases. A superseded block keeps its detail, so a
    /// + 일정 whose time was changed keeps the mark.
    private func phase7FIsScheduleEntry(_ item: WorkItem) -> Bool {
        item.isScheduleEntry
    }

    /// The size of the occurrence of each routine block.
    private func phase7FRoutineVariants(of blocks: [ScheduledBlock]) -> [UUID: RoutineDurationVariant] {
        var values: [UUID: RoutineDurationVariant] = [:]
        for block in blocks {
            if let occurrence = block.routineOccurrence { values[block.id] = occurrence.durationVariant }
        }
        return values
    }

    private func phase7FSourceMetadata(
        _ models: Phase7FSourceModels
    ) -> [ReviewSourceMetadata] {
        let projects = models.projects
        let routines = models.routines
        let workItems = models.workItems
        var values: [ReviewSourceMetadata] = []
        for project in projects {
            let projectEligible = project.archivedAt == nil
                && project.status == .active && project.paceState != .dormant
            values.append(ReviewSourceMetadata(
                source: .project(project.id),
                displayTitle: project.title,
                createdAt: project.createdAt,
                updatedAt: project.updatedAt,
                lifecycle: projectEligible ? .eligible : .inactive,
                currentDuration: nil,
                routineTargetOccurrences: nil
            ))
            for step in project.steps ?? [] {
                let eligible = projectEligible && step.status.isRemaining
                values.append(ReviewSourceMetadata(
                    source: .workItem(step.id),
                    displayTitle: step.title,
                    createdAt: step.createdAt,
                    updatedAt: step.updatedAt,
                    lifecycle: eligible ? .eligible : .inactive,
                    currentDuration: step.estimatedMinutes.flatMap {
                        try? PlanningDuration(minutes: $0)
                    },
                    routineTargetOccurrences: nil
                ))
            }
        }
        values += workItems.compactMap { workItem in
            guard workItem.project == nil,
                  let area = workItem.standaloneLifeArea else { return nil }
            let eligible = area.archivedAt == nil && workItem.status.isRemaining
            return ReviewSourceMetadata(
                source: .workItem(workItem.id),
                displayTitle: workItem.title,
                createdAt: workItem.createdAt,
                updatedAt: workItem.updatedAt,
                lifecycle: eligible ? .eligible : .inactive,
                currentDuration: workItem.estimatedMinutes.flatMap {
                    try? PlanningDuration(minutes: $0)
                },
                routineTargetOccurrences: nil
            )
        }
        // A routine resting with its project is inactive, as a dormant one is (2026-11-21).
        let restingProjectIDs = Set(projects.filter(\.restsItsRoutines).map(\.id))
        values += routines.map { routine in
            ReviewSourceMetadata(
                source: .routine(routine.id),
                displayTitle: routine.title,
                createdAt: routine.createdAt,
                updatedAt: routine.updatedAt,
                lifecycle: routine.archivedAt == nil && routine.paceState != .dormant
                    && routine.projectID.map(restingProjectIDs.contains) != true
                    ? .eligible : .inactive,
                currentDuration: routine.normalMinutes.flatMap {
                    try? PlanningDuration(minutes: $0)
                },
                routineTargetOccurrences: routine.targetOccurrencesPerWeek
            )
        }
        return values.sorted { $0.source.canonicalOrderKey < $1.source.canonicalOrderKey }
    }

    private func phase7FObservationSnapshot(
        blocks: [ScheduledBlock],
        records: [ExecutionRecord],
        horizon: DateInterval,
        asOf: Date,
        revision: PlanningRevision
    ) -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: asOf,
            horizon: horizon,
            revision: revision,
            projects: [],
            projectSteps: [],
            routines: [],
            scheduledBlocks: blocks.map(Self.phase6BlockSnapshot),
            executions: records.map(Self.phase6ExecutionSnapshot),
            externalEvents: [],
            intentInputs: []
        )
    }

    private func uniqueBlocks(_ blocks: [ScheduledBlock]) -> [ScheduledBlock] {
        var seen = Set<UUID>()
        return blocks.sorted(by: phase7FBlockOrder).filter { seen.insert($0.id).inserted }
    }

    private func phase7FBlockOrder(_ lhs: ScheduledBlock, _ rhs: ScheduledBlock) -> Bool {
        if lhs.plannedStart != rhs.plannedStart { return lhs.plannedStart < rhs.plannedStart }
        if lhs.plannedEnd != rhs.plannedEnd { return lhs.plannedEnd < rhs.plannedEnd }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
