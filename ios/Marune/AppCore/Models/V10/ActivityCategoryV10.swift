import Foundation
import SwiftData

extension MaruneSchemaV10 {
    @Model
    final class ActivityCategory {
        var id: UUID = UUID()
        var name: String = ""
        var sortOrder: Int = 0
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var archivedAt: Date?
        var lifeArea: LifeArea?

        @Relationship(deleteRule: .nullify, inverse: \Routine.activityCategory)
        var routines: [Routine]?

        @Relationship(deleteRule: .nullify, inverse: \ScheduledBlock.activityCategory)
        var scheduledBlocks: [ScheduledBlock]?

        @Relationship(deleteRule: .nullify, inverse: \Project.activityCategory)
        var projects: [Project]?

        @Relationship(deleteRule: .nullify, inverse: \WorkItem.standaloneActivityCategory)
        var standaloneWorkItems: [WorkItem]?

        init(
            id: UUID = UUID(),
            name: String,
            sortOrder: Int = 0,
            lifeArea: LifeArea? = nil,
            createdAt: Date = Date(),
            updatedAt: Date? = nil,
            archivedAt: Date? = nil
        ) {
            self.id = id
            self.name = name
            self.sortOrder = sortOrder
            self.lifeArea = lifeArea
            self.createdAt = createdAt
            self.updatedAt = updatedAt ?? createdAt
            self.archivedAt = archivedAt
        }
    }
}
