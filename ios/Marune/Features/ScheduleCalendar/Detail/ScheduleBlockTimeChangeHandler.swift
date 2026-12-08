import Foundation

struct ScheduleBlockTimeChangeRequest: Equatable, Sendable {
    let blockID: UUID
    let expectedUpdatedAt: Date
    let schedule: DirectScheduleWriteValues
    var overlapRule: ScheduleBlockOverlapRule = .ask
}

/// What puts a block just moved on the calendar back (2026-12-03): the block the move left, and the
/// time and the pin of the one it took the place of.
struct ScheduleBlockTimeChangeUndo: Equatable, Sendable {
    let blockID: UUID
    let expectedUpdatedAt: Date
    let original: DateInterval
    let wasPinned: Bool
}

/// The overlap a time change would make, named for the confirmation step.
struct ScheduleBlockTimeChangeReview: Equatable, Sendable {
    let review: DirectScheduleConflictReview
    let conflictingPlanTitles: [String]
    let lifeFrameTitles: [String]
}

enum ScheduleBlockTimeChangeOutcome: Equatable, Sendable {
    /// The block as the change left it.
    case saved(ScheduleBlockSnapshot)
    case review(ScheduleBlockTimeChangeReview)
}

/// What the time editor of a block's detail holds (2026-11-11): the day, and the start and the end as
/// minutes of the day, which its wheels pick in quarter hours (step 1 S12). A stored time off the
/// quarter hours, such as 13:08, opens as it is and is saved as it is unless its wheel is moved.
struct ScheduleBlockTimeDraft: Equatable {
    var day: Date
    var startMinute: Int
    var endMinute: Int

    init(_ block: ScheduleBlockSnapshot, calendar: Calendar) {
        day = block.plannedStart
        startMinute = Self.minuteOfDay(block.plannedStart, calendar: calendar)
        endMinute = Self.minuteOfDay(block.plannedEnd, calendar: calendar)
    }

    /// Moves the start, and the end by as much, so the length stays (박건, 2026-12-03).
    mutating func moveStart(to minute: Int) {
        endMinute = (endMinute + minute - startMinute + 24 * 60) % (24 * 60)
        startMinute = minute
    }

    /// The new time: from the start on `day` to the end picked, on the next day when it is not after
    /// the start. Every block the editor changes takes both since step 2 S3.
    func schedule(
        _ mode: ScheduleBlockTimeChangeMode,
        of block: ScheduleBlockSnapshot,
        calendar: Calendar
    ) throws -> DirectScheduleWriteValues {
        let start = try Self.date(on: day, minute: startMinute, calendar: calendar)
        let sameDayEnd = try Self.date(on: day, minute: endMinute, calendar: calendar)
        let end = sameDayEnd > start ? sameDayEnd : try Self.nextDay(sameDayEnd, calendar: calendar)
        return DirectScheduleWriteValues(
            plannedStart: start,
            plannedEnd: end,
            timeZoneIdentifier: calendar.timeZone.identifier
        )
    }

    private static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    private static func date(on day: Date, minute: Int, calendar: Calendar) throws -> Date {
        let dayParts = calendar.dateComponents([.year, .month, .day], from: day)
        var parts = DateComponents()
        parts.year = dayParts.year
        parts.month = dayParts.month
        parts.day = dayParts.day
        parts.hour = minute / 60
        parts.minute = minute % 60
        guard let date = calendar.date(from: parts) else {
            throw ScheduleServiceError.invalidPlannedRange
        }
        return date
    }

    private static func nextDay(_ date: Date, calendar: Calendar) throws -> Date {
        guard let next = calendar.date(byAdding: .day, value: 1, to: date) else {
            throw ScheduleServiceError.invalidPlannedRange
        }
        return next
    }
}

struct ScheduleBlockTimeChangeHandler: Sendable {
    let submit: @Sendable (ScheduleBlockTimeChangeRequest) async throws
        -> ScheduleBlockTimeChangeOutcome
    private let confirmReviewed: @Sendable (
        ScheduleBlockTimeChangeRequest, ScheduleBlockTimeChangeReview
    ) async throws -> ScheduleBlockSnapshot
    /// Puts a block just moved on the calendar back, and hands back the block that stands there.
    let undo: @Sendable (ScheduleBlockTimeChangeUndo) async throws -> ScheduleBlockSnapshot

    init(
        submit: @escaping @Sendable (ScheduleBlockTimeChangeRequest) async throws
            -> ScheduleBlockTimeChangeOutcome,
        confirm: @escaping @Sendable (ScheduleBlockTimeChangeRequest, ScheduleBlockTimeChangeReview)
            async throws -> ScheduleBlockSnapshot,
        undo: @escaping @Sendable (ScheduleBlockTimeChangeUndo) async throws -> ScheduleBlockSnapshot
            = { _ in throw ScheduleBlockTimeChangeError.notChangeable }
    ) {
        self.submit = submit
        confirmReviewed = confirm
        self.undo = undo
    }

    /// Saves the change a review asked about, and hands back the block as it left it. Only a caller
    /// that offers an undo needs that block.
    @discardableResult
    func confirm(
        _ request: ScheduleBlockTimeChangeRequest,
        _ review: ScheduleBlockTimeChangeReview
    ) async throws -> ScheduleBlockSnapshot {
        try await confirmReviewed(request, review)
    }

    /// Loads the same planning context as Direct Add, so enabled Apple Calendar
    /// events stop a time change exactly as they stop a new schedule.
    init(
        scheduleStore: ScheduleStoreActor,
        planningDataSource: PlanningCommandDataSource,
        calendar: Calendar,
        now: @escaping @Sendable () -> Date
    ) {
        submit = { request in
            let referenceNow = now()
            let loaded = try await planningDataSource.load(PlanningRequest(
                now: referenceNow,
                horizon: DirectAddConflictHorizon.interval(
                    for: request.schedule,
                    now: referenceNow,
                    calendar: calendar
                )
            ))
            let result = try await scheduleStore.submitBlockTimeChange(
                id: request.blockID,
                expectedUpdatedAt: request.expectedUpdatedAt,
                schedule: request.schedule,
                overlapRule: request.overlapRule,
                conflictContext: Self.authority(loaded),
                calendar: calendar,
                at: referenceNow
            )
            switch result {
            case .saved(let block):
                return .saved(block)
            case .review(let review):
                return .review(Self.named(review, loaded: loaded))
            }
        }
        confirmReviewed = { request, shown in
            let loaded = try await planningDataSource.reload(shown.review.revisionScope)
            return try await scheduleStore.confirmBlockTimeChange(
                id: request.blockID,
                expectedUpdatedAt: request.expectedUpdatedAt,
                schedule: request.schedule,
                overlapRule: request.overlapRule,
                review: shown.review,
                conflictContext: Self.authority(loaded),
                calendar: calendar,
                at: now()
            )
        }
        undo = { request in
            try await scheduleStore.undoBlockTimeChange(
                id: request.blockID,
                expectedUpdatedAt: request.expectedUpdatedAt,
                original: request.original,
                wasPinned: request.wasPinned,
                at: now()
            )
        }
    }

    private static func authority(
        _ loaded: PlanningCommandLoadedContext
    ) -> DirectScheduleConflictContext {
        DirectScheduleConflictContext(
            snapshot: loaded.build.snapshot,
            revisionScope: loaded.build.scope,
            persistenceRevision: loaded.build.persistenceRevision
        )
    }

    private static func named(
        _ review: DirectScheduleConflictReview,
        loaded: PlanningCommandLoadedContext
    ) -> ScheduleBlockTimeChangeReview {
        let titles = Dictionary(
            loaded.reality.scheduledBlocks.map { ($0.id, $0.displayTitle) },
            uniquingKeysWith: { first, _ in first }
        )
        let labels = Dictionary(
            loaded.build.snapshot.recurringTimePatterns.map { ($0.id, $0.label) },
            uniquingKeysWith: { first, _ in first }
        )
        return ScheduleBlockTimeChangeReview(
            review: review,
            conflictingPlanTitles: review.conflictingPlannedBlockIDs.map {
                titles[$0] ?? "조정 가능한 계획"
            },
            lifeFrameTitles: review.overlappedLifeFrames.map {
                DirectScheduleConflictText.lifeFrameTitle($0, labels: labels)
            }
        )
    }
}
