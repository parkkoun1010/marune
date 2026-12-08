import Foundation

struct RoutineWeekStateBuilder: Sendable {
    func touchedWeeks(
        referenceNow: Date,
        horizon: PlanningHorizon,
        calendar: Calendar
    ) throws -> [RoutineTouchedWeek] {
        let concrete = try PlanningTimeInterval(
            start: horizon.concreteStart,
            end: horizon.concreteEnd
        )
        let referenceWeek = MaruneWeekSemantics.interval(
            containing: referenceNow,
            calendar: calendar
        )
        var week = MaruneWeekSemantics.interval(
            containing: concrete.start,
            calendar: calendar
        )
        var result: [RoutineTouchedWeek] = []

        while week.start < concrete.end {
            let interval = try PlanningTimeInterval(start: week.start, end: week.end)
            if let visible = try interval.clipped(to: concrete) {
                result.append(RoutineTouchedWeek(
                    identity: RoutineWeekIdentity(weekStart: week.start, calendar: calendar),
                    interval: interval,
                    concreteVisibleInterval: visible,
                    horizonRole: week.start == referenceWeek.start
                        ? .currentWeekDue
                        : .futureWeekVisible
                ))
            }
            guard let nextWeekStart = calendar.date(
                byAdding: .day,
                value: 7,
                to: week.start
            ), nextWeekStart > week.start else {
                throw PlanningFoundationError.calendarArithmeticFailed
            }
            week = MaruneWeekSemantics.interval(
                containing: nextWeekStart,
                calendar: calendar
            )
        }

        guard !result.isEmpty else {
            throw PlanningFoundationError.inconsistentRealitySnapshot
        }
        return result
    }
}
