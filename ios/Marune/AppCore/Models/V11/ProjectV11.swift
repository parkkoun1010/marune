import Foundation
import SwiftData

extension MaruneSchemaV11 {
    @Model
    final class Project {
        var id: UUID = UUID()
        var title: String = ""
        var notes: String?
        var outcome: String?
        var completionCriteria: String?
        var deadline: Date?
        var statusRaw: String = ProjectStatus.fallback.rawValue
        var paceStateRaw: String = PaceState.fallback.rawValue
        var sortOrder: Int = 0
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var archivedAt: Date?
        var lifeArea: LifeArea?
        /// A 세부 카테고리 of `lifeArea`. The project's steps have none of their own.
        var activityCategory: ActivityCategory?
        /// When the project's work can be done, as `Routine.availableWindowsData` (U1, 2026-12-05).
        var availableWindowsData: Data?

        @Relationship(deleteRule: .cascade, inverse: \WorkItem.project)
        var workItems: [WorkItem]?

        var steps: [WorkItem]? {
            get { workItems }
            set { workItems = newValue }
        }

        var status: ProjectStatus {
            get { ProjectStatus(rawValue: statusRaw) ?? .fallback }
            set { statusRaw = newValue.rawValue }
        }

        var paceState: PaceState {
            get { PaceState(rawValue: paceStateRaw) ?? .fallback }
            set { paceStateRaw = newValue.rawValue }
        }

        init(
            id: UUID = UUID(),
            title: String,
            notes: String? = nil,
            outcome: String? = nil,
            completionCriteria: String? = nil,
            deadline: Date? = nil,
            status: ProjectStatus = .planned,
            paceState: PaceState = .maintenance,
            sortOrder: Int = 0,
            lifeArea: LifeArea? = nil,
            activityCategory: ActivityCategory? = nil,
            createdAt: Date = Date(),
            updatedAt: Date? = nil,
            archivedAt: Date? = nil
        ) {
            self.id = id
            self.title = title
            self.notes = notes
            self.outcome = outcome
            self.completionCriteria = completionCriteria
            self.deadline = deadline
            self.statusRaw = status.rawValue
            self.paceStateRaw = paceState.rawValue
            self.sortOrder = sortOrder
            self.lifeArea = lifeArea
            self.activityCategory = activityCategory
            self.createdAt = createdAt
            self.updatedAt = updatedAt ?? createdAt
            self.archivedAt = archivedAt
        }
    }
}
