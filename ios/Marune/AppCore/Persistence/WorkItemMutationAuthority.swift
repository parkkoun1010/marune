import Foundation
import SwiftData

enum WorkItemPlacement: Equatable, Sendable {
    case project(projectID: UUID)
    case standalone(lifeAreaID: UUID)
}

struct WorkItemWriteValues: Equatable, Sendable {
    let title: String
    let notes: String?
    let status: WorkItemStatus
    let estimatedMinutes: Int?
    let isCritical: Bool
    let deadline: WorkItemDeadline
    let placement: WorkItemPlacement
}

extension ScheduleStoreActor {
    /// `standaloneActivityCategoryID` is a task's 세부 카테고리; a project step has none of its own.
    func createWorkItem(
        values: WorkItemWriteValues,
        standaloneActivityCategoryID: UUID? = nil,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let normalized = try validatedWorkItemValues(values)
        let relationships = try workItemRelationships(normalized.placement)
        let category: ActivityCategory?
        if let lifeArea = relationships.lifeArea {
            category = try planningItemActivityCategory(
                id: standaloneActivityCategoryID,
                current: nil,
                lifeArea: lifeArea
            )
        } else {
            guard standaloneActivityCategoryID == nil else {
                throw WorkItemDomainError.invalidActivityCategory
            }
            category = nil
        }
        let trustBaseline = try planningTrustSourceBaseline()
        let item = WorkItem(
            title: normalized.title,
            notes: normalized.notes,
            status: normalized.status,
            estimatedMinutes: normalized.estimatedMinutes,
            isCritical: normalized.isCritical,
            sortOrder: try nextWorkItemSortOrder(for: normalized.placement),
            completedAt: normalized.status == .completed ? date : nil,
            deadline: normalized.deadline,
            project: relationships.project,
            standaloneLifeArea: relationships.lifeArea,
            standaloneActivityCategory: category,
            createdAt: date
        )
        _ = try WorkItemDomainValidator.validate(item)
        modelContext.insert(item)
        relationships.project?.updatedAt = date
        relationships.lifeArea?.updatedAt = date
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return PlanningWriteReceipt(id: item.id, updatedAt: item.updatedAt)
    }

    func updateWorkItem(
        id: UUID,
        expectedUpdatedAt: Date,
        values: WorkItemWriteValues,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let item = try workItem(id: id)
        try requireWorkItemVersion(item, expected: expectedUpdatedAt)
        let oldPlacement = try validatedPlacement(of: item)
        let normalized = try validatedWorkItemValues(values)
        let relationships = try workItemRelationships(normalized.placement)
        let samePlacement = oldPlacement == normalized.placement
        let normalizedCompletedAt = normalized.status == .completed
            ? (item.status == .completed ? item.completedAt : date)
            : nil
        guard item.title != normalized.title
                || item.notes != normalized.notes
                || item.status != normalized.status
                || item.estimatedMinutes != normalized.estimatedMinutes
                || item.isCritical != normalized.isCritical
                || item.deadline != normalized.deadline
                || !samePlacement else {
            return PlanningWriteReceipt(id: item.id, updatedAt: item.updatedAt)
        }

        let trustBaseline = try planningTrustSourceBaseline()
        let oldProject = item.project
        let oldLifeArea = item.standaloneLifeArea
        if !samePlacement {
            let oldSiblings = try workItems(for: oldPlacement).filter { $0.id != item.id }
            item.project = relationships.project
            item.standaloneLifeArea = relationships.lifeArea
            // A 세부 카테고리 belongs to the old placement's 카테고리.
            item.standaloneActivityCategory = nil
            item.sortOrder = try nextWorkItemSortOrder(for: normalized.placement)
            normalizeWorkItems(oldSiblings, at: date)
        }
        let renames = item.title != normalized.title
        item.title = normalized.title
        item.notes = normalized.notes
        item.status = normalized.status
        item.estimatedMinutes = normalized.estimatedMinutes
        item.isCritical = normalized.isCritical
        item.completedAt = normalizedCompletedAt
        item.deadline = normalized.deadline
        item.updatedAt = date
        _ = try WorkItemDomainValidator.validate(item)
        oldProject?.updatedAt = date
        oldLifeArea?.updatedAt = date
        relationships.project?.updatedAt = date
        relationships.lifeArea?.updatedAt = date
        if renames {
            planningRenameBlocks(of: item, at: date)
        }
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return PlanningWriteReceipt(id: item.id, updatedAt: item.updatedAt)
    }

    func reparentWorkItem(
        id: UUID,
        expectedUpdatedAt: Date,
        to placement: WorkItemPlacement,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let item = try workItem(id: id)
        try requireWorkItemVersion(item, expected: expectedUpdatedAt)
        let currentPlacement = try validatedPlacement(of: item)
        guard currentPlacement != placement else {
            return PlanningWriteReceipt(id: item.id, updatedAt: item.updatedAt)
        }
        return try updateWorkItem(
            id: id,
            expectedUpdatedAt: expectedUpdatedAt,
            values: WorkItemWriteValues(
                title: item.title,
                notes: item.notes,
                status: item.status,
                estimatedMinutes: item.estimatedMinutes,
                isCritical: item.isCritical,
                deadline: item.deadline,
                placement: placement
            ),
            at: date
        )
    }

    func setWorkItemStatus(
        id: UUID,
        expectedUpdatedAt: Date,
        status: WorkItemStatus,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let item = try workItem(id: id)
        try requireWorkItemVersion(item, expected: expectedUpdatedAt)
        let placement = try validatedPlacement(of: item)
        if status != .completed && status != .excluded {
            _ = try workItemRelationships(placement)
        }
        guard item.status != status else {
            return PlanningWriteReceipt(id: item.id, updatedAt: item.updatedAt)
        }
        let trustBaseline = try planningTrustSourceBaseline()
        item.status = status
        item.completedAt = status == .completed ? date : nil
        item.updatedAt = date
        item.project?.updatedAt = date
        item.standaloneLifeArea?.updatedAt = date
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return PlanningWriteReceipt(id: item.id, updatedAt: item.updatedAt)
    }

    /// Moves a standalone task to another 카테고리. The task goes to the end of that 카테고리's tasks
    /// and the ones it left close the gap, as in `updateWorkItem`. Its 세부 카테고리 belongs to the old
    /// 카테고리, so it is cleared. Every block of the task, before and after now, takes the new
    /// 카테고리 and no 세부 카테고리 in the same save. Nothing else of those blocks moves.
    func setWorkItemLifeArea(
        id: UUID,
        expectedUpdatedAt: Date,
        lifeAreaID: UUID,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let item = try workItem(id: id)
        try requireWorkItemVersion(item, expected: expectedUpdatedAt)
        guard case .standalone(let currentLifeAreaID) = try validatedPlacement(of: item) else {
            throw WorkItemDomainError.invalidOwnership
        }
        let relationships = try workItemRelationships(.standalone(lifeAreaID: lifeAreaID))
        guard currentLifeAreaID != lifeAreaID, let lifeArea = relationships.lifeArea else {
            return PlanningWriteReceipt(id: item.id, updatedAt: item.updatedAt)
        }
        let trustBaseline = try planningTrustSourceBaseline()
        let oldLifeArea = item.standaloneLifeArea
        let oldSiblings = try workItems(for: .standalone(lifeAreaID: currentLifeAreaID))
            .filter { $0.id != item.id }
        // Read while the task is still in its old 카테고리, so its own old order is not counted.
        let order = try nextWorkItemSortOrder(for: .standalone(lifeAreaID: lifeAreaID))
        item.standaloneLifeArea = lifeArea
        item.standaloneActivityCategory = nil
        item.sortOrder = order
        normalizeWorkItems(oldSiblings, at: date)
        item.updatedAt = date
        oldLifeArea?.updatedAt = date
        lifeArea.updatedAt = date
        planningMoveBlocks(
            planningBlocks(of: item),
            toLifeArea: lifeArea,
            activityCategory: nil,
            at: date
        )
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return PlanningWriteReceipt(id: item.id, updatedAt: item.updatedAt)
    }

    /// Gives a standalone task a 세부 카테고리 of its 카테고리, or none. A new one must be active. Every
    /// block of the task, before and after now, takes it in the same save; nothing else of those
    /// blocks moves. A project step is refused: it uses its project's.
    func setWorkItemActivityCategory(
        id: UUID,
        expectedUpdatedAt: Date,
        activityCategoryID: UUID?,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let item = try workItem(id: id)
        try requireWorkItemVersion(item, expected: expectedUpdatedAt)
        guard case .standalone(let lifeAreaID) = try validatedPlacement(of: item),
              let lifeArea = item.standaloneLifeArea, lifeArea.id == lifeAreaID else {
            throw WorkItemDomainError.invalidOwnership
        }
        guard item.standaloneActivityCategory?.id != activityCategoryID else {
            return PlanningWriteReceipt(id: item.id, updatedAt: item.updatedAt)
        }
        let category = try planningItemActivityCategory(
            id: activityCategoryID,
            current: item.standaloneActivityCategory,
            lifeArea: lifeArea
        )
        let trustBaseline = try planningTrustSourceBaseline()
        item.standaloneActivityCategory = category
        item.updatedAt = date
        planningMoveBlocks(
            planningBlocks(of: item),
            toLifeArea: lifeArea,
            activityCategory: category,
            at: date
        )
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return PlanningWriteReceipt(id: item.id, updatedAt: item.updatedAt)
    }

    func deleteWorkItem(
        id: UUID,
        expectedUpdatedAt: Date,
        at date: Date
    ) throws {
        let item = try workItem(id: id)
        try requireWorkItemVersion(item, expected: expectedUpdatedAt)
        let placement = try validatedPlacement(of: item)
        let remaining = try workItems(for: placement).filter { $0.id != id }
        let project = item.project
        let lifeArea = item.standaloneLifeArea
        let trustBaseline = try planningTrustSourceBaseline()
        modelContext.delete(item)
        normalizeWorkItems(remaining, at: date)
        project?.updatedAt = date
        lifeArea?.updatedAt = date
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
    }

    func validatedWorkItemValues(
        _ values: WorkItemWriteValues
    ) throws -> WorkItemWriteValues {
        let title = values.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            throw DomainValidationError.workItemTitleMustNotBeEmpty
        }
        if let estimate = values.estimatedMinutes, estimate <= 0 {
            throw DomainValidationError.workItemEstimatedMinutesMustBePositive(estimate)
        }
        guard values.deadline.isValidShape else {
            throw WorkItemDomainError.invalidDeadline
        }
        let notes = values.notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        return WorkItemWriteValues(
            title: title,
            notes: notes?.isEmpty == false ? notes : nil,
            status: values.status,
            estimatedMinutes: values.estimatedMinutes,
            isCritical: values.isCritical,
            deadline: values.deadline,
            placement: values.placement
        )
    }

    func workItemRelationships(
        _ placement: WorkItemPlacement
    ) throws -> (project: Project?, lifeArea: LifeArea?) {
        switch placement {
        case .project(let projectID):
            let projectID = projectID
            var descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == projectID })
            descriptor.fetchLimit = 2
            guard let project = try modelContext.fetch(descriptor).only else {
                throw DomainValidationError.cannotAssignWorkItemToArchivedProject
            }
            guard project.archivedAt == nil else {
                throw DomainValidationError.cannotAssignWorkItemToArchivedProject
            }
            guard project.lifeArea?.archivedAt == nil, project.lifeArea != nil else {
                throw DomainValidationError.workItemProjectLifeAreaRequired
            }
            return (project, nil)
        case .standalone(let lifeAreaID):
            let lifeAreaID = lifeAreaID
            var descriptor = FetchDescriptor<LifeArea>(predicate: #Predicate { $0.id == lifeAreaID })
            descriptor.fetchLimit = 2
            guard let area = try modelContext.fetch(descriptor).only else {
                throw DomainValidationError.workItemLifeAreaRequired
            }
            guard area.archivedAt == nil else {
                throw DomainValidationError.cannotAssignWorkItemToArchivedLifeArea
            }
            return (nil, area)
        }
    }

    func workItem(id: UUID) throws -> WorkItem {
        let id = id
        var descriptor = FetchDescriptor<WorkItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 2
        guard let item = try modelContext.fetch(descriptor).only else {
            throw DomainValidationError.workItemNotFound(id)
        }
        return item
    }

    private func requireWorkItemVersion(
        _ item: WorkItem,
        expected: Date
    ) throws {
        guard item.updatedAt == expected else {
            throw DomainValidationError.staleWorkItem(item.id)
        }
    }

    private func validatedPlacement(of item: WorkItem) throws -> WorkItemPlacement {
        guard WorkItemStatus(rawValue: item.statusRaw) != nil else {
            throw WorkItemDomainError.invalidCompletion
        }
        guard item.hasValidPersistedDeadline else {
            throw WorkItemDomainError.invalidDeadline
        }
        _ = try WorkItemDomainValidator.validate(item)
        switch (item.project?.id, item.standaloneLifeArea?.id) {
        case (.some(let projectID), .none):
            return .project(projectID: projectID)
        case (.none, .some(let lifeAreaID)):
            return .standalone(lifeAreaID: lifeAreaID)
        case (.some, .some), (.none, .none):
            throw WorkItemDomainError.invalidOwnership
        }
    }

    func nextWorkItemSortOrder(for placement: WorkItemPlacement) throws -> Int {
        (try workItems(for: placement).map(\.sortOrder).max() ?? -1) + 1
    }

    private func workItems(for placement: WorkItemPlacement) throws -> [WorkItem] {
        let all = try modelContext.fetch(FetchDescriptor<WorkItem>())
        switch placement {
        case .project(let projectID):
            return all.filter { $0.project?.id == projectID }
        case .standalone(let lifeAreaID):
            return all.filter { $0.project == nil && $0.standaloneLifeArea?.id == lifeAreaID }
        }
    }

    private func normalizeWorkItems(_ items: [WorkItem], at date: Date) {
        for (order, item) in items.sorted(by: {
            $0.sortOrder == $1.sortOrder
                ? $0.id.uuidString < $1.id.uuidString
                : $0.sortOrder < $1.sortOrder
        }).enumerated() where item.sortOrder != order {
            item.sortOrder = order
            item.updatedAt = date
        }
    }
}

private extension Array {
    var only: Element? { count == 1 ? self[0] : nil }
}
