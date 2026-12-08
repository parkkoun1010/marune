import Foundation
import Testing
@testable import Marune

@MainActor
struct ExecutionQuickLogAndReplacementTests {
    @Test("Manual completed, partial, and not-done records obey duration rules")
    func manualStateMapping() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let states: [(ExecutionState, Int)] = [(.completed, 600), (.partial, 120), (.notDone, 0)]
        for (index, item) in states.enumerated() {
            let block = try await pair.actor.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(
                    title: "수동 \(index)",
                    start: ScheduleTestSupport.baseDate.addingTimeInterval(Double(index * 4_000))
                )
            )
            let record = try await pair.service.logManualExecution(
                draft: ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: item.1,
                    state: item.0
                ),
                expectedBlockUpdatedAt: block.updatedAt,
                at: ScheduleTestSupport.baseDate.addingTimeInterval(100)
            )
            #expect(record.executionState == item.0)
            #expect(record.source == .manualDuration)
            #expect(record.actualDurationSeconds == item.1)
            #expect(record.sessions.isEmpty)
            #expect(record.finalizedAt != nil)
        }
    }

    @Test("Manual validation rejects state-duration and incomplete time ranges atomically")
    func manualValidation() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "수동 검증")
        )
        await expectExecutionError(.invalidManualStateDuration) {
            _ = try await pair.service.logManualExecution(
                draft: ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: 0,
                    state: .completed
                ),
                expectedBlockUpdatedAt: block.updatedAt
            )
        }
        await expectExecutionError(.invalidManualStateDuration) {
            _ = try await pair.service.logManualExecution(
                draft: ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: 10,
                    state: .notDone
                ),
                expectedBlockUpdatedAt: block.updatedAt
            )
        }
        await expectExecutionError(.actualTimeRangeMustBeComplete) {
            _ = try await pair.service.logManualExecution(
                draft: ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: 10,
                    state: .partial,
                    actualStart: ScheduleTestSupport.baseDate
                ),
                expectedBlockUpdatedAt: block.updatedAt
            )
        }
        await expectExecutionError(.invalidActualTimeRange) {
            _ = try await pair.service.logManualExecution(
                draft: ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: 10,
                    state: .partial,
                    actualStart: ScheduleTestSupport.baseDate.addingTimeInterval(10),
                    actualEnd: ScheduleTestSupport.baseDate
                ),
                expectedBlockUpdatedAt: block.updatedAt
            )
        }
        #expect(try await pair.service.fetchCurrentExecution(forBlockID: block.id) == nil)
    }

    @Test("Manual history can be logged after schedule cancellation or supersede")
    func manualPastScheduleLogging() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let cancelledSource = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "취소 과거")
        )
        let cancelled = try await pair.actor.cancelBlock(
            id: cancelledSource.id,
            expectedUpdatedAt: cancelledSource.updatedAt
        )
        let cancelledLog = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: cancelled.id,
                durationSeconds: 60,
                state: .partial
            ),
            expectedBlockUpdatedAt: cancelled.updatedAt
        )
        #expect(cancelledLog.scheduledBlockIDSnapshot == cancelled.id)

        let supersededSource = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "대체 과거",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(4_000)
            )
        )
        _ = try await pair.actor.supersedeInternalBlock(
            id: supersededSource.id,
            expectedUpdatedAt: supersededSource.updatedAt,
            replacement: ScheduleTestSupport.blockDraft(
                title: "새 블록",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(8_000)
            )
        )
        let old = try await pair.actor.fetchBlock(id: supersededSource.id)
        let supersededLog = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: old.id,
                durationSeconds: 90,
                state: .completed
            ),
            expectedBlockUpdatedAt: old.updatedAt
        )
        #expect(supersededLog.scheduledBlockIDSnapshot == old.id)
    }

    @Test("Percentage logs map zero, intermediate, and one to deterministic states")
    func percentageMappingAndDuration() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let cases: [(Double, ExecutionState, Int)] = [
            (0, .notDone, 0),
            (0.25, .partial, 900),
            (1, .completed, 3_600),
        ]
        for (index, item) in cases.enumerated() {
            let block = try await pair.actor.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(
                    title: "비율 \(index)",
                    start: ScheduleTestSupport.baseDate.addingTimeInterval(Double(index * 5_000)),
                    minutes: 60
                )
            )
            let record = try await pair.service.logPercentageExecution(
                draft: PercentageExecutionDraft(blockID: block.id, percentage: item.0),
                expectedBlockUpdatedAt: block.updatedAt
            )
            #expect(record.executionState == item.1)
            #expect(record.source == .plannedPercentageEstimate)
            #expect(record.actualDurationSeconds == item.2)
            #expect(record.plannedPercentage == item.0)
            #expect(record.sessions.isEmpty)
        }
    }

    @Test("Percentage logs reject out-of-range and all-day plans")
    func percentageValidation() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let timed = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "비율 범위")
        )
        await expectExecutionError(.percentageOutOfRange(1.1)) {
            _ = try await pair.service.logPercentageExecution(
                draft: PercentageExecutionDraft(blockID: timed.id, percentage: 1.1),
                expectedBlockUpdatedAt: timed.updatedAt
            )
        }
        let allDay = try await pair.actor.createLifeBlock(
            kind: .recovery,
            draft: ScheduleTestSupport.blockDraft(
                title: "종일 추정 금지",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(5_000),
                timeSemantics: .allDay,
                allDayStartDateKey: "2028-02-29",
                allDayEndDateKey: "2028-03-01"
            )
        )
        await expectExecutionError(.percentageExecutionCannotBeAllDay) {
            _ = try await pair.service.logPercentageExecution(
                draft: PercentageExecutionDraft(blockID: allDay.id, percentage: 0.5),
                expectedBlockUpdatedAt: allDay.updatedAt
            )
        }
    }

    @Test("Imported attendance handles timed true/false and all-day nil duration")
    func importedAttendance() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let timedTrueID = try ExecutionTestSupport.insertAppleBlock(in: persistence)
        let timedFalseID = try ExecutionTestSupport.insertAppleBlock(
            in: persistence,
            start: ScheduleTestSupport.baseDate.addingTimeInterval(5_000)
        )
        let allDayID = try ExecutionTestSupport.insertAppleBlock(
            in: persistence,
            allDay: true,
            start: ScheduleTestSupport.baseDate.addingTimeInterval(10_000)
        )
        let pair = ExecutionTestSupport.makeService(persistence)
        let timedTrue = try await pair.actor.fetchBlock(id: timedTrueID)
        let timedFalse = try await pair.actor.fetchBlock(id: timedFalseID)
        let allDay = try await pair.actor.fetchBlock(id: allDayID)

        let attended = try await pair.service.logImportedAttendance(
            draft: AttendanceExecutionDraft(blockID: timedTrue.id, attended: true),
            expectedBlockUpdatedAt: timedTrue.updatedAt
        )
        let absent = try await pair.service.logImportedAttendance(
            draft: AttendanceExecutionDraft(blockID: timedFalse.id, attended: false),
            expectedBlockUpdatedAt: timedFalse.updatedAt
        )
        let allDayAttended = try await pair.service.logImportedAttendance(
            draft: AttendanceExecutionDraft(blockID: allDay.id, attended: true),
            expectedBlockUpdatedAt: allDay.updatedAt
        )
        #expect(attended.executionState == .completed)
        #expect(attended.actualDurationSeconds == 3_600)
        #expect(absent.executionState == .notDone)
        #expect(absent.actualDurationSeconds == 0)
        #expect(allDayAttended.executionState == .completed)
        #expect(allDayAttended.actualDurationSeconds == nil)
        #expect(allDayAttended.source == .importedFixedEventAttendance)
    }

    @Test("All-day attendance never derives duration from canonical date boundaries")
    func allDayAttendanceIgnoresCanonicalBoundaryDuration() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let start = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 3, day: 8))
        )
        let end = try #require(calendar.date(byAdding: .day, value: 1, to: start))
        #expect(end.timeIntervalSince(start) == 23 * 3_600)

        let block = ScheduledBlock(
            title: "Apple 날짜 일정",
            kind: .appleFixed,
            constraint: .hard,
            timeSemantics: .allDay,
            availability: .busy,
            approvalSource: .calendarImport,
            plannedStart: start,
            plannedEnd: end,
            timeZoneIdentifier: zone.identifier,
            isAllDay: true,
            allDayStartDateKey: "2026-03-08",
            allDayEndDateKey: "2026-03-09",
            blocksPlanning: true,
            approvedAt: start,
            createdAt: start
        )
        let link = ExternalEventLink(
            externalIdentifier: UUID().uuidString,
            acceptedContentHash: "canonical-all-day",
            scheduledBlock: block,
            createdAt: start
        )
        context.insert(block)
        context.insert(link)
        try context.save()

        let pair = ExecutionTestSupport.makeService(persistence)
        let stored = try await pair.actor.fetchBlock(id: block.id)
        let attendance = try await pair.service.logImportedAttendance(
            draft: AttendanceExecutionDraft(blockID: stored.id, attended: true),
            expectedBlockUpdatedAt: stored.updatedAt
        )

        #expect(stored.blocksPlanning)
        #expect(attendance.executionState == .completed)
        #expect(attendance.actualDurationSeconds == nil)
    }

    @Test("Attendance rejects non-Apple blocks and Apple manual logging")
    func importedAttendanceBoundary() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let internalBlock = try await pair.actor.createMaruneFixedBlock(
            ScheduleTestSupport.blockDraft(title: "내부 일정")
        )
        await expectExecutionError(.importedAttendanceRequiresAppleFixed) {
            _ = try await pair.service.logImportedAttendance(
                draft: AttendanceExecutionDraft(blockID: internalBlock.id, attended: true),
                expectedBlockUpdatedAt: internalBlock.updatedAt
            )
        }

        let appleID = try ExecutionTestSupport.insertAppleBlock(
            in: persistence,
            start: ScheduleTestSupport.baseDate.addingTimeInterval(5_000)
        )
        let apple = try await pair.actor.fetchBlock(id: appleID)
        await expectExecutionError(.appleExecutionRequiresAttendanceAPI) {
            _ = try await pair.service.logManualExecution(
                draft: ManualExecutionDraft(
                    blockID: apple.id,
                    durationSeconds: 60,
                    state: .completed
                ),
                expectedBlockUpdatedAt: apple.updatedAt
            )
        }
    }

    @Test("Finalized manual replacement voids history and links the new record")
    func manualReplacement() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "정정")
        )
        let original = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 100,
                state: .partial
            ),
            expectedBlockUpdatedAt: block.updatedAt,
            at: ScheduleTestSupport.baseDate.addingTimeInterval(100)
        )
        let replacement = try await pair.service.replaceFinalizedExecution(
            recordID: original.id,
            expectedRecordUpdatedAt: original.updatedAt,
            replacement: .manual(
                ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: 200,
                    state: .completed
                )
            ),
            at: ScheduleTestSupport.baseDate.addingTimeInterval(200)
        )
        let records = try await pair.service.fetchExecutionRecords(
            forBlockID: block.id,
            includeVoided: true
        )
        #expect(records.count == 2)
        #expect(records[0].id == original.id)
        #expect(records[0].voidedAt != nil)
        #expect(records[1].id == replacement.id)
        #expect(replacement.supersedesRecordID == original.id)
        #expect(replacement.actualDurationSeconds == 200)
        #expect(try await pair.service.fetchCurrentExecution(forBlockID: block.id)?.id == replacement.id)
    }

    @Test("Exact timer correction preserves old sessions without fabricating new ones")
    func exactTimerReplacement() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "타이머 정정")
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
            finalState: .completed,
            at: ScheduleTestSupport.baseDate.addingTimeInterval(30)
        )
        let corrected = try await pair.service.replaceFinalizedExecution(
            recordID: finalized.id,
            expectedRecordUpdatedAt: finalized.updatedAt,
            replacement: .manual(
                ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: 25,
                    state: .partial
                )
            ),
            at: ScheduleTestSupport.baseDate.addingTimeInterval(60)
        )
        let old = try await pair.service.fetchExecutionRecord(id: finalized.id)
        #expect(old.voidedAt != nil)
        #expect(old.sessions.count == 1)
        #expect(old.sessions[0].durationSeconds == 30)
        #expect(corrected.source == .manualDuration)
        #expect(corrected.sessions.isEmpty)
        #expect(corrected.supersedesRecordID == old.id)
    }

    @Test("Stale and failed replacements leave the original current record intact")
    func replacementStaleAndRollback() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "정정 rollback")
        )
        let original = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 10,
                state: .completed
            ),
            expectedBlockUpdatedAt: block.updatedAt
        )
        await expectExecutionError(.staleExecutionRecord(original.id)) {
            _ = try await pair.service.replaceFinalizedExecution(
                recordID: original.id,
                expectedRecordUpdatedAt: original.updatedAt.addingTimeInterval(-1),
                replacement: .manual(
                    ManualExecutionDraft(
                        blockID: block.id,
                        durationSeconds: 20,
                        state: .completed
                    )
                )
            )
        }

        let failing = ExecutionTestSupport.makeService(
            persistence,
            beforeSave: { throw InjectedExecutionSaveFailure() }
        )
        await expectExecutionError(.persistenceFailure) {
            _ = try await failing.service.replaceFinalizedExecution(
                recordID: original.id,
                expectedRecordUpdatedAt: original.updatedAt,
                replacement: .manual(
                    ManualExecutionDraft(
                        blockID: block.id,
                        durationSeconds: 20,
                        state: .completed
                    )
                )
            )
        }
        let verifier = ExecutionTestSupport.makeService(persistence)
        let current = try #require(
            try await verifier.service.fetchCurrentExecution(forBlockID: block.id)
        )
        let records = try await verifier.service.fetchExecutionRecords(
            forBlockID: block.id,
            includeVoided: true
        )
        #expect(current.id == original.id)
        #expect(current.voidedAt == nil)
        #expect(records.count == 1)
    }
}
