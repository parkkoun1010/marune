import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct ExecutionTimerTests {
    @Test("Execution facade is Sendable and shares the Schedule actor context")
    func facadeAndSharedActor() async throws {
        requireSendable(ExecutionLoggingService.self)
        requireSendable(ExecutionRecordSnapshot.self)
        requireSendable(ExecutionSessionSnapshot.self)
        requireSendable(ActiveTimerSnapshot.self)
        requireSendable(ManualExecutionDraft.self)
        requireSendable(PercentageExecutionDraft.self)
        requireSendable(AttendanceExecutionDraft.self)
        requireSendable(ExecutionReplacementDraft.self)

        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "공유 actor")
        )
        let record = try await pair.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: " phone ",
            at: ScheduleTestSupport.baseDate
        )
        let observed = try await pair.actor.fetchBlock(id: block.id)
        #expect(record.scheduledBlockID == block.id)
        #expect(observed.executionRecordCount == 1)
    }

    @Test("Timer start snapshots the plan and rejects current-record duplication")
    func timerStartAndCurrentUniqueness() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createRoutineOccurrenceBlock(
            ScheduleTestSupport.routineDraft(routineID: origin.routineID)
        )
        let record = try await pair.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: " iPhone ",
            at: ScheduleTestSupport.baseDate
        )
        #expect(record.executionState == .inProgress)
        #expect(record.source == .exactTimer)
        #expect(record.actualStart == ScheduleTestSupport.baseDate)
        #expect(record.actualEnd == nil)
        #expect(record.actualDurationSeconds == 0)
        #expect(record.titleSnapshot == block.title)
        #expect(record.originKind == .routineOccurrence)
        #expect(record.routineIDSnapshot == origin.routineID)
        #expect(record.lifeAreaIDSnapshot == origin.lifeAreaID)
        #expect(record.categoryIDSnapshot == origin.categoryID)
        #expect(record.durationVariant == .normal)
        #expect(record.sessions.count == 1)
        #expect(record.sessions[0].deviceID == "iPhone")

        await expectExecutionError(.currentExecutionRecordAlreadyExists(record.id)) {
            _ = try await pair.service.startTimer(
                blockID: block.id,
                expectedBlockUpdatedAt: block.updatedAt,
                deviceID: "other-device",
                at: ScheduleTestSupport.baseDate.addingTimeInterval(5)
            )
        }
    }

    @Test("A device cannot own two open timers and device IDs cannot be blank")
    func deviceOpenTimerUniqueness() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let first = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "첫 타이머")
        )
        let second = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "둘째 타이머",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(4_000)
            )
        )
        _ = try await pair.service.startTimer(
            blockID: first.id,
            expectedBlockUpdatedAt: first.updatedAt,
            deviceID: "phone",
            at: ScheduleTestSupport.baseDate
        )
        await expectExecutionError(.openTimerAlreadyExistsForDevice("phone")) {
            _ = try await pair.service.startTimer(
                blockID: second.id,
                expectedBlockUpdatedAt: second.updatedAt,
                deviceID: "phone",
                at: ScheduleTestSupport.baseDate.addingTimeInterval(1)
            )
        }
        await expectExecutionError(.deviceIDMustNotBeEmpty) {
            _ = try await pair.service.startTimer(
                blockID: second.id,
                expectedBlockUpdatedAt: second.updatedAt,
                deviceID: " \n ",
                at: ScheduleTestSupport.baseDate
            )
        }
    }

    @Test("Pause closes one session and updates accumulated whole seconds")
    func pauseTimer() async throws {
        let fixture = try await makeStartedTimer()
        let pausedAt = ScheduleTestSupport.baseDate.addingTimeInterval(10.4)
        let paused = try await fixture.service.pauseTimer(
            recordID: fixture.record.id,
            expectedRecordUpdatedAt: fixture.record.updatedAt,
            at: pausedAt
        )
        #expect(paused.executionState == .inProgress)
        #expect(paused.actualDurationSeconds == 10)
        #expect(paused.actualEnd == pausedAt)
        #expect(paused.finalizedAt == nil)
        #expect(paused.sessions[0].endedAt == pausedAt)
        #expect(paused.sessions[0].durationSeconds == 10)

        await expectExecutionError(.staleExecutionRecord(paused.id)) {
            _ = try await fixture.service.resumeTimer(
                recordID: paused.id,
                expectedRecordUpdatedAt: fixture.record.updatedAt,
                deviceID: "phone",
                at: pausedAt.addingTimeInterval(1)
            )
        }
    }

    @Test("Pause and resume accumulate multiple sessions before paused finalization")
    func pauseResumeAndFinalizePaused() async throws {
        let fixture = try await makeStartedTimer()
        let firstPauseAt = ScheduleTestSupport.baseDate.addingTimeInterval(10.4)
        let firstPause = try await fixture.service.pauseTimer(
            recordID: fixture.record.id,
            expectedRecordUpdatedAt: fixture.record.updatedAt,
            at: firstPauseAt
        )
        let resumedAt = ScheduleTestSupport.baseDate.addingTimeInterval(20)
        let resumed = try await fixture.service.resumeTimer(
            recordID: firstPause.id,
            expectedRecordUpdatedAt: firstPause.updatedAt,
            deviceID: "phone",
            at: resumedAt
        )
        #expect(resumed.actualStart == fixture.record.actualStart)
        #expect(resumed.sessions.count == 2)
        #expect(resumed.sessions.filter { $0.endedAt == nil }.count == 1)

        let secondPauseAt = ScheduleTestSupport.baseDate.addingTimeInterval(35.6)
        let secondPause = try await fixture.service.pauseTimer(
            recordID: resumed.id,
            expectedRecordUpdatedAt: resumed.updatedAt,
            at: secondPauseAt
        )
        #expect(secondPause.actualDurationSeconds == 26)

        let finalizedAt = ScheduleTestSupport.baseDate.addingTimeInterval(40)
        let finalized = try await fixture.service.finalizeTimer(
            recordID: secondPause.id,
            expectedRecordUpdatedAt: secondPause.updatedAt,
            finalState: .partial,
            at: finalizedAt
        )
        #expect(finalized.executionState == .partial)
        #expect(finalized.actualDurationSeconds == 26)
        #expect(finalized.actualStart == ScheduleTestSupport.baseDate)
        #expect(finalized.actualEnd == secondPauseAt)
        #expect(finalized.finalizedAt == finalizedAt)
        #expect(finalized.sessions.allSatisfy { $0.endedAt != nil })
    }

    @Test("Finalize closes an open session and rejects invalid or zero activity")
    func finalizeOpenAndInvalidStates() async throws {
        let fixture = try await makeStartedTimer()
        await expectExecutionError(.timerFinalizeStateNotAllowed(.notDone)) {
            _ = try await fixture.service.finalizeTimer(
                recordID: fixture.record.id,
                expectedRecordUpdatedAt: fixture.record.updatedAt,
                finalState: .notDone,
                at: ScheduleTestSupport.baseDate.addingTimeInterval(5)
            )
        }
        let finalizedAt = ScheduleTestSupport.baseDate.addingTimeInterval(12.2)
        let finalized = try await fixture.service.finalizeTimer(
            recordID: fixture.record.id,
            expectedRecordUpdatedAt: fixture.record.updatedAt,
            finalState: .completed,
            at: finalizedAt
        )
        #expect(finalized.executionState == .completed)
        #expect(finalized.actualDurationSeconds == 12)
        #expect(finalized.sessions[0].endedAt == finalizedAt)

        let secondPersistence = try ScheduleTestSupport.makePersistence()
        let secondPair = ExecutionTestSupport.makeService(secondPersistence)
        let secondBlock = try await secondPair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "0초")
        )
        let zero = try await secondPair.service.startTimer(
            blockID: secondBlock.id,
            expectedBlockUpdatedAt: secondBlock.updatedAt,
            deviceID: "zero",
            at: ScheduleTestSupport.baseDate
        )
        await expectExecutionError(.timerHasNoActivity(zero.id)) {
            _ = try await secondPair.service.finalizeTimer(
                recordID: zero.id,
                expectedRecordUpdatedAt: zero.updatedAt,
                finalState: .completed,
                at: ScheduleTestSupport.baseDate
            )
        }
        let unchanged = try await secondPair.service.fetchExecutionRecord(id: zero.id)
        #expect(unchanged == zero)
        #expect(unchanged.sessions[0].endedAt == nil)
    }

    @Test("An open timer is recovered after closing and reopening a disk store")
    func activeTimerDiskReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MaruneExecutionTimer-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = directory.appendingPathComponent("Marune.store")
        let recordID = try await writeOpenTimer(to: storeURL)
        let active = try #require(try await readOpenTimer(from: storeURL))
        #expect(active.recordID == recordID)
        #expect(active.accumulatedClosedSeconds == 0)
        #expect(active.effectiveElapsedSecondsAtReferenceDate == 42)
    }

    @Test("Corrupt multiple open sessions are detected per record and device")
    func openSessionCorruption() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let record = ExecutionRecord(
            executionState: .inProgress,
            source: .exactTimer,
            scheduledBlockIDSnapshot: UUID(),
            actualStart: ScheduleTestSupport.baseDate,
            actualDurationSeconds: 0,
            titleSnapshot: "손상 타이머",
            plannedStartSnapshot: ScheduleTestSupport.baseDate,
            plannedEndSnapshot: ScheduleTestSupport.baseDate.addingTimeInterval(3_600),
            createdAt: ScheduleTestSupport.baseDate
        )
        let first = ExecutionSession(
            startedAt: ScheduleTestSupport.baseDate,
            source: .exactTimer,
            deviceID: "duplicated",
            record: record,
            createdAt: ScheduleTestSupport.baseDate
        )
        let second = ExecutionSession(
            startedAt: ScheduleTestSupport.baseDate.addingTimeInterval(1),
            source: .exactTimer,
            deviceID: "duplicated",
            record: record,
            createdAt: ScheduleTestSupport.baseDate.addingTimeInterval(1)
        )
        context.insert(record)
        context.insert(first)
        context.insert(second)
        try context.save()

        let pair = ExecutionTestSupport.makeService(persistence)
        await expectExecutionError(.multipleOpenTimerSessions(record.id)) {
            _ = try await pair.service.fetchExecutionRecord(id: record.id)
        }
        await expectExecutionError(.multipleOpenTimersForDevice("duplicated")) {
            _ = try await pair.service.fetchActiveTimer(
                deviceID: "duplicated",
                referenceDate: ScheduleTestSupport.baseDate.addingTimeInterval(10)
            )
        }
    }

    private func makeStartedTimer() async throws -> (
        service: ExecutionLoggingService,
        record: ExecutionRecordSnapshot
    ) {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "타이머")
        )
        let record = try await pair.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "phone",
            at: ScheduleTestSupport.baseDate
        )
        return (pair.service, record)
    }

    private func writeOpenTimer(to storeURL: URL) async throws -> UUID {
        let persistence = try PersistenceController.temporaryDisk(at: storeURL)
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "재개방 타이머")
        )
        let record = try await pair.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "reopen-device",
            at: ScheduleTestSupport.baseDate
        )
        return record.id
    }

    private func readOpenTimer(from storeURL: URL) async throws -> ActiveTimerSnapshot? {
        let reopened = try PersistenceController.temporaryDisk(at: storeURL)
        let pair = ExecutionTestSupport.makeService(reopened)
        return try await pair.service.fetchActiveTimer(
            deviceID: "reopen-device",
            referenceDate: ScheduleTestSupport.baseDate.addingTimeInterval(42.4)
        )
    }
}
