import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Phase 8B backup, restore, and integrity safety")
struct Phase8BBackupRestoreIntegrityTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000.125)

    @Test("MAR-RECOVERY-001-013 exact V6 inventory and value encoding")
    func inventoryAndExactValues() throws {
        #expect(BackupModelKind.allCases.count == 16)
        #expect(Set(BackupModelKind.allCases.map(\.fileName)).count == 16)
        #expect(MaruneSchemaV1.models.count == 5)
        #expect(MaruneSchemaV2.models.count == 11)
        #expect(MaruneSchemaV3.models.count == 12)
        #expect(MaruneSchemaV4.models.count == 13)
        #expect(MaruneMigrationPlan.schemas.count == 5)
        #expect(MaruneMigrationPlan.stages.count == 4)

        let uuid = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
        let date = Date(timeIntervalSinceReferenceDate: 123_456.789_123)
        let double = -0.0
        let data = Data([0, 1, 127, 255])
        #expect(ExactBackupValue.uuid(uuid).uuidValue == uuid)
        #expect(ExactBackupValue.date(date).dateValue?.timeIntervalSinceReferenceDate.bitPattern
                == date.timeIntervalSinceReferenceDate.bitPattern)
        #expect(ExactBackupValue.double(double).doubleValue?.bitPattern == double.bitPattern)
        #expect(ExactBackupValue.data(data).dataValue == data)
        #expect(ExactBackupValue.string("  한글 e\u{301} \n").stringValue == "  한글 e\u{301} \n")
    }

    @Test("MAR-RECOVERY-014-025 snapshot includes every V6 model and relationship authority")
    func completeSnapshotProjection() async throws {
        let persistence = try PersistenceController.preview()
        try insertCompleteFixture(into: persistence.container.mainContext, endedSession: true)
        let snapshot = try await persistence.planningOwner.captureOperationalReality(at: now)
        #expect(snapshot.sourceSchemaVersion == "MaruneSchemaV11r2")
        #expect(BackupModelKind.allCases.allSatisfy { snapshot.records($0).isEmpty == false })
        #expect(snapshot.records(.workItem).first?.payload["projectID"]?.uuidValue != nil)
        #expect(snapshot.records(.projectWorkBlock).first?.payload["scheduledBlockID"]?.uuidValue != nil)
        #expect(snapshot.records(.routineOccurrence).first?.payload["routineID"]?.uuidValue != nil)
        #expect(snapshot.records(.executionSession).first?.payload["recordID"]?.uuidValue != nil)
        #expect(snapshot.records(.externalEventLink).first?.payload["scheduledBlockID"]?.uuidValue != nil)
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot).level == .healthy)
    }

    @Test("MAR-RECOVERY-026-037 snapshot, bytes, and scoped digests are deterministic")
    func archiveAndDigestDeterminism() throws {
        let displayA = record(.lifeArea, 1, [
            "name": .string("A"), "sortOrder": .int(0), "symbolName": .null,
            "createdAt": .date(now), "updatedAt": .date(now), "archivedAt": .null,
        ])
        let displayB = record(.lifeArea, 1, [
            "name": .string("B"), "sortOrder": .int(0), "symbolName": .null,
            "createdAt": .date(now), "updatedAt": .date(now), "archivedAt": .null,
        ])
        let first = snapshot([.lifeArea: [displayA]])
        let permuted = OperationalRealitySnapshot(
            capturedAt: now,
            recordsByModel: [.lifeArea: [displayA].reversed()]
        )
        let renamed = snapshot([.lifeArea: [displayB]])
        let firstDigests = try MaruneBackupCodec.realityDigests(snapshot: first)
        let permutedDigests = try MaruneBackupCodec.realityDigests(snapshot: permuted)
        #expect(firstDigests == permutedDigests)
        let renamedDigests = try MaruneBackupCodec.realityDigests(snapshot: renamed)
        #expect(firstDigests.contentRootDigest != renamedDigests.contentRootDigest)
        #expect(firstDigests.planningSemanticDigest == renamedDigests.planningSemanticDigest)

        let root = temporaryDirectory("determinism")
        defer { try? FileManager.default.removeItem(at: root) }
        let one = root.appendingPathComponent("one", isDirectory: true)
        let two = root.appendingPathComponent("two", isDirectory: true)
        try FileManager.default.createDirectory(at: one, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: two, withIntermediateDirectories: true)
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: first)
        let id = UUID(uuidString: "00000000-0000-0000-0000-000000008B01")!
        let a = try MaruneBackupService().createBackup(
            snapshot: first, purpose: .portableBackup, integrityReport: report,
            destinationParent: one, backupID: id, appVersion: "test", build: "1"
        )
        let b = try MaruneBackupService().createBackup(
            snapshot: permuted, purpose: .portableBackup, integrityReport: report,
            destinationParent: two, backupID: id, appVersion: "test", build: "1"
        )
        #expect(try packageBytes(a.packageURL) == packageBytes(b.packageURL))
    }

    @Test("MAR-RECOVERY-038-051 semantic package round-trips and tampering fails closed")
    func packageRoundTripAndTamper() throws {
        let source = snapshot([.lifeArea: [record(.lifeArea, 1, [
            "name": .string("Synthetic"), "sortOrder": .int(0), "symbolName": .null,
            "createdAt": .date(now), "updatedAt": .date(now), "archivedAt": .null,
        ])]])
        let root = temporaryDirectory("package")
        defer { try? FileManager.default.removeItem(at: root) }
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: source)
        let artifact = try MaruneBackupService().createBackup(
            snapshot: source, purpose: .portableBackup, integrityReport: report,
            destinationParent: root
        )
        let decoded = try MaruneBackupService().decodeAndValidatePackage(at: artifact.packageURL)
        #expect(decoded.snapshot == source)
        #expect(decoded.manifest.modelFiles.count == 16)
        for kind in BackupModelKind.allCases {
            #expect(FileManager.default.fileExists(
                atPath: artifact.packageURL.appendingPathComponent("records/\(kind.fileName)").path
            ))
        }

        let file = artifact.packageURL.appendingPathComponent("records/life-areas.jsonl")
        var bytes = try Data(contentsOf: file)
        bytes.append(0x20)
        try bytes.write(to: file)
        #expect(throws: OperationalRecoveryError.self) {
            _ = try MaruneBackupService().decodeAndValidatePackage(at: artifact.packageURL)
        }

        let strict = try MaruneBackupService().createBackup(
            snapshot: source,
            purpose: .portableBackup,
            integrityReport: report,
            destinationParent: root,
            backupID: uuid(3_801)
        )
        try Data("unexpected".utf8).write(
            to: strict.packageURL.appendingPathComponent("unexpected.txt")
        )
        #expect(throws: OperationalRecoveryError.self) {
            _ = try MaruneBackupService().decodeAndValidatePackage(at: strict.packageURL)
        }

        let missing = try MaruneBackupService().createBackup(
            snapshot: source,
            purpose: .portableBackup,
            integrityReport: report,
            destinationParent: root,
            backupID: uuid(3_802)
        )
        try FileManager.default.removeItem(
            at: missing.packageURL.appendingPathComponent("records/projects.jsonl")
        )
        #expect(throws: OperationalRecoveryError.self) {
            _ = try MaruneBackupService().decodeAndValidatePackage(at: missing.packageURL)
        }
    }

    @Test("Portable exporter filenames are unique per immutable backup identity")
    func portableExporterFilenameUsesBackupIdentity() {
        let first = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let second = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

        #expect(MaruneBackupExportPackage.defaultFilename(backupID: nil) == "Marune Backup")
        #expect(
            MaruneBackupExportPackage.defaultFilename(backupID: first)
                != MaruneBackupExportPackage.defaultFilename(backupID: second)
        )
    }

    @Test("Portable FileDocument exports package contents at the selected root")
    func portableFileDocumentRootRoundTrip() throws {
        let source = snapshot([.lifeArea: [record(.lifeArea, 1, [
            "name": .string("Synthetic"), "sortOrder": .int(0), "symbolName": .null,
            "createdAt": .date(now), "updatedAt": .date(now), "archivedAt": .null,
        ])]])
        let root = temporaryDirectory("file-document-round-trip")
        defer { try? FileManager.default.removeItem(at: root) }
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: source)
        let artifact = try MaruneBackupService().createBackup(
            snapshot: source,
            purpose: .portableBackup,
            integrityReport: report,
            destinationParent: root
        )

        let wrapper = try MaruneBackupExportPackage.makeRootWrapper(at: artifact.packageURL)
        #expect(wrapper.isDirectory)
        #expect(wrapper.filename == nil)
        #expect(wrapper.preferredFilename == nil)
        #expect(wrapper.fileWrappers?["manifest.json"] != nil)
        #expect(wrapper.fileWrappers?["records"]?.isDirectory == true)
        #expect(wrapper.fileWrappers?["integrity"]?.isDirectory == true)

        let exported = root.appendingPathComponent("Marune Backup.marunebackup", isDirectory: true)
        try wrapper.write(to: exported, options: .atomic, originalContentsURL: nil)
        let decoded = try MaruneBackupService().decodeAndValidatePackage(at: exported)
        #expect(decoded.snapshot == source)
        #expect(decoded.manifest.packageRootDigest == artifact.manifest.packageRootDigest)

        let exporterEnvelope = root.appendingPathComponent(
            "Marune Backup Envelope.marunebackup",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: exporterEnvelope,
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: exporterEnvelope.appendingPathComponent(".fileprovider", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: exporterEnvelope
                .appendingPathComponent("Container", isDirectory: true)
                .appendingPathComponent("Provider", isDirectory: true)
                .appendingPathComponent("Wrapper", isDirectory: true),
            withIntermediateDirectories: true
        )
        try wrapper.write(
            to: exporterEnvelope
                .appendingPathComponent("Container", isDirectory: true)
                .appendingPathComponent("Provider", isDirectory: true)
                .appendingPathComponent("Wrapper", isDirectory: true)
                .appendingPathComponent("Document", isDirectory: true),
            options: .atomic,
            originalContentsURL: nil
        )
        let envelopeDecoded = try MaruneBackupService().decodeAndValidatePackage(
            at: exporterEnvelope
        )
        #expect(envelopeDecoded.snapshot == source)
        #expect(
            envelopeDecoded.manifest.packageRootDigest
                == artifact.manifest.packageRootDigest
        )

        try Data("unexpected".utf8).write(
            to: exporterEnvelope.appendingPathComponent("unexpected.txt")
        )
        #expect(throws: OperationalRecoveryError.self) {
            _ = try MaruneBackupService().decodeAndValidatePackage(at: exporterEnvelope)
        }

        let aliasRoot = URL(fileURLWithPath: "/var/tmp", isDirectory: true)
            .appendingPathComponent("marune-path-alias-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: aliasRoot) }
        try FileManager.default.createDirectory(at: aliasRoot, withIntermediateDirectories: true)
        let aliasArtifact = try MaruneBackupService().createBackup(
            snapshot: source,
            purpose: .portableBackup,
            integrityReport: report,
            destinationParent: aliasRoot
        )
        let aliasDecoded = try MaruneBackupService().decodeAndValidatePackage(
            at: aliasArtifact.packageURL
        )
        #expect(aliasDecoded.snapshot == source)
    }

    @Test("MAR-RECOVERY-052-060 ongoing sessions and Recovery Capture remain ineligible")
    func eligibilityBoundaries() async throws {
        let persistence = try PersistenceController.preview()
        try insertCompleteFixture(into: persistence.container.mainContext, endedSession: false)
        let source = try await persistence.planningOwner.captureOperationalReality(at: now)
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: source)
        #expect(report.level == .healthy)
        let root = temporaryDirectory("eligibility")
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: OperationalRecoveryError.ongoingExecution) {
            _ = try MaruneBackupService().createBackup(
                snapshot: source, purpose: .portableBackup,
                integrityReport: report, destinationParent: root
            )
        }
        let recovery = try MaruneBackupService().createBackup(
            snapshot: source, purpose: .recoveryCapture,
            integrityReport: report, destinationParent: root
        )
        #expect(!recovery.manifest.restoreEligibility.isEligible)
        guard case .ineligible(let reasons) = recovery.manifest.restoreEligibility else {
            Issue.record("Recovery Capture must be ineligible")
            return
        }
        #expect(reasons.contains(.recoveryCapture))
        #expect(reasons.contains(.openExecutionSession))
    }

    @Test("MAR-RECOVERY-061-072 staging import reprojects the same exact Reality")
    func stagingRoundTrip() async throws {
        let sourcePersistence = try PersistenceController.preview()
        try insertCompleteFixture(into: sourcePersistence.container.mainContext, endedSession: true)
        let source = try await sourcePersistence.planningOwner.captureOperationalReality(at: now)
        let root = temporaryDirectory("staging")
        defer { try? FileManager.default.removeItem(at: root) }
        let storeURL = root.appendingPathComponent("Marune.store")
        try OperationalSnapshotImporter().importSnapshot(source, to: storeURL)
        let reopened = try PersistenceController.temporaryDisk(at: storeURL)
        let projected = try await reopened.planningOwner.captureOperationalReality(at: now)
        #expect(try MaruneBackupCodec.realityDigests(snapshot: projected)
                == MaruneBackupCodec.realityDigests(snapshot: source))
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: projected).level == .healthy)
    }

    @Test("MAR-RECOVERY-073-082 pointer bootstrap is explicit, fingerprinted, and fail-closed")
    func generationBootstrap() throws {
        let root = temporaryDirectory("bootstrap")
        defer { try? FileManager.default.removeItem(at: root) }
        let bootstrap = StoreGenerationBootstrap(maruneRoot: root)
        let first = try active(bootstrap.bootstrap(at: now))
        #expect(first.origin == .freshInstall)
        _ = try PersistenceController.temporaryDisk(at: bootstrap.storeURL(first))
        try bootstrap.writePointer(first)
        let original = try Data(contentsOf: bootstrap.activePointerURL)
        #expect(try active(bootstrap.bootstrap(at: now)) == first)

        try Data("tampered".utf8).write(to: bootstrap.activePointerURL)
        guard case .recoveryRequired = try bootstrap.bootstrap(at: now) else {
            Issue.record("An invalid primary pointer must not activate the previous-generation pointer")
            return
        }
        try original.write(to: bootstrap.activePointerURL)

        let ambiguousRoot = temporaryDirectory("ambiguous")
        defer { try? FileManager.default.removeItem(at: ambiguousRoot) }
        let ambiguous = StoreGenerationBootstrap(maruneRoot: ambiguousRoot)
        try FileManager.default.createDirectory(
            at: ambiguous.generationsRoot.appendingPathComponent(UUID().uuidString),
            withIntermediateDirectories: true
        )
        try Data().write(to: ambiguous.legacyStoreURL)
        guard case .recoveryRequired = try ambiguous.bootstrap(at: now) else {
            Issue.record("Ambiguous store state must require recovery")
            return
        }
    }

    @Test("MAR-RECOVERY-083-096 import uses a private immutable candidate and exact approval")
    func privateCandidateAndStaleApproval() async throws {
        let fixture = try await restoreFixture("candidate")
        let second = try await RestoreCandidateService(bootstrap: fixture.bootstrap)
            .importPortablePackage(from: fixture.backup.packageURL, at: now)
        #expect(fixture.candidate.privatePackageURL != fixture.backup.packageURL)
        #expect(fixture.candidate.privatePackageURL != second.privatePackageURL)
        #expect(fixture.candidate.fingerprint == second.fingerprint)
        #expect(fixture.candidate.candidateGenerationID != second.candidateGenerationID)
        #expect(fixture.candidate.restoreEligibility.isEligible)

        let coordinator = RestorePreparationCoordinator(
            store: fixture.persistence.planningOwner,
            gate: fixture.persistence.operationalGate,
            bootstrap: fixture.bootstrap,
            activeGeneration: fixture.active
        )
        let current = try await fixture.persistence.planningOwner.captureOperationalReality(at: now)
        let approval = try coordinator.makeApproval(
            candidate: fixture.candidate,
            currentSnapshot: current,
            at: now
        )
        let context = fixture.persistence.container.mainContext
        context.insert(LifeArea(name: "changed", sortOrder: 0, createdAt: now))
        try context.save()
        await #expect(throws: OperationalRecoveryError.staleApproval) {
            _ = try await coordinator.prepare(candidate: fixture.candidate, approval: approval)
        }
        #expect(fixture.persistence.operationalGate.mode == .normal)
    }

    @Test("MAR-RECOVERY-097-108 preparation quiesces writes and cancellation preserves active Reality")
    func maintenanceAndCancellation() async throws {
        let fixture = try await restoreFixture("maintenance")
        let coordinator = RestorePreparationCoordinator(
            store: fixture.persistence.planningOwner,
            gate: fixture.persistence.operationalGate,
            bootstrap: fixture.bootstrap,
            activeGeneration: fixture.active
        )
        let current = try await fixture.persistence.planningOwner.captureOperationalReality(at: now)
        let approval = try coordinator.makeApproval(
            candidate: fixture.candidate,
            currentSnapshot: current,
            at: now
        )
        let prepared = try await coordinator.prepare(
            candidate: fixture.candidate,
            approval: approval
        )
        #expect(prepared.operationID == approval.operationID)
        guard case .restorePrepared = fixture.persistence.operationalGate.mode else {
            Issue.record("Gate must enter restore-prepared maintenance")
            return
        }
        #expect(throws: OperationalRecoveryError.writesBlocked) {
            try fixture.persistence.operationalGate.withWriteAccess { () }
        }
        #expect(FileManager.default.fileExists(atPath: fixture.bootstrap.pendingJournalURL.path))
        #expect(!FileManager.default.contentsOfDirectoryExistsEmpty(at: fixture.bootstrap.checkpointsRoot))
        try coordinator.cancelPreparedRestore()
        #expect(fixture.persistence.operationalGate.mode == .normal)
        #expect(!FileManager.default.fileExists(atPath: fixture.bootstrap.pendingJournalURL.path))
        #expect(!FileManager.default.fileExists(
            atPath: fixture.bootstrap.generationDirectory(fixture.candidate.candidateGenerationID).path
        ))
    }

    @Test("MAR-RECOVERY-109-124 cold launch cutover is replace-only and restore event is exact once")
    func coldLaunchActivation() async throws {
        let fixture = try await restoreFixture("activation")
        let coordinator = RestorePreparationCoordinator(
            store: fixture.persistence.planningOwner,
            gate: fixture.persistence.operationalGate,
            bootstrap: fixture.bootstrap,
            activeGeneration: fixture.active
        )
        let current = try await fixture.persistence.planningOwner.captureOperationalReality(at: now)
        let approval = try coordinator.makeApproval(
            candidate: fixture.candidate,
            currentSnapshot: current,
            at: now
        )
        _ = try await coordinator.prepare(candidate: fixture.candidate, approval: approval)
        let outcome = try fixture.bootstrap.bootstrap(at: now.addingTimeInterval(1))
        guard case .active(
            _,
            notice: .some(.succeeded(let successSummary))
        ) = outcome else {
            Issue.record("Successful activation must surface a restore-success notice")
            return
        }
        #expect(successSummary.backupCreatedAt == fixture.candidate.manifest.createdAt)
        #expect(successSummary.previousGenerationRetained)
        #expect(successSummary.integrityLevel == .healthy)
        #expect(successSummary.modelCounts.count == BackupModelKind.allCases.count)
        let active = try active(outcome)
        #expect(active.generationID == fixture.candidate.candidateGenerationID)
        let previousStoreURL = try fixture.bootstrap.storeURL(fixture.active)
        #expect(FileManager.default.fileExists(atPath: previousStoreURL.path))
        let restored = try PersistenceController.temporaryDisk(
            at: fixture.bootstrap.storeURL(active)
        )
        let restoredSnapshot = try await restored.planningOwner.captureOperationalReality(at: now)
        let events = restoredSnapshot.records(.planningTrustEvent).filter {
            $0.payload["eventKindRaw"]?.stringValue == PlanningTrustEventKind.restoreCompleted.rawValue
        }
        #expect(events.count == 1)
        #expect(events.first?.payload["revisionScopeVersion"]?.isNull == true)
        #expect(events.first?.payload["beforePlanningRevision"]?.isNull == true)
        #expect(events.first?.payload["afterPlanningRevision"]?.isNull == true)
        #expect(try MaruneBackupCodec.realityDigests(snapshot: restoredSnapshot)
            .planningSemanticDigest == fixture.candidate.planningSemanticDigest)

        let ordinaryReopen = try fixture.bootstrap.bootstrap(at: now.addingTimeInterval(2))
        guard case .active(_, notice: nil) = ordinaryReopen else {
            Issue.record("Restore completion notice must not become a permanent bootstrap state")
            return
        }
        let reopened = try PersistenceController.temporaryDisk(at: fixture.bootstrap.storeURL(active))
        let secondSnapshot = try await reopened.planningOwner.captureOperationalReality(at: now)
        #expect(secondSnapshot.records(.planningTrustEvent).filter {
            $0.payload["eventKindRaw"]?.stringValue == PlanningTrustEventKind.restoreCompleted.rawValue
        }.count == 1)
    }

    @Test("restore crash-state reconciliation never merges and never duplicates completion")
    func restoreCrashMatrix() async throws {
        let sealedOnly = try await restoreFixture("crash-sealed-only")
        #expect(try active(sealedOnly.bootstrap.bootstrap(at: now)) == sealedOnly.active)
        #expect(!FileManager.default.fileExists(
            atPath: sealedOnly.bootstrap.pendingJournalURL.path
        ))

        let eventGap = try await preparedFixture("crash-event-gap")
        var journal = try eventGap.bootstrap.readJournal()
        let payload = try await restorePayload(eventGap, journal: journal)
        _ = try await eventGap.persistenceForCandidate.planningOwner
            .appendRestoreCompletedEvent(
                payload: payload,
                occurredAt: ExactBackupValue.exactDate(journal.approvedAt).dateValue ?? now
            )
        let resumedAfterEvent = try active(eventGap.bootstrap.bootstrap(
            at: now.addingTimeInterval(1)
        ))
        #expect(resumedAfterEvent.generationID == journal.candidateGeneration.generationID)
        let eventGapSnapshot = try await PersistenceController.temporaryDisk(
            at: eventGap.bootstrap.storeURL(resumedAfterEvent)
        ).planningOwner.captureOperationalReality(at: now)
        #expect(restoreEventCount(eventGapSnapshot, operationID: journal.operationID) == 1)

        let pointerGap = try await preparedFixture("crash-pointer-gap")
        journal = try pointerGap.bootstrap.readJournal()
        let pointerPayload = try await restorePayload(pointerGap, journal: journal)
        let eventFingerprint = try await pointerGap.persistenceForCandidate.planningOwner
            .appendRestoreCompletedEvent(
                payload: pointerPayload,
                occurredAt: ExactBackupValue.exactDate(journal.approvedAt).dateValue ?? now
            )
        let preparedSnapshot = try await pointerGap.persistenceForCandidate.planningOwner
            .captureOperationalReality(at: now)
        let preparedDigest = try MaruneBackupCodec.realityDigests(
            snapshot: preparedSnapshot
        ).contentRootDigest
        try pointerGap.bootstrap.writeJournal(updatedJournal(
            journal,
            state: .candidatePrepared,
            preparedDigest: preparedDigest,
            eventFingerprint: eventFingerprint
        ))
        try pointerGap.bootstrap.writePointer(journal.candidateGeneration)
        let resumedAfterPointer = try active(pointerGap.bootstrap.bootstrap(
            at: now.addingTimeInterval(2)
        ))
        #expect(resumedAfterPointer == journal.candidateGeneration)
        let pointerGapSnapshot = try await PersistenceController.temporaryDisk(
            at: pointerGap.bootstrap.storeURL(resumedAfterPointer)
        ).planningOwner.captureOperationalReality(at: now)
        #expect(restoreEventCount(pointerGapSnapshot, operationID: journal.operationID) == 1)
        let previousStoreURL = try pointerGap.bootstrap.storeURL(
            journal.previousGeneration
        )
        #expect(FileManager.default.fileExists(
            atPath: previousStoreURL.path
        ))

        let rolledBack = try await preparedFixture("crash-rolled-back")
        journal = try rolledBack.bootstrap.readJournal()
        try rolledBack.bootstrap.writeJournal(PendingRestoreJournal(
            version: journal.version,
            operationID: journal.operationID,
            previousGeneration: journal.previousGeneration,
            previousPointerFingerprint: journal.previousPointerFingerprint,
            candidateGeneration: journal.candidateGeneration,
            candidateSealFingerprint: journal.candidateSealFingerprint,
            backupID: journal.backupID,
            backupCreatedAt: journal.backupCreatedAt,
            restoreCandidateFingerprint: journal.restoreCandidateFingerprint,
            backupPackageRootDigest: journal.backupPackageRootDigest,
            approvedCurrentOperationalRealityDigest: journal.approvedCurrentOperationalRealityDigest,
            preservationArtifact: journal.preservationArtifact,
            state: .activationRolledBack,
            approvedAt: journal.approvedAt,
            candidatePreparedDigest: journal.candidatePreparedDigest,
            restoreEventFingerprint: journal.restoreEventFingerprint,
            journalFingerprint: ""
        ))
        let rollbackOutcome = try rolledBack.bootstrap.bootstrap(
            at: now.addingTimeInterval(3)
        )
        guard case .active(
            let rollbackActive,
            notice: .some(.rolledBackToPreviousGeneration)
        ) = rollbackOutcome else {
            Issue.record("A verified rollback must reopen the previous generation with notice")
            return
        }
        #expect(rollbackActive == journal.previousGeneration)
        #expect(!FileManager.default.fileExists(
            atPath: rolledBack.bootstrap.pendingJournalURL.path
        ))
    }

    @Test("MAR-RECOVERY-125-136 diagnostics distinguish warning/blocking without repair")
    func diagnosticsClassification() throws {
        let corruptTrust = record(.planningTrustEvent, 1, [
            "ledgerEpochID": .uuid(uuid(90).uuidString.lowercased()),
            "localOrdinal": .int64(1), "eventKindRaw": .string("unknown"),
            "payloadVersion": .string("unknown"), "payloadData": .data(Data()),
            "payloadFingerprint": .string("bad"),
        ])
        let warningSnapshot = snapshot([.planningTrustEvent: [corruptTrust]])
        let warningCopy = warningSnapshot
        let warning = try OperationalIntegrityEvaluator().evaluate(snapshot: warningSnapshot)
        #expect(warning.level == .warning)
        #expect(warning.issues.contains { $0.code == "invalid-trust-payload" })
        #expect(warningSnapshot == warningCopy)

        let duplicate = record(.planningTrustEvent, 2, corruptTrust.payload.merging([
            "ledgerEpochID": .uuid(uuid(90).uuidString.lowercased()),
            "localOrdinal": .int64(1),
        ]) { _, new in new })
        let blockingSnapshot = snapshot([.planningTrustEvent: [corruptTrust, duplicate]])
        let first = try OperationalIntegrityEvaluator().evaluate(snapshot: blockingSnapshot)
        let second = try OperationalIntegrityEvaluator().evaluate(snapshot: OperationalRealitySnapshot(
            capturedAt: now,
            recordsByModel: [.planningTrustEvent: [duplicate, corruptTrust]]
        ))
        #expect(first.level == .blocking)
        #expect(first.issues.contains { $0.code == "duplicate-trust-ordinal" })
        #expect(first.reportFingerprint == second.reportFingerprint)
        #expect(first.issues == second.issues)
    }

    // MARK: - U1: a project slot's block and the new columns

    /// A project slot's block names its project and no task (`docs/USUAL_WEEK_PLAN.md` §1.4): healthy,
    /// in exactly that shape. A block whose task was deleted stays healthy as before, and each new
    /// column holds nothing or a value of its kind.
    @Test("A project slot's block is healthy in exactly its shape, and U1's columns are checked")
    func projectSlotAndUsualWeekColumns() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = LifeArea(id: uuid(7_001), name: "학업", createdAt: now)
        let project = Project(id: uuid(7_002), title: "졸업", status: .active, paceState: .frontline, lifeArea: area, createdAt: now)
        let routine = Routine(id: uuid(7_003), title: "운동", normalMinutes: 60, reducedMinutes: 60, minimumMinutes: 60, targetOccurrencesPerWeek: 3, lifeArea: area, createdAt: now)
        routine.availableWindowsData = Data([1, 2])
        func plan(_ id: Int, _ title: String, kind: ScheduledBlockKind, hour: Int, state: ScheduledPlanState = .planned) -> ScheduledBlock {
            ScheduledBlock(
                id: uuid(id), title: title, kind: kind, planState: state, constraint: .flexible, availability: .busy,
                approvalSource: .planningProposal, plannedStart: now.addingTimeInterval(Double(hour * 3_600)),
                plannedEnd: now.addingTimeInterval(Double(hour * 3_600 + 3_600)), estimatedMinutes: 60,
                approvedAt: now, cancelledAt: state == .cancelled ? now : nil, lifeArea: area, createdAt: now
            )
        }
        let slotBlock = plan(7_004, "졸업", kind: .projectStepWork, hour: 1)
        let slotDetail = ProjectWorkBlock(id: uuid(7_005), projectIDSnapshot: project.id, workItemIDSnapshot: nil, projectTitleSnapshot: project.title, workItemTitleSnapshot: "", estimatedMinutesSnapshot: 60, workItem: nil, scheduledBlock: slotBlock, createdAt: now)
        // The block of a task deleted since: no link, but the task's ID and name, as today.
        let orphanBlock = plan(7_006, "지운 할 일", kind: .projectStepWork, hour: 3)
        let orphanDetail = ProjectWorkBlock(id: uuid(7_007), projectIDSnapshot: project.id, workItemIDSnapshot: uuid(7_008), projectTitleSnapshot: project.title, workItemTitleSnapshot: "지운 할 일", estimatedMinutesSnapshot: 60, workItem: nil, scheduledBlock: orphanBlock, createdAt: now)
        let pusher = plan(7_009, "병원", kind: .flexibleWork, hour: 5)
        let pushed = plan(7_010, "집중", kind: .flexibleWork, hour: 5, state: .cancelled)
        pushed.cancellationReasonRaw = ScheduledBlockCancellationReason.pushedOut.rawValue
        pushed.pushedOutByBlockID = pusher.id
        let slot = RecurringTimePattern(try RecurringTimePatternValue(
            id: uuid(7_011), label: "운동", kind: .custom, weekdays: RecurringWeekdaySet(bitmask: 0b0000010),
            timeShape: .fixed(startMinute: 420, durationMinutes: 60), treatment: .usualFixed, origin: .manual,
            routineID: routine.id, createdAt: now
        ))
        let target = WeekTarget(id: uuid(7_012), weekStart: now, targetKindRaw: WeekTargetKind.routine.rawValue, targetID: routine.id, deltaMinutes: -60)
        context.insert(area)
        context.insert(project)
        context.insert(routine)
        [slotBlock, orphanBlock, pusher, pushed].forEach(context.insert)
        context.insert(slotDetail)
        context.insert(orphanDetail)
        context.insert(slot)
        context.insert(target)
        try context.save()

        let source = try await persistence.planningOwner.captureOperationalReality(at: now)
        let evaluator = OperationalIntegrityEvaluator()
        let report = try evaluator.evaluate(snapshot: source)
        #expect(report.level == .healthy)
        #expect(report.issues.isEmpty)

        /// The blocking codes of `id` once `changes` are made to its record.
        func blocking(_ kind: BackupModelKind, _ id: Int, _ changes: [String: ExactBackupValue]) throws -> [String] {
            var records = source.recordsByModel
            records[kind] = source.records(kind).map { record in
                guard record.id == uuid(id) else { return record }
                return OperationalBackupRecord(
                    modelKind: kind, id: uuid(id), payload: record.payload.merging(changes) { _, new in new }
                )
            }
            let changed = OperationalRealitySnapshot(capturedAt: now, recordsByModel: records)
            return try evaluator.evaluate(snapshot: changed).issues
                .filter { $0.severity == .blocking && $0.stableID == uuid(id).uuidString.lowercased() }
                .map(\.code)
        }

        // The slot shape is exact: without its project, with a task's name or a blank one, or with
        // a task's ID and no link, it is damage.
        let missing = ["missing-work-item-history-identity"]
        #expect(try blocking(.projectWorkBlock, 7_005, ["projectIDSnapshot": .null]) == missing)
        #expect(try blocking(.projectWorkBlock, 7_005, ["workItemTitleSnapshot": .string("자료 조사")]) == missing)
        #expect(try blocking(.projectWorkBlock, 7_005, ["workItemTitleSnapshot": .string(" ")]) == missing)
        #expect(try blocking(.projectWorkBlock, 7_005, ["workItemIDSnapshot": .uuid(uuid(7_008))]) == missing)
        #expect(try blocking(.projectWorkBlock, 7_005, ["workItemTitleSnapshot": .null]) == missing)
        // A deleted task's block with its ID gone and its name kept is damage, as before.
        #expect(try blocking(.projectWorkBlock, 7_007, ["workItemIDSnapshot": .null]) == missing)

        // U1's columns: a reason of the list and a block ID, data, a pattern's routine as an ID that
        // makes one target, and a week target's kind of the list.
        #expect(try blocking(.scheduledBlock, 7_010, ["cancellationReasonRaw": .string("forgotten")])
            == ["invalid-raw-cancellationReasonRaw"])
        #expect(try blocking(.scheduledBlock, 7_010, ["cancellationReasonRaw": .null]) == [])
        #expect(try blocking(.scheduledBlock, 7_010, ["pushedOutByBlockID": .string("병원")]) == ["invalid-pushed-out-by-block"])
        #expect(try blocking(.scheduledBlock, 7_010, ["pushedOutByBlockID": .uuid(uuid(7_099))]) == [])
        #expect(try blocking(.routine, 7_003, ["availableWindowsData": .string("월")]) == ["invalid-available-windows"])
        #expect(try blocking(.routine, 7_003, ["availableWindowsData": .null]) == [])
        #expect(try blocking(.recurringTimePattern, 7_011, ["routineID": .string("운동")]) == ["invalid-recurring-pattern"])
        #expect(try blocking(.recurringTimePattern, 7_011, ["workItemID": .uuid(uuid(7_008))]) == ["invalid-recurring-pattern"])
        #expect(try blocking(.weekTarget, 7_012, ["targetKindRaw": .string("free")]) == ["invalid-raw-targetKindRaw"])
    }

    // MARK: - Step 1 S9: an expired week value is not a data warning

    /// Every changed week leaves a row behind, and it ends the Monday after it was set. A week that
    /// is over is history, so it must not turn 관리 › 백업 to "확인 필요" for good.
    @Test("A store with expired week rows is healthy")
    func expiredWeekRowsAreNotAWarning() async throws {
        let persistence = try PersistenceController.preview()
        let items = try insertStepOneItems(into: persistence.container.mainContext)
        let owner = persistence.planningOwner

        // Three weeks that are over: a routine's level and count, and the two new shapes (쉼 for a
        // project, 남은 시간 for a task). One stored default sits beside them.
        for weeksAgo in 1...3 {
            let period = week(-weeksAgo)
            try await write([
                try confirmedIntent(
                    .routine(routineID: items.levelRoutine), .intended, .focus,
                    .desired(try .occurrences(weeksAgo)), in: period
                ),
                try confirmedIntent(
                    .project(projectID: items.restProject), .intended, .maintain,
                    .desired(.duration(.zero)), in: period
                ),
                try confirmedIntent(
                    .workItem(workItemID: items.remainingTask), .intended, .unspecified,
                    .desired(.duration(try PlanningDuration(minutes: 30 * weeksAgo))), in: period
                ),
            ], at: period.start.addingTimeInterval(9 * 3_600), to: owner)
        }
        try await owner.updatePlanningDefault(
            source: .routine(routineID: items.zeroRoutine), level: .optional, amount: 2, minimum: nil, at: now
        )

        let source = try await owner.captureOperationalReality(at: now)
        let rows = source.records(.confirmedPlanningIntent)
        let ends = rows.compactMap { $0.payload["effectiveEnd"]?.dateValue }
        #expect(rows.count == 10)
        #expect(ends.count == 9)
        #expect(ends.allSatisfy { $0 <= now })

        // Read now, or a year on, a week that is over is no issue.
        let evaluator = OperationalIntegrityEvaluator()
        let report = try evaluator.evaluate(snapshot: source)
        #expect(report.level == .healthy)
        #expect(report.issues.isEmpty)
        #expect(try evaluator.evaluate(snapshot: source, asOf: now.addingTimeInterval(365 * 86_400)).issues.isEmpty)

        // The 백업 screen's data check says the same, and the gate stays normal.
        let viewModel = DataSafetyViewModel(
            store: owner, gate: persistence.operationalGate, bootstrap: nil, activeGeneration: nil
        )
        await viewModel.refreshDiagnostics(at: now)
        #expect(viewModel.report?.level == .healthy)
        #expect(viewModel.mode == .normal)

        // Looking at the rows changes none of them: they stay stored as they were.
        let after = try await owner.captureOperationalReality(at: now)
        #expect(after.records(.confirmedPlanningIntent) == rows)
    }

    /// A row of every shape step 1 writes goes into a store the way the app writes it, then through
    /// the integrity check, a portable export, a restore review, and a cold-launch restore.
    @Test("The row shapes step 1 writes go through export, integrity, and restore unchanged")
    func stepOneRowShapesRoundTrip() async throws {
        let root = temporaryDirectory("step-one-rows")
        defer { try? FileManager.default.removeItem(at: root) }
        let bootstrap = StoreGenerationBootstrap(maruneRoot: root)
        let generation = try active(bootstrap.bootstrap(at: now))
        let persistence = try PersistenceController.temporaryDisk(at: bootstrap.storeURL(generation))
        let owner = persistence.planningOwner
        let items = try insertStepOneItems(into: persistence.container.mainContext)
        let rows = try stepOneRows(items)
        try await writeStepOneRows(rows, items: items, to: owner)

        // Every shape is stored, and the app's own reader decodes each one back to what was meant.
        let stored = try await owner.phase7FConfirmedIntentSnapshots(limit: 100).map(\.intent)
        #expect(stored.count == rows.all.count)
        for row in rows.all {
            #expect(stored.contains(row.intent), Comment(rawValue: row.label))
        }

        // Integrity: healthy, though last week's values are over by now.
        let source = try await owner.captureOperationalReality(at: now)
        let intentRecords = source.records(.confirmedPlanningIntent)
        #expect(intentRecords.count == rows.all.count)
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: source)
        #expect(report.level == .healthy)
        #expect(report.issues.isEmpty)

        // Export: the package holds every row exactly, and says the data was healthy.
        let external = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let backup = try MaruneBackupService().createBackup(
            snapshot: source, purpose: .portableBackup, integrityReport: report, destinationParent: external
        )
        #expect(backup.manifest.integritySummary == BackupIntegritySummary(level: .healthy, issueCodes: []))
        let decoded = try MaruneBackupService().decodeAndValidatePackage(at: backup.packageURL)
        #expect(decoded.snapshot.records(.confirmedPlanningIntent) == intentRecords)

        // Restore review two weeks on, when this week's values are over too: nothing to check, and
        // the staged store holds the same rows.
        let later = week(2).start.addingTimeInterval(12 * 3_600)
        let candidate = try await RestoreCandidateService(bootstrap: bootstrap)
            .importPortablePackage(from: backup.packageURL, at: later)
        #expect(candidate.restoreEligibility.isEligible)
        #expect(candidate.warnings.isEmpty)
        let staged = try PersistenceController.temporaryDisk(at: candidate.stagingStoreURL)
        let stagedSnapshot = try await staged.planningOwner.captureOperationalReality(at: later)
        #expect(stagedSnapshot.records(.confirmedPlanningIntent) == intentRecords)
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: stagedSnapshot).level == .healthy)

        // Cold launch: the restore succeeds, says the data is healthy, and every row is as it was.
        let coordinator = RestorePreparationCoordinator(
            store: owner, gate: persistence.operationalGate, bootstrap: bootstrap, activeGeneration: generation
        )
        let current = try await owner.captureOperationalReality(at: later)
        let approval = try coordinator.makeApproval(candidate: candidate, currentSnapshot: current, at: later)
        _ = try await coordinator.prepare(candidate: candidate, approval: approval)
        let outcome = try bootstrap.bootstrap(at: later.addingTimeInterval(1))
        guard case .active(let restoredGeneration, notice: .some(.succeeded(let summary))) = outcome else {
            Issue.record("A restore of the step 1 rows must activate and report success")
            return
        }
        #expect(summary.integrityLevel == .healthy)
        let restored = try PersistenceController.temporaryDisk(at: bootstrap.storeURL(restoredGeneration))
        let restoredSnapshot = try await restored.planningOwner.captureOperationalReality(at: later)
        #expect(restoredSnapshot.records(.confirmedPlanningIntent) == intentRecords)
        let restoredIntents = try await restored.planningOwner.phase7FConfirmedIntentSnapshots(limit: 100)
        #expect(Set(restoredIntents.map(\.intent)) == Set(stored))
    }

    /// Removing the expiry warning must not loosen anything else: a row that cannot be decoded and
    /// a duplicate logical key block, whether their week is over or not.
    @Test("A malformed intent row is still blocking")
    func malformedIntentRowsStayBlocking() throws {
        let over = week(-1)
        let ongoing = week()

        // The row every case below starts from is fine, in a week that is over and in this week.
        for period in [over, ongoing] {
            let row = record(.confirmedPlanningIntent, 7_000, intentPayload(period: period))
            let report = try OperationalIntegrityEvaluator().evaluate(
                snapshot: snapshot([.confirmedPlanningIntent: [row]])
            )
            #expect(report.issues.isEmpty, Comment(rawValue: "a valid row, week \(period == over ? "over" : "ongoing")"))
        }

        /// A row wrong in one way is blocking by itself, in a week that is over and in this week.
        func expectBlocking(
            _ label: String,
            _ edit: (inout [String: ExactBackupValue]) -> Void
        ) throws {
            for period in [over, ongoing] {
                var payload = intentPayload(period: period)
                edit(&payload)
                let row = record(.confirmedPlanningIntent, 7_001, payload)
                let report = try OperationalIntegrityEvaluator().evaluate(
                    snapshot: snapshot([.confirmedPlanningIntent: [row]])
                )
                let comment = Comment(rawValue: "\(label), week \(period == over ? "over" : "ongoing")")
                #expect(report.level == .blocking, comment)
                #expect(report.issues == [OperationalIntegrityIssue(
                    code: "invalid-confirmed-intent",
                    severity: .blocking,
                    modelKind: .confirmedPlanningIntent,
                    stableID: row.stableID
                )], comment)
            }
        }

        try expectBlocking("an unknown target mode") { $0["targetModeRaw"] = .string("corrupt") }
        try expectBlocking("an unknown strength") { $0["strengthRaw"] = .string("mandatory") }
        try expectBlocking("a source that is not an ID") { $0["sourceStableID"] = .string("not-an-id") }
        try expectBlocking("a week that ends where it starts") { $0["effectiveEnd"] = $0["effectiveStart"] }
        try expectBlocking("a stored default with a week's dates") {
            $0["scopeRaw"] = .string(ConfirmedPlanningIntentScopeKind.persistent.rawValue)
        }
        // The shapes step 1 added are accepted only as week values, for the item and unit they name.
        try expectBlocking("a task's 남은 시간 stored as a default") {
            $0["sourceKindRaw"] = .string(ConfirmedPlanningIntentSourceKind.workItem.rawValue)
            $0["scopeRaw"] = .string(ConfirmedPlanningIntentScopeKind.persistent.rawValue)
            $0["effectiveStart"] = .null
            $0["effectiveEnd"] = .null
            $0["targetUnitRaw"] = .string(ConfirmedPlanningIntentTargetUnit.duration.rawValue)
            $0["desiredValue"] = .int(60)
        }
        try expectBlocking("a project's 남은 시간 with no level") {
            $0["sourceKindRaw"] = .string(ConfirmedPlanningIntentSourceKind.project.rawValue)
            $0["targetUnitRaw"] = .string(ConfirmedPlanningIntentTargetUnit.duration.rawValue)
            $0["desiredValue"] = .int(90)
        }
        try expectBlocking("a task's 남은 시간 counted in occurrences") {
            $0["sourceKindRaw"] = .string(ConfirmedPlanningIntentSourceKind.workItem.rawValue)
        }
        // A 0 is 쉼 for one week of a routine, a project, or a task, and nothing else.
        try expectBlocking("a 0 of a 카테고리") {
            $0["sourceKindRaw"] = .string(ConfirmedPlanningIntentSourceKind.lifeArea.rawValue)
            $0["roleRaw"] = .string(CommitmentRole.maintain.rawValue)
            $0["targetUnitRaw"] = .string(ConfirmedPlanningIntentTargetUnit.duration.rawValue)
            $0["desiredValue"] = .int(0)
        }
        try expectBlocking("a project's 0 stored as a default") {
            $0["sourceKindRaw"] = .string(ConfirmedPlanningIntentSourceKind.project.rawValue)
            $0["scopeRaw"] = .string(ConfirmedPlanningIntentScopeKind.persistent.rawValue)
            $0["effectiveStart"] = .null
            $0["effectiveEnd"] = .null
            $0["roleRaw"] = .string(CommitmentRole.maintain.rawValue)
            $0["targetUnitRaw"] = .string(ConfirmedPlanningIntentTargetUnit.duration.rawValue)
            $0["desiredValue"] = .int(0)
        }
        try expectBlocking("a project's 0 that is not 쉼") {
            $0["sourceKindRaw"] = .string(ConfirmedPlanningIntentSourceKind.project.rawValue)
            $0["strengthRaw"] = .string(CommitmentStrength.required.rawValue)
            $0["roleRaw"] = .string(CommitmentRole.focus.rawValue)
            $0["targetUnitRaw"] = .string(ConfirmedPlanningIntentTargetUnit.duration.rawValue)
            $0["desiredValue"] = .int(0)
        }
        try expectBlocking("a task's 0 counted in occurrences") {
            $0["sourceKindRaw"] = .string(ConfirmedPlanningIntentSourceKind.workItem.rawValue)
            $0["roleRaw"] = .string(CommitmentRole.maintain.rawValue)
            $0["desiredValue"] = .int(0)
        }
        try expectBlocking("a task's 0 with no level") {
            $0["sourceKindRaw"] = .string(ConfirmedPlanningIntentSourceKind.workItem.rawValue)
            $0["targetUnitRaw"] = .string(ConfirmedPlanningIntentTargetUnit.duration.rawValue)
            $0["desiredValue"] = .int(0)
        }

        // Next to valid rows of weeks that are over, the broken rows are the whole report: the
        // valid ones add nothing, and the duplicate key is still blocking.
        var otherRoutine = intentPayload(period: over)
        otherRoutine["sourceStableID"] = .uuid(uuid(5_102))
        var corrupt = intentPayload(period: over)
        corrupt["targetModeRaw"] = .string("corrupt")
        corrupt["sourceStableID"] = .uuid(uuid(5_103))
        let valid = record(.confirmedPlanningIntent, 7_100, intentPayload(period: over))
        let broken = record(.confirmedPlanningIntent, 7_101, corrupt)
        let twin = record(.confirmedPlanningIntent, 7_102, otherRoutine)
        let sameKey = record(.confirmedPlanningIntent, 7_103, otherRoutine)
        let mixed = try OperationalIntegrityEvaluator().evaluate(
            snapshot: snapshot([.confirmedPlanningIntent: [valid, broken, twin, sameKey]])
        )
        #expect(mixed.level == .blocking)
        #expect(mixed.issues.map(\.code) == ["duplicate-confirmed-intent-key", "invalid-confirmed-intent"])
        #expect(mixed.issues.first { $0.code == "invalid-confirmed-intent" }?.stableID == broken.stableID)
        let duplicate = mixed.issues.first { $0.code == "duplicate-confirmed-intent-key" }?.stableID
        #expect([twin.stableID, sameKey.stableID].contains { $0 == duplicate })
    }

    @Test("MAR-RECOVERY-137-140 safe mode blocks all gated writes but preserves reads")
    func operationalGate() throws {
        let gate = OperationalRealityGate()
        let blockingSnapshot = snapshot([.workItem: [record(.workItem, 1, [
            "statusRaw": .string(WorkItemStatus.notStarted.rawValue),
            "projectID": .uuid(uuid(404).uuidString.lowercased()),
            "standaloneLifeAreaID": .null,
            "estimatedMinutes": .int(60),
            "completedAt": .null,
            "deadlineKindRaw": .string(WorkItemDeadlineKind.none.rawValue),
            "deadlineLocalDateKey": .null,
            "deadlineTimeZoneIdentifier": .null,
            "deadlineExactDate": .null,
        ])]])
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: blockingSnapshot)
        gate.installIntegrityReport(report)
        guard case .safeMode = gate.mode else {
            Issue.record("Blocking report must install safe mode")
            return
        }
        #expect(throws: OperationalRecoveryError.writesBlocked) {
            try gate.withWriteAccess { () }
        }
        var read = false
        try gate.withSnapshotAccess { read = true }
        #expect(read)
    }

    @Test("snapshot, write, and maintenance access are linearly ordered")
    func operationalGateLinearization() throws {
        let gate = OperationalRealityGate()
        let writerEntered = DispatchSemaphore(value: 0)
        let releaseWriter = DispatchSemaphore(value: 0)
        let writerFinished = DispatchSemaphore(value: 0)
        let snapshotEntered = DispatchSemaphore(value: 0)
        let snapshotFinished = DispatchSemaphore(value: 0)

        DispatchQueue.global().async {
            try? gate.withWriteAccess {
                writerEntered.signal()
                releaseWriter.wait()
            }
            writerFinished.signal()
        }
        #expect(writerEntered.wait(timeout: .now() + 2) == .success)

        DispatchQueue.global().async {
            _ = try? gate.withSnapshotAccess {
                snapshotEntered.signal()
            }
            snapshotFinished.signal()
        }
        #expect(snapshotEntered.wait(timeout: .now() + 0.05) == .timedOut)
        releaseWriter.signal()
        #expect(writerFinished.wait(timeout: .now() + 2) == .success)
        #expect(snapshotEntered.wait(timeout: .now() + 2) == .success)
        #expect(snapshotFinished.wait(timeout: .now() + 2) == .success)

        gate.beginMaintenance(summary: PendingRestoreSummary(
            operationID: uuid(800),
            backupCreatedAt: MaruneBackupCodec.exactDate(now),
            candidateGenerationID: uuid(801)
        ))
        #expect(throws: OperationalRecoveryError.writesBlocked) {
            try gate.withWriteAccess { () }
        }
        gate.cancelMaintenance(restoring: .normal)
        var wrote = false
        try gate.withWriteAccess { wrote = true }
        #expect(wrote)
    }

    @Test("ten-thousand-event ledger remains deterministic and portable")
    func tenThousandEventScale() throws {
        let payload = PlanningTrustPayload.manualSchedule(
            PlanningTrustManualSchedulePayload(mutations: [])
        )
        let encoded = try PlanningTrustCodec.encode(payload)
        let epoch = uuid(900)
        let records = (1...10_000).map { ordinal in
            record(.planningTrustEvent, 100_000 + ordinal, [
                "ledgerEpochID": .uuid(epoch.uuidString.lowercased()),
                "localOrdinal": .int64(Int64(ordinal)),
                "eventKindRaw": .string(payload.eventKind.rawValue),
                "payloadVersion": .string(encoded.version),
                "payloadData": .data(encoded.data),
                "payloadFingerprint": .string(encoded.fingerprint),
            ])
        }
        let source = snapshot([.planningTrustEvent: Array(records.reversed())])
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: source)
        #expect(report.level == .healthy)
        #expect(report.modelCounts[.planningTrustEvent] == 10_000)

        let canonical = snapshot([.planningTrustEvent: records])
        #expect(try MaruneBackupCodec.realityDigests(snapshot: source)
            == MaruneBackupCodec.realityDigests(snapshot: canonical))

        let root = temporaryDirectory("ten-thousand")
        defer { try? FileManager.default.removeItem(at: root) }
        let artifact = try MaruneBackupService().createBackup(
            snapshot: source,
            purpose: .portableBackup,
            integrityReport: report,
            destinationParent: root,
            backupID: uuid(902),
            appVersion: "test",
            build: "1"
        )
        let decoded = try MaruneBackupService().decodeAndValidatePackage(
            at: artifact.packageURL
        )
        #expect(decoded.snapshot.records(.planningTrustEvent).count == 10_000)
        #expect(decoded.manifest.packageRootDigest == artifact.manifest.packageRootDigest)
        #expect(decoded.manifest.contentRootDigest == artifact.manifest.contentRootDigest)
        #expect(decoded.manifest.trustLedgerDigest == artifact.manifest.trustLedgerDigest)
    }

#if !MARUNE_CONTROLLED_VALIDATION_TESTS
    @Test("MAR-RECOVERY-141-144 static scope, EventKit, and acceptance catalog audit")
    func staticScopeAndAcceptanceCatalog() throws {
        let ids = (1...144).map { String(format: "MAR-RECOVERY-%03d", $0) }
        #expect(ids.count == 144)
        #expect(Set(ids).count == 144)

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let recoveryRoot = root.appendingPathComponent("Marune/AppCore/Recovery")
        let enumerator = try #require(FileManager.default.enumerator(
            at: recoveryRoot, includingPropertiesForKeys: nil
        ))
        let sources = try enumerator.compactMap { $0 as? URL }
            .filter { $0.pathExtension == "swift" }
            .map { try String(contentsOf: $0, encoding: .utf8) }
            .joined(separator: "\n")
        #expect(!sources.contains("@Model"))
        #expect(!sources.contains("EKEventStore"))
        #expect(!sources.contains("deleteAllData"))
        #expect(!sources.contains("ModelContext.delete(model:"))
        #expect(!sources.contains("Phase 8C"))

        let snapshotSource = try String(
            contentsOf: recoveryRoot.appendingPathComponent(
                "Services/OperationalRealitySnapshotService.swift"
            ),
            encoding: .utf8
        )
        #expect(snapshotSource.contains("guard !modelContext.hasChanges"))
        #expect(snapshotSource.contains("context.autosaveEnabled = false"))
        #expect(!snapshotSource.contains("context.save()"))
    }
#endif

    private func restoreFixture(_ name: String) async throws -> RestoreFixture {
        let root = temporaryDirectory(name)
        let bootstrap = StoreGenerationBootstrap(maruneRoot: root)
        let active = try active(bootstrap.bootstrap(at: now))
        let persistence = try PersistenceController.temporaryDisk(at: bootstrap.storeURL(active))
        let source = try await persistence.planningOwner.captureOperationalReality(at: now)
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: source)
        let external = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let backup = try MaruneBackupService().createBackup(
            snapshot: source, purpose: .portableBackup,
            integrityReport: report, destinationParent: external
        )
        let candidate = try await RestoreCandidateService(bootstrap: bootstrap)
            .importPortablePackage(from: backup.packageURL, at: now)
        return RestoreFixture(
            root: root,
            bootstrap: bootstrap,
            active: active,
            persistence: persistence,
            backup: backup,
            candidate: candidate
        )
    }

    private func preparedFixture(_ name: String) async throws -> RestoreFixture {
        let fixture = try await restoreFixture(name)
        let coordinator = RestorePreparationCoordinator(
            store: fixture.persistence.planningOwner,
            gate: fixture.persistence.operationalGate,
            bootstrap: fixture.bootstrap,
            activeGeneration: fixture.active
        )
        let current = try await fixture.persistence.planningOwner
            .captureOperationalReality(at: now)
        let approval = try coordinator.makeApproval(
            candidate: fixture.candidate,
            currentSnapshot: current,
            at: now
        )
        _ = try await coordinator.prepare(
            candidate: fixture.candidate,
            approval: approval
        )
        return fixture
    }

    private func restorePayload(
        _ fixture: RestoreFixture,
        journal: PendingRestoreJournal
    ) async throws -> PlanningTrustRestoreCompletedPayload {
        let preservationURL = fixture.bootstrap.persistenceRoot
            .appendingPathComponent(journal.preservationArtifact.relativePackagePath)
        let preservation = try MaruneBackupService()
            .decodeAndValidatePackage(at: preservationURL)
        let seal = try fixture.bootstrap.readSeal(
            journal.candidateGeneration.generationID
        )
        return PlanningTrustRestoreCompletedPayload(
            operationID: journal.operationID,
            backupID: journal.backupID,
            backupPackageRootDigest: journal.backupPackageRootDigest,
            previousOperationalRealityDigest: journal.approvedCurrentOperationalRealityDigest,
            restoredBaseContentRootDigest: seal.importedBaseContentDigest,
            restoredPlanningSemanticDigest: seal.importedPlanningSemanticDigest,
            baseTrustLedgerDigest: seal.importedTrustLedgerDigest,
            preservationArtifactID: journal.preservationArtifact.backupID,
            sourceSchemaVersion: OperationalRealitySnapshot.schemaVersion,
            modelCountsBefore: preservation.snapshot.modelCounts,
            modelCountsAfter: BackupModelCount.dictionary(seal.modelCounts)
        )
    }

    private func updatedJournal(
        _ value: PendingRestoreJournal,
        state: PendingRestoreState,
        preparedDigest: String,
        eventFingerprint: String
    ) -> PendingRestoreJournal {
        PendingRestoreJournal(
            version: value.version,
            operationID: value.operationID,
            previousGeneration: value.previousGeneration,
            previousPointerFingerprint: value.previousPointerFingerprint,
            candidateGeneration: value.candidateGeneration,
            candidateSealFingerprint: value.candidateSealFingerprint,
            backupID: value.backupID,
            backupCreatedAt: value.backupCreatedAt,
            restoreCandidateFingerprint: value.restoreCandidateFingerprint,
            backupPackageRootDigest: value.backupPackageRootDigest,
            approvedCurrentOperationalRealityDigest: value.approvedCurrentOperationalRealityDigest,
            preservationArtifact: value.preservationArtifact,
            state: state,
            approvedAt: value.approvedAt,
            candidatePreparedDigest: preparedDigest,
            restoreEventFingerprint: eventFingerprint,
            journalFingerprint: ""
        )
    }

    private func restoreEventCount(
        _ snapshot: OperationalRealitySnapshot,
        operationID: UUID
    ) -> Int {
        snapshot.records(.planningTrustEvent).filter {
            $0.payload["correlationKindRaw"]?.stringValue
                == PlanningTrustCorrelationKind.restoreOperation.rawValue
                && $0.payload["correlationIDRaw"]?.stringValue
                == operationID.uuidString
        }.count
    }

    private func insertCompleteFixture(into context: ModelContext, endedSession: Bool) throws {
        let area = LifeArea(id: uuid(1), name: "Synthetic Area", sortOrder: 0, createdAt: now)
        let category = ActivityCategory(id: uuid(2), name: "Synthetic Category", sortOrder: 0, lifeArea: area, createdAt: now)
        let project = Project(id: uuid(3), title: "Synthetic Project", status: .active, paceState: .frontline, lifeArea: area, createdAt: now)
        let step = WorkItem(id: uuid(4), title: "Synthetic Step", status: .notStarted, estimatedMinutes: 60, isCritical: true, sortOrder: 0, project: project, createdAt: now)
        let routine = Routine(id: uuid(5), title: "Synthetic Routine", paceState: .maintenance, normalMinutes: 30, reducedMinutes: 20, minimumMinutes: 10, targetOccurrencesPerWeek: 3, lifeArea: area, activityCategory: category, createdAt: now)
        let projectBlock = ScheduledBlock(id: uuid(6), title: "Project Block", kind: .projectStepWork, planState: .planned, constraint: .hard, plannedStart: now, plannedEnd: now.addingTimeInterval(3_600), estimatedMinutes: 60, lifeArea: area, activityCategory: category, createdAt: now)
        let projectDetail = ProjectWorkBlock(id: uuid(7), projectIDSnapshot: project.id, workItemIDSnapshot: step.id, projectTitleSnapshot: project.title, workItemTitleSnapshot: step.title, estimatedMinutesSnapshot: 60, workItem: step, scheduledBlock: projectBlock, createdAt: now)
        let routineBlock = ScheduledBlock(id: uuid(8), title: "Routine Block", kind: .routineOccurrence, planState: .planned, constraint: .hard, plannedStart: now.addingTimeInterval(7_200), plannedEnd: now.addingTimeInterval(9_000), estimatedMinutes: 30, lifeArea: area, activityCategory: category, createdAt: now)
        let occurrence = RoutineOccurrence(id: uuid(9), routineIDSnapshot: routine.id, titleSnapshot: routine.title, durationVariant: .normal, plannedMinutesSnapshot: 30, generationKey: "synthetic", routine: routine, scheduledBlock: routineBlock, createdAt: now)
        let externalBlock = ScheduledBlock(id: uuid(10), title: "External", kind: .appleFixed, planState: .planned, constraint: .hard, plannedStart: now.addingTimeInterval(10_800), plannedEnd: now.addingTimeInterval(12_600), lifeArea: nil, activityCategory: nil, createdAt: now)
        let execution = ExecutionRecord(id: uuid(11), executionState: endedSession ? .completed : .inProgress, source: .manualDuration, scheduledBlockIDSnapshot: projectBlock.id, actualStart: now, actualEnd: endedSession ? now.addingTimeInterval(3_000) : nil, actualDurationSeconds: endedSession ? 3_000 : nil, titleSnapshot: step.title, originKind: .projectStepWork, projectStepIDSnapshot: step.id, finalizedAt: endedSession ? now.addingTimeInterval(3_000) : nil, scheduledBlock: projectBlock, createdAt: now)
        let session = ExecutionSession(id: uuid(12), startedAt: now, endedAt: endedSession ? now.addingTimeInterval(3_000) : nil, durationSeconds: endedSession ? 3_000 : 0, source: .manualDuration, record: execution, createdAt: now)
        let link = ExternalEventLink(id: uuid(13), provider: .appleCalendar, externalIdentifier: "synthetic-id", seriesKey: nil, originalOccurrenceDate: nil, originalOccurrenceLocalDateKey: nil, isDetachedOccurrence: false, acceptedContentHash: "hash", sourceFingerprint: "source", calendarFingerprint: "calendar", calendarTitleSnapshot: "Synthetic", sourceTitleSnapshot: "Synthetic", lastSeenAt: now, sourceMissingAt: nil, detachedAt: nil, ignoredRemovalHash: nil, scheduledBlock: externalBlock, createdAt: now)
        let intent = ConfirmedPlanningIntent(id: uuid(14), sourceKindRaw: ConfirmedPlanningIntentSourceKind.project.rawValue, sourceStableID: project.id, scopeRaw: ConfirmedPlanningIntentScopeKind.persistent.rawValue, effectiveStart: nil, effectiveEnd: nil, strengthRaw: "intended", roleRaw: "focus", targetModeRaw: ConfirmedPlanningIntentTargetMode.desired.rawValue, targetUnitRaw: ConfirmedPlanningIntentTargetUnit.duration.rawValue, minimumValue: nil, desiredValue: 120, targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue, targetUntil: nil, confirmationOriginRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue, confirmedAt: now, createdAt: now)
        let restorePayload = PlanningTrustRestoreCompletedPayload(operationID: uuid(20), backupID: uuid(21), backupPackageRootDigest: "root", previousOperationalRealityDigest: "previous", restoredBaseContentRootDigest: "content", restoredPlanningSemanticDigest: "planning", baseTrustLedgerDigest: "trust", preservationArtifactID: uuid(22), sourceSchemaVersion: OperationalRealitySnapshot.schemaVersion, modelCountsBefore: [:], modelCountsAfter: [:])
        let encoded = try PlanningTrustCodec.encode(.restoreCompleted(restorePayload))
        let trust = PlanningTrustEvent(id: uuid(15), ledgerEpochID: uuid(16), localOrdinal: 1, eventKindRaw: PlanningTrustEventKind.restoreCompleted.rawValue, consentBoundaryRaw: PlanningTrustConsentBoundary.restoreConfirmation.rawValue, occurredAt: now, revisionScopeVersion: nil, revisionScopeData: nil, beforePlanningRevision: nil, afterPlanningRevision: nil, correlationKindRaw: PlanningTrustCorrelationKind.restoreOperation.rawValue, correlationIDRaw: restorePayload.operationID.uuidString, payloadVersion: encoded.version, payloadData: encoded.data, payloadFingerprint: encoded.fingerprint, createdAt: now)
        let pattern = RecurringTimePattern(try RecurringTimePatternValue(
            id: uuid(17),
            label: "Synthetic recurring pattern",
            kind: .sleep,
            weekdays: RecurringWeekdaySet(bitmask: 0b0111110),
            timeShape: .fixed(startMinute: 60, durationMinutes: 420),
            treatment: .unavailable,
            activeStartDateKey: nil,
            activeEndDateKey: nil,
            travelBeforeMinutes: 0,
            travelAfterMinutes: 0,
            origin: .manual,
            createdAt: now,
            updatedAt: now
        ))
        // V11: this week's 쉼 for the routine (U1, 2026-12-05).
        let weekTarget = WeekTarget(id: uuid(18), weekStart: now, targetKindRaw: WeekTargetKind.routine.rawValue, targetID: routine.id, deltaMinutes: -30)
        // V11: where the external block came from (2026-12-01).
        let origin = ImportOrigin(id: uuid(23), originKey: "synthetic-origin", scheduledBlockID: externalBlock.id, createdAt: now)
        context.insert(area)
        context.insert(category)
        context.insert(project)
        context.insert(step)
        context.insert(routine)
        context.insert(projectBlock)
        context.insert(projectDetail)
        context.insert(routineBlock)
        context.insert(occurrence)
        context.insert(externalBlock)
        context.insert(execution)
        context.insert(session)
        context.insert(link)
        context.insert(intent)
        context.insert(trust)
        context.insert(pattern)
        context.insert(weekTarget)
        context.insert(origin)
        try context.save()
    }

    // MARK: Step 1 S9 helpers

    /// What the step 1 rows are about: a 카테고리 with three routines, two projects, and four tasks
    /// of the first project. The rows are written by the store, as the app writes them.
    private struct StepOneItems {
        /// Default 반드시 · 3; this week 집중 · 4.
        let levelRoutine: UUID
        /// Default 유지 · 3 with a 최소 of 1; this week a 최소 of 2.
        let bandRoutine: UUID
        /// Default 여유 · 2; this week 0.
        let zeroRoutine: UUID
        /// Default 반드시; this week 집중.
        let levelProject: UUID
        /// Default 여유; this week 쉼.
        let restProject: UUID
        let pickTask: UUID
        let remainingTask: UUID
        let restTask: UUID
        let bothTask: UUID
    }

    private typealias LabeledIntent = (label: String, intent: ConfirmedCommitmentIntent)

    private struct StepOneRows {
        /// What 관리 stores as an item's default (S6).
        let defaults: [LabeledIntent]
        /// Values of the week before, over by the time the backup is made.
        let lastWeek: [LabeledIntent]
        /// The weekly list's values for this week (S4): every shape of plan §1.3 and §1.5.
        let thisWeek: [LabeledIntent]

        var all: [LabeledIntent] { defaults + lastWeek + thisWeek }
    }

    private func insertStepOneItems(into context: ModelContext) throws -> StepOneItems {
        let area = LifeArea(id: uuid(5_001), name: "Step 1 Area", sortOrder: 0, createdAt: now)
        context.insert(area)
        for (index, title) in ["Level Routine", "Band Routine", "Zero Routine"].enumerated() {
            context.insert(Routine(
                id: uuid(5_101 + index), title: title, paceState: .maintenance,
                normalMinutes: 30, reducedMinutes: 20, minimumMinutes: 10,
                targetOccurrencesPerWeek: 3, sortOrder: index, lifeArea: area, createdAt: now
            ))
        }
        let levelProject = Project(
            id: uuid(5_201), title: "Level Project", status: .active, paceState: .maintenance,
            sortOrder: 0, lifeArea: area, createdAt: now
        )
        let restProject = Project(
            id: uuid(5_202), title: "Rest Project", status: .active, paceState: .maintenance,
            sortOrder: 1, lifeArea: area, createdAt: now
        )
        context.insert(levelProject)
        context.insert(restProject)
        for (index, title) in ["Pick Task", "Remaining Task", "Rest Task", "Both Task"].enumerated() {
            context.insert(WorkItem(
                id: uuid(5_301 + index), title: title,
                status: title == "Remaining Task" ? .inProgress : .notStarted,
                estimatedMinutes: 120, sortOrder: index, project: levelProject, createdAt: now
            ))
        }
        try context.save()
        return StepOneItems(
            levelRoutine: uuid(5_101), bandRoutine: uuid(5_102), zeroRoutine: uuid(5_103),
            levelProject: levelProject.id, restProject: restProject.id,
            pickTask: uuid(5_301), remainingTask: uuid(5_302), restTask: uuid(5_303), bothTask: uuid(5_304)
        )
    }

    /// The rows the plan names (§1.2, §1.3, §1.5) for these items, as the intents they decode to.
    private func stepOneRows(_ items: StepOneItems) throws -> StepOneRows {
        func minutes(_ value: Int) throws -> AllocationTargetIntent {
            .desired(.duration(try PlanningDuration(minutes: value)))
        }
        let rest = AllocationTargetIntent.desired(.duration(.zero))
        let band = try AllocationTargetBand(minimum: .occurrences(1), desired: .occurrences(3))
        let thisWeek = week()
        return StepOneRows(
            defaults: [
                ("a 반드시 routine with its count", try confirmedIntent(
                    .routine(routineID: items.levelRoutine), .required, .focus, .desired(try .occurrences(3)))),
                ("a 여유 routine with its count", try confirmedIntent(
                    .routine(routineID: items.zeroRoutine), .optional, .maintain, .desired(try .occurrences(2)))),
                ("a 최소 band", try confirmedIntent(
                    .routine(routineID: items.bandRoutine), .intended, .unspecified, .band(band))),
                ("a 반드시 project", try confirmedIntent(
                    .project(projectID: items.levelProject), .required, .focus, .none)),
                ("a 여유 project", try confirmedIntent(
                    .project(projectID: items.restProject), .optional, .maintain, .none)),
            ],
            lastWeek: [
                ("last week's routine value", try confirmedIntent(
                    .routine(routineID: items.levelRoutine), .intended, .focus,
                    .desired(try .occurrences(2)), in: week(-1))),
                ("last week's task 남은 시간", try confirmedIntent(
                    .workItem(workItemID: items.remainingTask), .intended, .unspecified,
                    try minutes(60), in: week(-1))),
            ],
            thisWeek: [
                ("a routine's week row with a level and count", try confirmedIntent(
                    .routine(routineID: items.levelRoutine), .intended, .focus,
                    .desired(try .occurrences(4)), in: thisWeek)),
                ("a routine's week row with a band", try confirmedIntent(
                    .routine(routineID: items.bandRoutine), .intended, .unspecified,
                    .band(try AllocationTargetBand(minimum: .occurrences(2), desired: .occurrences(3))),
                    in: thisWeek)),
                ("a routine's week row with 0", try confirmedIntent(
                    .routine(routineID: items.zeroRoutine), .intended, .unspecified,
                    .desired(try .occurrences(0)), in: thisWeek)),
                ("a project's week row with a level", try confirmedIntent(
                    .project(projectID: items.levelProject), .intended, .focus, .none, in: thisWeek)),
                ("a project's 쉼 for the week, desired 0", try confirmedIntent(
                    .project(projectID: items.restProject), .intended, .maintain, rest, in: thisWeek)),
                ("a task's pick row", try confirmedIntent(
                    .workItem(workItemID: items.pickTask), .intended, .focus, .none, in: thisWeek)),
                ("a task's quantity-only 남은 시간", try confirmedIntent(
                    .workItem(workItemID: items.remainingTask), .intended, .unspecified,
                    try minutes(120), in: thisWeek)),
                ("a task's 쉼 for the week, desired 0", try confirmedIntent(
                    .workItem(workItemID: items.restTask), .intended, .maintain, rest, in: thisWeek)),
                ("a task's level with its 남은 시간", try confirmedIntent(
                    .workItem(workItemID: items.bothTask), .intended, .focus,
                    try minutes(90), in: thisWeek)),
            ]
        )
    }

    /// Writes the rows as the app does: defaults through the one writer of a default (관리's
    /// saves), week values through the store's intent write (계획 세우기's).
    private func writeStepOneRows(
        _ rows: StepOneRows,
        items: StepOneItems,
        to owner: ScheduleStoreActor
    ) async throws {
        let levels: [(CommitmentSource, PlanningLevel, Int?, Int?)] = [
            (.routine(routineID: items.levelRoutine), .required, 3, nil),
            (.routine(routineID: items.zeroRoutine), .optional, 2, nil),
            (.routine(routineID: items.bandRoutine), .maintain, 3, 1),
            (.project(projectID: items.levelProject), .required, nil, nil),
            (.project(projectID: items.restProject), .optional, nil, nil),
        ]
        for (source, level, amount, minimum) in levels {
            try await owner.updatePlanningDefault(
                source: source, level: level, amount: amount, minimum: minimum, at: now
            )
        }
        try await write(
            rows.lastWeek.map(\.intent), at: week(-1).start.addingTimeInterval(9 * 3_600), to: owner
        )
        try await write(rows.thisWeek.map(\.intent), at: now, to: owner)
    }

    private func write(
        _ intents: [ConfirmedCommitmentIntent],
        at date: Date,
        to owner: ScheduleStoreActor
    ) async throws {
        _ = try await owner.apply(
            batch: ConfirmedIntentMutationBatch(mutations: intents.map { value in
                ConfirmedIntentMutation.upsert(try ValidatedConfirmedIntent(
                    intent: value, confirmationOrigin: .structuredUI, confirmedAt: date
                ))
            }),
            at: date
        )
    }

    /// A stored default, or a week value when `period` is given, of weekly horizon.
    private func confirmedIntent(
        _ source: CommitmentSource,
        _ strength: CommitmentStrength,
        _ role: CommitmentRole,
        _ target: AllocationTargetIntent,
        in period: DateInterval? = nil
    ) throws -> ConfirmedCommitmentIntent {
        try ConfirmedCommitmentIntent(
            commitmentSource: source,
            policy: CommitmentPolicy(
                strength: strength, role: role, horizon: .weekly, allocationTarget: target
            ),
            intentSource: period == nil ? .explicitPersistent : .horizonOverride,
            scope: period.map(CommitmentIntentScope.horizonOverride) ?? .persistent
        )
    }

    /// The Monday week `offset` weeks from the one that holds `now`: Monday 00:00 to the next one.
    private func week(_ offset: Int = 0) -> DateInterval {
        let calendar = Phase6BTestSupport.calendar()
        let current = PlanningWeek(calendar: calendar).overridePeriod(now: now)
        guard offset != 0,
              let start = calendar.date(byAdding: .day, value: 7 * offset, to: current.start),
              let end = calendar.date(byAdding: .day, value: 7, to: start) else { return current }
        return DateInterval(start: start, end: end)
    }

    /// The stored fields of a valid week row of a routine: intended, no level, two occurrences.
    /// A test changes the fields it makes wrong.
    private func intentPayload(period: DateInterval) -> [String: ExactBackupValue] {
        [
            "sourceKindRaw": .string(ConfirmedPlanningIntentSourceKind.routine.rawValue),
            "sourceStableID": .uuid(uuid(5_101)),
            "scopeRaw": .string(ConfirmedPlanningIntentScopeKind.boundedOverride.rawValue),
            "effectiveStart": .date(period.start),
            "effectiveEnd": .date(period.end),
            "strengthRaw": .string(CommitmentStrength.intended.rawValue),
            "roleRaw": .string(CommitmentRole.unspecified.rawValue),
            "targetModeRaw": .string(ConfirmedPlanningIntentTargetMode.desired.rawValue),
            "targetUnitRaw": .string(ConfirmedPlanningIntentTargetUnit.occurrences.rawValue),
            "minimumValue": .null,
            "desiredValue": .int(2),
            "targetHorizonRaw": .string(ConfirmedPlanningIntentTargetHorizon.weekly.rawValue),
            "targetUntil": .null,
            "confirmationOriginRaw": .string(ConfirmedPlanningIntentOrigin.structuredUI.rawValue),
        ]
    }

    private func snapshot(_ values: [BackupModelKind: [OperationalBackupRecord]] = [:]) -> OperationalRealitySnapshot {
        OperationalRealitySnapshot(capturedAt: now, recordsByModel: values)
    }

    private func record(
        _ kind: BackupModelKind,
        _ suffix: Int,
        _ payload: [String: ExactBackupValue]
    ) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: kind, id: uuid(suffix), payload: payload)
    }

    private func uuid(_ suffix: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", suffix))!
    }

    private func temporaryDirectory(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Marune-Phase8B-\(name)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func packageBytes(_ url: URL) throws -> [String: Data] {
        let enumerator = try #require(FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.isRegularFileKey]
        ))
        return try Dictionary(uniqueKeysWithValues: enumerator.compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .map { file in
                (String(file.path.dropFirst(url.path.count + 1)), try Data(contentsOf: file))
            })
    }

    private func active(_ outcome: PersistenceBootstrapOutcome) throws -> StoreGenerationDescriptor {
        guard case .active(let value, _) = outcome else {
            throw OperationalRecoveryError.bootstrapRecoveryRequired
        }
        return value
    }
}

private struct RestoreFixture {
    let root: URL
    let bootstrap: StoreGenerationBootstrap
    let active: StoreGenerationDescriptor
    let persistence: PersistenceController
    let backup: MaruneBackupArtifact
    let candidate: RestoreCandidate

    @MainActor
    var persistenceForCandidate: PersistenceController {
        get throws {
            try PersistenceController.temporaryDisk(at: candidate.stagingStoreURL)
        }
    }
}

private extension FileManager {
    func contentsOfDirectoryExistsEmpty(at url: URL) -> Bool {
        ((try? contentsOfDirectory(atPath: url.path)) ?? []).isEmpty
    }
}
