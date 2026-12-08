import Foundation
import SwiftData
import Testing
@testable import Marune

/// V10 writes the project of each routine and 보호 일정 item (`projectID`) in every routine and pattern
/// record (2026-11-21), `.null` for none, and reads it as optional. A backup an older build wrote has
/// no such key and restores with no project; an ID that names no project restores as it is and reads
/// as none; a value that is not an ID is refused. Since V11 the current build writes the project too,
/// with the replan bank and the week baselines (`V11RecoveryCompatibilityTests`).
@MainActor
@Suite("V10 backups and backups from the V9 build")
struct V10RecoveryCompatibilityTests {
    private let now = V6RichStoreFixture.now
    private let areaID = V6RichStoreFixture.uuid(991)
    private let projectID = V6RichStoreFixture.uuid(992)
    private let routineID = V6RichStoreFixture.uuid(993)
    private let patternID = V6RichStoreFixture.uuid(994)

    @Test("A backup the V9 build wrote restores into the current schema with every record and no item in a project")
    func v9BackupRestores() async throws {
        let v9 = try v9Snapshot()
        #expect(v9.sourceSchemaVersion == "MaruneSchemaV9")
        #expect(v9.records(.routine).count == 1)
        #expect(v9.records(.recurringTimePattern).count == 1)
        #expect(v9.records(.routine).first?.payload["projectID"] == nil)
        #expect(v9.records(.recurringTimePattern).first?.payload["projectID"] == nil)
        let v10 = try OperationalSnapshotTranslation.toV10(v9)
        #expect(v10.sourceSchemaVersion == "MaruneSchemaV10")
        // Nothing else changes in V10: every record but the routine's and the pattern's, and theirs but
        // the one new key, which is empty.
        for kind in BackupModelKind.allCases where kind != .routine && kind != .recurringTimePattern {
            #expect(v10.records(kind) == v9.records(kind), "\(kind)")
        }
        for kind in [BackupModelKind.routine, .recurringTimePattern] {
            let record = try #require(v10.records(kind).first)
            var payload = record.payload
            #expect(payload.removeValue(forKey: "projectID") == .null, "\(kind)")
            #expect(payload == v9.records(kind).first?.payload, "\(kind)")
        }
        // The current shape is the V10 one with three empty tables (`V11RecoveryCompatibilityTests`).
        let expected = try OperationalSnapshotTranslation.toCurrent(v9)
        #expect(expected == (try OperationalSnapshotTranslation.toCurrent(v10)))

        let root = temporaryDirectory("v9-backup")
        defer { try? FileManager.default.removeItem(at: root) }
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: v9)
        #expect(report.level == .healthy)
        let external = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let backup = try MaruneBackupService().createBackup(
            snapshot: v9, purpose: .portableBackup, integrityReport: report, destinationParent: external
        )
        #expect(backup.manifest.sourceSchemaVersion == "MaruneSchemaV9")
        #expect(try MaruneBackupService().decodeAndValidatePackage(at: backup.packageURL).snapshot == v9)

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
        let context = ModelContext(staged.container)
        let routine = try #require(try context.fetch(FetchDescriptor<Routine>()).first)
        #expect(routine.id == routineID)
        #expect(routine.projectID == nil)
        #expect(routine.lifeArea?.id == areaID)
        let pattern = try #require(try context.fetch(FetchDescriptor<RecurringTimePattern>()).first)
        #expect(pattern.projectID == nil)
        #expect(pattern.lifeAreaID == areaID)
    }

    @Test("A backup from before V9 restores with no item in a project")
    func olderBackupsHaveNoProject() throws {
        let v7 = try v7Snapshot()
        #expect(v7.sourceSchemaVersion == "MaruneSchemaV7")
        let expected = try OperationalSnapshotTranslation.toCurrent(v7)
        #expect(expected.sourceSchemaVersion == "MaruneSchemaV11r2")
        #expect(expected.records(.routine).first?.payload["projectID"] == .null)
        #expect(expected.records(.recurringTimePattern).first?.payload["projectID"] == .null)
        #expect(expected.records(.recurringTimePattern).first?.payload["lifeAreaID"] == .null)
    }

    @Test("A backup carries each item's project and round-trips exactly")
    func v10BackupRoundTrips() async throws {
        let snapshot = try await v10Snapshot(routineProject: projectID, patternProject: projectID)
        #expect(snapshot.sourceSchemaVersion == "MaruneSchemaV11r2")
        #expect(snapshot.records(.routine).first?.payload["projectID"] == .uuid(projectID))
        #expect(snapshot.records(.recurringTimePattern).first?.payload["projectID"] == .uuid(projectID))
        #expect(try OperationalSnapshotTranslation.toCurrent(snapshot) == snapshot)
        let staged = try await restoreStaged(snapshot, name: "v10-backup")
        #expect(try await staged.planningOwner.captureOperationalReality(at: now) == snapshot)
        let context = ModelContext(staged.container)
        #expect(try context.fetch(FetchDescriptor<Routine>()).first?.projectID == projectID)
        #expect(try context.fetch(FetchDescriptor<RecurringTimePattern>()).first?.projectID == projectID)

        // An item with no project writes the key as empty.
        let none = try await v10Snapshot(routineProject: nil, patternProject: nil)
        #expect(none.records(.routine).first?.payload["projectID"] == .null)
        #expect(none.records(.recurringTimePattern).first?.payload["projectID"] == .null)
    }

    @Test("An ID that names no project is no issue and restores as it is; a value that is not an ID is refused")
    func danglingProjectRestoresAndMalformedIsRefused() async throws {
        let snapshot = try await v10Snapshot(routineProject: projectID, patternProject: projectID)
        let gone = UUID()
        let dangling = Self.replacing(
            Self.replacing(snapshot, .routine, key: "projectID", value: .uuid(gone)),
            .recurringTimePattern, key: "projectID", value: .uuid(gone)
        )
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: dangling)
        #expect(report.level == .healthy)
        #expect(report.issues.isEmpty)
        let staged = try await restoreStaged(dangling, name: "dangling")
        #expect(try await staged.planningOwner.captureOperationalReality(at: now) == dangling)
        let context = ModelContext(staged.container)
        #expect(try context.fetch(FetchDescriptor<Routine>()).first?.projectID == gone)
        #expect(try context.fetch(FetchDescriptor<RecurringTimePattern>()).first?.projectID == gone)

        let malformedRoutine = Self.replacing(snapshot, .routine, key: "projectID", value: .string("졸업"))
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: malformedRoutine).issues.contains {
            $0.code == "invalid-routine-project" && $0.severity == .blocking
        })
        let malformedPattern = Self.replacing(snapshot, .recurringTimePattern, key: "projectID", value: .string("졸업"))
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: malformedPattern).issues.contains {
            $0.code == "invalid-recurring-pattern" && $0.severity == .blocking
        })

        // A record that says V9 but carries the V10 key was not written by the V9 build.
        for kind in [BackupModelKind.routine, .recurringTimePattern] {
            let forged = Self.replacing(try v9Snapshot(), kind, key: "projectID", value: .null)
            #expect(throws: OperationalRecoveryError.malformedRecord("projectID")) {
                _ = try OperationalSnapshotTranslation.toCurrent(forged)
            }
        }
    }

    // MARK: helpers

    /// What the V9 build captured: a 카테고리, a project, a routine, and one 보호 일정 item in the
    /// 카테고리, read with the V9 stack.
    private func v9Snapshot() throws -> OperationalRealitySnapshot {
        let schema = Schema(versionedSchema: MaruneSchemaV9.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV9Backup", schema: schema, isStoredInMemoryOnly: true, allowsSave: true,
            groupContainer: .none, cloudKitDatabase: .none
        )])
        let context = container.mainContext
        let area = MaruneSchemaV9.LifeArea(id: areaID, name: "학업", createdAt: now, colorHex: "#1B76E7")
        context.insert(area)
        context.insert(MaruneSchemaV9.Project(
            id: projectID, title: "졸업", status: .active, paceState: .frontline, lifeArea: area, createdAt: now
        ))
        context.insert(MaruneSchemaV9.Routine(
            id: routineID, title: "논문 읽기", normalMinutes: 30, reducedMinutes: 15, minimumMinutes: 5,
            targetOccurrencesPerWeek: 3, lifeArea: area, createdAt: now
        ))
        context.insert(MaruneSchemaV9.RecurringTimePattern(try patternValue(lifeAreaID: areaID, projectID: nil)))
        try context.save()
        return try MaruneSchemaV9Records.snapshot(context, capturedAt: now)
    }

    /// What the V7 build captured from a routine and a 보호 일정 item, with no 보호 일정 카테고리.
    private func v7Snapshot() throws -> OperationalRealitySnapshot {
        let schema = Schema(versionedSchema: MaruneSchemaV7.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV7Backup", schema: schema, isStoredInMemoryOnly: true, allowsSave: true,
            groupContainer: .none, cloudKitDatabase: .none
        )])
        let context = container.mainContext
        let area = MaruneSchemaV7.LifeArea(id: areaID, name: "학업", createdAt: now)
        context.insert(area)
        context.insert(MaruneSchemaV7.Routine(
            id: routineID, title: "논문 읽기", normalMinutes: 30, reducedMinutes: 15, minimumMinutes: 5,
            targetOccurrencesPerWeek: 3, lifeArea: area, createdAt: now
        ))
        context.insert(MaruneSchemaV7.RecurringTimePattern(try patternValue(lifeAreaID: nil, projectID: nil)))
        try context.save()
        return try MaruneSchemaV7Records.snapshot(context, capturedAt: now)
    }

    /// What the current build captures: the same items, the routine and the pattern in `projectID`.
    private func v10Snapshot(routineProject: UUID?, patternProject: UUID?) async throws -> OperationalRealitySnapshot {
        let source = try PersistenceController.preview()
        let context = source.container.mainContext
        let area = LifeArea(id: areaID, name: "학업", createdAt: now, colorHex: "#1B76E7")
        context.insert(area)
        context.insert(Project(
            id: projectID, title: "졸업", status: .active, paceState: .frontline, lifeArea: area, createdAt: now
        ))
        context.insert(Routine(
            id: routineID, title: "논문 읽기", normalMinutes: 30, reducedMinutes: 15, minimumMinutes: 5,
            targetOccurrencesPerWeek: 3, lifeArea: area, projectID: routineProject, createdAt: now
        ))
        context.insert(RecurringTimePattern(try patternValue(lifeAreaID: areaID, projectID: patternProject)))
        try context.save()
        return try await source.planningOwner.captureOperationalReality(at: now)
    }

    private func patternValue(lifeAreaID: UUID?, projectID: UUID?) throws -> RecurringTimePatternValue {
        try RecurringTimePatternValue(
            id: patternID,
            label: "세미나",
            kind: .fixedCommitment,
            weekdays: RecurringWeekdaySet(bitmask: 0b0000100),
            timeShape: .fixed(startMinute: 900, durationMinutes: 90),
            treatment: .unavailable,
            origin: .manual,
            lifeAreaID: lifeAreaID,
            projectID: projectID,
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

    private static func replacing(
        _ snapshot: OperationalRealitySnapshot,
        _ kind: BackupModelKind,
        key: String,
        value: ExactBackupValue
    ) -> OperationalRealitySnapshot {
        var records = snapshot.recordsByModel
        records[kind] = snapshot.records(kind).map { record in
            var payload = record.payload
            payload[key] = value
            return OperationalBackupRecord(modelKind: kind, id: record.id!, payload: payload)
        }
        return OperationalRealitySnapshot(
            capturedAt: snapshot.capturedAt,
            sourceSchemaVersion: snapshot.sourceSchemaVersion,
            recordsByModel: records
        )
    }

    private func temporaryDirectory(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("marune-v10-recovery-\(name)-\(UUID().uuidString)", isDirectory: true)
    }
}
