import Foundation
import SwiftData

extension ScheduleStoreActor {
    /// The blocks that an alert may be for, or that one was for until lately: each that has not been
    /// over for two days, whatever its state. The two days are for a 메모, whose date comes later in a
    /// zone west of where it was made. Only what alerts need is read, and nothing is checked, so one
    /// damaged block costs no other its alert.
    func fetchScheduleAlertBlocks(now: Date) throws -> [ScheduleAlertBlock] {
        let earliestEnd = now.addingTimeInterval(-2 * 24 * 3_600)
        var descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate { $0.plannedEnd > earliestEnd }
        )
        descriptor.relationshipKeyPathsForPrefetching = [\.executionRecords]
        return try modelContext.fetch(descriptor).map { block in
            ScheduleAlertBlock(
                id: block.id,
                title: block.title,
                location: block.location,
                kind: block.kind,
                approvalSource: block.approvalSource,
                planState: block.planState,
                plannedStart: block.plannedStart,
                isAllDay: block.isAllDay,
                allDayStartDateKey: block.allDayStartDateKey,
                allDayEndDateKey: block.allDayEndDateKey,
                hasRecord: (block.executionRecords ?? []).contains { $0.voidedAt == nil }
            )
        }
    }
}
