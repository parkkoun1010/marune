import Foundation
import SwiftData

extension MaruneSchemaV6 {
    @Model
    final class LifeArea {
        var id: UUID = UUID()
        var name: String = ""
        var sortOrder: Int = 0
        var symbolName: String?
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var archivedAt: Date?

        @Relationship(deleteRule: .nullify, inverse: \ActivityCategory.lifeArea)
        var categories: [ActivityCategory]?

        @Relationship(deleteRule: .nullify, inverse: \Project.lifeArea)
        var projects: [Project]?

        @Relationship(deleteRule: .nullify, inverse: \WorkItem.standaloneLifeArea)
        var standaloneWorkItems: [WorkItem]?

        @Relationship(deleteRule: .nullify, inverse: \Routine.lifeArea)
        var routines: [Routine]?

        @Relationship(deleteRule: .nullify, inverse: \ScheduledBlock.lifeArea)
        var scheduledBlocks: [ScheduledBlock]?

        init(
            id: UUID = UUID(),
            name: String,
            sortOrder: Int = 0,
            symbolName: String? = nil,
            createdAt: Date = Date(),
            updatedAt: Date? = nil,
            archivedAt: Date? = nil
        ) {
            self.id = id
            self.name = name
            self.sortOrder = sortOrder
            self.symbolName = symbolName
            self.createdAt = createdAt
            self.updatedAt = updatedAt ?? createdAt
            self.archivedAt = archivedAt
        }
    }
}
