import Foundation

struct MaruneBackupArtifact: Equatable, Sendable {
    let packageURL: URL
    let manifest: MaruneBackupManifest
}

struct MaruneBackupService: @unchecked Sendable {
    let fileManager: FileManager

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    func createBackup(
        snapshot: OperationalRealitySnapshot,
        purpose: BackupPurpose,
        integrityReport: OperationalIntegrityReport,
        destinationParent: URL,
        backupID: UUID = UUID(),
        appVersion: String = "unknown",
        build: String = "unknown",
        planningVerificationSamples: [ScopedPlanningRevisionSample] = []
    ) throws -> MaruneBackupArtifact {
        let openSessions = snapshot.records(.executionSession).contains {
            $0.payload["endedAt"]?.isNull != false
        }
        var ineligibilityReasons: [RestoreIneligibilityReason] = []
        if purpose == .recoveryCapture { ineligibilityReasons.append(.recoveryCapture) }
        if integrityReport.level == .blocking { ineligibilityReasons.append(.blockingIntegrity) }
        if openSessions { ineligibilityReasons.append(.openExecutionSession) }
        let eligibility: RestoreEligibility
        if ineligibilityReasons.isEmpty {
            eligibility = .eligible
        } else {
            eligibility = .ineligible(reasonCodes: ineligibilityReasons)
        }
        if purpose != .recoveryCapture, !eligibility.isEligible {
            if openSessions { throw OperationalRecoveryError.ongoingExecution }
            throw OperationalRecoveryError.integrityBlocking
        }

        let packageURL = destinationParent
            .appendingPathComponent("\(backupID.uuidString.lowercased()).marunebackup", isDirectory: true)
        let recordsURL = packageURL.appendingPathComponent("records", isDirectory: true)
        let integrityURL = packageURL.appendingPathComponent("integrity", isDirectory: true)
        do {
            try fileManager.createDirectory(at: recordsURL, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: integrityURL, withIntermediateDirectories: true)
            var manifests: [BackupModelFileManifest] = []
            for kind in BackupModelKind.kinds(inSchemaVersion: snapshot.sourceSchemaVersion) {
                let records = snapshot.records(kind)
                let data = try MaruneBackupCodec.jsonLines(records)
                let fileURL = recordsURL.appendingPathComponent(kind.fileName)
                try data.write(to: fileURL, options: .atomic)
                manifests.append(try MaruneBackupCodec.makeModelManifest(
                    kind: kind,
                    data: data,
                    records: records
                ))
            }
            manifests.sort { $0.modelKind.rawValue < $1.modelKind.rawValue }
            let digests = try MaruneBackupCodec.realityDigests(snapshot: snapshot)
            let modelDigestData = try MaruneBackupCodec.canonicalEncode(
                MaruneBackupCodec.ModelDigestFile(
                    formatVersion: MaruneBackupManifest.currentFormatVersion,
                    models: manifests
                )
            )
            let modelDigestURL = integrityURL.appendingPathComponent("model-digests.json")
            try modelDigestData.write(to: modelDigestURL, options: .atomic)
            let summary = BackupIntegritySummary(
                level: integrityReport.level,
                issueCodes: integrityReport.issues.map(\.code).sorted()
            )
            var manifest = MaruneBackupManifest(
                formatVersion: MaruneBackupManifest.currentFormatVersion,
                backupID: backupID,
                createdAt: MaruneBackupCodec.exactDate(snapshot.capturedAt),
                sourceAppVersion: appVersion,
                sourceBuild: build,
                sourceSchemaVersion: snapshot.sourceSchemaVersion,
                purpose: purpose,
                restoreEligibility: eligibility,
                modelFiles: manifests,
                packageRootDigest: "",
                contentRootDigest: digests.contentRootDigest,
                planningSemanticDigest: digests.planningSemanticDigest,
                trustLedgerDigest: digests.trustLedgerDigest,
                planningVerificationSamples: planningVerificationSamples,
                integritySummary: summary
            )
            let root = try MaruneBackupCodec.packageRootDigest(
                manifestWithoutRoot: manifest,
                auxiliaryFiles: [
                    "integrity/model-digests.json": MaruneBackupCodec.digest(modelDigestData),
                ]
            )
            manifest = MaruneBackupManifest(
                formatVersion: manifest.formatVersion,
                backupID: manifest.backupID,
                createdAt: manifest.createdAt,
                sourceAppVersion: manifest.sourceAppVersion,
                sourceBuild: manifest.sourceBuild,
                sourceSchemaVersion: manifest.sourceSchemaVersion,
                purpose: manifest.purpose,
                restoreEligibility: manifest.restoreEligibility,
                modelFiles: manifest.modelFiles,
                packageRootDigest: root,
                contentRootDigest: manifest.contentRootDigest,
                planningSemanticDigest: manifest.planningSemanticDigest,
                trustLedgerDigest: manifest.trustLedgerDigest,
                planningVerificationSamples: manifest.planningVerificationSamples,
                integritySummary: manifest.integritySummary
            )
            let manifestData = try MaruneBackupCodec.canonicalEncode(manifest)
            try manifestData.write(
                to: packageURL.appendingPathComponent("manifest.json"),
                options: .atomic
            )
            try setPrivateProtectionRecursively(packageURL)
            return MaruneBackupArtifact(packageURL: packageURL, manifest: manifest)
        } catch {
            try? fileManager.removeItem(at: packageURL)
            if let typed = error as? OperationalRecoveryError { throw typed }
            throw OperationalRecoveryError.fileOperationFailed
        }
    }

    func decodeAndValidatePackage(
        at packageURL: URL
    ) throws -> (manifest: MaruneBackupManifest, snapshot: OperationalRealitySnapshot) {
        var isDirectory: ObjCBool = false
        guard packageURL.pathExtension == "marunebackup",
              fileManager.fileExists(atPath: packageURL.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw OperationalRecoveryError.unsupportedFormat
        }
        let rootValues = try packageURL.resourceValues(forKeys: [.isSymbolicLinkKey])
        guard rootValues.isSymbolicLink != true else {
            throw OperationalRecoveryError.unsupportedFormat
        }
        let contentRoot = try resolvePackageContentRoot(packageURL)
        let manifestURL = contentRoot.appendingPathComponent("manifest.json")
        let modelDigestURL = contentRoot.appendingPathComponent("integrity/model-digests.json")
        guard fileManager.fileExists(atPath: manifestURL.path),
              fileManager.fileExists(atPath: modelDigestURL.path) else {
            throw OperationalRecoveryError.missingRequiredFile("manifest/integrity")
        }
        let manifest: MaruneBackupManifest
        let manifestData = try Data(contentsOf: manifestURL)
        // The schema is read before the rest, whose kinds an unsupported schema may name in a way this
        // build cannot read (a V11 backup from before U1), so that such a package reads as unsupported,
        // not as damaged.
        if let schema = try? JSONDecoder().decode(ManifestSchema.self, from: manifestData).sourceSchemaVersion,
           !OperationalRealitySnapshot.restorableSchemaVersions.contains(schema) {
            throw OperationalRecoveryError.unsupportedSchema
        }
        do { manifest = try JSONDecoder().decode(MaruneBackupManifest.self, from: manifestData) }
        catch { throw OperationalRecoveryError.malformedManifest }
        guard (try? MaruneBackupCodec.canonicalEncode(manifest)) == manifestData else {
            throw OperationalRecoveryError.malformedManifest
        }
        guard manifest.formatVersion == MaruneBackupManifest.currentFormatVersion else {
            throw OperationalRecoveryError.unsupportedFormat
        }
        // A package holds a file for each kind of its schema: a V10 one has no week target file.
        let kinds = BackupModelKind.kinds(inSchemaVersion: manifest.sourceSchemaVersion)
        guard manifest.modelFiles.count == kinds.count,
              Set(manifest.modelFiles.map(\.modelKind)) == Set(kinds) else {
            throw OperationalRecoveryError.missingRequiredFile("record set")
        }
        try validatePackageStructure(contentRoot, manifest: manifest, kinds: kinds)
        var records: [BackupModelKind: [OperationalBackupRecord]] = [:]
        for kind in kinds {
            guard let expected = manifest.modelFiles.first(where: { $0.modelKind == kind }) else {
                throw OperationalRecoveryError.missingRequiredFile(kind.fileName)
            }
            guard expected.path == "records/\(kind.fileName)",
                  kind.acceptedRecordVersions.contains(expected.recordVersion) else {
                throw OperationalRecoveryError.unsupportedSchema
            }
            let fileURL = contentRoot.appendingPathComponent(expected.path)
            guard fileManager.fileExists(atPath: fileURL.path) else {
                throw OperationalRecoveryError.missingRequiredFile(expected.path)
            }
            let data = try Data(contentsOf: fileURL)
            guard MaruneBackupCodec.digest(data) == expected.fileDigest else {
                throw OperationalRecoveryError.digestMismatch(expected.path)
            }
            let decoded = try MaruneBackupCodec.decodeJSONLines(data, expected: kind)
            let actual = try MaruneBackupCodec.makeModelManifest(kind: kind, data: data, records: decoded)
            guard actual.recordCount == expected.recordCount,
                  actual.recordSetDigest == expected.recordSetDigest else {
                throw OperationalRecoveryError.digestMismatch("recordSet:\(kind.rawValue)")
            }
            records[kind] = decoded
        }
        let modelDigestData = try Data(contentsOf: modelDigestURL)
        let listed = try JSONDecoder().decode(MaruneBackupCodec.ModelDigestFile.self, from: modelDigestData)
        guard (try? MaruneBackupCodec.canonicalEncode(listed)) == modelDigestData,
              listed.formatVersion == manifest.formatVersion,
              listed.models == manifest.modelFiles else {
            throw OperationalRecoveryError.digestMismatch("model-digests")
        }
        let root = try MaruneBackupCodec.packageRootDigest(
            manifestWithoutRoot: manifest,
            auxiliaryFiles: [
                "integrity/model-digests.json": MaruneBackupCodec.digest(modelDigestData),
            ]
        )
        guard root == manifest.packageRootDigest else {
            throw OperationalRecoveryError.digestMismatch("packageRoot")
        }
        let snapshot = OperationalRealitySnapshot(
            capturedAt: ExactBackupValue.exactDate(manifest.createdAt).dateValue ?? .distantPast,
            sourceSchemaVersion: manifest.sourceSchemaVersion,
            recordsByModel: records
        )
        let digests = try MaruneBackupCodec.realityDigests(snapshot: snapshot)
        guard digests.contentRootDigest == manifest.contentRootDigest,
              digests.planningSemanticDigest == manifest.planningSemanticDigest,
              digests.trustLedgerDigest == manifest.trustLedgerDigest else {
            throw OperationalRecoveryError.digestMismatch("reality")
        }
        return (manifest, snapshot)
    }

    private struct ManifestSchema: Decodable {
        let sourceSchemaVersion: String
    }

    private func resolvePackageContentRoot(_ packageURL: URL) throws -> URL {
        let rootManifest = packageURL.appendingPathComponent("manifest.json")
        let rootIntegrity = packageURL.appendingPathComponent("integrity/model-digests.json")
        if fileManager.fileExists(atPath: rootManifest.path),
           fileManager.fileExists(atPath: rootIntegrity.path) {
            return packageURL
        }

        guard let enumerator = fileManager.enumerator(
            at: packageURL,
            includingPropertiesForKeys: [
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey,
            ],
            options: []
        ) else {
            return packageURL
        }

        var regularFiles: [URL] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [
                .isDirectoryKey,
                .isRegularFileKey,
                .isSymbolicLinkKey,
            ])
            guard values.isSymbolicLink != true else {
                throw OperationalRecoveryError.unsupportedFormat
            }
            if values.isRegularFile == true {
                regularFiles.append(url)
            }
        }

        let nestedManifests = regularFiles.filter { $0.lastPathComponent == "manifest.json" }
        guard nestedManifests.count == 1, let nestedManifest = nestedManifests.first else {
            return packageURL
        }
        let nestedRoot = nestedManifest.deletingLastPathComponent()
        let nestedIntegrity = nestedRoot.appendingPathComponent(
            "integrity/model-digests.json"
        )
        guard regularFiles.contains(where: {
            $0.standardizedFileURL == nestedIntegrity.standardizedFileURL
        }) else {
            return packageURL
        }
        let canonicalNestedRoot = nestedRoot.resolvingSymlinksInPath().standardizedFileURL
        let nestedPrefix = canonicalNestedRoot.path + "/"
        guard regularFiles.allSatisfy({
            $0.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(nestedPrefix)
        }) else {
            throw OperationalRecoveryError.missingRequiredFile("package structure")
        }
        return nestedRoot
    }

    private func validatePackageStructure(
        _ packageURL: URL,
        manifest: MaruneBackupManifest,
        kinds: [BackupModelKind]
    ) throws {
        let expectedFiles = Set(
            ["manifest.json", "integrity/model-digests.json"]
                + kinds.map { "records/\($0.fileName)" }
        )
        guard Set(manifest.modelFiles.map(\.path))
                == Set(kinds.map { "records/\($0.fileName)" }) else {
            throw OperationalRecoveryError.malformedManifest
        }
        guard let enumerator = fileManager.enumerator(
            at: packageURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ) else {
            throw OperationalRecoveryError.fileOperationFailed
        }
        let canonicalRootComponents = packageURL
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .pathComponents
        var actualFiles: Set<String> = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
            ])
            guard values.isSymbolicLink != true else {
                throw OperationalRecoveryError.unsupportedFormat
            }
            if values.isRegularFile == true {
                let canonicalComponents = url
                    .resolvingSymlinksInPath()
                    .standardizedFileURL
                    .pathComponents
                guard canonicalComponents.starts(with: canonicalRootComponents),
                      canonicalComponents.count > canonicalRootComponents.count else {
                    throw OperationalRecoveryError.unsupportedFormat
                }
                actualFiles.insert(
                    canonicalComponents
                        .dropFirst(canonicalRootComponents.count)
                        .joined(separator: "/")
                )
            }
        }
        guard actualFiles == expectedFiles else {
            throw OperationalRecoveryError.missingRequiredFile("package structure")
        }
    }

    private func setPrivateProtectionRecursively(_ root: URL) throws {
#if os(iOS)
        var urls = [root]
        if let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: nil
        ) {
            urls.append(contentsOf: enumerator.compactMap { $0 as? URL })
        }
        for url in urls {
            try fileManager.setAttributes(
                [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                ofItemAtPath: url.path
            )
        }
#endif
    }
}
