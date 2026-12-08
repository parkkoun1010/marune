import Foundation

enum PlanningIntervalNormalizer {
    static func normalize(
        _ intervals: [PlanningTimeInterval],
        clippedTo horizon: PlanningTimeInterval
    ) throws -> [PlanningTimeInterval] {
        let sorted = try intervals
            .compactMap { try $0.clipped(to: horizon) }
            .sorted(by: intervalOrder)
        guard var current = sorted.first else { return [] }
        var result: [PlanningTimeInterval] = []
        result.reserveCapacity(sorted.count)

        for interval in sorted.dropFirst() {
            if interval.start <= current.end {
                current = try PlanningTimeInterval(
                    start: current.start,
                    end: max(current.end, interval.end)
                )
            } else {
                result.append(current)
                current = interval
            }
        }
        result.append(current)
        return result
    }

    static func subtract(
        occupied: [PlanningTimeInterval],
        from available: [PlanningTimeInterval],
        within horizon: PlanningTimeInterval
    ) throws -> [PlanningTimeInterval] {
        let normalizedAvailable = try normalize(available, clippedTo: horizon)
        let normalizedOccupied = try normalize(occupied, clippedTo: horizon)
        var result: [PlanningTimeInterval] = []
        var occupiedIndex = 0

        for availableInterval in normalizedAvailable {
            var cursor = availableInterval.start
            while occupiedIndex < normalizedOccupied.count,
                  normalizedOccupied[occupiedIndex].end <= cursor {
                occupiedIndex += 1
            }
            var scanIndex = occupiedIndex
            while scanIndex < normalizedOccupied.count,
                  normalizedOccupied[scanIndex].start < availableInterval.end {
                let blocker = normalizedOccupied[scanIndex]
                if cursor < blocker.start {
                    result.append(try PlanningTimeInterval(
                        start: cursor,
                        end: min(blocker.start, availableInterval.end)
                    ))
                }
                cursor = max(cursor, blocker.end)
                if cursor >= availableInterval.end { break }
                scanIndex += 1
            }
            if cursor < availableInterval.end {
                result.append(try PlanningTimeInterval(
                    start: cursor,
                    end: availableInterval.end
                ))
            }
        }
        return result
    }

    static func intersections(
        _ lhs: [PlanningTimeInterval],
        _ rhs: [PlanningTimeInterval],
        within horizon: PlanningTimeInterval
    ) throws -> [PlanningTimeInterval] {
        let left = try normalize(lhs, clippedTo: horizon)
        let right = try normalize(rhs, clippedTo: horizon)
        var result: [PlanningTimeInterval] = []
        var leftIndex = 0
        var rightIndex = 0
        while leftIndex < left.count, rightIndex < right.count {
            let start = max(left[leftIndex].start, right[rightIndex].start)
            let end = min(left[leftIndex].end, right[rightIndex].end)
            if start < end {
                result.append(try PlanningTimeInterval(start: start, end: end))
            }
            if left[leftIndex].end < right[rightIndex].end {
                leftIndex += 1
            } else {
                rightIndex += 1
            }
        }
        return result
    }

    private static func intervalOrder(
        _ lhs: PlanningTimeInterval,
        _ rhs: PlanningTimeInterval
    ) -> Bool {
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        return lhs.end < rhs.end
    }
}
