import Foundation
import SwiftData
import Testing
@testable import Marune

/// What `+` › 일정 › 새 일정 saves is an 일정, never a 할 일 (2026-11-23). It is recognized by
/// `WorkItem.isScheduleEntry`, the rule Reflect's 할 일 card and the project detail already use, so
/// these tests make it through the same writes: the item and its block in one save. Every write has
/// its own instant, so a 할 일 given a time later through 기존 항목 stays a 할 일 here.
@MainActor
@Suite("+ 일정 is no 할 일")
struct ScheduleEntryIsNotATaskTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        calendar.locale = Locale(identifier: "ko_KR")
        return calendar
    }()

    private func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: 2026, month: month, day: day, hour: hour, minute: minute
        ))!
    }

    private struct World {
        let persistence: PersistenceController
        let areaID: UUID
        let projectID: UUID

        @MainActor var owner: PlanningPersistenceOwner { persistence.planningOwner }
    }

    /// A store with one 카테고리 and one open project in it.
    private func makeWorld() async throws -> World {
        let persistence = try PersistenceController.preview()
        let area = try LifeStructureService(context: persistence.container.mainContext)
            .createLifeArea(name: "생활", at: date(11, 20, 9))
        let project = try await persistence.planningOwner.createProject(
            values: ProjectWriteValues(
                title: "앨범", notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
                status: .active, paceState: .maintenance, lifeAreaID: area.id, activityCategoryID: nil
            ),
            at: date(11, 20, 9)
        )
        return World(persistence: persistence, areaID: area.id, projectID: project.id)
    }

    private func emptySnapshot() -> PlanningSnapshot {
        PlanningSnapshot(
            capturedAt: date(11, 21, 9), horizon: DateInterval(start: date(11, 16), end: date(11, 30)),
            revision: PlanningRevision(rawValue: "schedule-entry-is-not-a-task"),
            projects: [], projectSteps: [], routines: [], scheduledBlocks: [],
            executions: [], externalEvents: [], intentInputs: []
        )
    }

    private func schedule(_ start: Date) -> DirectScheduleWriteValues {
        DirectScheduleWriteValues(
            plannedStart: start, plannedEnd: start.addingTimeInterval(3_600),
            timeZoneIdentifier: calendar.timeZone.identifier
        )
    }

    private func values(_ title: String, _ placement: WorkItemPlacement) -> WorkItemWriteValues {
        WorkItemWriteValues(
            title: title, notes: nil, status: .notStarted, estimatedMinutes: 60, isCritical: false,
            deadline: .none, placement: placement
        )
    }

    private struct Entry {
        let itemID: UUID
        let blockID: UUID
    }

    /// What `+` › 일정 › 새 일정 saves: the item and its block in one write.
    @discardableResult
    private func entry(
        _ title: String, _ placement: WorkItemPlacement, in world: World, at made: Date, start: Date
    ) async throws -> Entry {
        let receipt = try await world.owner.createDirectScheduledWorkItem(
            workItem: values(title, placement), schedule: schedule(start),
            conflictSnapshot: emptySnapshot(), calendar: calendar, at: made
        )
        return Entry(itemID: try #require(receipt.workItemID), blockID: receipt.scheduledBlockID)
    }

    /// A 할 일 typed in.
    @discardableResult
    private func task(
        _ title: String, _ placement: WorkItemPlacement, in world: World, at made: Date
    ) async throws -> PlanningWriteReceipt {
        try await world.owner.createWorkItem(values: values(title, placement), at: made)
    }

    /// A 할 일 typed in and given a time later through `+` › 일정 › 기존 항목.
    @discardableResult
    private func taskScheduledLater(
        _ title: String, _ placement: WorkItemPlacement, in world: World, at made: Date, start: Date
    ) async throws -> UUID {
        let receipt = try await task(title, placement, in: world, at: made)
        _ = try await world.owner.scheduleDirectWorkItem(
            id: receipt.id, schedule: schedule(start), conflictSnapshot: emptySnapshot(),
            calendar: calendar, at: made.addingTimeInterval(20 * 60)
        )
        return receipt.id
    }

    private func items(_ world: World) throws -> [WorkItem] {
        try ModelContext(world.persistence.container).fetch(FetchDescriptor<WorkItem>())
    }

    private func item(_ id: UUID, in world: World) throws -> WorkItem {
        try #require(try items(world).first { $0.id == id })
    }

    // MARK: 관리 › 할 일

    @Test("관리 › 할 일 lists no 일정, among the open tasks or the finished ones")
    func managementTaskListsLeaveOutEntries() async throws {
        let world = try await makeWorld()
        let alone = WorkItemPlacement.standalone(lifeAreaID: world.areaID)
        let visit = try await entry("병원 예약", alone, in: world, at: date(11, 21, 9), start: date(11, 25, 14))
        let report = try await task("보고서 쓰기", alone, in: world, at: date(11, 21, 9, 5))
        try await taskScheduledLater("발표 연습", alone, in: world, at: date(11, 21, 9, 10), start: date(11, 26, 10))
        let reader = StandaloneWorkItemManagementReader(container: world.persistence.container)

        #expect(try reader.rows().map(\.title) == ["보고서 쓰기", "발표 연습"])

        // Finished, the 일정 is not listed among the finished tasks either.
        let stored = try item(visit.itemID, in: world)
        _ = try await world.owner.setWorkItemStatus(
            id: stored.id, expectedUpdatedAt: stored.updatedAt, status: .completed, at: date(11, 21, 10)
        )
        _ = try await world.owner.setWorkItemStatus(
            id: report.id, expectedUpdatedAt: report.updatedAt, status: .completed, at: date(11, 21, 10, 5)
        )
        #expect(try reader.rows().map(\.title) == ["발표 연습"])
        #expect(try reader.doneRows().map(\.title) == ["보고서 쓰기"])
    }

    @Test("An 일정's detail still opens, and offers no 시간 잡기")
    func anEntrysDetailOffersNoFindingTime() async throws {
        let world = try await makeWorld()
        let alone = WorkItemPlacement.standalone(lifeAreaID: world.areaID)
        let visit = try await entry("병원 예약", alone, in: world, at: date(11, 21, 9), start: date(11, 25, 14))
        let report = try await task("보고서 쓰기", alone, in: world, at: date(11, 21, 9, 5))
        let reader = StandaloneWorkItemManagementReader(container: world.persistence.container)

        let visitDetail = try #require(try reader.detail(for: visit.itemID, now: date(11, 21, 12)))
        #expect(!visitDetail.offersFindingTime)
        let reportDetail = try #require(try reader.detail(for: report.id, now: date(11, 21, 12)))
        #expect(reportDetail.offersFindingTime)
    }

    // MARK: 관리 › 카테고리 and 관리 › 프로젝트

    @Test("관리 › 카테고리 lists no 일정 and counts none among a project's 할 일")
    func categoryListLeavesOutEntries() async throws {
        let world = try await makeWorld()
        let alone = WorkItemPlacement.standalone(lifeAreaID: world.areaID)
        let inProject = WorkItemPlacement.project(projectID: world.projectID)
        try await entry("병원 예약", alone, in: world, at: date(11, 21, 9), start: date(11, 25, 14))
        try await task("보고서 쓰기", alone, in: world, at: date(11, 21, 9, 5))
        try await entry("녹음실 예약", inProject, in: world, at: date(11, 21, 9, 10), start: date(11, 26, 14))
        try await task("곡 순서 정하기", inProject, in: world, at: date(11, 21, 9, 15))

        let sources = try LifeStructureService(context: world.persistence.container.mainContext)
            .fetchCategoryItemSources()

        #expect(sources.tasks.map(\.title) == ["보고서 쓰기"])
        #expect(sources.projects.first { $0.id == world.projectID }?.stepCount == 1)
    }

    @Test("관리 › 프로젝트 counts no 일정 among a project's 할 일")
    func projectListCountsNoEntry() async throws {
        let world = try await makeWorld()
        let inProject = WorkItemPlacement.project(projectID: world.projectID)
        try await entry("녹음실 예약", inProject, in: world, at: date(11, 21, 9), start: date(11, 26, 14))
        try await task("곡 순서 정하기", inProject, in: world, at: date(11, 21, 9, 5))

        let project = try #require(
            try ModelContext(world.persistence.container).fetch(FetchDescriptor<Project>())
                .first { $0.id == world.projectID }
        )
        #expect(ProjectRowTasks.tasks(of: project).map(\.title) == ["곡 순서 정하기"])
    }

    // MARK: + › 일정 › 기존 항목

    @Test("+ › 일정 › 기존 항목 offers no 일정, and still offers a 할 일 that already has a time")
    func existingItemsLeaveOutEntries() async throws {
        let world = try await makeWorld()
        let alone = WorkItemPlacement.standalone(lifeAreaID: world.areaID)
        let inProject = WorkItemPlacement.project(projectID: world.projectID)
        try await entry("병원 예약", alone, in: world, at: date(11, 21, 9), start: date(11, 25, 14))
        try await task("보고서 쓰기", alone, in: world, at: date(11, 21, 9, 5))
        try await entry("녹음실 예약", inProject, in: world, at: date(11, 21, 9, 10), start: date(11, 26, 14))
        try await task("곡 순서 정하기", inProject, in: world, at: date(11, 21, 9, 15))
        try await taskScheduledLater("발표 연습", alone, in: world, at: date(11, 21, 9, 20), start: date(11, 27, 10))

        let offered = DirectAddExistingItems.offered(try items(world)).map(\.title)

        #expect(Set(offered) == ["보고서 쓰기", "곡 순서 정하기", "발표 연습"])
    }

    // MARK: Now

    @Test("Now offers no 다시 잡기 under an 일정's block, as under a routine's")
    func nowOffersNoRepairForAnEntry() async throws {
        let world = try await makeWorld()
        let alone = WorkItemPlacement.standalone(lifeAreaID: world.areaID)
        let visit = try await entry("병원 예약", alone, in: world, at: date(11, 21, 9), start: date(11, 21, 14))
        let rehearsal = try await taskScheduledLater(
            "발표 연습", alone, in: world, at: date(11, 21, 9, 10), start: date(11, 21, 16)
        )

        #expect(MaruneNowRepairOffer.planningTarget(for: try item(visit.itemID, in: world)) == nil)
        #expect(MaruneNowRepairOffer.planningTarget(for: try item(rehearsal, in: world)) != nil)
    }

    // MARK: Reflect

    @Test("Reflect's project card counts no 일정 among the project's 할 일")
    func reflectsProjectCardCountsNoEntry() async throws {
        let world = try await makeWorld()
        let inProject = WorkItemPlacement.project(projectID: world.projectID)
        try await entry("녹음실 예약", inProject, in: world, at: date(11, 20, 10), start: date(11, 21, 14))
        try await task("곡 순서 정하기", inProject, in: world, at: date(11, 20, 10, 5))
        let lyrics = try await task("가사 쓰기", inProject, in: world, at: date(11, 20, 10, 10))
        _ = try await world.owner.setWorkItemStatus(
            id: lyrics.id, expectedUpdatedAt: lyrics.updatedAt, status: .completed, at: date(11, 21, 15)
        )

        let review = try await Phase7FReviewService(reader: world.owner, calendar: calendar)
            .makeReview(selection: .lastCompletedWeek, asOf: date(11, 23, 12))
        let card = try #require(review.workCards.projects.first { $0.id == world.projectID })

        #expect(card.stepsCounted == 2)
        #expect(card.stepsDone == 1)
        #expect(card.stepsOnHold == 0)
    }
}
