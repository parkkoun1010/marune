import Foundation
import SwiftData

extension MaruneSchemaV11 {
    /// V8's pattern with one more field, `projectID`: the project the item belongs to, or nil
    /// (2026-11-21). Like `lifeAreaID`, the item's 카테고리, it is a plain value, never a relationship,
    /// and it may name a project or 카테고리 that is archived or gone; the app reads such an ID as none.
    /// A slot of the usual week (U1, 2026-12-05) points to a routine, a project, or a task the same
    /// way, by `routineID`, `projectID`, or `workItemID`.
    @Model
    final class RecurringTimePattern {
        var id: UUID = UUID()
        var label: String = ""
        var kindRaw: String = RecurringTimePatternKind.custom.rawValue
        var weekdayMask: Int = 0
        var timeShapeRaw: String = RecurringTimeShapeKind.fixed.rawValue
        var startMinute: Int = 0
        var durationMinutes: Int?
        var windowLengthMinutes: Int?
        var requiredProtectedMinutes: Int?
        var treatmentRaw: String = RecurringTimePatternTreatment.unavailable.rawValue
        var activeStartDateKey: String?
        var activeEndDateKey: String?
        var travelBeforeMinutes: Int = 0
        var travelAfterMinutes: Int = 0
        var originRaw: String = RecurringTimePatternOrigin.manual.rawValue
        var provenanceProviderRaw: String?
        var provenanceCalendarIdentifier: String?
        var provenanceEventIdentifier: String?
        var lifeAreaID: UUID?
        var projectID: UUID?
        var routineID: UUID?
        var workItemID: UUID?
        var createdAt: Date = Date()
        var updatedAt: Date = Date()

        init(_ value: RecurringTimePatternValue) {
            apply(value)
        }

        func apply(_ value: RecurringTimePatternValue) {
            id = value.id
            label = value.label
            kindRaw = value.kind.rawValue
            weekdayMask = value.weekdays.bitmask
            treatmentRaw = value.treatment.rawValue
            activeStartDateKey = value.activeStartDateKey
            activeEndDateKey = value.activeEndDateKey
            travelBeforeMinutes = value.travelBeforeMinutes
            travelAfterMinutes = value.travelAfterMinutes
            originRaw = value.origin.rawValue
            provenanceProviderRaw = value.provenance?.providerRaw
            provenanceCalendarIdentifier = value.provenance?.calendarIdentifier
            provenanceEventIdentifier = value.provenance?.eventIdentifier
            lifeAreaID = value.lifeAreaID
            projectID = value.projectID
            routineID = value.routineID
            workItemID = value.workItemID
            createdAt = value.createdAt
            updatedAt = value.updatedAt
            switch value.timeShape {
            case .fixed(let start, let duration):
                timeShapeRaw = RecurringTimeShapeKind.fixed.rawValue
                startMinute = start
                durationMinutes = duration
                windowLengthMinutes = nil
                requiredProtectedMinutes = nil
            case .flexibleProtected(let start, let length, let required):
                timeShapeRaw = RecurringTimeShapeKind.flexibleProtected.rawValue
                startMinute = start
                durationMinutes = nil
                windowLengthMinutes = length
                requiredProtectedMinutes = required
            }
        }

        func value() throws -> RecurringTimePatternValue {
            guard let kind = RecurringTimePatternKind(rawValue: kindRaw),
                  let treatment = RecurringTimePatternTreatment(rawValue: treatmentRaw),
                  let origin = RecurringTimePatternOrigin(rawValue: originRaw),
                  let shapeKind = RecurringTimeShapeKind(rawValue: timeShapeRaw) else {
                throw RecurringTimePatternValidationError.invalidRawValue
            }
            let shape: RecurringLocalTimeShape
            switch shapeKind {
            case .fixed:
                guard let durationMinutes else {
                    throw RecurringTimePatternValidationError.invalidDuration
                }
                shape = .fixed(startMinute: startMinute, durationMinutes: durationMinutes)
            case .flexibleProtected:
                guard let windowLengthMinutes, let requiredProtectedMinutes else {
                    throw RecurringTimePatternValidationError.invalidFlexibleWindow
                }
                shape = .flexibleProtected(
                    windowStartMinute: startMinute,
                    windowLengthMinutes: windowLengthMinutes,
                    requiredProtectedMinutes: requiredProtectedMinutes
                )
            }
            let provenance: RecurringTimePatternProvenance?
            if provenanceProviderRaw == nil,
               provenanceCalendarIdentifier == nil,
               provenanceEventIdentifier == nil {
                provenance = nil
            } else {
                provenance = RecurringTimePatternProvenance(
                    providerRaw: provenanceProviderRaw,
                    calendarIdentifier: provenanceCalendarIdentifier,
                    eventIdentifier: provenanceEventIdentifier
                )
            }
            return try RecurringTimePatternValue(
                id: id,
                label: label,
                kind: kind,
                weekdays: RecurringWeekdaySet(bitmask: weekdayMask),
                timeShape: shape,
                treatment: treatment,
                activeStartDateKey: activeStartDateKey,
                activeEndDateKey: activeEndDateKey,
                travelBeforeMinutes: travelBeforeMinutes,
                travelAfterMinutes: travelAfterMinutes,
                origin: origin,
                provenance: provenance,
                lifeAreaID: lifeAreaID,
                projectID: projectID,
                routineID: routineID,
                workItemID: workItemID,
                createdAt: createdAt,
                updatedAt: updatedAt
            )
        }
    }
}
