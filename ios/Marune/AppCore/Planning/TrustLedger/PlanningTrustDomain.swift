import Foundation

enum PlanningTrustEventKind: String, CaseIterable, Codable, Sendable {
    case confirmedIntentBatchApplied = "confirmed-intent-batch-applied"
    case scheduleProposalApplied = "schedule-proposal-applied"
    case manualScheduleMutationApplied = "manual-schedule-mutation-applied"
    case planningSourceMutationApplied = "planning-source-mutation-applied"
    case executionSessionMutationApplied = "execution-session-mutation-applied"
    case executionOutcomeMutationApplied = "execution-outcome-mutation-applied"
    case durationCalibrationApplied = "duration-calibration-applied"
    case restoreCompleted = "restore-completed"
}

enum PlanningTrustConsentBoundary: String, CaseIterable, Codable, Sendable {
    case intentConfirmation = "intent-confirmation"
    case scheduleApproval = "schedule-approval"
    case manualScheduleEdit = "manual-schedule-edit"
    case manualPlanningSourceEdit = "manual-planning-source-edit"
    case executionAction = "execution-action"
    case durationCalibration = "duration-calibration"
    case restoreConfirmation = "restore-confirmation"
    /// The week stamped from the usual week the user set (USUAL_WEEK_PLAN §2.1).
    case usualWeek = "usual-week"
}

enum PlanningTrustCorrelationKind: String, Codable, Sendable {
    case proposal = "proposal"
    case intentBatch = "intentBatch"
    case scheduledBlock = "scheduledBlock"
    case planningSource = "planningSource"
    case executionRecord = "executionRecord"
    case executionSession = "executionSession"
    case calibrationSuggestion = "calibrationSuggestion"
    case restoreOperation = "restore-operation"
}

enum PlanningTrustSourceKind: String, Codable, Sendable {
    case lifeArea = "lifeArea"
    case project = "project"
    case projectStep = "projectStep"
    case workItem = "workItem"
    case routine = "routine"
    case recurringTimePattern = "recurringTimePattern"
    case scheduledBlock = "scheduledBlock"
    case genericSchedule = "genericSchedule"
}

struct PlanningTrustSourceIdentity: Codable, Equatable, Hashable, Sendable {
    let kind: PlanningTrustSourceKind
    let id: UUID
    let parentID: UUID?

    init(kind: PlanningTrustSourceKind, id: UUID, parentID: UUID? = nil) {
        self.kind = kind
        self.id = id
        self.parentID = parentID
    }
}

struct PlanningTrustInterval: Codable, Equatable, Hashable, Sendable {
    let start: Date
    let end: Date

    init(_ interval: PlanningTimeInterval) {
        start = interval.start
        end = interval.end
    }

    init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }
}

enum PlanningTrustSemanticValue: Codable, Equatable, Hashable, Sendable {
    case absent
    case integer(Int)
    case boolean(Bool)
    case date(Date)
    case identifier(UUID)
    case rawValue(String)
}

enum PlanningTrustPlanningSourceField: String, Codable, Sendable {
    case projectStatus = "projectStatus"
    case projectPace = "projectPace"
    case projectDeadline = "projectDeadline"
    case projectSortOrder = "projectSortOrder"
    case projectLifeArea = "projectLifeArea"
    case projectArchived = "projectArchived"
    case projectActivityCategory = "projectActivityCategory"
    case projectStepStatus = "projectStepStatus"
    case projectStepEstimatedMinutes = "projectStepEstimatedMinutes"
    case projectStepIsCritical = "projectStepIsCritical"
    case projectStepSortOrder = "projectStepSortOrder"
    case projectStepCompletedAt = "projectStepCompletedAt"
    // V5 ProjectStep field codes remain decodable above. V6 writes use the
    // unified WorkItem taxonomy for both project-linked and standalone work.
    case workItemStatus = "workItemStatus"
    case workItemEstimatedMinutes = "workItemEstimatedMinutes"
    case workItemIsCritical = "workItemIsCritical"
    case workItemSortOrder = "workItemSortOrder"
    case workItemCompletedAt = "workItemCompletedAt"
    case workItemProject = "workItemProject"
    case workItemStandaloneLifeArea = "workItemStandaloneLifeArea"
    case workItemStandaloneActivityCategory = "workItemStandaloneActivityCategory"
    case workItemDeadlineKind = "workItemDeadlineKind"
    case workItemDeadlineLocalDateKey = "workItemDeadlineLocalDateKey"
    case workItemDeadlineTimeZoneIdentifier = "workItemDeadlineTimeZoneIdentifier"
    case workItemDeadlineExactDate = "workItemDeadlineExactDate"
    case workItemTitleContentChanged = "workItemTitleContentChanged"
    case workItemNotesContentChanged = "workItemNotesContentChanged"
    case routinePace = "routinePace"
    case routineNormalMinutes = "routineNormalMinutes"
    case routineReducedMinutes = "routineReducedMinutes"
    case routineMinimumMinutes = "routineMinimumMinutes"
    case routineTargetOccurrences = "routineTargetOccurrences"
    case routineSortOrder = "routineSortOrder"
    case routineLifeArea = "routineLifeArea"
    case routineActivityCategory = "routineActivityCategory"
    case routineArchived = "routineArchived"
    case routineCreatedAt = "routineCreatedAt"
    /// V10: the project a routine belongs to.
    case routineProject = "routineProject"
    case recurringPatternKind = "recurringPatternKind"
    case recurringPatternWeekdayMask = "recurringPatternWeekdayMask"
    case recurringPatternTimeShape = "recurringPatternTimeShape"
    case recurringPatternStartMinute = "recurringPatternStartMinute"
    case recurringPatternDurationMinutes = "recurringPatternDurationMinutes"
    case recurringPatternWindowLengthMinutes = "recurringPatternWindowLengthMinutes"
    case recurringPatternRequiredProtectedMinutes = "recurringPatternRequiredProtectedMinutes"
    case recurringPatternTreatment = "recurringPatternTreatment"
    case recurringPatternActiveStart = "recurringPatternActiveStart"
    case recurringPatternActiveEnd = "recurringPatternActiveEnd"
    case recurringPatternTravelBefore = "recurringPatternTravelBefore"
    case recurringPatternTravelAfter = "recurringPatternTravelAfter"
    case recurringPatternOrigin = "recurringPatternOrigin"
}

struct PlanningTrustFieldDelta: Codable, Equatable, Hashable, Sendable {
    let field: PlanningTrustPlanningSourceField
    let before: PlanningTrustSemanticValue
    let after: PlanningTrustSemanticValue
}

enum PlanningTrustMutationOperation: String, Codable, Sendable {
    case create = "create"
    case update = "update"
    case archive = "archive"
    case restore = "restore"
    case delete = "delete"
    case reorder = "reorder"
    case clear = "clear"
    case move = "move"
    case cancel = "cancel"
    case supersede = "supersede"
    case lockChange = "lockChange"
    case start = "start"
    case pause = "pause"
    case resume = "resume"
    case finalize = "finalize"
    case correct = "correct"
}

enum PlanningTrustProposalMode: String, Codable, Sendable {
    case initial = "initial"
    case adaptive = "adaptive"
}

struct PlanningTrustReplanEvidence: Codable, Equatable, Sendable {
    let levelRaw: Int
    let reasonCodes: [String]

    init(level: ReplanNeedLevel, reasons: [ReplanNeedReason]) {
        levelRaw = level.rawValue
        reasonCodes = reasons.map(\.canonicalOrderKey).sorted()
    }
}

struct PlanningTrustIntentPolicy: Codable, Equatable, Hashable, Sendable {
    let strengthRaw: String
    let roleRaw: String
    let horizonRaw: String
    let horizonEnd: Date?
    let targetModeRaw: String
    let targetUnitRaw: String?
    let minimumValue: Int?
    let desiredValue: Int?

    init(_ policy: CommitmentPolicy) {
        strengthRaw = policy.strength.rawValue
        roleRaw = policy.role.rawValue
        switch policy.horizon {
        case .daily:
            horizonRaw = "daily"
            horizonEnd = nil
        case .weekly:
            horizonRaw = "weekly"
            horizonEnd = nil
        case .until(let date):
            horizonRaw = "until"
            horizonEnd = date
        }
        switch policy.allocationTarget {
        case .none:
            targetModeRaw = "none"
            targetUnitRaw = nil
            minimumValue = nil
            desiredValue = nil
        case .desired(let value):
            targetModeRaw = "desired"
            let amount = Self.amount(value)
            targetUnitRaw = amount.unit
            minimumValue = nil
            desiredValue = amount.value
        case .band(let band):
            targetModeRaw = "band"
            let minimum = Self.amount(band.minimum)
            let desired = Self.amount(band.desired)
            targetUnitRaw = minimum.unit
            minimumValue = minimum.value
            desiredValue = desired.value
        }
    }

    private static func amount(_ amount: TargetAmount) -> (unit: String, value: Int) {
        switch amount {
        case .duration(let duration): ("duration", duration.minutes)
        case .occurrences(let count): ("occurrences", count.value)
        }
    }
}

struct PlanningTrustIntentMutation: Codable, Equatable, Hashable, Sendable {
    let operation: PlanningTrustMutationOperation
    let source: PlanningTrustSourceIdentity
    let scopeRaw: String
    let effectiveStart: Date?
    let effectiveEnd: Date?
    let beforePolicy: PlanningTrustIntentPolicy?
    let afterPolicy: PlanningTrustIntentPolicy?
}

struct PlanningTrustIntentBatchPayload: Codable, Equatable, Sendable {
    static let version = "phase8a.intent-batch.v1"
    let originRaw: String
    let batchFingerprint: String
    let mutations: [PlanningTrustIntentMutation]

    init(originRaw: String, batchFingerprint: String, mutations: [PlanningTrustIntentMutation]) {
        self.originRaw = originRaw
        self.batchFingerprint = batchFingerprint
        self.mutations = mutations.sorted {
            let lhs = "\($0.source.kind.rawValue)|\($0.source.id.uuidString)|\($0.scopeRaw)|\($0.effectiveStart?.timeIntervalSince1970 ?? 0)"
            let rhs = "\($1.source.kind.rawValue)|\($1.source.id.uuidString)|\($1.scopeRaw)|\($1.effectiveStart?.timeIntervalSince1970 ?? 0)"
            return lhs < rhs
        }
    }
}

struct PlanningTrustCreatedScheduleItem: Codable, Equatable, Hashable, Sendable {
    let blockID: UUID
    let source: PlanningTrustSourceIdentity
    let blockKindRaw: String
    let interval: PlanningTrustInterval
    let plannedMinutes: Int?
}

struct PlanningTrustMovedScheduleItem: Codable, Equatable, Hashable, Sendable {
    let blockID: UUID
    let successorBlockID: UUID?
    let source: PlanningTrustSourceIdentity?
    let blockKindRaw: String
    let before: PlanningTrustInterval
    let after: PlanningTrustInterval
    let changeCostRaw: String?
}

struct PlanningTrustBoundedScopeIdentity: Codable, Equatable, Hashable, Sendable {
    let source: PlanningTrustSourceIdentity
    let start: Date
    let end: Date

    init(source: PlanningTrustSourceIdentity, start: Date, end: Date) {
        self.source = source
        self.start = start
        self.end = end
    }
}

enum PlanningTrustCancellationReason: String, Codable, Equatable, Hashable, Sendable {
    case routinePeriodTargetOverride
    /// The bounded scope is the occurrence's Monday-first week (2026-11-08).
    case noLegalPlacement

    init(_ reason: ExistingBlockCancellationReason) {
        switch reason {
        case .routinePeriodTargetOverride: self = .routinePeriodTargetOverride
        case .noLegalPlacement: self = .noLegalPlacement
        }
    }
}

struct PlanningTrustCancelledScheduleItem: Codable, Equatable, Hashable, Sendable {
    let blockID: UUID
    let source: PlanningTrustSourceIdentity
    let sourceKindRaw: String
    let before: PlanningTrustInterval
    let beforePlanStateRaw: String
    let afterPlanStateRaw: String
    let boundedScope: PlanningTrustBoundedScopeIdentity
    let reason: PlanningTrustCancellationReason
}

struct PlanningTrustScheduleProposalPayload: Codable, Equatable, Sendable {
    static let version = "phase8a.schedule-proposal.v1"
    static let v2Version = "phase8a.schedule-proposal.v2"
    let proposalID: String
    let proposalFingerprint: String
    let mode: PlanningTrustProposalMode
    let created: [PlanningTrustCreatedScheduleItem]
    let moved: [PlanningTrustMovedScheduleItem]
    let cancelled: [PlanningTrustCancelledScheduleItem]?
    let planningReasonCodes: [String]
    let tradeoffCodes: [String]
    let adaptiveEvidence: PlanningTrustReplanEvidence?

    init(
        proposalID: String,
        proposalFingerprint: String,
        mode: PlanningTrustProposalMode,
        created: [PlanningTrustCreatedScheduleItem],
        moved: [PlanningTrustMovedScheduleItem],
        cancelled: [PlanningTrustCancelledScheduleItem]? = nil,
        planningReasonCodes: [String],
        tradeoffCodes: [String],
        adaptiveEvidence: PlanningTrustReplanEvidence?
    ) {
        self.proposalID = proposalID
        self.proposalFingerprint = proposalFingerprint
        self.mode = mode
        self.created = created.sorted { $0.blockID.uuidString < $1.blockID.uuidString }
        self.moved = moved.sorted { $0.blockID.uuidString < $1.blockID.uuidString }
        self.cancelled = cancelled.flatMap { values in
            let sorted = values.sorted { $0.blockID.uuidString < $1.blockID.uuidString }
            return sorted.isEmpty ? nil : sorted
        }
        self.planningReasonCodes = Array(Set(planningReasonCodes)).sorted()
        self.tradeoffCodes = Array(Set(tradeoffCodes)).sorted()
        self.adaptiveEvidence = adaptiveEvidence
    }

    var payloadVersion: String {
        cancelled?.isEmpty == false ? Self.v2Version : Self.version
    }

    var hasValidCancellationSemantics: Bool {
        guard let cancelled, !cancelled.isEmpty,
              Set(cancelled.map(\.blockID)).count == cancelled.count,
              cancelled.map(\.blockID) == cancelled.map(\.blockID).sorted(by: {
                  $0.uuidString < $1.uuidString
              }) else {
            return false
        }
        let cancelledIDs = Set(cancelled.map(\.blockID))
        guard cancelledIDs.isDisjoint(with: Set(created.map(\.blockID))),
              cancelledIDs.isDisjoint(with: Set(moved.map(\.blockID))) else {
            return false
        }
        return cancelled.allSatisfy { value in
            value.source.kind == .routine
                && value.boundedScope.source == value.source
                && value.sourceKindRaw == ScheduledBlockKind.routineOccurrence.rawValue
                && value.beforePlanStateRaw == ScheduledPlanState.planned.rawValue
                && value.afterPlanStateRaw == ScheduledPlanState.cancelled.rawValue
                && value.boundedScope.start < value.boundedScope.end
                && value.before.start < value.before.end
                && value.boundedScope.start <= value.before.start
                && value.before.end <= value.boundedScope.end
        }
    }
}

struct PlanningTrustManualScheduleMutation: Codable, Equatable, Hashable, Sendable {
    let operation: PlanningTrustMutationOperation
    let blockID: UUID
    let successorBlockID: UUID?
    let source: PlanningTrustSourceIdentity?
    let blockKindRaw: String
    let beforeInterval: PlanningTrustInterval?
    let afterInterval: PlanningTrustInterval?
    let beforeLocked: Bool?
    let afterLocked: Bool?
    let semanticFieldCodes: [String]
}

struct PlanningTrustManualSchedulePayload: Codable, Equatable, Sendable {
    static let version = "phase8a.manual-schedule.v1"
    let mutations: [PlanningTrustManualScheduleMutation]

    init(mutations: [PlanningTrustManualScheduleMutation]) {
        self.mutations = mutations.map { value in
            PlanningTrustManualScheduleMutation(
                operation: value.operation,
                blockID: value.blockID,
                successorBlockID: value.successorBlockID,
                source: value.source,
                blockKindRaw: value.blockKindRaw,
                beforeInterval: value.beforeInterval,
                afterInterval: value.afterInterval,
                beforeLocked: value.beforeLocked,
                afterLocked: value.afterLocked,
                semanticFieldCodes: Array(Set(value.semanticFieldCodes)).sorted()
            )
        }.sorted {
            if $0.blockID != $1.blockID { return $0.blockID.uuidString < $1.blockID.uuidString }
            return $0.operation.rawValue < $1.operation.rawValue
        }
    }
}

struct PlanningTrustPlanningSourceMutation: Codable, Equatable, Hashable, Sendable {
    let operation: PlanningTrustMutationOperation
    let source: PlanningTrustSourceIdentity
    let deltas: [PlanningTrustFieldDelta]
}

struct PlanningTrustPlanningSourcePayload: Codable, Equatable, Sendable {
    static let version = "phase8a.planning-source.v1"
    let mutations: [PlanningTrustPlanningSourceMutation]

    init(mutations: [PlanningTrustPlanningSourceMutation]) {
        self.mutations = mutations.map { value in
            PlanningTrustPlanningSourceMutation(
                operation: value.operation,
                source: value.source,
                deltas: value.deltas.sorted { $0.field.rawValue < $1.field.rawValue }
            )
        }.sorted {
            if $0.source.kind != $1.source.kind {
                return $0.source.kind.rawValue < $1.source.kind.rawValue
            }
            return $0.source.id.uuidString < $1.source.id.uuidString
        }
    }
}

struct PlanningTrustExecutionSessionPayload: Codable, Equatable, Sendable {
    static let version = "phase8a.execution-session.v1"
    let operation: PlanningTrustMutationOperation
    let sessionID: UUID
    let recordID: UUID
    let blockID: UUID?
    let source: PlanningTrustSourceIdentity?
    let beforeStart: Date?
    let beforeEnd: Date?
    let afterStart: Date?
    let afterEnd: Date?
    let observedDurationSeconds: Int
}

struct PlanningTrustExecutionOutcomePayload: Codable, Equatable, Sendable {
    static let version = "phase8a.execution-outcome.v1"
    /// The state after a record is taken back (`operation` clear): the block has none.
    static let noRecordStateRaw = "noRecord"
    let operation: PlanningTrustMutationOperation
    let recordID: UUID
    let blockID: UUID?
    let source: PlanningTrustSourceIdentity?
    let originRaw: String
    let beforeEvidenceRaw: String?
    let beforeStateRaw: String?
    let afterStateRaw: String
    let beforeStart: Date?
    let beforeEnd: Date?
    let beforeDurationSeconds: Int?
    let afterEvidenceRaw: String
    let afterStart: Date?
    let afterEnd: Date?
    let afterDurationSeconds: Int?
    let confirmationFingerprint: String?
    let observationFingerprint: String?
}

struct PlanningTrustDurationCalibrationPayload: Codable, Equatable, Sendable {
    static let version = "phase8a.duration-calibration.v1"
    let source: PlanningTrustSourceIdentity
    let oldMinutes: Int
    let newMinutes: Int
    let suggestionID: String
    let reviewRevision: String
    let evidenceFingerprint: String
    let sourceValueFingerprint: String
    let evidenceCount: Int
    let medianMinutes: Int
    let confidenceRaw: String
}

struct PlanningTrustRestoreCompletedPayload: Codable, Equatable, Sendable {
    static let version = "phase8b.restore-completed.v1"

    let operationID: UUID
    let backupID: UUID
    let backupPackageRootDigest: String
    let previousOperationalRealityDigest: String
    let restoredBaseContentRootDigest: String
    let restoredPlanningSemanticDigest: String
    let baseTrustLedgerDigest: String
    let preservationArtifactID: UUID
    let sourceSchemaVersion: String
    let modelCountsBefore: [BackupModelCount]
    let modelCountsAfter: [BackupModelCount]

    init(
        operationID: UUID,
        backupID: UUID,
        backupPackageRootDigest: String,
        previousOperationalRealityDigest: String,
        restoredBaseContentRootDigest: String,
        restoredPlanningSemanticDigest: String,
        baseTrustLedgerDigest: String,
        preservationArtifactID: UUID,
        sourceSchemaVersion: String,
        modelCountsBefore: [BackupModelKind: Int],
        modelCountsAfter: [BackupModelKind: Int]
    ) {
        self.operationID = operationID
        self.backupID = backupID
        self.backupPackageRootDigest = backupPackageRootDigest
        self.previousOperationalRealityDigest = previousOperationalRealityDigest
        self.restoredBaseContentRootDigest = restoredBaseContentRootDigest
        self.restoredPlanningSemanticDigest = restoredPlanningSemanticDigest
        self.baseTrustLedgerDigest = baseTrustLedgerDigest
        self.preservationArtifactID = preservationArtifactID
        self.sourceSchemaVersion = sourceSchemaVersion
        self.modelCountsBefore = BackupModelCount.canonical(modelCountsBefore)
        self.modelCountsAfter = BackupModelCount.canonical(modelCountsAfter)
    }
}

enum PlanningTrustPayload: Equatable, Sendable {
    case intentBatch(PlanningTrustIntentBatchPayload)
    case scheduleProposal(PlanningTrustScheduleProposalPayload)
    case manualSchedule(PlanningTrustManualSchedulePayload)
    case planningSource(PlanningTrustPlanningSourcePayload)
    case executionSession(PlanningTrustExecutionSessionPayload)
    case executionOutcome(PlanningTrustExecutionOutcomePayload)
    case durationCalibration(PlanningTrustDurationCalibrationPayload)
    case restoreCompleted(PlanningTrustRestoreCompletedPayload)

    var eventKind: PlanningTrustEventKind {
        switch self {
        case .intentBatch: .confirmedIntentBatchApplied
        case .scheduleProposal: .scheduleProposalApplied
        case .manualSchedule: .manualScheduleMutationApplied
        case .planningSource: .planningSourceMutationApplied
        case .executionSession: .executionSessionMutationApplied
        case .executionOutcome: .executionOutcomeMutationApplied
        case .durationCalibration: .durationCalibrationApplied
        case .restoreCompleted: .restoreCompleted
        }
    }

    var version: String {
        switch self {
        case .intentBatch: PlanningTrustIntentBatchPayload.version
        case .scheduleProposal(let value): value.payloadVersion
        case .manualSchedule: PlanningTrustManualSchedulePayload.version
        case .planningSource: PlanningTrustPlanningSourcePayload.version
        case .executionSession: PlanningTrustExecutionSessionPayload.version
        case .executionOutcome: PlanningTrustExecutionOutcomePayload.version
        case .durationCalibration: PlanningTrustDurationCalibrationPayload.version
        case .restoreCompleted: PlanningTrustRestoreCompletedPayload.version
        }
    }
}

struct PlanningTrustRevisionBinding: Equatable, Sendable {
    let scope: PlanningRevisionScope
    let before: PlanningRevision
    let after: PlanningRevision

    init(scope: PlanningRevisionScope, before: PlanningRevision, after: PlanningRevision) throws {
        guard before != after else { throw PlanningTrustLedgerError.invalidRevisionBinding }
        self.scope = scope
        self.before = before
        self.after = after
    }
}

struct PlanningTrustEventDraft: Equatable, Sendable {
    let payload: PlanningTrustPayload
    let consentBoundary: PlanningTrustConsentBoundary?
    let occurredAt: Date
    let revisionBinding: PlanningTrustRevisionBinding?
    let correlationKind: PlanningTrustCorrelationKind?
    let correlationID: String?

    init(
        payload: PlanningTrustPayload,
        consentBoundary: PlanningTrustConsentBoundary?,
        occurredAt: Date,
        revisionBinding: PlanningTrustRevisionBinding? = nil,
        correlationKind: PlanningTrustCorrelationKind? = nil,
        correlationID: String? = nil
    ) {
        self.payload = payload
        self.consentBoundary = consentBoundary
        self.occurredAt = occurredAt
        self.revisionBinding = revisionBinding
        self.correlationKind = correlationKind
        self.correlationID = correlationID
    }
}

enum PlanningTrustLedgerError: Error, Equatable, Sendable {
    case invalidRevisionBinding
    case invalidRevisionMetadata
    case unsupportedEventKind
    case unsupportedPayloadVersion
    case malformedPayload
    case payloadFingerprintMismatch
    case inconsistentLedgerEpoch
    case duplicateOrdinal
    case ordinalOverflow
    case persistenceFailure
}
