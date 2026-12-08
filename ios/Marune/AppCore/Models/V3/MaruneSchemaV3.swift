import SwiftData

enum MaruneSchemaV3: VersionedSchema {
    typealias LifeArea = MaruneSchemaV2.LifeArea
    typealias ActivityCategory = MaruneSchemaV2.ActivityCategory
    typealias Project = MaruneSchemaV2.Project
    typealias ProjectStep = MaruneSchemaV2.ProjectStep
    typealias Routine = MaruneSchemaV2.Routine
    typealias ScheduledBlock = MaruneSchemaV2.ScheduledBlock
    typealias ExternalEventLink = MaruneSchemaV2.ExternalEventLink
    typealias RoutineOccurrence = MaruneSchemaV2.RoutineOccurrence
    typealias ProjectWorkBlock = MaruneSchemaV2.ProjectWorkBlock
    typealias ExecutionRecord = MaruneSchemaV2.ExecutionRecord
    typealias ExecutionSession = MaruneSchemaV2.ExecutionSession

    static var versionIdentifier: Schema.Version {
        Schema.Version(3, 0, 0)
    }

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
        ]
    }
}
