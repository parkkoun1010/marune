import Foundation

struct PlanningSnapshotService: Sendable {
    private let sourceReader: any PlanningSnapshotSourceReading
    private let calendar: Calendar

    init(
        sourceReader: any PlanningSnapshotSourceReading,
        calendar: Calendar
    ) {
        self.sourceReader = sourceReader
        self.calendar = calendar
    }

    func makeSnapshot(
        now: Date,
        horizon: DateInterval,
        intentEvidence: [PlanningIntentEvidence] = [],
        entityLimit: Int = PlanningSnapshotReadRequest.defaultEntityLimit,
        capacityAuthority: PlanningCapacityAuthority = .explicitFactsOnly,
        workItemRequest: WorkItemPlanningRequest? = nil
    ) async throws -> PlanningSnapshot {
        let scope = try makeRevisionScope(
            now: now,
            horizon: horizon,
            intentEvidence: intentEvidence,
            entityLimit: entityLimit,
            capacityAuthority: capacityAuthority,
            workItemRequest: workItemRequest
        )
        return try await makeSnapshot(scope: scope)
    }

    func makeRevisionScope(
        now: Date,
        horizon: DateInterval,
        intentEvidence: [PlanningIntentEvidence] = [],
        entityLimit: Int = PlanningSnapshotReadRequest.defaultEntityLimit,
        capacityAuthority: PlanningCapacityAuthority = .explicitFactsOnly,
        workItemRequest: WorkItemPlanningRequest? = nil
    ) throws -> PlanningRevisionScope {
        guard horizon.start <= now,
              now < horizon.end,
              entityLimit > 0 else {
            throw PlanningError.invalidSnapshotHorizon
        }

        let week = MaruneWeekSemantics.interval(containing: now, calendar: calendar)
        let evidenceStart = min(horizon.start, week.start)
        let confirmedInputs = intentEvidence.compactMap { evidence in
            switch evidence {
            case .confirmed(let input)
                where input.scope.isCurrent(at: now, planningHorizon: horizon):
                input
            case .confirmed, .unconfirmedInterpretation:
                nil
            }
        }.sorted(by: Self.intentOrder)
        return try PlanningRevisionScope(
            referenceNow: now,
            horizon: horizon,
            evidenceStart: evidenceStart,
            entityLimit: entityLimit,
            capacityAuthority: capacityAuthority,
            confirmedIntents: confirmedInputs,
            workItemRequest: workItemRequest
        )
    }

    func makeSnapshot(scope: PlanningRevisionScope) async throws -> PlanningSnapshot {
        guard scope.canonicalizationVersion == PlanningRevisionGenerator.version else {
            throw PlanningError.inconsistentSnapshot("unsupportedRevisionScope")
        }
        let source = try await sourceReader.readPlanningSnapshotSource(
            request: scope.readRequest
        )
        return try Self.assemble(scope: scope, source: source)
    }

    static func assemble(
        scope: PlanningRevisionScope,
        source: PlanningSnapshotSource
    ) throws -> PlanningSnapshot {
        try validate(source)
        let canonicalSource = canonical(source)
        let persisted = canonicalSource.persistedIntents.filter {
            $0.scope.isCurrent(
                at: scope.referenceNow,
                planningHorizon: scope.horizon
            )
        }
        let intentInputs = persisted + scope.confirmedIntents
        let canonicalIntents = Array(Set(intentInputs)).sorted(by: intentOrder)
        let revision = try PlanningRevisionGenerator.make(
            capturedAt: scope.referenceNow,
            horizon: scope.horizon,
            source: canonicalSource,
            intentInputs: canonicalIntents
        )

        return PlanningSnapshot(
            capturedAt: scope.referenceNow,
            horizon: scope.horizon,
            revision: revision,
            lifeAreas: canonicalSource.lifeAreas,
            activityCategories: canonicalSource.activityCategories,
            projects: canonicalSource.projects,
            projectSteps: canonicalSource.projectSteps,
            standaloneWorkItems: canonicalSource.standaloneWorkItems,
            routines: canonicalSource.routines,
            scheduledBlocks: canonicalSource.scheduledBlocks,
            executions: canonicalSource.executions,
            externalEvents: canonicalSource.externalEvents,
            recurringTimePatterns: canonicalSource.recurringTimePatterns,
            intentInputs: canonicalIntents
        )
    }

    static func canonical(_ source: PlanningSnapshotSource) -> PlanningSnapshotSource {
        PlanningSnapshotSource(
            lifeAreas: source.lifeAreas.sorted(by: lifeAreaOrder),
            activityCategories: source.activityCategories.sorted(by: activityCategoryOrder),
            projects: source.projects.sorted(by: projectOrder),
            projectSteps: source.projectSteps.sorted(by: stepOrder),
            standaloneWorkItems: source.standaloneWorkItems.sorted(by: standaloneOrder),
            routines: source.routines.sorted(by: routineOrder),
            scheduledBlocks: source.scheduledBlocks.sorted(by: blockOrder),
            executions: source.executions.sorted(by: executionOrder),
            externalEvents: source.externalEvents.sorted(by: externalEventOrder),
            recurringTimePatterns: source.recurringTimePatterns.sorted {
                $0.id.uuidString < $1.id.uuidString
            },
            persistedIntents: source.persistedIntents.sorted(by: intentOrder)
        )
    }

    private static func validate(_ source: PlanningSnapshotSource) throws {
        try requireUnique(source.lifeAreas.map(\.id), code: "duplicateLifeAreaID")
        try requireUnique(
            source.activityCategories.map(\.id),
            code: "duplicateActivityCategoryID"
        )
        try requireUnique(source.projects.map(\.id), code: "duplicateProjectID")
        try requireUnique(source.projectSteps.map(\.id), code: "duplicateProjectStepID")
        try requireUnique(source.standaloneWorkItems.map(\.id), code: "duplicateWorkItemID")
        try requireUnique(
            source.projectSteps.map(\.id) + source.standaloneWorkItems.map(\.id),
            code: "duplicateWorkItemID"
        )
        try requireUnique(source.routines.map(\.id), code: "duplicateRoutineID")
        try requireUnique(source.scheduledBlocks.map(\.id), code: "duplicateBlockID")
        try requireUnique(source.executions.map(\.id), code: "duplicateExecutionID")
        try requireUnique(source.externalEvents.map(\.id), code: "duplicateExternalEventID")
        try requireUnique(
            source.recurringTimePatterns.map(\.id),
            code: "duplicateRecurringTimePatternID"
        )
        let persistedKeys = source.persistedIntents.map(\.logicalKey)
        guard Set(persistedKeys).count == persistedKeys.count else {
            throw PlanningError.inconsistentSnapshot("duplicatePersistedIntent")
        }

        let projectIDs = Set(source.projects.map(\.id))
        guard source.projectSteps.allSatisfy({ projectIDs.contains($0.projectID) }) else {
            throw PlanningError.inconsistentSnapshot("missingProjectForStep")
        }
        let blockIDs = Set(source.scheduledBlocks.map(\.id))
        guard source.externalEvents.allSatisfy({ blockIDs.contains($0.scheduledBlockID) }) else {
            throw PlanningError.inconsistentSnapshot("missingBlockForExternalEvent")
        }
        guard source.scheduledBlocks.allSatisfy({ $0.plannedStart < $0.plannedEnd }) else {
            throw PlanningError.inconsistentSnapshot("invalidScheduledBlockInterval")
        }
        guard source.projectSteps.allSatisfy({
            ($0.estimatedMinutes.map { $0 > 0 } ?? true)
                && $0.deadline.isValidShape
        }) else {
            throw PlanningError.inconsistentSnapshot("invalidProjectStep")
        }
        guard source.standaloneWorkItems.allSatisfy({ item in
            (item.estimatedMinutes.map { $0 > 0 } ?? true)
                && item.deadline.isValidShape
        }) else {
            throw PlanningError.inconsistentSnapshot("invalidStandaloneWorkItem")
        }
        guard source.routines.allSatisfy({ routine in
            let durations = [
                routine.normalMinutes,
                routine.reducedMinutes,
                routine.minimumMinutes,
            ]
            let validDurations: Bool
            if durations.allSatisfy({ $0 == nil }) {
                validDurations = true
            } else if let normal = routine.normalMinutes,
                      let reduced = routine.reducedMinutes,
                      let minimum = routine.minimumMinutes {
                validDurations = minimum > 0 && normal >= reduced && reduced >= minimum
            } else {
                validDurations = false
            }
            return validDurations && routine.targetOccurrencesPerWeek >= 0
        }) else {
            throw PlanningError.inconsistentSnapshot("negativeRoutinePlanningValue")
        }
        guard source.scheduledBlocks.allSatisfy({
            $0.estimatedMinutes.map { $0 >= 0 } ?? true
        }) else {
            throw PlanningError.inconsistentSnapshot("negativeScheduledBlockEstimate")
        }
        guard source.executions.allSatisfy({
            $0.actualDurationSeconds.map { $0 >= 0 } ?? true
        }) else {
            throw PlanningError.inconsistentSnapshot("negativeExecutionDuration")
        }
    }

    private static func requireUnique<T: Hashable>(
        _ values: [T],
        code: String
    ) throws {
        guard Set(values).count == values.count else {
            throw PlanningError.inconsistentSnapshot(code)
        }
    }

    private static func projectOrder(
        _ lhs: PlanningSnapshotProject,
        _ rhs: PlanningSnapshotProject
    ) -> Bool {
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func lifeAreaOrder(
        _ lhs: PlanningSnapshotLifeArea,
        _ rhs: PlanningSnapshotLifeArea
    ) -> Bool {
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func activityCategoryOrder(
        _ lhs: PlanningSnapshotActivityCategory,
        _ rhs: PlanningSnapshotActivityCategory
    ) -> Bool {
        if lhs.lifeAreaID != rhs.lifeAreaID {
            return lhs.lifeAreaID.uuidString < rhs.lifeAreaID.uuidString
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func stepOrder(
        _ lhs: PlanningSnapshotProjectStep,
        _ rhs: PlanningSnapshotProjectStep
    ) -> Bool {
        if lhs.projectID != rhs.projectID {
            return lhs.projectID.uuidString < rhs.projectID.uuidString
        }
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func routineOrder(
        _ lhs: PlanningSnapshotRoutine,
        _ rhs: PlanningSnapshotRoutine
    ) -> Bool {
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func standaloneOrder(
        _ lhs: PlanningSnapshotStandaloneWorkItem,
        _ rhs: PlanningSnapshotStandaloneWorkItem
    ) -> Bool {
        if lhs.lifeAreaID != rhs.lifeAreaID {
            return lhs.lifeAreaID.uuidString < rhs.lifeAreaID.uuidString
        }
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func blockOrder(
        _ lhs: PlanningSnapshotScheduledBlock,
        _ rhs: PlanningSnapshotScheduledBlock
    ) -> Bool {
        if lhs.plannedStart != rhs.plannedStart { return lhs.plannedStart < rhs.plannedStart }
        if lhs.plannedEnd != rhs.plannedEnd { return lhs.plannedEnd < rhs.plannedEnd }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func executionOrder(
        _ lhs: PlanningSnapshotExecution,
        _ rhs: PlanningSnapshotExecution
    ) -> Bool {
        let lhsDate = lhs.plannedStart ?? lhs.actualStart ?? .distantPast
        let rhsDate = rhs.plannedStart ?? rhs.actualStart ?? .distantPast
        if lhsDate != rhsDate { return lhsDate < rhsDate }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func externalEventOrder(
        _ lhs: PlanningSnapshotExternalEvent,
        _ rhs: PlanningSnapshotExternalEvent
    ) -> Bool {
        if lhs.scheduledBlockID != rhs.scheduledBlockID {
            return lhs.scheduledBlockID.uuidString < rhs.scheduledBlockID.uuidString
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func intentOrder(
        _ lhs: ConfirmedCommitmentIntent,
        _ rhs: ConfirmedCommitmentIntent
    ) -> Bool {
        lhs.canonicalOrderKey < rhs.canonicalOrderKey
    }
}
