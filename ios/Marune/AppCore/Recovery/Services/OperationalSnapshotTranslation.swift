import Foundation

/// Brings a snapshot an older build wrote to a later record shape, one step at a time. Most steps
/// add the keys their schema added, empty, because no item of the older schema had them: V6 → V7
/// the two 세부 카테고리 keys, V7 → V8 the 보호 일정 카테고리, V9 → V10 the project of a routine and of a
/// 보호 일정 item. V8 → V9 adds each 카테고리's color, given so that nothing looks different
/// (`addingV9Colors`). V10 → V11 adds two tables, the import origins and the week targets, empty, and
/// the keys U1 added, null (`addingV11`). Nothing else changes: the result is what the later build
/// captures from the same data.
enum OperationalSnapshotTranslation {
    static let addedV7Keys: [BackupModelKind: [String]] = [
        .project: ["activityCategoryID"],
        .workItem: ["standaloneActivityCategoryID"],
    ]
    static let addedV8Keys: [BackupModelKind: [String]] = [
        .recurringTimePattern: ["lifeAreaID"],
    ]
    static let addedV9Key = "colorHex"
    static let addedV10Keys: [BackupModelKind: [String]] = [
        .routine: ["projectID"],
        .recurringTimePattern: ["projectID"],
    ]
    static let addedV11Keys: [BackupModelKind: [String]] = [
        .project: ["availableWindowsData"],
        .routine: ["availableWindowsData"],
        .scheduledBlock: ["cancellationReasonRaw", "pushedOutByBlockID"],
        .projectWorkBlock: ["generationKey"],
        .recurringTimePattern: ["routineID", "workItemID"],
    ]

    /// The current (V11) shape of a V6, V7, V8, V9, V10, or V11 snapshot. A V11 snapshot from before U1
    /// is refused.
    static func toCurrent(
        _ snapshot: OperationalRealitySnapshot
    ) throws -> OperationalRealitySnapshot {
        switch snapshot.sourceSchemaVersion {
        case OperationalRealitySnapshot.schemaVersion:
            return snapshot
        case StoreGenerationSchemaVersion.v10.rawValue:
            return try addingV11(to: snapshot)
        case StoreGenerationSchemaVersion.v9.rawValue,
             StoreGenerationSchemaVersion.v8.rawValue,
             StoreGenerationSchemaVersion.v7.rawValue,
             StoreGenerationSchemaVersion.v6.rawValue:
            return try toCurrent(toV10(snapshot))
        default:
            throw OperationalRecoveryError.unsupportedSchema
        }
    }

    /// The V10 shape of a V6, V7, V8, V9, or V10 snapshot, which the V9 → V10 store step compares
    /// against.
    static func toV10(
        _ snapshot: OperationalRealitySnapshot
    ) throws -> OperationalRealitySnapshot {
        switch snapshot.sourceSchemaVersion {
        case StoreGenerationSchemaVersion.v10.rawValue:
            return snapshot
        case StoreGenerationSchemaVersion.v9.rawValue:
            return try adding(addedV10Keys, to: snapshot, as: StoreGenerationSchemaVersion.v10.rawValue)
        case StoreGenerationSchemaVersion.v8.rawValue,
             StoreGenerationSchemaVersion.v7.rawValue,
             StoreGenerationSchemaVersion.v6.rawValue:
            return try toV10(toV9(snapshot))
        default:
            throw OperationalRecoveryError.unsupportedSchema
        }
    }

    /// The V9 shape of a V6, V7, V8, or V9 snapshot, which the V8 → V9 store step compares against.
    static func toV9(
        _ snapshot: OperationalRealitySnapshot
    ) throws -> OperationalRealitySnapshot {
        switch snapshot.sourceSchemaVersion {
        case StoreGenerationSchemaVersion.v9.rawValue:
            return snapshot
        case StoreGenerationSchemaVersion.v8.rawValue:
            return try addingV9Colors(to: snapshot)
        case StoreGenerationSchemaVersion.v7.rawValue, StoreGenerationSchemaVersion.v6.rawValue:
            return try toV9(toV8(snapshot))
        default:
            throw OperationalRecoveryError.unsupportedSchema
        }
    }

    /// The V8 shape of a V6, V7, or V8 snapshot, which the V7 → V8 store step compares against.
    static func toV8(
        _ snapshot: OperationalRealitySnapshot
    ) throws -> OperationalRealitySnapshot {
        switch snapshot.sourceSchemaVersion {
        case StoreGenerationSchemaVersion.v8.rawValue:
            return snapshot
        case StoreGenerationSchemaVersion.v7.rawValue:
            return try adding(addedV8Keys, to: snapshot, as: StoreGenerationSchemaVersion.v8.rawValue)
        case StoreGenerationSchemaVersion.v6.rawValue:
            return try toV8(toV7(snapshot))
        default:
            throw OperationalRecoveryError.unsupportedSchema
        }
    }

    /// The V7 shape of a V6 or V7 snapshot, which the V6 → V7 store step compares against.
    static func toV7(
        _ snapshot: OperationalRealitySnapshot
    ) throws -> OperationalRealitySnapshot {
        switch snapshot.sourceSchemaVersion {
        case StoreGenerationSchemaVersion.v7.rawValue:
            return snapshot
        case StoreGenerationSchemaVersion.v6.rawValue:
            return try adding(addedV7Keys, to: snapshot, as: StoreGenerationSchemaVersion.v7.rawValue)
        default:
            throw OperationalRecoveryError.unsupportedSchema
        }
    }

    /// V10 → V11 (2026-12-01, U1 2026-12-05): the import origins and the week targets start empty, and
    /// the keys U1 added start null. An older build never wrote any of these tables, so a snapshot that
    /// has a record of one is not of it.
    private static func addingV11(
        to snapshot: OperationalRealitySnapshot
    ) throws -> OperationalRealitySnapshot {
        for kind in BackupModelKind.addedInV11 where !snapshot.records(kind).isEmpty {
            throw OperationalRecoveryError.malformedRecord(kind.rawValue)
        }
        return try adding(addedV11Keys, to: snapshot, as: OperationalRealitySnapshot.schemaVersion)
    }

    private static func adding(
        _ keys: [BackupModelKind: [String]],
        to snapshot: OperationalRealitySnapshot,
        as schemaVersion: String
    ) throws -> OperationalRealitySnapshot {
        var records = snapshot.recordsByModel
        for (kind, kindKeys) in keys {
            records[kind] = try snapshot.records(kind).map { record in
                var payload = record.payload
                for key in kindKeys {
                    // An older build never wrote this key, so a record that has one is not of it.
                    guard payload.updateValue(.null, forKey: key) == nil else {
                        throw OperationalRecoveryError.malformedRecord(key)
                    }
                }
                guard let id = record.id else { throw OperationalRecoveryError.malformedRecord(kindKeys[0]) }
                return OperationalBackupRecord(modelKind: kind, id: id, payload: payload)
            }
        }
        return OperationalRealitySnapshot(
            capturedAt: snapshot.capturedAt,
            sourceSchemaVersion: schemaVersion,
            recordsByModel: records
        )
    }

    /// V8 → V9 (2026-11-21, rule 2): before V9 a 카테고리 drew the slot of its place among the active
    /// ones, so each active 카테고리 among the first eight in list order takes the preset of that
    /// place, and every other one none (`LifeAreaColor.presetsKeepingTheListOrderLook`). The V8 → V9
    /// store step colors its copy by the same rule.
    private static func addingV9Colors(
        to snapshot: OperationalRealitySnapshot
    ) throws -> OperationalRealitySnapshot {
        let areas = try snapshot.records(.lifeArea).map { record -> LifeAreaListOrder in
            // A V8 build never wrote a color, so a record that has one is not of it.
            guard record.payload[addedV9Key] == nil, let id = record.id else {
                throw OperationalRecoveryError.malformedRecord(addedV9Key)
            }
            guard let sortOrder = record.payload["sortOrder"]?.integerValue else {
                throw OperationalRecoveryError.malformedRecord("sortOrder")
            }
            guard let createdAt = record.payload["createdAt"]?.dateValue else {
                throw OperationalRecoveryError.malformedRecord("createdAt")
            }
            guard let archivedAt = record.payload["archivedAt"],
                  archivedAt.isNull || archivedAt.dateValue != nil else {
                throw OperationalRecoveryError.malformedRecord("archivedAt")
            }
            return LifeAreaListOrder(
                id: id, isArchived: !archivedAt.isNull, sortOrder: sortOrder, createdAt: createdAt
            )
        }
        let colors = LifeAreaColor.presetsKeepingTheListOrderLook(areas)
        var records = snapshot.recordsByModel
        records[.lifeArea] = zip(snapshot.records(.lifeArea), areas).map { record, area in
            var payload = record.payload
            payload[addedV9Key] = .string(colors[area.id]?.hex)
            return OperationalBackupRecord(modelKind: .lifeArea, id: area.id, payload: payload)
        }
        return OperationalRealitySnapshot(
            capturedAt: snapshot.capturedAt,
            sourceSchemaVersion: StoreGenerationSchemaVersion.v9.rawValue,
            recordsByModel: records
        )
    }
}
