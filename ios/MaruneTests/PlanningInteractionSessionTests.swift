import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Planning Interaction presentation session")
@MainActor
struct PlanningInteractionSessionTests {
    private let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "ko_KR")
        value.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return value
    }()

    private let now = Date(timeIntervalSince1970: 1_788_763_800)

    @Test("선택한 마지막 날짜는 다음 자정 전까지 포함하고 기간을 자동 선택하지 않는다")
    func explicitInclusivePeriod() throws {
        let target = target(id: UUID())
        var input = PlanningInteractionInput()

        #expect(input.selectedStartDate == nil)
        #expect(input.selectedEndDate == nil)
        #expect(throws: PlanningInteractionInputError.self) {
            _ = try input.makeRequest(target: target, now: now, calendar: calendar)
        }

        input.requestedMinutes = 95
        input.selectedStartDate = calendar.startOfDay(for: now)
        input.selectedEndDate = try #require(
            calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now))
        )
        let request = try input.makeRequest(target: target, now: now, calendar: calendar)

        #expect(request.requestedDuration.minutes == 95)
        #expect(request.selectedPeriod.start == now)
        #expect(
            request.selectedPeriod.end
                == calendar.date(byAdding: .day, value: 3, to: calendar.startOfDay(for: now))
        )
        #expect(request.placement == .singleBlock)
        #expect(request.mutationPolicy == .createOnly)
    }

    @Test("새 요청은 오늘을 기본 기간으로 즉시 유효하게 연다")
    func beginDefaultsToCurrentDay() throws {
        let operations = PlanningInteractionSessionOperations(
            generate: { _ in throw TestFailure.named("unexpected generate") },
            apply: { _, _ in throw TestFailure.named("unexpected apply") }
        )
        let session = PlanningInteractionSession(
            operations: operations,
            calendar: calendar,
            now: { now }
        )
        let expectedDay = calendar.startOfDay(for: now)

        session.begin(target: target(id: UUID(), estimatedMinutes: 60))

        #expect(session.input.selectedStartDate == expectedDay)
        #expect(session.input.selectedEndDate == expectedDay)
        #expect(session.canRequestProposal)
        let request = try session.input.makeRequest(
            target: try #require(session.target),
            now: now,
            calendar: calendar
        )
        #expect(request.selectedPeriod.start == now)
        #expect(request.selectedPeriod.end == calendar.date(
            byAdding: .day,
            value: 1,
            to: expectedDay
        ))
    }

    @Test("mode 왕복은 transient amount와 기간 draft를 semantic 변환 없이 보존한다")
    func modeRoundTripPreservesDraftWithoutConversion() throws {
        let session = makeIdleSession()
        session.begin(target: target(id: UUID()))
        session.setRequestedMinutes(47)
        session.selectPeriodPreset(.sevenDays)
        let originalStart = session.input.selectedStartDate
        let originalEnd = session.input.selectedEndDate

        session.setMode(.allocation)
        let allocation = try session.input.makeRequest(
            target: try #require(session.target),
            now: now,
            calendar: calendar
        )
        session.setMode(.buffer)
        session.setMode(.completion)

        #expect(allocation.mode == .allocation)
        #expect(allocation.requestedDuration.minutes == 47)
        #expect(session.input.mode == .completion)
        #expect(session.input.requestedMinutes == 47)
        #expect(session.input.selectedStartDate == originalStart)
        #expect(session.input.selectedEndDate == originalEnd)
    }

    @Test("7일은 오늘 포함 7 calendar days이고 오늘은 현재부터 시작한다")
    func quickPeriodsUseInclusiveCalendarDaysAndCurrentTodayStart() throws {
        let session = makeIdleSession()
        session.begin(target: target(id: UUID()))
        session.setRequestedMinutes(60)

        session.selectPeriodPreset(.today)
        let todayRequest = try session.input.makeRequest(
            target: try #require(session.target),
            now: now,
            calendar: calendar
        )
        #expect(todayRequest.selectedPeriod.start == now)
        #expect(todayRequest.selectedPeriod.end == calendar.date(
            byAdding: .day,
            value: 1,
            to: calendar.startOfDay(for: now)
        ))

        session.selectPeriodPreset(.sevenDays)
        let sevenDayRequest = try session.input.makeRequest(
            target: try #require(session.target),
            now: now,
            calendar: calendar
        )
        #expect(sevenDayRequest.selectedPeriod.start == now)
        #expect(sevenDayRequest.selectedPeriod.end == calendar.date(
            byAdding: .day,
            value: 7,
            to: calendar.startOfDay(for: now)
        ))
    }

    @Test("마감 전 quick period는 date-only와 exact 경계를 그대로 존중한다")
    func deadlineQuickPeriodPreservesTypedBoundary() throws {
        let day = calendar.startOfDay(for: now)
        let deadlineDay = try #require(calendar.date(byAdding: .day, value: 2, to: day))
        let dateOnly = try WorkItemDeadline.dateOnly(
            localDateKey: PlanningLocalDateKey(
                date: deadlineDay,
                calendar: calendar
            ).canonicalValue,
            timeZoneIdentifier: calendar.timeZone.identifier
        )
        let dateOnlySession = makeIdleSession()
        dateOnlySession.begin(target: target(id: UUID(), deadline: dateOnly))
        dateOnlySession.setRequestedMinutes(60)
        dateOnlySession.selectPeriodPreset(.beforeDeadline)
        let dateOnlyRequest = try dateOnlySession.input.makeRequest(
            target: try #require(dateOnlySession.target),
            now: now,
            calendar: calendar
        )
        #expect(dateOnlyRequest.selectedPeriod.end == calendar.date(
            byAdding: .day,
            value: 1,
            to: deadlineDay
        ))

        let exact = now.addingTimeInterval(2 * 86_400 + 13 * 60)
        let exactSession = makeIdleSession()
        exactSession.begin(target: target(
            id: UUID(),
            deadline: .exactDateTime(exact)
        ))
        exactSession.setRequestedMinutes(60)
        exactSession.selectPeriodPreset(.beforeDeadline)
        let exactRequest = try exactSession.input.makeRequest(
            target: try #require(exactSession.target),
            now: now,
            calendar: calendar
        )
        #expect(exactRequest.selectedPeriod.end == exact)
    }

    @Test("시작일을 종료일 뒤로 옮기면 종료일도 같은 날로 전진한다")
    func movingStartPastEndMovesEndForward() throws {
        let session = makeIdleSession()
        session.begin(target: target(id: UUID()))
        session.setRequestedMinutes(60)
        let laterStart = try #require(calendar.date(
            byAdding: .day,
            value: 2,
            to: calendar.startOfDay(for: now)
        ))

        session.setSelectedStartDate(laterStart)

        #expect(session.input.selectedStartDate == laterStart)
        #expect(session.input.selectedEndDate == laterStart)
        #expect(session.canRequestProposal)
    }

    @Test("시작일 뒤의 종료일은 시작일을 바꿔도 유지한다")
    func movingStartBeforeLaterEndKeepsEnd() throws {
        let session = makeIdleSession()
        session.begin(target: target(id: UUID()))
        session.setRequestedMinutes(60)
        let day = calendar.startOfDay(for: now)
        let laterEnd = try #require(calendar.date(byAdding: .day, value: 3, to: day))
        let movedStart = try #require(calendar.date(byAdding: .day, value: 2, to: day))
        session.setSelectedEndDate(laterEnd)

        session.setSelectedStartDate(movedStart)

        #expect(session.input.selectedStartDate == movedStart)
        #expect(session.input.selectedEndDate == laterEnd)
        #expect(session.canRequestProposal)
    }

    @Test("기존 일정과 겹치는 미지원 요청은 일반 실패가 아니라 안내 가능한 실패로 남는다")
    func unsupportedExistingScheduleFailureIsNotGenericOperationFailure() async {
        let operations = PlanningInteractionSessionOperations(
            generate: { _ in
                throw PlanningError.existingScheduleRequiresAllocation
            },
            apply: { _, _ in throw TestFailure.named("unexpected apply") }
        )
        let session = PlanningInteractionSession(
            operations: operations,
            calendar: calendar,
            now: { now }
        )
        session.begin(target: target(id: UUID(), estimatedMinutes: 90))
        session.requestProposal()
        await session.waitForCurrentOperation()

        #expect(session.phase == .failed(.existingScheduleRequiresAllocation))
        #expect(session.input.mode == .completion)
        #expect(session.input.requestedMinutes == 90)
    }

    @Test("보류인 할 일에 시간을 잡으면 보류라고 말하는 실패로 남고 제안은 없다 (2026-11-22)")
    func aTaskOnHoldFailsWithWordsThatSayBoryu() async {
        let operations = PlanningInteractionSessionOperations(
            generate: { _ in
                throw PlanningError.workItemOnHold
            },
            apply: { _, _ in throw TestFailure.named("unexpected apply") }
        )
        let session = PlanningInteractionSession(
            operations: operations,
            calendar: calendar,
            now: { now }
        )
        session.begin(target: target(id: UUID(), estimatedMinutes: 90))
        session.requestProposal()
        await session.waitForCurrentOperation()

        #expect(session.phase == .failed(.workItemOnHold))
        #expect(session.generated == nil)
        #expect(WorkItemStage.onHoldFindingTimeMessage == "보류인 할 일이에요. 상태를 바꾼 뒤 시간을 잡아 주세요.")
    }

    @Test("취소는 늦은 생성 완료의 소유권을 폐기하고 승인 쓰기를 호출하지 않는다")
    func cancellationOwnsLateCompletionAndWritesZero() async throws {
        let gate = AsyncGate()
        let applyCounter = CallCounter()
        let operations = PlanningInteractionSessionOperations(
            generate: { _ in
                await gate.wait()
                throw TestFailure.named("late")
            },
            apply: { _, _ in
                await applyCounter.increment()
                throw TestFailure.named("unexpected apply")
            }
        )
        let session = PlanningInteractionSession(
            operations: operations,
            calendar: calendar,
            now: { now }
        )
        session.begin(target: target(id: UUID()))
        session.setRequestedMinutes(60)
        session.setSelectedStartDate(calendar.startOfDay(for: now))
        session.setSelectedEndDate(calendar.startOfDay(for: now))

        session.requestProposal()
        #expect(session.isGenerating)
        session.cancelCurrentOperation()
        await gate.open()
        await session.waitForCurrentOperation()

        #expect(session.isEditing)
        #expect(session.input.requestedMinutes == 60)
        #expect(await applyCounter.value == 0)
    }

    @Test("새 요청이 시작되면 취소를 무시한 이전 실패가 현재 요청을 덮지 못한다")
    func supersededOperationCannotReplaceCurrentFailure() async throws {
        let firstGate = AsyncGate()
        let callCounter = CallCounter()
        let operations = PlanningInteractionSessionOperations(
            generate: { submission in
                let call = await callCounter.incrementAndReturn()
                if call == 1 {
                    await firstGate.wait()
                    throw TestFailure.named("first")
                }
                throw TestFailure.named("second-\(submission.input.requestedMinutes)")
            },
            apply: { _, _ in throw TestFailure.named("unexpected apply") }
        )
        let session = PlanningInteractionSession(
            operations: operations,
            calendar: calendar,
            now: { now }
        )
        session.begin(target: target(id: UUID()))
        session.setRequestedMinutes(60)
        session.setSelectedStartDate(calendar.startOfDay(for: now))
        session.setSelectedEndDate(calendar.startOfDay(for: now))
        session.setRequestedMinutes(30)
        session.requestProposal()

        session.setRequestedMinutes(90)
        session.requestProposal()
        await session.waitForCurrentOperation()
        #expect(session.failureDebugDescription == "second-90")

        await firstGate.open()
        await Task.yield()

        #expect(session.failureDebugDescription == "second-90")
        #expect(session.input.requestedMinutes == 90)
    }

    @Test("생성 중 조건 편집은 취소를 무시한 이전 완료의 게시 권한도 폐기한다")
    func editingWhileGeneratingInvalidatesSuspendedCompletion() async {
        let gate = AsyncGate()
        let operations = PlanningInteractionSessionOperations(
            generate: { _ in
                await gate.wait()
                throw TestFailure.named("obsolete")
            },
            apply: { _, _ in throw TestFailure.named("unexpected apply") }
        )
        let session = PlanningInteractionSession(
            operations: operations,
            calendar: calendar,
            now: { now }
        )
        session.begin(target: target(id: UUID()))
        session.setRequestedMinutes(60)
        session.setSelectedStartDate(calendar.startOfDay(for: now))
        session.setSelectedEndDate(calendar.startOfDay(for: now))
        session.requestProposal()
        #expect(session.isGenerating)

        session.setRequestedMinutes(75)
        await gate.open()
        await Task.yield()

        #expect(session.isEditing)
        #expect(session.generated == nil)
        #expect(session.failureDebugDescription == nil)
        #expect(session.input.requestedMinutes == 75)
    }

    @Test("선택은 이전 결과를 폐기하고 같은 입력으로 새 제안만 생성한다")
    func requestScopedChoiceFreshlyGeneratesWithoutApplying() async throws {
        let base = try await makeGeneratedProposal()
        let conflictID = CommitmentID(rawValue: "work-item:reading")
        let generateCounter = CallCounter()
        let applyCounter = CallCounter()
        let submissionRecorder = SubmissionRecorder()
        let operations = PlanningInteractionSessionOperations(
            generateResult: { submission in
                let call = await generateCounter.incrementAndReturn()
                await submissionRecorder.record(submission)
                if call == 1 {
                    return .resolution(PlanningInteractionGeneratedResolution(
                        submission: submission,
                        loaded: base.loaded,
                        options: [ResolutionOption(
                            id: "choose-reading",
                            kind: .chooseWorkItemRequestTradeoff,
                            commitmentIDs: [conflictID],
                            workItemIDs: [WorkItemID(rawValue: "work-item:reading")]
                        )],
                        conflicts: [PlanningInteractionConflictPresentation(
                            commitmentID: conflictID,
                            source: .workItem(UUID()),
                            title: "독서 목표",
                            unmetDuration: try PlanningDuration(minutes: 60)
                        )]
                    ))
                }
                return .proposal(PlanningInteractionGeneratedProposal(
                    submission: submission,
                    loaded: base.loaded,
                    proposalSet: base.proposalSet,
                    review: base.review
                ))
            },
            apply: { _, _ in
                await applyCounter.increment()
                throw TestFailure.named("unexpected apply")
            }
        )
        let clock = AdvancingClock(
            first: base.submission.requestedAt,
            second: base.submission.requestedAt,
            then: base.submission.requestedAt.addingTimeInterval(3_600)
        )
        let session = PlanningInteractionSession(
            operations: operations,
            calendar: calendar,
            now: { clock.next() }
        )
        session.begin(target: base.submission.target)
        session.setRequestedMinutes(base.submission.input.requestedMinutes)
        session.setSelectedStartDate(base.submission.input.selectedStartDate)
        session.setSelectedEndDate(base.submission.input.selectedEndDate)

        session.requestProposal()
        await session.waitForCurrentOperation()
        #expect(session.phase == .choiceRequired)
        #expect(session.choiceConflictIDs == [conflictID])
        #expect(session.generated == nil)

        session.selectPreferRequest()
        await session.waitForCurrentOperation()
        #expect(session.phase == .proposal)
        #expect(session.generated?.submission.request.choice
            == .preferRequest(
                over: [conflictID],
                resolutionID: "choose-reading"
            ))
        #expect(await generateCounter.value == 2)
        let submissions = await submissionRecorder.values
        #expect(submissions.map(\.request.choice) == [
            .undecided,
            .preferRequest(
                over: [conflictID],
                resolutionID: "choose-reading"
            ),
        ])
        let firstSubmission = try #require(submissions.first)
        let retrySubmission = try #require(submissions.dropFirst().first)
        #expect(firstSubmission.requestedAt == base.submission.requestedAt)
        #expect(retrySubmission.requestedAt == firstSubmission.requestedAt)
        #expect(await applyCounter.value == 0)
    }

    @Test("Generic allocation tradeoff never enters the WorkItem request choice flow")
    func genericTradeoffIsNotARequestChoice() async throws {
        let base = try await makeGeneratedProposal()
        let generateCounter = CallCounter()
        let conflictID = CommitmentID(rawValue: "generic-branch-limit")
        let operations = PlanningInteractionSessionOperations(
            generateResult: { submission in
                await generateCounter.increment()
                return .resolution(PlanningInteractionGeneratedResolution(
                    submission: submission,
                    loaded: base.loaded,
                    options: [ResolutionOption(
                        id: "generic-choice",
                        kind: .chooseTradeoff,
                        commitmentIDs: [conflictID]
                    )]
                ))
            },
            apply: { _, _ in throw TestFailure.named("unexpected apply") }
        )
        let session = configuredSession(base: base, operations: operations)

        session.requestProposal()
        await session.waitForCurrentOperation()
        #expect(session.phase == .shortage)
        session.selectPreferRequest()
        await Task.yield()
        #expect(await generateCounter.value == 1)
        #expect(session.generated == nil)
    }

    @Test("Request resolution presentation and outcome use one shared planning cycle")
    func requestResolutionUsesSharedLoadedPlanningCycle() async throws {
        let base = try await makeGeneratedProposal()
        let commitmentID = CommitmentID(rawValue: "moved-owner")
        let oldWorkID = UUID()
        let newProjectID = UUID()
        let policy = CommitmentPolicy(
            strength: .intended,
            role: .maintain,
            horizon: .weekly,
            allocationTarget: .desired(.duration(
                try PlanningDuration(minutes: 60)
            ))
        )
        func loaded(
            source: CommitmentSource,
            reality: PlanningRealitySnapshot
        ) throws -> PlanningCommandLoadedContext {
            let old = base.loaded.build.context
            let commitment = ResolvedCommitment(
                id: commitmentID,
                source: source,
                policy: policy,
                intentSource: .explicitPersistent,
                coverage: try ResolvedCommitmentCoverage(
                    targetIntent: policy.allocationTarget,
                    realized: .duration(.zero),
                    alreadyScheduled: .duration(.zero)
                )
            )
            let context = PlanningContext(
                revision: old.revision,
                now: old.now,
                horizon: old.horizon,
                commitments: [commitment],
                workGraph: old.workGraph,
                resources: old.resources,
                demandEstimates: old.demandEstimates,
                timeState: old.timeState,
                routinePeriodTargetEvidence: old.routinePeriodTargetEvidence,
                proposalCancellationReadModel: old.proposalCancellationReadModel,
                workItemRequest: old.workItemRequest
            )
            return PlanningCommandLoadedContext(
                build: PlanningContextBuildResult(
                    scope: base.loaded.build.scope,
                    snapshot: base.loaded.build.snapshot,
                    context: context,
                    persistenceRevision: base.loaded.build.persistenceRevision,
                    lifeAreaRequirement: base.loaded.build.lifeAreaRequirement
                ),
                reality: reality
            )
        }
        let baseReality = base.loaded.reality
        let oldReality = PlanningRealitySnapshot(
            referenceNow: baseReality.referenceNow,
            timeZoneIdentifier: baseReality.timeZoneIdentifier,
            calendarIdentifier: baseReality.calendarIdentifier,
            horizon: baseReality.horizon,
            scheduledBlocks: baseReality.scheduledBlocks,
            executions: baseReality.executions,
            projects: [],
            routines: [],
            standaloneWorkItems: [PlanningStandaloneWorkItemSnapshot(
                id: oldWorkID,
                displayTitle: "이전 단독 업무",
                lifeAreaID: UUID()
            )]
        )
        let newReality = PlanningRealitySnapshot(
            referenceNow: baseReality.referenceNow,
            timeZoneIdentifier: baseReality.timeZoneIdentifier,
            calendarIdentifier: baseReality.calendarIdentifier,
            horizon: baseReality.horizon,
            scheduledBlocks: baseReality.scheduledBlocks,
            executions: baseReality.executions,
            projects: [PlanningTestSupport.project(
                id: newProjectID,
                title: "이동 후 프로젝트",
                steps: []
            )],
            routines: [],
            standaloneWorkItems: []
        )
        let oldLoaded = try loaded(
            source: .workItem(workItemID: oldWorkID),
            reality: oldReality
        )
        let newLoaded = try loaded(
            source: .project(projectID: newProjectID),
            reality: newReality
        )
        let option = ResolutionOption(
            id: "shared-cycle-choice",
            kind: .chooseWorkItemRequestTradeoff,
            commitmentIDs: [commitmentID],
            commitmentImpacts: [ResolutionCommitmentImpact(
                commitmentID: commitmentID,
                unmetDuration: try PlanningDuration(minutes: 60)
            )]
        )
        let outcome = PlanningOutcome.resolutionRequired([option])
        let loadCalls = CallCounter()
        let planCalls = CallCounter()
        let cycleCalls = CallCounter()
        let dataSource = PlanningCommandDataSource(
            load: { _ in
                await loadCalls.increment()
                return oldLoaded
            },
            plan: { _ in
                await planCalls.increment()
                return outcome
            },
            apply: { _, _ in throw TestFailure.named("unexpected apply") },
            planningCycle: { _ in
                await cycleCalls.increment()
                return PlanningCommandPlanningCycle(
                    loaded: newLoaded,
                    outcome: outcome
                )
            }
        )
        let session = configuredSession(
            base: base,
            operations: PlanningInteractionSessionOperations(
                planningDataSource: dataSource
            )
        )

        session.requestProposal()
        await session.waitForCurrentOperation()

        #expect(session.phase == .choiceRequired)
        #expect(session.conflictPresentations == [
            PlanningInteractionConflictPresentation(
                commitmentID: commitmentID,
                source: .project(newProjectID),
                title: "이동 후 프로젝트",
                unmetDuration: try PlanningDuration(minutes: 60)
            ),
        ])
        #expect(await cycleCalls.value == 1)
        #expect(await loadCalls.value == 0)
        #expect(await planCalls.value == 0)
    }

    @Test("Store-backed request cycle preserves the mandatory non-target LifeArea gate")
    func storeBackedRequestCyclePreservesLifeAreaGate() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = LifeArea(name: "Request Area", createdAt: now.addingTimeInterval(-86_400))
        let targetItem = WorkItem(
            title: "발표 자료",
            estimatedMinutes: 60,
            standaloneLifeArea: area,
            createdAt: now.addingTimeInterval(-86_400)
        )
        let project = Project(
            title: "분류 필요 프로젝트",
            deadline: now.addingTimeInterval(12 * 3_600),
            status: .active,
            paceState: .frontline,
            lifeArea: nil,
            createdAt: now.addingTimeInterval(-86_400)
        )
        let projectStep = WorkItem(
            title: "분류 필요 스텝",
            estimatedMinutes: 60,
            project: project,
            createdAt: now.addingTimeInterval(-86_400)
        )
        let routine = Routine(
            title: "분류 필요 루틴",
            paceState: .maintenance,
            normalMinutes: 30,
            reducedMinutes: 20,
            minimumMinutes: 10,
            targetOccurrencesPerWeek: 1,
            lifeArea: nil,
            createdAt: now.addingTimeInterval(-86_400)
        )
        context.insert(area)
        context.insert(targetItem)
        context.insert(project)
        context.insert(projectStep)
        context.insert(routine)
        try context.save()
        let dataSource = PlanningCommandDataSource(
            store: persistence.planningOwner,
            calendar: calendar,
            currentTimeProvider: { now }
        )
        let session = PlanningInteractionSession(
            planningDataSource: dataSource,
            calendar: calendar,
            now: { now }
        )
        session.begin(target: PlanningInteractionTarget(
            workItemID: targetItem.id,
            projectID: nil,
            lifeAreaID: area.id,
            title: targetItem.title,
            areaName: area.name
        ))
        session.setRequestedMinutes(60)
        session.setSelectedStartDate(calendar.startOfDay(for: now))
        session.setSelectedEndDate(calendar.startOfDay(for: now))

        session.requestProposal()
        await session.waitForCurrentOperation()

        #expect(session.phase == .shortage)
        #expect(session.generated == nil)
        #expect(session.resolution?.options.contains { option in
            option.kind == .provideLifeArea
                && option.projectIDs == [project.id]
                && option.routineIDs == [routine.id]
        } == true)
        #expect(try context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Request conflict presentation resolves exact WorkItem Project and Routine sources")
    func sourceAwareConflictPresentationUsesOwnerTitlesAndDurations() async throws {
        let base = try await makeGeneratedProposal()
        let workID = UUID()
        let projectID = UUID()
        let stepID = UUID()
        let routineID = UUID()
        let workCommitmentID = CommitmentID(rawValue: "work-item-source")
        let projectCommitmentID = CommitmentID(rawValue: "project-source")
        let routineCommitmentID = CommitmentID(rawValue: "routine-source")
        func commitment(
            id: CommitmentID,
            source: CommitmentSource
        ) throws -> ResolvedCommitment {
            let target = try TargetAmount.duration(PlanningDuration(minutes: 60))
            let policy = CommitmentPolicy(
                strength: .intended,
                role: .maintain,
                horizon: .weekly,
                allocationTarget: .desired(target)
            )
            return ResolvedCommitment(
                id: id,
                source: source,
                policy: policy,
                intentSource: .explicitPersistent,
                coverage: try ResolvedCommitmentCoverage(
                    targetIntent: policy.allocationTarget,
                    realized: .duration(.zero),
                    alreadyScheduled: .duration(.zero)
                )
            )
        }
        let baseContext = base.loaded.build.context
        let commitments = [
            try commitment(id: workCommitmentID, source: .workItem(workItemID: workID)),
            try commitment(id: projectCommitmentID, source: .project(projectID: projectID)),
            try commitment(id: routineCommitmentID, source: .routine(routineID: routineID)),
        ]
        let context = PlanningContext(
            revision: baseContext.revision,
            now: baseContext.now,
            horizon: baseContext.horizon,
            commitments: commitments,
            workGraph: baseContext.workGraph,
            resources: baseContext.resources,
            demandEstimates: baseContext.demandEstimates,
            timeState: baseContext.timeState,
            routinePeriodTargetEvidence: baseContext.routinePeriodTargetEvidence,
            proposalCancellationReadModel: baseContext.proposalCancellationReadModel,
            workItemRequest: baseContext.workItemRequest
        )
        let baseReality = base.loaded.reality
        let project = PlanningTestSupport.project(
            id: projectID,
            title: "앨범 프로젝트",
            steps: [PlanningTestSupport.step(
                id: stepID,
                title: "표시하면 안 되는 개별 스텝"
            )]
        )
        let routine = PlanningTestSupport.routine(
            id: routineID,
            title: "요가 연습"
        )
        let reality = PlanningRealitySnapshot(
            referenceNow: baseReality.referenceNow,
            timeZoneIdentifier: baseReality.timeZoneIdentifier,
            calendarIdentifier: baseReality.calendarIdentifier,
            horizon: baseReality.horizon,
            scheduledBlocks: baseReality.scheduledBlocks,
            executions: baseReality.executions,
            projects: [project],
            routines: [routine],
            standaloneWorkItems: [PlanningStandaloneWorkItemSnapshot(
                id: workID,
                displayTitle: "독서 목표",
                lifeAreaID: UUID()
            )]
        )
        let loaded = PlanningCommandLoadedContext(
            build: PlanningContextBuildResult(
                scope: base.loaded.build.scope,
                snapshot: base.loaded.build.snapshot,
                context: context,
                persistenceRevision: base.loaded.build.persistenceRevision,
                lifeAreaRequirement: base.loaded.build.lifeAreaRequirement
            ),
            reality: reality
        )
        let option = ResolutionOption(
            id: "sources",
            kind: .chooseWorkItemRequestTradeoff,
            commitmentIDs: [workCommitmentID, projectCommitmentID, routineCommitmentID],
            commitmentImpacts: [
                ResolutionCommitmentImpact(
                    commitmentID: workCommitmentID,
                    unmetDuration: try PlanningDuration(minutes: 30)
                ),
                ResolutionCommitmentImpact(
                    commitmentID: projectCommitmentID,
                    unmetDuration: try PlanningDuration(minutes: 45)
                ),
                ResolutionCommitmentImpact(
                    commitmentID: routineCommitmentID,
                    unmetDuration: try PlanningDuration(minutes: 60)
                ),
            ]
        )
        let values = PlanningInteractionConflictPresentationMapper().conflicts(
            options: [option],
            loaded: loaded
        )

        #expect(Set(values.map(\.title)) == ["독서 목표", "앨범 프로젝트", "요가 연습"])
        #expect(!values.contains { $0.title == "표시하면 안 되는 개별 스텝" })
        #expect(Dictionary(uniqueKeysWithValues: values.map {
            ($0.title, $0.unmetDuration?.minutes)
        }) == ["독서 목표": 30, "앨범 프로젝트": 45, "요가 연습": 60])
    }

    @Test("Unresolvable request conflict presentation fails closed without choice actions")
    func unresolvableConflictPresentationDoesNotOfferChoice() async throws {
        let base = try await makeGeneratedProposal()
        let operations = PlanningInteractionSessionOperations(
            generateResult: { submission in
                .resolution(PlanningInteractionGeneratedResolution(
                    submission: submission,
                    loaded: base.loaded,
                    options: [ResolutionOption(
                        id: "missing-source",
                        kind: .chooseWorkItemRequestTradeoff,
                        commitmentIDs: [CommitmentID(rawValue: "missing")],
                        commitmentImpacts: [ResolutionCommitmentImpact(
                            commitmentID: CommitmentID(rawValue: "missing"),
                            unmetDuration: try PlanningDuration(minutes: 60)
                        )]
                    )]
                ))
            },
            apply: { _, _ in throw TestFailure.named("unexpected apply") }
        )
        let session = configuredSession(base: base, operations: operations)

        session.requestProposal()
        await session.waitForCurrentOperation()
        #expect(session.phase == .shortage)
        #expect(session.choiceConflictIDs == nil)
    }

    @Test("기존 목표 유지와 부족 상태는 쓰기 없이 보존하고 기간 편집은 입력을 유지한다")
    func preserveAndShortageStatesRemainNoWriteAndEditable() async throws {
        let base = try await makeGeneratedProposal()
        let conflictID = CommitmentID(rawValue: "work-item:reading")
        let generateCounter = CallCounter()
        let applyCounter = CallCounter()
        let operations = PlanningInteractionSessionOperations(
            generateResult: { submission in
                let call = await generateCounter.incrementAndReturn()
                let kind: ResolutionOptionKind = call == 1
                    ? .chooseWorkItemRequestTradeoff
                    : .preserveExistingDesired
                return .resolution(PlanningInteractionGeneratedResolution(
                    submission: submission,
                    loaded: base.loaded,
                    options: [ResolutionOption(
                        id: "\(kind.rawValue)-reading",
                        kind: kind,
                        commitmentIDs: [conflictID],
                        workItemIDs: [WorkItemID(rawValue: "work-item:reading")]
                    )],
                    conflicts: [PlanningInteractionConflictPresentation(
                        commitmentID: conflictID,
                        source: .workItem(UUID()),
                        title: "독서 목표",
                        unmetDuration: try PlanningDuration(minutes: 60)
                    )]
                ))
            },
            apply: { _, _ in
                await applyCounter.increment()
                throw TestFailure.named("unexpected apply")
            }
        )
        let session = configuredSession(base: base, operations: operations)
        let originalInput = session.input

        session.requestProposal()
        await session.waitForCurrentOperation()
        session.selectPreserveExisting()
        await session.waitForCurrentOperation()

        #expect(session.phase == .preservedExisting)
        #expect(session.generated == nil)
        #expect(session.input == originalInput)
        #expect(await applyCounter.value == 0)

        session.changePeriod()
        #expect(session.phase == .editing)
        #expect(session.input == originalInput)

        let shortageOperations = PlanningInteractionSessionOperations(
            generateResult: { submission in
                .resolution(PlanningInteractionGeneratedResolution(
                    submission: submission,
                    loaded: base.loaded,
                    options: [ResolutionOption(
                        id: "shortage",
                        kind: .resolvePlacementConflict,
                        commitmentIDs: [],
                        workItemIDs: [],
                        placementFailures: [.insufficientTime(
                            required: try PlanningDuration(minutes: 120),
                            available: try PlanningDuration(minutes: 60)
                        )]
                    )]
                ))
            },
            apply: { _, _ in
                await applyCounter.increment()
                throw TestFailure.named("unexpected apply")
            }
        )
        let shortage = configuredSession(base: base, operations: shortageOperations)
        let shortageInput = shortage.input
        shortage.requestProposal()
        await shortage.waitForCurrentOperation()
        #expect(shortage.phase == .shortage)
        #expect(shortage.resolution?.options.first?.placementFailures == [
            .insufficientTime(
                required: try PlanningDuration(minutes: 120),
                available: try PlanningDuration(minutes: 60)
            ),
        ])
        shortage.changePeriod()
        #expect(shortage.phase == .editing)
        #expect(shortage.input == shortageInput)
        #expect(await applyCounter.value == 0)
    }

    @Test("승인 반영 중에는 조건 교체와 취소를 막고 결과를 관찰한 뒤 날짜를 유지한다")
    func applyingGuardsAuthorizedTransactionObservation() async throws {
        let generated = try await makeGeneratedProposal()
        let applyGate = AsyncGate()
        let operations = PlanningInteractionSessionOperations(
            generate: { _ in generated },
            apply: { generated, _ in
                await applyGate.wait()
                return .noChanges(
                    proposalID: generated.proposal.id,
                    revision: generated.proposal.revision
                )
            }
        )
        let originalTarget = generated.submission.target
        let operationNow = generated.submission.requestedAt
        let session = PlanningInteractionSession(
            operations: operations,
            calendar: calendar,
            now: { operationNow }
        )
        session.begin(target: originalTarget)
        session.setRequestedMinutes(generated.submission.input.requestedMinutes)
        session.setSelectedStartDate(generated.submission.input.selectedStartDate)
        session.setSelectedEndDate(generated.submission.input.selectedEndDate)
        session.requestProposal()
        await session.waitForCurrentOperation()
        let proposalDate = try #require(session.selectedProposalDate)
        let originalInput = session.input

        session.approve()
        #expect(session.isApplying)
        session.setRequestedMinutes(120)
        session.setSelectedStartDate(now.addingTimeInterval(86_400))
        session.cancelCurrentOperation()
        session.cancelRequest()
        session.begin(target: target(id: UUID()))
        session.beginRepair(
            target: target(id: UUID()),
            scheduledBlockID: UUID(),
            unusedDuration: try PlanningDuration(minutes: 107)
        )

        #expect(session.isApplying)
        #expect(session.target == originalTarget)
        #expect(session.input == originalInput)
        #expect(session.input.requestedMinutes == 60)
        #expect(session.input.purpose == .general)

        await applyGate.open()
        await session.waitForCurrentOperation()

        #expect(session.phase == .applied)
        #expect(session.selectedProposalDate == proposalDate)
        #expect(session.refreshRevision == 1)
    }

    @Test("요청 화면을 암시적으로 닫으면 편집 소유권은 끝내고 제안 전환은 보존한다")
    func implicitRequestDismissalEndsEditingButPreservesProposal() async throws {
        let abandoned = PlanningInteractionSession(
            operations: PlanningInteractionSessionOperations(
                generate: { _ in throw TestFailure.named("unused") },
                apply: { _, _ in throw TestFailure.named("unused") }
            ),
            calendar: calendar,
            now: { now }
        )
        abandoned.begin(target: target(id: UUID()))
        abandoned.setRequestedMinutes(120)
        abandoned.requestViewDidDisappear()

        #expect(abandoned.phase == .idle)
        #expect(abandoned.target == nil)

        let generated = try await makeGeneratedProposal()
        let declineApplyCounter = CallCounter()
        let proposed = PlanningInteractionSession(
            operations: PlanningInteractionSessionOperations(
                generate: { _ in generated },
                apply: { _, _ in
                    await declineApplyCounter.increment()
                    throw TestFailure.named("unexpected apply")
                }
            ),
            calendar: calendar,
            now: { generated.submission.requestedAt }
        )
        proposed.begin(target: generated.submission.target)
        proposed.setRequestedMinutes(generated.submission.input.requestedMinutes)
        proposed.setSelectedStartDate(generated.submission.input.selectedStartDate)
        proposed.setSelectedEndDate(generated.submission.input.selectedEndDate)
        proposed.requestProposal()
        await proposed.waitForCurrentOperation()
        proposed.requestViewDidDisappear()

        #expect(proposed.phase == .proposal)
        #expect(proposed.target == generated.submission.target)
        #expect(proposed.generated == generated)

        proposed.cancelRequest()
        #expect(proposed.phase == .idle)
        #expect(proposed.target == nil)
        #expect(await declineApplyCounter.value == 0)
    }

    private func makeGeneratedProposal() async throws -> PlanningInteractionGeneratedProposal {
        let bundle = Phase6HPlanningFixture.makeBundle(arguments: [])
        let start = bundle.calendar.startOfDay(for: bundle.now)
        let end = try #require(bundle.calendar.date(byAdding: .day, value: 7, to: start))
        let planningRequest = PlanningRequest(
            now: bundle.now,
            horizon: DateInterval(start: start, end: end),
            capacityAuthority: .userRequestedCandidateTime
        )
        let loaded = try await bundle.dataSource.load(planningRequest)
        let outcome = try await bundle.dataSource.plan(planningRequest)
        guard case .proposals(let set) = outcome else {
            Issue.record("Expected fixture proposal")
            throw TestFailure.named("fixture")
        }
        let proposal = try #require(set.primary)
        let planningSession = PlanningCommandSession(
            loaded: loaded,
            confirmedIntents: loaded.build.snapshot.intentInputs
        )
        let requestTarget = target(id: UUID())
        var input = PlanningInteractionInput()
        input.requestedMinutes = 60
        input.amountSource = .requestDraft
        input.periodPreset = .custom
        input.selectedStartDate = start
        input.selectedEndDate = start
        let workRequest = try input.makeRequest(
            target: requestTarget,
            now: bundle.now,
            calendar: bundle.calendar
        )
        return PlanningInteractionGeneratedProposal(
            submission: PlanningInteractionSubmission(
                target: requestTarget,
                input: input,
                request: workRequest,
                requestedAt: bundle.now
            ),
            loaded: loaded,
            proposalSet: set,
            review: PlanningCommandPresentationMapper().proposal(
                proposal,
                session: planningSession
            )
        )
    }

    private func configuredSession(
        base: PlanningInteractionGeneratedProposal,
        operations: PlanningInteractionSessionOperations
    ) -> PlanningInteractionSession {
        let session = PlanningInteractionSession(
            operations: operations,
            calendar: calendar,
            now: { base.submission.requestedAt }
        )
        session.begin(target: base.submission.target)
        session.setRequestedMinutes(base.submission.input.requestedMinutes)
        session.setSelectedStartDate(base.submission.input.selectedStartDate)
        session.setSelectedEndDate(base.submission.input.selectedEndDate)
        return session
    }

    private func makeIdleSession() -> PlanningInteractionSession {
        PlanningInteractionSession(
            operations: PlanningInteractionSessionOperations(
                generate: { _ in throw TestFailure.named("unexpected generate") },
                apply: { _, _ in throw TestFailure.named("unexpected apply") }
            ),
            calendar: calendar,
            now: { now }
        )
    }

    private func target(
        id: UUID,
        estimatedMinutes: Int? = nil,
        deadline: WorkItemDeadline = .none,
        projectDeadline: Date? = nil
    ) -> PlanningInteractionTarget {
        PlanningInteractionTarget(
            workItemID: id,
            projectID: nil,
            lifeAreaID: UUID(),
            title: "발표 자료 정리",
            areaName: "일·커리어",
            estimatedMinutes: estimatedMinutes,
            deadline: deadline,
            projectDeadline: projectDeadline
        )
    }
}

private enum TestFailure: Error, LocalizedError {
    case named(String)

    var errorDescription: String? {
        guard case .named(let value) = self else { return nil }
        return value
    }
}

private actor CallCounter {
    private(set) var value = 0

    func increment() {
        value += 1
    }

    func incrementAndReturn() -> Int {
        value += 1
        return value
    }
}

private actor SubmissionRecorder {
    private(set) var values: [PlanningInteractionSubmission] = []

    func record(_ value: PlanningInteractionSubmission) {
        values.append(value)
    }
}

private final class AdvancingClock: @unchecked Sendable {
    private let lock = NSLock()
    private let first: Date
    private let second: Date
    private let then: Date
    private var calls = 0

    init(first: Date, second: Date, then: Date) {
        self.first = first
        self.second = second
        self.then = then
    }

    func next() -> Date {
        lock.withLock {
            calls += 1
            switch calls {
            case 1: return first
            case 2: return second
            default: return then
            }
        }
    }
}

private actor AsyncGate {
    private var isOpen = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func open() {
        isOpen = true
        let pending = continuations
        continuations.removeAll()
        for continuation in pending { continuation.resume() }
    }
}
