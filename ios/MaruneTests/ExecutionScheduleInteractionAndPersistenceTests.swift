import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct ExecutionScheduleInteractionAndPersistenceTests {
    @Test("An active timer blocks update, cancel, and supersede")
    func activeTimerBlocksScheduleMutation() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "실행 중")
        )
        _ = try await pair.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "phone",
            at: ScheduleTestSupport.baseDate
        )
        await expectScheduleError(.scheduleBlockHasActiveExecution(block.id)) {
            _ = try await pair.actor.updateInternalBlock(
                id: block.id,
                expectedUpdatedAt: block.updatedAt,
                draft: ScheduleTestSupport.blockDraft(title: "수정 금지")
            )
        }
        await expectScheduleError(.scheduleBlockHasActiveExecution(block.id)) {
            _ = try await pair.actor.cancelBlock(
                id: block.id,
                expectedUpdatedAt: block.updatedAt
            )
        }
        await expectScheduleError(.scheduleBlockHasActiveExecution(block.id)) {
            _ = try await pair.actor.supersedeInternalBlock(
                id: block.id,
                expectedUpdatedAt: block.updatedAt,
                replacement: ScheduleTestSupport.blockDraft(title: "대체 금지")
            )
        }
        #expect(try await pair.actor.fetchBlock(id: block.id).planState == .planned)
    }

    @Test("A paused in-progress timer still blocks schedule mutation")
    func pausedTimerBlocksScheduleMutation() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createRoutineOccurrenceBlock(
            ScheduleTestSupport.routineDraft(routineID: origin.routineID)
        )
        let started = try await pair.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "phone",
            at: ScheduleTestSupport.baseDate
        )
        _ = try await pair.service.pauseTimer(
            recordID: started.id,
            expectedRecordUpdatedAt: started.updatedAt,
            at: ScheduleTestSupport.baseDate.addingTimeInterval(10)
        )
        let newStart = ScheduleTestSupport.baseDate.addingTimeInterval(4_000)
        await expectScheduleError(.scheduleBlockHasActiveExecution(block.id)) {
            _ = try await pair.actor.updateDerivedBlock(
                id: block.id,
                expectedUpdatedAt: block.updatedAt,
                draft: DerivedScheduleBlockEditDraft(
                    plannedStart: newStart,
                    plannedEnd: newStart.addingTimeInterval(1_800),
                    constraint: .protected
                )
            )
        }
    }

    @Test("Batch cancellation is atomic when one block has an active execution")
    func activeTimerBlocksBatchAtomically() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let first = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "배치 첫째")
        )
        let second = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "배치 둘째",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(4_000)
            )
        )
        _ = try await pair.service.startTimer(
            blockID: second.id,
            expectedBlockUpdatedAt: second.updatedAt,
            deviceID: "phone"
        )
        await expectScheduleError(.scheduleBlockHasActiveExecution(second.id)) {
            _ = try await pair.actor.cancelBlocks(
                ids: [first.id, second.id],
                expectedVersions: [
                    first.id: first.updatedAt,
                    second.id: second.updatedAt,
                ]
            )
        }
        #expect(try await pair.actor.fetchBlock(id: first.id).planState == .planned)
        #expect(try await pair.actor.fetchBlock(id: second.id).planState == .planned)
    }

    @Test("Finalized execution permits schedule changes and keeps immutable snapshots")
    func finalizedExecutionDoesNotBlockSchedule() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "완료 후 변경")
        )
        let record = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 600,
                state: .completed
            ),
            expectedBlockUpdatedAt: block.updatedAt
        )
        let updated = try await pair.actor.updateInternalBlock(
            id: block.id,
            expectedUpdatedAt: block.updatedAt,
            draft: ScheduleTestSupport.blockDraft(title: "이동된 일정"),
            at: block.updatedAt.addingTimeInterval(10)
        )
        _ = try await pair.actor.supersedeInternalBlock(
            id: updated.id,
            expectedUpdatedAt: updated.updatedAt,
            replacement: ScheduleTestSupport.blockDraft(
                title: "새 계획",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(4_000)
            ),
            at: updated.updatedAt.addingTimeInterval(10)
        )
        let preserved = try await pair.service.fetchExecutionRecord(id: record.id)
        #expect(preserved.titleSnapshot == "완료 후 변경")
        #expect(preserved.plannedStartSnapshot == block.plannedStart)
        #expect(preserved.scheduledBlockIDSnapshot == block.id)
        #expect(preserved.scheduledBlockID == block.id)
    }

    @Test("Execution lookup uses the block ID snapshot after relationship nullification")
    func snapshotLookupAfterBlockDeletion() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "삭제 후 기록")
        )
        let record = try await pair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: 60,
                state: .completed
            ),
            expectedBlockUpdatedAt: block.updatedAt
        )

        let context = persistence.container.mainContext
        context.delete(try ExecutionTestSupport.fetchBlock(id: block.id, in: context))
        try context.save()

        let fetched = try await pair.service.fetchExecutionRecords(
            forBlockID: block.id,
            includeVoided: true
        )
        #expect(fetched.map(\.id) == [record.id])
        #expect(fetched[0].scheduledBlockID == nil)
        #expect(fetched[0].scheduledBlockIDSnapshot == block.id)
    }

    @Test("Routine and Project deletion do not rewrite execution origin snapshots")
    func parentDeletionPreservesSnapshots() async throws {
        let routinePersistence = try ScheduleTestSupport.makePersistence()
        let routineOrigin = try await ScheduleTestSupport.seedOrigins(in: routinePersistence)
        let routinePair = ExecutionTestSupport.makeService(routinePersistence)
        let occurrence = try await routinePair.actor.createRoutineOccurrenceBlock(
            ScheduleTestSupport.routineDraft(routineID: routineOrigin.routineID)
        )
        let routineRecord = try await routinePair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: occurrence.id,
                durationSeconds: 1_800,
                state: .completed
            ),
            expectedBlockUpdatedAt: occurrence.updatedAt
        )
        let routineService = RoutineService(context: routinePersistence.container.mainContext, owner: routinePersistence.planningOwner)
        let routine = try #require(
            try routineService.fetchRoutines(scope: .all).first { $0.id == routineOrigin.routineID }
        )
        try await routineService.archiveRoutine(routine)
        try await routineService.permanentlyDeleteRoutine(routine)
        let preservedRoutine = try await routinePair.service.fetchExecutionRecord(id: routineRecord.id)
        #expect(preservedRoutine.routineIDSnapshot == routineOrigin.routineID)
        #expect(preservedRoutine.titleSnapshot == "아침 루틴")

        let projectPersistence = try ScheduleTestSupport.makePersistence()
        let projectOrigin = try await ScheduleTestSupport.seedOrigins(in: projectPersistence)
        let projectPair = ExecutionTestSupport.makeService(projectPersistence)
        let work = try await projectPair.actor.createProjectWorkBlock(
            ScheduleTestSupport.projectDraft(stepID: projectOrigin.projectStepID)
        )
        let projectRecord = try await projectPair.service.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: work.id,
                durationSeconds: 1_800,
                state: .completed
            ),
            expectedBlockUpdatedAt: work.updatedAt
        )
        let projectService = ProjectService(context: projectPersistence.container.mainContext, owner: projectPersistence.planningOwner)
        let project = try #require(
            try projectService.fetchProjects(scope: .all).first { $0.id == projectOrigin.projectID }
        )
        try await projectService.archiveProject(project)
        try await projectService.permanentlyDeleteProject(project)
        let preservedProject = try await projectPair.service.fetchExecutionRecord(id: projectRecord.id)
        #expect(preservedProject.projectStepIDSnapshot == projectOrigin.projectStepID)
        #expect(preservedProject.titleSnapshot == "첫 단계")
    }

    @Test("Finalized timer and sessions persist after a real disk reopen")
    func finalizedTimerDiskReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MaruneExecutionFinalized-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = directory.appendingPathComponent("Marune.store")
        let recordID = try await writeFinalizedTimer(to: storeURL)
        let record = try await readFinalizedTimer(from: storeURL, recordID: recordID)
        #expect(record.executionState == .completed)
        #expect(record.actualDurationSeconds == 45)
        #expect(record.sessions.count == 1)
        #expect(record.sessions[0].durationSeconds == 45)
        #expect(record.sessions[0].endedAt != nil)
    }

    @Test("Execution corruption detects source-session, duration, and finalized-open mismatches")
    func executionCorruption() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let start = ScheduleTestSupport.baseDate

        let manual = ExecutionRecord(
            executionState: .completed,
            source: .manualDuration,
            scheduledBlockIDSnapshot: UUID(),
            actualDurationSeconds: 10,
            titleSnapshot: "수동 손상",
            plannedStartSnapshot: start,
            plannedEndSnapshot: start.addingTimeInterval(3_600),
            finalizedAt: start,
            createdAt: start
        )
        let fakeSession = ExecutionSession(
            startedAt: start,
            endedAt: start.addingTimeInterval(10),
            durationSeconds: 10,
            source: .exactTimer,
            deviceID: "phone",
            record: manual,
            createdAt: start
        )
        let mismatch = ExecutionRecord(
            executionState: .completed,
            source: .exactTimer,
            scheduledBlockIDSnapshot: UUID(),
            actualStart: start,
            actualEnd: start.addingTimeInterval(10),
            actualDurationSeconds: 9,
            titleSnapshot: "합계 손상",
            plannedStartSnapshot: start,
            plannedEndSnapshot: start.addingTimeInterval(3_600),
            finalizedAt: start.addingTimeInterval(10),
            createdAt: start
        )
        let closed = ExecutionSession(
            startedAt: start,
            endedAt: start.addingTimeInterval(10),
            durationSeconds: 10,
            source: .exactTimer,
            deviceID: "other",
            record: mismatch,
            createdAt: start
        )
        let finalizedOpen = ExecutionRecord(
            executionState: .completed,
            source: .exactTimer,
            scheduledBlockIDSnapshot: UUID(),
            actualStart: start,
            actualDurationSeconds: 0,
            titleSnapshot: "열림 손상",
            plannedStartSnapshot: start,
            plannedEndSnapshot: start.addingTimeInterval(3_600),
            finalizedAt: start.addingTimeInterval(10),
            createdAt: start
        )
        let open = ExecutionSession(
            startedAt: start,
            source: .exactTimer,
            deviceID: "third",
            record: finalizedOpen,
            createdAt: start
        )
        for model in [manual, mismatch, finalizedOpen] {
            context.insert(model)
        }
        for session in [fakeSession, closed, open] {
            context.insert(session)
        }
        try context.save()

        let service = ExecutionLoggingService(
            store: ScheduleStoreActor(modelContainer: persistence.container)
        )
        await expectExecutionError(.nonTimerRecordHasSessions(manual.id)) {
            _ = try await service.fetchExecutionRecord(id: manual.id)
        }
        await expectExecutionError(.executionDurationIsCorrupted(mismatch.id)) {
            _ = try await service.fetchExecutionRecord(id: mismatch.id)
        }
        await expectExecutionError(.finalizedRecordHasOpenSession(finalizedOpen.id)) {
            _ = try await service.fetchExecutionRecord(id: finalizedOpen.id)
        }
    }

    @Test("Injected execution save failures roll back start, pause, finalize, and manual log")
    func executionSaveFailureRollback() async throws {
        try await verifyStartRollback()
        try await verifyPauseRollback()
        try await verifyFinalizeRollback()
        try await verifyManualRollback()
    }

    private func verifyStartRollback() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let normal = ExecutionTestSupport.makeService(persistence)
        let block = try await normal.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "시작 rollback")
        )
        let failing = ExecutionTestSupport.makeService(
            persistence,
            beforeSave: { throw InjectedExecutionSaveFailure() }
        )
        await expectExecutionError(.persistenceFailure) {
            _ = try await failing.service.startTimer(
                blockID: block.id,
                expectedBlockUpdatedAt: block.updatedAt,
                deviceID: "phone"
            )
        }
        let verifier = ExecutionTestSupport.makeService(persistence)
        #expect(try await verifier.service.fetchCurrentExecution(forBlockID: block.id) == nil)
    }

    private func verifyPauseRollback() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let normal = ExecutionTestSupport.makeService(persistence)
        let block = try await normal.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "일시정지 rollback")
        )
        let started = try await normal.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "phone",
            at: ScheduleTestSupport.baseDate
        )
        let failing = ExecutionTestSupport.makeService(
            persistence,
            beforeSave: { throw InjectedExecutionSaveFailure() }
        )
        await expectExecutionError(.persistenceFailure) {
            _ = try await failing.service.pauseTimer(
                recordID: started.id,
                expectedRecordUpdatedAt: started.updatedAt,
                at: ScheduleTestSupport.baseDate.addingTimeInterval(10)
            )
        }
        let verifier = ExecutionTestSupport.makeService(persistence)
        let record = try await verifier.service.fetchExecutionRecord(id: started.id)
        #expect(record.actualDurationSeconds == 0)
        #expect(record.sessions[0].endedAt == nil)
    }

    private func verifyFinalizeRollback() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let normal = ExecutionTestSupport.makeService(persistence)
        let block = try await normal.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "완료 rollback")
        )
        let started = try await normal.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "phone",
            at: ScheduleTestSupport.baseDate
        )
        let failing = ExecutionTestSupport.makeService(
            persistence,
            beforeSave: { throw InjectedExecutionSaveFailure() }
        )
        await expectExecutionError(.persistenceFailure) {
            _ = try await failing.service.finalizeTimer(
                recordID: started.id,
                expectedRecordUpdatedAt: started.updatedAt,
                finalState: .completed,
                at: ScheduleTestSupport.baseDate.addingTimeInterval(10)
            )
        }
        let verifier = ExecutionTestSupport.makeService(persistence)
        let record = try await verifier.service.fetchExecutionRecord(id: started.id)
        #expect(record.executionState == .inProgress)
        #expect(record.finalizedAt == nil)
        #expect(record.sessions[0].endedAt == nil)
    }

    private func verifyManualRollback() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let normal = ExecutionTestSupport.makeService(persistence)
        let block = try await normal.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "수동 rollback")
        )
        let failing = ExecutionTestSupport.makeService(
            persistence,
            beforeSave: { throw InjectedExecutionSaveFailure() }
        )
        await expectExecutionError(.persistenceFailure) {
            _ = try await failing.service.logManualExecution(
                draft: ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: 10,
                    state: .completed
                ),
                expectedBlockUpdatedAt: block.updatedAt
            )
        }
        let verifier = ExecutionTestSupport.makeService(persistence)
        #expect(try await verifier.service.fetchCurrentExecution(forBlockID: block.id) == nil)
    }

    private func writeFinalizedTimer(to storeURL: URL) async throws -> UUID {
        let persistence = try PersistenceController.temporaryDisk(at: storeURL)
        let pair = ExecutionTestSupport.makeService(persistence)
        let block = try await pair.actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "디스크 실행")
        )
        let started = try await pair.service.startTimer(
            blockID: block.id,
            expectedBlockUpdatedAt: block.updatedAt,
            deviceID: "disk-device",
            at: ScheduleTestSupport.baseDate
        )
        let finalized = try await pair.service.finalizeTimer(
            recordID: started.id,
            expectedRecordUpdatedAt: started.updatedAt,
            finalState: .completed,
            at: ScheduleTestSupport.baseDate.addingTimeInterval(45)
        )
        return finalized.id
    }

    private func readFinalizedTimer(
        from storeURL: URL,
        recordID: UUID
    ) async throws -> ExecutionRecordSnapshot {
        let reopened = try PersistenceController.temporaryDisk(at: storeURL)
        let service = ExecutionLoggingService(
            store: ScheduleStoreActor(modelContainer: reopened.container)
        )
        return try await service.fetchExecutionRecord(id: recordID)
    }
}
