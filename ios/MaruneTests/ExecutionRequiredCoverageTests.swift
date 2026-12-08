import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct ExecutionRequiredCoverageTests {
    @Test("Timer start requires a planned schedule block")
    func timerRequiresPlannedBlock() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "취소된 타이머")
        )
        let cancelled = try await pair.actor.cancelBlock(
            id: block.id,
            expectedUpdatedAt: block.updatedAt
        )

        await expectExecutionError(.scheduleBlockMustBePlanned(block.id)) {
            _ = try await pair.service.startTimer(
                blockID: block.id,
                expectedBlockUpdatedAt: cancelled.updatedAt,
                deviceID: "phone"
            )
        }
    }

    @Test("A finalized current record blocks another ordinary log")
    func finalizedCurrentRecordBlocksDuplicate() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "이미 기록됨")
        )
        let original = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 60,
                state: .completed
            ),
            expectedBlockUpdatedAt: block.updatedAt
        )

        await expectExecutionError(.currentExecutionRecordAlreadyExists(original.id)) {
            _ = try await pair.service.logPercentageExecution(
                draft: PercentageExecutionDraft(blockID: block.id, percentage: 0.5),
                expectedBlockUpdatedAt: block.updatedAt
            )
        }
    }

    @Test("Resume preserves the first actual start and appends a session")
    func resumePreservesActualStart() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "재개")
        )
        let started = try await pair.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "phone",
            at: ScheduleTestSupport.baseDate
        )
        let paused = try await pair.service.pauseTimer(
            recordID: started.id,
            expectedRecordUpdatedAt: started.updatedAt,
            at: ScheduleTestSupport.baseDate.addingTimeInterval(10)
        )
        let resumed = try await pair.service.resumeTimer(
            recordID: paused.id,
            expectedRecordUpdatedAt: paused.updatedAt,
            deviceID: "watch",
            at: ScheduleTestSupport.baseDate.addingTimeInterval(20)
        )

        #expect(resumed.actualStart == ScheduleTestSupport.baseDate)
        #expect(resumed.actualDurationSeconds == 10)
        #expect(resumed.sessions.count == 2)
        #expect(resumed.sessions[1].endedAt == nil)
    }

    @Test("Resume rejects a timestamp before the latest pause")
    func resumeRejectsEarlierTimestamp() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "시간 역행")
        )
        let started = try await pair.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "phone",
            at: ScheduleTestSupport.baseDate
        )
        let paused = try await pair.service.pauseTimer(
            recordID: started.id,
            expectedRecordUpdatedAt: started.updatedAt,
            at: ScheduleTestSupport.baseDate.addingTimeInterval(10)
        )

        await expectExecutionError(.invalidTimerTimestamp) {
            _ = try await pair.service.resumeTimer(
                recordID: paused.id,
                expectedRecordUpdatedAt: paused.updatedAt,
                deviceID: "phone",
                at: ScheduleTestSupport.baseDate.addingTimeInterval(9)
            )
        }
        #expect(try await pair.service.fetchExecutionRecord(id: paused.id) == paused)
    }

    @Test("Timer can finalize as partial")
    func timerFinalizesPartial() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "부분 수행")
        )
        let started = try await pair.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "phone",
            at: ScheduleTestSupport.baseDate
        )
        let finalized = try await pair.service.finalizeTimer(
            recordID: started.id,
            expectedRecordUpdatedAt: started.updatedAt,
            finalState: .partial,
            at: ScheduleTestSupport.baseDate.addingTimeInterval(15)
        )

        #expect(finalized.executionState == .partial)
        #expect(finalized.actualDurationSeconds == 15)
        #expect(finalized.finalizedAt == ScheduleTestSupport.baseDate.addingTimeInterval(15))
    }

    @Test("Active timer recovery combines closed and open elapsed seconds")
    func activeTimerCombinesElapsedSeconds() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "누적 복구")
        )
        let started = try await pair.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "phone",
            at: ScheduleTestSupport.baseDate
        )
        let paused = try await pair.service.pauseTimer(
            recordID: started.id,
            expectedRecordUpdatedAt: started.updatedAt,
            at: ScheduleTestSupport.baseDate.addingTimeInterval(10)
        )
        _ = try await pair.service.resumeTimer(
            recordID: paused.id,
            expectedRecordUpdatedAt: paused.updatedAt,
            deviceID: "phone",
            at: ScheduleTestSupport.baseDate.addingTimeInterval(20)
        )
        let active = try #require(
            try await pair.service.fetchActiveTimer(
                deviceID: "phone",
                referenceDate: ScheduleTestSupport.baseDate.addingTimeInterval(35)
            )
        )

        #expect(active.accumulatedClosedSeconds == 10)
        #expect(active.effectiveElapsedSecondsAtReferenceDate == 25)
    }

    @Test("Device IDs are trimmed before timer persistence and lookup")
    func deviceIDIsNormalized() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "기기 정규화")
        )
        let started = try await pair.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "  phone\n",
            at: ScheduleTestSupport.baseDate
        )
        let active = try #require(
            try await pair.service.fetchActiveTimer(
                deviceID: " phone ",
                referenceDate: ScheduleTestSupport.baseDate.addingTimeInterval(1)
            )
        )

        #expect(started.sessions[0].deviceID == "phone")
        #expect(active.deviceID == "phone")
    }

    @Test("Execution history query can exclude voided records")
    func historyQueryExcludesVoidedRecords() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "조회 범위")
        )
        let original = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 10,
                state: .completed
            ),
            expectedBlockUpdatedAt: block.updatedAt,
            at: ScheduleTestSupport.baseDate.addingTimeInterval(10)
        )
        let replacement = try await pair.service.replaceFinalizedExecution(
            recordID: original.id,
            expectedRecordUpdatedAt: original.updatedAt,
            replacement: .manual(
                ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: 20,
                    state: .completed
                )
            ),
            at: ScheduleTestSupport.baseDate.addingTimeInterval(20)
        )

        let currentOnly = try await pair.service.fetchExecutionRecords(
            forBlockID: block.id,
            includeVoided: false
        )
        let history = try await pair.service.fetchExecutionRecords(
            forBlockID: block.id,
            includeVoided: true
        )
        #expect(currentOnly.map(\.id) == [replacement.id])
        #expect(history.map(\.id) == [original.id, replacement.id])
    }

    @Test("Manual actual time range is preserved")
    func manualActualRangeIsPreserved() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "실제 범위")
        )
        let start = ScheduleTestSupport.baseDate.addingTimeInterval(5)
        let end = start.addingTimeInterval(60)
        let record = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 60,
                state: .completed,
                actualStart: start,
                actualEnd: end
            ),
            expectedBlockUpdatedAt: block.updatedAt
        )

        #expect(record.actualStart == start)
        #expect(record.actualEnd == end)
    }

    @Test("Manual duration rejects negative seconds without creating a record")
    func manualRejectsNegativeDuration() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "음수")
        )

        await expectExecutionError(.durationSecondsMustNotBeNegative) {
            _ = try await pair.service.logManualExecution(
                draft: ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: -1,
                    state: .partial
                ),
                expectedBlockUpdatedAt: block.updatedAt
            )
        }
        #expect(try await pair.service.fetchCurrentExecution(forBlockID: block.id) == nil)
    }

    @Test("Percentage duration rounds from the actual planned seconds")
    func percentageUsesPlannedSeconds() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let start = ScheduleTestSupport.baseDate
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleBlockDraft(
                title: "3초 계획",
                plannedStart: start,
                plannedEnd: start.addingTimeInterval(3),
                timeSemantics: .absolute
            )
        )
        let record = try await pair.service.logPercentageExecution(
            draft: PercentageExecutionDraft(blockID: block.id, percentage: 0.5),
            expectedBlockUpdatedAt: block.updatedAt
        )

        #expect(record.actualDurationSeconds == 2)
        #expect(record.source == .plannedPercentageEstimate)
    }

    @Test("Imported attendance records Apple origin and plan snapshots")
    func attendancePreservesAppleSnapshots() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let blockID = try ExecutionTestSupport.insertAppleBlock(in: persistence)
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.fetchBlock(id: blockID)
        let record = try await pair.service.logImportedAttendance(
            draft: AttendanceExecutionDraft(blockID: block.id, attended: true),
            expectedBlockUpdatedAt: block.updatedAt
        )

        #expect(record.source == .importedFixedEventAttendance)
        #expect(record.originKind == .appleFixed)
        #expect(record.scheduledBlockIDSnapshot == block.id)
        #expect(record.plannedStartSnapshot == block.plannedStart)
        #expect(record.plannedEndSnapshot == block.plannedEnd)
    }

    @Test("Replacement copies immutable planning snapshots despite schedule edits")
    func replacementCopiesPlanningSnapshots() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let origins = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "원래 제목",
                lifeAreaID: origins.lifeAreaID,
                activityCategoryID: origins.categoryID
            )
        )
        let original = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 30,
                state: .partial
            ),
            expectedBlockUpdatedAt: block.updatedAt,
            at: ScheduleTestSupport.baseDate.addingTimeInterval(30)
        )
        _ = try await pair.actor.updateInternalBlock(
            id: block.id,
            expectedUpdatedAt: block.updatedAt,
            draft: ScheduleTestSupport.blockDraft(
                title: "바뀐 제목",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(3_600)
            )
        )
        let replacement = try await pair.service.replaceFinalizedExecution(
            recordID: original.id,
            expectedRecordUpdatedAt: original.updatedAt,
            replacement: .manual(
                ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: 60,
                    state: .completed
                )
            ),
            at: ScheduleTestSupport.baseDate.addingTimeInterval(60)
        )

        #expect(replacement.titleSnapshot == original.titleSnapshot)
        #expect(replacement.plannedStartSnapshot == original.plannedStartSnapshot)
        #expect(replacement.plannedEndSnapshot == original.plannedEndSnapshot)
        #expect(replacement.lifeAreaIDSnapshot == original.lifeAreaIDSnapshot)
        #expect(replacement.categoryIDSnapshot == original.categoryIDSnapshot)
    }

    @Test("Replacement timestamp cannot precede finalization")
    func replacementRejectsEarlierTimestamp() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "정정 시간")
        )
        let original = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 10,
                state: .completed
            ),
            expectedBlockUpdatedAt: block.updatedAt,
            at: ScheduleTestSupport.baseDate.addingTimeInterval(10)
        )

        await expectExecutionError(.invalidReplacementTimestamp) {
            _ = try await pair.service.replaceFinalizedExecution(
                recordID: original.id,
                expectedRecordUpdatedAt: original.updatedAt,
                replacement: .manual(
                    ManualExecutionDraft(
                        blockID: block.id,
                        durationSeconds: 20,
                        state: .completed
                    )
                ),
                at: ScheduleTestSupport.baseDate.addingTimeInterval(9)
            )
        }
        #expect(try await pair.service.fetchCurrentExecution(forBlockID: block.id)?.id == original.id)
    }

    @Test("Replacement rejects a different block without voiding history")
    func replacementRejectsBlockMismatch() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "정정 대상")
        )
        let original = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 10,
                state: .completed
            ),
            expectedBlockUpdatedAt: block.updatedAt
        )

        await expectExecutionError(.replacementBlockMismatch) {
            _ = try await pair.service.replaceFinalizedExecution(
                recordID: original.id,
                expectedRecordUpdatedAt: original.updatedAt,
                replacement: .manual(
                    ManualExecutionDraft(
                        blockID: UUID(),
                        durationSeconds: 20,
                        state: .completed
                    )
                )
            )
        }
        #expect(try await pair.service.fetchExecutionRecord(id: original.id).voidedAt == nil)
    }

    @Test("A voided historical record cannot be replaced again")
    func voidedRecordCannotBeReplaced() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "이미 정정됨")
        )
        let original = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 10,
                state: .completed
            ),
            expectedBlockUpdatedAt: block.updatedAt,
            at: ScheduleTestSupport.baseDate.addingTimeInterval(10)
        )
        _ = try await pair.service.replaceFinalizedExecution(
            recordID: original.id,
            expectedRecordUpdatedAt: original.updatedAt,
            replacement: .manual(
                ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: 20,
                    state: .completed
                )
            ),
            at: ScheduleTestSupport.baseDate.addingTimeInterval(20)
        )
        let voided = try await pair.service.fetchExecutionRecord(id: original.id)

        await expectExecutionError(.executionRecordIsVoided(original.id)) {
            _ = try await pair.service.replaceFinalizedExecution(
                recordID: original.id,
                expectedRecordUpdatedAt: voided.updatedAt,
                replacement: .manual(
                    ManualExecutionDraft(
                        blockID: block.id,
                        durationSeconds: 30,
                        state: .completed
                    )
                )
            )
        }
    }

    @Test("Duplicate current records are reported as corruption")
    func duplicateCurrentRecordsAreDetected() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let blockID = UUID()
        for offset in [0.0, 1.0] {
            context.insert(
                ExecutionRecord(
                    executionState: .completed,
                    source: .manualDuration,
                    scheduledBlockIDSnapshot: blockID,
                    actualDurationSeconds: 1,
                    titleSnapshot: "중복 current",
                    plannedStartSnapshot: ScheduleTestSupport.baseDate,
                    plannedEndSnapshot: ScheduleTestSupport.baseDate.addingTimeInterval(3_600),
                    finalizedAt: ScheduleTestSupport.baseDate.addingTimeInterval(offset),
                    createdAt: ScheduleTestSupport.baseDate.addingTimeInterval(offset)
                )
            )
        }
        try context.save()
        let pair = ExecutionTestSupport.makeService(persistence)

        await expectExecutionError(.multipleCurrentExecutionRecords(blockID)) {
            _ = try await pair.service.fetchCurrentExecution(forBlockID: blockID)
        }
    }

    @Test("An in-progress exact record without sessions is corrupted")
    func exactRecordRequiresSession() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let record = ExecutionRecord(
            executionState: .inProgress,
            source: .exactTimer,
            scheduledBlockIDSnapshot: UUID(),
            actualDurationSeconds: 0,
            titleSnapshot: "세션 없음",
            plannedStartSnapshot: ScheduleTestSupport.baseDate,
            plannedEndSnapshot: ScheduleTestSupport.baseDate.addingTimeInterval(3_600),
            createdAt: ScheduleTestSupport.baseDate
        )
        context.insert(record)
        try context.save()
        let pair = ExecutionTestSupport.makeService(persistence)

        await expectExecutionError(.executionSourceStateIsCorrupted(record.id)) {
            _ = try await pair.service.fetchExecutionRecord(id: record.id)
        }
    }

    @Test("A not-done manual record with positive duration is corrupted")
    func notDoneRequiresZeroDuration() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let record = ExecutionRecord(
            executionState: .notDone,
            source: .manualDuration,
            scheduledBlockIDSnapshot: UUID(),
            actualDurationSeconds: 1,
            titleSnapshot: "수행 안 함 손상",
            plannedStartSnapshot: ScheduleTestSupport.baseDate,
            plannedEndSnapshot: ScheduleTestSupport.baseDate.addingTimeInterval(3_600),
            finalizedAt: ScheduleTestSupport.baseDate,
            createdAt: ScheduleTestSupport.baseDate
        )
        context.insert(record)
        try context.save()
        let pair = ExecutionTestSupport.makeService(persistence)

        await expectExecutionError(.executionDurationIsCorrupted(record.id)) {
            _ = try await pair.service.fetchExecutionRecord(id: record.id)
        }
    }

    @Test("Active-execution validation happens before the schedule save seam")
    func activeExecutionRejectsBeforeSave() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let normal = ExecutionTestSupport.makeService(persistence)
        let block = try await normal.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "save 이전 거부")
        )
        _ = try await normal.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "phone"
        )
        let failingActor = ScheduleTestSupport.makeActor(
            persistence,
            beforeSave: { throw InjectedExecutionSaveFailure() }
        )

        await expectScheduleError(.scheduleBlockHasActiveExecution(block.id)) {
            _ = try await failingActor.supersedeInternalBlock(
                id: block.id,
                expectedUpdatedAt: block.updatedAt,
                replacement: ScheduleTestSupport.blockDraft(title: "생성되면 안 됨")
            )
        }
        #expect(try await normal.actor.fetchBlock(id: block.id).planState == .planned)
    }

    @Test("A finalized record permits schedule cancellation")
    func finalizedRecordPermitsCancellation() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "완료 후 취소")
        )
        let record = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 30,
                state: .completed
            ),
            expectedBlockUpdatedAt: block.updatedAt
        )
        let cancelled = try await pair.actor.cancelBlock(
            id: block.id,
            expectedUpdatedAt: block.updatedAt
        )

        #expect(cancelled.planState == .cancelled)
        #expect(try await pair.service.fetchCurrentExecution(forBlockID: block.id)?.id == record.id)
    }
}
