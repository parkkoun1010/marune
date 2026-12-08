import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct ExecutionIntegrityHardeningTests {
    private let start = ScheduleTestSupport.baseDate

    @Test("All-day absence can become attendance while its Block remains linked")
    func allDayAttendanceReplacementWithBlock() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let blockID = try ExecutionTestSupport.insertAppleBlock(
            in: persistence,
            allDay: true
        )
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.fetchBlock(id: blockID)
        let absent = try await pair.service.logImportedAttendance(
            draft: AttendanceExecutionDraft(blockID: block.id, attended: false),
            expectedBlockUpdatedAt: block.updatedAt,
            at: start.addingTimeInterval(10)
        )
        let attended = try await pair.service.replaceFinalizedExecution(
            recordID: absent.id,
            expectedRecordUpdatedAt: absent.updatedAt,
            replacement: .importedAttendance(
                AttendanceExecutionDraft(blockID: block.id, attended: true)
            ),
            at: start.addingTimeInterval(20)
        )

        #expect(attended.executionState == .completed)
        #expect(attended.actualDurationSeconds == nil)
        #expect(attended.source == .importedFixedEventAttendance)
    }

    @Test("Timed absence can become attendance while its Block remains linked")
    func timedAttendanceReplacementWithBlock() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let blockID = try ExecutionTestSupport.insertAppleBlock(in: persistence)
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.fetchBlock(id: blockID)
        let absent = try await pair.service.logImportedAttendance(
            draft: AttendanceExecutionDraft(blockID: block.id, attended: false),
            expectedBlockUpdatedAt: block.updatedAt,
            at: start.addingTimeInterval(10)
        )
        let attended = try await pair.service.replaceFinalizedExecution(
            recordID: absent.id,
            expectedRecordUpdatedAt: absent.updatedAt,
            replacement: .importedAttendance(
                AttendanceExecutionDraft(blockID: block.id, attended: true)
            ),
            at: start.addingTimeInterval(20)
        )

        #expect(attended.actualDurationSeconds == 3_600)
    }

    @Test("Nullified all-day attendance rejects attendance correction but permits manual correction")
    func nullifiedAllDayAttendanceReplacementBoundary() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let blockID = try ExecutionTestSupport.insertAppleBlock(
            in: persistence,
            allDay: true
        )
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.fetchBlock(id: blockID)
        let absent = try await pair.service.logImportedAttendance(
            draft: AttendanceExecutionDraft(blockID: block.id, attended: false),
            expectedBlockUpdatedAt: block.updatedAt,
            at: start.addingTimeInterval(10)
        )
        try deleteBlock(id: block.id, in: persistence)
        let postDelete = ExecutionTestSupport.makeService(persistence)

        await expectExecutionError(.replacementRequiresScheduledBlockContext) {
            _ = try await postDelete.service.replaceFinalizedExecution(
                recordID: absent.id,
                expectedRecordUpdatedAt: absent.updatedAt,
                replacement: .importedAttendance(
                    AttendanceExecutionDraft(blockID: block.id, attended: true)
                ),
                at: start.addingTimeInterval(20)
            )
        }
        let unchanged = try await postDelete.service.fetchExecutionRecord(id: absent.id)
        #expect(unchanged.voidedAt == nil)
        #expect(unchanged.actualDurationSeconds == 0)

        let manual = try await postDelete.service.replaceFinalizedExecution(
            recordID: absent.id,
            expectedRecordUpdatedAt: absent.updatedAt,
            replacement: .manual(
                ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: 60,
                    state: .completed
                )
            ),
            at: start.addingTimeInterval(30)
        )
        #expect(manual.source == .manualDuration)
        #expect(manual.scheduledBlockID == nil)
        #expect(manual.scheduledBlockIDSnapshot == block.id)
    }

    @Test("Nullified timed attendance rejects attendance correction")
    func nullifiedTimedAttendanceReplacementBoundary() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let blockID = try ExecutionTestSupport.insertAppleBlock(in: persistence)
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.fetchBlock(id: blockID)
        let attended = try await pair.service.logImportedAttendance(
            draft: AttendanceExecutionDraft(blockID: block.id, attended: true),
            expectedBlockUpdatedAt: block.updatedAt,
            at: start.addingTimeInterval(10)
        )
        try deleteBlock(id: block.id, in: persistence)
        let postDelete = ExecutionTestSupport.makeService(persistence)

        await expectExecutionError(.replacementRequiresScheduledBlockContext) {
            _ = try await postDelete.service.replaceFinalizedExecution(
                recordID: attended.id,
                expectedRecordUpdatedAt: attended.updatedAt,
                replacement: .importedAttendance(
                    AttendanceExecutionDraft(blockID: block.id, attended: false)
                ),
                at: start.addingTimeInterval(20)
            )
        }
        #expect(try await postDelete.service.fetchExecutionRecord(id: attended.id).voidedAt == nil)
    }

    @Test("Missing scheduled Block ID snapshot is detected")
    func missingBlockIDSnapshot() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let record = makeManualRecord(blockID: nil)
        try insert(record, in: persistence)

        await expectExecutionError(.missingScheduledBlockIDSnapshot(record.id)) {
            _ = try await service(for: persistence).fetchExecutionRecord(id: record.id)
        }
    }

    @Test("Missing planned start snapshot is detected")
    func missingPlannedStartSnapshot() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let record = makeManualRecord(plannedStart: nil)
        try insert(record, in: persistence)

        await expectExecutionError(.missingPlannedStartSnapshot(record.id)) {
            _ = try await service(for: persistence).fetchExecutionRecord(id: record.id)
        }
    }

    @Test("Missing planned end snapshot is detected")
    func missingPlannedEndSnapshot() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let record = makeManualRecord(plannedEnd: nil)
        try insert(record, in: persistence)

        await expectExecutionError(.missingPlannedEndSnapshot(record.id)) {
            _ = try await service(for: persistence).fetchExecutionRecord(id: record.id)
        }
    }

    @Test("Non-increasing planned snapshot range is detected")
    func invalidPlannedSnapshotRange() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let record = makeManualRecord(plannedEnd: start)
        try insert(record, in: persistence)

        await expectExecutionError(.invalidPlannedSnapshotRange(record.id)) {
            _ = try await service(for: persistence).fetchExecutionRecord(id: record.id)
        }
    }

    @Test("A valid scalar planning snapshot remains readable after relationship nullification")
    func validSnapshotsSurviveNullification() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "snapshot 유지")
        )
        let record = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 60,
                state: .completed
            ),
            expectedBlockUpdatedAt: block.updatedAt
        )
        try deleteBlock(id: block.id, in: persistence)

        let fetched = try await service(for: persistence).fetchExecutionRecord(id: record.id)
        #expect(fetched.scheduledBlockID == nil)
        #expect(fetched.scheduledBlockIDSnapshot == block.id)
        #expect(fetched.plannedStartSnapshot == block.plannedStart)
        #expect(fetched.plannedEndSnapshot == block.plannedEnd)
    }

    @Test("Timed completed attendance rejects a mismatched stored duration")
    func timedAttendanceDurationCorruption() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let blockID = try ExecutionTestSupport.insertAppleBlock(in: persistence)
        let block = try ExecutionTestSupport.fetchBlock(
            id: blockID,
            in: persistence.container.mainContext
        )
        let record = makeAttendanceRecord(
            block: block,
            state: .completed,
            duration: 3_599
        )
        try insert(record, in: persistence)

        await expectExecutionError(.executionDurationIsCorrupted(record.id)) {
            _ = try await service(for: persistence).fetchExecutionRecord(id: record.id)
        }
    }

    @Test("All-day completed attendance rejects any stored numeric duration")
    func allDayAttendanceDurationCorruption() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let blockID = try ExecutionTestSupport.insertAppleBlock(
            in: persistence,
            allDay: true
        )
        let block = try ExecutionTestSupport.fetchBlock(
            id: blockID,
            in: persistence.container.mainContext
        )
        let record = makeAttendanceRecord(
            block: block,
            state: .completed,
            duration: 1
        )
        try insert(record, in: persistence)

        await expectExecutionError(.executionDurationIsCorrupted(record.id)) {
            _ = try await service(for: persistence).fetchExecutionRecord(id: record.id)
        }
    }

    @Test("Not-done attendance requires a stored zero duration")
    func notDoneAttendanceDurationCorruption() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let nilDuration = makeHistoricalAttendanceRecord(
            state: .notDone,
            duration: nil
        )
        let positiveDuration = makeHistoricalAttendanceRecord(
            state: .notDone,
            duration: 1,
            offset: 10
        )
        try insert(nilDuration, in: persistence)
        try insert(positiveDuration, in: persistence)
        let executionService = service(for: persistence)

        await expectExecutionError(.executionDurationIsCorrupted(nilDuration.id)) {
            _ = try await executionService.fetchExecutionRecord(id: nilDuration.id)
        }
        await expectExecutionError(.executionDurationIsCorrupted(positiveDuration.id)) {
            _ = try await executionService.fetchExecutionRecord(id: positiveDuration.id)
        }
    }

    @Test("Historical completed attendance remains readable without its Block relationship")
    func historicalAttendanceWithoutBlockRemainsReadable() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let nilDuration = makeHistoricalAttendanceRecord(
            state: .completed,
            duration: nil
        )
        let positiveDuration = makeHistoricalAttendanceRecord(
            state: .completed,
            duration: 123,
            offset: 10
        )
        try insert(nilDuration, in: persistence)
        try insert(positiveDuration, in: persistence)
        let executionService = service(for: persistence)

        #expect(try await executionService.fetchExecutionRecord(id: nilDuration.id).actualDurationSeconds == nil)
        #expect(try await executionService.fetchExecutionRecord(id: positiveDuration.id).actualDurationSeconds == 123)
    }

    @Test("Imported attendance rejects a stored planned percentage")
    func attendancePlannedPercentageCorruption() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let record = makeHistoricalAttendanceRecord(
            state: .completed,
            duration: 60
        )
        record.plannedPercentage = 0.5
        try insert(record, in: persistence)

        await expectExecutionError(.executionSourceStateIsCorrupted(record.id)) {
            _ = try await service(for: persistence).fetchExecutionRecord(id: record.id)
        }
    }

    @Test("Exact timer detects an actualStart that differs from its first session")
    func exactTimerActualStartCorruption() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let record = makeExactRecord(
            state: .completed,
            actualStart: start.addingTimeInterval(1),
            actualEnd: start.addingTimeInterval(10),
            duration: 10,
            finalizedAt: start.addingTimeInterval(10)
        )
        let session = closedSession(
            record: record,
            startOffset: 0,
            endOffset: 10,
            deviceID: "start"
        )
        try insert(record, sessions: [session], in: persistence)

        await expectExecutionError(.executionActualStartIsCorrupted(record.id)) {
            _ = try await service(for: persistence).fetchExecutionRecord(id: record.id)
        }
    }

    @Test("Finalized exact timer detects an actualEnd mismatch")
    func finalizedExactTimerActualEndCorruption() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let record = makeExactRecord(
            state: .completed,
            actualStart: start,
            actualEnd: start.addingTimeInterval(9),
            duration: 10,
            finalizedAt: start.addingTimeInterval(10)
        )
        let session = closedSession(
            record: record,
            startOffset: 0,
            endOffset: 10,
            deviceID: "final"
        )
        try insert(record, sessions: [session], in: persistence)

        await expectExecutionError(.executionActualEndIsCorrupted(record.id)) {
            _ = try await service(for: persistence).fetchExecutionRecord(id: record.id)
        }
    }

    @Test("Paused exact timer detects an actualEnd mismatch")
    func pausedExactTimerActualEndCorruption() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let record = makeExactRecord(
            state: .inProgress,
            actualStart: start,
            actualEnd: start.addingTimeInterval(9),
            duration: 10,
            finalizedAt: nil
        )
        let session = closedSession(
            record: record,
            startOffset: 0,
            endOffset: 10,
            deviceID: "paused"
        )
        try insert(record, sessions: [session], in: persistence)

        await expectExecutionError(.executionActualEndIsCorrupted(record.id)) {
            _ = try await service(for: persistence).fetchExecutionRecord(id: record.id)
        }
    }

    @Test("A first open timer session requires nil actualEnd")
    func firstOpenSessionActualEndCorruption() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let record = makeExactRecord(
            state: .inProgress,
            actualStart: start,
            actualEnd: start,
            duration: 0,
            finalizedAt: nil
        )
        let session = openSession(
            record: record,
            startOffset: 0,
            deviceID: "open"
        )
        try insert(record, sessions: [session], in: persistence)

        await expectExecutionError(.executionActualEndIsCorrupted(record.id)) {
            _ = try await service(for: persistence).fetchExecutionRecord(id: record.id)
        }
    }

    @Test("Resumed timer retains the most recent pause as actualEnd")
    func resumedTimerActualEndIsValid() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "재개 시간축")
        )
        let started = try await pair.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "phone",
            at: start
        )
        let pausedAt = start.addingTimeInterval(10)
        let paused = try await pair.service.pauseTimer(
            recordID: started.id,
            expectedRecordUpdatedAt: started.updatedAt,
            at: pausedAt
        )
        let resumed = try await pair.service.resumeTimer(
            recordID: paused.id,
            expectedRecordUpdatedAt: paused.updatedAt,
            deviceID: "watch",
            at: start.addingTimeInterval(20)
        )

        #expect(resumed.actualEnd == pausedAt)
        #expect(try await pair.service.fetchExecutionRecord(id: resumed.id) == resumed)
    }

    @Test("Overlapping closed timer sessions are detected")
    func overlappingClosedSessions() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let record = makeExactRecord(
            state: .completed,
            actualStart: start,
            actualEnd: start.addingTimeInterval(15),
            duration: 20,
            finalizedAt: start.addingTimeInterval(15)
        )
        let first = closedSession(
            record: record,
            startOffset: 0,
            endOffset: 10,
            deviceID: "first"
        )
        let second = closedSession(
            record: record,
            startOffset: 5,
            endOffset: 15,
            deviceID: "second"
        )
        try insert(record, sessions: [first, second], in: persistence)

        await expectExecutionError(.executionSessionsOverlap(record.id)) {
            _ = try await service(for: persistence).fetchExecutionRecord(id: record.id)
        }
    }

    @Test("An open timer session cannot precede another session")
    func openSessionMustBeLast() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let record = makeExactRecord(
            state: .inProgress,
            actualStart: start,
            actualEnd: start.addingTimeInterval(10),
            duration: 5,
            finalizedAt: nil
        )
        let open = openSession(
            record: record,
            startOffset: 0,
            deviceID: "open-first"
        )
        let closed = closedSession(
            record: record,
            startOffset: 5,
            endOffset: 10,
            deviceID: "closed-second"
        )
        try insert(record, sessions: [open, closed], in: persistence)

        await expectExecutionError(.openExecutionSessionMustBeLast(record.id)) {
            _ = try await service(for: persistence).fetchExecutionRecord(id: record.id)
        }
    }

    @Test("Valid multi-session pause and resume history remains readable")
    func validMultipleSessionsRemainReadable() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "정상 다중 세션")
        )
        let started = try await pair.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "phone",
            at: start
        )
        let firstPause = try await pair.service.pauseTimer(
            recordID: started.id,
            expectedRecordUpdatedAt: started.updatedAt,
            at: start.addingTimeInterval(10)
        )
        let resumed = try await pair.service.resumeTimer(
            recordID: firstPause.id,
            expectedRecordUpdatedAt: firstPause.updatedAt,
            deviceID: "watch",
            at: start.addingTimeInterval(20)
        )
        let finalized = try await pair.service.finalizeTimer(
            recordID: resumed.id,
            expectedRecordUpdatedAt: resumed.updatedAt,
            finalState: .completed,
            at: start.addingTimeInterval(35)
        )

        #expect(finalized.actualStart == start)
        #expect(finalized.actualEnd == start.addingTimeInterval(35))
        #expect(finalized.actualDurationSeconds == 25)
        #expect(finalized.sessions.count == 2)
        #expect(try await pair.service.fetchExecutionRecord(id: finalized.id) == finalized)
    }

    private func service(for persistence: PersistenceController) -> ExecutionLoggingService {
        ExecutionTestSupport.makeService(persistence).service
    }

    private func deleteBlock(
        id: UUID,
        in persistence: PersistenceController
    ) throws {
        let context = persistence.container.mainContext
        context.delete(try ExecutionTestSupport.fetchBlock(id: id, in: context))
        try context.save()
    }

    private func insert(
        _ record: ExecutionRecord,
        sessions: [ExecutionSession] = [],
        in persistence: PersistenceController
    ) throws {
        let context = persistence.container.mainContext
        context.insert(record)
        for session in sessions {
            context.insert(session)
        }
        try context.save()
    }

    private func makeManualRecord(
        blockID: UUID? = UUID(),
        plannedStart: Date? = ScheduleTestSupport.baseDate,
        plannedEnd: Date? = ScheduleTestSupport.baseDate.addingTimeInterval(3_600)
    ) -> ExecutionRecord {
        ExecutionRecord(
            executionState: .completed,
            source: .manualDuration,
            scheduledBlockIDSnapshot: blockID,
            actualDurationSeconds: 60,
            titleSnapshot: "필수 snapshot",
            plannedStartSnapshot: plannedStart,
            plannedEndSnapshot: plannedEnd,
            finalizedAt: start,
            createdAt: start
        )
    }

    private func makeAttendanceRecord(
        block: ScheduledBlock,
        state: ExecutionState,
        duration: Int?
    ) -> ExecutionRecord {
        ExecutionRecord(
            executionState: state,
            source: .importedFixedEventAttendance,
            scheduledBlockIDSnapshot: block.id,
            actualDurationSeconds: duration,
            plannedPercentage: nil,
            titleSnapshot: block.title,
            originKind: .appleFixed,
            plannedStartSnapshot: block.plannedStart,
            plannedEndSnapshot: block.plannedEnd,
            finalizedAt: start,
            scheduledBlock: block,
            createdAt: start
        )
    }

    private func makeHistoricalAttendanceRecord(
        state: ExecutionState,
        duration: Int?,
        offset: TimeInterval = 0
    ) -> ExecutionRecord {
        let recordStart = start.addingTimeInterval(offset)
        return ExecutionRecord(
            executionState: state,
            source: .importedFixedEventAttendance,
            scheduledBlockIDSnapshot: UUID(),
            actualDurationSeconds: duration,
            titleSnapshot: "과거 Apple 참석",
            originKind: .appleFixed,
            plannedStartSnapshot: recordStart,
            plannedEndSnapshot: recordStart.addingTimeInterval(3_600),
            finalizedAt: recordStart,
            createdAt: recordStart
        )
    }

    private func makeExactRecord(
        state: ExecutionState,
        actualStart: Date?,
        actualEnd: Date?,
        duration: Int,
        finalizedAt: Date?
    ) -> ExecutionRecord {
        ExecutionRecord(
            executionState: state,
            source: .exactTimer,
            scheduledBlockIDSnapshot: UUID(),
            actualStart: actualStart,
            actualEnd: actualEnd,
            actualDurationSeconds: duration,
            titleSnapshot: "exact 시간축",
            plannedStartSnapshot: start,
            plannedEndSnapshot: start.addingTimeInterval(3_600),
            finalizedAt: finalizedAt,
            createdAt: start
        )
    }

    private func closedSession(
        record: ExecutionRecord,
        startOffset: TimeInterval,
        endOffset: TimeInterval,
        deviceID: String
    ) -> ExecutionSession {
        ExecutionSession(
            startedAt: start.addingTimeInterval(startOffset),
            endedAt: start.addingTimeInterval(endOffset),
            durationSeconds: Int((endOffset - startOffset).rounded()),
            source: .exactTimer,
            deviceID: deviceID,
            record: record,
            createdAt: start.addingTimeInterval(startOffset)
        )
    }

    private func openSession(
        record: ExecutionRecord,
        startOffset: TimeInterval,
        deviceID: String
    ) -> ExecutionSession {
        ExecutionSession(
            startedAt: start.addingTimeInterval(startOffset),
            source: .exactTimer,
            deviceID: deviceID,
            record: record,
            createdAt: start.addingTimeInterval(startOffset)
        )
    }
}
