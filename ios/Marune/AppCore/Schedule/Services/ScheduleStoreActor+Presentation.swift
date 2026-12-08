import Foundation
import SwiftData

extension ScheduleStoreActor {
    func fetchDaySchedule(
        query: ScheduleQuery
    ) throws -> ScheduleWindowSnapshot {
        try makeScheduleWindow(query: query)
    }

    func fetchWeekSchedule(
        query: ScheduleQuery
    ) throws -> ScheduleWindowSnapshot {
        try makeScheduleWindow(query: query)
    }

    func fetchMonthSchedule(
        query: ScheduleQuery
    ) throws -> ScheduleWindowSnapshot {
        try makeScheduleWindow(query: query)
    }

    func fetchAllDayBlocks(
        query: ScheduleQuery
    ) throws -> [ScheduleBlockSnapshot] {
        try fetchBlocks(query: query).filter(ScheduleDateSemanticClassifier.isDateSemantic)
    }

    func fetchPlanningBlocks(
        query: ScheduleQuery
    ) throws -> [ScheduleBlockSnapshot] {
        try fetchBlocks(query: query).filter(\.blocksPlanning)
    }

    func fetchExecutionOverlay(
        query: ScheduleQuery
    ) throws -> [ScheduleExecutionOverlaySnapshot] {
        try executionOverlays(for: fetchBlocks(query: query))
    }

    private func makeScheduleWindow(
        query: ScheduleQuery
    ) throws -> ScheduleWindowSnapshot {
        let blocks = try fetchBlocks(query: query)
        let dateSemantic = blocks.filter(ScheduleDateSemanticClassifier.isDateSemantic)
        return ScheduleWindowSnapshot(
            rangeStart: query.start,
            rangeEnd: query.end,
            timedBlocks: blocks.filter {
                !ScheduleDateSemanticClassifier.isDateSemantic($0)
            },
            allDayBlocks: dateSemantic,
            planningBlocks: blocks.filter(\.blocksPlanning),
            executionOverlays: try executionOverlays(for: blocks)
        )
    }

    private func executionOverlays(
        for blocks: [ScheduleBlockSnapshot]
    ) throws -> [ScheduleExecutionOverlaySnapshot] {
        // One read for all of them: one for each block took longer than the blocks' own read over the
        // two years Today's search reads (2026-12-03).
        let blockIDs: [UUID?] = blocks.map(\.id)
        var descriptor = FetchDescriptor<ExecutionRecord>(
            predicate: #Predicate {
                $0.voidedAt == nil && blockIDs.contains($0.scheduledBlockIDSnapshot)
            }
        )
        descriptor.relationshipKeyPathsForPrefetching = [\.sessions]
        let records = Dictionary(
            grouping: try modelContext.fetch(descriptor),
            by: \.scheduledBlockIDSnapshot
        )
        return try blocks.compactMap { block in
            guard let current = records[block.id], let record = current.first else {
                return nil
            }
            guard current.count == 1 else {
                throw ExecutionServiceError.multipleCurrentExecutionRecords(block.id)
            }
            return ScheduleExecutionOverlaySnapshot(
                blockID: block.id,
                record: try executionSnapshot(for: record)
            )
        }
    }
}
