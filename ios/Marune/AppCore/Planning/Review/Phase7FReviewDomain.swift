import Foundation

/// How long a review period is. A week is a Monday week. The others are calendar periods of the
/// injected calendar: a month, a quarter (January to March, and so on), a half (January to June,
/// July to December), and a year.
enum ReviewPeriodUnit: String, CaseIterable, Equatable, Hashable, Sendable {
    case week
    case month
    case quarter
    case half
    case year

    /// How many calendar months one period spans. A week is not made of months.
    var months: Int? {
        switch self {
        case .week: nil
        case .month: 1
        case .quarter: 3
        case .half: 6
        case .year: 12
        }
    }

    /// The farthest completed period that is resolved, about a hundred years back.
    var farthest: Int {
        switch self {
        case .week: 5_200
        case .month: 1_200
        case .quarter: 400
        case .half: 200
        case .year: 100
        }
    }
}

/// Which period a review covers: a period of `unit`, counted back from the one that holds the
/// review's `asOf`. 0 is that period up to `asOf`, 1 is the last completed one, 2 is the one
/// before it, and so on.
struct ReviewPeriodSelection: Equatable, Hashable, Sendable {
    let unit: ReviewPeriodUnit
    let periodsBack: Int

    static let currentWeekToDate = ReviewPeriodSelection(unit: .week, periodsBack: 0)
    static let lastCompletedWeek = ReviewPeriodSelection(unit: .week, periodsBack: 1)

    /// A completed week `weeksBack` weeks before the current one: 1 is the last completed week.
    static func completedWeek(weeksBack: Int) -> ReviewPeriodSelection {
        ReviewPeriodSelection(unit: .week, periodsBack: weeksBack)
    }

    /// The number of weeks back. Only a week selection reads it: another unit counts its own periods.
    var weeksBack: Int { periodsBack }

    var isCurrentWeek: Bool { unit == .week && periodsBack == 0 }

    /// Whether the period is the one that still runs, whatever its unit.
    var isCurrentPeriod: Bool { periodsBack == 0 }

    /// What stands for the selection inside a review revision. The week selections that existed
    /// before keep their old names, so their revisions did not change.
    var identity: String {
        guard unit == .week else { return "\(unit.rawValue)|\(periodsBack)" }
        switch periodsBack {
        case 0: return "currentWeekToDate"
        case 1: return "lastCompletedWeek"
        default: return "completedWeek|\(periodsBack)"
        }
    }
}

struct ReviewRevision: RawRepresentable, Equatable, Hashable, Sendable {
    let rawValue: String

    init(rawValue: String) {
        self.rawValue = rawValue
    }
}

enum ReviewCommitmentSource: Equatable, Hashable, Sendable {
    case project(UUID)
    case projectStep(UUID)
    case workItem(UUID)
    case routine(UUID)
    case scheduledBlock(UUID)

    var canonicalOrderKey: String {
        switch self {
        case .project(let id): "project|\(id.uuidString.lowercased())"
        case .projectStep(let id): "projectStep|\(id.uuidString.lowercased())"
        case .workItem(let id): "workItem|\(id.uuidString.lowercased())"
        case .routine(let id): "routine|\(id.uuidString.lowercased())"
        case .scheduledBlock(let id): "scheduledBlock|\(id.uuidString.lowercased())"
        }
    }

    var commitmentSource: CommitmentSource? {
        switch self {
        case .project(let id): .project(projectID: id)
        case .projectStep(let id): .projectStep(projectStepID: id)
        case .workItem(let id): .workItem(workItemID: id)
        case .routine(let id): .routine(routineID: id)
        case .scheduledBlock: nil
        }
    }
}

enum ReviewTargetProvenance: String, Equatable, Hashable, Sendable {
    case exactBoundedIntent
    case unchangedPersistentIntent
    case unchangedRoutineFallback
}

enum ReviewTargetUnavailableReason: String, Equatable, Hashable, Sendable {
    case noHistoricallyExactTarget
    case changedDuringOrAfterPeriod
    case ambiguousIntent
    case unsupportedSource
}

enum ReviewTargetEvidence: Equatable, Hashable, Sendable {
    case exact(target: AllocationTargetIntent, provenance: ReviewTargetProvenance)
    case unavailable(ReviewTargetUnavailableReason)
}

enum ReviewCoverageCompleteness: String, Equatable, Hashable, Sendable {
    case exact
    case provisional
    case incomplete
}

struct DurationReviewBuckets: Equatable, Hashable, Sendable {
    let planned: PlanningDuration
    let completedActual: PlanningDuration
    let partialActual: PlanningDuration
    let explicitlyNotDonePlanned: PlanningDuration
    let unknownPlanned: PlanningDuration
    let conflictingPlanned: PlanningDuration
    let ongoingObserved: PlanningDuration
}

struct OccurrenceReviewBuckets: Equatable, Hashable, Sendable {
    let planned: Int
    let completed: Int
    let partial: Int
    let explicitlyNotDone: Int
    let unknown: Int
    let conflicting: Int
    let ongoing: Int
}

enum ReviewCoverage: Equatable, Hashable, Sendable {
    case duration(DurationReviewBuckets)
    case occurrences(OccurrenceReviewBuckets)
    case factualOnly(DurationReviewBuckets)
}

struct ReviewTargetDelta: Equatable, Hashable, Sendable {
    let minimumDeficit: TargetAmount?
    let desiredDeficit: TargetAmount?
}

struct CommitmentReviewSummary: Equatable, Hashable, Sendable {
    let source: ReviewCommitmentSource
    let displayTitle: String
    let targetEvidence: ReviewTargetEvidence
    let coverage: ReviewCoverage
    let targetDelta: ReviewTargetDelta?
    let completeness: ReviewCoverageCompleteness
}

enum PlanExecutionReviewOutcome: String, Equatable, Hashable, Sendable {
    case completed
    case partial
    case explicitlyNotDone
    case unknown
    case conflicting
    case ongoing
}

struct PlanExecutionReviewFact: Equatable, Hashable, Sendable {
    let scheduledBlockID: UUID
    let source: ReviewCommitmentSource
    let displayTitle: String
    let plannedInterval: DateInterval
    let plannedDuration: PlanningDuration
    let observedStart: Date?
    let observedEnd: Date?
    let observedDuration: PlanningDuration?
    let startDeviation: TimeSlack?
    let endDeviation: TimeSlack?
    let outcome: PlanExecutionReviewOutcome
}

struct UnlinkedExecutionReviewFact: Equatable, Hashable, Sendable {
    let recordID: UUID
    let state: ExecutionState
    let projectStepID: UUID?
    let routineID: UUID?
}

enum DurationCalibrationSource: Equatable, Hashable, Sendable {
    case projectStep(UUID)
    case workItem(UUID)
    case routine(UUID)

    var canonicalOrderKey: String {
        switch self {
        case .projectStep(let id): "projectStep|\(id.uuidString.lowercased())"
        case .workItem(let id): "workItem|\(id.uuidString.lowercased())"
        case .routine(let id): "routine|\(id.uuidString.lowercased())"
        }
    }
}

struct CalibrationEvidenceFingerprint: RawRepresentable, Equatable, Hashable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
}

struct CalibrationSourceValueFingerprint: RawRepresentable, Equatable, Hashable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
}

struct DurationCalibrationSuggestionID: RawRepresentable, Equatable, Hashable, Sendable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
}

struct DurationCalibrationFact: Equatable, Hashable, Sendable {
    let source: DurationCalibrationSource
    let displayTitle: String
    let currentDuration: PlanningDuration
    let samples: [DurationCalibrationSample]
    let observedMedian: PlanningDuration?
    let confidence: EstimateConfidence
}

struct DurationCalibrationSuggestion: Equatable, Hashable, Sendable {
    let id: DurationCalibrationSuggestionID
    let source: DurationCalibrationSource
    let displayTitle: String
    let currentDuration: PlanningDuration
    let suggestedDuration: PlanningDuration
    let evidenceCount: Int
    let observedMedian: PlanningDuration
    let confidence: EstimateConfidence
    let reviewPeriod: DateInterval
    let periodSelection: ReviewPeriodSelection
    let generatedAsOf: Date
    let reviewRevision: ReviewRevision
    let basedOnPlanningRevision: PlanningRevision
    let planningRevisionScope: PlanningRevisionScope
    let evidenceFingerprint: CalibrationEvidenceFingerprint
    let sourceValueFingerprint: CalibrationSourceValueFingerprint
}

enum ReviewDiagnostic: Equatable, Hashable, Sendable {
    case execution(ExecutionObservationDiagnostic)
    case targetUnavailable(ReviewCommitmentSource, ReviewTargetUnavailableReason)
}

struct ReviewSnapshot: Equatable, Sendable {
    let period: DateInterval
    let periodSelection: ReviewPeriodSelection
    let generatedAsOf: Date
    let reviewRevision: ReviewRevision
    let basedOnPlanningRevision: PlanningRevision
    let commitmentSummaries: [CommitmentReviewSummary]
    let planExecutionFacts: [PlanExecutionReviewFact]
    let unlinkedExecution: [UnlinkedExecutionReviewFact]
    /// Minutes per life area for the period. It does not enter `reviewRevision`: calibration
    /// never reads it.
    let areaTime: ReviewAreaTime
    let calibrationFacts: [DurationCalibrationFact]
    let calibrationSuggestions: [DurationCalibrationSuggestion]
    let diagnostics: [ReviewDiagnostic]
    /// What the 루틴, 프로젝트, and 할 일 cards show. Like `areaTime` it does not enter
    /// `reviewRevision`. A `var` with a default only so that the callers built before the cards
    /// existed keep compiling; nothing changes it after it is built.
    var workCards: ReviewWorkCards = .empty
}

struct ReviewPersistedIntentSnapshot: Equatable, Hashable, Sendable {
    let id: UUID
    let intent: ConfirmedCommitmentIntent
    let confirmedAt: Date
    let createdAt: Date
    let updatedAt: Date
}

struct ReviewSourceMetadata: Equatable, Hashable, Sendable {
    enum Lifecycle: String, Equatable, Hashable, Sendable {
        case eligible
        case inactive
    }

    let source: ReviewCommitmentSource
    let displayTitle: String
    let createdAt: Date
    let updatedAt: Date
    let lifecycle: Lifecycle
    let currentDuration: PlanningDuration?
    let routineTargetOccurrences: Int?
}

struct Phase7FReviewReality: Equatable, Sendable {
    let periodSnapshot: PlanningSnapshot
    let calibrationSnapshot: PlanningSnapshot
    let planningSnapshot: PlanningSnapshot
    let planningRevisionScope: PlanningRevisionScope
    let persistedIntents: [ReviewPersistedIntentSnapshot]
    let sources: [ReviewSourceMetadata]
    let titlesByBlockID: [UUID: String]
    /// Every life area, active or archived.
    let lifeAreas: [ReviewLifeAreaMetadata]
    /// The area the item of each period block belongs to. A block whose item has none is absent.
    let lifeAreaIDsByBlockID: [UUID: UUID]
    /// The routines, projects, and standalone tasks the cards read. Defaulted, like the field
    /// below, so the callers built before the cards existed keep compiling.
    var workSources: ReviewWorkSources = .empty
    /// The size of the occurrence of each period routine block, for a completed block whose record
    /// has no size of its own.
    var routineVariantsByBlockID: [UUID: RoutineDurationVariant] = [:]
}

struct Phase7FReviewReadRequest: Equatable, Hashable, Sendable {
    let period: DateInterval
    let periodSelection: ReviewPeriodSelection
    let asOf: Date
    let planningRevisionScope: PlanningRevisionScope
    let entityLimit: Int
}

/// A block that starts before the cutoff of the history read, reduced to what finding the
/// periods with area time needs.
struct Phase7FDatedAreaTimeBlock: Equatable, Sendable {
    let block: AreaTimeBlock
    let interval: DateInterval
}

struct Phase7FAreaTimeHistory: Equatable, Sendable {
    /// Every life area, active or archived.
    let lifeAreas: [ReviewLifeAreaMetadata]
    let blocks: [Phase7FDatedAreaTimeBlock]
}

protocol Phase7FReviewRealityReading: Sendable {
    func readPhase7FReviewReality(
        request: Phase7FReviewReadRequest
    ) async throws -> Phase7FReviewReality

    /// The blocks that start before `cutoff`, and every life area. It throws the same limit
    /// error as the review read when there are more blocks than `entityLimit`.
    func readPhase7FAreaTimeHistory(
        before cutoff: Date,
        entityLimit: Int
    ) async throws -> Phase7FAreaTimeHistory
}

struct DurationCalibrationApproval: Equatable, Hashable, Sendable {
    let suggestionID: DurationCalibrationSuggestionID
    let source: DurationCalibrationSource
    let currentDuration: PlanningDuration
    let suggestedDuration: PlanningDuration
    let reviewRevision: ReviewRevision
    let basedOnPlanningRevision: PlanningRevision
    let evidenceFingerprint: CalibrationEvidenceFingerprint
    let sourceValueFingerprint: CalibrationSourceValueFingerprint
    let approvedAt: Date
}

enum DurationCalibrationApplyResult: Equatable, Sendable {
    case applied(previousRevision: PlanningRevision, newRevision: PlanningRevision)
    case unchanged(currentRevision: PlanningRevision)
    case stale(currentRevision: PlanningRevision)
}

enum DurationCalibrationApplyError: Error, Equatable, Sendable {
    case approvalMismatch
    case staleReview
    case stalePlanningReality
    case staleSourceValue
    case staleEvidence
    case sourceNoLongerEligible
    case unsupportedSource
    case validationFailure
    case atomicWriteFailure
    case postconditionFailure
}

protocol DurationCalibrationApplying: Sendable {
    func apply(
        suggestion: DurationCalibrationSuggestion,
        approval: DurationCalibrationApproval
    ) async throws -> DurationCalibrationApplyResult
}
