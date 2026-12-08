import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
@Suite("Phase 8C-A.2D operational backup, restore, and integrity")
struct RecurringTimePatternOperationalSafetyTests {
    private let now = Date(timeIntervalSinceReferenceDate: 810_000_000)

    @Test("V6 semantic backup and isolated import round-trip patterns and optional Routine duration")
    func v5RoundTrip() async throws {
        let source = try PersistenceController.preview()
        try await seedV5Reality(owner: source.planningOwner)
        let sourceSnapshot = try await source.planningOwner.captureOperationalReality(at: now)
        let sourceReport = try OperationalIntegrityEvaluator().evaluate(snapshot: sourceSnapshot)
        #expect(sourceReport.level == .healthy)
        #expect(sourceSnapshot.records(.recurringTimePattern).count == 3)
        #expect(sourceSnapshot.records(.routine).count == 2)

        let root = temporaryDirectory("round-trip")
        defer { try? FileManager.default.removeItem(at: root) }
        let artifact = try MaruneBackupService().createBackup(
            snapshot: sourceSnapshot,
            purpose: .portableBackup,
            integrityReport: sourceReport,
            destinationParent: root,
            backupID: uuid(100)
        )
        #expect(artifact.manifest.sourceSchemaVersion == "MaruneSchemaV11r2")
        #expect(artifact.manifest.modelFiles.count == 16)
        #expect(FileManager.default.fileExists(
            atPath: artifact.packageURL
                .appendingPathComponent("records/recurring-time-patterns.jsonl").path
        ))

        let decoded = try MaruneBackupService().decodeAndValidatePackage(
            at: artifact.packageURL
        )
        #expect(decoded.snapshot == sourceSnapshot)

        let restoredStore = root.appendingPathComponent("Restored.store")
        try OperationalSnapshotImporter().importSnapshot(
            decoded.snapshot,
            to: restoredStore
        )
        let restored = try PersistenceController.temporaryDisk(at: restoredStore)
        let restoredSnapshot = try await restored.planningOwner.captureOperationalReality(at: now)
        #expect(restoredSnapshot.recordsByModel == sourceSnapshot.recordsByModel)
        #expect(
            try MaruneBackupCodec.realityDigests(snapshot: restoredSnapshot)
                == MaruneBackupCodec.realityDigests(snapshot: sourceSnapshot)
        )

        let context = ModelContext(restored.container)
        let routines = try context.fetch(FetchDescriptor<Routine>())
        #expect(routines.contains {
            $0.normalMinutes == nil && $0.reducedMinutes == nil && $0.minimumMinutes == nil
        })
        #expect(routines.contains {
            $0.normalMinutes == 60 && $0.reducedMinutes == 40 && $0.minimumMinutes == 20
        })
        let patterns = try context.fetch(FetchDescriptor<RecurringTimePattern>())
        #expect(patterns.count == 3)
        #expect(patterns.contains {
            $0.kindRaw == RecurringTimePatternKind.sleep.rawValue
                && $0.treatmentRaw == RecurringTimePatternTreatment.unavailable.rawValue
        })
        #expect(patterns.contains {
            $0.kindRaw == RecurringTimePatternKind.fixedCommitment.rawValue
                && $0.travelBeforeMinutes == 40
                && $0.travelAfterMinutes == 40
        })
        #expect(patterns.contains {
            $0.kindRaw == RecurringTimePatternKind.meal.rawValue
                && $0.timeShapeRaw == RecurringTimeShapeKind.flexibleProtected.rawValue
                && $0.requiredProtectedMinutes == 60
        })
    }

    @Test("pattern semantics affect planning digest while label and provenance remain content-only")
    func semanticDigestScopes() async throws {
        let persistence = try PersistenceController.preview()
        _ = try await persistence.planningOwner.createRecurringTimePattern(
            values: try mealValues(label: "Private meal label"),
            at: now
        )
        let original = try await persistence.planningOwner.captureOperationalReality(at: now)
        let renamed = replacingPatternPayload(original) { payload in
            payload["label"] = .string("Different private label")
            payload["provenanceCalendarIdentifier"] = .string("different-private-calendar")
        }
        let semanticallyChanged = replacingPatternPayload(original) { payload in
            payload["startMinute"] = .int(18 * 60 + 45)
        }

        let originalDigests = try MaruneBackupCodec.realityDigests(snapshot: original)
        let renamedDigests = try MaruneBackupCodec.realityDigests(snapshot: renamed)
        let changedDigests = try MaruneBackupCodec.realityDigests(snapshot: semanticallyChanged)
        #expect(originalDigests.contentRootDigest != renamedDigests.contentRootDigest)
        #expect(originalDigests.planningSemanticDigest == renamedDigests.planningSemanticDigest)
        #expect(originalDigests.planningSemanticDigest != changedDigests.planningSemanticDigest)
    }

    @Test("invalid pattern and Routine duration corruption block safely without auto-repair")
    func integrityBlocksCorruption() async throws {
        let persistence = try PersistenceController.preview()
        try await seedV5Reality(owner: persistence.planningOwner)
        let healthy = try await persistence.planningOwner.captureOperationalReality(at: now)
        let invalidPattern = replacingPatternPayload(healthy) { payload in
            payload["weekdayMask"] = .int(0)
        }
        let invalidRoutine = replacingFirstRecordPayload(healthy, kind: .routine) { payload in
            payload["normalMinutes"] = .int(0)
            payload["reducedMinutes"] = .int(0)
            payload["minimumMinutes"] = .int(0)
        }
        let partialRoutine = replacingFirstRecordPayload(healthy, kind: .routine) { payload in
            payload["normalMinutes"] = .int(60)
            payload["reducedMinutes"] = .null
            payload["minimumMinutes"] = .int(20)
        }

        let patternReport = try OperationalIntegrityEvaluator().evaluate(snapshot: invalidPattern)
        #expect(patternReport.level == .blocking)
        #expect(patternReport.issues.contains { $0.code == "invalid-recurring-pattern" })
        let routineReport = try OperationalIntegrityEvaluator().evaluate(snapshot: invalidRoutine)
        #expect(routineReport.level == .blocking)
        #expect(routineReport.issues.contains {
            $0.code == "invalid-routine-duration-profile"
        })
        #expect(
            try OperationalIntegrityEvaluator().evaluate(snapshot: partialRoutine).level
                == .blocking
        )
        #expect(healthy.records(.routine).contains {
            $0.payload["normalMinutes"]?.isNull == true
                && $0.payload["reducedMinutes"]?.isNull == true
                && $0.payload["minimumMinutes"]?.isNull == true
        })
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: healthy).level == .healthy)

        let root = temporaryDirectory("recovery-capture")
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: OperationalRecoveryError.integrityBlocking) {
            _ = try MaruneBackupService().createBackup(
                snapshot: invalidPattern,
                purpose: .portableBackup,
                integrityReport: patternReport,
                destinationParent: root,
                backupID: uuid(200)
            )
        }
        let recovery = try MaruneBackupService().createBackup(
            snapshot: invalidPattern,
            purpose: .recoveryCapture,
            integrityReport: patternReport,
            destinationParent: root,
            backupID: uuid(201)
        )
        #expect(recovery.manifest.restoreEligibility.isEligible == false)
        #expect(invalidPattern.records(.recurringTimePattern).first?
            .payload["weekdayMask"]?.integerValue == 0)
    }

    @Test("marune-backup-v1 retains its established exact-schema restore policy")
    func priorSchemaPolicyIsExplicit() throws {
        let prior = OperationalRealitySnapshot(
            capturedAt: now,
            sourceSchemaVersion: "MaruneSchemaV4",
            recordsByModel: [:]
        )
        let root = temporaryDirectory("prior-schema")
        defer { try? FileManager.default.removeItem(at: root) }
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: prior)
        let artifact = try MaruneBackupService().createBackup(
            snapshot: prior,
            purpose: .portableBackup,
            integrityReport: report,
            destinationParent: root,
            backupID: uuid(300)
        )
        #expect(throws: OperationalRecoveryError.unsupportedSchema) {
            _ = try MaruneBackupService().decodeAndValidatePackage(at: artifact.packageURL)
        }
    }

    private func seedV5Reality(owner: PlanningPersistenceOwner) async throws {
        let area = try await owner.createLifeAreaForAssignment(
            name: "Synthetic Area",
            symbolName: nil,
            at: now.addingTimeInterval(-1)
        )
        _ = try await owner.createRoutine(
            values: RoutineWriteValues(
                title: "Synthetic unknown-duration routine",
                notes: nil,
                paceState: .maintenance,
                normalMinutes: nil,
                reducedMinutes: nil,
                minimumMinutes: nil,
                targetOccurrencesPerWeek: 4,
                lifeAreaID: area.id,
                activityCategoryID: nil
            ),
            at: now
        )
        _ = try await owner.createRoutine(
            values: RoutineWriteValues(
                title: "Synthetic known-duration routine",
                notes: nil,
                paceState: .maintenance,
                normalMinutes: 60,
                reducedMinutes: 40,
                minimumMinutes: 20,
                targetOccurrencesPerWeek: 3,
                lifeAreaID: area.id,
                activityCategoryID: nil
            ),
            at: now.addingTimeInterval(1)
        )
        _ = try await owner.createRecurringTimePattern(
            values: RecurringTimePatternWriteValues(
                label: "Synthetic sleep",
                kind: .sleep,
                weekdays: RecurringWeekdaySet(bitmask: 0b1111111),
                timeShape: .fixed(startMinute: 60, durationMinutes: 420),
                treatment: .unavailable,
                activeStartDateKey: nil,
                activeEndDateKey: nil,
                travelBeforeMinutes: 0,
                travelAfterMinutes: 0,
                origin: .manual,
                provenance: nil
            ),
            at: now.addingTimeInterval(2)
        )
        _ = try await owner.createRecurringTimePattern(
            values: RecurringTimePatternWriteValues(
                label: "Synthetic class",
                kind: .fixedCommitment,
                weekdays: RecurringWeekdaySet(bitmask: (1 << 1) | (1 << 3)),
                timeShape: .fixed(startMinute: 14 * 60, durationMinutes: 180),
                treatment: .unavailable,
                activeStartDateKey: "2026-08-01",
                activeEndDateKey: "2026-12-31",
                travelBeforeMinutes: 40,
                travelAfterMinutes: 40,
                origin: .calendarConfirmed,
                provenance: RecurringTimePatternProvenance(
                    providerRaw: "synthetic-provider",
                    calendarIdentifier: "synthetic-calendar",
                    eventIdentifier: "synthetic-event"
                )
            ),
            at: now.addingTimeInterval(3)
        )
        _ = try await owner.createRecurringTimePattern(
            values: try mealValues(label: "Synthetic flexible meal"),
            at: now.addingTimeInterval(4)
        )
    }

    private func mealValues(label: String) throws -> RecurringTimePatternWriteValues {
        RecurringTimePatternWriteValues(
            label: label,
            kind: .meal,
            weekdays: try RecurringWeekdaySet(bitmask: 0b1111111),
            timeShape: .flexibleProtected(
                windowStartMinute: 18 * 60 + 30,
                windowLengthMinutes: 90,
                requiredProtectedMinutes: 60
            ),
            treatment: .protected,
            activeStartDateKey: nil,
            activeEndDateKey: nil,
            travelBeforeMinutes: 0,
            travelAfterMinutes: 0,
            origin: .calendarConfirmed,
            provenance: RecurringTimePatternProvenance(
                providerRaw: "synthetic-provider",
                calendarIdentifier: "synthetic-calendar",
                eventIdentifier: "synthetic-event"
            )
        )
    }

    private func replacingPatternPayload(
        _ snapshot: OperationalRealitySnapshot,
        _ mutate: (inout [String: ExactBackupValue]) -> Void
    ) -> OperationalRealitySnapshot {
        replacingFirstRecordPayload(snapshot, kind: .recurringTimePattern, mutate)
    }

    private func replacingFirstRecordPayload(
        _ snapshot: OperationalRealitySnapshot,
        kind: BackupModelKind,
        _ mutate: (inout [String: ExactBackupValue]) -> Void
    ) -> OperationalRealitySnapshot {
        var values = snapshot.recordsByModel
        var didReplace = false
        values[kind] = snapshot.records(kind).map { record in
            guard !didReplace else { return record }
            didReplace = true
            var payload = record.payload
            mutate(&payload)
            return OperationalBackupRecord(modelKind: kind, id: record.id!, payload: payload)
        }
        return OperationalRealitySnapshot(
            capturedAt: snapshot.capturedAt,
            sourceSchemaVersion: snapshot.sourceSchemaVersion,
            recordsByModel: values
        )
    }

    private func temporaryDirectory(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Marune-A2D-\(name)-\(UUID())", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func uuid(_ suffix: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", suffix))!
    }
}
