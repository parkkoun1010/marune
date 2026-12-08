import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Phase 6H intent and planning command contracts")
struct Phase6HIntentAndPlanningCommandTests {
    /// Moved in step 1 S5: Iru's text fills the weekly list instead of opening a preview, and the
    /// list's 계획 세우기 is the confirmation, so the stored value's origin is the list's
    /// (`structuredUI`). The text names a level the project does not have, since the list takes no
    /// project hours (Q3).
    @Test("Iru's text fills the weekly list and stays outside planning until 계획 세우기")
    @MainActor
    func unconfirmedIntentIsolation() async throws {
        let fixture = try await Phase6HCoordinatorTestFixture()
        let coordinator = fixture.coordinator()
        coordinator.start()
        await coordinator.waitForCurrentOperation()
        coordinator.setIntentText("Fixture Project 이번 주 반드시")
        coordinator.submitIntent()
        await coordinator.waitForCurrentOperation()

        guard case .idle = coordinator.state else {
            Issue.record("Expected the list to wait for 계획 세우기, got \(coordinator.state)")
            return
        }
        #expect(coordinator.weeklyList?.row("Fixture Project")?.level == .required)
        #expect(coordinator.isListChanged)
        #expect(await fixture.spy.planRequests().isEmpty)
        #expect(await fixture.spy.confirmations().isEmpty)

        coordinator.planNow()
        await coordinator.waitForCurrentOperation()
        let requests = await fixture.spy.planRequests()
        #expect(requests.count == 1)
        #expect(requests[0].intentEvidence.isEmpty)
        let confirmations = await fixture.spy.confirmations()
        #expect(confirmations.count == 1)
        #expect(confirmations[0].origin == .structuredUI)
        #expect(confirmations[0].intents.count == 1)
        // A week value is stored for its Monday week, not for the plan's horizon (step 1).
        #expect(confirmations[0].intents[0].scope == .horizonOverride(
            PlanningWeek(calendar: fixture.store.calendar).overridePeriod(now: fixture.store.now)
        ))
    }

    @Test("Desired-only language never fabricates a minimum")
    @MainActor
    func desiredOnlyHasNoMinimum() async throws {
        let fixture = try await Phase6HCoordinatorTestFixture()
        let catalog = fixture.catalog
        let result = await DeterministicIruIntentInterpreter().interpret(
            IruIntentInterpretationRequest(
                text: "Fixture Project 이번 주 8시간 집중",
                catalog: catalog,
                horizon: fixture.built.context.horizon
            )
        )
        guard case .weeklyDirection(let draft) = result,
              case .desired(.duration(let duration)) = draft.items[0].policy.allocationTarget else {
            Issue.record("Expected desired-only duration")
            return
        }
        #expect(duration.minutes == 480)
        #expect(draft.items[0].policy.allocationTarget.minimum == nil)
    }

    @Test("An active Project can create its first confirmed weekly direction")
    @MainActor
    func unresolvedActiveProjectRemainsInIntentCatalog() async throws {
        let fixture = try Phase6GStoreFixture()
        let context = fixture.persistence.container.mainContext
        let project = try #require(try context.fetch(
            FetchDescriptor<Project>()
        ).first { $0.id == fixture.projectID })
        project.deadline = nil
        try context.save()

        let request = PlanningRequest(
            now: fixture.now,
            horizon: fixture.horizon
        )
        let built = try await fixture.contextBuilder().build(request: request)
        #expect(built.context.commitments.isEmpty)
        let reality = try await fixture.owner.fetchPlanningReality(
            query: PlanningRealityQuery(
                referenceNow: fixture.now,
                calendar: fixture.calendar
            )
        )
        let session = PlanningCommandSession(
            loaded: PlanningCommandLoadedContext(build: built, reality: reality),
            confirmedIntents: []
        )
        let catalog = PlanningCommandPresentationMapper().command(session).intentCatalog
        #expect(catalog.map(\.source) == [.project(projectID: fixture.projectID)])
        #expect(try #require(catalog.first).currentPolicy.allocationTarget
                == AllocationTargetIntent.none)

        let result = await DeterministicIruIntentInterpreter().interpret(
            IruIntentInterpretationRequest(
                text: "Fixture Project 이번 주 1시간",
                catalog: catalog,
                horizon: fixture.horizon
            )
        )
        guard case .weeklyDirection(let draft) = result,
              case .desired(.duration(let duration)) = draft.items.first?.policy.allocationTarget
        else {
            Issue.record("Expected the first explicit weekly direction preview")
            return
        }
        #expect(duration.minutes == 60)
        #expect(draft.items.first?.policy.allocationTarget.minimum == nil)
    }

    @Test("Explicit minimum language creates a typed band")
    @MainActor
    func explicitMinimumCreatesBand() async throws {
        let fixture = try await Phase6HCoordinatorTestFixture()
        let result = await DeterministicIruIntentInterpreter().interpret(
            IruIntentInterpretationRequest(
                text: "Fixture Project 최소 2시간, 목표 5시간",
                catalog: fixture.catalog,
                horizon: fixture.built.context.horizon
            )
        )
        guard case .weeklyDirection(let draft) = result,
              case .band(let band) = draft.items[0].policy.allocationTarget,
              case .duration(let minimum) = band.minimum,
              case .duration(let desired) = band.desired else {
            Issue.record("Expected explicit duration band")
            return
        }
        #expect(minimum.minutes == 120)
        #expect(desired.minutes == 300)
    }

    @Test("Explicit Korean occurrence words preserve minimum and desired band")
    @MainActor
    func explicitKoreanOccurrenceBand() async throws {
        let fixture = try await Phase6HCoordinatorTestFixture()
        let routine = IruIntentCatalogItem(
            source: .routine(routineID: UUID(
                uuidString: "00000000-0000-0000-0000-000000000061"
            )!),
            title: "Fixture Routine",
            currentPolicy: CommitmentPolicy(
                strength: .intended,
                role: .maintain,
                horizon: .weekly,
                allocationTarget: .none
            )
        )
        let result = await DeterministicIruIntentInterpreter().interpret(
            IruIntentInterpretationRequest(
                text: "Fixture Routine은 최소 두 번, 가능하면 세 번",
                catalog: [routine],
                horizon: fixture.built.context.horizon
            )
        )
        guard case .weeklyDirection(let draft) = result,
              let item = draft.items.first(where: {
                  if case .routine = $0.source { return true }
                  return false
              }),
              case .band(let band) = item.policy.allocationTarget,
              case .occurrences(let minimum) = band.minimum,
              case .occurrences(let desired) = band.desired else {
            Issue.record("Expected explicit occurrence band")
            return
        }
        #expect(minimum.value == 2)
        #expect(desired.value == 3)
    }

    @Test("Unknown and ambiguous entities ask for clarification")
    @MainActor
    func ambiguousEntityClarifies() async throws {
        let fixture = try await Phase6HCoordinatorTestFixture()
        let result = await DeterministicIruIntentInterpreter().interpret(
            IruIntentInterpretationRequest(
                text: "존재하지 않는 프로젝트에 집중",
                catalog: fixture.catalog,
                horizon: fixture.built.context.horizon
            )
        )
        guard case .clarificationNeeded = result else {
            Issue.record("Unknown entity must not receive an arbitrary ID")
            return
        }
    }

    @Test("Resolution output precedes proposal review and has no draft")
    @MainActor
    func resolutionBeforeProposal() async throws {
        let option = ResolutionOption(id: "missing", kind: .provideMissingInformation)
        let fixture = try await Phase6HCoordinatorTestFixture(
            outcome: .resolutionRequired([option])
        )
        let coordinator = fixture.coordinator()
        coordinator.start()
        await coordinator.waitForCurrentOperation()
        coordinator.planNow()
        await coordinator.waitForCurrentOperation()

        guard case .resolutionRequired(_, let values) = coordinator.state else {
            Issue.record("Expected resolution UI")
            return
        }
        #expect(values.map(\.id) == [option.id])
    }

    @Test("Policy ambiguity remains a tradeoff question with no hidden proposal")
    @MainActor
    func policyAmbiguityPreserved() async throws {
        let fixture = try await Phase6HCoordinatorTestFixture(ambiguous: true)
        let coordinator = fixture.coordinator()
        coordinator.start()
        await coordinator.waitForCurrentOperation()
        coordinator.planNow()
        await coordinator.waitForCurrentOperation()

        guard case .tradeoffQuestion(_, let set, let question) = coordinator.state else {
            Issue.record("Expected tradeoff question")
            return
        }
        #expect(set.primary == nil)
        #expect(question.options.count == 2)
        #expect(!question.question.isEmpty)
    }

    @Test("Proposal mapping keeps actual, added, moved-from, and moved-to separate")
    @MainActor
    func draftOverlayKinds() async throws {
        let fixture = try await Phase6HCoordinatorTestFixture(includeMove: true)
        let session = PlanningCommandSession(
            loaded: fixture.loaded,
            confirmedIntents: []
        )
        let mapped = PlanningCommandPresentationMapper().proposal(
            fixture.primary,
            session: session
        )
        let kinds = Set(mapped.overlayItems.map(\.kind))
        #expect(kinds.contains(.actual))
        #expect(kinds.contains(.draftAdded))
        #expect(kinds.contains(.draftMovedFrom))
        #expect(kinds.contains(.draftMovedTo))
        #expect(mapped.overlayItems.allSatisfy { !$0.title.isEmpty })
    }

    /// Two standalone tasks used to read as "할 일" twice, so the user could not tell
    /// which one to direct or which one a proposal placed (2026-11-09). Moved in step 1 S5: the
    /// 이번 주 목표 card it read is now the weekly list.
    @Test("Standalone work items keep their own titles in the weekly list, catalog, and preview")
    @MainActor
    func standaloneWorkItemTitles() async throws {
        let store = try Phase6GStoreFixture()
        let context = store.persistence.container.mainContext
        let area = try #require(try context.fetch(FetchDescriptor<LifeArea>()).first)
        let task = WorkItem(
            title: "과제 제출",
            estimatedMinutes: 120,
            standaloneLifeArea: area,
            createdAt: store.now.addingTimeInterval(-86_400)
        )
        context.insert(task)
        try context.save()

        let built = try await store.contextBuilder().build(request: PlanningRequest(
            now: store.now,
            horizon: store.horizon,
            intentEvidence: [
                try Phase6GTestSupport.requiredProjectIntent(projectID: store.projectID),
                // Picked for this week: a stored level alone no longer brings a task into the
                // week (step 1).
                .confirmed(try ConfirmedCommitmentIntent(
                    commitmentSource: .workItem(workItemID: task.id),
                    policy: CommitmentPolicy(
                        strength: .required,
                        role: .focus,
                        horizon: .until(store.horizon.end),
                        allocationTarget: .none
                    ),
                    intentSource: .horizonOverride,
                    scope: .horizonOverride(store.horizon)
                ))
            ]
        ))
        let reality = try await store.owner.fetchPlanningReality(query: PlanningRealityQuery(
            referenceNow: store.now,
            calendar: store.calendar
        ))
        let session = PlanningCommandSession(
            loaded: PlanningCommandLoadedContext(build: built, reality: reality),
            confirmedIntents: []
        )
        let mapper = PlanningCommandPresentationMapper()
        let command = mapper.command(session)
        let list = try WeeklyPlanListBuilder(calendar: store.calendar).build(
            try await store.owner.weeklyPlanListSource(
                now: store.now,
                week: PlanningWeek(calendar: store.calendar).overridePeriod(now: store.now)
            )
        )
        #expect(list.rows.map(\.title).contains("과제 제출"))
        #expect(!list.rows.map(\.title).contains("할 일"))
        #expect(command.intentCatalog.contains {
            $0.source == .workItem(workItemID: task.id) && $0.title == "과제 제출"
        })

        let item = try #require(built.context.workGraph.items.first {
            if case .standaloneWorkItem(let id, _) = $0.source { return id == task.id }
            return false
        })
        let base = try await store.proposal(forceValidBuilder: true)
        let template = try #require(base.scheduleCandidates.first)
        let proposal = PlanningProposal(
            id: base.id,
            revision: base.revision,
            allocationPlanKey: base.allocationPlanKey,
            allocationPlan: base.allocationPlan,
            scheduleCandidates: [ScheduleCandidate(
                commitmentID: item.commitmentID,
                workItemID: item.id,
                allocationGrantKey: template.allocationGrantKey,
                allocatedAmount: template.allocatedAmount,
                interval: template.interval,
                tier: template.tier,
                reasons: template.reasons
            )],
            existingBlockChanges: base.existingBlockChanges,
            projectedState: base.projectedState,
            tradeoffs: base.tradeoffs,
            quality: base.quality,
            searchEvidence: base.searchEvidence,
            reasons: base.reasons,
            validation: base.validation,
            revisionScope: base.revisionScope
        )
        let preview = mapper.proposal(proposal, session: session)
        #expect(preview.overlayItems.contains {
            $0.kind == .draftAdded && $0.title == "과제 제출"
        })
    }

    /// The preview read "Tue 7:00 AM–9:00 AM" on a Korean device: the app ships no
    /// Korean localization, so the default locale was English (2026-11-09).
    @Test("Proposal times read in Korean")
    func proposalTimesReadInKorean() throws {
        let start = Phase6GTestSupport.now
        let interval = try PlanningTimeInterval(start: start, end: start.addingTimeInterval(7_200))
        for text in [
            PlanningCommandPresentationMapper.intervalText(interval),
            PlanningCommandPresentationMapper.dateText(start)
        ] {
            #expect(text.contains("오전") || text.contains("오후"), "\(text)")
            #expect(!text.contains("AM") && !text.contains("PM"), "\(text)")
        }
    }

    /// A row of 계획 제안 gives its time as "(수) 20:00–20:20", the weekday of the start and 24-hour
    /// HH:mm as Plan writes a proposal (박건, 2026-11-26). The calendar's own language does not
    /// decide it, and its time zone does.
    @Test("A preview row reads its time as a weekday and 24-hour HH:mm")
    func previewRowTimeIsAWeekdayAndTwentyFourHourClock() throws {
        let calendar = Phase6BTestSupport.calendar() // Asia/Seoul, en_US_POSIX
        func interval(day: Int, hour: Int, minute: Int, minutes: Int) throws -> PlanningTimeInterval {
            let start = try #require(calendar.date(from: DateComponents(
                year: 2026, month: 11, day: day, hour: hour, minute: minute
            )))
            return try PlanningTimeInterval(
                start: start,
                end: start.addingTimeInterval(TimeInterval(minutes * 60))
            )
        }

        // 2026-11-25 is a Wednesday.
        let evening = try interval(day: 25, hour: 20, minute: 0, minutes: 20)
        #expect(PlanningCommandPresentationMapper.rowTimeText(evening, calendar: calendar) == "(수) 20:00–20:20")
        // A stored block off the quarter hours shows its minutes as they are.
        let stored = try interval(day: 26, hour: 13, minute: 8, minutes: 30)
        #expect(PlanningCommandPresentationMapper.rowTimeText(stored, calendar: calendar) == "(목) 13:08–13:38")
        // Thursday 07:00 in Seoul is Wednesday 22:00 in UTC: the weekday follows the calendar too.
        let morning = try interval(day: 26, hour: 7, minute: 0, minutes: 30)
        var utc = calendar
        utc.timeZone = try #require(TimeZone(identifier: "UTC"))
        #expect(PlanningCommandPresentationMapper.rowTimeText(morning, calendar: utc) == "(수) 22:00–22:30")
    }

    /// 주의 says a deadline's room, or its shortage with "부족" in front. The 시간 여유 card said it
    /// too until 2026-11-27, when it was removed.
    @Test("A deadline in 주의 reads as room, or as a shortage once its slack is negative")
    @MainActor
    func deadlineInAttentionReadsAsRoomOrShortage() async throws {
        let fixture = try await Phase6HCoordinatorTestFixture()
        let build = fixture.loaded.build
        let old = build.context

        func item(slackMinutes: Int) -> PlanningAttentionViewData? {
            let bottleneck = PressureBottleneck(
                scope: .requiredOnly,
                boundary: old.now.addingTimeInterval(86_400),
                kind: .deadline,
                slack: TimeSlack(minutes: slackMinutes),
                workItemIDs: []
            )
            let context = PlanningContext(
                revision: old.revision,
                now: old.now,
                horizon: old.horizon,
                commitments: old.commitments,
                workGraph: old.workGraph,
                resources: old.resources,
                demandEstimates: old.demandEstimates,
                timeState: PlanningTimeState(
                    temporalPressure: TemporalPressure(
                        profiles: old.timeState.temporalPressure.profiles,
                        bottlenecks: [bottleneck]
                    ),
                    sustainabilityState: old.timeState.sustainabilityState,
                    allocationAlignment: old.timeState.allocationAlignment
                ),
                routinePeriodTargetEvidence: old.routinePeriodTargetEvidence,
                proposalCancellationReadModel: old.proposalCancellationReadModel,
                workItemRequest: old.workItemRequest,
                workItemRequestParentAggregate: old.workItemRequestParentAggregate
            )
            let loaded = PlanningCommandLoadedContext(
                build: PlanningContextBuildResult(
                    scope: build.scope,
                    snapshot: build.snapshot,
                    context: context,
                    persistenceRevision: build.persistenceRevision,
                    lifeAreaRequirement: build.lifeAreaRequirement
                ),
                reality: fixture.loaded.reality
            )
            return PlanningCommandPresentationMapper().command(PlanningCommandSession(
                loaded: loaded,
                confirmedIntents: []
            )).attention.first { $0.id.hasPrefix("pressure:") }
        }

        let deadline = PlanningCommandPresentationMapper.dateText(old.now.addingTimeInterval(86_400))
        let room = try #require(item(slackMinutes: 120))
        #expect(room.title == "여유가 적은 기한")
        #expect(room.detail == "\(deadline)까지 2시간")
        let short = try #require(item(slackMinutes: -120))
        #expect(short.title == "시간 부족")
        #expect(short.detail == "\(deadline)까지 부족 2시간")
        #expect(item(slackMinutes: -45)?.detail == "\(deadline)까지 부족 45분")
    }

    @Test("Proposal edit discards the exact draft and returns to replan input")
    @MainActor
    func editMeansReplan() async throws {
        let fixture = try await Phase6HCoordinatorTestFixture()
        let coordinator = fixture.coordinator()
        coordinator.start()
        await coordinator.waitForCurrentOperation()
        coordinator.planNow()
        await coordinator.waitForCurrentOperation()
        coordinator.requestProposalChange()
        guard case .idle = coordinator.state else {
            Issue.record("Proposal mutation must not remain actionable")
            return
        }
    }

    @Test("Approval uses exact Phase 6G content identity and double tap is single-flight")
    @MainActor
    func exactApprovalAndSingleFlight() async throws {
        let fixture = try await Phase6HCoordinatorTestFixture(applyDelay: .milliseconds(100))
        let coordinator = fixture.coordinator()
        coordinator.start()
        await coordinator.waitForCurrentOperation()
        coordinator.planNow()
        await coordinator.waitForCurrentOperation()
        coordinator.approve()
        coordinator.approve()
        await coordinator.waitForCurrentOperation()

        let approvals = await fixture.spy.approvals()
        #expect(approvals.count == 1)
        #expect(approvals[0].proposalID == fixture.primary.id)
        #expect(approvals[0].proposalFingerprint == PlanningProposalContentIdentity.make(
            fixture.primary
        ))
        #expect(approvals[0].context == .initial)
        guard case .applied = coordinator.state else {
            Issue.record("Expected applied state")
            return
        }
    }

    @Test("A fresh adaptive entry is preview-only until exact adjustment approval")
    @MainActor
    func adaptiveEntryRequiresExactApproval() async throws {
        let fixture = try await Phase6HCoordinatorTestFixture(includeMove: true)
        let coordinator = fixture.coordinator()
        let overlap = try PlanningTimeInterval(
            start: fixture.store.now.addingTimeInterval(2 * 3_600),
            end: fixture.store.now.addingTimeInterval(3 * 3_600)
        )
        let assessment = try ReplanNeedAssessment(
            basedOnRevision: fixture.built.context.revision,
            observedAsOf: fixture.built.scope.referenceNow,
            evaluatedScope: fixture.built.scope,
            reasons: [.futureScheduleConflict(
                blockID: fixture.store.existingBlockID,
                conflictingBlockID: UUID(
                    uuidString: "00000000-0000-0000-0000-000000006799"
                )!,
                overlap: overlap,
                commitmentID: nil
            )]
        )
        let entry = ExecutionFeedbackReviewEntry(
            assessment: assessment,
            outcome: fixture.outcome,
            session: PlanningCommandSession(
                loaded: fixture.loaded,
                confirmedIntents: fixture.loaded.build.snapshot.intentInputs
            ),
            triggerReasons: [AdaptiveTriggerReason(text: "현재 미래 일정에 겹침이 생겼습니다.", isShownByRows: true)]
        )

        coordinator.presentAdaptiveReview(entry)

        guard case .proposalReview = coordinator.state else {
            Issue.record("Expected the existing adaptive Proposal review")
            return
        }
        #expect(coordinator.isAdaptiveReview)
        #expect(await fixture.spy.approvals().isEmpty)

        coordinator.start()
        await coordinator.waitForCurrentOperation()
        guard case .proposalReview = coordinator.state else {
            Issue.record("Opening the review must not replace it with ordinary planning")
            return
        }
        coordinator.approve()
        await coordinator.waitForCurrentOperation()

        let approvals = await fixture.spy.approvals()
        #expect(approvals.count == 1)
        #expect(approvals.first?.context == .adaptive(assessment))
    }

    @Test("Stale apply drops proposal and never merges")
    @MainActor
    func staleNoMerge() async throws {
        let fixture = try await Phase6HCoordinatorTestFixture(staleApply: true)
        let coordinator = fixture.coordinator()
        coordinator.start()
        await coordinator.waitForCurrentOperation()
        coordinator.planNow()
        await coordinator.waitForCurrentOperation()
        coordinator.approve()
        await coordinator.waitForCurrentOperation()
        guard case .stale = coordinator.state else {
            Issue.record("Stale proposal must become non-actionable")
            return
        }
        #expect(await fixture.spy.approvals().count == 1)
    }

    @Test("Latest planning run owns the UI result")
    @MainActor
    func latestRunWins() async throws {
        let fixture = try await Phase6HCoordinatorTestFixture(
            planDelays: [.milliseconds(200), .milliseconds(10)]
        )
        let coordinator = fixture.coordinator()
        coordinator.start()
        await coordinator.waitForCurrentOperation()
        coordinator.planNow()
        coordinator.cancel()
        coordinator.planNow()
        await coordinator.waitForCurrentOperation()
        guard case .proposalReview = coordinator.state else {
            Issue.record("Newest planning run should own the state")
            return
        }
        #expect(await fixture.spy.planRequests().count == 2)
    }

    @Test("Iru contracts contain no persistence or apply capability")
    func iruAuthorityBoundary() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let contracts = try String(contentsOf: root.appendingPathComponent(
            "Marune/AppCore/Planning/Iru/IruIntentContracts.swift"
        ), encoding: .utf8)
        let interpreter = try String(contentsOf: root.appendingPathComponent(
            "Marune/AppCore/Planning/Iru/DeterministicIruIntentInterpreter.swift"
        ), encoding: .utf8)
        for forbidden in ["ScheduleStoreActor", "ModelContext", "PlanningApplyService", "EventKit"] {
            #expect(!contracts.contains(forbidden))
            #expect(!interpreter.contains(forbidden))
        }
    }
}

private actor Phase6HCoordinatorSpy {
    private var requests: [PlanningRequest] = []
    private var receivedConfirmations: [ConfirmedIntentConfirmationDraft] = []
    private var receivedApprovals: [PlanningApproval] = []
    private var planIndex = 0
    let outcome: PlanningOutcome
    let planDelays: [Duration]
    let applyDelay: Duration
    let staleApply: Bool

    init(
        outcome: PlanningOutcome,
        planDelays: [Duration],
        applyDelay: Duration,
        staleApply: Bool
    ) {
        self.outcome = outcome
        self.planDelays = planDelays
        self.applyDelay = applyDelay
        self.staleApply = staleApply
    }

    func plan(_ request: PlanningRequest) async throws -> PlanningOutcome {
        requests.append(request)
        let index = planIndex
        planIndex += 1
        if index < planDelays.count { try await Task.sleep(for: planDelays[index]) }
        return outcome
    }

    func confirm(
        _ draft: ConfirmedIntentConfirmationDraft
    ) -> ConfirmedIntentWriteResult {
        receivedConfirmations.append(draft)
        return ConfirmedIntentWriteResult(
            inserted: draft.intents.count,
            updated: 0,
            deleted: 0,
            unchanged: 0
        )
    }

    func apply(
        proposal: PlanningProposal,
        approval: PlanningApproval
    ) async throws -> PlanningApplyResult {
        receivedApprovals.append(approval)
        if applyDelay != .zero { try await Task.sleep(for: applyDelay) }
        if staleApply {
            throw PlanningApplyError.staleProposal(
                proposal: proposal.revision,
                current: PlanningRevision(rawValue: "changed")
            )
        }
        return .noChanges(proposalID: proposal.id, revision: proposal.revision)
    }

    func planRequests() -> [PlanningRequest] { requests }
    func confirmations() -> [ConfirmedIntentConfirmationDraft] { receivedConfirmations }
    func approvals() -> [PlanningApproval] { receivedApprovals }
}

@MainActor
private struct Phase6HCoordinatorTestFixture {
    let store: Phase6GStoreFixture
    let built: PlanningContextBuildResult
    let loaded: PlanningCommandLoadedContext
    let primary: PlanningProposal
    let spy: Phase6HCoordinatorSpy
    let outcome: PlanningOutcome

    var catalog: [IruIntentCatalogItem] {
        PlanningCommandPresentationMapper().command(PlanningCommandSession(
            loaded: loaded,
            confirmedIntents: []
        )).intentCatalog
    }

    init(
        outcome fixedOutcome: PlanningOutcome? = nil,
        ambiguous: Bool = false,
        includeMove: Bool = false,
        planDelays: [Duration] = [],
        applyDelay: Duration = .zero,
        staleApply: Bool = false
    ) async throws {
        store = try Phase6GStoreFixture(existing: includeMove ? .systemMovable : nil)
        built = try await store.built()
        let reality = try await store.owner.fetchPlanningReality(query: PlanningRealityQuery(
            referenceNow: store.now,
            calendar: store.calendar
        ))
        loaded = PlanningCommandLoadedContext(build: built, reality: reality)
        if includeMove {
            let block = try #require(reality.scheduledBlocks.first)
            primary = try await store.proposal(move: ExistingBlockChange(
                blockID: block.id,
                before: try PlanningTimeInterval(
                    start: block.plannedStart,
                    end: block.plannedEnd
                ),
                after: try PlanningTimeInterval(
                    start: block.plannedStart.addingTimeInterval(3_600),
                    end: block.plannedEnd.addingTimeInterval(3_600)
                ),
                cost: .low
            ), forceValidBuilder: true)
        } else {
            primary = try await store.proposal(forceValidBuilder: true)
        }
        let alternate = PlanningProposal(
            id: PlanningProposalID(rawValue: primary.id.rawValue + "-alternative"),
            revision: primary.revision,
            allocationPlanKey: primary.allocationPlanKey + "-alternative",
            allocationPlan: primary.allocationPlan,
            scheduleCandidates: primary.scheduleCandidates,
            existingBlockChanges: primary.existingBlockChanges,
            projectedState: primary.projectedState,
            tradeoffs: primary.tradeoffs,
            quality: primary.quality,
            searchEvidence: primary.searchEvidence,
            reasons: primary.reasons,
            validation: .valid,
            revisionScope: primary.revisionScope
        )
        if let fixedOutcome {
            outcome = fixedOutcome
        } else if ambiguous {
            outcome = .proposals(try RankedProposalSet(
                primary: nil,
                alternatives: [primary, alternate],
                ambiguity: .allocationPreferenceRequired([primary.id, alternate.id])
            ))
        } else {
            outcome = .proposals(try RankedProposalSet(
                primary: primary,
                alternatives: [],
                ambiguity: nil
            ))
        }
        spy = Phase6HCoordinatorSpy(
            outcome: outcome,
            planDelays: planDelays,
            applyDelay: applyDelay,
            staleApply: staleApply
        )
    }

    func coordinator() -> PlanningCommandCoordinator {
        let owner = store.owner
        let calendar = store.calendar
        return PlanningCommandCoordinator(
            dataSource: PlanningCommandDataSource(
                load: { _ in loaded },
                confirm: { draft in await spy.confirm(draft) },
                plan: { request in try await spy.plan(request) },
                apply: { proposal, approval in
                    try await spy.apply(proposal: proposal, approval: approval)
                },
                // The weekly list reads the fixture's store, as the live data source does (S5).
                weeklyPlanList: { now in
                    try await owner.weeklyPlanListSource(
                        now: now,
                        week: PlanningWeek(calendar: calendar).overridePeriod(now: now)
                    )
                }
            ),
            calendar: store.calendar,
            now: { store.now }
        )
    }
}

/// 계획 제안 shows a row to each change, and above a plan that leaves its place what stays put and
/// overlapped that place (박건, 2026-11-30).
@Suite("계획 제안 rows")
struct ProposalRowTests {
    let calendar = Phase6BTestSupport.calendar()

    func interval(_ hour: Int, minutes: Int = 60) throws -> PlanningTimeInterval {
        let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: hour)))
        return try PlanningTimeInterval(start: start, end: start.addingTimeInterval(TimeInterval(minutes * 60)))
    }

    func item(
        _ id: String,
        _ kind: DraftCalendarOverlayKind,
        _ interval: PlanningTimeInterval,
        block: UUID? = nil,
        blocksPlanning: Bool = true
    ) -> DraftCalendarOverlayItem {
        DraftCalendarOverlayItem(
            id: id, title: id, interval: interval, kind: kind,
            relatedBlockID: block, blocksPlanning: blocksPlanning
        )
    }

    @Test("A move comes after what holds its time and overlapped its old place, and no other of the week")
    func moveComesAfterWhatOverlappedItsOldPlace() throws {
        let study = UUID()
        let oldPlace = try interval(10)
        let items = [
            item("actual:study", .actual, oldPlace, block: study),
            item("actual:meeting", .actual, try interval(10, minutes: 30), block: UUID()),
            item("actual:lunch", .actual, try interval(12), block: UUID()),
            // An all-day note overlaps every hour of the day and holds none of them.
            item("actual:note", .actual, try interval(0, minutes: 24 * 60), block: UUID(), blocksPlanning: false),
            item("moved-from:study", .draftMovedFrom, oldPlace, block: study),
            item("moved-to:study", .draftMovedTo, try interval(14), block: study),
            item("added:reading", .draftAdded, try interval(16)),
        ]
        let rows = ProposalRow.rows(in: items)
        #expect(rows.map(\.id) == ["actual:meeting", "moved-to:study", "added:reading"])
        #expect(rows.map(\.movedFrom) == [nil, oldPlace, nil])
    }

    @Test("What two moves overlapped shows once, above the first of them")
    func whatTwoMovesOverlappedShowsOnce() throws {
        let first = UUID()
        let second = UUID()
        let items = [
            item("actual:meeting", .actual, try interval(9, minutes: 180), block: UUID()),
            item("actual:first", .actual, try interval(9), block: first),
            item("actual:second", .actual, try interval(10), block: second),
            item("moved-from:first", .draftMovedFrom, try interval(9), block: first),
            item("moved-from:second", .draftMovedFrom, try interval(10), block: second),
            item("moved-to:first", .draftMovedTo, try interval(14), block: first),
            item("moved-to:second", .draftMovedTo, try interval(15), block: second),
        ]
        #expect(ProposalRow.rows(in: items).map(\.id) == ["actual:meeting", "moved-to:first", "moved-to:second"])
    }

    @Test("A plan left to rest comes after what takes its time")
    func planLeftToRestComesAfterWhatTakesItsTime() throws {
        let piano = UUID()
        let items = [
            item("actual:appointment", .actual, try interval(18), block: UUID()),
            item("actual:piano", .actual, try interval(18), block: piano),
            item("cancelled:piano", .draftCancelled, try interval(18), block: piano),
        ]
        #expect(ProposalRow.rows(in: items).map(\.id) == ["actual:appointment", "cancelled:piano"])
    }
}
