import Foundation
import SwiftData

extension MaruneSchemaV3 {
    @Model
    final class ConfirmedPlanningIntent {
        var id: UUID = UUID()

        var sourceKindRaw: String = ""
        var sourceStableID: UUID = UUID()

        var scopeRaw: String = ""
        var effectiveStart: Date?
        var effectiveEnd: Date?

        var strengthRaw: String = ""
        var roleRaw: String = ""

        var targetModeRaw: String = ""
        var targetUnitRaw: String?
        var minimumValue: Int?
        var desiredValue: Int?

        var targetHorizonRaw: String = ""
        var targetUntil: Date?

        var confirmationOriginRaw: String = ""
        var confirmedAt: Date = Date()
        var createdAt: Date = Date()
        var updatedAt: Date = Date()

        init(
            id: UUID = UUID(),
            sourceKindRaw: String,
            sourceStableID: UUID,
            scopeRaw: String,
            effectiveStart: Date? = nil,
            effectiveEnd: Date? = nil,
            strengthRaw: String,
            roleRaw: String,
            targetModeRaw: String,
            targetUnitRaw: String? = nil,
            minimumValue: Int? = nil,
            desiredValue: Int? = nil,
            targetHorizonRaw: String,
            targetUntil: Date? = nil,
            confirmationOriginRaw: String,
            confirmedAt: Date,
            createdAt: Date,
            updatedAt: Date? = nil
        ) {
            self.id = id
            self.sourceKindRaw = sourceKindRaw
            self.sourceStableID = sourceStableID
            self.scopeRaw = scopeRaw
            self.effectiveStart = effectiveStart
            self.effectiveEnd = effectiveEnd
            self.strengthRaw = strengthRaw
            self.roleRaw = roleRaw
            self.targetModeRaw = targetModeRaw
            self.targetUnitRaw = targetUnitRaw
            self.minimumValue = minimumValue
            self.desiredValue = desiredValue
            self.targetHorizonRaw = targetHorizonRaw
            self.targetUntil = targetUntil
            self.confirmationOriginRaw = confirmationOriginRaw
            self.confirmedAt = confirmedAt
            self.createdAt = createdAt
            self.updatedAt = updatedAt ?? createdAt
        }
    }
}
