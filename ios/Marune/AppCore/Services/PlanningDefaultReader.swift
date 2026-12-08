import Foundation
import SwiftData

/// A routine's default as 관리 shows it and saves it (step 1 S6): its level and its 최소.
struct RoutinePlanningDefault: Equatable, Sendable {
    let level: PlanningLevel
    /// Its 최소, at most its weekly target, or nil for none.
    let minimum: Int?
}

/// How 관리 reads an item's default (step 1 S6, plan §1.2): from the item's stored default row and
/// its own fields, by the rule `WeeklyLevelResolver` reads, so 관리, the weekly list, and planning
/// name one level. This week's values play no part here.
enum PlanningDefaultReader {
    /// The stored default rows of routines or of projects, by item. A row that cannot be read is
    /// left out, so 관리 still opens; planning refuses such a row on its own.
    @MainActor
    static func rows(
        of kind: ConfirmedPlanningIntentSourceKind,
        in context: ModelContext
    ) throws -> [UUID: ConfirmedCommitmentIntent] {
        let kindRaw = kind.rawValue
        let persistent = ConfirmedPlanningIntentScopeKind.persistent.rawValue
        let stored = try context.fetch(FetchDescriptor<ConfirmedPlanningIntent>(
            predicate: #Predicate { $0.sourceKindRaw == kindRaw && $0.scopeRaw == persistent }
        ))
        var result: [UUID: ConfirmedCommitmentIntent] = [:]
        for row in stored {
            guard let intent = try? ConfirmedPlanningIntentRecordDecoder().decode(record(of: row)) else {
                continue
            }
            result[row.sourceStableID] = intent
        }
        return result
    }

    /// A routine's default: 쉼 while it rests by default (쉬는 중), else its row's level or its pace,
    /// and the row's 최소 at most its weekly target, as `WeeklyLevelResolver` reads them.
    static func routine(
        pace: PaceState,
        target: Int,
        row: ConfirmedCommitmentIntent?
    ) -> RoutinePlanningDefault {
        guard pace != .dormant else { return RoutinePlanningDefault(level: .rest, minimum: nil) }
        let level = row.flatMap { PlanningLevel(strength: $0.policy.strength, role: $0.policy.role) }
            ?? PlanningLevel(pace: pace)
        guard case .occurrences(let count)? = row?.policy.allocationTarget.minimum,
              count.value > 0, target > 0 else {
            return RoutinePlanningDefault(level: level, minimum: nil)
        }
        return RoutinePlanningDefault(level: level, minimum: min(count.value, target))
    }

    /// A project's level: 보류 and 완료 as its 분류, and an open project's row's level when it has
    /// one, else its 분류 (집중 or 유지). A row left on a project that rests is not read, as planning
    /// reads none for it.
    static func project(
        classification: ProjectClassification,
        row: ConfirmedCommitmentIntent?
    ) -> ProjectLevel {
        guard classification.isInWeeklyPlan,
              let level = row.flatMap({ PlanningLevel(strength: $0.policy.strength, role: $0.policy.role) })
        else {
            return ProjectLevel(classification)
        }
        return ProjectLevel(level)
    }

    private static func record(of row: ConfirmedPlanningIntent) -> ConfirmedPlanningIntentRecord {
        ConfirmedPlanningIntentRecord(
            sourceKindRaw: row.sourceKindRaw,
            sourceStableID: row.sourceStableID,
            scopeRaw: row.scopeRaw,
            effectiveStart: row.effectiveStart,
            effectiveEnd: row.effectiveEnd,
            strengthRaw: row.strengthRaw,
            roleRaw: row.roleRaw,
            targetModeRaw: row.targetModeRaw,
            targetUnitRaw: row.targetUnitRaw,
            minimumValue: row.minimumValue,
            desiredValue: row.desiredValue,
            targetHorizonRaw: row.targetHorizonRaw,
            targetUntil: row.targetUntil,
            confirmationOriginRaw: row.confirmationOriginRaw
        )
    }
}
