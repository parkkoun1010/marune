import SwiftData

enum MaruneSchemaV4: VersionedSchema {
    typealias LifeArea = MaruneSchemaV3.LifeArea
    typealias ActivityCategory = MaruneSchemaV3.ActivityCategory
    typealias Project = MaruneSchemaV3.Project
    typealias ProjectStep = MaruneSchemaV3.ProjectStep
    typealias Routine = MaruneSchemaV3.Routine
    typealias ScheduledBlock = MaruneSchemaV3.ScheduledBlock
    typealias ExternalEventLink = MaruneSchemaV3.ExternalEventLink
    typealias RoutineOccurrence = MaruneSchemaV3.RoutineOccurrence
    typealias ProjectWorkBlock = MaruneSchemaV3.ProjectWorkBlock
    typealias ExecutionRecord = MaruneSchemaV3.ExecutionRecord
    typealias ExecutionSession = MaruneSchemaV3.ExecutionSession
    typealias ConfirmedPlanningIntent = MaruneSchemaV3.ConfirmedPlanningIntent

    static var versionIdentifier: Schema.Version { Schema.Version(4, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [
            LifeArea.self,
            ActivityCategory.self,
            Project.self,
            ProjectStep.self,
            Routine.self,
            ScheduledBlock.self,
            ExternalEventLink.self,
            RoutineOccurrence.self,
            ProjectWorkBlock.self,
            ExecutionRecord.self,
            ExecutionSession.self,
            ConfirmedPlanningIntent.self,
            PlanningTrustEvent.self,
        ]
    }
}
