import Foundation
import SwiftData

extension ScheduleStoreActor {
    @discardableResult
    func insertTrustEvent(
        draft: PlanningTrustEventDraft
    ) throws -> PlanningTrustEvent {
        let encoded = try PlanningTrustCodec.encode(draft.payload)
        let revision: (String?, Data?, String?, String?)
        if let binding = draft.revisionBinding {
            let scope = try PlanningTrustCodec.encodeRevisionScope(binding.scope)
            revision = (
                scope.version,
                scope.data,
                binding.before.rawValue,
                binding.after.rawValue
            )
        } else {
            revision = (nil, nil, nil, nil)
        }
        try PlanningTrustCodec.validateRevisionMetadata(
            version: revision.0,
            data: revision.1,
            before: revision.2,
            after: revision.3
        )
        let position = try nextTrustLedgerPosition()
        let row = PlanningTrustEvent(
            ledgerEpochID: position.epoch,
            localOrdinal: position.ordinal,
            eventKindRaw: draft.payload.eventKind.rawValue,
            consentBoundaryRaw: draft.consentBoundary?.rawValue,
            occurredAt: draft.occurredAt,
            revisionScopeVersion: revision.0,
            revisionScopeData: revision.1,
            beforePlanningRevision: revision.2,
            afterPlanningRevision: revision.3,
            correlationKindRaw: draft.correlationKind?.rawValue,
            correlationIDRaw: draft.correlationID,
            payloadVersion: encoded.version,
            payloadData: encoded.data,
            payloadFingerprint: encoded.fingerprint,
            createdAt: draft.occurredAt
        )
        modelContext.insert(row)
        return row
    }

    func fetchPlanningTrustEvents(
        beforeOrdinal: Int64? = nil,
        limit: Int = 50
    ) throws -> PlanningTrustEventPage {
        guard limit > 0, limit <= 200 else {
            throw PlanningTrustLedgerError.malformedPayload
        }
        var descriptor: FetchDescriptor<PlanningTrustEvent>
        if let beforeOrdinal {
            descriptor = FetchDescriptor(
                predicate: #Predicate<PlanningTrustEvent> {
                    $0.localOrdinal < beforeOrdinal
                },
                sortBy: [SortDescriptor(\.localOrdinal, order: .reverse)]
            )
        } else {
            descriptor = FetchDescriptor(
                sortBy: [SortDescriptor(\.localOrdinal, order: .reverse)]
            )
        }
        descriptor.fetchLimit = limit + 1
        let rows = try modelContext.fetch(descriptor)
        let pageRows = Array(rows.prefix(limit))
        let ordinalCounts = Dictionary(grouping: rows, by: \.localOrdinal).mapValues(\.count)
        let expectedEpoch = rows.first?.ledgerEpochID
        return PlanningTrustEventPage(
            events: pageRows.map { row in
                trustEventSnapshot(
                    row,
                    structurallyCorrupt: ordinalCounts[row.localOrdinal, default: 0] > 1
                        || row.ledgerEpochID != expectedEpoch
                )
            },
            nextBeforeOrdinal: rows.count > limit ? pageRows.last?.localOrdinal : nil
        )
    }

    func fetchPlanningTrustSourceTitles(
        _ sources: [PlanningTrustSourceIdentity]
    ) throws -> [PlanningTrustSourceIdentity: String] {
        let requested = Set(sources)
        guard !requested.isEmpty else { return [:] }
        var result: [PlanningTrustSourceIdentity: String] = [:]
        for project in try modelContext.fetch(FetchDescriptor<Project>()) {
            let key = PlanningTrustSourceIdentity(kind: .project, id: project.id)
            if requested.contains(key) { result[key] = project.title }
        }
        for step in try modelContext.fetch(FetchDescriptor<ProjectStep>()) {
            for key in requested
            where (key.kind == .projectStep || key.kind == .workItem)
                && key.id == step.id {
                result[key] = step.title
            }
        }
        for routine in try modelContext.fetch(FetchDescriptor<Routine>()) {
            let key = PlanningTrustSourceIdentity(kind: .routine, id: routine.id)
            if requested.contains(key) { result[key] = routine.title }
        }
        for pattern in try modelContext.fetch(FetchDescriptor<RecurringTimePattern>()) {
            let key = PlanningTrustSourceIdentity(kind: .recurringTimePattern, id: pattern.id)
            if requested.contains(key) { result[key] = pattern.label }
        }
        for block in try modelContext.fetch(FetchDescriptor<ScheduledBlock>()) {
            for key in requested
            where (key.kind == .scheduledBlock || key.kind == .genericSchedule)
                && key.id == block.id {
                result[key] = block.title
            }
        }
        return result
    }

    private func nextTrustLedgerPosition() throws -> (epoch: UUID, ordinal: Int64) {
        if let cached = planningTrustLedgerPositionCache {
            guard cached.ordinal > 0, cached.ordinal < Int64.max else {
                throw PlanningTrustLedgerError.ordinalOverflow
            }
            let next = cached.ordinal + 1
            planningTrustLedgerPositionCache = (cached.epoch, next)
            return (cached.epoch, next)
        }
        var latestDescriptor = FetchDescriptor<PlanningTrustEvent>(
            sortBy: [SortDescriptor(\.localOrdinal, order: .reverse)]
        )
        latestDescriptor.fetchLimit = 1
        guard let latest = try modelContext.fetch(latestDescriptor).first else {
            let first = (epoch: UUID(), ordinal: Int64(1))
            planningTrustLedgerPositionCache = first
            return first
        }
        let epoch = latest.ledgerEpochID
        var foreignDescriptor = FetchDescriptor<PlanningTrustEvent>(
            predicate: #Predicate { $0.ledgerEpochID != epoch }
        )
        foreignDescriptor.fetchLimit = 1
        guard try modelContext.fetch(foreignDescriptor).isEmpty else {
            throw PlanningTrustLedgerError.inconsistentLedgerEpoch
        }
        guard latest.localOrdinal > 0, latest.localOrdinal < Int64.max else {
            throw PlanningTrustLedgerError.ordinalOverflow
        }
        let next = latest.localOrdinal + 1
        let ordinal = next
        var duplicateDescriptor = FetchDescriptor<PlanningTrustEvent>(
            predicate: #Predicate { $0.localOrdinal == ordinal }
        )
        duplicateDescriptor.fetchLimit = 1
        guard try modelContext.fetch(duplicateDescriptor).isEmpty else {
            throw PlanningTrustLedgerError.duplicateOrdinal
        }
        planningTrustLedgerPositionCache = (epoch, next)
        return (epoch, next)
    }

    func rollbackModelContextAndTrustLedgerPosition() {
        planningTrustLedgerPositionCache = nil
        modelContext.rollback()
    }

    private func trustEventSnapshot(
        _ row: PlanningTrustEvent,
        structurallyCorrupt: Bool
    ) -> PlanningTrustEventSnapshot {
        let decoded: PlanningTrustDecodedEvent
        do {
            guard !structurallyCorrupt else {
                throw PlanningTrustLedgerError.duplicateOrdinal
            }
            try PlanningTrustCodec.validateRevisionMetadata(
                version: row.revisionScopeVersion,
                data: row.revisionScopeData,
                before: row.beforePlanningRevision,
                after: row.afterPlanningRevision
            )
            decoded = .valid(try PlanningTrustCodec.decode(
                kindRaw: row.eventKindRaw,
                version: row.payloadVersion,
                data: row.payloadData,
                fingerprint: row.payloadFingerprint
            ))
        } catch {
            decoded = .corrupt
        }
        return PlanningTrustEventSnapshot(
            id: row.id,
            ledgerEpochID: row.ledgerEpochID,
            localOrdinal: row.localOrdinal,
            eventKind: PlanningTrustEventKind(rawValue: row.eventKindRaw),
            consentBoundary: row.consentBoundaryRaw.flatMap(PlanningTrustConsentBoundary.init),
            occurredAt: row.occurredAt,
            correlationKind: row.correlationKindRaw.flatMap(PlanningTrustCorrelationKind.init),
            correlationID: row.correlationIDRaw,
            decoded: decoded
        )
    }
}
