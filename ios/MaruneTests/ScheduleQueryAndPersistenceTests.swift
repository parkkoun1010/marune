import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct ScheduleQueryAndPersistenceTests {
    @Test("Range query uses strict overlap and optional filters")
    func overlapAndFilters() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let base = ScheduleTestSupport.baseDate
        let before = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "이전",
                start: base.addingTimeInterval(-7_200),
                minutes: 60
            )
        )
        let overlap = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "겹침",
                start: base.addingTimeInterval(-1_800),
                minutes: 60,
                lifeAreaID: origin.lifeAreaID
            )
        )
        let inside = try await actor.createMaruneFixedBlock(
            ScheduleTestSupport.blockDraft(
                title: "내부",
                start: base.addingTimeInterval(600),
                minutes: 10,
                lifeAreaID: origin.lifeAreaID
            )
        )
        let after = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "이후",
                start: base.addingTimeInterval(7_200),
                minutes: 60
            )
        )

        let results = try await actor.fetchBlocks(
            query: ScheduleQuery(
                start: base,
                end: base.addingTimeInterval(3_600),
                lifeAreaID: origin.lifeAreaID,
                blocksPlanning: true
            )
        )
        #expect(results.map(\.id) == [overlap.id, inside.id])
        #expect(!results.map(\.id).contains(before.id))
        #expect(!results.map(\.id).contains(after.id))
    }

    @Test("Query results use stable start, end, creation, and UUID ordering")
    func stableOrdering() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let base = ScheduleTestSupport.baseDate
        let laterEnd = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "긴 블록", start: base, minutes: 60),
            at: base
        )
        let laterCreated = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "나중 생성", start: base, minutes: 30),
            at: base.addingTimeInterval(2)
        )
        let earlierCreated = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "먼저 생성", start: base, minutes: 30),
            at: base.addingTimeInterval(1)
        )
        let results = try await actor.fetchBlocks(
            query: ScheduleQuery(
                start: base.addingTimeInterval(-1),
                end: base.addingTimeInterval(7_200)
            )
        )
        #expect(results.map(\.id) == [earlierCreated.id, laterCreated.id, laterEnd.id])
    }

    @Test("Invalid query range and missing block return typed errors")
    func queryAndLookupErrors() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let base = ScheduleTestSupport.baseDate
        await expectScheduleError(.invalidQueryRange) {
            _ = try await actor.fetchBlocks(query: ScheduleQuery(start: base, end: base))
        }
        let missing = UUID()
        await expectScheduleError(.scheduleBlockNotFound(missing)) {
            _ = try await actor.fetchBlock(id: missing)
        }
    }

    @Test("Routine and Project future impacts exclude past and cancelled blocks")
    func futureImpactQueries() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let now = ScheduleTestSupport.baseDate
        _ = try await actor.createRoutineOccurrenceBlock(
            ScheduleTestSupport.routineDraft(
                routineID: origin.routineID,
                start: now.addingTimeInterval(-7_200)
            )
        )
        let routineFuture = try await actor.createRoutineOccurrenceBlock(
            ScheduleTestSupport.routineDraft(
                routineID: origin.routineID,
                start: now.addingTimeInterval(7_200)
            )
        )
        let routineCancelled = try await actor.createRoutineOccurrenceBlock(
            ScheduleTestSupport.routineDraft(
                routineID: origin.routineID,
                start: now.addingTimeInterval(10_800)
            )
        )
        _ = try await actor.cancelBlock(
            id: routineCancelled.id,
            expectedUpdatedAt: routineCancelled.updatedAt,
            at: now
        )
        let projectFuture = try await actor.createProjectWorkBlock(
            ScheduleTestSupport.projectDraft(
                stepID: origin.projectStepID,
                start: now.addingTimeInterval(14_400)
            )
        )

        let routineImpacts = try await actor.fetchFutureBlocks(
            forRoutineID: origin.routineID,
            after: now
        )
        let projectImpacts = try await actor.fetchFutureBlocks(
            forProjectID: origin.projectID,
            after: now
        )
        let stepImpacts = try await actor.fetchFutureBlocks(
            forProjectStepID: origin.projectStepID,
            after: now
        )
        #expect(routineImpacts.map(\.blockID) == [routineFuture.id])
        #expect(routineImpacts.first?.originIDSnapshot == origin.routineID)
        #expect(projectImpacts.map(\.blockID) == [projectFuture.id])
        #expect(stepImpacts.map(\.blockID) == [projectFuture.id])
    }

    @Test("Snapshots and internal block values persist after disk reopen")
    func snapshotPersistsAfterReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MaruneScheduleSnapshot-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = directory.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = try await writeSnapshotFixture(to: storeURL)

        let reopened = try PersistenceController.temporaryDisk(at: storeURL)
        let actor = ScheduleStoreActor(modelContainer: reopened.container)
        let snapshot = try await actor.fetchBlock(id: id)
        #expect(snapshot.title == "디스크 일정")
        #expect(snapshot.notes == "메모")
        #expect(snapshot.location == "서울")
        #expect(snapshot.kind == .maruneFixed)
        #expect(snapshot.lifeAreaID != nil)
    }

    @Test("Derived details and origin relationships persist after disk reopen")
    func derivedRelationshipsPersistAfterReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MaruneScheduleDerived-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = directory.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: directory) }
        let ids = try await writeDerivedFixture(to: storeURL)

        let reopened = try PersistenceController.temporaryDisk(at: storeURL)
        let actor = ScheduleStoreActor(modelContainer: reopened.container)
        let occurrence = try await actor.fetchBlock(id: ids.occurrence)
        let work = try await actor.fetchBlock(id: ids.work)
        #expect(occurrence.routineOccurrence?.routineIDSnapshot == ids.routine)
        #expect(occurrence.routineOccurrence?.plannedMinutesSnapshot == 20)
        #expect(work.projectWorkBlock?.projectIDSnapshot == ids.project)
        #expect(work.projectWorkBlock?.projectStepIDSnapshot == ids.step)
    }

    // MARK: - A project slot's block (U1, 2026-12-05)

    /// A project slot's block as stamping will make it (`docs/USUAL_WEEK_PLAN.md` §1.4): the project's
    /// title, 카테고리, and length, and a detail that names the project and no task. Beside it, the block
    /// of a task deleted since, which keeps the task's ID and name.
    private func insertProjectSlot(
        _ origin: ScheduleOriginFixture,
        in persistence: PersistenceController,
        start: Date
    ) throws -> (slot: UUID, orphan: UUID) {
        let context = persistence.container.mainContext
        let project = try #require(try context.fetch(FetchDescriptor<Project>()).first { $0.id == origin.projectID })
        let area = try #require(try context.fetch(FetchDescriptor<LifeArea>()).first { $0.id == origin.lifeAreaID })
        let base = ScheduleTestSupport.baseDate
        func block(_ title: String, at start: Date) -> ScheduledBlock {
            ScheduledBlock(
                title: title, kind: .projectStepWork, planState: .planned, constraint: .flexible,
                availability: .busy, approvalSource: .planningProposal, plannedStart: start,
                plannedEnd: start.addingTimeInterval(90 * 60), estimatedMinutes: 90, approvedAt: base,
                lifeArea: area, createdAt: base
            )
        }
        let slot = block(project.title, at: start)
        let orphan = block("지운 단계", at: start.addingTimeInterval(7_200))
        context.insert(slot)
        context.insert(orphan)
        context.insert(ProjectWorkBlock(
            projectIDSnapshot: project.id, workItemIDSnapshot: nil, projectTitleSnapshot: project.title,
            workItemTitleSnapshot: "", estimatedMinutesSnapshot: 90, workItem: nil, scheduledBlock: slot,
            createdAt: base
        ))
        context.insert(ProjectWorkBlock(
            projectIDSnapshot: project.id, workItemIDSnapshot: UUID(), projectTitleSnapshot: project.title,
            workItemTitleSnapshot: "지운 단계", estimatedMinutesSnapshot: 90, workItem: nil, scheduledBlock: orphan,
            createdAt: base
        ))
        try context.save()
        return (slot.id, orphan.id)
    }

    @Test("A project slot's block, with no task, reads like a task's block, after a disk reopen too")
    func projectSlotBlockReadsBack() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MaruneProjectSlot-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = directory.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: directory) }
        let base = ScheduleTestSupport.baseDate
        let origin: ScheduleOriginFixture
        let ids: (slot: UUID, orphan: UUID)
        do {
            let persistence = try PersistenceController.temporaryDisk(at: storeURL)
            origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
            ids = try insertProjectSlot(origin, in: persistence, start: base.addingTimeInterval(3_600))
        }

        let reopened = try PersistenceController.temporaryDisk(at: storeURL)
        let actor = ScheduleStoreActor(modelContainer: reopened.container)
        let slot = try await actor.fetchBlock(id: ids.slot)
        #expect(slot.kind == .projectStepWork)
        #expect(slot.projectWorkBlock?.projectIDSnapshot == origin.projectID)
        #expect(slot.projectWorkBlock?.projectStepIDSnapshot == nil)
        #expect(slot.projectWorkBlock?.stepTitleSnapshot == "")
        #expect(slot.projectWorkBlock?.allocatedMinutesSnapshot == 90)
        #expect(slot.lifeAreaID == origin.lifeAreaID)
        // The deleted task's block reads with its task's ID, as before.
        #expect(try await actor.fetchBlock(id: ids.orphan).projectWorkBlock?.projectStepIDSnapshot != nil)
        let day = ScheduleQuery(start: base, end: base.addingTimeInterval(86_400), lifeAreaID: origin.lifeAreaID)
        #expect(try await actor.fetchBlocks(query: day).map(\.id).contains(ids.slot))
        #expect(try await actor.fetchFutureBlocks(forProjectID: origin.projectID, after: base)
            .map(\.blockID).contains(ids.slot))
        #expect(!(try await actor.fetchFutureBlocks(forProjectStepID: origin.projectStepID, after: base)
            .map(\.blockID).contains(ids.slot)))
    }

    @Test("A project slot's block is a 프로젝트 할 일 on the calendar, found by its project's name, and alerted as work")
    func projectSlotOnScreens() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let base = ScheduleTestSupport.baseDate
        let ids = try insertProjectSlot(origin, in: persistence, start: base.addingTimeInterval(3_600))
        let actor = ScheduleTestSupport.makeActor(persistence)
        let slot = try await actor.fetchBlock(id: ids.slot)

        let item = ScheduleCalendarBlockPresentation(block: slot, execution: nil)
        #expect(item.category == .projectTask)
        #expect(item.origin == .project)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let index = ScheduleSearchIndex(items: [item], calendar: calendar)
        #expect(index.results(for: "중요 프로젝트", now: base)?.upcoming.map(\.id) == [ids.slot])

        let alerts = ScheduleAlertPlanner.alerts(
            for: try await actor.fetchScheduleAlertBlocks(now: base),
            choices: ScheduleAlertChoices(work: .minutes10),
            now: base,
            calendar: calendar
        )
        let alert = alerts.first { $0.identifier == ScheduleAlertPlanner.identifier(forBlockID: ids.slot) }
        #expect(alert?.fireDate == slot.plannedStart.addingTimeInterval(-600))
        #expect(alert?.title == "중요 프로젝트")
    }

    private func writeSnapshotFixture(to storeURL: URL) async throws -> UUID {
        let persistence = try PersistenceController.temporaryDisk(at: storeURL)
        let context = persistence.container.mainContext
        let service = LifeStructureService(context: context)
        let area = try service.createLifeArea(name: "디스크 영역")
        let actor = ScheduleStoreActor(modelContainer: persistence.container)
        let snapshot = try await actor.createMaruneFixedBlock(
            ScheduleTestSupport.blockDraft(
                title: "디스크 일정",
                notes: "메모",
                location: "서울",
                lifeAreaID: area.id
            )
        )
        return snapshot.id
    }

    private func writeDerivedFixture(to storeURL: URL) async throws -> (
        occurrence: UUID,
        work: UUID,
        routine: UUID,
        project: UUID,
        step: UUID
    ) {
        let persistence = try PersistenceController.temporaryDisk(at: storeURL)
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleStoreActor(modelContainer: persistence.container)
        let occurrence = try await actor.createRoutineOccurrenceBlock(
            ScheduleTestSupport.routineDraft(
                routineID: origin.routineID,
                variant: .reduced,
                minutes: 20
            )
        )
        let work = try await actor.createProjectWorkBlock(
            ScheduleTestSupport.projectDraft(
                stepID: origin.projectStepID,
                start: ScheduleTestSupport.baseDate.addingTimeInterval(4_000)
            )
        )
        return (
            occurrence.id,
            work.id,
            origin.routineID,
            origin.projectID,
            origin.projectStepID
        )
    }
}
