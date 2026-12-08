import Foundation
import SwiftData
import Testing
@testable import Marune

/// 2026-12-01, slice 4c of the Apple copy-once plan (`docs/APPLE_COPY_ONCE_PLAN.md`): a planning read
/// takes every 할 일, but an 일정 only when one of its blocks is in the read's window or one of the
/// records it reads names it, and counts only what it takes toward its limit, so a copied year of
/// events neither slows it nor fills it.
@MainActor
@Suite("A planning read takes only the 일정 of its window")
struct PlanningScheduleEntryWindowTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        calendar.locale = Locale(identifier: "ko_KR")
        return calendar
    }()

    private static func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: 2026, month: month, day: day, hour: hour, minute: minute
        ))!
    }

    /// Thursday morning of the week from Monday 30 November. Planning's window is today to Monday,
    /// its records go back to Monday, the planning screen's read looks 14 days ahead, and the weekly
    /// list reads the week.
    private static let now = date(12, 3, 9)

    private struct Entry {
        let itemID: UUID
        let blockID: UUID
    }

    private struct World {
        let persistence: PersistenceController
        /// A 할 일 with no time.
        let report: UUID
        /// A 할 일 given a time later, outside every window.
        let rehearsal: UUID
        /// 일정 copied in one save: tomorrow, on Tuesday and recorded done, on Wednesday, ten days
        /// ahead, and four weeks ahead.
        let dentist: Entry
        let meeting: Entry
        let lunch: Entry
        let workshop: Entry
        let conference: Entry

        @MainActor var owner: PlanningPersistenceOwner { persistence.planningOwner }
    }

    private func makeWorld() async throws -> World {
        let persistence = try PersistenceController.preview()
        let area = try LifeStructureService(context: persistence.container.mainContext)
            .createLifeArea(name: "생활", at: Self.date(11, 28, 9))
        let owner = persistence.planningOwner
        func task(_ title: String) -> WorkItemWriteValues {
            WorkItemWriteValues(
                title: title, notes: nil, status: .notStarted, estimatedMinutes: 60, isCritical: false,
                deadline: .none, placement: .standalone(lifeAreaID: area.id)
            )
        }
        func hour(from start: Date) -> DirectScheduleWriteValues {
            DirectScheduleWriteValues(
                plannedStart: start, plannedEnd: start.addingTimeInterval(3_600),
                timeZoneIdentifier: Self.calendar.timeZone.identifier
            )
        }
        let report = try await owner.createWorkItem(values: task("보고서"), at: Self.date(11, 28, 10))
        let rehearsal = try await owner.createWorkItem(values: task("발표 연습"), at: Self.date(11, 28, 10, 10))
        _ = try await owner.scheduleDirectWorkItem(
            id: rehearsal.id, schedule: hour(from: Self.date(12, 28, 10)),
            conflictSnapshot: PlanningSnapshot(
                capturedAt: Self.date(11, 28, 10, 30),
                horizon: DateInterval(start: Self.date(11, 28), end: Self.date(12, 31)),
                revision: PlanningRevision(rawValue: "empty"),
                projects: [], projectSteps: [], routines: [], scheduledBlocks: [],
                executions: [], externalEvents: [], intentInputs: []
            ),
            calendar: Self.calendar, at: Self.date(11, 28, 10, 30)
        )
        let copied: [(String, Date)] = [
            ("치과", Self.date(12, 4, 14)), ("회의", Self.date(12, 1, 10)), ("점심", Self.date(12, 2, 12)),
            ("워크숍", Self.date(12, 13, 14)), ("학회", Self.date(12, 28, 14)),
        ]
        let receipt = try await owner.copyScheduleEntries(copied.map { title, start in
            CalendarCopyEntry(
                originKey: "event-\(title)", title: title, location: nil, lifeAreaID: area.id,
                shape: .scheduleEntry(hour(from: start))
            )
        }, at: Self.date(11, 29, 9))
        let entries = try receipt.scheduledBlockIDs.map { try entry(ofBlock: $0, in: persistence) }
        try recordDone(entries[1], in: persistence)
        return World(
            persistence: persistence, report: report.id, rehearsal: rehearsal.id,
            dentist: entries[0], meeting: entries[1], lunch: entries[2], workshop: entries[3],
            conference: entries[4]
        )
    }

    private func block(_ id: UUID, in context: ModelContext) throws -> ScheduledBlock {
        try #require(try context.fetch(FetchDescriptor<ScheduledBlock>(predicate: #Predicate { $0.id == id })).first)
    }

    private func entry(ofBlock id: UUID, in persistence: PersistenceController) throws -> Entry {
        let context = ModelContext(persistence.container)
        let item = try #require(try block(id, in: context).projectWorkBlock?.workItem)
        #expect(item.isScheduleEntry)
        return Entry(itemID: item.id, blockID: id)
    }

    /// A finalized 완료 record of the 일정's hour.
    private func recordDone(_ entry: Entry, in persistence: PersistenceController) throws {
        let context = ModelContext(persistence.container)
        let block = try block(entry.blockID, in: context)
        context.insert(ExecutionRecord(
            executionState: .completed, source: .manualDuration, scheduledBlockIDSnapshot: block.id,
            actualDurationSeconds: 3_600, titleSnapshot: block.title, originKind: .projectStepWork,
            projectStepIDSnapshot: entry.itemID, plannedStartSnapshot: block.plannedStart,
            plannedEndSnapshot: block.plannedEnd, finalizedAt: block.plannedEnd, scheduledBlock: block,
            createdAt: block.plannedEnd
        ))
        try context.save()
    }

    private func planningRead(_ world: World, limit: Int) async throws -> PlanningSnapshotSource {
        let week = PlanningWeek(calendar: Self.calendar)
        return try await world.owner.readPlanningSnapshotSource(request: PlanningSnapshotReadRequest(
            now: Self.now,
            horizon: try week.horizon(now: Self.now),
            evidenceStart: week.interval(containing: Self.now).start,
            entityLimit: limit
        ))
    }

    private func realityRead(_ world: World, limit: Int) async throws -> PlanningRealitySnapshot {
        try await world.owner.fetchPlanningReality(query: PlanningRealityQuery(
            referenceNow: Self.now, calendar: Self.calendar, entityLimit: limit
        ))
    }

    private func listRead(_ world: World, limit: Int) async throws -> WeeklyPlanListSource {
        try await world.owner.weeklyPlanListSource(
            now: Self.now,
            week: PlanningWeek(calendar: Self.calendar).overridePeriod(now: Self.now),
            entityLimit: limit
        )
    }

    @Test("An 일정 with a block in the window is read, and its block keeps its source in the plan's health")
    func entryInTheWindowKeepsItsSource() async throws {
        let world = try await makeWorld()
        let built = try await PlanningContextBuilder(
            sourceReader: world.owner, persistenceSourceReader: world.owner, calendar: Self.calendar
        ).build(request: PlanningRequest(
            now: Self.now, horizon: try PlanningWeek(calendar: Self.calendar).horizon(now: Self.now)
        ))
        let snapshot = built.snapshot
        #expect(snapshot.standaloneWorkItems.first { $0.id == world.dentist.itemID }?.isScheduleEntry == true)
        #expect(snapshot.scheduledBlocks.contains { $0.id == world.dentist.blockID })

        func health(_ snapshot: PlanningSnapshot) throws -> CurrentPlanHealth {
            try CurrentPlanHealthEvaluator().evaluate(
                snapshot: snapshot,
                context: built.context,
                observations: try PlanExecutionObserver().observe(snapshot: snapshot, asOf: Self.now),
                asOf: Self.now
            )
        }
        #expect(try health(snapshot).isStructurallyValid)
        // Without its 일정 the block would have no source: the read has to keep it.
        let withoutDentist = PlanningSnapshot(
            capturedAt: snapshot.capturedAt,
            horizon: snapshot.horizon,
            revision: snapshot.revision,
            lifeAreas: snapshot.lifeAreas,
            activityCategories: snapshot.activityCategories,
            projects: snapshot.projects,
            projectSteps: snapshot.projectSteps,
            standaloneWorkItems: snapshot.standaloneWorkItems.filter { $0.id != world.dentist.itemID },
            routines: snapshot.routines,
            scheduledBlocks: snapshot.scheduledBlocks,
            executions: snapshot.executions,
            externalEvents: snapshot.externalEvents,
            recurringTimePatterns: snapshot.recurringTimePatterns,
            intentInputs: snapshot.intentInputs
        )
        #expect(try health(withoutDentist).issues.contains(.sourceNoLongerExecutable(blockID: world.dentist.blockID)))
    }

    @Test("An 일정 with no block in a read's window is not read; a 할 일 always is, and an 일정 its record names")
    func entriesOutsideTheWindowStayOut() async throws {
        let world = try await makeWorld()

        // Planning: tomorrow's 일정, and Tuesday's through its record, which stays in the snapshot.
        let planning = try await planningRead(world, limit: 10_000)
        #expect(Set(planning.standaloneWorkItems.map(\.id))
            == [world.report, world.rehearsal, world.dentist.itemID, world.meeting.itemID])
        #expect(Set(planning.standaloneWorkItems.filter(\.isScheduleEntry).map(\.id))
            == [world.dentist.itemID, world.meeting.itemID])
        #expect(planning.executions.contains { $0.projectStepID == world.meeting.itemID })

        // The planning screen's read looks 14 days ahead, so the workshop is in it.
        let reality = try await realityRead(world, limit: 10_000)
        #expect(Set(reality.standaloneWorkItems.map(\.id))
            == [world.report, world.rehearsal, world.dentist.itemID, world.workshop.itemID])

        // The weekly list shows the 할 일 alone, as before.
        let list = try await listRead(world, limit: 10_000)
        #expect(Set(list.tasks.map(\.id)) == [world.report, world.rehearsal])
    }

    @Test("Each read counts only the items it takes toward its limit")
    func limitCountsTheItemsRead() async throws {
        let world = try await makeWorld()
        let overflow = { (limit: Int) in
            PlanningFoundationError.planningRealityLimitExceeded(entity: .workItems, limit: limit)
        }

        // Seven standalone items are stored; planning takes four of them.
        #expect(try await planningRead(world, limit: 4).standaloneWorkItems.count == 4)
        await #expect(throws: overflow(3)) { _ = try await planningRead(world, limit: 3) }

        #expect(try await realityRead(world, limit: 4).standaloneWorkItems.count == 4)
        await #expect(throws: overflow(3)) { _ = try await realityRead(world, limit: 3) }

        // The list takes the 일정 of the whole week: Tuesday's, Wednesday's, and tomorrow's.
        #expect(try await listRead(world, limit: 5).tasks.count == 2)
        await #expect(throws: overflow(4)) { _ = try await listRead(world, limit: 4) }
    }
}
