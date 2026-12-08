import SwiftData

/// V9 stores a color on each 카테고리, `LifeArea.colorHex` (2026-11-21). `LifeArea` is in the
/// relationship graph V7 declared, and a V7 class would pull V7 entities of the same names into
/// this schema, so every class of that graph is declared again here, as V7 did for V6's. The
/// pattern is V8's, and the intent and Trust event stay V4's.
enum MaruneSchemaV9: VersionedSchema {
    typealias ConfirmedPlanningIntent = MaruneSchemaV4.ConfirmedPlanningIntent
    typealias PlanningTrustEvent = MaruneSchemaV4.PlanningTrustEvent
    typealias RecurringTimePattern = MaruneSchemaV8.RecurringTimePattern

    static var versionIdentifier: Schema.Version { Schema.Version(9, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [
            LifeArea.self,
            ActivityCategory.self,
            Project.self,
            WorkItem.self,
            Routine.self,
            ScheduledBlock.self,
            ExternalEventLink.self,
            RoutineOccurrence.self,
            ProjectWorkBlock.self,
            ExecutionRecord.self,
            ExecutionSession.self,
            ConfirmedPlanningIntent.self,
            PlanningTrustEvent.self,
            RecurringTimePattern.self,
        ]
    }
}
