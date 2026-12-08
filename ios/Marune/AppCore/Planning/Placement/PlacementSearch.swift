import Foundation

enum PlacementIntervalGeometry {
    static func validIntervals(
        for item: PlanningWorkItem,
        horizon: PlanningTimeInterval
    ) throws -> [PlanningTimeInterval] {
        switch item.executionConstraint {
        case .unconstrained:
            return [horizon]
        case .mustFinishBy(let deadline):
            let end = min(deadline, horizon.end)
            guard horizon.start < end else { return [] }
            return [try PlanningTimeInterval(start: horizon.start, end: end)]
        case .mustFinishOnLocalDate(let deadline):
            let end = min(deadline.exclusiveEnd, horizon.end)
            guard horizon.start < end else { return [] }
            return [try PlanningTimeInterval(start: horizon.start, end: end)]
        case .validWindow(let interval):
            return try interval.clipped(to: horizon).map { [$0] } ?? []
        case .validWindows(let windows):
            return try windows.intervals.compactMap { try $0.clipped(to: horizon) }
        }
    }

    static func eligibleFreeIntervals(
        free: [PlanningTimeInterval],
        valid: [PlanningTimeInterval],
        horizon: PlanningTimeInterval,
        notBefore: Date?
    ) throws -> [PlanningTimeInterval] {
        let intersections = try PlanningIntervalNormalizer.intersections(
            free,
            valid,
            within: horizon
        )
        guard let notBefore else { return intersections }
        return try intersections.compactMap { interval in
            let start = max(interval.start, notBefore)
            guard start < interval.end else { return nil }
            return try PlanningTimeInterval(start: start, end: interval.end)
        }
    }

    static func subtract(
        _ occupied: [PlanningTimeInterval],
        from free: [PlanningTimeInterval],
        horizon: PlanningTimeInterval
    ) throws -> [PlanningTimeInterval] {
        try PlanningIntervalNormalizer.subtract(
            occupied: occupied,
            from: free,
            within: horizon
        )
    }

    static func overlaps(_ lhs: PlanningTimeInterval, _ rhs: PlanningTimeInterval) -> Bool {
        lhs.start < rhs.end && lhs.end > rhs.start
    }

    static func contains(
        _ container: PlanningTimeInterval,
        _ value: PlanningTimeInterval
    ) -> Bool {
        container.start <= value.start && container.end >= value.end
    }

    static func minutes(_ intervals: [PlanningTimeInterval]) throws -> Int {
        try intervals.reduce(0) { total, interval in
            let (next, overflow) = total.addingReportingOverflow(
                interval.durationMinutes
            )
            guard !overflow else { throw PlanningError.quantityOverflow }
            return next
        }
    }
}

/// Marune's one time unit (step 1 S12, 박건 2026-11-25: "모든 시간 단위의 최소를 15분으로 통일하는게 좋을
/// 것 같긴해"): every start placement proposes is on a quarter hour, :00, :15, :30, or :45. Lengths are
/// not rounded, so a block of a length stored off the unit ends off a quarter hour.
///
/// Quarter hours are counted from the reference date, 2001-01-01 00:00 UTC. Every time zone in use is
/// a whole number of quarter hours from UTC, so they are quarter hours on the local clock too.
enum PlacementGrid {
    static let unitMinutes = 15
    private static let unitSeconds = TimeInterval(unitMinutes * 60)

    /// The first quarter hour at or after `date`.
    static func roundedUp(_ date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate:
            (date.timeIntervalSinceReferenceDate / unitSeconds).rounded(.up) * unitSeconds)
    }

    /// The last quarter hour at or before `date`.
    static func roundedDown(_ date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate:
            (date.timeIntervalSinceReferenceDate / unitSeconds).rounded(.down) * unitSeconds)
    }

    /// The whole minutes of `window` from its first quarter hour: the most that a block starting on
    /// a quarter hour can take there.
    static func usableMinutes(of window: PlanningTimeInterval) -> Int {
        let start = roundedUp(window.start)
        guard start < window.end else { return 0 }
        return Int(floor(window.end.timeIntervalSince(start) / 60))
    }

    static func usableMinutes(_ windows: [PlanningTimeInterval]) throws -> Int {
        try windows.reduce(0) { total, window in
            let (next, overflow) = total.addingReportingOverflow(usableMinutes(of: window))
            guard !overflow else { throw PlanningError.quantityOverflow }
            return next
        }
    }

    /// `minutes` from the first quarter hour of `window`, or nil when it does not fit there.
    static func earliest(_ minutes: Int, in window: PlanningTimeInterval) throws -> PlanningTimeInterval? {
        let start = roundedUp(window.start)
        let end = start.addingTimeInterval(Double(minutes) * 60)
        guard minutes > 0, end <= window.end else { return nil }
        return try PlanningTimeInterval(start: start, end: end)
    }

    /// `minutes` from the last quarter hour from which they still end inside `window`, or nil when
    /// they do not fit there.
    static func latest(_ minutes: Int, in window: PlanningTimeInterval) throws -> PlanningTimeInterval? {
        let seconds = Double(minutes) * 60
        let start = roundedDown(window.end.addingTimeInterval(-seconds))
        guard minutes > 0, start >= window.start else { return nil }
        return try PlanningTimeInterval(start: start, end: start.addingTimeInterval(seconds))
    }
}

enum PlacementDirection: Int, Sendable {
    case earliest
    case latest
}

enum PlacementPackingGenerator {
    static let maximumPackingsPerDirection = 24

    /// Each window's earliest and latest place, both starting on a quarter hour (`PlacementGrid`).
    static func atomic(
        durationMinutes: Int,
        windows: [PlanningTimeInterval]
    ) throws -> [[PlanningTimeInterval]] {
        guard durationMinutes > 0 else { return [] }
        var values: [PlanningTimeInterval] = []
        for window in windows {
            guard let earliest = try PlacementGrid.earliest(durationMinutes, in: window),
                  let latest = try PlacementGrid.latest(durationMinutes, in: window) else { continue }
            values.append(earliest)
            values.append(latest)
        }
        return Array(Set(values)).sorted(by: intervalOrder).map { [$0] }
    }

    /// A task's places (step 1 S11): whole wherever a window holds it whole, as `atomic` gives
    /// them, and only where none does, in pieces (`TaskPieces`): the fewest pieces, filling the
    /// largest windows first; then filling the windows from the earliest; then from the latest.
    /// So a task is split only when it fits nowhere whole, and each state offers it at most three
    /// layouts of pieces. Each piece starts on a quarter hour (S12), so a window's size is what it
    /// holds from its first one.
    static func pieces(
        totalMinutes: Int,
        windows: [PlanningTimeInterval]
    ) throws -> [[PlanningTimeInterval]] {
        let whole = try atomic(durationMinutes: totalMinutes, windows: windows)
        guard whole.isEmpty, totalMinutes >= 2 * TaskPieces.minimumMinutes else { return whole }
        let byStart = windows.sorted(by: intervalOrder)
        let largestFirst = byStart.sorted { lhs, rhs in
            let left = PlacementGrid.usableMinutes(of: lhs)
            let right = PlacementGrid.usableMinutes(of: rhs)
            return left != right ? left > right : intervalOrder(lhs, rhs)
        }
        var result: [[PlanningTimeInterval]] = []
        for (order, atEnd) in [(largestFirst, false), (byStart, false), (byStart.reversed(), true)] {
            if let packing = try fill(totalMinutes, windows: order, atEnd: atEnd),
               !result.contains(packing) {
                result.append(packing)
            }
        }
        return result
    }

    /// Pieces taken from `windows` in their order: each as long as its window allows in whole
    /// quarter hours, leaving at least 30 minutes for the next, and the last one exactly what is
    /// left. Each starts on a quarter hour, at the window's first one or, `atEnd`, at the last one
    /// it still fits after. Nil when the windows cannot hold it all.
    private static func fill(
        _ totalMinutes: Int,
        windows: [PlanningTimeInterval],
        atEnd: Bool
    ) throws -> [PlanningTimeInterval]? {
        let unit = TaskPieces.unitMinutes
        let minimum = TaskPieces.minimumMinutes
        var remaining = totalMinutes
        var pieces: [PlanningTimeInterval] = []
        for window in windows where remaining > 0 {
            let usable = PlacementGrid.usableMinutes(of: window)
            var piece = remaining
            if remaining > usable {
                piece = usable / unit * unit
                if remaining - piece < minimum { piece = (remaining - minimum) / unit * unit }
                guard piece >= minimum else { continue }
            }
            guard let place = try atEnd
                ? PlacementGrid.latest(piece, in: window)
                : PlacementGrid.earliest(piece, in: window) else { continue }
            pieces.append(place)
            remaining -= piece
        }
        return remaining == 0 ? pieces.sorted(by: intervalOrder) : nil
    }

    static func divisible(
        totalMinutes: Int,
        minimumChunkMinutes: Int,
        windows: [PlanningTimeInterval]
    ) throws -> [[PlanningTimeInterval]] {
        guard totalMinutes > 0, minimumChunkMinutes > 0 else { return [] }
        var result: [[PlanningTimeInterval]] = []
        for direction in [PlacementDirection.earliest, .latest] {
            let ordered = direction == .earliest
                ? windows
                : Array(windows.reversed())
            var packings: [[PlanningTimeInterval]] = []
            try buildPackings(
                windows: Array(ordered),
                index: 0,
                remaining: totalMinutes,
                minimumChunk: minimumChunkMinutes,
                direction: direction,
                current: [],
                result: &packings
            )
            result.append(contentsOf: packings.prefix(maximumPackingsPerDirection))
        }
        let canonical = result.map { $0.sorted(by: intervalOrder) }
        return Array(Set(canonical)).sorted(by: intervalListOrder)
    }

    private static func buildPackings(
        windows: [PlanningTimeInterval],
        index: Int,
        remaining: Int,
        minimumChunk: Int,
        direction: PlacementDirection,
        current: [PlanningTimeInterval],
        result: inout [[PlanningTimeInterval]]
    ) throws {
        guard result.count < maximumPackingsPerDirection else { return }
        if remaining == 0 {
            result.append(current)
            return
        }
        guard index < windows.count else { return }

        // A chunk starts on a quarter hour (S12), so a window holds what it has from its first one.
        let futureCapacity = windows.dropFirst(index + 1).reduce(0) {
            $0 + PlacementGrid.usableMinutes(of: $1)
        }
        let window = windows[index]
        let usable = PlacementGrid.usableMinutes(of: window)
        let available = min(usable, remaining)
        var sizes = Set<Int>()
        if available >= minimumChunk {
            sizes.insert(available)
            sizes.insert(minimumChunk)
            if remaining <= usable { sizes.insert(remaining) }
            let neededHere = remaining - futureCapacity
            if neededHere >= minimumChunk, neededHere <= available {
                sizes.insert(neededHere)
            }
            let leaveOneMinimum = remaining - minimumChunk
            if leaveOneMinimum >= minimumChunk, leaveOneMinimum <= available {
                sizes.insert(leaveOneMinimum)
            }
        }

        for size in sizes.sorted(by: >) {
            guard let interval = try direction == .earliest
                ? PlacementGrid.earliest(size, in: window)
                : PlacementGrid.latest(size, in: window) else { continue }
            try buildPackings(
                windows: windows,
                index: index + 1,
                remaining: remaining - size,
                minimumChunk: minimumChunk,
                direction: direction,
                current: current + [interval],
                result: &result
            )
        }
        try buildPackings(
            windows: windows,
            index: index + 1,
            remaining: remaining,
            minimumChunk: minimumChunk,
            direction: direction,
            current: current,
            result: &result
        )
    }

    private static func intervalOrder(
        _ lhs: PlanningTimeInterval,
        _ rhs: PlanningTimeInterval
    ) -> Bool {
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        return lhs.end < rhs.end
    }

    private static func intervalListOrder(
        _ lhs: [PlanningTimeInterval],
        _ rhs: [PlanningTimeInterval]
    ) -> Bool {
        for (left, right) in zip(lhs, rhs) where left != right {
            return intervalOrder(left, right)
        }
        return lhs.count < rhs.count
    }
}
