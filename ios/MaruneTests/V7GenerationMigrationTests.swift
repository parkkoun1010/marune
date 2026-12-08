import Foundation
import SwiftData
import Testing
@testable import Marune

/// V6 → V7 adds a 세부 카테고리 to projects and tasks. A V6 store becomes a new V7 generation only
/// when every record and link arrived, and a failure leaves the V6 generation in use. Since V8 is
/// current, a V7 generation is read with the V7 stack (`MaruneSchemaV7Records`): the current stack
/// would migrate it in place. Since V9 its objects are read as V7's own classes too, which the
/// current names no longer are.
@MainActor
@Suite("V6 to V7 generation-staged migration")
struct V7GenerationMigrationTests {
    @Test("V7 is fourteen models, and the three without links to the changed graph are V6's and V4's")
    func schemaContract() {
        #expect(MaruneSchemaV7.versionIdentifier == Schema.Version(7, 0, 0))
        #expect(MaruneSchemaV7.models.count == 14)
        let names = { (models: [any PersistentModel.Type]) in
            Set(models.map { String(describing: $0) })
        }
        #expect(names(MaruneSchemaV7.models) == names(MaruneSchemaV6.models))
        #expect(MaruneSchemaV7.RecurringTimePattern.self == MaruneSchemaV6.RecurringTimePattern.self)
        #expect(MaruneSchemaV7.ConfirmedPlanningIntent.self == MaruneSchemaV4.ConfirmedPlanningIntent.self)
        #expect(MaruneSchemaV7.PlanningTrustEvent.self == MaruneSchemaV4.PlanningTrustEvent.self)
    }

    @Test("A rich V6 store becomes a sealed V7 generation with every record and link, and no 세부 카테고리")
    func richV6StoreMigrates() async throws {
        let fixture = try MigrationFixture()
        defer { fixture.remove() }
        let (v6, ids) = try fixture.makeV6Generation()
        let v6URL = try fixture.bootstrap.storeURL(v6)
        let v6Snapshot = try fixture.readV6(v6)
        let v6Bytes = try fixture.storeArtifactBytes(v6URL)
        let expected = try OperationalSnapshotTranslation.toV7(v6Snapshot)
        let expectedIssues = try OperationalIntegrityEvaluator().evaluate(snapshot: expected, asOf: fixture.now).issues
        // The store holds an occurrence of a deleted routine, which the check calls blocking.
        #expect(expectedIssues.contains { $0.code == "missing-routine" })

        let result = try V7StoreGenerationMigrationCoordinator(
            bootstrap: fixture.bootstrap
        ).prepareActiveGeneration(v6, at: fixture.now)

        #expect(result.didMigrate)
        #expect(result.activeGeneration.generationID != v6.generationID)
        #expect(try fixture.bootstrap.readPointer().activeGeneration == result.activeGeneration)
        #expect(try fixture.bootstrap.schemaVersion(result.activeGeneration) == .v7)
        let seal = try fixture.bootstrap.readSeal(result.activeGeneration.generationID)
        #expect(seal.schemaVersion == .v7)
        #expect(seal.origin == .schemaMigration)
        // The V6 generation was never opened: its files and marker are as they were.
        #expect(try fixture.storeArtifactBytes(v6URL) == v6Bytes)
        #expect(try fixture.bootstrap.schemaVersion(v6) == .v6)

        let current = try fixture.openV7(result.activeGeneration)
        let actual = try MaruneSchemaV7Records.snapshot(current.mainContext, capturedAt: fixture.now)
        #expect(actual == expected)
        #expect(actual.modelCounts == v6Snapshot.modelCounts)
        for kind in BackupModelKind.allCases {
            #expect(
                Set(actual.records(kind).map(\.stableID)) == Set(v6Snapshot.records(kind).map(\.stableID)),
                "\(kind)"
            )
        }
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: actual, asOf: fixture.now).issues
            == expectedIssues)

        let context = current.mainContext
        #expect(try context.fetch(FetchDescriptor<MaruneSchemaV7.Project>()).allSatisfy { $0.activityCategory == nil })
        let items = try context.fetch(FetchDescriptor<MaruneSchemaV7.WorkItem>())
        #expect(items.allSatisfy { $0.standaloneActivityCategory == nil })
        let step = try #require(items.first { $0.id == ids.stepID })
        #expect(step.project?.id == ids.projectID)
        #expect(step.deadline.kind == .dateOnly)
        let task = try #require(items.first { $0.id == ids.taskID })
        #expect(task.standaloneLifeArea?.id == ids.healthAreaID)
        #expect(task.deadline.kind == .exactDateTime)
        let routine = try #require(try context.fetch(FetchDescriptor<MaruneSchemaV7.Routine>()).first {
            $0.id == ids.routineID
        })
        #expect(routine.activityCategory?.id == ids.exerciseCategoryID)
        let blocks = try context.fetch(FetchDescriptor<MaruneSchemaV7.ScheduledBlock>())
        func block(_ id: UUID?) throws -> MaruneSchemaV7.ScheduledBlock {
            try #require(blocks.first { $0.id == id })
        }
        #expect(try block(ids.fixedBlockID).activityCategory?.id == ids.readingCategoryID)
        #expect(try block(ids.stepBlockID).projectWorkBlock?.workItem?.id == ids.stepID)
        #expect(try block(ids.taskBlockID).projectWorkBlock?.workItem?.id == ids.taskID)
        #expect(try block(ids.routineBlockID).routineOccurrence?.routine?.id == ids.routineID)
        #expect(try block(ids.appleBlockID).externalEventLink != nil)
        #expect(try block(ids.supersededStepBlockID).supersededByBlockID == ids.stepBlockID)
        #expect(try block(ids.cancelledRoutineBlockID).planState == .cancelled)
        // A running timer goes on running, and the deleted routine's occurrence stays as it was.
        let openSession = try #require(try context.fetch(FetchDescriptor<MaruneSchemaV7.ExecutionSession>()).first {
            $0.endedAt == nil
        })
        #expect(openSession.record?.scheduledBlock?.id == ids.openTimerBlockID)
        let orphan = try #require(try block(ids.deletedRoutineBlockID).routineOccurrence)
        #expect(orphan.routine == nil)
        #expect(orphan.routineIDSnapshot == V6RichStoreFixture.uuid(59))

        let relaunched = try V7StoreGenerationMigrationCoordinator(
            bootstrap: fixture.bootstrap
        ).prepareActiveGeneration(result.activeGeneration, at: fixture.now.addingTimeInterval(60))
        #expect(!relaunched.didMigrate)
        #expect(relaunched.activeGeneration == result.activeGeneration)
    }

    @Test("A candidate that differs from the V6 records fails closed and leaves V6 in use")
    func candidateCorruptionKeepsV6() throws {
        let fixture = try MigrationFixture()
        defer { fixture.remove() }
        let (v6, _) = try fixture.makeV6Generation()
        let v6URL = try fixture.bootstrap.storeURL(v6)
        let v6Bytes = try fixture.storeArtifactBytes(v6URL)
        let directories = try fixture.generationDirectories()

        #expect(throws: V7StoreGenerationMigrationError.candidateValidationFailed) {
            try V7StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap,
                afterCandidateMigration: { context in
                    guard let project = try context.fetch(FetchDescriptor<MaruneSchemaV7.Project>()).first else {
                        return
                    }
                    project.title = "주입된 후보 손상"
                    try context.save()
                }
            ).prepareActiveGeneration(v6, at: fixture.now)
        }

        #expect(try fixture.bootstrap.readPointer().activeGeneration == v6)
        #expect(try fixture.bootstrap.schemaVersion(v6) == .v6)
        #expect(try fixture.storeArtifactBytes(v6URL) == v6Bytes)
        #expect(try fixture.generationDirectories() == directories)
    }

    @Test("A failure after the pointer switch puts the pointer back on V6 before the candidate goes")
    func pointerCommitFailureRestoresV6() throws {
        let fixture = try MigrationFixture()
        defer { fixture.remove() }
        let (v6, _) = try fixture.makeV6Generation()
        let directories = try fixture.generationDirectories()
        let failing = StoreGenerationBootstrap(
            maruneRoot: fixture.root,
            afterPointerCommit: { descriptor in
                if descriptor.generationID != v6.generationID { throw InjectedPointerFailure() }
            }
        )

        #expect(throws: V7StoreGenerationMigrationError.candidateValidationFailed) {
            try V7StoreGenerationMigrationCoordinator(bootstrap: failing)
                .prepareActiveGeneration(v6, at: fixture.now)
        }

        #expect(try fixture.bootstrap.readPointer().activeGeneration == v6)
        #expect(try fixture.bootstrap.readPreviousPointer().activeGeneration == v6)
        #expect(try fixture.generationDirectories() == directories)
    }

    @Test("A forged V7 marker, or a V7 seal without its marker, fails closed and opens nothing")
    func ambiguousSchemaEvidenceFailsClosed() throws {
        let fixture = try MigrationFixture()
        defer { fixture.remove() }
        let (v6, _) = try fixture.makeV6Generation()
        let v6URL = try fixture.bootstrap.storeURL(v6)
        let v6Bytes = try fixture.storeArtifactBytes(v6URL)

        try fixture.bootstrap.writeSchemaVersion(.v7, for: v6)
        #expect(throws: V7StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V7StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
                .prepareActiveGeneration(v6, at: fixture.now)
        }
        #expect(try fixture.storeArtifactBytes(v6URL) == v6Bytes)
        #expect(try fixture.bootstrap.readPointer().activeGeneration == v6)

        try fixture.bootstrap.writeSchemaVersion(.v6, for: v6)
        let migrated = try V7StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
            .prepareActiveGeneration(v6, at: fixture.now)
        try FileManager.default.removeItem(at: fixture.bootstrap.schemaMarkerURL(migrated.activeGeneration))
        #expect(throws: V7StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V7StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
        // The V6 step never reads a V7 generation as V5 either.
        try fixture.bootstrap.writeSchemaVersion(.v7, for: migrated.activeGeneration)
        #expect(throws: V6StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V6StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
    }

    @Test("A V5 store becomes V6 and then V7, and a failed V7 step leaves the new V6 generation in use")
    func v5StoreGoesThroughV6() async throws {
        let fixture = try MigrationFixture()
        defer { fixture.remove() }
        guard case .active(let v5, _) = try fixture.bootstrap.bootstrap(at: fixture.now) else {
            Issue.record("Expected a fresh generation")
            return
        }
        do {
            let container = try fixture.openV5(v5)
            let area = MaruneSchemaV5.LifeArea(name: "학업", createdAt: fixture.now)
            let project = MaruneSchemaV5.Project(
                title: "졸업", status: .active, paceState: .frontline, lifeArea: area, createdAt: fixture.now
            )
            let step = MaruneSchemaV5.ProjectStep(
                title: "발표", estimatedMinutes: 30, project: project, createdAt: fixture.now
            )
            container.mainContext.insert(area)
            container.mainContext.insert(project)
            container.mainContext.insert(step)
            try container.mainContext.save()
        }
        try fixture.bootstrap.writeSchemaVersion(.v5, for: v5)

        #expect(throws: V7StoreGenerationMigrationError.candidateValidationFailed) {
            try V7StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap,
                afterCandidateMigration: { context in
                    guard let item = try context.fetch(FetchDescriptor<MaruneSchemaV7.WorkItem>()).first else {
                        return
                    }
                    item.title = "주입된 후보 손상"
                    try context.save()
                }
            ).prepareActiveGeneration(v5, at: fixture.now)
        }
        let v6 = try fixture.bootstrap.readPointer().activeGeneration
        #expect(v6 != v5)
        #expect(try fixture.bootstrap.schemaVersion(v6) == .v6)

        // The next launch retries from that V6 generation.
        let retried = try V7StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
            .prepareActiveGeneration(v6, at: fixture.now.addingTimeInterval(60))
        #expect(retried.didMigrate)
        let current = try fixture.openV7(retried.activeGeneration)
        let items = try current.mainContext.fetch(FetchDescriptor<MaruneSchemaV7.WorkItem>())
        #expect(items.map(\.title) == ["발표"])
        #expect(items.first?.project?.title == "졸업")
    }

    @Test("A fresh install ends on an empty sealed V7 generation")
    func freshInstallEndsOnV7() throws {
        let fixture = try MigrationFixture()
        defer { fixture.remove() }
        guard case .active(let fresh, _) = try fixture.bootstrap.bootstrap(at: fixture.now) else {
            Issue.record("Expected a fresh generation")
            return
        }

        let result = try V7StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
            .prepareActiveGeneration(fresh, at: fixture.now)

        #expect(result.didMigrate)
        #expect(try fixture.bootstrap.schemaVersion(result.activeGeneration) == .v7)
        #expect(try fixture.bootstrap.readSeal(result.activeGeneration.generationID).schemaVersion == .v7)
        let current = try fixture.openV7(result.activeGeneration)
        #expect(try current.mainContext.fetchCount(FetchDescriptor<MaruneSchemaV7.Project>()) == 0)
    }

    @Test("A restore a V6 build prepared stops before activation, and a committed one settles and migrates")
    func pendingV6Restores() throws {
        let pending = try MigrationFixture()
        defer { pending.remove() }
        let (v6, _) = try pending.makeV6Generation(includeOpenTimer: false, includeDeletedRoutineOccurrence: false)
        let v6Bytes = try pending.storeArtifactBytes(pending.bootstrap.storeURL(v6))
        try pending.bootstrap.writeJournal(pending.journal(candidate: v6, state: .readyForActivation))

        guard case .recoveryRequired(let report) = try pending.bootstrap.bootstrap(at: pending.now) else {
            Issue.record("A V6 restore must not be activated by the V7 stack")
            return
        }
        #expect(report.issues.map(\.code) == ["legacy-restore-resume-requires-v6"])
        #expect(FileManager.default.fileExists(atPath: pending.bootstrap.pendingJournalURL.path))
        #expect(try pending.bootstrap.readPointer().activeGeneration == v6)
        #expect(try pending.storeArtifactBytes(pending.bootstrap.storeURL(v6)) == v6Bytes)

        let committed = try MigrationFixture()
        defer { committed.remove() }
        let (restored, _) = try committed.makeV6Generation(includeOpenTimer: false, includeDeletedRoutineOccurrence: false)
        try committed.bootstrap.writeJournal(committed.journal(candidate: restored, state: .activationCommitted))

        guard case .active(let active, let notice) = try committed.bootstrap.bootstrap(at: committed.now) else {
            Issue.record("A committed V6 restore settles without opening its store")
            return
        }
        #expect(active == restored)
        #expect(notice != nil)
        #expect(!FileManager.default.fileExists(atPath: committed.bootstrap.pendingJournalURL.path))
        #expect(try committed.bootstrap.schemaVersion(restored) == .v6)
        let migrated = try V7StoreGenerationMigrationCoordinator(bootstrap: committed.bootstrap)
            .prepareActiveGeneration(active, at: committed.now)
        #expect(migrated.didMigrate)
        #expect(try committed.bootstrap.schemaVersion(migrated.activeGeneration) == .v7)
    }
}

private struct InjectedPointerFailure: Error {}

@MainActor
private final class MigrationFixture {
    let root: URL
    let bootstrap: StoreGenerationBootstrap
    let now = V6RichStoreFixture.now

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("marune-v7-migration-\(UUID().uuidString)", isDirectory: true)
        bootstrap = StoreGenerationBootstrap(maruneRoot: root)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    /// A sealed V6 generation made the way the V6 build made one, holding the rich V6 store.
    func makeV6Generation(
        includeOpenTimer: Bool = true,
        includeDeletedRoutineOccurrence: Bool = true
    ) throws -> (StoreGenerationDescriptor, V6RichStoreFixture.IDs) {
        guard case .active(let fresh, _) = try bootstrap.bootstrap(at: now) else {
            throw V7StoreGenerationMigrationError.sourceGenerationUnavailable
        }
        let v6 = try V6StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(fresh, at: now)
            .activeGeneration
        let ids: V6RichStoreFixture.IDs
        do {
            let container = try openV6(v6)
            ids = try V6RichStoreFixture.seed(
                into: container.mainContext,
                includeOpenTimer: includeOpenTimer,
                includeDeletedRoutineOccurrence: includeDeletedRoutineOccurrence
            )
        }
        return (v6, ids)
    }

    /// The V6 records, read from a copy so the generation itself stays unopened.
    func readV6(_ descriptor: StoreGenerationDescriptor) throws -> OperationalRealitySnapshot {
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
        let schema = Schema(versionedSchema: MaruneSchemaV6.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV6Read", schema: schema, url: copy.appendingPathComponent("Marune.store"),
            allowsSave: true, cloudKitDatabase: .none
        )])
        return try MaruneSchemaV6Records.snapshot(container.mainContext, capturedAt: now)
    }

    func openV5(_ descriptor: StoreGenerationDescriptor) throws -> ModelContainer {
        let schema = Schema(versionedSchema: MaruneSchemaV5.self)
        return try ModelContainer(
            for: schema,
            migrationPlan: MaruneMigrationPlan.self,
            configurations: [ModelConfiguration(
                "MaruneV5Fixture", schema: schema, url: try bootstrap.storeURL(descriptor),
                allowsSave: true, cloudKitDatabase: .none
            )]
        )
    }

    /// A V7 generation through the V7 stack, which reads it as it is.
    func openV7(_ descriptor: StoreGenerationDescriptor) throws -> ModelContainer {
        let schema = Schema(versionedSchema: MaruneSchemaV7.self)
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV7Read", schema: schema, url: try bootstrap.storeURL(descriptor),
            allowsSave: true, cloudKitDatabase: .none
        )])
    }

    func openV6(_ descriptor: StoreGenerationDescriptor) throws -> ModelContainer {
        let schema = Schema(versionedSchema: MaruneSchemaV6.self)
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV6Fixture", schema: schema, url: try bootstrap.storeURL(descriptor),
            allowsSave: true, cloudKitDatabase: .none
        )])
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
