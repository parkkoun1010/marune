import Foundation
import Observation

struct PlanningCommandDataSource: Sendable {
    let load: @Sendable (PlanningRequest) async throws -> PlanningCommandLoadedContext
    let reload: @Sendable (PlanningRevisionScope) async throws -> PlanningCommandLoadedContext
    let confirm: @Sendable (ConfirmedIntentConfirmationDraft) async throws -> ConfirmedIntentWriteResult
    let plan: @Sendable (PlanningRequest) async throws -> PlanningOutcome
    let apply: @Sendable (PlanningProposal, PlanningApproval) async throws -> PlanningApplyResult
    let planningCycle: @Sendable (
        PlanningRequest
    ) async throws -> PlanningCommandPlanningCycle
    let executionFeedback: ExecutionFeedbackCommandDataSource?
    let review: ReviewCommandDataSource?
    let lifeAreaResolutionOwner: PlanningPersistenceOwner?
    let weeklyPlanList: @Sendable (Date) async throws -> WeeklyPlanListSource
    /// Saves a task's 예상 시간 at once, as its detail does (step 1 S5): a fact of the task, not of
    /// the week. Nil where the list cannot write one, and the list then shows the 예상 as text.
    let saveEstimate: (@MainActor @Sendable (UUID, Int?, Date) async throws -> Void)?

    init(
        load: @escaping @Sendable (PlanningRequest) async throws -> PlanningCommandLoadedContext,
        reload: (@Sendable (
            PlanningRevisionScope
        ) async throws -> PlanningCommandLoadedContext)? = nil,
        confirm: @escaping @Sendable (
            ConfirmedIntentConfirmationDraft
        ) async throws -> ConfirmedIntentWriteResult = { draft in
            ConfirmedIntentWriteResult(
                inserted: draft.intents.count,
                updated: 0,
                deleted: draft.clears.count,
                unchanged: 0
            )
        },
        plan: @escaping @Sendable (PlanningRequest) async throws -> PlanningOutcome,
        apply: @escaping @Sendable (
            PlanningProposal,
            PlanningApproval
        ) async throws -> PlanningApplyResult,
        planningCycle: (@Sendable (
            PlanningRequest
        ) async throws -> PlanningCommandPlanningCycle)? = nil,
        executionFeedback: ExecutionFeedbackCommandDataSource? = nil,
        review: ReviewCommandDataSource? = nil,
        lifeAreaResolutionOwner: PlanningPersistenceOwner? = nil,
        weeklyPlanList: (@Sendable (Date) async throws -> WeeklyPlanListSource)? = nil,
        saveEstimate: (@MainActor @Sendable (UUID, Int?, Date) async throws -> Void)? = nil
    ) {
        self.load = load
        self.reload = reload ?? { scope in
            try await load(PlanningRequest(
                now: scope.referenceNow,
                horizon: scope.horizon,
                intentEvidence: scope.confirmedIntents.map(PlanningIntentEvidence.confirmed),
                entityLimit: scope.entityLimit,
                capacityAuthority: scope.capacityAuthority,
                workItemRequest: scope.workItemRequest
            ))
        }
        self.confirm = confirm
        self.plan = plan
        self.apply = apply
        self.planningCycle = planningCycle ?? { request in
            let loaded = try await load(request)
            let outcome = try await plan(request)
            return PlanningCommandPlanningCycle(loaded: loaded, outcome: outcome)
        }
        self.executionFeedback = executionFeedback
        self.review = review
        self.lifeAreaResolutionOwner = lifeAreaResolutionOwner
        // A source with no store lists nothing; the week is still the Monday week of `now`.
        self.weeklyPlanList = weeklyPlanList ?? { now in
            WeeklyPlanListSource(
                now: now,
                week: MaruneWeekSemantics.interval(containing: now, calendar: .current),
                routines: [],
                projects: [],
                tasks: [],
                intents: []
            )
        }
        self.saveEstimate = saveEstimate
    }

    init(
        store: ScheduleStoreActor,
        calendar: Calendar,
        currentTimeProvider: ScheduleStoreActor.CurrentTimeProvider? = nil
    ) {
        let resolvedCurrentTimeProvider = currentTimeProvider ?? store.currentTimeProvider
        let contextBuilder = PlanningContextBuilder(
            sourceReader: store,
            persistenceSourceReader: store,
            calendar: calendar
        )
        let orchestrator = PlanningOrchestrator(contextBuilder: contextBuilder)
        let applyService = PlanningApplyService(
            contextBuilder: contextBuilder,
            writer: store,
            currentTimeProvider: resolvedCurrentTimeProvider
        )
        let confirmationService = IntentConfirmationService(store: store)
        let feedbackPipeline = ExecutionFeedbackPipeline(
            contextBuilder: contextBuilder
        )
        let executionConfirmationService = ExecutionOutcomeConfirmationService(
            store: store
        )
        load = { request in
            let build = try await contextBuilder.build(request: request)
            let reality = try await store.fetchPlanningReality(query: PlanningRealityQuery(
                referenceNow: request.now,
                calendar: calendar,
                policy: .approved,
                entityLimit: request.entityLimit
            ))
            return PlanningCommandLoadedContext(build: build, reality: reality)
        }
        reload = { scope in
            let build = try await contextBuilder.build(scope: scope)
            let reality = try await store.fetchPlanningReality(query: PlanningRealityQuery(
                referenceNow: scope.referenceNow,
                calendar: calendar,
                policy: .approved,
                entityLimit: scope.entityLimit
            ))
            return PlanningCommandLoadedContext(build: build, reality: reality)
        }
        plan = { request in
            try await orchestrator.plan(request: request)
        }
        planningCycle = { request in
            let build = try await contextBuilder.build(request: request)
            let reality = try await store.fetchPlanningReality(query: PlanningRealityQuery(
                referenceNow: request.now,
                calendar: calendar,
                policy: .approved,
                entityLimit: request.entityLimit
            ))
            let loaded = PlanningCommandLoadedContext(
                build: build,
                reality: reality
            )
            let outcome = try orchestrator.plan(built: build)
            return PlanningCommandPlanningCycle(
                loaded: loaded,
                outcome: outcome
            )
        }
        confirm = { draft in
            try await confirmationService.confirm(draft: draft)
        }
        apply = { proposal, approval in
            try await applyService.apply(proposal: proposal, approval: approval)
        }
        executionFeedback = ExecutionFeedbackCommandDataSource(
            evaluate: { request in
                let evaluation = try await feedbackPipeline.evaluate(request: request)
                let reality = try await store.fetchPlanningReality(query: PlanningRealityQuery(
                    referenceNow: request.asOf,
                    calendar: calendar,
                    policy: .approved,
                    entityLimit: request.planningRequest.entityLimit
                ))
                return PlanningCommandExecutionFeedbackCycle(
                    evaluation: evaluation,
                    reality: reality
                )
            },
            isCurrent: { scope, revision in
                let current = try await contextBuilder.build(scope: scope)
                return current.scope == scope && current.context.revision == revision
            },
            confirm: { confirmation in
                try await executionConfirmationService.confirm(confirmation)
            }
        )
        review = ReviewCommandDataSource(store: store, calendar: calendar)
        lifeAreaResolutionOwner = store
        // The weekly list's one read (step 1 S4). Read it after `load`, so a change between the two
        // reads makes the confirmation bound to `load`'s revision stale.
        weeklyPlanList = { now in
            try await store.weeklyPlanListSource(
                now: now,
                week: PlanningWeek(calendar: calendar).overridePeriod(now: now)
            )
        }
        // The task detail's own path: the task as the store has it now, with its 예상 시간.
        let container = store.modelContainer
        saveEstimate = { id, minutes, date in
            let reader = StandaloneWorkItemManagementReader(container: container)
            guard let detail = try reader.detail(for: id, now: date) else {
                throw ConfirmedIntentStoreError.sourceUnavailable(.workItem(workItemID: id))
            }
            try await WorkItemDetailWriter(owner: store, calendar: calendar)
                .apply(.estimatedMinutes(minutes), to: detail, id: id, at: date)
        }
    }
}

enum PlanningCommandFailure: Equatable, Sendable {
    case unavailable
    case interpretationUnavailable
    case approvalRejected
    case applyFailed
}

enum PlanningCommandUIState: Equatable, Sendable {
    case loading
    case idle(PlanningCommandSession)
    case interpreting(PlanningCommandSession)
    case clarificationRequired(PlanningCommandSession, IruClarification)
    case planning(PlanningCommandSession)
    case resolutionRequired(PlanningCommandSession, [ResolutionViewData])
    case tradeoffQuestion(PlanningCommandSession, RankedProposalSet, TradeoffQuestionViewData)
    case proposalReview(PlanningCommandSession, RankedProposalSet, ProposalReviewViewData)
    case applying(PlanningCommandSession, RankedProposalSet, ProposalReviewViewData)
    case applied(PlanningCommandSession, PlanningApplyResult)
    case stale(PlanningCommandSession)
    case failed(PlanningCommandSession?, PlanningCommandFailure)
}

/// Why the screen is in `.stale` (step 1 S5): an approved proposal no longer fits the schedule, the
/// weekly list's changes could not be stored because the schedule changed, or the list was read in
/// the week before.
enum PlanningCommandStaleReason: Equatable, Sendable {
    case proposal
    case list
    case newWeek
}

/// A row of the weekly list for the screen to bring into view, as after Iru's text filled it.
struct WeeklyPlanListFocus: Equatable, Sendable {
    let serial: Int
    let source: CommitmentSource
}

@MainActor
@Observable
final class PlanningCommandCoordinator {
    private(set) var state: PlanningCommandUIState = .loading
    private(set) var intentText = ""
    private(set) var adaptiveTriggerReasons: [AdaptiveTriggerReason] = []
    private var adaptiveAssessment: ReplanNeedAssessment?

    /// The weekly list (step 1 S5): what the screen shows, built from the list's read with the
    /// draft's changes. Nothing is stored until 계획 세우기.
    private(set) var weeklyList: WeeklyPlanList?
    private(set) var staleReason: PlanningCommandStaleReason?
    private(set) var listFocus: WeeklyPlanListFocus?
    private(set) var isSavingEstimate = false
    private var listSource: WeeklyPlanListSource?
    private var listDraft = WeeklyPlanListDraft()

    let executionFeedbackCoordinator: ExecutionFeedbackCoordinator?

    let calendar: Calendar

    private let dataSource: PlanningCommandDataSource
    private let interpreter: any IruIntentInterpreting
    private let now: @Sendable () -> Date
    private let mapper = PlanningCommandPresentationMapper()
    private var operationTask: Task<Void, Never>?
    private var operationSerial = 0
    private var hasStarted = false

    init(
        dataSource: PlanningCommandDataSource,
        interpreter: any IruIntentInterpreting = DeterministicIruIntentInterpreter(),
        calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.dataSource = dataSource
        self.interpreter = interpreter
        self.calendar = calendar
        self.now = now
        executionFeedbackCoordinator = dataSource.executionFeedback.map {
            ExecutionFeedbackCoordinator(
                dataSource: $0,
                calendar: calendar,
                now: now
            )
        }
    }

    var session: PlanningCommandSession? {
        switch state {
        case .idle(let value), .interpreting(let value), .clarificationRequired(let value, _),
             .planning(let value), .resolutionRequired(let value, _),
             .tradeoffQuestion(let value, _, _), .proposalReview(let value, _, _),
             .applying(let value, _, _), .applied(let value, _), .stale(let value):
            value
        case .failed(let value, _):
            value
        case .loading:
            nil
        }
    }

    var commandPresentation: PlanningCommandScreenPresentation? {
        guard let session else { return nil }
        return mapper.command(session)
    }

    var isBusy: Bool {
        if isSavingEstimate { return true }
        switch state {
        case .loading, .interpreting, .planning, .applying:
            return true
        default:
            return false
        }
    }

    var isAdaptiveReview: Bool { adaptiveAssessment != nil }

    // MARK: - The weekly list (step 1 S5)

    /// Whether the list holds a change the user made that 계획 세우기 has not stored yet.
    var isListChanged: Bool { !listDraft.isEmpty }

    /// Whether the list takes changes now: not while something runs, not once a proposal is
    /// applied, and not after a stale approval until 계획 다시 세우기 reads the schedule again.
    var canChangeList: Bool {
        guard weeklyList != nil, !isSavingEstimate else { return false }
        switch state {
        case .idle, .clarificationRequired, .resolutionRequired, .tradeoffQuestion, .proposalReview:
            return true
        case .failed(let session, _):
            return session != nil
        case .stale:
            return staleReason != .proposal
        case .loading, .interpreting, .planning, .applying, .applied:
            return false
        }
    }

    /// Whether a task's 예상 시간 can be changed from the list.
    var canSaveEstimates: Bool { dataSource.saveEstimate != nil }

    /// When the list was read, the day its "오늘까지" is said for.
    var listReadAt: Date? { listSource?.now }

    /// A level from the five words. A project's tasks picked in the list follow its level, since
    /// a project's task is picked, not leveled, in the list.
    func setLevel(_ level: PlanningLevel, of row: WeeklyPlanListRow) {
        changeList { draft in
            draft.setLevel(level, of: row)
            guard row.kind == .project, level != .rest else { return }
            self.followProjectLevel(level, of: row, in: &draft)
        }
    }

    /// A routine's count this week. A count above 0 brings a routine at 쉼 back at its default
    /// level, or 유지.
    func setCount(_ count: Int, of row: WeeklyPlanListRow) {
        changeList { draft in
            draft.setCount(count, of: row)
            if count > 0, (draft.values[row.source]?.level ?? row.level) == .rest {
                draft.setLevel(row.defaultLevel == .rest ? .maintain : row.defaultLevel, of: row)
            }
        }
    }

    func setMinimum(_ minimum: Int?, of row: WeeklyPlanListRow) {
        changeList { $0.setMinimum(minimum, of: row) }
    }

    func setRemaining(_ minutes: Int?, of row: WeeklyPlanListRow) {
        changeList { $0.setRemaining(minutes, of: row) }
    }

    /// Picks a project's task for this week at its project's level, or leaves it at 쉼.
    func setPicked(_ picked: Bool, of row: WeeklyPlanListRow) {
        guard row.kind == .task else { return }
        let level = picked ? pickLevel(of: row) : .rest
        changeList { $0.setLevel(level, of: row) }
    }

    /// 기본으로: the item's default for this week.
    func resetToDefault(_ row: WeeklyPlanListRow) {
        changeList { $0.resetToDefault(row) }
    }

    /// A task's 예상 시간, saved at once as its detail saves it; the list is read again and keeps
    /// its changes.
    func setEstimate(_ minutes: Int?, of row: WeeklyPlanListRow) {
        guard canChangeList, let session, let save = dataSource.saveEstimate,
              row.kind == .task, !row.isBegun, row.placedStart == nil,
              minutes != row.estimatedMinutes,
              case .workItem(let id) = row.source else { return }
        let request: PlanningRequest
        do {
            request = try makeRequest()
        } catch {
            return
        }
        dropPlanningResult(session)
        isSavingEstimate = true
        beginOperation(state: .idle(session)) { serial in
            do {
                try await save(id, minutes, request.now)
                let loaded = try await self.dataSource.load(request)
                let list = try await self.dataSource.weeklyPlanList(request.now)
                guard self.owns(serial) else { return }
                self.isSavingEstimate = false
                self.accept(list: list)
                self.state = .idle(PlanningCommandSession(
                    loaded: loaded,
                    confirmedIntents: loaded.build.snapshot.intentInputs
                ))
            } catch {
                guard self.owns(serial) else { return }
                self.isSavingEstimate = false
                self.state = .failed(session, .unavailable)
            }
        }
    }

    // MARK: - Screen

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        reload()
    }

    func handleForeground() {
        executionFeedbackCoordinator?.refresh(trigger: .appForeground)
    }

    /// Reads the weekly list again when Plan shows again after another tab (prototype,
    /// 2026-11-28), keeping what the list holds unsaved and a proposal it shows, and checks the
    /// records again: Today may have recorded what the list counts. Nothing is read while a plan
    /// is read, made, or applied.
    func refreshListOnShow() {
        guard hasStarted, !isBusy else { return }
        loadList()
        // As opening the screen did when it was pushed: whether a record asks to change the plan.
        executionFeedbackCoordinator?.refresh(trigger: .commandScreenEntered)
    }

    func refreshExecutionFeedback() {
        executionFeedbackCoordinator?.refresh(trigger: .userRequestedRefresh)
    }

    func openAdaptiveReview() async {
        guard let entry = await executionFeedbackCoordinator?.openReview() else { return }
        presentAdaptiveReview(entry)
    }

    func presentAdaptiveReview(_ entry: ExecutionFeedbackReviewEntry) {
        operationSerial += 1
        operationTask?.cancel()
        operationTask = nil
        hasStarted = true
        adaptiveTriggerReasons = entry.triggerReasons
        adaptiveAssessment = entry.assessment
        accept(entry.outcome, session: entry.session, adaptive: true)
        // The plan adjustment review opens the weekly list above its proposal (rule 4).
        loadList()
    }

    func presentPlanAdjustmentDestination(
        _ destination: ExecutionFeedbackPlanAdjustmentDestination
    ) {
        switch destination {
        case .review(let entry):
            presentAdaptiveReview(entry)
        case .prerequisite(let prerequisite):
            operationSerial += 1
            operationTask?.cancel()
            operationTask = nil
            hasStarted = true
            adaptiveTriggerReasons = []
            adaptiveAssessment = nil
            state = .idle(prerequisite.session)
            executionFeedbackCoordinator?.presentPlanAdjustmentPrerequisite(prerequisite)
            loadList()
        }
    }

    func confirmExecutionOutcome(_ outcome: ConfirmedExecutionOutcome) {
        executionFeedbackCoordinator?.chooseOutcome(outcome)
    }

    func submitExecutionDuration(minutes: Int) {
        executionFeedbackCoordinator?.submitDuration(minutes: minutes)
    }

    func cancelExecutionDuration() {
        executionFeedbackCoordinator?.cancelDurationInput()
    }

    func deferExecutionClarification() {
        executionFeedbackCoordinator?.answerLater()
    }

    func retryExecutionCorrection() {
        executionFeedbackCoordinator?.retryCorrectionCheck()
    }

    func setIntentText(_ text: String) {
        intentText = text
    }

    /// Iru's text fills the weekly list and stores nothing by itself (step 1 S5, call 11): the
    /// list stays the one place a week is set, and 계획 세우기 stores it.
    func submitIntent() {
        guard let session, !intentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !isBusy else { return }
        beginOperation(state: .interpreting(session)) { [interpreter, mapper] serial in
            let catalog = mapper.command(session).intentCatalog
            let result = await interpreter.interpret(IruIntentInterpretationRequest(
                text: self.intentText,
                catalog: catalog,
                horizon: session.horizon
            ))
            guard self.owns(serial) else { return }
            switch result {
            case .weeklyDirection(let draft):
                self.state = .idle(session)
                if self.fillList(from: draft) {
                    self.intentText = ""
                } else {
                    self.state = .clarificationRequired(session, IruClarification(
                        originalText: draft.originalText,
                        question: "이번 주 목록에서 무엇을 바꿀까요?",
                        candidateSources: draft.items.map(\.source)
                    ))
                }
            case .planningRequest:
                self.state = .idle(session)
                self.planNow()
            case .clarificationNeeded(let clarification):
                self.state = .clarificationRequired(session, clarification)
            case .proposalAdjustment:
                self.state = .idle(session)
                self.planNow()
            }
        }
    }

    func modifyIntentFromClarification() {
        guard case .clarificationRequired(let session, _) = state else { return }
        state = .idle(session)
    }

    /// 계획 세우기: the list's changes are stored for this week, bound to the revision the screen
    /// was read at, and then the week is planned. With no change it only plans.
    func planNow() {
        guard let session else { return }
        guard let list = weeklyList, let source = listSource else {
            plan(session: session)
            return
        }
        guard now() < source.week.end else {
            // The list was read in the week before: none of it is for this week, so nothing is
            // stored and the new week is read.
            listDraft = WeeklyPlanListDraft()
            reload(staleReason: .newWeek)
            return
        }
        guard !list.changes.isEmpty else {
            plan(session: session)
            return
        }
        persistAndPlan(
            list.changes.upserts,
            clears: list.changes.clears,
            origin: .structuredUI,
            session: session
        )
    }

    func chooseTradeoff(_ proposalID: PlanningProposalID) {
        guard case .tradeoffQuestion(let session, let set, _) = state,
              let proposal = set.alternatives.first(where: { $0.id == proposalID }),
              let commitmentID = proposal.allocationPlan.grants
                .sorted(by: { $0.commitmentID < $1.commitmentID })
                .first?.commitmentID,
              let commitment = session.context.commitments.first(where: {
                  $0.id == commitmentID
              }) else { return }
        let policy = CommitmentPolicy(
            strength: commitment.policy.strength,
            role: .focus,
            horizon: .weekly,
            allocationTarget: commitment.policy.allocationTarget
        )
        do {
            let confirmed = try ConfirmedCommitmentIntent(
                commitmentSource: commitment.source,
                policy: policy,
                intentSource: .iruConfirmed,
                scope: .horizonOverride(PlanningWeek(calendar: calendar).overridePeriod(now: now()))
            )
            persistAndPlan(
                [confirmed],
                origin: .structuredUI,
                session: session
            )
        } catch {
            state = .failed(session, .unavailable)
        }
    }

    func reviewAlternative(_ proposalID: PlanningProposalID) {
        guard case .proposalReview(let session, let set, _) = state,
              let proposal = ([set.primary].compactMap { $0 } + set.alternatives)
                .first(where: { $0.id == proposalID }) else { return }
        state = .proposalReview(session, set, mapper.proposal(proposal, session: session))
    }

    func requestProposalChange() {
        guard case .proposalReview(let session, _, _) = state else { return }
        // The exact proposal and overlay are dropped; any edit must become a
        // new confirmed intent/constraint followed by a new planning run.
        adaptiveTriggerReasons = []
        adaptiveAssessment = nil
        state = .idle(session)
    }

    func approve() {
        guard case .proposalReview(let session, let set, let review) = state else { return }
        let proposal = review.proposal
        let approval = PlanningApproval(
            proposalID: proposal.id,
            proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
            revision: proposal.revision,
            approvedAt: now(),
            context: adaptiveAssessment.map(PlanningApprovalContext.adaptive) ?? .initial
        )
        beginOperation(state: .applying(session, set, review)) { serial in
            do {
                let result = try await self.dataSource.apply(proposal, approval)
                guard self.owns(serial) else { return }
                self.state = .applied(session, result)
                self.adaptiveTriggerReasons = []
                self.adaptiveAssessment = nil
                self.executionFeedbackCoordinator?.refresh(trigger: .scheduleChanged)
            } catch let error as PlanningApplyError {
                guard self.owns(serial) else { return }
                switch error {
                case .staleProposal:
                    self.staleReason = .proposal
                    self.state = .stale(session)
                case .approvalMismatch, .proposalIntegrityMismatch, .missingRevisionScope,
                     .proposalRejected, .unsupportedScheduleChange, .atomicWriteFailed,
                     .postconditionFailed:
                    self.state = .failed(session, .approvalRejected)
                }
            } catch {
                guard self.owns(serial) else { return }
                self.state = .failed(session, .applyFailed)
            }
        }
    }

    /// 계획 다시 세우기: the schedule and the list are read again, and the list's changes kept
    /// through a stale confirmation are stored before planning.
    func replanAfterStale() {
        guard case .stale = state else { return }
        reload(thenPlan: true)
    }

    func retry() {
        reload()
    }

    func cancel() {
        operationSerial += 1
        operationTask?.cancel()
        operationTask = nil
        isSavingEstimate = false
        executionFeedbackCoordinator?.cancel()
    }

    func waitForCurrentOperation() async {
        while true {
            let serial = operationSerial
            let task = operationTask
            await task?.value
            if serial == operationSerial { return }
        }
    }

    // MARK: - Private

    private func reload(
        thenPlan: Bool = false,
        staleReason reason: PlanningCommandStaleReason? = nil
    ) {
        let request: PlanningRequest
        do {
            request = try makeRequest()
        } catch {
            state = .failed(nil, .unavailable)
            return
        }
        beginOperation(state: .loading) { serial in
            do {
                let loaded = try await self.dataSource.load(request)
                // Read after `load`, so a change between the two reads makes the confirmation,
                // bound to `load`'s revision, stale.
                let list = try await self.dataSource.weeklyPlanList(request.now)
                guard self.owns(serial) else { return }
                let session = PlanningCommandSession(
                    loaded: loaded,
                    confirmedIntents: loaded.build.snapshot.intentInputs
                )
                self.accept(list: list)
                self.adaptiveTriggerReasons = []
                self.adaptiveAssessment = nil
                self.staleReason = reason
                self.state = reason == nil ? .idle(session) : .stale(session)
                self.executionFeedbackCoordinator?.refresh(trigger: .commandScreenEntered)
                if thenPlan { self.planNow() }
            } catch {
                guard self.owns(serial) else { return }
                self.state = .failed(nil, .unavailable)
            }
        }
    }

    /// Reads the list for a screen opened with its proposal, keeping that proposal.
    private func loadList() {
        let referenceNow = now()
        operationSerial += 1
        let serial = operationSerial
        operationTask?.cancel()
        operationTask = Task { [weak self] in
            guard let self else { return }
            guard let list = try? await self.dataSource.weeklyPlanList(referenceNow),
                  self.owns(serial) else { return }
            self.accept(list: list)
        }
    }

    private func plan(session: PlanningCommandSession) {
        adaptiveTriggerReasons = []
        adaptiveAssessment = nil
        let request: PlanningRequest
        do {
            request = try makeRequest()
        } catch {
            state = .failed(session, .unavailable)
            return
        }
        beginOperation(state: .planning(session)) { serial in
            do {
                let outcome = try await self.dataSource.plan(request)
                guard self.owns(serial) else { return }
                self.accept(outcome, session: session)
            } catch {
                guard self.owns(serial) else { return }
                self.state = .failed(session, .unavailable)
            }
        }
    }

    private func accept(
        _ outcome: PlanningOutcome,
        session: PlanningCommandSession,
        adaptive: Bool = false
    ) {
        if !adaptive {
            adaptiveTriggerReasons = []
            adaptiveAssessment = nil
        }
        staleReason = nil
        switch outcome {
        case .noAdditionalTime:
            state = .failed(session, .unavailable)
        case .resolutionRequired(let options):
            state = .resolutionRequired(session, mapper.resolutions(options, session: session))
        case .proposals(let set):
            if let primary = set.primary {
                state = .proposalReview(session, set, mapper.proposal(primary, session: session))
            } else {
                state = .tradeoffQuestion(session, set, mapper.tradeoff(set, session: session))
            }
        }
    }

    private func makeRequest() throws -> PlanningRequest {
        let referenceNow = now()
        return PlanningRequest(
            now: referenceNow,
            horizon: try PlanningWeek(calendar: calendar).horizon(now: referenceNow),
            capacityAuthority: .userRequestedCandidateTime
        )
    }

    private func persistAndPlan(
        _ confirmed: [ConfirmedCommitmentIntent],
        clears: [PlanningIntentLogicalKey] = [],
        origin: ConfirmedPlanningIntentOrigin,
        session: PlanningCommandSession
    ) {
        let confirmation: ConfirmedIntentConfirmationDraft
        let request: PlanningRequest
        do {
            confirmation = try ConfirmedIntentConfirmationDraft(
                intents: confirmed,
                clears: clears,
                origin: origin,
                confirmedAt: now(),
                basedOnRevision: session.context.revision,
                revisionScope: session.loaded.build.scope
            )
            request = try makeRequest()
        } catch {
            state = .failed(session, .interpretationUnavailable)
            return
        }

        beginOperation(state: .planning(session)) { serial in
            do {
                do {
                    _ = try await self.dataSource.confirm(confirmation)
                } catch let error as ConfirmedIntentStoreError {
                    guard case .stale = error else { throw error }
                    guard self.owns(serial) else { return }
                    // Nothing was stored. The schedule and the list are read again, and the list
                    // keeps its changes for 계획 다시 세우기.
                    self.reload(staleReason: .list)
                    return
                }
                let loaded = try await self.dataSource.load(request)
                let list = try await self.dataSource.weeklyPlanList(request.now)
                let refreshed = PlanningCommandSession(
                    loaded: loaded,
                    confirmedIntents: loaded.build.snapshot.intentInputs
                )
                let outcome = try await self.dataSource.plan(request)
                guard self.owns(serial) else { return }
                // What the list held is stored now, so it reads the stored values back.
                self.listDraft = WeeklyPlanListDraft()
                self.accept(list: list)
                self.accept(outcome, session: refreshed)
                self.executionFeedbackCoordinator?.refresh(trigger: .intentConfirmed)
            } catch {
                guard self.owns(serial) else { return }
                self.state = .failed(session, .unavailable)
            }
        }
    }

    /// A new read of the list. A list of another week starts with no changes.
    private func accept(list source: WeeklyPlanListSource) {
        if listSource?.week != source.week {
            listDraft = WeeklyPlanListDraft()
        }
        listSource = source
        rebuildList()
    }

    private func rebuildList() {
        guard let listSource else {
            weeklyList = nil
            return
        }
        weeklyList = try? WeeklyPlanListBuilder(calendar: calendar).build(listSource, draft: listDraft)
    }

    /// Makes a change in the list's draft. A shown proposal, question, or result no longer
    /// answers the list, so the screen goes back to 계획 세우기, as 수정 요청 does.
    private func changeList(_ change: (inout WeeklyPlanListDraft) -> Void) {
        guard canChangeList, let session else { return }
        var draft = listDraft
        change(&draft)
        guard draft != listDraft else { return }
        listDraft = draft
        rebuildList()
        dropPlanningResult(session)
    }

    private func dropPlanningResult(_ session: PlanningCommandSession) {
        switch state {
        case .idle:
            break
        default:
            adaptiveTriggerReasons = []
            adaptiveAssessment = nil
            staleReason = nil
            state = .idle(session)
        }
    }

    /// The level a project's task is picked at: its project's this week, as the list shows it.
    /// A standalone task is picked at its default, or 유지.
    private func pickLevel(of row: WeeklyPlanListRow) -> PlanningLevel {
        if let section = weeklyList?.projects.first(where: { section in
            (section.tasks + section.otherTasks).contains { $0.source == row.source }
        }) {
            return section.project.level == .rest ? .maintain : section.project.level
        }
        return row.defaultLevel == .rest ? .maintain : row.defaultLevel
    }

    /// The project's tasks with a level of their own (picked in the list, or stored) take the
    /// project's new level; the ones that joined by themselves already follow it.
    private func followProjectLevel(
        _ level: PlanningLevel,
        of project: WeeklyPlanListRow,
        in draft: inout WeeklyPlanListDraft
    ) {
        guard let listSource,
              let list = try? WeeklyPlanListBuilder(calendar: calendar).build(listSource, draft: draft),
              let section = list.projects.first(where: { $0.project.source == project.source }) else { return }
        for task in section.tasks + section.otherTasks
        where task.canChange && task.level != .rest && task.level != level {
            draft.setLevel(level, of: task)
        }
    }

    /// Fills the list's draft from Iru's text (plan §3.6) and reports whether anything changed.
    /// A level word (반드시, 집중, 여유) sets the level; with none an item keeps its level, and
    /// one at 쉼 comes back at its default level, or 유지 (a project's task at its project's). A
    /// routine takes the count, and a 최소 at 집중 or 유지. Hours are dropped: a project has no
    /// amount in the list (Q3), and a task's 예상 시간 is a fact of the task.
    private func fillList(from draft: IruIntentDraft) -> Bool {
        guard canChangeList, let list = weeklyList else { return false }
        var values = listDraft
        var first: CommitmentSource?
        for item in draft.items {
            let source: CommitmentSource = switch item.source {
            case .projectStep(let id): .workItem(workItemID: id)
            default: item.source
            }
            guard let row = list.rows.first(where: { $0.source == source }), row.canChange else { continue }
            let before = values
            // Each value is set only where it differs, so a text that changes nothing adds nothing.
            let shown = values.values[row.source] ?? row.week
            let level = Self.namedLevel(item.policy) ?? (shown.level == .rest ? pickLevel(of: row) : shown.level)
            if level != shown.level { values.setLevel(level, of: row) }
            if row.kind == .routine {
                var count: Int?
                var minimum: Int?
                switch item.policy.allocationTarget {
                case .desired(.occurrences(let value)):
                    count = value.value
                case .band(let band):
                    if case .occurrences(let desired) = band.desired,
                       case .occurrences(let floor) = band.minimum {
                        count = desired.value
                        minimum = floor.value
                    }
                default:
                    break
                }
                if let count, count <= 7, count != (values.values[row.source] ?? row.week).count {
                    values.setCount(count, of: row)
                }
                if let minimum, minimum != (values.values[row.source] ?? row.week).minimum {
                    values.setMinimum(minimum, of: row)
                }
            }
            if values != before, first == nil { first = source }
        }
        guard values != listDraft else { return false }
        listDraft = values
        rebuildList()
        if let first {
            listFocus = WeeklyPlanListFocus(serial: (listFocus?.serial ?? 0) + 1, source: first)
        }
        return true
    }

    /// The level Iru's text names: 반드시, 여유, or 집중. The interpreter reads no word for 유지, so
    /// its intended-and-maintain policy means no level was named.
    private static func namedLevel(_ policy: CommitmentPolicy) -> PlanningLevel? {
        switch (policy.strength, policy.role) {
        case (.required, _): .required
        case (.optional, _): .optional
        case (.intended, .focus): .focus
        case (.intended, .maintain), (.intended, .unspecified): nil
        }
    }

    private func beginOperation(
        state nextState: PlanningCommandUIState,
        operation: @escaping @MainActor (Int) async -> Void
    ) {
        operationSerial += 1
        let serial = operationSerial
        operationTask?.cancel()
        state = nextState
        operationTask = Task { [weak self] in
            guard self != nil else { return }
            await operation(serial)
        }
    }

    private func owns(_ serial: Int) -> Bool {
        !Task.isCancelled && operationSerial == serial
    }
}
