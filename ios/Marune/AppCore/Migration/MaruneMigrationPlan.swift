import SwiftData

enum MaruneMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [
            MaruneSchemaV1.self,
            MaruneSchemaV2.self,
            MaruneSchemaV3.self,
            MaruneSchemaV4.self,
            MaruneSchemaV5.self,
        ]
    }

    static var stages: [MigrationStage] {
        [migrateV1toV2, migrateV2toV3, migrateV3toV4, migrateV4toV5]
    }

    static let migrateV1toV2 = MigrationStage.lightweight(
        fromVersion: MaruneSchemaV1.self,
        toVersion: MaruneSchemaV2.self
    )

    static let migrateV2toV3 = MigrationStage.lightweight(
        fromVersion: MaruneSchemaV2.self,
        toVersion: MaruneSchemaV3.self
    )

    static let migrateV3toV4 = MigrationStage.lightweight(
        fromVersion: MaruneSchemaV3.self,
        toVersion: MaruneSchemaV4.self
    )

    static let migrateV4toV5 = MigrationStage.lightweight(
        fromVersion: MaruneSchemaV4.self,
        toVersion: MaruneSchemaV5.self
    )
}
