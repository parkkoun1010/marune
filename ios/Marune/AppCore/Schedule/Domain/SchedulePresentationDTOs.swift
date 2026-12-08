import Foundation

struct ScheduleExecutionOverlaySnapshot: Equatable, Sendable {
    let blockID: UUID
    let record: ExecutionRecordSnapshot
}

struct ScheduleWindowSnapshot: Equatable, Sendable {
    let rangeStart: Date
    let rangeEnd: Date
    let timedBlocks: [ScheduleBlockSnapshot]
    let allDayBlocks: [ScheduleBlockSnapshot]
    let planningBlocks: [ScheduleBlockSnapshot]
    let executionOverlays: [ScheduleExecutionOverlaySnapshot]

    var blockCount: Int {
        timedBlocks.count + allDayBlocks.count
    }
}
