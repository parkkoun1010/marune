import Foundation
import SwiftData
import Testing
@testable import Marune

struct Phase6APlanningOutcomeAndIsolationTests {
    @Test("Allocation tiers preserve the frozen lexicographic order")
    func tierOrdering() {
        #expect(AllocationTier.required > .intendedMinimum)
        #expect(AllocationTier.intendedMinimum > .focusDesired)
        #expect(AllocationTier.focusDesired > .maintainDesired)
        #expect(AllocationTier.maintainDesired > .optional)
    }

    @Test("Ranked proposals may remain ambiguous without a fabricated primary")
    func ambiguousProposalSet() throws {
        let first = try proposal("first")
        let second = try proposal("second")
        let set = try RankedProposalSet(
            primary: nil,
            alternatives: [first, second],
            ambiguity: .equivalentOutcomes([first.id, second.id])
        )
        let outcome = PlanningOutcome.proposals(set)

        #expect(set.primary == nil)
        #expect(set.alternatives.map(\.id) == [first.id, second.id])
        #expect(set.ambiguity != nil)
        #expect(outcome == .proposals(set))
    }

    @Test("A proposal set cannot fabricate an empty winner")
    func invalidEmptyProposalSet() {
        #expect(throws: PlanningError.invalidProposalSet) {
            try RankedProposalSet(primary: nil, alternatives: [], ambiguity: nil)
        }
    }

    @Test("Normal planning conflicts are values rather than PlanningError")
    func normalConflictBoundary() throws {
        let failure: Any = PlacementFailure.insufficientTime(
            required: try duration(180),
            available: try duration(60)
        )
        let validation: Any = ValidationFailure.protectedTimeRequired
        let programFailure: Any = PlanningError.invalidRequest

        #expect(!(failure is any Error))
        #expect(!(validation is any Error))
        #expect(programFailure is any Error)
    }

    @Test("All Phase 6A contracts are immutable Sendable values")
    func sendableContracts() {
        requireSendable(PlanningDuration.self)
        requireSendable(AllocationTargetIntent.self)
        requireSendable(ResolvedCommitment.self)
        requireSendable(WorkGraph.self)
        requireSendable(WorkItemSource.self)
        requireSendable(ResourceModel.self)
        requireSendable(DemandEstimate.self)
        requireSendable(PlanningModelingResult.self)
        requireSendable(PlanningTimeState.self)
        requireSendable(PlanningProposal.self)
        requireSendable(PlanningOutcome.self)
    }

    @Test("Planning Domain adds no SwiftData model or migration stage")
    func persistenceIsolation() {
        #expect(MaruneSchemaV1.versionIdentifier == Schema.Version(1, 0, 0))
        #expect(MaruneSchemaV1.models.count == 5)
        #expect(MaruneSchemaV2.versionIdentifier == Schema.Version(2, 0, 0))
        #expect(MaruneSchemaV2.models.count == 11)
        #expect(MaruneSchemaV3.models.count == 12)
        #expect(MaruneMigrationPlan.schemas.count == 5)
        #expect(MaruneMigrationPlan.stages.count == 4)

        let modelNames = Set(MaruneSchemaV3.models.map { String(describing: $0) })
        #expect(!modelNames.contains("PlanningDuration"))
        #expect(!modelNames.contains("ResolvedCommitment"))
        #expect(!modelNames.contains("PlanningWorkItem"))
        #expect(!modelNames.contains("ResourceModel"))
        #expect(!modelNames.contains("DemandEstimate"))
        #expect(!modelNames.contains("PlanningModelingResult"))
        #expect(!modelNames.contains("PlanningTimeState"))
        #expect(!modelNames.contains("PlanningProposal"))
    }

    @Test("Typed planning reasons remain explanation source-of-truth")
    func typedReasons() {
        let reasons: Set<PlanningReason> = [
            .protectsRequiredCommitment,
            .restoresMinimum,
            .reducesTemporalPressure,
            .protectsRecovery,
            .preservesProtectedTime,
            .usesScarceExecutionWindow,
            .reducesScheduleDisruption,
            .compensatesForLowEstimateConfidence,
        ]
        #expect(reasons.count == 8)
    }

    private func proposal(_ value: String) throws -> PlanningProposal {
        PlanningProposal(
            id: PlanningProposalID(rawValue: value),
            revision: PlanningRevision(fingerprint: "revision"),
            allocationPlan: AllocationPlan(grants: [], deficits: [], tradeoffs: []),
            scheduleCandidates: [],
            reasons: [],
            validation: .valid
        )
    }

    private func duration(_ minutes: Int) throws -> PlanningDuration {
        try PlanningDuration(minutes: minutes)
    }
}
