import Foundation

struct Phase7FReviewService: Sendable {
    fileprivate let reader: any Phase7FReviewRealityReading
    fileprivate let calendar: Calendar

    init(reader: any Phase7FReviewRealityReading, calendar: Calendar) {
        self.reader = reader
        self.calendar = calendar
    }

    func makeReview(
        selection: ReviewPeriodSelection = .lastCompletedWeek,
        asOf: Date,
        entityLimit: Int = PlanningSnapshotReadRequest.defaultEntityLimit
    ) async throws -> ReviewSnapshot {
        let period = try ReviewPeriodResolver(calendar: calendar).resolve(selection, asOf: asOf)
        let dayStart = calendar.startOfDay(for: asOf)
        guard let horizonEnd = calendar.date(byAdding: .day, value: 7, to: dayStart),
              dayStart <= asOf, asOf < horizonEnd else {
            throw PlanningError.invalidSnapshotHorizon
        }
        let planningScope = try PlanningSnapshotService(
            sourceReader: PlanningSourceUnavailable(),
            calendar: calendar
        ).makeRevisionScope(
            now: asOf,
            horizon: DateInterval(start: dayStart, end: horizonEnd),
            entityLimit: entityLimit
        )
        let reality = try await reader.readPhase7FReviewReality(
            request: Phase7FReviewReadRequest(
                period: period,
                periodSelection: selection,
                asOf: asOf,
                planningRevisionScope: planningScope,
                entityLimit: entityLimit
            )
        )
        return try ReviewSnapshotBuilder().build(
            reality: reality,
            selection: selection,
            period: period,
            asOf: asOf
        )
    }
}

extension Phase7FReviewService {
    /// For each unit, the periods before the current one that have area time, nearest first: 1
    /// is the last completed period. One read of the history serves every unit.
    func periodsWithAreaTime(
        asOf: Date,
        entityLimit: Int = PlanningSnapshotReadRequest.defaultEntityLimit
    ) async throws -> [ReviewPeriodUnit: [Int]] {
        let cutoff = ReviewPeriodResolver(calendar: calendar).historyCutoff(asOf: asOf)
        let history = try await reader.readPhase7FAreaTimeHistory(
            before: cutoff,
            entityLimit: entityLimit
        )
        return AreaTimePeriodFinder(calendar: calendar).periodsBack(in: history, asOf: asOf)
    }
}

private struct PlanningSourceUnavailable: PlanningSnapshotSourceReading, Sendable {
    func readPlanningSnapshotSource(
        request _: PlanningSnapshotReadRequest
    ) async throws -> PlanningSnapshotSource {
        throw PlanningError.internalInvariantViolation("phase7fScopeOnlyReader")
    }
}

protocol DurationCalibrationWriting: Sendable {
    func applyPhase7FDurationCalibration(
        suggestion: DurationCalibrationSuggestion,
        approval: DurationCalibrationApproval
    ) async throws -> DurationCalibrationApplyResult
}

struct DurationCalibrationApplyService: DurationCalibrationApplying, Sendable {
    private let writer: any DurationCalibrationWriting

    init(writer: any DurationCalibrationWriting) {
        self.writer = writer
    }

    init(store: ScheduleStoreActor) {
        writer = store
    }

    func apply(
        suggestion: DurationCalibrationSuggestion,
        approval: DurationCalibrationApproval
    ) async throws -> DurationCalibrationApplyResult {
        guard approval.suggestionID == suggestion.id,
              approval.source == suggestion.source,
              approval.currentDuration == suggestion.currentDuration,
              approval.suggestedDuration == suggestion.suggestedDuration,
              approval.reviewRevision == suggestion.reviewRevision,
              approval.basedOnPlanningRevision == suggestion.basedOnPlanningRevision,
              approval.evidenceFingerprint == suggestion.evidenceFingerprint,
              approval.sourceValueFingerprint == suggestion.sourceValueFingerprint,
              suggestion.currentDuration.minutes > 0,
              suggestion.suggestedDuration.minutes > 0 else {
            throw DurationCalibrationApplyError.approvalMismatch
        }
        return try await writer.applyPhase7FDurationCalibration(
            suggestion: suggestion,
            approval: approval
        )
    }
}
