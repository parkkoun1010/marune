import Foundation

struct OperationalIntegrityEvaluator: Sendable {
    func evaluate(
        snapshot: OperationalRealitySnapshot,
        generationID: UUID? = nil,
        asOf: Date? = nil
    ) throws -> OperationalIntegrityReport {
        let now = asOf ?? snapshot.capturedAt
        let digests = try MaruneBackupCodec.realityDigests(snapshot: snapshot)
        var issues: [OperationalIntegrityIssue] = []

        for kind in BackupModelKind.allCases {
            var ids: Set<String> = []
            for record in snapshot.records(kind) where !ids.insert(record.stableID).inserted {
                issues.append(issue("duplicate-stable-id", .blocking, kind, record.stableID))
            }
        }

        validateRawValues(snapshot, into: &issues)
        validateRelationships(snapshot, into: &issues)
        validateIntents(snapshot, into: &issues)
        validateRoutineDurations(snapshot, into: &issues)
        validateRecurringPatterns(snapshot, into: &issues)
        validateRoutineProjects(snapshot, into: &issues)
        validateUsualWeekColumns(snapshot, into: &issues)
        validateLifeAreaColors(snapshot, into: &issues)
        validateTrustLedger(snapshot, into: &issues)

        let stableIssues = issues.sorted {
            if $0.severity.rawValue != $1.severity.rawValue {
                return $0.severity.rawValue < $1.severity.rawValue
            }
            if $0.code != $1.code { return $0.code < $1.code }
            if $0.modelKind?.rawValue != $1.modelKind?.rawValue {
                return ($0.modelKind?.rawValue ?? "") < ($1.modelKind?.rawValue ?? "")
            }
            return ($0.stableID ?? "") < ($1.stableID ?? "")
        }
        let level: OperationalIntegrityLevel = stableIssues.contains { $0.severity == .blocking }
            ? .blocking
            : (stableIssues.isEmpty ? .healthy : .warning)
        let fingerprint = MaruneBackupCodec.digest(try MaruneBackupCodec.canonicalEncode(stableIssues))
        return OperationalIntegrityReport(
            generatedAsOf: now,
            generationID: generationID,
            operationalRealityDigest: digests.contentRootDigest,
            reportFingerprint: fingerprint,
            level: level,
            issues: stableIssues,
            modelCounts: snapshot.modelCounts
        )
    }

    private func validateRawValues(
        _ snapshot: OperationalRealitySnapshot,
        into issues: inout [OperationalIntegrityIssue]
    ) {
        let specifications: [(BackupModelKind, String, Set<String>)] = [
            (.project, "statusRaw", Set(ProjectStatus.allCases.map(\.rawValue))),
            (.project, "paceStateRaw", Set(PaceState.allCases.map(\.rawValue))),
            (.workItem, "statusRaw", Set(WorkItemStatus.allCases.map(\.rawValue))),
            (.routine, "paceStateRaw", Set(PaceState.allCases.map(\.rawValue))),
            (.scheduledBlock, "kindRaw", Set(ScheduledBlockKind.allCases.map(\.rawValue))),
            (.scheduledBlock, "planStateRaw", Set(ScheduledPlanState.allCases.map(\.rawValue))),
            (.scheduledBlock, "constraintRaw", Set(ScheduleConstraint.allCases.map(\.rawValue))),
            (.scheduledBlock, "timeSemanticsRaw", Set(ScheduleTimeSemantics.allCases.map(\.rawValue))),
            (.scheduledBlock, "availabilityRaw", Set(ScheduleAvailability.allCases.map(\.rawValue))),
            (.scheduledBlock, "approvalSourceRaw", Set(ScheduleApprovalSource.allCases.map(\.rawValue))),
            (.routineOccurrence, "durationVariantRaw", Set(RoutineDurationVariant.allCases.map(\.rawValue))),
            (.executionRecord, "executionStateRaw", Set(ExecutionState.allCases.map(\.rawValue))),
            (.executionRecord, "sourceRaw", Set(ExecutionSource.allCases.map(\.rawValue))),
            (.executionRecord, "originKindRaw", Set(ScheduledBlockKind.allCases.map(\.rawValue))),
            (.executionSession, "sourceRaw", Set(ExecutionSource.allCases.map(\.rawValue))),
            (.externalEventLink, "providerRaw", Set(ExternalEventProvider.allCases.map(\.rawValue))),
            (.recurringTimePattern, "kindRaw", Set(RecurringTimePatternKind.allCases.map(\.rawValue))),
            (.recurringTimePattern, "timeShapeRaw", Set(RecurringTimeShapeKind.allCases.map(\.rawValue))),
            (.recurringTimePattern, "treatmentRaw", Set(RecurringTimePatternTreatment.allCases.map(\.rawValue))),
            (.recurringTimePattern, "originRaw", Set(RecurringTimePatternOrigin.allCases.map(\.rawValue))),
            (.weekTarget, "targetKindRaw", Set(WeekTargetKind.allCases.map(\.rawValue))),
        ]
        for (kind, field, allowed) in specifications {
            for record in snapshot.records(kind) {
                guard let raw = record.payload[field]?.stringValue, allowed.contains(raw) else {
                    issues.append(issue("invalid-raw-\(field)", .blocking, kind, record.stableID))
                    continue
                }
            }
        }
    }

    private func validateRecurringPatterns(
        _ snapshot: OperationalRealitySnapshot,
        into issues: inout [OperationalIntegrityIssue]
    ) {
        for record in snapshot.records(.recurringTimePattern) {
            let payload = record.payload
            guard let kind = payload["kindRaw"]?.stringValue.flatMap(RecurringTimePatternKind.init),
                  let treatment = payload["treatmentRaw"]?.stringValue
                    .flatMap(RecurringTimePatternTreatment.init),
                  let origin = payload["originRaw"]?.stringValue
                    .flatMap(RecurringTimePatternOrigin.init),
                  let shapeKind = payload["timeShapeRaw"]?.stringValue
                    .flatMap(RecurringTimeShapeKind.init),
                  let mask = payload["weekdayMask"]?.integerValue,
                  let start = payload["startMinute"]?.integerValue else {
                issues.append(issue("invalid-recurring-pattern", .blocking, .recurringTimePattern, record.stableID))
                continue
            }
            let shape: RecurringLocalTimeShape?
            switch shapeKind {
            case .fixed:
                shape = payload["durationMinutes"]?.integerValue.map {
                    .fixed(startMinute: start, durationMinutes: $0)
                }
            case .flexibleProtected:
                if let length = payload["windowLengthMinutes"]?.integerValue,
                   let required = payload["requiredProtectedMinutes"]?.integerValue {
                    shape = .flexibleProtected(
                        windowStartMinute: start,
                        windowLengthMinutes: length,
                        requiredProtectedMinutes: required
                    )
                } else {
                    shape = nil
                }
            }
            guard let shape,
                  let weekdays = try? RecurringWeekdaySet(bitmask: mask),
                  (try? RecurringTimePatternValue(
                      id: record.id ?? UUID(),
                      label: payload["label"]?.stringValue ?? "",
                      kind: kind,
                      weekdays: weekdays,
                      timeShape: shape,
                      treatment: treatment,
                      activeStartDateKey: payload["activeStartDateKey"]?.stringValue,
                      activeEndDateKey: payload["activeEndDateKey"]?.stringValue,
                      travelBeforeMinutes: payload["travelBeforeMinutes"]?.integerValue ?? -1,
                      travelAfterMinutes: payload["travelAfterMinutes"]?.integerValue ?? -1,
                      origin: origin,
                      projectID: payload["projectID"]?.uuidValue,
                      routineID: payload["routineID"]?.uuidValue,
                      workItemID: payload["workItemID"]?.uuidValue,
                      createdAt: payload["createdAt"]?.dateValue ?? .distantPast,
                      updatedAt: payload["updatedAt"]?.dateValue
                  )) != nil else {
                issues.append(issue("invalid-recurring-pattern", .blocking, .recurringTimePattern, record.stableID))
                continue
            }
            // The 카테고리 (V8), the project (V10), and a slot's routine or task (U1) are an ID or
            // nothing. An ID that names no 카테고리 or item is not an issue: the app reads it as none
            // (2026-11-20, 2026-11-21).
            for key in ["lifeAreaID", "projectID", "routineID", "workItemID"] {
                if let link = payload[key], !link.isNull, link.uuidValue == nil {
                    issues.append(issue("invalid-recurring-pattern", .blocking, .recurringTimePattern, record.stableID))
                    break
                }
            }
        }
    }

    /// A routine's project (V10) is an ID or nothing (2026-11-21). An ID that names no project is not
    /// an issue: the app reads it as none.
    private func validateRoutineProjects(
        _ snapshot: OperationalRealitySnapshot,
        into issues: inout [OperationalIntegrityIssue]
    ) {
        for record in snapshot.records(.routine) {
            guard let project = record.payload["projectID"], !project.isNull else { continue }
            if project.uuidValue == nil {
                issues.append(issue("invalid-routine-project", .blocking, .routine, record.stableID))
            }
        }
    }

    /// The columns U1 added (2026-12-05) hold nothing or a value of their kind: when a routine or a
    /// project can be done, data; why a block was cancelled, a `ScheduledBlockCancellationReason`; the
    /// block that pushed it out, an ID, which may name a block that is gone.
    private func validateUsualWeekColumns(
        _ snapshot: OperationalRealitySnapshot,
        into issues: inout [OperationalIntegrityIssue]
    ) {
        for kind in [BackupModelKind.routine, .project] {
            for record in snapshot.records(kind) {
                if let windows = record.payload["availableWindowsData"], !windows.isNull, windows.dataValue == nil {
                    issues.append(issue("invalid-available-windows", .blocking, kind, record.stableID))
                }
            }
        }
        let reasons = Set(ScheduledBlockCancellationReason.allCases.map(\.rawValue))
        for record in snapshot.records(.scheduledBlock) {
            if let reason = record.payload["cancellationReasonRaw"], !reason.isNull,
               !reasons.contains(reason.stringValue ?? "") {
                issues.append(issue("invalid-raw-cancellationReasonRaw", .blocking, .scheduledBlock, record.stableID))
            }
            if let pusher = record.payload["pushedOutByBlockID"], !pusher.isNull, pusher.uuidValue == nil {
                issues.append(issue("invalid-pushed-out-by-block", .blocking, .scheduledBlock, record.stableID))
            }
        }
    }

    /// A 카테고리's color (V9) is "#RRGGBB" in uppercase or nothing (2026-11-21). Marune writes no
    /// other form, so a record with any other value was not written by it.
    private func validateLifeAreaColors(
        _ snapshot: OperationalRealitySnapshot,
        into issues: inout [OperationalIntegrityIssue]
    ) {
        for record in snapshot.records(.lifeArea) {
            guard let color = record.payload["colorHex"], !color.isNull else { continue }
            if color.stringValue.flatMap(LifeAreaColor.init(hex:)) == nil {
                issues.append(issue("invalid-life-area-color", .blocking, .lifeArea, record.stableID))
            }
        }
    }

    private func validateRoutineDurations(
        _ snapshot: OperationalRealitySnapshot,
        into issues: inout [OperationalIntegrityIssue]
    ) {
        for record in snapshot.records(.routine) {
            let durations = [
                record.payload["normalMinutes"]?.integerValue,
                record.payload["reducedMinutes"]?.integerValue,
                record.payload["minimumMinutes"]?.integerValue,
            ]
            if durations.allSatisfy({ $0 == nil }) {
                continue
            }
            guard durations.allSatisfy({ $0 != nil }),
                  let normal = durations[0],
                  let reduced = durations[1],
                  let minimum = durations[2],
                  normal > 0,
                  reduced > 0,
                  minimum > 0,
                  minimum <= reduced,
                  reduced <= normal else {
                issues.append(issue(
                    "invalid-routine-duration-profile",
                    .blocking,
                    .routine,
                    record.stableID
                ))
                continue
            }
        }
    }

    private func validateRelationships(
        _ snapshot: OperationalRealitySnapshot,
        into issues: inout [OperationalIntegrityIssue]
    ) {
        let ids = Dictionary(uniqueKeysWithValues: BackupModelKind.allCases.map {
            ($0, Set(snapshot.records($0).map(\.stableID)))
        })
        func optionalRelationshipIsValid(
            _ value: ExactBackupValue?,
            _ kind: BackupModelKind
        ) -> Bool {
            guard let id = value?.uuidValue?.uuidString.lowercased() else {
                return value == nil || value?.isNull == true
            }
            return ids[kind, default: []].contains(id)
        }
        func requiredRelationshipIsValid(
            _ value: ExactBackupValue?,
            _ kind: BackupModelKind
        ) -> Bool {
            guard let id = value?.uuidValue?.uuidString.lowercased() else {
                return false
            }
            return ids[kind, default: []].contains(id)
        }
        func require(
            _ record: OperationalBackupRecord,
            field: String,
            target: BackupModelKind,
            code: String,
            allowsNull: Bool = true
        ) {
            let isValid = allowsNull
                ? optionalRelationshipIsValid(record.payload[field], target)
                : requiredRelationshipIsValid(record.payload[field], target)
            guard isValid else {
                issues.append(issue(code, .blocking, record.modelKind, record.stableID))
                return
            }
        }
        for record in snapshot.records(.activityCategory) {
            require(record, field: "lifeAreaID", target: .lifeArea, code: "missing-life-area")
        }
        for record in snapshot.records(.project) {
            require(
                record,
                field: "lifeAreaID",
                target: .lifeArea,
                code: "missing-life-area",
                allowsNull: snapshot.sourceSchemaVersion == "MaruneSchemaV5"
            )
            require(record, field: "activityCategoryID", target: .activityCategory, code: "missing-category")
        }
        for record in snapshot.records(.workItem) {
            let projectID = record.payload["projectID"]?.uuidValue
            let standaloneAreaID = record.payload["standaloneLifeAreaID"]?.uuidValue
            require(
                record,
                field: "standaloneActivityCategoryID",
                target: .activityCategory,
                code: "missing-category"
            )
            // A project step has no 세부 카테고리 of its own; its blocks use the project's.
            if projectID != nil,
               record.payload["standaloneActivityCategoryID"]?.uuidValue != nil {
                issues.append(issue(
                    "invalid-work-item-category",
                    .blocking,
                    .workItem,
                    record.stableID
                ))
            }
            let legacyV5 = snapshot.sourceSchemaVersion == "MaruneSchemaV5"
            if legacyV5 {
                require(
                    record,
                    field: "projectID",
                    target: .project,
                    code: "missing-project",
                    allowsNull: false
                )
            } else if (projectID == nil) == (standaloneAreaID == nil) {
                issues.append(issue(
                    "invalid-work-item-ownership",
                    .blocking,
                    .workItem,
                    record.stableID
                ))
            } else if projectID != nil {
                require(
                    record,
                    field: "projectID",
                    target: .project,
                    code: "missing-project",
                    allowsNull: false
                )
            } else {
                require(
                    record,
                    field: "standaloneLifeAreaID",
                    target: .lifeArea,
                    code: "missing-life-area",
                    allowsNull: false
                )
            }
            if let estimate = record.payload["estimatedMinutes"]?.integerValue,
               estimate <= 0 {
                issues.append(issue("invalid-work-item-estimate", .blocking, .workItem, record.stableID))
            }
            let isCompleted = record.payload["statusRaw"]?.stringValue
                == WorkItemStatus.completed.rawValue
            let hasCompletedAt = record.payload["completedAt"]?.dateValue != nil
            if isCompleted != hasCompletedAt {
                issues.append(issue(
                    "invalid-work-item-completion",
                    .blocking,
                    .workItem,
                    record.stableID
                ))
            }
            if !legacyV5, !validWorkItemDeadline(record.payload) {
                issues.append(issue("invalid-work-item-deadline", .blocking, .workItem, record.stableID))
            }
        }
        if snapshot.sourceSchemaVersion != "MaruneSchemaV5" {
            validateWorkItemOrdering(snapshot.records(.workItem), into: &issues)
        }
        for record in snapshot.records(.routine) {
            require(
                record,
                field: "lifeAreaID",
                target: .lifeArea,
                code: "missing-life-area",
                allowsNull: snapshot.sourceSchemaVersion == "MaruneSchemaV5"
            )
            require(record, field: "activityCategoryID", target: .activityCategory, code: "missing-category")
        }

        // Duplicate IDs are already blocking evidence. Avoid a trapping
        // initializer so malformed restore input is reported safely.
        var blockByID: [String: OperationalBackupRecord] = [:]
        for block in snapshot.records(.scheduledBlock) where blockByID[block.stableID] == nil {
            blockByID[block.stableID] = block
        }
        var detailCount: [String: Int] = [:]
        for record in snapshot.records(.projectWorkBlock) {
            let key = record.payload["workItemID"] == nil ? "projectStepID" : "workItemID"
            let directID = record.payload[key]?.uuidValue
            let snapshotKey = record.payload["workItemIDSnapshot"] == nil
                ? "projectStepIDSnapshot"
                : "workItemIDSnapshot"
            let snapshotID = record.payload[snapshotKey]?.uuidValue
            let titleKey = record.payload["workItemTitleSnapshot"] == nil
                ? "stepTitleSnapshot"
                : "workItemTitleSnapshot"
            let title = record.payload[titleKey]?.stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // A project slot's block (`docs/USUAL_WEEK_PLAN.md` §1.4) names its project and no task:
            // exactly a null task link and snapshot, an empty task title, and a project ID.
            let isProjectSlot = record.payload["workItemID"]?.isNull == true
                && record.payload["workItemIDSnapshot"]?.isNull == true
                && record.payload["workItemTitleSnapshot"]?.stringValue == ""
                && record.payload["projectIDSnapshot"]?.uuidValue != nil
            if let directID {
                require(
                    record,
                    field: key,
                    target: .workItem,
                    code: "missing-work-item"
                )
                if let snapshotID, snapshotID != directID {
                    issues.append(issue(
                        "work-item-history-identity-mismatch",
                        .blocking,
                        .projectWorkBlock,
                        record.stableID
                    ))
                }
            } else if !isProjectSlot,
                      record.payload[key]?.isNull != true || snapshotID == nil || title?.isEmpty != false {
                issues.append(issue(
                    "missing-work-item-history-identity",
                    .blocking,
                    .projectWorkBlock,
                    record.stableID
                ))
            }
            require(
                record,
                field: "scheduledBlockID",
                target: .scheduledBlock,
                code: "missing-scheduled-block",
                allowsNull: false
            )
            if let blockID = record.payload["scheduledBlockID"]?.uuidValue?.uuidString.lowercased() {
                detailCount[blockID, default: 0] += 1
                if blockByID[blockID]?.payload["kindRaw"]?.stringValue != ScheduledBlockKind.projectStepWork.rawValue {
                    issues.append(issue("block-detail-kind-mismatch", .blocking, .projectWorkBlock, record.stableID))
                }
            }
        }
        for record in snapshot.records(.routineOccurrence) {
            require(
                record,
                field: "routineID",
                target: .routine,
                code: "missing-routine",
                allowsNull: false
            )
            require(
                record,
                field: "scheduledBlockID",
                target: .scheduledBlock,
                code: "missing-scheduled-block",
                allowsNull: false
            )
            if let blockID = record.payload["scheduledBlockID"]?.uuidValue?.uuidString.lowercased() {
                detailCount[blockID, default: 0] += 1
                if blockByID[blockID]?.payload["kindRaw"]?.stringValue != ScheduledBlockKind.routineOccurrence.rawValue {
                    issues.append(issue("block-detail-kind-mismatch", .blocking, .routineOccurrence, record.stableID))
                }
            }
        }
        for block in snapshot.records(.scheduledBlock) {
            guard let start = block.payload["plannedStart"]?.dateValue,
                  let end = block.payload["plannedEnd"]?.dateValue,
                  start < end else {
                issues.append(issue("invalid-scheduled-interval", .blocking, .scheduledBlock, block.stableID))
                continue
            }
            let kind = block.payload["kindRaw"]?.stringValue
            let expected = kind == ScheduledBlockKind.projectStepWork.rawValue
                || kind == ScheduledBlockKind.routineOccurrence.rawValue
            if (expected && detailCount[block.stableID, default: 0] != 1)
                || (!expected && detailCount[block.stableID, default: 0] != 0) {
                issues.append(issue("scheduled-detail-cardinality", .blocking, .scheduledBlock, block.stableID))
            }
        }
        for record in snapshot.records(.executionRecord) {
            require(record, field: "scheduledBlockID", target: .scheduledBlock, code: "invalid-execution-block-link")
            let direct = record.payload["scheduledBlockID"]?.uuidValue
            let snapshotID = record.payload["scheduledBlockIDSnapshot"]?.uuidValue
            if let direct, let snapshotID, direct != snapshotID {
                issues.append(issue("execution-block-identity-mismatch", .blocking, .executionRecord, record.stableID))
            }
        }
        for record in snapshot.records(.executionSession) {
            if record.payload["recordID"]?.isNull == true
                || !requiredRelationshipIsValid(record.payload["recordID"], .executionRecord) {
                issues.append(issue("execution-session-record-missing", .blocking, .executionSession, record.stableID))
            }
        }
        for record in snapshot.records(.externalEventLink) {
            require(record, field: "scheduledBlockID", target: .scheduledBlock, code: "external-link-block-missing")
            if record.payload["sourceMissingAt"]?.isNull == false {
                issues.append(issue("stale-external-link", .warning, .externalEventLink, record.stableID))
            }
        }
    }

    private func validateWorkItemOrdering(
        _ records: [OperationalBackupRecord],
        into issues: inout [OperationalIntegrityIssue]
    ) {
        var groups: [String: [(OperationalBackupRecord, Int)]] = [:]
        for record in records {
            guard let sortOrder = record.payload["sortOrder"]?.integerValue,
                  sortOrder >= 0 else {
                issues.append(issue(
                    "invalid-work-item-sort-order", .blocking, .workItem, record.stableID
                ))
                continue
            }
            let ownerKey: String?
            if let projectID = record.payload["projectID"]?.uuidValue {
                ownerKey = "project:\(projectID.uuidString.lowercased())"
            } else if let areaID = record.payload["standaloneLifeAreaID"]?.uuidValue {
                ownerKey = "area:\(areaID.uuidString.lowercased())"
            } else {
                ownerKey = nil
            }
            guard let ownerKey else { continue }
            groups[ownerKey, default: []].append((record, sortOrder))
        }
        for values in groups.values {
            let orders = values.map(\.1)
            guard Set(orders).count != orders.count else { continue }
            for (record, _) in values {
                issues.append(issue(
                    "invalid-work-item-sort-order", .blocking, .workItem, record.stableID
                ))
            }
        }
    }

    private func validWorkItemDeadline(
        _ payload: [String: ExactBackupValue]
    ) -> Bool {
        guard let raw = payload["deadlineKindRaw"]?.stringValue,
              let kind = WorkItemDeadlineKind(rawValue: raw) else { return false }
        return WorkItemDeadline(
            kind: kind,
            localDateKey: payload["deadlineLocalDateKey"]?.stringValue,
            timeZoneIdentifier: payload["deadlineTimeZoneIdentifier"]?.stringValue,
            exactDate: payload["deadlineExactDate"]?.dateValue
        ).isValidShape
    }

    /// Every row is decoded through the same semantic contract planning reads with: a row that
    /// cannot be decoded is `invalid-confirmed-intent`, and a second row with the same logical key
    /// is `duplicate-confirmed-intent-key`. Both block, whatever the row's period. Whether a period
    /// is over is not checked: every week value ends the Monday after it was set (step 1, 2026-11-26),
    /// so an expired row is history, not damage. It stays stored, is exported and restored as it
    /// is, and reports nothing.
    private func validateIntents(
        _ snapshot: OperationalRealitySnapshot,
        into issues: inout [OperationalIntegrityIssue]
    ) {
        var keys: Set<String> = []
        for record in snapshot.records(.confirmedPlanningIntent) {
            let payload = record.payload
            guard let sourceID = payload["sourceStableID"]?.uuidValue,
                  let effectiveStart = strictOptionalDate(payload, "effectiveStart"),
                  let effectiveEnd = strictOptionalDate(payload, "effectiveEnd"),
                  let targetUnitRaw = strictOptionalString(payload, "targetUnitRaw"),
                  let minimumValue = strictOptionalInt(payload, "minimumValue"),
                  let desiredValue = strictOptionalInt(payload, "desiredValue"),
                  let targetUntil = strictOptionalDate(payload, "targetUntil"),
                  let decoded = try? ConfirmedPlanningIntentRecordDecoder().decode(
                    ConfirmedPlanningIntentRecord(
                        sourceKindRaw: payload["sourceKindRaw"]?.stringValue ?? "",
                        sourceStableID: sourceID,
                        scopeRaw: payload["scopeRaw"]?.stringValue ?? "",
                        effectiveStart: effectiveStart,
                        effectiveEnd: effectiveEnd,
                        strengthRaw: payload["strengthRaw"]?.stringValue ?? "",
                        roleRaw: payload["roleRaw"]?.stringValue ?? "",
                        targetModeRaw: payload["targetModeRaw"]?.stringValue ?? "",
                        targetUnitRaw: targetUnitRaw,
                        minimumValue: minimumValue,
                        desiredValue: desiredValue,
                        targetHorizonRaw: payload["targetHorizonRaw"]?.stringValue ?? "",
                        targetUntil: targetUntil,
                        confirmationOriginRaw: payload["confirmationOriginRaw"]?.stringValue ?? ""
                    )
                  ) else {
                issues.append(issue("invalid-confirmed-intent", .blocking, .confirmedPlanningIntent, record.stableID))
                continue
            }
            let key = decoded.logicalKey.canonicalOrderKey
            if !keys.insert(key).inserted {
                issues.append(issue("duplicate-confirmed-intent-key", .blocking, .confirmedPlanningIntent, record.stableID))
            }
        }
    }

    private func strictOptionalDate(
        _ payload: [String: ExactBackupValue],
        _ key: String
    ) -> Date?? {
        guard let raw = payload[key] else { return nil }
        if raw.isNull { return .some(nil) }
        guard let value = raw.dateValue else { return nil }
        return .some(value)
    }

    private func strictOptionalString(
        _ payload: [String: ExactBackupValue],
        _ key: String
    ) -> String?? {
        guard let raw = payload[key] else { return nil }
        if raw.isNull { return .some(nil) }
        guard let value = raw.stringValue else { return nil }
        return .some(value)
    }

    private func strictOptionalInt(
        _ payload: [String: ExactBackupValue],
        _ key: String
    ) -> Int?? {
        guard let raw = payload[key] else { return nil }
        if raw.isNull { return .some(nil) }
        guard let value = raw.integerValue else { return nil }
        return .some(value)
    }

    private func validateTrustLedger(
        _ snapshot: OperationalRealitySnapshot,
        into issues: inout [OperationalIntegrityIssue]
    ) {
        let records = snapshot.records(.planningTrustEvent)
        let epochs = Set(records.compactMap { $0.payload["ledgerEpochID"]?.uuidValue })
        if epochs.count > 1 {
            issues.append(issue("multiple-trust-ledger-epochs", .blocking, .planningTrustEvent, nil))
        }
        var ordinals: Set<Int64> = []
        var ordered: [Int64] = []
        for record in records {
            guard let ordinal = record.payload["localOrdinal"]?.int64Value, ordinal > 0 else {
                issues.append(issue("invalid-trust-ordinal", .blocking, .planningTrustEvent, record.stableID))
                continue
            }
            if !ordinals.insert(ordinal).inserted {
                issues.append(issue("duplicate-trust-ordinal", .blocking, .planningTrustEvent, record.stableID))
            }
            ordered.append(ordinal)
            guard let kindRaw = record.payload["eventKindRaw"]?.stringValue,
                  let version = record.payload["payloadVersion"]?.stringValue,
                  let data = record.payload["payloadData"]?.dataValue,
                  let fingerprint = record.payload["payloadFingerprint"]?.stringValue else {
                issues.append(issue("invalid-trust-payload", .warning, .planningTrustEvent, record.stableID))
                continue
            }
            do {
                _ = try PlanningTrustCodec.decode(
                    kindRaw: kindRaw,
                    version: version,
                    data: data,
                    fingerprint: fingerprint
                )
            } catch {
                issues.append(issue("invalid-trust-payload", .warning, .planningTrustEvent, record.stableID))
            }
        }
        let stable = ordered.sorted()
        if let first = stable.first, let last = stable.last,
           last - first + 1 != Int64(stable.count) {
            issues.append(issue("trust-ordinal-gap", .warning, .planningTrustEvent, nil))
        }
    }

    private func issue(
        _ code: String,
        _ severity: OperationalIntegrityIssue.Severity,
        _ kind: BackupModelKind?,
        _ stableID: String?
    ) -> OperationalIntegrityIssue {
        OperationalIntegrityIssue(
            code: code,
            severity: severity,
            modelKind: kind,
            stableID: stableID
        )
    }
}
