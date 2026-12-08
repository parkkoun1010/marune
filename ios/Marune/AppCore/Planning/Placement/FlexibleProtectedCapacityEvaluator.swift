import Foundation

enum FlexibleProtectedCapacityEvaluator {
    static func violations(
        constraints: [FlexibleProtectedCapacity],
        occupiedIntervals: [PlanningTimeInterval]
    ) -> [UUID] {
        var violations: [UUID] = []
        for constraint in constraints {
            let clipped = occupiedIntervals.compactMap {
                try? $0.clipped(to: constraint.window)
            }.compactMap { $0 }
            let occupied = merged(clipped)
            var cursor = constraint.window.start
            var longestUnoccupiedMinutes = 0
            for interval in occupied {
                if cursor < interval.start {
                    longestUnoccupiedMinutes = max(
                        longestUnoccupiedMinutes,
                        Int(interval.start.timeIntervalSince(cursor) / 60)
                    )
                }
                cursor = max(cursor, interval.end)
            }
            if cursor < constraint.window.end {
                longestUnoccupiedMinutes = max(
                    longestUnoccupiedMinutes,
                    Int(constraint.window.end.timeIntervalSince(cursor) / 60)
                )
            }
            if longestUnoccupiedMinutes < constraint.requiredMinutes {
                violations.append(constraint.patternID)
            }
        }
        return Array(Set(violations)).sorted { $0.uuidString < $1.uuidString }
    }

    private static func merged(
        _ values: [PlanningTimeInterval]
    ) -> [PlanningTimeInterval] {
        let ordered = values.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            return $0.end < $1.end
        }
        var result: [PlanningTimeInterval] = []
        for value in ordered {
            guard let last = result.last,
                  value.start <= last.end else {
                result.append(value)
                continue
            }
            guard let joined = try? PlanningTimeInterval(
                start: last.start,
                end: max(last.end, value.end)
            ) else { continue }
            result[result.count - 1] = joined
        }
        return result
    }
}
