import Foundation

struct RecurringTimePatternProjector: Sendable {
    func project(
        _ patterns: [RecurringTimePatternValue],
        within horizon: PlanningTimeInterval,
        calendar: Calendar
    ) throws -> [RecurringPatternConstraint] {
        let calendar = calendar
        let horizonStartDay = calendar.startOfDay(for: horizon.start)
        guard let firstDay = calendar.date(byAdding: .day, value: -1, to: horizonStartDay),
              let endDay = calendar.date(
                byAdding: .day,
                value: 1,
                to: calendar.startOfDay(for: horizon.end)
              ) else {
            throw PlanningError.internalInvariantViolation("recurringProjectionBounds")
        }

        // A slot of the usual week is never blocked time.
        let patterns = patterns.filter { !$0.treatment.isUsualWeekSlot }
        var result: [RecurringPatternConstraint] = []
        var day = firstDay
        while day <= endDay {
            let weekday = calendar.component(.weekday, from: day)
            let dateKey = Self.dateKey(day, calendar: calendar)
            for pattern in patterns where pattern.weekdays.contains(calendarWeekday: weekday) {
                guard Self.isActive(pattern, on: dateKey) else { continue }
                let occurrence = try project(
                    pattern,
                    occurrenceDay: day,
                    dateKey: dateKey,
                    horizon: horizon,
                    calendar: calendar
                )
                result.append(contentsOf: occurrence)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else {
                throw PlanningError.internalInvariantViolation("recurringProjectionDayAdvance")
            }
            day = next
        }
        return Array(Set(result)).sorted(by: Self.constraintOrder)
    }

    private func project(
        _ pattern: RecurringTimePatternValue,
        occurrenceDay: Date,
        dateKey: String,
        horizon: PlanningTimeInterval,
        calendar: Calendar
    ) throws -> [RecurringPatternConstraint] {
        // A sleep that reaches midnight, fixed or a window, starts the day before its weekday.
        let startOffset = RecurringTimePatternDaySemantics.occurrenceStartMinuteOffset(
            kind: pattern.kind,
            timeShape: pattern.timeShape
        )
        switch pattern.timeShape {
        case .fixed(let startMinute, let durationMinutes):
            let start = try localDate(
                occurrenceDay: occurrenceDay,
                minuteOffset: startMinute + startOffset,
                calendar: calendar
            )
            let end = try localDate(
                occurrenceDay: occurrenceDay,
                minuteOffset: startMinute + durationMinutes + startOffset,
                calendar: calendar
            )
            var values: [RecurringPatternConstraint] = []
            if let interval = try clipped(start: start, end: end, to: horizon) {
                values.append(RecurringPatternConstraint(
                    patternID: pattern.id,
                    occurrenceDateKey: dateKey,
                    patternKind: pattern.kind,
                    constraintKind: .fixed,
                    treatment: pattern.treatment,
                    interval: interval,
                    requiredProtectedMinutes: nil
                ))
            }
            if pattern.travelBeforeMinutes > 0,
               let interval = try clipped(
                   start: try localDate(
                       occurrenceDay: occurrenceDay,
                       minuteOffset: startMinute + startOffset
                           - pattern.travelBeforeMinutes,
                       calendar: calendar
                   ),
                   end: start,
                   to: horizon
               ) {
                values.append(RecurringPatternConstraint(
                    patternID: pattern.id,
                    occurrenceDateKey: dateKey,
                    patternKind: .transit,
                    constraintKind: .travelBefore,
                    treatment: .unavailable,
                    interval: interval,
                    requiredProtectedMinutes: nil
                ))
            }
            if pattern.travelAfterMinutes > 0,
               let interval = try clipped(
                   start: end,
                   end: try localDate(
                       occurrenceDay: occurrenceDay,
                       minuteOffset: startMinute + durationMinutes + startOffset
                           + pattern.travelAfterMinutes,
                       calendar: calendar
                   ),
                   to: horizon
               ) {
                values.append(RecurringPatternConstraint(
                    patternID: pattern.id,
                    occurrenceDateKey: dateKey,
                    patternKind: .transit,
                    constraintKind: .travelAfter,
                    treatment: .unavailable,
                    interval: interval,
                    requiredProtectedMinutes: nil
                ))
            }
            return values

        case .flexibleProtected(let startMinute, let windowLength, let required):
            let start = try localDate(
                occurrenceDay: occurrenceDay,
                minuteOffset: startMinute + startOffset,
                calendar: calendar
            )
            let end = try localDate(
                occurrenceDay: occurrenceDay,
                minuteOffset: startMinute + windowLength + startOffset,
                calendar: calendar
            )
            guard let interval = try clipped(start: start, end: end, to: horizon) else {
                return []
            }
            return [RecurringPatternConstraint(
                patternID: pattern.id,
                occurrenceDateKey: dateKey,
                patternKind: pattern.kind,
                constraintKind: .flexibleProtected,
                treatment: .protected,
                interval: interval,
                requiredProtectedMinutes: min(required, interval.durationMinutes)
            )]
        }
    }

    private func localDate(
        occurrenceDay: Date,
        minuteOffset: Int,
        calendar: Calendar
    ) throws -> Date {
        let dayOffset = Int(floor(Double(minuteOffset) / 1_440.0))
        let minuteOfDay = minuteOffset - dayOffset * 1_440
        guard let targetDay = calendar.date(
            byAdding: .day,
            value: dayOffset,
            to: calendar.startOfDay(for: occurrenceDay)
        ) else {
            throw PlanningError.internalInvariantViolation("recurringProjectionDay")
        }
        let components = DateComponents(
            hour: minuteOfDay / 60,
            minute: minuteOfDay % 60,
            second: 0
        )
        guard let anchor = calendar.date(byAdding: .second, value: -1, to: targetDay),
              let date = calendar.nextDate(
                  after: anchor,
                  matching: components,
                  matchingPolicy: .nextTime,
                  repeatedTimePolicy: .first,
                  direction: .forward
              ) else {
            throw PlanningError.internalInvariantViolation("recurringProjectionWallClock")
        }
        return date
    }

    private func clipped(
        start: Date,
        end: Date,
        to horizon: PlanningTimeInterval
    ) throws -> PlanningTimeInterval? {
        guard start < end else {
            throw PlanningError.inconsistentSnapshot("invalidRecurringProjection")
        }
        return try PlanningTimeInterval(start: start, end: end).clipped(to: horizon)
    }

    private static func isActive(
        _ pattern: RecurringTimePatternValue,
        on dateKey: String
    ) -> Bool {
        if let start = pattern.activeStartDateKey, dateKey < start { return false }
        if let end = pattern.activeEndDateKey, dateKey > end { return false }
        return true
    }

    private static func dateKey(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    private static func constraintOrder(
        _ lhs: RecurringPatternConstraint,
        _ rhs: RecurringPatternConstraint
    ) -> Bool {
        if lhs.interval.start != rhs.interval.start { return lhs.interval.start < rhs.interval.start }
        if lhs.interval.end != rhs.interval.end { return lhs.interval.end < rhs.interval.end }
        if lhs.patternID != rhs.patternID {
            return lhs.patternID.uuidString < rhs.patternID.uuidString
        }
        return lhs.constraintKind.rawValue < rhs.constraintKind.rawValue
    }
}
