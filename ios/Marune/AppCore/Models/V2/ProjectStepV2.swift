import Foundation
import SwiftData

extension MaruneSchemaV2 {
    @Model
    final class ProjectStep {
        var id: UUID = UUID()
        var title: String = ""
        var notes: String?
        var statusRaw: String = ProjectStepStatus.fallback.rawValue
        var estimatedMinutes: Int = 0
        var isCritical: Bool = false
        var sortOrder: Int = 0
        var completedAt: Date?
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var project: Project?

        @Relationship(deleteRule: .nullify, inverse: \ProjectWorkBlock.projectStep)
        var workBlocks: [ProjectWorkBlock]?

        var status: ProjectStepStatus {
            get { ProjectStepStatus(rawValue: statusRaw) ?? .fallback }
            set { statusRaw = newValue.rawValue }
        }

        init(
            id: UUID = UUID(),
            title: String,
            notes: String? = nil,
            status: ProjectStepStatus = .notStarted,
            estimatedMinutes: Int = 0,
            isCritical: Bool = false,
            sortOrder: Int = 0,
            completedAt: Date? = nil,
            project: Project? = nil,
            createdAt: Date = Date(),
            updatedAt: Date? = nil
        ) {
            self.id = id
            self.title = title
            self.notes = notes
            self.statusRaw = status.rawValue
            self.estimatedMinutes = estimatedMinutes
            self.isCritical = isCritical
            self.sortOrder = sortOrder
            self.completedAt = completedAt
            self.project = project
            self.createdAt = createdAt
            self.updatedAt = updatedAt ?? createdAt
        }
    }
}
