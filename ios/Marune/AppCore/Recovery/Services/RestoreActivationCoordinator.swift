import Foundation

struct RestoreActivationCoordinator: @unchecked Sendable {
    let bootstrap: StoreGenerationBootstrap

    @MainActor
    func activate(
        journal initial: PendingRestoreJournal
    ) throws -> PersistenceBootstrapOutcome {
        var journal = initial
        do {
            let pointer = try bootstrap.readPointer()
            let pointerIsPrevious = pointer.activeGeneration == journal.previousGeneration
            let pointerIsCandidate = pointer.activeGeneration == journal.candidateGeneration
            guard pointer.pointerFingerprint == (pointerIsPrevious
                    ? journal.previousPointerFingerprint
                    : try bootstrap.pointerFingerprint(journal.candidateGeneration)),
                  pointerIsPrevious || pointerIsCandidate else {
                return .recoveryRequired(report("pointer-journal-contradiction"))
            }

            let preservationURL = bootstrap.persistenceRoot
                .appendingPathComponent(journal.preservationArtifact.relativePackagePath)
            let preservation = try MaruneBackupService(fileManager: bootstrap.fileManager)
                .decodeAndValidatePackage(at: preservationURL)
            guard preservation.manifest.packageRootDigest
                    == journal.preservationArtifact.packageRootDigest,
                  preservation.manifest.contentRootDigest
                    == journal.approvedCurrentOperationalRealityDigest else {
                return .recoveryRequired(report("preservation-artifact-mismatch"))
            }
            if pointerIsPrevious {
                let previousStore = try PersistenceController.temporaryDisk(
                    at: bootstrap.storeURL(journal.previousGeneration)
                )
                let previousSnapshot = try blockingCapture(previousStore.planningOwner)
                let previousDigest = try MaruneBackupCodec.realityDigests(
                    snapshot: previousSnapshot
                ).contentRootDigest
                guard previousDigest == journal.approvedCurrentOperationalRealityDigest else {
                    return .recoveryRequired(report("approved-reality-changed"))
                }
            }

            let seal = try bootstrap.readSeal(journal.candidateGeneration.generationID)
            guard seal.sealFingerprint == journal.candidateSealFingerprint,
                  seal.backupID == journal.backupID,
                  seal.backupPackageRootDigest == journal.backupPackageRootDigest else {
                return .recoveryRequired(report("candidate-seal-mismatch"))
            }
            let candidate = try PersistenceController.temporaryDisk(
                at: bootstrap.storeURL(journal.candidateGeneration)
            )
            let baseSnapshot = try blockingCapture(candidate.planningOwner)
            let baseDigests = try MaruneBackupCodec.realityDigests(snapshot: baseSnapshot)
            let existingRestoreEvent = baseSnapshot.records(.planningTrustEvent).contains {
                $0.payload["correlationKindRaw"]?.stringValue
                    == PlanningTrustCorrelationKind.restoreOperation.rawValue
                    && $0.payload["correlationIDRaw"]?.stringValue
                    == journal.operationID.uuidString
            }
            if !existingRestoreEvent {
                guard baseDigests.contentRootDigest == seal.importedBaseContentDigest,
                      baseDigests.planningSemanticDigest == seal.importedPlanningSemanticDigest,
                      baseDigests.trustLedgerDigest == seal.importedTrustLedgerDigest else {
                    return .recoveryRequired(report("candidate-base-digest-mismatch"))
                }
            }
            let baseReport = try OperationalIntegrityEvaluator().evaluate(
                snapshot: baseSnapshot,
                generationID: journal.candidateGeneration.generationID
            )
            guard baseReport.level != .blocking else {
                return .recoveryRequired(report("candidate-integrity-blocking"))
            }
            let payload = PlanningTrustRestoreCompletedPayload(
                operationID: journal.operationID,
                backupID: journal.backupID,
                backupPackageRootDigest: journal.backupPackageRootDigest,
                previousOperationalRealityDigest: journal.approvedCurrentOperationalRealityDigest,
                restoredBaseContentRootDigest: seal.importedBaseContentDigest,
                restoredPlanningSemanticDigest: seal.importedPlanningSemanticDigest,
                baseTrustLedgerDigest: seal.importedTrustLedgerDigest,
                preservationArtifactID: journal.preservationArtifact.backupID,
                sourceSchemaVersion: OperationalRealitySnapshot.schemaVersion,
                modelCountsBefore: preservation.snapshot.modelCounts,
                modelCountsAfter: BackupModelCount.dictionary(seal.modelCounts)
            )
            let eventFingerprint = try blockingAppend(
                candidate.planningOwner,
                payload: payload,
                occurredAt: exactDate(journal.approvedAt)
            )
            let preparedSnapshot = try blockingCapture(candidate.planningOwner)
            let preparedDigests = try MaruneBackupCodec.realityDigests(snapshot: preparedSnapshot)
            guard preparedDigests.planningSemanticDigest == seal.importedPlanningSemanticDigest,
                  preparedSnapshot.records(.planningTrustEvent).filter({
                      $0.payload["correlationKindRaw"]?.stringValue
                          == PlanningTrustCorrelationKind.restoreOperation.rawValue
                          && $0.payload["correlationIDRaw"]?.stringValue
                          == journal.operationID.uuidString
                  }).count == 1 else {
                return .recoveryRequired(report("restore-event-postcondition"))
            }
            journal = updated(
                journal,
                state: .candidatePrepared,
                candidatePreparedDigest: preparedDigests.contentRootDigest,
                restoreEventFingerprint: eventFingerprint
            )
            try bootstrap.writeJournal(journal)

            if pointerIsPrevious {
                try bootstrap.writePointer(journal.candidateGeneration)
            }
            journal = updated(journal, state: .pointerCommitted)
            try bootstrap.writeJournal(journal)

            let final = try PersistenceController.temporaryDisk(
                at: bootstrap.storeURL(journal.candidateGeneration)
            )
            let finalSnapshot = try blockingCapture(final.planningOwner)
            let finalReport = try OperationalIntegrityEvaluator().evaluate(
                snapshot: finalSnapshot,
                generationID: journal.candidateGeneration.generationID
            )
            guard finalReport.level != .blocking,
                  try MaruneBackupCodec.realityDigests(snapshot: finalSnapshot).contentRootDigest
                    == journal.candidatePreparedDigest else {
                throw OperationalRecoveryError.integrityBlocking
            }
            journal = updated(journal, state: .activationCommitted)
            try bootstrap.writeJournal(journal)
            let notice = RestoreActivationNotice.succeeded(
                RestoreActivationSuccessSummary(
                    backupCreatedAt: journal.backupCreatedAt,
                    modelCounts: seal.modelCounts,
                    integrityLevel: finalReport.level,
                    previousGenerationRetained: true
                )
            )
            try? bootstrap.fileManager.removeItem(at: bootstrap.pendingJournalURL)
            return .active(journal.candidateGeneration, notice: notice)
        } catch {
            do {
                if let pointer = try? bootstrap.readPointer(),
                   pointer.activeGeneration == journal.candidateGeneration {
                    try bootstrap.writePointer(journal.previousGeneration)
                }
                let pointer = try bootstrap.readPointer()
                guard pointer.activeGeneration == journal.previousGeneration else {
                    throw OperationalRecoveryError.bootstrapRecoveryRequired
                }
                let rolledBack = updated(journal, state: .activationRolledBack)
                try bootstrap.writeJournal(rolledBack)
                try? bootstrap.fileManager.removeItem(at: bootstrap.pendingJournalURL)
                return .active(
                    journal.previousGeneration,
                    notice: .rolledBackToPreviousGeneration
                )
            } catch {
                let rolledBack = updated(journal, state: .activationRolledBack)
                try? bootstrap.writeJournal(rolledBack)
                return .recoveryRequired(report("restore-activation-failed"))
            }
        }
    }

    private func blockingCapture(_ store: ScheduleStoreActor) throws -> OperationalRealitySnapshot {
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox<OperationalRealitySnapshot>()
        Task.detached {
            do { box.store(.success(try await store.captureOperationalReality())) }
            catch { box.store(.failure(error)) }
            semaphore.signal()
        }
        semaphore.wait()
        return try box.result.get()
    }

    private func blockingAppend(
        _ store: ScheduleStoreActor,
        payload: PlanningTrustRestoreCompletedPayload,
        occurredAt: Date
    ) throws -> String {
        let semaphore = DispatchSemaphore(value: 0)
        let box = ResultBox<String>()
        Task.detached {
            do { box.store(.success(try await store.appendRestoreCompletedEvent(payload: payload, occurredAt: occurredAt))) }
            catch { box.store(.failure(error)) }
            semaphore.signal()
        }
        semaphore.wait()
        return try box.result.get()
    }

    private func updated(
        _ value: PendingRestoreJournal,
        state: PendingRestoreState,
        candidatePreparedDigest: String? = nil,
        restoreEventFingerprint: String? = nil
    ) -> PendingRestoreJournal {
        PendingRestoreJournal(
            version: value.version, operationID: value.operationID,
            previousGeneration: value.previousGeneration,
            previousPointerFingerprint: value.previousPointerFingerprint,
            candidateGeneration: value.candidateGeneration,
            candidateSealFingerprint: value.candidateSealFingerprint,
            backupID: value.backupID,
            backupCreatedAt: value.backupCreatedAt,
            restoreCandidateFingerprint: value.restoreCandidateFingerprint,
            backupPackageRootDigest: value.backupPackageRootDigest,
            approvedCurrentOperationalRealityDigest: value.approvedCurrentOperationalRealityDigest,
            preservationArtifact: value.preservationArtifact,
            state: state, approvedAt: value.approvedAt,
            candidatePreparedDigest: candidatePreparedDigest ?? value.candidatePreparedDigest,
            restoreEventFingerprint: restoreEventFingerprint ?? value.restoreEventFingerprint,
            journalFingerprint: ""
        )
    }

    private func exactDate(_ raw: String) -> Date {
        ExactBackupValue.exactDate(raw).dateValue ?? .distantPast
    }

    private func report(_ code: String) -> BootstrapIntegrityReport {
        BootstrapIntegrityReport(level: .blocking, issues: [BootstrapIntegrityIssue(code: code)])
    }
}

private final class ResultBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<Value, Error>?

    func store(_ value: Result<Value, Error>) {
        lock.lock(); stored = value; lock.unlock()
    }

    var result: Result<Value, Error> {
        lock.lock(); defer { lock.unlock() }
        return stored ?? .failure(OperationalRecoveryError.persistenceFailure)
    }
}
