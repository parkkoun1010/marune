import Foundation
import SwiftData

extension MaruneSchemaV10 {
    @Model
    final class RoutineOccurrence {
        var id: UUID = UUID()
        var routineIDSnapshot: UUID?
        var titleSnapshot: String = ""
        var durationVariantRaw: String = RoutineDurationVariant.fallback.rawValue
        var plannedMinutesSnapshot: Int = 0
        var generationKey: String?
        var createdAt: Date = Date()
        var routine: Routine?
        var scheduledBlock: ScheduledBlock?

        var durationVariant: RoutineDurationVariant {
            get { RoutineDurationVariant(rawValue: durationVariantRaw) ?? .fallback }
            set { durationVariantRaw = newValue.rawValue }
        }

        init(
            id: UUID = UUID(),
            routineIDSnapshot: UUID? = nil,
            titleSnapshot: String,
            durationVariant: RoutineDurationVariant = .normal,
            plannedMinutesSnapshot: Int,
            generationKey: String? = nil,
            routine: Routine? = nil,
            scheduledBlock: ScheduledBlock? = nil,
            createdAt: Date = Date()
        ) {
            self.id = id
            self.routineIDSnapshot = routineIDSnapshot
            self.titleSnapshot = titleSnapshot
            self.durationVariantRaw = durationVariant.rawValue
            self.plannedMinutesSnapshot = plannedMinutesSnapshot
            self.generationKey = generationKey
            self.routine = routine
            self.scheduledBlock = scheduledBlock
            self.createdAt = createdAt
        }
    }
}
