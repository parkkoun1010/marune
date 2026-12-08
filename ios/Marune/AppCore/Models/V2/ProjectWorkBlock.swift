import Foundation
import SwiftData

extension MaruneSchemaV2 {
    @Model
    final class ProjectWorkBlock {
        var id: UUID = UUID()
        var projectIDSnapshot: UUID?
        var projectStepIDSnapshot: UUID?
        var projectTitleSnapshot: String?
        var stepTitleSnapshot: String = ""
        var estimatedMinutesSnapshot: Int = 0
        var createdAt: Date = Date()
        var projectStep: ProjectStep?
        var scheduledBlock: ScheduledBlock?

        init(
            id: UUID = UUID(),
            projectIDSnapshot: UUID? = nil,
            projectStepIDSnapshot: UUID? = nil,
            projectTitleSnapshot: String? = nil,
            stepTitleSnapshot: String,
            estimatedMinutesSnapshot: Int,
            projectStep: ProjectStep? = nil,
            scheduledBlock: ScheduledBlock? = nil,
            createdAt: Date = Date()
        ) {
            self.id = id
            self.projectIDSnapshot = projectIDSnapshot
            self.projectStepIDSnapshot = projectStepIDSnapshot
            self.projectTitleSnapshot = projectTitleSnapshot
            self.stepTitleSnapshot = stepTitleSnapshot
            self.estimatedMinutesSnapshot = estimatedMinutesSnapshot
            self.projectStep = projectStep
            self.scheduledBlock = scheduledBlock
            self.createdAt = createdAt
        }
    }
}
