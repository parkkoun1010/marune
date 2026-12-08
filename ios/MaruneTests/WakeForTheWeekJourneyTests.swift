import Foundation
import SwiftData
import Testing
@testable import Marune

/// Waking an item at 쉼 by default for this week only (step 1 S8): a 쉬는 중 routine, a routine
/// resting with its project, and a 보류 project are set in the weekly list like any row, 계획 세우기
/// stores the week's value, planning reads the item while that value applies, and next Monday it
/// rests again. A default of its own stays refused, so 관리's lock (S6) holds.
@Suite("Wake a 쉼 item for this week")
@MainActor
struct WakeForTheWeekJourneyTests {
    private typealias Journey = PersonalMVPJourney

    @Test("A 쉬는 중 routine set to 유지 · 2회 this week is planned twice and rests again next Monday")
    func aRestingRoutineWokenForTheWeek() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("생활")
        let exercise = try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 1)
        let reading = try await journey.routine("독서", area: area, minutes: 30, occurrencesPerWeek: 3, pace: .dormant)
        let coordinator = await command(journey)
        #expect(coordinator.weeklyList?.restingRoutines.map(\.title) == ["독서"])
        let resting = try #require(coordinator.weeklyList?.row("독서"))
        #expect(resting.level == .rest)
        #expect(resting.canChange)
        // At 쉼 it plans nothing, so its count reads 0.
        #expect(resting.amount == 0)

        coordinator.setLevel(.maintain, of: resting)
        #expect(coordinator.weeklyList?.row("독서")?.amount == 3)
        coordinator.setCount(2, of: try #require(coordinator.weeklyList?.row("독서")))

        let woken = try #require(coordinator.weeklyList?.row("독서"))
        #expect(woken.level == .maintain)
        #expect(woken.amount == 2)
        #expect(woken.isThisWeekOnly)
        // Nothing moves under a tap.
        #expect(coordinator.weeklyList?.restingRoutines.map(\.title) == ["독서"])

        coordinator.planNow()
        await settle(coordinator)

        let week = PlanningWeek(calendar: Journey.calendar).overridePeriod(now: journey.now)
        #expect(try await storedRows(journey) == [try weekValue(
            .routine(routineID: reading), role: .maintain, target: .desired(try .occurrences(2)), week: week
        )])
        let proposal = try #require(primary(coordinator))
        #expect(journey.occurrences(of: reading, in: proposal) == 2)
        #expect(journey.occurrences(of: exercise, in: proposal) == 1)
        // The proposal names it as the routine it is.
        #expect(review(coordinator)?.overlayItems.filter { $0.kind == .draftAdded && $0.title == "독서" }.count == 2)
        // After the reload it sits with the routines (by its level this week; the builder's suite
        // pins the order).
        #expect(Set(coordinator.weeklyList?.routines.map(\.title) ?? []) == ["운동", "독서"])
        #expect(coordinator.weeklyList?.restingRoutines.isEmpty == true)
        #expect(coordinator.weeklyList?.row("독서")?.isThisWeekOnly == true)

        coordinator.approve()
        await settle(coordinator)
        let created = try #require(createdBlocks(coordinator), "Expected the plan applied, got \(coordinator.state)")
        #expect(created.count == 3)

        // Next Monday its value has expired: it rests again, and nothing plans it.
        let monday = journey.at(Journey.date(day: 9, hour: 9))
        let next = await command(monday)
        #expect(next.weeklyList?.restingRoutines.map(\.title) == ["독서"])
        let rested = try #require(next.weeklyList?.row("독서"))
        #expect(rested.level == .rest)
        #expect(!rested.isThisWeekOnly)
        #expect(next.session?.loaded.build.snapshot.routines.contains { $0.id == reading } == false)
        next.planNow()
        await settle(next)
        let mondayProposal = try #require(primary(next))
        #expect(monday.occurrences(of: reading, in: mondayProposal) == 0)
        #expect(monday.occurrences(of: exercise, in: mondayProposal) == 1)
        // The blocks placed last week stay: planning never removes applied blocks.
        for id in created {
            #expect(try await journey.persistence.planningOwner.fetchBlock(id: id).planState == .planned)
        }
    }

    @Test("A 보류 project woken this week plans its due tasks and rests next week")
    func anOnHoldProjectWokenForTheWeek() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("생활")
        let career = try await journey.project("취업 준비", area: area)
        _ = try await journey.task("자기소개서", minutes: 60, project: career)
        let club = try await onHoldProject("동아리", area: area, deadline: Journey.date(day: 20, hour: 12), in: journey)
        // 발표 준비 is due next Tuesday, within 7 days; 회의록 takes the project's 20th.
        let talk = try await journey.task("발표 준비", minutes: 60, project: club, deadline: journey.dueOn(day: 10))
        let notes = try await journey.task("회의록", minutes: 30, project: club)
        let coordinator = await command(journey)
        #expect(coordinator.weeklyList?.projects.map(\.project.title) == ["취업 준비", "동아리"])
        let resting = try #require(coordinator.weeklyList?.row("동아리"))
        #expect(resting.level == .rest)
        #expect(resting.canChange)
        #expect(coordinator.weeklyList?.row("발표 준비")?.level == .rest)
        #expect(coordinator.weeklyList?.row("발표 준비")?.canChange == false)

        coordinator.setLevel(.maintain, of: resting)

        // Its tasks can be picked at once, and the due one joins at once.
        #expect(coordinator.weeklyList?.row("동아리")?.level == .maintain)
        #expect(coordinator.weeklyList?.row("동아리")?.isThisWeekOnly == true)
        let joined = try #require(coordinator.weeklyList?.row("발표 준비"))
        #expect(joined.level == .maintain)
        #expect(joined.caption == .due)
        #expect(coordinator.weeklyList?.row("회의록")?.level == .rest)
        #expect(coordinator.weeklyList?.row("회의록")?.canChange == true)
        #expect(coordinator.weeklyList?.row("동아리")?.amount == 60)
        // Nothing moves under a tap.
        #expect(coordinator.weeklyList?.projects.map(\.project.title) == ["취업 준비", "동아리"])

        coordinator.planNow()
        await settle(coordinator)

        let week = PlanningWeek(calendar: Journey.calendar).overridePeriod(now: journey.now)
        #expect(try await storedRows(journey) == [try weekValue(
            .project(projectID: club), role: .maintain, target: .none, week: week
        )])
        let proposal = try #require(primary(coordinator))
        let placed = proposal.scheduleCandidates.filter { $0.workItemID == DeadlineTaskJourneyTests.step(talk.id) }
        #expect(placed.map(\.interval.durationMinutes).reduce(0, +) == 60)
        #expect(!proposal.scheduleCandidates.contains { $0.workItemID == DeadlineTaskJourneyTests.step(notes.id) })
        // After the reload it sits with this week's projects, by its deadline.
        #expect(coordinator.weeklyList?.projects.map(\.project.title) == ["동아리", "취업 준비"])

        coordinator.approve()
        await settle(coordinator)
        guard case .applied = coordinator.state else {
            Issue.record("Expected the plan applied, got \(coordinator.state)")
            return
        }
        // Its placed task is planning's while the project is woken: nothing asks to plan again.
        #expect(try await reasons(journey).isEmpty)

        // Next Monday it rests again with its tasks: planning reads neither.
        let monday = journey.at(Journey.date(day: 9, hour: 9))
        let next = await command(monday)
        #expect(next.weeklyList?.projects.map(\.project.title) == ["취업 준비", "동아리"])
        #expect(next.weeklyList?.row("동아리")?.level == .rest)
        #expect(next.weeklyList?.row("동아리")?.isThisWeekOnly == false)
        #expect(next.weeklyList?.row("회의록")?.level == .rest)
        #expect(next.weeklyList?.row("회의록")?.canChange == false)
        let snapshot = try #require(next.session?.loaded.build.snapshot)
        #expect(!snapshot.projects.contains { $0.id == club })
        #expect(next.session?.context.workGraph.items.isEmpty == true)
    }

    @Test("A task picked with its 보류 project's wake in one confirmation is stored and planned")
    func aTaskPickedWithItsProjectsWake() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("생활")
        let club = try await journey.project("동아리", area: area, classification: .onHold)
        let notes = try await journey.task("회의록", minutes: 60, project: club)
        let coordinator = await command(journey)

        coordinator.setLevel(.focus, of: try #require(coordinator.weeklyList?.row("동아리")))
        coordinator.setPicked(true, of: try #require(coordinator.weeklyList?.row("회의록")))
        #expect(coordinator.weeklyList?.row("회의록")?.level == .focus)
        coordinator.planNow()
        await settle(coordinator)

        let week = PlanningWeek(calendar: Journey.calendar).overridePeriod(now: journey.now)
        #expect(Set(try await storedRows(journey)) == [
            try weekValue(.project(projectID: club), role: .focus, target: .none, week: week),
            try weekValue(.workItem(workItemID: notes.id), role: .focus, target: .none, week: week),
        ])
        let batches = try await intentBatches(journey)
        #expect(batches.count == 1)
        #expect(Set(batches.first?.mutations.map(\.source.id) ?? []) == [club, notes.id])
        let proposal = try #require(primary(coordinator))
        let placed = proposal.scheduleCandidates.filter { $0.workItemID == DeadlineTaskJourneyTests.step(notes.id) }
        #expect(placed.map(\.interval.durationMinutes).reduce(0, +) == 60)
    }

    @Test("A routine resting with its 보류 project is planned when woken by its own row; waking the project alone does not plan it")
    func aRoutineRestingWithItsProject() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("생활")
        let exercise = try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 1)
        let club = try await journey.project("동아리", area: area, classification: .onHold)
        let band = try await journey.persistence.planningOwner.createRoutine(
            values: RoutineWriteValues(
                title: "밴드 연습", notes: nil, paceState: .frontline, normalMinutes: 60, reducedMinutes: 60,
                minimumMinutes: 60, targetOccurrencesPerWeek: 1, lifeAreaID: area, activityCategoryID: nil,
                projectID: club
            ),
            at: journey.now
        ).id
        let first = await command(journey)
        #expect(first.weeklyList?.restingRoutines.map(\.title) == ["밴드 연습"])
        #expect(first.weeklyList?.row("밴드 연습")?.caption == .projectRests)

        // The project alone: its routine keeps resting.
        first.setLevel(.maintain, of: try #require(first.weeklyList?.row("동아리")))
        first.planNow()
        await settle(first)
        let projectOnly = try #require(primary(first))
        #expect(journey.occurrences(of: band, in: projectOnly) == 0)
        #expect(journey.occurrences(of: exercise, in: projectOnly) == 1)
        #expect(first.weeklyList?.row("밴드 연습")?.level == .rest)
        #expect(first.weeklyList?.restingRoutines.map(\.title) == ["밴드 연습"])

        // Its own row wakes it while the project rests again.
        let second = await command(journey)
        second.resetToDefault(try #require(second.weeklyList?.row("동아리")))
        second.setLevel(.maintain, of: try #require(second.weeklyList?.row("밴드 연습")))
        second.planNow()
        await settle(second)

        let week = PlanningWeek(calendar: Journey.calendar).overridePeriod(now: journey.now)
        #expect(try await storedRows(journey) == [try weekValue(
            .routine(routineID: band), role: .maintain, target: .desired(try .occurrences(1)), week: week
        )])
        let routineOnly = try #require(primary(second))
        #expect(journey.occurrences(of: band, in: routineOnly) == 1)
        #expect(review(second)?.overlayItems.contains { $0.kind == .draftAdded && $0.title == "밴드 연습" } == true)
        let snapshot = try #require(second.session?.loaded.build.snapshot)
        #expect(snapshot.routines.contains { $0.id == band })
        #expect(!snapshot.projects.contains { $0.id == club })
        // While woken it keeps the caption of why it rests by default.
        #expect(second.weeklyList?.row("밴드 연습")?.caption == .projectRests)
        #expect(Set(second.weeklyList?.routines.map(\.title) ?? []) == ["운동", "밴드 연습"])
    }

    @Test("A woken routine within its count raises no target-exceeded reason; set back with 기본으로, its placed blocks raise the offer again")
    func aWokenRoutinesPlacedBlocks() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("생활")
        let reading = try await journey.routine("독서", area: area, minutes: 30, occurrencesPerWeek: 2, pace: .dormant)
        let coordinator = await command(journey)
        coordinator.setLevel(.maintain, of: try #require(coordinator.weeklyList?.row("독서")))
        coordinator.planNow()
        await settle(coordinator)
        #expect(primary(coordinator).map { journey.occurrences(of: reading, in: $0) } == 2)
        coordinator.approve()
        await settle(coordinator)
        let placed = Set(try #require(createdBlocks(coordinator), "Expected the plan applied, got \(coordinator.state)"))
        #expect(placed.count == 2)

        // Within this week's count: nothing to adjust.
        #expect(try await reasons(journey).isEmpty)

        // 기본으로 puts it back to 쉼 and stores the clear.
        let after = await command(journey)
        after.resetToDefault(try #require(after.weeklyList?.row("독서")))
        after.planNow()
        await settle(after)
        #expect(try await storedRows(journey).isEmpty)
        #expect(after.weeklyList?.restingRoutines.map(\.title) == ["독서"])

        // Its placed blocks raise what a 쉬는 중 routine's placed blocks raise today, as for a routine
        // never woken whose blocks were placed before it went to rest: planning no longer reads the
        // routine, so each block's source is no longer executable (a replan is offered), and no
        // target-exceeded reason, which needs a current value of the routine.
        let setBack = try await reasons(journey)
        let neverWoken = try await reasonsForARoutinePutToRestAfterItsBlocks()
        #expect(Self.blockReasons(setBack).sorted() == Self.blockReasons(neverWoken.reasons).sorted())
        #expect(Set(Self.unexecutableBlocks(setBack)) == placed)
        #expect(Set(Self.unexecutableBlocks(neverWoken.reasons)) == neverWoken.blocks)
        #expect(!setBack.contains { if case .routinePeriodTargetExceeded = $0 { true } else { false } })
    }

    @Test("A default row for a resting item is still refused; a this-week row for a 완료 or archived item is still refused")
    func refusals() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let owner = journey.persistence.planningOwner
        let area = try await journey.area("생활")
        let reading = try await journey.routine("독서", area: area, occurrencesPerWeek: 2, pace: .dormant)
        let club = try await journey.project("동아리", area: area, classification: .onHold)
        let band = try await owner.createRoutine(
            values: RoutineWriteValues(
                title: "밴드 연습", notes: nil, paceState: .frontline, normalMinutes: 60, reducedMinutes: 60,
                minimumMinutes: 60, targetOccurrencesPerWeek: 1, lifeAreaID: area, activityCategoryID: nil,
                projectID: club
            ),
            at: journey.now
        ).id
        let notes = try await journey.task("회의록", minutes: 30, project: club)
        let finished = try await journey.task("끝난 회의록", minutes: 30, project: club)
        _ = try await owner.setWorkItemStatus(
            id: finished.id, expectedUpdatedAt: finished.updatedAt, status: .completed, at: journey.now
        )
        let done = try await owner.createProject(
            values: ProjectWriteValues(
                title: "졸업", notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
                status: .completed, paceState: .maintenance, lifeAreaID: area, activityCategoryID: nil
            ),
            at: journey.now
        ).id
        let photo = try await journey.task("졸업 사진", minutes: 30, project: done)
        let shelved = try await journey.project("옛 프로젝트", area: area, classification: .onHold)
        let oldTask = try await journey.task("옛 할 일", minutes: 30, project: shelved)
        _ = try await owner.archiveProject(id: shelved, at: journey.now)
        let oldRoutine = try await journey.routine("옛 루틴", area: area, pace: .dormant)
        _ = try await owner.archiveRoutine(id: oldRoutine, at: journey.now)
        let week = PlanningWeek(calendar: Journey.calendar).overridePeriod(now: journey.now)
        let session = try await journey.session()
        let before = try await storedRows(journey)

        func refusal(_ intent: ConfirmedCommitmentIntent) async throws -> ConfirmedIntentStoreError? {
            do {
                _ = try await journey.dataSource.confirm(try ConfirmedIntentConfirmationDraft(
                    intents: [intent],
                    origin: .structuredUI,
                    confirmedAt: journey.now,
                    basedOnRevision: session.context.revision,
                    revisionScope: session.loaded.build.scope
                ))
                return nil
            } catch let error as ConfirmedIntentStoreError {
                return error
            }
        }
        let two = AllocationTargetIntent.desired(try .occurrences(2))
        // A default of its own: 관리's lock (S6) holds.
        let defaults: [ConfirmedCommitmentIntent] = [
            try persistentValue(.routine(routineID: reading), target: two),
            try persistentValue(.routine(routineID: band), target: two),
            try persistentValue(.project(projectID: club), target: .none),
            try persistentValue(.workItem(workItemID: notes.id), target: .none),
        ]
        // A value for this week of an item that is no part of any week.
        let thisWeek: [ConfirmedCommitmentIntent] = [
            try weekValue(.project(projectID: done), role: .maintain, target: .none, week: week),
            try weekValue(.workItem(workItemID: photo.id), role: .maintain, target: .none, week: week),
            try weekValue(.project(projectID: shelved), role: .maintain, target: .none, week: week),
            try weekValue(.workItem(workItemID: oldTask.id), role: .maintain, target: .none, week: week),
            try weekValue(.routine(routineID: oldRoutine), role: .maintain, target: two, week: week),
            try weekValue(.workItem(workItemID: finished.id), role: .maintain, target: .none, week: week),
        ]
        for intent in defaults + thisWeek {
            #expect(try await refusal(intent) == .sourceUnavailable(intent.commitmentSource), "\(intent.commitmentSource)")
        }
        #expect(try await storedRows(journey) == before)
    }

    @Test("A resting item is read exactly when its value applies: last week's value or a later value with no level leaves it at rest")
    func aRestingItemIsReadWhenItsValueApplies() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("생활")
        try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 1)
        let reading = try await journey.routine("독서", area: area, minutes: 30, occurrencesPerWeek: 2, pace: .dormant)
        let source = CommitmentSource.routine(routineID: reading)
        let week = PlanningWeek(calendar: Journey.calendar).overridePeriod(now: journey.now)
        let lastWeek = DateInterval(start: week.start.addingTimeInterval(-7 * 86_400), end: week.start)
        func store(_ intent: ConfirmedCommitmentIntent, confirmedAt: Date) async throws {
            _ = try await journey.persistence.planningOwner.apply(
                batch: try ConfirmedIntentMutationBatch(mutations: [.upsert(try ValidatedConfirmedIntent(
                    intent: intent, confirmationOrigin: .structuredUI, confirmedAt: confirmedAt
                ))]),
                at: confirmedAt
            )
        }
        func isRead() async throws -> Bool {
            try await journey.session().loaded.build.snapshot.routines.contains { $0.id == reading }
        }
        func listLevel() async throws -> PlanningLevel? {
            try WeeklyPlanListBuilder(calendar: Journey.calendar)
                .build(try await journey.dataSource.weeklyPlanList(journey.now))
                .row("독서")?.level
        }

        try await store(
            try weekValue(source, role: .maintain, target: .desired(try .occurrences(2)), week: lastWeek),
            confirmedAt: lastWeek.start.addingTimeInterval(3 * 86_400)
        )
        let readAfterLastWeek = try await isRead()
        #expect(!readAfterLastWeek)
        #expect(try await listLevel() == .rest)

        try await store(
            try weekValue(source, role: .maintain, target: .desired(try .occurrences(2)), week: week),
            confirmedAt: week.start.addingTimeInterval(86_400)
        )
        #expect(try await isRead())
        #expect(try await listLevel() == .maintain)
        let commitment = try #require(try await journey.session().context.commitments.first { $0.source == source })
        #expect(commitment.policy.allocationTarget == .desired(try .occurrences(2)))

        // An older build's count for Thursday and seven days, confirmed later, applies instead: it
        // gives no level, so the routine rests.
        let thursday = DateInterval(start: Journey.date(day: 5, hour: 0), end: Journey.date(day: 12, hour: 0))
        try await store(
            try weekValue(source, role: .unspecified, target: .desired(try .occurrences(1)), week: thursday),
            confirmedAt: Journey.date(day: 5, hour: 5)
        )
        let readAfterTheCount = try await isRead()
        #expect(!readAfterTheCount)
        #expect(try await listLevel() == .rest)
    }

    @Test("A malformed value for this week stays inert for an archived routine, and fails the read for a 쉬는 중 one it could wake")
    func aMalformedWeekValue() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let owner = journey.persistence.planningOwner
        let area = try await journey.area("생활")
        let archived = try await journey.routine("옛 루틴", area: area, pace: .dormant)
        _ = try await owner.archiveRoutine(id: archived, at: journey.now)
        let week = PlanningWeek(calendar: Journey.calendar).overridePeriod(now: journey.now)
        let context = journey.persistence.container.mainContext
        func malformed(_ sourceID: UUID) -> ConfirmedPlanningIntent {
            ConfirmedPlanningIntent(
                sourceKindRaw: ConfirmedPlanningIntentSourceKind.routine.rawValue,
                sourceStableID: sourceID,
                scopeRaw: ConfirmedPlanningIntentScopeKind.boundedOverride.rawValue,
                effectiveStart: week.start,
                effectiveEnd: week.end,
                strengthRaw: CommitmentStrength.intended.rawValue,
                roleRaw: CommitmentRole.maintain.rawValue,
                targetModeRaw: "malformed-policy",
                targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue,
                confirmationOriginRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue,
                confirmedAt: journey.now,
                createdAt: journey.now
            )
        }
        context.insert(malformed(archived))
        try context.save()

        #expect(try await journey.session().loaded.build.snapshot.intentInputs.isEmpty)

        let reading = try await journey.routine("독서", area: area, pace: .dormant)
        let row = malformed(reading)
        context.insert(row)
        try context.save()

        await #expect(throws: ConfirmedIntentStoreError.invalidPersistedIntent(row.id)) {
            _ = try await journey.dataSource.load(journey.request)
        }
        #expect(try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 2)
    }

    @Test("A woken item counts toward the snapshot's limits")
    func wokenItemsCountTowardTheLimits() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let owner = journey.persistence.planningOwner
        let area = try await journey.area("생활")
        try await journey.routine("운동", area: area, occurrencesPerWeek: 1)
        try await journey.routine("명상", area: area, occurrencesPerWeek: 1)
        let reading = try await journey.routine("독서", area: area, occurrencesPerWeek: 2, pace: .dormant)
        let week = PlanningWeek(calendar: Journey.calendar).overridePeriod(now: journey.now)
        _ = try await owner.apply(
            batch: try ConfirmedIntentMutationBatch(mutations: [.upsert(try ValidatedConfirmedIntent(
                intent: try weekValue(
                    .routine(routineID: reading), role: .maintain, target: .desired(try .occurrences(2)), week: week
                ),
                confirmationOrigin: .structuredUI,
                confirmedAt: journey.now
            ))]),
            at: journey.now
        )
        func request(limit: Int) throws -> PlanningSnapshotReadRequest {
            PlanningSnapshotReadRequest(
                now: journey.now,
                horizon: try PlanningWeek(calendar: Journey.calendar).horizon(now: journey.now),
                evidenceStart: week.start,
                entityLimit: limit
            )
        }

        let read = try await owner.phase6PlanningSnapshotSource(request: try request(limit: 3))
        #expect(read.routines.count == 3)
        await #expect(throws: PlanningFoundationError.planningRealityLimitExceeded(entity: .routines, limit: 2)) {
            _ = try await owner.phase6PlanningSnapshotSource(request: try request(limit: 2))
        }
    }

    // MARK: - Helpers

    private func command(_ journey: Journey) async -> PlanningCommandCoordinator {
        let now = journey.now
        let coordinator = PlanningCommandCoordinator(
            dataSource: journey.dataSource,
            calendar: Journey.calendar,
            now: { now }
        )
        coordinator.start()
        await settle(coordinator)
        return coordinator
    }

    private func settle(_ coordinator: PlanningCommandCoordinator) async {
        await coordinator.waitForCurrentOperation()
        await coordinator.executionFeedbackCoordinator?.waitForCurrentOperation()
    }

    private func primary(_ coordinator: PlanningCommandCoordinator) -> PlanningProposal? {
        guard case .proposalReview(_, let set, _) = coordinator.state else { return nil }
        return set.primary
    }

    private func review(_ coordinator: PlanningCommandCoordinator) -> ProposalReviewViewData? {
        guard case .proposalReview(_, _, let value) = coordinator.state else { return nil }
        return value
    }

    /// The blocks 이대로 적용 created, or nil when the plan was not applied.
    private func createdBlocks(_ coordinator: PlanningCommandCoordinator) -> [UUID]? {
        guard case .applied(_, let result) = coordinator.state,
              case .applied(let success) = result else { return nil }
        return success.createdBlockIDs
    }

    /// A 보류 project, with a deadline when given.
    private func onHoldProject(
        _ title: String,
        area: UUID,
        deadline: Date?,
        in journey: Journey
    ) async throws -> UUID {
        let stored = ProjectClassification.onHold.stored(keepingPace: .maintenance)
        return try await journey.persistence.planningOwner.createProject(
            values: ProjectWriteValues(
                title: title, notes: nil, outcome: nil, completionCriteria: nil, deadline: deadline,
                status: stored.status, paceState: stored.pace, lifeAreaID: area, activityCategoryID: nil
            ),
            at: journey.now
        ).id
    }

    private func weekValue(
        _ source: CommitmentSource,
        strength: CommitmentStrength = .intended,
        role: CommitmentRole,
        target: AllocationTargetIntent,
        week: DateInterval
    ) throws -> ConfirmedCommitmentIntent {
        try ConfirmedCommitmentIntent(
            commitmentSource: source,
            policy: CommitmentPolicy(strength: strength, role: role, horizon: .weekly, allocationTarget: target),
            intentSource: .horizonOverride,
            scope: .horizonOverride(week)
        )
    }

    private func persistentValue(
        _ source: CommitmentSource,
        target: AllocationTargetIntent
    ) throws -> ConfirmedCommitmentIntent {
        try ConfirmedCommitmentIntent(
            commitmentSource: source,
            policy: CommitmentPolicy(strength: .intended, role: .maintain, horizon: .weekly, allocationTarget: target),
            intentSource: .explicitPersistent,
            scope: .persistent
        )
    }

    /// Every stored planning value, decoded.
    private func storedRows(_ journey: Journey) async throws -> [ConfirmedCommitmentIntent] {
        try await journey.persistence.planningOwner.phase7FConfirmedIntentSnapshots(limit: 1_000)
            .map(\.intent)
    }

    /// The intent batches the Trust ledger recorded, oldest first.
    private func intentBatches(_ journey: Journey) async throws -> [PlanningTrustIntentBatchPayload] {
        let page = try await journey.persistence.planningOwner.fetchPlanningTrustEvents(limit: 200)
        return page.events.sorted { $0.localOrdinal < $1.localOrdinal }.compactMap { event in
            guard case .valid(.intentBatch(let batch)) = event.decoded else { return nil }
            return batch
        }
    }

    /// Why the plan as it stands asks to be adjusted, as the execution feedback reads it.
    private func reasons(_ journey: Journey) async throws -> [ReplanNeedReason] {
        let build = try await journey.dataSource.load(journey.request).build
        let observations = try PlanExecutionObserver().observe(snapshot: build.snapshot, asOf: journey.now)
        let health = try CurrentPlanHealthEvaluator().evaluate(
            snapshot: build.snapshot,
            context: build.context,
            observations: observations,
            asOf: journey.now
        )
        return try ReplanNeedEvaluator().evaluate(
            context: build.context,
            observations: observations,
            planHealth: health,
            scope: build.scope,
            asOf: journey.now
        ).reasons
    }

    /// Today's case: a routine of 유지 with its two occurrences placed, then put to 쉼 in 관리, with
    /// no value for this week ever stored.
    private func reasonsForARoutinePutToRestAfterItsBlocks() async throws -> (reasons: [ReplanNeedReason], blocks: Set<UUID>) {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("생활")
        let reading = try await journey.routine("독서", area: area, minutes: 30, occurrencesPerWeek: 2)
        let coordinator = await command(journey)
        coordinator.planNow()
        await settle(coordinator)
        coordinator.approve()
        await settle(coordinator)
        let created = try #require(createdBlocks(coordinator), "Expected the plan applied, got \(coordinator.state)")
        _ = try await journey.persistence.planningOwner.updatePlanningDefault(
            source: .routine(routineID: reading), level: .rest, amount: 2, minimum: nil, at: journey.now
        )
        #expect(try await storedRows(journey).isEmpty)
        return (try await reasons(journey), Set(created))
    }

    /// Each reason that names a block, by its kind.
    private static func blockReasons(_ reasons: [ReplanNeedReason]) -> [String] {
        reasons.compactMap { reason in
            switch reason {
            case .futureSourceNoLongerExecutable: "futureSourceNoLongerExecutable"
            case .routinePeriodTargetExceeded: "routinePeriodTargetExceeded"
            case .futureScheduleConflict: "futureScheduleConflict"
            case .futureScheduleOutsideValidWindow: "futureScheduleOutsideValidWindow"
            default: nil
            }
        }
    }

    private static func unexecutableBlocks(_ reasons: [ReplanNeedReason]) -> [UUID] {
        reasons.compactMap { reason in
            guard case .futureSourceNoLongerExecutable(let blockID, _) = reason else { return nil }
            return blockID
        }
    }
}
