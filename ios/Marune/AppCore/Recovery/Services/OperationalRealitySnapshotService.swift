import Foundation
import SwiftData

extension ScheduleStoreActor {
    func lifeAreaInvariantStatus(
        at capturedAt: Date = Date()
    ) throws -> LifeAreaInvariantStatus {
        LifeAreaInvariantEvaluator.evaluate(
            try captureOperationalReality(at: capturedAt)
        )
    }

    func captureOperationalReality(
        at capturedAt: Date = Date()
    ) throws -> OperationalRealitySnapshot {
        try operationalGate.withSnapshotAccess {
            guard !modelContext.hasChanges else {
                throw OperationalRecoveryError.snapshotHasPendingChanges
            }
            let context = ModelContext(modelContainer)
            context.autosaveEnabled = false
            guard !context.hasChanges else {
                throw OperationalRecoveryError.snapshotHasPendingChanges
            }
            return try Self.operationalSnapshot(of: context, capturedAt: capturedAt)
        }
    }

    /// Every record of the current schema in `context`, with the backup mapping below.
    static func operationalSnapshot(
        of context: ModelContext,
        capturedAt: Date
    ) throws -> OperationalRealitySnapshot {
        try OperationalRealitySnapshot(
            capturedAt: capturedAt,
            recordsByModel: [
                .lifeArea: context.fetch(FetchDescriptor<LifeArea>()).map(Self.backupRecord),
                .activityCategory: context.fetch(FetchDescriptor<ActivityCategory>()).map(Self.backupRecord),
                .project: context.fetch(FetchDescriptor<Project>()).map(Self.backupRecord),
                .workItem: context.fetch(FetchDescriptor<WorkItem>()).map(Self.backupRecord),
                .routine: context.fetch(FetchDescriptor<Routine>()).map(Self.backupRecord),
                .scheduledBlock: context.fetch(FetchDescriptor<ScheduledBlock>()).map(Self.backupRecord),
                .projectWorkBlock: context.fetch(FetchDescriptor<ProjectWorkBlock>()).map(Self.backupRecord),
                .routineOccurrence: context.fetch(FetchDescriptor<RoutineOccurrence>()).map(Self.backupRecord),
                .executionRecord: context.fetch(FetchDescriptor<ExecutionRecord>()).map(Self.backupRecord),
                .executionSession: context.fetch(FetchDescriptor<ExecutionSession>()).map(Self.backupRecord),
                .externalEventLink: context.fetch(FetchDescriptor<ExternalEventLink>()).map(Self.backupRecord),
                .confirmedPlanningIntent: context.fetch(FetchDescriptor<ConfirmedPlanningIntent>()).map(Self.backupRecord),
                .planningTrustEvent: context.fetch(FetchDescriptor<PlanningTrustEvent>()).map(Self.backupRecord),
                .recurringTimePattern: context.fetch(FetchDescriptor<RecurringTimePattern>()).map(Self.backupRecord),
                .importOrigin: context.fetch(FetchDescriptor<ImportOrigin>()).map(Self.backupRecord),
                .weekTarget: context.fetch(FetchDescriptor<WeekTarget>()).map(Self.backupRecord),
            ]
        )
    }

    static func backupRecord(_ value: LifeArea) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .lifeArea, id: value.id, payload: [
            "name": .string(value.name), "sortOrder": .int(value.sortOrder),
            "symbolName": .string(value.symbolName), "createdAt": .date(value.createdAt),
            "updatedAt": .date(value.updatedAt), "archivedAt": .date(value.archivedAt),
            "colorHex": .string(value.colorHex),
        ])
    }

    static func backupRecord(_ value: ActivityCategory) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .activityCategory, id: value.id, payload: [
            "name": .string(value.name), "sortOrder": .int(value.sortOrder),
            "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
            "archivedAt": .date(value.archivedAt), "lifeAreaID": .uuid(value.lifeArea?.id),
        ])
    }

    static func backupRecord(_ value: Project) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .project, id: value.id, payload: [
            "title": .string(value.title), "notes": .string(value.notes),
            "outcome": .string(value.outcome), "completionCriteria": .string(value.completionCriteria),
            "deadline": .date(value.deadline), "statusRaw": .string(value.statusRaw),
            "paceStateRaw": .string(value.paceStateRaw), "sortOrder": .int(value.sortOrder),
            "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
            "archivedAt": .date(value.archivedAt), "lifeAreaID": .uuid(value.lifeArea?.id),
            "activityCategoryID": .uuid(value.activityCategory?.id),
            "availableWindowsData": .data(value.availableWindowsData),
        ])
    }

    static func backupRecord(_ value: WorkItem) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .workItem, id: value.id, payload: [
            "title": .string(value.title), "notes": .string(value.notes),
            "statusRaw": .string(value.statusRaw), "estimatedMinutes": .int(value.estimatedMinutes),
            "isCritical": .boolean(value.isCritical), "sortOrder": .int(value.sortOrder),
            "completedAt": .date(value.completedAt), "createdAt": .date(value.createdAt),
            "updatedAt": .date(value.updatedAt), "projectID": .uuid(value.project?.id),
            "standaloneLifeAreaID": .uuid(value.standaloneLifeArea?.id),
            "standaloneActivityCategoryID": .uuid(value.standaloneActivityCategory?.id),
            "deadlineKindRaw": .string(value.deadlineKindRaw),
            "deadlineLocalDateKey": .string(value.deadlineLocalDateKey),
            "deadlineTimeZoneIdentifier": .string(value.deadlineTimeZoneIdentifier),
            "deadlineExactDate": .date(value.deadlineExactDate),
        ])
    }

    static func backupRecord(_ value: Routine) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .routine, id: value.id, payload: [
            "title": .string(value.title), "notes": .string(value.notes),
            "paceStateRaw": .string(value.paceStateRaw), "normalMinutes": .int(value.normalMinutes),
            "reducedMinutes": .int(value.reducedMinutes), "minimumMinutes": .int(value.minimumMinutes),
            "targetOccurrencesPerWeek": .int(value.targetOccurrencesPerWeek),
            "sortOrder": .int(value.sortOrder), "createdAt": .date(value.createdAt),
            "updatedAt": .date(value.updatedAt), "archivedAt": .date(value.archivedAt),
            "lifeAreaID": .uuid(value.lifeArea?.id),
            "activityCategoryID": .uuid(value.activityCategory?.id),
            "projectID": .uuid(value.projectID),
            "availableWindowsData": .data(value.availableWindowsData),
        ])
    }

    static func backupRecord(_ value: ScheduledBlock) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .scheduledBlock, id: value.id, payload: [
            "title": .string(value.title), "notes": .string(value.notes),
            "location": .string(value.location), "kindRaw": .string(value.kindRaw),
            "planStateRaw": .string(value.planStateRaw), "constraintRaw": .string(value.constraintRaw),
            "timeSemanticsRaw": .string(value.timeSemanticsRaw),
            "availabilityRaw": .string(value.availabilityRaw),
            "approvalSourceRaw": .string(value.approvalSourceRaw),
            "plannedStart": .date(value.plannedStart), "plannedEnd": .date(value.plannedEnd),
            "estimatedMinutes": .int(value.estimatedMinutes),
            "timeZoneIdentifier": .string(value.timeZoneIdentifier),
            "isAllDay": .boolean(value.isAllDay),
            "allDayStartDateKey": .string(value.allDayStartDateKey),
            "allDayEndDateKey": .string(value.allDayEndDateKey),
            "deadline": .date(value.deadline), "earliestStart": .date(value.earliestStart),
            "latestEnd": .date(value.latestEnd), "isUserLocked": .boolean(value.isUserLocked),
            "blocksPlanning": .boolean(value.blocksPlanning), "approvedAt": .date(value.approvedAt),
            "cancelledAt": .date(value.cancelledAt), "supersededAt": .date(value.supersededAt),
            "supersededByBlockID": .uuid(value.supersededByBlockID),
            "cancellationReasonRaw": .string(value.cancellationReasonRaw),
            "pushedOutByBlockID": .uuid(value.pushedOutByBlockID),
            "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
            "lifeAreaID": .uuid(value.lifeArea?.id),
            "activityCategoryID": .uuid(value.activityCategory?.id),
        ])
    }

    static func backupRecord(_ value: ProjectWorkBlock) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .projectWorkBlock, id: value.id, payload: [
            "projectIDSnapshot": .uuid(value.projectIDSnapshot),
            "workItemIDSnapshot": .uuid(value.workItemIDSnapshot),
            "projectTitleSnapshot": .string(value.projectTitleSnapshot),
            "workItemTitleSnapshot": .string(value.workItemTitleSnapshot),
            "estimatedMinutesSnapshot": .int(value.estimatedMinutesSnapshot),
            "generationKey": .string(value.generationKey),
            "createdAt": .date(value.createdAt), "workItemID": .uuid(value.workItem?.id),
            "scheduledBlockID": .uuid(value.scheduledBlock?.id),
        ])
    }

    static func backupRecord(_ value: RoutineOccurrence) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .routineOccurrence, id: value.id, payload: [
            "routineIDSnapshot": .uuid(value.routineIDSnapshot),
            "titleSnapshot": .string(value.titleSnapshot),
            "durationVariantRaw": .string(value.durationVariantRaw),
            "plannedMinutesSnapshot": .int(value.plannedMinutesSnapshot),
            "generationKey": .string(value.generationKey), "createdAt": .date(value.createdAt),
            "routineID": .uuid(value.routine?.id), "scheduledBlockID": .uuid(value.scheduledBlock?.id),
        ])
    }

    static func backupRecord(_ value: ExecutionRecord) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .executionRecord, id: value.id, payload: [
            "executionStateRaw": .string(value.executionStateRaw), "sourceRaw": .string(value.sourceRaw),
            "scheduledBlockIDSnapshot": .uuid(value.scheduledBlockIDSnapshot),
            "actualStart": .date(value.actualStart), "actualEnd": .date(value.actualEnd),
            "actualDurationSeconds": .int(value.actualDurationSeconds),
            "plannedPercentage": .double(value.plannedPercentage), "titleSnapshot": .string(value.titleSnapshot),
            "originKindRaw": .string(value.originKindRaw), "routineIDSnapshot": .uuid(value.routineIDSnapshot),
            "workItemIDSnapshot": .uuid(value.workItemIDSnapshot),
            "lifeAreaIDSnapshot": .uuid(value.lifeAreaIDSnapshot),
            "categoryIDSnapshot": .uuid(value.categoryIDSnapshot),
            "plannedStartSnapshot": .date(value.plannedStartSnapshot),
            "plannedEndSnapshot": .date(value.plannedEndSnapshot),
            "durationVariantSnapshot": .string(value.durationVariantSnapshot),
            "finalizedAt": .date(value.finalizedAt), "voidedAt": .date(value.voidedAt),
            "supersedesRecordID": .uuid(value.supersedesRecordID),
            "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
            "scheduledBlockID": .uuid(value.scheduledBlock?.id),
        ])
    }

    static func backupRecord(_ value: ExecutionSession) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .executionSession, id: value.id, payload: [
            "startedAt": .date(value.startedAt), "endedAt": .date(value.endedAt),
            "durationSeconds": .int(value.durationSeconds), "sourceRaw": .string(value.sourceRaw),
            "deviceID": .string(value.deviceID), "createdAt": .date(value.createdAt),
            "updatedAt": .date(value.updatedAt), "recordID": .uuid(value.record?.id),
        ])
    }

    static func backupRecord(_ value: ExternalEventLink) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .externalEventLink, id: value.id, payload: [
            "providerRaw": .string(value.providerRaw),
            "externalIdentifier": .string(value.externalIdentifier), "seriesKey": .string(value.seriesKey),
            "originalOccurrenceDate": .date(value.originalOccurrenceDate),
            "originalOccurrenceLocalDateKey": .string(value.originalOccurrenceLocalDateKey),
            "isDetachedOccurrence": .boolean(value.isDetachedOccurrence),
            "acceptedContentHash": .string(value.acceptedContentHash),
            "sourceFingerprint": .string(value.sourceFingerprint),
            "calendarFingerprint": .string(value.calendarFingerprint),
            "calendarTitleSnapshot": .string(value.calendarTitleSnapshot),
            "sourceTitleSnapshot": .string(value.sourceTitleSnapshot),
            "lastSeenAt": .date(value.lastSeenAt), "sourceMissingAt": .date(value.sourceMissingAt),
            "detachedAt": .date(value.detachedAt), "ignoredRemovalHash": .string(value.ignoredRemovalHash),
            "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
            "scheduledBlockID": .uuid(value.scheduledBlock?.id),
        ])
    }

    static func backupRecord(_ value: ConfirmedPlanningIntent) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .confirmedPlanningIntent, id: value.id, payload: [
            "sourceKindRaw": .string(value.sourceKindRaw), "sourceStableID": .uuid(value.sourceStableID),
            "scopeRaw": .string(value.scopeRaw), "effectiveStart": .date(value.effectiveStart),
            "effectiveEnd": .date(value.effectiveEnd), "strengthRaw": .string(value.strengthRaw),
            "roleRaw": .string(value.roleRaw), "targetModeRaw": .string(value.targetModeRaw),
            "targetUnitRaw": .string(value.targetUnitRaw), "minimumValue": .int(value.minimumValue),
            "desiredValue": .int(value.desiredValue), "targetHorizonRaw": .string(value.targetHorizonRaw),
            "targetUntil": .date(value.targetUntil),
            "confirmationOriginRaw": .string(value.confirmationOriginRaw),
            "confirmedAt": .date(value.confirmedAt), "createdAt": .date(value.createdAt),
            "updatedAt": .date(value.updatedAt),
        ])
    }

    static func backupRecord(_ value: PlanningTrustEvent) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .planningTrustEvent, id: value.id, payload: [
            "ledgerEpochID": .uuid(value.ledgerEpochID), "localOrdinal": .int64(value.localOrdinal),
            "eventKindRaw": .string(value.eventKindRaw),
            "consentBoundaryRaw": .string(value.consentBoundaryRaw), "occurredAt": .date(value.occurredAt),
            "revisionScopeVersion": .string(value.revisionScopeVersion),
            "revisionScopeData": .data(value.revisionScopeData),
            "beforePlanningRevision": .string(value.beforePlanningRevision),
            "afterPlanningRevision": .string(value.afterPlanningRevision),
            "correlationKindRaw": .string(value.correlationKindRaw),
            "correlationIDRaw": .string(value.correlationIDRaw),
            "payloadVersion": .string(value.payloadVersion), "payloadData": .data(value.payloadData),
            "payloadFingerprint": .string(value.payloadFingerprint),
            "createdAt": .date(value.createdAt),
        ])
    }

    static func backupRecord(
        _ value: RecurringTimePattern
    ) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .recurringTimePattern, id: value.id, payload: [
            "label": .string(value.label),
            "kindRaw": .string(value.kindRaw),
            "weekdayMask": .int(value.weekdayMask),
            "timeShapeRaw": .string(value.timeShapeRaw),
            "startMinute": .int(value.startMinute),
            "durationMinutes": .int(value.durationMinutes),
            "windowLengthMinutes": .int(value.windowLengthMinutes),
            "requiredProtectedMinutes": .int(value.requiredProtectedMinutes),
            "treatmentRaw": .string(value.treatmentRaw),
            "activeStartDateKey": .string(value.activeStartDateKey),
            "activeEndDateKey": .string(value.activeEndDateKey),
            "travelBeforeMinutes": .int(value.travelBeforeMinutes),
            "travelAfterMinutes": .int(value.travelAfterMinutes),
            "originRaw": .string(value.originRaw),
            "provenanceProviderRaw": .string(value.provenanceProviderRaw),
            "provenanceCalendarIdentifier": .string(value.provenanceCalendarIdentifier),
            "provenanceEventIdentifier": .string(value.provenanceEventIdentifier),
            "lifeAreaID": .uuid(value.lifeAreaID),
            "projectID": .uuid(value.projectID),
            "routineID": .uuid(value.routineID),
            "workItemID": .uuid(value.workItemID),
            "createdAt": .date(value.createdAt),
            "updatedAt": .date(value.updatedAt),
        ])
    }

    static func backupRecord(_ value: ImportOrigin) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .importOrigin, id: value.id, payload: [
            "originKey": .string(value.originKey), "scheduledBlockID": .uuid(value.scheduledBlockID),
            "createdAt": .date(value.createdAt),
        ])
    }

    static func backupRecord(_ value: WeekTarget) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .weekTarget, id: value.id, payload: [
            "weekStart": .date(value.weekStart), "targetKindRaw": .string(value.targetKindRaw),
            "targetID": .uuid(value.targetID), "deltaMinutes": .int(value.deltaMinutes),
        ])
    }
}
