import Foundation
import SwiftData
import Testing
@testable import Marune

/// The weekly list's store path (step 1 S4): one read that writes nothing, the confirmation that
/// stores its changes with clears, and the one writer of an item's default.
@Suite("The weekly list's store path")
@MainActor
struct WeeklyPlanListStoreTests {
    private typealias Journey = PersonalMVPJourney

    private func week(_ journey: Journey) -> DateInterval {
        PlanningWeek(calendar: Journey.calendar).overridePeriod(now: journey.now)
    }

    private func read(_ journey: Journey) async throws -> WeeklyPlanListSource {
        try await journey.persistence.planningOwner.weeklyPlanListSource(
            now: journey.now, week: week(journey)
        )
    }

    /// Every stored item with its version, and the number of every other kind of row, read through
    /// a context of its own.
    private func storeState(_ journey: Journey) throws -> [String] {
        let context = ModelContext(journey.persistence.container)
        func lines<T: PersistentModel>(_ type: T.Type, _ line: (T) -> String) throws -> [String] {
            try context.fetch(FetchDescriptor<T>()).map(line).sorted()
        }
        func count<T: PersistentModel>(_ type: T.Type) throws -> String {
            "\(T.self) \(try context.fetchCount(FetchDescriptor<T>()))"
        }
        return try lines(Routine.self) { "routine \($0.id) \($0.updatedAt.timeIntervalSinceReferenceDate)" }
            + lines(Project.self) { "project \($0.id) \($0.updatedAt.timeIntervalSinceReferenceDate)" }
            + lines(WorkItem.self) { "task \($0.id) \($0.updatedAt.timeIntervalSinceReferenceDate)" }
            + lines(ScheduledBlock.self) { "block \($0.id) \($0.updatedAt.timeIntervalSinceReferenceDate)" }
            + lines(ExecutionRecord.self) { "record \($0.id) \($0.updatedAt.timeIntervalSinceReferenceDate)" }
            + lines(ConfirmedPlanningIntent.self) { "intent \($0.id) \($0.updatedAt.timeIntervalSinceReferenceDate)" }
            + [
                try count(LifeArea.self), try count(ActivityCategory.self), try count(ExternalEventLink.self),
                try count(RoutineOccurrence.self), try count(ProjectWorkBlock.self),
                try count(ExecutionSession.self), try count(PlanningTrustEvent.self),
                try count(RecurringTimePattern.self),
            ]
    }

    /// A block of a project's task at `start`, made the day before, with a record entered now.
    @discardableResult
    private func record(
        of taskID: UUID,
        at start: Date,
        minutes: Int = 60,
        _ state: ExecutionState,
        enteredMinutes: Int,
        in journey: Journey
    ) async throws -> ScheduleBlockSnapshot {
        let owner = journey.persistence.planningOwner
        let block = try await owner.createProjectWorkBlock(
            ProjectWorkBlockDraft(
                projectStepID: taskID, allocatedMinutes: minutes,
                plannedStart: start, plannedEnd: start.addingTimeInterval(Double(minutes * 60))
            ),
            at: journey.now.addingTimeInterval(-12 * 3_600)
        )
        _ = try await owner.logManualExecution(
            draft: ManualExecutionDraft(blockID: block.id, durationSeconds: enteredMinutes * 60, state: state),
            expectedBlockUpdatedAt: block.updatedAt,
            at: journey.now
        )
        return block
    }

    /// Thursday 29 October, a week before the journey's Thursday.
    private func lastThursday(hour: Int) -> Date {
        Journey.date(day: 5, hour: hour).addingTimeInterval(-7 * 86_400)
    }

    /// The stored rows of one item, decoded.
    private func storedRows(of id: UUID, in journey: Journey) async throws -> [ConfirmedCommitmentIntent] {
        try await journey.persistence.planningOwner.phase7FConfirmedIntentSnapshots(limit: 1_000)
            .map(\.intent)
            .filter { intent in
                switch intent.commitmentSource {
                case .routine(let value), .project(let value), .workItem(let value), .lifeArea(let value):
                    value == id
                default:
                    false
                }
            }
    }

    private func confirmationError(
        _ draft: ConfirmedIntentConfirmationDraft,
        in journey: Journey
    ) async -> ConfirmedIntentStoreError? {
        do {
            _ = try await journey.dataSource.confirm(draft)
            return nil
        } catch let error as ConfirmedIntentStoreError {
            return error
        } catch {
            Issue.record("Unexpected error \(error)")
            return nil
        }
    }

    // MARK: - The read

    @Test("The read gives every routine, every open project with its remaining tasks, the records, and the rows, and writes nothing")
    func theReadWritesNothing() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let area = try await journey.area("학업")
        let exercise = try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        try await journey.routine("독서", area: area, occurrencesPerWeek: 2, pace: .dormant)
        let capstone = try await journey.project("캡스톤", area: area)
        let club = try await journey.project("동아리", area: area, classification: .onHold)
        _ = try await journey.persistence.planningOwner.createRoutine(
            values: RoutineWriteValues(
                title: "밴드 연습", notes: nil, paceState: .frontline, normalMinutes: 60, reducedMinutes: 60,
                minimumMinutes: 60, targetOccurrencesPerWeek: 1, lifeAreaID: area, activityCategoryID: nil,
                projectID: club
            ),
            at: journey.now
        )
        let report = try await journey.task("보고서", minutes: 120, project: capstone, deadline: journey.dueOn(day: 7))
        _ = try await journey.task("참고 문헌", minutes: 60, project: capstone)
        _ = try await journey.task("발표 준비", minutes: 60, project: club, deadline: journey.dueOn(day: 7))
        try await journey.workItem("장보기", minutes: 30, area: area, at: journey.now.addingTimeInterval(-86_400))
        try await record(
            of: report.id, at: Journey.date(day: 4, hour: 10), .partial, enteredMinutes: 30, in: journey
        )
        try await journey.confirmDefault(
            source: .routine(routineID: exercise), role: .unspecified,
            target: .band(try AllocationTargetBand(minimum: .occurrences(1), desired: .occurrences(3)))
        )
        try await journey.confirmTarget(
            source: .project(projectID: capstone), target: .none, role: .focus, strength: .intended
        )
        let before = try storeState(journey)

        let source = try await read(journey)

        #expect(try storeState(journey) == before)
        #expect(source.now == journey.now)
        #expect(source.week == week(journey))
        #expect(Set(source.routines.map(\.title)) == ["운동", "독서", "밴드 연습"])
        #expect(source.routines.first { $0.title == "독서" }?.pace == .dormant)
        #expect(source.routines.first { $0.title == "밴드 연습" }?.restsWithProject == true)
        #expect(source.routines.first { $0.title == "운동" }?.restsWithProject == false)
        #expect(Set(source.projects.map(\.title)) == ["캡스톤", "동아리"])
        #expect(source.projects.first { $0.title == "동아리" }?.classification == .onHold)
        #expect(Set(source.tasks.map(\.title)) == ["보고서", "참고 문헌", "발표 준비", "장보기"])
        let reportFacts = try #require(source.tasks.first { $0.id == report.id })
        #expect(reportFacts.projectID == capstone)
        #expect(reportFacts.isBegun)
        #expect(reportFacts.recordedMinutes == 30)
        #expect(source.tasks.first { $0.title == "장보기" }?.lifeAreaID == area)
        #expect(source.intents.contains { $0.commitmentSource == .routine(routineID: exercise) && $0.scope == .persistent })
        #expect(source.intents.contains {
            $0.commitmentSource == .project(projectID: capstone) && $0.scope == .horizonOverride(week(journey))
        })
    }

    @Test("완료 and archived items are not in the list")
    func finishedAndArchivedItemsAreOut() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let owner = journey.persistence.planningOwner
        let area = try await journey.area("학업")
        let oldRoutine = try await journey.routine("옛 루틴", area: area)
        _ = try await owner.archiveRoutine(id: oldRoutine, at: journey.now)
        let done = try await owner.createProject(
            values: ProjectWriteValues(
                title: "졸업", notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
                status: .completed, paceState: .maintenance, lifeAreaID: area, activityCategoryID: nil
            ),
            at: journey.now
        ).id
        _ = try await journey.task("졸업 사진", minutes: 30, project: done)
        let old = try await journey.project("옛 프로젝트", area: area)
        _ = try await journey.task("옛 할 일", minutes: 30, project: old)
        _ = try await owner.archiveProject(id: old, at: journey.now)
        let capstone = try await journey.project("캡스톤", area: area)
        let finished = try await journey.task("끝난 일", minutes: 30, project: capstone)
        _ = try await owner.setWorkItemStatus(
            id: finished.id, expectedUpdatedAt: finished.updatedAt, status: .completed, at: journey.now
        )
        _ = try await journey.task("남은 일", minutes: 30, project: capstone)

        let list = try WeeklyPlanListBuilder(calendar: Journey.calendar).build(try await read(journey))

        #expect(Set(list.rows.map(\.title)) == ["캡스톤", "남은 일"])
    }

    @Test("기록 counts every finalized record, a 완료 at its planned length, and begun is read as planning reads it")
    func recordsAndBegun() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 180, project: capstone)
        let survey = try await journey.task("설문", minutes: 120, project: capstone)
        let talk = try await journey.task("발표", minutes: 60, project: capstone)
        let code = try await journey.task("코드 정리", minutes: 60, project: capstone)
        // 보고서: last Thursday's hour was done (45 minutes entered, the hour counts), and this
        // Wednesday 30 of an hour.
        try await record(of: report.id, at: lastThursday(hour: 10), .completed, enteredMinutes: 45, in: journey)
        try await record(of: report.id, at: Journey.date(day: 4, hour: 10), .partial, enteredMinutes: 30, in: journey)
        // 설문: 40 minutes last Thursday only, and a block of this week not done.
        try await record(of: survey.id, at: lastThursday(hour: 14), .partial, enteredMinutes: 40, in: journey)
        try await record(of: survey.id, at: Journey.date(day: 3, hour: 14), .notDone, enteredMinutes: 0, in: journey)
        // 발표: 진행 중 with no record.
        try await journey.markInProgress(talk)
        // 코드 정리: its block is on Saturday.
        _ = try await journey.persistence.planningOwner.createProjectWorkBlock(
            ProjectWorkBlockDraft(
                projectStepID: code.id, allocatedMinutes: 60,
                plannedStart: Journey.date(day: 7, hour: 9), plannedEnd: Journey.date(day: 7, hour: 10)
            ),
            at: journey.now.addingTimeInterval(-12 * 3_600)
        )

        let tasks = Dictionary(uniqueKeysWithValues: try await read(journey).tasks.map { ($0.id, $0) })

        #expect(tasks[report.id]?.recordedMinutes == 90)
        #expect(tasks[report.id]?.isBegun == true)
        #expect(tasks[survey.id]?.recordedMinutes == 40)
        // An 일부 of last week alone makes a task begun, in planning as in the list (rule 12).
        #expect(tasks[survey.id]?.isBegun == true)
        #expect(tasks[talk.id]?.isBegun == true)
        #expect(tasks[talk.id]?.recordedMinutes == 0)
        #expect(tasks[code.id]?.hasBlockLaterThisWeek == true)
        #expect(tasks[report.id]?.hasBlockLaterThisWeek == false)
    }

    @Test("The read gives a placed task its first block's start, and a routine its occurrences done and placed this week as planning counts them")
    func theReadGivesWhatIsPlaced() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let owner = journey.persistence.planningOwner
        let area = try await journey.area("학업")
        let exercise = try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        let reading = try await journey.routine("독서", area: area, minutes: 30, occurrencesPerWeek: 2)
        // 운동: done on Tuesday, placed on Saturday, and Wednesday's block has no record, so it is
        // neither. Last Thursday's done one is another week's.
        try await journey.completedOccurrence(
            of: exercise, at: Journey.date(day: 3, hour: 9), plannedMinutes: 60, actualMinutes: 60
        )
        try await journey.completedOccurrence(
            of: exercise, at: lastThursday(hour: 9), plannedMinutes: 60, actualMinutes: 60
        )
        _ = try journey.approvedOccurrence(of: exercise, at: Journey.date(day: 7, hour: 9), minutes: 60)
        try await journey.occurrence(of: exercise, at: Journey.date(day: 4, hour: 9), minutes: 60)
        let capstone = try await journey.project("캡스톤", area: area)
        let report = try await journey.task("보고서", minutes: 120, project: capstone, deadline: journey.dueOn(day: 7))
        for (day, hour) in [(7, 9), (6, 14)] {
            _ = try await owner.createProjectWorkBlock(
                ProjectWorkBlockDraft(
                    projectStepID: report.id, allocatedMinutes: 60,
                    plannedStart: Journey.date(day: day, hour: hour),
                    plannedEnd: Journey.date(day: day, hour: hour + 1)
                ),
                at: journey.now.addingTimeInterval(-12 * 3_600)
            )
        }

        let source = try await read(journey)

        let routine = try #require(source.routines.first { $0.id == exercise })
        #expect(routine.doneThisWeek == 1)
        #expect(routine.placedThisWeek == 1)
        #expect(source.routines.first { $0.id == reading }?.doneThisWeek == 0)
        #expect(source.routines.first { $0.id == reading }?.placedThisWeek == 0)
        #expect(source.tasks.first { $0.id == report.id }?.placedStart == Journey.date(day: 6, hour: 14))
        // Planning counts the same occurrences for the routine.
        let commitment = try #require(try await journey.session().context.commitments.first {
            $0.source == .routine(routineID: exercise)
        })
        #expect(commitment.coverage.realized == .occurrences(try PlanningOccurrenceCount(1)))
        #expect(commitment.coverage.alreadyScheduled == .occurrences(try PlanningOccurrenceCount(1)))
    }

    @Test("The read takes a routine's records from around this week only, as planning does, so the records of earlier weeks never fill its limit")
    func earlierRoutineRecordsDoNotFillTheLimit() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let area = try await journey.area("학업")
        let exercise = try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 3)
        // Six done in the weeks before last: more than the limit of 5, and planning reads none.
        for weeksBack in 2...7 {
            try await journey.completedOccurrence(
                of: exercise,
                at: Journey.date(day: 3, hour: 9).addingTimeInterval(-Double(weeksBack) * 7 * 86_400),
                plannedMinutes: 60,
                actualMinutes: 60
            )
        }
        try await journey.completedOccurrence(
            of: exercise, at: Journey.date(day: 3, hour: 9), plannedMinutes: 60, actualMinutes: 60
        )

        let source = try await journey.persistence.planningOwner.weeklyPlanListSource(
            now: journey.now, week: week(journey), entityLimit: 5
        )

        #expect(source.routines.first { $0.id == exercise }?.doneThisWeek == 1)
    }

    @Test("The planning command data source reads the list for this week")
    func theDataSourceReadsTheList() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let area = try await journey.area("학업")
        try await journey.routine("운동", area: area)

        let source = try await journey.dataSource.weeklyPlanList(journey.now)

        #expect(source.week == week(journey))
        #expect(source.routines.map(\.title) == ["운동"])
    }

    @Test("The list's levels are planning's, and the 남은 시간 it stores is what planning places")
    func theListAgreesWithPlanning() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let area = try await journey.area("학업")
        try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 2, pace: .frontline)
        try await journey.routine("독서", area: area, minutes: 30, occurrencesPerWeek: 1)
        try await journey.routine("그림", area: area, occurrencesPerWeek: 1, pace: .dormant)
        let capstone = try await journey.project("캡스톤", area: area)
        let club = try await journey.project("동아리", area: area, classification: .onHold)
        _ = try await journey.task("보고서", minutes: 60, project: capstone, deadline: journey.dueOn(day: 7))
        _ = try await journey.task("발표", minutes: 60, project: capstone, deadline: journey.dueOn(day: 26))
        let notes = try await journey.task("자료 정리", minutes: 120, project: capstone)
        _ = try await journey.task("발표 준비", minutes: 60, project: club, deadline: journey.dueOn(day: 7))
        try await journey.workItem("신청서", minutes: 30, area: area, at: journey.now.addingTimeInterval(-86_400), deadline: journey.dueOn(day: 2))
        try await journey.workItem("장보기", minutes: 30, area: area, at: journey.now.addingTimeInterval(-86_400), deadline: journey.dueOn(day: 6))
        try await record(of: notes.id, at: Journey.date(day: 4, hour: 17), .partial, enteredMinutes: 30, in: journey)
        let session = try await journey.session()

        let list = try WeeklyPlanListBuilder(calendar: Journey.calendar)
            .build(try await journey.dataSource.weeklyPlanList(journey.now))

        let planned = try WeeklyLevelResolver().resolve(
            try WeeklyLevelInput(snapshot: session.loaded.build.snapshot, calendar: Journey.calendar)
        )
        #expect(!planned.isEmpty)
        for value in planned {
            let row = try #require(list.rows.first { $0.source == value.source }, "\(value.source)")
            #expect(row.level == value.level, "\(row.title)")
        }
        #expect(Set(list.rows.filter { $0.level != .rest }.map(\.title))
            == ["운동", "독서", "캡스톤", "보고서", "자료 정리", "장보기"])
        #expect(list.row("자료 정리")?.amount == 90)

        _ = try await journey.dataSource.confirm(try ConfirmedIntentConfirmationDraft(
            intents: list.changes.upserts,
            clears: list.changes.clears,
            origin: .structuredUI,
            confirmedAt: journey.now,
            basedOnRevision: session.context.revision,
            revisionScope: session.loaded.build.scope
        ))
        let proposal = try #require(await journey.primaryProposal())
        let placed = proposal.scheduleCandidates.filter { $0.workItemID == DeadlineTaskJourneyTests.step(notes.id) }
        #expect(placed.map(\.interval.durationMinutes).reduce(0, +) == 90)
    }

    @Test("The list's levels are planning's for items woken this week, and planning places what the list shows")
    func theListAgreesWithPlanningWhenWoken() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let owner = journey.persistence.planningOwner
        let area = try await journey.area("학업")
        try await journey.routine("운동", area: area, minutes: 60, occurrencesPerWeek: 1)
        let reading = try await journey.routine("독서", area: area, minutes: 30, occurrencesPerWeek: 3, pace: .dormant)
        let club = try await journey.project("동아리", area: area, classification: .onHold)
        let band = try await owner.createRoutine(
            values: RoutineWriteValues(
                title: "밴드 연습", notes: nil, paceState: .maintenance, normalMinutes: 60, reducedMinutes: 60,
                minimumMinutes: 60, targetOccurrencesPerWeek: 1, lifeAreaID: area, activityCategoryID: nil,
                projectID: club
            ),
            at: journey.now
        ).id
        let talk = try await journey.task("발표 준비", minutes: 60, project: club, deadline: journey.dueOn(day: 7))
        _ = try await journey.task("회의록", minutes: 30, project: club)
        let session = try await journey.session()
        var draft = WeeklyPlanListDraft()
        let source = try await journey.dataSource.weeklyPlanList(journey.now)
        let builder = WeeklyPlanListBuilder(calendar: Journey.calendar)
        draft.setLevel(.focus, of: try #require(try builder.build(source).row("독서")))
        draft.setCount(2, of: try #require(try builder.build(source, draft: draft).row("독서")))
        draft.setLevel(.maintain, of: try #require(try builder.build(source, draft: draft).row("동아리")))
        draft.setLevel(.maintain, of: try #require(try builder.build(source, draft: draft).row("밴드 연습")))
        let changes = try builder.build(source, draft: draft).changes
        _ = try await journey.dataSource.confirm(try ConfirmedIntentConfirmationDraft(
            intents: changes.upserts,
            clears: changes.clears,
            origin: .structuredUI,
            confirmedAt: journey.now,
            basedOnRevision: session.context.revision,
            revisionScope: session.loaded.build.scope
        ))

        let list = try builder.build(try await journey.dataSource.weeklyPlanList(journey.now))
        let planned = try WeeklyLevelResolver().resolve(
            try WeeklyLevelInput(snapshot: try await journey.session().loaded.build.snapshot, calendar: Journey.calendar)
        )
        for value in planned {
            let row = try #require(list.rows.first { $0.source == value.source }, "\(value.source)")
            #expect(row.level == value.level, "\(row.title)")
        }
        #expect(Set(planned.filter { $0.level != .rest }.map(\.source)) == Set(list.rows.filter { $0.level != .rest }.map(\.source)))
        #expect(list.row("독서")?.level == .focus)
        #expect(list.row("독서")?.amount == 2)
        #expect(list.row("밴드 연습")?.level == .maintain)
        #expect(list.row("발표 준비")?.level == .maintain)
        #expect(list.row("회의록")?.level == .rest)

        let proposal = try #require(await journey.primaryProposal())
        #expect(journey.occurrences(of: reading, in: proposal) == 2)
        #expect(journey.occurrences(of: band, in: proposal) == 1)
        let placed = proposal.scheduleCandidates.filter { $0.workItemID == DeadlineTaskJourneyTests.step(talk.id) }
        #expect(placed.map(\.interval.durationMinutes).reduce(0, +) == 60)
    }

    // MARK: - Confirming with clears

    @Test("A confirmation with clears is bound to its revision: stale writes nothing, current applies at once")
    func clearsAreBoundToTheRevision() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let area = try await journey.area("학업")
        let exercise = try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        let reading = try await journey.routine("독서", area: area, occurrencesPerWeek: 2)
        try await journey.confirmTarget(routine: exercise, occurrences: 2)
        let stale = try await journey.session()
        let clear = PlanningIntentLogicalKey(
            source: .routine(routineID: exercise),
            scope: .bounded(start: week(journey).start, end: week(journey).end)
        )
        let upsert = try WeeklyPlanListFixture.weekValue(
            .routine(routineID: reading), role: .focus, target: .desired(try .occurrences(2)),
            period: week(journey)
        )
        func draft(_ session: PlanningCommandSession) throws -> ConfirmedIntentConfirmationDraft {
            try ConfirmedIntentConfirmationDraft(
                intents: [upsert],
                clears: [clear],
                origin: .structuredUI,
                confirmedAt: journey.now,
                basedOnRevision: session.context.revision,
                revisionScope: session.loaded.build.scope
            )
        }
        try await journey.routine("새 루틴", area: area)
        let before = try storeState(journey)

        let error = await confirmationError(try draft(stale), in: journey)

        guard case .stale = error else {
            Issue.record("Expected a stale confirmation, got \(String(describing: error))")
            return
        }
        #expect(try storeState(journey) == before)

        let result = try await journey.dataSource.confirm(try draft(try await journey.session()))

        #expect(result.inserted == 1)
        #expect(result.deleted == 1)
        #expect(try await storedRows(of: exercise, in: journey).isEmpty)
        #expect(try await storedRows(of: reading, in: journey) == [upsert])
    }

    /// Changed in S8: the value that cannot be stored was a value for this week of a 쉬는 중
    /// routine, which S8 lets the list store (it wakes the routine for the week). It is now one of an
    /// archived routine, which is still refused; the assertions are the same.
    @Test("A confirmation with clears is atomic: a value that cannot be stored keeps the clear from happening")
    func clearsAreAtomic() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let area = try await journey.area("학업")
        let exercise = try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        let resting = try await journey.routine("그림", area: area, occurrencesPerWeek: 1, pace: .dormant)
        _ = try await journey.persistence.planningOwner.archiveRoutine(id: resting, at: journey.now)
        try await journey.confirmTarget(routine: exercise, occurrences: 2)
        let session = try await journey.session()
        let before = try storeState(journey)

        let error = await confirmationError(try ConfirmedIntentConfirmationDraft(
            intents: [try WeeklyPlanListFixture.weekValue(
                .routine(routineID: resting), role: .maintain, target: .desired(try .occurrences(1)),
                period: week(journey)
            )],
            clears: [PlanningIntentLogicalKey(
                source: .routine(routineID: exercise),
                scope: .bounded(start: week(journey).start, end: week(journey).end)
            )],
            origin: .structuredUI,
            confirmedAt: journey.now,
            basedOnRevision: session.context.revision,
            revisionScope: session.loaded.build.scope
        ), in: journey)

        #expect(error == .sourceUnavailable(.routine(routineID: resting)))
        #expect(try storeState(journey) == before)
        #expect(try await storedRows(of: exercise, in: journey).count == 1)
    }

    @Test("The Trust event of a confirmation lists its clears")
    func theTrustEventListsTheClears() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let area = try await journey.area("학업")
        let exercise = try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        try await journey.confirmTarget(routine: exercise, occurrences: 2)
        let session = try await journey.session()

        _ = try await journey.dataSource.confirm(try ConfirmedIntentConfirmationDraft(
            intents: [],
            clears: [PlanningIntentLogicalKey(
                source: .routine(routineID: exercise),
                scope: .bounded(start: week(journey).start, end: week(journey).end)
            )],
            origin: .structuredUI,
            confirmedAt: journey.now,
            basedOnRevision: session.context.revision,
            revisionScope: session.loaded.build.scope
        ))

        let page = try await journey.persistence.planningOwner.fetchPlanningTrustEvents(limit: 5)
        guard case .valid(.intentBatch(let payload)) = page.events.first?.decoded else {
            Issue.record("Expected an intent batch event, got \(String(describing: page.events.first))")
            return
        }
        #expect(page.events.first?.consentBoundary == .intentConfirmation)
        #expect(payload.mutations.count == 1)
        let mutation = try #require(payload.mutations.first)
        #expect(mutation.operation == .clear)
        #expect(mutation.source == PlanningTrustSourceIdentity(kind: .routine, id: exercise))
        #expect(mutation.effectiveStart == week(journey).start)
        #expect(mutation.effectiveEnd == week(journey).end)
        #expect(mutation.beforePolicy != nil)
        #expect(mutation.afterPolicy == nil)
        #expect(try await storedRows(of: exercise, in: journey).isEmpty)
    }

    @Test("A confirmation needs a value or a clear")
    func anEmptyConfirmationIsRefused() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let session = try await journey.session()

        #expect(throws: ConfirmedIntentStoreError.emptyBatch) {
            _ = try ConfirmedIntentConfirmationDraft(
                intents: [],
                clears: [],
                origin: .structuredUI,
                confirmedAt: journey.now,
                basedOnRevision: session.context.revision,
                revisionScope: session.loaded.build.scope
            )
        }
    }

    // MARK: - The default writer

    @Test("반드시 stores a row and the pace 집중; 집중 then clears the row")
    func requiredStoresARowAndFocusClearsIt() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let owner = journey.persistence.planningOwner
        let area = try await journey.area("학업")
        let exercise = try await journey.routine("운동", area: area, occurrencesPerWeek: 3)
        let trustBefore = try await owner.fetchPlanningTrustEvents(limit: 50).events.count

        _ = try await owner.updatePlanningDefault(
            source: .routine(routineID: exercise), level: .required, amount: 3, minimum: nil, at: journey.now
        )

        #expect(try await storedRows(of: exercise, in: journey) == [try ConfirmedCommitmentIntent(
            commitmentSource: .routine(routineID: exercise),
            policy: CommitmentPolicy(
                strength: .required, role: .focus, horizon: .weekly,
                allocationTarget: .desired(try .occurrences(3))
            ),
            intentSource: .explicitPersistent,
            scope: .persistent
        )])
        let routine = try #require(try await read(journey).routines.first { $0.id == exercise })
        #expect(routine.pace == .frontline)
        let events = try await owner.fetchPlanningTrustEvents(limit: 50).events
        #expect(events.count == trustBefore + 2)
        #expect(events.prefix(2).contains { if case .valid(.intentBatch) = $0.decoded { true } else { false } })
        #expect(events.prefix(2).contains { if case .valid(.planningSource) = $0.decoded { true } else { false } })
        let list = try WeeklyPlanListBuilder(calendar: Journey.calendar).build(try await read(journey))
        #expect(list.row("운동")?.level == .required)

        _ = try await owner.updatePlanningDefault(
            source: .routine(routineID: exercise), level: .focus, amount: 3, minimum: nil, at: journey.now
        )

        #expect(try await storedRows(of: exercise, in: journey).isEmpty)
        #expect(try await read(journey).routines.first { $0.id == exercise }?.pace == .frontline)
        let focused = try WeeklyPlanListBuilder(calendar: Journey.calendar).build(try await read(journey))
        #expect(focused.row("운동")?.level == .focus)
    }

    @Test("최소 3 of 5 is a band with no level, and a target edit moves the band with it")
    func aMinimumIsABand() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let owner = journey.persistence.planningOwner
        let area = try await journey.area("학업")
        let exercise = try await journey.routine("운동", area: area, occurrencesPerWeek: 3, pace: .frontline)
        func band(_ minimum: Int, _ desired: Int) throws -> ConfirmedCommitmentIntent {
            try ConfirmedCommitmentIntent(
                commitmentSource: .routine(routineID: exercise),
                policy: CommitmentPolicy(
                    strength: .intended, role: .unspecified, horizon: .weekly,
                    allocationTarget: .band(try AllocationTargetBand(
                        minimum: .occurrences(minimum), desired: .occurrences(desired)
                    ))
                ),
                intentSource: .explicitPersistent,
                scope: .persistent
            )
        }

        _ = try await owner.updatePlanningDefault(
            source: .routine(routineID: exercise), level: .maintain, amount: 5, minimum: 3, at: journey.now
        )

        #expect(try await storedRows(of: exercise, in: journey) == [try band(3, 5)])
        let routine = try #require(try await read(journey).routines.first { $0.id == exercise })
        #expect(routine.pace == .maintenance)
        #expect(routine.targetOccurrencesPerWeek == 5)

        _ = try await owner.updatePlanningDefault(
            source: .routine(routineID: exercise), level: .maintain, amount: 6, minimum: 3, at: journey.now
        )

        #expect(try await storedRows(of: exercise, in: journey) == [try band(3, 6)])
        #expect(try await read(journey).routines.first { $0.id == exercise }?.targetOccurrencesPerWeek == 6)
        let list = try WeeklyPlanListBuilder(calendar: Journey.calendar).build(try await read(journey))
        #expect(list.row("운동")?.minimum == 3)
        #expect(list.row("운동")?.amount == 6)
    }

    @Test("A project's level is its 분류, and 반드시 adds a row that 보류 clears")
    func aProjectsLevel() async throws {
        let journey = try await Journey.open()
        defer { journey.close() }
        let owner = journey.persistence.planningOwner
        let area = try await journey.area("학업")
        let capstone = try await journey.project("캡스톤", area: area)

        _ = try await owner.updatePlanningDefault(
            source: .project(projectID: capstone), level: .required, amount: nil, minimum: nil, at: journey.now
        )

        #expect(try await storedRows(of: capstone, in: journey) == [try ConfirmedCommitmentIntent(
            commitmentSource: .project(projectID: capstone),
            policy: CommitmentPolicy(strength: .required, role: .focus, horizon: .weekly, allocationTarget: .none),
            intentSource: .explicitPersistent,
            scope: .persistent
        )])
        #expect(try await read(journey).projects.first { $0.id == capstone }?.classification == .focus)

        _ = try await owner.updatePlanningDefault(
            source: .project(projectID: capstone), level: .rest, amount: nil, minimum: nil, at: journey.now
        )

        #expect(try await storedRows(of: capstone, in: journey).isEmpty)
        #expect(try await read(journey).projects.first { $0.id == capstone }?.classification == .onHold)
    }
}
