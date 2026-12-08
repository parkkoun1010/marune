import Foundation

enum PlanExecutionSourceSnapshot: Equatable, Hashable, Sendable {
    case project(projectID: UUID?, projectStepID: UUID?)
    case routine(routineID: UUID?)
    case scheduledBlock(
        kind: ScheduledBlockKind,
        lifeAreaID: UUID?,
        activityCategoryID: UUID?
    )
}

enum ExecutionEvidenceSource: Equatable, Hashable, Sendable {
    case record(id: UUID, source: ExecutionSource)
    case session(id: UUID, source: ExecutionSource)

    var canonicalOrderKey: String {
        switch self {
        case .record(let id, let source):
            "record|\(id.uuidString.lowercased())|\(source.rawValue)"
        case .session(let id, let source):
            "session|\(id.uuidString.lowercased())|\(source.rawValue)"
        }
    }
}

struct ObservedExecutionEvidence: Equatable, Hashable, Sendable {
    let recordID: UUID
    let sources: [ExecutionEvidenceSource]
    let normalizedIntervals: [DateInterval]
    let isOngoing: Bool
}

struct ExplicitNonExecutionEvidence: Equatable, Hashable, Sendable {
    let recordID: UUID
    let source: ExecutionSource
}

struct ConflictingExecutionEvidence: Equatable, Hashable, Sendable {
    let recordIDs: [UUID]
    let sources: [ExecutionEvidenceSource]
}

enum ExecutionEvidenceSummary: Equatable, Hashable, Sendable {
    case none
    case observed(ObservedExecutionEvidence)
    case explicitlyNotExecuted(ExplicitNonExecutionEvidence)
    case conflicting(ConflictingExecutionEvidence)
}

enum CompletionEvidence: Equatable, Hashable, Sendable {
    case unknown
    case explicitlyPartial(recordID: UUID)
    case explicitlyCompleted(recordID: UUID)
    case explicitlyNotExecuted(recordID: UUID)
}

struct ExecutionTimingObservation: Equatable, Hashable, Sendable {
    let earliestObservedStart: Date
    let latestObservedEnd: Date
    let observedSpan: PlanningDuration
    let startDeviation: TimeSlack
    let endDeviation: TimeSlack
}

struct ExecutionDurationObservation: Equatable, Hashable, Sendable {
    let planned: PlanningDuration
    let observed: PlanningDuration
    let deviation: TimeSlack
}

struct PlanExecutionObservation: Equatable, Hashable, Sendable {
    let scheduledBlockID: UUID
    let source: PlanExecutionSourceSnapshot
    let plannedInterval: DateInterval
    let plannedDuration: PlanningDuration
    let executionEvidence: ExecutionEvidenceSummary
    let timing: ExecutionTimingObservation?
    let duration: ExecutionDurationObservation?
    let completion: CompletionEvidence
    let observedAsOf: Date
}

struct UnlinkedExecutionEvidence: Equatable, Hashable, Sendable {
    let recordID: UUID
    let declaredScheduledBlockID: UUID?
    let source: ExecutionSource
    let state: ExecutionState
    let routineID: UUID?
    let projectStepID: UUID?
    let evidence: ExecutionEvidenceSummary
    let completion: CompletionEvidence
}

enum ExecutionObservationDiagnostic: Equatable, Hashable, Sendable {
    case missingReferencedScheduledBlock(recordID: UUID, scheduledBlockID: UUID)
    case duplicateLinkedRecords(scheduledBlockID: UUID, recordIDs: [UUID])
    case invalidExecutionInterval(recordID: UUID, evidenceID: UUID)
    case inconsistentRecordEvidence(recordID: UUID)
    case overlappingIntervalsNormalized(recordID: UUID, sessionIDs: [UUID])
}

struct PlanExecutionObservationSet: Equatable, Hashable, Sendable {
    let revision: PlanningRevision
    let asOf: Date
    let observations: [PlanExecutionObservation]
    let unlinkedEvidence: [UnlinkedExecutionEvidence]
    let diagnostics: [ExecutionObservationDiagnostic]
}

enum PlanExecutionObservationError: Error, Equatable, Sendable {
    case duplicateScheduledBlockID(UUID)
    case duplicateExecutionRecordID(UUID)
    case invalidPlannedInterval(UUID)
}

protocol PlanExecutionObserving: Sendable {
    func observe(
        snapshot: PlanningSnapshot,
        asOf: Date
    ) throws -> PlanExecutionObservationSet
}
