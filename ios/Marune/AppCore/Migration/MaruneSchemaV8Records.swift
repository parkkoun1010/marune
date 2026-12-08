import Foundation
import SwiftData

/// The operational records of a V8 store, read with the V8 types. V8's classes other than the
/// pattern are V7's, so they keep the V7 mapping (`MaruneSchemaV7Records`), which has no `colorHex`
/// key. The pattern is V8's class, which V9 shares, read with the mapping the V8 and V9 builds wrote,
/// copied unchanged when V10 became current: it has `lifeAreaID` and no `projectID` key. A V8
/// generation can still be read for migration and validation.
enum MaruneSchemaV8Records {
    static let schemaVersion = StoreGenerationSchemaVersion.v8.rawValue

    static func snapshot(
        _ context: ModelContext,
        capturedAt: Date
    ) throws -> OperationalRealitySnapshot {
        var all = try MaruneSchemaV7Records.records(context)
        all[.recurringTimePattern] = try context.fetch(
            FetchDescriptor<MaruneSchemaV8.RecurringTimePattern>()
        ).map(record)
        return OperationalRealitySnapshot(
            capturedAt: capturedAt,
            sourceSchemaVersion: schemaVersion,
            recordsByModel: all
        )
    }

    /// The 보호 일정 item as the V8 and V9 builds backed it up: a 카테고리 and no project.
    static func record(_ value: MaruneSchemaV8.RecurringTimePattern) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .recurringTimePattern, id: value.id, payload: [
            "label": .string(value.label),
            "kindRaw": .string(value.kindRaw),
            "weekdayMask": .int(value.weekdayMask),
            "timeShapeRaw": .string(value.timeShapeRaw),
            "startMinute": .int(value.startMinute),
            "durationMinutes": .int(value.durationMinutes),
            "windowLengthMinutes": .int(value.windowLengthMinutes),
            "requiredProtectedMinutes": .int(value.requiredProtectedMinutes),
            "treatmentRaw": .string(value.treatmentRaw),
            "activeStartDateKey": .string(value.activeStartDateKey),
            "activeEndDateKey": .string(value.activeEndDateKey),
            "travelBeforeMinutes": .int(value.travelBeforeMinutes),
            "travelAfterMinutes": .int(value.travelAfterMinutes),
            "originRaw": .string(value.originRaw),
            "provenanceProviderRaw": .string(value.provenanceProviderRaw),
            "provenanceCalendarIdentifier": .string(value.provenanceCalendarIdentifier),
            "provenanceEventIdentifier": .string(value.provenanceEventIdentifier),
            "lifeAreaID": .uuid(value.lifeAreaID),
            "createdAt": .date(value.createdAt),
            "updatedAt": .date(value.updatedAt),
        ])
    }
}
