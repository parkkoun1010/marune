import Foundation

/// A project as the 프로젝트 pickers of the routine editor and the 보호 일정 forms read it
/// (2026-11-21, schema V10). A routine or a 보호 일정 item belongs to at most one project through its
/// plain `projectID`; while it does, its 카테고리 is the project's.
struct ProjectLinkEntry: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let classification: ProjectClassification
    let isArchived: Bool
    let lifeAreaID: UUID?
    let lifeAreaName: String?
    /// The 세부 카테고리 a routine of the project takes: the project's while it is active, else none.
    let activityCategoryID: UUID?

    init(_ project: Project) {
        id = project.id
        title = project.title
        classification = project.classification
        isArchived = project.archivedAt != nil
        lifeAreaID = project.lifeArea?.id
        lifeAreaName = project.lifeArea?.name
        activityCategoryID = project.activityCategory.flatMap { $0.archivedAt == nil ? $0.id : nil }
    }

    /// Whether a new link may take the project: 집중, 유지, and 보류 that are not archived.
    var takesNewLinks: Bool { !isArchived && classification.isOpen }

    /// Whether the routines of the project rest, as `Project.restsItsRoutines` reads it: 보류, 완료, or
    /// archived.
    var restsItsRoutines: Bool { isArchived || !classification.isInWeeklyPlan }

    /// The 카테고리 an item that belongs to `projectID` is locked to (2026-11-21): the project's, which
    /// the store saves on the item whatever the form shows. Nil for an item with no project in `list`,
    /// and for a project with no 카테고리, whose item keeps the choices as they are.
    static func lockedLifeAreaID(of projectID: UUID?, in list: [ProjectLinkEntry]) -> UUID? {
        guard let projectID else { return nil }
        return list.first { $0.id == projectID }?.lifeAreaID
    }

    /// Every project in the pickers' order: 집중, 유지, 보류, then 완료, each in the order the app keeps
    /// (sort order, creation, id), the archived ones last.
    static func list(_ projects: [Project]) -> [ProjectLinkEntry] {
        func rank(_ classification: ProjectClassification) -> Int {
            switch classification {
            case .focus: 0
            case .maintenance: 1
            case .onHold: 2
            case .completed: 3
            }
        }
        return projects.sorted { lhs, rhs in
            if (lhs.archivedAt == nil) != (rhs.archivedAt == nil) { return lhs.archivedAt == nil }
            if rank(lhs.classification) != rank(rhs.classification) {
                return rank(lhs.classification) < rank(rhs.classification)
            }
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }.map(ProjectLinkEntry.init)
    }

    /// What a 프로젝트 picker offers after 없음 for an item linked to `current`: the projects a new link
    /// may take, then the one the item has when it is 완료 or archived, so the item can keep it. A
    /// `current` that names no project is not offered and reads as 없음.
    static func options(in list: [ProjectLinkEntry], current: UUID?) -> [ProjectLinkEntry] {
        list.filter(\.takesNewLinks) + list.filter { !$0.takesNewLinks && $0.id == current }
    }
}

extension Project {
    /// Whether the routines of the project rest (2026-11-21): the project is 보류, 완료, or archived.
    /// Weekly planning gives such a routine nothing, as it gives a dormant routine nothing.
    var restsItsRoutines: Bool {
        archivedAt != nil || !classification.isInWeeklyPlan
    }
}
