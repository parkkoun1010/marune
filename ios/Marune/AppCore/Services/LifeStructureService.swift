import Foundation
import SwiftData

struct DefaultLifeAreaDraft: Identifiable, Sendable {
    let id: UUID
    let name: String
    let sortOrder: Int
    let symbolName: String
}

enum DefaultLifeAreaDrafts {
    static let all: [DefaultLifeAreaDraft] = [
        DefaultLifeAreaDraft(
            id: UUID(uuidString: "6EB7FC4B-EA33-45B8-9C84-86F0F00A0001")!,
            name: "창작",
            sortOrder: 0,
            symbolName: "paintpalette"
        ),
        DefaultLifeAreaDraft(
            id: UUID(uuidString: "6EB7FC4B-EA33-45B8-9C84-86F0F00A0002")!,
            name: "커리어·학업",
            sortOrder: 1,
            symbolName: "graduationcap"
        ),
        DefaultLifeAreaDraft(
            id: UUID(uuidString: "6EB7FC4B-EA33-45B8-9C84-86F0F00A0003")!,
            name: "건강",
            sortOrder: 2,
            symbolName: "heart"
        ),
        DefaultLifeAreaDraft(
            id: UUID(uuidString: "6EB7FC4B-EA33-45B8-9C84-86F0F00A0004")!,
            name: "생활",
            sortOrder: 3,
            symbolName: "house"
        ),
        DefaultLifeAreaDraft(
            id: UUID(uuidString: "6EB7FC4B-EA33-45B8-9C84-86F0F00A0005")!,
            name: "관계",
            sortOrder: 4,
            symbolName: "person.2"
        ),
        DefaultLifeAreaDraft(
            id: UUID(uuidString: "6EB7FC4B-EA33-45B8-9C84-86F0F00A0006")!,
            name: "휴식",
            sortOrder: 5,
            symbolName: "bed.double"
        ),
    ]
}

@MainActor
final class LifeStructureService {
    private let context: ModelContext
    private let operationalGate: OperationalRealityGate

    init(
        context: ModelContext,
        operationalGate: OperationalRealityGate = OperationalRealityGate()
    ) {
        self.context = context
        self.operationalGate = operationalGate
    }

    @discardableResult
    func seedDefaultLifeAreas(at date: Date = Date()) throws -> [LifeArea] {
        let existing = try fetchLifeAreas(scope: .all)
        let existingIDs = Set(existing.map(\.id))
        var activeColors = existing.filter { $0.archivedAt == nil }.map(\.colorHex)

        for draft in DefaultLifeAreaDrafts.all where !existingIDs.contains(draft.id) {
            let colorHex = LifeAreaColor.firstUnusedPreset(activeColorHexes: activeColors)?.hex
            activeColors.append(colorHex)
            context.insert(
                LifeArea(
                    id: draft.id,
                    name: draft.name,
                    sortOrder: draft.sortOrder,
                    symbolName: draft.symbolName,
                    createdAt: date,
                    colorHex: colorHex
                )
            )
        }

        if context.hasChanges {
            try persist()
        }

        let defaultIDs = Set(DefaultLifeAreaDrafts.all.map(\.id))
        return try fetchLifeAreas(scope: .all).filter { defaultIDs.contains($0.id) }
    }

    /// A new 카테고리 takes `color`, which the editor preselects and the user may change, or without
    /// one the first preset no active 카테고리 uses, and none when all eight are in use (2026-11-21).
    @discardableResult
    func createLifeArea(
        name: String,
        symbolName: String? = nil,
        color: LifeAreaColor? = nil,
        at date: Date = Date()
    ) throws -> LifeArea {
        let normalizedName = try normalizedLifeAreaName(name)
        let sortOrder = try nextActiveLifeAreaSortOrder()
        let lifeArea = LifeArea(
            name: normalizedName,
            sortOrder: sortOrder,
            symbolName: normalizedSymbolName(symbolName),
            createdAt: date,
            colorHex: try (color ?? firstUnusedPreset())?.hex
        )
        context.insert(lifeArea)
        try persist()
        return lifeArea
    }

    /// Changes the name and the icon and keeps the color.
    func updateLifeArea(
        _ lifeArea: LifeArea,
        name: String,
        symbolName: String?,
        at date: Date = Date()
    ) throws {
        try updateLifeArea(
            lifeArea,
            name: name,
            symbolName: symbolName,
            color: lifeArea.colorHex.flatMap(LifeAreaColor.init(hex:)),
            at: date
        )
    }

    /// `color` is the whole new value; the editor passes the one it shows. A change of the color
    /// alone leaves `updatedAt` as it was and records nothing, as a 보호 일정's 카테고리 does
    /// (2026-11-20). The color only draws the 카테고리: planning reads a 카테고리's id and sort order
    /// and never its color, and the deletion check, which reads `updatedAt`, stays valid.
    func updateLifeArea(
        _ lifeArea: LifeArea,
        name: String,
        symbolName: String?,
        color: LifeAreaColor?,
        at date: Date = Date()
    ) throws {
        let normalizedName = try normalizedLifeAreaName(name)
        let normalizedSymbol = normalizedSymbolName(symbolName)

        lifeArea.colorHex = color?.hex
        if lifeArea.name != normalizedName || lifeArea.symbolName != normalizedSymbol {
            lifeArea.name = normalizedName
            lifeArea.symbolName = normalizedSymbol
            lifeArea.updatedAt = date
        }
        try saveOrRollback()
    }

    func archiveLifeArea(_ lifeArea: LifeArea, at date: Date = Date()) throws {
        let activeCategories = (lifeArea.categories ?? []).count { $0.archivedAt == nil }
        let activeProjects = try freshProjects(lifeAreaID: lifeArea.id)
            .count { $0.archivedAt == nil }
        let activeRoutines = try freshRoutines(lifeAreaID: lifeArea.id)
            .count { $0.archivedAt == nil }
        let activeStandaloneWorkItems = try context.fetch(FetchDescriptor<WorkItem>())
            .count {
                $0.project == nil
                    && $0.standaloneLifeArea?.id == lifeArea.id
                    && $0.status.isRemaining
            }

        guard activeCategories == 0,
              activeProjects == 0,
              activeRoutines == 0,
              activeStandaloneWorkItems == 0 else {
            throw DomainValidationError.lifeAreaArchiveBlocked(
                activeCategories: activeCategories,
                activeProjects: activeProjects,
                activeRoutines: activeRoutines,
                activeStandaloneWorkItems: activeStandaloneWorkItems
            )
        }

        let remainingActiveAreas = try fetchLifeAreas(scope: .activeOnly)
            .filter { $0.id != lifeArea.id }
        lifeArea.archivedAt = date
        lifeArea.updatedAt = date
        normalizeLifeAreaSortOrders(remainingActiveAreas, at: date)
        try saveOrRollback()
    }

    func restoreLifeArea(_ lifeArea: LifeArea, at date: Date = Date()) throws {
        guard lifeArea.archivedAt != nil else {
            return
        }

        let sortOrder = try nextActiveLifeAreaSortOrder()
        // It keeps the color it had; one with none takes the first preset free now (2026-11-21).
        if lifeArea.colorHex == nil {
            lifeArea.colorHex = try firstUnusedPreset()?.hex
        }
        lifeArea.archivedAt = nil
        lifeArea.sortOrder = sortOrder
        lifeArea.updatedAt = date
        try saveOrRollback()
    }

    func permanentlyDeleteLifeArea(_ lifeArea: LifeArea) throws {
        guard lifeArea.archivedAt != nil else {
            throw DomainValidationError.lifeAreaPermanentDeleteRequiresArchive
        }
        let id = lifeArea.id
        let hasLinkedCategories = try context.fetch(FetchDescriptor<ActivityCategory>())
            .contains { $0.lifeArea?.id == id }
        let hasLinkedProjects = try context.fetch(FetchDescriptor<Project>())
            .contains { $0.lifeArea?.id == id }
        let hasLinkedRoutines = try context.fetch(FetchDescriptor<Routine>())
            .contains { $0.lifeArea?.id == id }
        let hasLinkedStandaloneWorkItems = try context.fetch(FetchDescriptor<WorkItem>())
            .contains { $0.project == nil && $0.standaloneLifeArea?.id == id }
        let hasLinkedBlocks = try context.fetch(FetchDescriptor<ScheduledBlock>())
            .contains { $0.lifeArea?.id == id }
        let sourceKind = ConfirmedPlanningIntentSourceKind.lifeArea.rawValue
        let hasLinkedIntents = try context.fetch(FetchDescriptor<ConfirmedPlanningIntent>())
            .contains { $0.sourceKindRaw == sourceKind && $0.sourceStableID == id }
        guard !hasLinkedCategories, !hasLinkedProjects, !hasLinkedRoutines,
              !hasLinkedStandaloneWorkItems,
              !hasLinkedBlocks, !hasLinkedIntents else {
            throw DomainValidationError.lifeAreaDeletionRequiresResolution
        }
        // 보호 일정 never hold a delete back: they lose the 카테고리 in the same save (2026-11-20).
        for item in try context.fetch(FetchDescriptor<RecurringTimePattern>()) where item.lifeAreaID == id {
            item.lifeAreaID = nil
        }
        context.delete(lifeArea)
        try persist()
    }

    func fetchLifeAreas(scope: ArchiveScope) throws -> [LifeArea] {
        let sortBy = [
            SortDescriptor(\LifeArea.sortOrder),
            SortDescriptor(\LifeArea.createdAt),
        ]

        switch scope {
        case .activeOnly:
            return try context.fetch(
                FetchDescriptor(
                    predicate: #Predicate<LifeArea> { $0.archivedAt == nil },
                    sortBy: sortBy
                )
            )
        case .archivedOnly:
            return try context.fetch(
                FetchDescriptor(
                    predicate: #Predicate<LifeArea> { $0.archivedAt != nil },
                    sortBy: sortBy
                )
            )
        case .all:
            return try context.fetch(FetchDescriptor(sortBy: sortBy))
        }
    }

    func reorderLifeAreas(
        _ orderedAreas: [LifeArea],
        at date: Date = Date()
    ) throws {
        let ids = orderedAreas.map(\.id)
        guard Set(ids).count == ids.count else {
            throw DomainValidationError.lifeAreaReorderContainsDuplicateID
        }

        let archiveStates = Set(orderedAreas.map { $0.archivedAt == nil })
        guard archiveStates.count <= 1 else {
            throw DomainValidationError.lifeAreaReorderMixesArchiveStates
        }

        let currentActiveAreas = try fetchLifeAreas(scope: .activeOnly)
        guard orderedAreas.allSatisfy({ $0.archivedAt == nil }),
              Set(ids) == Set(currentActiveAreas.map(\.id)) else {
            throw DomainValidationError.lifeAreaReorderMustContainEntireActiveList
        }

        var changed = false
        for (sortOrder, lifeArea) in orderedAreas.enumerated() where lifeArea.sortOrder != sortOrder {
            lifeArea.sortOrder = sortOrder
            lifeArea.updatedAt = date
            changed = true
        }

        guard changed else {
            return
        }

        do {
            try persist()
        } catch {
            context.rollback()
            throw error
        }
    }

    @discardableResult
    func createInitialLifeAreas(
        from drafts: [LifeAreaSetupDraft],
        at date: Date = Date()
    ) throws -> [LifeArea] {
        let draftIDs = drafts.map(\.id)
        guard Set(draftIDs).count == draftIDs.count else {
            throw DomainValidationError.lifeAreaSetupContainsDuplicateID
        }

        let selectedDrafts = drafts
            .filter(\.isIncluded)
            .sorted(by: LifeAreaSetupDraft.creationOrder)
        guard !selectedDrafts.isEmpty else {
            throw DomainValidationError.lifeAreaSetupRequiresAtLeastOneArea
        }

        let validatedDrafts = try selectedDrafts.map { draft in
            (
                draft: draft,
                name: try normalizedLifeAreaName(draft.name),
                symbolName: normalizedSymbolName(draft.symbolName)
            )
        }

        let existing = try fetchLifeAreas(scope: .all)
        let existingIDs = Set(existing.map(\.id))
        guard existingIDs.isDisjoint(with: selectedDrafts.map(\.id)) else {
            throw DomainValidationError.lifeAreaSetupContainsExistingID
        }

        var activeColors = existing.filter { $0.archivedAt == nil }.map(\.colorHex)
        let created = validatedDrafts.enumerated().map { sortOrder, validated in
            let colorHex = LifeAreaColor.firstUnusedPreset(activeColorHexes: activeColors)?.hex
            activeColors.append(colorHex)
            return LifeArea(
                id: validated.draft.id,
                name: validated.name,
                sortOrder: sortOrder,
                symbolName: validated.symbolName,
                createdAt: date,
                colorHex: colorHex
            )
        }
        created.forEach(context.insert)

        do {
            try persist()
            return created
        } catch {
            context.rollback()
            throw error
        }
    }

    @discardableResult
    func createActivityCategory(
        name: String,
        lifeArea: LifeArea? = nil,
        at date: Date = Date()
    ) throws -> ActivityCategory {
        let normalizedName = try normalizedActivityCategoryName(name)
        guard lifeArea?.archivedAt == nil else {
            throw DomainValidationError.cannotAssignCategoryToArchivedLifeArea
        }
        let sortOrder = try nextActiveCategorySortOrder(in: lifeArea)

        let category = ActivityCategory(
            name: normalizedName,
            sortOrder: sortOrder,
            lifeArea: lifeArea,
            createdAt: date
        )
        context.insert(category)
        try persist()
        return category
    }

    func updateActivityCategory(
        _ category: ActivityCategory,
        name: String,
        lifeArea: LifeArea?,
        at date: Date = Date()
    ) throws {
        let normalizedName = try normalizedActivityCategoryName(name)
        guard lifeArea?.archivedAt == nil else {
            throw DomainValidationError.cannotAssignCategoryToArchivedLifeArea
        }

        let newLifeAreaID = lifeArea?.id
        let conflictingRoutineCount = try freshRoutines(categoryID: category.id)
            .reduce(into: 0) { count, routine in
            if newLifeAreaID != routine.lifeArea?.id {
                count += 1
            }
        }

        let conflictingProjectCount = try freshProjects(categoryID: category.id)
            .count { newLifeAreaID != $0.lifeArea?.id }
        let conflictingTaskCount = try freshStandaloneWorkItems(categoryID: category.id)
            .count { newLifeAreaID != $0.standaloneLifeArea?.id }
        guard conflictingProjectCount == 0, conflictingTaskCount == 0 else {
            throw DomainValidationError.activityCategoryMoveWouldInvalidateItems(
                projects: conflictingProjectCount,
                tasks: conflictingTaskCount,
                routines: conflictingRoutineCount
            )
        }
        guard conflictingRoutineCount == 0 else {
            throw DomainValidationError.activityCategoryMoveWouldInvalidateRoutines(
                count: conflictingRoutineCount
            )
        }

        let originalLifeAreaID = category.lifeArea?.id
        let destinationLifeAreaID = lifeArea?.id
        let movesToDifferentGroup = originalLifeAreaID != destinationLifeAreaID
        let originalGroup = movesToDifferentGroup && category.archivedAt == nil
            ? try activeCategories(in: category.lifeArea).filter { $0.id != category.id }
            : []
        let destinationSortOrder = movesToDifferentGroup && category.archivedAt == nil
            ? try nextActiveCategorySortOrder(in: lifeArea)
            : category.sortOrder

        category.name = normalizedName
        category.lifeArea = lifeArea
        category.sortOrder = destinationSortOrder
        category.updatedAt = date
        normalizeActivityCategorySortOrders(originalGroup, at: date)
        try saveOrRollback()
    }

    func archiveActivityCategory(
        _ category: ActivityCategory,
        at date: Date = Date()
    ) throws {
        let activeRoutines = try freshRoutines(categoryID: category.id)
            .count { $0.archivedAt == nil }
        let unfinishedProjects = try freshProjects(categoryID: category.id).count {
            $0.archivedAt == nil && $0.status != .completed && $0.status != .cancelled
        }
        let unfinishedTasks = try freshStandaloneWorkItems(categoryID: category.id).count {
            $0.status.isRemaining
        }
        guard unfinishedProjects == 0, unfinishedTasks == 0 else {
            throw DomainValidationError.activityCategoryInUse(
                activeProjects: unfinishedProjects,
                activeTasks: unfinishedTasks,
                activeRoutines: activeRoutines
            )
        }
        guard activeRoutines == 0 else {
            throw DomainValidationError.activityCategoryArchiveBlocked(
                activeRoutines: activeRoutines
            )
        }

        let remainingActiveCategories = try activeCategories(in: category.lifeArea)
            .filter { $0.id != category.id }
        category.archivedAt = date
        category.updatedAt = date
        normalizeActivityCategorySortOrders(remainingActiveCategories, at: date)
        try saveOrRollback()
    }

    func restoreActivityCategory(
        _ category: ActivityCategory,
        at date: Date = Date()
    ) throws {
        guard category.archivedAt != nil else {
            return
        }
        guard category.lifeArea?.archivedAt == nil else {
            throw DomainValidationError.cannotRestoreCategoryWhileLifeAreaIsArchived
        }

        let sortOrder = try nextActiveCategorySortOrder(in: category.lifeArea)
        category.archivedAt = nil
        category.sortOrder = sortOrder
        category.updatedAt = date
        try saveOrRollback()
    }

    func permanentlyDeleteActivityCategory(_ category: ActivityCategory) throws {
        guard category.archivedAt != nil else {
            throw DomainValidationError.activityCategoryPermanentDeleteRequiresArchive
        }
        context.delete(category)
        try persist()
    }

    func fetchActivityCategories(scope: ArchiveScope) throws -> [ActivityCategory] {
        let sortBy = [
            SortDescriptor(\ActivityCategory.sortOrder),
            SortDescriptor(\ActivityCategory.createdAt),
        ]

        switch scope {
        case .activeOnly:
            return try context.fetch(
                FetchDescriptor(
                    predicate: #Predicate<ActivityCategory> { $0.archivedAt == nil },
                    sortBy: sortBy
                )
            )
        case .archivedOnly:
            return try context.fetch(
                FetchDescriptor(
                    predicate: #Predicate<ActivityCategory> { $0.archivedAt != nil },
                    sortBy: sortBy
                )
            )
        case .all:
            return try context.fetch(FetchDescriptor(sortBy: sortBy))
        }
    }

    func reorderActivityCategories(
        _ orderedCategories: [ActivityCategory],
        in lifeArea: LifeArea?,
        at date: Date = Date()
    ) throws {
        let ids = orderedCategories.map(\.id)
        guard Set(ids).count == ids.count else {
            throw DomainValidationError.activityCategoryReorderContainsDuplicateID
        }

        let expectedLifeAreaID = lifeArea?.id
        guard orderedCategories.allSatisfy({ $0.lifeArea?.id == expectedLifeAreaID }) else {
            throw DomainValidationError.activityCategoryReorderContainsDifferentLifeArea
        }

        let currentActiveGroup = try activeCategories(in: lifeArea)
        guard orderedCategories.allSatisfy({ $0.archivedAt == nil }),
              Set(ids) == Set(currentActiveGroup.map(\.id)) else {
            throw DomainValidationError.activityCategoryReorderMustContainEntireActiveGroup
        }

        var changed = false
        for (sortOrder, category) in orderedCategories.enumerated()
        where category.sortOrder != sortOrder {
            category.sortOrder = sortOrder
            category.updatedAt = date
            changed = true
        }

        guard changed else {
            return
        }

        do {
            try persist()
        } catch {
            context.rollback()
            throw error
        }
    }

    /// The projects, standalone tasks, and routines that 관리 › 카테고리 lists, from a read that sees
    /// what the planning owner has saved.
    func fetchCategoryItemSources() throws -> CategoryItemSources {
        let readContext = ModelContext(context.container)
        readContext.autosaveEnabled = false
        return CategoryItemSources(
            projects: try readContext.fetch(FetchDescriptor<Project>()).map {
                CategoryItemSources.ProjectSource(
                    id: $0.id,
                    title: $0.title,
                    lifeAreaID: $0.lifeArea?.id,
                    activityCategoryID: $0.activityCategory?.id,
                    status: $0.status,
                    isArchived: $0.archivedAt != nil,
                    sortOrder: $0.sortOrder,
                    // An 일정 that + 일정 made is no 할 일 (2026-11-23).
                    stepCount: ($0.workItems ?? []).count {
                        $0.status.stage != .onHold && !$0.isScheduleEntry
                    }
                )
            },
            tasks: try readContext.fetch(FetchDescriptor<WorkItem>()).compactMap {
                guard $0.project == nil, !$0.isScheduleEntry else { return nil }
                return CategoryItemSources.TaskSource(
                    id: $0.id,
                    title: $0.title,
                    lifeAreaID: $0.standaloneLifeArea?.id,
                    activityCategoryID: $0.standaloneActivityCategory?.id,
                    status: $0.status,
                    sortOrder: $0.sortOrder
                )
            },
            routines: try readContext.fetch(FetchDescriptor<Routine>()).map {
                CategoryItemSources.RoutineSource(
                    id: $0.id,
                    title: $0.title,
                    lifeAreaID: $0.lifeArea?.id,
                    activityCategoryID: $0.activityCategory?.id,
                    isArchived: $0.archivedAt != nil,
                    sortOrder: $0.sortOrder,
                    targetOccurrencesPerWeek: $0.targetOccurrencesPerWeek,
                    normalMinutes: $0.normalMinutes
                )
            }
        )
    }

    func activeRoutineCount(in lifeArea: LifeArea) throws -> Int {
        try freshRoutines(lifeAreaID: lifeArea.id).count { $0.archivedAt == nil }
    }

    func routineCount(in category: ActivityCategory) throws -> Int {
        try freshRoutines(categoryID: category.id).count
    }

    func projectCount(in category: ActivityCategory) throws -> Int {
        try freshProjects(categoryID: category.id).count
    }

    func standaloneWorkItemCount(in category: ActivityCategory) throws -> Int {
        try freshStandaloneWorkItems(categoryID: category.id).count
    }

    func projectCount(in lifeArea: LifeArea) throws -> Int {
        try freshProjects(lifeAreaID: lifeArea.id).count
    }

    func routineCount(in lifeArea: LifeArea) throws -> Int {
        try freshRoutines(lifeAreaID: lifeArea.id).count
    }

    func standaloneWorkItemCount(in lifeArea: LifeArea) throws -> Int {
        let readContext = ModelContext(context.container)
        readContext.autosaveEnabled = false
        return try readContext.fetch(FetchDescriptor<WorkItem>()).count {
            $0.project == nil && $0.standaloneLifeArea?.id == lifeArea.id
        }
    }

    /// The color a new or unarchived 카테고리 takes without one of its own (2026-11-21).
    private func firstUnusedPreset() throws -> LifeAreaColor? {
        LifeAreaColor.firstUnusedPreset(activeColorHexes: try fetchLifeAreas(scope: .activeOnly).map(\.colorHex))
    }

    private func normalizedLifeAreaName(_ name: String) throws -> String {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw DomainValidationError.lifeAreaNameMustNotBeEmpty
        }
        return normalized
    }

    private func freshProjects(lifeAreaID: UUID) throws -> [Project] {
        let readContext = ModelContext(context.container)
        readContext.autosaveEnabled = false
        return try readContext.fetch(FetchDescriptor<Project>())
            .filter { $0.lifeArea?.id == lifeAreaID }
    }

    private func freshRoutines(lifeAreaID: UUID) throws -> [Routine] {
        let readContext = ModelContext(context.container)
        readContext.autosaveEnabled = false
        return try readContext.fetch(FetchDescriptor<Routine>())
            .filter { $0.lifeArea?.id == lifeAreaID }
    }

    private func freshProjects(categoryID: UUID) throws -> [Project] {
        let readContext = ModelContext(context.container)
        readContext.autosaveEnabled = false
        return try readContext.fetch(FetchDescriptor<Project>())
            .filter { $0.activityCategory?.id == categoryID }
    }

    private func freshStandaloneWorkItems(categoryID: UUID) throws -> [WorkItem] {
        let readContext = ModelContext(context.container)
        readContext.autosaveEnabled = false
        return try readContext.fetch(FetchDescriptor<WorkItem>())
            .filter { $0.project == nil && $0.standaloneActivityCategory?.id == categoryID }
    }

    private func freshRoutines(categoryID: UUID) throws -> [Routine] {
        let readContext = ModelContext(context.container)
        readContext.autosaveEnabled = false
        return try readContext.fetch(FetchDescriptor<Routine>())
            .filter { $0.activityCategory?.id == categoryID }
    }

    private func normalizedActivityCategoryName(_ name: String) throws -> String {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw DomainValidationError.activityCategoryNameMustNotBeEmpty
        }
        return normalized
    }

    private func normalizedSymbolName(_ symbolName: String?) -> String? {
        guard let symbolName else {
            return nil
        }
        let normalized = symbolName.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }

    private func nextActiveLifeAreaSortOrder() throws -> Int {
        (try fetchLifeAreas(scope: .activeOnly).map(\.sortOrder).max() ?? -1) + 1
    }

    private func activeCategories(in lifeArea: LifeArea?) throws -> [ActivityCategory] {
        let lifeAreaID = lifeArea?.id
        return try fetchActivityCategories(scope: .activeOnly)
            .filter { $0.lifeArea?.id == lifeAreaID }
    }

    private func nextActiveCategorySortOrder(in lifeArea: LifeArea?) throws -> Int {
        (try activeCategories(in: lifeArea).map(\.sortOrder).max() ?? -1) + 1
    }

    private func normalizeLifeAreaSortOrders(_ lifeAreas: [LifeArea], at date: Date) {
        for (sortOrder, lifeArea) in stableLifeAreaOrder(lifeAreas).enumerated()
        where lifeArea.sortOrder != sortOrder {
            lifeArea.sortOrder = sortOrder
            lifeArea.updatedAt = date
        }
    }

    private func normalizeActivityCategorySortOrders(
        _ categories: [ActivityCategory],
        at date: Date
    ) {
        for (sortOrder, category) in stableCategoryOrder(categories).enumerated()
        where category.sortOrder != sortOrder {
            category.sortOrder = sortOrder
            category.updatedAt = date
        }
    }

    private func stableLifeAreaOrder(_ lifeAreas: [LifeArea]) -> [LifeArea] {
        lifeAreas.sorted {
            if $0.sortOrder != $1.sortOrder {
                return $0.sortOrder < $1.sortOrder
            }
            if $0.createdAt != $1.createdAt {
                return $0.createdAt < $1.createdAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private func stableCategoryOrder(
        _ categories: [ActivityCategory]
    ) -> [ActivityCategory] {
        categories.sorted {
            if $0.sortOrder != $1.sortOrder {
                return $0.sortOrder < $1.sortOrder
            }
            if $0.createdAt != $1.createdAt {
                return $0.createdAt < $1.createdAt
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private func saveOrRollback() throws {
        try persist()
    }

    private func persist() throws {
        do {
            try operationalGate.withWriteAccess {
                try context.save()
            }
        } catch {
            context.rollback()
            throw error
        }
    }
}
