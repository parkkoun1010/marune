import Foundation

struct RestoreCandidateService: @unchecked Sendable {
    let bootstrap: StoreGenerationBootstrap
    let backupService: MaruneBackupService
    let importer: OperationalSnapshotImporter
    let integrityEvaluator: OperationalIntegrityEvaluator
    let fileManager: FileManager
    let afterStagingImport: @Sendable (URL) throws -> Void

    init(
        bootstrap: StoreGenerationBootstrap,
        fileManager: FileManager = .default,
        afterStagingImport: @escaping @Sendable (URL) throws -> Void = { _ in }
    ) {
        self.bootstrap = bootstrap
        backupService = MaruneBackupService(fileManager: fileManager)
        importer = OperationalSnapshotImporter()
        integrityEvaluator = OperationalIntegrityEvaluator()
        self.fileManager = fileManager
        self.afterStagingImport = afterStagingImport
    }

    @MainActor
    func importPortablePackage(
        from externalURL: URL,
        at date: Date = Date()
    ) async throws -> RestoreCandidate {
        let candidateID = UUID()
        let privateRoot = bootstrap.importsRoot
            .appendingPathComponent(candidateID.uuidString.lowercased(), isDirectory: true)
        let privatePackage = privateRoot.appendingPathComponent("candidate.marunebackup", isDirectory: true)
        var stagedGenerationID: UUID?
        let accessed = externalURL.startAccessingSecurityScopedResource()
        defer { if accessed { externalURL.stopAccessingSecurityScopedResource() } }
        do {
            try fileManager.createDirectory(at: privateRoot, withIntermediateDirectories: true)
            try fileManager.copyItem(at: externalURL, to: privatePackage)
            let decoded = try backupService.decodeAndValidatePackage(at: privatePackage)
            guard decoded.manifest.purpose != .recoveryCapture,
                  decoded.manifest.restoreEligibility.isEligible else {
                throw OperationalRecoveryError.candidateIneligible
            }
            // The package matched its own manifest above. A V6, V7, V8, V9, or V10 package is then
            // brought to the V11 shape, and the restored store must equal that translated image.
            let snapshot = try OperationalSnapshotTranslation.toCurrent(decoded.snapshot)
            let expectedDigests = try MaruneBackupCodec.realityDigests(snapshot: snapshot)
            let packageReport = try integrityEvaluator.evaluate(snapshot: snapshot, asOf: date)
            guard packageReport.level != .blocking else {
                throw OperationalRecoveryError.integrityBlocking
            }
            guard !snapshot.records(.executionSession).contains(where: {
                $0.payload["endedAt"]?.isNull != false
            }) else {
                throw OperationalRecoveryError.ongoingExecution
            }

            let generationID = UUID()
            stagedGenerationID = generationID
            let generationDirectory = bootstrap.generationDirectory(generationID)
            try fileManager.createDirectory(at: generationDirectory, withIntermediateDirectories: true)
            let storeURL = generationDirectory.appendingPathComponent("Marune.store")
            try importer.importSnapshot(snapshot, to: storeURL)
            try afterStagingImport(storeURL)

            let staged = try PersistenceController.temporaryDisk(at: storeURL)
            let reprojected = try await staged.planningOwner.captureOperationalReality(at: date)
            let stagingReport = try integrityEvaluator.evaluate(
                snapshot: reprojected,
                generationID: generationID,
                asOf: date
            )
            let reprojectedDigests = try MaruneBackupCodec.realityDigests(snapshot: reprojected)
            guard stagingReport.level != .blocking,
                  reprojectedDigests == expectedDigests else {
                throw OperationalRecoveryError.digestMismatch("staging-reprojection")
            }
            let candidateDescriptor = StoreGenerationDescriptor(
                version: StoreGenerationDescriptor.version,
                generationID: generationID,
                locationKind: .managedGeneration,
                relativeStorePath: "generations/\(generationID.uuidString.lowercased())/Marune.store",
                createdAt: MaruneBackupCodec.exactDate(date),
                origin: .restoredBackup
            )
            try bootstrap.writeSchemaVersion(.v11, for: candidateDescriptor)
            let seal = try bootstrap.writeSeal(StoreGenerationSeal(
                version: StoreGenerationSeal.version,
                generationID: generationID,
                origin: .restoredBackup,
                createdAt: MaruneBackupCodec.exactDate(date),
                backupID: decoded.manifest.backupID,
                backupPackageRootDigest: decoded.manifest.packageRootDigest,
                importedBaseContentDigest: expectedDigests.contentRootDigest,
                importedPlanningSemanticDigest: expectedDigests.planningSemanticDigest,
                importedTrustLedgerDigest: expectedDigests.trustLedgerDigest,
                modelCounts: BackupModelCount.canonical(reprojected.modelCounts),
                schemaVersion: .v11,
                sealFingerprint: ""
            ))
            return RestoreCandidate(
                candidateID: candidateID,
                privatePackageURL: privatePackage,
                manifest: decoded.manifest,
                modelCounts: reprojected.modelCounts,
                contentRootDigest: reprojectedDigests.contentRootDigest,
                planningSemanticDigest: reprojectedDigests.planningSemanticDigest,
                trustLedgerDigest: reprojectedDigests.trustLedgerDigest,
                warnings: stagingReport.issues.filter { $0.severity == .warning },
                restoreEligibility: decoded.manifest.restoreEligibility,
                candidateGenerationID: generationID,
                candidateSealFingerprint: seal.sealFingerprint,
                stagingStoreURL: storeURL
            )
        } catch {
            try? fileManager.removeItem(at: privateRoot)
            if let stagedGenerationID {
                try? fileManager.removeItem(
                    at: bootstrap.generationDirectory(stagedGenerationID)
                )
            }
            if let typed = error as? OperationalRecoveryError { throw typed }
            throw OperationalRecoveryError.fileOperationFailed
        }
    }
}
