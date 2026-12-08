import Foundation
import SwiftData

/// What decides a block's 카테고리 and name (2026-11-27): the task or 일정 the block is time for, or the
/// routine it is an occurrence of. Every other block, such as an Apple Calendar event or a 보호 일정, has
/// none; a 메모 keeps a 카테고리 of its own (2026-12-01).
enum ScheduleBlockOwner: Equatable, Sendable {
    case workItem(UUID)
    case routine(UUID)

    init?(_ block: ScheduleBlockSnapshot) {
        if let id = block.projectWorkBlock?.projectStepIDSnapshot {
            self = .workItem(id)
        } else if let id = block.routineOccurrence?.routineIDSnapshot {
            self = .routine(id)
        } else {
            return nil
        }
    }
}

/// Changes a block's 카테고리 from its detail (2026-11-27). The change is its owner's, made on the path the
/// owner's own screen saves with, so every block of the owner, past ones too, follows it. It sits here,
/// with the task detail's reader and writer, because the calendar feature does not open SwiftData.
struct ScheduleBlockCategoryChangeHandler: Sendable {
    /// The active 카테고리, in the order 관리 › 카테고리 shows them, when the block has an owner that no
    /// project decides, as the store has it now; nil otherwise.
    let choices: @MainActor @Sendable (ScheduleBlockSnapshot) async throws -> [LifeAreaListEntry]?
    /// Moves the block's owner to the 카테고리, against the owner as it is stored right before the write,
    /// and returns the block as it is stored after it.
    let change: @MainActor @Sendable (ScheduleBlockSnapshot, UUID, Date) async throws -> ScheduleBlockSnapshot

    init(scheduleStore: ScheduleStoreActor, calendar: Calendar) {
        let container = scheduleStore.modelContainer
        choices = { block in
            // A 메모 has no owner: it takes a 카테고리 of its own (박건, 2026-12-01).
            guard let owner = ScheduleBlockOwner(block) else {
                guard ScheduleDateSemanticClassifier.isDateSemantic(block) else { return nil }
                return try await scheduleStore.fetchLifeAreaList().filter { !$0.isArchived }
            }
            let context = ModelContext(container)
            switch owner {
            case .workItem(let id):
                var descriptor = FetchDescriptor<WorkItem>(predicate: #Predicate { $0.id == id })
                descriptor.fetchLimit = 1
                guard let item = try context.fetch(descriptor).first, item.project == nil else { return nil }
            case .routine(let id):
                var descriptor = FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })
                descriptor.fetchLimit = 1
                guard let routine = try context.fetch(descriptor).first, routine.projectID == nil else {
                    return nil
                }
            }
            return try await scheduleStore.fetchLifeAreaList().filter { !$0.isArchived }
        }
        change = { block, lifeAreaID, date in
            guard let owner = ScheduleBlockOwner(block) else {
                guard ScheduleDateSemanticClassifier.isDateSemantic(block) else { return block }
                return try await scheduleStore.setMemoCategory(
                    id: block.id,
                    lifeAreaID: lifeAreaID,
                    expectedUpdatedAt: block.updatedAt,
                    at: date
                )
            }
            switch owner {
            case .workItem(let id):
                // The task detail's 카테고리 menu, on the task as the store has it now.
                guard let detail = try StandaloneWorkItemManagementReader(container: container)
                    .detail(for: id, now: date) else {
                    throw DomainValidationError.workItemNotFound(id)
                }
                try await WorkItemDetailWriter(owner: scheduleStore, calendar: calendar)
                    .apply(.lifeArea(lifeAreaID), to: detail, id: id, at: date)
            case .routine(let id):
                // The routine editor's save of the routine as it is stored, with the 카테고리 picked and no
                // 세부 카테고리, which belongs to the one it leaves.
                var descriptor = FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })
                descriptor.fetchLimit = 1
                guard let routine = try ModelContext(container).fetch(descriptor).first else {
                    throw ScheduleServiceError.routineNotFound(id)
                }
                guard routine.lifeArea?.id != lifeAreaID else { break }
                _ = try await scheduleStore.updateRoutine(
                    id: id,
                    values: RoutineWriteValues(
                        editorSaveOf: routine,
                        title: routine.title,
                        lifeAreaID: lifeAreaID,
                        activityCategoryID: nil
                    ),
                    at: date
                )
            }
            return try await scheduleStore.fetchBlock(id: block.id)
        }
    }
}

extension RoutineWriteValues {
    /// What the routine editor saves for `routine` as it is stored, with the name and the 카테고리 given:
    /// the rest as stored, and the shorter lengths as the editor stores them with its one length.
    init(editorSaveOf routine: Routine, title: String, lifeAreaID: UUID?, activityCategoryID: UUID?) {
        let shorter = routine.normalMinutes.map {
            Self.storedShorterLengths(normal: $0, reduced: routine.reducedMinutes, minimum: routine.minimumMinutes)
        }
        self.init(
            title: title,
            notes: routine.notes,
            paceState: routine.paceState,
            normalMinutes: routine.normalMinutes,
            reducedMinutes: shorter?.reduced,
            minimumMinutes: shorter?.minimum,
            targetOccurrencesPerWeek: routine.targetOccurrencesPerWeek,
            lifeAreaID: lifeAreaID,
            activityCategoryID: activityCategoryID,
            projectID: routine.projectID
        )
    }
}
