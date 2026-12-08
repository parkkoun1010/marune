import Foundation
import SwiftData

/// What a week target is about, stored as its raw value.
enum WeekTargetKind: String, CaseIterable, Codable, Sendable {
    case routine
    case project
    case task
}

extension MaruneSchemaV11 {
    /// This week's change to one item's usual minutes (U1, 2026-12-05, `docs/USUAL_WEEK_PLAN.md` §1.3):
    /// negative for 쉼, positive for 더. It holds no relationship and names its item by ID, which may name
    /// one that is gone. The kind is stored raw, and the initializer takes it raw so that a restore keeps
    /// every value as it was. No `@Attribute(.unique)`: SwiftData would replace a row silently, so one row
    /// per week and item is its writer's to keep.
    @Model
    final class WeekTarget {
        var id: UUID = UUID()
        /// Monday 00:00 of the week.
        var weekStart: Date = Date()
        /// A `WeekTargetKind` raw value.
        var targetKindRaw: String = ""
        var targetID: UUID = UUID()
        var deltaMinutes: Int = 0

        init(id: UUID = UUID(), weekStart: Date, targetKindRaw: String, targetID: UUID, deltaMinutes: Int) {
            self.id = id
            self.weekStart = weekStart
            self.targetKindRaw = targetKindRaw
            self.targetID = targetID
            self.deltaMinutes = deltaMinutes
        }
    }
}
