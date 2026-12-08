import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Phase 6G TOCTOU-safe atomic planning apply")
struct Phase6GAtomicApplyTests {
    @Test("MAR-ALLOC-020 exact approved current proposal commits once")
    func exactApprovedCurrentProposal() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        let result = try await service(fixture).apply(
            proposal: proposal,
            approval: Phase6GTestSupport.approval(for: proposal)
        )

        guard case .applied(let success) = result else {
            Issue.record("Expected atomic apply")
            return
        }
        let candidate = try #require(proposal.scheduleCandidates.first)
        let context = fixture.freshContext()
        let block = try #require(try context.fetch(FetchDescriptor<ScheduledBlock>())
            .first { $0.id == success.createdBlockIDs.first })
        let detail = try #require(try context.fetch(FetchDescriptor<ProjectWorkBlock>())
            .first)
        #expect(block.plannedStart == candidate.interval.start)
        #expect(block.plannedEnd == candidate.interval.end)
        #expect(block.approvalSource == .planningProposal)
        #expect(block.planState == .planned)
        #expect(detail.projectIDSnapshot == fixture.projectID)
        #expect(detail.projectStepIDSnapshot == fixture.stepID)
        #expect(detail.estimatedMinutesSnapshot == candidate.interval.durationMinutes)
        #expect(success.previousRevision == proposal.revision)
        #expect(success.newRevision != success.previousRevision)
    }

    @Test("MAR-ALLOC-020 approval mismatch leaves persistent writes at zero")
    func mismatchIsWriteZero() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        let approval = PlanningApproval(
            proposalID: proposal.id,
            proposalFingerprint: ProposalFingerprint(rawValue: "tampered"),
            revision: proposal.revision,
            approvedAt: fixture.now.addingTimeInterval(60)
        )
        await #expect(throws: PlanningApplyError.proposalIntegrityMismatch) {
            try await service(fixture).apply(
                proposal: proposal,
                approval: approval
            )
        }
        #expect(try fixture.freshContext().fetchCount(
            FetchDescriptor<ProjectWorkBlock>()
        ) == 0)
    }

    @Test("G9 injected atomic failure rolls back staged move and create")
    func rollbackAfterStagedMutations() async throws {
        let fixture = try Phase6GStoreFixture(
            existing: .systemMovable,
            beforeSave: { throw Phase6GInjectedFailure() }
        )
        let proposal = try await fixture.proposal(move: fixture.moveChange())
        do {
            _ = try await service(fixture).apply(
                proposal: proposal,
                approval: Phase6GTestSupport.approval(for: proposal)
            )
            Issue.record("Expected injected rollback")
        } catch let error as PlanningApplyError {
            #expect(error == .atomicWriteFailed)
        }

        let context = fixture.freshContext()
        let block = try #require(try context.fetch(FetchDescriptor<ScheduledBlock>())
            .first { $0.id == fixture.existingBlockID })
        #expect(block.plannedStart == fixture.now.addingTimeInterval(2 * 3_600))
        #expect(block.plannedEnd == fixture.now.addingTimeInterval(3 * 3_600))
        #expect(try context.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
    }

    @Test("G10 writer-internal revision CAS catches a post-preflight race")
    func toctouRace() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        let racingWriter = Phase6GRacingWriter(
            store: fixture.owner,
            now: fixture.now
        )
        do {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.contextBuilder(),
                writer: racingWriter
            ).apply(
                proposal: proposal,
                approval: Phase6GTestSupport.approval(for: proposal)
            )
            Issue.record("Expected inner stale rejection")
        } catch let error as PlanningApplyError {
            guard case .staleProposal = error else {
                Issue.record("Expected stale proposal, got \(error)")
                return
            }
        }

        let context = fixture.freshContext()
        #expect(try context.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
        #expect(try context.fetch(FetchDescriptor<ScheduledBlock>()).contains {
            $0.title == "Concurrent Reality"
        })
    }

    @Test("G11 second apply is stale and cannot duplicate the created block")
    func doubleApply() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        let approval = Phase6GTestSupport.approval(for: proposal)
        _ = try await service(fixture).apply(
            proposal: proposal,
            approval: approval
        )
        do {
            _ = try await service(fixture).apply(
                proposal: proposal,
                approval: approval
            )
            Issue.record("Expected second apply to be stale")
        } catch let error as PlanningApplyError {
            guard case .staleProposal = error else {
                Issue.record("Expected stale proposal, got \(error)")
                return
            }
        }
        let context = fixture.freshContext()
        #expect(try context.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 1)
        #expect(try context.fetch(FetchDescriptor<ScheduledBlock>()).filter {
            $0.approvalSource == .planningProposal
                && $0.kind == .projectStepWork
        }.count == 1)
    }

    @Test("G12 create and stable-ID move are the exact proposal delta")
    func exactMutationSurface() async throws {
        let fixture = try Phase6GStoreFixture(existing: .systemMovable)
        let move = try fixture.moveChange()
        let proposal = try await fixture.proposal(move: move)
        let result = try await service(fixture).apply(
            proposal: proposal,
            approval: Phase6GTestSupport.approval(for: proposal)
        )
        guard case .applied(let success) = result else {
            Issue.record("Expected mixed apply")
            return
        }

        let context = fixture.freshContext()
        let blocks = try context.fetch(FetchDescriptor<ScheduledBlock>())
        let moved = try #require(blocks.first { $0.id == fixture.existingBlockID })
        #expect(moved.plannedStart == move.after.start)
        #expect(moved.plannedEnd == move.after.end)
        #expect(success.movedBlockIDs == [fixture.existingBlockID])
        #expect(success.createdBlockIDs.count == 1)
        #expect(blocks.count == 2)
        #expect(try context.fetchCount(FetchDescriptor<Project>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ProjectStep>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ExecutionRecord>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ExternalEventLink>()) == 0)
    }

    @Test("G13 actor rejects user-adjustable movement even if service is bypassed")
    func userAdjustableDefense() async throws {
        try await assertActorRejectsIllegalMove(.userAdjustable)
    }

    @Test("G13 actor rejects immutable movement even if service is bypassed")
    func immutableDefense() async throws {
        try await assertActorRejectsIllegalMove(.immutable)
    }

    @Test("G14 apply boundary has no EventKit dependency or external mutation path")
    func eventKitIsolation() throws {
        let root = #filePath.replacingOccurrences(
            of: "MaruneTests/Phase6GAtomicApplyTests.swift",
            with: "Marune"
        )
        let service = try String(contentsOfFile:
            root + "/AppCore/Planning/Approval/Phase6PlanningApplyService.swift",
            encoding: .utf8
        )
        let actor = try String(contentsOfFile:
            root + "/AppCore/Schedule/Services/ScheduleStoreActor+Phase6PlanningApply.swift",
            encoding: .utf8
        )
        #expect(!service.contains("EventKit"))
        #expect(!actor.contains("import EventKit"))
        #expect(actor.contains("block.externalEventLink == nil"))
    }

    @Test("G15 successful non-empty apply advances the Phase 6B revision")
    func postApplyRevision() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        let result = try await service(fixture).apply(
            proposal: proposal,
            approval: Phase6GTestSupport.approval(for: proposal)
        )
        guard case .applied(let success) = result else {
            Issue.record("Expected apply")
            return
        }
        let fresh = try await fixture.contextBuilder().build(
            scope: try #require(proposal.revisionScope)
        )
        #expect(fresh.context.revision == success.newRevision)
        #expect(fresh.context.revision != proposal.revision)
    }

    private func service(_ fixture: Phase6GStoreFixture) -> PlanningApplyService {
        PlanningApplyService(
            contextBuilder: fixture.contextBuilder(),
            writer: fixture.owner
        )
    }

    private func assertActorRejectsIllegalMove(
        _ kind: Phase6GStoreFixture.ExistingKind
    ) async throws {
        let fixture = try Phase6GStoreFixture(existing: kind)
        let proposal = try await fixture.proposal(
            move: fixture.moveChange(),
            forceValidBuilder: true
        )
        let built = try await fixture.built()
        let approval = Phase6GTestSupport.approval(for: proposal)
        let plan = try Phase6PlanningMutationPlanBuilder().build(
            proposal: proposal,
            approval: approval,
            context: built.context
        )
        do {
            _ = try await fixture.owner.applyPhase6PlanningMutationPlan(plan)
            Issue.record("Expected actor defense")
        } catch let error as PlanningApplyError {
            guard case .proposalRejected(let failures) = error else {
                Issue.record("Expected proposal rejection, got \(error)")
                return
            }
            #expect(failures.contains(.illegalExistingBlockChange(
                fixture.existingBlockID
            )))
        }
        let context = fixture.freshContext()
        let block = try #require(try context.fetch(FetchDescriptor<ScheduledBlock>())
            .first { $0.id == fixture.existingBlockID })
        #expect(block.plannedStart == fixture.now.addingTimeInterval(2 * 3_600))
        #expect(try context.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
    }
}
