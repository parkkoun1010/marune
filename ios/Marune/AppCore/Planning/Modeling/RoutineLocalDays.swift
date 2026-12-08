import Foundation

/// The local-date facts behind "at most one occurrence of a Routine per local
/// date" (Decisions 260, 312). Without `days` the dates are unknown and the
/// rule is not applied.
struct RoutineLocalDays: Equatable, Hashable, Sendable {
    /// The horizon cut at local midnights.
    let days: [PlanningTimeInterval]
    /// The days a Routine already holds. A cancelled, superseded, or passed
    /// uncompleted occurrence holds nothing.
    let reservedByRoutine: [UUID: [PlanningTimeInterval]]
    /// Each Routine's place in the user's list, which settles a tie between
    /// occurrences that cannot all fit.
    let listOrder: [UUID: Int]

    static let none = RoutineLocalDays(days: [], reservedByRoutine: [:], listOrder: [:])

    private init(
        days: [PlanningTimeInterval],
        reservedByRoutine: [UUID: [PlanningTimeInterval]],
        listOrder: [UUID: Int]
    ) {
        self.days = days
        self.reservedByRoutine = reservedByRoutine
        self.listOrder = listOrder
    }

    init(
        snapshot: PlanningSnapshot,
        horizon: PlanningTimeInterval,
        calendar: Calendar
    ) throws {
        var days: [PlanningTimeInterval] = []
        var start = horizon.start
        while start < horizon.end {
            guard let next = calendar.date(
                byAdding: .day,
                value: 1,
                to: calendar.startOfDay(for: start)
            ), next > start else {
                throw PlanningError.invalidSnapshotHorizon
            }
            let end = min(next, horizon.end)
            days.append(try PlanningTimeInterval(start: start, end: end))
            start = end
        }
        self.days = days

        var reserved: [UUID: Set<PlanningTimeInterval>] = [:]
        func reserve(_ routineID: UUID, on date: Date) {
            guard let day = days.first(where: { $0.start <= date && date < $0.end }) else {
                return
            }
            reserved[routineID, default: []].insert(day)
        }
        for block in snapshot.scheduledBlocks
        where block.kind == .routineOccurrence
            && block.planState == .planned
            && block.plannedEnd > snapshot.capturedAt {
            if let routineID = block.routineID {
                reserve(routineID, on: block.plannedStart)
            }
        }
        for execution in snapshot.executions {
            guard let routineID = execution.routineID else { continue }
            let isActive = execution.state == .inProgress || execution.hasActiveSession
            guard isActive || (execution.isFinalized && execution.state == .completed) else {
                continue
            }
            if let plannedStart = execution.plannedStart {
                reserve(routineID, on: plannedStart)
            }
            if isActive {
                reserve(routineID, on: snapshot.capturedAt)
            }
        }
        reservedByRoutine = reserved.mapValues {
            $0.sorted { $0.start < $1.start }
        }
        listOrder = Dictionary(uniqueKeysWithValues: snapshot.routines.enumerated().map {
            ($0.element.id, $0.offset)
        })
    }

    func day(containing date: Date) -> PlanningTimeInterval? {
        days.first { $0.start <= date && date < $0.end }
    }
}

/// Omits the occurrences a Routine has no day left for. Decision 292 lets an
/// occurrence stay unplaced, while one short day would otherwise fail placement
/// for the whole plan. The allocator reports the omitted amount as a deficit.
///
/// A day is usable only if the occurrence fits there at its one length (2026-11-22), starting on a
/// quarter hour (step 1 S12).
struct RoutineOccurrenceDayFit: Sendable {
    func fit(
        workGraph: WorkGraph,
        demandEstimates: [DemandEstimate],
        resources: ResourceModel,
        now: Date
    ) throws -> (workGraph: WorkGraph, demandEstimates: [DemandEstimate]) {
        let localDays = resources.routineLocalDays
        guard !localDays.days.isEmpty else { return (workGraph, demandEstimates) }

        let free = resources.windows.filter { $0.kind == .allocatable }.map(\.interval)
        let minutesByItem = Dictionary(uniqueKeysWithValues: demandEstimates.map {
            ($0.workItemID, $0.planningDuration.minutes)
        })
        var occurrencesByRoutine: [UUID: [(ordinal: Int, item: PlanningWorkItem)]] = [:]
        for item in workGraph.items {
            guard case .routineOccurrence(let routineID, _, let ordinal) = item.source else {
                continue
            }
            occurrencesByRoutine[routineID, default: []].append((ordinal, item))
        }

        var omitted = Set<WorkItemID>()
        for (routineID, occurrences) in occurrencesByRoutine {
            guard let first = occurrences.first,
                  let minutes = minutesByItem[first.item.id] else { continue }
            let reserved = Set(localDays.reservedByRoutine[routineID] ?? [])
            let valid = try PlacementIntervalGeometry.validIntervals(
                for: first.item,
                horizon: resources.horizon
            )
            let usableDays = try localDays.days.filter { day in
                guard !reserved.contains(day) else { return false }
                return try PlacementIntervalGeometry.eligibleFreeIntervals(
                    free: free,
                    valid: PlanningIntervalNormalizer.intersections(
                        valid,
                        [day],
                        within: resources.horizon
                    ),
                    horizon: resources.horizon,
                    notBefore: now
                ).contains { PlacementGrid.usableMinutes(of: $0) >= minutes }
            }.count
            let surplus = occurrences.sorted { $0.ordinal < $1.ordinal }.dropFirst(usableDays)
            omitted.formUnion(surplus.map(\.item.id))
        }
        guard !omitted.isEmpty else { return (workGraph, demandEstimates) }
        return (
            try WorkGraph(items: workGraph.items.filter { !omitted.contains($0.id) }),
            demandEstimates.filter { !omitted.contains($0.workItemID) }
        )
    }
}
