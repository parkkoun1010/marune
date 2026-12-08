#if DEBUG
import Foundation
import SwiftUI

enum Phase8BDataSafetyFixture {
    static func makeBootstrapRecoveryView() -> some View {
        PersistenceBootstrapRecoveryView(report: BootstrapIntegrityReport(
            level: .blocking,
            issues: [BootstrapIntegrityIssue(code: "fixture.active-pointer-invalid")]
        ))
    }

    @MainActor
    static func makeView() -> some View {
        let persistence = try! PersistenceController.preview()
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-phase8bDataSafetySafeMode") {
            persistence.operationalGate.installIntegrityReport(report(level: .blocking))
        } else if arguments.contains("-phase8bDataSafetyWarning") {
            persistence.operationalGate.installIntegrityReport(report(level: .warning))
        } else if arguments.contains("-phase8bDataSafetyBootstrapRecovery") {
            persistence.operationalGate.installBootstrapRecovery(BootstrapIntegrityReport(
                level: .blocking,
                issues: [BootstrapIntegrityIssue(code: "fixture.active-pointer-invalid")]
            ))
        } else if arguments.contains("-phase8bDataSafetyPrepared") {
            persistence.operationalGate.beginMaintenance(summary: PendingRestoreSummary(
                operationID: uuid(90),
                backupCreatedAt: MaruneBackupCodec.exactDate(now),
                candidateGenerationID: uuid(91)
            ))
        }

        let notice: RestoreActivationNotice? = if arguments.contains(
            "-phase8bDataSafetyRestoreSuccess"
        ) {
            .succeeded(RestoreActivationSuccessSummary(
                backupCreatedAt: MaruneBackupCodec.exactDate(now),
                modelCounts: BackupModelCount.canonical(
                    Dictionary(uniqueKeysWithValues: BackupModelKind.allCases.map { ($0, 1) })
                ),
                integrityLevel: .healthy,
                previousGenerationRetained: true
            ))
        } else if arguments.contains("-phase8bDataSafetyRestoreFailure") {
            .rolledBackToPreviousGeneration
        } else {
            nil
        }

        let candidate: RestoreCandidate? = if arguments.contains(
            "-phase8bDataSafetyEligibleCandidate"
        ) {
            restoreCandidate(eligibility: .eligible)
        } else if arguments.contains("-phase8bDataSafetyIneligibleCandidate") {
            restoreCandidate(eligibility: .ineligible(reasonCodes: [.openExecutionSession]))
        } else {
            nil
        }

        let message = arguments.contains("-phase8bDataSafetyStale")
            ? "백업을 검토한 뒤 데이터가 바뀌었어요. 다시 검토해 주세요."
            : (arguments.contains("-phase8bDataSafetyBlockedWrite")
                ? "지금은 데이터를 바꿀 수 없어요."
                : nil)

        return NavigationStack {
            DataSafetyView(
                store: persistence.planningOwner,
                gate: persistence.operationalGate,
                bootstrap: nil,
                activeGeneration: nil,
                restoreActivationNotice: notice,
                initialRestoreCandidate: candidate,
                initialMessage: message
            )
        }
        .modelContainer(persistence.container)
    }

    private static let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private static func report(
        level: OperationalIntegrityLevel
    ) -> OperationalIntegrityReport {
        OperationalIntegrityReport(
            generatedAsOf: now,
            generationID: nil,
            operationalRealityDigest: "fixture-operational-reality",
            reportFingerprint: "fixture-\(level.rawValue)-report",
            level: level,
            issues: [OperationalIntegrityIssue(
                code: level == .blocking
                    ? "fixture.relationship.missing"
                    : "fixture.trust.payload-warning",
                severity: level == .blocking ? .blocking : .warning,
                modelKind: level == .blocking ? .workItem : .planningTrustEvent,
                stableID: nil
            )],
            modelCounts: Dictionary(
                uniqueKeysWithValues: BackupModelKind.allCases.map { ($0, 0) }
            )
        )
    }

    private static func restoreCandidate(
        eligibility: RestoreEligibility
    ) -> RestoreCandidate {
        let manifests = BackupModelKind.allCases.map {
            BackupModelFileManifest(
                modelKind: $0,
                path: "records/\($0.fileName)",
                recordVersion: $0.recordVersion,
                recordCount: $0 == .scheduledBlock ? 3 : 1,
                fileDigest: "fixture-file-digest",
                recordSetDigest: "fixture-record-set-digest"
            )
        }
        let manifest = MaruneBackupManifest(
            formatVersion: MaruneBackupManifest.currentFormatVersion,
            backupID: uuid(40),
            createdAt: MaruneBackupCodec.exactDate(now),
            sourceAppVersion: "fixture",
            sourceBuild: "1",
            sourceSchemaVersion: OperationalRealitySnapshot.schemaVersion,
            purpose: .portableBackup,
            restoreEligibility: eligibility,
            modelFiles: manifests,
            packageRootDigest: "fixture-package-root",
            contentRootDigest: "fixture-content-root",
            planningSemanticDigest: "fixture-planning-semantic",
            trustLedgerDigest: "fixture-trust-ledger",
            planningVerificationSamples: [],
            integritySummary: BackupIntegritySummary(level: .healthy, issueCodes: [])
        )
        return RestoreCandidate(
            candidateID: uuid(41),
            privatePackageURL: URL(fileURLWithPath: "/private/fixture/candidate.marunebackup"),
            manifest: manifest,
            modelCounts: Dictionary(uniqueKeysWithValues: manifests.map {
                ($0.modelKind, $0.recordCount)
            }),
            contentRootDigest: manifest.contentRootDigest,
            planningSemanticDigest: manifest.planningSemanticDigest,
            trustLedgerDigest: manifest.trustLedgerDigest,
            warnings: [],
            restoreEligibility: eligibility,
            candidateGenerationID: uuid(42),
            candidateSealFingerprint: "fixture-seal",
            stagingStoreURL: URL(fileURLWithPath: "/private/fixture/Marune.store")
        )
    }

    private static func uuid(_ suffix: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", suffix))!
    }
}
#endif
