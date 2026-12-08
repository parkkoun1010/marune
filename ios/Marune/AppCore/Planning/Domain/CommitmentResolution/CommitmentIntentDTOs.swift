import Foundation

enum CommitmentIntentScope: Equatable, Hashable, Sendable {
    case persistent
    case horizonOverride(DateInterval)

    func isCurrent(at now: Date, planningHorizon: DateInterval) -> Bool {
        switch self {
        case .persistent:
            true
        case .horizonOverride(let interval):
            interval.start <= now
                && now < interval.end
                && interval.start < planningHorizon.end
                && interval.end > planningHorizon.start
        }
    }
}

/// This type is the confirmation boundary. Iru text cannot construct a planning
/// policy until a caller has converted a user-confirmed interpretation into this
/// structured value.
struct ConfirmedCommitmentIntent: Equatable, Hashable, Sendable {
    let commitmentSource: CommitmentSource
    let policy: CommitmentPolicy
    let intentSource: CommitmentIntentSource
    let scope: CommitmentIntentScope

    init(
        commitmentSource: CommitmentSource,
        policy: CommitmentPolicy,
        intentSource: CommitmentIntentSource,
        scope: CommitmentIntentScope
    ) throws {
        switch (intentSource, scope) {
        case (.explicitPersistent, .persistent),
             (.horizonOverride, .horizonOverride),
             (.iruConfirmed, _):
            break
        case (.explicitPersistent, .horizonOverride),
             (.horizonOverride, .persistent),
             (.routineTarget, _),
             (.itemLevel, _),
             (.lifeAreaDirection, _),
             (.workItemPlanningRequest, _):
            throw PlanningError.invalidRequest
        }
        try ConfirmedIntentSemanticContract.validate(
            source: commitmentSource,
            policy: policy,
            scope: scope
        )
        self.commitmentSource = commitmentSource
        self.policy = policy
        self.intentSource = intentSource
        self.scope = scope
    }

    /// PII-free total ordering for canonical snapshots. Policy fields are part of
    /// the key so even conflicting same-precedence inputs remain permutation-stable
    /// before the resolver reports their typed ambiguity.
    var canonicalOrderKey: String {
        [
            Self.sourceKey(commitmentSource),
            Self.scopeKey(scope),
            intentSource.rawValue,
            policy.strength.rawValue,
            policy.role.rawValue,
            Self.horizonKey(policy.horizon),
            Self.targetKey(policy.allocationTarget)
        ].joined(separator: "|")
    }

    var logicalKey: PlanningIntentLogicalKey {
        let keyScope: PlanningIntentScopeKey
        switch scope {
        case .persistent:
            keyScope = .persistent
        case .horizonOverride(let interval):
            keyScope = .bounded(start: interval.start, end: interval.end)
        }
        return PlanningIntentLogicalKey(
            source: commitmentSource,
            scope: keyScope
        )
    }

    private static func sourceKey(_ source: CommitmentSource) -> String {
        switch source {
        case .lifeArea(let id): "lifeArea:\(id.uuidString.lowercased())"
        case .project(let id): "project:\(id.uuidString.lowercased())"
        case .projectStep(let id): "projectStep:\(id.uuidString.lowercased())"
        case .workItem(let id): "workItem:\(id.uuidString.lowercased())"
        case .routine(let id): "routine:\(id.uuidString.lowercased())"
        case .explicit(let id): "explicit:\(id.uuidString.lowercased())"
        }
    }

    private static func scopeKey(_ scope: CommitmentIntentScope) -> String {
        switch scope {
        case .persistent:
            "persistent"
        case .horizonOverride(let interval):
            "override:\(dateKey(interval.start)):\(dateKey(interval.end))"
        }
    }

    private static func horizonKey(_ horizon: CommitmentHorizon) -> String {
        switch horizon {
        case .daily: "daily"
        case .weekly: "weekly"
        case .until(let date): "until:\(dateKey(date))"
        }
    }

    private static func targetKey(_ target: AllocationTargetIntent) -> String {
        switch target {
        case .none:
            "none"
        case .desired(let amount):
            "desired:\(amountKey(amount))"
        case .band(let band):
            "band:\(amountKey(band.minimum)):\(amountKey(band.desired))"
        }
    }

    private static func amountKey(_ amount: TargetAmount) -> String {
        switch amount {
        case .duration(let duration): "duration:\(duration.minutes)"
        case .occurrences(let count): "occurrences:\(count.value)"
        }
    }

    private static func dateKey(_ date: Date) -> UInt64 {
        date.timeIntervalSinceReferenceDate.bitPattern
    }
}

enum PlanningIntentEvidence: Equatable, Hashable, Sendable {
    case confirmed(ConfirmedCommitmentIntent)
    case unconfirmedInterpretation(commitmentSource: CommitmentSource)
}
