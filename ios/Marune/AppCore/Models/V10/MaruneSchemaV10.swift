import SwiftData

/// V10 lets a routine and a 보호 일정 item belong to a project (2026-11-21): `Routine.projectID` and
/// `RecurringTimePattern.projectID`, plain values as V8 added the pattern's `lifeAreaID`. `Routine` is
/// in the relationship graph V7 declared, and a V9 class would pull V9 entities of the same names into
/// this schema, so every class of that graph is declared again here, as V9 did for V8's, and the
/// pattern is V10's own. The intent and Trust event stay V4's.
enum MaruneSchemaV10: VersionedSchema {
    typealias ConfirmedPlanningIntent = MaruneSchemaV4.ConfirmedPlanningIntent
    typealias PlanningTrustEvent = MaruneSchemaV4.PlanningTrustEvent

    static var versionIdentifier: Schema.Version { Schema.Version(10, 0, 0) }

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
