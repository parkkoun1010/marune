import Foundation

struct DirectScheduleCandidate: Equatable, Sendable {
    let interval: PlanningTimeInterval
}

enum DirectScheduleConflict: Equatable, Sendable {
    case exactReality
    case flexibleProtectedTime
}

/// What the blocks already at a block's new time do to the change. 보호 일정 asks or refuses under
/// either rule.
enum ScheduleBlockOverlapRule: Equatable, Sendable {
    /// A fixed block refuses the time, and a plan asks first: a time set in a block's detail.
    case ask
    /// Neither refuses nor asks: a block moved on the calendar (박건, 2026-12-03).
    case allow
}

struct DirectScheduleConflictReview: Equatable, Sendable {
    let candidateInterval: PlanningTimeInterval
    let conflictingPlannedBlockIDs: [UUID]
    /// Fixed life-frame occurrences, travel included, that the schedule would
    /// stand over once confirmed. The frames themselves never change.
    let overlappedLifeFrames: [RecurringPatternConstraint]
    let basedOnRevision: PlanningRevision
    let revisionScope: PlanningRevisionScope

    init(
        candidateInterval: PlanningTimeInterval,
        conflictingPlannedBlockIDs: [UUID],
        overlappedLifeFrames: [RecurringPatternConstraint] = [],
        basedOnRevision: PlanningRevision,
        revisionScope: PlanningRevisionScope
    ) {
        self.candidateInterval = candidateInterval
        self.conflictingPlannedBlockIDs = Array(Set(conflictingPlannedBlockIDs)).sorted {
            $0.uuidString < $1.uuidString
        }
        self.overlappedLifeFrames = Array(Set(overlappedLifeFrames)).sorted { lhs, rhs in
            if lhs.interval.start != rhs.interval.start {
                return lhs.interval.start < rhs.interval.start
            }
            if lhs.patternID != rhs.patternID {
                return lhs.patternID.uuidString < rhs.patternID.uuidString
            }
            return lhs.constraintKind.rawValue < rhs.constraintKind.rawValue
        }
        self.basedOnRevision = basedOnRevision
        self.revisionScope = revisionScope
    }

    /// Only plans can be adjusted afterwards; a life frame needs no follow-up.
    var needsPlanAdjustment: Bool { !conflictingPlannedBlockIDs.isEmpty }

    func hasSameTargets(as other: DirectScheduleConflictReview) -> Bool {
        conflictingPlannedBlockIDs == other.conflictingPlannedBlockIDs
            && overlappedLifeFrames == other.overlappedLifeFrames
    }
}

enum DirectScheduleConflictPreflight: Equatable, Sendable {
    case clear
    case review(DirectScheduleConflictReview)
    case blocked(DirectScheduleConflict)
}

/// The planning read window loaded before a Direct Add conflict preflight.
/// A planning snapshot must contain `now` and the preflight must contain the
/// whole schedule, so the window spans both the schedule day and today.
enum DirectAddConflictHorizon {
    static func interval(
        for schedule: DirectScheduleWriteValues,
        now: Date,
        calendar: Calendar
    ) -> DateInterval {
        let scheduleDay = calendar.startOfDay(for: schedule.plannedStart)
        let today = calendar.startOfDay(for: now)
        let scheduleEnd = calendar.date(byAdding: .day, value: 2, to: scheduleDay)
            ?? schedule.plannedEnd.addingTimeInterval(86_400)
        let todayEnd = calendar.date(byAdding: .day, value: 1, to: today)
            ?? now.addingTimeInterval(86_400)
        return DateInterval(start: min(scheduleDay, today), end: max(scheduleEnd, todayEnd))
    }
}

enum DirectScheduleConflictValidator {
    static func preflight(
        candidate: DirectScheduleCandidate,
        snapshot: PlanningSnapshot,
        revisionScope: PlanningRevisionScope,
        basedOnRevision: PlanningRevision,
        overlapRule: ScheduleBlockOverlapRule = .ask,
        calendar: Calendar = .current
    ) throws -> DirectScheduleConflictPreflight {
        guard snapshot.capturedAt == revisionScope.referenceNow,
              snapshot.horizon == revisionScope.horizon,
              snapshot.horizon.start <= candidate.interval.start,
              candidate.interval.end <= snapshot.horizon.end else {
            throw PlanningError.invalidSnapshotHorizon
        }

        let resources = try ResourceModelBuilder(calendar: calendar).build(from: snapshot)
        let overlaps = overlapRule == .allow ? [] : resources.existingBlocks.filter {
            $0.occupiesCapacity
                && PlacementIntervalGeometry.overlaps($0.interval, candidate.interval)
        }
        if overlaps.contains(where: { resource in
            guard case .systemMovable = resource.policy else { return true }
            return false
        }) {
            return .blocked(.exactReality)
        }

        let projectedPatterns = try RecurringTimePatternProjector().project(
            snapshot.recurringTimePatterns,
            within: try PlanningTimeInterval(
                start: snapshot.horizon.start,
                end: snapshot.horizon.end
            ),
            calendar: calendar
        )
        // A real event may stand over a fixed life frame once the user confirms it
        // (2026-11-08). The frame stays as it is; planning keeps both unavailable.
        let lifeFrames = projectedPatterns.filter {
            $0.constraintKind != .flexibleProtected
                && PlacementIntervalGeometry.overlaps($0.interval, candidate.interval)
        }

        if consumesFlexibleProtectedCapacity(
            candidate: candidate,
            resources: resources
        ) {
            return .blocked(.flexibleProtectedTime)
        }

        let adjustableIDs = overlaps.compactMap { resource -> UUID? in
            guard case .systemMovable = resource.policy else { return nil }
            return resource.blockID
        }
        guard !adjustableIDs.isEmpty || !lifeFrames.isEmpty else { return .clear }
        return .review(DirectScheduleConflictReview(
            candidateInterval: candidate.interval,
            conflictingPlannedBlockIDs: adjustableIDs,
            overlappedLifeFrames: lifeFrames,
            basedOnRevision: basedOnRevision,
            revisionScope: revisionScope
        ))
    }

    static func evaluate(
        candidate: DirectScheduleCandidate,
        snapshot: PlanningSnapshot,
        calendar: Calendar = .current
    ) throws -> DirectScheduleConflict? {
        let resources = try ResourceModelBuilder(calendar: calendar).build(from: snapshot)

        if resources.windows.contains(where: { window in
            window.kind != .allocatable
                && PlacementIntervalGeometry.overlaps(window.interval, candidate.interval)
        }) {
            return .exactReality
        }

        if consumesFlexibleProtectedCapacity(candidate: candidate, resources: resources) {
            return .flexibleProtectedTime
        }

        return nil
    }

    /// Whether the candidate leaves a 유동 window it overlaps without one free stretch of the
    /// window's required length. This is the planner's measure (`FlexibleProtectedCapacityEvaluator`,
    /// 2026-11-19): enough minutes in total do not count when the candidate splits them. Fixed
    /// reality counts as taken, as before; planned blocks do not.
    private static func consumesFlexibleProtectedCapacity(
        candidate: DirectScheduleCandidate,
        resources: ResourceModel
    ) -> Bool {
        let blockingIntervals = resources.windows.compactMap { window in
            window.kind == .allocatable ? nil : window.interval
        }
        let overlapped = resources.flexibleProtectedCapacities.filter {
            PlacementIntervalGeometry.overlaps($0.window, candidate.interval)
        }
        return !FlexibleProtectedCapacityEvaluator.violations(
            constraints: overlapped,
            occupiedIntervals: blockingIntervals + [candidate.interval]
        ).isEmpty
    }
}
