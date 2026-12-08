import Foundation
import SwiftData

extension ScheduleStoreActor {
    func appendRestoreCompletedEvent(
        payload: PlanningTrustRestoreCompletedPayload,
        occurredAt: Date
    ) throws -> String {
        let encoded = try PlanningTrustCodec.encode(.restoreCompleted(payload))
        let operationID = payload.operationID.uuidString
        let existing = try modelContext.fetch(FetchDescriptor<PlanningTrustEvent>()).filter {
            $0.correlationKindRaw == PlanningTrustCorrelationKind.restoreOperation.rawValue
                && $0.correlationIDRaw == operationID
        }
        if let row = existing.first {
            guard existing.count == 1,
                  row.eventKindRaw == PlanningTrustEventKind.restoreCompleted.rawValue,
                  row.consentBoundaryRaw == PlanningTrustConsentBoundary.restoreConfirmation.rawValue,
                  row.payloadVersion == encoded.version,
                  row.payloadData == encoded.data,
                  row.payloadFingerprint == encoded.fingerprint,
                  row.revisionScopeVersion == nil,
                  row.revisionScopeData == nil,
                  row.beforePlanningRevision == nil,
                  row.afterPlanningRevision == nil else {
                throw OperationalRecoveryError.integrityBlocking
            }
            return row.payloadFingerprint
        }
        do {
            try operationalGate.withWriteAccess {
                try modelContext.transaction {
                    try insertTrustEvent(draft: PlanningTrustEventDraft(
                        payload: .restoreCompleted(payload),
                        consentBoundary: .restoreConfirmation,
                        occurredAt: occurredAt,
                        correlationKind: .restoreOperation,
                        correlationID: operationID
                    ))
                    try beforeSave?()
                }
            }
            return encoded.fingerprint
        } catch let error as OperationalRecoveryError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw OperationalRecoveryError.persistenceFailure
        }
    }
}
