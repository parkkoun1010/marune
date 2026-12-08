import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Proposal cancellation atomic apply")
struct ProposalCancellationApplyTests {
    @Test("Mutation plan carries the exact approved cancellation and success defaults remain compatible")
    func mutationAndSuccessContracts() throws {
        let now = Phase6GTestSupport.now
        let period = MaruneWeekSemantics.interval(
            containing: now,
            calendar: Phase6BTestSupport.calendar()
        )
        let blockID = UUID(uuidString: "00000000-0000-0000-0000-000000004001")!
        let routineID = UUID(uuidString: "00000000-0000-0000-0000-000000004002")!
        let cancellation = ExistingBlockCancellation(
            blockID: blockID,
            routineID: routineID,
            sourceKind: .routineOccurrence,
            before: try PlanningTimeInterval(
                start: now.addingTimeInterval(7_200),
                end: now.addingTimeInterval(9_000)
            ),
            beforePlanState: .planned,
            overrideIdentity: PlanningIntentLogicalKey(
                source: .routine(routineID: routineID),
                scope: .bounded(start: period.start, end: period.end)
            )
        )
        let scope = try PlanningRevisionScope(
            referenceNow: now,
            horizon: Phase6GTestSupport.horizon,
            evidenceStart: now.addingTimeInterval(-86_400),
            entityLimit: PlanningSnapshotReadRequest.defaultEntityLimit,
            confirmedIntents: []
        )
        let plan = Phase6PlanningMutationPlan(
            proposalID: PlanningProposalID(rawValue: "task4-plan"),
            proposalFingerprint: ProposalFingerprint(rawValue: "task4-fingerprint"),
            expectedRevision: PlanningRevision(fingerprint: "task4-revision"),
            revisionScope: scope,
            approvedAt: now,
            approvalContext: .initial,
            planningReasons: [],
            tradeoffCodes: [],
            creates: [],
            moves: [],
            cancellations: [cancellation]
        )

        #expect(plan.cancellations.map(\.approved) == [cancellation])
        let success = PlanningApplySuccess(
            proposalID: plan.proposalID,
            previousRevision: plan.expectedRevision,
            newRevision: PlanningRevision(fingerprint: "task4-new-revision"),
            createdBlockIDs: [],
            movedBlockIDs: [],
            appliedAt: now
        )
        #expect(success.cancelledBlockIDs.isEmpty)
    }

    @Test("Apply service accepts an injected current-time provider")
    func applyClockSeam() {
        let writer = Phase6GWriterSpy()
        _ = PlanningApplyService(
            contextBuilder: ProposalCancellationUnusedContextBuilder(),
            writer: writer,
            currentTimeProvider: { Phase6GTestSupport.now }
        )
    }

    @Test("Cancellation-only explicit approval applies exact caller set and retains history")
    func cancellationOnlyApply() async throws {
        let fixture = try ProposalCancellationApplyFixture(desired: 1)
        let proposal = try await fixture.proposal(cancelIDs: [fixture.cancelBlockID])
        let result = try await fixture.service().apply(
            proposal: proposal,
            approval: fixture.approval(proposal)
        )
        guard case .applied(let success) = result else {
            Issue.record("Expected cancellation-only apply")
            return
        }

        let context = fixture.freshContext()
        let blocks = try context.fetch(FetchDescriptor<ScheduledBlock>())
        let cancelled = try #require(blocks.first { $0.id == fixture.cancelBlockID })
        let untouched = try #require(blocks.first { $0.id == fixture.untouchedBlockID })
        #expect(success.createdBlockIDs.isEmpty)
        #expect(success.movedBlockIDs.isEmpty)
        #expect(success.cancelledBlockIDs == [fixture.cancelBlockID])
        #expect(cancelled.planState == .cancelled)
        #expect(cancelled.cancelledAt == fixture.applyTime)
        #expect(cancelled.plannedStart == fixture.cancelInterval.start)
        #expect(cancelled.plannedEnd == fixture.cancelInterval.end)
        #expect(cancelled.routineOccurrence?.routineIDSnapshot == fixture.routineID)
        #expect(untouched.planState == .planned)
        #expect(try context.fetchCount(FetchDescriptor<RoutineOccurrence>()) == 2)
        #expect(try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ExecutionRecord>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ExecutionSession>()) == 1)

        let trust = try await fixture.owner.fetchPlanningTrustEvents(limit: 20)
        #expect(trust.events.count == 1)
        guard case .valid(.scheduleProposal(let payload)) = trust.events.first?.decoded else {
            Issue.record("Expected one decoded schedule proposal Trust event")
            return
        }
        #expect(payload.payloadVersion == PlanningTrustScheduleProposalPayload.v2Version)
        #expect(payload.cancelled?.map(\.blockID) == [fixture.cancelBlockID])
    }

    @Test("Create, move, and cancellation commit in one exact transaction")
    func mixedAtomicApply() async throws {
        let fixture = try ProposalCancellationApplyFixture(desired: 1)
        let proposal = try await fixture.proposal(
            cancelIDs: [fixture.cancelBlockID],
            includeCreateAndMove: true
        )
        let result = try await fixture.service().apply(
            proposal: proposal,
            approval: fixture.approval(proposal)
        )
        guard case .applied(let success) = result else {
            Issue.record("Expected mixed apply")
            return
        }

        let context = fixture.freshContext()
        let blocks = try context.fetch(FetchDescriptor<ScheduledBlock>())
        let moved = try #require(blocks.first { $0.id == fixture.moveBlockID })
        #expect(success.createdBlockIDs.count == 1)
        #expect(success.movedBlockIDs == [fixture.moveBlockID])
        #expect(success.cancelledBlockIDs == [fixture.cancelBlockID])
        #expect(moved.plannedStart == fixture.moveAfter.start)
        #expect(blocks.first { $0.id == fixture.cancelBlockID }?.planState == .cancelled)
        #expect(blocks.count == fixture.initialBlockCount + 1)
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.count == 1)
    }

    @Test("Elapsed start rejects with zero writes even when revision is unchanged")
    func elapsedStartRejects() async throws {
        let fixture = try ProposalCancellationApplyFixture(desired: 1)
        let proposal = try await fixture.proposal(cancelIDs: [fixture.cancelBlockID])
        let lateService = fixture.service(
            currentNow: fixture.cancelInterval.start.addingTimeInterval(1)
        )

        await #expect(throws: PlanningApplyError.self) {
            _ = try await lateService.apply(
                proposal: proposal,
                approval: fixture.approval(proposal)
            )
        }
        #expect(try fixture.block(fixture.cancelBlockID).planState == .planned)
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.isEmpty)
    }

    @Test("Apply service rejects cancellation exactly at block start")
    func exactStartRejectsInService() async throws {
        let fixture = try ProposalCancellationApplyFixture(desired: 1)
        let proposal = try await fixture.proposal(cancelIDs: [fixture.cancelBlockID])

        await #expect(throws: PlanningApplyError.self) {
            _ = try await fixture.service(
                currentNow: fixture.cancelInterval.start
            ).apply(
                proposal: proposal,
                approval: fixture.approval(proposal)
            )
        }
        #expect(try fixture.block(fixture.cancelBlockID).planState == .planned)
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.isEmpty)
    }

    @Test("Expired bounded override rejects with zero writes even when revision is unchanged")
    func expiredOverrideRejects() async throws {
        let fixture = try ProposalCancellationApplyFixture(desired: 1)
        let proposal = try await fixture.proposal(cancelIDs: [fixture.cancelBlockID])
        let lateService = fixture.service(currentNow: fixture.period.end)

        await #expect(throws: PlanningApplyError.self) {
            _ = try await lateService.apply(
                proposal: proposal,
                approval: fixture.approval(proposal)
            )
        }
        #expect(try fixture.block(fixture.cancelBlockID).planState == .planned)
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.isEmpty)
    }

    @Test("Actor clock independently rejects an elapsed target")
    func actorClockDefense() async throws {
        let fixture = try ProposalCancellationApplyFixture(
            desired: 1,
            actorNow: Phase6GTestSupport.now.addingTimeInterval(7_201)
        )
        let proposal = try await fixture.proposal(cancelIDs: [fixture.cancelBlockID])
        let built = try await fixture.built()
        let plan = try Phase6PlanningMutationPlanBuilder().build(
            proposal: proposal,
            approval: fixture.approval(proposal),
            context: built.context,
            persistenceRevision: built.persistenceRevision
        )

        await #expect(throws: PlanningApplyError.self) {
            _ = try await fixture.owner.applyPhase6PlanningMutationPlan(plan)
        }
        #expect(try fixture.block(fixture.cancelBlockID).planState == .planned)
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.isEmpty)
    }

    @Test("Actor clock independently rejects cancellation exactly at block start")
    func actorExactStartDefense() async throws {
        let fixture = try ProposalCancellationApplyFixture(
            desired: 1,
            actorNow: Phase6GTestSupport.now.addingTimeInterval(7_200)
        )
        let proposal = try await fixture.proposal(cancelIDs: [fixture.cancelBlockID])
        let plan = try await fixture.plan(for: proposal)

        await #expect(throws: PlanningApplyError.self) {
            _ = try await fixture.owner.applyPhase6PlanningMutationPlan(plan)
        }
        #expect(try fixture.block(fixture.cancelBlockID).planState == .planned)
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.isEmpty)
    }

    @Test("Injected failure rolls back create, move, cancellation, and Trust ordinal")
    func injectedFailureRollback() async throws {
        let fixture = try ProposalCancellationApplyFixture(
            desired: 1,
            beforeSave: { throw ProposalCancellationInjectedFailure() }
        )
        let proposal = try await fixture.proposal(
            cancelIDs: [fixture.cancelBlockID],
            includeCreateAndMove: true
        )

        await #expect(throws: PlanningApplyError.atomicWriteFailed) {
            _ = try await fixture.service().apply(
                proposal: proposal,
                approval: fixture.approval(proposal)
            )
        }
        #expect(try fixture.block(fixture.cancelBlockID).planState == .planned)
        #expect(try fixture.block(fixture.moveBlockID).plannedStart
            == fixture.moveBefore.start)
        #expect(try fixture.freshContext().fetchCount(FetchDescriptor<ScheduledBlock>())
            == fixture.initialBlockCount)
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.isEmpty)
    }

    @Test("Repeated approval is stale and cannot duplicate or resurrect history")
    func repeatedApproval() async throws {
        let fixture = try ProposalCancellationApplyFixture(desired: 1)
        let proposal = try await fixture.proposal(cancelIDs: [fixture.cancelBlockID])
        let approval = fixture.approval(proposal)
        _ = try await fixture.service().apply(proposal: proposal, approval: approval)

        await #expect(throws: PlanningApplyError.self) {
            _ = try await fixture.service().apply(proposal: proposal, approval: approval)
        }
        #expect(try fixture.block(fixture.cancelBlockID).planState == .cancelled)
        #expect(try fixture.freshContext().fetchCount(FetchDescriptor<RoutineOccurrence>()) == 2)
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.count == 1)
    }

    @Test("Actor rejects tampered interval, source, and override identity with zero writes")
    func actorRejectsTamperedApprovedBinding() async throws {
        let fixture = try ProposalCancellationApplyFixture(desired: 1)
        let proposal = try await fixture.proposal(cancelIDs: [fixture.cancelBlockID])
        let originalPlan = try await fixture.plan(for: proposal)
        let original = try #require(proposal.existingBlockCancellations.first)
        let tampered = [
            ExistingBlockCancellation(
                blockID: original.blockID,
                routineID: original.routineID,
                sourceKind: original.sourceKind,
                before: try PlanningTimeInterval(
                    start: original.before.start.addingTimeInterval(60),
                    end: original.before.end
                ),
                beforePlanState: original.beforePlanState,
                overrideIdentity: original.overrideIdentity
            ),
            ExistingBlockCancellation(
                blockID: original.blockID,
                routineID: UUID(),
                sourceKind: original.sourceKind,
                before: original.before,
                beforePlanState: original.beforePlanState,
                overrideIdentity: original.overrideIdentity
            ),
            ExistingBlockCancellation(
                blockID: original.blockID,
                routineID: original.routineID,
                sourceKind: original.sourceKind,
                before: original.before,
                beforePlanState: original.beforePlanState,
                overrideIdentity: PlanningIntentLogicalKey(
                    source: .routine(routineID: original.routineID),
                    scope: .persistent
                )
            ),
        ]

        for cancellation in tampered {
            let plan = fixture.replacing(
                cancellations: [cancellation],
                in: originalPlan
            )
            await #expect(throws: PlanningApplyError.self) {
                _ = try await fixture.owner.applyPhase6PlanningMutationPlan(plan)
            }
            #expect(try fixture.block(fixture.cancelBlockID).planState == .planned)
        }
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.isEmpty)
    }

    @Test("Actor fresh-read rejects changed interval, detail, intent, lock, execution, external, and life Reality")
    func actorRejectsChangedReality() async throws {
        typealias Mutation = (ModelContext, ProposalCancellationApplyFixture) throws -> Void
        let mutations: [(String, Mutation)] = [
            ("interval", { context, fixture in
                let block = try #require(try context.fetch(FetchDescriptor<ScheduledBlock>())
                    .first { $0.id == fixture.cancelBlockID })
                block.plannedStart = block.plannedStart.addingTimeInterval(60)
            }),
            ("source-detail", { context, fixture in
                let detail = try #require(try context.fetch(FetchDescriptor<RoutineOccurrence>())
                    .first { $0.scheduledBlock?.id == fixture.cancelBlockID })
                detail.routineIDSnapshot = UUID()
            }),
            ("intent", { context, _ in
                let intent = try #require(try context.fetch(
                    FetchDescriptor<ConfirmedPlanningIntent>()
                ).first)
                intent.desiredValue = 0
            }),
            ("lock", { context, fixture in
                let block = try #require(try context.fetch(FetchDescriptor<ScheduledBlock>())
                    .first { $0.id == fixture.cancelBlockID })
                block.isUserLocked = true
            }),
            ("execution", { context, fixture in
                let block = try #require(try context.fetch(FetchDescriptor<ScheduledBlock>())
                    .first { $0.id == fixture.cancelBlockID })
                context.insert(ExecutionRecord(
                    executionState: .inProgress,
                    source: .exactTimer,
                    scheduledBlockIDSnapshot: block.id,
                    titleSnapshot: "New evidence",
                    originKind: .routineOccurrence,
                    routineIDSnapshot: fixture.routineID,
                    plannedStartSnapshot: block.plannedStart,
                    plannedEndSnapshot: block.plannedEnd,
                    scheduledBlock: block,
                    createdAt: fixture.applyTime
                ))
            }),
            ("external", { context, fixture in
                let block = try #require(try context.fetch(FetchDescriptor<ScheduledBlock>())
                    .first { $0.id == fixture.cancelBlockID })
                context.insert(ExternalEventLink(
                    externalIdentifier: "private-calendar-id",
                    acceptedContentHash: "hash",
                    scheduledBlock: block,
                    createdAt: fixture.applyTime
                ))
            }),
            ("life", { context, fixture in
                let routine = try #require(try context.fetch(FetchDescriptor<Routine>())
                    .first { $0.id == fixture.routineID })
                routine.archivedAt = fixture.applyTime
            }),
            ("owner-life-area", { context, fixture in
                let area = try #require(try context.fetch(FetchDescriptor<LifeArea>())
                    .first { $0.id == fixture.areaID })
                area.archivedAt = fixture.applyTime
            }),
            ("archived-category", { context, fixture in
                let category = try #require(try context.fetch(
                    FetchDescriptor<ActivityCategory>()
                ).first { $0.id == fixture.categoryID })
                category.archivedAt = fixture.applyTime
            }),
            ("reparented-category", { context, fixture in
                let categories = try context.fetch(FetchDescriptor<ActivityCategory>())
                let category = try #require(categories.first { $0.id == fixture.categoryID })
                let otherArea = try #require(try context.fetch(FetchDescriptor<LifeArea>())
                    .first { $0.id == fixture.otherAreaID })
                category.lifeArea = otherArea
            }),
        ]

        for (name, mutation) in mutations {
            let fixture = try ProposalCancellationApplyFixture(desired: 1)
            let proposal = try await fixture.proposal(cancelIDs: [fixture.cancelBlockID])
            let plan = try await fixture.plan(for: proposal)
            let context = fixture.freshContext()
            try mutation(context, fixture)
            try context.save()
            let freshActor = ScheduleStoreActor(
                modelContainer: fixture.persistence.container,
                currentTimeProvider: { fixture.applyTime }
            )
            do {
                _ = try await freshActor.applyPhase6PlanningMutationPlan(plan)
                Issue.record("Expected \(name) Reality mutation to reject")
            } catch {
                // Any fresh CAS or semantic rejection is acceptable; both are write-zero.
            }
            #expect(try fixture.block(fixture.cancelBlockID).planState == .planned)
            #expect(try await freshActor.fetchPlanningTrustEvents(limit: 20).events.isEmpty)
        }
    }

    @Test("Actor rejects old finalized and voided execution history linked to a future cancellation target")
    func actorRejectsAllLinkedExecutionHistory() async throws {
        for (name, isVoided) in [("old-finalized", false), ("voided", true)] {
            let fixture = try ProposalCancellationApplyFixture(desired: 1)
            let proposal = try await fixture.proposal(cancelIDs: [fixture.cancelBlockID])
            let plan = try await fixture.plan(for: proposal)
            let context = fixture.freshContext()
            let block = try #require(try context.fetch(FetchDescriptor<ScheduledBlock>())
                .first { $0.id == fixture.cancelBlockID })
            let oldStart = fixture.now.addingTimeInterval(-30 * 86_400)
            context.insert(ExecutionRecord(
                executionState: .completed,
                source: .manualDuration,
                scheduledBlockIDSnapshot: block.id,
                actualStart: oldStart,
                actualEnd: oldStart.addingTimeInterval(300),
                actualDurationSeconds: 300,
                titleSnapshot: "Old linked evidence",
                originKind: .routineOccurrence,
                routineIDSnapshot: fixture.routineID,
                plannedStartSnapshot: oldStart,
                plannedEndSnapshot: oldStart.addingTimeInterval(1_800),
                finalizedAt: oldStart.addingTimeInterval(300),
                voidedAt: isVoided ? oldStart.addingTimeInterval(600) : nil,
                scheduledBlock: block,
                createdAt: oldStart,
                updatedAt: oldStart.addingTimeInterval(600)
            ))
            try context.save()

            let freshActor = ScheduleStoreActor(
                modelContainer: fixture.persistence.container,
                currentTimeProvider: { fixture.applyTime }
            )
            do {
                _ = try await freshActor.applyPhase6PlanningMutationPlan(plan)
                Issue.record("Expected \(name) execution history to reject")
            } catch {
                // Both revision and fresh relationship guards are write-zero.
            }
            #expect(try fixture.block(fixture.cancelBlockID).planState == .planned)
            #expect(try await freshActor.fetchPlanningTrustEvents(limit: 20).events.isEmpty)
        }
    }

    @Test("Exact-period cancellation coverage is independent of divergent commitment coverage")
    func exactPeriodCoverageIgnoresCommitmentProjection() async throws {
        let fixture = try ProposalCancellationApplyFixture(desired: 1)
        let proposal = try await fixture.proposal(cancelIDs: [fixture.cancelBlockID])
        let cancellation = try #require(proposal.existingBlockCancellations.first)
        let built = try await fixture.built()
        let override = try #require(
            built.context.proposalCancellationReadModel.overrides.first
        )
        #expect(override.realized == .zero)
        #expect(override.futureScheduled == (try PlanningOccurrenceCount(2)))

        let deliberatelyDivergent = PlanningContext(
            revision: built.context.revision,
            now: built.context.now,
            horizon: built.context.horizon,
            commitments: [],
            workGraph: built.context.workGraph,
            resources: built.context.resources,
            demandEstimates: built.context.demandEstimates,
            timeState: built.context.timeState,
            routinePeriodTargetEvidence: built.context.routinePeriodTargetEvidence,
            proposalCancellationReadModel: built.context.proposalCancellationReadModel
        )

        try ProposalCancellationEligibilityValidator().validateSelection(
            [cancellation],
            in: deliberatelyDivergent,
            movingBlockIDs: []
        )
    }

    @Test("Exact-period evidence fails closed when the snapshot ends before the override")
    func exactPeriodEvidenceRequiresFullObservation() async throws {
        let fixture = try ProposalCancellationApplyFixture(desired: 0)
        let built = try await fixture.built()
        let shortHorizon = DateInterval(
            start: built.scope.horizon.start,
            end: fixture.period.end.addingTimeInterval(-1)
        )
        let shortScope = try PlanningRevisionScope(
            referenceNow: built.scope.referenceNow,
            horizon: shortHorizon,
            evidenceStart: built.scope.evidenceStart,
            entityLimit: built.scope.entityLimit,
            canonicalizationVersion: built.scope.canonicalizationVersion,
            capacityAuthority: built.scope.capacityAuthority,
            confirmedIntents: built.scope.confirmedIntents
        )
        let snapshot = PlanningSnapshot(
            capturedAt: built.snapshot.capturedAt,
            horizon: shortHorizon,
            revision: built.snapshot.revision,
            lifeAreas: built.snapshot.lifeAreas,
            activityCategories: built.snapshot.activityCategories,
            projects: built.snapshot.projects,
            projectSteps: built.snapshot.projectSteps,
            standaloneWorkItems: built.snapshot.standaloneWorkItems,
            routines: built.snapshot.routines,
            scheduledBlocks: built.snapshot.scheduledBlocks,
            executions: built.snapshot.executions,
            externalEvents: built.snapshot.externalEvents,
            recurringTimePatterns: built.snapshot.recurringTimePatterns,
            intentInputs: built.snapshot.intentInputs
        )

        #expect(try RoutinePeriodTargetEvidenceBuilder().build(
            snapshot: snapshot,
            scope: shortScope
        ).isEmpty)
    }

    @Test("Apply postconditions cover life areas and recurring patterns")
    func postconditionSourceCoverage() throws {
        let source = try String(
            contentsOfFile: #filePath.replacingOccurrences(
                of: "MaruneTests/ProposalCancellationApplyTests.swift",
                with: "Marune/AppCore/Schedule/Services/ScheduleStoreActor+Phase6PlanningApply.swift"
            ),
            encoding: .utf8
        )
        #expect(source.contains("before.lifeAreas == after.lifeAreas"))
        #expect(source.contains(
            "before.recurringTimePatterns == after.recurringTimePatterns"
        ))
    }

    @Test("Replan after cancellation sees retained history without duplicate future coverage")
    func replanAfterCancellation() async throws {
        let fixture = try ProposalCancellationApplyFixture(desired: 1)
        let proposal = try await fixture.proposal(cancelIDs: [fixture.cancelBlockID])
        _ = try await fixture.service().apply(
            proposal: proposal,
            approval: fixture.approval(proposal)
        )

        let fresh = try await fixture.built()
        let commitment = try #require(fresh.context.commitments.first {
            $0.source == .routine(routineID: fixture.routineID)
        })
        #expect(commitment.coverage.alreadyScheduled == .occurrences(
            try PlanningOccurrenceCount(1)
        ))
        #expect(!fresh.context.resources.existingBlocks.contains {
            $0.blockID == fixture.cancelBlockID
        })
        #expect(fresh.snapshot.scheduledBlocks.first {
            $0.id == fixture.cancelBlockID
        }?.planState == .cancelled)
    }

    @Test("Mixed v1/v2 Trust and cancellation history survive backup import round-trip")
    func v2BackupRoundTrip() async throws {
        let fixture = try ProposalCancellationApplyFixture(desired: 1)
        let legacyPayload = PlanningTrustScheduleProposalPayload(
            proposalID: "legacy-before-task4",
            proposalFingerprint: "legacy-before-task4-fingerprint",
            mode: .initial,
            created: [],
            moved: [],
            planningReasonCodes: [],
            tradeoffCodes: [],
            adaptiveEvidence: nil
        )
        let legacyEncoded = try PlanningTrustCodec.encode(
            .scheduleProposal(legacyPayload)
        )
        let context = fixture.freshContext()
        context.insert(PlanningTrustEvent(
            ledgerEpochID: UUID(),
            localOrdinal: 1,
            eventKindRaw: PlanningTrustEventKind.scheduleProposalApplied.rawValue,
            consentBoundaryRaw: PlanningTrustConsentBoundary.scheduleApproval.rawValue,
            occurredAt: fixture.now,
            revisionScopeVersion: nil,
            revisionScopeData: nil,
            beforePlanningRevision: nil,
            afterPlanningRevision: nil,
            correlationKindRaw: PlanningTrustCorrelationKind.proposal.rawValue,
            correlationIDRaw: legacyPayload.proposalID,
            payloadVersion: legacyEncoded.version,
            payloadData: legacyEncoded.data,
            payloadFingerprint: legacyEncoded.fingerprint,
            createdAt: fixture.now
        ))
        try context.save()

        let proposal = try await fixture.proposal(cancelIDs: [fixture.cancelBlockID])
        _ = try await fixture.service().apply(
            proposal: proposal,
            approval: fixture.approval(proposal)
        )
        let snapshot = try await fixture.owner.captureOperationalReality(at: fixture.applyTime)
        let integrity = try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot)
        #expect(integrity.level == .healthy)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "Marune-Task4-Backup-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let artifact = try MaruneBackupService().createBackup(
            snapshot: snapshot,
            purpose: .portableBackup,
            integrityReport: integrity,
            destinationParent: root
        )
        let decoded = try MaruneBackupService().decodeAndValidatePackage(
            at: artifact.packageURL
        )
        #expect(decoded.snapshot == snapshot)

        let restoredStoreURL = root.appendingPathComponent("restored.store")
        try OperationalSnapshotImporter().importSnapshot(
            decoded.snapshot,
            to: restoredStoreURL
        )
        let restored = try PersistenceController.temporaryDisk(at: restoredStoreURL)
        let restoredSnapshot = try await restored.planningOwner
            .captureOperationalReality(at: fixture.applyTime)
        #expect(try OperationalIntegrityEvaluator().evaluate(
            snapshot: restoredSnapshot
        ).level == .healthy)
        #expect(try MaruneBackupCodec.realityDigests(snapshot: restoredSnapshot)
            == MaruneBackupCodec.realityDigests(snapshot: snapshot))

        let restoredContext = ModelContext(restored.container)
        restoredContext.autosaveEnabled = false
        let restoredBlock = try #require(
            try restoredContext.fetch(FetchDescriptor<ScheduledBlock>())
                .first { $0.id == fixture.cancelBlockID }
        )
        #expect(restoredBlock.planState == .cancelled)
        #expect(restoredBlock.cancelledAt == fixture.applyTime)
        #expect(try restoredContext.fetch(FetchDescriptor<RoutineOccurrence>())
            .contains { $0.scheduledBlock?.id == fixture.cancelBlockID })

        let restoredEvents = try await restored.planningOwner
            .fetchPlanningTrustEvents(limit: 20).events
        #expect(restoredEvents.count == 2)
        #expect(restoredEvents.contains { event in
            guard case .valid(.scheduleProposal(let payload)) = event.decoded else {
                return false
            }
            return payload.payloadVersion == PlanningTrustScheduleProposalPayload.version
        })
        #expect(restoredEvents.contains { event in
            guard case .valid(.scheduleProposal(let payload)) = event.decoded else {
                return false
            }
            return payload.payloadVersion == PlanningTrustScheduleProposalPayload.v2Version
                && payload.cancelled?.map(\.blockID) == [fixture.cancelBlockID]
        })
    }
}

private struct ProposalCancellationUnusedContextBuilder: PlanningContextBuilding {
    func build(request _: PlanningRequest) async throws -> PlanningContextBuildResult {
        fatalError("unused")
    }

    func build(scope _: PlanningRevisionScope) async throws -> PlanningContextBuildResult {
        fatalError("unused")
    }
}

private struct ProposalCancellationInjectedFailure: Error {}

@MainActor
private final class ProposalCancellationApplyFixture {
    let persistence: PersistenceController
    let owner: ScheduleStoreActor
    let calendar = Phase6BTestSupport.calendar()
    let now = Phase6GTestSupport.now
    let horizon = Phase6GTestSupport.horizon
    let period: DateInterval
    let applyTime: Date
    let areaID = UUID(uuidString: "00000000-0000-0000-0000-000000004201")!
    let otherAreaID = UUID(uuidString: "00000000-0000-0000-0000-000000004211")!
    let categoryID = UUID(uuidString: "00000000-0000-0000-0000-000000004212")!
    let projectID = UUID(uuidString: "00000000-0000-0000-0000-000000004202")!
    let stepID = UUID(uuidString: "00000000-0000-0000-0000-000000004203")!
    let routineID = UUID(uuidString: "00000000-0000-0000-0000-000000004204")!
    let cancelBlockID = UUID(uuidString: "00000000-0000-0000-0000-000000004205")!
    let untouchedBlockID = UUID(uuidString: "00000000-0000-0000-0000-000000004206")!
    let moveBlockID = UUID(uuidString: "00000000-0000-0000-0000-000000004207")!
    let historyBlockID = UUID(uuidString: "00000000-0000-0000-0000-000000004208")!
    let cancelInterval: PlanningTimeInterval
    let moveBefore: PlanningTimeInterval
    let moveAfter: PlanningTimeInterval
    let initialBlockCount = 4

    init(
        desired: Int,
        actorNow: Date? = nil,
        beforeSave: ScheduleStoreActor.BeforeSaveHook? = nil
    ) throws {
        period = MaruneWeekSemantics.interval(containing: now, calendar: calendar)
        applyTime = now.addingTimeInterval(600)
        cancelInterval = try PlanningTimeInterval(
            start: now.addingTimeInterval(7_200),
            end: now.addingTimeInterval(9_000)
        )
        moveBefore = try PlanningTimeInterval(
            start: now.addingTimeInterval(10 * 3_600),
            end: now.addingTimeInterval(11 * 3_600)
        )
        moveAfter = try PlanningTimeInterval(
            start: now.addingTimeInterval(12 * 3_600),
            end: now.addingTimeInterval(13 * 3_600)
        )
        persistence = try PersistenceController.preview()
        let fixedActorNow = actorNow ?? applyTime
        owner = ScheduleStoreActor(
            modelContainer: persistence.container,
            beforeSave: beforeSave,
            currentTimeProvider: { fixedActorNow }
        )

        let context = persistence.container.mainContext
        let created = now.addingTimeInterval(-7 * 86_400)
        let area = LifeArea(id: areaID, name: "Private Area", createdAt: created)
        let otherArea = LifeArea(
            id: otherAreaID,
            name: "Other Private Area",
            createdAt: created
        )
        let category = ActivityCategory(
            id: categoryID,
            name: "Private Category",
            lifeArea: area,
            createdAt: created
        )
        let project = Project(
            id: projectID,
            title: "Private Project",
            deadline: horizon.end,
            status: .active,
            paceState: .frontline,
            lifeArea: area,
            createdAt: created
        )
        let step = ProjectStep(
            id: stepID,
            title: "Private Step",
            status: .notStarted,
            estimatedMinutes: 60,
            project: project,
            createdAt: created
        )
        let routine = Routine(
            id: routineID,
            title: "Private Routine",
            paceState: .maintenance,
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 3,
            lifeArea: area,
            activityCategory: category,
            createdAt: created
        )
        context.insert(area)
        context.insert(otherArea)
        context.insert(category)
        context.insert(project)
        context.insert(step)
        context.insert(routine)
        try insertRoutineBlock(
            id: cancelBlockID,
            interval: cancelInterval,
            routine: routine,
            context: context,
            created: created
        )
        try insertRoutineBlock(
            id: untouchedBlockID,
            interval: PlanningTimeInterval(
                start: now.addingTimeInterval(26 * 3_600),
                end: now.addingTimeInterval(26 * 3_600 + 1_800)
            ),
            routine: routine,
            context: context,
            created: created
        )
        context.insert(ScheduledBlock(
            id: moveBlockID,
            title: "Movable",
            kind: .flexibleWork,
            planState: .planned,
            constraint: .flexible,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: moveBefore.start,
            plannedEnd: moveBefore.end,
            estimatedMinutes: 60,
            isUserLocked: false,
            blocksPlanning: true,
            approvedAt: created,
            createdAt: created,
            updatedAt: created
        ))
        let historyBlock = ScheduledBlock(
            id: historyBlockID,
            title: "Historical",
            kind: .flexibleWork,
            planState: .planned,
            constraint: .flexible,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: now.addingTimeInterval(-7_200),
            plannedEnd: now.addingTimeInterval(-5_400),
            estimatedMinutes: 30,
            isUserLocked: false,
            blocksPlanning: true,
            approvedAt: created,
            createdAt: created,
            updatedAt: created
        )
        let execution = ExecutionRecord(
            executionState: .completed,
            source: .manualDuration,
            scheduledBlockIDSnapshot: historyBlock.id,
            actualDurationSeconds: 1_800,
            titleSnapshot: "Private historical title",
            originKind: .flexibleWork,
            plannedStartSnapshot: historyBlock.plannedStart,
            plannedEndSnapshot: historyBlock.plannedEnd,
            finalizedAt: created,
            scheduledBlock: historyBlock,
            createdAt: created,
            updatedAt: created
        )
        let session = ExecutionSession(
            startedAt: now.addingTimeInterval(-7_200),
            endedAt: now.addingTimeInterval(-5_400),
            durationSeconds: 1_800,
            source: .manualDuration,
            record: execution,
            createdAt: created
        )
        context.insert(historyBlock)
        context.insert(execution)
        context.insert(session)
        context.insert(ConfirmedPlanningIntent(
            sourceKindRaw: ConfirmedPlanningIntentSourceKind.routine.rawValue,
            sourceStableID: routineID,
            scopeRaw: ConfirmedPlanningIntentScopeKind.boundedOverride.rawValue,
            effectiveStart: period.start,
            effectiveEnd: period.end,
            strengthRaw: CommitmentStrength.intended.rawValue,
            roleRaw: CommitmentRole.unspecified.rawValue,
            targetModeRaw: ConfirmedPlanningIntentTargetMode.desired.rawValue,
            targetUnitRaw: ConfirmedPlanningIntentTargetUnit.occurrences.rawValue,
            desiredValue: desired,
            targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue,
            confirmationOriginRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue,
            confirmedAt: created,
            createdAt: created
        ))
        try context.save()
    }

    func service(currentNow: Date? = nil) -> PlanningApplyService {
        let fixedNow = currentNow ?? applyTime
        return PlanningApplyService(
            contextBuilder: contextBuilder(),
            writer: owner,
            currentTimeProvider: { fixedNow }
        )
    }

    func contextBuilder() -> PlanningContextBuilder {
        PlanningContextBuilder(sourceReader: owner, calendar: calendar)
    }

    func built() async throws -> PlanningContextBuildResult {
        try await contextBuilder().build(request: PlanningRequest(
            now: now,
            horizon: horizon,
            capacityAuthority: .userRequestedCandidateTime
        ))
    }

    func proposal(
        cancelIDs: Set<UUID>,
        includeCreateAndMove: Bool = false
    ) async throws -> PlanningProposal {
        let built = try await built()
        let base = try includeCreateAndMove ? mixedDraft(in: built.context) : nil
        let draft = try ExactProposalCancellationBuilder().build(
            from: built,
            overrideIdentity: PlanningIntentLogicalKey(
                source: .routine(routineID: routineID),
                scope: .bounded(start: period.start, end: period.end)
            ),
            selectedBlockIDs: cancelIDs,
            composing: base
        )
        let simulated = try ProposalSimulator().simulate(
            candidate: draft,
            in: built.context
        )
        let validation = ProposalValidator().validate(
            candidate: simulated,
            in: built.context
        )
        let raw = try #require(PlanningProposalBuilder().build(
            from: simulated,
            validation: validation
        ))
        return PlanningProposal(
            id: raw.id,
            revision: raw.revision,
            allocationPlanKey: raw.allocationPlanKey,
            allocationPlan: raw.allocationPlan,
            scheduleCandidates: raw.scheduleCandidates,
            existingBlockChanges: raw.existingBlockChanges,
            existingBlockCancellations: raw.existingBlockCancellations,
            projectedState: raw.projectedState,
            tradeoffs: raw.tradeoffs,
            quality: raw.quality,
            searchEvidence: raw.searchEvidence,
            reasons: raw.reasons,
            validation: raw.validation,
            revisionScope: built.scope
        )
    }

    func approval(_ proposal: PlanningProposal) -> PlanningApproval {
        PlanningApproval(
            proposalID: proposal.id,
            proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
            revision: proposal.revision,
            approvedAt: applyTime
        )
    }

    func plan(for proposal: PlanningProposal) async throws -> Phase6PlanningMutationPlan {
        let built = try await built()
        return try Phase6PlanningMutationPlanBuilder().build(
            proposal: proposal,
            approval: approval(proposal),
            context: built.context,
            persistenceRevision: built.persistenceRevision
        )
    }

    func replacing(
        cancellations: [ExistingBlockCancellation],
        in plan: Phase6PlanningMutationPlan
    ) -> Phase6PlanningMutationPlan {
        Phase6PlanningMutationPlan(
            proposalID: plan.proposalID,
            proposalFingerprint: plan.proposalFingerprint,
            expectedRevision: plan.expectedRevision,
            expectedPersistenceRevision: plan.expectedPersistenceRevision,
            revisionScope: plan.revisionScope,
            approvedAt: plan.approvedAt,
            approvalContext: plan.approvalContext,
            planningReasons: plan.planningReasons,
            tradeoffCodes: plan.tradeoffCodes,
            creates: plan.creates,
            moves: plan.moves,
            cancellations: cancellations
        )
    }

    func freshContext() -> ModelContext {
        let context = ModelContext(persistence.container)
        context.autosaveEnabled = false
        return context
    }

    func block(_ id: UUID) throws -> ScheduledBlock {
        try #require(freshContext().fetch(FetchDescriptor<ScheduledBlock>())
            .first { $0.id == id })
    }

    private func mixedDraft(in context: PlanningContext) throws -> PlacementDraft {
        let item = try #require(context.workGraph.items.first {
            if case .projectStep(_, let id) = $0.source { return id == stepID }
            return false
        })
        let commitment = try #require(context.commitments.first {
            $0.id == item.commitmentID
        })
        let amount = try PlanningDuration(minutes: 60)
        let plan = AllocationPlan(
            grants: [AllocationGrant(
                commitmentID: commitment.id,
                workItemID: item.id,
                tier: .required,
                amount: .duration(amount),
                scheduleCandidate: nil,
                reasons: [.protectsRequiredCommitment]
            )],
            deficits: [],
            tradeoffs: []
        )
        let planKey = PlacementIdentity.allocationPlanKey(plan)
        let candidate = ScheduleCandidate(
            commitmentID: commitment.id,
            workItemID: item.id,
            allocationGrantKey: PlacementIdentity.grantKey(
                planKey: planKey,
                canonicalIndex: 0,
                grant: plan.grants[0]
            ),
            allocatedAmount: .duration(amount),
            interval: try PlanningTimeInterval(
                start: now.addingTimeInterval(4 * 3_600),
                end: now.addingTimeInterval(5 * 3_600)
            ),
            tier: .required,
            reasons: [.protectsRequiredCommitment]
        )
        return PlacementDraft(
            allocationPlanKey: planKey,
            allocationPlan: plan,
            scheduleCandidates: [candidate],
            existingBlockChanges: [ExistingBlockChange(
                blockID: moveBlockID,
                before: moveBefore,
                after: moveAfter,
                cost: .low
            )],
            quality: PlacementQualityFacts(
                criticalWindowsConsumed: 0,
                remainingAlternativeWindows: 1,
                lowConfidenceTightPlacements: 0,
                tightReservePlacements: 0,
                existingBlockChangeCount: 1,
                changeCosts: ScheduleChangeCostCounts(low: 1, medium: 0, high: 0),
                planExecutionFit: .evidenceUnavailable,
                continuity: .evidenceUnavailable
            ),
            searchEvidence: .none
        )
    }

    private func insertRoutineBlock(
        id: UUID,
        interval: PlanningTimeInterval,
        routine: Routine,
        context: ModelContext,
        created: Date
    ) throws {
        let block = ScheduledBlock(
            id: id,
            title: "Private Routine Occurrence",
            kind: .routineOccurrence,
            planState: .planned,
            constraint: .flexible,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: interval.start,
            plannedEnd: interval.end,
            estimatedMinutes: interval.durationMinutes,
            isUserLocked: false,
            blocksPlanning: true,
            approvedAt: created,
            lifeArea: routine.lifeArea,
            activityCategory: routine.activityCategory,
            createdAt: created,
            updatedAt: created
        )
        let detail = RoutineOccurrence(
            routineIDSnapshot: routine.id,
            titleSnapshot: routine.title,
            durationVariant: .normal,
            plannedMinutesSnapshot: interval.durationMinutes,
            generationKey: "task4-\(id.uuidString)",
            routine: routine,
            scheduledBlock: block,
            createdAt: created
        )
        context.insert(block)
        context.insert(detail)
    }
}
