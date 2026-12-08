import Foundation
import SwiftData

extension ScheduleStoreActor {
    func firstRunKnownFacts() throws -> FirstRunKnownFacts {
        let areas = try modelContext.fetch(FetchDescriptor<LifeArea>())
            .filter { $0.archivedAt == nil }
            .map { FirstRunExistingArea(id: $0.id, name: $0.name) }
            .sorted { $0.id.uuidString < $1.id.uuidString }
        let projects = try modelContext.fetch(FetchDescriptor<Project>())
            .filter { $0.archivedAt == nil }
            .map { FirstRunExistingProject(id: $0.id, title: $0.title, lifeAreaID: $0.lifeArea?.id) }
            .sorted { $0.id.uuidString < $1.id.uuidString }
        let routines = try modelContext.fetch(FetchDescriptor<Routine>())
            .filter { $0.archivedAt == nil }
            .map {
                FirstRunExistingRoutine(
                    id: $0.id,
                    title: $0.title,
                    lifeAreaID: $0.lifeArea?.id,
                    targetOccurrencesPerWeek: $0.targetOccurrencesPerWeek,
                    normalMinutes: $0.normalMinutes,
                    reducedMinutes: $0.reducedMinutes,
                    minimumMinutes: $0.minimumMinutes
                )
            }
            .sorted { $0.id.uuidString < $1.id.uuidString }

        return FirstRunKnownFacts(
            recurringPatterns: try fetchRecurringTimePatterns(),
            areas: areas,
            projects: projects,
            routines: routines,
            hasScheduleReality: try modelContext.fetchCount(FetchDescriptor<ScheduledBlock>()) > 0,
            hasExecutionReality: try modelContext.fetchCount(FetchDescriptor<ExecutionRecord>()) > 0
        )
    }

    func confirmFirstRunReality(
        _ drafts: [RecurringTimePatternWriteValues],
        at date: Date
    ) throws -> FirstRunKnownFacts {
        // The 보호 일정 + form may give its items a 카테고리 (2026-11-20) and a project, whose 카테고리
        // they then take (2026-11-21); First Run never does.
        let drafts = try drafts.map { try planningFollowingProject($0, currentProjectID: nil) }
        for lifeAreaID in Set(drafts.compactMap(\.lifeAreaID)) {
            try planningRequireActiveLifeArea(lifeAreaID)
        }
        let validated = try drafts.map {
            try $0.value(id: UUID(), createdAt: date, updatedAt: date)
        }
        var canonical = try fetchRecurringTimePatterns()
        var additions: [RecurringTimePatternValue] = []
        for candidate in validated where !canonical.contains(where: {
            Self.sameRecurringSemantics($0, candidate)
        }) {
            additions.append(candidate)
            canonical.append(candidate)
        }
        guard !additions.isEmpty else { return try firstRunKnownFacts() }

        let trustBaseline = try planningTrustSourceBaseline()
        for value in additions {
            modelContext.insert(RecurringTimePattern(value))
        }
        try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date)
        return try firstRunKnownFacts()
    }

    /// Makes the life structure's new 카테고리, projects, and routines at 유지, and stores the 최소 of
    /// each routine it makes as that routine's default row, as 관리 stores one (step 1 S7, S6's
    /// `planningStage`), all in one save. A draft that names an item already stored leaves it as it is.
    func confirmFirstRunLifeStructure(
        _ draft: FirstRunLifeStructureDraft,
        at date: Date
    ) throws -> (FirstRunLifeStructureReceipt, FirstRunKnownFacts) {
        let normalizedAreas = try draft.areas.map { area -> (FirstRunAreaDraft, String) in
            let name = area.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw FirstRunAuthorityError.invalidLifeArea }
            return (area, name)
        }
        let normalizedProjects = try draft.projects.map { project -> (FirstRunProjectDraft, String) in
            let title = project.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty,
                  project.existingAreaID != nil || project.areaDraftID != nil else {
                throw FirstRunAuthorityError.invalidProject
            }
            return (project, title)
        }
        let normalizedRoutines = try draft.routines.map { routine -> (FirstRunRoutineDraft, String) in
            let title = routine.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty,
                  routine.existingAreaID != nil || routine.areaDraftID != nil,
                  routine.target.desired > 0,
                  (routine.target.minimum ?? 1) > 0,
                  (routine.target.minimum ?? 0) <= routine.target.desired else {
                throw FirstRunAuthorityError.invalidRoutine
            }
            return (routine, title)
        }

        let trustBaseline = try planningTrustSourceBaseline()
        let existingAreas = try modelContext.fetch(FetchDescriptor<LifeArea>())
        let existingProjects = try modelContext.fetch(FetchDescriptor<Project>())
        let existingRoutines = try modelContext.fetch(FetchDescriptor<Routine>())
        var areaIDs: [String: UUID] = [:]
        var areaModels: [UUID: LifeArea] = Dictionary(uniqueKeysWithValues: existingAreas.map { ($0.id, $0) })
        var areaIDByName: [String: UUID] = [:]
        for area in existingAreas
            .filter({ $0.archivedAt == nil })
            .sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            let key = Self.normalized(area.name)
            if areaIDByName[key] == nil { areaIDByName[key] = area.id }
        }
        var projectIDs: [String: UUID] = [:]
        var projectIDBySemantics: [String: UUID] = [:]
        for project in existingProjects
            .filter({ $0.archivedAt == nil })
            .sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            let key = Self.lifeStructureSemanticKey(project.title, areaID: project.lifeArea?.id)
            if projectIDBySemantics[key] == nil { projectIDBySemantics[key] = project.id }
        }
        var routineIDs: [String: UUID] = [:]
        var routineIDBySemantics: [String: UUID] = [:]
        for routine in existingRoutines
            .filter({ $0.archivedAt == nil })
            .sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            let key = Self.lifeStructureSemanticKey(routine.title, areaID: routine.lifeArea?.id)
            if routineIDBySemantics[key] == nil { routineIDBySemantics[key] = routine.id }
        }
        var insertedAreas = 0
        var insertedProjects = 0
        var insertedRoutines = 0
        var minimums: [(routineID: UUID, target: FirstRunRoutineTarget)] = []

        for (area, name) in normalizedAreas.sorted(by: { $0.0.id < $1.0.id }) {
            let key = Self.normalized(name)
            if let existingID = areaIDByName[key] {
                areaIDs[area.id] = existingID
            } else {
                let model = LifeArea(
                    name: name,
                    sortOrder: (areaModels.values.map(\.sortOrder).max() ?? -1) + 1,
                    symbolName: area.symbolName,
                    createdAt: date,
                    colorHex: LifeAreaColor.firstUnusedPreset(
                        activeColorHexes: areaModels.values.filter { $0.archivedAt == nil }.map(\.colorHex)
                    )?.hex
                )
                modelContext.insert(model)
                areaModels[model.id] = model
                areaIDs[area.id] = model.id
                areaIDByName[key] = model.id
                insertedAreas += 1
            }
        }

        for (project, title) in normalizedProjects.sorted(by: { $0.0.id < $1.0.id }) {
            let areaID = project.existingAreaID ?? project.areaDraftID.flatMap { areaIDs[$0] }
            guard let areaID,
                  let areaModel = areaModels[areaID],
                  areaModel.archivedAt == nil else {
                rollbackModelContextAndTrustLedgerPosition()
                throw FirstRunAuthorityError.invalidProject
            }
            let key = Self.lifeStructureSemanticKey(title, areaID: areaID)
            if let existingID = projectIDBySemantics[key] {
                projectIDs[project.id] = existingID
            } else {
                let started = ProjectClassification.initialStored
                let model = Project(
                    title: title,
                    status: started.status,
                    paceState: started.pace,
                    sortOrder: existingProjects.filter { $0.archivedAt == nil }.count + insertedProjects,
                    lifeArea: areaModel,
                    createdAt: date
                )
                modelContext.insert(model)
                projectIDs[project.id] = model.id
                projectIDBySemantics[key] = model.id
                insertedProjects += 1
            }
        }

        for (routine, title) in normalizedRoutines.sorted(by: { $0.0.id < $1.0.id }) {
            let areaID = routine.existingAreaID ?? routine.areaDraftID.flatMap { areaIDs[$0] }
            guard let areaID,
                  let areaModel = areaModels[areaID],
                  areaModel.archivedAt == nil else {
                rollbackModelContextAndTrustLedgerPosition()
                throw FirstRunAuthorityError.invalidRoutine
            }
            let key = Self.lifeStructureSemanticKey(title, areaID: areaID)
            if let existingID = routineIDBySemantics[key] {
                routineIDs[routine.id] = existingID
            } else {
                let model = Routine(
                    title: title,
                    paceState: .maintenance,
                    normalMinutes: nil,
                    reducedMinutes: nil,
                    minimumMinutes: nil,
                    targetOccurrencesPerWeek: routine.target.desired,
                    sortOrder: existingRoutines.filter { $0.archivedAt == nil }.count + insertedRoutines,
                    lifeArea: areaModel,
                    createdAt: date
                )
                modelContext.insert(model)
                routineIDs[routine.id] = model.id
                routineIDBySemantics[key] = model.id
                insertedRoutines += 1
                if routine.target.minimum != nil {
                    minimums.append((model.id, routine.target))
                }
            }
        }

        let rows: [PlanningTrustIntentMutation]
        do {
            rows = try minimums.compactMap { routineID, target in
                try planningStage(
                    PlanningDefaultValues(level: .maintain, minimum: target.minimum),
                    of: .routine(routineID: routineID),
                    amount: target.desired,
                    at: date
                )
            }
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        }
        if insertedAreas + insertedProjects + insertedRoutines > 0 {
            try planningSaveOrRollback(trustBaseline: trustBaseline, occurredAt: date, intentBatch: rows)
        }
        let receipt = FirstRunLifeStructureReceipt(
            areaIDsByDraftID: areaIDs,
            projectIDsByDraftID: projectIDs,
            routineIDsByDraftID: routineIDs,
            insertedAreas: insertedAreas,
            insertedProjects: insertedProjects,
            insertedRoutines: insertedRoutines
        )
        return (receipt, try firstRunKnownFacts())
    }

    private static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func lifeStructureSemanticKey(_ title: String, areaID: UUID?) -> String {
        "\(areaID?.uuidString ?? "none")|\(normalized(title))"
    }

    private static func sameRecurringSemantics(
        _ lhs: RecurringTimePatternValue,
        _ rhs: RecurringTimePatternValue
    ) -> Bool {
        normalized(lhs.label) == normalized(rhs.label)
            && lhs.kind == rhs.kind
            && lhs.weekdays == rhs.weekdays
            && lhs.timeShape == rhs.timeShape
            && lhs.treatment == rhs.treatment
            && lhs.activeStartDateKey == rhs.activeStartDateKey
            && lhs.activeEndDateKey == rhs.activeEndDateKey
            && lhs.travelBeforeMinutes == rhs.travelBeforeMinutes
            && lhs.travelAfterMinutes == rhs.travelAfterMinutes
            && lhs.origin == rhs.origin
            && lhs.provenance == rhs.provenance
    }
}
