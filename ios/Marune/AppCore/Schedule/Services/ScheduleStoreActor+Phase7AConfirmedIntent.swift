import Foundation
import SwiftData

extension ScheduleStoreActor: ConfirmedPlanningIntentStoring {
    func phase7FConfirmedIntentSnapshots(
        limit: Int
    ) throws -> [ReviewPersistedIntentSnapshot] {
        var descriptor = FetchDescriptor<ConfirmedPlanningIntent>()
        descriptor.fetchLimit = limit + 1
        let rows = try modelContext.fetch(descriptor)
        guard rows.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .confirmedPlanningIntents,
                limit: limit
            )
        }
        return try rows.map { row in
            ReviewPersistedIntentSnapshot(
                id: row.id,
                intent: try phase7ProjectedIntent(row),
                confirmedAt: row.confirmedAt,
                createdAt: row.createdAt,
                updatedAt: row.updatedAt
            )
        }.sorted {
            if $0.intent.canonicalOrderKey != $1.intent.canonicalOrderKey {
                return $0.intent.canonicalOrderKey < $1.intent.canonicalOrderKey
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    func apply(
        batch: ConfirmedIntentMutationBatch,
        at date: Date = Date()
    ) async throws -> ConfirmedIntentWriteResult {
        do {
            let prepared = try batch.mutations.map(phase7PrepareMutation)
            let inserted = prepared.reduce(0) { $0 + ($1.kind == .insert ? 1 : 0) }
            let updated = prepared.reduce(0) { $0 + ($1.kind == .update ? 1 : 0) }
            let deleted = prepared.reduce(0) { $0 + ($1.kind == .delete ? 1 : 0) }
            let unchanged = prepared.reduce(0) { $0 + ($1.kind == .unchanged ? 1 : 0) }

            guard inserted + updated + deleted > 0 else {
                return ConfirmedIntentWriteResult(
                    inserted: 0,
                    updated: 0,
                    deleted: 0,
                    unchanged: unchanged
                )
            }

            try operationalGate.withWriteAccess {
                try modelContext.transaction {
                    let trustMutations = try prepared.compactMap(phase8IntentMutation)
                    for mutation in prepared {
                        try phase7Stage(mutation)
                    }
                    let origin = batch.mutations.compactMap { mutation -> String? in
                        guard case .upsert(let value) = mutation else { return nil }
                        return value.confirmationOrigin.rawValue
                    }.sorted().first ?? "explicitClear"
                    let fingerprint = PlanningTrustCodec.semanticFingerprint(
                        trustMutations.map(String.init(reflecting:)).sorted()
                    )
                    try insertTrustEvent(draft: PlanningTrustEventDraft(
                        payload: .intentBatch(PlanningTrustIntentBatchPayload(
                            originRaw: origin,
                            batchFingerprint: fingerprint,
                            mutations: trustMutations
                        )),
                        consentBoundary: .intentConfirmation,
                        occurredAt: date,
                        correlationKind: .intentBatch,
                        correlationID: fingerprint
                    ))
                    try beforeSave?()
                }
            }
            return ConfirmedIntentWriteResult(
                inserted: inserted,
                updated: updated,
                deleted: deleted,
                unchanged: unchanged
            )
        } catch let error as ConfirmedIntentStoreError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw ConfirmedIntentStoreError.atomicWriteFailed
        }
    }

    /// User confirmation is an exact, revision-bound consent. Revision
    /// validation and intent mutation share this actor's non-reentrant
    /// ModelContext transaction with schedule, execution, and calibration
    /// writes so two old-Reality consents cannot both succeed.
    func confirm(
        batch: ConfirmedIntentMutationBatch,
        basedOnRevision: PlanningRevision,
        revisionScope: PlanningRevisionScope
    ) async throws -> ConfirmedIntentWriteResult {
        do {
            var result: ConfirmedIntentWriteResult?
            try operationalGate.withWriteAccess {
                try modelContext.transaction {
                let beforeSource = try phase6PlanningSnapshotSource(
                    request: revisionScope.readRequest
                )
                let before = try PlanningSnapshotService.assemble(
                    scope: revisionScope,
                    source: beforeSource
                )
                guard before.revision == basedOnRevision else {
                    throw ConfirmedIntentStoreError.stale(
                        expected: basedOnRevision,
                        current: before.revision
                    )
                }

                let prepared = try batch.mutations.map(phase7PrepareMutation)
                let inserted = prepared.reduce(0) { $0 + ($1.kind == .insert ? 1 : 0) }
                let updated = prepared.reduce(0) { $0 + ($1.kind == .update ? 1 : 0) }
                let deleted = prepared.reduce(0) { $0 + ($1.kind == .delete ? 1 : 0) }
                let unchanged = prepared.reduce(0) { $0 + ($1.kind == .unchanged ? 1 : 0) }

                let trustMutations = try prepared.compactMap(phase8IntentMutation)

                for mutation in prepared {
                    try phase7Stage(mutation)
                }
                if inserted + updated + deleted > 0 {
                    try beforeSave?()
                }

                let afterSource = try phase6PlanningSnapshotSource(
                    request: revisionScope.readRequest
                )
                let after = try PlanningSnapshotService.assemble(
                    scope: revisionScope,
                    source: afterSource
                )
                let semanticChange = inserted + updated + deleted > 0
                guard semanticChange
                        ? after.revision != before.revision
                        : after.revision == before.revision else {
                    throw ConfirmedIntentStoreError.postconditionFailed
                }
                if semanticChange {
                    let origin = batch.mutations.compactMap { mutation -> String? in
                        guard case .upsert(let value) = mutation else { return nil }
                        return value.confirmationOrigin.rawValue
                    }.sorted().first ?? "explicitClear"
                    let fingerprint = PlanningTrustCodec.semanticFingerprint(
                        trustMutations.map(String.init(reflecting:)).sorted()
                    )
                    try insertTrustEvent(draft: PlanningTrustEventDraft(
                        payload: .intentBatch(PlanningTrustIntentBatchPayload(
                            originRaw: origin,
                            batchFingerprint: fingerprint,
                            mutations: trustMutations
                        )),
                        consentBoundary: .intentConfirmation,
                        occurredAt: batch.mutations.compactMap { mutation -> Date? in
                            guard case .upsert(let value) = mutation else { return nil }
                            return value.confirmedAt
                        }.max() ?? revisionScope.referenceNow,
                        revisionBinding: try PlanningTrustRevisionBinding(
                            scope: revisionScope,
                            before: before.revision,
                            after: after.revision
                        ),
                        correlationKind: .intentBatch,
                        correlationID: fingerprint
                    ))
                }
                    result = ConfirmedIntentWriteResult(
                        inserted: inserted,
                        updated: updated,
                        deleted: deleted,
                        unchanged: unchanged
                    )
                }
            }
            guard let result else {
                throw ConfirmedIntentStoreError.atomicWriteFailed
            }
            return result
        } catch let error as ConfirmedIntentStoreError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw ConfirmedIntentStoreError.atomicWriteFailed
        }
    }

    func phase7ApplicableConfirmedIntents(
        request: PlanningSnapshotReadRequest,
        activeLifeAreaIDs: Set<UUID>,
        activeProjectIDs: Set<UUID>,
        activeStepIDs: Set<UUID>,
        activeWorkItemIDs: Set<UUID> = [],
        activeRoutineIDs: Set<UUID>
    ) throws -> [ConfirmedCommitmentIntent] {
        try phase7ApplicableConfirmedIntents(request: request) { source, _ in
            phase7SourceIsActive(
                source,
                lifeAreas: activeLifeAreaIDs,
                projects: activeProjectIDs,
                steps: activeStepIDs,
                workItems: activeWorkItemIDs,
                routines: activeRoutineIDs
            )
        }
    }

    /// The stored rows that apply at `request.now`, of the sources and scopes `isActive` takes:
    /// every current default, and of each source's current values for this week the one confirmed
    /// last. A row `isActive` leaves out is never decoded past its scope and source, so it stays
    /// inert. The planning snapshot and the weekly list read rows here, and so does the read of
    /// which items at 쉼 by default this week's value wakes (`planningAwakeItems`, S8).
    func phase7ApplicableConfirmedIntents(
        request: PlanningSnapshotReadRequest,
        isActive: (CommitmentSource, CommitmentIntentScope) throws -> Bool
    ) throws -> [ConfirmedCommitmentIntent] {
        var descriptor = FetchDescriptor<ConfirmedPlanningIntent>()
        descriptor.fetchLimit = request.entityLimit + 1
        let rows = try modelContext.fetch(descriptor)
        guard rows.count <= request.entityLimit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(
                entity: .confirmedPlanningIntents,
                limit: request.entityLimit
            )
        }

        var values: [(PlanningIntentLogicalKey, ConfirmedCommitmentIntent)] = []
        var keys = Set<PlanningIntentLogicalKey>()
        // A week value is stored for Monday to next Monday, so a second change in a week updates it.
        // Rows an older build stored for today and seven days can still overlap one, so two can be
        // current at once. All stay stored; the one confirmed last applies (2026-11-24).
        var latestOverrides: [
            CommitmentSource: (row: ConfirmedPlanningIntent, intent: ConfirmedCommitmentIntent)
        ] = [:]
        for row in rows {
            let record = phase7Record(row)
            let scope: CommitmentIntentScope
            do {
                scope = try ConfirmedPlanningIntentRecordDecoder().decodeScope(record)
            } catch {
                throw ConfirmedIntentStoreError.invalidPersistedIntent(row.id)
            }
            guard scope.isCurrent(
                at: request.now,
                planningHorizon: request.horizon
            ) else {
                continue
            }
            // A week value counts only in the Monday week it starts in, so a 목표 수정 stored for
            // Thursday and seven days stops at Sunday (step 1). Every plan's evidence window starts
            // on this week's Monday (`PlanningSnapshotService.makeRevisionScope`).
            if case .horizonOverride(let interval) = scope,
               !PlanningWeek.boundedRowIsCurrent(
                   start: interval.start,
                   end: interval.end,
                   at: request.now,
                   weekStart: request.evidenceStart
               ) {
                continue
            }
            let source: CommitmentSource
            do {
                source = try ConfirmedPlanningIntentRecordDecoder().decodeSource(record)
            } catch {
                throw ConfirmedIntentStoreError.invalidPersistedIntent(row.id)
            }
            guard try isActive(source, scope) else {
                continue
            }
            let projected = try phase7ProjectedIntent(row, record: record)
            let key = projected.logicalKey
            guard keys.insert(key).inserted else {
                throw ConfirmedIntentStoreError.duplicatePersistedIntent(key)
            }
            if case .horizonOverride = projected.scope {
                let source = projected.commitmentSource
                if let current = latestOverrides[source],
                   !phase7ConfirmedLater(row, than: current.row) {
                    continue
                }
                latestOverrides[source] = (row, projected)
                continue
            }
            values.append((key, projected))
        }
        values += latestOverrides.values.map { ($0.intent.logicalKey, $0.intent) }
        return values.sorted {
            if $0.0.canonicalOrderKey != $1.0.canonicalOrderKey {
                return $0.0.canonicalOrderKey < $1.0.canonicalOrderKey
            }
            return $0.1.canonicalOrderKey < $1.1.canonicalOrderKey
        }.map(\.1)
    }

    /// Two overrides of one item never share a period (that is one key), so the confirmation
    /// time and then the later period order them whatever order the store reads them in.
    private func phase7ConfirmedLater(
        _ row: ConfirmedPlanningIntent,
        than other: ConfirmedPlanningIntent
    ) -> Bool {
        if row.confirmedAt != other.confirmedAt { return row.confirmedAt > other.confirmedAt }
        let start = row.effectiveStart ?? .distantPast
        let otherStart = other.effectiveStart ?? .distantPast
        if start != otherStart { return start > otherStart }
        return (row.effectiveEnd ?? .distantPast) > (other.effectiveEnd ?? .distantPast)
    }

    enum Phase7PreparedKind: Equatable {
        case insert
        case update
        case delete
        case unchanged
    }

    struct Phase7PreparedMutation {
        let kind: Phase7PreparedKind
        let mutation: ConfirmedIntentMutation
        let row: ConfirmedPlanningIntent?
    }

    func phase7PrepareMutation(
        _ mutation: ConfirmedIntentMutation
    ) throws -> Phase7PreparedMutation {
        let rows = try phase7Rows(matching: mutation.logicalKey)
        guard rows.count <= 1 else {
            throw ConfirmedIntentStoreError.duplicatePersistedIntent(
                mutation.logicalKey
            )
        }
        switch mutation {
        case .clear:
            return Phase7PreparedMutation(
                kind: rows.isEmpty ? .unchanged : .delete,
                mutation: mutation,
                row: rows.first
            )

        case .upsert(let value):
            try phase7ValidateSourceExists(value.intent.commitmentSource, scope: value.intent.scope)
            guard let row = rows.first else {
                return Phase7PreparedMutation(
                    kind: .insert,
                    mutation: mutation,
                    row: nil
                )
            }
            let existing = try phase7ProjectedIntent(row)
            let unchanged = try existing == value.intent
                && !phase7RestartsRemainingCount(row, with: value)
            return Phase7PreparedMutation(
                kind: unchanged ? .unchanged : .update,
                mutation: mutation,
                row: row
            )
        }
    }

    /// When each task's 남은 시간 for this week in `intents` was confirmed: its stored row's
    /// `confirmedAt` (after S11).
    func phase7RemainingConfirmationTimes(
        _ intents: [ConfirmedCommitmentIntent]
    ) throws -> [UUID: Date] {
        var result: [UUID: Date] = [:]
        for intent in intents {
            guard case .workItem(let id) = intent.commitmentSource,
                  case .horizonOverride = intent.scope,
                  case .desired(.duration(let minutes)) = intent.policy.allocationTarget,
                  minutes.minutes > 0,
                  let row = try phase7Rows(matching: intent.logicalKey).first else { continue }
            result[id] = row.confirmedAt
        }
        return result
    }

    /// A task's 남은 시간 confirmed again as it is stored, after work was recorded against it, is a
    /// new confirmation, so its count starts again (after S11). Any other upsert of the value
    /// stored changes nothing.
    private func phase7RestartsRemainingCount(
        _ row: ConfirmedPlanningIntent,
        with value: ValidatedConfirmedIntent
    ) throws -> Bool {
        guard case .workItem(let id) = value.intent.commitmentSource,
              case .horizonOverride = value.intent.scope,
              case .desired(.duration(let minutes)) = value.intent.policy.allocationTarget,
              minutes.minutes > 0,
              value.confirmedAt > row.confirmedAt else { return false }
        return try planningRecordedSince(
            confirmedAt: [id: row.confirmedAt],
            limit: PlanningSnapshotReadRequest.defaultEntityLimit
        )[id, default: 0] > 0
    }

    func phase7Stage(_ prepared: Phase7PreparedMutation) throws {
        switch (prepared.kind, prepared.mutation) {
        case (.insert, .upsert(let value)):
            let row = ConfirmedPlanningIntent(
                sourceKindRaw: "",
                sourceStableID: value.logicalKey.source.stableID,
                scopeRaw: "",
                strengthRaw: "",
                roleRaw: "",
                targetModeRaw: "",
                targetHorizonRaw: "",
                confirmationOriginRaw: value.confirmationOrigin.rawValue,
                confirmedAt: value.confirmedAt,
                createdAt: value.confirmedAt
            )
            phase7Assign(value, to: row, isInsert: true)
            modelContext.insert(row)

        case (.update, .upsert(let value)):
            guard let row = prepared.row else {
                throw ConfirmedIntentStoreError.atomicWriteFailed
            }
            phase7Assign(value, to: row, isInsert: false)

        case (.delete, .clear):
            guard let row = prepared.row else {
                throw ConfirmedIntentStoreError.atomicWriteFailed
            }
            modelContext.delete(row)

        case (.unchanged, _):
            break

        default:
            throw ConfirmedIntentStoreError.atomicWriteFailed
        }
    }

    func phase8IntentMutation(
        _ prepared: Phase7PreparedMutation
    ) throws -> PlanningTrustIntentMutation? {
        guard prepared.kind != .unchanged else { return nil }
        let key = prepared.mutation.logicalKey
        let sourceKind: PlanningTrustSourceKind
        switch key.source {
        case .lifeArea: sourceKind = .lifeArea
        case .project: sourceKind = .project
        case .projectStep: sourceKind = .projectStep
        case .workItem: sourceKind = .workItem
        case .routine: sourceKind = .routine
        case .explicit: throw ConfirmedIntentStoreError.unsupportedSource
        }
        let scopeRaw: String
        let start: Date?
        let end: Date?
        switch key.scope {
        case .persistent:
            scopeRaw = ConfirmedPlanningIntentScopeKind.persistent.rawValue
            start = nil
            end = nil
        case .bounded(let valueStart, let valueEnd):
            scopeRaw = ConfirmedPlanningIntentScopeKind.boundedOverride.rawValue
            start = valueStart
            end = valueEnd
        }
        let beforePolicy = try prepared.row.map {
            PlanningTrustIntentPolicy(try phase7ProjectedIntent($0).policy)
        }
        let afterPolicy: PlanningTrustIntentPolicy?
        switch prepared.mutation {
        case .upsert(let value): afterPolicy = PlanningTrustIntentPolicy(value.intent.policy)
        case .clear: afterPolicy = nil
        }
        let operation: PlanningTrustMutationOperation
        switch prepared.kind {
        case .insert, .update: operation = prepared.kind == .insert ? .create : .update
        case .delete: operation = .clear
        case .unchanged: return nil
        }
        return PlanningTrustIntentMutation(
            operation: operation,
            source: PlanningTrustSourceIdentity(
                kind: sourceKind,
                id: key.source.stableID
            ),
            scopeRaw: scopeRaw,
            effectiveStart: start,
            effectiveEnd: end,
            beforePolicy: beforePolicy,
            afterPolicy: afterPolicy
        )
    }

    private func phase7Assign(
        _ value: ValidatedConfirmedIntent,
        to row: ConfirmedPlanningIntent,
        isInsert: Bool
    ) {
        let intent = value.intent
        switch intent.commitmentSource {
        case .lifeArea(let id):
            row.sourceKindRaw = ConfirmedPlanningIntentSourceKind.lifeArea.rawValue
            row.sourceStableID = id
        case .project(let id):
            row.sourceKindRaw = ConfirmedPlanningIntentSourceKind.project.rawValue
            row.sourceStableID = id
        case .projectStep(let id):
            row.sourceKindRaw = ConfirmedPlanningIntentSourceKind.projectStep.rawValue
            row.sourceStableID = id
        case .workItem(let id):
            row.sourceKindRaw = ConfirmedPlanningIntentSourceKind.workItem.rawValue
            row.sourceStableID = id
        case .routine(let id):
            row.sourceKindRaw = ConfirmedPlanningIntentSourceKind.routine.rawValue
            row.sourceStableID = id
        case .explicit:
            return
        }

        switch intent.scope {
        case .persistent:
            row.scopeRaw = ConfirmedPlanningIntentScopeKind.persistent.rawValue
            row.effectiveStart = nil
            row.effectiveEnd = nil
        case .horizonOverride(let interval):
            row.scopeRaw = ConfirmedPlanningIntentScopeKind.boundedOverride.rawValue
            row.effectiveStart = interval.start
            row.effectiveEnd = interval.end
        }

        row.strengthRaw = intent.policy.strength.rawValue
        row.roleRaw = intent.policy.role.rawValue
        phase7Assign(target: intent.policy.allocationTarget, to: row)
        switch intent.policy.horizon {
        case .daily:
            row.targetHorizonRaw = ConfirmedPlanningIntentTargetHorizon.daily.rawValue
            row.targetUntil = nil
        case .weekly:
            row.targetHorizonRaw = ConfirmedPlanningIntentTargetHorizon.weekly.rawValue
            row.targetUntil = nil
        case .until(let date):
            row.targetHorizonRaw = ConfirmedPlanningIntentTargetHorizon.until.rawValue
            row.targetUntil = date
        }
        row.confirmationOriginRaw = value.confirmationOrigin.rawValue
        row.confirmedAt = value.confirmedAt
        row.updatedAt = value.confirmedAt
        if isInsert { row.createdAt = value.confirmedAt }
    }

    private func phase7Assign(
        target: AllocationTargetIntent,
        to row: ConfirmedPlanningIntent
    ) {
        switch target {
        case .none:
            row.targetModeRaw = ConfirmedPlanningIntentTargetMode.none.rawValue
            row.targetUnitRaw = nil
            row.minimumValue = nil
            row.desiredValue = nil
        case .desired(let desired):
            row.targetModeRaw = ConfirmedPlanningIntentTargetMode.desired.rawValue
            let encoded = phase7Amount(desired)
            row.targetUnitRaw = encoded.unit.rawValue
            row.minimumValue = nil
            row.desiredValue = encoded.value
        case .band(let band):
            row.targetModeRaw = ConfirmedPlanningIntentTargetMode.band.rawValue
            let minimum = phase7Amount(band.minimum)
            let desired = phase7Amount(band.desired)
            row.targetUnitRaw = minimum.unit.rawValue
            row.minimumValue = minimum.value
            row.desiredValue = desired.value
        }
    }

    private func phase7Amount(
        _ amount: TargetAmount
    ) -> (unit: ConfirmedPlanningIntentTargetUnit, value: Int) {
        switch amount {
        case .duration(let duration): (.duration, duration.minutes)
        case .occurrences(let count): (.occurrences, count.value)
        }
    }

    private func phase7Rows(
        matching key: PlanningIntentLogicalKey
    ) throws -> [ConfirmedPlanningIntent] {
        let sourceID = key.source.stableID
        let sourceKind = try phase7SourceKind(key.source).rawValue
        let scopeRaw: String
        let start: Date?
        let end: Date?
        switch key.scope {
        case .persistent:
            scopeRaw = ConfirmedPlanningIntentScopeKind.persistent.rawValue
            start = nil
            end = nil
        case .bounded(let valueStart, let valueEnd):
            scopeRaw = ConfirmedPlanningIntentScopeKind.boundedOverride.rawValue
            start = valueStart
            end = valueEnd
        }
        let descriptor = FetchDescriptor<ConfirmedPlanningIntent>(
            predicate: #Predicate<ConfirmedPlanningIntent> {
                $0.sourceStableID == sourceID
                    && $0.sourceKindRaw == sourceKind
                    && $0.scopeRaw == scopeRaw
                    && $0.effectiveStart == start
                    && $0.effectiveEnd == end
            }
        )
        return try modelContext.fetch(descriptor)
    }

    /// A value for this week may be stored for an item at 쉼 by default, which it wakes for the week
    /// (step 1 S8): a 쉬는 중 routine, one resting with its project, a 보류 project, and a task of
    /// one. A default of its own stays refused for them, so 관리's lock (S6) holds, and a 완료 or
    /// archived item, an archived routine, and a task that is not remaining are refused either way.
    private func phase7ValidateSourceExists(
        _ source: CommitmentSource,
        scope: CommitmentIntentScope
    ) throws {
        let isThisWeek: Bool = if case .horizonOverride = scope { true } else { false }
        switch source {
        case .lifeArea(let id):
            let descriptor = FetchDescriptor<LifeArea>(predicate: #Predicate { $0.id == id })
            guard let value = try modelContext.fetch(descriptor).first,
                  value.archivedAt == nil else {
                throw ConfirmedIntentStoreError.sourceUnavailable(source)
            }
        case .project(let id):
            let descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })
            guard let value = try modelContext.fetch(descriptor).first,
                  value.archivedAt == nil,
                  isThisWeek
                    ? value.classification.isOpen
                    : value.status == .active && value.paceState != .dormant else {
                throw ConfirmedIntentStoreError.sourceUnavailable(source)
            }
        case .projectStep(let id):
            try phase7ValidateWorkItemSource(id: id, source: source, isThisWeek: isThisWeek)
        case .workItem(let id):
            try phase7ValidateWorkItemSource(id: id, source: source, isThisWeek: isThisWeek)
        case .routine(let id):
            let descriptor = FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })
            guard let value = try modelContext.fetch(descriptor).first,
                  value.archivedAt == nil else {
                throw ConfirmedIntentStoreError.sourceUnavailable(source)
            }
            guard try isThisWeek
                    || value.paceState != .dormant && !planningRoutineRestsWithProject(value) else {
                throw ConfirmedIntentStoreError.sourceUnavailable(source)
            }
        case .explicit:
            throw ConfirmedIntentStoreError.unsupportedSource
        }
    }

    private func phase7ValidateWorkItemSource(
        id: UUID,
        source: CommitmentSource,
        isThisWeek: Bool
    ) throws {
        var descriptor = FetchDescriptor<WorkItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 2
        let matches = try modelContext.fetch(descriptor)
        guard matches.count == 1,
              let value = matches.first,
              value.hasValidPersistedStatus,
              value.hasValidPersistedDeadline,
              (try? WorkItemDomainValidator.validate(value)) != nil,
              value.status.isRemaining else {
            throw ConfirmedIntentStoreError.sourceUnavailable(source)
        }
        if let project = value.project {
            guard value.standaloneLifeArea == nil,
                  project.archivedAt == nil,
                  isThisWeek
                    ? project.classification.isOpen
                    : project.status == .active && project.paceState != .dormant,
                  project.lifeArea?.archivedAt == nil else {
                throw ConfirmedIntentStoreError.sourceUnavailable(source)
            }
        } else {
            guard value.standaloneLifeArea?.archivedAt == nil else {
                throw ConfirmedIntentStoreError.sourceUnavailable(source)
            }
        }
    }

    private func phase7ProjectedIntent(
        _ row: ConfirmedPlanningIntent
    ) throws -> ConfirmedCommitmentIntent {
        try phase7ProjectedIntent(row, record: phase7Record(row))
    }

    private func phase7ProjectedIntent(
        _ row: ConfirmedPlanningIntent,
        record: ConfirmedPlanningIntentRecord
    ) throws -> ConfirmedCommitmentIntent {
        do {
            return try ConfirmedPlanningIntentRecordDecoder().decode(record)
        } catch {
            throw ConfirmedIntentStoreError.invalidPersistedIntent(row.id)
        }
    }

    private func phase7Record(
        _ row: ConfirmedPlanningIntent
    ) -> ConfirmedPlanningIntentRecord {
        ConfirmedPlanningIntentRecord(
            sourceKindRaw: row.sourceKindRaw,
            sourceStableID: row.sourceStableID,
            scopeRaw: row.scopeRaw,
            effectiveStart: row.effectiveStart,
            effectiveEnd: row.effectiveEnd,
            strengthRaw: row.strengthRaw,
            roleRaw: row.roleRaw,
            targetModeRaw: row.targetModeRaw,
            targetUnitRaw: row.targetUnitRaw,
            minimumValue: row.minimumValue,
            desiredValue: row.desiredValue,
            targetHorizonRaw: row.targetHorizonRaw,
            targetUntil: row.targetUntil,
            confirmationOriginRaw: row.confirmationOriginRaw
        )
    }

    private func phase7SourceKind(
        _ source: CommitmentSource
    ) throws -> ConfirmedPlanningIntentSourceKind {
        switch source {
        case .lifeArea: .lifeArea
        case .project: .project
        case .projectStep: .projectStep
        case .workItem: .workItem
        case .routine: .routine
        case .explicit: throw ConfirmedIntentStoreError.unsupportedSource
        }
    }

    private func phase7SourceIsActive(
        _ source: CommitmentSource,
        lifeAreas: Set<UUID>,
        projects: Set<UUID>,
        steps: Set<UUID>,
        workItems: Set<UUID>,
        routines: Set<UUID>
    ) -> Bool {
        switch source {
        case .lifeArea(let id): lifeAreas.contains(id)
        case .project(let id): projects.contains(id)
        case .projectStep(let id): steps.contains(id)
        case .workItem(let id): workItems.contains(id)
        case .routine(let id): routines.contains(id)
        case .explicit: false
        }
    }

    /// Stages explicit clears for every confirmed direction owned by one
    /// LifeArea. The caller owns the surrounding actor transaction and Trust
    /// event insertion so deletion cannot commit separately from intent clear.
    func phase7StageLifeAreaIntentClears(
        lifeAreaID: UUID
    ) throws -> [PlanningTrustIntentMutation] {
        let sourceKind = ConfirmedPlanningIntentSourceKind.lifeArea.rawValue
        let descriptor = FetchDescriptor<ConfirmedPlanningIntent>(
            predicate: #Predicate {
                $0.sourceStableID == lifeAreaID && $0.sourceKindRaw == sourceKind
            }
        )
        let rows = try modelContext.fetch(descriptor).sorted {
            if $0.scopeRaw != $1.scopeRaw { return $0.scopeRaw < $1.scopeRaw }
            if $0.effectiveStart != $1.effectiveStart {
                return ($0.effectiveStart ?? .distantPast) < ($1.effectiveStart ?? .distantPast)
            }
            return $0.id.uuidString < $1.id.uuidString
        }
        return try rows.map { row in
            let projected = try phase7ProjectedIntent(row)
            let mutation = PlanningTrustIntentMutation(
                operation: .clear,
                source: PlanningTrustSourceIdentity(kind: .lifeArea, id: lifeAreaID),
                scopeRaw: row.scopeRaw,
                effectiveStart: row.effectiveStart,
                effectiveEnd: row.effectiveEnd,
                beforePolicy: PlanningTrustIntentPolicy(projected.policy),
                afterPolicy: nil
            )
            modelContext.delete(row)
            return mutation
        }
    }
}

private extension CommitmentSource {
    var stableID: UUID {
        switch self {
        case .lifeArea(let id), .project(let id), .projectStep(let id), .workItem(let id),
             .routine(let id), .explicit(let id):
            id
        }
    }
}
