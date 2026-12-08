import SwiftData

/// V7 adds a 세부 카테고리 to projects and standalone tasks. Every class in V6's relationship graph is
/// declared again here, because a V6 class would pull V6 entities of the same names into this
/// schema. The three classes without relationships to that graph are shared.
enum MaruneSchemaV7: VersionedSchema {
    typealias ConfirmedPlanningIntent = MaruneSchemaV4.ConfirmedPlanningIntent
    typealias PlanningTrustEvent = MaruneSchemaV4.PlanningTrustEvent
    typealias RecurringTimePattern = MaruneSchemaV6.RecurringTimePattern

    static var versionIdentifier: Schema.Version { Schema.Version(7, 0, 0) }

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
