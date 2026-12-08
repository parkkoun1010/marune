import Foundation

struct RestorePreparationCoordinator: @unchecked Sendable {
    let store: ScheduleStoreActor
    let gate: OperationalRealityGate
    let bootstrap: StoreGenerationBootstrap
    let activeGeneration: StoreGenerationDescriptor
    let backupService: MaruneBackupService

    init(
        store: ScheduleStoreActor,
        gate: OperationalRealityGate,
        bootstrap: StoreGenerationBootstrap,
        activeGeneration: StoreGenerationDescriptor
    ) {
        self.store = store
        self.gate = gate
        self.bootstrap = bootstrap
        self.activeGeneration = activeGeneration
        backupService = MaruneBackupService(fileManager: bootstrap.fileManager)
    }

    func makeApproval(
        candidate: RestoreCandidate,
        currentSnapshot: OperationalRealitySnapshot,
        at date: Date = Date(),
        operationID: UUID = UUID()
    ) throws -> RestoreApproval {
        RestoreApproval(
            operationID: operationID,
            backupID: candidate.manifest.backupID,
            restoreCandidateFingerprint: candidate.fingerprint,
            packageRootDigest: candidate.manifest.packageRootDigest,
            candidateGenerationID: candidate.candidateGenerationID,
            currentOperationalRealityDigest: try MaruneBackupCodec
                .realityDigests(snapshot: currentSnapshot).contentRootDigest,
            approvedAt: date
        )
    }

    func prepare(
        candidate: RestoreCandidate,
        approval: RestoreApproval
    ) async throws -> PendingRestoreSummary {
        guard candidate.restoreEligibility.isEligible,
              approval.backupID == candidate.manifest.backupID,
              approval.restoreCandidateFingerprint == candidate.fingerprint,
              approval.packageRootDigest == candidate.manifest.packageRootDigest,
              approval.candidateGenerationID == candidate.candidateGenerationID else {
            throw OperationalRecoveryError.candidateMismatch
        }
        let summary = PendingRestoreSummary(
            operationID: approval.operationID,
            backupCreatedAt: candidate.manifest.createdAt,
            candidateGenerationID: candidate.candidateGenerationID
        )
        let previousMode = gate.mode
        gate.beginMaintenance(summary: summary)
        do {
            let current = try await store.captureOperationalReality(at: approval.approvedAt)
            guard !current.records(.executionSession).contains(where: {
                $0.payload["endedAt"]?.isNull != false
            }) else { throw OperationalRecoveryError.ongoingExecution }
            let currentDigests = try MaruneBackupCodec.realityDigests(snapshot: current)
            guard currentDigests.contentRootDigest == approval.currentOperationalRealityDigest else {
                throw OperationalRecoveryError.staleApproval
            }
            let report = try OperationalIntegrityEvaluator().evaluate(
                snapshot: current,
                generationID: activeGeneration.generationID,
                asOf: approval.approvedAt
            )
            let preservation = try backupService.createBackup(
                snapshot: current,
                purpose: .internalSafetyCheckpoint,
                integrityReport: report,
                destinationParent: bootstrap.checkpointsRoot,
                appVersion: "0.1.0",
                build: "1"
            )
            let pointer = try bootstrap.readPointer()
            guard pointer.activeGeneration == activeGeneration else {
                throw OperationalRecoveryError.staleApproval
            }
            let seal = try bootstrap.readSeal(candidate.candidateGenerationID)
            guard seal.backupID == candidate.manifest.backupID,
                  seal.backupPackageRootDigest == candidate.manifest.packageRootDigest,
                  seal.sealFingerprint == candidate.candidateSealFingerprint else {
                throw OperationalRecoveryError.candidateMismatch
            }
            let candidateDescriptor = StoreGenerationDescriptor(
                version: StoreGenerationDescriptor.version,
                generationID: candidate.candidateGenerationID,
                locationKind: .managedGeneration,
                relativeStorePath: "generations/\(candidate.candidateGenerationID.uuidString.lowercased())/Marune.store",
                createdAt: MaruneBackupCodec.exactDate(approval.approvedAt),
                origin: .restoredBackup
            )
            let artifact = RestorePreservationArtifact(
                backupID: preservation.manifest.backupID,
                relativePackagePath: "checkpoints/\(preservation.packageURL.lastPathComponent)",
                packageRootDigest: preservation.manifest.packageRootDigest
            )
            let journal = PendingRestoreJournal(
                version: PendingRestoreJournal.version,
                operationID: approval.operationID,
                previousGeneration: activeGeneration,
                previousPointerFingerprint: pointer.pointerFingerprint,
                candidateGeneration: candidateDescriptor,
                candidateSealFingerprint: seal.sealFingerprint,
                backupID: candidate.manifest.backupID,
                backupCreatedAt: candidate.manifest.createdAt,
                restoreCandidateFingerprint: candidate.fingerprint,
                backupPackageRootDigest: candidate.manifest.packageRootDigest,
                approvedCurrentOperationalRealityDigest: currentDigests.contentRootDigest,
                preservationArtifact: artifact,
                state: .readyForActivation,
                approvedAt: MaruneBackupCodec.exactDate(approval.approvedAt),
                candidatePreparedDigest: nil,
                restoreEventFingerprint: nil,
                journalFingerprint: ""
            )
            try bootstrap.writeJournal(journal)
            return summary
        } catch {
            gate.cancelMaintenance(restoring: previousMode)
            throw error
        }
    }

    func cancelPreparedRestore() throws {
        let journal = try bootstrap.readJournal()
        guard journal.state == .readyForActivation else {
            throw OperationalRecoveryError.writesBlocked
        }
        let candidateDirectory = bootstrap.generationDirectory(
            journal.candidateGeneration.generationID
        )
        try bootstrap.fileManager.removeItem(at: bootstrap.pendingJournalURL)
        try? bootstrap.fileManager.removeItem(at: candidateDirectory)
        gate.cancelMaintenance(restoring: .normal)
    }
}
