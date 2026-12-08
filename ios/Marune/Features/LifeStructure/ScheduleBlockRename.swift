import Foundation
import SwiftData

/// Renames the task, 일정, or routine a block is for, from the block's detail (박건, 2026-11-27: "응,
/// 바로 고치게"). The name is its owner's, saved on the path the owner's own screen saves it with, and
/// that path gives every block of the owner the new name, past ones too. A 메모 Marune owns has no
/// owner, so its own name changes (2026-12-01). It sits here, with the category change, because the
/// calendar feature does not open SwiftData.
struct ScheduleBlockRenameHandler: Sendable {
    /// Whether the block's task or routine is stored, so its name is the one to change here, or the
    /// block is a 메모 Marune owns. A block whose item was deleted keeps the name it had.
    let canRename: @MainActor @Sendable (ScheduleBlockSnapshot) async throws -> Bool
    /// Gives the block's owner `name`, against the owner as it is stored right before the write, and
    /// returns the block as it is stored after it.
    let rename: @MainActor @Sendable (ScheduleBlockSnapshot, String, Date) async throws -> ScheduleBlockSnapshot

    init(scheduleStore: ScheduleStoreActor, calendar: Calendar) {
        let container = scheduleStore.modelContainer
        canRename = { block in
            let context = ModelContext(container)
            switch ScheduleBlockOwner(block) {
            case .workItem(let id):
                return try context.fetchCount(FetchDescriptor<WorkItem>(predicate: #Predicate { $0.id == id })) > 0
            case .routine(let id):
                return try context.fetchCount(FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })) > 0
            case nil:
                return block.isMaruneMemo
            }
        }
        rename = { block, name, date in
            switch ScheduleBlockOwner(block) {
            case .workItem(let id):
                // The title of the task's detail, on the task as the store has it now.
                guard let detail = try StandaloneWorkItemManagementReader(container: container)
                    .detail(for: id, now: date) else {
                    throw DomainValidationError.workItemNotFound(id)
                }
                try await WorkItemDetailWriter(owner: scheduleStore, calendar: calendar)
                    .apply(.title(name), to: detail, id: id, at: date)
            case .routine(let id):
                // The routine editor's save of the routine as it is stored, with the name typed.
                var descriptor = FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })
                descriptor.fetchLimit = 1
                guard let routine = try ModelContext(container).fetch(descriptor).first else {
                    throw ScheduleServiceError.routineNotFound(id)
                }
                guard routine.title != name else { break }
                _ = try await scheduleStore.updateRoutine(
                    id: id,
                    values: RoutineWriteValues(
                        editorSaveOf: routine,
                        title: name,
                        lifeAreaID: routine.lifeArea?.id,
                        activityCategoryID: routine.activityCategory?.id
                    ),
                    at: date
                )
            case nil:
                guard block.isMaruneMemo,
                      ScheduleValueValidator.normalizeOptionalText(name) != block.title else { return block }
                return try await scheduleStore.updateInternalBlock(
                    id: block.id,
                    expectedUpdatedAt: block.updatedAt,
                    draft: ScheduleBlockDraft(memo: block, title: name),
                    at: date
                )
            }
            return try await scheduleStore.fetchBlock(id: block.id)
        }
    }
}
