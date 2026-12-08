import Foundation
import SwiftData

extension MaruneSchemaV2 {
    @Model
    final class Routine {
        var id: UUID = UUID()
        var title: String = ""
        var notes: String?
        var paceStateRaw: String = PaceState.fallback.rawValue
        var normalMinutes: Int = 0
        var reducedMinutes: Int = 0
        var minimumMinutes: Int = 0
        var targetOccurrencesPerWeek: Int = 0
        var sortOrder: Int = 0
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var archivedAt: Date?
        var lifeArea: LifeArea?
        var activityCategory: ActivityCategory?

        @Relationship(deleteRule: .nullify, inverse: \RoutineOccurrence.routine)
        var occurrences: [RoutineOccurrence]?

        var paceState: PaceState {
            get { PaceState(rawValue: paceStateRaw) ?? .fallback }
            set { paceStateRaw = newValue.rawValue }
        }

        init(
            id: UUID = UUID(),
            title: String,
            notes: String? = nil,
            paceState: PaceState = .maintenance,
            normalMinutes: Int,
            reducedMinutes: Int,
            minimumMinutes: Int,
            targetOccurrencesPerWeek: Int,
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
            self.paceStateRaw = paceState.rawValue
            self.normalMinutes = normalMinutes
            self.reducedMinutes = reducedMinutes
            self.minimumMinutes = minimumMinutes
            self.targetOccurrencesPerWeek = targetOccurrencesPerWeek
            self.sortOrder = sortOrder
            self.lifeArea = lifeArea
            self.activityCategory = activityCategory
            self.createdAt = createdAt
            self.updatedAt = updatedAt ?? createdAt
            self.archivedAt = archivedAt
        }
    }
}
