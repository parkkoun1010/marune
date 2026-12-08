import Foundation

/// The one persistence-independent semantic gate for confirmed planning intent.
/// Raw-record callers decode first, then enter this same contract through
/// `ConfirmedCommitmentIntent`.
enum ConfirmedIntentSemanticContract {
    static func validate(
        source: CommitmentSource,
        policy: CommitmentPolicy,
        scope: CommitmentIntentScope
    ) throws {
        try validate(scope: scope)
        if case .until(let date) = policy.horizon,
           !date.timeIntervalSinceReferenceDate.isFinite {
            throw PlanningError.invalidRequest
        }
        if desiredAmountIsZero(policy.allocationTarget) {
            guard case .horizonOverride = scope,
                  policy.strength == .intended,
                  policy.horizon == .weekly else {
                throw PlanningError.invalidRequest
            }
            switch source {
            case .routine:
                guard policy.role == .unspecified,
                      isWeeklyOccurrenceTarget(policy.allocationTarget) else {
                    throw PlanningError.invalidRequest
                }
            // 쉼 for one week of a project or a task (step 1, plan §1.5).
            case .project, .workItem:
                guard policy.role == .maintain,
                      case .desired(.duration) = policy.allocationTarget else {
                    throw PlanningError.invalidRequest
                }
            case .lifeArea, .projectStep, .explicit:
                throw PlanningError.invalidRequest
            }
        }

        switch source {
        case .lifeArea:
            guard isExplicitDirection(policy),
                  policy.horizon == .weekly,
                  policy.allocationTarget == .none else {
                throw PlanningError.invalidRequest
            }

        case .routine:
            if policy.role == .unspecified {
                guard policy.strength == .intended,
                      policy.horizon == .weekly,
                      isWeeklyOccurrenceTarget(policy.allocationTarget) else {
                    throw PlanningError.invalidRequest
                }
            }
        // A task's 남은 시간 for one week with no level of its own (step 1, plan §1.5).
        case .workItem where policy.role == .unspecified:
            guard policy.strength == .intended,
                  policy.horizon == .weekly,
                  case .desired(.duration(let minutes)) = policy.allocationTarget,
                  minutes.minutes > 0,
                  case .horizonOverride = scope else {
                throw PlanningError.invalidRequest
            }
        case .project, .projectStep, .workItem, .explicit:
            guard policy.role != .unspecified else {
                throw PlanningError.invalidRequest
            }
        }
    }

    private static func validate(scope: CommitmentIntentScope) throws {
        guard case .horizonOverride(let interval) = scope else { return }
        guard interval.start.timeIntervalSinceReferenceDate.isFinite,
              interval.end.timeIntervalSinceReferenceDate.isFinite,
              interval.start < interval.end else {
            throw PlanningError.invalidSnapshotHorizon
        }
    }

    private static func isExplicitDirection(_ policy: CommitmentPolicy) -> Bool {
        switch (policy.strength, policy.role) {
        case (.intended, .focus), (.intended, .maintain), (.optional, .maintain):
            true
        case (.required, _), (.optional, .focus),
             (.intended, .unspecified), (.optional, .unspecified):
            false
        }
    }

    private static func isWeeklyOccurrenceTarget(
        _ target: AllocationTargetIntent
    ) -> Bool {
        switch target {
        case .desired(.occurrences):
            true
        case .band(let band):
            band.minimum.kind == .occurrences && band.desired.kind == .occurrences
        case .none, .desired(.duration):
            false
        }
    }

    private static func desiredAmountIsZero(
        _ target: AllocationTargetIntent
    ) -> Bool {
        switch target.desired {
        case .duration(let duration):
            duration.minutes == 0
        case .occurrences(let count):
            count.value == 0
        case nil:
            false
        }
    }
}
