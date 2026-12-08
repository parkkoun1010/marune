import CryptoKit
import Foundation

struct PlanningTrustRevisionScopeRecord: Codable, Equatable, Sendable {
    static let version = "phase8a.revision-scope.v1"
    let referenceNow: Date
    let horizonStart: Date
    let horizonEnd: Date
    let evidenceStart: Date
    let entityLimit: Int
    let canonicalizationVersion: String
    let confirmedIntentKeys: [String]

    init(_ scope: PlanningRevisionScope) {
        referenceNow = scope.referenceNow
        horizonStart = scope.horizon.start
        horizonEnd = scope.horizon.end
        evidenceStart = scope.evidenceStart
        entityLimit = scope.entityLimit
        canonicalizationVersion = scope.canonicalizationVersion
        confirmedIntentKeys = scope.confirmedIntents.map(\.canonicalOrderKey).sorted()
    }

    var isValid: Bool {
        horizonStart <= referenceNow
            && referenceNow < horizonEnd
            && evidenceStart <= referenceNow
            && entityLimit > 0
            && PlanningRevisionGenerator.supportedVersions.contains(canonicalizationVersion)
    }
}

enum PlanningTrustCodec {
    static func encode(
        _ payload: PlanningTrustPayload
    ) throws -> (version: String, data: Data, fingerprint: String) {
        let data: Data
        switch payload {
        case .intentBatch(let value): data = try canonicalEncode(value)
        case .scheduleProposal(let value):
            if value.payloadVersion == PlanningTrustScheduleProposalPayload.v2Version,
               !value.hasValidCancellationSemantics {
                throw PlanningTrustLedgerError.malformedPayload
            }
            data = try canonicalEncode(value)
        case .manualSchedule(let value): data = try canonicalEncode(value)
        case .planningSource(let value): data = try canonicalEncode(value)
        case .executionSession(let value): data = try canonicalEncode(value)
        case .executionOutcome(let value): data = try canonicalEncode(value)
        case .durationCalibration(let value): data = try canonicalEncode(value)
        case .restoreCompleted(let value): data = try canonicalEncode(value)
        }
        return (
            payload.version,
            data,
            fingerprint(kind: payload.eventKind, version: payload.version, data: data)
        )
    }

    static func decode(
        kindRaw: String,
        version: String,
        data: Data,
        fingerprint expected: String
    ) throws -> PlanningTrustPayload {
        guard let kind = PlanningTrustEventKind(rawValue: kindRaw) else {
            throw PlanningTrustLedgerError.unsupportedEventKind
        }
        guard fingerprint(kind: kind, version: version, data: data) == expected else {
            throw PlanningTrustLedgerError.payloadFingerprintMismatch
        }
        do {
            switch (kind, version) {
            case (.confirmedIntentBatchApplied, PlanningTrustIntentBatchPayload.version):
                return .intentBatch(try canonicalDecode(PlanningTrustIntentBatchPayload.self, data))
            case (.scheduleProposalApplied, PlanningTrustScheduleProposalPayload.version):
                let payload = try canonicalDecode(PlanningTrustScheduleProposalPayload.self, data)
                guard payload.cancelled == nil else {
                    throw PlanningTrustLedgerError.malformedPayload
                }
                return .scheduleProposal(payload)
            case (.scheduleProposalApplied, PlanningTrustScheduleProposalPayload.v2Version):
                let payload = try canonicalDecode(PlanningTrustScheduleProposalPayload.self, data)
                guard payload.hasValidCancellationSemantics else {
                    throw PlanningTrustLedgerError.malformedPayload
                }
                return .scheduleProposal(payload)
            case (.manualScheduleMutationApplied, PlanningTrustManualSchedulePayload.version):
                return .manualSchedule(try canonicalDecode(PlanningTrustManualSchedulePayload.self, data))
            case (.planningSourceMutationApplied, PlanningTrustPlanningSourcePayload.version):
                return .planningSource(try canonicalDecode(PlanningTrustPlanningSourcePayload.self, data))
            case (.executionSessionMutationApplied, PlanningTrustExecutionSessionPayload.version):
                return .executionSession(try canonicalDecode(PlanningTrustExecutionSessionPayload.self, data))
            case (.executionOutcomeMutationApplied, PlanningTrustExecutionOutcomePayload.version):
                return .executionOutcome(try canonicalDecode(PlanningTrustExecutionOutcomePayload.self, data))
            case (.durationCalibrationApplied, PlanningTrustDurationCalibrationPayload.version):
                return .durationCalibration(try canonicalDecode(PlanningTrustDurationCalibrationPayload.self, data))
            case (.restoreCompleted, PlanningTrustRestoreCompletedPayload.version):
                return .restoreCompleted(try canonicalDecode(PlanningTrustRestoreCompletedPayload.self, data))
            default:
                throw PlanningTrustLedgerError.unsupportedPayloadVersion
            }
        } catch let error as PlanningTrustLedgerError {
            throw error
        } catch {
            throw PlanningTrustLedgerError.malformedPayload
        }
    }

    static func encodeRevisionScope(
        _ scope: PlanningRevisionScope
    ) throws -> (version: String, data: Data) {
        (PlanningTrustRevisionScopeRecord.version, try canonicalEncode(
            PlanningTrustRevisionScopeRecord(scope)
        ))
    }

    static func validateRevisionMetadata(
        version: String?,
        data: Data?,
        before: String?,
        after: String?
    ) throws {
        let valuesPresent = [version != nil, data != nil, before != nil, after != nil]
        if valuesPresent.allSatisfy({ !$0 }) { return }
        guard valuesPresent.allSatisfy({ $0 }),
              version == PlanningTrustRevisionScopeRecord.version,
              before != after,
              let data,
              try canonicalDecode(PlanningTrustRevisionScopeRecord.self, data).isValid else {
            throw PlanningTrustLedgerError.invalidRevisionMetadata
        }
    }

    static func fingerprint(
        kind: PlanningTrustEventKind,
        version: String,
        data: Data
    ) -> String {
        var payload = Data(kind.rawValue.utf8)
        payload.append(0x1f)
        payload.append(contentsOf: version.utf8)
        payload.append(0x1f)
        payload.append(data)
        return SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
    }

    static func semanticFingerprint(_ components: [String]) -> String {
        SHA256.hash(data: Data(components.joined(separator: "\u{1f}").utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private static func canonicalEncode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do { return try encoder.encode(value) }
        catch { throw PlanningTrustLedgerError.malformedPayload }
    }

    private static func canonicalDecode<T: Decodable>(
        _ type: T.Type,
        _ data: Data
    ) throws -> T {
        try JSONDecoder().decode(type, from: data)
    }
}

enum PlanningTrustDecodedEvent: Equatable, Sendable {
    case valid(PlanningTrustPayload)
    case corrupt
}

struct PlanningTrustEventSnapshot: Identifiable, Equatable, Sendable {
    let id: UUID
    let ledgerEpochID: UUID
    let localOrdinal: Int64
    let eventKind: PlanningTrustEventKind?
    let consentBoundary: PlanningTrustConsentBoundary?
    let occurredAt: Date
    let correlationKind: PlanningTrustCorrelationKind?
    let correlationID: String?
    let decoded: PlanningTrustDecodedEvent
}

struct PlanningTrustEventPage: Equatable, Sendable {
    let events: [PlanningTrustEventSnapshot]
    let nextBeforeOrdinal: Int64?
}
