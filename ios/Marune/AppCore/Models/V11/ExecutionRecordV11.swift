import Foundation
import SwiftData

extension MaruneSchemaV11 {
    @Model
    final class ExecutionRecord {
        var id: UUID = UUID()
        var executionStateRaw: String = ExecutionState.fallback.rawValue
        var sourceRaw: String = ExecutionSource.fallback.rawValue
        var scheduledBlockIDSnapshot: UUID?
        var actualStart: Date?
        var actualEnd: Date?
        var actualDurationSeconds: Int?
        var plannedPercentage: Double?
        var titleSnapshot: String = ""
        var originKindRaw: String = ScheduledBlockKind.fallback.rawValue
        var routineIDSnapshot: UUID?
        var workItemIDSnapshot: UUID?
        var lifeAreaIDSnapshot: UUID?
        var categoryIDSnapshot: UUID?
        var plannedStartSnapshot: Date?
        var plannedEndSnapshot: Date?
        var durationVariantSnapshot: String?
        var finalizedAt: Date?
        var voidedAt: Date?
        var supersedesRecordID: UUID?
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var scheduledBlock: ScheduledBlock?

        var projectStepIDSnapshot: UUID? {
            get { workItemIDSnapshot }
            set { workItemIDSnapshot = newValue }
        }

        @Relationship(deleteRule: .cascade, inverse: \ExecutionSession.record)
        var sessions: [ExecutionSession]?

        var executionState: ExecutionState {
            get { ExecutionState(rawValue: executionStateRaw) ?? .fallback }
            set { executionStateRaw = newValue.rawValue }
        }

        var source: ExecutionSource {
            get { ExecutionSource(rawValue: sourceRaw) ?? .fallback }
            set { sourceRaw = newValue.rawValue }
        }

        var originKind: ScheduledBlockKind {
            get { ScheduledBlockKind(rawValue: originKindRaw) ?? .fallback }
            set { originKindRaw = newValue.rawValue }
        }

        var durationVariant: RoutineDurationVariant? {
            get {
                guard let durationVariantSnapshot else { return nil }
                return RoutineDurationVariant(rawValue: durationVariantSnapshot) ?? .fallback
            }
            set { durationVariantSnapshot = newValue?.rawValue }
        }

        init(
            id: UUID = UUID(),
            executionState: ExecutionState = .inProgress,
            source: ExecutionSource = .unknown,
            scheduledBlockIDSnapshot: UUID? = nil,
            actualStart: Date? = nil,
            actualEnd: Date? = nil,
            actualDurationSeconds: Int? = nil,
            plannedPercentage: Double? = nil,
            titleSnapshot: String,
            originKind: ScheduledBlockKind = .maruneFixed,
            routineIDSnapshot: UUID? = nil,
            projectStepIDSnapshot: UUID? = nil,
            lifeAreaIDSnapshot: UUID? = nil,
            categoryIDSnapshot: UUID? = nil,
            plannedStartSnapshot: Date? = nil,
            plannedEndSnapshot: Date? = nil,
            durationVariant: RoutineDurationVariant? = nil,
            finalizedAt: Date? = nil,
            voidedAt: Date? = nil,
            supersedesRecordID: UUID? = nil,
            scheduledBlock: ScheduledBlock? = nil,
            createdAt: Date = Date(),
            updatedAt: Date? = nil
        ) {
            self.id = id
            self.executionStateRaw = executionState.rawValue
            self.sourceRaw = source.rawValue
            self.scheduledBlockIDSnapshot = scheduledBlockIDSnapshot
            self.actualStart = actualStart
            self.actualEnd = actualEnd
            self.actualDurationSeconds = actualDurationSeconds
            self.plannedPercentage = plannedPercentage
            self.titleSnapshot = titleSnapshot
            self.originKindRaw = originKind.rawValue
            self.routineIDSnapshot = routineIDSnapshot
            self.workItemIDSnapshot = projectStepIDSnapshot
            self.lifeAreaIDSnapshot = lifeAreaIDSnapshot
            self.categoryIDSnapshot = categoryIDSnapshot
            self.plannedStartSnapshot = plannedStartSnapshot
            self.plannedEndSnapshot = plannedEndSnapshot
            self.durationVariantSnapshot = durationVariant?.rawValue
            self.finalizedAt = finalizedAt
            self.voidedAt = voidedAt
            self.supersedesRecordID = supersedesRecordID
            self.scheduledBlock = scheduledBlock
            self.createdAt = createdAt
            self.updatedAt = updatedAt ?? createdAt
        }
    }
}
