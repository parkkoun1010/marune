import Foundation
import SwiftData
import Testing
@testable import Marune

/// V9 writes each 카테고리's color (`colorHex`) in every 카테고리 record (2026-11-21), `.null` for
/// none, and reads it as optional. A backup an older build wrote has no such key and restores with
/// the colors its 카테고리 drew there: the first eight active ones in list order take the presets in
/// order, and the others none. A value that is not "#RRGGBB" is refused. Since V10 the current build
/// writes the color too, with the project of each routine and 보호 일정 item
/// (`V10RecoveryCompatibilityTests`).
@MainActor
@Suite("V9 backups and backups from the V8 build")
struct V9RecoveryCompatibilityTests {
    private let now = V6RichStoreFixture.now
    private let patternID = V6RichStoreFixture.uuid(962)
    private let presets = LifeAreaColor.presets.map(\.hex)

    /// Ten 카테고리, nine active and one archived, made in an order that is not the list's.
    private var areas: [(id: UUID, name: String, order: Int, archived: Bool)] {
        [
            (V6RichStoreFixture.uuid(970), "옛 카테고리", 0, true),
            (V6RichStoreFixture.uuid(971), "건강", 1, false),
            (V6RichStoreFixture.uuid(972), "학업", 0, false),
            (V6RichStoreFixture.uuid(973), "음악", 2, false),
            (V6RichStoreFixture.uuid(974), "운동", 3, false),
            (V6RichStoreFixture.uuid(975), "독서", 4, false),
            (V6RichStoreFixture.uuid(976), "쉼", 5, false),
            (V6RichStoreFixture.uuid(977), "여행", 6, false),
            (V6RichStoreFixture.uuid(978), "요리", 7, false),
            (V6RichStoreFixture.uuid(979), "사진", 8, false),
        ]
    }

    /// The colors the ten drew in V8: by sort order, the first eight active ones.
    private var expectedColors: [UUID: String?] {
        let uuid = V6RichStoreFixture.uuid
        return [
            uuid(972): presets[0], uuid(971): presets[1], uuid(973): presets[2], uuid(974): presets[3],
            uuid(975): presets[4], uuid(976): presets[5], uuid(977): presets[6], uuid(978): presets[7],
            uuid(979): nil, uuid(970): nil,
        ]
    }

    @Test("A backup the V8 build wrote restores into the current schema with every record and each 카테고리 in the color it drew")
    func v8BackupRestores() async throws {
        let v8 = try v8Snapshot()
        #expect(v8.sourceSchemaVersion == "MaruneSchemaV8")
        #expect(v8.records(.lifeArea).count == 10)
        #expect(v8.records(.lifeArea).allSatisfy { $0.payload["colorHex"] == nil })
        let v9 = try OperationalSnapshotTranslation.toV9(v8)
        #expect(v9.sourceSchemaVersion == "MaruneSchemaV9")
        #expect(colors(v9) == expectedColors)
        // Nothing else changes in V9: every record but the 카테고리's, and theirs but the color.
        for kind in BackupModelKind.allCases where kind != .lifeArea {
            #expect(v9.records(kind) == v8.records(kind), "\(kind)")
        }
        for record in v9.records(.lifeArea) {
            var payload = record.payload
            payload.removeValue(forKey: "colorHex")
            #expect(payload == v8.records(.lifeArea).first { $0.stableID == record.stableID }?.payload)
        }
        // The current shape is the V9 one with no project (`V10RecoveryCompatibilityTests`).
        let expected = try OperationalSnapshotTranslation.toCurrent(v8)
        #expect(expected == (try OperationalSnapshotTranslation.toCurrent(v9)))
        #expect(colors(expected) == expectedColors)

        let root = temporaryDirectory("v8-backup")
        defer { try? FileManager.default.removeItem(at: root) }
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: v8)
        #expect(report.level == .healthy)
        let external = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let backup = try MaruneBackupService().createBackup(
            snapshot: v8, purpose: .portableBackup, integrityReport: report, destinationParent: external
        )
        #expect(backup.manifest.sourceSchemaVersion == "MaruneSchemaV8")
        #expect(try MaruneBackupService().decodeAndValidatePackage(at: backup.packageURL).snapshot == v8)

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
        let stored = try ModelContext(staged.container).fetch(FetchDescriptor<LifeArea>())
        #expect(Dictionary(uniqueKeysWithValues: stored.map { ($0.id, $0.colorHex) }) == expectedColors)
        let pattern = try #require(try ModelContext(staged.container).fetch(FetchDescriptor<RecurringTimePattern>()).first)
        #expect(pattern.lifeAreaID == V6RichStoreFixture.uuid(972))
    }

    @Test("A backup from before V8 takes the same colors")
    func olderBackupsTakeTheListColors() throws {
        let v7 = try v7Snapshot()
        #expect(v7.sourceSchemaVersion == "MaruneSchemaV7")
        let expected = try OperationalSnapshotTranslation.toCurrent(v7)
        #expect(expected.sourceSchemaVersion == "MaruneSchemaV11r2")
        #expect(colors(expected) == expectedColors)
        #expect(expected.records(.recurringTimePattern).first?.payload["lifeAreaID"] == .null)
    }

    @Test("A backup carries each 카테고리's color, a picked one and none too, and round-trips exactly")
    func v9BackupRoundTrips() async throws {
        let source = try PersistenceController.preview()
        let context = source.container.mainContext
        let picked = V6RichStoreFixture.uuid(981), none = V6RichStoreFixture.uuid(982)
        let archived = V6RichStoreFixture.uuid(983)
        context.insert(LifeArea(id: picked, name: "학업", sortOrder: 0, createdAt: now, colorHex: "#2A9D8F"))
        context.insert(LifeArea(id: none, name: "쉼", sortOrder: 1, createdAt: now))
        context.insert(LifeArea(
            id: archived, name: "옛 카테고리", sortOrder: 0, createdAt: now, archivedAt: now,
            colorHex: presets[3]
        ))
        try context.save()
        let snapshot = try await source.planningOwner.captureOperationalReality(at: now)
        #expect(snapshot.sourceSchemaVersion == "MaruneSchemaV11r2")
        #expect(colors(snapshot) == [picked: "#2A9D8F", none: nil, archived: presets[3]])
        #expect(snapshot.records(.lifeArea).allSatisfy { $0.payload["colorHex"] != nil })
        #expect(try OperationalSnapshotTranslation.toCurrent(snapshot) == snapshot)

        let staged = try await restoreStaged(snapshot, name: "v9-backup")
        #expect(try await staged.planningOwner.captureOperationalReality(at: now) == snapshot)
        let stored = try ModelContext(staged.container).fetch(FetchDescriptor<LifeArea>())
        #expect(Dictionary(uniqueKeysWithValues: stored.map { ($0.id, $0.colorHex) })
            == [picked: "#2A9D8F", none: nil, archived: presets[3]])
    }

    @Test("A color that is not #RRGGBB is refused, and a V8 record that has a color was not written by V8")
    func malformedColorIsRefused() async throws {
        let source = try PersistenceController.preview()
        source.container.mainContext.insert(LifeArea(name: "학업", createdAt: now, colorHex: presets[0]))
        try source.container.mainContext.save()
        let snapshot = try await source.planningOwner.captureOperationalReality(at: now)
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot).issues.isEmpty)
        for value in [ExactBackupValue.string("#1b76e7"), .string("1B76E7"), .string("파랑"), .integer("1")] {
            let malformed = Self.replacingAreas(snapshot, key: "colorHex", value: value)
            #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: malformed).issues.contains {
                $0.code == "invalid-life-area-color" && $0.severity == .blocking
            }, "\(value)")
        }

        let forged = Self.replacingAreas(try v8Snapshot(), key: "colorHex", value: .null)
        #expect(throws: OperationalRecoveryError.malformedRecord("colorHex")) {
            _ = try OperationalSnapshotTranslation.toCurrent(forged)
        }
    }

    // MARK: helpers

    private func colors(_ snapshot: OperationalRealitySnapshot) -> [UUID: String?] {
        Dictionary(uniqueKeysWithValues: snapshot.records(.lifeArea).compactMap { record in
            record.id.map { ($0, record.payload["colorHex"]?.stringValue) }
        })
    }

    /// What the V8 build captured: ten 카테고리 and one 보호 일정 item in 학업, read with the V8 stack.
    private func v8Snapshot() throws -> OperationalRealitySnapshot {
        let schema = Schema(versionedSchema: MaruneSchemaV8.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV8Backup", schema: schema, isStoredInMemoryOnly: true, allowsSave: true,
            groupContainer: .none, cloudKitDatabase: .none
        )])
        let context = container.mainContext
        for area in areas {
            context.insert(MaruneSchemaV8.LifeArea(
                id: area.id, name: area.name, sortOrder: area.order, createdAt: now,
                archivedAt: area.archived ? now : nil
            ))
        }
        context.insert(MaruneSchemaV8.RecurringTimePattern(try patternValue(lifeAreaID: V6RichStoreFixture.uuid(972))))
        try context.save()
        return try MaruneSchemaV8Records.snapshot(context, capturedAt: now)
    }

    /// What the V7 build captured from the same 카테고리, with no 보호 일정 카테고리.
    private func v7Snapshot() throws -> OperationalRealitySnapshot {
        let schema = Schema(versionedSchema: MaruneSchemaV7.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV7Backup", schema: schema, isStoredInMemoryOnly: true, allowsSave: true,
            groupContainer: .none, cloudKitDatabase: .none
        )])
        let context = container.mainContext
        for area in areas {
            context.insert(MaruneSchemaV7.LifeArea(
                id: area.id, name: area.name, sortOrder: area.order, createdAt: now,
                archivedAt: area.archived ? now : nil
            ))
        }
        context.insert(MaruneSchemaV7.RecurringTimePattern(try patternValue(lifeAreaID: nil)))
        try context.save()
        return try MaruneSchemaV7Records.snapshot(context, capturedAt: now)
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

    private static func replacingAreas(
        _ snapshot: OperationalRealitySnapshot,
        key: String,
        value: ExactBackupValue
    ) -> OperationalRealitySnapshot {
        var records = snapshot.recordsByModel
        records[.lifeArea] = snapshot.records(.lifeArea).map { record in
            var payload = record.payload
            payload[key] = value
            return OperationalBackupRecord(modelKind: .lifeArea, id: record.id!, payload: payload)
        }
        return OperationalRealitySnapshot(
            capturedAt: snapshot.capturedAt,
            sourceSchemaVersion: snapshot.sourceSchemaVersion,
            recordsByModel: records
        )
    }

    private func temporaryDirectory(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("marune-v9-recovery-\(name)-\(UUID().uuidString)", isDirectory: true)
    }
}
