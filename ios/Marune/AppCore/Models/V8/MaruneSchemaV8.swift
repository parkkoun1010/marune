import SwiftData

/// V8 adds an optional 카테고리 to 보호 일정 items (2026-11-20). It is a plain ID on
/// `RecurringTimePattern`, not a relationship, so the pattern class is the only new one: it has no
/// relationships, and every other class is V7's (V7 shares V6's pattern and V4's two classes the
/// same way).
enum MaruneSchemaV8: VersionedSchema {
    typealias LifeArea = MaruneSchemaV7.LifeArea
    typealias ActivityCategory = MaruneSchemaV7.ActivityCategory
    typealias Project = MaruneSchemaV7.Project
    typealias WorkItem = MaruneSchemaV7.WorkItem
    typealias Routine = MaruneSchemaV7.Routine
    typealias ScheduledBlock = MaruneSchemaV7.ScheduledBlock
    typealias ExternalEventLink = MaruneSchemaV7.ExternalEventLink
    typealias RoutineOccurrence = MaruneSchemaV7.RoutineOccurrence
    typealias ProjectWorkBlock = MaruneSchemaV7.ProjectWorkBlock
    typealias ExecutionRecord = MaruneSchemaV7.ExecutionRecord
    typealias ExecutionSession = MaruneSchemaV7.ExecutionSession
    typealias ConfirmedPlanningIntent = MaruneSchemaV4.ConfirmedPlanningIntent
    typealias PlanningTrustEvent = MaruneSchemaV4.PlanningTrustEvent

    static var versionIdentifier: Schema.Version { Schema.Version(8, 0, 0) }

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
