import CryptoKit
import Foundation

enum ExecutionObservationFingerprintGenerator {
    static let version = "phase7e-execution-observation-v1"

    static func make(
        observation: PlanExecutionObservation
    ) -> ExecutionObservationFingerprint {
        let payload = ([
            version,
            observation.scheduledBlockID.uuidString.lowercased(),
            source(observation.source),
            date(observation.plannedInterval.start),
            date(observation.plannedInterval.end),
            String(observation.plannedDuration.minutes),
            evidence(observation.executionEvidence),
            completion(observation.completion),
            timing(observation.timing),
            duration(observation.duration),
            date(observation.observedAsOf),
        ]).joined(separator: "\n")
        let value = SHA256.hash(data: Data(payload.utf8)).map {
            String(format: "%02x", $0)
        }.joined()
        return ExecutionObservationFingerprint(rawValue: value)
    }

    private static func source(_ value: PlanExecutionSourceSnapshot) -> String {
        switch value {
        case let .project(projectID, stepID):
            "project|\(uuid(projectID))|\(uuid(stepID))"
        case .routine(let routineID):
            "routine|\(uuid(routineID))"
        case let .scheduledBlock(kind, lifeAreaID, categoryID):
            "block|\(kind.rawValue)|\(uuid(lifeAreaID))|\(uuid(categoryID))"
        }
    }

    private static func evidence(_ value: ExecutionEvidenceSummary) -> String {
        switch value {
        case .none:
            return "none"
        case .explicitlyNotExecuted(let evidence):
            return "notDone|\(evidence.recordID.uuidString.lowercased())|\(evidence.source.rawValue)"
        case .conflicting(let evidence):
            let records = evidence.recordIDs.sorted(by: uuidOrder).map {
                $0.uuidString.lowercased()
            }.joined(separator: ",")
            let sources = evidence.sources.sorted {
                $0.canonicalOrderKey < $1.canonicalOrderKey
            }.map(\.canonicalOrderKey).joined(separator: ",")
            return "conflicting|\(records)|\(sources)"
        case .observed(let evidence):
            let sources = evidence.sources.sorted {
                $0.canonicalOrderKey < $1.canonicalOrderKey
            }.map(\.canonicalOrderKey).joined(separator: ",")
            let intervals = evidence.normalizedIntervals.sorted {
                if $0.start != $1.start { return $0.start < $1.start }
                return $0.end < $1.end
            }.map { "\(date($0.start)):\(date($0.end))" }.joined(separator: ",")
            return [
                "observed", evidence.recordID.uuidString.lowercased(),
                sources, intervals, String(evidence.isOngoing),
            ].joined(separator: "|")
        }
    }

    private static func completion(_ value: CompletionEvidence) -> String {
        switch value {
        case .unknown: "unknown"
        case .explicitlyPartial(let id): "partial|\(id.uuidString.lowercased())"
        case .explicitlyCompleted(let id): "completed|\(id.uuidString.lowercased())"
        case .explicitlyNotExecuted(let id): "notDone|\(id.uuidString.lowercased())"
        }
    }

    private static func timing(_ value: ExecutionTimingObservation?) -> String {
        guard let value else { return "nil" }
        return [
            date(value.earliestObservedStart), date(value.latestObservedEnd),
            String(value.observedSpan.minutes), String(value.startDeviation.minutes),
            String(value.endDeviation.minutes),
        ].joined(separator: "|")
    }

    private static func duration(_ value: ExecutionDurationObservation?) -> String {
        guard let value else { return "nil" }
        return [
            String(value.planned.minutes), String(value.observed.minutes),
            String(value.deviation.minutes),
        ].joined(separator: "|")
    }

    private static func date(_ value: Date) -> String {
        String(format: "%.3f", value.timeIntervalSinceReferenceDate)
    }

    private static func uuid(_ value: UUID?) -> String {
        value?.uuidString.lowercased() ?? ""
    }

    private static func uuidOrder(_ lhs: UUID, _ rhs: UUID) -> Bool {
        lhs.uuidString < rhs.uuidString
    }
}
