import Foundation
import SwiftData

struct OperationalSnapshotImporter: Sendable {
    @MainActor
    func importSnapshot(
        _ snapshot: OperationalRealitySnapshot,
        to storeURL: URL
    ) throws {
        let persistence = try PersistenceController.temporaryDisk(at: storeURL)
        let context = ModelContext(persistence.container)
        context.autosaveEnabled = false
        do {
            try context.transaction {
                let values = try insertFirstPass(snapshot, context: context)
                try connectSecondPass(snapshot, values: values)
            }
        } catch {
            context.rollback()
            if let typed = error as? OperationalRecoveryError { throw typed }
            throw OperationalRecoveryError.persistenceFailure
        }
    }

    private struct Inserted {
        var lifeAreas: [UUID: LifeArea] = [:]
        var categories: [UUID: ActivityCategory] = [:]
        var projects: [UUID: Project] = [:]
        var workItems: [UUID: WorkItem] = [:]
        var routines: [UUID: Routine] = [:]
        var blocks: [UUID: ScheduledBlock] = [:]
        var projectDetails: [UUID: ProjectWorkBlock] = [:]
        var routineDetails: [UUID: RoutineOccurrence] = [:]
        var records: [UUID: ExecutionRecord] = [:]
        var sessions: [UUID: ExecutionSession] = [:]
        var links: [UUID: ExternalEventLink] = [:]
        var recurringPatterns: [UUID: RecurringTimePattern] = [:]
    }

    private func insertFirstPass(
        _ snapshot: OperationalRealitySnapshot,
        context: ModelContext
    ) throws -> Inserted {
        var result = Inserted()
        for record in snapshot.records(.lifeArea) {
            let p = record.payload
            let value = LifeArea(
                id: try id(record), name: try string(p, "name"),
                sortOrder: try int(p, "sortOrder"), symbolName: optionalString(p, "symbolName"),
                createdAt: try date(p, "createdAt"), updatedAt: try date(p, "updatedAt"),
                archivedAt: optionalDate(p, "archivedAt"),
                // V9. An older package reaches here translated, its colors given by list order.
                colorHex: optionalString(p, "colorHex")
            )
            context.insert(value); result.lifeAreas[value.id] = value
        }
        for record in snapshot.records(.activityCategory) {
            let p = record.payload
            let value = ActivityCategory(
                id: try id(record), name: try string(p, "name"),
                sortOrder: try int(p, "sortOrder"), createdAt: try date(p, "createdAt"),
                updatedAt: try date(p, "updatedAt"), archivedAt: optionalDate(p, "archivedAt")
            )
            context.insert(value); result.categories[value.id] = value
        }
        for record in snapshot.records(.project) {
            let p = record.payload
            let value = Project(
                id: try id(record), title: try string(p, "title"), notes: optionalString(p, "notes"),
                outcome: optionalString(p, "outcome"),
                completionCriteria: optionalString(p, "completionCriteria"),
                deadline: optionalDate(p, "deadline"),
                status: ProjectStatus(rawValue: try string(p, "statusRaw")) ?? .fallback,
                paceState: PaceState(rawValue: try string(p, "paceStateRaw")) ?? .fallback,
                sortOrder: try int(p, "sortOrder"), createdAt: try date(p, "createdAt"),
                updatedAt: try date(p, "updatedAt"), archivedAt: optionalDate(p, "archivedAt")
            )
            value.statusRaw = try string(p, "statusRaw")
            value.paceStateRaw = try string(p, "paceStateRaw")
            value.availableWindowsData = optionalData(p, "availableWindowsData")
            context.insert(value); result.projects[value.id] = value
        }
        for record in snapshot.records(.workItem) {
            let p = record.payload
            let deadline = try workItemDeadline(p, legacyV5: snapshot.sourceSchemaVersion == "MaruneSchemaV5")
            let value = WorkItem(
                id: try id(record), title: try string(p, "title"), notes: optionalString(p, "notes"),
                status: WorkItemStatus(rawValue: try string(p, "statusRaw")) ?? .fallback,
                estimatedMinutes: optionalInt(p, "estimatedMinutes").flatMap { $0 > 0 ? $0 : nil },
                isCritical: try bool(p, "isCritical"), sortOrder: try int(p, "sortOrder"),
                completedAt: optionalDate(p, "completedAt"), deadline: deadline,
                createdAt: try date(p, "createdAt"),
                updatedAt: try date(p, "updatedAt")
            )
            value.statusRaw = try string(p, "statusRaw")
            context.insert(value); result.workItems[value.id] = value
        }
        for record in snapshot.records(.routine) {
            let p = record.payload
            let value = Routine(
                id: try id(record), title: try string(p, "title"), notes: optionalString(p, "notes"),
                paceState: PaceState(rawValue: try string(p, "paceStateRaw")) ?? .fallback,
                normalMinutes: optionalInt(p, "normalMinutes"),
                reducedMinutes: optionalInt(p, "reducedMinutes"),
                minimumMinutes: optionalInt(p, "minimumMinutes"),
                targetOccurrencesPerWeek: try int(p, "targetOccurrencesPerWeek"),
                sortOrder: try int(p, "sortOrder"),
                // V10. Kept as it is, even when it names no project: the app reads that as none.
                projectID: optionalUUID(p, "projectID"),
                createdAt: try date(p, "createdAt"),
                updatedAt: try date(p, "updatedAt"), archivedAt: optionalDate(p, "archivedAt")
            )
            value.paceStateRaw = try string(p, "paceStateRaw")
            value.availableWindowsData = optionalData(p, "availableWindowsData")
            context.insert(value); result.routines[value.id] = value
        }
        for record in snapshot.records(.scheduledBlock) {
            let p = record.payload
            let value = ScheduledBlock(
                id: try id(record), title: try string(p, "title"), notes: optionalString(p, "notes"),
                location: optionalString(p, "location"),
                kind: ScheduledBlockKind(rawValue: try string(p, "kindRaw")) ?? .fallback,
                planState: ScheduledPlanState(rawValue: try string(p, "planStateRaw")) ?? .fallback,
                constraint: ScheduleConstraint(rawValue: try string(p, "constraintRaw")) ?? .fallback,
                timeSemantics: ScheduleTimeSemantics(rawValue: try string(p, "timeSemanticsRaw")) ?? .fallback,
                availability: ScheduleAvailability(rawValue: try string(p, "availabilityRaw")) ?? .fallback,
                approvalSource: ScheduleApprovalSource(rawValue: try string(p, "approvalSourceRaw")) ?? .fallback,
                plannedStart: try date(p, "plannedStart"), plannedEnd: try date(p, "plannedEnd"),
                estimatedMinutes: optionalInt(p, "estimatedMinutes"),
                timeZoneIdentifier: optionalString(p, "timeZoneIdentifier"),
                isAllDay: try bool(p, "isAllDay"),
                allDayStartDateKey: optionalString(p, "allDayStartDateKey"),
                allDayEndDateKey: optionalString(p, "allDayEndDateKey"),
                deadline: optionalDate(p, "deadline"), earliestStart: optionalDate(p, "earliestStart"),
                latestEnd: optionalDate(p, "latestEnd"), isUserLocked: try bool(p, "isUserLocked"),
                blocksPlanning: try bool(p, "blocksPlanning"), approvedAt: optionalDate(p, "approvedAt"),
                cancelledAt: optionalDate(p, "cancelledAt"), supersededAt: optionalDate(p, "supersededAt"),
                supersededByBlockID: optionalUUID(p, "supersededByBlockID"),
                createdAt: try date(p, "createdAt"), updatedAt: try date(p, "updatedAt")
            )
            value.kindRaw = try string(p, "kindRaw"); value.planStateRaw = try string(p, "planStateRaw")
            value.constraintRaw = try string(p, "constraintRaw")
            value.timeSemanticsRaw = try string(p, "timeSemanticsRaw")
            value.availabilityRaw = try string(p, "availabilityRaw")
            value.approvalSourceRaw = try string(p, "approvalSourceRaw")
            value.cancellationReasonRaw = optionalString(p, "cancellationReasonRaw")
            value.pushedOutByBlockID = optionalUUID(p, "pushedOutByBlockID")
            context.insert(value); result.blocks[value.id] = value
        }
        for record in snapshot.records(.projectWorkBlock) {
            let p = record.payload
            let workItemTitle = if let current = optionalString(p, "workItemTitleSnapshot") {
                current
            } else {
                try string(p, "stepTitleSnapshot")
            }
            let value = ProjectWorkBlock(
                id: try id(record), projectIDSnapshot: optionalUUID(p, "projectIDSnapshot"),
                workItemIDSnapshot: optionalUUID(p, "workItemIDSnapshot")
                    ?? optionalUUID(p, "projectStepIDSnapshot"),
                projectTitleSnapshot: optionalString(p, "projectTitleSnapshot"),
                workItemTitleSnapshot: workItemTitle,
                estimatedMinutesSnapshot: try int(p, "estimatedMinutesSnapshot"),
                generationKey: optionalString(p, "generationKey"),
                createdAt: try date(p, "createdAt")
            )
            context.insert(value); result.projectDetails[value.id] = value
        }
        for record in snapshot.records(.routineOccurrence) {
            let p = record.payload
            let value = RoutineOccurrence(
                id: try id(record), routineIDSnapshot: optionalUUID(p, "routineIDSnapshot"),
                titleSnapshot: try string(p, "titleSnapshot"),
                durationVariant: RoutineDurationVariant(rawValue: try string(p, "durationVariantRaw")) ?? .fallback,
                plannedMinutesSnapshot: try int(p, "plannedMinutesSnapshot"),
                generationKey: optionalString(p, "generationKey"), createdAt: try date(p, "createdAt")
            )
            value.durationVariantRaw = try string(p, "durationVariantRaw")
            context.insert(value); result.routineDetails[value.id] = value
        }
        for record in snapshot.records(.executionRecord) {
            let p = record.payload
            let value = ExecutionRecord(
                id: try id(record),
                executionState: ExecutionState(rawValue: try string(p, "executionStateRaw")) ?? .fallback,
                source: ExecutionSource(rawValue: try string(p, "sourceRaw")) ?? .fallback,
                scheduledBlockIDSnapshot: optionalUUID(p, "scheduledBlockIDSnapshot"),
                actualStart: optionalDate(p, "actualStart"), actualEnd: optionalDate(p, "actualEnd"),
                actualDurationSeconds: optionalInt(p, "actualDurationSeconds"),
                plannedPercentage: optionalDouble(p, "plannedPercentage"),
                titleSnapshot: try string(p, "titleSnapshot"),
                originKind: ScheduledBlockKind(rawValue: try string(p, "originKindRaw")) ?? .fallback,
                routineIDSnapshot: optionalUUID(p, "routineIDSnapshot"),
                projectStepIDSnapshot: optionalUUID(p, "workItemIDSnapshot")
                    ?? optionalUUID(p, "projectStepIDSnapshot"),
                lifeAreaIDSnapshot: optionalUUID(p, "lifeAreaIDSnapshot"),
                categoryIDSnapshot: optionalUUID(p, "categoryIDSnapshot"),
                plannedStartSnapshot: optionalDate(p, "plannedStartSnapshot"),
                plannedEndSnapshot: optionalDate(p, "plannedEndSnapshot"),
                durationVariant: optionalString(p, "durationVariantSnapshot").flatMap(RoutineDurationVariant.init),
                finalizedAt: optionalDate(p, "finalizedAt"), voidedAt: optionalDate(p, "voidedAt"),
                supersedesRecordID: optionalUUID(p, "supersedesRecordID"),
                createdAt: try date(p, "createdAt"), updatedAt: try date(p, "updatedAt")
            )
            value.executionStateRaw = try string(p, "executionStateRaw")
            value.sourceRaw = try string(p, "sourceRaw"); value.originKindRaw = try string(p, "originKindRaw")
            value.durationVariantSnapshot = optionalString(p, "durationVariantSnapshot")
            context.insert(value); result.records[value.id] = value
        }
        for record in snapshot.records(.executionSession) {
            let p = record.payload
            let value = ExecutionSession(
                id: try id(record), startedAt: try date(p, "startedAt"),
                endedAt: optionalDate(p, "endedAt"), durationSeconds: try int(p, "durationSeconds"),
                source: ExecutionSource(rawValue: try string(p, "sourceRaw")) ?? .fallback,
                deviceID: optionalString(p, "deviceID"), createdAt: try date(p, "createdAt"),
                updatedAt: try date(p, "updatedAt")
            )
            value.sourceRaw = try string(p, "sourceRaw")
            context.insert(value); result.sessions[value.id] = value
        }
        for record in snapshot.records(.externalEventLink) {
            let p = record.payload
            let value = ExternalEventLink(
                id: try id(record), provider: ExternalEventProvider(rawValue: try string(p, "providerRaw")) ?? .fallback,
                externalIdentifier: optionalString(p, "externalIdentifier"), seriesKey: optionalString(p, "seriesKey"),
                originalOccurrenceDate: optionalDate(p, "originalOccurrenceDate"),
                originalOccurrenceLocalDateKey: optionalString(p, "originalOccurrenceLocalDateKey"),
                isDetachedOccurrence: try bool(p, "isDetachedOccurrence"),
                acceptedContentHash: try string(p, "acceptedContentHash"),
                sourceFingerprint: optionalString(p, "sourceFingerprint"),
                calendarFingerprint: optionalString(p, "calendarFingerprint"),
                calendarTitleSnapshot: optionalString(p, "calendarTitleSnapshot"),
                sourceTitleSnapshot: optionalString(p, "sourceTitleSnapshot"),
                lastSeenAt: optionalDate(p, "lastSeenAt"), sourceMissingAt: optionalDate(p, "sourceMissingAt"),
                detachedAt: optionalDate(p, "detachedAt"), ignoredRemovalHash: optionalString(p, "ignoredRemovalHash"),
                createdAt: try date(p, "createdAt"), updatedAt: try date(p, "updatedAt")
            )
            value.providerRaw = try string(p, "providerRaw")
            context.insert(value); result.links[value.id] = value
        }
        for record in snapshot.records(.confirmedPlanningIntent) {
            let p = record.payload
            let value = ConfirmedPlanningIntent(
                id: try id(record), sourceKindRaw: try string(p, "sourceKindRaw"),
                sourceStableID: try uuid(p, "sourceStableID"), scopeRaw: try string(p, "scopeRaw"),
                effectiveStart: optionalDate(p, "effectiveStart"), effectiveEnd: optionalDate(p, "effectiveEnd"),
                strengthRaw: try string(p, "strengthRaw"), roleRaw: try string(p, "roleRaw"),
                targetModeRaw: try string(p, "targetModeRaw"), targetUnitRaw: optionalString(p, "targetUnitRaw"),
                minimumValue: optionalInt(p, "minimumValue"), desiredValue: optionalInt(p, "desiredValue"),
                targetHorizonRaw: try string(p, "targetHorizonRaw"), targetUntil: optionalDate(p, "targetUntil"),
                confirmationOriginRaw: try string(p, "confirmationOriginRaw"),
                confirmedAt: try date(p, "confirmedAt"), createdAt: try date(p, "createdAt"),
                updatedAt: try date(p, "updatedAt")
            )
            context.insert(value)
        }
        for record in snapshot.records(.planningTrustEvent) {
            let p = record.payload
            let value = PlanningTrustEvent(
                id: try id(record), ledgerEpochID: try uuid(p, "ledgerEpochID"),
                localOrdinal: try int64(p, "localOrdinal"), eventKindRaw: try string(p, "eventKindRaw"),
                consentBoundaryRaw: optionalString(p, "consentBoundaryRaw"), occurredAt: try date(p, "occurredAt"),
                revisionScopeVersion: optionalString(p, "revisionScopeVersion"),
                revisionScopeData: optionalData(p, "revisionScopeData"),
                beforePlanningRevision: optionalString(p, "beforePlanningRevision"),
                afterPlanningRevision: optionalString(p, "afterPlanningRevision"),
                correlationKindRaw: optionalString(p, "correlationKindRaw"),
                correlationIDRaw: optionalString(p, "correlationIDRaw"),
                payloadVersion: try string(p, "payloadVersion"), payloadData: try data(p, "payloadData"),
                payloadFingerprint: try string(p, "payloadFingerprint"), createdAt: try date(p, "createdAt")
            )
            context.insert(value)
        }
        for record in snapshot.records(.recurringTimePattern) {
            let p = record.payload
            guard let kind = RecurringTimePatternKind(rawValue: try string(p, "kindRaw")),
                  let treatment = RecurringTimePatternTreatment(
                      rawValue: try string(p, "treatmentRaw")
                  ),
                  let origin = RecurringTimePatternOrigin(rawValue: try string(p, "originRaw")),
                  let shapeKind = RecurringTimeShapeKind(
                      rawValue: try string(p, "timeShapeRaw")
                  ) else {
                throw OperationalRecoveryError.malformedRecord(record.stableID)
            }
            let shape: RecurringLocalTimeShape
            switch shapeKind {
            case .fixed:
                shape = .fixed(
                    startMinute: try int(p, "startMinute"),
                    durationMinutes: try int(p, "durationMinutes")
                )
            case .flexibleProtected:
                shape = .flexibleProtected(
                    windowStartMinute: try int(p, "startMinute"),
                    windowLengthMinutes: try int(p, "windowLengthMinutes"),
                    requiredProtectedMinutes: try int(p, "requiredProtectedMinutes")
                )
            }
            let provenanceValues = [
                optionalString(p, "provenanceProviderRaw"),
                optionalString(p, "provenanceCalendarIdentifier"),
                optionalString(p, "provenanceEventIdentifier"),
            ]
            let provenance = provenanceValues.allSatisfy { $0 == nil }
                ? nil
                : RecurringTimePatternProvenance(
                    providerRaw: provenanceValues[0],
                    calendarIdentifier: provenanceValues[1],
                    eventIdentifier: provenanceValues[2]
                )
            let value = try RecurringTimePatternValue(
                id: try id(record),
                label: try string(p, "label"),
                kind: kind,
                weekdays: RecurringWeekdaySet(bitmask: try int(p, "weekdayMask")),
                timeShape: shape,
                treatment: treatment,
                activeStartDateKey: optionalString(p, "activeStartDateKey"),
                activeEndDateKey: optionalString(p, "activeEndDateKey"),
                travelBeforeMinutes: try int(p, "travelBeforeMinutes"),
                travelAfterMinutes: try int(p, "travelAfterMinutes"),
                origin: origin,
                provenance: provenance,
                // Kept as it is, even when it names no 카테고리: the app reads that as none, and
                // the restored store must equal the package.
                lifeAreaID: optionalUUID(p, "lifeAreaID"),
                // V10, kept the same way.
                projectID: optionalUUID(p, "projectID"),
                // U1, kept the same way.
                routineID: optionalUUID(p, "routineID"),
                workItemID: optionalUUID(p, "workItemID"),
                createdAt: try date(p, "createdAt"),
                updatedAt: try date(p, "updatedAt")
            )
            let pattern = RecurringTimePattern(value)
            context.insert(pattern)
            result.recurringPatterns[pattern.id] = pattern
        }
        // V11. Plain values with no relationship, each kept as it is, an ID that names nothing too.
        for record in snapshot.records(.importOrigin) {
            let p = record.payload
            context.insert(ImportOrigin(
                id: try id(record), originKey: try string(p, "originKey"),
                scheduledBlockID: try uuid(p, "scheduledBlockID"), createdAt: try date(p, "createdAt")
            ))
        }
        for record in snapshot.records(.weekTarget) {
            let p = record.payload
            context.insert(WeekTarget(
                id: try id(record), weekStart: try date(p, "weekStart"), targetKindRaw: try string(p, "targetKindRaw"),
                targetID: try uuid(p, "targetID"), deltaMinutes: try int(p, "deltaMinutes")
            ))
        }
        return result
    }

    private func connectSecondPass(
        _ snapshot: OperationalRealitySnapshot,
        values: Inserted
    ) throws {
        for record in snapshot.records(.activityCategory) {
            values.categories[try id(record)]?.lifeArea = try related(record, "lifeAreaID", values.lifeAreas)
        }
        for record in snapshot.records(.project) {
            values.projects[try id(record)]?.lifeArea = try related(record, "lifeAreaID", values.lifeAreas)
            values.projects[try id(record)]?.activityCategory = try related(
                record,
                "activityCategoryID",
                values.categories
            )
        }
        for record in snapshot.records(.workItem) {
            guard let value = values.workItems[try id(record)] else {
                throw OperationalRecoveryError.invalidRelationship("workItemID")
            }
            value.project = try related(record, "projectID", values.projects)
            value.standaloneLifeArea = try related(
                record,
                "standaloneLifeAreaID",
                values.lifeAreas
            )
            value.standaloneActivityCategory = try related(
                record,
                "standaloneActivityCategoryID",
                values.categories
            )
            if snapshot.sourceSchemaVersion == "MaruneSchemaV5" {
                value.project = try requiredRelated(record, "projectID", values.projects)
                value.standaloneLifeArea = nil
            }
            guard (try? WorkItemDomainValidator.validate(value)) != nil else {
                throw OperationalRecoveryError.invalidRelationship("workItemOwnership")
            }
        }
        for record in snapshot.records(.routine) {
            values.routines[try id(record)]?.lifeArea = try related(record, "lifeAreaID", values.lifeAreas)
            values.routines[try id(record)]?.activityCategory = try related(record, "activityCategoryID", values.categories)
        }
        for record in snapshot.records(.scheduledBlock) {
            values.blocks[try id(record)]?.lifeArea = try related(record, "lifeAreaID", values.lifeAreas)
            values.blocks[try id(record)]?.activityCategory = try related(record, "activityCategoryID", values.categories)
        }
        for record in snapshot.records(.projectWorkBlock) {
            let value = values.projectDetails[try id(record)]!
            let key = record.payload["workItemID"] == nil ? "projectStepID" : "workItemID"
            value.workItem = try related(record, key, values.workItems)
            value.scheduledBlock = try requiredRelated(record, "scheduledBlockID", values.blocks)
        }
        for record in snapshot.records(.routineOccurrence) {
            let value = values.routineDetails[try id(record)]!
            value.routine = try requiredRelated(record, "routineID", values.routines)
            value.scheduledBlock = try requiredRelated(record, "scheduledBlockID", values.blocks)
        }
        for record in snapshot.records(.executionRecord) {
            values.records[try id(record)]?.scheduledBlock = try related(record, "scheduledBlockID", values.blocks)
        }
        for record in snapshot.records(.executionSession) {
            values.sessions[try id(record)]?.record = try requiredRelated(record, "recordID", values.records)
        }
        for record in snapshot.records(.externalEventLink) {
            values.links[try id(record)]?.scheduledBlock = try requiredRelated(record, "scheduledBlockID", values.blocks)
        }
    }

    private func id(_ record: OperationalBackupRecord) throws -> UUID {
        guard let id = record.id else { throw OperationalRecoveryError.malformedRecord(record.stableID) }
        return id
    }

    private func workItemDeadline(
        _ payload: [String: ExactBackupValue],
        legacyV5: Bool
    ) throws -> WorkItemDeadline {
        if legacyV5 || payload["deadlineKindRaw"] == nil { return .none }
        guard let raw = payload["deadlineKindRaw"]?.stringValue,
              let kind = WorkItemDeadlineKind(rawValue: raw) else {
            throw OperationalRecoveryError.malformedRecord("deadlineKindRaw")
        }
        let value = WorkItemDeadline(
            kind: kind,
            localDateKey: optionalString(payload, "deadlineLocalDateKey"),
            timeZoneIdentifier: optionalString(payload, "deadlineTimeZoneIdentifier"),
            exactDate: optionalDate(payload, "deadlineExactDate")
        )
        guard value.isValidShape else {
            throw OperationalRecoveryError.malformedRecord("workItemDeadline")
        }
        return value
    }

    private func value(_ payload: [String: ExactBackupValue], _ key: String) throws -> ExactBackupValue {
        guard let value = payload[key] else { throw OperationalRecoveryError.malformedRecord(key) }
        return value
    }

    private func string(_ p: [String: ExactBackupValue], _ k: String) throws -> String {
        guard let v = try value(p, k).stringValue else { throw OperationalRecoveryError.malformedRecord(k) }
        return v
    }
    private func optionalString(_ p: [String: ExactBackupValue], _ k: String) -> String? { p[k]?.stringValue }
    private func int(_ p: [String: ExactBackupValue], _ k: String) throws -> Int {
        guard let v = try value(p, k).integerValue else { throw OperationalRecoveryError.malformedRecord(k) }
        return v
    }
    private func optionalInt(_ p: [String: ExactBackupValue], _ k: String) -> Int? { p[k]?.integerValue }
    private func int64(_ p: [String: ExactBackupValue], _ k: String) throws -> Int64 {
        guard let v = try value(p, k).int64Value else { throw OperationalRecoveryError.malformedRecord(k) }
        return v
    }
    private func bool(_ p: [String: ExactBackupValue], _ k: String) throws -> Bool {
        guard let v = try value(p, k).boolValue else { throw OperationalRecoveryError.malformedRecord(k) }
        return v
    }
    private func date(_ p: [String: ExactBackupValue], _ k: String) throws -> Date {
        guard let v = try value(p, k).dateValue else { throw OperationalRecoveryError.malformedRecord(k) }
        return v
    }
    private func optionalDate(_ p: [String: ExactBackupValue], _ k: String) -> Date? { p[k]?.dateValue }
    private func uuid(_ p: [String: ExactBackupValue], _ k: String) throws -> UUID {
        guard let v = try value(p, k).uuidValue else { throw OperationalRecoveryError.malformedRecord(k) }
        return v
    }
    private func optionalUUID(_ p: [String: ExactBackupValue], _ k: String) -> UUID? { p[k]?.uuidValue }
    private func optionalDouble(_ p: [String: ExactBackupValue], _ k: String) -> Double? { p[k]?.doubleValue }
    private func data(_ p: [String: ExactBackupValue], _ k: String) throws -> Data {
        guard let v = try value(p, k).dataValue else { throw OperationalRecoveryError.malformedRecord(k) }
        return v
    }
    private func optionalData(_ p: [String: ExactBackupValue], _ k: String) -> Data? { p[k]?.dataValue }

    private func related<T>(
        _ record: OperationalBackupRecord,
        _ key: String,
        _ values: [UUID: T]
    ) throws -> T? {
        guard let id = record.payload[key]?.uuidValue else { return nil }
        guard let value = values[id] else { throw OperationalRecoveryError.invalidRelationship(key) }
        return value
    }

    private func requiredRelated<T>(
        _ record: OperationalBackupRecord,
        _ key: String,
        _ values: [UUID: T]
    ) throws -> T {
        guard let value = try related(record, key, values) else {
            throw OperationalRecoveryError.invalidRelationship(key)
        }
        return value
    }
}
