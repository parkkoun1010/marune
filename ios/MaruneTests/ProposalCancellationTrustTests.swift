import Foundation
import Testing
@testable import Marune

@Suite("Proposal cancellation Trust payload")
struct ProposalCancellationTrustTests {
    @Test("Cancellation-bearing proposal uses typed PII-minimal v2 payload")
    func cancellationPayloadV2() throws {
        let now = Phase6GTestSupport.now
        let period = MaruneWeekSemantics.interval(
            containing: now,
            calendar: Phase6BTestSupport.calendar()
        )
        let blockID = UUID(uuidString: "00000000-0000-0000-0000-000000004101")!
        let routineID = UUID(uuidString: "00000000-0000-0000-0000-000000004102")!
        let cancelled = PlanningTrustCancelledScheduleItem(
            blockID: blockID,
            source: PlanningTrustSourceIdentity(kind: .routine, id: routineID),
            sourceKindRaw: ScheduledBlockKind.routineOccurrence.rawValue,
            before: PlanningTrustInterval(
                start: now.addingTimeInterval(7_200),
                end: now.addingTimeInterval(9_000)
            ),
            beforePlanStateRaw: ScheduledPlanState.planned.rawValue,
            afterPlanStateRaw: ScheduledPlanState.cancelled.rawValue,
            boundedScope: PlanningTrustBoundedScopeIdentity(
                source: PlanningTrustSourceIdentity(kind: .routine, id: routineID),
                start: period.start,
                end: period.end
            ),
            reason: .routinePeriodTargetOverride
        )
        let payload = PlanningTrustScheduleProposalPayload(
            proposalID: "task4-proposal",
            proposalFingerprint: "task4-fingerprint",
            mode: .initial,
            created: [],
            moved: [],
            cancelled: [cancelled],
            planningReasonCodes: [],
            tradeoffCodes: [],
            adaptiveEvidence: nil
        )
        let encoded = try PlanningTrustCodec.encode(.scheduleProposal(payload))
        let decoded = try PlanningTrustCodec.decode(
            kindRaw: PlanningTrustEventKind.scheduleProposalApplied.rawValue,
            version: encoded.version,
            data: encoded.data,
            fingerprint: encoded.fingerprint
        )

        #expect(encoded.version == PlanningTrustScheduleProposalPayload.v2Version)
        #expect(decoded == .scheduleProposal(payload))
        let raw = String(decoding: encoded.data, as: UTF8.self)
        #expect(!raw.contains("title"))
        #expect(!raw.contains("notes"))
        #expect(!raw.contains("location"))
        #expect(!raw.contains("calendar"))
    }

    @Test("Cancellation-free proposal remains exact v1")
    func cancellationFreeV1() throws {
        let payload = PlanningTrustScheduleProposalPayload(
            proposalID: "legacy-proposal",
            proposalFingerprint: "legacy-fingerprint",
            mode: .initial,
            created: [],
            moved: [],
            planningReasonCodes: [],
            tradeoffCodes: [],
            adaptiveEvidence: nil
        )
        let encoded = try PlanningTrustCodec.encode(.scheduleProposal(payload))

        #expect(encoded.version == PlanningTrustScheduleProposalPayload.version)
        #expect(String(decoding: encoded.data, as: UTF8.self)
            == "{\"created\":[],\"mode\":\"initial\",\"moved\":[],\"planningReasonCodes\":[],\"proposalFingerprint\":\"legacy-fingerprint\",\"proposalID\":\"legacy-proposal\",\"tradeoffCodes\":[]}")
        #expect(try PlanningTrustCodec.decode(
            kindRaw: PlanningTrustEventKind.scheduleProposalApplied.rawValue,
            version: encoded.version,
            data: encoded.data,
            fingerprint: encoded.fingerprint
        ) == .scheduleProposal(payload))
    }

    @Test("Cancellation payload tampering fails closed")
    func tamperingFailsClosed() throws {
        let routineID = UUID()
        let payload = PlanningTrustScheduleProposalPayload(
            proposalID: "tamper",
            proposalFingerprint: "tamper-fingerprint",
            mode: .initial,
            created: [],
            moved: [],
            cancelled: [PlanningTrustCancelledScheduleItem(
                blockID: UUID(),
                source: PlanningTrustSourceIdentity(kind: .routine, id: routineID),
                sourceKindRaw: ScheduledBlockKind.routineOccurrence.rawValue,
                before: PlanningTrustInterval(
                    start: Phase6GTestSupport.now,
                    end: Phase6GTestSupport.now.addingTimeInterval(1_800)
                ),
                beforePlanStateRaw: ScheduledPlanState.planned.rawValue,
                afterPlanStateRaw: ScheduledPlanState.cancelled.rawValue,
                boundedScope: PlanningTrustBoundedScopeIdentity(
                    source: PlanningTrustSourceIdentity(kind: .routine, id: routineID),
                    start: Phase6GTestSupport.now,
                    end: Phase6GTestSupport.now.addingTimeInterval(86_400)
                ),
                reason: .routinePeriodTargetOverride
            )],
            planningReasonCodes: [],
            tradeoffCodes: [],
            adaptiveEvidence: nil
        )
        let encoded = try PlanningTrustCodec.encode(.scheduleProposal(payload))
        var bytes = encoded.data
        bytes[bytes.startIndex] ^= 0x01

        #expect(throws: PlanningTrustLedgerError.payloadFingerprintMismatch) {
            _ = try PlanningTrustCodec.decode(
                kindRaw: PlanningTrustEventKind.scheduleProposalApplied.rawValue,
                version: encoded.version,
                data: bytes,
                fingerprint: encoded.fingerprint
            )
        }
    }

    @Test("Semantically inconsistent v2 payloads fail encode, decode, and integrity")
    func semanticInconsistencyFailsClosed() throws {
        let now = Phase6GTestSupport.now
        let routineID = UUID(uuidString: "00000000-0000-0000-0000-000000004191")!
        let blockID = UUID(uuidString: "00000000-0000-0000-0000-000000004192")!
        let source = PlanningTrustSourceIdentity(kind: .routine, id: routineID)
        let validScope = PlanningTrustBoundedScopeIdentity(
            source: source,
            start: now,
            end: now.addingTimeInterval(86_400)
        )
        let outsideScope = PlanningTrustCancelledScheduleItem(
            blockID: blockID,
            source: source,
            sourceKindRaw: ScheduledBlockKind.routineOccurrence.rawValue,
            before: PlanningTrustInterval(
                start: validScope.end,
                end: validScope.end.addingTimeInterval(1_800)
            ),
            beforePlanStateRaw: ScheduledPlanState.planned.rawValue,
            afterPlanStateRaw: ScheduledPlanState.cancelled.rawValue,
            boundedScope: validScope,
            reason: .routinePeriodTargetOverride
        )
        let overlappingItem = PlanningTrustCancelledScheduleItem(
            blockID: blockID,
            source: source,
            sourceKindRaw: ScheduledBlockKind.routineOccurrence.rawValue,
            before: PlanningTrustInterval(
                start: now.addingTimeInterval(3_600),
                end: now.addingTimeInterval(5_400)
            ),
            beforePlanStateRaw: ScheduledPlanState.planned.rawValue,
            afterPlanStateRaw: ScheduledPlanState.cancelled.rawValue,
            boundedScope: validScope,
            reason: .routinePeriodTargetOverride
        )
        let invalidPayloads = [
            PlanningTrustScheduleProposalPayload(
                proposalID: "outside-scope",
                proposalFingerprint: "outside-scope-fingerprint",
                mode: .initial,
                created: [],
                moved: [],
                cancelled: [outsideScope],
                planningReasonCodes: [],
                tradeoffCodes: [],
                adaptiveEvidence: nil
            ),
            PlanningTrustScheduleProposalPayload(
                proposalID: "overlap",
                proposalFingerprint: "overlap-fingerprint",
                mode: .initial,
                created: [PlanningTrustCreatedScheduleItem(
                    blockID: blockID,
                    source: source,
                    blockKindRaw: ScheduledBlockKind.routineOccurrence.rawValue,
                    interval: overlappingItem.before,
                    plannedMinutes: 30
                )],
                moved: [],
                cancelled: [overlappingItem],
                planningReasonCodes: [],
                tradeoffCodes: [],
                adaptiveEvidence: nil
            ),
        ]

        for payload in invalidPayloads {
            #expect(throws: PlanningTrustLedgerError.malformedPayload) {
                _ = try PlanningTrustCodec.encode(.scheduleProposal(payload))
            }

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(payload)
            let fingerprint = PlanningTrustCodec.fingerprint(
                kind: .scheduleProposalApplied,
                version: PlanningTrustScheduleProposalPayload.v2Version,
                data: data
            )
            #expect(throws: PlanningTrustLedgerError.malformedPayload) {
                _ = try PlanningTrustCodec.decode(
                    kindRaw: PlanningTrustEventKind.scheduleProposalApplied.rawValue,
                    version: PlanningTrustScheduleProposalPayload.v2Version,
                    data: data,
                    fingerprint: fingerprint
                )
            }

            let eventID = UUID()
            let snapshot = OperationalRealitySnapshot(
                capturedAt: now,
                recordsByModel: [.planningTrustEvent: [OperationalBackupRecord(
                    modelKind: .planningTrustEvent,
                    id: eventID,
                    payload: [
                        "ledgerEpochID": .uuid(UUID()),
                        "localOrdinal": .int64(1),
                        "eventKindRaw": .string(
                            PlanningTrustEventKind.scheduleProposalApplied.rawValue
                        ),
                        "consentBoundaryRaw": .string(
                            PlanningTrustConsentBoundary.scheduleApproval.rawValue
                        ),
                        "occurredAt": .date(now),
                        "revisionScopeVersion": .null,
                        "revisionScopeData": .null,
                        "beforePlanningRevision": .null,
                        "afterPlanningRevision": .null,
                        "correlationKindRaw": .string(
                            PlanningTrustCorrelationKind.proposal.rawValue
                        ),
                        "correlationIDRaw": .string(payload.proposalID),
                        "payloadVersion": .string(
                            PlanningTrustScheduleProposalPayload.v2Version
                        ),
                        "payloadData": .data(data),
                        "payloadFingerprint": .string(fingerprint),
                        "createdAt": .date(now),
                    ]
                )]]
            )
            let integrity = try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot)
            #expect(integrity.issues.contains { $0.code == "invalid-trust-payload" })
        }
    }
}
