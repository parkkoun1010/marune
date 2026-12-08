import SwiftData

/// V11 adds two tables: for the copy of outside calendars (2026-12-01) where a copied block came from
/// (`ImportOrigin`), and for the usual week (U1, 2026-12-05, `docs/USUAL_WEEK_PLAN.md` §1.7) this
/// week's change to an item's minutes (`WeekTarget`). Both are relationship-free and name other records
/// by ID. U1 changed V11 in place under its own store marker (`MaruneSchemaV11r2`): it removed step 2's
/// replan bank and week baselines and added the slot targets of `RecurringTimePattern`, when a
/// `Routine` or `Project` can be done, why a `ScheduledBlock` was cancelled and what pushed it out, and
/// a `ProjectWorkBlock`'s stamp key. V10's classes are declared again here, as V10 did for V9's, so
/// that V10 stays frozen for the V10 → V11 step; the intent and Trust event stay V4's.
enum MaruneSchemaV11: VersionedSchema {
    typealias ConfirmedPlanningIntent = MaruneSchemaV4.ConfirmedPlanningIntent
    typealias PlanningTrustEvent = MaruneSchemaV4.PlanningTrustEvent

    static var versionIdentifier: Schema.Version { Schema.Version(11, 0, 0) }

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
            ImportOrigin.self,
            WeekTarget.self,
        ]
    }
}
