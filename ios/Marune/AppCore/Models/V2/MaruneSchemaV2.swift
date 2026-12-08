import SwiftData

enum MaruneSchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version {
        Schema.Version(2, 0, 0)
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
        ]
    }
}
