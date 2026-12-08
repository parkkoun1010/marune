import Foundation

struct ExecutionLoggingService: Sendable {
    private let store: ScheduleStoreActor

    init(store: ScheduleStoreActor) {
        self.store = store
    }

    func startTimer(
        blockID: UUID,
        expectedBlockUpdatedAt: Date,
        deviceID: String,
        at date: Date = Date()
    ) async throws -> ExecutionRecordSnapshot {
        try await store.startTimer(
            blockID: blockID,
            expectedBlockUpdatedAt: expectedBlockUpdatedAt,
            deviceID: deviceID,
            at: date
        )
    }

    func pauseTimer(
        recordID: UUID,
        expectedRecordUpdatedAt: Date,
        at date: Date = Date()
    ) async throws -> ExecutionRecordSnapshot {
        try await store.pauseTimer(
            recordID: recordID,
            expectedRecordUpdatedAt: expectedRecordUpdatedAt,
            at: date
        )
    }

    func resumeTimer(
        recordID: UUID,
        expectedRecordUpdatedAt: Date,
        deviceID: String,
        at date: Date = Date()
    ) async throws -> ExecutionRecordSnapshot {
        try await store.resumeTimer(
            recordID: recordID,
            expectedRecordUpdatedAt: expectedRecordUpdatedAt,
            deviceID: deviceID,
            at: date
        )
    }

    func finalizeTimer(
        recordID: UUID,
        expectedRecordUpdatedAt: Date,
        finalState: ExecutionState,
        at date: Date = Date()
    ) async throws -> ExecutionRecordSnapshot {
        try await store.finalizeTimer(
            recordID: recordID,
            expectedRecordUpdatedAt: expectedRecordUpdatedAt,
            finalState: finalState,
            at: date
        )
    }

    func logManualExecution(
        draft: ManualExecutionDraft,
        expectedBlockUpdatedAt: Date,
        at date: Date = Date()
    ) async throws -> ExecutionRecordSnapshot {
        try await store.logManualExecution(
            draft: draft,
            expectedBlockUpdatedAt: expectedBlockUpdatedAt,
            at: date
        )
    }

    func logPercentageExecution(
        draft: PercentageExecutionDraft,
        expectedBlockUpdatedAt: Date,
        at date: Date = Date()
    ) async throws -> ExecutionRecordSnapshot {
        try await store.logPercentageExecution(
            draft: draft,
            expectedBlockUpdatedAt: expectedBlockUpdatedAt,
            at: date
        )
    }

    func logImportedAttendance(
        draft: AttendanceExecutionDraft,
        expectedBlockUpdatedAt: Date,
        at date: Date = Date()
    ) async throws -> ExecutionRecordSnapshot {
        try await store.logImportedAttendance(
            draft: draft,
            expectedBlockUpdatedAt: expectedBlockUpdatedAt,
            at: date
        )
    }

    func replaceFinalizedExecution(
        recordID: UUID,
        expectedRecordUpdatedAt: Date,
        replacement: ExecutionReplacementDraft,
        at date: Date = Date()
    ) async throws -> ExecutionRecordSnapshot {
        try await store.replaceFinalizedExecution(
            recordID: recordID,
            expectedRecordUpdatedAt: expectedRecordUpdatedAt,
            replacement: replacement,
            at: date
        )
    }

    func clearFinalizedExecution(
        recordID: UUID,
        expectedRecordUpdatedAt: Date,
        at date: Date = Date()
    ) async throws {
        try await store.clearFinalizedExecution(
            recordID: recordID,
            expectedRecordUpdatedAt: expectedRecordUpdatedAt,
            at: date
        )
    }

    func fetchExecutionRecord(id: UUID) async throws -> ExecutionRecordSnapshot {
        try await store.fetchExecutionRecord(id: id)
    }

    func fetchCurrentExecution(
        forBlockID blockID: UUID
    ) async throws -> ExecutionRecordSnapshot? {
        try await store.fetchCurrentExecution(forBlockID: blockID)
    }

    func fetchExecutionRecords(
        forBlockID blockID: UUID,
        includeVoided: Bool
    ) async throws -> [ExecutionRecordSnapshot] {
        try await store.fetchExecutionRecords(
            forBlockID: blockID,
            includeVoided: includeVoided
        )
    }

    func fetchActiveTimer(
        deviceID: String,
        referenceDate: Date
    ) async throws -> ActiveTimerSnapshot? {
        try await store.fetchActiveTimer(
            deviceID: deviceID,
            referenceDate: referenceDate
        )
    }
}
