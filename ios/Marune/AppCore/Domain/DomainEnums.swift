import Foundation

enum ArchiveScope: Sendable {
    case activeOnly
    case archivedOnly
    case all
}

enum PaceState: String, CaseIterable, Codable, Sendable {
    case frontline
    case maintenance
    case dormant

    static let fallback: PaceState = .maintenance
}

enum ProjectStatus: String, CaseIterable, Codable, Sendable {
    case planned
    case active
    case paused
    case completed
    case cancelled

    static let fallback: ProjectStatus = .planned
}

enum ProjectStepStatus: String, CaseIterable, Codable, Sendable {
    case notStarted
    case inProgress
    case blocked
    case completed
    case excluded

    static let fallback: ProjectStepStatus = .notStarted
}

/// Current finite-work lifecycle. `ProjectStepStatus` remains available only
/// for decoding the frozen V1-V5 generations during staged migration.
enum WorkItemStatus: String, CaseIterable, Codable, Sendable {
    case notStarted
    case inProgress
    case blocked
    case completed
    case excluded

    static let fallback: WorkItemStatus = .notStarted
}
