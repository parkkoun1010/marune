import Foundation
import SwiftData

/// What `copyScheduleEntries` wrote.
struct CalendarCopyReceipt: Equatable, Sendable {
    /// The blocks written, in the order of their entries.
    let scheduledBlockIDs: [UUID]
    /// Entries left out because the store held their origin key when the copy ran.
    let alreadyCopied: Int
}

extension ScheduleStoreActor {
    /// The origin key of every copy the store holds, for `CalendarCopyPlanner`.
    func importOriginKeys() throws -> Set<String> {
        Set(try modelContext.fetch(FetchDescriptor<ImportOrigin>()).map(\.originKey))
    }

    /// Writes a copy's entries as `CalendarCopyPlanner` returned them, the summary the user approved,
    /// in one save (DECISIONS 2026-12-01): an 일정 as + › 일정 makes one but without its overlap check,
    /// which would refuse overlapping events, a 메모 as Marune keeps one, and one `ImportOrigin` for each
    /// block. An entry whose origin key the store holds by now is left out, so nothing is copied twice.
    /// Any failure writes nothing.
    func copyScheduleEntries(_ entries: [CalendarCopyEntry], at date: Date) throws -> CalendarCopyReceipt {
        do {
            var copied = try importOriginKeys()
            let trustBaseline = try planningTrustSourceBaseline()
            var areas: [UUID: LifeArea] = [:]
            var sortOrders: [UUID: Int] = [:]
            var blocks: [ScheduledBlock] = []
            for entry in entries {
                guard copied.insert(entry.originKey).inserted else { continue }
                let block: ScheduledBlock
                switch entry.shape {
                case .scheduleEntry(let schedule):
                    block = try insertCopiedScheduleEntry(
                        entry,
                        schedule: schedule,
                        areas: &areas,
                        sortOrders: &sortOrders,
                        at: date
                    )
                case .memo(let dates):
                    block = try insertCopiedMemo(entry, dates: dates, at: date)
                }
                modelContext.insert(ImportOrigin(
                    originKey: entry.originKey,
                    scheduledBlockID: block.id,
                    createdAt: date
                ))
                blocks.append(block)
            }
            let receipt = CalendarCopyReceipt(
                scheduledBlockIDs: blocks.map(\.id),
                alreadyCopied: entries.count - blocks.count
            )
            guard !blocks.isEmpty else { return receipt }
            try directAddSaveOrRollback(trustBaseline: trustBaseline, blocks: blocks, occurredAt: date)
            return receipt
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        }
    }

    /// An 일정 as `createDirectScheduledWorkItemAfterValidation` makes one: a task in the 카테고리, its
    /// block, and the block's detail, all three created at `date`, which is what makes the task read as
    /// an 일정 (`WorkItem.isScheduleEntry`). Each 카테고리 and the order after its tasks are read once;
    /// the order then counts up, since every read of it fetches all tasks.
    private func insertCopiedScheduleEntry(
        _ entry: CalendarCopyEntry,
        schedule: DirectScheduleWriteValues,
        areas: inout [UUID: LifeArea],
        sortOrders: inout [UUID: Int],
        at date: Date
    ) throws -> ScheduledBlock {
        let placement = WorkItemPlacement.standalone(lifeAreaID: entry.lifeAreaID)
        let values = try validatedWorkItemValues(WorkItemWriteValues(
            title: entry.title,
            notes: nil,
            status: .notStarted,
            estimatedMinutes: Int(schedule.plannedEnd.timeIntervalSince(schedule.plannedStart) / 60),
            isCritical: false,
            deadline: .none,
            placement: placement
        ))
        let lifeArea: LifeArea
        if let known = areas[entry.lifeAreaID] {
            lifeArea = known
        } else {
            guard let area = try workItemRelationships(placement).lifeArea else {
                throw DomainValidationError.workItemLifeAreaRequired
            }
            lifeArea = area
            areas[entry.lifeAreaID] = area
            sortOrders[entry.lifeAreaID] = try nextWorkItemSortOrder(for: placement)
        }
        let sortOrder = sortOrders[entry.lifeAreaID, default: 0]
        sortOrders[entry.lifeAreaID] = sortOrder + 1
        let item = WorkItem(
            title: values.title,
            notes: values.notes,
            status: values.status,
            estimatedMinutes: values.estimatedMinutes,
            isCritical: values.isCritical,
            sortOrder: sortOrder,
            deadline: values.deadline,
            standaloneLifeArea: lifeArea,
            createdAt: date
        )
        _ = try WorkItemDomainValidator.validate(item)
        let (block, detail) = try makeDirectWorkItemBlock(item: item, schedule: schedule, at: date)
        block.location = entry.location
        modelContext.insert(item)
        modelContext.insert(block)
        modelContext.insert(detail)
        lifeArea.updatedAt = date
        return block
    }

    /// A 메모 as Marune keeps one (`isMaruneMemo`), the block + › 메모 makes, with no detail.
    private func insertCopiedMemo(
        _ entry: CalendarCopyEntry,
        dates: MemoDateRange,
        at date: Date
    ) throws -> ScheduledBlock {
        let values = try validatedGeneralValues(
            ScheduleBlockDraft(
                memoTitled: entry.title,
                location: entry.location,
                dates: dates,
                lifeAreaID: entry.lifeAreaID
            ),
            kind: .maruneFixed,
            defaults: KindDefaults(constraint: .hard, availability: .free, isUserLocked: false)
        )
        let block = makeBlock(
            id: UUID(),
            title: values.title,
            notes: values.notes,
            location: values.location,
            kind: .maruneFixed,
            timing: values.timing,
            availability: values.availability,
            constraint: values.constraint,
            isUserLocked: values.isUserLocked,
            blocksPlanning: values.blocksPlanning,
            lifeArea: values.lifeArea,
            activityCategory: values.activityCategory,
            at: date
        )
        modelContext.insert(block)
        return block
    }
}
