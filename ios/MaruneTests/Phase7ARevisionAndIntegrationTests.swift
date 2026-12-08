import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Phase 7A revision, UI boundary, restart, and apply integration")
struct Phase7ARevisionAndIntegrationTests {
    private static let now = Phase6GTestSupport.now
    private static let horizon = Phase6GTestSupport.horizon

    private enum RaceApplyOutcome: Equatable, Sendable {
        case applied
        case stale
        case failed
    }

    private enum RaceIntentOutcome: Equatable, Sendable {
        case applied
        case stale
        case failed
    }

    @Test("A19 semantic intent change changes the current PlanningRevision")
    func semanticChangeAdvancesRevision() async throws {
        let fixture = try BasicFixture()
        let first = try await fixture.snapshot()
        _ = try await fixture.store.apply(batch: try Self.batch([
            try Self.intent(
                source: .routine(routineID: fixture.routineID),
                target: .desired(try .occurrences(2))
            ),
        ]))
        let second = try await fixture.snapshot()
        #expect(first.revision != second.revision)

        _ = try await fixture.store.apply(batch: try Self.batch([
            try Self.intent(
                source: .routine(routineID: fixture.routineID),
                target: .desired(try .occurrences(3)),
                confirmedAt: Self.now.addingTimeInterval(60)
            ),
        ]))
        let third = try await fixture.snapshot()
        #expect(second.revision != third.revision)
    }

    @Test("A20-A21 audit metadata and row UUID are excluded from semantic revision")
    func auditAndRowIdentityAreRevisionNeutral() async throws {
        let stableProjectID = UUID(uuidString: "00000000-0000-0000-0000-000000007a20")!
        let first = try MetadataFixture(
            projectID: stableProjectID,
            rowID: UUID(uuidString: "00000000-0000-0000-0000-000000007a21")!,
            origin: .iruConfirmed,
            confirmedAt: Self.now.addingTimeInterval(-3_600)
        )
        let second = try MetadataFixture(
            projectID: stableProjectID,
            rowID: UUID(uuidString: "00000000-0000-0000-0000-000000007a22")!,
            origin: .structuredUI,
            confirmedAt: Self.now.addingTimeInterval(-60)
        )
        let firstSnapshot = try await first.snapshot()
        let secondSnapshot = try await second.snapshot()
        #expect(firstSnapshot.intentInputs == secondSnapshot.intentInputs)
        #expect(firstSnapshot.revision == secondSnapshot.revision)
    }

    @Test("A22 unconfirmed Iru draft persists nothing")
    func unconfirmedDraftIsWriteZero() throws {
        let fixture = try BasicFixture()
        _ = try IruIntentDraft(
            originalText: "이번 주 루틴 두 번 정도",
            items: [IruIntentDraftItem(
                source: .routine(routineID: fixture.routineID),
                title: "Routine",
                policy: CommitmentPolicy(
                    strength: .intended,
                    role: .maintain,
                    horizon: .weekly,
                    allocationTarget: .desired(try .occurrences(2))
                )
            )]
        )
        #expect(try fixture.context().fetchCount(
            FetchDescriptor<ConfirmedPlanningIntent>()
        ) == 0)
    }

    @Test("A23 Iru contracts have no persistence authority")
    func iruHasNoPersistenceAuthority() throws {
        let root = #filePath.replacingOccurrences(
            of: "MaruneTests/Phase7ARevisionAndIntegrationTests.swift",
            with: "Marune/AppCore/Planning/Iru"
        )
        let files = try FileManager.default.contentsOfDirectory(atPath: root)
            .filter { $0.hasSuffix(".swift") }
        let source = try files.map {
            try String(contentsOfFile: root + "/" + $0, encoding: .utf8)
        }.joined(separator: "\n")
        #expect(!source.contains("ConfirmedPlanningIntentStoring"))
        #expect(!source.contains("IntentConfirmationService"))
        #expect(!source.contains("ScheduleStoreActor"))
        #expect(!source.contains("PlanningApplyService"))
        #expect(!source.contains("ModelContext"))
    }

    @Test("A24-A25 explicit confirmation uses the service and creates intent records only")
    func explicitConfirmationBoundary() async throws {
        let fixture = try BasicFixture()
        let service = IntentConfirmationService(store: fixture.store)
        let confirmed = try IruIntentConfirmation().confirm(
            IruIntentDraft(
                originalText: "이번 주 루틴 두 번",
                items: [IruIntentDraftItem(
                    source: .routine(routineID: fixture.routineID),
                    title: "Routine",
                    policy: CommitmentPolicy(
                        strength: .intended,
                        role: .maintain,
                        horizon: .weekly,
                        allocationTarget: .desired(try .occurrences(2))
                    )
                )]
            ),
            horizon: Self.horizon
        )
        let snapshotService = PlanningSnapshotService(
            sourceReader: fixture.store,
            calendar: Phase6BTestSupport.calendar()
        )
        let scope = try snapshotService.makeRevisionScope(
            now: Self.now,
            horizon: Self.horizon
        )
        let revision = try await snapshotService.makeSnapshot(scope: scope).revision
        let result = try await service.confirm(draft: ConfirmedIntentConfirmationDraft(
            intents: confirmed,
            origin: .iruConfirmed,
            confirmedAt: Self.now,
            basedOnRevision: revision,
            revisionScope: scope
        ))
        #expect(result.inserted == 1)
        let context = fixture.context()
        #expect(try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<RoutineOccurrence>()) == 0)
    }

    @Test("A26 app restart preserves persisted weekly direction")
    func restartPreservesIntent() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarunePhase7ARestart-\(UUID().uuidString)", isDirectory: true)
        let storeURL = directory.appendingPathComponent("Marune.store")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let routineID = UUID(uuidString: "00000000-0000-0000-0000-000000007a26")!

        do {
            let persistence = try PersistenceController.temporaryDisk(at: storeURL)
            let context = persistence.container.mainContext
            context.insert(Routine(
                id: routineID,
                title: "Restart Routine",
                paceState: .maintenance,
                normalMinutes: 30,
                reducedMinutes: 20,
                minimumMinutes: 10,
                targetOccurrencesPerWeek: 4,
                createdAt: Self.now.addingTimeInterval(-86_400)
            ))
            try context.save()
            _ = try await persistence.planningOwner.apply(batch: try Self.batch([
                try Self.intent(
                    source: .routine(routineID: routineID),
                    target: .desired(try .occurrences(2))
                ),
            ]))
        }

        let reopened = try PersistenceController.temporaryDisk(at: storeURL)
        let snapshot = try await PlanningSnapshotService(
            sourceReader: reopened.planningOwner,
            calendar: Phase6BTestSupport.calendar()
        ).makeSnapshot(now: Self.now, horizon: Self.horizon)
        #expect(snapshot.intentInputs.first?.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(2)
        ))
        #expect(try ModelContext(reopened.container).fetchCount(
            FetchDescriptor<ConfirmedPlanningIntent>()
        ) == 1)
    }

    @Test("A27 current bounded override falls back to persistent intent in the next horizon")
    func nextHorizonFallback() async throws {
        let fixture = try BasicFixture()
        let currentRange = DateInterval(
            start: Self.now,
            end: Self.now.addingTimeInterval(2 * 86_400)
        )
        _ = try await fixture.store.apply(batch: try Self.batch([
            try Self.intent(
                source: .routine(routineID: fixture.routineID),
                target: .desired(try .occurrences(3))
            ),
            try Self.intent(
                source: .routine(routineID: fixture.routineID),
                scope: .horizonOverride(currentRange),
                target: .desired(try .occurrences(2))
            ),
        ]))
        let currentResolved = try await fixture.resolved(now: Self.now, horizon: Self.horizon)
        #expect(currentResolved.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(2)
        ))

        let nextNow = currentRange.end.addingTimeInterval(60)
        let nextResolved = try await fixture.resolved(
            now: nextNow,
            horizon: DateInterval(
                start: nextNow,
                end: nextNow.addingTimeInterval(7 * 86_400)
            )
        )
        // Back to the default: the stored row's level and the routine's own weekly target (step 1).
        #expect(nextResolved.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(4)
        ))
    }

    @Test("A28 planning snapshot and resolver consume persisted intent with no transient evidence")
    func persistedIntentOnly() async throws {
        let fixture = try BasicFixture()
        _ = try await fixture.store.apply(batch: try Self.batch([
            try Self.intent(
                source: .routine(routineID: fixture.routineID),
                target: .desired(try .occurrences(2))
            ),
        ]))
        let snapshot = try await fixture.snapshot()
        #expect(snapshot.intentInputs.count == 1)
        let resolved = try await fixture.resolved()
        #expect(resolved.intentSource == .explicitPersistent)
        // A stored count no longer sets a routine's amount; its own weekly target does (step 1).
        #expect(resolved.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(4)
        ))
    }

    @Test("A34 semantic intent confirmation makes an existing proposal stale")
    func proposalStalesAfterSemanticIntentChange() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        _ = try await fixture.owner.apply(batch: try Self.batch([
            try Self.boundedRequiredProjectIntent(projectID: fixture.projectID),
        ]))
        do {
            _ = try await Self.applyService(fixture).apply(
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
        let context = fixture.freshContext()
        #expect(try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
    }

    @Test("A35 no-op reconfirmation is revision-neutral and does not stale the proposal")
    func noOpDoesNotStaleProposal() async throws {
        let fixture = try Phase6GStoreFixture()
        let first = try Self.boundedRequiredProjectIntent(projectID: fixture.projectID)
        _ = try await fixture.owner.apply(batch: try Self.batch([first]))
        let proposal = try await fixture.proposal()
        let noOp = try await fixture.owner.apply(batch: try Self.batch([
            try Self.boundedRequiredProjectIntent(
                projectID: fixture.projectID,
                origin: .structuredUI,
                confirmedAt: Self.now.addingTimeInterval(60)
            ),
        ]))
        #expect(!noOp.semanticChangeOccurred)

        let result = try await Self.applyService(fixture).apply(
            proposal: proposal,
            approval: Phase6GTestSupport.approval(for: proposal)
        )
        guard case .applied = result else {
            Issue.record("Expected apply after semantic no-op")
            return
        }
        let context = fixture.freshContext()
        #expect(try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 1)
    }

    @Test("A36 intent confirmation and proposal apply serialize to one of two safe outcomes")
    func intentAndApplyRaceIsSerialized() async throws {
        let fixture = try Phase6GStoreFixture()
        let proposal = try await fixture.proposal()
        let approval = Phase6GTestSupport.approval(for: proposal)
        let service = Self.applyService(fixture)
        let value = try Self.boundedRequiredProjectIntent(projectID: fixture.projectID)
        let scope = try #require(proposal.revisionScope)
        let draft = try ConfirmedIntentConfirmationDraft(
            intents: [value.intent],
            origin: .iruConfirmed,
            confirmedAt: Self.now,
            basedOnRevision: proposal.revision,
            revisionScope: scope
        )

        async let applyOutcome = Self.captureApply(
            service: service,
            proposal: proposal,
            approval: approval
        )
        async let intentOutcome = Self.captureIntent(
            service: IntentConfirmationService(store: fixture.owner),
            draft: draft
        )
        let (apply, intent) = await (applyOutcome, intentOutcome)

        #expect((apply == .applied) != (intent == .applied))
        #expect(apply == .applied || apply == .stale)
        #expect(intent == .applied || intent == .stale)
        let context = fixture.freshContext()
        let blockCount = try context.fetchCount(FetchDescriptor<ScheduledBlock>())
        let detailCount = try context.fetchCount(FetchDescriptor<ProjectWorkBlock>())
        #expect(blockCount == detailCount)
        let intentCount = try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>())
        #expect(blockCount + intentCount == 1)
    }

    @MainActor
    private struct BasicFixture {
        let persistence: PersistenceController
        let store: ScheduleStoreActor
        let projectID: UUID
        let routineID: UUID

        init() throws {
            persistence = try PersistenceController.preview()
            store = persistence.planningOwner
            let context = persistence.container.mainContext
            let project = Project(
                title: "Revision Project",
                deadline: Phase7ARevisionAndIntegrationTests.horizon.end,
                status: .active,
                paceState: .frontline,
                createdAt: Phase7ARevisionAndIntegrationTests.now.addingTimeInterval(-86_400)
            )
            let step = ProjectStep(
                title: "Revision Step",
                status: .notStarted,
                estimatedMinutes: 60,
                project: project,
                createdAt: Phase7ARevisionAndIntegrationTests.now.addingTimeInterval(-86_400)
            )
            let routine = Routine(
                title: "Revision Routine",
                paceState: .maintenance,
                normalMinutes: 30,
                reducedMinutes: 20,
                minimumMinutes: 10,
                targetOccurrencesPerWeek: 4,
                createdAt: Phase7ARevisionAndIntegrationTests.now.addingTimeInterval(-86_400)
            )
            context.insert(project)
            context.insert(step)
            context.insert(routine)
            try context.save()
            projectID = project.id
            routineID = routine.id
        }

        func context() -> ModelContext {
            let value = ModelContext(persistence.container)
            value.autosaveEnabled = false
            return value
        }

        func snapshot(
            now: Date = Phase7ARevisionAndIntegrationTests.now,
            horizon: DateInterval = Phase7ARevisionAndIntegrationTests.horizon
        ) async throws -> PlanningSnapshot {
            try await PlanningSnapshotService(
                sourceReader: store,
                calendar: Phase6BTestSupport.calendar()
            ).makeSnapshot(now: now, horizon: horizon)
        }

        func resolved(
            now: Date = Phase7ARevisionAndIntegrationTests.now,
            horizon: DateInterval = Phase7ARevisionAndIntegrationTests.horizon
        ) async throws -> ResolvedCommitment {
            let snapshot = try await snapshot(now: now, horizon: horizon)
            return try #require(CommitmentResolver(
                calendar: Phase6BTestSupport.calendar()
            ).resolve(snapshot: snapshot).first {
                $0.source == .routine(routineID: routineID)
            })
        }
    }

    @MainActor
    private struct MetadataFixture {
        let persistence: PersistenceController

        init(
            projectID: UUID,
            rowID: UUID,
            origin: ConfirmedPlanningIntentOrigin,
            confirmedAt: Date
        ) throws {
            persistence = try PersistenceController.preview()
            let context = persistence.container.mainContext
            let project = Project(
                id: projectID,
                title: "Same Project",
                deadline: Phase7ARevisionAndIntegrationTests.horizon.end,
                status: .active,
                paceState: .frontline,
                createdAt: Phase7ARevisionAndIntegrationTests.now.addingTimeInterval(-86_400)
            )
            let step = ProjectStep(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000007a23")!,
                title: "Same Step",
                status: .notStarted,
                estimatedMinutes: 60,
                project: project,
                createdAt: Phase7ARevisionAndIntegrationTests.now.addingTimeInterval(-86_400)
            )
            let row = ConfirmedPlanningIntent(
                id: rowID,
                sourceKindRaw: ConfirmedPlanningIntentSourceKind.project.rawValue,
                sourceStableID: projectID,
                scopeRaw: ConfirmedPlanningIntentScopeKind.persistent.rawValue,
                strengthRaw: CommitmentStrength.intended.rawValue,
                roleRaw: CommitmentRole.focus.rawValue,
                targetModeRaw: ConfirmedPlanningIntentTargetMode.desired.rawValue,
                targetUnitRaw: ConfirmedPlanningIntentTargetUnit.duration.rawValue,
                desiredValue: 120,
                targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue,
                confirmationOriginRaw: origin.rawValue,
                confirmedAt: confirmedAt,
                createdAt: confirmedAt.addingTimeInterval(-60),
                updatedAt: confirmedAt
            )
            context.insert(project)
            context.insert(step)
            context.insert(row)
            try context.save()
        }

        func snapshot() async throws -> PlanningSnapshot {
            try await PlanningSnapshotService(
                sourceReader: persistence.planningOwner,
                calendar: Phase6BTestSupport.calendar()
            ).makeSnapshot(
                now: Phase7ARevisionAndIntegrationTests.now,
                horizon: Phase7ARevisionAndIntegrationTests.horizon
            )
        }
    }

    private static func intent(
        source: CommitmentSource,
        scope: CommitmentIntentScope = .persistent,
        target: AllocationTargetIntent,
        confirmedAt: Date = Self.now
    ) throws -> ValidatedConfirmedIntent {
        try ValidatedConfirmedIntent(
            intent: ConfirmedCommitmentIntent(
                commitmentSource: source,
                policy: CommitmentPolicy(
                    strength: .intended,
                    role: .maintain,
                    horizon: .weekly,
                    allocationTarget: target
                ),
                intentSource: scope == .persistent ? .explicitPersistent : .horizonOverride,
                scope: scope
            ),
            confirmationOrigin: .iruConfirmed,
            confirmedAt: confirmedAt
        )
    }

    private static func boundedRequiredProjectIntent(
        projectID: UUID,
        origin: ConfirmedPlanningIntentOrigin = .iruConfirmed,
        confirmedAt: Date = Self.now
    ) throws -> ValidatedConfirmedIntent {
        try ValidatedConfirmedIntent(
            intent: ConfirmedCommitmentIntent(
                commitmentSource: .project(projectID: projectID),
                policy: CommitmentPolicy(
                    strength: .required,
                    role: .focus,
                    horizon: .until(Self.horizon.end),
                    allocationTarget: .none
                ),
                intentSource: .horizonOverride,
                scope: .horizonOverride(Self.horizon)
            ),
            confirmationOrigin: origin,
            confirmedAt: confirmedAt
        )
    }

    private static func batch(
        _ values: [ValidatedConfirmedIntent]
    ) throws -> ConfirmedIntentMutationBatch {
        try ConfirmedIntentMutationBatch(mutations: values.map {
            .upsert($0)
        })
    }

    private static func applyService(
        _ fixture: Phase6GStoreFixture
    ) -> PlanningApplyService {
        PlanningApplyService(
            contextBuilder: fixture.contextBuilder(),
            writer: fixture.owner
        )
    }

    private static func captureApply(
        service: PlanningApplyService,
        proposal: PlanningProposal,
        approval: PlanningApproval
    ) async -> RaceApplyOutcome {
        do {
            _ = try await service.apply(proposal: proposal, approval: approval)
            return .applied
        } catch let error as PlanningApplyError {
            if case .staleProposal = error { return .stale }
            return .failed
        } catch {
            return .failed
        }
    }

    private static func captureIntent(
        service: IntentConfirmationService,
        draft: ConfirmedIntentConfirmationDraft
    ) async -> RaceIntentOutcome {
        do {
            _ = try await service.confirm(draft: draft)
            return .applied
        } catch let error as ConfirmedIntentStoreError {
            if case .stale = error { return .stale }
            return .failed
        } catch {
            return .failed
        }
    }
}
