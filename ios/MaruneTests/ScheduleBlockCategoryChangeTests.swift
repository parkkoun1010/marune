import Foundation
import SwiftData
import Testing
@testable import Marune

/// 2026-11-27: a block's detail moves the routine the block is an occurrence of by the routine editor's
/// save, which writes the whole routine, so all but its 카테고리 must come back as stored.
@Suite("Block category change")
@MainActor
struct ScheduleBlockCategoryChangeTests {
    @Test("A routine moved from an occurrence keeps the rest of itself and takes every occurrence along")
    func routineMovesWithTheRestKept() async throws {
        let now = Date(timeIntervalSince1970: 1_788_500_000)
        let schema = Schema(versionedSchema: MaruneSchemaV11.self)
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(
                "ScheduleBlockCategoryChange",
                schema: schema,
                isStoredInMemoryOnly: true,
                cloudKitDatabase: .none
            )]
        )
        let context = container.mainContext
        let creative = LifeArea(name: "창작", sortOrder: 0, createdAt: now)
        let health = LifeArea(name: "건강", sortOrder: 1, createdAt: now)
        let composing = ActivityCategory(name: "작곡", lifeArea: creative, createdAt: now)
        let routine = Routine(
            title: "뜨개질",
            notes: "스케일부터",
            paceState: .frontline,
            normalMinutes: 45,
            reducedMinutes: 30,
            minimumMinutes: 15,
            targetOccurrencesPerWeek: 4,
            sortOrder: 2,
            lifeArea: creative,
            activityCategory: composing,
            createdAt: now
        )
        context.insert(creative)
        context.insert(health)
        context.insert(composing)
        context.insert(routine)
        // One occurrence that is over and one still ahead.
        let blocks = [-26.0, 2.0].map { hours in
            let start = now.addingTimeInterval(hours * 3_600)
            let block = ScheduledBlock(
                title: routine.title,
                kind: .routineOccurrence,
                availability: .busy,
                approvalSource: .planningProposal,
                plannedStart: start,
                plannedEnd: start.addingTimeInterval(45 * 60),
                estimatedMinutes: 45,
                timeZoneIdentifier: "Asia/Seoul",
                approvedAt: now,
                lifeArea: creative,
                activityCategory: composing,
                createdAt: now,
                updatedAt: now
            )
            context.insert(block)
            context.insert(RoutineOccurrence(
                routineIDSnapshot: routine.id,
                titleSnapshot: routine.title,
                plannedMinutesSnapshot: 45,
                routine: routine,
                scheduledBlock: block,
                createdAt: now
            ))
            return block
        }
        try context.save()
        let owner = ScheduleStoreActor(modelContainer: container)
        let handler = ScheduleBlockCategoryChangeHandler(scheduleStore: owner, calendar: Calendar(identifier: .gregorian))
        let ahead = try await owner.fetchBlock(id: blocks[1].id)

        #expect(try await handler.choices(ahead)?.map(\.name) == ["창작", "건강"])
        let moved = try await handler.change(ahead, health.id, now.addingTimeInterval(60))

        #expect(moved.lifeAreaID == health.id)
        #expect(moved.activityCategoryID == nil, "The 세부 카테고리 was the old 카테고리's")
        #expect(moved.updatedAt > ahead.updatedAt, "A later change in the detail is made against this version")
        #expect(try await owner.fetchBlock(id: blocks[0].id).lifeAreaID == health.id, "The one that is over moves too")
        let stored = try #require(try ModelContext(container).fetch(FetchDescriptor<Routine>()).first)
        #expect(stored.lifeArea?.id == health.id)
        #expect(stored.activityCategory == nil)
        #expect(stored.title == "뜨개질")
        #expect(stored.notes == "스케일부터")
        #expect(stored.paceState == .frontline)
        #expect([stored.normalMinutes, stored.reducedMinutes, stored.minimumMinutes] == [45, 30, 15])
        #expect(stored.targetOccurrencesPerWeek == 4)
        #expect(stored.sortOrder == 2)
        #expect(stored.projectID == nil)
    }
}
