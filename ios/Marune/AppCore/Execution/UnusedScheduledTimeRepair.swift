import Foundation

enum UnusedScheduledTimeRepair {
    static func offer(
        plannedDuration: PlanningDuration,
        confirmedOutcome: ConfirmedExecutionOutcome?,
        confirmedDuration: PlanningDuration?
    ) -> PlanningDuration? {
        switch confirmedOutcome {
        case nil, .completed:
            return nil
        case .notDone:
            return plannedDuration
        case .partial:
            guard let confirmedDuration else { return nil }
            let unusedMinutes = max(0, plannedDuration.minutes - confirmedDuration.minutes)
            guard unusedMinutes > 0 else { return nil }
            return try? PlanningDuration(minutes: unusedMinutes)
        }
    }
}
