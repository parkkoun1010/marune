import Foundation

enum BackupModelKind: String, CaseIterable, Codable, Hashable, Sendable {
    case lifeArea = "life-area"
    case activityCategory = "activity-category"
    case project = "project"
    case workItem = "work-item"
    case routine = "routine"
    case scheduledBlock = "scheduled-block"
    case projectWorkBlock = "project-work-block"
    case routineOccurrence = "routine-occurrence"
    case executionRecord = "execution-record"
    case executionSession = "execution-session"
    case externalEventLink = "external-event-link"
    case confirmedPlanningIntent = "confirmed-planning-intent"
    case planningTrustEvent = "planning-trust-event"
    case recurringTimePattern = "recurring-time-pattern"
    case importOrigin = "import-origin"
    case weekTarget = "week-target"

    /// The two tables V11 added: the import origins (2026-12-01) and the week targets (U1, 2026-12-05).
    /// A store, snapshot, or backup of an earlier schema has none of them: no record, no file, and no
    /// place in a digest.
    static let addedInV11: [BackupModelKind] = [.importOrigin, .weekTarget]

    /// The kinds a store of `schemaVersion` holds, in declaration order, which the digests and the
    /// backup files follow, so that a backup an older build wrote is read as it wrote it.
    static func kinds(inSchemaVersion schemaVersion: String) -> [BackupModelKind] {
        let beforeV11: [StoreGenerationSchemaVersion] = [.v5, .v6, .v7, .v8, .v9, .v10]
        guard beforeV11.map(\.rawValue).contains(schemaVersion) else { return allCases }
        return allCases.filter { !addedInV11.contains($0) }
    }

    var fileName: String {
        switch self {
        case .lifeArea: "life-areas.jsonl"
        case .activityCategory: "activity-categories.jsonl"
        case .project: "projects.jsonl"
        case .workItem: "work-items.jsonl"
        case .routine: "routines.jsonl"
        case .scheduledBlock: "scheduled-blocks.jsonl"
        case .projectWorkBlock: "project-work-blocks.jsonl"
        case .routineOccurrence: "routine-occurrences.jsonl"
        case .executionRecord: "execution-records.jsonl"
        case .executionSession: "execution-sessions.jsonl"
        case .externalEventLink: "external-event-links.jsonl"
        case .confirmedPlanningIntent: "confirmed-planning-intents.jsonl"
        case .planningTrustEvent: "planning-trust-events.jsonl"
        case .recurringTimePattern: "recurring-time-patterns.jsonl"
        case .importOrigin: "import-origins.jsonl"
        case .weekTarget: "week-targets.jsonl"
        }
    }

    var recordVersion: String { "\(rawValue).v1" }

    var acceptedRecordVersions: Set<String> { [recordVersion] }
}

enum ExactBackupValue: Codable, Equatable, Hashable, Sendable {
    case null
    case string(String)
    case integer(String)
    case boolean(Bool)
    case uuid(String)
    case exactDate(String)
    case exactDouble(String)
    case data(String)

    static func uuid(_ value: UUID?) -> Self {
        value.map { .uuid($0.uuidString.lowercased()) } ?? .null
    }

    static func date(_ value: Date?) -> Self {
        value.map {
            .exactDate(String(format: "%016llx", $0.timeIntervalSinceReferenceDate.bitPattern))
        } ?? .null
    }

    static func double(_ value: Double?) -> Self {
        value.map { .exactDouble(String(format: "%016llx", $0.bitPattern)) } ?? .null
    }

    static func int(_ value: Int?) -> Self {
        value.map { .integer(String($0)) } ?? .null
    }

    static func int64(_ value: Int64?) -> Self {
        value.map { .integer(String($0)) } ?? .null
    }

    static func string(_ value: String?) -> Self {
        value.map(Self.string) ?? .null
    }

    static func data(_ value: Data?) -> Self {
        value.map { .data($0.base64EncodedString()) } ?? .null
    }

    var uuidValue: UUID? {
        guard case .uuid(let raw) = self else { return nil }
        return UUID(uuidString: raw)
    }

    var stringValue: String? {
        guard case .string(let value) = self else { return nil }
        return value
    }

    var integerValue: Int? {
        guard case .integer(let raw) = self else { return nil }
        return Int(raw)
    }

    var int64Value: Int64? {
        guard case .integer(let raw) = self else { return nil }
        return Int64(raw)
    }

    var boolValue: Bool? {
        guard case .boolean(let value) = self else { return nil }
        return value
    }

    var dateValue: Date? {
        guard case .exactDate(let raw) = self,
              let bits = UInt64(raw, radix: 16) else { return nil }
        return Date(timeIntervalSinceReferenceDate: Double(bitPattern: bits))
    }

    var doubleValue: Double? {
        guard case .exactDouble(let raw) = self,
              let bits = UInt64(raw, radix: 16) else { return nil }
        return Double(bitPattern: bits)
    }

    var dataValue: Data? {
        guard case .data(let value) = self else { return nil }
        return Data(base64Encoded: value)
    }

    var isNull: Bool {
        if case .null = self { return true }
        return false
    }
}

struct OperationalBackupRecord: Codable, Equatable, Sendable {
    let recordVersion: String
    let modelKind: BackupModelKind
    let stableID: String
    let payload: [String: ExactBackupValue]

    init(modelKind: BackupModelKind, id: UUID, payload: [String: ExactBackupValue]) {
        recordVersion = modelKind.recordVersion
        self.modelKind = modelKind
        stableID = id.uuidString.lowercased()
        self.payload = payload
    }

    var id: UUID? { UUID(uuidString: stableID) }
}

struct OperationalRealitySnapshot: Equatable, Sendable {
    static let schemaVersion = StoreGenerationSchemaVersion.v11.rawValue
    /// Backups restore from these. V6, V7, V8, V9, and V10 records are brought to the V11 shape by
    /// `OperationalSnapshotTranslation`; V5 and older stay refused, and so does V11 as builds before U1
    /// wrote it.
    static let restorableSchemaVersions: Set<String> = [
        "MaruneSchemaV6", "MaruneSchemaV7", "MaruneSchemaV8", "MaruneSchemaV9", "MaruneSchemaV10",
        schemaVersion,
    ]

    let capturedAt: Date
    let sourceSchemaVersion: String
    let recordsByModel: [BackupModelKind: [OperationalBackupRecord]]

    init(
        capturedAt: Date,
        sourceSchemaVersion: String = Self.schemaVersion,
        recordsByModel: [BackupModelKind: [OperationalBackupRecord]]
    ) {
        self.capturedAt = capturedAt
        self.sourceSchemaVersion = sourceSchemaVersion
        self.recordsByModel = Dictionary(uniqueKeysWithValues: BackupModelKind.allCases.map { kind in
            let records = (recordsByModel[kind] ?? []).sorted { $0.stableID < $1.stableID }
            return (kind, records)
        })
    }

    func records(_ kind: BackupModelKind) -> [OperationalBackupRecord] {
        recordsByModel[kind] ?? []
    }

    var modelCounts: [BackupModelKind: Int] {
        Dictionary(uniqueKeysWithValues: BackupModelKind.allCases.map { ($0, records($0).count) })
    }
}

enum BackupPurpose: String, Codable, Sendable {
    case internalSafetyCheckpoint
    case portableBackup
    case recoveryCapture
}

enum RestoreIneligibilityReason: String, Codable, Hashable, Sendable {
    case openExecutionSession
    case blockingIntegrity
    case recoveryCapture
    case unsupportedFormat
    case unsupportedSchema
}

enum RestoreEligibility: Codable, Equatable, Sendable {
    case eligible
    case ineligible(reasonCodes: [RestoreIneligibilityReason])

    var isEligible: Bool {
        if case .eligible = self { return true }
        return false
    }
}

struct BackupModelFileManifest: Codable, Equatable, Sendable {
    let modelKind: BackupModelKind
    let path: String
    let recordVersion: String
    let recordCount: Int
    let fileDigest: String
    let recordSetDigest: String
}

struct BackupIntegritySummary: Codable, Equatable, Sendable {
    let level: OperationalIntegrityLevel
    let issueCodes: [String]
}

struct ScopedPlanningRevisionSample: Codable, Equatable, Sendable {
    let scopeVersion: String
    let scopeData: Data
    let planningRevision: String
}

struct MaruneBackupManifest: Codable, Equatable, Sendable {
    static let currentFormatVersion = "marune-backup-v1"

    let formatVersion: String
    let backupID: UUID
    let createdAt: String
    let sourceAppVersion: String
    let sourceBuild: String
    let sourceSchemaVersion: String
    let purpose: BackupPurpose
    let restoreEligibility: RestoreEligibility
    let modelFiles: [BackupModelFileManifest]
    let packageRootDigest: String
    let contentRootDigest: String
    let planningSemanticDigest: String
    let trustLedgerDigest: String
    let planningVerificationSamples: [ScopedPlanningRevisionSample]
    let integritySummary: BackupIntegritySummary
}

struct OperationalRealityDigests: Codable, Equatable, Sendable {
    let contentRootDigest: String
    let planningSemanticDigest: String
    let trustLedgerDigest: String
}

struct BackupModelCount: Codable, Equatable, Hashable, Sendable {
    let modelKind: BackupModelKind
    let count: Int

    static func canonical(_ values: [BackupModelKind: Int]) -> [Self] {
        BackupModelKind.allCases.sorted { $0.rawValue < $1.rawValue }.map {
            Self(modelKind: $0, count: values[$0, default: 0])
        }
    }

    static func dictionary(_ values: [Self]) -> [BackupModelKind: Int] {
        Dictionary(uniqueKeysWithValues: values.map { ($0.modelKind, $0.count) })
    }
}

struct RestoreCandidate: Equatable, Sendable {
    let candidateID: UUID
    let privatePackageURL: URL
    let manifest: MaruneBackupManifest
    let modelCounts: [BackupModelKind: Int]
    let contentRootDigest: String
    let planningSemanticDigest: String
    let trustLedgerDigest: String
    let warnings: [OperationalIntegrityIssue]
    let restoreEligibility: RestoreEligibility
    let candidateGenerationID: UUID
    let candidateSealFingerprint: String
    let stagingStoreURL: URL

    var fingerprint: String {
        MaruneBackupCodec.digest(Data([
            manifest.backupID.uuidString.lowercased(),
            manifest.packageRootDigest,
            contentRootDigest,
            planningSemanticDigest,
            trustLedgerDigest,
        ].joined(separator: "\u{1f}").utf8))
    }
}

struct RestoreApproval: Equatable, Sendable {
    let operationID: UUID
    let backupID: UUID
    let restoreCandidateFingerprint: String
    let packageRootDigest: String
    let candidateGenerationID: UUID
    let currentOperationalRealityDigest: String
    let approvedAt: Date
}

enum StoreLocationKind: String, Codable, Sendable {
    case legacyDefault
    case managedGeneration
}

enum StoreGenerationOrigin: String, Codable, Sendable {
    case legacyAdoption
    case freshInstall
    case restoredBackup
    case schemaMigration
}

struct StoreGenerationDescriptor: Codable, Equatable, Sendable {
    static let version = "store-generation-v1"

    let version: String
    let generationID: UUID
    let locationKind: StoreLocationKind
    let relativeStorePath: String?
    let createdAt: String
    let origin: StoreGenerationOrigin
}

struct StoreGenerationSeal: Codable, Equatable, Sendable {
    static let version = "store-generation-seal-v1"

    let version: String
    let generationID: UUID
    let origin: StoreGenerationOrigin
    let createdAt: String
    let backupID: UUID
    let backupPackageRootDigest: String
    let importedBaseContentDigest: String
    let importedPlanningSemanticDigest: String
    let importedTrustLedgerDigest: String
    let modelCounts: [BackupModelCount]
    /// Durable schema evidence for generations produced by schema-aware code.
    /// Legacy V5 seals decode this absent field as nil and retain their original
    /// canonical fingerprint representation.
    let schemaVersion: StoreGenerationSchemaVersion?
    let sealFingerprint: String
}

struct ActiveStorePointer: Codable, Equatable, Sendable {
    static let version = "active-store-v1"

    let version: String
    let activeGeneration: StoreGenerationDescriptor
    let pointerFingerprint: String
}

struct RestorePreservationArtifact: Codable, Equatable, Sendable {
    let backupID: UUID
    let relativePackagePath: String
    let packageRootDigest: String
}

enum PendingRestoreState: String, Codable, Sendable {
    case candidateValidated
    case preservationCaptured
    case readyForActivation
    case candidatePrepared
    case pointerCommitted
    case activationCommitted
    case activationRolledBack
}

struct PendingRestoreJournal: Codable, Equatable, Sendable {
    static let version = "pending-restore-v1"

    let version: String
    let operationID: UUID
    let previousGeneration: StoreGenerationDescriptor
    let previousPointerFingerprint: String
    let candidateGeneration: StoreGenerationDescriptor
    let candidateSealFingerprint: String
    let backupID: UUID
    let backupCreatedAt: String
    let restoreCandidateFingerprint: String
    let backupPackageRootDigest: String
    let approvedCurrentOperationalRealityDigest: String
    let preservationArtifact: RestorePreservationArtifact
    let state: PendingRestoreState
    let approvedAt: String
    let candidatePreparedDigest: String?
    let restoreEventFingerprint: String?
    let journalFingerprint: String
}

struct RestoreActivationSuccessSummary: Equatable, Sendable {
    let backupCreatedAt: String
    let modelCounts: [BackupModelCount]
    let integrityLevel: OperationalIntegrityLevel
    let previousGenerationRetained: Bool
}

enum RestoreActivationNotice: Equatable, Sendable {
    case succeeded(RestoreActivationSuccessSummary)
    case rolledBackToPreviousGeneration
}

enum PersistenceBootstrapOutcome: Equatable, Sendable {
    case active(StoreGenerationDescriptor, notice: RestoreActivationNotice?)
    case recoveryRequired(BootstrapIntegrityReport)
}

enum OperationalIntegrityLevel: String, Codable, Comparable, Sendable {
    case healthy
    case warning
    case blocking

    static func < (lhs: Self, rhs: Self) -> Bool {
        let order: [Self] = [.healthy, .warning, .blocking]
        return order.firstIndex(of: lhs)! < order.firstIndex(of: rhs)!
    }
}

struct OperationalIntegrityIssue: Codable, Equatable, Hashable, Sendable {
    enum Severity: String, Codable, Sendable { case warning, blocking }

    let code: String
    let severity: Severity
    let modelKind: BackupModelKind?
    let stableID: String?
}

struct OperationalIntegrityReport: Codable, Equatable, Sendable {
    let generatedAsOf: Date
    let generationID: UUID?
    let operationalRealityDigest: String
    let reportFingerprint: String
    let level: OperationalIntegrityLevel
    let issues: [OperationalIntegrityIssue]
    let modelCounts: [BackupModelKind: Int]
}

struct BootstrapIntegrityIssue: Codable, Equatable, Hashable, Sendable {
    let code: String
}

struct BootstrapIntegrityReport: Codable, Equatable, Sendable {
    let level: OperationalIntegrityLevel
    let issues: [BootstrapIntegrityIssue]
}

struct PendingRestoreSummary: Codable, Equatable, Sendable {
    let operationID: UUID
    let backupCreatedAt: String
    let candidateGenerationID: UUID
}

enum OperationalMode: Equatable, Sendable {
    case normal
    case warning(OperationalIntegrityReport)
    case safeMode(OperationalIntegrityReport)
    case restorePrepared(PendingRestoreSummary)
    case bootstrapRecovery(BootstrapIntegrityReport)
}

enum OperationalRecoveryError: Error, Equatable, Sendable {
    case writesBlocked
    case snapshotHasPendingChanges
    case unsupportedFormat
    case unsupportedSchema
    case missingRequiredFile(String)
    case malformedManifest
    case malformedRecord(String)
    case duplicateStableID(BackupModelKind, String)
    case digestMismatch(String)
    case candidateIneligible
    case candidateMismatch
    case staleApproval
    case ongoingExecution
    case invalidRelationship(String)
    case integrityBlocking
    case bootstrapRecoveryRequired
    case fileOperationFailed
    case persistenceFailure
}

struct PersistenceBootstrapFailure: Error, Equatable, Sendable {
    let report: BootstrapIntegrityReport
}
