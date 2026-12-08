import Foundation

/// Derives the horizon-bounded complement of canonical blocking Reality only
/// when an explicit user planning request grants that authority.
struct CandidateTimeCapacityDeriver: Sendable {
    func derive(
        from model: ResourceModel,
        authority: PlanningCapacityAuthority
    ) throws -> ResourceModel {
        guard authority == .userRequestedCandidateTime else { return model }

        let explicit = try ResourceWindowNormalizer.normalize(
            model.windows.map {
                ResourceWindowFact(interval: $0.interval, kind: $0.kind)
            },
            within: model.horizon
        )
        let boundaries = Array(Set(
            [model.horizon.start, model.horizon.end]
                + explicit.flatMap { [$0.interval.start, $0.interval.end] }
        )).sorted()

        var windows: [ResourceWindow] = []
        for index in 0 ..< boundaries.count - 1 {
            let start = boundaries[index]
            let end = boundaries[index + 1]
            guard start < end else { continue }
            let explicitWindow = explicit.first {
                $0.interval.start < end && $0.interval.end > start
            }
            let kind = explicitWindow?.kind ?? .allocatable
            let source = explicitWindow?.source ?? .derivedCandidateTime
            let interval = try PlanningTimeInterval(start: start, end: end)

            if let last = windows.last,
               last.kind == kind,
               last.source == source,
               last.interval.end == interval.start {
                windows[windows.count - 1] = ResourceWindow(
                    interval: try PlanningTimeInterval(
                        start: last.interval.start,
                        end: interval.end
                    ),
                    kind: kind,
                    source: source
                )
            } else {
                windows.append(ResourceWindow(
                    interval: interval,
                    kind: kind,
                    source: source
                ))
            }
        }

        return ResourceModel(
            horizon: model.horizon,
            windows: windows,
            existingBlocks: model.existingBlocks,
            flexibleProtectedCapacities: model.flexibleProtectedCapacities,
            routineLocalDays: model.routineLocalDays,
            blockingRecurringConstraints: model.blockingRecurringConstraints
        )
    }
}
