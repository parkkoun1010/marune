import Foundation

enum CommitmentStrength: String, Equatable, Hashable, Sendable {
    case required
    case intended
    case optional
}

enum CommitmentRole: String, Equatable, Hashable, Sendable {
    case focus
    case maintain
    /// A persisted quantity with no explicit allocation direction. This value
    /// is resolved against an explicit parent direction or the existing child
    /// fallback before a commitment reaches Allocation.
    case unspecified
}

enum CommitmentHorizon: Equatable, Hashable, Sendable {
    case daily
    case weekly
    case until(Date)
}

enum CommitmentIntentSource: String, Equatable, Hashable, Sendable {
    case explicitPersistent
    case horizonOverride
    case routineTarget
    /// Read-side level of an item from its own fields (step 1): a project's 분류 for the tasks it
    /// carries, or 유지 for a standalone task with nothing else. It is never persisted. It replaces
    /// the deadline fallback, which gave a project with a deadline a commitment that planned nothing.
    case itemLevel
    case iruConfirmed
    /// Read-side composition of a direct LifeArea direction with a narrower
    /// Project or Routine policy. It is never persisted as a child intent.
    case lifeAreaDirection
    /// One transient explicit WorkItem planning request. Persistence and
    /// ConfirmedCommitmentIntent construction reject this provenance.
    case workItemPlanningRequest
}

enum CommitmentSource: Equatable, Hashable, Sendable {
    case lifeArea(lifeAreaID: UUID)
    case project(projectID: UUID)
    case projectStep(projectStepID: UUID)
    case workItem(workItemID: UUID)
    case routine(routineID: UUID)
    case explicit(sourceID: UUID)
}

enum TargetAmountKind: String, Equatable, Hashable, Sendable {
    case duration
    case occurrences
}

enum TargetAmount: Equatable, Hashable, Sendable {
    case duration(PlanningDuration)
    case occurrences(PlanningOccurrenceCount)

    static func occurrences(_ count: Int) throws -> Self {
        .occurrences(try PlanningOccurrenceCount(count))
    }

    var kind: TargetAmountKind {
        switch self {
        case .duration:
            .duration
        case .occurrences:
            .occurrences
        }
    }

    func deficit(after projected: TargetAmount) throws -> TargetAmount {
        guard kind == projected.kind else {
            throw TargetValidationError.kindMismatch
        }
        switch (self, projected) {
        case let (.duration(target), .duration(actual)):
            return .duration(try PlanningDuration(
                minutes: max(0, target.minutes - actual.minutes)
            ))
        case let (.occurrences(target), .occurrences(actual)):
            return .occurrences(try PlanningOccurrenceCount(
                max(0, target.value - actual.value)
            ))
        default:
            throw TargetValidationError.kindMismatch
        }
    }

    func isBelow(_ other: TargetAmount) throws -> Bool {
        guard kind == other.kind else {
            throw TargetValidationError.kindMismatch
        }
        switch (self, other) {
        case let (.duration(lhs), .duration(rhs)):
            return lhs < rhs
        case let (.occurrences(lhs), .occurrences(rhs)):
            return lhs < rhs
        default:
            throw TargetValidationError.kindMismatch
        }
    }

    func adding(_ other: TargetAmount) throws -> TargetAmount {
        guard kind == other.kind else {
            throw TargetValidationError.kindMismatch
        }
        switch (self, other) {
        case let (.duration(lhs), .duration(rhs)):
            let (minutes, overflow) = lhs.minutes.addingReportingOverflow(rhs.minutes)
            guard !overflow else { throw PlanningError.quantityOverflow }
            return .duration(try PlanningDuration(minutes: minutes))
        case let (.occurrences(lhs), .occurrences(rhs)):
            let (value, overflow) = lhs.value.addingReportingOverflow(rhs.value)
            guard !overflow else { throw PlanningError.quantityOverflow }
            return .occurrences(try PlanningOccurrenceCount(value))
        default:
            throw TargetValidationError.kindMismatch
        }
    }

    static func zero(kind: TargetAmountKind) -> TargetAmount {
        switch kind {
        case .duration:
            .duration(.zero)
        case .occurrences:
            .occurrences(.zero)
        }
    }
}

struct AllocationTargetBand: Equatable, Hashable, Sendable {
    let minimum: TargetAmount
    let desired: TargetAmount

    init(minimum: TargetAmount, desired: TargetAmount) throws {
        guard minimum.kind == desired.kind else {
            throw TargetValidationError.kindMismatch
        }
        guard !(try desired.isBelow(minimum)) else {
            throw TargetValidationError.desiredBelowMinimum
        }
        self.minimum = minimum
        self.desired = desired
    }
}

enum AllocationTargetIntent: Equatable, Hashable, Sendable {
    case none
    case desired(TargetAmount)
    case band(AllocationTargetBand)

    var minimum: TargetAmount? {
        switch self {
        case .none, .desired:
            nil
        case .band(let band):
            band.minimum
        }
    }

    var desired: TargetAmount? {
        switch self {
        case .none:
            nil
        case .desired(let desired):
            desired
        case .band(let band):
            band.desired
        }
    }
}

enum WorkDivisibility: Equatable, Hashable, Sendable {
    case divisible(minimumChunk: PlanningDuration)
    case atomic
    /// A task long enough to split (step 1 S11): granted whole like `atomic`, and placed whole
    /// where it fits whole, otherwise in pieces as `TaskPieces` says.
    case pieces

    /// Whether allocation grants the work whole, never a part of it.
    var grantsWhole: Bool {
        if case .divisible = self { return false }
        return true
    }
}

/// How a task is placed in pieces (박건, 2026-11-25): each piece at least 30 minutes, its length a
/// multiple of 15 minutes, one rule for every task. A task whose length is not a multiple of 15
/// keeps its extra minutes in one piece.
enum TaskPieces {
    static let minimumMinutes = 30
    static let unitMinutes = 15

    /// Below an hour no two pieces of 30 minutes exist, so such a task goes whole.
    static func divisibility(minutes: Int) -> WorkDivisibility {
        minutes >= 2 * minimumMinutes ? .pieces : .atomic
    }
}

struct CommitmentPolicy: Equatable, Hashable, Sendable {
    let strength: CommitmentStrength
    let role: CommitmentRole
    let horizon: CommitmentHorizon
    let allocationTarget: AllocationTargetIntent
}

struct ResolvedCommitment: Equatable, Hashable, Sendable {
    let id: CommitmentID
    let source: CommitmentSource
    let policy: CommitmentPolicy
    let intentSource: CommitmentIntentSource
    let coverage: ResolvedCommitmentCoverage
}

/// Coverage is factual read-side evidence, not demand estimation. Unknown
/// attribution remains nil instead of manufacturing zero work or a deficit.
struct ResolvedCommitmentCoverage: Equatable, Hashable, Sendable {
    let realized: TargetAmount?
    let alreadyScheduled: TargetAmount?
    let projected: TargetAmount?
    let minimumDeficit: TargetAmount?
    let desiredDeficit: TargetAmount?

    init(
        targetIntent: AllocationTargetIntent,
        realized: TargetAmount?,
        alreadyScheduled: TargetAmount?
    ) throws {
        guard targetIntent != .none else {
            self.realized = nil
            self.alreadyScheduled = nil
            projected = nil
            minimumDeficit = nil
            desiredDeficit = nil
            return
        }
        guard let targetKind = targetIntent.desired?.kind,
              let realized,
              let alreadyScheduled,
              realized.kind == targetKind,
              alreadyScheduled.kind == targetKind else {
            self.realized = realized
            self.alreadyScheduled = alreadyScheduled
            projected = nil
            minimumDeficit = nil
            desiredDeficit = nil
            return
        }

        let projected = try realized.adding(alreadyScheduled)
        self.realized = realized
        self.alreadyScheduled = alreadyScheduled
        self.projected = projected
        minimumDeficit = try targetIntent.minimum?.deficit(after: projected)
        desiredDeficit = try targetIntent.desired?.deficit(after: projected)
    }

    private init() {
        realized = nil
        alreadyScheduled = nil
        projected = nil
        minimumDeficit = nil
        desiredDeficit = nil
    }

    static let none = ResolvedCommitmentCoverage()
}
