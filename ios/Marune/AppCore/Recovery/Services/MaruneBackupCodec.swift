import CryptoKit
import Foundation

enum MaruneBackupCodec {
    struct ModelDigestFile: Codable, Equatable, Sendable {
        let formatVersion: String
        let models: [BackupModelFileManifest]
    }

    private struct ManifestCore: Codable {
        let formatVersion: String
        let backupID: UUID
        let createdAt: String
        let sourceAppVersion: String
        let sourceBuild: String
        let sourceSchemaVersion: String
        let purpose: BackupPurpose
        let restoreEligibility: RestoreEligibility
        let modelFiles: [BackupModelFileManifest]
        let contentRootDigest: String
        let planningSemanticDigest: String
        let trustLedgerDigest: String
        let planningVerificationSamples: [ScopedPlanningRevisionSample]
        let integritySummary: BackupIntegritySummary
    }

    static func canonicalEncode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func exactDate(_ date: Date) -> String {
        String(format: "%016llx", date.timeIntervalSinceReferenceDate.bitPattern)
    }

    static func jsonLines(_ records: [OperationalBackupRecord]) throws -> Data {
        let sorted = records.sorted { $0.stableID < $1.stableID }
        var result = Data()
        for record in sorted {
            result.append(try canonicalEncode(record))
            result.append(0x0a)
        }
        return result
    }

    static func decodeJSONLines(
        _ data: Data,
        expected kind: BackupModelKind
    ) throws -> [OperationalBackupRecord] {
        guard data.isEmpty || data.last == 0x0a else {
            throw OperationalRecoveryError.malformedRecord(kind.fileName)
        }
        let lines = data.split(separator: 0x0a, omittingEmptySubsequences: true)
        var seen: Set<String> = []
        let decoder = JSONDecoder()
        return try lines.map { line in
            let record: OperationalBackupRecord
            do { record = try decoder.decode(OperationalBackupRecord.self, from: Data(line)) }
            catch { throw OperationalRecoveryError.malformedRecord(kind.fileName) }
            guard record.modelKind == kind,
                  kind.acceptedRecordVersions.contains(record.recordVersion),
                  record.id != nil else {
                throw OperationalRecoveryError.malformedRecord(kind.fileName)
            }
            guard seen.insert(record.stableID).inserted else {
                throw OperationalRecoveryError.duplicateStableID(kind, record.stableID)
            }
            guard (try? canonicalEncode(record)) == Data(line) else {
                throw OperationalRecoveryError.malformedRecord(kind.fileName)
            }
            return record
        }.sorted { $0.stableID < $1.stableID }
    }

    static func makeModelManifest(
        kind: BackupModelKind,
        data: Data,
        records: [OperationalBackupRecord]
    ) throws -> BackupModelFileManifest {
        let logical = try canonicalEncode([
            "modelKind": kind.rawValue,
            "recordVersion": kind.recordVersion,
            "recordCount": String(records.count),
            "recordsDigest": digest(try jsonLines(records)),
        ])
        return BackupModelFileManifest(
            modelKind: kind,
            path: "records/\(kind.fileName)",
            recordVersion: kind.recordVersion,
            recordCount: records.count,
            fileDigest: digest(data),
            recordSetDigest: digest(logical)
        )
    }

    /// Over the kinds of the snapshot's schema, so an older build's snapshot gives the digests that
    /// build gave it.
    static func realityDigests(
        snapshot: OperationalRealitySnapshot
    ) throws -> OperationalRealityDigests {
        let kinds = BackupModelKind.kinds(inSchemaVersion: snapshot.sourceSchemaVersion)
        let manifests = try kinds.map { kind -> BackupModelFileManifest in
            let records = snapshot.records(kind)
            return try makeModelManifest(kind: kind, data: jsonLines(records), records: records)
        }
        let content = try canonicalEncode(manifests.map {
            [
                "modelKind": $0.modelKind.rawValue,
                "recordVersion": $0.recordVersion,
                "recordCount": String($0.recordCount),
                "recordSetDigest": $0.recordSetDigest,
            ]
        })
        let planningRecords = kinds
            .filter { $0 != .planningTrustEvent }
            .flatMap { kind in snapshot.records(kind).map(planningSemanticRecord) }
            .sorted { lhs, rhs in
                if lhs.modelKind.rawValue != rhs.modelKind.rawValue {
                    return lhs.modelKind.rawValue < rhs.modelKind.rawValue
                }
                return lhs.stableID < rhs.stableID
            }
        let trustRecords = snapshot.records(.planningTrustEvent).sorted { lhs, rhs in
            let leftEpoch = lhs.payload["ledgerEpochID"]?.uuidValue?.uuidString ?? ""
            let rightEpoch = rhs.payload["ledgerEpochID"]?.uuidValue?.uuidString ?? ""
            if leftEpoch != rightEpoch { return leftEpoch < rightEpoch }
            let leftOrdinal = lhs.payload["localOrdinal"]?.int64Value ?? .min
            let rightOrdinal = rhs.payload["localOrdinal"]?.int64Value ?? .min
            if leftOrdinal != rightOrdinal { return leftOrdinal < rightOrdinal }
            return lhs.stableID < rhs.stableID
        }
        return OperationalRealityDigests(
            contentRootDigest: digest(content),
            planningSemanticDigest: digest(try canonicalEncode(planningRecords)),
            trustLedgerDigest: digest(try canonicalEncode(trustRecords))
        )
    }

    static func packageRootDigest(
        manifestWithoutRoot manifest: MaruneBackupManifest,
        auxiliaryFiles: [String: String]
    ) throws -> String {
        let core = ManifestCore(
            formatVersion: manifest.formatVersion,
            backupID: manifest.backupID,
            createdAt: manifest.createdAt,
            sourceAppVersion: manifest.sourceAppVersion,
            sourceBuild: manifest.sourceBuild,
            sourceSchemaVersion: manifest.sourceSchemaVersion,
            purpose: manifest.purpose,
            restoreEligibility: manifest.restoreEligibility,
            modelFiles: manifest.modelFiles,
            contentRootDigest: manifest.contentRootDigest,
            planningSemanticDigest: manifest.planningSemanticDigest,
            trustLedgerDigest: manifest.trustLedgerDigest,
            planningVerificationSamples: manifest.planningVerificationSamples,
            integritySummary: manifest.integritySummary
        )
        let root = PackageRootInput(
            manifestCoreDigest: digest(try canonicalEncode(core)),
            files: (manifest.modelFiles.map { ($0.path, $0.fileDigest) }
                + auxiliaryFiles.map { ($0.key, $0.value) })
                .sorted { $0.0 < $1.0 }
                .map { PackageFileDigest(path: $0.0, digest: $0.1) }
        )
        return digest(try canonicalEncode(root))
    }

    private struct PackageRootInput: Codable {
        let manifestCoreDigest: String
        let files: [PackageFileDigest]
    }

    private struct PackageFileDigest: Codable {
        let path: String
        let digest: String
    }

    private static func planningSemanticRecord(
        _ record: OperationalBackupRecord
    ) -> OperationalBackupRecord {
        let displayAndAuditKeys: Set<String> = [
            "name", "symbolName", "title", "notes", "location", "outcome",
            "completionCriteria", "projectTitleSnapshot", "stepTitleSnapshot",
            "workItemTitleSnapshot",
            "titleSnapshot", "calendarTitleSnapshot", "sourceTitleSnapshot",
            "externalIdentifier", "label", "provenanceProviderRaw",
            "provenanceCalendarIdentifier", "provenanceEventIdentifier",
            "createdAt", "updatedAt",
        ]
        return OperationalBackupRecord(
            modelKind: record.modelKind,
            id: record.id!,
            payload: record.payload.filter { !displayAndAuditKeys.contains($0.key) }
        )
    }
}
