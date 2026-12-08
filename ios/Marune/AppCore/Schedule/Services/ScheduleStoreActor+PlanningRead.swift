import Foundation
import SwiftData

extension ScheduleStoreActor {
    func fetchPlanningReality(
        query: PlanningRealityQuery
    ) throws -> PlanningRealitySnapshot {
        guard query.entityLimit > 0 else {
            throw PlanningFoundationError.inconsistentRealitySnapshot
        }
        let horizon = try PlanningHorizonCalculator.calculate(
            referenceNow: query.referenceNow,
            calendar: query.calendar,
            policy: query.policy
        )
        let executions = try fetchPlanningExecutionModels(
            query: query,
            horizon: horizon
        )
        let activeBlocks = executions.compactMap { record -> ScheduledBlock? in
            guard record.executionState == .inProgress
                    || (record.sessions ?? []).contains(where: { $0.endedAt == nil }) else {
                return nil
            }
            return record.scheduledBlock
        }
        let blocks = try fetchPlanningBlockModels(
            horizon: horizon,
            activeBlocks: activeBlocks,
            limit: query.entityLimit
        )
        // The items at 쉼 by default this week's value wakes, as weekly planning reads them (S8), so
        // the planning screen names what a proposal places for them.
        let week = PlanningWeek(calendar: query.calendar)
        let awake = try planningAwakeItems(request: PlanningSnapshotReadRequest(
            now: query.referenceNow,
            horizon: try week.horizon(now: query.referenceNow),
            evidenceStart: week.interval(containing: query.referenceNow).start,
            entityLimit: query.entityLimit
        ))
        let projects = try fetchPlanningProjectModels(limit: query.entityLimit, awake: awake.projects)
        let routines = try fetchPlanningRoutineModels(limit: query.entityLimit, awake: awake.routines)
        let standaloneWorkItems = try fetchPlanningStandaloneWorkItems(
            horizon: horizon,
            activeBlocks: activeBlocks,
            limit: query.entityLimit
        )
        let activeStepIDs = Set(projects.flatMap { ($0.steps ?? []).map(\.id) })
        let activeRoutineIDs = Set(routines.map(\.id))
        let relevantExecutions = executions.filter { record in
            record.executionState == .inProgress
                || record.projectStepIDSnapshot.map(activeStepIDs.contains) == true
                || record.routineIDSnapshot.map(activeRoutineIDs.contains) == true
        }

        return PlanningRealitySnapshot(
            referenceNow: query.referenceNow,
            timeZoneIdentifier: query.calendar.timeZone.identifier,
            calendarIdentifier: String(describing: query.calendar.identifier),
            horizon: horizon,
            scheduledBlocks: try blocks.map(Self.planningBlockSnapshot).sorted(by: Self.planningBlockOrder),
            executions: relevantExecutions.map(Self.planningExecutionSnapshot)
                .sorted(by: Self.planningExecutionOrder),
            projects: try projects.map(Self.planningProjectSnapshot).sorted(by: Self.planningProjectOrder),
            routines: routines.map(Self.planningRoutineSnapshot).sorted(by: Self.planningRoutineOrder),
            standaloneWorkItems: standaloneWorkItems.map {
                PlanningStandaloneWorkItemSnapshot(
                    id: $0.id,
                    displayTitle: $0.title,
                    lifeAreaID: $0.standaloneLifeArea!.id
                )
            }.sorted { $0.id.uuidString < $1.id.uuidString }
        )
    }

    private func fetchPlanningBlockModels(
        horizon: PlanningHorizon,
        activeBlocks: [ScheduledBlock],
        limit: Int
    ) throws -> [ScheduledBlock] {
        let start = horizon.concreteStart
        let end = horizon.feasibilityEnd
        var descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate<ScheduledBlock> {
                $0.plannedStart < end && $0.plannedEnd > start
            }
        )
        descriptor.fetchLimit = limit + 1
        var blocks = try modelContext.fetch(descriptor)
        guard blocks.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .scheduledBlocks,
                limit: limit
            )
        }
        let fetchedIDs = Set(blocks.map(\.id))
        blocks.append(contentsOf: activeBlocks.filter { !fetchedIDs.contains($0.id) })
        guard blocks.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .scheduledBlocks,
                limit: limit
            )
        }
        return blocks
    }

    private func fetchPlanningExecutionModels(
        query: PlanningRealityQuery,
        horizon: PlanningHorizon
    ) throws -> [ExecutionRecord] {
        var projectOrActiveDescriptor = FetchDescriptor<ExecutionRecord>(
            predicate: #Predicate<ExecutionRecord> {
                $0.voidedAt == nil
                    && ($0.workItemIDSnapshot != nil || $0.executionStateRaw == "inProgress")
            }
        )
        projectOrActiveDescriptor.fetchLimit = query.entityLimit + 1
        let projectOrActive = try modelContext.fetch(projectOrActiveDescriptor)
        guard projectOrActive.count <= query.entityLimit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .executionRecords,
                limit: query.entityLimit
            )
        }

        let touchedWeeks = try RoutineWeekStateBuilder().touchedWeeks(
            referenceNow: query.referenceNow,
            horizon: horizon,
            calendar: query.calendar
        )
        guard let currentWeekStart = touchedWeeks.first?.interval.start,
              let routineRangeEnd = touchedWeeks.last?.interval.end else {
            throw PlanningFoundationError.inconsistentRealitySnapshot
        }
        guard let routineRangeStart = query.calendar.date(
            byAdding: .day,
            value: -7,
            to: currentWeekStart
        ), routineRangeStart < currentWeekStart else {
            throw PlanningFoundationError.calendarArithmeticFailed
        }
        let missingPlannedStart = Date.distantPast
        var routineDescriptor = FetchDescriptor<ExecutionRecord>(
            predicate: #Predicate<ExecutionRecord> {
                $0.voidedAt == nil
                    && $0.routineIDSnapshot != nil
                    && ($0.plannedStartSnapshot ?? missingPlannedStart) >= routineRangeStart
                    && ($0.plannedStartSnapshot ?? missingPlannedStart) < routineRangeEnd
            }
        )
        routineDescriptor.fetchLimit = query.entityLimit + 1
        let routineEvidence = try modelContext.fetch(routineDescriptor)
        guard routineEvidence.count <= query.entityLimit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .executionRecords,
                limit: query.entityLimit
            )
        }

        var recordsByID = Dictionary(uniqueKeysWithValues: projectOrActive.map { ($0.id, $0) })
        for record in routineEvidence {
            recordsByID[record.id] = record
        }
        guard recordsByID.count <= query.entityLimit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .executionRecords,
                limit: query.entityLimit
            )
        }
        return Array(recordsByID.values)
    }

    /// 집중 and 유지 projects, and a 보류 one in `awake`, which its value for this week wakes (S8).
    private func fetchPlanningProjectModels(limit: Int, awake: Set<UUID>) throws -> [Project] {
        var descriptor = FetchDescriptor<Project>(
            predicate: #Predicate<Project> {
                $0.archivedAt == nil
                    && $0.statusRaw == "active"
                    && $0.paceStateRaw != "dormant"
            }
        )
        descriptor.fetchLimit = limit + 1
        var projects = try modelContext.fetch(descriptor)
        guard projects.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(entity: .projects, limit: limit)
        }
        let woken = Array(awake.subtracting(projects.map(\.id)))
        if !woken.isEmpty {
            var wokenDescriptor = FetchDescriptor<Project>(
                predicate: #Predicate<Project> {
                    $0.archivedAt == nil && $0.statusRaw != "completed" && woken.contains($0.id)
                }
            )
            wokenDescriptor.fetchLimit = limit + 1
            projects += try modelContext.fetch(wokenDescriptor)
            guard projects.count <= limit else {
                throw PlanningFoundationError.planningRealityLimitExceeded(entity: .projects, limit: limit)
            }
        }
        return projects
    }

    /// The same routines the planning snapshot takes (`phase6Routines`): a routine resting with its
    /// project is left out, as a dormant one is (2026-11-21), unless it is in `awake`, which its
    /// value for this week wakes (S8).
    private func fetchPlanningRoutineModels(limit: Int, awake: Set<UUID>) throws -> [Routine] {
        var descriptor = FetchDescriptor<Routine>(
            predicate: #Predicate<Routine> {
                $0.archivedAt == nil && $0.paceStateRaw != "dormant"
            }
        )
        descriptor.fetchLimit = limit + 1
        var routines = try modelContext.fetch(descriptor)
        guard routines.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(entity: .routines, limit: limit)
        }
        let resting = try planningRestingProjectIDs()
        routines = routines.filter { $0.projectID.map(resting.contains) != true || awake.contains($0.id) }
        let woken = Array(awake)
        if !woken.isEmpty {
            var dormantDescriptor = FetchDescriptor<Routine>(
                predicate: #Predicate<Routine> {
                    $0.archivedAt == nil && $0.paceStateRaw == "dormant" && woken.contains($0.id)
                }
            )
            dormantDescriptor.fetchLimit = limit + 1
            routines += try modelContext.fetch(dormantDescriptor)
            guard routines.count <= limit else {
                throw PlanningFoundationError.planningRealityLimitExceeded(entity: .routines, limit: limit)
            }
        }
        return routines
    }

    /// Every 할 일, and the 일정 of the blocks this read takes: those in the block window, and a
    /// running one's wherever it is (`planningStandaloneWorkItems`).
    private func fetchPlanningStandaloneWorkItems(
        horizon: PlanningHorizon,
        activeBlocks: [ScheduledBlock],
        limit: Int
    ) throws -> [WorkItem] {
        let items = try planningStandaloneWorkItems(
            overlapping: horizon.concreteStart,
            horizon.feasibilityEnd,
            named: Set(activeBlocks.compactMap(\.semanticWorkItemID)),
            limit: limit
        ).items
        guard items.allSatisfy({ item in
            item.hasValidPersistedStatus
                && item.hasValidPersistedDeadline
                && item.standaloneLifeArea != nil
                && (try? WorkItemDomainValidator.validate(item)) != nil
        }) else {
            throw PlanningFoundationError.inconsistentRealitySnapshot
        }
        return items
    }

    private static func planningBlockSnapshot(
        _ block: ScheduledBlock
    ) throws -> PlanningScheduledBlockSnapshot {
        let moveSource = try planningMoveSourceSnapshot(block)
        let executionDeadline: Date?
        if case .project(let projectSource) = moveSource {
            executionDeadline = projectSource.executionDeadline
        } else if case .standaloneWorkItem(let standaloneSource) = moveSource {
            executionDeadline = standaloneSource.executionDeadline
        } else {
            executionDeadline = block.deadline
        }
        return PlanningScheduledBlockSnapshot(
            id: block.id,
            displayTitle: block.title,
            kind: block.kind,
            planState: block.planState,
            constraint: block.constraint,
            timeSemantics: block.timeSemantics,
            availability: block.availability,
            approvalSource: block.approvalSource,
            plannedStart: block.plannedStart,
            plannedEnd: block.plannedEnd,
            timeZoneIdentifier: block.timeZoneIdentifier,
            isAllDay: block.isAllDay,
            allDayStartDateKey: block.allDayStartDateKey,
            allDayEndDateKey: block.allDayEndDateKey,
            blocksPlanning: block.blocksPlanning,
            isUserLocked: block.isUserLocked,
            deadline: executionDeadline,
            earliestStart: block.earliestStart,
            latestEnd: block.latestEnd,
            lifeAreaID: block.semanticLifeArea?.id,
            activityCategoryID: block.activityCategory?.id,
            routineID: block.routineOccurrence?.routineIDSnapshot,
            projectStepID: block.semanticWorkItemID,
            updatedAt: block.updatedAt,
            estimatedMinutes: block.estimatedMinutes,
            moveSource: moveSource
        )
    }

    private static func planningMoveSourceSnapshot(
        _ block: ScheduledBlock
    ) throws -> PlanningScheduledBlockMoveSourceSnapshot? {
        switch block.kind {
        case .projectStepWork:
            guard let detail = block.projectWorkBlock else { return nil }
            guard let workItem = detail.workItem else { return nil }
            guard workItem.hasValidPersistedStatus,
                  workItem.hasValidPersistedDeadline,
                  let ownership = try? WorkItemDomainValidator.validate(workItem) else {
                throw PlanningFoundationError.inconsistentRealitySnapshot
            }
            switch ownership {
            case .projectLinked:
                guard let project = workItem.project else {
                    throw PlanningFoundationError.inconsistentRealitySnapshot
                }
                return .project(PlanningProjectMoveSourceSnapshot(
                    detailID: detail.id,
                    projectID: project.id,
                    projectStepID: workItem.id,
                    allocatedMinutes: detail.estimatedMinutesSnapshot,
                    detailCreatedAt: detail.createdAt,
                    projectUpdatedAt: project.updatedAt,
                    projectStepUpdatedAt: workItem.updatedAt,
                    executionDeadline: try workItem.deadline.executionBoundary(
                        projectDeadline: project.deadline
                    )
                ))
            case .standalone:
                guard let area = workItem.standaloneLifeArea else {
                    throw PlanningFoundationError.inconsistentRealitySnapshot
                }
                return .standaloneWorkItem(PlanningStandaloneWorkItemMoveSourceSnapshot(
                    detailID: detail.id,
                    workItemID: workItem.id,
                    lifeAreaID: area.id,
                    allocatedMinutes: detail.estimatedMinutesSnapshot,
                    detailCreatedAt: detail.createdAt,
                    workItemUpdatedAt: workItem.updatedAt,
                    executionDeadline: try workItem.deadline.executionBoundary(
                        projectDeadline: nil
                    )
                ))
            }
        case .routineOccurrence:
            guard let detail = block.routineOccurrence else { return nil }
            return .routine(PlanningRoutineMoveSourceSnapshot(
                detailID: detail.id,
                routineID: detail.routineIDSnapshot,
                durationVariant: detail.durationVariant,
                plannedMinutes: detail.plannedMinutesSnapshot,
                generationKey: detail.generationKey,
                detailCreatedAt: detail.createdAt,
                routineUpdatedAt: detail.routine?.updatedAt
            ))
        case .flexibleWork, .maruneFixed:
            return .generic
        case .appleFixed,
             .sleep,
             .meal,
             .transit,
             .lifeMaintenance,
             .recovery,
             .intentionalBuffer:
            return nil
        }
    }

    private static func planningExecutionSnapshot(
        _ record: ExecutionRecord
    ) -> PlanningExecutionSnapshot {
        PlanningExecutionSnapshot(
            id: record.id,
            scheduledBlockID: record.scheduledBlockIDSnapshot,
            state: record.executionState,
            routineID: record.routineIDSnapshot,
            projectStepID: record.projectStepIDSnapshot,
            plannedStart: record.plannedStartSnapshot,
            actualStart: record.actualStart,
            actualEnd: record.actualEnd,
            isFinalized: record.finalizedAt != nil,
            hasActiveSession: (record.sessions ?? []).contains { $0.endedAt == nil },
            updatedAt: record.updatedAt,
            routineOccurrenceGenerationKey: record.scheduledBlock?.routineOccurrence?.generationKey
        )
    }

    private static func planningProjectSnapshot(_ project: Project) throws -> PlanningProjectSnapshot {
        let steps = project.steps ?? []
        for step in steps {
            guard step.hasValidPersistedStatus,
                  step.hasValidPersistedDeadline,
                  (try? WorkItemDomainValidator.validate(step)) != nil else {
                throw PlanningFoundationError.inconsistentRealitySnapshot
            }
        }
        return PlanningProjectSnapshot(
            id: project.id,
            displayTitle: project.title,
            status: project.status,
            pace: project.paceState,
            sortOrder: project.sortOrder,
            deadline: project.deadline,
            lifeAreaID: project.lifeArea?.id,
            steps: steps.map { step in
                PlanningProjectStepSnapshot(
                    id: step.id,
                    displayTitle: step.title,
                    status: step.status,
                    estimatedMinutes: step.estimatedMinutes,
                    deadline: step.deadline,
                    sortOrder: step.sortOrder,
                    updatedAt: step.updatedAt
                )
            }.sorted(by: Self.planningStepOrder),
            updatedAt: project.updatedAt
        )
    }

    private static func planningRoutineSnapshot(_ routine: Routine) -> PlanningRoutineSnapshot {
        PlanningRoutineSnapshot(
            id: routine.id,
            displayTitle: routine.title,
            pace: routine.paceState,
            normalMinutes: routine.normalMinutes,
            reducedMinutes: routine.reducedMinutes,
            minimumMinutes: routine.minimumMinutes,
            targetOccurrencesPerWeek: routine.targetOccurrencesPerWeek,
            sortOrder: routine.sortOrder,
            lifeAreaID: routine.lifeArea?.id,
            activityCategoryID: routine.activityCategory?.id,
            createdAt: routine.createdAt,
            updatedAt: routine.updatedAt
        )
    }

    private static func planningBlockOrder(
        _ lhs: PlanningScheduledBlockSnapshot,
        _ rhs: PlanningScheduledBlockSnapshot
    ) -> Bool {
        if lhs.plannedStart != rhs.plannedStart { return lhs.plannedStart < rhs.plannedStart }
        if lhs.plannedEnd != rhs.plannedEnd { return lhs.plannedEnd < rhs.plannedEnd }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func planningExecutionOrder(
        _ lhs: PlanningExecutionSnapshot,
        _ rhs: PlanningExecutionSnapshot
    ) -> Bool {
        if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt < rhs.updatedAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func planningProjectOrder(
        _ lhs: PlanningProjectSnapshot,
        _ rhs: PlanningProjectSnapshot
    ) -> Bool {
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func planningStepOrder(
        _ lhs: PlanningProjectStepSnapshot,
        _ rhs: PlanningProjectStepSnapshot
    ) -> Bool {
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func planningRoutineOrder(
        _ lhs: PlanningRoutineSnapshot,
        _ rhs: PlanningRoutineSnapshot
    ) -> Bool {
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
