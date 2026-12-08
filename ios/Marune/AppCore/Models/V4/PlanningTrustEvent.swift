import Foundation
import SwiftData

extension MaruneSchemaV4 {
    /// Append-only, local evidence for one successful planning-semantic
    /// transaction. It is deliberately relationship-free so the ledger can
    /// never become a persistence authority for the domain objects it records.
    @Model
    final class PlanningTrustEvent {
        #Index<PlanningTrustEvent>([\.localOrdinal], [\.ledgerEpochID])

        var id: UUID = UUID()
        var ledgerEpochID: UUID = UUID()
        var localOrdinal: Int64 = 0
        var eventKindRaw: String = ""
        var consentBoundaryRaw: String?
        var occurredAt: Date = Date()
        var revisionScopeVersion: String?
        var revisionScopeData: Data?
        var beforePlanningRevision: String?
        var afterPlanningRevision: String?
        var correlationKindRaw: String?
        var correlationIDRaw: String?
        var payloadVersion: String = ""
        var payloadData: Data = Data()
        var payloadFingerprint: String = ""
        var createdAt: Date = Date()

        init(
            id: UUID = UUID(),
            ledgerEpochID: UUID,
            localOrdinal: Int64,
            eventKindRaw: String,
            consentBoundaryRaw: String?,
            occurredAt: Date,
            revisionScopeVersion: String?,
            revisionScopeData: Data?,
            beforePlanningRevision: String?,
            afterPlanningRevision: String?,
            correlationKindRaw: String?,
            correlationIDRaw: String?,
            payloadVersion: String,
            payloadData: Data,
            payloadFingerprint: String,
            createdAt: Date
        ) {
            self.id = id
            self.ledgerEpochID = ledgerEpochID
            self.localOrdinal = localOrdinal
            self.eventKindRaw = eventKindRaw
            self.consentBoundaryRaw = consentBoundaryRaw
            self.occurredAt = occurredAt
            self.revisionScopeVersion = revisionScopeVersion
            self.revisionScopeData = revisionScopeData
            self.beforePlanningRevision = beforePlanningRevision
            self.afterPlanningRevision = afterPlanningRevision
            self.correlationKindRaw = correlationKindRaw
            self.correlationIDRaw = correlationIDRaw
            self.payloadVersion = payloadVersion
            self.payloadData = payloadData
            self.payloadFingerprint = payloadFingerprint
            self.createdAt = createdAt
        }
    }
}
