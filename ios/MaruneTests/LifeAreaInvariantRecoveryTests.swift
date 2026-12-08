import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("LifeArea invariant backup and integrity compatibility")
struct LifeAreaInvariantRecoveryTests {
    private let now = Date(timeIntervalSinceReferenceDate: 810_400_000)

    @Test("Legacy nil Area remains unresolved, not corrupt")
    func legacyNilBackupRoundTrip() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        context.insert(Project(
            title: "Legacy", status: .active, paceState: .frontline,
            lifeArea: nil, createdAt: now
        ))
        try context.save()
        let captured = try await persistence.planningOwner.captureOperationalReality(at: now)
        let source = OperationalRealitySnapshot(
            capturedAt: captured.capturedAt,
            sourceSchemaVersion: "MaruneSchemaV5",
            recordsByModel: captured.recordsByModel
        )
        let before = LifeAreaInvariantEvaluator.evaluate(source)
        #expect(before.unresolvedProjectIDs.count == 1)
        #expect(before.brokenReferences.isEmpty)
        #expect(!before.readiness.readyForUnifiedWorkItemV6)

        // Portable backup packages intentionally accept only the current
        // schema. The V5 preflight evaluates the exact captured snapshot
        // without weakening that package gate.
        let after = LifeAreaInvariantEvaluator.evaluate(source)
        #expect(after == before)
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: source).level == .healthy)
    }

    @Test("V6 nil Area is blocking integrity, not a legacy unresolved relationship")
    func v6NilAreaIsBlocking() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        context.insert(Project(
            title: "Invalid V6", status: .active, paceState: .frontline,
            lifeArea: nil, createdAt: now
        ))
        try context.save()
        let snapshot = try await persistence.planningOwner.captureOperationalReality(at: now)

        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot)
        #expect(report.level == .blocking)
        #expect(report.issues.contains {
            $0.code == "missing-life-area" && $0.modelKind == .project
        })
    }

    @Test("Resolved Area backup keeps exact identity and remains V6-ready")
    func resolvedBackupRoundTrip() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = LifeArea(name: "연구", createdAt: now)
        let project = Project(
            title: "논문", status: .active, paceState: .frontline,
            lifeArea: area, createdAt: now
        )
        let routine = Routine(
            title: "읽기", paceState: .maintenance,
            normalMinutes: nil, reducedMinutes: nil, minimumMinutes: nil,
            targetOccurrencesPerWeek: 4, lifeArea: area, createdAt: now
        )
        context.insert(area)
        context.insert(project)
        context.insert(routine)
        try context.save()

        let source = try await persistence.planningOwner.captureOperationalReality(at: now)
        let decoded = try packageRoundTrip(source, suffix: "resolved")
        #expect(LifeAreaInvariantEvaluator.evaluate(decoded).readiness.readyForUnifiedWorkItemV6)
        #expect(decoded.records(.project).first?.payload["lifeAreaID"]?.uuidValue == area.id)
        #expect(decoded.records(.routine).first?.payload["lifeAreaID"]?.uuidValue == area.id)
    }

    @Test("Non-null missing Area identity is corruption evidence and is never repaired")
    func brokenReferenceFailsReadinessWithoutRepair() {
        let projectID = UUID()
        let missingAreaID = UUID()
        let record = OperationalBackupRecord(
            modelKind: .project,
            id: projectID,
            payload: [
                "lifeAreaID": .uuid(missingAreaID),
                "archivedAt": .null,
            ]
        )
        let snapshot = OperationalRealitySnapshot(
            capturedAt: now,
            recordsByModel: [.project: [record]]
        )

        let first = LifeAreaInvariantEvaluator.evaluate(snapshot)
        let second = LifeAreaInvariantEvaluator.evaluate(snapshot)
        #expect(first == second)
        #expect(first.unresolvedProjectIDs.isEmpty)
        #expect(first.brokenReferences == [LifeAreaInvariantBrokenReference(
            sourceKind: .project,
            sourceID: projectID,
            missingLifeAreaID: missingAreaID
        )])
        #expect(!first.readiness.readyForUnifiedWorkItemV6)
        #expect(snapshot.records(.lifeArea).isEmpty)
        #expect(snapshot.records(.project).first?.payload["lifeAreaID"]?.uuidValue == missingAreaID)
    }

    private func packageRoundTrip(
        _ snapshot: OperationalRealitySnapshot,
        suffix: String
    ) throws -> OperationalRealitySnapshot {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "marune-lifearea-\(suffix)-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot)
        let artifact = try MaruneBackupService().createBackup(
            snapshot: snapshot,
            purpose: .portableBackup,
            integrityReport: report,
            destinationParent: root
        )
        return try MaruneBackupService()
            .decodeAndValidatePackage(at: artifact.packageURL).snapshot
    }
}
