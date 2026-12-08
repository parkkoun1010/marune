import Foundation

enum ReplanNeedLevel: Int, Comparable, Hashable, Sendable {
    case none = 0
    case refreshOnly = 1
    case suggested = 2
    case replanRequired = 3

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

enum CoverageRecoveryFeasibility: String, Equatable, Hashable, Sendable {
    case recoverable
    case infeasible
    case incomplete
}

enum CurrentPlanIssue: Equatable, Hashable, Sendable {
    case futureUnavailableConflict(
        blockID: UUID,
        conflictingBlockID: UUID,
        overlap: PlanningTimeInterval
    )
    case futureRecurringConflict(
        blockID: UUID,
        patternID: UUID,
        overlap: PlanningTimeInterval
    )
    case outsideValidExecutionWindow(blockID: UUID, workItemID: WorkItemID)
    case coveredWorkOutsideValidExecutionWindow(
        blockID: UUID,
        workItemID: WorkItemID,
        commitmentID: CommitmentID?
    )
    case dependencyViolation(
        blockID: UUID,
        workItemID: WorkItemID,
        dependencyID: WorkItemID
    )
    case ongoingExecutionOverlap(ongoingBlockID: UUID, futureBlockID: UUID)
    case sourceNoLongerExecutable(blockID: UUID)

    var canonicalOrderKey: String {
        switch self {
        case let .futureUnavailableConflict(blockID, conflictingID, overlap):
            return [
                "0", blockID.uuidString.lowercased(),
                conflictingID.uuidString.lowercased(),
                Self.date(overlap.start), Self.date(overlap.end),
            ].joined(separator: "|")
        case let .futureRecurringConflict(blockID, patternID, overlap):
            return [
                "0a", blockID.uuidString.lowercased(),
                patternID.uuidString.lowercased(),
                Self.date(overlap.start), Self.date(overlap.end),
            ].joined(separator: "|")
        case let .outsideValidExecutionWindow(blockID, workItemID):
            return "1|\(blockID.uuidString.lowercased())|\(workItemID.rawValue)"
        case let .coveredWorkOutsideValidExecutionWindow(
            blockID, workItemID, commitmentID
        ):
            return "1a|\(blockID.uuidString.lowercased())|\(workItemID.rawValue)|\(commitmentID?.rawValue ?? "")"
        case let .dependencyViolation(blockID, workItemID, dependencyID):
            return [
                "2", blockID.uuidString.lowercased(), workItemID.rawValue,
                dependencyID.rawValue,
            ].joined(separator: "|")
        case let .ongoingExecutionOverlap(ongoingBlockID, futureBlockID):
            return "3|\(ongoingBlockID.uuidString.lowercased())|\(futureBlockID.uuidString.lowercased())"
        case .sourceNoLongerExecutable(let blockID):
            return "4|\(blockID.uuidString.lowercased())"
        }
    }

    private static func date(_ value: Date) -> String {
        String(format: "%.3f", value.timeIntervalSince1970)
    }
}

struct CurrentPlanHealth: Equatable, Hashable, Sendable {
    let basedOnRevision: PlanningRevision
    let evaluatedAsOf: Date
    let issues: [CurrentPlanIssue]

    init(
        basedOnRevision: PlanningRevision,
        evaluatedAsOf: Date,
        issues: [CurrentPlanIssue]
    ) {
        self.basedOnRevision = basedOnRevision
        self.evaluatedAsOf = evaluatedAsOf
        self.issues = Array(Set(issues)).sorted {
            $0.canonicalOrderKey < $1.canonicalOrderKey
        }
    }

    var isStructurallyValid: Bool { issues.isEmpty }
}

enum ReplanNeedReason: Equatable, Hashable, Sendable {
    case executionObservedWithoutPlanningImpact(blockID: UUID)
    case routinePeriodTargetExceeded(evidence: RoutinePeriodTargetEvidence)
    case targetCoverageLost(commitmentID: CommitmentID)
    case minimumCoverageLost(
        commitmentID: CommitmentID,
        feasibility: CoverageRecoveryFeasibility
    )
    case requiredWorkAtRisk(commitmentID: CommitmentID, blockID: UUID?)
    case requiredWorkInfeasible(commitmentID: CommitmentID, blockID: UUID?)
    case futureScheduleConflict(
        blockID: UUID,
        conflictingBlockID: UUID,
        overlap: PlanningTimeInterval,
        commitmentID: CommitmentID?
    )
    case futureRecurringConflict(
        blockID: UUID,
        patternID: UUID,
        overlap: PlanningTimeInterval
    )
    case futureScheduleOutsideValidWindow(
        blockID: UUID,
        workItemID: WorkItemID,
        commitmentID: CommitmentID?
    )
    case dependencyInvalidated(
        blockID: UUID,
        workItemID: WorkItemID,
        dependencyID: WorkItemID,
        commitmentID: CommitmentID
    )
    case ongoingExecutionConflict(
        ongoingBlockID: UUID,
        futureBlockID: UUID,
        commitmentID: CommitmentID?
    )
    case futureSourceNoLongerExecutable(blockID: UUID, commitmentID: CommitmentID?)
    case executionOutcomeConfirmationRequired(
        blockID: UUID,
        commitmentID: CommitmentID
    )
    case conflictingExecutionEvidence(blockID: UUID, commitmentID: CommitmentID)
    case planningEvidenceIncomplete(commitmentID: CommitmentID?)

    var level: ReplanNeedLevel {
        switch self {
        case .executionObservedWithoutPlanningImpact:
            .refreshOnly
        case .routinePeriodTargetExceeded, .targetCoverageLost, .requiredWorkAtRisk:
            .suggested
        case .minimumCoverageLost(_, let feasibility):
            feasibility == .recoverable ? .suggested : .replanRequired
        case .requiredWorkInfeasible,
             .futureScheduleConflict,
             .futureRecurringConflict,
             .futureScheduleOutsideValidWindow,
             .dependencyInvalidated,
             .ongoingExecutionConflict,
             .futureSourceNoLongerExecutable,
             .executionOutcomeConfirmationRequired,
             .conflictingExecutionEvidence,
             .planningEvidenceIncomplete:
            .replanRequired
        }
    }

    var canonicalOrderKey: String {
        let prefix = String(9 - level.rawValue)
        switch self {
        case .executionObservedWithoutPlanningImpact(let blockID):
            return "\(prefix)|00|\(blockID.uuidString.lowercased())"
        case .routinePeriodTargetExceeded(let evidence):
            return [
                prefix, "00a", evidence.routineID.uuidString.lowercased(),
                Self.date(evidence.period.start), Self.date(evidence.period.end),
                String(evidence.desired.value), String(evidence.realized.value),
                String(evidence.futureScheduled.value),
            ].joined(separator: "|")
        case .targetCoverageLost(let commitmentID):
            return "\(prefix)|01|\(commitmentID.rawValue)"
        case let .minimumCoverageLost(commitmentID, feasibility):
            return "\(prefix)|02|\(feasibility.rawValue)|\(commitmentID.rawValue)"
        case let .requiredWorkAtRisk(commitmentID, blockID):
            return "\(prefix)|03|\(commitmentID.rawValue)|\(Self.uuid(blockID))"
        case let .requiredWorkInfeasible(commitmentID, blockID):
            return "\(prefix)|04|\(commitmentID.rawValue)|\(Self.uuid(blockID))"
        case let .futureScheduleConflict(blockID, conflictingID, overlap, commitmentID):
            return [
                prefix, "05", blockID.uuidString.lowercased(),
                conflictingID.uuidString.lowercased(),
                Self.date(overlap.start), Self.date(overlap.end),
                commitmentID?.rawValue ?? "",
            ].joined(separator: "|")
        case let .futureRecurringConflict(blockID, patternID, overlap):
            return [
                prefix, "05a", blockID.uuidString.lowercased(),
                patternID.uuidString.lowercased(),
                Self.date(overlap.start), Self.date(overlap.end),
            ].joined(separator: "|")
        case let .futureScheduleOutsideValidWindow(blockID, workItemID, commitmentID):
            return "\(prefix)|06|\(blockID.uuidString.lowercased())|\(workItemID.rawValue)|\(commitmentID?.rawValue ?? "")"
        case let .dependencyInvalidated(blockID, workItemID, dependencyID, commitmentID):
            return [
                prefix, "07", blockID.uuidString.lowercased(), workItemID.rawValue,
                dependencyID.rawValue, commitmentID.rawValue,
            ].joined(separator: "|")
        case let .ongoingExecutionConflict(ongoingID, futureID, commitmentID):
            return "\(prefix)|08|\(ongoingID.uuidString.lowercased())|\(futureID.uuidString.lowercased())|\(commitmentID?.rawValue ?? "")"
        case let .futureSourceNoLongerExecutable(blockID, commitmentID):
            return "\(prefix)|09|\(blockID.uuidString.lowercased())|\(commitmentID?.rawValue ?? "")"
        case let .executionOutcomeConfirmationRequired(blockID, commitmentID):
            return "\(prefix)|10|\(blockID.uuidString.lowercased())|\(commitmentID.rawValue)"
        case let .conflictingExecutionEvidence(blockID, commitmentID):
            return "\(prefix)|11|\(blockID.uuidString.lowercased())|\(commitmentID.rawValue)"
        case .planningEvidenceIncomplete(let commitmentID):
            return "\(prefix)|12|\(commitmentID?.rawValue ?? "")"
        }
    }

    var affectedCommitmentIDs: [CommitmentID] {
        switch self {
        case .executionObservedWithoutPlanningImpact, .futureScheduleConflict(_, _, _, nil),
             .futureRecurringConflict,
             .futureScheduleOutsideValidWindow(_, _, nil),
             .ongoingExecutionConflict(_, _, nil),
             .futureSourceNoLongerExecutable(_, nil),
             .planningEvidenceIncomplete(nil):
            return []
        case .routinePeriodTargetExceeded(let evidence):
            return [CommitmentResolver.commitmentID(
                for: .routine(routineID: evidence.routineID)
            )]
        case .targetCoverageLost(let id),
             .minimumCoverageLost(let id, _),
             .requiredWorkAtRisk(let id, _),
             .requiredWorkInfeasible(let id, _),
             .futureScheduleConflict(_, _, _, let id?),
             .futureScheduleOutsideValidWindow(_, _, let id?),
             .dependencyInvalidated(_, _, _, let id),
             .ongoingExecutionConflict(_, _, let id?),
             .futureSourceNoLongerExecutable(_, let id?),
             .executionOutcomeConfirmationRequired(_, let id),
             .conflictingExecutionEvidence(_, let id),
             .planningEvidenceIncomplete(let id?):
            return [id]
        }
    }

    var affectedScheduledBlockIDs: [UUID] {
        switch self {
        case .routinePeriodTargetExceeded, .targetCoverageLost,
             .minimumCoverageLost, .planningEvidenceIncomplete:
            return []
        case .executionObservedWithoutPlanningImpact(let id),
             .requiredWorkAtRisk(_, let id?),
             .requiredWorkInfeasible(_, let id?),
             .futureRecurringConflict(let id, _, _),
             .futureScheduleOutsideValidWindow(let id, _, _),
             .dependencyInvalidated(let id, _, _, _),
             .futureSourceNoLongerExecutable(let id, _),
             .executionOutcomeConfirmationRequired(let id, _),
             .conflictingExecutionEvidence(let id, _):
            return [id]
        case .requiredWorkAtRisk(_, nil), .requiredWorkInfeasible(_, nil):
            return []
        case let .futureScheduleConflict(id, conflictingID, _, _):
            return [id, conflictingID]
        case let .ongoingExecutionConflict(ongoingID, futureID, _):
            return [ongoingID, futureID]
        }
    }

    private static func uuid(_ value: UUID?) -> String {
        value?.uuidString.lowercased() ?? ""
    }

    private static func date(_ value: Date) -> String {
        String(format: "%.3f", value.timeIntervalSince1970)
    }
}

struct ReplanNeedAssessment: Equatable, Hashable, Sendable {
    let level: ReplanNeedLevel
    let basedOnRevision: PlanningRevision
    let observedAsOf: Date
    let evaluatedScope: PlanningRevisionScope
    let reasons: [ReplanNeedReason]
    let affectedCommitments: [CommitmentID]
    let affectedScheduledBlocks: [UUID]

    init(
        basedOnRevision: PlanningRevision,
        observedAsOf: Date,
        evaluatedScope: PlanningRevisionScope,
        reasons: [ReplanNeedReason]
    ) throws {
        guard evaluatedScope.referenceNow == observedAsOf else {
            throw PlanningError.inconsistentSnapshot("replanAssessmentScopeMismatch")
        }
        let canonical = Array(Set(reasons)).sorted {
            $0.canonicalOrderKey < $1.canonicalOrderKey
        }
        self.level = canonical.map(\.level).max() ?? .none
        self.basedOnRevision = basedOnRevision
        self.observedAsOf = observedAsOf
        self.evaluatedScope = evaluatedScope
        self.reasons = canonical
        affectedCommitments = Array(Set(canonical.flatMap(\.affectedCommitmentIDs))).sorted()
        affectedScheduledBlocks = Array(Set(
            canonical.flatMap(\.affectedScheduledBlockIDs)
        )).sorted { $0.uuidString < $1.uuidString }
    }
}

protocol CurrentPlanHealthEvaluating: Sendable {
    func evaluate(
        snapshot: PlanningSnapshot,
        context: PlanningContext,
        observations: PlanExecutionObservationSet,
        asOf: Date
    ) throws -> CurrentPlanHealth
}

protocol ReplanNeedEvaluating: Sendable {
    func evaluate(
        context: PlanningContext,
        observations: PlanExecutionObservationSet,
        planHealth: CurrentPlanHealth,
        scope: PlanningRevisionScope,
        asOf: Date
    ) throws -> ReplanNeedAssessment
}
