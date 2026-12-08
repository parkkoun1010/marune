import Foundation
import SwiftData
import Testing
@testable import Marune

/// The week from the usual week (USUAL_WEEK_PLAN §1.3 to §2.4): stamping, + 일정 pushing out what it covers, the week
/// as the engine reads it, and applying a proposal.
@MainActor
@Suite("This week from the usual week")
struct UsualWeekFlowTests {
    private let calendar = Phase6BTestSupport.calendar()
    /// Wednesday 2026-08-12 09:00 in Seoul; the week runs from Monday 08-10.
    private let now = Phase6BTestSupport.now

    private struct Store {
        let persistence: PersistenceController
        let owner: ScheduleStoreActor
        let area: LifeArea
        let health: LifeArea
        let project: Project
        let routine: Routine
    }

    private func day(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        let monday = calendar.date(byAdding: .day, value: -2, to: calendar.startOfDay(for: now))!
        return calendar.date(byAdding: DateComponents(day: day, hour: hour, minute: minute), to: monday)!
    }

    /// 운동 Mon, Wed, Fri 18:00–19:00 (when it can be done: any time); 졸업 Wed, Thu 14:00–16:00; 자유 Wed 20:00–22:00,
    /// all of it 꼭 쉬는 시간; 완충 Thu 10:00–11:00.
    private func makeStore(extra: (ModelContext, LifeArea, Project, Routine) throws -> Void = { _, _, _, _ in }) throws -> Store {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = LifeArea(name: "학업", sortOrder: 0, createdAt: now)
        let health = LifeArea(name: "건강", sortOrder: 1, createdAt: now)
        let project = Project(title: "졸업", status: .active, paceState: .frontline, lifeArea: area, createdAt: now)
        let routine = Routine(
            title: "운동", normalMinutes: 60, reducedMinutes: 60, minimumMinutes: 60,
            targetOccurrencesPerWeek: 3, lifeArea: health, createdAt: now
        )
        routine.availableWindowsData = try UsualWeekAvailability.anytime.encoded()
        for model in [area, health] as [any PersistentModel] { context.insert(model) }
        context.insert(project)
        context.insert(routine)
        func slot(_ label: String, _ mask: Int, _ treatment: RecurringTimePatternTreatment, _ shape: RecurringLocalTimeShape,
                  routineID: UUID? = nil, projectID: UUID? = nil) throws {
            context.insert(RecurringTimePattern(try RecurringTimePatternValue(
                label: label, kind: .custom, weekdays: RecurringWeekdaySet(bitmask: mask), timeShape: shape,
                treatment: treatment, origin: .manual, projectID: projectID, routineID: routineID, createdAt: now
            )))
        }
        let mon = 1 << 1, wed = 1 << 3, thu = 1 << 4, fri = 1 << 5
        try slot("운동", mon | wed | fri, .usualFixed, .fixed(startMinute: 18 * 60, durationMinutes: 60), routineID: routine.id)
        try slot("졸업", wed | thu, .usualFixed, .fixed(startMinute: 14 * 60, durationMinutes: 120), projectID: project.id)
        try slot("자유", wed, .usualFree, .flexibleProtected(windowStartMinute: 20 * 60, windowLengthMinutes: 120,
                                                            requiredProtectedMinutes: 120))
        try slot("완충", thu, .usualBuffer, .fixed(startMinute: 10 * 60, durationMinutes: 60))
        try extra(context, area, project, routine)
        try context.save()
        return Store(persistence: persistence, owner: persistence.planningOwner, area: area, health: health,
                     project: project, routine: routine)
    }

    /// An 일정 the user put down with + (a hard block of its own 할 일).
    private func insertEvent(_ context: ModelContext, area: LifeArea, _ start: Date, _ end: Date) -> ScheduledBlock {
        let item = WorkItem(title: "면접", standaloneLifeArea: area, createdAt: now)
        let block = ScheduledBlock(
            title: "면접", kind: .projectStepWork, constraint: .hard, availability: .busy, approvalSource: .directUser,
            plannedStart: start, plannedEnd: end, estimatedMinutes: Int(end.timeIntervalSince(start) / 60),
            isUserLocked: true, lifeArea: area, createdAt: now
        )
        context.insert(item)
        context.insert(block)
        context.insert(ProjectWorkBlock(
            workItemIDSnapshot: item.id, workItemTitleSnapshot: "면접",
            estimatedMinutesSnapshot: Int(end.timeIntervalSince(start) / 60), workItem: item, scheduledBlock: block,
            createdAt: now
        ))
        return block
    }

    private func blocks(_ store: Store) throws -> [ScheduledBlock] {
        try ModelContext(store.persistence.container).fetch(FetchDescriptor<ScheduledBlock>())
    }

    private func stamped(_ store: Store) throws -> [ScheduledBlock] {
        try blocks(store).filter {
            ($0.routineOccurrence?.generationKey ?? $0.projectWorkBlock?.generationKey)?.hasPrefix("usual:") == true
        }
    }

    private func trustEvents(_ store: Store) throws -> [PlanningTrustEvent] {
        try ModelContext(store.persistence.container).fetch(
            FetchDescriptor<PlanningTrustEvent>(sortBy: [SortDescriptor(\.localOrdinal)])
        )
    }

    // MARK: Stamping

    @Test("Stamping the week twice makes what stamping it once makes")
    func stampingTwiceIsOnce() async throws {
        let store = try makeStore()
        #expect(try await store.owner.stampUsualWeek(now: now, calendar: calendar) == 5)
        let first = try stamped(store).map { "\($0.title) \($0.plannedStart) \($0.planState)" }.sorted()
        #expect(try await store.owner.stampUsualWeek(now: now, calendar: calendar) == 0)
        let second = try stamped(store).map { "\($0.title) \($0.plannedStart) \($0.planState)" }.sorted()
        #expect(first == second)
        #expect(first.count == 5)
        // Monday's 운동 has passed and is made as a plan with no record, a project's block names no task.
        let monday = try #require(try stamped(store).first { $0.plannedStart == day(0, 18) })
        #expect(monday.planState == .planned && monday.kind == .routineOccurrence && monday.approvalSource == .planningProposal)
        let project = try #require(try stamped(store).first { $0.plannedStart == day(2, 14) })
        #expect(project.projectWorkBlock?.workItemIDSnapshot == nil)
        #expect(project.projectWorkBlock?.projectIDSnapshot == store.project.id)
        #expect(project.plannedEnd == day(2, 16))
    }

    @Test("A slot that meets a block is stamped already pushed out, by that block")
    func stampMeetingABlockIsPushedOut() async throws {
        var event: ScheduledBlock?
        let store = try makeStore { context, area, _, _ in
            event = insertEvent(context, area: area, day(3, 14, 30), day(3, 15))
        }
        let eventID = try #require(event?.id)
        try await store.owner.stampUsualWeek(now: now, calendar: calendar)
        let thursday = try #require(try stamped(store).first { $0.plannedStart == day(3, 14) })
        #expect(thursday.planState == .cancelled)
        #expect(thursday.cancellationReasonRaw == ScheduledBlockCancellationReason.pushedOut.rawValue)
        #expect(thursday.pushedOutByBlockID == eventID)
        // Deleting that 일정 before Thursday brings it back.
        let snapshot = try await store.owner.fetchBlock(id: eventID)
        _ = try await store.owner.cancelBlock(id: eventID, expectedUpdatedAt: snapshot.updatedAt, at: now)
        #expect(try stamped(store).first { $0.plannedStart == day(3, 14) }?.planState == .planned)
    }

    @Test("A slot changed for 이번 주부터 is restamped from that time: its later plans move, earlier ones stay")
    func restampFromAChange() async throws {
        let store = try makeStore()
        try await store.owner.stampUsualWeek(now: now, calendar: calendar)
        let slot = try #require(try await store.owner.usualWeekSlots().first { $0.routineID == store.routine.id })
        _ = try await store.owner.updateRecurringTimePattern(id: slot.id, values: RecurringTimePatternWriteValues(
            label: slot.label, kind: slot.kind, weekdays: slot.weekdays,
            timeShape: .fixed(startMinute: 19 * 60, durationMinutes: 60), treatment: slot.treatment,
            activeStartDateKey: nil, activeEndDateKey: nil, travelBeforeMinutes: 0, travelAfterMinutes: 0,
            origin: .manual, provenance: nil, routineID: store.routine.id
        ), at: now)
        let eventsBefore = try trustEvents(store).count

        #expect(try await store.owner.restampUsualWeek(from: now, calendar: calendar) == 2)
        let workouts = try blocks(store).filter { $0.kind == .routineOccurrence }
        // Monday's, before the change, stays as it was.
        #expect(workouts.first { $0.plannedStart == day(0, 18) }?.planState == .planned)
        #expect(!workouts.contains { $0.plannedStart == day(0, 19) })
        for weekday in [2, 4] {
            let old = try #require(workouts.first { $0.plannedStart == day(weekday, 18) })
            #expect(old.planState == .cancelled)
            #expect(old.cancellationReasonRaw == ScheduledBlockCancellationReason.userCancelled.rawValue)
            #expect(workouts.first { $0.plannedStart == day(weekday, 19) }?.planState == .planned)
        }
        // One change-log event under the usual week holds both cancellations and both new plans.
        let events = Array(try trustEvents(store).dropFirst(eventsBefore))
        #expect(events.count == 1)
        #expect(events.first?.consentBoundaryRaw == PlanningTrustConsentBoundary.usualWeek.rawValue)
        #expect(try await store.owner.restampUsualWeek(from: now, calendar: calendar) == 0)
    }

    // MARK: + 일정

    private func conflictContext(_ owner: ScheduleStoreActor, for schedule: DirectScheduleWriteValues) async throws
        -> DirectScheduleConflictContext {
        let service = PlanningSnapshotService(sourceReader: owner, calendar: calendar)
        let scope = try service.makeRevisionScope(
            now: now, horizon: DirectAddConflictHorizon.interval(for: schedule, now: now, calendar: calendar), entityLimit: 500
        )
        let snapshot = try await service.makeSnapshot(scope: scope)
        return DirectScheduleConflictContext(snapshot: snapshot, revisionScope: scope, persistenceRevision: snapshot.revision)
    }

    private func schedule(_ start: Date, _ end: Date) -> DirectScheduleWriteValues {
        DirectScheduleWriteValues(plannedStart: start, plannedEnd: end, timeZoneIdentifier: calendar.timeZone.identifier)
    }

    private func values(_ store: Store) -> WorkItemWriteValues {
        WorkItemWriteValues(
            title: "가족 행사", notes: nil, status: .notStarted, estimatedMinutes: nil, isCritical: false,
            deadline: .none, placement: .standalone(lifeAreaID: store.area.id)
        )
    }

    private func submit(_ store: Store, _ start: Date, _ end: Date) async throws -> UsualWeekScheduleSubmission {
        let schedule = schedule(start, end)
        return try await store.owner.submitDirectScheduleOverUsualWeek(
            workItem: values(store), schedule: schedule,
            conflictContext: try await conflictContext(store.owner, for: schedule), calendar: calendar, at: now
        )
    }

    @Test("+ 일정 over two plans pushes out both in its save, and 되돌리기 or deleting it brings both back")
    func plusScheduleClearsAndRestores() async throws {
        let store = try makeStore()
        try await store.owner.stampUsualWeek(now: now, calendar: calendar)
        let covered = Set(try stamped(store).filter { $0.plannedStart == day(2, 14) || $0.plannedStart == day(2, 18) }.map(\.id))
        #expect(covered.count == 2)
        let eventsBefore = try trustEvents(store).count

        guard case .saved(let receipt, let pushedOut) = try await submit(store, day(2, 13), day(2, 19)) else {
            Issue.record("Two flexible plans under the 일정 must not be asked about")
            return
        }
        #expect(Set(pushedOut) == covered)
        for block in try blocks(store) where covered.contains(block.id) {
            #expect(block.planState == .cancelled)
            #expect(block.cancellationReasonRaw == ScheduledBlockCancellationReason.pushedOut.rawValue)
            #expect(block.pushedOutByBlockID == receipt.scheduledBlockID)
        }
        // One save: the planning-source event of the new 할 일 and one schedule event with the 일정 and both pushes.
        let schedule = try #require(try trustEvents(store).dropFirst(eventsBefore).first {
            $0.eventKindRaw == PlanningTrustEventKind.manualScheduleMutationApplied.rawValue
        })
        guard case .manualSchedule(let payload) = try PlanningTrustCodec.decode(
            kindRaw: schedule.eventKindRaw, version: schedule.payloadVersion, data: schedule.payloadData,
            fingerprint: schedule.payloadFingerprint
        ) else { Issue.record("A schedule event"); return }
        #expect(Set(payload.mutations.filter { $0.operation == .cancel }.map(\.blockID)) == covered)

        // 되돌리기 takes the 일정 away and brings both back.
        try await store.owner.undoDirectSchedule(blockID: receipt.scheduledBlockID, at: now)
        for block in try blocks(store) where covered.contains(block.id) {
            #expect(block.planState == .planned && block.cancellationReasonRaw == nil && block.pushedOutByBlockID == nil)
        }
        #expect(try blocks(store).first { $0.id == receipt.scheduledBlockID }?.planState == .cancelled)

        // Deleting it on the calendar does the same.
        guard case .saved(let again, _) = try await submit(store, day(2, 13), day(2, 19)) else {
            Issue.record("Saved again"); return
        }
        #expect(try blocks(store).filter { covered.contains($0.id) }.allSatisfy { $0.planState == .cancelled })
        let snapshot = try await store.owner.fetchBlock(id: again.scheduledBlockID)
        _ = try await store.owner.cancelBlock(id: again.scheduledBlockID, expectedUpdatedAt: snapshot.updatedAt, at: now)
        #expect(try blocks(store).filter { covered.contains($0.id) }.allSatisfy { $0.planState == .planned })
    }

    @Test("+ 일정 over nothing changes no plan")
    func plusScheduleOverNothing() async throws {
        let store = try makeStore()
        try await store.owner.stampUsualWeek(now: now, calendar: calendar)
        let before = try stamped(store).map { "\($0.id) \($0.planState) \($0.updatedAt)" }.sorted()
        guard case .saved(_, let pushedOut) = try await submit(store, day(2, 10), day(2, 11)) else {
            Issue.record("Saved at once"); return
        }
        #expect(pushedOut.isEmpty)
        #expect(try stamped(store).map { "\($0.id) \($0.planState) \($0.updatedAt)" }.sorted() == before)
    }

    @Test("+ 일정 over a pinned plan asks: 빼기 pushes it out too, 그대로 두기 keeps both")
    func plusScheduleAsksAboutAPinnedPlan() async throws {
        for removes in [true, false] {
            var pinnedID: UUID?
            let store = try makeStore { context, _, _, routine in
                let block = ScheduledBlock(
                    title: "운동", kind: .routineOccurrence, constraint: .flexible, availability: .busy,
                    approvalSource: .planningProposal, plannedStart: day(3, 18), plannedEnd: day(3, 19),
                    estimatedMinutes: 60, isUserLocked: true, lifeArea: routine.lifeArea, createdAt: now
                )
                context.insert(block)
                context.insert(RoutineOccurrence(
                    routineIDSnapshot: routine.id, titleSnapshot: "운동", plannedMinutesSnapshot: 60, routine: routine,
                    scheduledBlock: block, createdAt: now
                ))
                pinnedID = block.id
            }
            let pinned = try #require(pinnedID)
            let schedule = schedule(day(3, 17), day(3, 19))
            let context = try await conflictContext(store.owner, for: schedule)
            guard case .review(let lifeFrames, let overlap) = try await store.owner.submitDirectScheduleOverUsualWeek(
                workItem: values(store), schedule: schedule, conflictContext: context, calendar: calendar, at: now
            ) else {
                Issue.record("A pinned plan must be asked about")
                return
            }
            #expect(lifeFrames == nil)
            #expect(overlap.pinned == [pinned] && overlap.pushOut.isEmpty)
            #expect(try blocks(store).first { $0.id == pinned }?.planState == .planned)

            let saved = try await store.owner.confirmDirectScheduleOverUsualWeek(
                workItem: values(store), schedule: schedule, lifeFrames: nil, overlap: overlap, removesPinned: removes,
                conflictContext: context, calendar: calendar, at: now
            )
            let block = try #require(try blocks(store).first { $0.id == pinned })
            #expect(block.planState == (removes ? .cancelled : .planned))
            #expect(saved.pushedOut == (removes ? [pinned] : []))
            #expect(try blocks(store).first { $0.id == saved.receipt.scheduledBlockID }?.planState == .planned)
        }
    }

    // MARK: The week as the engine reads it

    @Test("일정 are not counted for an activity, 꼭 쉬는 시간 is protected free time, a project's block counts once")
    func theWeekAsTheEngineReadsIt() async throws {
        var taskID: UUID?
        let store = try makeStore { context, area, project, _ in
            _ = insertEvent(context, area: area, day(3, 10), day(3, 11))
            // A task of 졸업 placed by itself, Friday 10:00–11:00: it counts for 졸업, once.
            let task = WorkItem(title: "논문", estimatedMinutes: 60, project: project, createdAt: now)
            let block = ScheduledBlock(
                title: "논문", kind: .projectStepWork, constraint: .flexible, availability: .busy,
                approvalSource: .planningProposal, plannedStart: day(4, 10), plannedEnd: day(4, 11),
                estimatedMinutes: 60, lifeArea: area, createdAt: now
            )
            context.insert(task)
            context.insert(block)
            context.insert(ProjectWorkBlock(
                projectIDSnapshot: project.id, workItemIDSnapshot: task.id, projectTitleSnapshot: project.title,
                workItemTitleSnapshot: "논문", estimatedMinutesSnapshot: 60, workItem: task, scheduledBlock: block,
                createdAt: now
            ))
            taskID = task.id
        }
        try await store.owner.stampUsualWeek(now: now, calendar: calendar)
        let read = try #require(try await store.owner.readUsualWeek(now: now, calendar: calendar))
        let amounts = UsualWeekRead.amounts(read.blocks)
        let projectKey = store.project.id.uuidString
        // Two stamped 2-hour blocks with no task and the task's hour: 5 hours for 졸업, the task no item of its own.
        #expect(amounts[projectKey] == 300)
        #expect(read.info[try #require(taskID).uuidString] == nil)
        #expect(amounts[store.routine.id.uuidString] == 180)
        // The 일정 is its 카테고리's own minutes and no activity's; it takes the 완충 it stands on.
        #expect(read.events[store.area.id.uuidString] == 60)
        #expect(!read.blocks.contains { $0.kind == .buffer && $0.day == 3 })
        // 자유 that is all 꼭 쉬는 시간 is protected free time.
        let free = read.blocks.filter { $0.kind == .free }
        #expect(free.count == 1 && free[0].protected && free[0].day == 2 && free[0].start == 1_200 && free[0].end == 1_320)

        let report = try #require(try await store.owner.usualWeekBalance(now: now, calendar: calendar))
        let bar = try #require(report.bars.first { $0.id == store.area.id.uuidString })
        #expect(bar.usual == 240 && bar.now == 300 && bar.events == 60)
        #expect(report.free.usual == 120 && report.free.now == 120)
    }

    // MARK: Applying a proposal

    /// The week after an 일정 pushed out Wednesday's 운동: the proposal puts 운동 into Thursday's 완충.
    private func pushedOutWeek() async throws -> (Store, UsualWeekBalanceReport) {
        let store = try makeStore()
        try await store.owner.stampUsualWeek(now: now, calendar: calendar)
        _ = try await submit(store, day(2, 18), day(2, 19))
        let report = try #require(try await store.owner.usualWeekBalance(now: now, calendar: calendar))
        return (store, report)
    }

    @Test("이대로 바꾸기 writes in one transaction with one change-log event, and 되돌리기 takes it back")
    func applyAndUndo() async throws {
        let (store, report) = try await pushedOutWeek()
        #expect(report.pushedOut.count == 1)
        let change = try #require(report.changes.first)
        #expect(change.title == "목요일 10:00 운동 1시간")
        #expect(change.detail == "완충 1시간에 넣어요")
        let bar = try #require(report.bars.first { $0.id == store.health.id.uuidString })
        #expect(bar.now == 120 && report.after(bar, selected: [change.id]) == 180)

        let eventsBefore = try trustEvents(store).count
        let applied = try await store.owner.applyUsualWeekChanges(
            report.changes.map(\.writes), against: report.revision, calendar: calendar, at: now
        )
        let events = Array(try trustEvents(store).dropFirst(eventsBefore))
        #expect(events.count == 1)
        #expect(events.first?.consentBoundaryRaw == PlanningTrustConsentBoundary.scheduleApproval.rawValue)
        #expect(events.first?.beforePlanningRevision == report.revision.revision.rawValue)
        let made = try #require(try blocks(store).first { $0.id == applied.created.first })
        #expect(made.planState == .planned && made.plannedStart == day(3, 10) && made.plannedEnd == day(3, 11))
        #expect(made.routineOccurrence?.generationKey?.hasPrefix("balance:") == true)
        let after = try #require(try await store.owner.usualWeekBalance(now: now, calendar: calendar))
        #expect(after.bars.first { $0.id == store.health.id.uuidString }?.now == 180)
        #expect(try await store.owner.usualWeekApplyIsCurrent(applied))

        try await store.owner.undoUsualWeekChanges(applied, at: now)
        #expect(try blocks(store).first { $0.id == made.id }?.planState == .cancelled)
        let undone = try #require(try await store.owner.usualWeekBalance(now: now, calendar: calendar))
        #expect(undone.bars.first { $0.id == store.health.id.uuidString }?.now == 120)
        #expect(!(try await store.owner.usualWeekApplyIsCurrent(applied)))
    }

    @Test("A proposal made before the week changed writes nothing")
    func staleRevisionWritesNothing() async throws {
        let (store, report) = try await pushedOutWeek()
        // The week changes after the proposal: another 일정.
        _ = try await submit(store, day(4, 9), day(4, 10))
        let blocksBefore = try blocks(store).map { "\($0.id) \($0.planState) \($0.updatedAt)" }.sorted()
        let eventsBefore = try trustEvents(store).count
        await #expect(throws: UsualWeekApplyError.stale) {
            _ = try await store.owner.applyUsualWeekChanges(
                report.changes.map(\.writes), against: report.revision, calendar: calendar, at: now
            )
        }
        #expect(try blocks(store).map { "\($0.id) \($0.planState) \($0.updatedAt)" }.sorted() == blocksBefore)
        #expect(try trustEvents(store).count == eventsBefore)
    }

    @Test("An apply that fails at its save leaves nothing written")
    func failedApplyWritesNothing() async throws {
        let (store, report) = try await pushedOutWeek()
        struct Refused: Error {}
        let failing = ScheduleStoreActor(
            modelContainer: store.persistence.container, operationalGate: store.persistence.operationalGate,
            beforeSave: { throw Refused() }
        )
        let blocksBefore = try blocks(store).count
        let eventsBefore = try trustEvents(store).count
        await #expect(throws: UsualWeekApplyError.failed) {
            _ = try await failing.applyUsualWeekChanges(
                report.changes.map(\.writes), against: report.revision, calendar: calendar, at: now
            )
        }
        #expect(try blocks(store).count == blocksBefore)
        #expect(try trustEvents(store).count == eventsBefore)
    }

    @Test("되돌리기 that fails keeps the card of the change and says why; one that works clears it")
    func failedUndoKeepsTheNotice() async throws {
        func applied() async throws -> (Store, UsualWeekApplied, WeekBalanceAppliedNotice) {
            let (store, report) = try await pushedOutWeek()
            let applied = try await store.owner.applyUsualWeekChanges(
                report.changes.map(\.writes), against: report.revision, calendar: calendar, at: now
            )
            let notice = WeekBalanceAppliedNotice(applied: applied, changes: report.changes, titles: report.titles,
                                                  calendar: calendar)
            return (store, applied, notice)
        }

        let (undone, made, notice) = try await applied()
        let cleared = await notice.undone(by: .live(store: undone.owner, calendar: calendar), at: now)
        #expect(cleared == nil)
        #expect(try blocks(undone).first { $0.id == made.created.first }?.planState == .cancelled)

        let (store, change, kept) = try await applied()
        let refusing = WeekBalanceDataSource(
            hasUsualWeek: { true }, report: { _ in nil }, apply: { _, _, _ in throw UsualWeekApplyError.failed },
            isCurrent: { _ in true }, undo: { _, _ in throw UsualWeekApplyError.failed }
        )
        let failed = await kept.undone(by: refusing, at: now)
        #expect(failed?.applied == change && failed?.title == kept.title)
        #expect(failed?.undoFailure == "되돌리지 못했어요. 다시 해 주세요.")

        // The week changed after the change: 되돌리기 is refused and what it made stays.
        _ = try await submit(store, day(4, 9), day(4, 10))
        let stale = await kept.undone(by: .live(store: store.owner, calendar: calendar), at: now)
        #expect(stale?.applied == change)
        #expect(stale?.undoFailure == "그사이 이번 주가 바뀌어서 되돌리지 못했어요")
        #expect(try blocks(store).first { $0.id == change.created.first }?.planState == .planned)
    }

    // MARK: 이번 주 맞추기's deadlines and 일정

    @Test("A deadline already past is shown with what is left and adds nothing to the target or the proposal")
    func passedDeadlineStaysOutOfTheEngine() async throws {
        var taskID: UUID?
        let store = try makeStore { context, _, project, _ in
            // Due Monday 18:00, before now, with 2시간 30분 of its 예상 시간 left.
            let task = WorkItem(title: "중간 보고", estimatedMinutes: 150, deadline: .exactDateTime(day(0, 18)),
                                project: project, createdAt: now)
            context.insert(task)
            taskID = task.id
        }
        try await store.owner.stampUsualWeek(now: now, calendar: calendar)
        let report = try #require(try await store.owner.usualWeekBalance(now: now, calendar: calendar))
        #expect(report.deadlines.isEmpty)
        #expect(report.passed.map(\.id) == [try #require(taskID)])
        #expect(report.passed.first?.status == .passed(left: 150))
        let bar = try #require(report.bars.first { $0.id == store.area.id.uuidString })
        #expect(bar.usual == 240 && bar.target == 240 && bar.now == 240)
        #expect(report.changes.isEmpty)
        #expect(report.left.isEmpty)
    }

    @Test("일정 in a 카테고리 with no slot of the usual week get a row of their own, after the usual week's")
    func eventOnlyCategoriesHaveTheirRows() async throws {
        var family: LifeArea?
        let store = try makeStore { context, _, _, _ in
            let area = LifeArea(name: "가족", sortOrder: 2, createdAt: now)
            context.insert(area)
            _ = insertEvent(context, area: area, day(5, 8), day(5, 18))
            // An Apple copy with no 카테고리.
            context.insert(ScheduledBlock(
                title: "치과", kind: .appleFixed, constraint: .hard, availability: .busy, approvalSource: .calendarImport,
                plannedStart: day(4, 9), plannedEnd: day(4, 10), estimatedMinutes: 60, isUserLocked: true, lifeArea: nil,
                createdAt: now
            ))
            family = area
        }
        try await store.owner.stampUsualWeek(now: now, calendar: calendar)
        let report = try #require(try await store.owner.usualWeekBalance(now: now, calendar: calendar))
        let familyID = try #require(family?.id.uuidString)
        #expect(report.bars.map(\.id) == [store.area.id.uuidString, store.health.id.uuidString, familyID,
                                          UsualWeekRead.Category.noneKey])
        let bar = try #require(report.bars.first { $0.id == familyID })
        #expect(bar.name == "가족" && bar.events == 600 && bar.usual == 0 && bar.target == 0 && bar.now == 0)
        #expect(bar.hasOnlyEvents)
        let none = try #require(report.bars.last)
        #expect(none.name == "카테고리 없음" && none.events == 60 && none.hasOnlyEvents)
        #expect(report.bars.filter { !$0.hasOnlyEvents }.allSatisfy { $0.usual > 0 })
    }

    @Test("꼭 쉬는 시간 goes to one short deadline at a time, in deadline order and whole quarter hours")
    func protectedTimeIsOfferedOnce() async throws {
        var first: UUID?, second: UUID?
        let store = try makeStore { context, area, project, _ in
            project.availableWindowsData = try UsualWeekAvailability.anytime.encoded()
            // An 일정 to 20:10 leaves Wednesday's 꼭 쉬는 시간 from 20:10 to 22:00: 1시간 45분 in whole quarter hours.
            _ = insertEvent(context, area: area, day(2, 19, 50), day(2, 20, 10))
            // Wednesday's 2 hours of 졸업 leave the first 30분 short and nothing for the second before its due.
            let a = WorkItem(title: "초안", estimatedMinutes: 150, deadline: .exactDateTime(day(2, 23)),
                             project: project, createdAt: now)
            let b = WorkItem(title: "발표", estimatedMinutes: 120, deadline: .exactDateTime(day(3, 9)),
                             project: project, createdAt: now)
            context.insert(a)
            context.insert(b)
            first = a.id
            second = b.id
        }
        try await store.owner.stampUsualWeek(now: now, calendar: calendar)
        let report = try #require(try await store.owner.usualWeekBalance(now: now, calendar: calendar))
        let a = try #require(report.deadlines.first { $0.id == first })
        let b = try #require(report.deadlines.first { $0.id == second })
        #expect(a.status == .short(30) && a.note == "마감 전 꼭 쉬는 시간이 30분 있어요")
        #expect(b.status == .short(120) && b.note == "마감 전 꼭 쉬는 시간이 1시간 15분 있어요")
    }
}
