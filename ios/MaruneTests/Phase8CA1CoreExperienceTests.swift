import Foundation
import Testing
@testable import Marune

struct Phase8CA1CoreExperienceTests {
    private let now = Date(timeIntervalSince1970: 2_000_000)

    @Test("시간이 지났다는 사실만으로 notDone을 만들지 않는다")
    func passedUnrecordedIsUnconfirmed() {
        #expect(MaruneNowExecutionMeaning.resolve(
            status: .none,
            blockEnd: now.addingTimeInterval(-1),
            referenceNow: now
        ) == .unconfirmed)
    }

    @Test("명시된 notDone만 하지 못함으로 표현한다")
    func explicitNotDoneIsPreserved() {
        #expect(MaruneNowExecutionMeaning.resolve(
            status: .notDone,
            blockEnd: now.addingTimeInterval(-1),
            referenceNow: now
        ) == .explicitlyNotDone)
    }

    @Test("미래의 실행 기록 없음은 예정이다")
    func futureUnrecordedIsScheduled() {
        #expect(MaruneNowExecutionMeaning.resolve(
            status: .none,
            blockEnd: now.addingTimeInterval(60),
            referenceNow: now
        ) == .scheduled)
    }

    @Test("실행 상태는 완료 일부 진행 중을 그대로 보존한다", arguments: [
        (ScheduleCalendarExecutionStatus.completed, MaruneNowExecutionMeaning.completed),
        (.partial, .partial),
        (.inProgress, .inProgress),
    ])
    func recordedStateIsPreserved(
        status: ScheduleCalendarExecutionStatus,
        expected: MaruneNowExecutionMeaning
    ) {
        #expect(MaruneNowExecutionMeaning.resolve(
            status: status,
            blockEnd: now,
            referenceNow: now
        ) == expected)
    }

    @Test("Now recovery offers only explicit unused scheduled time")
    func nowRecoveryOfferRequiresAnExplicitAuthoritativeOutcome() throws {
        let planned = try PlanningDuration(minutes: 120)
        let unknown: ExecutionState? = nil

        #expect(MaruneNowRepairOffer.unusedDuration(
            plannedDuration: planned,
            executionState: unknown,
            executionSource: .unknown,
            actualDurationSeconds: nil
        ) == nil)
        #expect(MaruneNowRepairOffer.unusedDuration(
            plannedDuration: planned,
            executionState: .notDone,
            executionSource: .manualDuration,
            actualDurationSeconds: 0
        )?.minutes == 120)
        #expect(MaruneNowRepairOffer.unusedDuration(
            plannedDuration: planned,
            executionState: .partial,
            executionSource: .manualDuration,
            actualDurationSeconds: 45 * 60
        )?.minutes == 75)
        #expect(MaruneNowRepairOffer.unusedDuration(
            plannedDuration: planned,
            executionState: .partial,
            executionSource: .exactTimer,
            actualDurationSeconds: 45 * 60
        )?.minutes == 75)
        #expect(MaruneNowRepairOffer.unusedDuration(
            plannedDuration: planned,
            executionState: .partial,
            executionSource: .plannedPercentageEstimate,
            actualDurationSeconds: 45 * 60
        ) == nil)
        #expect(MaruneNowRepairOffer.unusedDuration(
            plannedDuration: planned,
            executionState: .partial,
            executionSource: .importedFixedEventAttendance,
            actualDurationSeconds: 45 * 60
        ) == nil)
        #expect(MaruneNowRepairOffer.unusedDuration(
            plannedDuration: planned,
            executionState: .partial,
            executionSource: .unknown,
            actualDurationSeconds: nil
        ) == nil)
    }

    @Test("Now partial picker uses five-minute choices and keeps an explicit nonstandard value")
    func partialDurationPickerPreservesExplicitMinutes() {
        #expect(MaruneNowPartialDurationPickerPolicy.options(
            maximumMinutes: 60,
            retainedMinutes: 47
        ) == [5, 10, 15, 20, 25, 30, 35, 40, 45, 47, 50, 55, 60])
    }

    @Test("A new partial action never synthesizes a sub-five-minute choice")
    func partialDurationPickerRequiresFiveMinuteIncrementsOrRetainedEvidence() {
        #expect(MaruneNowPartialDurationPickerPolicy.options(maximumMinutes: 4) == [])
        #expect(MaruneNowPartialDurationPickerPolicy.options(maximumMinutes: 7) == [5])
        #expect(MaruneNowPartialDurationPickerPolicy.options(
            maximumMinutes: 4,
            retainedMinutes: 3
        ) == [3])
        #expect(MaruneNowPartialDurationPickerPolicy.options(
            maximumMinutes: 4,
            retainedMinutes: 5
        ) == [])
        #expect(MaruneNowPartialDurationPickerPolicy.initialSelection(
            maximumMinutes: 4
        ) == nil)
        #expect(MaruneNowPartialDurationPickerPolicy.initialSelection(
            maximumMinutes: 4,
            retainedMinutes: 3
        ) == 3)
    }

    @MainActor
    @Test("Now partial confirmation forwards the selected exact duration")
    func partialConfirmationForwardsSelectedDuration() async throws {
        let block = ScheduleCalendarFixture.block(
            suffix: 901,
            title: "부분 수행",
            day: 1,
            startHour: 9,
            durationMinutes: 90,
            kind: .flexibleWork
        )
        let recorder = MaruneNowOutcomeRecorder()
        let source = MaruneNowExecutionActionDataSource { received, outcome, _ in
            await recorder.record(blockID: received.id, outcome: outcome)
            return MaruneNowTestSupport.record(
                block: received,
                state: .partial,
                durationSeconds: 45 * 60
            )
        }
        let coordinator = MaruneNowExecutionActionCoordinator(dataSource: source)

        let confirmed = await coordinator.confirm(
            .partial(try PlanningDuration(minutes: 45)),
            block: block,
            at: now
        )
        let recordedOutcome = await recorder.value
        let recordedBlockID = await recorder.blockID
        #expect(confirmed)
        #expect(recordedOutcome == .partial(try PlanningDuration(minutes: 45)))
        #expect(recordedBlockID == block.id)
    }

    @MainActor
    @Test("Now 완료는 기존 실행 권한으로 수행 사실만 기록한다")
    func nowDoneUsesAuthoritativeEstimatedCompletion() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let createdAt = ScheduleTestSupport.baseDate
        let block = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "완료 확인",
                start: createdAt,
                minutes: 120
            ),
            at: createdAt
        )
        let source = MaruneNowExecutionActionDataSource(store: actor)

        let record = try await source.confirm(block, .done, createdAt.addingTimeInterval(8_000))

        #expect(record.executionState == .completed)
        #expect(record.source == .plannedPercentageEstimate)
        #expect(record.plannedPercentage == 1)
        #expect(record.actualStart == nil)
        #expect(record.actualEnd == nil)
        #expect(record.sessions.isEmpty)
        #expect(try await actor.fetchExecutionRecords(
            forBlockID: block.id,
            includeVoided: false
        ).count == 1)
    }

    @MainActor
    @Test("Now does not turn a persisted percentage estimate into an exact partial repair")
    func persistedPercentagePartialDoesNotOfferRepair() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let createdAt = ScheduleTestSupport.baseDate
        let block = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "비율 추정 일부 수행",
                start: createdAt,
                minutes: 120
            ),
            at: createdAt
        )
        let record = try await ExecutionLoggingService(store: actor).logPercentageExecution(
            draft: PercentageExecutionDraft(blockID: block.id, percentage: 0.375),
            expectedBlockUpdatedAt: block.updatedAt,
            at: createdAt.addingTimeInterval(8_000)
        )

        #expect(record.executionState == .partial)
        #expect(record.source == .plannedPercentageEstimate)
        #expect(record.actualDurationSeconds == 45 * 60)
        #expect(MaruneNowRepairOffer.unusedDuration(
            plannedDuration: try PlanningDuration(minutes: 120),
            executionState: record.executionState,
            executionSource: record.source,
            actualDurationSeconds: record.actualDurationSeconds
        ) == nil)
    }

    @MainActor
    @Test("Now 하지 못함은 기존 실행 권한의 명시적 notDone이다")
    func nowNotDoneUsesAuthoritativeExecutionPath() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let createdAt = ScheduleTestSupport.baseDate
        let block = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "하지 못함 확인", start: createdAt),
            at: createdAt
        )
        let source = MaruneNowExecutionActionDataSource(store: actor)

        let record = try await source.confirm(block, .notDone, createdAt.addingTimeInterval(8_000))

        #expect(record.executionState == .notDone)
        #expect(record.source == .manualDuration)
        #expect(record.actualDurationSeconds == 0)
        #expect(record.sessions.isEmpty)
    }

    @MainActor
    @Test("A record changes among 완료, 일부, and 못 함, and keeps the ones it replaced as voided history")
    func nowRecordChangesToAnotherOutcome() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let createdAt = ScheduleTestSupport.baseDate
        let block = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "기록 바꾸기", start: createdAt, minutes: 60),
            at: createdAt
        )
        let source = MaruneNowExecutionActionDataSource(store: actor)
        let coordinator = MaruneNowExecutionActionCoordinator(dataSource: source)
        let recordedAt = createdAt.addingTimeInterval(8_000)
        let quarter = try PlanningDuration(minutes: 15)
        let done = try await source.confirm(block, .done, recordedAt)

        let toPartial = await coordinator.correct(
            done, to: .partial(quarter), blockID: block.id, at: recordedAt.addingTimeInterval(60)
        )
        #expect(toPartial)
        let partial = try #require(try await actor.fetchCurrentExecution(forBlockID: block.id))
        #expect(partial.executionState == .partial)
        #expect(partial.source == .manualDuration)
        #expect(partial.actualDurationSeconds == 15 * 60)
        #expect(partial.supersedesRecordID == done.id)

        let toNotDone = await coordinator.correct(
            partial, to: .notDone, blockID: block.id, at: recordedAt.addingTimeInterval(120)
        )
        #expect(toNotDone)
        let notDone = try #require(try await actor.fetchCurrentExecution(forBlockID: block.id))
        #expect(notDone.executionState == .notDone)
        #expect(notDone.actualDurationSeconds == 0)

        let toDone = await coordinator.correct(
            notDone, to: .done, blockID: block.id, at: recordedAt.addingTimeInterval(180)
        )
        #expect(toDone)
        let doneAgain = try #require(try await actor.fetchCurrentExecution(forBlockID: block.id))
        #expect(doneAgain.executionState == .completed)
        #expect(doneAgain.source == .plannedPercentageEstimate)
        #expect(doneAgain.plannedPercentage == 1)

        // A record read before it was replaced writes nothing over the one that replaced it.
        let overOld = await coordinator.correct(
            done, to: .notDone, blockID: block.id, at: recordedAt.addingTimeInterval(240)
        )
        #expect(!overOld)
        #expect(coordinator.state == .failed(blockID: block.id))
        let current = try await actor.fetchExecutionRecords(forBlockID: block.id, includeVoided: false)
        let all = try await actor.fetchExecutionRecords(forBlockID: block.id, includeVoided: true)
        #expect(current.map(\.id) == [doneAgain.id])
        #expect(all.count == 4)
    }

    @MainActor
    @Test("A record is taken back to 기록 없음, and the block takes one again, linked to the one taken back")
    func nowRecordIsTakenBack() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let createdAt = ScheduleTestSupport.baseDate
        let block = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "기록 지우기", start: createdAt, minutes: 60),
            at: createdAt
        )
        let source = MaruneNowExecutionActionDataSource(store: actor)
        let coordinator = MaruneNowExecutionActionCoordinator(dataSource: source)
        let recordedAt = createdAt.addingTimeInterval(8_000)
        let done = try await source.confirm(block, .done, recordedAt)

        let cleared = await coordinator.clear(done, blockID: block.id, at: recordedAt.addingTimeInterval(60))
        #expect(cleared)
        #expect(coordinator.state == .cleared(blockID: block.id))
        #expect(try await actor.fetchCurrentExecution(forBlockID: block.id) == nil)
        let history = try await actor.fetchExecutionRecords(forBlockID: block.id, includeVoided: true)
        #expect(history.map(\.id) == [done.id])
        #expect(history.first?.voidedAt != nil)
        let event = try #require(try await actor.fetchPlanningTrustEvents(limit: 5).events.first)
        guard case .valid(.executionOutcome(let outcome)) = event.decoded else {
            Issue.record("The change history has no outcome for the record taken back")
            return
        }
        #expect(outcome.operation == .clear)
        #expect(outcome.beforeStateRaw == ExecutionState.completed.rawValue)
        // The item's name comes before the outcome.
        let line = PlanningTrustLedgerPresentation.make(event: event, titles: [:])
        #expect(line.summary.hasSuffix("기록 없음"))
        #expect(line.details == ["완료에서 기록 없음으로"])

        // A record that was taken back cannot be taken back again, and a 일부 of any day is written.
        let again = await coordinator.clear(done, blockID: block.id, at: recordedAt.addingTimeInterval(120))
        #expect(!again)
        let partial = try await source.confirm(
            block, .partial(try PlanningDuration(minutes: 25)), recordedAt.addingTimeInterval(3 * 86_400)
        )
        #expect(partial.executionState == .partial)
        #expect(partial.actualDurationSeconds == 25 * 60)
        #expect(partial.supersedesRecordID == done.id)
    }

    @MainActor
    @Test("Now 실행 확인은 stale block version에서 fail-closed한다")
    func nowExecutionStaleVersionIsZeroWrite() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let createdAt = ScheduleTestSupport.baseDate
        let stale = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "stale", start: createdAt),
            at: createdAt
        )
        _ = try await actor.updateInternalBlock(
            id: stale.id,
            expectedUpdatedAt: stale.updatedAt,
            draft: ScheduleTestSupport.blockDraft(
                title: "changed",
                start: createdAt.addingTimeInterval(60)
            ),
            at: createdAt.addingTimeInterval(1)
        )
        let source = MaruneNowExecutionActionDataSource(store: actor)

        await #expect(throws: ScheduleServiceError.self) {
            _ = try await source.confirm(stale, .done, createdAt.addingTimeInterval(8_000))
        }
        #expect(try await actor.fetchExecutionRecords(
            forBlockID: stale.id,
            includeVoided: false
        ).isEmpty)
    }

    @Test("Plan은 현재 valid primary Proposal만 read-only overlay로 노출한다")
    func planOverlayUsesCurrentPrimaryProposal() async throws {
        let bundle = Phase6HPlanningFixture.makeBundle(arguments: [])
        let source = MarunePlanProposalOverlayDataSource(
            planningDataSource: bundle.dataSource
        )
        let start = bundle.calendar.startOfDay(for: bundle.now)
        let end = try #require(bundle.calendar.date(byAdding: .day, value: 7, to: start))

        let result = try await source.load(PlanningRequest(
            now: bundle.now,
            horizon: DateInterval(start: start, end: end)
        ))

        guard case .proposal(let review) = result else {
            Issue.record("Expected current proposal overlay")
            return
        }
        #expect(review.proposal.validation == .valid)
        #expect(review.overlayItems.contains { $0.kind == .draftAdded })
    }

    @Test("Plan은 policy ambiguity에서 임의 Proposal winner를 만들지 않는다")
    func planOverlayPreservesAmbiguity() async throws {
        let bundle = Phase6HPlanningFixture.makeBundle(arguments: ["-phase6hAmbiguity"])
        let source = MarunePlanProposalOverlayDataSource(
            planningDataSource: bundle.dataSource
        )
        let start = bundle.calendar.startOfDay(for: bundle.now)
        let end = try #require(bundle.calendar.date(byAdding: .day, value: 7, to: start))

        let result = try await source.load(PlanningRequest(
            now: bundle.now,
            horizon: DateInterval(start: start, end: end)
        ))

        #expect(result == .requiresChoice)
    }

    @MainActor
    @Test("A nil adaptive review consumes its one-shot Plan request")
    func nilAdaptiveReviewConsumesPlanRequest() async {
        let router = PlanAdjustmentReviewRequestRouter()
        let request = router.request()

        let result: Int? = await router.consume(request) { nil }

        #expect(result == nil)
        #expect(router.pendingRequest == nil)
    }

    @MainActor
    @Test("A failed adaptive review consumes its one-shot Plan request")
    func failedAdaptiveReviewConsumesPlanRequest() async {
        let router = PlanAdjustmentReviewRequestRouter()
        let request = router.request()

        await #expect(throws: PlanAdjustmentRequestTestError.failed) {
            try await router.consume(request) {
                throw PlanAdjustmentRequestTestError.failed
            }
        }

        #expect(router.pendingRequest == nil)
    }

    @MainActor
    @Test("A cancelled adaptive review consumes its one-shot Plan request")
    func cancelledAdaptiveReviewConsumesPlanRequest() async {
        let router = PlanAdjustmentReviewRequestRouter()
        let request = router.request()
        let task = Task {
            try await router.consume(request) {
                try await Task.sleep(for: .seconds(5))
                return 1
            }
        }
        await Task.yield()

        task.cancel()

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(router.pendingRequest == nil)
    }

    @MainActor
    @Test("A stale terminal cannot consume a newer same-view retrigger")
    func supersededPlanRequestPreservesRetrigger() async {
        let router = PlanAdjustmentReviewRequestRouter()
        let first = router.request()
        let retry = router.request()

        let staleResult: Int? = await router.consume(first) { nil }

        #expect(staleResult == nil)
        #expect(router.pendingRequest == retry)

        let retryResult = await router.consume(retry) { 42 }
        #expect(retryResult == 42)
        #expect(router.pendingRequest == nil)
    }

    @MainActor
    @Test("Core Reflect 기본 기간은 이번 주이고 legacy coordinator 기본은 유지된다")
    func reflectCurrentWeekCanBeExplicitDefault() {
        let referenceNow = now
        let source = ReviewCommandDataSource(
            load: { _, _ in throw PlanningError.invalidRequest },
            apply: { _, _ in throw PlanningError.invalidRequest }
        )
        let calendar = Calendar(identifier: .gregorian)
        let current = ReviewCoordinator(
            dataSource: source,
            calendar: calendar,
            now: { referenceNow },
            initialSelection: .currentWeekToDate
        )
        let legacy = ReviewCoordinator(
            dataSource: source,
            calendar: calendar,
            now: { referenceNow }
        )

        #expect(current.selection == .currentWeekToDate)
        #expect(legacy.selection == .lastCompletedWeek)
    }

    @Test("Reflect 기록은 완료 일부 못 함 기록 없음을 함께 세고 나머지는 글로 센다")
    func reflectRecordsCountFourKindsAndNoteTheRest() async throws {
        let bundle = Phase6HPlanningFixture.makeBundle(arguments: [])
        let reviewSource = try #require(bundle.dataSource.review)
        // The fixture's own clock, and the clock the core experience fixture runs on: the
        // blocks of this week are over at both, so none of them is still in progress.
        for asOf in [bundle.now, ScheduleCalendarFixture.now] {
            let snapshot = try await reviewSource.load(.currentWeekToDate, asOf)
            let presentation = ReviewPresentationMapper(calendar: bundle.calendar).map(snapshot)

            // 2026-11-15: 일부 is one of the four kinds, no longer a secondary detail.
            #expect(presentation.records.entries.map(\.text) == [
                "완료 1", "일부 1", "못 함 1", "기록 없음 1",
            ])
            #expect(presentation.records.needsCheck == 1)
            #expect(presentation.records.ongoing == 1)
            // Every block of the fixture is counted, so Reflect lists them all.
            #expect(presentation.reflectFacts.count == 6)
            #expect(presentation.reflectFacts.filter { $0.outcome == "기록 없음" }.count == 1)
            #expect(presentation.executionFacts.contains { $0.outcome == "일부 30분" })
            let retired = ["일부 진행", "하지 못함", "결과 미확인", "실행 기록 확인 필요"]
            #expect(presentation.executionFacts.allSatisfy { !retired.contains($0.outcome) })
            #expect(presentation.commitments.allSatisfy { item in
                item.coverage.allSatisfy { row in !retired.contains { row.hasPrefix($0) } }
            })
        }
    }
}

private enum PlanAdjustmentRequestTestError: Error, Equatable {
    case failed
}

private actor MaruneNowOutcomeRecorder {
    private(set) var value: MaruneNowExecutionOutcome?
    private(set) var blockID: UUID?

    func record(blockID: UUID, outcome: MaruneNowExecutionOutcome) {
        self.blockID = blockID
        value = outcome
    }
}

private enum MaruneNowTestSupport {
    static func record(
        block: ScheduleBlockSnapshot,
        state: ExecutionState,
        durationSeconds: Int
    ) -> ExecutionRecordSnapshot {
        ExecutionRecordSnapshot(
            id: UUID(), executionState: state, source: .manualDuration,
            scheduledBlockID: block.id, scheduledBlockIDSnapshot: block.id,
            actualStart: nil, actualEnd: nil,
            actualDurationSeconds: durationSeconds, plannedPercentage: nil,
            titleSnapshot: block.title, originKind: block.kind,
            routineIDSnapshot: nil, projectStepIDSnapshot: block.projectWorkBlock?.projectStepIDSnapshot,
            lifeAreaIDSnapshot: block.lifeAreaID, categoryIDSnapshot: block.activityCategoryID,
            plannedStartSnapshot: block.plannedStart, plannedEndSnapshot: block.plannedEnd,
            durationVariant: nil, finalizedAt: block.plannedEnd, voidedAt: nil,
            supersedesRecordID: nil, sessions: [], createdAt: block.plannedEnd,
            updatedAt: block.plannedEnd
        )
    }
}
