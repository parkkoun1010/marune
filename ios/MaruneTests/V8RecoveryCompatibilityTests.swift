import Foundation
import SwiftData
import Testing
@testable import Marune

/// V8 writes the 보호 일정 카테고리 (`lifeAreaID`) in every pattern record (2026-11-20). A backup the
/// V7 build wrote has no such key and restores with none; an ID that names no 카테고리 restores as it
/// is and reads as none; a value that is not an ID is refused. Since V9 the current build writes it
/// too, with each 카테고리's color (`V9RecoveryCompatibilityTests`), and since V10 with the item's
/// project (`V10RecoveryCompatibilityTests`).
@MainActor
@Suite("V8 backups and backups from the V7 build")
struct V8RecoveryCompatibilityTests {
    private let now = V6RichStoreFixture.now
    private let areaID = V6RichStoreFixture.uuid(951)
    private let patternID = V6RichStoreFixture.uuid(952)

    @Test("A backup the V7 build wrote restores into the current schema with every record and no 보호 일정 카테고리")
    func v7BackupRestores() async throws {
        let v7 = try v7Snapshot()
        #expect(v7.sourceSchemaVersion == "MaruneSchemaV7")
        #expect(v7.records(.recurringTimePattern).first?.payload["lifeAreaID"] == nil)
        let expected = try OperationalSnapshotTranslation.toCurrent(v7)
        #expect(expected.sourceSchemaVersion == "MaruneSchemaV11r2")
        #expect(expected.records(.recurringTimePattern).first?.payload["lifeAreaID"] == .null)

        let root = temporaryDirectory("v7-backup")
        defer { try? FileManager.default.removeItem(at: root) }
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: v7)
        #expect(report.level == .healthy)
        let external = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let backup = try MaruneBackupService().createBackup(
            snapshot: v7, purpose: .portableBackup, integrityReport: report, destinationParent: external
        )
        #expect(backup.manifest.sourceSchemaVersion == "MaruneSchemaV7")
        #expect(try MaruneBackupService().decodeAndValidatePackage(at: backup.packageURL).snapshot == v7)

        let bootstrap = StoreGenerationBootstrap(maruneRoot: root)
        let candidate = try await RestoreCandidateService(bootstrap: bootstrap)
            .importPortablePackage(from: backup.packageURL, at: now)
        let descriptor = StoreGenerationDescriptor(
            version: StoreGenerationDescriptor.version,
            generationID: candidate.candidateGenerationID,
            locationKind: .managedGeneration,
            relativeStorePath: "generations/\(candidate.candidateGenerationID.uuidString.lowercased())/Marune.store",
            createdAt: MaruneBackupCodec.exactDate(now),
            origin: .restoredBackup
        )
        #expect(try bootstrap.schemaVersion(descriptor) == .v11)
        #expect(try bootstrap.readSeal(candidate.candidateGenerationID).schemaVersion == .v11)
        #expect(candidate.contentRootDigest == (try MaruneBackupCodec.realityDigests(snapshot: expected)).contentRootDigest)

        let staged = try PersistenceController.temporaryDisk(at: candidate.stagingStoreURL)
        #expect(try await staged.planningOwner.captureOperationalReality(at: now) == expected)
        let pattern = try #require(try ModelContext(staged.container).fetch(FetchDescriptor<RecurringTimePattern>()).first)
        #expect(pattern.id == patternID)
        #expect(pattern.lifeAreaID == nil)
    }

    @Test("A backup carries the 보호 일정 카테고리 and round-trips exactly")
    func v8BackupRoundTrips() async throws {
        let snapshot = try await v8Snapshot(lifeAreaID: areaID)
        #expect(snapshot.records(.recurringTimePattern).first?.payload["lifeAreaID"] == .uuid(areaID))
        #expect(try OperationalSnapshotTranslation.toCurrent(snapshot) == snapshot)
        let staged = try await restoreStaged(snapshot, name: "v8-backup")
        #expect(try await staged.planningOwner.captureOperationalReality(at: now) == snapshot)
        let pattern = try #require(try ModelContext(staged.container).fetch(FetchDescriptor<RecurringTimePattern>()).first)
        #expect(pattern.lifeAreaID == areaID)
    }

    @Test("An ID that names no 카테고리 is no issue and restores as it is; a value that is not an ID is refused")
    func danglingCategoryRestoresAndMalformedIsRefused() async throws {
        let snapshot = try await v8Snapshot(lifeAreaID: areaID)
        let gone = UUID()
        let dangling = Self.replacingPattern(snapshot, key: "lifeAreaID", value: .uuid(gone))
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: dangling)
        #expect(report.level == .healthy)
        #expect(report.issues.isEmpty)
        let staged = try await restoreStaged(dangling, name: "dangling")
        #expect(try await staged.planningOwner.captureOperationalReality(at: now) == dangling)
        let pattern = try #require(try ModelContext(staged.container).fetch(FetchDescriptor<RecurringTimePattern>()).first)
        #expect(pattern.lifeAreaID == gone)

        let malformed = Self.replacingPattern(snapshot, key: "lifeAreaID", value: .string("학업"))
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: malformed).issues.contains {
            $0.code == "invalid-recurring-pattern" && $0.severity == .blocking
        })

        // A record that says V7 but carries the V8 key was not written by the V7 build.
        let forged = Self.replacingPattern(try v7Snapshot(), key: "lifeAreaID", value: .null)
        #expect(throws: OperationalRecoveryError.malformedRecord("lifeAreaID")) {
            _ = try OperationalSnapshotTranslation.toCurrent(forged)
        }
    }

    // MARK: helpers

    /// What the V7 build captured: a 카테고리 and one 보호 일정 item, read with the V7 stack.
    private func v7Snapshot() throws -> OperationalRealitySnapshot {
        let schema = Schema(versionedSchema: MaruneSchemaV7.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV7Backup", schema: schema, isStoredInMemoryOnly: true, allowsSave: true,
            groupContainer: .none, cloudKitDatabase: .none
        )])
        let context = container.mainContext
        context.insert(MaruneSchemaV7.LifeArea(id: areaID, name: "학업", createdAt: now))
        context.insert(MaruneSchemaV7.RecurringTimePattern(try patternValue(lifeAreaID: nil)))
        try context.save()
        return try MaruneSchemaV7Records.snapshot(context, capturedAt: now)
    }

    private func v8Snapshot(lifeAreaID: UUID?) async throws -> OperationalRealitySnapshot {
        let source = try PersistenceController.preview()
        let context = source.container.mainContext
        context.insert(LifeArea(id: areaID, name: "학업", createdAt: now))
        context.insert(RecurringTimePattern(try patternValue(lifeAreaID: lifeAreaID)))
        try context.save()
        return try await source.planningOwner.captureOperationalReality(at: now)
    }

    private func patternValue(lifeAreaID: UUID?) throws -> RecurringTimePatternValue {
        try RecurringTimePatternValue(
            id: patternID,
            label: "수업",
            kind: .fixedCommitment,
            weekdays: RecurringWeekdaySet(bitmask: 0b0001010),
            timeShape: .fixed(startMinute: 600, durationMinutes: 120),
            treatment: .unavailable,
            origin: .manual,
            lifeAreaID: lifeAreaID,
            createdAt: now
        )
    }

    private func restoreStaged(
        _ snapshot: OperationalRealitySnapshot,
        name: String
    ) async throws -> PersistenceController {
        let root = temporaryDirectory(name)
        let external = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot)
        let backup = try MaruneBackupService().createBackup(
            snapshot: snapshot, purpose: .portableBackup, integrityReport: report, destinationParent: external
        )
        #expect(backup.manifest.sourceSchemaVersion == "MaruneSchemaV11r2")
        let candidate = try await RestoreCandidateService(
            bootstrap: StoreGenerationBootstrap(maruneRoot: root)
        ).importPortablePackage(from: backup.packageURL, at: now)
        return try PersistenceController.temporaryDisk(at: candidate.stagingStoreURL)
    }

    private static func replacingPattern(
        _ snapshot: OperationalRealitySnapshot,
        key: String,
        value: ExactBackupValue
    ) -> OperationalRealitySnapshot {
        var records = snapshot.recordsByModel
        records[.recurringTimePattern] = snapshot.records(.recurringTimePattern).map { record in
            var payload = record.payload
            payload[key] = value
            return OperationalBackupRecord(modelKind: .recurringTimePattern, id: record.id!, payload: payload)
        }
        return OperationalRealitySnapshot(
            capturedAt: snapshot.capturedAt,
            sourceSchemaVersion: snapshot.sourceSchemaVersion,
            recordsByModel: records
        )
    }

    private func temporaryDirectory(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("marune-v8-recovery-\(name)-\(UUID().uuidString)", isDirectory: true)
    }
}
