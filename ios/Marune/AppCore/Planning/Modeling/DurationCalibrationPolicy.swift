import Foundation

struct DurationCalibrationSample: Equatable, Hashable, Sendable {
    let evidenceID: UUID
    let duration: PlanningDuration
}

struct DurationCalibrationEvaluation: Equatable, Hashable, Sendable {
    let nominalDuration: PlanningDuration
    let planningDuration: PlanningDuration
    let confidence: EstimateConfidence
    let samples: [DurationCalibrationSample]
    let medianDuration: PlanningDuration?
    let consistencyTolerance: PlanningDuration?

    var isConsistent: Bool { confidence == .high }

    var nominalIsOutsideConsistencyBand: Bool {
        guard let medianDuration, let consistencyTolerance else { return false }
        return abs(nominalDuration.minutes - medianDuration.minutes)
            > consistencyTolerance.minutes
    }
}

/// Shared Phase 6C/7F policy. This value performs no evidence attribution; its
/// caller supplies the already-authorized, source-linked completed samples.
struct DurationCalibrationPolicy: Sendable {
    func evaluate(
        nominal: PlanningDuration,
        samples: [DurationCalibrationSample]
    ) throws -> DurationCalibrationEvaluation {
        let canonical = samples.sorted {
            $0.evidenceID.uuidString < $1.evidenceID.uuidString
        }
        guard canonical.count >= 3 else {
            return DurationCalibrationEvaluation(
                nominalDuration: nominal,
                planningDuration: nominal,
                confidence: canonical.isEmpty ? .low : .medium,
                samples: canonical,
                medianDuration: nil,
                consistencyTolerance: nil
            )
        }

        let values = canonical.map(\.duration.minutes).sorted()
        let medianMinutes = Self.median(values)
        let toleranceMinutes = max(15, medianMinutes / 4)
        let consistent = values.allSatisfy {
            abs($0 - medianMinutes) <= toleranceMinutes
        }
        return DurationCalibrationEvaluation(
            nominalDuration: nominal,
            planningDuration: try PlanningDuration(minutes: medianMinutes),
            confidence: consistent ? .high : .medium,
            samples: canonical,
            medianDuration: try PlanningDuration(minutes: medianMinutes),
            consistencyTolerance: try PlanningDuration(minutes: toleranceMinutes)
        )
    }

    private static func median(_ sorted: [Int]) -> Int {
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            let lower = sorted[middle - 1]
            let upper = sorted[middle]
            return lower + (upper - lower) / 2
        }
        return sorted[middle]
    }
}
