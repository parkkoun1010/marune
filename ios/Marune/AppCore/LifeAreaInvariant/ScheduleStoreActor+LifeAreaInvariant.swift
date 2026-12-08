import Foundation
import SwiftData

extension ScheduleStoreActor {
    func createLifeAreaForAssignment(
        name: String,
        symbolName: String?,
        at date: Date
    ) throws -> LifeAreaResolutionArea {
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedName.isEmpty else {
            throw DomainValidationError.lifeAreaNameMustNotBeEmpty
        }
        let normalizedSymbol = symbolName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let activeAreas = try modelContext.fetch(FetchDescriptor<LifeArea>())
            .filter { $0.archivedAt == nil }
        let area = LifeArea(
            name: normalizedName,
            sortOrder: (activeAreas.map(\.sortOrder).max() ?? -1) + 1,
            symbolName: normalizedSymbol?.isEmpty == false ? normalizedSymbol : nil,
            createdAt: date,
            colorHex: LifeAreaColor.firstUnusedPreset(activeColorHexes: activeAreas.map(\.colorHex))?.hex
        )
        modelContext.insert(area)
        do {
            try beforeSave?()
            try operationalGate.withWriteAccess {
                try modelContext.save()
            }
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        }
        return LifeAreaResolutionArea(
            id: area.id,
            name: area.name,
            symbolName: area.symbolName,
            color: area.colorHex.flatMap(LifeAreaColor.init(hex:))
        )
    }

    func lifeAreaResolutionSnapshot() throws -> LifeAreaResolutionSnapshot {
        let activeAreas = try modelContext.fetch(FetchDescriptor<LifeArea>())
            .filter { $0.archivedAt == nil }
            .sorted(by: Self.lifeAreaResolutionAreaOrder)
            .map {
                LifeAreaResolutionArea(
                    id: $0.id,
                    name: $0.name,
                    symbolName: $0.symbolName,
                    color: $0.colorHex.flatMap(LifeAreaColor.init(hex:))
                )
            }
        let unresolvedProjects = try modelContext.fetch(FetchDescriptor<Project>())
            .filter { $0.lifeArea == nil }
            .map {
                LifeAreaUnresolvedItem(
                    kind: .project,
                    sourceID: $0.id,
                    title: $0.title,
                    isArchived: $0.archivedAt != nil
                )
            }
        let unresolvedRoutines = try modelContext.fetch(FetchDescriptor<Routine>())
            .filter { $0.lifeArea == nil }
            .map {
                LifeAreaUnresolvedItem(
                    kind: .routine,
                    sourceID: $0.id,
                    title: $0.title,
                    isArchived: $0.archivedAt != nil
                )
            }
        let unresolved = (unresolvedProjects + unresolvedRoutines)
            .sorted(by: Self.lifeAreaResolutionItemOrder)
        let active = unresolved.filter { !$0.isArchived }
        let archived = unresolved.filter(\.isArchived)
        return LifeAreaResolutionSnapshot(
            activeAreas: activeAreas,
            activeUnresolved: active,
            archivedUnresolved: archived,
            fingerprint: Self.lifeAreaResolutionFingerprint(
                activeAreas: activeAreas,
                unresolved: unresolved
            )
        )
    }

    func resolveLifeAreaAssignments(
        _ batch: LifeAreaAssignmentBatch,
        at date: Date
    ) throws -> LifeAreaAssignmentReceipt {
        let snapshot = try lifeAreaResolutionSnapshot()
        guard snapshot.fingerprint == batch.expectedSnapshotFingerprint else {
            throw LifeAreaInvariantMutationError.staleSnapshot
        }

        let assignmentKeys = batch.assignments.map {
            LifeAreaResolutionKey(kind: $0.sourceKind, sourceID: $0.sourceID)
        }
        guard Set(assignmentKeys).count == assignmentKeys.count else {
            throw LifeAreaInvariantMutationError.duplicateSource
        }
        let unresolvedKeys = Set(snapshot.allUnresolved.map {
            LifeAreaResolutionKey(kind: $0.kind, sourceID: $0.sourceID)
        })
        guard Set(assignmentKeys) == unresolvedKeys else {
            throw LifeAreaInvariantMutationError.incompleteBatch
        }
        if batch.assignments.isEmpty {
            return LifeAreaAssignmentReceipt(
                assignedProjectCount: 0,
                assignedRoutineCount: 0,
                status: try lifeAreaInvariantStatus(at: date)
            )
        }

        let activeAreaIDs = Set(snapshot.activeAreas.map(\.id))
        for assignment in batch.assignments
        where !activeAreaIDs.contains(assignment.lifeAreaID) {
            throw LifeAreaInvariantMutationError.targetUnavailable(assignment.lifeAreaID)
        }

        let areas = try modelContext.fetch(FetchDescriptor<LifeArea>())
        let areaByID = Dictionary(uniqueKeysWithValues: areas.map { ($0.id, $0) })
        let projects = try modelContext.fetch(FetchDescriptor<Project>())
        let projectByID = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
        let routines = try modelContext.fetch(FetchDescriptor<Routine>())
        let routineByID = Dictionary(uniqueKeysWithValues: routines.map { ($0.id, $0) })
        let trustBaseline = try planningTrustSourceBaseline()
        var assignedProjectCount = 0
        var assignedRoutineCount = 0

        for assignment in batch.assignments {
            guard let area = areaByID[assignment.lifeAreaID], area.archivedAt == nil else {
                throw LifeAreaInvariantMutationError.targetUnavailable(assignment.lifeAreaID)
            }
            switch assignment.sourceKind {
            case .project:
                guard let project = projectByID[assignment.sourceID], project.lifeArea == nil else {
                    throw LifeAreaInvariantMutationError.sourceNoLongerUnresolved(
                        .project,
                        assignment.sourceID
                    )
                }
                project.lifeArea = area
                project.updatedAt = date
                assignedProjectCount += 1
            case .routine:
                guard let routine = routineByID[assignment.sourceID], routine.lifeArea == nil else {
                    throw LifeAreaInvariantMutationError.sourceNoLongerUnresolved(
                        .routine,
                        assignment.sourceID
                    )
                }
                if let category = routine.activityCategory,
                   category.lifeArea?.id != area.id {
                    throw LifeAreaInvariantMutationError.routineCategoryLifeAreaMismatch(
                        routine.id
                    )
                }
                routine.lifeArea = area
                routine.updatedAt = date
                assignedRoutineCount += 1
            }
        }

        do {
            try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        } catch let error as LifeAreaInvariantMutationError {
            throw error
        } catch {
            throw LifeAreaInvariantMutationError.atomicWriteFailed
        }

        return LifeAreaAssignmentReceipt(
            assignedProjectCount: assignedProjectCount,
            assignedRoutineCount: assignedRoutineCount,
            status: try lifeAreaInvariantStatus(at: date)
        )
    }

    func lifeAreaDeletionImpact(
        lifeAreaID: UUID
    ) throws -> LifeAreaDeletionImpact {
        let areas = try modelContext.fetch(FetchDescriptor<LifeArea>())
        guard let source = areas.first(where: { $0.id == lifeAreaID }) else {
            throw LifeAreaDeletionError.sourceUnavailable(lifeAreaID)
        }
        let projects = try modelContext.fetch(FetchDescriptor<Project>())
            .filter { $0.lifeArea?.id == lifeAreaID }
            .sorted(by: Self.lifeAreaDeletionProjectOrder)
        let routines = try modelContext.fetch(FetchDescriptor<Routine>())
            .filter { $0.lifeArea?.id == lifeAreaID }
            .sorted(by: Self.lifeAreaDeletionRoutineOrder)
        let standaloneWorkItems = try modelContext.fetch(FetchDescriptor<WorkItem>())
            .filter {
                $0.project == nil && $0.standaloneLifeArea?.id == lifeAreaID
            }
            .sorted(by: Self.lifeAreaDeletionWorkItemOrder)
        let categories = try modelContext.fetch(FetchDescriptor<ActivityCategory>())
            .filter { $0.lifeArea?.id == lifeAreaID }
            .sorted(by: Self.lifeAreaDeletionCategoryOrder)
        let blocks = try modelContext.fetch(FetchDescriptor<ScheduledBlock>())
            .filter { $0.lifeArea?.id == lifeAreaID }
            .sorted { $0.id.uuidString < $1.id.uuidString }
        let sourceKind = ConfirmedPlanningIntentSourceKind.lifeArea.rawValue
        let intents = try modelContext.fetch(FetchDescriptor<ConfirmedPlanningIntent>())
            .filter {
                $0.sourceKindRaw == sourceKind && $0.sourceStableID == lifeAreaID
            }
            .sorted { $0.id.uuidString < $1.id.uuidString }
        let targets = areas
            .filter { $0.id != lifeAreaID && $0.archivedAt == nil }
            .sorted(by: Self.lifeAreaResolutionAreaOrder)
            .map {
                LifeAreaResolutionArea(
                    id: $0.id,
                    name: $0.name,
                    symbolName: $0.symbolName,
                    color: $0.colorHex.flatMap(LifeAreaColor.init(hex:))
                )
            }
        let projectItems = projects.map {
            LifeAreaDeletionItem(id: $0.id, title: $0.title, isArchived: $0.archivedAt != nil)
        }
        let routineItems = routines.map {
            LifeAreaDeletionItem(id: $0.id, title: $0.title, isArchived: $0.archivedAt != nil)
        }
        let workItems = standaloneWorkItems.map {
            LifeAreaDeletionItem(id: $0.id, title: $0.title, isArchived: false)
        }
        let categoryItems = categories.map { category in
            LifeAreaDeletionCategoryImpact(
                id: category.id,
                name: category.name,
                detachedRoutineIDs: routines
                    .filter { $0.activityCategory?.id == category.id }
                    .map(\.id)
                    .sorted(by: Self.lifeAreaDeletionUUIDOrder),
                detachedProjectIDs: projects
                    .filter { $0.activityCategory?.id == category.id }
                    .map(\.id)
                    .sorted(by: Self.lifeAreaDeletionUUIDOrder),
                detachedWorkItemIDs: standaloneWorkItems
                    .filter { $0.standaloneActivityCategory?.id == category.id }
                    .map(\.id)
                    .sorted(by: Self.lifeAreaDeletionUUIDOrder)
            )
        }
        let movingBlocks = try lifeAreaDeletionMovingBlocks(
            projects: projects,
            routines: routines,
            standaloneWorkItems: standaloneWorkItems
        )
        let movingBlockIDs = Set(movingBlocks.map(\.id))
        let detachedBlocks = blocks.filter { !movingBlockIDs.contains($0.id) }
        let fingerprint = Self.lifeAreaDeletionFingerprint(
            source: source,
            projects: projects,
            routines: routines,
            standaloneWorkItems: standaloneWorkItems,
            categories: categories,
            blocks: detachedBlocks + movingBlocks,
            intents: intents,
            targets: targets
        )
        return LifeAreaDeletionImpact(
            lifeAreaID: source.id,
            lifeAreaName: source.name,
            projectsToMove: projectItems,
            routinesToMove: routineItems,
            standaloneWorkItemsToMove: workItems,
            categoriesToDetach: categoryItems,
            scheduledBlockIDsToDetach: detachedBlocks.map(\.id),
            scheduledBlockIDsToMove: movingBlocks.map(\.id),
            sourceIntentCount: intents.count,
            targetAreas: targets,
            fingerprint: fingerprint
        )
    }

    func deleteLifeAreaIfUnreferenced(
        lifeAreaID: UUID,
        expectedImpactFingerprint: String,
        at date: Date
    ) throws -> LifeAreaDeletionReceipt {
        let impact = try lifeAreaDeletionImpact(lifeAreaID: lifeAreaID)
        guard impact.fingerprint == expectedImpactFingerprint else {
            throw LifeAreaDeletionError.staleImpact
        }
        guard !impact.hasMovableDependents else {
            throw LifeAreaDeletionError.dependenciesRequireReassignment
        }
        guard let source = try modelContext.fetch(FetchDescriptor<LifeArea>())
            .first(where: { $0.id == lifeAreaID }) else {
            throw LifeAreaDeletionError.sourceUnavailable(lifeAreaID)
        }
        guard source.archivedAt != nil else {
            throw LifeAreaDeletionError.sourceMustBeArchived(lifeAreaID)
        }
        let categories = try modelContext.fetch(FetchDescriptor<ActivityCategory>())
            .filter { $0.lifeArea?.id == lifeAreaID }
        let blocks = try modelContext.fetch(FetchDescriptor<ScheduledBlock>())
            .filter { $0.lifeArea?.id == lifeAreaID }
        let protectedItems = try lifeAreaProtectedItems(lifeAreaID: lifeAreaID)
        var intentMutations: [PlanningTrustIntentMutation] = []
        do {
            try operationalGate.withWriteAccess {
                try modelContext.transaction {
                    for category in categories {
                        category.lifeArea = nil
                        category.updatedAt = date
                    }
                    for block in blocks {
                        block.lifeArea = nil
                        block.updatedAt = date
                    }
                    // 보호 일정 never hold a delete back: they lose the 카테고리 (2026-11-20).
                    for item in protectedItems {
                        item.lifeAreaID = nil
                    }
                    intentMutations = try phase7StageLifeAreaIntentClears(
                        lifeAreaID: lifeAreaID
                    )
                    modelContext.delete(source)
                    if !intentMutations.isEmpty {
                        let fingerprint = PlanningTrustCodec.semanticFingerprint(
                            intentMutations.map(String.init(reflecting:)).sorted()
                        )
                        try insertTrustEvent(draft: PlanningTrustEventDraft(
                            payload: .intentBatch(PlanningTrustIntentBatchPayload(
                                originRaw: "explicitClear",
                                batchFingerprint: fingerprint,
                                mutations: intentMutations
                            )),
                            consentBoundary: .intentConfirmation,
                            occurredAt: date,
                            correlationKind: .intentBatch,
                            correlationID: fingerprint
                        ))
                    }
                    try beforeSave?()
                }
            }
            return LifeAreaDeletionReceipt(
                movedProjectCount: 0,
                movedRoutineCount: 0,
                movedStandaloneWorkItemCount: 0,
                detachedCategoryCount: categories.count,
                detachedRoutineCategoryCount: 0,
                detachedProjectCategoryCount: 0,
                detachedWorkItemCategoryCount: 0,
                detachedScheduledBlockCount: blocks.count,
                movedScheduledBlockCount: 0,
                clearedIntentCount: intentMutations.count
            )
        } catch let error as LifeAreaDeletionError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw LifeAreaDeletionError.atomicWriteFailed
        }
    }

    func reassignDependentsAndDeleteLifeArea(
        sourceLifeAreaID: UUID,
        targetLifeAreaID: UUID,
        expectedImpactFingerprint: String,
        at date: Date
    ) throws -> LifeAreaDeletionReceipt {
        guard sourceLifeAreaID != targetLifeAreaID else {
            throw LifeAreaDeletionError.targetMatchesSource
        }
        let impact = try lifeAreaDeletionImpact(lifeAreaID: sourceLifeAreaID)
        guard impact.fingerprint == expectedImpactFingerprint else {
            throw LifeAreaDeletionError.staleImpact
        }
        let areas = try modelContext.fetch(FetchDescriptor<LifeArea>())
        guard let source = areas.first(where: { $0.id == sourceLifeAreaID }) else {
            throw LifeAreaDeletionError.sourceUnavailable(sourceLifeAreaID)
        }
        guard source.archivedAt != nil else {
            throw LifeAreaDeletionError.sourceMustBeArchived(sourceLifeAreaID)
        }
        guard let target = areas.first(where: {
            $0.id == targetLifeAreaID && $0.archivedAt == nil
        }) else {
            throw LifeAreaDeletionError.targetUnavailable(targetLifeAreaID)
        }

        let projects = try modelContext.fetch(FetchDescriptor<Project>())
            .filter { $0.lifeArea?.id == sourceLifeAreaID }
        let routines = try modelContext.fetch(FetchDescriptor<Routine>())
            .filter { $0.lifeArea?.id == sourceLifeAreaID }
        let standaloneWorkItems = try modelContext.fetch(FetchDescriptor<WorkItem>())
            .filter {
                $0.project == nil && $0.standaloneLifeArea?.id == sourceLifeAreaID
            }
        let categories = try modelContext.fetch(FetchDescriptor<ActivityCategory>())
            .filter { $0.lifeArea?.id == sourceLifeAreaID }
        let categoryIDs = Set(categories.map(\.id))
        let blocks = try modelContext.fetch(FetchDescriptor<ScheduledBlock>())
            .filter { $0.lifeArea?.id == sourceLifeAreaID }
        let protectedItems = try lifeAreaProtectedItems(lifeAreaID: sourceLifeAreaID)
        let trustBaseline = try planningTrustSourceBaseline()
        var detachedRoutineCategoryCount = 0
        var detachedProjectCategoryCount = 0
        var detachedWorkItemCategoryCount = 0
        var followedBlockIDs: Set<UUID> = []
        var intentMutations: [PlanningTrustIntentMutation] = []

        do {
            try operationalGate.withWriteAccess {
                try modelContext.transaction {
                    // A moved item loses a 세부 카테고리 of the deleted 카테고리, and every block it
                    // owns, past and future, follows it to the target as on any 카테고리 change.
                    for project in projects {
                        project.lifeArea = target
                        project.updatedAt = date
                        if let categoryID = project.activityCategory?.id,
                           categoryIDs.contains(categoryID) {
                            project.activityCategory = nil
                            detachedProjectCategoryCount += 1
                        }
                        let slots = try planningSlotDetails(ofProject: project.id).compactMap(\.scheduledBlock)
                        let owned = (project.workItems ?? []).flatMap(planningBlocks(of:)) + slots
                        planningMoveBlocks(
                            owned,
                            toLifeArea: target,
                            activityCategory: project.activityCategory,
                            at: date
                        )
                        followedBlockIDs.formUnion(owned.map(\.id))
                    }
                    for routine in routines {
                        routine.lifeArea = target
                        routine.updatedAt = date
                        if let categoryID = routine.activityCategory?.id,
                           categoryIDs.contains(categoryID) {
                            routine.activityCategory = nil
                            detachedRoutineCategoryCount += 1
                        }
                        let owned = (routine.occurrences ?? []).compactMap(\.scheduledBlock)
                        planningMoveBlocks(
                            owned,
                            toLifeArea: target,
                            activityCategory: routine.activityCategory,
                            at: date
                        )
                        followedBlockIDs.formUnion(owned.map(\.id))
                    }
                    for workItem in standaloneWorkItems {
                        workItem.standaloneLifeArea = target
                        workItem.updatedAt = date
                        if let categoryID = workItem.standaloneActivityCategory?.id,
                           categoryIDs.contains(categoryID) {
                            workItem.standaloneActivityCategory = nil
                            detachedWorkItemCategoryCount += 1
                        }
                        let owned = planningBlocks(of: workItem)
                        planningMoveBlocks(
                            owned,
                            toLifeArea: target,
                            activityCategory: workItem.standaloneActivityCategory,
                            at: date
                        )
                        followedBlockIDs.formUnion(owned.map(\.id))
                    }
                    for category in categories {
                        category.lifeArea = nil
                        category.updatedAt = date
                    }
                    for block in blocks where !followedBlockIDs.contains(block.id) {
                        block.lifeArea = nil
                        block.updatedAt = date
                    }
                    // The 보호 일정 of the deleted 카테고리 go with its items (2026-11-20).
                    for item in protectedItems {
                        item.lifeAreaID = target.id
                    }
                    intentMutations = try phase7StageLifeAreaIntentClears(
                        lifeAreaID: sourceLifeAreaID
                    )
                    modelContext.delete(source)

                    let after = try planningTrustSourceBaseline()
                    let sourceMutations = PlanningTrustBuilder.sourceMutations(
                        before: trustBaseline,
                        after: after
                    )
                    if !sourceMutations.isEmpty {
                        let correlation = sourceMutations.count == 1
                            ? sourceMutations[0].source.id.uuidString
                            : PlanningTrustCodec.semanticFingerprint(
                                sourceMutations.map(String.init(reflecting:))
                            )
                        try insertTrustEvent(draft: PlanningTrustEventDraft(
                            payload: .planningSource(PlanningTrustPlanningSourcePayload(
                                mutations: sourceMutations
                            )),
                            consentBoundary: .manualPlanningSourceEdit,
                            occurredAt: date,
                            correlationKind: .planningSource,
                            correlationID: correlation
                        ))
                    }
                    if !intentMutations.isEmpty {
                        let fingerprint = PlanningTrustCodec.semanticFingerprint(
                            intentMutations.map(String.init(reflecting:)).sorted()
                        )
                        try insertTrustEvent(draft: PlanningTrustEventDraft(
                            payload: .intentBatch(PlanningTrustIntentBatchPayload(
                                originRaw: "explicitClear",
                                batchFingerprint: fingerprint,
                                mutations: intentMutations
                            )),
                            consentBoundary: .intentConfirmation,
                            occurredAt: date,
                            correlationKind: .intentBatch,
                            correlationID: fingerprint
                        ))
                    }
                    try beforeSave?()
                }
            }
            return LifeAreaDeletionReceipt(
                movedProjectCount: projects.count,
                movedRoutineCount: routines.count,
                movedStandaloneWorkItemCount: standaloneWorkItems.count,
                detachedCategoryCount: categories.count,
                detachedRoutineCategoryCount: detachedRoutineCategoryCount,
                detachedProjectCategoryCount: detachedProjectCategoryCount,
                detachedWorkItemCategoryCount: detachedWorkItemCategoryCount,
                detachedScheduledBlockCount: blocks.count { !followedBlockIDs.contains($0.id) },
                movedScheduledBlockCount: followedBlockIDs.count,
                clearedIntentCount: intentMutations.count
            )
        } catch let error as LifeAreaDeletionError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw LifeAreaDeletionError.atomicWriteFailed
        }
    }

    /// Every block of the items a reassign moves, once each.
    private func lifeAreaDeletionMovingBlocks(
        projects: [Project],
        routines: [Routine],
        standaloneWorkItems: [WorkItem]
    ) throws -> [ScheduledBlock] {
        let slots = try projects.flatMap { try planningSlotDetails(ofProject: $0.id).compactMap(\.scheduledBlock) }
        let owned = projects.flatMap { ($0.workItems ?? []).flatMap(planningBlocks(of:)) } + slots
            + routines.flatMap { ($0.occurrences ?? []).compactMap(\.scheduledBlock) }
            + standaloneWorkItems.flatMap(planningBlocks(of:))
        var seen: Set<UUID> = []
        return owned
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private static func lifeAreaResolutionFingerprint(
        activeAreas: [LifeAreaResolutionArea],
        unresolved: [LifeAreaUnresolvedItem]
    ) -> String {
        PlanningTrustCodec.semanticFingerprint(
            activeAreas.map { "area:\($0.id.uuidString)" }
                + unresolved.map {
                    "\($0.kind.rawValue):\($0.sourceID.uuidString):\($0.isArchived)"
                }
        )
    }

    private static func lifeAreaDeletionFingerprint(
        source: LifeArea,
        projects: [Project],
        routines: [Routine],
        standaloneWorkItems: [WorkItem],
        categories: [ActivityCategory],
        blocks: [ScheduledBlock],
        intents: [ConfirmedPlanningIntent],
        targets: [LifeAreaResolutionArea]
    ) -> String {
        PlanningTrustCodec.semanticFingerprint([
            "source:\(source.id.uuidString):\(source.archivedAt != nil):\(source.updatedAt.timeIntervalSinceReferenceDate.bitPattern)"
        ] + projects.map {
            "project:\($0.id.uuidString):\($0.activityCategory?.id.uuidString ?? "nil"):\($0.archivedAt != nil):\($0.updatedAt.timeIntervalSinceReferenceDate.bitPattern)"
        } + routines.map {
            "routine:\($0.id.uuidString):\($0.activityCategory?.id.uuidString ?? "nil"):\($0.archivedAt != nil):\($0.updatedAt.timeIntervalSinceReferenceDate.bitPattern)"
        } + standaloneWorkItems.map {
            "workItem:\($0.id.uuidString):\($0.standaloneActivityCategory?.id.uuidString ?? "nil"):\($0.status.rawValue):\($0.updatedAt.timeIntervalSinceReferenceDate.bitPattern)"
        } + categories.map {
            "category:\($0.id.uuidString):\($0.updatedAt.timeIntervalSinceReferenceDate.bitPattern)"
        } + blocks.map {
            "block:\($0.id.uuidString):\($0.activityCategory?.id.uuidString ?? "nil"):\($0.updatedAt.timeIntervalSinceReferenceDate.bitPattern)"
        } + intents.map {
            "intent:\($0.id.uuidString):\($0.updatedAt.timeIntervalSinceReferenceDate.bitPattern)"
        } + targets.map {
            "target:\($0.id.uuidString)"
        })
    }

    /// The 보호 일정 items whose 카테고리 is `lifeAreaID`. Only the 카테고리 of such an item changes
    /// when its 카테고리 is deleted, and not its `updatedAt`, which the planning revision reads.
    private func lifeAreaProtectedItems(lifeAreaID: UUID) throws -> [RecurringTimePattern] {
        try modelContext.fetch(FetchDescriptor<RecurringTimePattern>())
            .filter { $0.lifeAreaID == lifeAreaID }
    }

    private static func lifeAreaResolutionAreaOrder(_ lhs: LifeArea, _ rhs: LifeArea) -> Bool {
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func lifeAreaResolutionItemOrder(
        _ lhs: LifeAreaUnresolvedItem,
        _ rhs: LifeAreaUnresolvedItem
    ) -> Bool {
        if lhs.kind != rhs.kind { return lhs.kind.rawValue < rhs.kind.rawValue }
        if lhs.title != rhs.title { return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending }
        return lhs.sourceID.uuidString < rhs.sourceID.uuidString
    }

    private static func lifeAreaDeletionProjectOrder(_ lhs: Project, _ rhs: Project) -> Bool {
        if lhs.title != rhs.title {
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
        return lifeAreaDeletionUUIDOrder(lhs.id, rhs.id)
    }

    private static func lifeAreaDeletionRoutineOrder(_ lhs: Routine, _ rhs: Routine) -> Bool {
        if lhs.title != rhs.title {
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
        return lifeAreaDeletionUUIDOrder(lhs.id, rhs.id)
    }

    private static func lifeAreaDeletionWorkItemOrder(
        _ lhs: WorkItem,
        _ rhs: WorkItem
    ) -> Bool {
        if lhs.title != rhs.title {
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
        return lifeAreaDeletionUUIDOrder(lhs.id, rhs.id)
    }

    private static func lifeAreaDeletionCategoryOrder(
        _ lhs: ActivityCategory,
        _ rhs: ActivityCategory
    ) -> Bool {
        if lhs.name != rhs.name {
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return lifeAreaDeletionUUIDOrder(lhs.id, rhs.id)
    }

    private static func lifeAreaDeletionUUIDOrder(_ lhs: UUID, _ rhs: UUID) -> Bool {
        lhs.uuidString < rhs.uuidString
    }
}

private struct LifeAreaResolutionKey: Hashable {
    let kind: LifeAreaInvariantSourceKind
    let sourceID: UUID
}
