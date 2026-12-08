import Foundation
import SwiftData
import Testing
@testable import Marune

enum Phase6GTestSupport {
    static let now = Phase6BTestSupport.date(
        year: 2026,
        month: 8,
        day: 24,
        hour: 9
    )
    static let horizon = DateInterval(
        start: now,
        end: now.addingTimeInterval(7 * 86_400)
    )

    static func requiredProjectIntent(
        projectID: UUID
    ) throws -> PlanningIntentEvidence {
        .confirmed(try ConfirmedCommitmentIntent(
            commitmentSource: .project(projectID: projectID),
            policy: CommitmentPolicy(
                strength: .required,
                role: .focus,
                horizon: .until(horizon.end),
                allocationTarget: .none
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        ))
    }

    static func bind(
        _ proposal: PlanningProposal,
        scope: PlanningRevisionScope
    ) -> PlanningProposal {
        PlanningProposal(
            id: proposal.id,
            revision: proposal.revision,
            allocationPlanKey: proposal.allocationPlanKey,
            allocationPlan: proposal.allocationPlan,
            scheduleCandidates: proposal.scheduleCandidates,
            existingBlockChanges: proposal.existingBlockChanges,
            projectedState: proposal.projectedState,
            tradeoffs: proposal.tradeoffs,
            quality: proposal.quality,
            searchEvidence: proposal.searchEvidence,
            reasons: proposal.reasons,
            validation: proposal.validation,
            revisionScope: scope
        )
    }

    static func approval(
        for proposal: PlanningProposal,
        at date: Date = now.addingTimeInterval(600)
    ) -> PlanningApproval {
        PlanningApproval(
            proposalID: proposal.id,
            proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
            revision: proposal.revision,
            approvedAt: date
        )
    }
}

struct Phase6GPreparedContextBuilder: PlanningContextBuilding {
    let result: PlanningContextBuildResult

    func build(request _: PlanningRequest) async throws -> PlanningContextBuildResult {
        result
    }

    func build(scope _: PlanningRevisionScope) async throws -> PlanningContextBuildResult {
        result
    }
}

struct Phase6GFixedAllocationEngine: AllocationPolicyEvaluating {
    let outcome: AllocationPolicyOutcome

    func allocate(context _: PlanningContext) throws -> AllocationPolicyOutcome {
        outcome
    }
}

final class Phase6GPlacementSpy: SchedulePlacementEngineProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var invocationCount = 0
    let result: PlacementResult

    init(result: PlacementResult) {
        self.result = result
    }

    func place(
        plan _: AllocationPlan,
        in _: PlanningContext
    ) throws -> PlacementResult {
        lock.lock()
        invocationCount += 1
        lock.unlock()
        return result
    }

    func count() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return invocationCount
    }
}

struct Phase6GPlanMappedPlacementEngine: SchedulePlacementEngineProtocol {
    let results: [String: PlacementResult]

    func place(
        plan: AllocationPlan,
        in _: PlanningContext
    ) -> PlacementResult {
        results[PlacementIdentity.allocationPlanKey(plan)]
            ?? PlacementResult(
                candidates: [],
                failures: [.incompleteEvidence],
                searchEvidence: .none
            )
    }
}

@MainActor
final class Phase6GStoreFixture {
    enum ExistingKind {
        case systemMovable
        case userAdjustable
        case immutable
    }

    let persistence: PersistenceController
    let owner: ScheduleStoreActor
    let calendar = Phase6BTestSupport.calendar()
    let now = Phase6GTestSupport.now
    let horizon = Phase6GTestSupport.horizon
    let projectID = UUID(uuidString: "00000000-0000-0000-0000-000000006701")!
    let stepID = UUID(uuidString: "00000000-0000-0000-0000-000000006702")!
    let existingBlockID = UUID(uuidString: "00000000-0000-0000-0000-000000006703")!
    let availability: [PlanningTimeInterval]

    init(
        existing: ExistingKind? = nil,
        withLifeArea: Bool = true,
        beforeSave: ScheduleStoreActor.BeforeSaveHook? = nil
    ) throws {
        persistence = try PersistenceController.preview()
        owner = beforeSave == nil
            ? persistence.planningOwner
            : ScheduleStoreActor(
                modelContainer: persistence.container,
                beforeSave: beforeSave
            )
        availability = [try PlanningTimeInterval(
            start: now.addingTimeInterval(3_600),
            end: now.addingTimeInterval(12 * 3_600)
        )]

        let context = persistence.container.mainContext
        let lifeArea = withLifeArea
            ? LifeArea(name: "Fixture Area", createdAt: now.addingTimeInterval(-86_400))
            : nil
        let project = Project(
            id: projectID,
            title: "Fixture Project",
            deadline: horizon.end,
            status: .active,
            paceState: .frontline,
            lifeArea: lifeArea,
            createdAt: now.addingTimeInterval(-86_400)
        )
        let step = ProjectStep(
            id: stepID,
            title: "Fixture Step",
            status: .notStarted,
            estimatedMinutes: 60,
            project: project,
            createdAt: now.addingTimeInterval(-86_400)
        )
        if let lifeArea { context.insert(lifeArea) }
        context.insert(project)
        context.insert(step)
        if let existing {
            let block: ScheduledBlock
            switch existing {
            case .systemMovable:
                block = Self.existingBlock(
                    id: existingBlockID,
                    now: now,
                    approvalSource: .planningProposal,
                    constraint: .flexible,
                    isUserLocked: false
                )
            case .userAdjustable:
                block = Self.existingBlock(
                    id: existingBlockID,
                    now: now,
                    approvalSource: .directUser,
                    constraint: .flexible,
                    isUserLocked: false
                )
            case .immutable:
                block = Self.existingBlock(
                    id: existingBlockID,
                    now: now,
                    approvalSource: .directUser,
                    constraint: .hard,
                    isUserLocked: true
                )
            }
            context.insert(block)
        }
        try context.save()
    }

    var request: PlanningRequest {
        PlanningRequest(
            now: now,
            horizon: horizon,
            intentEvidence: [try! Phase6GTestSupport.requiredProjectIntent(
                projectID: projectID
            )]
        )
    }

    func contextBuilder() -> Phase6GStoreContextBuilder {
        Phase6GStoreContextBuilder(
            store: owner,
            calendar: calendar,
            availability: availability
        )
    }

    func built() async throws -> PlanningContextBuildResult {
        try await contextBuilder().build(request: request)
    }

    func proposal(
        move: ExistingBlockChange? = nil,
        forceValidBuilder: Bool = false
    ) async throws -> PlanningProposal {
        let built = try await built()
        let plan = try allocationPlan(in: built.context)
        let grant = try #require(plan.grants.first)
        let item = try #require(built.context.workGraph.item(id: grant.workItemID))
        let commitment = try #require(built.context.commitments.first {
            $0.id == item.commitmentID
        })
        let key = PlacementIdentity.allocationPlanKey(plan)
        let candidate = ScheduleCandidate(
            commitmentID: commitment.id,
            workItemID: item.id,
            allocationGrantKey: PlacementIdentity.grantKey(
                planKey: key,
                canonicalIndex: 0,
                grant: grant
            ),
            allocatedAmount: grant.amount,
            interval: try PlanningTimeInterval(
                start: now.addingTimeInterval(3_600),
                end: now.addingTimeInterval(7_200)
            ),
            tier: .required,
            reasons: grant.reasons
        )
        let changes = move.map { [$0] } ?? []
        let quality = PlacementQualityFacts(
            criticalWindowsConsumed: 0,
            remainingAlternativeWindows: 1,
            lowConfidenceTightPlacements: 0,
            tightReservePlacements: 0,
            existingBlockChangeCount: changes.count,
            changeCosts: ScheduleChangeCostCounts(
                low: changes.filter { $0.cost == .low }.count,
                medium: changes.filter { $0.cost == .medium }.count,
                high: changes.filter { $0.cost == .high }.count
            ),
            planExecutionFit: .evidenceUnavailable,
            continuity: .evidenceUnavailable
        )
        let draft = PlacementDraft(
            allocationPlanKey: key,
            allocationPlan: plan,
            scheduleCandidates: [candidate],
            existingBlockChanges: changes,
            quality: quality,
            searchEvidence: .none
        )
        let simulated = try ProposalSimulator().simulate(
            candidate: draft,
            in: built.context
        )
        let actualValidation = ProposalValidator().validate(
            candidate: simulated,
            in: built.context
        )
        let selectedValidation: ProposalValidationResult = forceValidBuilder
            ? .valid : actualValidation
        let value = try #require(PlanningProposalBuilder().build(
            from: simulated,
            validation: selectedValidation
        ))
        return Phase6GTestSupport.bind(value, scope: built.scope)
    }

    func allocationPlan(
        minutes: Int? = nil,
        in context: PlanningContext
    ) throws -> AllocationPlan {
        let item = try #require(context.workGraph.items.first {
            if case .projectStep(_, let id) = $0.source { return id == stepID }
            return false
        })
        let estimate = try #require(context.demandEstimates.first {
            $0.workItemID == item.id
        })
        let commitment = try #require(context.commitments.first {
            $0.id == item.commitmentID
        })
        let amount = try PlanningDuration(
            minutes: minutes ?? estimate.planningDuration.minutes
        )
        return AllocationPlan(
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
    }

    func moveChange() throws -> ExistingBlockChange {
        ExistingBlockChange(
            blockID: existingBlockID,
            before: try PlanningTimeInterval(
                start: now.addingTimeInterval(2 * 3_600),
                end: now.addingTimeInterval(3 * 3_600)
            ),
            after: try PlanningTimeInterval(
                start: now.addingTimeInterval(8 * 3_600),
                end: now.addingTimeInterval(9 * 3_600)
            ),
            cost: .low
        )
    }

    func freshContext() -> ModelContext {
        let context = ModelContext(persistence.container)
        context.autosaveEnabled = false
        return context
    }

    func scheduledBlocks() throws -> [ScheduledBlock] {
        try freshContext().fetch(FetchDescriptor<ScheduledBlock>())
    }

    private static func existingBlock(
        id: UUID,
        now: Date,
        approvalSource: ScheduleApprovalSource,
        constraint: ScheduleConstraint,
        isUserLocked: Bool
    ) -> ScheduledBlock {
        ScheduledBlock(
            id: id,
            title: "Existing",
            kind: .flexibleWork,
            planState: .planned,
            constraint: constraint,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: approvalSource,
            plannedStart: now.addingTimeInterval(2 * 3_600),
            plannedEnd: now.addingTimeInterval(3 * 3_600),
            estimatedMinutes: 60,
            isUserLocked: isUserLocked,
            blocksPlanning: true,
            approvedAt: now.addingTimeInterval(-3_600),
            createdAt: now.addingTimeInterval(-86_400)
        )
    }
}

struct Phase6GStoreContextBuilder: PlanningContextBuilding {
    let store: ScheduleStoreActor
    let calendar: Calendar
    let availability: [PlanningTimeInterval]

    func build(request: PlanningRequest) async throws -> PlanningContextBuildResult {
        let service = PlanningSnapshotService(sourceReader: store, calendar: calendar)
        let scope = try service.makeRevisionScope(
            now: request.now,
            horizon: request.horizon,
            intentEvidence: request.intentEvidence,
            entityLimit: request.entityLimit
        )
        return try await build(scope: scope)
    }

    func build(scope: PlanningRevisionScope) async throws -> PlanningContextBuildResult {
        let service = PlanningSnapshotService(sourceReader: store, calendar: calendar)
        let snapshot = try await service.makeSnapshot(scope: scope)
        let commitments = try CommitmentResolver(calendar: calendar).resolve(snapshot: snapshot)
        let graph = try WorkGraphResolver(calendar: calendar).resolve(
            snapshot: snapshot,
            commitments: commitments
        )
        let base = try ResourceModelBuilder().build(from: snapshot)
        let horizon = try PlanningTimeInterval(
            start: snapshot.horizon.start,
            end: snapshot.horizon.end
        )
        let facts = availability.map {
            ResourceWindowFact(interval: $0, kind: .allocatable)
        } + base.windows.map {
            ResourceWindowFact(interval: $0.interval, kind: $0.kind)
        }
        let resources = ResourceModel(
            horizon: horizon,
            windows: try ResourceWindowNormalizer.normalize(facts, within: horizon),
            existingBlocks: base.existingBlocks
        )
        let estimates = try DemandEstimator().estimate(
            workGraph: graph,
            snapshot: snapshot,
            commitments: commitments
        )
        let input = TimeStateEvaluationInput(
            snapshot: snapshot,
            commitments: commitments,
            workGraph: graph,
            resources: resources,
            demandEstimates: estimates
        )
        return PlanningContextBuildResult(
            scope: scope,
            snapshot: snapshot,
            context: try TimeStateEvaluator().makeContext(input)
        )
    }

    func currentRevision(scope: PlanningRevisionScope) async throws -> PlanningRevision {
        try await PlanningSnapshotService(
            sourceReader: store,
            calendar: calendar
        ).makeSnapshot(scope: scope).revision
    }
}

struct Phase6GInjectedFailure: Error, Sendable {}

actor Phase6GWriterSpy: Phase6PlanningAtomicWriting {
    private(set) var calls = 0
    private(set) var receivedPlans: [Phase6PlanningMutationPlan] = []
    let error: PlanningApplyError?

    init(error: PlanningApplyError? = nil) {
        self.error = error
    }

    func applyPhase6PlanningMutationPlan(
        _ plan: Phase6PlanningMutationPlan
    ) throws -> PlanningApplySuccess {
        calls += 1
        receivedPlans.append(plan)
        if let error { throw error }
        return PlanningApplySuccess(
            proposalID: plan.proposalID,
            previousRevision: plan.expectedRevision,
            newRevision: PlanningRevision(
                fingerprint: "phase6g-test-applied-revision"
            ),
            createdBlockIDs: [],
            movedBlockIDs: plan.moves.map(\.blockID),
            appliedAt: plan.approvedAt
        )
    }
}

actor Phase6GRacingWriter: Phase6PlanningAtomicWriting {
    let store: ScheduleStoreActor
    let now: Date

    init(store: ScheduleStoreActor, now: Date) {
        self.store = store
        self.now = now
    }

    func applyPhase6PlanningMutationPlan(
        _ plan: Phase6PlanningMutationPlan
    ) async throws -> PlanningApplySuccess {
        _ = try await store.createMaruneFixedBlock(
            ScheduleBlockDraft(
                title: "Concurrent Reality",
                plannedStart: now.addingTimeInterval(20 * 3_600),
                plannedEnd: now.addingTimeInterval(21 * 3_600)
            ),
            at: now.addingTimeInterval(120)
        )
        return try await store.applyPhase6PlanningMutationPlan(plan)
    }
}
