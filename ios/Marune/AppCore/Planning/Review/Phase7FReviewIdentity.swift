import CryptoKit
import Foundation

/// Turns a selection into the days it counts. Weeks are Monday weeks. A month, a quarter, a half,
/// and a year are calendar periods, built from month numbers of the injected calendar and put at
/// that calendar's own midnight, so its time zone decides where they start and a daylight saving
/// change cannot move them. The calendar is assumed to have twelve months of the Gregorian kind.
struct ReviewPeriodResolver: Sendable {
    let calendar: Calendar

    func resolve(
        _ selection: ReviewPeriodSelection,
        asOf: Date
    ) throws -> DateInterval {
        let unit = selection.unit
        let current = interval(of: unit, containing: asOf)
        if selection.isCurrentPeriod {
            guard current.start < asOf else {
                throw PlanningError.invalidSnapshotHorizon
            }
            return DateInterval(start: current.start, end: asOf)
        }
        guard (1...unit.farthest).contains(selection.periodsBack) else {
            throw PlanningError.invalidSnapshotHorizon
        }
        if let span = unit.months {
            let first = monthNumber(asOf) / span * span - span * selection.periodsBack
            return DateInterval(
                start: startOfMonth(first, fallback: current.start),
                end: startOfMonth(first + span, fallback: current.start)
            )
        }
        // A completed week is a whole Monday week. It is counted back in days from the Monday of
        // the current week, so a month, a year, or a daylight saving change cannot move it.
        guard let start = calendar.date(
                  byAdding: .day, value: -7 * selection.weeksBack, to: current.start
              ),
              let end = calendar.date(
                  byAdding: .day, value: -7 * (selection.weeksBack - 1), to: current.start
              ) else {
            throw PlanningError.invalidSnapshotHorizon
        }
        return DateInterval(start: start, end: end)
    }

    /// The whole period of `unit` that holds `date`.
    func interval(of unit: ReviewPeriodUnit, containing date: Date) -> DateInterval {
        guard let span = unit.months else {
            return MaruneWeekSemantics.interval(containing: date, calendar: calendar)
        }
        let first = monthNumber(date) / span * span
        let fallback = calendar.startOfDay(for: date)
        return DateInterval(
            start: startOfMonth(first, fallback: fallback),
            end: startOfMonth(first + span, fallback: fallback)
        )
    }

    /// The period of `unit` that holds `instant`, as a selection counted back from the period of
    /// `unit` that holds `asOf`. An instant after that period gives the current period.
    func selection(
        of unit: ReviewPeriodUnit,
        containing instant: Date,
        asOf: Date
    ) -> ReviewPeriodSelection {
        let current = interval(of: unit, containing: asOf).start
        let target = interval(of: unit, containing: instant).start
        let back: Int
        if let span = unit.months {
            back = monthNumber(current) / span - monthNumber(target) / span
        } else {
            back = (calendar.dateComponents([.day], from: target, to: current).day ?? 0) / 7
        }
        return ReviewPeriodSelection(unit: unit, periodsBack: max(0, back))
    }

    /// The latest start among the periods that hold `asOf`, one for each unit. No block that
    /// starts at or after it can belong to an earlier period of any unit, and every block that
    /// starts before it might.
    func historyCutoff(asOf: Date) -> Date {
        ReviewPeriodUnit.allCases.map { interval(of: $0, containing: asOf).start }.max() ?? asOf
    }

    /// The month of `date` as one number: its year times twelve plus its month, counted from zero.
    func monthNumber(_ date: Date) -> Int {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return (parts.year ?? 0) * 12 + (parts.month ?? 1) - 1
    }

    /// Midnight of the first day of the month with this number, or `fallback` for a number the
    /// calendar cannot date.
    private func startOfMonth(_ number: Int, fallback: Date) -> Date {
        let parts = DateComponents(year: number / 12, month: number % 12 + 1, day: 1)
        return calendar.date(from: parts).map { calendar.startOfDay(for: $0) } ?? fallback
    }
}

enum Phase7FReviewIdentity {
    static let reviewVersion = "phase7f-review-v1"
    static let calibrationVersion = "phase7f-duration-calibration-v1"

    static func reviewRevision(
        period: DateInterval,
        selection: ReviewPeriodSelection,
        asOf: Date,
        planningRevision: PlanningRevision,
        summaries: [CommitmentReviewSummary],
        facts: [PlanExecutionReviewFact],
        unlinked: [UnlinkedExecutionReviewFact],
        calibrations: [DurationCalibrationFact]
    ) -> ReviewRevision {
        var values = [
            reviewVersion,
            selection.identity,
            date(period.start),
            date(period.end),
            date(asOf),
            planningRevision.rawValue,
        ]
        values += summaries.flatMap(summaryComponents)
        values += facts.flatMap(factComponents)
        values += unlinked.map {
            [
                "unlinked", $0.recordID.uuidString.lowercased(), $0.state.rawValue,
                $0.projectStepID?.uuidString.lowercased() ?? "nil",
                $0.routineID?.uuidString.lowercased() ?? "nil",
            ].joined(separator: "|")
        }
        values += calibrations.flatMap(calibrationComponents)
        return ReviewRevision(rawValue: digest(values))
    }

    static func evidenceFingerprint(
        source: DurationCalibrationSource,
        samples: [DurationCalibrationSample]
    ) -> CalibrationEvidenceFingerprint {
        let values = [calibrationVersion, source.canonicalOrderKey] + samples.sorted {
            $0.evidenceID.uuidString < $1.evidenceID.uuidString
        }.map {
            "\($0.evidenceID.uuidString.lowercased())|\($0.duration.minutes)"
        }
        return CalibrationEvidenceFingerprint(rawValue: digest(values))
    }

    static func sourceValueFingerprint(
        metadata: ReviewSourceMetadata
    ) -> CalibrationSourceValueFingerprint {
        CalibrationSourceValueFingerprint(rawValue: digest([
            calibrationVersion,
            metadata.source.canonicalOrderKey,
            String(metadata.currentDuration?.minutes ?? -1),
            metadata.lifecycle.rawValue,
            date(metadata.createdAt),
            date(metadata.updatedAt),
        ]))
    }

    static func suggestionID(
        source: DurationCalibrationSource,
        current: PlanningDuration,
        suggested: PlanningDuration,
        reviewRevision: ReviewRevision,
        planningRevision: PlanningRevision,
        evidence: CalibrationEvidenceFingerprint,
        sourceValue: CalibrationSourceValueFingerprint
    ) -> DurationCalibrationSuggestionID {
        DurationCalibrationSuggestionID(rawValue: digest([
            calibrationVersion,
            source.canonicalOrderKey,
            String(current.minutes),
            String(suggested.minutes),
            reviewRevision.rawValue,
            planningRevision.rawValue,
            evidence.rawValue,
            sourceValue.rawValue,
        ]))
    }

    private static func summaryComponents(
        _ value: CommitmentReviewSummary
    ) -> [String] {
        [
            "summary",
            value.source.canonicalOrderKey,
            target(value.targetEvidence),
            coverage(value.coverage),
            value.completeness.rawValue,
            amount(value.targetDelta?.minimumDeficit),
            amount(value.targetDelta?.desiredDeficit),
        ]
    }

    private static func factComponents(_ value: PlanExecutionReviewFact) -> [String] {
        [
            "fact", value.scheduledBlockID.uuidString.lowercased(),
            value.source.canonicalOrderKey,
            date(value.plannedInterval.start), date(value.plannedInterval.end),
            String(value.plannedDuration.minutes),
            value.observedStart.map(date) ?? "nil",
            value.observedEnd.map(date) ?? "nil",
            String(value.observedDuration?.minutes ?? -1),
            String(value.startDeviation?.minutes ?? Int.min),
            String(value.endDeviation?.minutes ?? Int.min),
            value.outcome.rawValue,
        ]
    }

    private static func calibrationComponents(_ value: DurationCalibrationFact) -> [String] {
        [
            "calibration", value.source.canonicalOrderKey,
            String(value.currentDuration.minutes),
            String(value.observedMedian?.minutes ?? -1), value.confidence.rawValue,
        ] + value.samples.map {
            "\($0.evidenceID.uuidString.lowercased())|\($0.duration.minutes)"
        }
    }

    private static func target(_ value: ReviewTargetEvidence) -> String {
        switch value {
        case .unavailable(let reason): return "unavailable|\(reason.rawValue)"
        case .exact(let target, let provenance):
            return "exact|\(provenance.rawValue)|\(targetKey(target))"
        }
    }

    private static func targetKey(_ target: AllocationTargetIntent) -> String {
        switch target {
        case .none: "none"
        case .desired(let desired): "desired|\(amount(desired))"
        case .band(let band): "band|\(amount(band.minimum))|\(amount(band.desired))"
        }
    }

    private static func coverage(_ value: ReviewCoverage) -> String {
        switch value {
        case .duration(let buckets): return "duration|\(durationBuckets(buckets))"
        case .factualOnly(let buckets): return "factual|\(durationBuckets(buckets))"
        case .occurrences(let buckets):
            return [buckets.planned, buckets.completed, buckets.partial,
                    buckets.explicitlyNotDone, buckets.unknown,
                    buckets.conflicting, buckets.ongoing]
                .map(String.init).joined(separator: "|")
        }
    }

    private static func durationBuckets(_ value: DurationReviewBuckets) -> String {
        [value.planned, value.completedActual, value.partialActual,
         value.explicitlyNotDonePlanned, value.unknownPlanned,
         value.conflictingPlanned, value.ongoingObserved]
            .map { String($0.minutes) }.joined(separator: "|")
    }

    private static func amount(_ value: TargetAmount?) -> String {
        guard let value else { return "nil" }
        switch value {
        case .duration(let duration): return "duration|\(duration.minutes)"
        case .occurrences(let count): return "occurrences|\(count.value)"
        }
    }

    private static func date(_ value: Date) -> String {
        String(value.timeIntervalSinceReferenceDate.bitPattern)
    }

    private static func digest(_ values: [String]) -> String {
        SHA256.hash(data: Data(values.joined(separator: "\n").utf8)).map {
            String(format: "%02x", $0)
        }.joined()
    }
}
