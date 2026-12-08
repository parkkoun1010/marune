import Foundation
import Testing
@testable import Marune

@Suite("Phase 7E feedback presentation contracts")
struct Phase7EFeedbackPresentationTests {
    @Test("E1-E4 none/refresh are quiet while material outcomes surface one card")
    func routing() throws {
        let support = try Phase7ETestSupport()
        let mapper = ExecutionFeedbackPresentationMapper()

        #expect(try mapper.map(
            support.cycle(reasons: [], disposition: .noAction),
            trigger: .commandScreenEntered
        ) == .quiet)
        #expect(try mapper.map(
            support.cycle(
                reasons: [.executionObservedWithoutPlanningImpact(blockID: support.blockID)],
                disposition: .noAction
            ),
            trigger: .executionFinalized
        ) == .quiet)

        let suggested = try mapper.map(
            support.cycle(
                reasons: [.targetCoverageLost(commitmentID: support.commitmentID)],
                disposition: .planningOutcome(support.proposalOutcome)
            ),
            trigger: .executionFinalized
        )
        guard case .suggestionAvailable(let suggestedCard) = suggested else {
            Issue.record("Expected suggestion card")
            return
        }
        #expect(suggestedCard.reviewEntry.outcome == support.proposalOutcome)
        #expect(suggestedCard.reviewEntry.triggerReasons.count == 1)

        let required = try mapper.map(
            support.cycle(
                reasons: [.requiredWorkInfeasible(
                    commitmentID: support.commitmentID,
                    blockID: support.blockID
                )],
                disposition: .planningOutcome(support.proposalOutcome)
            ),
            trigger: .scheduleChanged
        )
        guard case .replanRequired = required else {
            Issue.record("Expected required card")
            return
        }
    }

    @Test("E5-E6 clarification and ongoing execution dominate proposals")
    func blockingStates() throws {
        let support = try Phase7ETestSupport()
        let clarification = ExecutionClarificationNeed(
            scheduledBlockID: support.blockID,
            commitmentID: support.commitmentID,
            kind: .outcomeRequired
        )
        let clarificationState = try ExecutionFeedbackPresentationMapper().map(
            support.cycle(
                reasons: [.executionOutcomeConfirmationRequired(
                    blockID: support.blockID,
                    commitmentID: support.commitmentID
                )],
                disposition: .clarificationRequired([clarification]),
                observations: [support.observation()]
            ),
            trigger: .commandScreenEntered
        )
        guard case .clarificationRequired(let presentation) = clarificationState else {
            Issue.record("Expected clarification")
            return
        }
        #expect(presentation.selection.need == clarification)

        let deferred = try ExecutionFeedbackPresentationMapper().map(
            support.cycle(
                reasons: [.ongoingExecutionConflict(
                    ongoingBlockID: support.blockID,
                    futureBlockID: support.otherBlockID,
                    commitmentID: support.commitmentID
                )],
                disposition: .planningDeferred(.ongoingExecutionActive(
                    scheduledBlockIDs: [support.blockID]
                ))
            ),
            trigger: .ongoingExecutionEnded
        )
        guard case .planningDeferred(let value) = deferred else {
            Issue.record("Expected deferred")
            return
        }
        #expect(value.scheduledBlockIDs == [support.blockID])
    }

    @Test("E7-E9 no-material visibility follows trigger and resolution remains typed")
    func noMaterialAndResolution() throws {
        let support = try Phase7ETestSupport()
        let mapper = ExecutionFeedbackPresentationMapper()
        let noMaterial = support.cycle(
            reasons: [.targetCoverageLost(commitmentID: support.commitmentID)],
            disposition: .noMaterialChange
        )
        #expect(try mapper.map(noMaterial, trigger: .executionFinalized) == .quiet)
        #expect(try mapper.map(noMaterial, trigger: .userRequestedRefresh) == .noMaterialChange)

        let resolution = try mapper.map(
            support.cycle(
                reasons: [.targetCoverageLost(commitmentID: support.commitmentID)],
                disposition: .planningOutcome(.resolutionRequired([
                    ResolutionOption(id: "need-choice", kind: .resolvePlacementConflict),
                ]))
            ),
            trigger: .executionCorrected
        )
        guard case .suggestionAvailable(let value) = resolution,
              case .resolutionRequired = value.reviewEntry.outcome else {
            Issue.record("Expected existing resolution outcome")
            return
        }
        #expect(value.actionTitle == "할 수 있는 일 보기")
        #expect(value.detail == "지금 조건으로는 계획을 만들지 못했어요.")
    }

    @Test("A minimum nothing can be added to stays quiet even when the user asks")
    func unplaceableMinimumIsQuiet() throws {
        let support = try Phase7ETestSupport()
        let mapper = ExecutionFeedbackPresentationMapper()
        let unplaceable = support.cycle(
            reasons: [.minimumCoverageLost(
                commitmentID: support.commitmentID,
                feasibility: .infeasible
            )],
            disposition: .minimumCoverageUnplaceable
        )
        #expect(try mapper.map(unplaceable, trigger: .intentConfirmed) == .quiet)
        #expect(try mapper.map(unplaceable, trigger: .userRequestedRefresh) == .quiet)
    }

    @Test("E13-E16 reasons stay separate, ambiguity remains, and one clarification is canonical")
    func semanticBoundaries() throws {
        let support = try Phase7ETestSupport()
        let ambiguous = try support.ambiguousOutcome()
        let state = try ExecutionFeedbackPresentationMapper().map(
            support.cycle(
                reasons: [.targetCoverageLost(commitmentID: support.commitmentID)],
                disposition: .planningOutcome(ambiguous)
            ),
            trigger: .externalSnapshotRefreshed
        )
        guard case .suggestionAvailable(let value) = state,
              case .proposals(let set) = value.reviewEntry.outcome else {
            Issue.record("Expected ambiguous proposal entry")
            return
        }
        #expect(set.primary == nil)
        #expect(set.ambiguity != nil)
        #expect(value.reviewEntry.triggerReasons.count == 1)
        #expect(value.reviewEntry.outcome == ambiguous)

        let later = support.otherBlockID
        let selected = try ExecutionClarificationSelector().select(
            from: [
                ExecutionClarificationNeed(
                    scheduledBlockID: later,
                    commitmentID: support.commitmentID,
                    kind: .outcomeRequired
                ),
                ExecutionClarificationNeed(
                    scheduledBlockID: support.blockID,
                    commitmentID: support.commitmentID,
                    kind: .outcomeRequired
                ),
            ],
            evaluation: support.evaluation(
                reasons: [.executionOutcomeConfirmationRequired(
                    blockID: support.blockID,
                    commitmentID: support.commitmentID
                )],
                disposition: .clarificationRequired([]),
                observations: [support.observation(), support.observation(blockID: later, hour: 0)]
            )
        )
        #expect(selected?.need.scheduledBlockID == support.blockID)
    }

    @Test("E34-E35 presentation identity dedupes semantics without replacing fresh evidence")
    func semanticIdentityAndFreshEvidence() throws {
        let support = try Phase7ETestSupport()
        let first = support.evaluation(
            reasons: [.targetCoverageLost(commitmentID: support.commitmentID)],
            disposition: .planningOutcome(support.proposalOutcome)
        )
        let secondSupport = try Phase7ETestSupport(revision: "phase7e-R21")
        let second = secondSupport.evaluation(
            reasons: [.targetCoverageLost(commitmentID: secondSupport.commitmentID)],
            disposition: .planningOutcome(secondSupport.proposalOutcome)
        )
        let mapper = ExecutionFeedbackPresentationMapper()
        #expect(mapper.identity(for: first) == mapper.identity(for: second))

        let firstState = try mapper.map(
            PlanningCommandExecutionFeedbackCycle(evaluation: first, reality: support.reality),
            trigger: .executionFinalized
        )
        let secondState = try mapper.map(
            PlanningCommandExecutionFeedbackCycle(
                evaluation: second,
                reality: secondSupport.reality
            ),
            trigger: .executionFinalized
        )
        #expect(firstState != secondState)
    }
}

@MainActor
@Suite("Phase 7E feedback coordinator consent and freshness")
struct Phase7EFeedbackCoordinatorTests {
    @Test("Only a future schedule conflict surfaces the Direct Add plan-adjustment need")
    func directAddPlanAdjustmentNeedRequiresConflictReason() async throws {
        let support = try Phase7ETestSupport()
        let conflictSource = Phase7EFeedbackSource(
            evaluations: [support.conflictCycle()]
        )
        let conflictCoordinator = support.coordinator(source: conflictSource)
        conflictCoordinator.refreshPlanAdjustmentNeed()
        await conflictCoordinator.waitForCurrentOperation()

        #expect(conflictCoordinator.hasPlanAdjustmentNeed)

        let unrelatedSource = Phase7EFeedbackSource(
            evaluations: [support.requiredCycle()]
        )
        let unrelatedCoordinator = support.coordinator(source: unrelatedSource)
        unrelatedCoordinator.refreshPlanAdjustmentNeed()
        await unrelatedCoordinator.waitForCurrentOperation()

        guard case .replanRequired = unrelatedCoordinator.state else {
            Issue.record("Expected the unrelated Phase 7 need to remain available")
            return
        }
        #expect(!unrelatedCoordinator.hasPlanAdjustmentNeed)
    }

    @Test("A persisted plan conflict refreshes with scheduleChanged before opening a fresh review")
    func freshPlanAdjustmentReview() async throws {
        let support = try Phase7ETestSupport()
        let source = Phase7EFeedbackSource(
            evaluations: [support.conflictCycle()]
        )
        let coordinator = support.coordinator(source: source)

        let entry = await coordinator.openFreshPlanAdjustmentReview()

        #expect(entry?.assessment.level == .replanRequired)
        #expect(entry?.outcome == support.proposalOutcome)
        let requests = await source.requests()
        #expect(requests.map(\.triggerSource) == [.scheduleChanged])
        #expect(requests.first?.planningRequest.capacityAuthority == .userRequestedCandidateTime)
        #expect(await source.confirmationCount == 0)
    }

    @Test("A fresh Direct Add review suppresses an unrelated actionable need and writes nothing")
    func unrelatedFreshPlanAdjustmentReviewIsSuppressed() async throws {
        let support = try Phase7ETestSupport()
        let source = Phase7EFeedbackSource(
            evaluations: [support.requiredCycle()]
        )
        let coordinator = support.coordinator(source: source)

        let entry = await coordinator.openFreshPlanAdjustmentReview()

        #expect(entry == nil)
        guard case .replanRequired = coordinator.state else {
            Issue.record("The unrelated Phase 7 need must remain available to its existing path")
            return
        }
        #expect(await source.evaluationCount == 1)
        #expect(await source.confirmationCount == 0)
    }

    @Test("A fresh conflict keeps the Direct Add route through outcome clarification and duration input")
    func mixedConflictClarificationRoutesToItsRealPrerequisite() async throws {
        let support = try Phase7ETestSupport()
        let source = Phase7EFeedbackSource(
            evaluations: [support.conflictClarificationCycle()]
        )
        let coordinator = support.coordinator(source: source)

        let destination = await coordinator.openFreshPlanAdjustmentDestination()

        guard case .prerequisite(let prerequisite) = destination,
              case .clarificationRequired = prerequisite.state else {
            Issue.record("Expected the real clarification state to remain routable")
            return
        }
        #expect(prerequisite.session == support.conflictClarificationCycle().session)
        #expect(coordinator.hasPlanAdjustmentNeed)
        coordinator.chooseOutcome(.partial)
        guard case .durationRequired = coordinator.state else {
            Issue.record("Expected the existing duration prerequisite")
            return
        }
        #expect(coordinator.hasPlanAdjustmentNeed)
        #expect(await source.confirmationCount == 0)
    }

    @Test("Resolving a mixed clarification preserves the fresh plan-adjustment authority")
    func resolvedMixedClarificationReturnsToExactConflictProposalPath() async throws {
        let support = try Phase7ETestSupport()
        let source = Phase7EFeedbackSource(
            evaluations: [
                support.conflictClarificationCycle(),
                support.conflictCycle(),
            ]
        )
        let coordinator = support.coordinator(source: source)

        guard case .prerequisite = await coordinator.openFreshPlanAdjustmentDestination() else {
            Issue.record("Expected the mixed clarification prerequisite")
            return
        }
        coordinator.chooseOutcome(.notDone)
        await coordinator.waitForCurrentOperation()

        guard case .replanRequired = coordinator.state else {
            Issue.record("Expected the fresh conflict Proposal after confirmation")
            return
        }
        #expect(coordinator.hasPlanAdjustmentNeed)
        let requests = await source.requests()
        #expect(requests.map(\.triggerSource) == [.scheduleChanged, .executionFinalized])
        #expect(requests.allSatisfy {
            $0.planningRequest.capacityAuthority == .userRequestedCandidateTime
        })
        #expect(await source.confirmationCount == 1)
    }

    @Test("A fresh conflict keeps the Direct Add route while ongoing execution defers planning")
    func mixedConflictOngoingDeferralRoutesToItsRealPrerequisite() async throws {
        let support = try Phase7ETestSupport()
        let source = Phase7EFeedbackSource(
            evaluations: [support.conflictDeferredCycle()]
        )
        let coordinator = support.coordinator(source: source)

        let destination = await coordinator.openFreshPlanAdjustmentDestination()

        guard case .prerequisite(let prerequisite) = destination,
              case .planningDeferred = prerequisite.state else {
            Issue.record("Expected the real ongoing deferral to remain routable")
            return
        }
        #expect(prerequisite.session == support.conflictDeferredCycle().session)
        #expect(coordinator.hasPlanAdjustmentNeed)
        #expect(await source.confirmationCount == 0)
    }

    @Test("Clarification without a future conflict does not surface the Direct Add route")
    func nonConflictClarificationIsNotAPlanAdjustmentDestination() async throws {
        let support = try Phase7ETestSupport()
        let source = Phase7EFeedbackSource(
            evaluations: [support.clarificationCycle()]
        )
        let coordinator = support.coordinator(source: source)

        #expect(await coordinator.openFreshPlanAdjustmentDestination() == nil)
        guard case .clarificationRequired = coordinator.state else {
            Issue.record("Expected the existing clarification state to remain available")
            return
        }
        #expect(!coordinator.hasPlanAdjustmentNeed)
        #expect(await source.confirmationCount == 0)
    }

    @Test("Ongoing deferral without a future conflict does not surface the Direct Add route")
    func nonConflictOngoingDeferralIsNotAPlanAdjustmentDestination() async throws {
        let support = try Phase7ETestSupport()
        let source = Phase7EFeedbackSource(
            evaluations: [support.deferredCycle()]
        )
        let coordinator = support.coordinator(source: source)

        #expect(await coordinator.openFreshPlanAdjustmentDestination() == nil)
        guard case .planningDeferred = coordinator.state else {
            Issue.record("Expected the existing ongoing deferral to remain available")
            return
        }
        #expect(!coordinator.hasPlanAdjustmentNeed)
        #expect(await source.confirmationCount == 0)
    }

    @Test("A stale fresh plan-adjustment review returns no proposal entry and writes nothing")
    func staleFreshPlanAdjustmentReview() async throws {
        let support = try Phase7ETestSupport()
        let source = Phase7EFeedbackSource(
            evaluations: [support.conflictCycle(), support.quietCycle()],
            current: false
        )
        let coordinator = support.coordinator(source: source)

        #expect(await coordinator.openFreshPlanAdjustmentReview() == nil)
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.state == .quiet)
        #expect(await source.evaluationCount == 2)
        #expect(await source.confirmationCount == 0)
    }

    @Test("E20-E21 completed and partial without evidence require explicit duration")
    func durationInput() async throws {
        for outcome in [ConfirmedExecutionOutcome.completed, .partial] {
            let support = try Phase7ETestSupport()
            let source = Phase7EFeedbackSource(
                evaluations: [support.clarificationCycle()]
            )
            let coordinator = support.coordinator(source: source)
            coordinator.refresh(trigger: .commandScreenEntered)
            await coordinator.waitForCurrentOperation()
            coordinator.chooseOutcome(outcome)
            guard case .durationRequired(let value) = coordinator.state else {
                Issue.record("Expected duration input")
                continue
            }
            #expect(value.outcome == outcome)
            #expect(await source.confirmationCount == 0)
        }
    }

    @Test("E24 and E27 later writes nothing and repeated tap is single-flight")
    func laterAndDoubleTap() async throws {
        let support = try Phase7ETestSupport()
        let source = Phase7EFeedbackSource(
            evaluations: [
                support.clarificationCycle(),
                support.clarificationCycle(),
                support.quietCycle(),
            ],
            confirmationDelay: .milliseconds(150)
        )
        let coordinator = support.coordinator(source: source)
        coordinator.refresh(trigger: .commandScreenEntered)
        await coordinator.waitForCurrentOperation()
        coordinator.answerLater()
        #expect(coordinator.state == .quiet)
        #expect(await source.confirmationCount == 0)

        coordinator.refresh(trigger: .commandScreenEntered)
        await coordinator.waitForCurrentOperation()
        coordinator.chooseOutcome(.notDone)
        coordinator.chooseOutcome(.notDone)
        await coordinator.waitForCurrentOperation()
        #expect(await source.confirmationCount == 1)
    }

    @Test("E25 successful answer discards clarification and runs a fresh cycle")
    func answerRefreshes() async throws {
        let support = try Phase7ETestSupport()
        let source = Phase7EFeedbackSource(
            evaluations: [support.clarificationCycle(), support.suggestedCycle()]
        )
        let coordinator = support.coordinator(source: source)
        coordinator.refresh(trigger: .commandScreenEntered)
        await coordinator.waitForCurrentOperation()
        coordinator.chooseOutcome(.notDone)
        await coordinator.waitForCurrentOperation()
        guard case .suggestionAvailable = coordinator.state else {
            Issue.record("Expected fresh suggestion")
            return
        }
        #expect(await source.evaluationCount == 2)
        #expect(await source.confirmationCount == 1)
    }

    @Test("E12/E43 stale card never returns the old review")
    func staleReview() async throws {
        let support = try Phase7ETestSupport()
        let source = Phase7EFeedbackSource(
            evaluations: [support.suggestedCycle(), support.quietCycle()],
            current: false
        )
        let coordinator = support.coordinator(source: source)
        coordinator.refresh(trigger: .executionFinalized)
        await coordinator.waitForCurrentOperation()
        #expect(await coordinator.openReview() == nil)
        await coordinator.waitForCurrentOperation()
        #expect(coordinator.state == .quiet)
    }

    @Test("E23/E44 conflict stays fail-closed on the correction route")
    func correctionRoute() async throws {
        let support = try Phase7ETestSupport()
        let recordID = support.recordID
        let source = Phase7EFeedbackSource(
            evaluations: [support.clarificationCycle()],
            confirmationResult: .correctionRequired(recordIDs: [recordID])
        )
        let coordinator = support.coordinator(source: source)
        coordinator.refresh(trigger: .commandScreenEntered)
        await coordinator.waitForCurrentOperation()
        coordinator.chooseOutcome(.notDone)
        await coordinator.waitForCurrentOperation()
        guard case .clarificationRequired(let value) = coordinator.state else {
            Issue.record("Expected correction route")
            return
        }
        #expect(value.kind == .conflictingEvidence)
        #expect(value.correctionRecordIDs == [recordID])
    }

    @Test("E32-E33 latest run wins and cancelled work cannot commit stale UI")
    func latestRunWins() async throws {
        let support = try Phase7ETestSupport()
        let source = Phase7EFeedbackSource(
            evaluations: [support.suggestedCycle(), support.requiredCycle()],
            evaluationDelays: [.milliseconds(200), .zero]
        )
        let coordinator = support.coordinator(source: source)
        coordinator.refresh(trigger: .executionFinalized)
        coordinator.refresh(trigger: .scheduleChanged)
        await coordinator.waitForCurrentOperation()
        guard case .replanRequired = coordinator.state else {
            Issue.record("Latest result did not win")
            return
        }
        coordinator.cancel()
        #expect(await source.confirmationCount == 0)
    }

    @Test("E31/E36 evaluation is event-driven and ongoing-end starts one fresh run")
    func eventDrivenOngoingEnd() async throws {
        let support = try Phase7ETestSupport()
        let source = Phase7EFeedbackSource(
            evaluations: [
                support.cycle(
                    reasons: [.ongoingExecutionConflict(
                        ongoingBlockID: support.blockID,
                        futureBlockID: support.otherBlockID,
                        commitmentID: support.commitmentID
                    )],
                    disposition: .planningDeferred(.ongoingExecutionActive(
                        scheduledBlockIDs: [support.blockID]
                    ))
                ),
                support.suggestedCycle(),
            ]
        )
        let coordinator = support.coordinator(source: source)
        await Task.yield()
        #expect(await source.evaluationCount == 0)

        coordinator.refresh(trigger: .commandScreenEntered)
        await coordinator.waitForCurrentOperation()
        guard case .planningDeferred = coordinator.state else {
            Issue.record("Expected ongoing deferral")
            return
        }

        coordinator.refresh(trigger: .ongoingExecutionEnded)
        await coordinator.waitForCurrentOperation()
        guard case .suggestionAvailable = coordinator.state else {
            Issue.record("Expected fresh post-execution suggestion")
            return
        }
        #expect(await source.evaluationCount == 2)
        #expect(await source.confirmationCount == 0)
    }
}

@Suite("Phase 7E pipeline composition")
struct Phase7EFeedbackPipelineTests {
    @Test("one request reuses the 7B/7C/7D contracts and preserves one revision scope")
    func composesExistingEvaluators() async throws {
        let support = try Phase7ETestSupport()
        let builder = Phase7EContextBuilder(build: support.build)
        let pipeline = ExecutionFeedbackPipeline(contextBuilder: builder)
        let request = ExecutionFeedbackRequest(
            planningRequest: PlanningRequest(
                now: support.now,
                horizon: support.build.scope.horizon
            ),
            triggerSource: .userRequestedRefresh
        )
        let result = try await pipeline.evaluate(request: request)

        #expect(result.build == support.build)
        #expect(result.observations.revision == support.build.context.revision)
        #expect(result.planHealth.basedOnRevision == support.build.context.revision)
        #expect(result.assessment.basedOnRevision == support.build.context.revision)
        #expect(result.adaptiveResult.assessment == result.assessment)
        #expect(result.adaptiveResult.disposition == .noAction)
        #expect(await builder.requestBuildCount == 1)
    }
}

private actor Phase7EContextBuilder: PlanningContextBuilding {
    private let buildResult: PlanningContextBuildResult
    private(set) var requestBuildCount = 0

    init(build: PlanningContextBuildResult) {
        buildResult = build
    }

    func build(request: PlanningRequest) -> PlanningContextBuildResult {
        requestBuildCount += 1
        return buildResult
    }

    func build(scope: PlanningRevisionScope) -> PlanningContextBuildResult {
        buildResult
    }
}

private actor Phase7EFeedbackSource {
    private let evaluations: [PlanningCommandExecutionFeedbackCycle]
    private let evaluationDelays: [Duration]
    private let confirmationDelay: Duration
    private let confirmationResult: ExecutionOutcomeConfirmationResult?
    private let current: Bool
    private(set) var evaluationCount = 0
    private(set) var confirmationCount = 0
    private var receivedRequests: [ExecutionFeedbackRequest] = []

    init(
        evaluations: [PlanningCommandExecutionFeedbackCycle],
        evaluationDelays: [Duration] = [],
        confirmationDelay: Duration = .zero,
        confirmationResult: ExecutionOutcomeConfirmationResult? = nil,
        current: Bool = true
    ) {
        self.evaluations = evaluations
        self.evaluationDelays = evaluationDelays
        self.confirmationDelay = confirmationDelay
        self.confirmationResult = confirmationResult
        self.current = current
    }

    func evaluate(_ request: ExecutionFeedbackRequest) async throws
        -> PlanningCommandExecutionFeedbackCycle {
        receivedRequests.append(request)
        let index = min(evaluationCount, max(0, evaluations.count - 1))
        evaluationCount += 1
        if index < evaluationDelays.count, evaluationDelays[index] != .zero {
            try await Task.sleep(for: evaluationDelays[index])
        }
        _ = request
        return evaluations[index]
    }

    func requests() -> [ExecutionFeedbackRequest] { receivedRequests }

    func isCurrent(_: PlanningRevisionScope, _: PlanningRevision) -> Bool { current }

    func confirm(
        _ confirmation: ExecutionOutcomeConfirmation
    ) async throws -> ExecutionOutcomeConfirmationResult {
        confirmationCount += 1
        if confirmationDelay != .zero { try await Task.sleep(for: confirmationDelay) }
        if let confirmationResult { return confirmationResult }
        return .confirmed(
            record: Phase7ETestSupport.recordSnapshot(
                state: confirmation.outcome.executionState,
                blockID: confirmation.scheduledBlockID,
                at: confirmation.confirmedAt
            ),
            previousRevision: confirmation.basedOnRevision,
            newRevision: PlanningRevision(rawValue: "phase7e-confirmed")
        )
    }
}

private struct Phase7ETestSupport {
    static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return value
    }()

    let now = Self.calendar.date(from: DateComponents(
        year: 2026, month: 8, day: 24, hour: 12
    ))!
    let blockID = UUID(uuidString: "00000000-0000-0000-0000-000000007501")!
    let otherBlockID = UUID(uuidString: "00000000-0000-0000-0000-000000007502")!
    let recordID = UUID(uuidString: "00000000-0000-0000-0000-000000007503")!
    let commitmentID = CommitmentID(rawValue: "phase7e-commitment")
    let build: PlanningContextBuildResult
    let reality: PlanningRealitySnapshot
    let proposalOutcome: PlanningOutcome

    init(revision revisionValue: String = "phase7e-R20") throws {
        let horizon = DateInterval(
            start: Self.calendar.startOfDay(for: now),
            end: Self.calendar.date(byAdding: .day, value: 7, to: now)!
        )
        let revision = PlanningRevision(rawValue: revisionValue)
        let scope = try PlanningRevisionScope(
            referenceNow: now,
            horizon: horizon,
            evidenceStart: horizon.start,
            entityLimit: PlanningSnapshotReadRequest.defaultEntityLimit,
            confirmedIntents: []
        )
        let target = AllocationTargetIntent.desired(.duration(
            try PlanningDuration(minutes: 60)
        ))
        let commitment = ResolvedCommitment(
            id: commitmentID,
            source: .project(projectID: UUID(uuidString: "00000000-0000-0000-0000-000000007510")!),
            policy: CommitmentPolicy(
                strength: .required,
                role: .focus,
                horizon: .weekly,
                allocationTarget: target
            ),
            intentSource: .explicitPersistent,
            coverage: try ResolvedCommitmentCoverage(
                targetIntent: target,
                realized: .duration(.zero),
                alreadyScheduled: .duration(.zero)
            )
        )
        let interval = try PlanningTimeInterval(start: horizon.start, end: horizon.end)
        let timeState = PlanningTimeState(
            temporalPressure: TemporalPressure(
                profiles: [PressureScope.requiredOnly, .committedMinimums, .desiredPlan].map {
                    PressureProfile(
                        scope: $0,
                        level: .normal,
                        checkpoints: [],
                        completeness: .complete
                    )
                },
                bottlenecks: []
            ),
            sustainabilityState: SustainabilityState(
                level: .unknown,
                evidence: [.insufficientEvidence],
                confidence: .low
            ),
            allocationAlignment: try AllocationAlignment(commitments: [
                CommitmentAlignment(resolvedCommitment: commitment),
            ])
        )
        let context = PlanningContext(
            revision: revision,
            now: now,
            horizon: horizon,
            commitments: [commitment],
            workGraph: try WorkGraph(items: []),
            resources: ResourceModel(
                horizon: interval,
                windows: [ResourceWindow(interval: interval, kind: .allocatable)],
                existingBlocks: []
            ),
            demandEstimates: [],
            timeState: timeState
        )
        let snapshot = PlanningSnapshot(
            capturedAt: now,
            horizon: horizon,
            revision: revision,
            projects: [], projectSteps: [], routines: [], scheduledBlocks: [],
            executions: [], externalEvents: [], intentInputs: []
        )
        build = PlanningContextBuildResult(scope: scope, snapshot: snapshot, context: context)
        reality = PlanningRealitySnapshot(
            referenceNow: now,
            timeZoneIdentifier: Self.calendar.timeZone.identifier,
            calendarIdentifier: "gregorian",
            horizon: PlanningHorizon(
                concreteStart: horizon.start,
                concreteEnd: horizon.end,
                feasibilityEnd: horizon.end
            ),
            scheduledBlocks: [Self.realityBlock(id: blockID, now: now)],
            executions: [], projects: [], routines: []
        )

        let grant = AllocationGrant(
            commitmentID: commitmentID,
            workItemID: WorkItemID(rawValue: "phase7e-work"),
            tier: .required,
            amount: .duration(try PlanningDuration(minutes: 60)),
            scheduleCandidate: nil,
            reasons: [.protectsRequiredCommitment]
        )
        let plan = AllocationPlan(grants: [grant], deficits: [], tradeoffs: [])
        let candidate = ScheduleCandidate(
            commitmentID: commitmentID,
            workItemID: grant.workItemID,
            allocationGrantKey: "phase7e-grant",
            allocatedAmount: grant.amount,
            interval: try PlanningTimeInterval(
                start: now.addingTimeInterval(3_600),
                end: now.addingTimeInterval(7_200)
            ),
            tier: .required,
            reasons: grant.reasons
        )
        let proposal = PlanningProposal(
            id: PlanningProposalID(rawValue: "phase7e-proposal"),
            revision: revision,
            allocationPlanKey: "phase7e-plan",
            allocationPlan: plan,
            scheduleCandidates: [candidate],
            reasons: [.protectsRequiredCommitment],
            validation: .valid,
            revisionScope: scope
        )
        proposalOutcome = .proposals(try RankedProposalSet(
            primary: proposal,
            alternatives: [],
            ambiguity: nil
        ))
    }

    func evaluation(
        reasons: [ReplanNeedReason],
        disposition: AdaptiveReplanDisposition,
        observations values: [PlanExecutionObservation] = []
    ) -> ExecutionFeedbackEvaluation {
        let assessment = try! ReplanNeedAssessment(
            basedOnRevision: build.context.revision,
            observedAsOf: build.scope.referenceNow,
            evaluatedScope: build.scope,
            reasons: reasons
        )
        return ExecutionFeedbackEvaluation(
            build: build,
            observations: PlanExecutionObservationSet(
                revision: build.context.revision,
                asOf: build.scope.referenceNow,
                observations: values,
                unlinkedEvidence: [],
                diagnostics: []
            ),
            planHealth: CurrentPlanHealth(
                basedOnRevision: build.context.revision,
                evaluatedAsOf: build.scope.referenceNow,
                issues: []
            ),
            assessment: assessment,
            adaptiveResult: AdaptiveReplanResult(
                assessment: assessment,
                disposition: disposition
            )
        )
    }

    func cycle(
        reasons: [ReplanNeedReason],
        disposition: AdaptiveReplanDisposition,
        observations: [PlanExecutionObservation] = []
    ) -> PlanningCommandExecutionFeedbackCycle {
        PlanningCommandExecutionFeedbackCycle(
            evaluation: evaluation(
                reasons: reasons,
                disposition: disposition,
                observations: observations
            ),
            reality: reality
        )
    }

    func clarificationCycle() -> PlanningCommandExecutionFeedbackCycle {
        cycle(
            reasons: [.executionOutcomeConfirmationRequired(
                blockID: blockID,
                commitmentID: commitmentID
            )],
            disposition: .clarificationRequired([
                ExecutionClarificationNeed(
                    scheduledBlockID: blockID,
                    commitmentID: commitmentID,
                    kind: .outcomeRequired
                ),
            ]),
            observations: [observation()]
        )
    }

    func conflictClarificationCycle() -> PlanningCommandExecutionFeedbackCycle {
        cycle(
            reasons: [
                futureConflictReason(),
                .executionOutcomeConfirmationRequired(
                    blockID: blockID,
                    commitmentID: commitmentID
                ),
            ],
            disposition: .clarificationRequired([
                ExecutionClarificationNeed(
                    scheduledBlockID: blockID,
                    commitmentID: commitmentID,
                    kind: .outcomeRequired
                ),
            ]),
            observations: [observation()]
        )
    }

    func deferredCycle() -> PlanningCommandExecutionFeedbackCycle {
        cycle(
            reasons: [.ongoingExecutionConflict(
                ongoingBlockID: blockID,
                futureBlockID: otherBlockID,
                commitmentID: commitmentID
            )],
            disposition: .planningDeferred(.ongoingExecutionActive(
                scheduledBlockIDs: [blockID]
            ))
        )
    }

    func conflictDeferredCycle() -> PlanningCommandExecutionFeedbackCycle {
        cycle(
            reasons: [
                futureConflictReason(),
                .ongoingExecutionConflict(
                    ongoingBlockID: blockID,
                    futureBlockID: otherBlockID,
                    commitmentID: commitmentID
                ),
            ],
            disposition: .planningDeferred(.ongoingExecutionActive(
                scheduledBlockIDs: [blockID]
            ))
        )
    }

    func suggestedCycle() -> PlanningCommandExecutionFeedbackCycle {
        cycle(
            reasons: [.targetCoverageLost(commitmentID: commitmentID)],
            disposition: .planningOutcome(proposalOutcome)
        )
    }

    func requiredCycle() -> PlanningCommandExecutionFeedbackCycle {
        cycle(
            reasons: [.requiredWorkInfeasible(
                commitmentID: commitmentID,
                blockID: blockID
            )],
            disposition: .planningOutcome(proposalOutcome)
        )
    }

    func conflictCycle() -> PlanningCommandExecutionFeedbackCycle {
        cycle(
            reasons: [futureConflictReason()],
            disposition: .planningOutcome(proposalOutcome)
        )
    }

    func futureConflictReason() -> ReplanNeedReason {
        .futureScheduleConflict(
            blockID: blockID,
            conflictingBlockID: otherBlockID,
            overlap: try! PlanningTimeInterval(
                start: now.addingTimeInterval(3_600),
                end: now.addingTimeInterval(7_200)
            ),
            commitmentID: commitmentID
        )
    }

    func quietCycle() -> PlanningCommandExecutionFeedbackCycle {
        cycle(reasons: [], disposition: .noAction)
    }

    func ambiguousOutcome() throws -> PlanningOutcome {
        guard case .proposals(let set) = proposalOutcome,
              let first = set.primary else { return proposalOutcome }
        let second = PlanningProposal(
            id: PlanningProposalID(rawValue: "phase7e-proposal-b"),
            revision: first.revision,
            allocationPlanKey: "phase7e-plan-b",
            allocationPlan: first.allocationPlan,
            scheduleCandidates: first.scheduleCandidates,
            reasons: first.reasons,
            validation: .valid,
            revisionScope: first.revisionScope
        )
        return .proposals(try RankedProposalSet(
            primary: nil,
            alternatives: [first, second],
            ambiguity: .allocationPreferenceRequired([first.id, second.id])
        ))
    }

    func observation(
        blockID: UUID? = nil,
        hour: Int = 1
    ) -> PlanExecutionObservation {
        let start = now.addingTimeInterval(Double(-hour) * 3_600)
        let end = start.addingTimeInterval(1_800)
        return PlanExecutionObservation(
            scheduledBlockID: blockID ?? self.blockID,
            source: .project(projectID: nil, projectStepID: nil),
            plannedInterval: DateInterval(start: start, end: end),
            plannedDuration: try! PlanningDuration(minutes: 30),
            executionEvidence: .none,
            timing: nil,
            duration: nil,
            completion: .unknown,
            observedAsOf: now
        )
    }

    @MainActor
    func coordinator(source: Phase7EFeedbackSource) -> ExecutionFeedbackCoordinator {
        ExecutionFeedbackCoordinator(
            dataSource: ExecutionFeedbackCommandDataSource(
                evaluate: { try await source.evaluate($0) },
                isCurrent: { await source.isCurrent($0, $1) },
                confirm: { try await source.confirm($0) }
            ),
            calendar: Self.calendar,
            now: { now }
        )
    }

    static func realityBlock(id: UUID, now: Date) -> PlanningScheduledBlockSnapshot {
        PlanningScheduledBlockSnapshot(
            id: id,
            displayTitle: "집중 작업",
            kind: .projectStepWork,
            planState: .planned,
            constraint: .flexible,
            timeSemantics: .absolute,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: now.addingTimeInterval(-3_600),
            plannedEnd: now.addingTimeInterval(-1_800),
            timeZoneIdentifier: Self.calendar.timeZone.identifier,
            isAllDay: false,
            allDayStartDateKey: nil,
            allDayEndDateKey: nil,
            blocksPlanning: true,
            isUserLocked: false,
            deadline: nil,
            earliestStart: nil,
            latestEnd: nil,
            lifeAreaID: nil,
            activityCategoryID: nil,
            routineID: nil,
            projectStepID: nil,
            updatedAt: now,
            estimatedMinutes: 30,
            moveSource: nil
        )
    }

    static func recordSnapshot(
        state: ExecutionState,
        blockID: UUID,
        at: Date
    ) -> ExecutionRecordSnapshot {
        ExecutionRecordSnapshot(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000007599")!,
            executionState: state,
            source: .manualDuration,
            scheduledBlockID: blockID,
            scheduledBlockIDSnapshot: blockID,
            actualStart: nil,
            actualEnd: nil,
            actualDurationSeconds: state == .notDone ? 0 : 1_800,
            plannedPercentage: nil,
            titleSnapshot: "집중 작업",
            originKind: .projectStepWork,
            routineIDSnapshot: nil,
            projectStepIDSnapshot: nil,
            lifeAreaIDSnapshot: nil,
            categoryIDSnapshot: nil,
            plannedStartSnapshot: at.addingTimeInterval(-3_600),
            plannedEndSnapshot: at.addingTimeInterval(-1_800),
            durationVariant: nil,
            finalizedAt: at,
            voidedAt: nil,
            supersedesRecordID: nil,
            sessions: [],
            createdAt: at,
            updatedAt: at
        )
    }
}

/// Why a plan adjustment opened, in words that name what it is about (박건, 2026-11-30).
@Suite("Why a plan adjustment opened")
@MainActor
struct AdaptiveTriggerReasonTests {
    private typealias Journey = PersonalMVPJourney

    @Test("A 못 함 names what fell short")
    func aNotDoneNamesWhatFellShort() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        let block = try await approvedBlock(of: report, in: journey)
        let later = journey.at(block.plannedEnd.addingTimeInterval(3_600))
        _ = try await later.persistence.planningOwner.logManualExecution(
            draft: ManualExecutionDraft(blockID: block.id, durationSeconds: 0, state: .notDone),
            expectedBlockUpdatedAt: block.updatedAt,
            at: later.now
        )

        let lines = try await reasons(at: later)
        #expect(lines.contains(AdaptiveTriggerReason(text: "캡스톤 기록이 계획보다 적어요.", isShownByRows: false)), "\(lines)")
    }

    @Test("An overlap with another schedule names both")
    func anOverlapNamesBoth() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        let block = try await approvedBlock(of: report, in: journey)
        try await journey.fixedBlock("급한 미팅", from: block.plannedStart, to: block.plannedEnd)

        let lines = try await reasons(at: journey)
        // Either may come first. 계획 제안 shows 급한 미팅 as the row above what moves, so its
        // card leaves this line out.
        let pair = ["급한 미팅 일정과 보고서 일정이 겹쳐요.", "보고서 일정과 급한 미팅 일정이 겹쳐요."]
        #expect(lines.contains { pair.contains($0.text) && $0.isShownByRows }, "\(lines)")
    }

    @Test("An overlap with a time of 생활의 틀 names that time")
    func anOverlapWithARecurringTimeNamesIt() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        let block = try await approvedBlock(of: report, in: journey)
        let start = Journey.calendar.dateComponents([.year, .month, .day, .hour, .minute], from: block.plannedStart)
        try await journey.recurring(
            "저녁", kind: .meal, weekdays: try RecurringWeekdaySet(bitmask: 0b111_1111),
            startMinute: (start.hour ?? 0) * 60 + (start.minute ?? 0),
            durationMinutes: Int(block.plannedEnd.timeIntervalSince(block.plannedStart) / 60),
            onlyOn: String(format: "%04d-%02d-%02d", start.year ?? 0, start.month ?? 0, start.day ?? 0)
        )

        let lines = try await reasons(at: journey)
        // No row shows a time of 생활의 틀, so the card says it.
        #expect(lines.contains(AdaptiveTriggerReason(text: "보고서 일정이 저녁 시간과 겹쳐요.", isShownByRows: false)), "\(lines)")
    }

    private func approvedBlock(
        of task: PlanningWriteReceipt,
        in journey: Journey
    ) async throws -> ScheduleBlockSnapshot {
        let created = try await journey.approvedBlockIDs(try #require(await journey.primaryProposal()))
        var found: ScheduleBlockSnapshot?
        for id in created {
            let block = try await journey.persistence.planningOwner.fetchBlock(id: id)
            if block.projectWorkBlock?.projectStepIDSnapshot == task.id { found = block }
        }
        return try #require(found)
    }

    private func reasons(at journey: Journey) async throws -> [AdaptiveTriggerReason] {
        let feedback = try #require(journey.dataSource.executionFeedback)
        let cycle = try await feedback.evaluate(ExecutionFeedbackRequest(
            planningRequest: journey.request, triggerSource: .userRequestedRefresh
        ))
        switch try ExecutionFeedbackPresentationMapper().map(cycle, trigger: .userRequestedRefresh) {
        case .suggestionAvailable(let review), .replanRequired(let review):
            return review.reviewEntry.triggerReasons
        case let other:
            Issue.record("Expected a plan adjustment, got \(other)")
            return []
        }
    }
}
