import Foundation
import SwiftData

extension MaruneSchemaV6 {
    @Model
    final class WorkItem {
        var id: UUID = UUID()
        var title: String = ""
        var notes: String?
        var statusRaw: String = WorkItemStatus.fallback.rawValue
        var estimatedMinutes: Int?
        var isCritical: Bool = false
        var sortOrder: Int = 0
        var completedAt: Date?
        var deadlineKindRaw: String = WorkItemDeadlineKind.none.rawValue
        var deadlineLocalDateKey: String?
        var deadlineTimeZoneIdentifier: String?
        var deadlineExactDate: Date?
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var project: Project?
        var standaloneLifeArea: LifeArea?

        @Relationship(deleteRule: .nullify, inverse: \ProjectWorkBlock.workItem)
        var workBlocks: [ProjectWorkBlock]?

        var status: WorkItemStatus {
            get { WorkItemStatus(rawValue: statusRaw) ?? .fallback }
            set { statusRaw = newValue.rawValue }
        }

        var deadline: WorkItemDeadline {
            get {
                WorkItemDeadline(
                    kind: WorkItemDeadlineKind(rawValue: deadlineKindRaw) ?? .none,
                    localDateKey: deadlineLocalDateKey,
                    timeZoneIdentifier: deadlineTimeZoneIdentifier,
                    exactDate: deadlineExactDate
                )
            }
            set {
                deadlineKindRaw = newValue.kind.rawValue
                deadlineLocalDateKey = newValue.localDateKey
                deadlineTimeZoneIdentifier = newValue.timeZoneIdentifier
                deadlineExactDate = newValue.exactDate
            }
        }

        /// Planning and recovery must fail closed when a future or malformed
        /// persisted discriminator is encountered. The compatibility getter
        /// remains non-throwing for SwiftData, so read authorities use this
        /// strict persisted-shape check before projecting a snapshot.
        var hasValidPersistedDeadline: Bool {
            WorkItemDeadlineKind(rawValue: deadlineKindRaw) != nil
                && deadline.isValidShape
        }

        var hasValidPersistedStatus: Bool {
            guard let persistedStatus = WorkItemStatus(rawValue: statusRaw) else {
                return false
            }
            return (persistedStatus == .completed) == (completedAt != nil)
        }

        var effectiveLifeArea: LifeArea? {
            project?.lifeArea ?? standaloneLifeArea
        }

        var userFacingRole: WorkItemUserFacingRole {
            project == nil ? .task : .step
        }

        init(
            id: UUID = UUID(),
            title: String,
            notes: String? = nil,
            status: WorkItemStatus = .notStarted,
            estimatedMinutes: Int? = nil,
            isCritical: Bool = false,
            sortOrder: Int = 0,
            completedAt: Date? = nil,
            deadline: WorkItemDeadline = .none,
            project: Project? = nil,
            standaloneLifeArea: LifeArea? = nil,
            createdAt: Date = Date(),
            updatedAt: Date? = nil
        ) {
            self.id = id
            self.title = title
            self.notes = notes
            statusRaw = status.rawValue
            self.estimatedMinutes = estimatedMinutes
            self.isCritical = isCritical
            self.sortOrder = sortOrder
            self.completedAt = completedAt
            deadlineKindRaw = deadline.kind.rawValue
            deadlineLocalDateKey = deadline.localDateKey
            deadlineTimeZoneIdentifier = deadline.timeZoneIdentifier
            deadlineExactDate = deadline.exactDate
            self.project = project
            self.standaloneLifeArea = standaloneLifeArea
            self.createdAt = createdAt
            self.updatedAt = updatedAt ?? createdAt
        }
    }
}
