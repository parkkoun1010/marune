import Foundation
import SwiftData
import Testing
@testable import Marune

/// V11 has two tables of its own, the import origins (`ImportOrigin`, 2026-12-01) and, as U1 changed it
/// in place (2026-12-05), the week targets (`WeekTarget`), so a backup has a file for each; and U1's
/// columns on five models join their records. A backup an older build wrote has none of these and
/// restores with the tables empty and the columns null. A V11 backup written before U1 is refused.
@MainActor
@Suite("V11 backups and backups from the V10 build")
struct V11RecoveryCompatibilityTests {
    private let now = V6RichStoreFixture.now
    private let uuid = V6RichStoreFixture.uuid

    @Test("A backup has a file for each table V11 added, a V10 backup stays restorable, and a V11 one from before U1 does not")
    func backupKindsAndSchema() {
        #expect(OperationalRealitySnapshot.schemaVersion == "MaruneSchemaV11r2")
        #expect(OperationalRealitySnapshot.restorableSchemaVersions == [
            "MaruneSchemaV6", "MaruneSchemaV7", "MaruneSchemaV8", "MaruneSchemaV9", "MaruneSchemaV10",
            "MaruneSchemaV11r2",
        ])
        #expect(StoreGenerationSchemaVersion(rawValue: "MaruneSchemaV11r2") == .v11)
        #expect(StoreGenerationSchemaVersion(rawValue: "MaruneSchemaV11") == .v11BeforeU1)
        #expect(BackupModelKind.allCases.count == 16)
        #expect(BackupModelKind(rawValue: "replan-bank-entry") == nil)
        #expect(BackupModelKind(rawValue: "week-plan-baseline") == nil)
        #expect(BackupModelKind(rawValue: "import-origin")?.fileName == "import-origins.jsonl")
        #expect(BackupModelKind(rawValue: "week-target")?.fileName == "week-targets.jsonl")
        #expect(BackupModelKind.addedInV11 == [.importOrigin, .weekTarget])
    }

    /// The package the V10 build (`main` `420eca0`) wrote for `insertV10Rows`, with this backup ID,
    /// version, and build: its digests, captured by running that build's own code on 2026-11-27. The
    /// same rows read with `MaruneSchemaV10Records` must give the same package here, so the restore
    /// below reads what the V10 build wrote, as a backup from the personal device is.
    private let v10Golden = (
        packageRoot: "b7cf7967597590b944664b611c696cc53432d9c046d353a5562450c41ff9614a",
        contentRoot: "df68a37c3c020e56e6419c06b20eb4da97fd5d60481ad8c4bb42efd69a8854af",
        planningSemantic: "efb2f307c0e8b7328521a49ff8a4789ebb908efa39bc6730405c90a863bd80f7",
        trustLedger: "4c98af996e97f98e081f87860e33a2eee675265933d3e6a3e806284d4af66652"
    )

    @Test("A backup the V10 build wrote restores into V11 with every record, U1's keys null, and the new tables empty")
    func v10BackupRestores() async throws {
        let v10 = try v10Snapshot()
        #expect(v10.sourceSchemaVersion == "MaruneSchemaV10")
        for kind in BackupModelKind.allCases {
            let isNew = kind == .importOrigin || kind == .weekTarget
            #expect(v10.records(kind).isEmpty == isNew, "\(kind)")
        }
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: v10)
        #expect(report.level == .healthy)
        #expect(report.issues.isEmpty)

        let root = temporaryDirectory("v10-backup")
        defer { try? FileManager.default.removeItem(at: root) }
        let external = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let backup = try MaruneBackupService().createBackup(
            snapshot: v10, purpose: .portableBackup, integrityReport: report, destinationParent: external,
            backupID: goldenBackupID, appVersion: "0.1.0", build: "1"
        )
        // Byte for byte the V10 build's package: fourteen files, none for the new tables.
        #expect(backup.manifest.sourceSchemaVersion == "MaruneSchemaV10")
        #expect(backup.manifest.modelFiles.count == 14)
        #expect(backup.manifest.packageRootDigest == v10Golden.packageRoot)
        #expect(backup.manifest.contentRootDigest == v10Golden.contentRoot)
        #expect(backup.manifest.planningSemanticDigest == v10Golden.planningSemantic)
        #expect(backup.manifest.trustLedgerDigest == v10Golden.trustLedger)
        for kind in [BackupModelKind.importOrigin, .weekTarget] {
            #expect(!FileManager.default.fileExists(
                atPath: backup.packageURL.appendingPathComponent("records/\(kind.fileName)").path
            ))
        }
        #expect(try MaruneBackupService().decodeAndValidatePackage(at: backup.packageURL).snapshot == v10)

        // The current shape is V10's with U1's keys null and two empty tables: nothing else changes.
        let expected = try OperationalSnapshotTranslation.toCurrent(v10)
        #expect(expected.sourceSchemaVersion == "MaruneSchemaV11r2")
        for kind in BackupModelKind.allCases {
            #expect(expected.records(kind).map(\.payload)
                == v10.records(kind).map { V11MigrationFixture.withU1Keys($0.payload, kind) }, "\(kind)")
        }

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
        #expect(try context.fetch(FetchDescriptor<ImportOrigin>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<WeekTarget>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<Routine>()).first?.projectID == uuid(1_103))
        // Every row the V10 build backed up reads U1's columns as nil.
        #expect(try context.fetch(FetchDescriptor<Project>()).map(\.availableWindowsData) == [nil])
        #expect(try context.fetch(FetchDescriptor<Routine>()).map(\.availableWindowsData) == [nil])
        let blocks = try context.fetch(FetchDescriptor<ScheduledBlock>())
        #expect(blocks.count == 3)
        #expect(blocks.allSatisfy { $0.cancellationReasonRaw == nil && $0.pushedOutByBlockID == nil })
        #expect(try context.fetch(FetchDescriptor<ProjectWorkBlock>()).map(\.generationKey) == [nil])
        let patterns = try context.fetch(FetchDescriptor<RecurringTimePattern>())
        #expect(patterns.map(\.routineID) == [nil])
        #expect(patterns.map(\.workItemID) == [nil])
    }

    /// The rows of every shape U1 adds (`docs/USUAL_WEEK_PLAN.md` §1.7): five slots of the usual week,
    /// a routine and a project with their windows, a project slot's block with no task and its record,
    /// a plan pushed out by an 일정, and this week's 쉼 and 더.
    private struct U1Rows {
        let area = V6RichStoreFixture.uuid(1_401)
        let project = V6RichStoreFixture.uuid(1_402)
        let task = V6RichStoreFixture.uuid(1_403)
        let routine = V6RichStoreFixture.uuid(1_404)
        let routineSlot = V6RichStoreFixture.uuid(1_411)
        let taskSlot = V6RichStoreFixture.uuid(1_412)
        let projectSlot = V6RichStoreFixture.uuid(1_413)
        let freeSlot = V6RichStoreFixture.uuid(1_414)
        let bufferSlot = V6RichStoreFixture.uuid(1_415)
        let slotBlock = V6RichStoreFixture.uuid(1_421)
        let slotDetail = V6RichStoreFixture.uuid(1_422)
        let slotRecord = V6RichStoreFixture.uuid(1_423)
        let pushedOut = V6RichStoreFixture.uuid(1_431)
        let pushedOutOccurrence = V6RichStoreFixture.uuid(1_432)
        let pusher = V6RichStoreFixture.uuid(1_433)
        let rest = V6RichStoreFixture.uuid(1_441)
        let more = V6RichStoreFixture.uuid(1_442)
        let origin = V6RichStoreFixture.uuid(1_451)
        let projectWindows = Data([1, 2, 3])
        let routineWindows = Data([0, 255])
        let slotKey = "usual:\(V6RichStoreFixture.uuid(1_413).uuidString.lowercased()):2026-12-07"
        let occurrenceKey = "usual:\(V6RichStoreFixture.uuid(1_411).uuidString.lowercased()):2026-12-07"
    }

    private func insertU1Rows(_ ids: U1Rows, into context: ModelContext) throws {
        let area = LifeArea(id: ids.area, name: "학업", createdAt: now)
        let project = Project(
            id: ids.project, title: "졸업", status: .active, paceState: .frontline, lifeArea: area, createdAt: now
        )
        project.availableWindowsData = ids.projectWindows
        let task = WorkItem(
            id: ids.task, title: "자료 조사", status: .notStarted, estimatedMinutes: 60, isCritical: false,
            project: project, createdAt: now
        )
        let routine = Routine(
            id: ids.routine, title: "운동", paceState: .maintenance, normalMinutes: 60, reducedMinutes: 60,
            minimumMinutes: 60, targetOccurrencesPerWeek: 3, lifeArea: area, createdAt: now
        )
        routine.availableWindowsData = ids.routineWindows
        let weekdays = try RecurringWeekdaySet(bitmask: 0b0111110)
        let slots = [
            try RecurringTimePatternValue(
                id: ids.routineSlot, label: "운동", kind: .custom, weekdays: weekdays,
                timeShape: .fixed(startMinute: 420, durationMinutes: 60), treatment: .usualFixed,
                travelAfterMinutes: 30, origin: .manual, lifeAreaID: area.id, routineID: routine.id,
                createdAt: now
            ),
            try RecurringTimePatternValue(
                id: ids.taskSlot, label: "자료 조사", kind: .custom, weekdays: weekdays,
                timeShape: .fixed(startMinute: 600, durationMinutes: 60), treatment: .usualShortenable,
                origin: .manual, workItemID: task.id, createdAt: now
            ),
            try RecurringTimePatternValue(
                id: ids.projectSlot, label: "졸업", kind: .custom, weekdays: weekdays,
                timeShape: .fixed(startMinute: 780, durationMinutes: 90), treatment: .usualFixed,
                origin: .manual, lifeAreaID: area.id, projectID: project.id, createdAt: now
            ),
            try RecurringTimePatternValue(
                id: ids.freeSlot, label: "자유", kind: .custom, weekdays: weekdays,
                timeShape: .flexibleProtected(windowStartMinute: 1_200, windowLengthMinutes: 120, requiredProtectedMinutes: 60),
                treatment: .usualFree, origin: .manual, createdAt: now
            ),
            try RecurringTimePatternValue(
                id: ids.bufferSlot, label: "완충", kind: .custom, weekdays: weekdays,
                timeShape: .fixed(startMinute: 1_080, durationMinutes: 60), treatment: .usualBuffer,
                origin: .manual, createdAt: now
            ),
        ]
        // The project slot's block, as stamping will make it: the project's, with no task.
        let slotStart = now.addingTimeInterval(-3 * 3_600)
        let slotBlock = ScheduledBlock(
            id: ids.slotBlock, title: "졸업", kind: .projectStepWork, planState: .planned, constraint: .flexible,
            availability: .busy, approvalSource: .planningProposal, plannedStart: slotStart,
            plannedEnd: slotStart.addingTimeInterval(90 * 60), estimatedMinutes: 90, approvedAt: now,
            lifeArea: area, createdAt: now
        )
        let slotDetail = ProjectWorkBlock(
            id: ids.slotDetail, projectIDSnapshot: project.id, workItemIDSnapshot: nil,
            projectTitleSnapshot: project.title, workItemTitleSnapshot: "", estimatedMinutesSnapshot: 90,
            generationKey: ids.slotKey, workItem: nil, scheduledBlock: slotBlock, createdAt: now
        )
        let slotRecord = ExecutionRecord(
            id: ids.slotRecord, executionState: .completed, source: .manualDuration,
            scheduledBlockIDSnapshot: slotBlock.id, actualStart: slotStart,
            actualEnd: slotStart.addingTimeInterval(90 * 60), actualDurationSeconds: 90 * 60,
            titleSnapshot: slotBlock.title, originKind: .projectStepWork, lifeAreaIDSnapshot: area.id,
            plannedStartSnapshot: slotBlock.plannedStart, plannedEndSnapshot: slotBlock.plannedEnd,
            finalizedAt: slotStart.addingTimeInterval(90 * 60), scheduledBlock: slotBlock, createdAt: now
        )
        // A routine's plan that an 일정 pushed out.
        let pusher = ScheduledBlock(
            id: ids.pusher, title: "병원", kind: .maruneFixed, planState: .planned, constraint: .hard,
            plannedStart: now.addingTimeInterval(86_400), plannedEnd: now.addingTimeInterval(86_400 + 3_600),
            createdAt: now
        )
        let pushedOut = ScheduledBlock(
            id: ids.pushedOut, title: "운동", kind: .routineOccurrence, planState: .cancelled,
            constraint: .flexible, availability: .busy, approvalSource: .planningProposal,
            plannedStart: now.addingTimeInterval(86_400), plannedEnd: now.addingTimeInterval(86_400 + 3_600),
            estimatedMinutes: 60, approvedAt: now, cancelledAt: now, lifeArea: area, createdAt: now
        )
        pushedOut.cancellationReasonRaw = ScheduledBlockCancellationReason.pushedOut.rawValue
        pushedOut.pushedOutByBlockID = pusher.id
        let occurrence = RoutineOccurrence(
            id: ids.pushedOutOccurrence, routineIDSnapshot: routine.id, titleSnapshot: routine.title,
            plannedMinutesSnapshot: 60, generationKey: ids.occurrenceKey, routine: routine,
            scheduledBlock: pushedOut, createdAt: now
        )
        let weekStart = now.addingTimeInterval(-86_400)
        context.insert(area)
        context.insert(project)
        context.insert(task)
        context.insert(routine)
        for slot in slots { context.insert(RecurringTimePattern(slot)) }
        [slotBlock, pusher, pushedOut].forEach(context.insert)
        context.insert(slotDetail)
        context.insert(slotRecord)
        context.insert(occurrence)
        context.insert(WeekTarget(
            id: ids.rest, weekStart: weekStart, targetKindRaw: WeekTargetKind.routine.rawValue,
            targetID: routine.id, deltaMinutes: -60
        ))
        context.insert(WeekTarget(
            id: ids.more, weekStart: weekStart, targetKindRaw: WeekTargetKind.project.rawValue,
            targetID: project.id, deltaMinutes: 90
        ))
        context.insert(ImportOrigin(id: ids.origin, originKey: "origin-key", scheduledBlockID: pusher.id, createdAt: now))
        try context.save()
    }

    @Test("A V11 store with every U1 shape backs up and restores, through a cold launch, with every field equal")
    func v11BackupRoundTrips() async throws {
        let root = temporaryDirectory("u1-round-trip")
        defer { try? FileManager.default.removeItem(at: root) }
        let bootstrap = StoreGenerationBootstrap(maruneRoot: root)
        guard case .active(let generation, _) = try bootstrap.bootstrap(at: now) else {
            Issue.record("Expected a fresh generation")
            return
        }
        let persistence = try PersistenceController.temporaryDisk(at: bootstrap.storeURL(generation))
        let owner = persistence.planningOwner
        let ids = U1Rows()
        try insertU1Rows(ids, into: persistence.container.mainContext)

        let source = try await owner.captureOperationalReality(at: now)
        #expect(source.sourceSchemaVersion == "MaruneSchemaV11r2")
        #expect(try OperationalSnapshotTranslation.toCurrent(source) == source)
        func payload(_ kind: BackupModelKind, _ id: UUID) -> [String: ExactBackupValue] {
            source.records(kind).first { $0.id == id }?.payload ?? [:]
        }
        // Every new key is in the backup payloads with what was written.
        #expect(payload(.project, ids.project)["availableWindowsData"] == .data(ids.projectWindows))
        #expect(payload(.routine, ids.routine)["availableWindowsData"] == .data(ids.routineWindows))
        #expect(payload(.recurringTimePattern, ids.routineSlot)["routineID"] == .uuid(ids.routine))
        #expect(payload(.recurringTimePattern, ids.routineSlot)["workItemID"] == .null)
        #expect(payload(.recurringTimePattern, ids.taskSlot)["workItemID"] == .uuid(ids.task))
        #expect(payload(.recurringTimePattern, ids.projectSlot)["projectID"] == .uuid(ids.project))
        #expect(payload(.recurringTimePattern, ids.freeSlot)["treatmentRaw"] == .string("usualFree"))
        #expect(payload(.recurringTimePattern, ids.freeSlot)["requiredProtectedMinutes"] == .int(60))
        #expect(payload(.scheduledBlock, ids.pushedOut)["cancellationReasonRaw"] == .string("pushedOut"))
        #expect(payload(.scheduledBlock, ids.pushedOut)["pushedOutByBlockID"] == .uuid(ids.pusher))
        #expect(payload(.scheduledBlock, ids.pusher)["cancellationReasonRaw"] == .null)
        #expect(payload(.projectWorkBlock, ids.slotDetail)["generationKey"] == .string(ids.slotKey))
        #expect(payload(.weekTarget, ids.rest) == [
            "weekStart": .date(now.addingTimeInterval(-86_400)), "targetKindRaw": .string("routine"),
            "targetID": .uuid(ids.routine), "deltaMinutes": .int(-60),
        ])
        #expect(payload(.weekTarget, ids.more)["deltaMinutes"] == .int(90))

        // Healthy, and the 백업 screen's check agrees, so the gate stays normal.
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: source)
        #expect(report.level == .healthy)
        #expect(report.issues.isEmpty)
        let viewModel = DataSafetyViewModel(
            store: owner, gate: persistence.operationalGate, bootstrap: nil, activeGeneration: nil
        )
        await viewModel.refreshDiagnostics(at: now)
        #expect(viewModel.report?.level == .healthy)
        #expect(viewModel.mode == .normal)

        let external = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let backup = try MaruneBackupService().createBackup(
            snapshot: source, purpose: .portableBackup, integrityReport: report, destinationParent: external
        )
        #expect(backup.manifest.sourceSchemaVersion == "MaruneSchemaV11r2")
        #expect(backup.manifest.modelFiles.count == 16)
        #expect(backup.manifest.integritySummary == BackupIntegritySummary(level: .healthy, issueCodes: []))
        #expect(backup.manifest.modelFiles.first { $0.modelKind == .weekTarget }?.recordCount == 2)
        #expect(try MaruneBackupService().decodeAndValidatePackage(at: backup.packageURL).snapshot == source)

        let candidate = try await RestoreCandidateService(bootstrap: bootstrap)
            .importPortablePackage(from: backup.packageURL, at: now)
        #expect(candidate.restoreEligibility.isEligible)
        #expect(candidate.warnings.isEmpty)
        #expect(candidate.modelCounts[.weekTarget] == 2)
        let staged = try PersistenceController.temporaryDisk(at: candidate.stagingStoreURL)
        #expect(try await staged.planningOwner.captureOperationalReality(at: now) == source)

        // Cold launch: the restore succeeds healthy, and every record but the restore's own Trust
        // event is as it was.
        let coordinator = RestorePreparationCoordinator(
            store: owner, gate: persistence.operationalGate, bootstrap: bootstrap, activeGeneration: generation
        )
        let current = try await owner.captureOperationalReality(at: now)
        let approval = try coordinator.makeApproval(candidate: candidate, currentSnapshot: current, at: now)
        _ = try await coordinator.prepare(candidate: candidate, approval: approval)
        let outcome = try bootstrap.bootstrap(at: now.addingTimeInterval(1))
        guard case .active(let restoredGeneration, notice: .some(.succeeded(let summary))) = outcome else {
            Issue.record("A restore of the U1 rows must activate and report success")
            return
        }
        #expect(summary.integrityLevel == .healthy)
        let restored = try PersistenceController.temporaryDisk(at: bootstrap.storeURL(restoredGeneration))
        let restoredSnapshot = try await restored.planningOwner.captureOperationalReality(at: now)
        for kind in BackupModelKind.allCases where kind != .planningTrustEvent {
            #expect(restoredSnapshot.records(kind) == source.records(kind), "\(kind)")
        }
        #expect(try await restored.planningOwner.fetchBlock(id: ids.slotBlock)
            == (try await owner.fetchBlock(id: ids.slotBlock)))

        // Each new field reads back from the restored models as it was written.
        let context = ModelContext(restored.container)
        #expect(try context.fetch(FetchDescriptor<Project>()).first { $0.id == ids.project }?.availableWindowsData
            == ids.projectWindows)
        #expect(try context.fetch(FetchDescriptor<Routine>()).first { $0.id == ids.routine }?.availableWindowsData
            == ids.routineWindows)
        let patterns = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<RecurringTimePattern>())
            .map { ($0.id, try $0.value()) })
        #expect(patterns[ids.routineSlot]?.routineID == ids.routine)
        #expect(patterns[ids.routineSlot]?.treatment == .usualFixed)
        #expect(patterns[ids.routineSlot]?.travelAfterMinutes == 30)
        #expect(patterns[ids.taskSlot]?.workItemID == ids.task)
        #expect(patterns[ids.taskSlot]?.treatment == .usualShortenable)
        #expect(patterns[ids.projectSlot]?.projectID == ids.project)
        #expect(patterns[ids.freeSlot]?.timeShape == .flexibleProtected(
            windowStartMinute: 1_200, windowLengthMinutes: 120, requiredProtectedMinutes: 60
        ))
        #expect(patterns[ids.bufferSlot]?.treatment == .usualBuffer)
        let blocks = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<ScheduledBlock>()).map { ($0.id, $0) })
        #expect(blocks[ids.pushedOut]?.cancellationReasonRaw == "pushedOut")
        #expect(blocks[ids.pushedOut]?.pushedOutByBlockID == ids.pusher)
        let detail = blocks[ids.slotBlock]?.projectWorkBlock
        #expect(detail?.generationKey == ids.slotKey)
        #expect(detail?.workItem == nil)
        #expect(detail?.workItemIDSnapshot == nil)
        #expect(detail?.projectIDSnapshot == ids.project)
        #expect(blocks[ids.slotBlock]?.executionRecords?.map(\.id) == [ids.slotRecord])
        let targets = try context.fetch(FetchDescriptor<WeekTarget>()).sorted { $0.deltaMinutes < $1.deltaMinutes }
        #expect(targets.map(\.id) == [ids.rest, ids.more])
        #expect(targets.map(\.targetKindRaw) == ["routine", "project"])
        #expect(targets.map(\.targetID) == [ids.routine, ids.project])
        #expect(targets.map(\.weekStart) == [now.addingTimeInterval(-86_400), now.addingTimeInterval(-86_400)])
        #expect(try context.fetch(FetchDescriptor<ImportOrigin>()).map(\.id) == [ids.origin])
    }

    @Test("A V11 backup written before U1 is refused as one this version does not support, not as a damaged file")
    func v11BackupBeforeU1IsRefused() async throws {
        let root = temporaryDirectory("before-u1")
        defer { try? FileManager.default.removeItem(at: root) }
        let current = OperationalRealitySnapshot(capturedAt: now, recordsByModel: [:])
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: current)
        let backup = try MaruneBackupService().createBackup(
            snapshot: current, purpose: .portableBackup, integrityReport: report, destinationParent: root,
            backupID: uuid(1_501)
        )
        // The package as a build before U1 wrote it: the old label, and a file of the replan bank.
        let manifestURL = backup.packageURL.appendingPathComponent("manifest.json")
        let manifest = try String(contentsOf: manifestURL, encoding: .utf8)
        #expect(manifest.contains("\"sourceSchemaVersion\":\"MaruneSchemaV11r2\""))
        #expect(manifest.contains("\"modelFiles\":["))
        try manifest
            .replacingOccurrences(
                of: "\"sourceSchemaVersion\":\"MaruneSchemaV11r2\"", with: "\"sourceSchemaVersion\":\"MaruneSchemaV11\""
            )
            .replacingOccurrences(
                of: "\"modelFiles\":[",
                with: "\"modelFiles\":[{\"fileDigest\":\"\",\"modelKind\":\"replan-bank-entry\","
                    + "\"path\":\"records/replan-bank-entries.jsonl\",\"recordCount\":0,\"recordSetDigest\":\"\","
                    + "\"recordVersion\":\"replan-bank-entry.v1\"},"
            )
            .write(to: manifestURL, atomically: true, encoding: .utf8)
        try Data().write(to: backup.packageURL.appendingPathComponent("records/replan-bank-entries.jsonl"))

        #expect(throws: OperationalRecoveryError.unsupportedSchema) {
            _ = try MaruneBackupService().decodeAndValidatePackage(at: backup.packageURL)
        }
        await #expect(throws: OperationalRecoveryError.unsupportedSchema) {
            _ = try await RestoreCandidateService(bootstrap: StoreGenerationBootstrap(maruneRoot: root))
                .importPortablePackage(from: backup.packageURL, at: now)
        }
        // Nor is a V11 record set from before U1 brought to the current shape.
        #expect(throws: OperationalRecoveryError.unsupportedSchema) {
            _ = try OperationalSnapshotTranslation.toCurrent(OperationalRealitySnapshot(
                capturedAt: now, sourceSchemaVersion: "MaruneSchemaV11", recordsByModel: [:]
            ))
        }
    }

    @Test("An older backup with a V11 table's file, or a V11 backup without one, is refused, and a V10 record set holds no V11 record or key")
    func tableFilesFollowTheSchema() throws {
        let root = temporaryDirectory("table-files")
        defer { try? FileManager.default.removeItem(at: root) }
        let service = MaruneBackupService()

        // A V10 package was written with fourteen files; one more is not of the V10 build.
        let v10 = try v10Snapshot()
        let v10Report = try OperationalIntegrityEvaluator().evaluate(snapshot: v10)
        let older = try service.createBackup(
            snapshot: v10, purpose: .portableBackup, integrityReport: v10Report, destinationParent: root,
            backupID: uuid(1_301)
        )
        try Data().write(to: older.packageURL.appendingPathComponent(
            "records/\(BackupModelKind.weekTarget.fileName)"
        ))
        #expect(throws: OperationalRecoveryError.self) {
            _ = try service.decodeAndValidatePackage(at: older.packageURL)
        }

        // A V11 package holds all sixteen.
        let current = OperationalRealitySnapshot(capturedAt: now, recordsByModel: [:])
        let currentReport = try OperationalIntegrityEvaluator().evaluate(snapshot: current)
        let newer = try service.createBackup(
            snapshot: current, purpose: .portableBackup, integrityReport: currentReport, destinationParent: root,
            backupID: uuid(1_302)
        )
        #expect(newer.manifest.modelFiles.count == 16)
        try FileManager.default.removeItem(at: newer.packageURL.appendingPathComponent(
            "records/\(BackupModelKind.weekTarget.fileName)"
        ))
        #expect(throws: OperationalRecoveryError.self) {
            _ = try service.decodeAndValidatePackage(at: newer.packageURL)
        }
        // So is one without the import origins' file.
        let withoutOrigins = try service.createBackup(
            snapshot: current, purpose: .portableBackup, integrityReport: currentReport, destinationParent: root,
            backupID: uuid(1_304)
        )
        try FileManager.default.removeItem(at: withoutOrigins.packageURL.appendingPathComponent(
            "records/\(BackupModelKind.importOrigin.fileName)"
        ))
        #expect(throws: OperationalRecoveryError.self) {
            _ = try service.decodeAndValidatePackage(at: withoutOrigins.packageURL)
        }

        // A record set that says V10 but holds a week target was not written by the V10 build.
        var records = v10.recordsByModel
        records[.weekTarget] = [OperationalBackupRecord(modelKind: .weekTarget, id: uuid(1_303), payload: [:])]
        let forged = OperationalRealitySnapshot(
            capturedAt: now, sourceSchemaVersion: v10.sourceSchemaVersion, recordsByModel: records
        )
        #expect(throws: OperationalRecoveryError.malformedRecord(BackupModelKind.weekTarget.rawValue)) {
            _ = try OperationalSnapshotTranslation.toCurrent(forged)
        }
        // Nor an import origin.
        var withOrigin = v10.recordsByModel
        withOrigin[.importOrigin] = [OperationalBackupRecord(modelKind: .importOrigin, id: uuid(1_305), payload: [:])]
        let forgedOrigin = OperationalRealitySnapshot(
            capturedAt: now, sourceSchemaVersion: v10.sourceSchemaVersion, recordsByModel: withOrigin
        )
        #expect(throws: OperationalRecoveryError.malformedRecord(BackupModelKind.importOrigin.rawValue)) {
            _ = try OperationalSnapshotTranslation.toCurrent(forgedOrigin)
        }
        // Nor a record that holds a key U1 added.
        var withKey = v10.recordsByModel
        withKey[.scheduledBlock] = v10.records(.scheduledBlock).map {
            OperationalBackupRecord(
                modelKind: .scheduledBlock, id: $0.id!,
                payload: $0.payload.merging(["cancellationReasonRaw": .string("pushedOut")]) { _, new in new }
            )
        }
        let forgedKey = OperationalRealitySnapshot(
            capturedAt: now, sourceSchemaVersion: v10.sourceSchemaVersion, recordsByModel: withKey
        )
        #expect(throws: OperationalRecoveryError.malformedRecord("cancellationReasonRaw")) {
            _ = try OperationalSnapshotTranslation.toCurrent(forgedKey)
        }
    }

    private var goldenBackupID: UUID { uuid(1_110) }

    /// What the V10 build captured from `insertV10Rows`, read with the V10 stack.
    private func v10Snapshot() throws -> OperationalRealitySnapshot {
        let schema = Schema(versionedSchema: MaruneSchemaV10.self)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(
            "MaruneV10Backup", schema: schema, isStoredInMemoryOnly: true, allowsSave: true,
            groupContainer: .none, cloudKitDatabase: .none
        )])
        try insertV10Rows(into: container.mainContext)
        return try MaruneSchemaV10Records.snapshot(container.mainContext, capturedAt: now)
    }

    private func temporaryDirectory(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("marune-v11-recovery-\(name)-\(UUID().uuidString)", isDirectory: true)
    }

    /// One row of each of V10's fourteen kinds, made with the V10 classes, with V10's own values set: a
    /// 카테고리 color, and a routine and a 보호 일정 item in a project.
    private func insertV10Rows(into context: ModelContext) throws {
        let area = MaruneSchemaV10.LifeArea(id: uuid(1_101), name: "학업", createdAt: now, colorHex: "#1B76E7")
        let category = MaruneSchemaV10.ActivityCategory(
            id: uuid(1_102), name: "논문", lifeArea: area, createdAt: now
        )
        let project = MaruneSchemaV10.Project(
            id: uuid(1_103), title: "졸업", status: .active, paceState: .frontline, lifeArea: area,
            activityCategory: category, createdAt: now
        )
        let task = MaruneSchemaV10.WorkItem(
            id: uuid(1_104), title: "자료 조사", status: .notStarted, estimatedMinutes: 60, isCritical: true,
            project: project, createdAt: now
        )
        let routine = MaruneSchemaV10.Routine(
            id: uuid(1_105), title: "운동", paceState: .maintenance, normalMinutes: 30, reducedMinutes: 20,
            minimumMinutes: 10, targetOccurrencesPerWeek: 3, lifeArea: area, activityCategory: category,
            projectID: project.id, createdAt: now
        )
        let taskBlock = MaruneSchemaV10.ScheduledBlock(
            id: uuid(1_106), title: "자료 조사", kind: .projectStepWork, planState: .planned, constraint: .hard,
            plannedStart: now, plannedEnd: now.addingTimeInterval(3_600), estimatedMinutes: 60,
            lifeArea: area, activityCategory: category, createdAt: now
        )
        let workBlock = MaruneSchemaV10.ProjectWorkBlock(
            id: uuid(1_107), projectIDSnapshot: project.id, workItemIDSnapshot: task.id,
            projectTitleSnapshot: project.title, workItemTitleSnapshot: task.title, estimatedMinutesSnapshot: 60,
            workItem: task, scheduledBlock: taskBlock, createdAt: now
        )
        let routineBlock = MaruneSchemaV10.ScheduledBlock(
            id: uuid(1_108), title: "운동", kind: .routineOccurrence, planState: .planned, constraint: .hard,
            plannedStart: now.addingTimeInterval(7_200), plannedEnd: now.addingTimeInterval(9_000),
            estimatedMinutes: 30, lifeArea: area, activityCategory: category, createdAt: now
        )
        let occurrence = MaruneSchemaV10.RoutineOccurrence(
            id: uuid(1_109), routineIDSnapshot: routine.id, titleSnapshot: routine.title, durationVariant: .normal,
            plannedMinutesSnapshot: 30, generationKey: "golden", routine: routine, scheduledBlock: routineBlock,
            createdAt: now
        )
        let meetingBlock = MaruneSchemaV10.ScheduledBlock(
            id: uuid(1_111), title: "팀 회의", kind: .appleFixed, planState: .planned, constraint: .hard,
            plannedStart: now.addingTimeInterval(10_800), plannedEnd: now.addingTimeInterval(12_600),
            createdAt: now
        )
        let record = MaruneSchemaV10.ExecutionRecord(
            id: uuid(1_112), executionState: .completed, source: .manualDuration,
            scheduledBlockIDSnapshot: taskBlock.id, actualStart: now, actualEnd: now.addingTimeInterval(3_000),
            actualDurationSeconds: 3_000, titleSnapshot: task.title, originKind: .projectStepWork,
            projectStepIDSnapshot: task.id, finalizedAt: now.addingTimeInterval(3_000), scheduledBlock: taskBlock,
            createdAt: now
        )
        let session = MaruneSchemaV10.ExecutionSession(
            id: uuid(1_113), startedAt: now, endedAt: now.addingTimeInterval(3_000), durationSeconds: 3_000,
            source: .manualDuration, record: record, createdAt: now
        )
        let link = MaruneSchemaV10.ExternalEventLink(
            id: uuid(1_114), provider: .appleCalendar, externalIdentifier: "golden-event",
            isDetachedOccurrence: false, acceptedContentHash: "hash", sourceFingerprint: "source",
            calendarFingerprint: "calendar", calendarTitleSnapshot: "학교", sourceTitleSnapshot: "팀 회의",
            lastSeenAt: now, scheduledBlock: meetingBlock, createdAt: now
        )
        let intent = MaruneSchemaV10.ConfirmedPlanningIntent(
            id: uuid(1_115), sourceKindRaw: ConfirmedPlanningIntentSourceKind.project.rawValue,
            sourceStableID: project.id, scopeRaw: ConfirmedPlanningIntentScopeKind.persistent.rawValue,
            effectiveStart: nil, effectiveEnd: nil, strengthRaw: "intended", roleRaw: "focus",
            targetModeRaw: ConfirmedPlanningIntentTargetMode.desired.rawValue,
            targetUnitRaw: ConfirmedPlanningIntentTargetUnit.duration.rawValue, minimumValue: nil,
            desiredValue: 120, targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue,
            targetUntil: nil, confirmationOriginRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue,
            confirmedAt: now, createdAt: now
        )
        // A payload whose bytes do not depend on the list of backup kinds, which V11 extends.
        let encoded = try PlanningTrustCodec.encode(.planningSource(PlanningTrustPlanningSourcePayload(mutations: [])))
        let trust = MaruneSchemaV10.PlanningTrustEvent(
            id: uuid(1_116), ledgerEpochID: uuid(1_117), localOrdinal: 1,
            eventKindRaw: PlanningTrustEventKind.planningSourceMutationApplied.rawValue,
            consentBoundaryRaw: PlanningTrustConsentBoundary.manualPlanningSourceEdit.rawValue, occurredAt: now,
            revisionScopeVersion: nil, revisionScopeData: nil, beforePlanningRevision: nil,
            afterPlanningRevision: nil, correlationKindRaw: nil, correlationIDRaw: nil,
            payloadVersion: encoded.version, payloadData: encoded.data, payloadFingerprint: encoded.fingerprint,
            createdAt: now
        )
        let pattern = MaruneSchemaV10.RecurringTimePattern(try RecurringTimePatternValue(
            id: uuid(1_118), label: "세미나", kind: .fixedCommitment,
            weekdays: RecurringWeekdaySet(bitmask: 0b0000100), timeShape: .fixed(startMinute: 900, durationMinutes: 90),
            treatment: .unavailable, origin: .manual, lifeAreaID: area.id, projectID: project.id,
            createdAt: now, updatedAt: now
        ))
        context.insert(area)
        context.insert(category)
        context.insert(project)
        context.insert(task)
        context.insert(routine)
        context.insert(taskBlock)
        context.insert(workBlock)
        context.insert(routineBlock)
        context.insert(occurrence)
        context.insert(meetingBlock)
        context.insert(record)
        context.insert(session)
        context.insert(link)
        context.insert(intent)
        context.insert(trust)
        context.insert(pattern)
        try context.save()
    }
}
