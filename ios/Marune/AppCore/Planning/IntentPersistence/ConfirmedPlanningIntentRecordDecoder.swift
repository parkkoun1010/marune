import Foundation

/// Immutable flat fields shared by SwiftData projection, integrity diagnostics,
/// backup import, and any other operational-record boundary.
struct ConfirmedPlanningIntentRecord: Equatable, Sendable {
    let sourceKindRaw: String
    let sourceStableID: UUID
    let scopeRaw: String
    let effectiveStart: Date?
    let effectiveEnd: Date?
    let strengthRaw: String
    let roleRaw: String
    let targetModeRaw: String
    let targetUnitRaw: String?
    let minimumValue: Int?
    let desiredValue: Int?
    let targetHorizonRaw: String
    let targetUntil: Date?
    let confirmationOriginRaw: String
}

enum ConfirmedPlanningIntentRecordDecodingError: Error, Equatable, Sendable {
    case invalidRecord
}

struct ConfirmedPlanningIntentRecordDecoder: Sendable {
    func decode(
        _ record: ConfirmedPlanningIntentRecord
    ) throws -> ConfirmedCommitmentIntent {
        do {
            let source = try decodeSource(record)
            guard let strength = CommitmentStrength(rawValue: record.strengthRaw),
            let role = CommitmentRole(rawValue: record.roleRaw),
            ConfirmedPlanningIntentOrigin(rawValue: record.confirmationOriginRaw) != nil else {
                throw ConfirmedPlanningIntentRecordDecodingError.invalidRecord
            }

            let scope = try decodeScope(record)
            let horizon = try decodeHorizon(record)
            let target = try decodeTarget(record)
            return try ConfirmedCommitmentIntent(
                commitmentSource: source,
                policy: CommitmentPolicy(
                    strength: strength,
                    role: role,
                    horizon: horizon,
                    allocationTarget: target
                ),
                intentSource: scope == .persistent ? .explicitPersistent : .horizonOverride,
                scope: scope
            )
        } catch let error as ConfirmedPlanningIntentRecordDecodingError {
            throw error
        } catch {
            throw ConfirmedPlanningIntentRecordDecodingError.invalidRecord
        }
    }

    /// Decodes only source identity so persisted rows can pass source
    /// existence/activity gates before unrelated policy fields are inspected.
    func decodeSource(
        _ record: ConfirmedPlanningIntentRecord
    ) throws -> CommitmentSource {
        guard let sourceKind = ConfirmedPlanningIntentSourceKind(
            rawValue: record.sourceKindRaw
        ) else {
            throw ConfirmedPlanningIntentRecordDecodingError.invalidRecord
        }
        return switch sourceKind {
        case .lifeArea: .lifeArea(lifeAreaID: record.sourceStableID)
        case .project: .project(projectID: record.sourceStableID)
        case .projectStep: .projectStep(projectStepID: record.sourceStableID)
        case .workItem: .workItem(workItemID: record.sourceStableID)
        case .routine: .routine(routineID: record.sourceStableID)
        }
    }

    /// Decodes only the fields needed to decide whether a persisted row is
    /// current. Callers may use this before full semantic decoding so an
    /// expired row remains inert even when unrelated policy fields are stale.
    func decodeScope(
        _ record: ConfirmedPlanningIntentRecord
    ) throws -> CommitmentIntentScope {
        guard let kind = ConfirmedPlanningIntentScopeKind(rawValue: record.scopeRaw) else {
            throw ConfirmedPlanningIntentRecordDecodingError.invalidRecord
        }
        switch kind {
        case .persistent:
            guard record.effectiveStart == nil, record.effectiveEnd == nil else {
                throw ConfirmedPlanningIntentRecordDecodingError.invalidRecord
            }
            return .persistent
        case .boundedOverride:
            guard let start = record.effectiveStart,
                  let end = record.effectiveEnd,
                  start.timeIntervalSinceReferenceDate.isFinite,
                  end.timeIntervalSinceReferenceDate.isFinite,
                  start < end else {
                throw ConfirmedPlanningIntentRecordDecodingError.invalidRecord
            }
            return .horizonOverride(DateInterval(start: start, end: end))
        }
    }

    private func decodeHorizon(
        _ record: ConfirmedPlanningIntentRecord
    ) throws -> CommitmentHorizon {
        guard let kind = ConfirmedPlanningIntentTargetHorizon(
            rawValue: record.targetHorizonRaw
        ) else {
            throw ConfirmedPlanningIntentRecordDecodingError.invalidRecord
        }
        switch kind {
        case .daily:
            guard record.targetUntil == nil else {
                throw ConfirmedPlanningIntentRecordDecodingError.invalidRecord
            }
            return .daily
        case .weekly:
            guard record.targetUntil == nil else {
                throw ConfirmedPlanningIntentRecordDecodingError.invalidRecord
            }
            return .weekly
        case .until:
            guard let date = record.targetUntil else {
                throw ConfirmedPlanningIntentRecordDecodingError.invalidRecord
            }
            return .until(date)
        }
    }

    private func decodeTarget(
        _ record: ConfirmedPlanningIntentRecord
    ) throws -> AllocationTargetIntent {
        guard let mode = ConfirmedPlanningIntentTargetMode(
            rawValue: record.targetModeRaw
        ) else {
            throw ConfirmedPlanningIntentRecordDecodingError.invalidRecord
        }
        switch mode {
        case .none:
            guard record.targetUnitRaw == nil,
                  record.minimumValue == nil,
                  record.desiredValue == nil else {
                throw ConfirmedPlanningIntentRecordDecodingError.invalidRecord
            }
            return .none
        case .desired:
            guard let unit = record.targetUnitRaw.flatMap(
                ConfirmedPlanningIntentTargetUnit.init(rawValue:)
            ),
            record.minimumValue == nil,
            let desired = record.desiredValue else {
                throw ConfirmedPlanningIntentRecordDecodingError.invalidRecord
            }
            return .desired(try amount(unit: unit, value: desired))
        case .band:
            guard let unit = record.targetUnitRaw.flatMap(
                ConfirmedPlanningIntentTargetUnit.init(rawValue:)
            ),
            let minimum = record.minimumValue,
            let desired = record.desiredValue else {
                throw ConfirmedPlanningIntentRecordDecodingError.invalidRecord
            }
            return .band(try AllocationTargetBand(
                minimum: amount(unit: unit, value: minimum),
                desired: amount(unit: unit, value: desired)
            ))
        }
    }

    private func amount(
        unit: ConfirmedPlanningIntentTargetUnit,
        value: Int
    ) throws -> TargetAmount {
        switch unit {
        case .duration: .duration(try PlanningDuration(minutes: value))
        case .occurrences: try .occurrences(value)
        }
    }
}
