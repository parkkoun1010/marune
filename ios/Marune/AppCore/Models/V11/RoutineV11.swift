import Foundation
import SwiftData

extension MaruneSchemaV11 {
    @Model
    final class Routine {
        var id: UUID = UUID()
        var title: String = ""
        var notes: String?
        var paceStateRaw: String = PaceState.fallback.rawValue
        var normalMinutes: Int?
        var reducedMinutes: Int?
        var minimumMinutes: Int?
        var targetOccurrencesPerWeek: Int = 0
        var sortOrder: Int = 0
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var archivedAt: Date?
        var lifeArea: LifeArea?
        var activityCategory: ActivityCategory?
        /// The project the routine belongs to, or nil for none (2026-11-21). A plain value, never a
        /// relationship, as the 보호 일정 카테고리 is: it may name a project that is gone, which the app
        /// reads as none.
        var projectID: UUID?
        /// When the routine can be done (U1, 2026-12-05, `docs/USUAL_WEEK_PLAN.md` §1.2): its windows,
        /// read at the store boundary into a value. Nil, as every row has it until windows are set.
        var availableWindowsData: Data?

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
            normalMinutes: Int?,
            reducedMinutes: Int?,
            minimumMinutes: Int?,
            targetOccurrencesPerWeek: Int,
            sortOrder: Int = 0,
            lifeArea: LifeArea? = nil,
            activityCategory: ActivityCategory? = nil,
            projectID: UUID? = nil,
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
            self.projectID = projectID
            self.createdAt = createdAt
            self.updatedAt = updatedAt ?? createdAt
            self.archivedAt = archivedAt
        }
    }
}
