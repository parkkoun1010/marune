import Foundation

enum PlanningTrustBuilder {
    static func scheduleSource(
        blockID: UUID,
        projectID: UUID?,
        projectStepID: UUID?,
        routineID: UUID?
    ) -> PlanningTrustSourceIdentity {
        if let projectStepID {
            return PlanningTrustSourceIdentity(
                kind: .workItem,
                id: projectStepID,
                parentID: projectID
            )
        }
        if let routineID {
            return PlanningTrustSourceIdentity(kind: .routine, id: routineID)
        }
        return PlanningTrustSourceIdentity(kind: .scheduledBlock, id: blockID)
    }

    static func scheduleSource(_ block: ScheduledBlock) -> PlanningTrustSourceIdentity {
        scheduleSource(
            blockID: block.id,
            projectID: block.semanticProjectID,
            projectStepID: block.semanticWorkItemID,
            routineID: block.routineOccurrence?.routineIDSnapshot
        )
    }

    static func executionSource(_ record: ExecutionRecord) -> PlanningTrustSourceIdentity? {
        if let stepID = record.projectStepIDSnapshot {
            let projectID = record.scheduledBlock?.semanticProjectID
            return PlanningTrustSourceIdentity(
                kind: .workItem,
                id: stepID,
                parentID: projectID
            )
        }
        if let routineID = record.routineIDSnapshot {
            return PlanningTrustSourceIdentity(kind: .routine, id: routineID)
        }
        if let blockID = record.scheduledBlockIDSnapshot {
            return PlanningTrustSourceIdentity(kind: .scheduledBlock, id: blockID)
        }
        return nil
    }

    static func manualScheduleMutation(
        operation: PlanningTrustMutationOperation,
        block: ScheduledBlock,
        beforeInterval: PlanningTrustInterval?,
        afterInterval: PlanningTrustInterval?,
        beforeLocked: Bool?,
        afterLocked: Bool?,
        successorBlockID: UUID? = nil,
        semanticFieldCodes: [String] = []
    ) -> PlanningTrustManualScheduleMutation {
        PlanningTrustManualScheduleMutation(
            operation: operation,
            blockID: block.id,
            successorBlockID: successorBlockID,
            source: scheduleSource(block),
            blockKindRaw: block.kind.rawValue,
            beforeInterval: beforeInterval,
            afterInterval: afterInterval,
            beforeLocked: beforeLocked,
            afterLocked: afterLocked,
            semanticFieldCodes: semanticFieldCodes.sorted()
        )
    }

    static func phase6ProposalPayload(
        plan: Phase6PlanningMutationPlan,
        createdBlocks: [ScheduledBlock],
        movedBlocks: [UUID: ScheduledBlock]
    ) throws -> PlanningTrustScheduleProposalPayload {
        let created = createdBlocks.map { block in
            return PlanningTrustCreatedScheduleItem(
                blockID: block.id,
                source: scheduleSource(block),
                blockKindRaw: block.kind.rawValue,
                interval: PlanningTrustInterval(
                    start: block.plannedStart,
                    end: block.plannedEnd
                ),
                plannedMinutes: block.estimatedMinutes
            )
        }.sorted { $0.blockID.uuidString < $1.blockID.uuidString }
        let moved = plan.moves.map {
            let block = movedBlocks[$0.blockID]
            return PlanningTrustMovedScheduleItem(
                blockID: $0.blockID,
                successorBlockID: nil,
                source: block.map { scheduleSource($0) },
                blockKindRaw: block?.kind.rawValue ?? ScheduledBlockKind.flexibleWork.rawValue,
                before: PlanningTrustInterval($0.before),
                after: PlanningTrustInterval($0.after),
                changeCostRaw: $0.cost.rawValue
            )
        }.sorted { $0.blockID.uuidString < $1.blockID.uuidString }
        let cancelled: [PlanningTrustCancelledScheduleItem]? = plan.cancellations.isEmpty
            ? nil
            : try plan.cancellations.map { mutation in
                let value = mutation.approved
                let scope: PlanningTrustBoundedScopeIdentity
                switch value.overrideIdentity.scope {
                case .bounded(let start, let end):
                    scope = PlanningTrustBoundedScopeIdentity(
                        source: PlanningTrustSourceIdentity(
                            kind: .routine,
                            id: value.routineID
                        ),
                        start: start,
                        end: end
                    )
                case .persistent:
                    throw PlanningApplyError.proposalIntegrityMismatch
                }
                return PlanningTrustCancelledScheduleItem(
                    blockID: value.blockID,
                    source: PlanningTrustSourceIdentity(
                        kind: .routine,
                        id: value.routineID
                    ),
                    sourceKindRaw: value.sourceKind.rawValue,
                    before: PlanningTrustInterval(value.before),
                    beforePlanStateRaw: value.beforePlanState.rawValue,
                    afterPlanStateRaw: ScheduledPlanState.cancelled.rawValue,
                    boundedScope: scope,
                    reason: PlanningTrustCancellationReason(value.reason)
                )
            }.sorted { $0.blockID.uuidString < $1.blockID.uuidString }
        let mode: PlanningTrustProposalMode
        let adaptive: PlanningTrustReplanEvidence?
        switch plan.approvalContext {
        case .initial:
            mode = .initial
            adaptive = nil
        case .adaptive(let assessment):
            mode = .adaptive
            adaptive = PlanningTrustReplanEvidence(
                level: assessment.level,
                reasons: assessment.reasons
            )
        }
        return PlanningTrustScheduleProposalPayload(
            proposalID: plan.proposalID.rawValue,
            proposalFingerprint: plan.proposalFingerprint.rawValue,
            mode: mode,
            created: created,
            moved: moved,
            cancelled: cancelled,
            planningReasonCodes: plan.planningReasons.map(\.rawValue).sorted(),
            tradeoffCodes: plan.tradeoffCodes.sorted(),
            adaptiveEvidence: adaptive
        )
    }
}

struct PlanningTrustScheduleState: Equatable, Sendable {
    let kindRaw: String
    let planStateRaw: String
    let constraintRaw: String
    let timeSemanticsRaw: String
    let availabilityRaw: String
    let approvalSourceRaw: String
    let interval: PlanningTrustInterval
    let estimatedMinutes: Int?
    let timeZoneIdentifier: String?
    let allDayStartDateKey: String?
    let allDayEndDateKey: String?
    let deadline: Date?
    let earliestStart: Date?
    let latestEnd: Date?
    let isUserLocked: Bool
    let blocksPlanning: Bool
    let lifeAreaID: UUID?
    let activityCategoryID: UUID?

    init(_ block: ScheduledBlock) {
        kindRaw = block.kind.rawValue
        planStateRaw = block.planState.rawValue
        constraintRaw = block.constraint.rawValue
        timeSemanticsRaw = block.timeSemantics.rawValue
        availabilityRaw = block.availability.rawValue
        approvalSourceRaw = block.approvalSource.rawValue
        interval = PlanningTrustInterval(start: block.plannedStart, end: block.plannedEnd)
        estimatedMinutes = block.estimatedMinutes
        timeZoneIdentifier = block.timeZoneIdentifier
        allDayStartDateKey = block.allDayStartDateKey
        allDayEndDateKey = block.allDayEndDateKey
        deadline = block.deadline
        earliestStart = block.earliestStart
        latestEnd = block.latestEnd
        isUserLocked = block.isUserLocked
        blocksPlanning = block.blocksPlanning
        lifeAreaID = block.semanticLifeArea?.id
        activityCategoryID = block.activityCategory?.id
    }

    func changedFieldCodes(from before: PlanningTrustScheduleState) -> [String] {
        var fields: [String] = []
        if kindRaw != before.kindRaw { fields.append("kind") }
        if planStateRaw != before.planStateRaw { fields.append("planState") }
        if constraintRaw != before.constraintRaw { fields.append("constraint") }
        if timeSemanticsRaw != before.timeSemanticsRaw { fields.append("timeSemantics") }
        if availabilityRaw != before.availabilityRaw { fields.append("availability") }
        if approvalSourceRaw != before.approvalSourceRaw { fields.append("approvalSource") }
        if interval != before.interval { fields.append("interval") }
        if estimatedMinutes != before.estimatedMinutes { fields.append("estimatedMinutes") }
        if timeZoneIdentifier != before.timeZoneIdentifier { fields.append("timeZoneIdentifier") }
        if allDayStartDateKey != before.allDayStartDateKey { fields.append("allDayStartDateKey") }
        if allDayEndDateKey != before.allDayEndDateKey { fields.append("allDayEndDateKey") }
        if deadline != before.deadline { fields.append("deadline") }
        if earliestStart != before.earliestStart { fields.append("earliestStart") }
        if latestEnd != before.latestEnd { fields.append("latestEnd") }
        if isUserLocked != before.isUserLocked { fields.append("isUserLocked") }
        if blocksPlanning != before.blocksPlanning { fields.append("blocksPlanning") }
        if lifeAreaID != before.lifeAreaID { fields.append("lifeArea") }
        if activityCategoryID != before.activityCategoryID { fields.append("activityCategory") }
        return fields.sorted()
    }
}

struct PlanningTrustExecutionOutcomeState: Equatable, Sendable {
    let evidenceRaw: String
    let stateRaw: String
    let start: Date?
    let end: Date?
    let durationSeconds: Int?

    init(_ record: ExecutionRecord) {
        evidenceRaw = record.source.rawValue
        stateRaw = record.executionState.rawValue
        start = record.actualStart
        end = record.actualEnd
        durationSeconds = record.actualDurationSeconds
    }
}

struct PlanningTrustProjectState: Equatable, Sendable {
    let id: UUID
    let status: ProjectStatus
    let pace: PaceState
    let deadline: Date?
    let sortOrder: Int
    let lifeAreaID: UUID?
    let activityCategoryID: UUID?
    let archivedAt: Date?

    init(_ project: Project) {
        id = project.id
        status = project.status
        pace = project.paceState
        deadline = project.deadline
        sortOrder = project.sortOrder
        lifeAreaID = project.lifeArea?.id
        activityCategoryID = project.activityCategory?.id
        archivedAt = project.archivedAt
    }
}

struct PlanningTrustStepState: Equatable, Sendable {
    let id: UUID
    let projectID: UUID?
    let standaloneLifeAreaID: UUID?
    let standaloneActivityCategoryID: UUID?
    let status: WorkItemStatus
    let estimatedMinutes: Int?
    let isCritical: Bool
    let sortOrder: Int
    let completedAt: Date?
    let deadline: WorkItemDeadline
    let title: String
    let notes: String?

    init(_ step: ProjectStep) {
        id = step.id
        projectID = step.project?.id
        standaloneLifeAreaID = step.standaloneLifeArea?.id
        standaloneActivityCategoryID = step.standaloneActivityCategory?.id
        status = step.status
        estimatedMinutes = step.estimatedMinutes
        isCritical = step.isCritical
        sortOrder = step.sortOrder
        completedAt = step.completedAt
        deadline = step.deadline
        title = step.title
        notes = step.notes
    }
}

struct PlanningTrustRoutineState: Equatable, Sendable {
    let id: UUID
    let pace: PaceState
    let normalMinutes: Int?
    let reducedMinutes: Int?
    let minimumMinutes: Int?
    let targetOccurrences: Int
    let sortOrder: Int
    let lifeAreaID: UUID?
    let categoryID: UUID?
    /// The routine's project (V10). Planning gives a routine of a resting project nothing, so a change
    /// of the link is a change of planning input.
    let projectID: UUID?
    let archivedAt: Date?
    let createdAt: Date

    init(_ routine: Routine) {
        id = routine.id
        pace = routine.paceState
        normalMinutes = routine.normalMinutes
        reducedMinutes = routine.reducedMinutes
        minimumMinutes = routine.minimumMinutes
        targetOccurrences = routine.targetOccurrencesPerWeek
        sortOrder = routine.sortOrder
        lifeAreaID = routine.lifeArea?.id
        categoryID = routine.activityCategory?.id
        projectID = routine.projectID
        archivedAt = routine.archivedAt
        createdAt = routine.createdAt
    }
}

struct PlanningTrustRecurringPatternState: Equatable, Sendable {
    let id: UUID
    let kind: RecurringTimePatternKind
    let weekdayMask: Int
    let timeShape: RecurringLocalTimeShape
    let treatment: RecurringTimePatternTreatment
    let activeStartDateKey: String?
    let activeEndDateKey: String?
    let travelBeforeMinutes: Int
    let travelAfterMinutes: Int
    let origin: RecurringTimePatternOrigin

    init(_ pattern: RecurringTimePattern) throws {
        let value = try pattern.value()
        id = value.id
        kind = value.kind
        weekdayMask = value.weekdays.bitmask
        timeShape = value.timeShape
        treatment = value.treatment
        activeStartDateKey = value.activeStartDateKey
        activeEndDateKey = value.activeEndDateKey
        travelBeforeMinutes = value.travelBeforeMinutes
        travelAfterMinutes = value.travelAfterMinutes
        origin = value.origin
    }
}

struct PlanningTrustSourceBaseline: Sendable {
    let projects: [PlanningTrustProjectState]
    let steps: [PlanningTrustStepState]
    let routines: [PlanningTrustRoutineState]
    let recurringPatterns: [PlanningTrustRecurringPatternState]
}

extension PlanningTrustBuilder {
    static func sourceMutations(
        before: PlanningTrustSourceBaseline,
        after: PlanningTrustSourceBaseline
    ) -> [PlanningTrustPlanningSourceMutation] {
        let projects = sourceMutations(
            before: before.projects,
            after: after.projects,
            id: \PlanningTrustProjectState.id,
            build: projectMutation
        )
        let steps = sourceMutations(
            before: before.steps,
            after: after.steps,
            id: \PlanningTrustStepState.id,
            build: stepMutation
        )
        let routines = sourceMutations(
            before: before.routines,
            after: after.routines,
            id: \PlanningTrustRoutineState.id,
            build: routineMutation
        )
        let recurringPatterns = sourceMutations(
            before: before.recurringPatterns,
            after: after.recurringPatterns,
            id: \PlanningTrustRecurringPatternState.id,
            build: recurringPatternMutation
        )
        return (projects + steps + routines + recurringPatterns).sorted {
            if $0.source.kind.rawValue != $1.source.kind.rawValue {
                return $0.source.kind.rawValue < $1.source.kind.rawValue
            }
            return $0.source.id.uuidString < $1.source.id.uuidString
        }
    }

    private static func sourceMutations<State: Equatable>(
        before: [State],
        after: [State],
        id: KeyPath<State, UUID>,
        build: (PlanningTrustMutationOperation, State?, State?) -> PlanningTrustPlanningSourceMutation
    ) -> [PlanningTrustPlanningSourceMutation] {
        let beforeByID = Dictionary(uniqueKeysWithValues: before.map { ($0[keyPath: id], $0) })
        let afterByID = Dictionary(uniqueKeysWithValues: after.map { ($0[keyPath: id], $0) })
        return Set(beforeByID.keys).union(afterByID.keys).compactMap { stableID in
            let old = beforeByID[stableID]
            let new = afterByID[stableID]
            guard old != new else { return nil }
            let provisional = build(.update, old, new)
            let operation: PlanningTrustMutationOperation
            if old == nil {
                operation = .create
            } else if new == nil {
                operation = .delete
            } else if provisional.deltas.count == 1,
                      provisional.deltas[0].field.rawValue.hasSuffix("SortOrder") {
                operation = .reorder
            } else if provisional.deltas.contains(where: {
                $0.field == .projectArchived || $0.field == .routineArchived
            }) {
                let archiveDelta = provisional.deltas.first {
                    $0.field == .projectArchived || $0.field == .routineArchived
                }
                operation = archiveDelta?.after == .boolean(true) ? .archive : .restore
            } else {
                operation = .update
            }
            return build(operation, old, new)
        }
    }

    static func projectMutation(
        operation: PlanningTrustMutationOperation,
        before: PlanningTrustProjectState?,
        after: PlanningTrustProjectState?
    ) -> PlanningTrustPlanningSourceMutation {
        let id = after?.id ?? before!.id
        return PlanningTrustPlanningSourceMutation(
            operation: operation,
            source: PlanningTrustSourceIdentity(kind: .project, id: id),
            deltas: projectDeltas(before: before, after: after)
        )
    }

    static func stepMutation(
        operation: PlanningTrustMutationOperation,
        before: PlanningTrustStepState?,
        after: PlanningTrustStepState?
    ) -> PlanningTrustPlanningSourceMutation {
        let id = after?.id ?? before!.id
        let projectID: UUID?
        if let after {
            projectID = after.projectID
        } else {
            projectID = before?.projectID
        }
        return PlanningTrustPlanningSourceMutation(
            operation: operation,
            source: PlanningTrustSourceIdentity(
                kind: .workItem,
                id: id,
                parentID: projectID
            ),
            deltas: stepDeltas(before: before, after: after)
        )
    }

    static func routineMutation(
        operation: PlanningTrustMutationOperation,
        before: PlanningTrustRoutineState?,
        after: PlanningTrustRoutineState?
    ) -> PlanningTrustPlanningSourceMutation {
        let id = after?.id ?? before!.id
        return PlanningTrustPlanningSourceMutation(
            operation: operation,
            source: PlanningTrustSourceIdentity(kind: .routine, id: id),
            deltas: routineDeltas(before: before, after: after)
        )
    }

    static func recurringPatternMutation(
        operation: PlanningTrustMutationOperation,
        before: PlanningTrustRecurringPatternState?,
        after: PlanningTrustRecurringPatternState?
    ) -> PlanningTrustPlanningSourceMutation {
        let id = after?.id ?? before!.id
        return PlanningTrustPlanningSourceMutation(
            operation: operation,
            source: PlanningTrustSourceIdentity(kind: .recurringTimePattern, id: id),
            deltas: recurringPatternDeltas(before: before, after: after)
        )
    }

    private static func projectDeltas(
        before: PlanningTrustProjectState?,
        after: PlanningTrustProjectState?
    ) -> [PlanningTrustFieldDelta] {
        compact([
            delta(.projectStatus, before.map { .rawValue($0.status.rawValue) }, after.map { .rawValue($0.status.rawValue) }),
            delta(.projectPace, before.map { .rawValue($0.pace.rawValue) }, after.map { .rawValue($0.pace.rawValue) }),
            delta(.projectDeadline, before.map { value($0.deadline) }, after.map { value($0.deadline) }),
            delta(.projectSortOrder, before.map { .integer($0.sortOrder) }, after.map { .integer($0.sortOrder) }),
            delta(.projectLifeArea, before.map { value($0.lifeAreaID) }, after.map { value($0.lifeAreaID) }),
            delta(.projectArchived, before.map { .boolean($0.archivedAt != nil) }, after.map { .boolean($0.archivedAt != nil) }),
            delta(
                .projectActivityCategory,
                before.map { value($0.activityCategoryID) },
                after.map { value($0.activityCategoryID) }
            ),
        ])
    }

    private static func stepDeltas(
        before: PlanningTrustStepState?,
        after: PlanningTrustStepState?
    ) -> [PlanningTrustFieldDelta] {
        var deltas = compact([
            delta(.workItemStatus, before.map { .rawValue($0.status.rawValue) }, after.map { .rawValue($0.status.rawValue) }),
            delta(
                .workItemEstimatedMinutes,
                before?.estimatedMinutes.map { .integer($0) },
                after?.estimatedMinutes.map { .integer($0) }
            ),
            delta(.workItemIsCritical, before.map { .boolean($0.isCritical) }, after.map { .boolean($0.isCritical) }),
            delta(.workItemSortOrder, before.map { .integer($0.sortOrder) }, after.map { .integer($0.sortOrder) }),
            delta(.workItemCompletedAt, before.map { value($0.completedAt) }, after.map { value($0.completedAt) }),
            delta(.workItemProject, before.map { value($0.projectID) }, after.map { value($0.projectID) }),
            delta(
                .workItemStandaloneLifeArea,
                before.map { value($0.standaloneLifeAreaID) },
                after.map { value($0.standaloneLifeAreaID) }
            ),
            delta(
                .workItemStandaloneActivityCategory,
                before.map { value($0.standaloneActivityCategoryID) },
                after.map { value($0.standaloneActivityCategoryID) }
            ),
            delta(
                .workItemDeadlineKind,
                before.map { .rawValue($0.deadline.kind.rawValue) },
                after.map { .rawValue($0.deadline.kind.rawValue) }
            ),
            delta(
                .workItemDeadlineLocalDateKey,
                before.map { value($0.deadline.localDateKey) },
                after.map { value($0.deadline.localDateKey) }
            ),
            delta(
                .workItemDeadlineTimeZoneIdentifier,
                before.map { value($0.deadline.timeZoneIdentifier) },
                after.map { value($0.deadline.timeZoneIdentifier) }
            ),
            delta(
                .workItemDeadlineExactDate,
                before.map { value($0.deadline.exactDate) },
                after.map { value($0.deadline.exactDate) }
            ),
        ])
        if let before, let after, before.title != after.title {
            deltas.append(PlanningTrustFieldDelta(
                field: .workItemTitleContentChanged,
                before: .boolean(false),
                after: .boolean(true)
            ))
        }
        if let before, let after, before.notes != after.notes {
            deltas.append(PlanningTrustFieldDelta(
                field: .workItemNotesContentChanged,
                before: .boolean(false),
                after: .boolean(true)
            ))
        }
        return deltas.sorted { $0.field.rawValue < $1.field.rawValue }
    }

    private static func routineDeltas(
        before: PlanningTrustRoutineState?,
        after: PlanningTrustRoutineState?
    ) -> [PlanningTrustFieldDelta] {
        compact([
            delta(.routinePace, before.map { .rawValue($0.pace.rawValue) }, after.map { .rawValue($0.pace.rawValue) }),
            delta(.routineNormalMinutes, before.map { value($0.normalMinutes) }, after.map { value($0.normalMinutes) }),
            delta(.routineReducedMinutes, before.map { value($0.reducedMinutes) }, after.map { value($0.reducedMinutes) }),
            delta(.routineMinimumMinutes, before.map { value($0.minimumMinutes) }, after.map { value($0.minimumMinutes) }),
            delta(.routineTargetOccurrences, before.map { .integer($0.targetOccurrences) }, after.map { .integer($0.targetOccurrences) }),
            delta(.routineSortOrder, before.map { .integer($0.sortOrder) }, after.map { .integer($0.sortOrder) }),
            delta(.routineLifeArea, before.map { value($0.lifeAreaID) }, after.map { value($0.lifeAreaID) }),
            delta(.routineActivityCategory, before.map { value($0.categoryID) }, after.map { value($0.categoryID) }),
            delta(.routineProject, before.map { value($0.projectID) }, after.map { value($0.projectID) }),
            delta(.routineArchived, before.map { .boolean($0.archivedAt != nil) }, after.map { .boolean($0.archivedAt != nil) }),
            delta(.routineCreatedAt, before.map { .date($0.createdAt) }, after.map { .date($0.createdAt) }),
        ])
    }

    private static func recurringPatternDeltas(
        before: PlanningTrustRecurringPatternState?,
        after: PlanningTrustRecurringPatternState?
    ) -> [PlanningTrustFieldDelta] {
        compact([
            delta(.recurringPatternKind, before.map { .rawValue($0.kind.rawValue) }, after.map { .rawValue($0.kind.rawValue) }),
            delta(.recurringPatternWeekdayMask, before.map { .integer($0.weekdayMask) }, after.map { .integer($0.weekdayMask) }),
            delta(.recurringPatternTimeShape, before.map { shapeRaw($0.timeShape) }, after.map { shapeRaw($0.timeShape) }),
            delta(.recurringPatternStartMinute, before.map { .integer(shapeStart($0.timeShape)) }, after.map { .integer(shapeStart($0.timeShape)) }),
            delta(.recurringPatternDurationMinutes, before.map { value(shapeDuration($0.timeShape)) }, after.map { value(shapeDuration($0.timeShape)) }),
            delta(.recurringPatternWindowLengthMinutes, before.map { value(shapeWindowLength($0.timeShape)) }, after.map { value(shapeWindowLength($0.timeShape)) }),
            delta(.recurringPatternRequiredProtectedMinutes, before.map { value(shapeRequired($0.timeShape)) }, after.map { value(shapeRequired($0.timeShape)) }),
            delta(.recurringPatternTreatment, before.map { .rawValue($0.treatment.rawValue) }, after.map { .rawValue($0.treatment.rawValue) }),
            delta(.recurringPatternActiveStart, before.map { value($0.activeStartDateKey) }, after.map { value($0.activeStartDateKey) }),
            delta(.recurringPatternActiveEnd, before.map { value($0.activeEndDateKey) }, after.map { value($0.activeEndDateKey) }),
            delta(.recurringPatternTravelBefore, before.map { .integer($0.travelBeforeMinutes) }, after.map { .integer($0.travelBeforeMinutes) }),
            delta(.recurringPatternTravelAfter, before.map { .integer($0.travelAfterMinutes) }, after.map { .integer($0.travelAfterMinutes) }),
            delta(.recurringPatternOrigin, before.map { .rawValue($0.origin.rawValue) }, after.map { .rawValue($0.origin.rawValue) }),
        ])
    }

    private static func shapeRaw(_ shape: RecurringLocalTimeShape) -> PlanningTrustSemanticValue {
        switch shape {
        case .fixed: .rawValue(RecurringTimeShapeKind.fixed.rawValue)
        case .flexibleProtected: .rawValue(RecurringTimeShapeKind.flexibleProtected.rawValue)
        }
    }

    private static func shapeStart(_ shape: RecurringLocalTimeShape) -> Int {
        switch shape {
        case .fixed(let start, _), .flexibleProtected(let start, _, _): start
        }
    }

    private static func shapeDuration(_ shape: RecurringLocalTimeShape) -> Int? {
        if case .fixed(_, let duration) = shape { return duration }
        return nil
    }

    private static func shapeWindowLength(_ shape: RecurringLocalTimeShape) -> Int? {
        if case .flexibleProtected(_, let length, _) = shape { return length }
        return nil
    }

    private static func shapeRequired(_ shape: RecurringLocalTimeShape) -> Int? {
        if case .flexibleProtected(_, _, let required) = shape { return required }
        return nil
    }

    private static func delta(
        _ field: PlanningTrustPlanningSourceField,
        _ before: PlanningTrustSemanticValue?,
        _ after: PlanningTrustSemanticValue?
    ) -> PlanningTrustFieldDelta? {
        let before = before ?? .absent
        let after = after ?? .absent
        guard before != after else { return nil }
        return PlanningTrustFieldDelta(field: field, before: before, after: after)
    }

    private static func value(_ value: Date?) -> PlanningTrustSemanticValue {
        value.map(PlanningTrustSemanticValue.date) ?? .absent
    }

    private static func value(_ value: UUID?) -> PlanningTrustSemanticValue {
        value.map(PlanningTrustSemanticValue.identifier) ?? .absent
    }

    private static func value(_ value: Int?) -> PlanningTrustSemanticValue {
        value.map(PlanningTrustSemanticValue.integer) ?? .absent
    }

    private static func value(_ value: String?) -> PlanningTrustSemanticValue {
        value.map(PlanningTrustSemanticValue.rawValue) ?? .absent
    }

    private static func compact(
        _ values: [PlanningTrustFieldDelta?]
    ) -> [PlanningTrustFieldDelta] {
        values.compactMap { $0 }.sorted { $0.field.rawValue < $1.field.rawValue }
    }
}
