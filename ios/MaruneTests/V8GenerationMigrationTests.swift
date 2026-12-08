import Foundation
import SwiftData
import Testing
@testable import Marune

/// V7 → V8 adds an optional 카테고리 to 보호 일정 items (2026-11-20). A V7 store becomes a new V8
/// generation only when every record arrived with the new value empty, before and after a reopen,
/// with the same integrity issues, and a failure leaves the V7 generation in use. Since V9 is
/// current, a V8 generation is read with the V8 stack (`MaruneSchemaV8Records`): the current stack
/// would migrate it in place.
@MainActor
@Suite("V7 to V8 generation-staged migration")
struct V8GenerationMigrationTests {
    @Test("V8 is V7's thirteen classes and a new pattern class with a plain 카테고리 ID")
    func schemaContract() {
        #expect(MaruneSchemaV8.versionIdentifier == Schema.Version(8, 0, 0))
        #expect(MaruneSchemaV8.models.count == 14)
        let names = { (models: [any PersistentModel.Type]) in
            Set(models.map { String(describing: $0) })
        }
        #expect(names(MaruneSchemaV8.models) == names(MaruneSchemaV7.models))
        #expect(MaruneSchemaV8.LifeArea.self == MaruneSchemaV7.LifeArea.self)
        #expect(MaruneSchemaV8.ScheduledBlock.self == MaruneSchemaV7.ScheduledBlock.self)
        #expect(MaruneSchemaV8.WorkItem.self == MaruneSchemaV7.WorkItem.self)
        #expect(MaruneSchemaV8.RecurringTimePattern.self != MaruneSchemaV7.RecurringTimePattern.self)
        // V9 kept V8's pattern class; V10 has its own (`V10GenerationMigrationTests`).
        #expect(MaruneSchemaV9.RecurringTimePattern.self == MaruneSchemaV8.RecurringTimePattern.self)
        // Not a relationship: nothing in the pattern points at a model.
        let entity = Schema(versionedSchema: MaruneSchemaV8.self).entities
            .first { $0.name == "RecurringTimePattern" }
        #expect(entity?.relationships.isEmpty == true)
        #expect(entity?.attributes.contains { $0.name == "lifeAreaID" } == true)
    }

    @Test("A rich V7 store becomes a sealed V8 generation with every record, and no 보호 일정 카테고리")
    func richV7StoreMigrates() async throws {
        let fixture = try V8MigrationFixture()
        defer { fixture.remove() }
        let (v7, ids) = try fixture.makeV7Generation()
        let v7URL = try fixture.bootstrap.storeURL(v7)
        let v7Bytes = try fixture.storeArtifactBytes(v7URL)
        let v7Snapshot = try fixture.readV7(v7)
        // The V7-only values are there to be carried.
        #expect(v7Snapshot.records(.project).contains { $0.payload["activityCategoryID"] == .uuid(ids.readingCategoryID) })
        #expect(v7Snapshot.records(.recurringTimePattern).allSatisfy { $0.payload["lifeAreaID"] == nil })
        let expected = try OperationalSnapshotTranslation.toV8(v7Snapshot)
        let expectedIssues = try OperationalIntegrityEvaluator().evaluate(snapshot: expected, asOf: fixture.now).issues
        #expect(expectedIssues.contains { $0.code == "missing-routine" })

        let result = try V8StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
            .prepareActiveGeneration(v7, at: fixture.now)

        #expect(result.didMigrate)
        #expect(result.activeGeneration.generationID != v7.generationID)
        #expect(try fixture.bootstrap.readPointer().activeGeneration == result.activeGeneration)
        #expect(try fixture.bootstrap.schemaVersion(result.activeGeneration) == .v8)
        let seal = try fixture.bootstrap.readSeal(result.activeGeneration.generationID)
        #expect(seal.schemaVersion == .v8)
        #expect(seal.origin == .schemaMigration)
        // The V7 generation was never opened: its files and marker are as they were.
        #expect(try fixture.storeArtifactBytes(v7URL) == v7Bytes)
        #expect(try fixture.bootstrap.schemaVersion(v7) == .v7)

        let current = try fixture.openV8(result.activeGeneration)
        let actual = try MaruneSchemaV8Records.snapshot(current.mainContext, capturedAt: fixture.now)
        #expect(actual == expected)
        #expect(actual.modelCounts == v7Snapshot.modelCounts)
        for kind in BackupModelKind.allCases {
            #expect(
                Set(actual.records(kind).map(\.stableID)) == Set(v7Snapshot.records(kind).map(\.stableID)),
                "\(kind)"
            )
        }
        // Every record equals the V7 record with the one new key, empty.
        for kind in BackupModelKind.allCases where kind != .recurringTimePattern {
            #expect(actual.records(kind) == v7Snapshot.records(kind), "\(kind)")
        }
        for record in actual.records(.recurringTimePattern) {
            var payload = record.payload
            #expect(payload.removeValue(forKey: "lifeAreaID") == .null)
            #expect(payload == v7Snapshot.records(.recurringTimePattern).first { $0.stableID == record.stableID }?.payload)
        }
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: actual, asOf: fixture.now).issues
            == expectedIssues)

        let context = current.mainContext
        let patterns = try context.fetch(FetchDescriptor<MaruneSchemaV8.RecurringTimePattern>())
        #expect(!patterns.isEmpty)
        #expect(patterns.allSatisfy { $0.lifeAreaID == nil })
        let project = try #require(try context.fetch(FetchDescriptor<MaruneSchemaV8.Project>()).first {
            $0.id == ids.projectID
        })
        #expect(project.activityCategory?.id == ids.readingCategoryID)
        let task = try #require(try context.fetch(FetchDescriptor<MaruneSchemaV8.WorkItem>()).first {
            $0.id == ids.taskID
        })
        #expect(task.standaloneActivityCategory?.id == ids.exerciseCategoryID)

        let relaunched = try V8StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
            .prepareActiveGeneration(result.activeGeneration, at: fixture.now.addingTimeInterval(60))
        #expect(!relaunched.didMigrate)
        #expect(relaunched.activeGeneration == result.activeGeneration)
    }

    @Test("A candidate that differs from the V7 records fails closed and leaves V7 in use")
    func candidateCorruptionKeepsV7() throws {
        let fixture = try V8MigrationFixture()
        defer { fixture.remove() }
        let (v7, _) = try fixture.makeV7Generation()
        let v7URL = try fixture.bootstrap.storeURL(v7)
        let v7Bytes = try fixture.storeArtifactBytes(v7URL)
        let directories = try fixture.generationDirectories()

        // A 카테고리 set on a pattern in the candidate is a difference too.
        #expect(throws: V8StoreGenerationMigrationError.candidateValidationFailed) {
            try V8StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap,
                afterCandidateMigration: { context in
                    guard let pattern = try context.fetch(
                        FetchDescriptor<MaruneSchemaV8.RecurringTimePattern>()
                    ).first else { return }
                    pattern.lifeAreaID = V6RichStoreFixture.uuid(1)
                    try context.save()
                }
            ).prepareActiveGeneration(v7, at: fixture.now)
        }
        #expect(try fixture.bootstrap.readPointer().activeGeneration == v7)
        #expect(try fixture.bootstrap.schemaVersion(v7) == .v7)
        #expect(try fixture.storeArtifactBytes(v7URL) == v7Bytes)
        #expect(try fixture.generationDirectories() == directories)

        #expect(throws: V8StoreGenerationMigrationError.candidateValidationFailed) {
            try V8StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap,
                afterCandidateMigration: { context in
                    guard let block = try context.fetch(FetchDescriptor<MaruneSchemaV8.ScheduledBlock>()).first else {
                        return
                    }
                    block.title = "주입된 후보 손상"
                    try context.save()
                }
            ).prepareActiveGeneration(v7, at: fixture.now)
        }
        #expect(try fixture.bootstrap.readPointer().activeGeneration == v7)
        #expect(try fixture.generationDirectories() == directories)
    }

    @Test("A failure after the pointer switch puts the pointer back on V7 before the candidate goes")
    func pointerCommitFailureRestoresV7() throws {
        let fixture = try V8MigrationFixture()
        defer { fixture.remove() }
        let (v7, _) = try fixture.makeV7Generation()
        let directories = try fixture.generationDirectories()
        let failing = StoreGenerationBootstrap(
            maruneRoot: fixture.root,
            afterPointerCommit: { descriptor in
                if descriptor.generationID != v7.generationID { throw V8InjectedPointerFailure() }
            }
        )

        #expect(throws: V8StoreGenerationMigrationError.candidateValidationFailed) {
            try V8StoreGenerationMigrationCoordinator(bootstrap: failing)
                .prepareActiveGeneration(v7, at: fixture.now)
        }
        #expect(try fixture.bootstrap.readPointer().activeGeneration == v7)
        #expect(try fixture.bootstrap.readPreviousPointer().activeGeneration == v7)
        #expect(try fixture.generationDirectories() == directories)
    }

    @Test("A forged V8 marker, or a V8 seal without its marker, fails closed, and earlier steps refuse V8")
    func ambiguousSchemaEvidenceFailsClosed() throws {
        let fixture = try V8MigrationFixture()
        defer { fixture.remove() }
        let (v7, _) = try fixture.makeV7Generation()
        let v7URL = try fixture.bootstrap.storeURL(v7)
        let v7Bytes = try fixture.storeArtifactBytes(v7URL)

        try fixture.bootstrap.writeSchemaVersion(.v8, for: v7)
        #expect(throws: V8StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V8StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
                .prepareActiveGeneration(v7, at: fixture.now)
        }
        #expect(try fixture.storeArtifactBytes(v7URL) == v7Bytes)
        #expect(try fixture.bootstrap.readPointer().activeGeneration == v7)

        try fixture.bootstrap.writeSchemaVersion(.v7, for: v7)
        let migrated = try V8StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
            .prepareActiveGeneration(v7, at: fixture.now)
        try FileManager.default.removeItem(at: fixture.bootstrap.schemaMarkerURL(migrated.activeGeneration))
        #expect(throws: V8StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V8StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
        // The V7 and V6 steps never read a V8 generation.
        try fixture.bootstrap.writeSchemaVersion(.v8, for: migrated.activeGeneration)
        #expect(throws: V7StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V7StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
        #expect(throws: V6StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V6StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
    }

    @Test("A V6 store goes V6, V7, V8, and a failed V8 step leaves the new V7 generation in use")
    func v6StoreGoesThroughV7() throws {
        let fixture = try V8MigrationFixture()
        defer { fixture.remove() }
        let (v6, ids) = try fixture.makeV6Generation()

        #expect(throws: V8StoreGenerationMigrationError.candidateValidationFailed) {
            try V8StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap,
                afterCandidateMigration: { context in
                    guard let item = try context.fetch(FetchDescriptor<MaruneSchemaV8.WorkItem>()).first else {
                        return
                    }
                    item.title = "주입된 후보 손상"
                    try context.save()
                }
            ).prepareActiveGeneration(v6, at: fixture.now)
        }
        let v7 = try fixture.bootstrap.readPointer().activeGeneration
        #expect(v7 != v6)
        #expect(try fixture.bootstrap.schemaVersion(v7) == .v7)

        let retried = try V8StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
            .prepareActiveGeneration(v7, at: fixture.now.addingTimeInterval(60))
        #expect(retried.didMigrate)
        #expect(try fixture.bootstrap.schemaVersion(retried.activeGeneration) == .v8)
        let current = try fixture.openV8(retried.activeGeneration)
        let context = current.mainContext
        #expect(try context.fetch(FetchDescriptor<MaruneSchemaV8.WorkItem>()).contains { $0.id == ids.stepID })
        #expect(try context.fetch(FetchDescriptor<MaruneSchemaV8.RecurringTimePattern>()).allSatisfy {
            $0.lifeAreaID == nil
        })
        withExtendedLifetime(current) {}
    }

    @Test("A fresh install ends on an empty sealed V8 generation")
    func freshInstallEndsOnV8() throws {
        let fixture = try V8MigrationFixture()
        defer { fixture.remove() }
        guard case .active(let fresh, _) = try fixture.bootstrap.bootstrap(at: fixture.now) else {
            Issue.record("Expected a fresh generation")
            return
        }
        let result = try V8StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
            .prepareActiveGeneration(fresh, at: fixture.now)
        #expect(result.didMigrate)
        #expect(try fixture.bootstrap.schemaVersion(result.activeGeneration) == .v8)
        #expect(try fixture.bootstrap.readSeal(result.activeGeneration.generationID).schemaVersion == .v8)
    }

    @Test("A restore a V7 build prepared stops before activation, and a committed one settles and migrates")
    func pendingV7Restores() throws {
        let pending = try V8MigrationFixture()
        defer { pending.remove() }
        let (v7, _) = try pending.makeV7Generation(includeOpenTimer: false, includeDeletedRoutineOccurrence: false)
        let v7Bytes = try pending.storeArtifactBytes(pending.bootstrap.storeURL(v7))
        try pending.bootstrap.writeJournal(pending.journal(candidate: v7, state: .readyForActivation))
        guard case .recoveryRequired(let report) = try pending.bootstrap.bootstrap(at: pending.now) else {
            Issue.record("A V7 restore must not be activated by the V8 stack")
            return
        }
        #expect(report.issues.map(\.code) == ["legacy-restore-resume-requires-v7"])
        #expect(FileManager.default.fileExists(atPath: pending.bootstrap.pendingJournalURL.path))
        #expect(try pending.bootstrap.readPointer().activeGeneration == v7)
        #expect(try pending.storeArtifactBytes(pending.bootstrap.storeURL(v7)) == v7Bytes)

        let committed = try V8MigrationFixture()
        defer { committed.remove() }
        let (restored, _) = try committed.makeV7Generation(
            includeOpenTimer: false, includeDeletedRoutineOccurrence: false
        )
        try committed.bootstrap.writeJournal(committed.journal(candidate: restored, state: .activationCommitted))
        guard case .active(let active, let notice) = try committed.bootstrap.bootstrap(at: committed.now) else {
            Issue.record("A committed V7 restore settles without opening its store")
            return
        }
        #expect(active == restored)
        #expect(notice != nil)
        #expect(!FileManager.default.fileExists(atPath: committed.bootstrap.pendingJournalURL.path))
        #expect(try committed.bootstrap.schemaVersion(restored) == .v7)
        let migrated = try V8StoreGenerationMigrationCoordinator(bootstrap: committed.bootstrap)
            .prepareActiveGeneration(active, at: committed.now)
        #expect(migrated.didMigrate)
        #expect(try committed.bootstrap.schemaVersion(migrated.activeGeneration) == .v8)
    }
}

private struct V8InjectedPointerFailure: Error {}

/// Generations made the way the V6 and V7 builds made them, holding the rich V6 store and, in V7,
/// a 세부 카테고리 on a project and on a task.
@MainActor
final class V8MigrationFixture {
    let root: URL
    let bootstrap: StoreGenerationBootstrap
    let now = V6RichStoreFixture.now

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("marune-v8-migration-\(UUID().uuidString)", isDirectory: true)
        bootstrap = StoreGenerationBootstrap(maruneRoot: root)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    func makeV6Generation(
        includeOpenTimer: Bool = true,
        includeDeletedRoutineOccurrence: Bool = true
    ) throws -> (StoreGenerationDescriptor, V6RichStoreFixture.IDs) {
        guard case .active(let fresh, _) = try bootstrap.bootstrap(at: now) else {
            throw V8StoreGenerationMigrationError.sourceGenerationUnavailable
        }
        let v6 = try V6StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(fresh, at: now)
            .activeGeneration
        let ids: V6RichStoreFixture.IDs
        do {
            let schema = Schema(versionedSchema: MaruneSchemaV6.self)
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
                "MaruneV6Fixture", schema: schema, url: try bootstrap.storeURL(v6),
                allowsSave: true, cloudKitDatabase: .none
            )])
            ids = try V6RichStoreFixture.seed(
                into: container.mainContext,
                includeOpenTimer: includeOpenTimer,
                includeDeletedRoutineOccurrence: includeDeletedRoutineOccurrence
            )
        }
        return (v6, ids)
    }

    /// The rich V6 store taken to V7 by the V7 step, then given V7's own values with the V7 stack.
    func makeV7Generation(
        includeOpenTimer: Bool = true,
        includeDeletedRoutineOccurrence: Bool = true
    ) throws -> (StoreGenerationDescriptor, V6RichStoreFixture.IDs) {
        let (v6, ids) = try makeV6Generation(
            includeOpenTimer: includeOpenTimer,
            includeDeletedRoutineOccurrence: includeDeletedRoutineOccurrence
        )
        let v7 = try V7StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(v6, at: now)
            .activeGeneration
        do {
            let container = try openV7(v7)
            let context = container.mainContext
            let categories = try context.fetch(FetchDescriptor<MaruneSchemaV7.ActivityCategory>())
            let project = try context.fetch(FetchDescriptor<MaruneSchemaV7.Project>()).first { $0.id == ids.projectID }
            project?.activityCategory = categories.first { $0.id == ids.readingCategoryID }
            let task = try context.fetch(FetchDescriptor<MaruneSchemaV7.WorkItem>()).first { $0.id == ids.taskID }
            task?.standaloneActivityCategory = categories.first { $0.id == ids.exerciseCategoryID }
            try context.save()
        }
        return (v7, ids)
    }

    func openV7(_ descriptor: StoreGenerationDescriptor) throws -> ModelContainer {
        let schema = Schema(versionedSchema: MaruneSchemaV7.self)
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV7Fixture", schema: schema, url: try bootstrap.storeURL(descriptor),
            allowsSave: true, cloudKitDatabase: .none
        )])
    }

    /// A V8 generation through the V8 stack, which reads it as it is.
    func openV8(_ descriptor: StoreGenerationDescriptor) throws -> ModelContainer {
        let schema = Schema(versionedSchema: MaruneSchemaV8.self)
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV8Read", schema: schema, url: try bootstrap.storeURL(descriptor),
            allowsSave: true, cloudKitDatabase: .none
        )])
    }

    /// The V7 records, read from a copy so the generation itself stays unopened.
    func readV7(_ descriptor: StoreGenerationDescriptor) throws -> OperationalRealitySnapshot {
        let copy = root.appendingPathComponent("read-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: copy) }
        let source = try bootstrap.storeURL(descriptor)
        for suffix in ["", "-wal", "-shm"] where FileManager.default.fileExists(atPath: source.path + suffix) {
            try FileManager.default.copyItem(
                atPath: source.path + suffix,
                toPath: copy.appendingPathComponent("Marune.store").path + suffix
            )
        }
        let schema = Schema(versionedSchema: MaruneSchemaV7.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV7Read", schema: schema, url: copy.appendingPathComponent("Marune.store"),
            allowsSave: true, cloudKitDatabase: .none
        )])
        return try MaruneSchemaV7Records.snapshot(container.mainContext, capturedAt: now)
    }

    func storeArtifactBytes(_ storeURL: URL) throws -> [String: Data] {
        try ["", "-wal", "-shm"].reduce(into: [:]) { result, suffix in
            let url = URL(fileURLWithPath: storeURL.path + suffix)
            if FileManager.default.fileExists(atPath: url.path) {
                result[suffix] = try Data(contentsOf: url)
            }
        }
    }

    func generationDirectories() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: bootstrap.generationsRoot.path))
    }

    /// A restore journal whose candidate is `candidate`, bound to that generation's seal.
    func journal(
        candidate: StoreGenerationDescriptor,
        state: PendingRestoreState
    ) throws -> PendingRestoreJournal {
        let seal = try bootstrap.readSeal(candidate.generationID)
        let committed = state == .activationCommitted
        return PendingRestoreJournal(
            version: PendingRestoreJournal.version,
            operationID: UUID(),
            previousGeneration: candidate,
            previousPointerFingerprint: try bootstrap.pointerFingerprint(candidate),
            candidateGeneration: candidate,
            candidateSealFingerprint: seal.sealFingerprint,
            backupID: seal.backupID,
            backupCreatedAt: MaruneBackupCodec.exactDate(now),
            restoreCandidateFingerprint: "fixture-candidate",
            backupPackageRootDigest: seal.backupPackageRootDigest,
            approvedCurrentOperationalRealityDigest: "fixture-current",
            preservationArtifact: RestorePreservationArtifact(
                backupID: UUID(),
                relativePackagePath: "checkpoints/fixture.marunebackup",
                packageRootDigest: "fixture-preservation"
            ),
            state: state,
            approvedAt: MaruneBackupCodec.exactDate(now),
            candidatePreparedDigest: committed ? "fixture-prepared" : nil,
            restoreEventFingerprint: committed ? "fixture-event" : nil,
            journalFingerprint: ""
        )
    }
}
