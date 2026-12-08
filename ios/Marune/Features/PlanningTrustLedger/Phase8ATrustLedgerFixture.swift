#if DEBUG
import Foundation
import SwiftData
import SwiftUI

enum Phase8ATrustLedgerFixture {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    @MainActor
    static func makeView() -> some View {
        let persistence = try! PersistenceController.preview()
        if !ProcessInfo.processInfo.arguments.contains("-phase8aTrustLedgerEmpty") {
            try! seed(into: persistence.container.mainContext)
        }
        return NavigationStack {
            PlanningTrustLedgerView(store: persistence.planningOwner)
        }
        .modelContainer(persistence.container)
    }

    @MainActor
    private static func seed(into context: ModelContext) throws {
        let epoch = uuid(9_999)
        for ordinal in 1 ... 62 {
            let payload = payload(for: ordinal)
            let encoded = try PlanningTrustCodec.encode(payload)
            let isCorrupt = ordinal == 55
            context.insert(PlanningTrustEvent(
                id: uuid(10_000 + ordinal),
                ledgerEpochID: epoch,
                localOrdinal: Int64(ordinal),
                eventKindRaw: isCorrupt ? "phase8a-unknown-future-event" : payload.eventKind.rawValue,
                consentBoundaryRaw: consent(for: payload).rawValue,
                occurredAt: now.addingTimeInterval(TimeInterval(ordinal * 60)),
                revisionScopeVersion: nil,
                revisionScopeData: nil,
                beforePlanningRevision: nil,
                afterPlanningRevision: nil,
                correlationKindRaw: nil,
                correlationIDRaw: nil,
                payloadVersion: isCorrupt ? "phase8a.future.v9" : encoded.version,
                payloadData: encoded.data,
                payloadFingerprint: encoded.fingerprint,
                createdAt: now.addingTimeInterval(TimeInterval(ordinal * 60))
            ))
        }
        try context.save()
    }

    private static func payload(for ordinal: Int) -> PlanningTrustPayload {
        switch ordinal {
        case 62:
            .intentBatch(PlanningTrustIntentBatchPayload(
                originRaw: "structuredEditor",
                batchFingerprint: "fixture-intent",
                mutations: [PlanningTrustIntentMutation(
                    operation: .create,
                    source: source(.project, 1),
                    scopeRaw: "weekly",
                    effectiveStart: now,
                    effectiveEnd: now.addingTimeInterval(7 * 86_400),
                    beforePolicy: nil,
                    afterPolicy: nil
                )]
            ))
        case 61:
            .scheduleProposal(proposal(mode: .initial, adaptiveEvidence: nil))
        case 60:
            .scheduleProposal(proposal(
                mode: .adaptive,
                adaptiveEvidence: PlanningTrustReplanEvidence(
                    level: .replanRequired,
                    reasons: [.requiredWorkInfeasible(
                        commitmentID: CommitmentID(rawValue: "fixture-required"),
                        blockID: uuid(2)
                    )]
                )
            ))
        case 59:
            .manualSchedule(PlanningTrustManualSchedulePayload(mutations: [
                PlanningTrustManualScheduleMutation(
                    operation: .move,
                    blockID: uuid(3),
                    successorBlockID: nil,
                    source: source(.scheduledBlock, 3),
                    blockKindRaw: ScheduledBlockKind.flexibleWork.rawValue,
                    beforeInterval: PlanningTrustInterval(start: now, end: now.addingTimeInterval(1_800)),
                    afterInterval: PlanningTrustInterval(start: now.addingTimeInterval(3_600), end: now.addingTimeInterval(5_400)),
                    beforeLocked: false,
                    afterLocked: false,
                    semanticFieldCodes: ["interval"]
                ),
            ]))
        case 58:
            .executionOutcome(PlanningTrustExecutionOutcomePayload(
                operation: .correct,
                recordID: uuid(4),
                blockID: uuid(3),
                source: source(.scheduledBlock, 3),
                originRaw: "explicitConfirmation",
                beforeEvidenceRaw: nil,
                beforeStateRaw: nil,
                afterStateRaw: ExecutionState.completed.rawValue,
                beforeStart: nil,
                beforeEnd: nil,
                beforeDurationSeconds: nil,
                afterEvidenceRaw: "manual",
                afterStart: now,
                afterEnd: now.addingTimeInterval(1_800),
                afterDurationSeconds: 1_800,
                confirmationFingerprint: "fixture-confirmation",
                observationFingerprint: "fixture-observation"
            ))
        case 57:
            .durationCalibration(PlanningTrustDurationCalibrationPayload(
                source: source(.projectStep, 5),
                oldMinutes: 60,
                newMinutes: 90,
                suggestionID: "fixture-calibration",
                reviewRevision: "fixture-review",
                evidenceFingerprint: "fixture-evidence",
                sourceValueFingerprint: "fixture-source",
                evidenceCount: 4,
                medianMinutes: 90,
                confidenceRaw: "high"
            ))
        case 56:
            .planningSource(PlanningTrustPlanningSourcePayload(mutations: [
                PlanningTrustPlanningSourceMutation(
                    operation: .update,
                    source: source(.routine, 6),
                    deltas: [PlanningTrustFieldDelta(
                        field: .routineTargetOccurrences,
                        before: .integer(2),
                        after: .integer(3)
                    )]
                ),
            ]))
        case 1:
            .executionSession(PlanningTrustExecutionSessionPayload(
                operation: .start,
                sessionID: uuid(30_001),
                recordID: uuid(30_002),
                blockID: uuid(30_003),
                source: source(.scheduledBlock, 30_003),
                beforeStart: nil,
                beforeEnd: nil,
                afterStart: now,
                afterEnd: nil,
                observedDurationSeconds: 0
            ))
        default:
            .manualSchedule(PlanningTrustManualSchedulePayload(mutations: [
                PlanningTrustManualScheduleMutation(
                    operation: .create,
                    blockID: uuid(20_000 + ordinal),
                    successorBlockID: nil,
                    source: source(.scheduledBlock, 20_000 + ordinal),
                    blockKindRaw: ScheduledBlockKind.flexibleWork.rawValue,
                    beforeInterval: nil,
                    afterInterval: PlanningTrustInterval(
                        start: now.addingTimeInterval(TimeInterval(ordinal * 120)),
                        end: now.addingTimeInterval(TimeInterval(ordinal * 120 + 1_800))
                    ),
                    beforeLocked: nil,
                    afterLocked: false,
                    semanticFieldCodes: ["create"]
                ),
            ]))
        }
    }

    private static func proposal(
        mode: PlanningTrustProposalMode,
        adaptiveEvidence: PlanningTrustReplanEvidence?
    ) -> PlanningTrustScheduleProposalPayload {
        PlanningTrustScheduleProposalPayload(
            proposalID: mode == .adaptive ? "adaptive-fixture" : "initial-fixture",
            proposalFingerprint: mode == .adaptive ? "adaptive-fingerprint" : "initial-fingerprint",
            mode: mode,
            created: [PlanningTrustCreatedScheduleItem(
                blockID: uuid(mode == .adaptive ? 8 : 7),
                source: source(.projectStep, mode == .adaptive ? 8 : 7),
                blockKindRaw: ScheduledBlockKind.projectStepWork.rawValue,
                interval: PlanningTrustInterval(start: now, end: now.addingTimeInterval(3_600)),
                plannedMinutes: 60
            )],
            moved: [],
            planningReasonCodes: [PlanningReason.protectsRequiredCommitment.rawValue],
            tradeoffCodes: [AllocationTradeoffKind.scheduleDisruption.rawValue],
            adaptiveEvidence: adaptiveEvidence
        )
    }

    private static func consent(for payload: PlanningTrustPayload) -> PlanningTrustConsentBoundary {
        switch payload {
        case .intentBatch: .intentConfirmation
        case .scheduleProposal: .scheduleApproval
        case .manualSchedule: .manualScheduleEdit
        case .planningSource: .manualPlanningSourceEdit
        case .executionSession, .executionOutcome: .executionAction
        case .durationCalibration: .durationCalibration
        case .restoreCompleted: .restoreConfirmation
        }
    }

    private static func source(_ kind: PlanningTrustSourceKind, _ suffix: Int) -> PlanningTrustSourceIdentity {
        PlanningTrustSourceIdentity(kind: kind, id: uuid(suffix))
    }

    private static func uuid(_ suffix: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", suffix))!
    }
}
#endif
