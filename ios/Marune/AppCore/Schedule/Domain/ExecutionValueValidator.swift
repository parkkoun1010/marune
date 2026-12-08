import Foundation

enum ExecutionValueValidator {
    struct ManualValues: Equatable, Sendable {
        let state: ExecutionState
        let durationSeconds: Int
        let actualStart: Date?
        let actualEnd: Date?
    }

    struct PercentageValues: Equatable, Sendable {
        let state: ExecutionState
        let durationSeconds: Int
        let percentage: Double
    }

    static func normalizedDeviceID(_ value: String) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            throw ExecutionServiceError.deviceIDMustNotBeEmpty
        }
        return normalized
    }

    static func wholeSeconds(from start: Date, to end: Date) throws -> Int {
        guard start <= end else {
            throw ExecutionServiceError.invalidTimerTimestamp
        }
        return Int(end.timeIntervalSince(start).rounded())
    }

    static func wholeSecondsUnchecked(from start: Date, to end: Date) -> Int {
        Int(end.timeIntervalSince(start).rounded())
    }

    static func validateManual(_ draft: ManualExecutionDraft) throws -> ManualValues {
        guard draft.durationSeconds >= 0 else {
            throw ExecutionServiceError.durationSecondsMustNotBeNegative
        }
        switch (draft.actualStart, draft.actualEnd) {
        case (nil, nil):
            break
        case let (start?, end?):
            guard start <= end else {
                throw ExecutionServiceError.invalidActualTimeRange
            }
        default:
            throw ExecutionServiceError.actualTimeRangeMustBeComplete
        }

        switch draft.state {
        case .completed, .partial:
            guard draft.durationSeconds > 0 else {
                throw ExecutionServiceError.invalidManualStateDuration
            }
        case .notDone:
            guard draft.durationSeconds == 0 else {
                throw ExecutionServiceError.invalidManualStateDuration
            }
        case .inProgress:
            throw ExecutionServiceError.invalidManualExecutionState(draft.state)
        }
        return ManualValues(
            state: draft.state,
            durationSeconds: draft.durationSeconds,
            actualStart: draft.actualStart,
            actualEnd: draft.actualEnd
        )
    }

    static func percentageValues(
        percentage: Double,
        plannedStart: Date,
        plannedEnd: Date
    ) throws -> PercentageValues {
        guard percentage.isFinite, (0...1).contains(percentage) else {
            throw ExecutionServiceError.percentageOutOfRange(percentage)
        }
        let plannedSeconds = wholeSecondsUnchecked(from: plannedStart, to: plannedEnd)
        let durationSeconds = Int((Double(plannedSeconds) * percentage).rounded())
        let state: ExecutionState
        if percentage == 0 {
            state = .notDone
        } else if percentage == 1 {
            state = .completed
        } else {
            state = .partial
        }
        return PercentageValues(
            state: state,
            durationSeconds: durationSeconds,
            percentage: percentage
        )
    }
}
