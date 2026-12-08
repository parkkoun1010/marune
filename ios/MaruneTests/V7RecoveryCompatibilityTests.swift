import Foundation
import SwiftData
import Testing
@testable import Marune

/// V7 writes the two 세부 카테고리 keys in every project and work-item record. A backup the V6 build
/// wrote has none of them and still restores; V5 and older stay refused (see the V6 recovery tests).
/// Since V8 the current build writes them too, with the 보호 일정 카테고리 (`V8RecoveryCompatibilityTests`).
@MainActor
@Suite("V7 backups and backups from the V6 build")
struct V7RecoveryCompatibilityTests {
    private let now = V6RichStoreFixture.now

    @Test("A backup the V6 build wrote restores into the current schema with every record and no 세부 카테고리")
    func v6BackupRestores() async throws {
        let golden = try V6GoldenSnapshot.snapshot()
        let expected = try OperationalSnapshotTranslation.toCurrent(golden)
        #expect(expected.sourceSchemaVersion == "MaruneSchemaV11r2")
        let root = temporaryDirectory("v6-backup")
        defer { try? FileManager.default.removeItem(at: root) }
        let bootstrap = StoreGenerationBootstrap(maruneRoot: root)
        guard case .active(let active, _) = try bootstrap.bootstrap(at: now) else {
            Issue.record("Expected an active generation")
            return
        }
        let persistence = try PersistenceController.temporaryDisk(at: bootstrap.storeURL(active))
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: golden)
        #expect(report.level == .healthy)
        let external = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let backup = try MaruneBackupService().createBackup(
            snapshot: golden, purpose: .portableBackup, integrityReport: report, destinationParent: external
        )
        #expect(backup.manifest.sourceSchemaVersion == "MaruneSchemaV6")
        // The package reads back exactly as the V6 build wrote it.
        #expect(try MaruneBackupService().decodeAndValidatePackage(at: backup.packageURL).snapshot == golden)

        let candidate = try await RestoreCandidateService(bootstrap: bootstrap)
            .importPortablePackage(from: backup.packageURL, at: now)
        let candidateDescriptor = StoreGenerationDescriptor(
            version: StoreGenerationDescriptor.version,
            generationID: candidate.candidateGenerationID,
            locationKind: .managedGeneration,
            relativeStorePath: "generations/\(candidate.candidateGenerationID.uuidString.lowercased())/Marune.store",
            createdAt: MaruneBackupCodec.exactDate(now),
            origin: .restoredBackup
        )
        #expect(try bootstrap.schemaVersion(candidateDescriptor) == .v11)
        let seal = try bootstrap.readSeal(candidate.candidateGenerationID)
        #expect(seal.schemaVersion == .v11)
        #expect(seal.backupPackageRootDigest == backup.manifest.packageRootDigest)
        let expectedDigests = try MaruneBackupCodec.realityDigests(snapshot: expected)
        #expect(seal.importedBaseContentDigest == expectedDigests.contentRootDigest)
        #expect(candidate.contentRootDigest == expectedDigests.contentRootDigest)

        let staged = try PersistenceController.temporaryDisk(at: candidate.stagingStoreURL)
        #expect(try await staged.planningOwner.captureOperationalReality(at: now) == expected)
        let stagedContext = ModelContext(staged.container)
        #expect(try stagedContext.fetch(FetchDescriptor<Project>()).allSatisfy { $0.activityCategory == nil })
        #expect(try stagedContext.fetch(FetchDescriptor<WorkItem>()).allSatisfy {
            $0.standaloneActivityCategory == nil
        })

        // Approved and activated at the next launch, the store holds the V6 records and one restore event.
        let coordinator = RestorePreparationCoordinator(
            store: persistence.planningOwner,
            gate: persistence.operationalGate,
            bootstrap: bootstrap,
            activeGeneration: active
        )
        let current = try await persistence.planningOwner.captureOperationalReality(at: now)
        let approval = try coordinator.makeApproval(candidate: candidate, currentSnapshot: current, at: now)
        _ = try await coordinator.prepare(candidate: candidate, approval: approval)
        guard case .active(let restored, notice: .some(.succeeded)) = try bootstrap.bootstrap(
            at: now.addingTimeInterval(1)
        ) else {
            Issue.record("The V6 backup must activate")
            return
        }
        #expect(restored.generationID == candidate.candidateGenerationID)
        let reopened = try PersistenceController.temporaryDisk(at: bootstrap.storeURL(restored))
        let restoredSnapshot = try await reopened.planningOwner.captureOperationalReality(at: now)
        for kind in BackupModelKind.allCases where kind != .planningTrustEvent {
            #expect(restoredSnapshot.records(kind) == expected.records(kind), "\(kind)")
        }
        #expect(restoredSnapshot.records(.planningTrustEvent).count
            == expected.records(.planningTrustEvent).count + 1)
    }

    @Test("A backup with 세부 카테고리 on a project and a task round-trips exactly")
    func v7BackupRoundTrips() async throws {
        let snapshot = try await v7Snapshot()
        let ids = Self.ids
        func payload(_ kind: BackupModelKind, _ id: UUID) -> [String: ExactBackupValue]? {
            snapshot.records(kind).first { $0.id == id }?.payload
        }
        #expect(payload(.project, ids.project)?["activityCategoryID"] == .uuid(ids.category))
        #expect(payload(.workItem, ids.task)?["standaloneActivityCategoryID"] == .uuid(ids.category))
        #expect(payload(.workItem, ids.step)?["standaloneActivityCategoryID"] == .null)
        #expect(try OperationalSnapshotTranslation.toCurrent(snapshot) == snapshot)
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot)
        #expect(report.level == .healthy)

        let root = temporaryDirectory("v7-backup")
        defer { try? FileManager.default.removeItem(at: root) }
        let external = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let backup = try MaruneBackupService().createBackup(
            snapshot: snapshot, purpose: .portableBackup, integrityReport: report, destinationParent: external
        )
        #expect(backup.manifest.sourceSchemaVersion == "MaruneSchemaV11r2")
        #expect(try MaruneBackupService().decodeAndValidatePackage(at: backup.packageURL).snapshot == snapshot)

        let candidate = try await RestoreCandidateService(
            bootstrap: StoreGenerationBootstrap(maruneRoot: root)
        ).importPortablePackage(from: backup.packageURL, at: now)
        let staged = try PersistenceController.temporaryDisk(at: candidate.stagingStoreURL)
        #expect(try await staged.planningOwner.captureOperationalReality(at: now) == snapshot)
        let context = ModelContext(staged.container)
        let project = try #require(try context.fetch(FetchDescriptor<Project>()).first { $0.id == ids.project })
        #expect(project.activityCategory?.id == ids.category)
        let items = try context.fetch(FetchDescriptor<WorkItem>())
        #expect(items.first { $0.id == ids.task }?.standaloneActivityCategory?.id == ids.category)
        #expect(items.first { $0.id == ids.step }?.effectiveActivityCategory?.id == ids.category)
    }

    @Test("V6 records that already carry a V7 key, a dangling 세부 카테고리, or a step with one are refused")
    func malformedSubcategoriesAreRefused() async throws {
        let golden = try V6GoldenSnapshot.snapshot()
        let forged = Self.replacing(golden, .project, key: "activityCategoryID", value: .null)
        #expect(throws: OperationalRecoveryError.malformedRecord("activityCategoryID")) {
            _ = try OperationalSnapshotTranslation.toCurrent(forged)
        }

        let snapshot = try await v7Snapshot()
        let dangling = Self.replacing(snapshot, .project, key: "activityCategoryID", value: .uuid(UUID()))
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: dangling).issues.contains {
            $0.code == "missing-category" && $0.severity == .blocking && $0.modelKind == .project
        })
        let stepWithOne = Self.replacing(
            snapshot, .workItem, id: Self.ids.step, key: "standaloneActivityCategoryID",
            value: .uuid(Self.ids.category)
        )
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: stepWithOne).issues.contains {
            $0.code == "invalid-work-item-category" && $0.severity == .blocking
        })

        let root = temporaryDirectory("v7-refused")
        defer { try? FileManager.default.removeItem(at: root) }
        let importer = OperationalSnapshotImporter()
        #expect(throws: OperationalRecoveryError.invalidRelationship("activityCategoryID")) {
            try importer.importSnapshot(dangling, to: root.appendingPathComponent("dangling/Marune.store"))
        }
        #expect(throws: OperationalRecoveryError.invalidRelationship("workItemOwnership")) {
            try importer.importSnapshot(stepWithOne, to: root.appendingPathComponent("step/Marune.store"))
        }
    }

    // MARK: helpers

    private static let ids = (
        area: V6RichStoreFixture.uuid(901),
        category: V6RichStoreFixture.uuid(902),
        project: V6RichStoreFixture.uuid(903),
        step: V6RichStoreFixture.uuid(904),
        task: V6RichStoreFixture.uuid(905)
    )

    private func v7Snapshot() async throws -> OperationalRealitySnapshot {
        let source = try PersistenceController.preview()
        let context = source.container.mainContext
        let area = LifeArea(id: Self.ids.area, name: "창작", createdAt: now)
        let composing = ActivityCategory(id: Self.ids.category, name: "작곡", lifeArea: area, createdAt: now)
        let project = Project(
            id: Self.ids.project, title: "앨범", status: .active, lifeArea: area,
            activityCategory: composing, createdAt: now
        )
        let step = WorkItem(id: Self.ids.step, title: "녹음", project: project, createdAt: now)
        let task = WorkItem(
            id: Self.ids.task, title: "가사", standaloneLifeArea: area,
            standaloneActivityCategory: composing, createdAt: now
        )
        context.insert(area)
        context.insert(composing)
        context.insert(project)
        context.insert(step)
        context.insert(task)
        try context.save()
        return try await source.planningOwner.captureOperationalReality(at: now)
    }

    private static func replacing(
        _ snapshot: OperationalRealitySnapshot,
        _ kind: BackupModelKind,
        id: UUID? = nil,
        key: String,
        value: ExactBackupValue
    ) -> OperationalRealitySnapshot {
        var records = snapshot.recordsByModel
        records[kind] = snapshot.records(kind).enumerated().map { index, record in
            guard id.map({ record.id == $0 }) ?? (index == 0), let recordID = record.id else { return record }
            var payload = record.payload
            payload[key] = value
            return OperationalBackupRecord(modelKind: kind, id: recordID, payload: payload)
        }
        return OperationalRealitySnapshot(
            capturedAt: snapshot.capturedAt,
            sourceSchemaVersion: snapshot.sourceSchemaVersion,
            recordsByModel: records
        )
    }

    private func temporaryDirectory(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("marune-v7-recovery-\(name)-\(UUID().uuidString)", isDirectory: true)
    }
}
