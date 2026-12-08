import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Phase 8A planning history and trust ledger")
struct Phase8APlanningTrustLedgerTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("MAR-TRUST-001-006 V4 adds only the ledger and migrates without backfill")
    func schemaAndMigration() throws {
        #expect(MaruneSchemaV1.models.count == 5)
        #expect(MaruneSchemaV2.models.count == 11)
        #expect(MaruneSchemaV3.models.count == 12)
        #expect(MaruneSchemaV4.models.count == 13)
        #expect(MaruneMigrationPlan.schemas.count == 5)
        #expect(MaruneMigrationPlan.stages.count == 4)
        let v3 = Set(MaruneSchemaV3.models.map { String(describing: $0) })
        let v4 = Set(MaruneSchemaV4.models.map { String(describing: $0) })
        #expect(v4.subtracting(v3).count == 1)
        #expect(v4.subtracting(v3).contains { $0.contains("PlanningTrustEvent") })

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarunePhase8A-\(UUID().uuidString)", isDirectory: true)
        let url = directory.appendingPathComponent("Marune.store")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try writeV3Fixture(to: url)
        let persistence = try PersistenceController.temporaryDisk(at: url)
        let context = ModelContext(persistence.container)
        #expect(try context.fetchCount(FetchDescriptor<Project>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == 0)
    }

    @Test("MAR-TRUST-007-011 ledger insertion is excluded from PlanningRevision")
    func revisionIsolation() async throws {
        let persistence = try PersistenceController.preview()
        let calendar = Phase6BTestSupport.calendar()
        let horizon = DateInterval(start: now, end: now.addingTimeInterval(86_400))
        let service = PlanningSnapshotService(
            sourceReader: persistence.planningOwner,
            calendar: calendar
        )
        let before = try await service.makeSnapshot(now: now, horizon: horizon)
        try insertRows(count: 1, into: persistence.container.mainContext)
        let after = try await service.makeSnapshot(now: now, horizon: horizon)
        #expect(before.revision == after.revision)

        #expect(throws: PlanningTrustLedgerError.invalidRevisionMetadata) {
            try PlanningTrustCodec.validateRevisionMetadata(
                version: PlanningTrustRevisionScopeRecord.version,
                data: nil,
                before: "a",
                after: "b"
            )
        }
    }

    @Test("MAR-TRUST-012-020 payload identity is canonical and PII-minimized")
    func payloadIdentityAndPrivacy() throws {
        let first = intentMutation(id: uuid(1))
        let second = intentMutation(id: uuid(2))
        let forward = PlanningTrustIntentBatchPayload(
            originRaw: "structuredEditor",
            batchFingerprint: "batch",
            mutations: [first, second]
        )
        let reverse = PlanningTrustIntentBatchPayload(
            originRaw: "structuredEditor",
            batchFingerprint: "batch",
            mutations: [second, first]
        )
        let a = try PlanningTrustCodec.encode(.intentBatch(forward))
        let b = try PlanningTrustCodec.encode(.intentBatch(reverse))
        #expect(a.fingerprint == b.fingerprint)
        #expect(a.data == b.data)
        let text = String(decoding: a.data, as: UTF8.self)
        #expect(!text.contains("private project title"))
        #expect(!text.contains("raw user sentence"))
        #expect(try PlanningTrustCodec.decode(
            kindRaw: PlanningTrustEventKind.confirmedIntentBatchApplied.rawValue,
            version: a.version,
            data: a.data,
            fingerprint: a.fingerprint
        ) == .intentBatch(forward))
        #expect(throws: PlanningTrustLedgerError.payloadFingerprintMismatch) {
            _ = try PlanningTrustCodec.decode(
                kindRaw: PlanningTrustEventKind.confirmedIntentBatchApplied.rawValue,
                version: a.version,
                data: a.data,
                fingerprint: "tampered"
            )
        }

        let deletedSource = PlanningTrustLedgerPresentation.make(
            event: PlanningTrustEventSnapshot(
                id: uuid(12),
                ledgerEpochID: uuid(13),
                localOrdinal: 1,
                eventKind: .confirmedIntentBatchApplied,
                consentBoundary: .intentConfirmation,
                occurredAt: now,
                correlationKind: nil,
                correlationID: nil,
                decoded: .valid(.intentBatch(forward))
            ),
            titles: [:]
        )
        #expect(deletedSource.summary.contains("삭제된 프로젝트"))
    }

    @Test("MAR-TRUST-021-027 ordinal ordering, pagination, and corruption are fail-closed")
    func orderingPaginationAndCorruption() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        try insertRows(count: 10_000, into: context)
        let first = try await persistence.planningOwner.fetchPlanningTrustEvents(limit: 50)
        #expect(first.events.count == 50)
        #expect(first.events.first?.localOrdinal == 10_000)
        #expect(first.events.last?.localOrdinal == 9_951)
        let second = try await persistence.planningOwner.fetchPlanningTrustEvents(
            beforeOrdinal: first.nextBeforeOrdinal,
            limit: 50
        )
        #expect(second.events.first?.localOrdinal == 9_950)
        #expect(Set((first.events + second.events).map(\.localOrdinal)).count == 100)

        let corruptPersistence = try PersistenceController.preview()
        let corruptContext = corruptPersistence.container.mainContext
        try insertRows(count: 1, into: corruptContext, corruptLastFingerprint: true)
        let corrupt = try await corruptPersistence.planningOwner.fetchPlanningTrustEvents(limit: 10)
        #expect(corrupt.events.count == 1)
        #expect(corrupt.events.first?.decoded == .corrupt)

        let structuralPersistence = try PersistenceController.preview()
        let structuralContext = structuralPersistence.container.mainContext
        try insertStructurallyCorruptRows(into: structuralContext)
        let structural = try await structuralPersistence.planningOwner
            .fetchPlanningTrustEvents(limit: 10)
        #expect(structural.events.count == 3)
        #expect(structural.events.allSatisfy { $0.decoded == .corrupt })
    }

#if !MARUNE_CONTROLLED_VALIDATION_TESTS
    @Test("MAR-TRUST-008-011 ledger stays outside planning and review dependencies")
    func staticReadBoundaryAudit() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let productionRoot = root.appendingPathComponent("Marune", isDirectory: true)
        let enumerator = try #require(FileManager.default.enumerator(
            at: productionRoot,
            includingPropertiesForKeys: nil
        ))
        let swiftFiles = enumerator.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
        let contents = try swiftFiles.map { url in
            (url, try String(contentsOf: url, encoding: .utf8))
        }

        let ledgerFetchFiles = contents
            .filter { $0.1.contains("FetchDescriptor<PlanningTrustEvent>") }
            .map { $0.0.lastPathComponent }
        #expect(Set(ledgerFetchFiles) == [
            "ScheduleStoreActor+PlanningTrustLedger.swift",
            "OperationalRealitySnapshotService.swift",
            "ScheduleStoreActor+RestoreLedger.swift",
        ])

        let forbiddenConsumers = contents.filter { url, text in
            let path = url.path
            let isPlanningConsumer = path.contains("/Planning/")
                && !path.contains("/Planning/TrustLedger/")
            let isReviewConsumer = path.contains("/Review/")
                || path.contains("PlanningReview")
            return (isPlanningConsumer || isReviewConsumer)
                && (text.contains("PlanningTrustEvent")
                    || text.contains("fetchPlanningTrustEvents"))
        }
        #expect(forbiddenConsumers.isEmpty)

        let forbiddenMutationSymbols = [
            "deletePlanningTrustEvent",
            "updatePlanningTrustEvent",
            "removePlanningTrustEvent",
        ]
        for symbol in forbiddenMutationSymbols {
            #expect(contents.allSatisfy { !$0.1.contains(symbol) })
        }
        let phase8BTrustPayloadOwners = contents
            .filter { $0.1.contains("phase8b.restore-completed.v1") }
            .map { $0.0.lastPathComponent }
        #expect(Set(phase8BTrustPayloadOwners) == ["PlanningTrustDomain.swift"])
    }
#endif

    @Test("MAR-TRUST-024 concurrent semantic writes allocate one unique ordinal each")
    func concurrentOrdinals() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<50 {
                let start = now.addingTimeInterval(TimeInterval(index * 3_600))
                let draft = scheduleDraft(
                    title: "Synthetic \(index)",
                    start: start,
                    locked: false
                )
                group.addTask {
                    _ = try await owner.createFlexibleWorkBlock(
                        draft,
                        at: start
                    )
                }
            }
            try await group.waitForAll()
        }
        let page = try await owner.fetchPlanningTrustEvents(limit: 100)
        #expect(page.events.count == 50)
        #expect(Set(page.events.map(\.localOrdinal)).count == 50)
        #expect(Set(page.events.map(\.ledgerEpochID)).count == 1)
        #expect(page.events.map(\.localOrdinal) == Array((1...50).reversed()).map(Int64.init))
    }

    @Test("MAR-TRUST-037-040 manual schedule create, move, lock, no-op, and rollback")
    func manualScheduleCoverage() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        let draft = scheduleDraft(title: "Personal title", start: now, locked: false)
        let created = try await owner.createFlexibleWorkBlock(draft, at: now)
        var page = try await owner.fetchPlanningTrustEvents(limit: 20)
        #expect(page.events.count == 1)
        #expect(page.events.first?.eventKind == .manualScheduleMutationApplied)

        _ = try await owner.updateInternalBlock(
            id: created.id,
            expectedUpdatedAt: created.updatedAt,
            draft: scheduleDraft(title: "Display-only rename", start: now, locked: false),
            at: now.addingTimeInterval(10)
        )
        page = try await owner.fetchPlanningTrustEvents(limit: 20)
        #expect(page.events.count == 1)

        let renamed = try await owner.fetchBlock(id: created.id)
        let moved = try await owner.updateInternalBlock(
            id: created.id,
            expectedUpdatedAt: renamed.updatedAt,
            draft: scheduleDraft(
                title: "Display-only rename",
                start: now.addingTimeInterval(3_600),
                locked: true
            ),
            at: now.addingTimeInterval(20)
        )
        page = try await owner.fetchPlanningTrustEvents(limit: 20)
        #expect(page.events.count == 2)
        guard case .valid(.manualSchedule(let payload)) = page.events.first?.decoded else {
            Issue.record("expected a manual schedule payload")
            return
        }
        #expect(payload.mutations.first?.beforeInterval?.start == now)
        #expect(payload.mutations.first?.afterInterval?.start == now.addingTimeInterval(3_600))
        #expect(payload.mutations.first?.beforeLocked == false)
        #expect(payload.mutations.first?.afterLocked == true)

        let failing = ScheduleStoreActor(
            modelContainer: persistence.container,
            beforeSave: { throw Phase8AInjectedFailure() }
        )
        await #expect(throws: ScheduleServiceError.persistenceFailure) {
            _ = try await failing.cancelBlock(
                id: moved.id,
                expectedUpdatedAt: moved.updatedAt,
                at: now.addingTimeInterval(30)
            )
        }
        #expect(try await owner.fetchPlanningTrustEvents(limit: 20).events.count == 2)
        _ = try await owner.cancelBlock(
            id: moved.id,
            expectedUpdatedAt: moved.updatedAt,
            at: now.addingTimeInterval(40)
        )
        let cancelled = try await owner.fetchPlanningTrustEvents(limit: 20)
        #expect(cancelled.events.count == 3)
        #expect(cancelled.events.map(\.localOrdinal) == [3, 2, 1])
        guard case .valid(.manualSchedule(let cancelPayload)) = cancelled.events.first?.decoded else {
            Issue.record("expected manual schedule cancel payload")
            return
        }
        #expect(cancelPayload.mutations.first?.operation == .cancel)
        #expect(cancelPayload.mutations.first?.beforeInterval != nil)
        #expect(cancelPayload.mutations.first?.afterInterval == nil)
    }

    @Test("MAR-TRUST-041-045 planning source uses allowlisted deltas and ignores display-only edits")
    func planningSourceCoverage() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        let area = try await owner.createLifeAreaForAssignment(
            name: "Synthetic Area",
            symbolName: nil,
            at: now.addingTimeInterval(-1)
        )
        let initial = projectValues(title: "Private A", deadline: nil, lifeAreaID: area.id)
        let receipt = try await owner.createProject(values: initial, at: now)
        #expect(try await owner.fetchPlanningTrustEvents(limit: 20).events.count == 1)

        _ = try await owner.updateProject(
            id: receipt.id,
            values: projectValues(title: "Private B", deadline: nil, lifeAreaID: area.id),
            at: now.addingTimeInterval(10)
        )
        #expect(try await owner.fetchPlanningTrustEvents(limit: 20).events.count == 1)

        _ = try await owner.updateProject(
            id: receipt.id,
            values: projectValues(
                title: "Private B",
                deadline: now.addingTimeInterval(86_400),
                lifeAreaID: area.id
            ),
            at: now.addingTimeInterval(20)
        )
        let page = try await owner.fetchPlanningTrustEvents(limit: 20)
        #expect(page.events.count == 2)
        guard case .valid(.planningSource(let payload)) = page.events.first?.decoded else {
            Issue.record("expected planning source payload")
            return
        }
        #expect(payload.mutations.flatMap(\.deltas).map(\.field) == [.projectDeadline])
        let encoded = try PlanningTrustCodec.encode(.planningSource(payload))
        #expect(!String(decoding: encoded.data, as: UTF8.self).contains("Private"))

        let step = try await owner.createProjectStep(
            projectID: receipt.id,
            values: ProjectStepWriteValues(
                title: "Private step",
                notes: "private note",
                status: .notStarted,
                estimatedMinutes: 45,
                isCritical: false
            ),
            at: now.addingTimeInterval(30)
        )
        _ = try await owner.updateProjectStep(
            id: step.id,
            title: "Renamed private step",
            notes: "another private note",
            estimatedMinutes: 75,
            isCritical: true,
            at: now.addingTimeInterval(40)
        )
        var latest = try await owner.fetchPlanningTrustEvents(limit: 20)
        guard case .valid(.planningSource(let stepPayload)) = latest.events.first?.decoded else {
            Issue.record("expected ProjectStep planning source payload")
            return
        }
        #expect(stepPayload.mutations.first?.source.kind == .workItem)
        #expect(Set(stepPayload.mutations.flatMap(\.deltas).map(\.field)) == [
            .workItemEstimatedMinutes, .workItemIsCritical,
            .workItemTitleContentChanged, .workItemNotesContentChanged,
        ])
        let encodedStep = try PlanningTrustCodec.encode(.planningSource(stepPayload))
        let rawStep = String(decoding: encodedStep.data, as: UTF8.self)
        #expect(!rawStep.contains("Private step"))
        #expect(!rawStep.contains("Renamed private step"))
        #expect(!rawStep.contains("another private note"))

        let routine = try await owner.createRoutine(
            values: RoutineWriteValues(
                title: "Private routine",
                notes: "private note",
                paceState: .maintenance,
                normalMinutes: 30,
                reducedMinutes: 20,
                minimumMinutes: 10,
                targetOccurrencesPerWeek: 3,
                lifeAreaID: area.id,
                activityCategoryID: nil
            ),
            at: now.addingTimeInterval(50)
        )
        _ = try await owner.updateRoutine(
            id: routine.id,
            values: RoutineWriteValues(
                title: "Renamed private routine",
                notes: "another private note",
                paceState: .maintenance,
                normalMinutes: 45,
                reducedMinutes: 20,
                minimumMinutes: 10,
                targetOccurrencesPerWeek: 4,
                lifeAreaID: area.id,
                activityCategoryID: nil
            ),
            at: now.addingTimeInterval(60)
        )
        latest = try await owner.fetchPlanningTrustEvents(limit: 20)
        guard case .valid(.planningSource(let routinePayload)) = latest.events.first?.decoded else {
            Issue.record("expected Routine planning source payload")
            return
        }
        #expect(routinePayload.mutations.first?.source.kind == .routine)
        #expect(Set(routinePayload.mutations.flatMap(\.deltas).map(\.field)) == [
            .routineNormalMinutes, .routineTargetOccurrences,
        ])

        let countBeforeFailure = latest.events.count
        let failing = ScheduleStoreActor(
            modelContainer: persistence.container,
            beforeSave: { throw Phase8AInjectedFailure() }
        )
        let failedValues = projectValues(
            title: "Private B",
            deadline: now.addingTimeInterval(172_800),
            lifeAreaID: area.id
        )
        let failedAt = now.addingTimeInterval(70)
        await #expect(throws: Phase8AInjectedFailure.self) {
            _ = try await failing.updateProject(
                id: receipt.id,
                values: failedValues,
                at: failedAt
            )
        }
        #expect(try await owner.fetchPlanningTrustEvents(limit: 20).events.count == countBeforeFailure)
    }

    @Test("MAR-TRUST-046-052 execution lifecycle and outcome events are semantic-only")
    func executionCoverage() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        let block = try await owner.createFlexibleWorkBlock(
            scheduleDraft(title: "Execution title", start: now, locked: false),
            at: now
        )
        let record = try await owner.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "test-device",
            at: now.addingTimeInterval(60)
        )
        let finalized = try await owner.finalizeTimer(
            recordID: record.id,
            expectedRecordUpdatedAt: record.updatedAt,
            finalState: .completed,
            at: now.addingTimeInterval(660)
        )
        let page = try await owner.fetchPlanningTrustEvents(limit: 20)
        #expect(page.events.map(\.eventKind).contains(.executionSessionMutationApplied))
        #expect(finalized.actualDurationSeconds == 600)
        let sessions = page.events.compactMap { event -> PlanningTrustExecutionSessionPayload? in
            guard case .valid(.executionSession(let payload)) = event.decoded else { return nil }
            return payload
        }
        #expect(sessions.count == 2)
        #expect(sessions.first { $0.operation == .finalize }?.observedDurationSeconds == 600)
    }

    @Test("MAR-TRUST-032-036 Phase 6 exact apply writes one revision-bound proposal event")
    func phase6ProposalAtomicEvent() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        _ = try await PlanningApplyService(
            contextBuilder: fixture.contextBuilder(),
            writer: fixture.owner
        ).apply(
            proposal: proposal,
            approval: Phase6GTestSupport.approval(for: proposal)
        )
        let page = try await fixture.owner.fetchPlanningTrustEvents(limit: 20)
        #expect(page.events.count == 1)
        #expect(page.events.first?.eventKind == .scheduleProposalApplied)
        guard case .valid(.scheduleProposal(let payload)) = page.events.first?.decoded else {
            Issue.record("expected schedule proposal payload")
            return
        }
        #expect(payload.proposalFingerprint == PlanningProposalContentIdentity.make(proposal).rawValue)
        #expect(payload.created.count == 1)

        do {
            _ = try await PlanningApplyService(
                contextBuilder: fixture.contextBuilder(),
                writer: fixture.owner
            ).apply(
                proposal: proposal,
                approval: Phase6GTestSupport.approval(for: proposal)
            )
            Issue.record("second apply must be stale")
        } catch {}
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.count == 1)
    }

    @Test("MAR-TRUST-028-031 confirmed intent batch is one exact revision-bound event")
    func confirmedIntentBatchAtomicEvent() async throws {
        let fixture = try Phase6GStoreFixture()
        let snapshotService = PlanningSnapshotService(
            sourceReader: fixture.owner,
            calendar: fixture.calendar
        )
        let scope = try snapshotService.makeRevisionScope(
            now: fixture.now,
            horizon: fixture.horizon
        )
        let revision = try await snapshotService.makeSnapshot(scope: scope).revision
        let projectIntent = try ConfirmedCommitmentIntent(
            commitmentSource: .project(projectID: fixture.projectID),
            policy: CommitmentPolicy(
                strength: .required,
                role: .focus,
                horizon: .until(fixture.horizon.end),
                allocationTarget: .none
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        )
        let stepIntent = try ConfirmedCommitmentIntent(
            commitmentSource: .projectStep(projectStepID: fixture.stepID),
            policy: CommitmentPolicy(
                strength: .intended,
                role: .focus,
                horizon: .weekly,
                allocationTarget: .desired(.duration(try PlanningDuration(minutes: 90)))
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        )
        let draft = try ConfirmedIntentConfirmationDraft(
            intents: [stepIntent, projectIntent],
            origin: .iruConfirmed,
            confirmedAt: fixture.now,
            basedOnRevision: revision,
            revisionScope: scope
        )
        let service = IntentConfirmationService(store: fixture.owner)
        let result = try await service.confirm(draft: draft)
        #expect(result.inserted == 2)
        let page = try await fixture.owner.fetchPlanningTrustEvents(limit: 20)
        #expect(page.events.count == 1)
        guard case .valid(.intentBatch(let payload)) = page.events.first?.decoded else {
            Issue.record("expected one intent batch event")
            return
        }
        #expect(payload.mutations.count == 2)
        #expect(page.events.first?.consentBoundary == .intentConfirmation)

        _ = try await service.confirm(draft: try ConfirmedIntentConfirmationDraft(
            intents: [stepIntent, projectIntent],
            origin: .structuredUI,
            confirmedAt: fixture.now.addingTimeInterval(60),
            basedOnRevision: try await snapshotService.makeSnapshot(scope: scope).revision,
            revisionScope: scope
        ))
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.count == 1)

        await #expect(throws: ConfirmedIntentStoreError.self) {
            _ = try await service.confirm(draft: draft)
        }
        #expect(try await fixture.owner.fetchPlanningTrustEvents(limit: 20).events.count == 1)
    }

    @Test("Confirmed-intent setup seam cannot bypass atomic ledger coverage")
    func nonRevisionIntentSeamIsCovered() async throws {
        let fixture = try Phase6GStoreFixture()
        let intent = try ConfirmedCommitmentIntent(
            commitmentSource: .project(projectID: fixture.projectID),
            policy: CommitmentPolicy(
                strength: .required,
                role: .focus,
                horizon: .until(fixture.horizon.end),
                allocationTarget: .none
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        )
        let value = try ValidatedConfirmedIntent(
            intent: intent,
            confirmationOrigin: .structuredUI,
            confirmedAt: fixture.now
        )
        _ = try await fixture.owner.apply(
            batch: try ConfirmedIntentMutationBatch(mutations: [.upsert(value)]),
            at: fixture.now
        )
        let page = try await fixture.owner.fetchPlanningTrustEvents(limit: 20)
        #expect(page.events.count == 1)
        #expect(page.events.first?.eventKind == .confirmedIntentBatchApplied)
        #expect(page.events.first?.consentBoundary == .intentConfirmation)
        #expect(page.events.first?.localOrdinal == 1)
    }

    @Test("MAR-TRUST-034 adaptive trigger evidence remains separate from planning reasons")
    func adaptiveProposalEvidence() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        let scope = try #require(proposal.revisionScope)
        let assessment = try ReplanNeedAssessment(
            basedOnRevision: proposal.revision,
            observedAsOf: fixture.now,
            evaluatedScope: scope,
            reasons: [.requiredWorkAtRisk(
                commitmentID: proposal.scheduleCandidates[0].commitmentID,
                blockID: nil
            )]
        )
        let approval = PlanningApproval(
            proposalID: proposal.id,
            proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
            revision: proposal.revision,
            approvedAt: fixture.now,
            context: .adaptive(assessment)
        )
        _ = try await PlanningApplyService(
            contextBuilder: fixture.contextBuilder(),
            writer: fixture.owner
        ).apply(proposal: proposal, approval: approval)

        let page = try await fixture.owner.fetchPlanningTrustEvents(limit: 20)
        guard case .valid(.scheduleProposal(let payload)) = page.events.first?.decoded else {
            Issue.record("expected adaptive proposal event")
            return
        }
        #expect(payload.mode == .adaptive)
        #expect(payload.adaptiveEvidence?.reasonCodes == assessment.reasons.map(\.canonicalOrderKey))
        #expect(!payload.planningReasonCodes.isEmpty)
        let adaptiveReasons = Set(payload.adaptiveEvidence?.reasonCodes ?? [])
        #expect(adaptiveReasons.isDisjoint(with: payload.planningReasonCodes))
    }

    private func writeV3Fixture(to url: URL) throws {
        let schema = Schema(versionedSchema: MaruneSchemaV3.self)
        let configuration = ModelConfiguration(
            "Marune",
            schema: schema,
            url: url,
            allowsSave: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        context.insert(MaruneSchemaV3.Project(
            title: "V3 project",
            status: .active,
            paceState: .frontline,
            createdAt: now
        ))
        try context.save()
    }

    private func insertRows(
        count: Int,
        into context: ModelContext,
        corruptLastFingerprint: Bool = false
    ) throws {
        let epoch = uuid(99)
        let payload = PlanningTrustManualSchedulePayload(mutations: [])
        let encoded = try PlanningTrustCodec.encode(.manualSchedule(payload))
        for ordinal in 1 ... count {
            context.insert(PlanningTrustEvent(
                ledgerEpochID: epoch,
                localOrdinal: Int64(ordinal),
                eventKindRaw: PlanningTrustEventKind.manualScheduleMutationApplied.rawValue,
                consentBoundaryRaw: PlanningTrustConsentBoundary.manualScheduleEdit.rawValue,
                occurredAt: now,
                revisionScopeVersion: nil,
                revisionScopeData: nil,
                beforePlanningRevision: nil,
                afterPlanningRevision: nil,
                correlationKindRaw: nil,
                correlationIDRaw: nil,
                payloadVersion: encoded.version,
                payloadData: encoded.data,
                payloadFingerprint: corruptLastFingerprint && ordinal == count
                    ? "corrupt"
                    : encoded.fingerprint,
                createdAt: now
            ))
        }
        try context.save()
    }

    private func insertStructurallyCorruptRows(
        into context: ModelContext
    ) throws {
        let epoch = uuid(97)
        let payload = PlanningTrustManualSchedulePayload(mutations: [])
        let encoded = try PlanningTrustCodec.encode(.manualSchedule(payload))
        for id in [uuid(971), uuid(972)] {
            context.insert(PlanningTrustEvent(
                id: id,
                ledgerEpochID: epoch,
                localOrdinal: 2,
                eventKindRaw: PlanningTrustEventKind.manualScheduleMutationApplied.rawValue,
                consentBoundaryRaw: PlanningTrustConsentBoundary.manualScheduleEdit.rawValue,
                occurredAt: now,
                revisionScopeVersion: nil,
                revisionScopeData: nil,
                beforePlanningRevision: nil,
                afterPlanningRevision: nil,
                correlationKindRaw: nil,
                correlationIDRaw: nil,
                payloadVersion: encoded.version,
                payloadData: encoded.data,
                payloadFingerprint: encoded.fingerprint,
                createdAt: now
            ))
        }
        context.insert(PlanningTrustEvent(
            id: uuid(973),
            ledgerEpochID: epoch,
            localOrdinal: 1,
            eventKindRaw: PlanningTrustEventKind.manualScheduleMutationApplied.rawValue,
            consentBoundaryRaw: PlanningTrustConsentBoundary.manualScheduleEdit.rawValue,
            occurredAt: now,
            revisionScopeVersion: nil,
            revisionScopeData: nil,
            beforePlanningRevision: nil,
            afterPlanningRevision: nil,
            correlationKindRaw: nil,
            correlationIDRaw: nil,
            payloadVersion: "phase8a.manual-schedule.v999",
            payloadData: encoded.data,
            payloadFingerprint: PlanningTrustCodec.fingerprint(
                kind: .manualScheduleMutationApplied,
                version: "phase8a.manual-schedule.v999",
                data: encoded.data
            ),
            createdAt: now
        ))
        try context.save()
    }

    private func intentMutation(id: UUID) -> PlanningTrustIntentMutation {
        PlanningTrustIntentMutation(
            operation: .create,
            source: PlanningTrustSourceIdentity(kind: .project, id: id),
            scopeRaw: "persistent",
            effectiveStart: nil,
            effectiveEnd: nil,
            beforePolicy: nil,
            afterPolicy: nil
        )
    }

    private func scheduleDraft(title: String, start: Date, locked: Bool) -> ScheduleBlockDraft {
        ScheduleBlockDraft(
            title: title,
            notes: "private note",
            location: "private location",
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(1_800),
            estimatedMinutes: 30,
            isUserLocked: locked
        )
    }

    private func projectValues(
        title: String,
        deadline: Date?,
        lifeAreaID: UUID
    ) -> ProjectWriteValues {
        ProjectWriteValues(
            title: title,
            notes: "private note",
            outcome: nil,
            completionCriteria: nil,
            deadline: deadline,
            status: .active,
            paceState: .frontline,
            lifeAreaID: lifeAreaID,
            activityCategoryID: nil
        )
    }

    private func uuid(_ suffix: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", suffix))!
    }
}

private struct Phase8AInjectedFailure: Error {}
