import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("WorkItem V6 backup, restore, and integrity")
struct WorkItemV6RecoveryTests {
    private let now = Date(timeIntervalSince1970: 1_788_600_000)

    @Test("V6 backup and staging restore preserve both WorkItem ownership shapes and deadlines")
    func backupRestoreRoundTrip() async throws {
        let source = try PersistenceController.preview()
        let context = source.container.mainContext
        let projectArea = LifeArea(id: uuid(1), name: "학업", createdAt: now)
        let standaloneArea = LifeArea(id: uuid(2), name: "건강", createdAt: now)
        let project = Project(
            id: uuid(3),
            title: "졸업",
            status: .active,
            lifeArea: projectArea,
            createdAt: now
        )
        let linked = WorkItem(
            id: uuid(4),
            title: "발표자료",
            estimatedMinutes: 90,
            deadline: try .dateOnly(
                localDateKey: "2026-09-10",
                timeZoneIdentifier: "Asia/Seoul"
            ),
            project: project,
            createdAt: now
        )
        let exactDeadline = now.addingTimeInterval(86_400)
        let standalone = WorkItem(
            id: uuid(5),
            title: "검진 예약",
            estimatedMinutes: nil,
            deadline: .exactDateTime(exactDeadline),
            standaloneLifeArea: standaloneArea,
            createdAt: now
        )
        context.insert(projectArea)
        context.insert(standaloneArea)
        context.insert(project)
        context.insert(linked)
        context.insert(standalone)
        try context.save()

        let snapshot = try await source.planningOwner.captureOperationalReality(at: now)
        #expect(snapshot.sourceSchemaVersion == "MaruneSchemaV11r2")
        #expect(snapshot.records(.workItem).count == 2)
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot).level == .healthy)

        let root = temporaryDirectory("round-trip")
        defer { try? FileManager.default.removeItem(at: root) }
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot)
        let artifact = try MaruneBackupService().createBackup(
            snapshot: snapshot,
            purpose: .portableBackup,
            integrityReport: report,
            destinationParent: root,
            backupID: uuid(50)
        )
        #expect(artifact.manifest.sourceSchemaVersion == "MaruneSchemaV11r2")
        #expect(artifact.manifest.modelFiles.contains {
            $0.modelKind == .workItem && $0.path == "records/work-items.jsonl"
        })
        #expect(!FileManager.default.fileExists(
            atPath: artifact.packageURL.appendingPathComponent("records/project-steps.jsonl").path
        ))

        let decoded = try MaruneBackupService().decodeAndValidatePackage(
            at: artifact.packageURL
        ).snapshot
        #expect(decoded == snapshot)

        let bootstrap = StoreGenerationBootstrap(
            maruneRoot: root.appendingPathComponent("restore-environment", isDirectory: true)
        )
        let candidate = try await RestoreCandidateService(bootstrap: bootstrap)
            .importPortablePackage(from: artifact.packageURL, at: now)
        let restored = try PersistenceController.temporaryDisk(
            at: candidate.stagingStoreURL
        )
        let projected = try await restored.planningOwner.captureOperationalReality(at: now)
        #expect(projected.records(.workItem) == snapshot.records(.workItem))
        #expect(projected.modelCounts == snapshot.modelCounts)
        let restoredItems = try restored.container.mainContext.fetch(FetchDescriptor<WorkItem>())
        #expect(restoredItems.first { $0.id == linked.id }?.project?.id == project.id)
        #expect(restoredItems.first { $0.id == standalone.id }?.standaloneLifeArea?.id
                == standaloneArea.id)
        #expect(restoredItems.first { $0.id == linked.id }?.deadline.kind == .dateOnly)
        #expect(restoredItems.first { $0.id == linked.id }?.deadline.exactDate == nil)
        #expect(restoredItems.first { $0.id == standalone.id }?.deadline.exactDate
                == exactDeadline)
        #expect(try bootstrap.readSeal(candidate.candidateGenerationID).sealFingerprint
            == candidate.candidateSealFingerprint)
    }

    @Test("V5 portable packages remain exact-schema instead of claiming direct V6 restore")
    func v5PortableBackupIsNotDirectV6Restore() throws {
        let snapshot = OperationalRealitySnapshot(
            capturedAt: now,
            sourceSchemaVersion: "MaruneSchemaV5",
            recordsByModel: [:]
        )
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot)
        let root = temporaryDirectory("v5-exact-schema")
        defer { try? FileManager.default.removeItem(at: root) }
        let artifact = try MaruneBackupService().createBackup(
            snapshot: snapshot,
            purpose: .portableBackup,
            integrityReport: report,
            destinationParent: root,
            backupID: uuid(51)
        )
        #expect(throws: OperationalRecoveryError.unsupportedSchema) {
            _ = try MaruneBackupService().decodeAndValidatePackage(at: artifact.packageURL)
        }
    }

    @Test("Historical WorkItem display-title snapshots do not change planning semantics")
    func workItemTitleSnapshotIsDisplayOnly() throws {
        let basePayload: [String: ExactBackupValue] = [
            "scheduledBlockID": .uuid(uuid(60)),
            "projectIDSnapshot": .uuid(uuid(61)),
            "workItemIDSnapshot": .uuid(uuid(62)),
            "allocatedMinutesSnapshot": .int(90),
        ]
        var beforePayload = basePayload
        beforePayload["workItemTitleSnapshot"] = .string("이전 표시 제목")
        var afterPayload = basePayload
        afterPayload["workItemTitleSnapshot"] = .string("바뀐 표시 제목")
        let before = OperationalRealitySnapshot(
            capturedAt: now,
            recordsByModel: [.projectWorkBlock: [record(.projectWorkBlock, 63, beforePayload)]]
        )
        let after = OperationalRealitySnapshot(
            capturedAt: now,
            recordsByModel: [.projectWorkBlock: [record(.projectWorkBlock, 63, afterPayload)]]
        )

        let beforeDigests = try MaruneBackupCodec.realityDigests(snapshot: before)
        let afterDigests = try MaruneBackupCodec.realityDigests(snapshot: after)
        #expect(beforeDigests.contentRootDigest != afterDigests.contentRootDigest)
        #expect(beforeDigests.planningSemanticDigest == afterDigests.planningSemanticDigest)
    }

    @Test("Integrity blocks invalid WorkItem ownership completion effort and deadline")
    func integrityRules() throws {
        let area = record(.lifeArea, 10, [:])
        let project = record(.project, 11, [
            "statusRaw": .string(ProjectStatus.active.rawValue),
            "paceStateRaw": .string(PaceState.frontline.rawValue),
            "lifeAreaID": .uuid(uuid(10)),
        ])
        let base: [String: ExactBackupValue] = [
            "statusRaw": .string(WorkItemStatus.notStarted.rawValue),
            "projectID": .uuid(uuid(11)),
            "standaloneLifeAreaID": .null,
            "estimatedMinutes": .int(60),
            "completedAt": .null,
            "deadlineKindRaw": .string(WorkItemDeadlineKind.none.rawValue),
            "deadlineLocalDateKey": .null,
            "deadlineTimeZoneIdentifier": .null,
            "deadlineExactDate": .null,
        ]

        let invalidOwnership = base.merging([
            "standaloneLifeAreaID": .uuid(uuid(10)),
        ]) { _, new in new }
        let invalidCompletion = base.merging([
            "statusRaw": .string(WorkItemStatus.completed.rawValue),
        ]) { _, new in new }
        let invalidEffort = base.merging([
            "estimatedMinutes": .int(0),
        ]) { _, new in new }
        let invalidDeadline = base.merging([
            "deadlineKindRaw": .string(WorkItemDeadlineKind.dateOnly.rawValue),
        ]) { _, new in new }
        let nonFiniteDeadline = base.merging([
            "deadlineKindRaw": .string(WorkItemDeadlineKind.exactDateTime.rawValue),
            "deadlineExactDate": .date(Date(timeIntervalSinceReferenceDate: .nan)),
        ]) { _, new in new }

        let cases: [([String: ExactBackupValue], String)] = [
            (invalidOwnership, "invalid-work-item-ownership"),
            (invalidCompletion, "invalid-work-item-completion"),
            (invalidEffort, "invalid-work-item-estimate"),
            (invalidDeadline, "invalid-work-item-deadline"),
            (nonFiniteDeadline, "invalid-work-item-deadline"),
        ]
        for (payload, expectedCode) in cases {
            let snapshot = OperationalRealitySnapshot(
                capturedAt: now,
                recordsByModel: [
                    .lifeArea: [area],
                    .project: [project],
                    .workItem: [record(.workItem, 12, payload)],
                ]
            )
            let report = try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot)
            #expect(report.level == .blocking)
            #expect(report.issues.contains { $0.code == expectedCode })
        }
    }

    @Test("Restore importer rejects a non-finite exact WorkItem deadline")
    func restoreRejectsNonFiniteDeadline() throws {
        let area = record(.lifeArea, 60, [
            "name": .string("학업"),
            "sortOrder": .int(0),
            "symbolName": .null,
            "createdAt": .date(now),
            "updatedAt": .date(now),
            "archivedAt": .null,
        ])
        let item = record(.workItem, 61, [
            "title": .string("잘못된 마감"),
            "notes": .null,
            "statusRaw": .string(WorkItemStatus.notStarted.rawValue),
            "estimatedMinutes": .int(60),
            "isCritical": .boolean(false),
            "sortOrder": .int(0),
            "completedAt": .null,
            "deadlineKindRaw": .string(WorkItemDeadlineKind.exactDateTime.rawValue),
            "deadlineLocalDateKey": .null,
            "deadlineTimeZoneIdentifier": .null,
            "deadlineExactDate": .date(Date(timeIntervalSinceReferenceDate: .infinity)),
            "projectID": .null,
            "standaloneLifeAreaID": .uuid(uuid(60)),
            "createdAt": .date(now),
            "updatedAt": .date(now),
        ])
        let snapshot = OperationalRealitySnapshot(
            capturedAt: now,
            recordsByModel: [.lifeArea: [area], .workItem: [item]]
        )
        let root = temporaryDirectory("non-finite-deadline")
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(throws: OperationalRecoveryError.malformedRecord("workItemDeadline")) {
            try OperationalSnapshotImporter().importSnapshot(
                snapshot,
                to: root.appendingPathComponent("candidate.store")
            )
        }
    }

    @Test("Integrity reports duplicate ScheduledBlock IDs without trapping")
    func duplicateScheduledBlockIsBlockingNotFatal() throws {
        let duplicateA = record(.scheduledBlock, 70, [:])
        let duplicateB = record(.scheduledBlock, 70, [:])
        let snapshot = OperationalRealitySnapshot(
            capturedAt: now,
            recordsByModel: [.scheduledBlock: [duplicateA, duplicateB]]
        )

        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot)
        #expect(report.level == .blocking)
        #expect(report.issues.contains {
            $0.code == "duplicate-stable-id" && $0.modelKind == .scheduledBlock
        })
    }

    @Test("V6 WorkItem ordering is nonnegative and unique per owner while preserving legacy gaps")
    func workItemOrderingIntegrity() throws {
        let area = record(.lifeArea, 80, [:])
        let project = record(.project, 81, [
            "statusRaw": .string(ProjectStatus.active.rawValue),
            "paceStateRaw": .string(PaceState.frontline.rawValue),
            "lifeAreaID": .uuid(uuid(80)),
        ])
        func payload(_ order: Int) -> [String: ExactBackupValue] {
            [
                "statusRaw": .string(WorkItemStatus.notStarted.rawValue),
                "projectID": .uuid(uuid(81)),
                "standaloneLifeAreaID": .null,
                "sortOrder": .int(order),
                "estimatedMinutes": .int(60),
                "completedAt": .null,
                "deadlineKindRaw": .string(WorkItemDeadlineKind.none.rawValue),
                "deadlineLocalDateKey": .null,
                "deadlineTimeZoneIdentifier": .null,
                "deadlineExactDate": .null,
            ]
        }
        for orders in [[-1], [0, 0]] {
            let items = orders.enumerated().map { index, order in
                record(.workItem, 82 + index, payload(order))
            }
            let report = try OperationalIntegrityEvaluator().evaluate(snapshot: .init(
                capturedAt: now,
                recordsByModel: [
                    .lifeArea: [area], .project: [project], .workItem: items,
                ]
            ))
            #expect(report.level == .blocking)
            #expect(report.issues.contains { $0.code == "invalid-work-item-sort-order" })
        }
        let gapItems = [0, 2].enumerated().map { index, order in
            record(.workItem, 92 + index, payload(order))
        }
        let gapReport = try OperationalIntegrityEvaluator().evaluate(snapshot: .init(
            capturedAt: now,
            recordsByModel: [
                .lifeArea: [area], .project: [project], .workItem: gapItems,
            ]
        ))
        #expect(!gapReport.issues.contains { $0.code == "invalid-work-item-sort-order" })
    }

    @Test("A restored V6 candidate is marked before it can become active")
    func restoredCandidateHasV6SchemaMarker() async throws {
        let source = try PersistenceController.preview()
        let snapshot = try await source.planningOwner.captureOperationalReality(at: now)
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot)
        let root = temporaryDirectory("candidate-schema-marker")
        defer { try? FileManager.default.removeItem(at: root) }
        let external = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let artifact = try MaruneBackupService().createBackup(
            snapshot: snapshot,
            purpose: .portableBackup,
            integrityReport: report,
            destinationParent: external,
            backupID: uuid(52)
        )
        let bootstrap = StoreGenerationBootstrap(maruneRoot: root)
        let candidate = try await RestoreCandidateService(bootstrap: bootstrap)
            .importPortablePackage(from: artifact.packageURL, at: now)
        let descriptor = StoreGenerationDescriptor(
            version: StoreGenerationDescriptor.version,
            generationID: candidate.candidateGenerationID,
            locationKind: .managedGeneration,
            relativeStorePath: "generations/\(candidate.candidateGenerationID.uuidString.lowercased())/Marune.store",
            createdAt: MaruneBackupCodec.exactDate(now),
            origin: .restoredBackup
        )

        #expect(try bootstrap.schemaVersion(descriptor) == .v11)
    }

    @Test("Restore candidate failure removes private import and staged generation")
    func restoreCandidateFailureCleansAllArtifacts() async throws {
        let source = try PersistenceController.preview()
        let snapshot = try await source.planningOwner.captureOperationalReality(at: now)
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot)
        let root = temporaryDirectory("candidate-cleanup")
        defer { try? FileManager.default.removeItem(at: root) }
        let external = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let artifact = try MaruneBackupService().createBackup(
            snapshot: snapshot,
            purpose: .portableBackup,
            integrityReport: report,
            destinationParent: external,
            backupID: uuid(53)
        )
        let bootstrap = StoreGenerationBootstrap(
            maruneRoot: root.appendingPathComponent("environment", isDirectory: true)
        )
        do {
            _ = try await RestoreCandidateService(
                bootstrap: bootstrap,
                afterStagingImport: { _ in throw InjectedRestoreCandidateFailure() }
            ).importPortablePackage(from: artifact.packageURL, at: now)
            Issue.record("Expected injected restore candidate failure")
        } catch let error as OperationalRecoveryError {
            #expect(error == .fileOperationFailed)
        }
        let generations = (try? FileManager.default.contentsOfDirectory(
            at: bootstrap.generationsRoot,
            includingPropertiesForKeys: nil
        )) ?? []
        let imports = (try? FileManager.default.contentsOfDirectory(
            at: bootstrap.importsRoot,
            includingPropertiesForKeys: nil
        )) ?? []
        #expect(generations.isEmpty)
        #expect(imports.isEmpty)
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
            .appendingPathComponent("Marune-WorkItemV6-\(name)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

private struct InjectedRestoreCandidateFailure: Error {}
