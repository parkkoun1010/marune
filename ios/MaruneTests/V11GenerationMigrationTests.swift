import Foundation
import SwiftData
import Testing
@testable import Marune

/// V10 → V11 adds the import origins (2026-12-01) and, as U1 changed V11 in place (2026-12-05), the week
/// targets and new columns on five models. A V10 store becomes a new V11 generation only when every
/// record arrived as it was, with the new keys null and the new tables empty, before and after a reopen,
/// with the same integrity issues; a failure leaves the V10 generation in use. A V11 store written
/// before U1 is refused.
@MainActor
@Suite("V10 to V11 generation-staged migration")
struct V11GenerationMigrationTests {
    @Test("V11 declares V10's classes again, five with U1's optional columns, and two new tables with no relationship and no unique field")
    func schemaContract() {
        #expect(MaruneSchemaV11.versionIdentifier == Schema.Version(11, 0, 0))
        #expect(MaruneSchemaV11.models.count == 16)
        let names = { (models: [any PersistentModel.Type]) in
            Set(models.map { String(describing: $0) })
        }
        #expect(names(MaruneSchemaV11.models) == names(MaruneSchemaV10.models).union(["ImportOrigin", "WeekTarget"]))
        #expect(MaruneSchemaV11.ScheduledBlock.self != MaruneSchemaV10.ScheduledBlock.self)
        #expect(MaruneSchemaV11.Routine.self != MaruneSchemaV10.Routine.self)
        #expect(MaruneSchemaV11.RecurringTimePattern.self != MaruneSchemaV10.RecurringTimePattern.self)
        #expect(MaruneSchemaV11.PlanningTrustEvent.self == MaruneSchemaV10.PlanningTrustEvent.self)
        #expect(MaruneSchemaV11.ConfirmedPlanningIntent.self == MaruneSchemaV10.ConfirmedPlanningIntent.self)
        #expect(ScheduledBlock.self == MaruneSchemaV11.ScheduledBlock.self)
        #expect(RecurringTimePattern.self == MaruneSchemaV11.RecurringTimePattern.self)
        #expect(ImportOrigin.self == MaruneSchemaV11.ImportOrigin.self)
        #expect(WeekTarget.self == MaruneSchemaV11.WeekTarget.self)

        // Every V10 attribute and link keeps its shape; five models gain exactly U1's columns, each
        // optional and not unique, so every existing row reads them as nil.
        let v10 = Dictionary(uniqueKeysWithValues: Schema(versionedSchema: MaruneSchemaV10.self).entities.map {
            ($0.name, $0)
        })
        let v11 = Dictionary(uniqueKeysWithValues: Schema(versionedSchema: MaruneSchemaV11.self).entities.map {
            ($0.name, $0)
        })
        #expect(v10.count == 14)
        #expect(Set(v11.keys) == Set(v10.keys).union(["ImportOrigin", "WeekTarget"]))
        let added: [String: Set<String>] = [
            "RecurringTimePattern": ["routineID", "workItemID"],
            "Routine": ["availableWindowsData"],
            "Project": ["availableWindowsData"],
            "ScheduledBlock": ["cancellationReasonRaw", "pushedOutByBlockID"],
            "ProjectWorkBlock": ["generationKey"],
        ]
        let describe = { (attribute: Schema.Attribute) in
            "\(attribute.name):\(attribute.valueType):\(attribute.isOptional):\(attribute.isUnique)"
        }
        let links = { (entity: Schema.Entity?) in Set((entity?.relationships ?? []).map(\.name)) }
        for name in v10.keys {
            let new = added[name, default: []]
            let attributes = v11[name]?.attributes ?? []
            #expect(Set(attributes.filter { !new.contains($0.name) }.map(describe))
                == Set((v10[name]?.attributes ?? []).map(describe)), "\(name)")
            #expect(Set(attributes.map(\.name)) == Set((v10[name]?.attributes ?? []).map(\.name)).union(new), "\(name)")
            #expect(attributes.filter { new.contains($0.name) }.allSatisfy { $0.isOptional && !$0.isUnique }, "\(name)")
            #expect(links(v11[name]) == links(v10[name]), "\(name)")
        }

        // The new tables name other records by ID and hold nothing unique.
        let origin = v11["ImportOrigin"]
        #expect(Set((origin?.attributes ?? []).map(\.name)) == ["id", "originKey", "scheduledBlockID", "createdAt"])
        let target = v11["WeekTarget"]
        #expect(Set((target?.attributes ?? []).map(\.name)) == [
            "id", "weekStart", "targetKindRaw", "targetID", "deltaMinutes",
        ])
        for entity in [origin, target] {
            #expect(entity?.attributes.contains { $0.isOptional } == false)
            #expect(entity?.relationships.isEmpty == true)
            #expect(entity?.uniquenessConstraints.isEmpty == true)
            #expect(entity?.attributes.contains { $0.isUnique } == false)
        }
        #expect(WeekTargetKind.allCases.map(\.rawValue) == ["routine", "project", "task"])
        #expect(ScheduledBlockCancellationReason.allCases.map(\.rawValue)
            == ["pushedOut", "userCancelled", "proposalRemoved", "rested"])
        #expect(RecurringTimePatternTreatment.allCases.map(\.rawValue)
            == ["unavailable", "protected", "usualFixed", "usualShortenable", "usualFree", "usualBuffer"])
    }

    @Test("A rich V10 store becomes a sealed V11 generation with every record and field, U1's keys null, and the new tables empty")
    func richV10StoreMigrates() async throws {
        let fixture = try V11MigrationFixture()
        defer { fixture.remove() }
        let (v10, ids) = try fixture.makeV10Generation()
        let v10URL = try fixture.bootstrap.storeURL(v10)
        let v10Bytes = try fixture.storeArtifactBytes(v10URL)
        let v10Snapshot = try fixture.readV10(v10)
        // V10's own value is there to be carried, and every kind V10 has holds a row.
        #expect(v10Snapshot.sourceSchemaVersion == "MaruneSchemaV10")
        #expect(v10Snapshot.records(.routine).contains { $0.payload["projectID"] == .uuid(ids.projectID) })
        #expect(v10Snapshot.records(.recurringTimePattern).contains { $0.payload["projectID"] == .uuid(ids.projectID) })
        for kind in BackupModelKind.allCases {
            let isNew = kind == .importOrigin || kind == .weekTarget
            #expect(v10Snapshot.records(kind).isEmpty == isNew, "\(kind)")
        }
        let expected = try OperationalSnapshotTranslation.toCurrent(v10Snapshot)
        #expect(expected.sourceSchemaVersion == "MaruneSchemaV11r2")
        let expectedIssues = try OperationalIntegrityEvaluator().evaluate(snapshot: expected, asOf: fixture.now).issues
        #expect(expectedIssues.contains { $0.code == "missing-routine" })

        let result = try V11StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
            .prepareActiveGeneration(v10, at: fixture.now)

        #expect(result.didMigrate)
        #expect(result.activeGeneration.generationID != v10.generationID)
        #expect(try fixture.bootstrap.readPointer().activeGeneration == result.activeGeneration)
        #expect(try fixture.bootstrap.schemaVersion(result.activeGeneration) == .v11)
        // The marker U1 writes, which a build before U1 does not know.
        let marker = try String(
            contentsOf: fixture.bootstrap.schemaMarkerURL(result.activeGeneration), encoding: .utf8
        )
        #expect(marker.contains("\"schemaVersion\":\"MaruneSchemaV11r2\""))
        let seal = try fixture.bootstrap.readSeal(result.activeGeneration.generationID)
        #expect(seal.schemaVersion == .v11)
        #expect(seal.origin == .schemaMigration)
        // The seal counts the sixteen kinds of this build, every one, and no removed table.
        #expect(seal.modelCounts.map(\.modelKind) == BackupModelKind.allCases.sorted { $0.rawValue < $1.rawValue })
        #expect(seal.modelCounts.count == 16)
        #expect(!(try String(
            contentsOf: fixture.bootstrap.sealURL(result.activeGeneration.generationID), encoding: .utf8
        )).contains("replan-bank-entry"))
        // The V10 generation was never opened: its files and marker are as they were.
        #expect(try fixture.storeArtifactBytes(v10URL) == v10Bytes)
        #expect(try fixture.bootstrap.schemaVersion(v10) == .v10)

        let current = try PersistenceController.temporaryDisk(
            at: fixture.bootstrap.storeURL(result.activeGeneration)
        )
        let actual = try await current.planningOwner.captureOperationalReality(at: fixture.now)
        #expect(actual == expected)
        #expect(actual.modelCounts == v10Snapshot.modelCounts)
        // Every record equals the V10 record with U1's keys added, null, and no other change.
        for kind in BackupModelKind.allCases {
            #expect(actual.records(kind).map(\.stableID) == v10Snapshot.records(kind).map(\.stableID), "\(kind)")
            #expect(actual.records(kind).map(\.payload)
                == v10Snapshot.records(kind).map { V11MigrationFixture.withU1Keys($0.payload, kind) }, "\(kind)")
        }
        #expect(actual.records(.importOrigin).isEmpty)
        #expect(actual.records(.weekTarget).isEmpty)
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: actual, asOf: fixture.now).issues
            == expectedIssues)

        let context = ModelContext(current.container)
        #expect(try context.fetch(FetchDescriptor<ImportOrigin>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<WeekTarget>()).isEmpty)
        // Each of U1's columns reads nil on every row V10 had.
        let projects = try context.fetch(FetchDescriptor<Project>())
        let blocks = try context.fetch(FetchDescriptor<ScheduledBlock>())
        let details = try context.fetch(FetchDescriptor<ProjectWorkBlock>())
        #expect(!projects.isEmpty && !blocks.isEmpty && !details.isEmpty)
        #expect(projects.allSatisfy { $0.availableWindowsData == nil })
        #expect(try context.fetch(FetchDescriptor<Routine>()).allSatisfy { $0.availableWindowsData == nil })
        #expect(blocks.allSatisfy { $0.cancellationReasonRaw == nil && $0.pushedOutByBlockID == nil })
        #expect(details.allSatisfy { $0.generationKey == nil })
        #expect(try context.fetch(FetchDescriptor<RecurringTimePattern>()).allSatisfy {
            $0.routineID == nil && $0.workItemID == nil
        })
        let routines = try context.fetch(FetchDescriptor<Routine>())
        #expect(Set(routines.map(\.id)) == ids.routineIDs)
        #expect(routines.contains { $0.projectID == ids.projectID })
        let patterns = try context.fetch(FetchDescriptor<RecurringTimePattern>())
        #expect(Set(patterns.map(\.id)) == ids.patternIDs)
        #expect(patterns.contains { $0.projectID == ids.projectID && $0.lifeAreaID == ids.studyAreaID })
        let study = try #require(try context.fetch(FetchDescriptor<LifeArea>()).first { $0.id == ids.studyAreaID })
        #expect(study.colorHex == ids.pickedColor)

        let relaunched = try V11StoreGenerationMigrationCoordinator(bootstrap: fixture.bootstrap)
            .prepareActiveGeneration(result.activeGeneration, at: fixture.now.addingTimeInterval(60))
        #expect(!relaunched.didMigrate)
        #expect(relaunched.activeGeneration == result.activeGeneration)
    }

    @Test("A candidate that differs from the V10 records brought to V11 fails closed and leaves V10 in use")
    func candidateCorruptionKeepsV10() throws {
        let fixture = try V11MigrationFixture()
        defer { fixture.remove() }
        let (v10, ids) = try fixture.makeV10Generation()
        let v10URL = try fixture.bootstrap.storeURL(v10)
        let v10Bytes = try fixture.storeArtifactBytes(v10URL)
        let directories = try fixture.generationDirectories()
        let now = fixture.now

        // A week target is a difference: the table starts empty.
        #expect(throws: V11StoreGenerationMigrationError.candidateValidationFailed) {
            try V11StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap,
                afterCandidateMigration: { context in
                    context.insert(MaruneSchemaV11.WeekTarget(
                        weekStart: now, targetKindRaw: WeekTargetKind.task.rawValue, targetID: ids.stepID,
                        deltaMinutes: 30
                    ))
                    try context.save()
                }
            ).prepareActiveGeneration(v10, at: now)
        }
        #expect(try fixture.bootstrap.readPointer().activeGeneration == v10)
        #expect(try fixture.bootstrap.schemaVersion(v10) == .v10)
        #expect(try fixture.storeArtifactBytes(v10URL) == v10Bytes)
        #expect(try fixture.generationDirectories() == directories)

        // So is a value in a column U1 added: each starts null.
        #expect(throws: V11StoreGenerationMigrationError.candidateValidationFailed) {
            try V11StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap,
                afterCandidateMigration: { context in
                    for block in try context.fetch(FetchDescriptor<MaruneSchemaV11.ScheduledBlock>()) {
                        block.cancellationReasonRaw = ScheduledBlockCancellationReason.rested.rawValue
                    }
                    try context.save()
                }
            ).prepareActiveGeneration(v10, at: now)
        }
        #expect(try fixture.bootstrap.readPointer().activeGeneration == v10)

        // So is an import origin, even one that names a block of the store.
        #expect(throws: V11StoreGenerationMigrationError.candidateValidationFailed) {
            try V11StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap,
                afterCandidateMigration: { context in
                    guard let block = try context.fetch(FetchDescriptor<MaruneSchemaV11.ScheduledBlock>()).first else {
                        return
                    }
                    context.insert(MaruneSchemaV11.ImportOrigin(
                        originKey: "injected", scheduledBlockID: block.id, createdAt: now
                    ))
                    try context.save()
                }
            ).prepareActiveGeneration(v10, at: now)
        }
        #expect(try fixture.bootstrap.readPointer().activeGeneration == v10)

        // And a V10 value that did not arrive as it was.
        #expect(throws: V11StoreGenerationMigrationError.candidateValidationFailed) {
            try V11StoreGenerationMigrationCoordinator(
                bootstrap: fixture.bootstrap,
                afterCandidateMigration: { context in
                    for routine in try context.fetch(FetchDescriptor<MaruneSchemaV11.Routine>()) {
                        routine.projectID = nil
                    }
                    try context.save()
                }
            ).prepareActiveGeneration(v10, at: now)
        }
        #expect(try fixture.bootstrap.readPointer().activeGeneration == v10)
        #expect(try fixture.storeArtifactBytes(v10URL) == v10Bytes)
        #expect(try fixture.generationDirectories() == directories)
    }

    @Test("A failure after the pointer switch puts the pointer back on V10 before the candidate goes")
    func pointerCommitFailureRestoresV10() throws {
        let fixture = try V11MigrationFixture()
        defer { fixture.remove() }
        let (v10, _) = try fixture.makeV10Generation()
        let directories = try fixture.generationDirectories()
        let failing = StoreGenerationBootstrap(
            maruneRoot: fixture.bootstrap.maruneRoot,
            afterPointerCommit: { descriptor in
                if descriptor.generationID != v10.generationID { throw V11InjectedPointerFailure() }
            }
        )

        #expect(throws: V11StoreGenerationMigrationError.candidateValidationFailed) {
            try V11StoreGenerationMigrationCoordinator(bootstrap: failing)
                .prepareActiveGeneration(v10, at: fixture.now)
        }
        #expect(try fixture.bootstrap.readPointer().activeGeneration == v10)
        #expect(try fixture.bootstrap.readPreviousPointer().activeGeneration == v10)
        #expect(try fixture.generationDirectories() == directories)
    }

    @Test("A forged V11 marker, or a V11 seal without its marker, fails closed, and earlier steps refuse V11")
    func ambiguousSchemaEvidenceFailsClosed() throws {
        let fixture = try V11MigrationFixture()
        defer { fixture.remove() }
        let bootstrap = fixture.bootstrap
        let (v10, _) = try fixture.makeV10Generation()
        let v10URL = try bootstrap.storeURL(v10)
        let v10Bytes = try fixture.storeArtifactBytes(v10URL)

        try bootstrap.writeSchemaVersion(.v11, for: v10)
        #expect(throws: V11StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V11StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
                .prepareActiveGeneration(v10, at: fixture.now)
        }
        #expect(try fixture.storeArtifactBytes(v10URL) == v10Bytes)
        #expect(try bootstrap.readPointer().activeGeneration == v10)

        try bootstrap.writeSchemaVersion(.v10, for: v10)
        let migrated = try V11StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(v10, at: fixture.now)
        try FileManager.default.removeItem(at: bootstrap.schemaMarkerURL(migrated.activeGeneration))
        #expect(throws: V11StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V11StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
        // The V10, V9, V8, V7, and V6 steps never read a V11 generation.
        try bootstrap.writeSchemaVersion(.v11, for: migrated.activeGeneration)
        #expect(throws: V10StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V10StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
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

        // Nor one whose marker is the retired pre-U1 V11 one, by that marker alone, with no seal beside
        // it: the V11 step refuses it, and no earlier step reads it as an older store.
        try FileManager.default.removeItem(at: bootstrap.sealURL(migrated.activeGeneration.generationID))
        try bootstrap.writeSchemaVersion(.v11BeforeU1, for: migrated.activeGeneration)
        let migratedBytes = try fixture.storeArtifactBytes(bootstrap.storeURL(migrated.activeGeneration))
        #expect(throws: PersistenceBootstrapFailure.self) {
            try V11StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
        #expect(throws: V10StoreGenerationMigrationError.sourceSchemaUnsupported) {
            try V10StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
                .prepareActiveGeneration(migrated.activeGeneration, at: fixture.now)
        }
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
        #expect(try fixture.storeArtifactBytes(bootstrap.storeURL(migrated.activeGeneration)) == migratedBytes)
        #expect(try bootstrap.readPointer().activeGeneration == migrated.activeGeneration)
    }

    @Test("A V11 store written before U1 is refused clearly before its seal is read, and nothing is opened or written")
    func v11StoreBeforeU1IsRefused() throws {
        let fixture = try V11MigrationFixture()
        defer { fixture.remove() }
        let bootstrap = fixture.bootstrap
        let (v10, _) = try fixture.makeV10Generation(includeOpenTimer: false, includeDeletedRoutineOccurrence: false)
        let old = try V11StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(v10, at: fixture.now)
            .activeGeneration
        // Restores whose candidate is that store, bound to its seal while it can still be read.
        let pendingRestore = try fixture.journal(candidate: old, state: .readyForActivation)
        let committedRestore = try fixture.journal(candidate: old, state: .activationCommitted)
        try fixture.makeBeforeU1(old)
        let storeURL = try bootstrap.storeURL(old)
        let storeBytes = try fixture.storeArtifactBytes(storeURL)
        let marker = try Data(contentsOf: bootstrap.schemaMarkerURL(old))
        let seal = try Data(contentsOf: bootstrap.sealURL(old.generationID))
        let pointer = try bootstrap.readPointer()
        let directories = try fixture.generationDirectories()
        #expect(String(decoding: marker, as: UTF8.self).contains("\"schemaVersion\":\"MaruneSchemaV11\""))
        // This build cannot read its seal: the seal counts the replan bank.
        #expect(throws: (any Error).self) { _ = try bootstrap.readSeal(old.generationID) }

        let refusal = PersistenceBootstrapFailure(report: BootstrapIntegrityReport(
            level: .blocking, issues: [BootstrapIntegrityIssue(code: "store-written-before-u1")]
        ))
        #expect(throws: refusal) {
            try V11StoreGenerationMigrationCoordinator(bootstrap: bootstrap).prepareActiveGeneration(old, at: fixture.now)
        }
        #expect(try fixture.storeArtifactBytes(storeURL) == storeBytes)
        #expect(try Data(contentsOf: bootstrap.schemaMarkerURL(old)) == marker)
        #expect(try Data(contentsOf: bootstrap.sealURL(old.generationID)) == seal)
        #expect(try bootstrap.readPointer() == pointer)
        #expect(try fixture.generationDirectories() == directories)

        // A restore of it, prepared or committed, stops at the recovery screen with the same code.
        for journal in [pendingRestore, committedRestore] {
            try bootstrap.writeJournal(journal)
            guard case .recoveryRequired(let report) = try bootstrap.bootstrap(at: fixture.now) else {
                Issue.record("A restore of a V11 store from before U1 must stop at recovery")
                continue
            }
            #expect(report == refusal.report)
            #expect(try fixture.storeArtifactBytes(storeURL) == storeBytes)
            #expect(try bootstrap.readPointer() == pointer)
        }
    }

    @Test("A marker this build does not know stops before anything is opened or written, as a build before U1 stops on U1's")
    func unknownMarkerOpensNothing() throws {
        let fixture = try V11MigrationFixture()
        defer { fixture.remove() }
        let bootstrap = fixture.bootstrap
        let (v10, _) = try fixture.makeV10Generation(includeOpenTimer: false, includeDeletedRoutineOccurrence: false)
        let markerURL = try bootstrap.schemaMarkerURL(v10)
        let written = try String(contentsOf: markerURL, encoding: .utf8)
        #expect(written.contains("\"MaruneSchemaV10\""))
        try written.replacingOccurrences(of: "\"MaruneSchemaV10\"", with: "\"MaruneSchemaV12\"")
            .write(to: markerURL, atomically: true, encoding: .utf8)
        let marker = try Data(contentsOf: markerURL)
        let storeBytes = try fixture.storeArtifactBytes(bootstrap.storeURL(v10))
        let pointer = try bootstrap.readPointer()
        let directories = try fixture.generationDirectories()

        #expect(throws: DecodingError.self) {
            try V11StoreGenerationMigrationCoordinator(bootstrap: bootstrap).prepareActiveGeneration(v10, at: fixture.now)
        }
        #expect(try fixture.storeArtifactBytes(bootstrap.storeURL(v10)) == storeBytes)
        #expect(try Data(contentsOf: markerURL) == marker)
        #expect(try bootstrap.readPointer() == pointer)
        #expect(try fixture.generationDirectories() == directories)
    }

    @Test("A V9 store goes V9, V10, V11, and a failed V11 step leaves the new V10 generation in use")
    func v9StoreGoesThroughV10() throws {
        let fixture = try V11MigrationFixture()
        defer { fixture.remove() }
        let bootstrap = fixture.bootstrap
        let (v9, ids) = try fixture.base.makeV9Generation()

        #expect(throws: V11StoreGenerationMigrationError.candidateValidationFailed) {
            try V11StoreGenerationMigrationCoordinator(
                bootstrap: bootstrap,
                afterCandidateMigration: { context in
                    guard let item = try context.fetch(FetchDescriptor<MaruneSchemaV11.WorkItem>()).first else {
                        return
                    }
                    item.title = "주입된 후보 손상"
                    try context.save()
                }
            ).prepareActiveGeneration(v9, at: fixture.now)
        }
        let v10 = try bootstrap.readPointer().activeGeneration
        #expect(v10 != v9)
        #expect(try bootstrap.schemaVersion(v10) == .v10)

        let retried = try V11StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(v10, at: fixture.now.addingTimeInterval(60))
        #expect(retried.didMigrate)
        #expect(try bootstrap.schemaVersion(retried.activeGeneration) == .v11)
        let current = try PersistenceController.temporaryDisk(at: bootstrap.storeURL(retried.activeGeneration))
        let context = ModelContext(current.container)
        #expect(try context.fetch(FetchDescriptor<WorkItem>()).contains { $0.id == ids.stepID })
        // The color V9 stored and the empty project links of the V10 step stay as they were.
        let study = try #require(try context.fetch(FetchDescriptor<LifeArea>()).first { $0.id == ids.studyAreaID })
        #expect(study.colorHex == ids.pickedColor)
        #expect(try context.fetch(FetchDescriptor<Routine>()).allSatisfy { $0.projectID == nil })
        #expect(try context.fetch(FetchDescriptor<WeekTarget>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<ImportOrigin>()).isEmpty)
    }

    @Test("A fresh install ends on an empty sealed V11 generation")
    func freshInstallEndsOnV11() async throws {
        let fixture = try V11MigrationFixture()
        defer { fixture.remove() }
        let bootstrap = fixture.bootstrap
        guard case .active(let fresh, _) = try bootstrap.bootstrap(at: fixture.now) else {
            Issue.record("Expected a fresh generation")
            return
        }
        let result = try V11StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(fresh, at: fixture.now)
        #expect(result.didMigrate)
        #expect(try bootstrap.schemaVersion(result.activeGeneration) == .v11)
        #expect(try bootstrap.readSeal(result.activeGeneration.generationID).schemaVersion == .v11)
        let current = try PersistenceController.temporaryDisk(at: bootstrap.storeURL(result.activeGeneration))
        let snapshot = try await current.planningOwner.captureOperationalReality(at: fixture.now)
        #expect(snapshot.modelCounts.values.allSatisfy { $0 == 0 })
    }

    @Test("A restore a V10 build prepared stops before activation, and a committed one settles and migrates")
    func pendingV10Restores() throws {
        let pending = try V11MigrationFixture()
        defer { pending.remove() }
        let (v10, _) = try pending.makeV10Generation(includeOpenTimer: false, includeDeletedRoutineOccurrence: false)
        let v10Bytes = try pending.storeArtifactBytes(pending.bootstrap.storeURL(v10))
        try pending.bootstrap.writeJournal(pending.journal(candidate: v10, state: .readyForActivation))
        guard case .recoveryRequired(let report) = try pending.bootstrap.bootstrap(at: pending.now) else {
            Issue.record("A V10 restore must not be activated by the V11 stack")
            return
        }
        #expect(report.issues.map(\.code) == ["legacy-restore-resume-requires-v10"])
        #expect(FileManager.default.fileExists(atPath: pending.bootstrap.pendingJournalURL.path))
        #expect(try pending.bootstrap.readPointer().activeGeneration == v10)
        #expect(try pending.storeArtifactBytes(pending.bootstrap.storeURL(v10)) == v10Bytes)

        let committed = try V11MigrationFixture()
        defer { committed.remove() }
        let (restored, _) = try committed.makeV10Generation(
            includeOpenTimer: false, includeDeletedRoutineOccurrence: false
        )
        try committed.bootstrap.writeJournal(committed.journal(candidate: restored, state: .activationCommitted))
        guard case .active(let active, let notice) = try committed.bootstrap.bootstrap(at: committed.now) else {
            Issue.record("A committed V10 restore settles without opening its store")
            return
        }
        #expect(active == restored)
        #expect(notice != nil)
        #expect(!FileManager.default.fileExists(atPath: committed.bootstrap.pendingJournalURL.path))
        #expect(try committed.bootstrap.schemaVersion(restored) == .v10)
        let migrated = try V11StoreGenerationMigrationCoordinator(bootstrap: committed.bootstrap)
            .prepareActiveGeneration(active, at: committed.now)
        #expect(migrated.didMigrate)
        #expect(try committed.bootstrap.schemaVersion(migrated.activeGeneration) == .v11)
    }
}

private struct V11InjectedPointerFailure: Error {}

/// A V10 generation made the way the V10 build made it: the V9 store of `V10MigrationFixture` taken
/// through the V10 step, then given V10's own value with the V10 stack, a project on a routine and on a
/// 보호 일정 item.
@MainActor
final class V11MigrationFixture {
    let base: V10MigrationFixture
    var now: Date { base.now }
    var bootstrap: StoreGenerationBootstrap { base.bootstrap }

    init() throws {
        base = try V10MigrationFixture()
    }

    func remove() {
        base.remove()
    }

    func makeV10Generation(
        includeOpenTimer: Bool = true,
        includeDeletedRoutineOccurrence: Bool = true
    ) throws -> (StoreGenerationDescriptor, V10MigrationFixture.IDs) {
        let (v9, ids) = try base.makeV9Generation(
            includeOpenTimer: includeOpenTimer,
            includeDeletedRoutineOccurrence: includeDeletedRoutineOccurrence
        )
        let v10 = try V10StoreGenerationMigrationCoordinator(bootstrap: bootstrap)
            .prepareActiveGeneration(v9, at: now)
            .activeGeneration
        do {
            let container = try base.openV10(v10)
            let context = container.mainContext
            guard let routine = try context.fetch(FetchDescriptor<MaruneSchemaV10.Routine>()).first,
                  let pattern = try context.fetch(FetchDescriptor<MaruneSchemaV10.RecurringTimePattern>())
                      .first(where: { $0.lifeAreaID == ids.studyAreaID }) else {
                throw V11StoreGenerationMigrationError.sourceGenerationUnavailable
            }
            routine.projectID = ids.projectID
            pattern.projectID = ids.projectID
            try context.save()
        }
        return (v10, ids)
    }

    /// The V10 records, read from a copy so the generation itself stays unopened.
    func readV10(_ descriptor: StoreGenerationDescriptor) throws -> OperationalRealitySnapshot {
        let copy = base.base.base.root.appendingPathComponent("read-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: copy) }
        let source = try bootstrap.storeURL(descriptor)
        for suffix in ["", "-wal", "-shm"] where FileManager.default.fileExists(atPath: source.path + suffix) {
            try FileManager.default.copyItem(
                atPath: source.path + suffix,
                toPath: copy.appendingPathComponent("Marune.store").path + suffix
            )
        }
        let schema = Schema(versionedSchema: MaruneSchemaV10.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV10Read", schema: schema, url: copy.appendingPathComponent("Marune.store"),
            allowsSave: true, cloudKitDatabase: .none
        )])
        return try MaruneSchemaV10Records.snapshot(container.mainContext, capturedAt: now)
    }

    func journal(candidate: StoreGenerationDescriptor, state: PendingRestoreState) throws -> PendingRestoreJournal {
        try base.base.base.journal(candidate: candidate, state: state)
    }

    /// The keys U1 added to existing records (`docs/USUAL_WEEK_PLAN.md` §1.7), as the plan lists them.
    static let u1Keys: [BackupModelKind: [String]] = [
        .project: ["availableWindowsData"],
        .routine: ["availableWindowsData"],
        .scheduledBlock: ["cancellationReasonRaw", "pushedOutByBlockID"],
        .projectWorkBlock: ["generationKey"],
        .recurringTimePattern: ["routineID", "workItemID"],
    ]

    /// A V10 record's payload as V11 holds it: U1's keys added, null.
    static func withU1Keys(_ payload: [String: ExactBackupValue], _ kind: BackupModelKind) -> [String: ExactBackupValue] {
        payload.merging(u1Keys[kind, default: []].map { ($0, ExactBackupValue.null) }) { _, added in added }
    }

    /// Makes `generation`, a V11 generation, look as a build before U1 left one: its marker says
    /// "MaruneSchemaV11" and its seal counts the replan bank, a kind this build no longer has.
    func makeBeforeU1(_ generation: StoreGenerationDescriptor) throws {
        try bootstrap.writeSchemaVersion(.v11BeforeU1, for: generation)
        let sealURL = bootstrap.sealURL(generation.generationID)
        let seal = try String(contentsOf: sealURL, encoding: .utf8)
        #expect(seal.contains("\"schemaVersion\":\"MaruneSchemaV11r2\""))
        #expect(seal.contains("\"modelCounts\":["))
        try seal
            .replacingOccurrences(of: "\"schemaVersion\":\"MaruneSchemaV11r2\"", with: "\"schemaVersion\":\"MaruneSchemaV11\"")
            .replacingOccurrences(
                of: "\"modelCounts\":[",
                with: "\"modelCounts\":[{\"count\":0,\"modelKind\":\"replan-bank-entry\"},"
            )
            .write(to: sealURL, atomically: true, encoding: .utf8)
    }

    func storeArtifactBytes(_ storeURL: URL) throws -> [String: Data] {
        try base.storeArtifactBytes(storeURL)
    }

    func generationDirectories() throws -> Set<String> {
        try base.generationDirectories()
    }
}
