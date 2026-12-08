import Foundation

/// Pure lexicographic/Pareto comparison for Phase 6E allocation plans.
///
/// Tiers are compared from required through optional. Within one tier, a plan
/// dominates only when it is no worse for every commitment and strictly better
/// for at least one. Amounts belonging to different commitments or target kinds
/// are never added into a global score.
struct AllocationParetoFrontier: Sendable {
    static let tierOrder: [AllocationTier] = [
        .required,
        .intendedMinimum,
        .focusDesired,
        .maintainDesired,
        .optional,
    ]

    func frontier(_ plans: [AllocationPlan]) throws -> [AllocationPlan] {
        let unique = try deduplicated(plans)
        let survivors = try unique.filter { candidate in
            try !unique.contains { other in
                guard other != candidate else { return false }
                return try dominates(other, candidate)
            }
        }
        return try survivors.sorted { lhs, rhs in
            try signature(lhs) < signature(rhs)
        }
    }

    func dominates(_ lhs: AllocationPlan, _ rhs: AllocationPlan) throws -> Bool {
        for tier in Self.tierOrder {
            let comparison = try compare(
                grants(lhs.grants, at: tier),
                grants(rhs.grants, at: tier)
            )
            switch comparison {
            case .equal:
                continue
            case .leftDominates:
                return true
            case .rightDominates, .incomparable:
                return false
            }
        }
        return false
    }

    func compare(
        _ lhs: [CommitmentID: TargetAmount],
        _ rhs: [CommitmentID: TargetAmount]
    ) throws -> ParetoComparison {
        let ids = Set(lhs.keys).union(rhs.keys).sorted()
        var leftStrictlyBetter = false
        var rightStrictlyBetter = false

        for id in ids {
            let kind = lhs[id]?.kind ?? rhs[id]?.kind
            guard let kind else { continue }
            let left = lhs[id] ?? .zero(kind: kind)
            let right = rhs[id] ?? .zero(kind: kind)
            guard left.kind == right.kind else {
                throw TargetValidationError.kindMismatch
            }
            if try left.isBelow(right) {
                rightStrictlyBetter = true
            } else if try right.isBelow(left) {
                leftStrictlyBetter = true
            }
        }

        return switch (leftStrictlyBetter, rightStrictlyBetter) {
        case (false, false): .equal
        case (true, false): .leftDominates
        case (false, true): .rightDominates
        case (true, true): .incomparable
        }
    }

    func grants(
        _ grants: [AllocationGrant],
        at tier: AllocationTier
    ) throws -> [CommitmentID: TargetAmount] {
        var result: [CommitmentID: TargetAmount] = [:]
        for grant in grants where grant.tier == tier {
            if let current = result[grant.commitmentID] {
                result[grant.commitmentID] = try current.adding(grant.amount)
            } else {
                result[grant.commitmentID] = grant.amount
            }
        }
        return result
    }

    private func deduplicated(_ plans: [AllocationPlan]) throws -> [AllocationPlan] {
        var values: [String: AllocationPlan] = [:]
        for plan in plans {
            values[try signature(plan)] = plan
        }
        return values.keys.sorted().compactMap { values[$0] }
    }

    func signature(_ plan: AllocationPlan) throws -> String {
        let grantParts = try plan.grants.sorted(by: Self.grantOrder).map { grant in
            let amount = try Self.amountSignature(grant.amount)
            return "\(grant.tier.rawValue):\(grant.commitmentID.rawValue):\(grant.workItemID.rawValue):\(amount)"
        }
        let deficitParts = try plan.deficits.sorted(by: Self.deficitOrder).map { deficit in
            let amount = try Self.amountSignature(deficit.amount)
            return "\(deficit.tier.rawValue):\(deficit.commitmentID.rawValue):\(amount):\(String(describing: deficit.failure))"
        }
        let tradeoffParts = plan.tradeoffs.sorted(by: Self.tradeoffOrder).map { tradeoff in
            "\(tradeoff.kind.rawValue):\(tradeoff.commitmentIDs.map(\.rawValue).joined(separator: ","))"
        }
        return [
            grantParts.joined(separator: "|"),
            deficitParts.joined(separator: "|"),
            tradeoffParts.joined(separator: "|"),
        ].joined(separator: "#")
    }

    static func grantOrder(_ lhs: AllocationGrant, _ rhs: AllocationGrant) -> Bool {
        if lhs.tier != rhs.tier { return lhs.tier > rhs.tier }
        if lhs.commitmentID != rhs.commitmentID {
            return lhs.commitmentID < rhs.commitmentID
        }
        return lhs.workItemID < rhs.workItemID
    }

    static func deficitOrder(_ lhs: AllocationDeficit, _ rhs: AllocationDeficit) -> Bool {
        if lhs.tier != rhs.tier { return lhs.tier > rhs.tier }
        return lhs.commitmentID < rhs.commitmentID
    }

    static func tradeoffOrder(_ lhs: AllocationTradeoff, _ rhs: AllocationTradeoff) -> Bool {
        if lhs.kind != rhs.kind { return lhs.kind.rawValue < rhs.kind.rawValue }
        return lhs.commitmentIDs.lexicographicallyPrecedes(rhs.commitmentIDs)
    }

    private static func amountSignature(_ amount: TargetAmount) throws -> String {
        switch amount {
        case .duration(let duration): "duration:\(duration.minutes)"
        case .occurrences(let count): "occurrences:\(count.value)"
        }
    }
}

enum ParetoComparison: Equatable, Sendable {
    case equal
    case leftDominates
    case rightDominates
    case incomparable
}
