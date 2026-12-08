import Foundation
import Testing
@testable import Marune

@MainActor
struct SchedulePresentationReadBoundaryTests {
    @Test("Day and week reads partition one immutable schedule window")
    func partitionsScheduleWindow() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let timed = try await actor.createMaruneFixedBlock(
            ScheduleTestSupport.blockDraft(
                title: "timed-fixture",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(3_600)
            )
        )
        let free = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "free-fixture",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(7_200),
                availability: .free
            )
        )
        let allDay = try await actor.createLifeBlock(
            kind: .recovery,
            draft: ScheduleTestSupport.blockDraft(
                title: "all-day-fixture",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(10_800),
                timeSemantics: .allDay,
                allDayStartDateKey: "2028-02-29",
                allDayEndDateKey: "2028-03-01"
            )
        )
        let execution = try await actor.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: free.id,
                durationSeconds: 900,
                state: .completed
            ),
            expectedBlockUpdatedAt: free.updatedAt,
            at: ScheduleTestSupport.baseDate.addingTimeInterval(20_000)
        )
        let query = fullQuery()

        let day = try await actor.fetchDaySchedule(query: query)
        let week = try await actor.fetchWeekSchedule(query: query)

        #expect(day == week)
        #expect(day.rangeStart == query.start)
        #expect(day.rangeEnd == query.end)
        #expect(day.blockCount == 3)
        #expect(day.timedBlocks.map(\.id) == [timed.id, free.id])
        #expect(day.allDayBlocks.map(\.id) == [allDay.id])
        #expect(day.planningBlocks.map(\.id) == [timed.id])
        #expect(day.executionOverlays.map(\.blockID) == [free.id])
        #expect(day.executionOverlays.first?.record.id == execution.id)
    }

    @Test("Focused read methods share stable actor-owned ordering")
    func focusedReadsUseStableOrdering() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let allDay = try await actor.createLifeBlock(
            kind: .intentionalBuffer,
            draft: ScheduleTestSupport.blockDraft(
                title: "date-fixture",
                timeSemantics: .allDay,
                allDayStartDateKey: "2028-02-29",
                allDayEndDateKey: "2028-03-01",
                blocksPlanningOverride: true
            )
        )
        let timed = try await actor.createMaruneFixedBlock(
            ScheduleTestSupport.blockDraft(
                title: "planning-fixture",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(3_600)
            )
        )
        let query = fullQuery()

        let first = try await actor.fetchDaySchedule(query: query)
        let replay = try await actor.fetchDaySchedule(query: query)

        #expect(first == replay)
        #expect(try await actor.fetchAllDayBlocks(query: query) == [allDay])
        #expect(try await actor.fetchPlanningBlocks(query: query).map(\.id)
            == [allDay.id, timed.id])
        #expect(try await actor.fetchExecutionOverlay(query: query).isEmpty)
    }

    @Test("A window reads the current record of each of its blocks, and two for one block are an error")
    func readsTheCurrentRecordOfEachBlock() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let start = ScheduleTestSupport.baseDate
        func makeBlock(_ title: String, hour: Double) async throws -> ScheduleBlockSnapshot {
            try await actor.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(title: title, start: start.addingTimeInterval(hour * 3_600))
            )
        }
        let corrected = try await makeBlock("corrected", hour: 1)
        let plain = try await makeBlock("plain", hour: 2)
        let recorded = try await makeBlock("recorded", hour: 3)
        // Outside the window, so its record is not read with the others.
        let later = try await makeBlock("later", hour: 100)
        func log(_ block: ScheduleBlockSnapshot, seconds: Int) async throws -> ExecutionRecordSnapshot {
            try await actor.logManualExecution(
                draft: ManualExecutionDraft(blockID: block.id, durationSeconds: seconds, state: .completed),
                expectedBlockUpdatedAt: block.updatedAt,
                at: start.addingTimeInterval(500_000)
            )
        }
        let mistaken = try await log(corrected, seconds: 900)
        let current = try await actor.replaceFinalizedExecution(
            recordID: mistaken.id,
            expectedRecordUpdatedAt: mistaken.updatedAt,
            replacement: .manual(
                ManualExecutionDraft(blockID: corrected.id, durationSeconds: 1_800, state: .completed)
            ),
            at: start.addingTimeInterval(600_000)
        )
        let other = try await log(recorded, seconds: 600)
        _ = try await log(later, seconds: 60)

        let overlays = try await actor.fetchExecutionOverlay(query: fullQuery())

        #expect(overlays.map(\.blockID) == [corrected.id, recorded.id])
        #expect(overlays.map(\.record) == [current, other])
        for overlay in overlays {
            #expect(try await actor.fetchCurrentExecution(forBlockID: overlay.blockID) == overlay.record)
        }

        for offset in [0.0, 1.0] {
            persistence.container.mainContext.insert(ExecutionRecord(
                executionState: .completed, source: .manualDuration, scheduledBlockIDSnapshot: plain.id,
                actualDurationSeconds: 1, titleSnapshot: "duplicate", plannedStartSnapshot: plain.plannedStart,
                plannedEndSnapshot: plain.plannedEnd, finalizedAt: start.addingTimeInterval(offset),
                createdAt: start.addingTimeInterval(offset)
            ))
        }
        try persistence.container.mainContext.save()
        await expectExecutionError(.multipleCurrentExecutionRecords(plain.id)) {
            _ = try await actor.fetchDaySchedule(query: fullQuery())
        }
    }

    @Test("Every Phase 4 read projection is Sendable value data")
    func readBoundaryIsSendable() {
        assertSendable(ScheduleBlockSnapshot.self)
        assertSendable(ExecutionRecordSnapshot.self)
        assertSendable(ScheduleExecutionOverlaySnapshot.self)
        assertSendable(ScheduleWindowSnapshot.self)
    }

    @Test("Invalid read ranges retain the schedule service typed gate")
    func invalidRangeFailsClosed() async {
        let persistence: PersistenceController
        do {
            persistence = try ScheduleTestSupport.makePersistence()
        } catch {
            Issue.record(error)
            return
        }
        let actor = ScheduleTestSupport.makeActor(persistence)
        let query = ScheduleQuery(
            start: ScheduleTestSupport.baseDate,
            end: ScheduleTestSupport.baseDate
        )

        await expectScheduleError(.invalidQueryRange) {
            _ = try await actor.fetchDaySchedule(query: query)
        }
        await expectScheduleError(.invalidQueryRange) {
            _ = try await actor.fetchWeekSchedule(query: query)
        }
    }

    private func fullQuery() -> ScheduleQuery {
        ScheduleQuery(
            start: ScheduleTestSupport.baseDate.addingTimeInterval(-3_600),
            end: ScheduleTestSupport.baseDate.addingTimeInterval(86_400),
            planStates: [.planned, .cancelled]
        )
    }

    private func assertSendable<T: Sendable>(_ type: T.Type) {}
}
