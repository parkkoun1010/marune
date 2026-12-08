import Foundation
import SwiftData

/// The operational records of a V10 store, read with the V10 types. The mapping of V10's twelve own
/// classes is the one the V10 build used for backups, copied unchanged when V11 became current: a
/// routine and a pattern have `projectID`, and there is no import origin or week target. The intent and
/// Trust event, which V11 still shares, use the current mapping. A V10 generation can still be read for
/// migration and validation.
enum MaruneSchemaV10Records {
    static let schemaVersion = StoreGenerationSchemaVersion.v10.rawValue

    static func snapshot(
        _ context: ModelContext,
        capturedAt: Date
    ) throws -> OperationalRealitySnapshot {
        OperationalRealitySnapshot(
            capturedAt: capturedAt,
            sourceSchemaVersion: schemaVersion,
            recordsByModel: [
                .lifeArea: try context.fetch(FetchDescriptor<MaruneSchemaV10.LifeArea>()).map(record),
                .activityCategory: try context.fetch(
                    FetchDescriptor<MaruneSchemaV10.ActivityCategory>()
                ).map(record),
                .project: try context.fetch(FetchDescriptor<MaruneSchemaV10.Project>()).map(record),
                .workItem: try context.fetch(FetchDescriptor<MaruneSchemaV10.WorkItem>()).map(record),
                .routine: try context.fetch(FetchDescriptor<MaruneSchemaV10.Routine>()).map(record),
                .scheduledBlock: try context.fetch(
                    FetchDescriptor<MaruneSchemaV10.ScheduledBlock>()
                ).map(record),
                .projectWorkBlock: try context.fetch(
                    FetchDescriptor<MaruneSchemaV10.ProjectWorkBlock>()
                ).map(record),
                .routineOccurrence: try context.fetch(
                    FetchDescriptor<MaruneSchemaV10.RoutineOccurrence>()
                ).map(record),
                .executionRecord: try context.fetch(
                    FetchDescriptor<MaruneSchemaV10.ExecutionRecord>()
                ).map(record),
                .executionSession: try context.fetch(
                    FetchDescriptor<MaruneSchemaV10.ExecutionSession>()
                ).map(record),
                .externalEventLink: try context.fetch(
                    FetchDescriptor<MaruneSchemaV10.ExternalEventLink>()
                ).map(record),
                .confirmedPlanningIntent: try context.fetch(
                    FetchDescriptor<MaruneSchemaV10.ConfirmedPlanningIntent>()
                ).map(ScheduleStoreActor.backupRecord),
                .planningTrustEvent: try context.fetch(
                    FetchDescriptor<MaruneSchemaV10.PlanningTrustEvent>()
                ).map(ScheduleStoreActor.backupRecord),
                .recurringTimePattern: try context.fetch(
                    FetchDescriptor<MaruneSchemaV10.RecurringTimePattern>()
                ).map(record),
            ]
        )
    }

    static func record(_ value: MaruneSchemaV10.LifeArea) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .lifeArea, id: value.id, payload: [
            "name": .string(value.name), "sortOrder": .int(value.sortOrder),
            "symbolName": .string(value.symbolName), "createdAt": .date(value.createdAt),
            "updatedAt": .date(value.updatedAt), "archivedAt": .date(value.archivedAt),
            "colorHex": .string(value.colorHex),
        ])
    }

    static func record(_ value: MaruneSchemaV10.ActivityCategory) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .activityCategory, id: value.id, payload: [
            "name": .string(value.name), "sortOrder": .int(value.sortOrder),
            "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
            "archivedAt": .date(value.archivedAt), "lifeAreaID": .uuid(value.lifeArea?.id),
        ])
    }

    static func record(_ value: MaruneSchemaV10.Project) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .project, id: value.id, payload: [
            "title": .string(value.title), "notes": .string(value.notes),
            "outcome": .string(value.outcome), "completionCriteria": .string(value.completionCriteria),
            "deadline": .date(value.deadline), "statusRaw": .string(value.statusRaw),
            "paceStateRaw": .string(value.paceStateRaw), "sortOrder": .int(value.sortOrder),
            "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
            "archivedAt": .date(value.archivedAt), "lifeAreaID": .uuid(value.lifeArea?.id),
            "activityCategoryID": .uuid(value.activityCategory?.id),
        ])
    }

    static func record(_ value: MaruneSchemaV10.WorkItem) -> OperationalBackupRecord {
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

    static func record(_ value: MaruneSchemaV10.Routine) -> OperationalBackupRecord {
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
        ])
    }

    static func record(_ value: MaruneSchemaV10.ScheduledBlock) -> OperationalBackupRecord {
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
            "createdAt": .date(value.createdAt), "updatedAt": .date(value.updatedAt),
            "lifeAreaID": .uuid(value.lifeArea?.id),
            "activityCategoryID": .uuid(value.activityCategory?.id),
        ])
    }

    static func record(_ value: MaruneSchemaV10.ProjectWorkBlock) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .projectWorkBlock, id: value.id, payload: [
            "projectIDSnapshot": .uuid(value.projectIDSnapshot),
            "workItemIDSnapshot": .uuid(value.workItemIDSnapshot),
            "projectTitleSnapshot": .string(value.projectTitleSnapshot),
            "workItemTitleSnapshot": .string(value.workItemTitleSnapshot),
            "estimatedMinutesSnapshot": .int(value.estimatedMinutesSnapshot),
            "createdAt": .date(value.createdAt), "workItemID": .uuid(value.workItem?.id),
            "scheduledBlockID": .uuid(value.scheduledBlock?.id),
        ])
    }

    static func record(_ value: MaruneSchemaV10.RoutineOccurrence) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .routineOccurrence, id: value.id, payload: [
            "routineIDSnapshot": .uuid(value.routineIDSnapshot),
            "titleSnapshot": .string(value.titleSnapshot),
            "durationVariantRaw": .string(value.durationVariantRaw),
            "plannedMinutesSnapshot": .int(value.plannedMinutesSnapshot),
            "generationKey": .string(value.generationKey), "createdAt": .date(value.createdAt),
            "routineID": .uuid(value.routine?.id), "scheduledBlockID": .uuid(value.scheduledBlock?.id),
        ])
    }

    static func record(_ value: MaruneSchemaV10.ExecutionRecord) -> OperationalBackupRecord {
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

    static func record(_ value: MaruneSchemaV10.ExecutionSession) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .executionSession, id: value.id, payload: [
            "startedAt": .date(value.startedAt), "endedAt": .date(value.endedAt),
            "durationSeconds": .int(value.durationSeconds), "sourceRaw": .string(value.sourceRaw),
            "deviceID": .string(value.deviceID), "createdAt": .date(value.createdAt),
            "updatedAt": .date(value.updatedAt), "recordID": .uuid(value.record?.id),
        ])
    }

    static func record(_ value: MaruneSchemaV10.ExternalEventLink) -> OperationalBackupRecord {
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

    static func record(_ value: MaruneSchemaV10.RecurringTimePattern) -> OperationalBackupRecord {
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
            "createdAt": .date(value.createdAt),
            "updatedAt": .date(value.updatedAt),
        ])
    }
}
