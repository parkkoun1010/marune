import Testing
@testable import Marune

@MainActor
@Suite("Phase 6G exact approval, integrity, and fresh revalidation")
struct Phase6GApprovalIntegrityTests {
    @Test("G5 exact approval reaches the atomic writer once")
    func exactApproval() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        let writer = Phase6GWriterSpy()
        let result = try await PlanningApplyService(
            contextBuilder: fixture.contextBuilder(),
            writer: writer
        ).apply(
            proposal: proposal,
            approval: Phase6GTestSupport.approval(for: proposal)
        )

        guard case .applied(let success) = result else {
            Issue.record("Expected applied result")
            return
        }
        #expect(success.proposalID == proposal.id)
        #expect(await writer.calls == 1)
        #expect(await writer.receivedPlans.first?.creates.count == 1)
    }

    @Test("G6 mismatched approval rejects before writer")
    func approvalMismatch() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        let writer = Phase6GWriterSpy()
        let approval = PlanningApproval(
            proposalID: PlanningProposalID(rawValue: "wrong-proposal"),
            proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
            revision: proposal.revision,
            approvedAt: Phase6GTestSupport.now
        )

        await #expect(throws: PlanningApplyError.approvalMismatch) {
            try await PlanningApplyService(
                contextBuilder: fixture.contextBuilder(), writer: writer
            ).apply(proposal: proposal, approval: approval)
        }
        #expect(await writer.calls == 0)
    }

    @Test("Approval for proposal A cannot apply proposal B")
    func wrongProposalApproval() async throws {
        let fixture = try Phase6GStoreFixture()
        let first = try await fixture.proposal()
        let second = replacing(
            first,
            id: PlanningProposalID(rawValue: "different-proposal")
        )
        let writer = Phase6GWriterSpy()

        await #expect(throws: PlanningApplyError.approvalMismatch) {
            try await PlanningApplyService(
                contextBuilder: fixture.contextBuilder(), writer: writer
            ).apply(
                proposal: second,
                approval: Phase6GTestSupport.approval(for: first)
            )
        }
        #expect(await writer.calls == 0)
    }

    @Test("G8 changing approved schedule content invalidates the old approval")
    func proposalTampering() async throws {
        let fixture = try Phase6GStoreFixture()
        let original = try await fixture.proposal()
        let candidate = try #require(original.scheduleCandidates.first)
        let shifted = ScheduleCandidate(
            commitmentID: candidate.commitmentID,
            workItemID: candidate.workItemID,
            allocationGrantKey: candidate.allocationGrantKey,
            allocatedAmount: candidate.allocatedAmount,
            interval: try PlanningTimeInterval(
                start: candidate.interval.start.addingTimeInterval(60),
                end: candidate.interval.end.addingTimeInterval(60)
            ),
            tier: candidate.tier,
            reasons: candidate.reasons
        )
        let tampered = replacing(original, candidates: [shifted])
        let writer = Phase6GWriterSpy()

        await #expect(throws: PlanningApplyError.proposalIntegrityMismatch) {
            try await PlanningApplyService(
                contextBuilder: fixture.contextBuilder(), writer: writer
            ).apply(
                proposal: tampered,
                approval: Phase6GTestSupport.approval(for: original)
            )
        }
        #expect(await writer.calls == 0)
    }

    @Test("G7 changed Reality is stale and never reaches writer")
    func staleReality() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        _ = try await fixture.owner.updateProjectStep(
            id: fixture.stepID,
            title: "Fixture Step",
            notes: nil,
            estimatedMinutes: 75,
            isCritical: false,
            at: fixture.now.addingTimeInterval(30)
        )
        let writer = Phase6GWriterSpy()

        do {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.contextBuilder(), writer: writer
            ).apply(
                proposal: proposal,
                approval: Phase6GTestSupport.approval(for: proposal)
            )
            Issue.record("Expected stale proposal")
        } catch let error as PlanningApplyError {
            guard case .staleProposal = error else {
                Issue.record("Expected stale proposal, got \(error)")
                return
            }
        }
        #expect(await writer.calls == 0)
    }

    @Test("Fresh validator rejects a structurally approved invalid placement")
    func freshRevalidationRejects() async throws {
        let fixture = try Phase6GStoreFixture()
        let original = try await fixture.proposal()
        let candidate = try #require(original.scheduleCandidates.first)
        let outside = ScheduleCandidate(
            commitmentID: candidate.commitmentID,
            workItemID: candidate.workItemID,
            allocationGrantKey: candidate.allocationGrantKey,
            allocatedAmount: candidate.allocatedAmount,
            interval: try PlanningTimeInterval(
                start: fixture.now.addingTimeInterval(20 * 3_600),
                end: fixture.now.addingTimeInterval(21 * 3_600)
            ),
            tier: candidate.tier,
            reasons: candidate.reasons
        )
        let draft = PlacementDraft(
            allocationPlanKey: original.allocationPlanKey,
            allocationPlan: original.allocationPlan,
            scheduleCandidates: [outside],
            existingBlockChanges: original.existingBlockChanges,
            quality: original.quality,
            searchEvidence: original.searchEvidence
        )
        let malformed = replacing(
            original,
            id: PlacementIdentity.proposalID(
                revision: original.revision,
                placement: draft
            ),
            candidates: [outside]
        )
        let writer = Phase6GWriterSpy()

        do {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.contextBuilder(), writer: writer
            ).apply(
                proposal: malformed,
                approval: Phase6GTestSupport.approval(for: malformed)
            )
            Issue.record("Expected fresh validation rejection")
        } catch let error as PlanningApplyError {
            guard case .proposalRejected = error else {
                Issue.record("Expected proposal rejection, got \(error)")
                return
            }
        }
        #expect(await writer.calls == 0)
    }

    @Test("Reality revision and proposal content fingerprint remain distinct")
    func distinctFingerprintContracts() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        let fingerprint = PlanningProposalContentIdentity.make(proposal)
        #expect(fingerprint.rawValue != proposal.revision.rawValue)
        #expect(fingerprint == PlanningProposalContentIdentity.make(proposal))
        #expect(proposal.revisionScope?.canonicalizationVersion
            == PlanningRevisionGenerator.version)
    }

    @Test("No-op proposal returns explicit no-change with zero persistence call")
    func noOpProposal() async throws {
        let snapshot = Phase6DTestSupport.snapshot()
        let context = try Phase6FTestSupport.context(
            commitments: [],
            items: [],
            estimates: [],
            windows: []
        )
        let scope = try PlanningRevisionScope(
            referenceNow: snapshot.capturedAt,
            horizon: snapshot.horizon,
            evidenceStart: snapshot.capturedAt.addingTimeInterval(-86_400),
            entityLimit: PlanningSnapshotReadRequest.defaultEntityLimit,
            confirmedIntents: []
        )
        let plan = AllocationPlan(grants: [], deficits: [], tradeoffs: [])
        let draft = PlacementDraft(
            allocationPlanKey: PlacementIdentity.allocationPlanKey(plan),
            allocationPlan: plan,
            scheduleCandidates: [],
            existingBlockChanges: [],
            quality: .neutral,
            searchEvidence: .none
        )
        let simulated = try ProposalSimulator().simulate(
            candidate: draft,
            in: context
        )
        let validation = ProposalValidator().validate(
            candidate: simulated,
            in: context
        )
        let raw = try #require(PlanningProposalBuilder().build(
            from: simulated,
            validation: validation
        ))
        let proposal = Phase6GTestSupport.bind(raw, scope: scope)
        let writer = Phase6GWriterSpy()
        let result = try await PlanningApplyService(
            contextBuilder: Phase6GPreparedContextBuilder(result:
                PlanningContextBuildResult(
                    scope: scope,
                    snapshot: snapshot,
                    context: context
                )
            ),
            writer: writer
        ).apply(
            proposal: proposal,
            approval: Phase6GTestSupport.approval(for: proposal)
        )

        #expect(result == .noChanges(
            proposalID: proposal.id,
            revision: proposal.revision
        ))
        #expect(await writer.calls == 0)
    }

#if !MARUNE_CONTROLLED_VALIDATION_TESTS
    @Test("Production sources contain no auto-approval factory")
    func noAutoApprovalFactory() throws {
        let source = try String(contentsOfFile:
            #filePath.replacingOccurrences(
                of: "MaruneTests/Phase6GApprovalIntegrityTests.swift",
                with: "Marune/AppCore/Planning/Approval/Phase6PlanningApprovalDTOs.swift"
            ),
            encoding: .utf8
        )
        #expect(!source.contains("static func approve"))
        #expect(!source.contains("PlanningApproval("))
    }
#endif

    private func replacing(
        _ proposal: PlanningProposal,
        id: PlanningProposalID? = nil,
        candidates: [ScheduleCandidate]? = nil
    ) -> PlanningProposal {
        PlanningProposal(
            id: id ?? proposal.id,
            revision: proposal.revision,
            allocationPlanKey: proposal.allocationPlanKey,
            allocationPlan: proposal.allocationPlan,
            scheduleCandidates: candidates ?? proposal.scheduleCandidates,
            existingBlockChanges: proposal.existingBlockChanges,
            projectedState: proposal.projectedState,
            tradeoffs: proposal.tradeoffs,
            quality: proposal.quality,
            searchEvidence: proposal.searchEvidence,
            reasons: proposal.reasons,
            validation: proposal.validation,
            revisionScope: proposal.revisionScope
        )
    }
}
