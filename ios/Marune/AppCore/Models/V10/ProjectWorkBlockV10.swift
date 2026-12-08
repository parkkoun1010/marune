import Foundation
import SwiftData

extension MaruneSchemaV10 {
    @Model
    final class ProjectWorkBlock {
        var id: UUID = UUID()
        var projectIDSnapshot: UUID?
        var workItemIDSnapshot: UUID?
        var projectTitleSnapshot: String?
        var workItemTitleSnapshot: String = ""
        var estimatedMinutesSnapshot: Int = 0
        var createdAt: Date = Date()
        var workItem: WorkItem?
        var scheduledBlock: ScheduledBlock?

        var projectStepIDSnapshot: UUID? {
            get { workItemIDSnapshot }
            set { workItemIDSnapshot = newValue }
        }

        var stepTitleSnapshot: String {
            get { workItemTitleSnapshot }
            set { workItemTitleSnapshot = newValue }
        }

        var projectStep: WorkItem? {
            get { workItem }
            set { workItem = newValue }
        }

        init(
            id: UUID = UUID(),
            projectIDSnapshot: UUID? = nil,
            workItemIDSnapshot: UUID? = nil,
            projectTitleSnapshot: String? = nil,
            workItemTitleSnapshot: String,
            estimatedMinutesSnapshot: Int,
            workItem: WorkItem? = nil,
            scheduledBlock: ScheduledBlock? = nil,
            createdAt: Date = Date()
        ) {
            self.id = id
            self.projectIDSnapshot = projectIDSnapshot
            self.workItemIDSnapshot = workItemIDSnapshot
            self.projectTitleSnapshot = projectTitleSnapshot
            self.workItemTitleSnapshot = workItemTitleSnapshot
            self.estimatedMinutesSnapshot = estimatedMinutesSnapshot
            self.workItem = workItem
            self.scheduledBlock = scheduledBlock
            self.createdAt = createdAt
        }

        convenience init(
            id: UUID = UUID(),
            projectIDSnapshot: UUID? = nil,
            projectStepIDSnapshot: UUID? = nil,
            projectTitleSnapshot: String? = nil,
            stepTitleSnapshot: String,
            estimatedMinutesSnapshot: Int,
            projectStep: WorkItem? = nil,
            scheduledBlock: ScheduledBlock? = nil,
            createdAt: Date = Date()
        ) {
            self.init(
                id: id,
                projectIDSnapshot: projectIDSnapshot,
                workItemIDSnapshot: projectStepIDSnapshot,
                projectTitleSnapshot: projectTitleSnapshot,
                workItemTitleSnapshot: stepTitleSnapshot,
                estimatedMinutesSnapshot: estimatedMinutesSnapshot,
                workItem: projectStep,
                scheduledBlock: scheduledBlock,
                createdAt: createdAt
            )
        }
    }
}
