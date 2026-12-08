import Foundation
import SwiftData
import Testing
@testable import Marune

/// V8 → V9 stores a color on each 카테고리 (2026-11-21). A V8 store becomes a new V9 generation only
/// when every record arrived as it was, each 카테고리 with the preset of the slot it drew in V8 (the
/// first eight active ones in list order) and the others with none, before and after a reopen, with
/// the same integrity issues; a failure leaves the V8 generation in use. Since V10 is current, a V9
/// generation is read with the V9 stack (`MaruneSchemaV9Records`): the current stack would migrate it
/// in place.
@MainActor
@Suite("V8 to V9 generation-staged migration")
struct V9GenerationMigrationTests {
    @Test("V9 declares V8's relationship graph again with a color on 카테고리, and keeps V8's pattern")
    func schemaContract() {
        #expect(MaruneSchemaV9.versionIdentifier == Schema.Version(9, 0, 0))
        #expect(MaruneSchemaV9.models.count == 14)
        let names = { (models: [any PersistentModel.Type]) in
            Set(models.map { String(describing: $0) })
        }
        #expect(names(MaruneSchemaV9.models) == names(MaruneSchemaV8.models))
        #expect(MaruneSchemaV9.LifeArea.self != MaruneSchemaV8.LifeArea.self)
        #expect(MaruneSchemaV9.ScheduledBlock.self != MaruneSchemaV8.ScheduledBlock.self)
        #expect(MaruneSchemaV9.WorkItem.self != MaruneSchemaV8.WorkItem.self)
        #expect(MaruneSchemaV9.RecurringTimePattern.self == MaruneSchemaV8.RecurringTimePattern.self)
        #expect(MaruneSchemaV9.PlanningTrustEvent.self == MaruneSchemaV8.PlanningTrustEvent.self)
        // Since V11 the current names are V11's classes (`V11GenerationMigrationTests`).
        #expect(LifeArea.self == MaruneSchemaV11.LifeArea.self)
        #expect(RecurringTimePattern.self == MaruneSchemaV11.RecurringTimePattern.self)
        let entity = Schema(versionedSchema: MaruneSchemaV9.self).entities.first { $0.name == "LifeArea" }
        #expect(entity?.attributes.contains { $0.name == "colorHex" } == true)
        let v8Entity = Schema(versionedSchema: MaruneSchemaV8.self).entities.first { $0.name == "LifeArea" }
        #expect(v8Entity?.attributes.contains { $0.name == "colorHex" } == false)
    }

    @Test("A rich V8 store becomes a sealed V9 generation with every record, each 카테고리 in the color it drew")
    func richV8StoreMigrates() async throws {
        let fixture = try V9MigrationFixture()
        defer { fixture.remove() }
        let (v8, ids) = try fixture.makeV8Generation()
        let v8URL = try fixture.base.bootstrap.storeURL(v8)
        let v8Bytes = try fixture.base.storeArtifactBytes(v8URL)
        let v8Snapshot = try fixture.readV8(v8)
        // The V8-only value is there to be carried, and no record has a color yet.
        #expect(v8Snapshot.records(.recurringTimePattern).contains { $0.payload["lifeAreaID"] == .uuid(ids.studyAreaID) })
        #expect(v8Snapshot.records(.lifeArea).allSatisfy { $0.payload["colorHex"] == nil })
        #expect(v8Snapshot.records(.lifeArea).count == 12)
        let expected = try OperationalSnapshotTranslation.toV9(v8Snapshot)
        let expectedIssues = try OperationalIntegrityEvaluator().evaluate(snapshot: expected, asOf: fixture.now).issues
        #expect(expectedIssues.contains { $0.code == "missing-routine" })

        let result = try V9StoreGenerationMigrationCoordinator(bootstrap: fixture.base.bootstrap)
            .prepareActiveGeneration(v8, at: fixture.now)

        #expect(result.didMigrate)
        #expect(result.activeGeneration.generationID != v8.generationID)
        #expect(try fixture.base.bootstrap.readPointer().activeGeneration == result.activeGeneration)
        #expect(try fixture.base.bootstrap.schemaVersion(result.activeGeneration) == .v9)
        let seal = try fixture.base.bootstrap.readSeal(result.activeGeneration.generationID)
        #expect(seal.schemaVersion == .v9)
        #expect(seal.origin == .schemaMigration)
        // The V8 generation was never opened: its files and marker are as they were.
        #expect(try fixture.base.storeArtifactBytes(v8URL) == v8Bytes)
        #expect(try fixture.base.bootstrap.schemaVersion(v8) == .v8)

        let current = try fixture.openV9(result.activeGeneration)
        let actual = try MaruneSchemaV9Records.snapshot(current.mainContext, capturedAt: fixture.now)
        #expect(actual == expected)
        #expect(actual.modelCounts == v8Snapshot.modelCounts)
        for kind in BackupModelKind.allCases {
            #expect(
                Set(actual.records(kind).map(\.stableID)) == Set(v8Snapshot.records(kind).map(\.stableID)),
                "\(kind)"
            )
        }
        // Every record equals the V8 record, and a 카테고리's has the one new key.
        for kind in BackupModelKind.allCases where kind != .lifeArea {
            #expect(actual.records(kind) == v8Snapshot.records(kind), "\(kind)")
        }
        var colors: [UUID: String?] = [:]
        for record in actual.records(.lifeArea) {
            var payload = record.payload
            let removed = payload.removeValue(forKey: "colorHex")
            let color = try #require(removed)
            colors[try #require(record.id)] = color.stringValue
            #expect(color.isNull || color.stringValue != nil)
            #expect(payload == v8Snapshot.records(.lifeArea).first { $0.stableID == record.stableID }?.payload)
        }
        // The colors, worked out by hand from the list of 관리 › 카테고리: active ones by sort order,
        // then creation, then id; the first eight take the presets in order, and the rest none.
        #expect(colors == ids.expectedColors)
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: actual, asOf: fixture.now).issues
            == expectedIssues)

        let context = current.mainContext
        let areas = try context.fetch(FetchDescriptor<MaruneSchemaV9.LifeArea>())
        #expect(Dictionary(uniqueKeysWithValues: areas.map { ($0.id, $0.colorHex) }) == ids.expectedColors)
        let pattern = try #require(try context.fetch(FetchDescriptor<MaruneSchemaV9.RecurringTimePattern>()).first {
            $0.lifeAreaID != nil
        })
        #expect(pattern.lifeAreaID == ids.studyAreaID)
        let project = try #require(try context.fetch(FetchDescriptor<MaruneSchemaV9.Project>()).first {
            $0.id == ids.projectID
        })
        #expect(project.activityCategory?.id == ids.readingCategoryID)
        #expect(project.lifeArea?.colorHex == LifeAreaColor.presets[0].hex)
        withExtendedLifetime(current) {}

        let relaunched = try V9StoreGenerationMigrationCoordinator(bootstrap: fixture.base.bootstrap)
            .prepareActiveGeneration(result.activeGeneration, at: fixture.now.addingTimeInterval(60))
        #expect(!relaunched.didMigrate)
        #expect(relaunched.activeGeneration == result.activeGeneration)
    }

    @Test("A candidate that differs from the V8 records brought to V9 fails closed and leaves V8 in use")
    func candidateCorruptionKeepsV8() throws {
        let fixture = try V9MigrationFixture()
        defer { fixture.remove() }
        let (v8, ids) = try fixture.makeV8Generation()
        let v8URL = try fixture.base.bootstrap.storeURL(v8)
        let v8Bytes = try fixture.base.storeArtifactBytes(v8URL)
        let directories = try fixture.base.generationDirectories()

        // Another color than the one the 카테고리 drew is a difference.
        #expect(throws: V9StoreGenerationMigrationError.candidateValidationFailed) {
            try V9StoreGenerationMigrationCoordinator(
                bootstrap: fixture.base.bootstrap,
                afterCandidateMigration: { context in
                    let study = try context.fetch(FetchDescriptor<MaruneSchemaV9.LifeArea>())
                        .first { $0.id == ids.studyAreaID }
                    study?.colorHex = LifeAreaColor.presets[1].hex
                    try context.save()
                }
            ).prepareActiveGeneration(v8, at: fixture.now)
        }
        #expect(try fixture.base.bootstrap.readPointer().activeGeneration == v8)
        #expect(try fixture.base.bootstrap.schemaVersion(v8) == .v8)
        #expect(try fixture.base.storeArtifactBytes(v8URL) == v8Bytes)
        #expect(try fixture.base.generationDirectories() == directories)

        // So is a color on a 카테고리 past the eighth, which drew none.
        #expect(throws: V9StoreGenerationMigrationError.candidateValidationFailed) {
            try V9StoreGenerationMigrationCoordinator(
                bootstrap: fixture.base.bootstrap,
                afterCandidateMigration: { context in
                    let ninth = try context.fetch(FetchDescriptor<MaruneSchemaV9.LifeArea>())
                        .first { $0.id == ids.ninthAreaID }
                    ninth?.colorHex = LifeAreaColor.presets[0].hex
                    try context.save()
                }
            ).prepareActiveGeneration(v8, at: fixture.now)
        }
        #expect(try fixture.base.bootstrap.readPointer().activeGeneration == v8)

        #expect(throws: V9StoreGenerationMigrationError.candidateValidationFailed) {
            try V9StoreGenerationMigrationCoordinator(
                bootstrap: fixture.base.bootstrap,
                afterCandidateMigration: { context in
                    guard let block = try context.fetch(FetchDescriptor<MaruneSchemaV9.ScheduledBlock>()).first else {
                        return
                    }
                    block.title = "주입된 후보 손상"
                    try context.save()
                }
            ).prepareActiveGeneration(v8, at: fixture.now)
        }
        #expect(try fixture.base.bootstrap.readPointer().activeGeneration == v8)
        #expect(try fixture.base.generationDirectories() == directories)
    }

    @Test("A failure after the pointer switch puts the pointer back on V8 before the candidate goes")
    func pointerCommitFailureRestoresV8() throws {
        let fixture = try V9MigrationFixture()
        defer { fixture.remove() }
        let (v8, _) = try fixture.makeV8Generation()
        let directories = try fixture.base.generationDirectories()
        let failing = StoreGenerationBootstrap(
            maruneRoot: fixture.base.root,
            afterPointerCommit: { descriptor in
                if descriptor.generationID != v8.generationID { throw V9InjectedPointerFailure() }
            }
        )

        #expect(throws: V9StoreGenerationMigrationError.candidateValidationFailed) {
            try V9StoreGenerationMigrationCoordinator(bootstrap: failing)
                .prepareActiveGeneration(v8, at: fixture.now)
        }
        #expect(try fixture.base.bootstrap.readPointer().activeGeneration == v8)
        #expect(try fixture.base.bootstrap.readPreviousPointer().activeGeneration == v8)
        #expect(try fixture.base.generationDirectories() == directories)
    }

    @Test("A forged V9 marker, or a V9 seal without its marker, fails closed, and earlier steps refuse V9")
    func ambiguousSchemaEvidenceFailsClosed() throws {
        let fixture = try V9MigrationFixture()
        defer { fixture.remove() }
        let bootstrap = fixture.base.bootstrap
        let (v8, _) = try fixture.makeV8Generation()
        let v8URL = try bootstrap.storeURL(v8)
        let v8Bytes = try fixture.base.storeArtifactBytes(v8URL)

        try bootstrap.writeSchemaVersion(.v9, for: v8)
        #expect(throws: V9StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V9StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
                .prepareActiveGeneration(v8, at: fixture.now)
        }
        #expect(try fixture.base.storeArtifactBytes(v8URL) == v8Bytes)
        #expect(try bootstrap.readPointer().activeGeneration == v8)

        try bootstrap.writeSchemaVersion(.v8, for: v8)
        let migrated = try V9StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(v8, at: fixture.now)
        try FileManager.default.removeItem(at: bootstrap.schemaMarkerURL(migrated.activeGeneration))
        #expect(throws: V9StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V9StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
        // The V8, V7, and V6 steps never read a V9 generation.
        try bootstrap.writeSchemaVersion(.v9, for: migrated.activeGeneration)
        #expect(throws: V8StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V8StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
        #expect(throws: V7StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V7StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
        #expect(throws: V6StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V6StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
    }

    @Test("A V7 store goes V7, V8, V9, and a failed V9 step leaves the new V8 generation in use")
    func v7StoreGoesThroughV8() throws {
        let fixture = try V9MigrationFixture()
        defer { fixture.remove() }
        let bootstrap = fixture.base.bootstrap
        let (v7, ids) = try fixture.base.makeV7Generation()

        #expect(throws: V9StoreGenerationMigrationError.candidateValidationFailed) {
            try V9StoreGenerationMigrationCoordinator(
                bootstrap: bootstrap,
                afterCandidateMigration: { context in
                    guard let item = try context.fetch(FetchDescriptor<MaruneSchemaV9.WorkItem>()).first else {
                        return
                    }
                    item.title = "주입된 후보 손상"
                    try context.save()
                }
            ).prepareActiveGeneration(v7, at: fixture.now)
        }
        let v8 = try bootstrap.readPointer().activeGeneration
        #expect(v8 != v7)
        #expect(try bootstrap.schemaVersion(v8) == .v8)

        let retried = try V9StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(v8, at: fixture.now.addingTimeInterval(60))
        #expect(retried.didMigrate)
        #expect(try bootstrap.schemaVersion(retried.activeGeneration) == .v9)
        let current = try fixture.openV9(retried.activeGeneration)
        let context = current.mainContext
        #expect(try context.fetch(FetchDescriptor<MaruneSchemaV9.WorkItem>()).contains { $0.id == ids.stepID })
        // The rich store's two active 카테고리 drew slots 0 and 1; its archived one drew none.
        let colors = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<MaruneSchemaV9.LifeArea>()).map {
            ($0.id, $0.colorHex)
        })
        #expect(colors == [
            ids.studyAreaID: LifeAreaColor.presets[0].hex,
            ids.healthAreaID: LifeAreaColor.presets[1].hex,
            ids.archivedAreaID: nil,
        ])
        withExtendedLifetime(current) {}
    }

    @Test("A fresh install ends on an empty sealed V9 generation")
    func freshInstallEndsOnV9() throws {
        let fixture = try V9MigrationFixture()
        defer { fixture.remove() }
        let bootstrap = fixture.base.bootstrap
        guard case .active(let fresh, _) = try bootstrap.bootstrap(at: fixture.now) else {
            Issue.record("Expected a fresh generation")
            return
        }
        let result = try V9StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(fresh, at: fixture.now)
        #expect(result.didMigrate)
        #expect(try bootstrap.schemaVersion(result.activeGeneration) == .v9)
        #expect(try bootstrap.readSeal(result.activeGeneration.generationID).schemaVersion == .v9)
    }

    @Test("A restore a V8 build prepared stops before activation, and a committed one settles and migrates")
    func pendingV8Restores() throws {
        let pending = try V9MigrationFixture()
        defer { pending.remove() }
        let (v8, _) = try pending.makeV8Generation(includeOpenTimer: false, includeDeletedRoutineOccurrence: false)
        let v8Bytes = try pending.base.storeArtifactBytes(pending.base.bootstrap.storeURL(v8))
        try pending.base.bootstrap.writeJournal(pending.base.journal(candidate: v8, state: .readyForActivation))
        guard case .recoveryRequired(let report) = try pending.base.bootstrap.bootstrap(at: pending.now) else {
            Issue.record("A V8 restore must not be activated by the V9 stack")
            return
        }
        #expect(report.issues.map(\.code) == ["legacy-restore-resume-requires-v8"])
        #expect(FileManager.default.fileExists(atPath: pending.base.bootstrap.pendingJournalURL.path))
        #expect(try pending.base.bootstrap.readPointer().activeGeneration == v8)
        #expect(try pending.base.storeArtifactBytes(pending.base.bootstrap.storeURL(v8)) == v8Bytes)

        let committed = try V9MigrationFixture()
        defer { committed.remove() }
        let (restored, _) = try committed.makeV8Generation(
            includeOpenTimer: false, includeDeletedRoutineOccurrence: false
        )
        try committed.base.bootstrap.writeJournal(committed.base.journal(candidate: restored, state: .activationCommitted))
        guard case .active(let active, let notice) = try committed.base.bootstrap.bootstrap(at: committed.now) else {
            Issue.record("A committed V8 restore settles without opening its store")
            return
        }
        #expect(active == restored)
        #expect(notice != nil)
        #expect(!FileManager.default.fileExists(atPath: committed.base.bootstrap.pendingJournalURL.path))
        #expect(try committed.base.bootstrap.schemaVersion(restored) == .v8)
        let migrated = try V9StoreGenerationMigrationCoordinator(bootstrap: committed.base.bootstrap)
            .prepareActiveGeneration(active, at: committed.now)
        #expect(migrated.didMigrate)
        #expect(try committed.base.bootstrap.schemaVersion(migrated.activeGeneration) == .v9)
    }
}

private struct V9InjectedPointerFailure: Error {}

/// A V8 generation made the way the V8 build made it: the rich V6 store taken through V7 and V8,
/// then given V8's own value, a 카테고리 on a 보호 일정 item, and nine more 카테고리 with the V8
/// stack, so the list has ten active ones and two archived ones.
@MainActor
final class V9MigrationFixture {
    struct IDs {
        let studyAreaID: UUID
        let healthAreaID: UUID
        let archivedAreaID: UUID
        let ninthAreaID: UUID
        let readingCategoryID: UUID
        let projectID: UUID
        let stepID: UUID
        /// The color each 카테고리 should have in V9, worked out by hand.
        let expectedColors: [UUID: String?]
    }

    let base: V8MigrationFixture
    var now: Date { base.now }

    init() throws {
        base = try V8MigrationFixture()
    }

    func remove() {
        base.remove()
    }

    func makeV8Generation(
        includeOpenTimer: Bool = true,
        includeDeletedRoutineOccurrence: Bool = true
    ) throws -> (StoreGenerationDescriptor, IDs) {
        let (v7, rich) = try base.makeV7Generation(
            includeOpenTimer: includeOpenTimer,
            includeDeletedRoutineOccurrence: includeDeletedRoutineOccurrence
        )
        let v8 = try V8StoreGenerationMigrationCoordinator(bootstrap: base.bootstrap)
            .prepareActiveGeneration(v7, at: now)
            .activeGeneration
        let uuid = V6RichStoreFixture.uuid
        do {
            let container = try base.openV8(v8)
            let context = container.mainContext
            // The rich store has 학업 (sort 0) and 건강 (sort 1) active, and 예전 카테고리 archived.
            // 음악 has 건강's sort order and was made earlier, so it comes before 건강. 운동 and 독서
            // tie on sort order and creation, so the id settles them: 운동 first.
            let added: [(Int, String, Int, TimeInterval, Bool)] = [
                (901, "음악", 1, -60, false),
                (902, "운동", 2, 0, false),
                (904, "독서", 2, 0, false),
                (905, "쉼", 3, 0, false),
                (906, "여행", 4, 0, false),
                (907, "요리", 5, 0, false),
                (908, "사진", 6, 0, false),
                (909, "그림", 7, 0, false),
                (910, "옛 취미", 0, 0, true),
            ]
            for (id, name, order, offset, archived) in added {
                context.insert(MaruneSchemaV8.LifeArea(
                    id: uuid(id), name: name, sortOrder: order, createdAt: now.addingTimeInterval(offset),
                    archivedAt: archived ? now : nil
                ))
            }
            guard let pattern = try context.fetch(FetchDescriptor<MaruneSchemaV8.RecurringTimePattern>()).first else {
                throw V9StoreGenerationMigrationError.sourceGenerationUnavailable
            }
            pattern.lifeAreaID = rich.studyAreaID
            try context.save()
        }
        let presets = LifeAreaColor.presets.map(\.hex)
        let expected: [UUID: String?] = [
            rich.studyAreaID: presets[0],
            uuid(901): presets[1],
            rich.healthAreaID: presets[2],
            uuid(902): presets[3],
            uuid(904): presets[4],
            uuid(905): presets[5],
            uuid(906): presets[6],
            uuid(907): presets[7],
            uuid(908): nil,
            uuid(909): nil,
            rich.archivedAreaID: nil,
            uuid(910): nil,
        ]
        return (v8, IDs(
            studyAreaID: rich.studyAreaID,
            healthAreaID: rich.healthAreaID,
            archivedAreaID: rich.archivedAreaID,
            ninthAreaID: uuid(908),
            readingCategoryID: rich.readingCategoryID,
            projectID: rich.projectID,
            stepID: rich.stepID,
            expectedColors: expected
        ))
    }

    /// A V9 generation through the V9 stack, which reads it as it is.
    func openV9(_ descriptor: StoreGenerationDescriptor) throws -> ModelContainer {
        let schema = Schema(versionedSchema: MaruneSchemaV9.self)
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV9Read", schema: schema, url: try base.bootstrap.storeURL(descriptor),
            allowsSave: true, cloudKitDatabase: .none
        )])
    }

    /// The V8 records, read from a copy so the generation itself stays unopened.
    func readV8(_ descriptor: StoreGenerationDescriptor) throws -> OperationalRealitySnapshot {
        let copy = base.root.appendingPathComponent("read-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: copy) }
        let source = try base.bootstrap.storeURL(descriptor)
        for suffix in ["", "-wal", "-shm"] where FileManager.default.fileExists(atPath: source.path + suffix) {
            try FileManager.default.copyItem(
                atPath: source.path + suffix,
                toPath: copy.appendingPathComponent("Marune.store").path + suffix
            )
        }
        let schema = Schema(versionedSchema: MaruneSchemaV8.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV8Read", schema: schema, url: copy.appendingPathComponent("Marune.store"),
            allowsSave: true, cloudKitDatabase: .none
        )])
        return try MaruneSchemaV8Records.snapshot(container.mainContext, capturedAt: now)
    }
}
