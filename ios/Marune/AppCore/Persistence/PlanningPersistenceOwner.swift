import Foundation
import SwiftData

/// Phase 5's single application-level owner for every planning-critical write.
///
/// `ScheduleStoreActor` already owns Schedule and Execution writes.  Phase 5F-2A
/// promotes that same actor instance to the broader persistence-owner role and
/// routes Project, ProjectStep, and Routine commands through it as well.
typealias PlanningPersistenceOwner = ScheduleStoreActor

struct ProjectWriteValues: Sendable, Equatable {
    let title: String
    let notes: String?
    let outcome: String?
    let completionCriteria: String?
    let deadline: Date?
    let status: ProjectStatus
    let paceState: PaceState
    let lifeAreaID: UUID?
    /// The project's 세부 카테고리, or nil for 없음. Required, so an edit never clears it by default.
    let activityCategoryID: UUID?
}

struct ProjectStepWriteValues: Sendable, Equatable {
    let title: String
    let notes: String?
    let status: WorkItemStatus
    let estimatedMinutes: Int
    let isCritical: Bool
}

struct RoutineWriteValues: Sendable, Equatable {
    let title: String
    let notes: String?
    let paceState: PaceState
    let normalMinutes: Int?
    let reducedMinutes: Int?
    let minimumMinutes: Int?
    let targetOccurrencesPerWeek: Int
    let lifeAreaID: UUID?
    let activityCategoryID: UUID?
    /// The project the routine belongs to, or nil for none (2026-11-21). On an update it is the
    /// whole new value, so the routine editor always passes the one it shows. A routine of a project
    /// takes the project's 카테고리 and 세부 카테고리, whatever the two IDs above say.
    var projectID: UUID? = nil

    /// The reduced and minimum lengths to store with a routine's one length `normal` (2026-11-22).
    /// Planning reads neither, and they stay only so the stored order normal ≥ reduced ≥ minimum
    /// holds: a new routine (nil values) stores `normal` in both, and a shorter `normal` lowers the
    /// stored values just enough.
    static func storedShorterLengths(
        normal: Int,
        reduced: Int?,
        minimum: Int?
    ) -> (reduced: Int, minimum: Int) {
        let keptReduced = min(reduced ?? normal, normal)
        return (keptReduced, min(minimum ?? keptReduced, keptReduced))
    }
}

struct RecurringTimePatternWriteValues: Sendable, Equatable {
    let label: String
    let kind: RecurringTimePatternKind
    let weekdays: RecurringWeekdaySet
    let timeShape: RecurringLocalTimeShape
    let treatment: RecurringTimePatternTreatment
    let activeStartDateKey: String?
    let activeEndDateKey: String?
    let travelBeforeMinutes: Int
    let travelAfterMinutes: Int
    let origin: RecurringTimePatternOrigin
    let provenance: RecurringTimePatternProvenance?
    /// The item's 카테고리, or nil for none (2026-11-20). First Run never sets it. On an update it
    /// is the whole new value, so the 보호 일정 editor always passes the one it shows.
    var lifeAreaID: UUID? = nil
    /// The project the item belongs to, or nil for none (2026-11-21), passed the same way. An item of a
    /// project takes the project's 카테고리, whatever `lifeAreaID` says.
    var projectID: UUID? = nil
    /// The routine or task a usual-week slot points to (U1, 2026-12-05), passed the same way.
    var routineID: UUID? = nil
    var workItemID: UUID? = nil

    func value(
        id: UUID,
        createdAt: Date,
        updatedAt: Date
    ) throws -> RecurringTimePatternValue {
        try RecurringTimePatternValue(
            id: id,
            label: label,
            kind: kind,
            weekdays: weekdays,
            timeShape: timeShape,
            treatment: treatment,
            activeStartDateKey: activeStartDateKey,
            activeEndDateKey: activeEndDateKey,
            travelBeforeMinutes: travelBeforeMinutes,
            travelAfterMinutes: travelAfterMinutes,
            origin: origin,
            provenance: provenance,
            lifeAreaID: lifeAreaID,
            projectID: projectID,
            routineID: routineID,
            workItemID: workItemID,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

extension RecurringTimePatternValue {
    /// The same item with another 카테고리 and project, to tell a change of those two labels alone
    /// from any other.
    func withLabels(lifeAreaID: UUID?, projectID: UUID?) throws -> RecurringTimePatternValue {
        try RecurringTimePatternValue(
            id: id,
            label: label,
            kind: kind,
            weekdays: weekdays,
            timeShape: timeShape,
            treatment: treatment,
            activeStartDateKey: activeStartDateKey,
            activeEndDateKey: activeEndDateKey,
            travelBeforeMinutes: travelBeforeMinutes,
            travelAfterMinutes: travelAfterMinutes,
            origin: origin,
            provenance: provenance,
            lifeAreaID: lifeAreaID,
            projectID: projectID,
            routineID: routineID,
            workItemID: workItemID,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

struct PlanningWriteReceipt: Sendable, Equatable {
    let id: UUID
    let updatedAt: Date
}

/// A 카테고리 as the 보호 일정 forms and the timeline colors read it (2026-11-20).
struct LifeAreaListEntry: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    let isArchived: Bool
    /// The stored color (2026-11-21), or nil for none. The timeline draws it only while the 카테고리
    /// is active.
    var color: LifeAreaColor? = nil
    /// The icon the 카테고리 stores (2026-11-21), which a choice list draws on its tile, or nil.
    var symbolName: String? = nil
}

extension ScheduleStoreActor {
    /// The 보호 일정 items: protected and unavailable time, without the usual week's slots.
    func fetchRecurringTimePatterns() throws -> [RecurringTimePatternValue] {
        try modelContext.fetch(FetchDescriptor<RecurringTimePattern>())
            .map { try $0.value() }
            .filter { !$0.treatment.isUsualWeekSlot }
            .sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// Every 카테고리: the active ones first, in the order 관리 › 카테고리 lists them, then the
    /// archived ones in the same order.
    func fetchLifeAreaList() throws -> [LifeAreaListEntry] {
        try modelContext.fetch(FetchDescriptor<LifeArea>())
            .sorted {
                if ($0.archivedAt == nil) != ($1.archivedAt == nil) { return $0.archivedAt == nil }
                if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
            .map {
                LifeAreaListEntry(
                    id: $0.id,
                    name: $0.name,
                    isArchived: $0.archivedAt != nil,
                    color: $0.colorHex.flatMap(LifeAreaColor.init(hex:)),
                    symbolName: $0.symbolName
                )
            }
    }

    /// Every project, in the order the 프로젝트 pickers list them (2026-11-21).
    func fetchProjectLinkList() throws -> [ProjectLinkEntry] {
        ProjectLinkEntry.list(try modelContext.fetch(FetchDescriptor<Project>()))
    }

    /// The name of the project each 할 일 and each 루틴 is in, by the item (2026-12-03). A block keeps the
    /// name its project had when it was planned, and a 루틴's block keeps none.
    func fetchProjectTitlesByItem() throws -> [UUID: String] {
        let projects = try modelContext.fetch(FetchDescriptor<Project>())
        var titles: [UUID: String] = [:]
        for project in projects {
            for item in project.workItems ?? [] { titles[item.id] = project.title }
        }
        let projectTitles = Dictionary(projects.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        for routine in try modelContext.fetch(FetchDescriptor<Routine>()) {
            if let projectID = routine.projectID { titles[routine.id] = projectTitles[projectID] }
        }
        return titles
    }

    func createRecurringTimePattern(
        values: RecurringTimePatternWriteValues,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let trustBaseline = try planningTrustSourceBaseline()
        let values = try planningFollowingProject(values, currentProjectID: nil)
        try planningRequireActiveLifeArea(values.lifeAreaID)
        let value = try values.value(id: UUID(), createdAt: date, updatedAt: date)
        let pattern = RecurringTimePattern(value)
        modelContext.insert(pattern)
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return PlanningWriteReceipt(id: pattern.id, updatedAt: pattern.updatedAt)
    }

    /// A new 카테고리 must be active. The one the item already has is kept as it is, even if it was
    /// archived or deleted since. A change of the 카테고리 alone leaves `updatedAt` as it was: the
    /// planning revision reads `updatedAt`, and the 카테고리 only colors the item, so a proposal made
    /// before stays valid (2026-11-20). Like a change of the name, it records no 변경 기록 entry.
    /// The project only labels the item too, so a change of the project, with the 카테고리 it brings,
    /// is kept the same way (2026-11-21).
    func updateRecurringTimePattern(
        id: UUID,
        values: RecurringTimePatternWriteValues,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let pattern = try planningRecurringTimePattern(id: id)
        let current = try pattern.value()
        let values = try planningFollowingProject(values, currentProjectID: current.projectID)
        let requested = try values.value(
            id: pattern.id,
            createdAt: pattern.createdAt,
            updatedAt: pattern.updatedAt
        )
        guard current != requested else {
            return PlanningWriteReceipt(id: pattern.id, updatedAt: pattern.updatedAt)
        }
        if requested.lifeAreaID != current.lifeAreaID {
            try planningRequireActiveLifeArea(requested.lifeAreaID)
        }
        let trustBaseline = try planningTrustSourceBaseline()
        // A slot's project is what it points to, not a label (USUAL_WEEK_PLAN §1.1).
        if !current.treatment.isUsualWeekSlot, !requested.treatment.isUsualWeekSlot,
           try requested.withLabels(lifeAreaID: current.lifeAreaID, projectID: current.projectID) == current {
            pattern.lifeAreaID = requested.lifeAreaID
            pattern.projectID = requested.projectID
        } else {
            pattern.apply(try values.value(
                id: pattern.id,
                createdAt: pattern.createdAt,
                updatedAt: date
            ))
        }
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return PlanningWriteReceipt(id: pattern.id, updatedAt: pattern.updatedAt)
    }

    /// A 보호 일정 item may take only an existing, active 카테고리, or none.
    func planningRequireActiveLifeArea(_ id: UUID?) throws {
        guard let id else { return }
        guard let area = try planningLifeArea(id: id), area.archivedAt == nil else {
            throw DomainValidationError.cannotAssignRecurringTimePatternToUnavailableLifeArea
        }
    }

    /// The values of a 보호 일정 item with the 카테고리 of its project, when it has one that exists
    /// (2026-11-21): while linked, the item's 카테고리 is the project's.
    func planningFollowingProject(
        _ values: RecurringTimePatternWriteValues,
        currentProjectID: UUID?
    ) throws -> RecurringTimePatternWriteValues {
        guard let project = try planningLinkedProject(values.projectID, current: currentProjectID) else {
            return values
        }
        var values = values
        values.lifeAreaID = project.lifeArea?.id
        return values
    }

    /// The project a routine or a 보호 일정 item is linked to, or nil for none or one that is gone
    /// (2026-11-21). A new link takes a project that exists, is not archived, and is not 완료: 집중,
    /// 유지, or 보류. The link the item already has is kept as it is, even if its project was finished,
    /// archived, or deleted since.
    func planningLinkedProject(_ id: UUID?, current: UUID?) throws -> Project? {
        guard let id else { return nil }
        var descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 2
        let matches = try modelContext.fetch(descriptor)
        let project = matches.count == 1 ? matches[0] : nil
        if id == current { return project }
        guard let project, project.archivedAt == nil, project.classification.isOpen else {
            throw DomainValidationError.cannotLinkToUnavailableProject
        }
        return project
    }

    /// The projects whose routines rest (2026-11-21): 보류, 완료, and archived ones. Weekly planning
    /// gives a routine of one nothing, as it gives a dormant routine nothing, and the routine stays as
    /// it is. A routine whose `projectID` names no project has none and plans by its own count.
    func planningRestingProjectIDs() throws -> Set<UUID> {
        Set(try modelContext.fetch(FetchDescriptor<Project>()).filter(\.restsItsRoutines).map(\.id))
    }

    /// Whether `routine` rests with its project, as `planningRestingProjectIDs` reads it.
    func planningRoutineRestsWithProject(_ routine: Routine) throws -> Bool {
        guard let id = routine.projectID else { return false }
        return try planningRestingProjectIDs().contains(id)
    }

    func deleteRecurringTimePattern(
        id: UUID,
        at date: Date
    ) throws {
        let pattern = try planningRecurringTimePattern(id: id)
        let trustBaseline = try planningTrustSourceBaseline()
        modelContext.delete(pattern)
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
    }

    /// `planningDefault`, from 관리 (step 1 S6), is the project's level, saved with it.
    func createProject(
        values: ProjectWriteValues,
        planningDefault: PlanningDefaultValues? = nil,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let trustBaseline = try planningTrustSourceBaseline()
        let title = try planningProjectTitle(values.title)
        guard let lifeAreaID = values.lifeAreaID else {
            throw DomainValidationError.projectLifeAreaRequired
        }
        guard let lifeArea = try planningLifeArea(id: lifeAreaID),
              lifeArea.archivedAt == nil else {
            throw DomainValidationError.cannotAssignProjectToArchivedLifeArea
        }
        let category = try planningItemActivityCategory(
            id: values.activityCategoryID,
            current: nil,
            lifeArea: lifeArea
        )
        let active = try planningProjects(scope: .activeOnly)
            .filter { $0.paceState == values.paceState }
        let project = Project(
            title: title,
            notes: planningOptionalText(values.notes),
            outcome: planningOptionalText(values.outcome),
            completionCriteria: planningOptionalText(values.completionCriteria),
            deadline: values.deadline,
            status: values.status,
            paceState: values.paceState,
            sortOrder: (active.map(\.sortOrder).max() ?? -1) + 1,
            lifeArea: lifeArea,
            activityCategory: category,
            createdAt: date
        )
        modelContext.insert(project)
        let intentTrust = try planningStagedOrRolledBack {
            try planningDefault.flatMap {
                try planningStage($0, of: .project(projectID: project.id), amount: nil, at: date)
            }
        }
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date, intentTrust: intentTrust)
        return PlanningWriteReceipt(id: project.id, updatedAt: project.updatedAt)
    }

    /// `planningDefault`, from 관리 (step 1 S6), is the project's level when it changes, saved in the
    /// same save: a failure writes neither.
    func updateProject(
        id: UUID,
        values: ProjectWriteValues,
        planningDefault: PlanningDefaultValues? = nil,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let project = try planningProject(id: id)
        let trustBaseline = try planningTrustSourceBaseline()
        let title = try planningProjectTitle(values.title)
        guard let lifeAreaID = values.lifeAreaID else {
            throw DomainValidationError.projectLifeAreaRequired
        }
        guard let lifeArea = try planningLifeArea(id: lifeAreaID),
              lifeArea.archivedAt == nil else {
            throw DomainValidationError.cannotAssignProjectToArchivedLifeArea
        }
        let category = try planningItemActivityCategory(
            id: values.activityCategoryID,
            current: project.activityCategory,
            lifeArea: lifeArea
        )

        let originalPace = project.paceState
        let movesGroup = project.archivedAt == nil && originalPace != values.paceState
        let origin = movesGroup
            ? try planningProjects(scope: .activeOnly)
                .filter { $0.paceState == originalPace && $0.id != project.id }
            : []
        let destinationOrder = movesGroup
            ? (try planningProjects(scope: .activeOnly)
                .filter { $0.paceState == values.paceState }
                .map(\.sortOrder).max() ?? -1) + 1
            : project.sortOrder
        let movesCategory = project.lifeArea?.id != lifeArea.id
            || project.activityCategory?.id != category?.id
        let slotDetails = try planningSlotDetails(ofProject: project.id)

        project.title = title
        // The project's slot blocks are named for it, so they take a new name as a task's take its.
        for detail in slotDetails
        where detail.projectTitleSnapshot != title || detail.scheduledBlock?.title != title {
            detail.projectTitleSnapshot = title
            detail.scheduledBlock?.title = title
            detail.scheduledBlock?.updatedAt = date
        }
        project.notes = planningOptionalText(values.notes)
        project.outcome = planningOptionalText(values.outcome)
        project.completionCriteria = planningOptionalText(values.completionCriteria)
        project.deadline = values.deadline
        project.status = values.status
        project.paceState = values.paceState
        project.sortOrder = destinationOrder
        project.lifeArea = lifeArea
        project.activityCategory = category
        project.updatedAt = date
        if movesCategory {
            // The blocks of the project's steps and its slot blocks, in every week, go with it.
            planningMoveBlocks(
                (project.workItems ?? []).flatMap(planningBlocks(of:)) + slotDetails.compactMap(\.scheduledBlock),
                toLifeArea: lifeArea,
                activityCategory: category,
                at: date
            )
            // So do its routines and 보호 일정 (2026-11-21).
            try planningMoveLinkedItems(
                ofProject: project.id,
                toLifeArea: lifeArea,
                activityCategory: category,
                at: date
            )
        }
        planningNormalizeProjects(origin, at: date)
        let intentTrust = try planningStagedOrRolledBack {
            try planningDefault.flatMap {
                try planningStage($0, of: .project(projectID: project.id), amount: nil, at: date)
            }
        }
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date, intentTrust: intentTrust)
        return PlanningWriteReceipt(id: project.id, updatedAt: project.updatedAt)
    }

    func archiveProject(id: UUID, at date: Date) throws -> PlanningWriteReceipt {
        let project = try planningProject(id: id)
        guard project.archivedAt == nil else {
            return PlanningWriteReceipt(id: project.id, updatedAt: project.updatedAt)
        }
        let trustBaseline = try planningTrustSourceBaseline()
        let remaining = try planningProjects(scope: .activeOnly)
            .filter { $0.paceState == project.paceState && $0.id != project.id }
        project.archivedAt = date
        project.updatedAt = date
        planningNormalizeProjects(remaining, at: date)
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return PlanningWriteReceipt(id: project.id, updatedAt: project.updatedAt)
    }

    func restoreProject(id: UUID, at date: Date) throws -> PlanningWriteReceipt {
        let project = try planningProject(id: id)
        guard project.archivedAt != nil else {
            return PlanningWriteReceipt(id: project.id, updatedAt: project.updatedAt)
        }
        let trustBaseline = try planningTrustSourceBaseline()
        guard let lifeArea = project.lifeArea else {
            throw DomainValidationError.projectLifeAreaRequired
        }
        guard lifeArea.archivedAt == nil else {
            throw DomainValidationError.cannotRestoreProjectWhileLifeAreaIsArchived
        }
        let group = try planningProjects(scope: .activeOnly)
            .filter { $0.paceState == project.paceState }
        project.sortOrder = (group.map(\.sortOrder).max() ?? -1) + 1
        project.archivedAt = nil
        project.updatedAt = date
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return PlanningWriteReceipt(id: project.id, updatedAt: project.updatedAt)
    }

    func deleteArchivedProject(id: UUID, at date: Date = Date()) throws {
        let project = try planningProject(id: id)
        guard project.archivedAt != nil else {
            throw DomainValidationError.projectPermanentDeleteRequiresArchive
        }
        let trustBaseline = try planningTrustSourceBaseline()
        // Its routines and 보호 일정 lose the link in the same save and keep the 카테고리 they have
        // (2026-11-21). A routine of it rested while it was archived and plans by its own count again.
        for routine in try planningRoutines(scope: .all) where routine.projectID == project.id {
            routine.projectID = nil
            routine.updatedAt = date
        }
        for pattern in try modelContext.fetch(FetchDescriptor<RecurringTimePattern>())
        where pattern.projectID == project.id {
            pattern.projectID = nil
        }
        modelContext.delete(project)
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
    }

    func reorderProjects(ids: [UUID], paceState: PaceState, at date: Date) throws {
        let trustBaseline = try planningTrustSourceBaseline()
        guard Set(ids).count == ids.count else {
            throw DomainValidationError.projectReorderContainsDuplicateID
        }
        let requested = try ids.map(planningProject(id:))
        guard requested.allSatisfy({ $0.archivedAt == nil }) else {
            throw DomainValidationError.projectReorderContainsArchivedProject
        }
        guard requested.allSatisfy({ $0.paceState == paceState }) else {
            throw DomainValidationError.projectReorderContainsDifferentPaceState
        }
        let current = try planningProjects(scope: .activeOnly)
            .filter { $0.paceState == paceState }
        guard Set(ids) == Set(current.map(\.id)) else {
            throw DomainValidationError.projectReorderMustContainEntireActiveGroup
        }
        let byID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        var changed = false
        for (order, id) in ids.enumerated() {
            guard let project = byID[id] else { continue }
            guard project.archivedAt == nil else {
                throw DomainValidationError.projectReorderContainsArchivedProject
            }
            guard project.paceState == paceState else {
                throw DomainValidationError.projectReorderContainsDifferentPaceState
            }
            if project.sortOrder != order {
                project.sortOrder = order
                project.updatedAt = date
                changed = true
            }
        }
        if changed {
            try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        }
    }

    func createProjectStep(
        projectID: UUID,
        values: ProjectStepWriteValues,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let trustBaseline = try planningTrustSourceBaseline()
        let project = try planningActiveProject(id: projectID)
        let title = try planningStepTitle(values.title)
        try planningValidateEstimate(values.estimatedMinutes)
        let estimatedMinutes = values.estimatedMinutes == 0
            ? nil
            : values.estimatedMinutes
        let steps = try planningSteps(projectID: projectID)
        let step = ProjectStep(
            title: title,
            notes: planningOptionalText(values.notes),
            status: values.status,
            estimatedMinutes: estimatedMinutes,
            isCritical: values.isCritical,
            sortOrder: (steps.map(\.sortOrder).max() ?? -1) + 1,
            completedAt: values.status == .completed ? date : nil,
            project: project,
            createdAt: date
        )
        modelContext.insert(step)
        project.updatedAt = date
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return PlanningWriteReceipt(id: step.id, updatedAt: step.updatedAt)
    }

    func updateProjectStep(
        id: UUID,
        title: String,
        notes: String?,
        estimatedMinutes: Int,
        isCritical: Bool,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let step = try planningStep(id: id)
        let trustBaseline = try planningTrustSourceBaseline()
        guard let project = step.project, project.archivedAt == nil else {
            throw DomainValidationError.cannotModifyStepsOfArchivedProject
        }
        try planningValidateEstimate(estimatedMinutes)
        let newTitle = try planningStepTitle(title)
        let renames = step.title != newTitle
        step.title = newTitle
        step.notes = planningOptionalText(notes)
        step.estimatedMinutes = estimatedMinutes == 0 ? nil : estimatedMinutes
        step.isCritical = isCritical
        step.updatedAt = date
        project.updatedAt = date
        if renames {
            planningRenameBlocks(of: step, at: date)
        }
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return PlanningWriteReceipt(id: step.id, updatedAt: step.updatedAt)
    }

    func setProjectStepStatus(
        id: UUID,
        status: WorkItemStatus,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let step = try planningStep(id: id)
        let trustBaseline = try planningTrustSourceBaseline()
        guard let project = step.project, project.archivedAt == nil else {
            throw DomainValidationError.cannotModifyStepsOfArchivedProject
        }
        step.status = status
        step.completedAt = status == .completed ? date : nil
        step.updatedAt = date
        project.updatedAt = date
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return PlanningWriteReceipt(id: step.id, updatedAt: step.updatedAt)
    }

    func deleteProjectStep(id: UUID, at date: Date) throws {
        let step = try planningStep(id: id)
        let trustBaseline = try planningTrustSourceBaseline()
        guard let project = step.project, project.archivedAt == nil else {
            throw DomainValidationError.cannotModifyStepsOfArchivedProject
        }
        let remaining = try planningSteps(projectID: project.id).filter { $0.id != step.id }
        modelContext.delete(step)
        planningNormalizeSteps(remaining, at: date)
        project.updatedAt = date
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
    }

    func reorderProjectSteps(
        ids: [UUID],
        projectID: UUID,
        at date: Date
    ) throws {
        let trustBaseline = try planningTrustSourceBaseline()
        _ = try planningActiveProject(id: projectID)
        guard Set(ids).count == ids.count else {
            throw DomainValidationError.projectStepReorderContainsDuplicateID
        }
        let requested = try ids.map(planningStep(id:))
        guard requested.allSatisfy({ $0.project?.id == projectID }) else {
            throw DomainValidationError.projectStepReorderContainsDifferentProject
        }
        let current = try planningSteps(projectID: projectID)
        guard Set(ids) == Set(current.map(\.id)) else {
            throw DomainValidationError.projectStepReorderMustContainEntireProject
        }
        let byID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        var changed = false
        for (order, id) in ids.enumerated() {
            guard let step = byID[id], step.project?.id == projectID else {
                throw DomainValidationError.projectStepReorderContainsDifferentProject
            }
            if step.sortOrder != order {
                step.sortOrder = order
                step.updatedAt = date
                changed = true
            }
        }
        if changed {
            let project = try planningProject(id: projectID)
            project.updatedAt = date
            try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        }
    }

    /// `planningDefault`, from 관리 (step 1 S6), is the routine's level and 최소, saved with it.
    func createRoutine(
        values: RoutineWriteValues,
        planningDefault: PlanningDefaultValues? = nil,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let trustBaseline = try planningTrustSourceBaseline()
        let relationships = try planningRoutineRelationships(values)
        let active = try planningRoutines(scope: .activeOnly)
            .filter { $0.paceState == values.paceState }
        let routine = Routine(
            title: try planningRoutineTitle(values.title),
            notes: planningOptionalText(values.notes),
            paceState: values.paceState,
            normalMinutes: values.normalMinutes,
            reducedMinutes: values.reducedMinutes,
            minimumMinutes: values.minimumMinutes,
            targetOccurrencesPerWeek: values.targetOccurrencesPerWeek,
            sortOrder: (active.map(\.sortOrder).max() ?? -1) + 1,
            lifeArea: relationships.lifeArea,
            activityCategory: relationships.category,
            projectID: relationships.projectID,
            createdAt: date
        )
        modelContext.insert(routine)
        let intentTrust = try planningStagedOrRolledBack {
            try planningDefault.flatMap {
                try planningStage(
                    $0, of: .routine(routineID: routine.id), amount: values.targetOccurrencesPerWeek, at: date
                )
            }
        }
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date, intentTrust: intentTrust)
        return PlanningWriteReceipt(id: routine.id, updatedAt: routine.updatedAt)
    }

    /// `planningDefault`, from 관리 (step 1 S6), is the routine's level and 최소 when they or its weekly
    /// target change, saved in the same save: a failure writes neither.
    func updateRoutine(
        id: UUID,
        values: RoutineWriteValues,
        planningDefault: PlanningDefaultValues? = nil,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        let routine = try planningRoutine(id: id)
        let trustBaseline = try planningTrustSourceBaseline()
        let relationships = try planningRoutineRelationships(values, currentProjectID: routine.projectID)
        let originalPace = routine.paceState
        let movesGroup = routine.archivedAt == nil && originalPace != values.paceState
        let origin = movesGroup
            ? try planningRoutines(scope: .activeOnly)
                .filter { $0.paceState == originalPace && $0.id != routine.id }
            : []
        let destinationOrder = movesGroup
            ? (try planningRoutines(scope: .activeOnly)
                .filter { $0.paceState == values.paceState }
                .map(\.sortOrder).max() ?? -1) + 1
            : routine.sortOrder
        let movesCategory = routine.lifeArea?.id != relationships.lifeArea?.id
            || routine.activityCategory?.id != relationships.category?.id
        let title = try planningRoutineTitle(values.title)
        let renames = routine.title != title
        routine.title = title
        routine.notes = planningOptionalText(values.notes)
        routine.paceState = values.paceState
        routine.normalMinutes = values.normalMinutes
        routine.reducedMinutes = values.reducedMinutes
        routine.minimumMinutes = values.minimumMinutes
        routine.targetOccurrencesPerWeek = values.targetOccurrencesPerWeek
        routine.sortOrder = destinationOrder
        routine.lifeArea = relationships.lifeArea
        routine.activityCategory = relationships.category
        routine.projectID = relationships.projectID
        routine.updatedAt = date
        if movesCategory {
            // Every occurrence of the routine, in every week, takes the new category and 세부 카테고리.
            for block in (routine.occurrences ?? []).compactMap(\.scheduledBlock)
            where block.lifeArea?.id != relationships.lifeArea?.id
                || block.activityCategory?.id != relationships.category?.id {
                block.lifeArea = relationships.lifeArea
                block.activityCategory = relationships.category
                block.updatedAt = date
            }
        }
        if renames {
            planningRenameOccurrences(of: routine, at: date)
        }
        planningNormalizeRoutines(origin, at: date)
        let intentTrust = try planningStagedOrRolledBack {
            try planningDefault.flatMap {
                try planningStage(
                    $0, of: .routine(routineID: routine.id), amount: values.targetOccurrencesPerWeek, at: date
                )
            }
        }
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date, intentTrust: intentTrust)
        return PlanningWriteReceipt(id: routine.id, updatedAt: routine.updatedAt)
    }

    func archiveRoutine(id: UUID, at date: Date) throws -> PlanningWriteReceipt {
        let routine = try planningRoutine(id: id)
        guard routine.archivedAt == nil else {
            return PlanningWriteReceipt(id: routine.id, updatedAt: routine.updatedAt)
        }
        let trustBaseline = try planningTrustSourceBaseline()
        let remaining = try planningRoutines(scope: .activeOnly)
            .filter { $0.paceState == routine.paceState && $0.id != routine.id }
        routine.archivedAt = date
        routine.updatedAt = date
        planningNormalizeRoutines(remaining, at: date)
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return PlanningWriteReceipt(id: routine.id, updatedAt: routine.updatedAt)
    }

    func restoreRoutine(id: UUID, at date: Date) throws -> PlanningWriteReceipt {
        let routine = try planningRoutine(id: id)
        guard routine.archivedAt != nil else {
            return PlanningWriteReceipt(id: routine.id, updatedAt: routine.updatedAt)
        }
        let trustBaseline = try planningTrustSourceBaseline()
        guard let lifeArea = routine.lifeArea else {
            throw DomainValidationError.routineLifeAreaRequired
        }
        guard lifeArea.archivedAt == nil else {
            throw DomainValidationError.cannotRestoreRoutineWhileLifeAreaIsArchived
        }
        guard routine.activityCategory?.archivedAt == nil else {
            throw DomainValidationError.cannotRestoreRoutineWhileActivityCategoryIsArchived
        }
        try planningValidateRelationship(
            lifeArea: routine.lifeArea,
            category: routine.activityCategory
        )
        let group = try planningRoutines(scope: .activeOnly)
            .filter { $0.paceState == routine.paceState }
        routine.sortOrder = (group.map(\.sortOrder).max() ?? -1) + 1
        routine.archivedAt = nil
        routine.updatedAt = date
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return PlanningWriteReceipt(id: routine.id, updatedAt: routine.updatedAt)
    }

    func deleteArchivedRoutine(id: UUID, at date: Date = Date()) throws {
        let routine = try planningRoutine(id: id)
        guard routine.archivedAt != nil else {
            throw DomainValidationError.routinePermanentDeleteRequiresArchive
        }
        let trustBaseline = try planningTrustSourceBaseline()
        modelContext.delete(routine)
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
    }

    func reorderRoutines(ids: [UUID], paceState: PaceState, at date: Date) throws {
        let trustBaseline = try planningTrustSourceBaseline()
        guard Set(ids).count == ids.count else {
            throw DomainValidationError.routineReorderContainsDuplicateID
        }
        let requested = try ids.map(planningRoutine(id:))
        guard requested.allSatisfy({ $0.archivedAt == nil }) else {
            throw DomainValidationError.routineReorderContainsArchivedRoutine
        }
        guard requested.allSatisfy({ $0.paceState == paceState }) else {
            throw DomainValidationError.routineReorderContainsDifferentPaceState
        }
        let current = try planningRoutines(scope: .activeOnly)
            .filter { $0.paceState == paceState }
        guard Set(ids) == Set(current.map(\.id)) else {
            throw DomainValidationError.routineReorderMustContainEntireActiveGroup
        }
        let byID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        var changed = false
        for (order, id) in ids.enumerated() {
            guard let routine = byID[id] else { continue }
            guard routine.archivedAt == nil else {
                throw DomainValidationError.routineReorderContainsArchivedRoutine
            }
            guard routine.paceState == paceState else {
                throw DomainValidationError.routineReorderContainsDifferentPaceState
            }
            if routine.sortOrder != order {
                routine.sortOrder = order
                routine.updatedAt = date
                changed = true
            }
        }
        if changed {
            try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        }
    }

    private func planningProject(id: UUID) throws -> Project {
        let id = id
        var descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 2
        let matches = try modelContext.fetch(descriptor)
        guard matches.count == 1, let project = matches.first else {
            throw DomainValidationError.cannotModifyStepsOfArchivedProject
        }
        return project
    }

    private func planningActiveProject(id: UUID) throws -> Project {
        let project = try planningProject(id: id)
        guard project.archivedAt == nil else {
            throw DomainValidationError.cannotModifyStepsOfArchivedProject
        }
        return project
    }

    private func planningStep(id: UUID) throws -> ProjectStep {
        let id = id
        var descriptor = FetchDescriptor<ProjectStep>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 2
        let matches = try modelContext.fetch(descriptor)
        guard matches.count == 1, let step = matches.first else {
            throw DomainValidationError.cannotModifyStepsOfArchivedProject
        }
        guard step.hasValidPersistedStatus,
              step.hasValidPersistedDeadline,
              (try? WorkItemDomainValidator.validate(step)) == .projectLinked else {
            throw DomainValidationError.cannotModifyStepsOfArchivedProject
        }
        return step
    }

    private func planningRoutine(id: UUID) throws -> Routine {
        let id = id
        var descriptor = FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 2
        let matches = try modelContext.fetch(descriptor)
        guard matches.count == 1, let routine = matches.first else {
            throw DomainValidationError.routinePermanentDeleteRequiresArchive
        }
        return routine
    }

    private func planningLifeArea(id: UUID?) throws -> LifeArea? {
        guard let requestedID = id else { return nil }
        var descriptor = FetchDescriptor<LifeArea>(
            predicate: #Predicate { $0.id == requestedID }
        )
        descriptor.fetchLimit = 2
        let matches = try modelContext.fetch(descriptor)
        return matches.count == 1 ? matches[0] : nil
    }

    private func planningCategory(id: UUID?) throws -> ActivityCategory? {
        guard let requestedID = id else { return nil }
        var descriptor = FetchDescriptor<ActivityCategory>(
            predicate: #Predicate { $0.id == requestedID }
        )
        descriptor.fetchLimit = 2
        let matches = try modelContext.fetch(descriptor)
        return matches.count == 1 ? matches[0] : nil
    }

    func planningProjects(scope: ArchiveScope) throws -> [Project] {
        let all = try modelContext.fetch(FetchDescriptor<Project>())
        switch scope {
        case .activeOnly: return all.filter { $0.archivedAt == nil }
        case .archivedOnly: return all.filter { $0.archivedAt != nil }
        case .all: return all
        }
    }

    func planningRoutines(scope: ArchiveScope) throws -> [Routine] {
        let all = try modelContext.fetch(FetchDescriptor<Routine>())
        switch scope {
        case .activeOnly: return all.filter { $0.archivedAt == nil }
        case .archivedOnly: return all.filter { $0.archivedAt != nil }
        case .all: return all
        }
    }

    private func planningSteps(projectID: UUID) throws -> [ProjectStep] {
        let projectID = projectID
        let values = try modelContext.fetch(
            FetchDescriptor<ProjectStep>(
                predicate: #Predicate { $0.project?.id == projectID }
            )
        )
        guard values.allSatisfy({ step in
            step.hasValidPersistedStatus
                && step.hasValidPersistedDeadline
                && (try? WorkItemDomainValidator.validate(step)) == .projectLinked
        }) else {
            throw DomainValidationError.cannotModifyStepsOfArchivedProject
        }
        return values
    }

    /// The 카테고리, 세부 카테고리, and project a routine is saved with. A routine of a project takes the
    /// project's 카테고리 and its 세부 카테고리 while that one is active, and none when it is archived
    /// (2026-11-21); `currentProjectID` is the link the routine already has, which it may keep.
    func planningRoutineRelationships(
        _ values: RoutineWriteValues,
        currentProjectID: UUID? = nil
    ) throws -> (lifeArea: LifeArea?, category: ActivityCategory?, projectID: UUID?) {
        let durationValues = [
            values.normalMinutes,
            values.reducedMinutes,
            values.minimumMinutes,
        ]
        if durationValues.allSatisfy({ $0 == nil }) {
            // Unknown is first-class. No default duration is persisted.
        } else if let normal = values.normalMinutes,
                  let reduced = values.reducedMinutes,
                  let minimum = values.minimumMinutes {
            guard minimum > 0 else {
                throw DomainValidationError.routineMinimumMinutesMustBePositive
            }
            guard normal >= reduced, reduced >= minimum else {
                throw DomainValidationError.routineDurationsOutOfOrder
            }
        } else {
            throw DomainValidationError.routineDurationsOutOfOrder
        }
        guard (0...7).contains(values.targetOccurrencesPerWeek) else {
            throw DomainValidationError.routineTargetOccurrencesOutOfRange(
                values.targetOccurrencesPerWeek
            )
        }
        let project = try planningLinkedProject(values.projectID, current: currentProjectID)
        let requestedLifeAreaID = project.map { $0.lifeArea?.id } ?? values.lifeAreaID
        let requestedCategoryID = project.map {
            $0.activityCategory.flatMap { $0.archivedAt == nil ? $0.id : nil }
        } ?? values.activityCategoryID
        guard let lifeAreaID = requestedLifeAreaID else {
            throw DomainValidationError.routineLifeAreaRequired
        }
        let lifeArea = try planningLifeArea(id: lifeAreaID)
        let category = try planningCategory(id: requestedCategoryID)
        guard let lifeArea, lifeArea.archivedAt == nil else {
            throw DomainValidationError.cannotAssignRoutineToArchivedLifeArea
        }
        guard category?.archivedAt == nil else {
            throw DomainValidationError.cannotAssignRoutineToArchivedActivityCategory
        }
        try planningValidateRelationship(lifeArea: lifeArea, category: category)
        return (lifeArea, category, values.projectID)
    }

    /// Gives the routines and 보호 일정 of a project the 카테고리 it now has, as its 할 일 follow it
    /// (2026-11-21). A routine takes the 세부 카테고리 too, and its occurrences in every week go with it,
    /// as the routine editor moves them. A 보호 일정 item keeps its version: the 카테고리 only labels it.
    func planningMoveLinkedItems(
        ofProject projectID: UUID,
        toLifeArea lifeArea: LifeArea,
        activityCategory: ActivityCategory?,
        at date: Date
    ) throws {
        let category = activityCategory?.archivedAt == nil ? activityCategory : nil
        for routine in try planningRoutines(scope: .all)
        where routine.projectID == projectID
            && (routine.lifeArea?.id != lifeArea.id || routine.activityCategory?.id != category?.id) {
            routine.lifeArea = lifeArea
            routine.activityCategory = category
            routine.updatedAt = date
            planningMoveBlocks(
                (routine.occurrences ?? []).compactMap(\.scheduledBlock),
                toLifeArea: lifeArea,
                activityCategory: category,
                at: date
            )
        }
        for pattern in try modelContext.fetch(FetchDescriptor<RecurringTimePattern>())
        where pattern.projectID == projectID && pattern.lifeAreaID != lifeArea.id {
            pattern.lifeAreaID = lifeArea.id
        }
    }

    private func planningValidateRelationship(
        lifeArea: LifeArea?,
        category: ActivityCategory?
    ) throws {
        if let category, category.lifeArea?.id != lifeArea?.id {
            throw DomainValidationError.routineCategoryLifeAreaMismatch
        }
    }

    /// The blocks that stand for a work item's time: planned, cancelled, and superseded, before and
    /// after now.
    func planningBlocks(of item: WorkItem) -> [ScheduledBlock] {
        (item.workBlocks ?? []).compactMap(\.scheduledBlock)
    }

    /// The details of a project's slot blocks (`docs/USUAL_WEEK_PLAN.md` §1.4), which name the project
    /// and no task, so that no task's list holds them. A block whose task was deleted keeps the task's
    /// ID and is not one of them.
    func planningSlotDetails(ofProject projectID: UUID) throws -> [ProjectWorkBlock] {
        let id: UUID? = projectID
        return try modelContext.fetch(FetchDescriptor<ProjectWorkBlock>(
            predicate: #Predicate { $0.projectIDSnapshot == id && $0.workItemIDSnapshot == nil }
        )).filter { $0.workItem == nil }
    }

    /// Gives a work item's blocks, and their records of it, the name the item now has: a rename reaches
    /// every block, in every plan state, before and after now (박건, 2026-11-27). A block is touched
    /// only when its name or its record's differs, and only they and its version move.
    func planningRenameBlocks(of item: WorkItem, at date: Date) {
        for record in item.workBlocks ?? []
        where record.workItemTitleSnapshot != item.title || record.scheduledBlock?.title != item.title {
            record.workItemTitleSnapshot = item.title
            record.scheduledBlock?.title = item.title
            record.scheduledBlock?.updatedAt = date
        }
    }

    /// Gives a routine's occurrences, and their blocks, the name the routine now has, as
    /// `planningRenameBlocks` does for a work item's.
    func planningRenameOccurrences(of routine: Routine, at date: Date) {
        for occurrence in routine.occurrences ?? []
        where occurrence.titleSnapshot != routine.title || occurrence.scheduledBlock?.title != routine.title {
            occurrence.titleSnapshot = routine.title
            occurrence.scheduledBlock?.title = routine.title
            occurrence.scheduledBlock?.updatedAt = date
        }
    }

    /// Gives blocks the 카테고리 and 세부 카테고리 their item now has. Both always move together: a block
    /// whose 세부 카테고리 is not of its 카테고리 fails `validateStoredBlock`. A block is touched only
    /// when one of them differs, and only they and its version move: not its time, state, or links.
    func planningMoveBlocks(
        _ blocks: [ScheduledBlock],
        toLifeArea lifeArea: LifeArea,
        activityCategory: ActivityCategory?,
        at date: Date
    ) {
        for block in blocks
        where block.lifeArea?.id != lifeArea.id || block.activityCategory?.id != activityCategory?.id {
            block.lifeArea = lifeArea
            block.activityCategory = activityCategory
            block.updatedAt = date
        }
    }

    /// The 세부 카테고리 a project or task is given. A new one must exist, be active, and be of the
    /// item's 카테고리. The one the item already has is kept even if it was archived since, as long as
    /// it is still of that 카테고리.
    func planningItemActivityCategory(
        id: UUID?,
        current: ActivityCategory?,
        lifeArea: LifeArea
    ) throws -> ActivityCategory? {
        guard let id else { return nil }
        let category: ActivityCategory
        if let current, current.id == id {
            category = current
        } else {
            guard let found = try planningCategory(id: id) else {
                throw DomainValidationError.activityCategoryNotFound
            }
            guard found.archivedAt == nil else {
                throw DomainValidationError.cannotAssignArchivedActivityCategory
            }
            category = found
        }
        guard category.lifeArea?.id == lifeArea.id else {
            throw DomainValidationError.activityCategoryLifeAreaMismatch
        }
        return category
    }

    func planningNormalizeProjects(_ projects: [Project], at date: Date) {
        for (order, project) in projects.sorted(by: planningProjectOrder).enumerated()
        where project.sortOrder != order {
            project.sortOrder = order
            project.updatedAt = date
        }
    }

    private func planningNormalizeSteps(_ steps: [ProjectStep], at date: Date) {
        for (order, step) in steps.sorted(by: planningStepOrder).enumerated()
        where step.sortOrder != order {
            step.sortOrder = order
            step.updatedAt = date
        }
    }

    func planningNormalizeRoutines(_ routines: [Routine], at date: Date) {
        for (order, routine) in routines.sorted(by: planningRoutineOrder).enumerated()
        where routine.sortOrder != order {
            routine.sortOrder = order
            routine.updatedAt = date
        }
    }

    private func planningProjectOrder(_ lhs: Project, _ rhs: Project) -> Bool {
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private func planningStepOrder(_ lhs: ProjectStep, _ rhs: ProjectStep) -> Bool {
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private func planningRoutineOrder(_ lhs: Routine, _ rhs: Routine) -> Bool {
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private func planningProjectTitle(_ value: String) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw DomainValidationError.projectTitleMustNotBeEmpty
        }
        return normalized
    }

    private func planningStepTitle(_ value: String) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw DomainValidationError.projectStepTitleMustNotBeEmpty
        }
        return normalized
    }

    func planningRoutineTitle(_ value: String) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw DomainValidationError.routineTitleMustNotBeEmpty
        }
        return normalized
    }

    private func planningOptionalText(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }

    private func planningValidateEstimate(_ minutes: Int) throws {
        guard minutes >= 0 else {
            throw DomainValidationError.projectStepEstimatedMinutesMustBeNonnegative(minutes)
        }
    }

    func planningTrustSourceBaseline() throws -> PlanningTrustSourceBaseline {
        PlanningTrustSourceBaseline(
            projects: try modelContext.fetch(FetchDescriptor<Project>()).map(PlanningTrustProjectState.init),
            steps: try modelContext.fetch(FetchDescriptor<ProjectStep>()).map(PlanningTrustStepState.init),
            routines: try modelContext.fetch(FetchDescriptor<Routine>()).map(PlanningTrustRoutineState.init),
            recurringPatterns: try modelContext.fetch(FetchDescriptor<RecurringTimePattern>())
                .map { try PlanningTrustRecurringPatternState($0) }
        )
    }

    private func planningRecurringTimePattern(id: UUID) throws -> RecurringTimePattern {
        let id = id
        var descriptor = FetchDescriptor<RecurringTimePattern>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 2
        let values = try modelContext.fetch(descriptor)
        guard values.count == 1, let pattern = values.first else {
            throw DomainValidationError.recurringTimePatternNotFound(id)
        }
        return pattern
    }

    /// `intentTrust` is the change of a default row staged with the save (step 1 S6), recorded after
    /// the change of the item, as `updatePlanningDefault` records them.
    func planningSaveOrRollback(
        trustBaseline: PlanningTrustSourceBaseline,
        occurredAt: Date,
        intentTrust: PlanningTrustIntentMutation? = nil
    ) throws {
        try planningSaveOrRollback(
            trustBaseline: trustBaseline,
            occurredAt: occurredAt,
            intentBatch: intentTrust.map { [$0] } ?? []
        )
    }

    /// As above, with the changes of several default rows staged with the save recorded as one
    /// confirmation: the 최소 of each routine First Run's life structure makes (step 1 S7).
    func planningSaveOrRollback(
        trustBaseline: PlanningTrustSourceBaseline,
        occurredAt: Date,
        intentBatch: [PlanningTrustIntentMutation]
    ) throws {
        do {
            let after = try planningTrustSourceBaseline()
            let mutations = PlanningTrustBuilder.sourceMutations(
                before: trustBaseline,
                after: after
            )
            if !mutations.isEmpty {
                let correlation = mutations.count == 1
                    ? mutations[0].source.id.uuidString
                    : PlanningTrustCodec.semanticFingerprint(mutations.map(String.init(reflecting:)))
                try insertTrustEvent(draft: PlanningTrustEventDraft(
                    payload: .planningSource(PlanningTrustPlanningSourcePayload(
                        mutations: mutations
                    )),
                    consentBoundary: .manualPlanningSourceEdit,
                    occurredAt: occurredAt,
                    correlationKind: .planningSource,
                    correlationID: correlation
                ))
            }
            if !intentBatch.isEmpty {
                try planningInsertIntentTrust(intentBatch, at: occurredAt)
            }
            try beforeSave?()
            try operationalGate.withWriteAccess {
                try modelContext.save()
            }
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        }
    }

    /// Runs `stage` and rolls the context back when it throws, so a default refused after the item's
    /// fields were set leaves nothing of the save (step 1 S6).
    private func planningStagedOrRolledBack<T>(_ stage: () throws -> T) throws -> T {
        do {
            return try stage()
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        }
    }
}
