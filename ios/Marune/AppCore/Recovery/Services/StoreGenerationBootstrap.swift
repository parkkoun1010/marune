import Foundation

struct StoreGenerationBootstrap: @unchecked Sendable {
    let maruneRoot: URL
    let fileManager: FileManager
    let afterPointerCommit: (@Sendable (StoreGenerationDescriptor) throws -> Void)?

    init(
        maruneRoot: URL,
        fileManager: FileManager = .default,
        afterPointerCommit: (@Sendable (StoreGenerationDescriptor) throws -> Void)? = nil
    ) {
        self.maruneRoot = maruneRoot
        self.fileManager = fileManager
        self.afterPointerCommit = afterPointerCommit
    }

    var persistenceRoot: URL {
        maruneRoot.appendingPathComponent("Persistence", isDirectory: true)
    }
    var generationsRoot: URL {
        persistenceRoot.appendingPathComponent("generations", isDirectory: true)
    }
    var checkpointsRoot: URL {
        persistenceRoot.appendingPathComponent("checkpoints", isDirectory: true)
    }
    var importsRoot: URL {
        persistenceRoot.appendingPathComponent("imports", isDirectory: true)
    }
    var activePointerURL: URL {
        persistenceRoot.appendingPathComponent("active-store-v1.json")
    }
    var activePointerBackupURL: URL {
        persistenceRoot.appendingPathComponent("active-store-v1.previous.json")
    }
    var pendingJournalURL: URL {
        persistenceRoot.appendingPathComponent("pending-restore-v1.json")
    }
    var legacyStoreURL: URL {
        maruneRoot.appendingPathComponent("Marune.store")
    }

    @MainActor
    func bootstrap(at date: Date = Date()) throws -> PersistenceBootstrapOutcome {
        try createOperationalDirectories()
        if fileManager.fileExists(atPath: pendingJournalURL.path) {
            let journal = try readJournal()
            switch journal.state {
            case .readyForActivation, .candidatePrepared, .pointerCommitted:
                // The current activation coordinator uses the V11 persistence
                // stack, which would migrate an older store it opens. A pending
                // restore prepared by a V10, V9, V8, V7, or V6 build has a candidate
                // of that schema, and a V5-era one has no schema marker (or an
                // explicit V5 marker after a prior upgrade attempt), so all of
                // them fail closed before any candidate/previous store is
                // opened. The pointer, journal, seals, and both generations
                // remain untouched for a legacy-aware recovery path.
                let markerSchema = try schemaVersion(journal.candidateGeneration)
                let sealSchema = try? readSeal(
                    journal.candidateGeneration.generationID
                ).schemaVersion
                guard markerSchema == .v11, sealSchema == .v11 else {
                    let code: String
                    if markerSchema == .v11BeforeU1 {
                        code = V11StoreGenerationMigrationCoordinator.storeWrittenBeforeU1
                    } else if markerSchema == .v10, sealSchema == .v10 {
                        code = "legacy-restore-resume-requires-v10"
                    } else if markerSchema == .v9, sealSchema == .v9 {
                        code = "legacy-restore-resume-requires-v9"
                    } else if markerSchema == .v8, sealSchema == .v8 {
                        code = "legacy-restore-resume-requires-v8"
                    } else if markerSchema == .v7, sealSchema == .v7 {
                        code = "legacy-restore-resume-requires-v7"
                    } else if markerSchema == .v6, sealSchema == .v6 {
                        code = "legacy-restore-resume-requires-v6"
                    } else {
                        code = "legacy-restore-resume-requires-v5"
                    }
                    return .recoveryRequired(report(code))
                }
                return try RestoreActivationCoordinator(bootstrap: self).activate(journal: journal)
            case .activationCommitted:
                let pointer = try readPointer()
                guard pointer.activeGeneration == journal.candidateGeneration else {
                    return .recoveryRequired(report("committed-restore-pointer-mismatch"))
                }
                let markerSchema = try schemaVersion(journal.candidateGeneration)
                // Its seal names tables this build no longer knows, so it is not read.
                if markerSchema == .v11BeforeU1 {
                    return .recoveryRequired(report(V11StoreGenerationMigrationCoordinator.storeWrittenBeforeU1))
                }
                let sealSchema = try readSeal(
                    journal.candidateGeneration.generationID
                ).schemaVersion
                let notice: RestoreActivationNotice
                if markerSchema == .v11, sealSchema == .v11 {
                    notice = try restoreSuccessNotice(journal)
                } else if (markerSchema == .v10 && sealSchema == .v10)
                            || (markerSchema == .v9 && sealSchema == .v9)
                            || (markerSchema == .v8 && sealSchema == .v8)
                            || (markerSchema == .v7 && sealSchema == .v7)
                            || (markerSchema == .v6 && sealSchema == .v6) {
                    // An app update may resume after a V10, V9, V8, V7, or V6 restore
                    // pointer was committed but before its journal was cleaned up.
                    // The V11 stack never opens that older store: the fingerprinted
                    // journal is settled here, and the migration steps then copy,
                    // check, and migrate the active generation in a separate
                    // candidate.
                    notice = try restoreSuccessNoticeWithoutOpeningLegacyStore(journal)
                } else if (markerSchema == nil || markerSchema == .v5),
                          (sealSchema == nil || sealSchema == .v5) {
                    // An app update may resume after a V5 restore pointer was
                    // committed but before its journal was cleaned up. Never
                    // open that active V5 store with the V6 stack. The sealed,
                    // fingerprinted committed journal is settled here; the
                    // V5->V6 coordinator will then copy, preflight and migrate
                    // the active generation in a separate candidate.
                    notice = try restoreSuccessNoticeWithoutOpeningLegacyStore(journal)
                    // Bind the already-verified legacy generation to V5 before
                    // removing the only remaining journal evidence. This keeps
                    // the subsequent staged V5->V6 handoff unambiguous without
                    // ever opening the V5 active store through the V6 stack.
                    try writeSchemaVersion(.v5, for: journal.candidateGeneration)
                } else {
                    // Marker/seal disagreement is corruption or interrupted
                    // metadata loss. Do not relabel, open, or mutate either
                    // generation; preserve the journal for controlled recovery.
                    return .recoveryRequired(
                        report("committed-restore-schema-evidence-mismatch")
                    )
                }
                try? fileManager.removeItem(at: pendingJournalURL)
                return .active(pointer.activeGeneration, notice: notice)
            case .activationRolledBack:
                let pointer = try readPointer()
                guard pointer.activeGeneration == journal.previousGeneration else {
                    return .recoveryRequired(report("rolled-back-restore-pointer-mismatch"))
                }
                try? fileManager.removeItem(at: pendingJournalURL)
                return .active(
                    pointer.activeGeneration,
                    notice: .rolledBackToPreviousGeneration
                )
            case .candidateValidated, .preservationCaptured:
                return .recoveryRequired(report("incomplete-restore-journal"))
            }
        }
        if fileManager.fileExists(atPath: activePointerURL.path) {
            do {
                let pointer = try readPointer()
                guard storeLocationExists(pointer.activeGeneration) else {
                    return .recoveryRequired(report("active-generation-path-missing"))
                }
                return .active(pointer.activeGeneration, notice: nil)
            } catch {
                // The backup pointer names the previous generation, not a
                // verified duplicate of the current pointer. Auto-activating it
                // after migration/restore could silently hide every write made
                // to the newer generation. Preserve all evidence and require a
                // controlled recovery decision instead.
                return .recoveryRequired(report("active-pointer-invalid"))
            }
        }

        let generations = try generationDirectories()
        let legacyExists = storeArtifactExists(legacyStoreURL)
        guard generations.isEmpty || (!legacyExists && generations.count == 1) else {
            return .recoveryRequired(report("legacy-adoption-ambiguity"))
        }
        let descriptor: StoreGenerationDescriptor
        if legacyExists && generations.isEmpty {
            descriptor = StoreGenerationDescriptor(
                version: StoreGenerationDescriptor.version,
                generationID: deterministicLegacyGenerationID(),
                locationKind: .legacyDefault,
                relativeStorePath: nil,
                createdAt: MaruneBackupCodec.exactDate(date),
                origin: .legacyAdoption
            )
        } else if let existing = generations.first {
            guard let id = UUID(uuidString: existing.lastPathComponent) else {
                return .recoveryRequired(report("invalid-generation-directory"))
            }
            descriptor = StoreGenerationDescriptor(
                version: StoreGenerationDescriptor.version,
                generationID: id,
                locationKind: .managedGeneration,
                relativeStorePath: "generations/\(id.uuidString.lowercased())/Marune.store",
                createdAt: MaruneBackupCodec.exactDate(date),
                origin: .freshInstall
            )
        } else {
            let id = UUID()
            let directory = generationDirectory(id)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            descriptor = StoreGenerationDescriptor(
                version: StoreGenerationDescriptor.version,
                generationID: id,
                locationKind: .managedGeneration,
                relativeStorePath: "generations/\(id.uuidString.lowercased())/Marune.store",
                createdAt: MaruneBackupCodec.exactDate(date),
                origin: .freshInstall
            )
        }
        try writePointer(descriptor)
        return .active(descriptor, notice: nil)
    }

    func storeURL(_ descriptor: StoreGenerationDescriptor) throws -> URL {
        guard descriptor.version == StoreGenerationDescriptor.version else {
            throw OperationalRecoveryError.bootstrapRecoveryRequired
        }
        switch descriptor.locationKind {
        case .legacyDefault:
            return legacyStoreURL
        case .managedGeneration:
            guard let relative = descriptor.relativeStorePath,
                  !relative.contains(".."), relative.hasSuffix("/Marune.store") else {
                throw OperationalRecoveryError.bootstrapRecoveryRequired
            }
            return persistenceRoot.appendingPathComponent(relative)
        }
    }

    func generationDirectory(_ id: UUID) -> URL {
        generationsRoot.appendingPathComponent(id.uuidString.lowercased(), isDirectory: true)
    }

    func readPointer() throws -> ActiveStorePointer {
        try readPointer(at: activePointerURL)
    }

    func readPreviousPointer() throws -> ActiveStorePointer {
        try readPointer(at: activePointerBackupURL)
    }

    private func readPointer(at url: URL) throws -> ActiveStorePointer {
        let pointer = try JSONDecoder().decode(
            ActiveStorePointer.self,
            from: Data(contentsOf: url)
        )
        guard pointer.version == ActiveStorePointer.version,
              pointer.pointerFingerprint == (try pointerFingerprint(pointer.activeGeneration)) else {
            throw OperationalRecoveryError.bootstrapRecoveryRequired
        }
        return pointer
    }

    func writePointer(_ descriptor: StoreGenerationDescriptor) throws {
        let pointer = ActiveStorePointer(
            version: ActiveStorePointer.version,
            activeGeneration: descriptor,
            pointerFingerprint: try pointerFingerprint(descriptor)
        )
        if fileManager.fileExists(atPath: activePointerURL.path) {
            try? fileManager.removeItem(at: activePointerBackupURL)
            try fileManager.copyItem(at: activePointerURL, to: activePointerBackupURL)
        }
        try MaruneBackupCodec.canonicalEncode(pointer).write(to: activePointerURL, options: .atomic)
        try setPrivateProtection(activePointerURL)
        try afterPointerCommit?(descriptor)
    }

    func readJournal() throws -> PendingRestoreJournal {
        let journal = try JSONDecoder().decode(
            PendingRestoreJournal.self,
            from: Data(contentsOf: pendingJournalURL)
        )
        guard journal.version == PendingRestoreJournal.version,
              journal.journalFingerprint == (try journalFingerprint(journal)) else {
            throw OperationalRecoveryError.bootstrapRecoveryRequired
        }
        return journal
    }

    func writeJournal(_ journal: PendingRestoreJournal) throws {
        let finalized = PendingRestoreJournal(
            version: journal.version,
            operationID: journal.operationID,
            previousGeneration: journal.previousGeneration,
            previousPointerFingerprint: journal.previousPointerFingerprint,
            candidateGeneration: journal.candidateGeneration,
            candidateSealFingerprint: journal.candidateSealFingerprint,
            backupID: journal.backupID,
            backupCreatedAt: journal.backupCreatedAt,
            restoreCandidateFingerprint: journal.restoreCandidateFingerprint,
            backupPackageRootDigest: journal.backupPackageRootDigest,
            approvedCurrentOperationalRealityDigest: journal.approvedCurrentOperationalRealityDigest,
            preservationArtifact: journal.preservationArtifact,
            state: journal.state,
            approvedAt: journal.approvedAt,
            candidatePreparedDigest: journal.candidatePreparedDigest,
            restoreEventFingerprint: journal.restoreEventFingerprint,
            journalFingerprint: try journalFingerprint(journal)
        )
        try MaruneBackupCodec.canonicalEncode(finalized).write(to: pendingJournalURL, options: .atomic)
        try setPrivateProtection(pendingJournalURL)
    }

    func pointerFingerprint(_ descriptor: StoreGenerationDescriptor) throws -> String {
        MaruneBackupCodec.digest(try MaruneBackupCodec.canonicalEncode(descriptor))
    }

    func journalFingerprint(_ journal: PendingRestoreJournal) throws -> String {
        struct Core: Codable {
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
        }
        return MaruneBackupCodec.digest(try MaruneBackupCodec.canonicalEncode(Core(
            version: journal.version, operationID: journal.operationID,
            previousGeneration: journal.previousGeneration,
            previousPointerFingerprint: journal.previousPointerFingerprint,
            candidateGeneration: journal.candidateGeneration,
            candidateSealFingerprint: journal.candidateSealFingerprint,
            backupID: journal.backupID,
            backupCreatedAt: journal.backupCreatedAt,
            restoreCandidateFingerprint: journal.restoreCandidateFingerprint,
            backupPackageRootDigest: journal.backupPackageRootDigest,
            approvedCurrentOperationalRealityDigest: journal.approvedCurrentOperationalRealityDigest,
            preservationArtifact: journal.preservationArtifact, state: journal.state,
            approvedAt: journal.approvedAt, candidatePreparedDigest: journal.candidatePreparedDigest,
            restoreEventFingerprint: journal.restoreEventFingerprint
        )))
    }

    @MainActor
    private func restoreSuccessNotice(
        _ journal: PendingRestoreJournal
    ) throws -> RestoreActivationNotice {
        let seal = try readSeal(journal.candidateGeneration.generationID)
        guard seal.backupID == journal.backupID,
              seal.backupPackageRootDigest == journal.backupPackageRootDigest else {
            throw OperationalRecoveryError.bootstrapRecoveryRequired
        }
        let candidate = try PersistenceController.temporaryDisk(
            at: storeURL(journal.candidateGeneration)
        )
        let snapshot = try blockingCapture(candidate.planningOwner)
        let report = try OperationalIntegrityEvaluator().evaluate(
            snapshot: snapshot,
            generationID: journal.candidateGeneration.generationID
        )
        let restoreEventCount = snapshot.records(.planningTrustEvent).filter {
            $0.payload["correlationKindRaw"]?.stringValue
                == PlanningTrustCorrelationKind.restoreOperation.rawValue
                && $0.payload["correlationIDRaw"]?.stringValue
                == journal.operationID.uuidString
        }.count
        let contentDigest = try MaruneBackupCodec.realityDigests(
            snapshot: snapshot
        ).contentRootDigest
        guard report.level != .blocking,
              restoreEventCount == 1,
              contentDigest == journal.candidatePreparedDigest else {
            throw OperationalRecoveryError.bootstrapRecoveryRequired
        }
        return .succeeded(RestoreActivationSuccessSummary(
            backupCreatedAt: journal.backupCreatedAt,
            modelCounts: seal.modelCounts,
            integrityLevel: report.level,
            previousGenerationRetained: true
        ))
    }

    private func restoreSuccessNoticeWithoutOpeningLegacyStore(
        _ journal: PendingRestoreJournal
    ) throws -> RestoreActivationNotice {
        let seal = try readSeal(journal.candidateGeneration.generationID)
        guard seal.backupID == journal.backupID,
              seal.backupPackageRootDigest == journal.backupPackageRootDigest,
              seal.sealFingerprint == journal.candidateSealFingerprint,
              journal.candidatePreparedDigest != nil,
              journal.restoreEventFingerprint != nil,
              storeLocationExists(journal.candidateGeneration) else {
            throw OperationalRecoveryError.bootstrapRecoveryRequired
        }
        return .succeeded(RestoreActivationSuccessSummary(
            backupCreatedAt: journal.backupCreatedAt,
            modelCounts: seal.modelCounts,
            // The current process deliberately does not open a committed store
            // of an older schema. The cryptographic binding is verified above,
            // but content-level integrity remains deferred to the migration
            // preflight.
            integrityLevel: .warning,
            previousGenerationRetained: true
        ))
    }

    private func blockingCapture(
        _ store: ScheduleStoreActor
    ) throws -> OperationalRealitySnapshot {
        let semaphore = DispatchSemaphore(value: 0)
        let box = StoreBootstrapResultBox<OperationalRealitySnapshot>()
        Task.detached {
            do { box.store(.success(try await store.captureOperationalReality())) }
            catch { box.store(.failure(error)) }
            semaphore.signal()
        }
        semaphore.wait()
        return try box.result.get()
    }

    func sealURL(_ generationID: UUID) -> URL {
        generationDirectory(generationID).appendingPathComponent("generation-seal-v1.json")
    }

    func readSeal(_ generationID: UUID) throws -> StoreGenerationSeal {
        let seal = try JSONDecoder().decode(StoreGenerationSeal.self, from: Data(contentsOf: sealURL(generationID)))
        guard seal.version == StoreGenerationSeal.version,
              seal.generationID == generationID,
              seal.sealFingerprint == (try sealFingerprint(seal)) else {
            throw OperationalRecoveryError.digestMismatch("generation-seal")
        }
        return seal
    }

    func writeSeal(_ seal: StoreGenerationSeal) throws -> StoreGenerationSeal {
        let finalized = StoreGenerationSeal(
            version: seal.version, generationID: seal.generationID, origin: seal.origin,
            createdAt: seal.createdAt, backupID: seal.backupID,
            backupPackageRootDigest: seal.backupPackageRootDigest,
            importedBaseContentDigest: seal.importedBaseContentDigest,
            importedPlanningSemanticDigest: seal.importedPlanningSemanticDigest,
            importedTrustLedgerDigest: seal.importedTrustLedgerDigest,
            modelCounts: seal.modelCounts, schemaVersion: seal.schemaVersion,
            sealFingerprint: try sealFingerprint(seal)
        )
        try MaruneBackupCodec.canonicalEncode(finalized).write(to: sealURL(seal.generationID), options: .atomic)
        try setPrivateProtection(sealURL(seal.generationID))
        return finalized
    }

    func sealFingerprint(_ seal: StoreGenerationSeal) throws -> String {
        var copy = seal
        copy = StoreGenerationSeal(
            version: seal.version, generationID: seal.generationID, origin: seal.origin,
            createdAt: seal.createdAt, backupID: seal.backupID,
            backupPackageRootDigest: seal.backupPackageRootDigest,
            importedBaseContentDigest: seal.importedBaseContentDigest,
            importedPlanningSemanticDigest: seal.importedPlanningSemanticDigest,
            importedTrustLedgerDigest: seal.importedTrustLedgerDigest,
            modelCounts: seal.modelCounts, schemaVersion: seal.schemaVersion,
            sealFingerprint: ""
        )
        return MaruneBackupCodec.digest(try MaruneBackupCodec.canonicalEncode(copy))
    }

    private func createOperationalDirectories() throws {
        for url in [persistenceRoot, generationsRoot, checkpointsRoot, importsRoot] {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            try setPrivateProtection(url)
        }
    }

    private func generationDirectories() throws -> [URL] {
        try fileManager.contentsOfDirectory(
            at: generationsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ).filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func storeLocationExists(_ descriptor: StoreGenerationDescriptor) -> Bool {
        guard let url = try? storeURL(descriptor) else { return false }
        if descriptor.origin == .freshInstall,
           fileManager.fileExists(atPath: url.deletingLastPathComponent().path) { return true }
        return storeArtifactExists(url)
    }

    private func storeArtifactExists(_ url: URL) -> Bool {
        fileManager.fileExists(atPath: url.path)
            || fileManager.fileExists(atPath: url.path + "-wal")
            || fileManager.fileExists(atPath: url.path + "-shm")
    }

    private func deterministicLegacyGenerationID() -> UUID {
        UUID(uuidString: "00000000-0000-0000-0000-000000008B01")!
    }

    private func report(_ code: String) -> BootstrapIntegrityReport {
        BootstrapIntegrityReport(level: .blocking, issues: [BootstrapIntegrityIssue(code: code)])
    }

    private func setPrivateProtection(_ url: URL) throws {
#if os(iOS)
        try fileManager.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
#endif
    }
}

private final class StoreBootstrapResultBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<Value, Error>?

    func store(_ value: Result<Value, Error>) {
        lock.lock()
        stored = value
        lock.unlock()
    }

    var result: Result<Value, Error> {
        lock.lock()
        defer { lock.unlock() }
        return stored ?? .failure(OperationalRecoveryError.persistenceFailure)
    }
}
