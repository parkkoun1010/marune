import Foundation
import SwiftData
import Testing
@testable import Marune

/// V9 → V10 lets a routine and a 보호 일정 item belong to a project (2026-11-21). A V9 store becomes a
/// new V10 generation only when every record arrived as it was, a routine's and a 보호 일정 item's with
/// the one new key empty, before and after a reopen, with the same integrity issues; a failure leaves
/// the V9 generation in use. Since V11 is current, a V10 generation is read with the V10 stack
/// (`MaruneSchemaV10Records`): the current stack would migrate it in place.
@MainActor
@Suite("V9 to V10 generation-staged migration")
struct V10GenerationMigrationTests {
    @Test("V10 declares V9's relationship graph again with a project on a routine, and its own pattern")
    func schemaContract() {
        #expect(MaruneSchemaV10.versionIdentifier == Schema.Version(10, 0, 0))
        #expect(MaruneSchemaV10.models.count == 14)
        let names = { (models: [any PersistentModel.Type]) in
            Set(models.map { String(describing: $0) })
        }
        #expect(names(MaruneSchemaV10.models) == names(MaruneSchemaV9.models))
        #expect(MaruneSchemaV10.Routine.self != MaruneSchemaV9.Routine.self)
        #expect(MaruneSchemaV10.LifeArea.self != MaruneSchemaV9.LifeArea.self)
        #expect(MaruneSchemaV10.RecurringTimePattern.self != MaruneSchemaV9.RecurringTimePattern.self)
        #expect(MaruneSchemaV10.PlanningTrustEvent.self == MaruneSchemaV9.PlanningTrustEvent.self)
        #expect(MaruneSchemaV10.ConfirmedPlanningIntent.self == MaruneSchemaV9.ConfirmedPlanningIntent.self)
        // Since V11 the current names are V11's classes (`V11GenerationMigrationTests`).
        #expect(Routine.self == MaruneSchemaV11.Routine.self)
        #expect(RecurringTimePattern.self == MaruneSchemaV11.RecurringTimePattern.self)
        // A plain value on both, never a relationship.
        let entities = Schema(versionedSchema: MaruneSchemaV10.self).entities
        let routine = entities.first { $0.name == "Routine" }
        #expect(routine?.attributes.contains { $0.name == "projectID" } == true)
        #expect(routine?.relationships.contains { $0.name == "projectID" } == false)
        let pattern = entities.first { $0.name == "RecurringTimePattern" }
        #expect(pattern?.attributes.contains { $0.name == "projectID" } == true)
        #expect(pattern?.relationships.isEmpty == true)
        let v9 = Schema(versionedSchema: MaruneSchemaV9.self).entities
        #expect(v9.first { $0.name == "Routine" }?.attributes.contains { $0.name == "projectID" } == false)
        #expect(v9.first { $0.name == "RecurringTimePattern" }?.attributes.contains { $0.name == "projectID" } == false)
    }

    @Test("A rich V9 store becomes a sealed V10 generation with every record, and no item in a project")
    func richV9StoreMigrates() async throws {
        let fixture = try V10MigrationFixture()
        defer { fixture.remove() }
        let (v9, ids) = try fixture.makeV9Generation()
        let v9URL = try fixture.bootstrap.storeURL(v9)
        let v9Bytes = try fixture.storeArtifactBytes(v9URL)
        let v9Snapshot = try fixture.readV9(v9)
        // V9's own value is there to be carried, and no record has a project yet.
        #expect(v9Snapshot.records(.lifeArea).contains { $0.payload["colorHex"] == .string(ids.pickedColor) })
        #expect(!v9Snapshot.records(.routine).isEmpty)
        #expect(!v9Snapshot.records(.recurringTimePattern).isEmpty)
        for kind in [BackupModelKind.routine, .recurringTimePattern] {
            #expect(v9Snapshot.records(kind).allSatisfy { $0.payload["projectID"] == nil }, "\(kind)")
        }
        let expected = try OperationalSnapshotTranslation.toV10(v9Snapshot)
        let expectedIssues = try OperationalIntegrityEvaluator().evaluate(snapshot: expected, asOf: fixture.now).issues
        #expect(expectedIssues.contains { $0.code == "missing-routine" })

        let result = try V10StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
            .prepareActiveGeneration(v9, at: fixture.now)

        #expect(result.didMigrate)
        #expect(result.activeGeneration.generationID != v9.generationID)
        #expect(try fixture.bootstrap.readPointer().activeGeneration == result.activeGeneration)
        #expect(try fixture.bootstrap.schemaVersion(result.activeGeneration) == .v10)
        let seal = try fixture.bootstrap.readSeal(result.activeGeneration.generationID)
        #expect(seal.schemaVersion == .v10)
        #expect(seal.origin == .schemaMigration)
        // The V9 generation was never opened: its files and marker are as they were.
        #expect(try fixture.storeArtifactBytes(v9URL) == v9Bytes)
        #expect(try fixture.bootstrap.schemaVersion(v9) == .v9)

        let current = try fixture.openV10(result.activeGeneration)
        let actual = try MaruneSchemaV10Records.snapshot(current.mainContext, capturedAt: fixture.now)
        #expect(actual == expected)
        #expect(actual.modelCounts == v9Snapshot.modelCounts)
        for kind in BackupModelKind.allCases {
            #expect(
                Set(actual.records(kind).map(\.stableID)) == Set(v9Snapshot.records(kind).map(\.stableID)),
                "\(kind)"
            )
        }
        // Every record equals the V9 record, and a routine's and a 보호 일정 item's have the one new
        // key, empty.
        let linkable: Set<BackupModelKind> = [.routine, .recurringTimePattern]
        for kind in BackupModelKind.allCases where !linkable.contains(kind) {
            #expect(actual.records(kind) == v9Snapshot.records(kind), "\(kind)")
        }
        for kind in linkable {
            for record in actual.records(kind) {
                var payload = record.payload
                #expect(payload.removeValue(forKey: "projectID") == .null, "\(kind)")
                #expect(payload == v9Snapshot.records(kind).first { $0.stableID == record.stableID }?.payload)
            }
        }
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: actual, asOf: fixture.now).issues
            == expectedIssues)

        let context = current.mainContext
        let routines = try context.fetch(FetchDescriptor<MaruneSchemaV10.Routine>())
        #expect(Set(routines.map(\.id)) == ids.routineIDs)
        #expect(routines.allSatisfy { $0.projectID == nil })
        let patterns = try context.fetch(FetchDescriptor<MaruneSchemaV10.RecurringTimePattern>())
        #expect(Set(patterns.map(\.id)) == ids.patternIDs)
        #expect(patterns.allSatisfy { $0.projectID == nil })
        #expect(patterns.contains { $0.lifeAreaID == ids.studyAreaID })
        let study = try #require(try context.fetch(FetchDescriptor<MaruneSchemaV10.LifeArea>()).first {
            $0.id == ids.studyAreaID
        })
        #expect(study.colorHex == ids.pickedColor)
        withExtendedLifetime(current) {}

        let relaunched = try V10StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
            .prepareActiveGeneration(result.activeGeneration, at: fixture.now.addingTimeInterval(60))
        #expect(!relaunched.didMigrate)
        #expect(relaunched.activeGeneration == result.activeGeneration)
    }

    @Test("A candidate that differs from the V9 records brought to V10 fails closed and leaves V9 in use")
    func candidateCorruptionKeepsV9() throws {
        let fixture = try V10MigrationFixture()
        defer { fixture.remove() }
        let (v9, ids) = try fixture.makeV9Generation()
        let v9URL = try fixture.bootstrap.storeURL(v9)
        let v9Bytes = try fixture.storeArtifactBytes(v9URL)
        let directories = try fixture.generationDirectories()

        // A project on a routine is a difference.
        #expect(throws: V10StoreGenerationMigrationError.candidateValidationFailed) {
            try V10StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap,
                afterCandidateMigration: { context in
                    let routine = try context.fetch(FetchDescriptor<MaruneSchemaV10.Routine>()).first
                    routine?.projectID = ids.projectID
                    try context.save()
                }
            ).prepareActiveGeneration(v9, at: fixture.now)
        }
        #expect(try fixture.bootstrap.readPointer().activeGeneration == v9)
        #expect(try fixture.bootstrap.schemaVersion(v9) == .v9)
        #expect(try fixture.storeArtifactBytes(v9URL) == v9Bytes)
        #expect(try fixture.generationDirectories() == directories)

        // So is one on a 보호 일정 item.
        #expect(throws: V10StoreGenerationMigrationError.candidateValidationFailed) {
            try V10StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap,
                afterCandidateMigration: { context in
                    let pattern = try context.fetch(FetchDescriptor<MaruneSchemaV10.RecurringTimePattern>()).first
                    pattern?.projectID = ids.projectID
                    try context.save()
                }
            ).prepareActiveGeneration(v9, at: fixture.now)
        }
        #expect(try fixture.bootstrap.readPointer().activeGeneration == v9)

        // And a color other than the one V9 stored.
        #expect(throws: V10StoreGenerationMigrationError.candidateValidationFailed) {
            try V10StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap,
                afterCandidateMigration: { context in
                    let study = try context.fetch(FetchDescriptor<MaruneSchemaV10.LifeArea>())
                        .first { $0.id == ids.studyAreaID }
                    study?.colorHex = LifeAreaColor.presets[2].hex
                    try context.save()
                }
            ).prepareActiveGeneration(v9, at: fixture.now)
        }
        #expect(try fixture.bootstrap.readPointer().activeGeneration == v9)
        #expect(try fixture.generationDirectories() == directories)
    }

    @Test("A failure after the pointer switch puts the pointer back on V9 before the candidate goes")
    func pointerCommitFailureRestoresV9() throws {
        let fixture = try V10MigrationFixture()
        defer { fixture.remove() }
        let (v9, _) = try fixture.makeV9Generation()
        let directories = try fixture.generationDirectories()
        let failing = StoreGenerationBootstrap(
            maruneRoot: fixture.base.base.root,
            afterPointerCommit: { descriptor in
                if descriptor.generationID != v9.generationID { throw V10InjectedPointerFailure() }
            }
        )

        #expect(throws: V10StoreGenerationMigrationError.candidateValidationFailed) {
            try V10StoreGenerationMigrationCoordinator(bootstrap: failing)
                .prepareActiveGeneration(v9, at: fixture.now)
        }
        #expect(try fixture.bootstrap.readPointer().activeGeneration == v9)
        #expect(try fixture.bootstrap.readPreviousPointer().activeGeneration == v9)
        #expect(try fixture.generationDirectories() == directories)
    }

    @Test("A forged V10 marker, or a V10 seal without its marker, fails closed, and earlier steps refuse V10")
    func ambiguousSchemaEvidenceFailsClosed() throws {
        let fixture = try V10MigrationFixture()
        defer { fixture.remove() }
        let bootstrap = fixture.bootstrap
        let (v9, _) = try fixture.makeV9Generation()
        let v9URL = try bootstrap.storeURL(v9)
        let v9Bytes = try fixture.storeArtifactBytes(v9URL)

        try bootstrap.writeSchemaVersion(.v10, for: v9)
        #expect(throws: V10StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V10StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
                .prepareActiveGeneration(v9, at: fixture.now)
        }
        #expect(try fixture.storeArtifactBytes(v9URL) == v9Bytes)
        #expect(try bootstrap.readPointer().activeGeneration == v9)

        try bootstrap.writeSchemaVersion(.v9, for: v9)
        let migrated = try V10StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(v9, at: fixture.now)
        try FileManager.default.removeItem(at: bootstrap.schemaMarkerURL(migrated.activeGeneration))
        #expect(throws: V10StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V10StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
        // The V9, V8, V7, and V6 steps never read a V10 generation.
        try bootstrap.writeSchemaVersion(.v10, for: migrated.activeGeneration)
        #expect(throws: V9StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V9StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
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

    @Test("A V8 store goes V8, V9, V10, and a failed V10 step leaves the new V9 generation in use")
    func v8StoreGoesThroughV9() throws {
        let fixture = try V10MigrationFixture()
        defer { fixture.remove() }
        let bootstrap = fixture.bootstrap
        let (v8, ids) = try fixture.base.makeV8Generation()

        #expect(throws: V10StoreGenerationMigrationError.candidateValidationFailed) {
            try V10StoreGenerationMigrationCoordinator(
                bootstrap: bootstrap,
                afterCandidateMigration: { context in
                    guard let item = try context.fetch(FetchDescriptor<MaruneSchemaV10.WorkItem>()).first else {
                        return
                    }
                    item.title = "주입된 후보 손상"
                    try context.save()
                }
            ).prepareActiveGeneration(v8, at: fixture.now)
        }
        let v9 = try bootstrap.readPointer().activeGeneration
        #expect(v9 != v8)
        #expect(try bootstrap.schemaVersion(v9) == .v9)

        let retried = try V10StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(v9, at: fixture.now.addingTimeInterval(60))
        #expect(retried.didMigrate)
        #expect(try bootstrap.schemaVersion(retried.activeGeneration) == .v10)
        let current = try fixture.openV10(retried.activeGeneration)
        let context = current.mainContext
        #expect(try context.fetch(FetchDescriptor<MaruneSchemaV10.WorkItem>()).contains { $0.id == ids.stepID })
        // The colors the V8 → V9 step gave stay as they were.
        let colors = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<MaruneSchemaV10.LifeArea>()).map {
            ($0.id, $0.colorHex)
        })
        #expect(colors == ids.expectedColors)
        #expect(try context.fetch(FetchDescriptor<MaruneSchemaV10.Routine>()).allSatisfy { $0.projectID == nil })
        withExtendedLifetime(current) {}
    }

    @Test("A fresh install ends on an empty sealed V10 generation")
    func freshInstallEndsOnV10() throws {
        let fixture = try V10MigrationFixture()
        defer { fixture.remove() }
        let bootstrap = fixture.bootstrap
        guard case .active(let fresh, _) = try bootstrap.bootstrap(at: fixture.now) else {
            Issue.record("Expected a fresh generation")
            return
        }
        let result = try V10StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(fresh, at: fixture.now)
        #expect(result.didMigrate)
        #expect(try bootstrap.schemaVersion(result.activeGeneration) == .v10)
        #expect(try bootstrap.readSeal(result.activeGeneration.generationID).schemaVersion == .v10)
    }

    @Test("A restore a V9 build prepared stops before activation, and a committed one settles and migrates")
    func pendingV9Restores() throws {
        let pending = try V10MigrationFixture()
        defer { pending.remove() }
        let (v9, _) = try pending.makeV9Generation(includeOpenTimer: false, includeDeletedRoutineOccurrence: false)
        let v9Bytes = try pending.storeArtifactBytes(pending.bootstrap.storeURL(v9))
        try pending.bootstrap.writeJournal(pending.base.base.journal(candidate: v9, state: .readyForActivation))
        guard case .recoveryRequired(let report) = try pending.bootstrap.bootstrap(at: pending.now) else {
            Issue.record("A V9 restore must not be activated by the V10 stack")
            return
        }
        #expect(report.issues.map(\.code) == ["legacy-restore-resume-requires-v9"])
        #expect(FileManager.default.fileExists(atPath: pending.bootstrap.pendingJournalURL.path))
        #expect(try pending.bootstrap.readPointer().activeGeneration == v9)
        #expect(try pending.storeArtifactBytes(pending.bootstrap.storeURL(v9)) == v9Bytes)

        let committed = try V10MigrationFixture()
        defer { committed.remove() }
        let (restored, _) = try committed.makeV9Generation(
            includeOpenTimer: false, includeDeletedRoutineOccurrence: false
        )
        try committed.bootstrap.writeJournal(committed.base.base.journal(candidate: restored, state: .activationCommitted))
        guard case .active(let active, let notice) = try committed.bootstrap.bootstrap(at: committed.now) else {
            Issue.record("A committed V9 restore settles without opening its store")
            return
        }
        #expect(active == restored)
        #expect(notice != nil)
        #expect(!FileManager.default.fileExists(atPath: committed.bootstrap.pendingJournalURL.path))
        #expect(try committed.bootstrap.schemaVersion(restored) == .v9)
        let migrated = try V10StoreGenerationMigrationCoordinator(bootstrap: committed.bootstrap)
            .prepareActiveGeneration(active, at: committed.now)
        #expect(migrated.didMigrate)
        #expect(try committed.bootstrap.schemaVersion(migrated.activeGeneration) == .v10)
    }
}

private struct V10InjectedPointerFailure: Error {}

/// A V9 generation made the way the V9 build made it: the V8 store of `V9MigrationFixture` taken
/// through the V9 step, then given V9's own value with the V9 stack, a color picked outside the
/// presets.
@MainActor
final class V10MigrationFixture {
    struct IDs {
        let studyAreaID: UUID
        let projectID: UUID
        let stepID: UUID
        let routineIDs: Set<UUID>
        let patternIDs: Set<UUID>
        let pickedColor: String
    }

    let base: V9MigrationFixture
    var now: Date { base.now }
    var bootstrap: StoreGenerationBootstrap { base.base.bootstrap }

    init() throws {
        base = try V9MigrationFixture()
    }

    func remove() {
        base.remove()
    }

    func makeV9Generation(
        includeOpenTimer: Bool = true,
        includeDeletedRoutineOccurrence: Bool = true
    ) throws -> (StoreGenerationDescriptor, IDs) {
        let (v8, rich) = try base.makeV8Generation(
            includeOpenTimer: includeOpenTimer,
            includeDeletedRoutineOccurrence: includeDeletedRoutineOccurrence
        )
        let v9 = try V9StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(v8, at: now)
            .activeGeneration
        let picked = "#2A9D8F"
        let routineIDs: Set<UUID>
        let patternIDs: Set<UUID>
        do {
            let container = try base.openV9(v9)
            let context = container.mainContext
            guard let study = try context.fetch(FetchDescriptor<MaruneSchemaV9.LifeArea>())
                .first(where: { $0.id == rich.studyAreaID }) else {
                throw V10StoreGenerationMigrationError.sourceGenerationUnavailable
            }
            study.colorHex = picked
            try context.save()
            routineIDs = Set(try context.fetch(FetchDescriptor<MaruneSchemaV9.Routine>()).map(\.id))
            patternIDs = Set(try context.fetch(FetchDescriptor<MaruneSchemaV9.RecurringTimePattern>()).map(\.id))
        }
        return (v9, IDs(
            studyAreaID: rich.studyAreaID,
            projectID: rich.projectID,
            stepID: rich.stepID,
            routineIDs: routineIDs,
            patternIDs: patternIDs,
            pickedColor: picked
        ))
    }

    /// A V10 generation through the V10 stack, which reads it as it is.
    func openV10(_ descriptor: StoreGenerationDescriptor) throws -> ModelContainer {
        let schema = Schema(versionedSchema: MaruneSchemaV10.self)
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV10Read", schema: schema, url: try bootstrap.storeURL(descriptor),
            allowsSave: true, cloudKitDatabase: .none
        )])
    }

    /// The V9 records, read from a copy so the generation itself stays unopened.
    func readV9(_ descriptor: StoreGenerationDescriptor) throws -> OperationalRealitySnapshot {
        let copy = base.base.root.appendingPathComponent("read-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: copy) }
        let source = try bootstrap.storeURL(descriptor)
        for suffix in ["", "-wal", "-shm"] where FileManager.default.fileExists(atPath: source.path + suffix) {
            try FileManager.default.copyItem(
                atPath: source.path + suffix,
                toPath: copy.appendingPathComponent("Marune.store").path + suffix
            )
        }
        let schema = Schema(versionedSchema: MaruneSchemaV9.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV9Read", schema: schema, url: copy.appendingPathComponent("Marune.store"),
            allowsSave: true, cloudKitDatabase: .none
        )])
        return try MaruneSchemaV9Records.snapshot(container.mainContext, capturedAt: now)
    }

    func storeArtifactBytes(_ storeURL: URL) throws -> [String: Data] {
        try base.base.storeArtifactBytes(storeURL)
    }

    func generationDirectories() throws -> Set<String> {
        try base.base.generationDirectories()
    }
}
