import Foundation
import Testing
@testable import Marune

@Suite("Routine period override intent contract")
struct RoutinePeriodOverrideGateIntentTests {
    private let routineID = UUID(uuidString: "00000000-0000-0000-0000-00000000a101")!
    private let projectID = UUID(uuidString: "00000000-0000-0000-0000-00000000a102")!
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test("A bounded Routine rest target accepts desired zero without a minimum")
    func boundedDesiredZero() throws {
        let value = try intent(
            target: .desired(.occurrences(.zero)),
            scope: boundedScope()
        )

        #expect(value.policy.allocationTarget.minimum == nil)
        #expect(value.policy.allocationTarget.desired == .occurrences(.zero))
    }

    @Test("A bounded Routine quantity accepts positive desired-only and explicit-band shapes")
    func boundedPositiveShapes() throws {
        let desired = try intent(
            target: .desired(try .occurrences(2)),
            scope: boundedScope()
        )
        let band = try intent(
            target: .band(try AllocationTargetBand(
                minimum: .occurrences(.zero),
                desired: .occurrences(try PlanningOccurrenceCount(3))
            )),
            scope: boundedScope()
        )

        #expect(desired.policy.allocationTarget.minimum == nil)
        #expect(band.policy.allocationTarget.minimum == .occurrences(.zero))
        #expect(band.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(3)
        ))
    }

    @Test("A positive persistent Routine quantity remains valid")
    func positivePersistentQuantity() throws {
        let desired = try intent(target: .desired(try .occurrences(1)))
        let band = try intent(target: .band(try AllocationTargetBand(
            minimum: .occurrences(.zero),
            desired: .occurrences(try PlanningOccurrenceCount(4))
        )))

        #expect(desired.scope == .persistent)
        #expect(band.policy.allocationTarget.minimum == .occurrences(.zero))
    }

    @Test("Persistent Routine quantity cannot encode a zero desired target")
    func persistentZeroRejected() throws {
        #expect(throws: PlanningError.invalidRequest) {
            _ = try intent(target: .desired(.occurrences(.zero)))
        }
        #expect(throws: PlanningError.invalidRequest) {
            _ = try intent(target: .band(try AllocationTargetBand(
                minimum: .occurrences(.zero),
                desired: .occurrences(.zero)
            )))
        }
    }

    @Test("Desired zero is rejected outside the exact bounded Routine occurrence shape")
    func desiredZeroIsExclusiveToBoundedRoutineOccurrences() throws {
        #expect(throws: PlanningError.invalidRequest) {
            _ = try ConfirmedCommitmentIntent(
                commitmentSource: .project(projectID: projectID),
                policy: CommitmentPolicy(
                    strength: .intended,
                    role: .focus,
                    horizon: .weekly,
                    allocationTarget: .desired(.occurrences(.zero))
                ),
                intentSource: .horizonOverride,
                scope: boundedScope()
            )
        }
        #expect(throws: PlanningError.invalidRequest) {
            _ = try ConfirmedCommitmentIntent(
                commitmentSource: .project(projectID: projectID),
                policy: CommitmentPolicy(
                    strength: .intended,
                    role: .maintain,
                    horizon: .weekly,
                    allocationTarget: .desired(.duration(.zero))
                ),
                intentSource: .explicitPersistent,
                scope: .persistent
            )
        }
        #expect(throws: PlanningError.invalidRequest) {
            _ = try ConfirmedCommitmentIntent(
                commitmentSource: .explicit(sourceID: projectID),
                policy: CommitmentPolicy(
                    strength: .optional,
                    role: .focus,
                    horizon: .daily,
                    allocationTarget: .band(try AllocationTargetBand(
                        minimum: .duration(.zero),
                        desired: .duration(.zero)
                    ))
                ),
                intentSource: .explicitPersistent,
                scope: .persistent
            )
        }
    }

    @Test("Quantity-only semantics reject targetless, duration, nonweekly, and non-Routine shapes")
    func invalidQuantityOnlyShapes() throws {
        #expect(throws: PlanningError.invalidRequest) {
            _ = try intent(target: .none, scope: boundedScope())
        }
        #expect(throws: PlanningError.invalidRequest) {
            _ = try intent(
                target: .desired(.duration(try PlanningDuration(minutes: 30))),
                scope: boundedScope()
            )
        }
        #expect(throws: PlanningError.invalidRequest) {
            _ = try intent(
                horizon: .daily,
                target: .desired(try .occurrences(2)),
                scope: boundedScope()
            )
        }
        #expect(throws: PlanningError.invalidRequest) {
            _ = try ConfirmedCommitmentIntent(
                commitmentSource: .project(projectID: projectID),
                policy: CommitmentPolicy(
                    strength: .intended,
                    role: .unspecified,
                    horizon: .weekly,
                    allocationTarget: .desired(try .occurrences(2))
                ),
                intentSource: .horizonOverride,
                scope: boundedScope()
            )
        }
    }

    @Test("Bounded scope rejects non-finite endpoints")
    func nonFiniteScopeRejected() throws {
        let scope = CommitmentIntentScope.horizonOverride(DateInterval(
            start: start,
            duration: .infinity
        ))
        #expect(throws: PlanningError.invalidSnapshotHorizon) {
            _ = try intent(
                target: .desired(try .occurrences(2)),
                scope: scope
            )
        }
    }

    @Test("Operational integrity accepts a valid bounded zero record")
    func integrityAcceptsBoundedZero() throws {
        let record = rawRecord(
            scope: .bounded(start: start, end: start.addingTimeInterval(604_800)),
            desired: 0
        )
        let snapshot = OperationalRealitySnapshot(
            capturedAt: start.addingTimeInterval(3_600),
            recordsByModel: [.confirmedPlanningIntent: [record]]
        )

        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot).level == .healthy)
    }

    @Test("Operational integrity rejects a zero persistent record and an independently invalid unit")
    func integrityRejectsInvalidFlatRecords() throws {
        let persistentZero = rawRecord(scope: .persistent, desired: 0)
        let boundedPositive = rawRecord(
            scope: .bounded(start: start, end: start.addingTimeInterval(604_800)),
            desired: 2
        )
        var malformedPayload = boundedPositive.payload
        malformedPayload["targetUnitRaw"] = .string("minutes")
        let malformed = OperationalBackupRecord(
            modelKind: .confirmedPlanningIntent,
            id: UUID(uuidString: "00000000-0000-0000-0000-00000000a104")!,
            payload: malformedPayload
        )

        for record in [persistentZero, malformed] {
            let report = try OperationalIntegrityEvaluator().evaluate(snapshot:
                OperationalRealitySnapshot(
                    capturedAt: start,
                    recordsByModel: [.confirmedPlanningIntent: [record]]
                )
            )
            #expect(report.level == .blocking)
            #expect(report.issues.contains { $0.code == "invalid-confirmed-intent" })
        }
    }

    @Test("Operational integrity rejects absent or wrongly typed optional fields")
    func integrityRequiresExplicitOptionalFieldShape() throws {
        let valid = rawDirectionRecord()
        let validReport = try OperationalIntegrityEvaluator().evaluate(snapshot:
            OperationalRealitySnapshot(
                capturedAt: start,
                recordsByModel: [.confirmedPlanningIntent: [valid]]
            )
        )
        #expect(validReport.level == .healthy)
        let base = valid.payload
        let optionalFields = [
            "effectiveStart",
            "effectiveEnd",
            "targetUnitRaw",
            "minimumValue",
            "desiredValue",
            "targetUntil",
        ]

        for field in optionalFields {
            var missing = base
            missing.removeValue(forKey: field)
            try expectInvalidIntent(payload: missing, idSuffix: "missing-\(field)")

            var wrongType = base
            wrongType[field] = field == "targetUnitRaw" ? .integer("1") : .string("wrong-type")
            try expectInvalidIntent(payload: wrongType, idSuffix: "wrong-\(field)")
        }
    }

    @Test("Operational integrity rejects reversed bounded scope without crashing")
    func integrityRejectsReversedScope() throws {
        var payload = rawRecord(
            scope: .bounded(start: start, end: start.addingTimeInterval(604_800)),
            desired: 0
        ).payload
        payload["effectiveStart"] = .date(start.addingTimeInterval(604_800))
        payload["effectiveEnd"] = .date(start)

        try expectInvalidIntent(payload: payload, idSuffix: "reversed-bounded-scope")
    }

    @Test("Operational integrity rejects invalid raw source, role, horizon, and origin")
    func integrityRejectsInvalidRawEnums() throws {
        let base = rawRecord(
            scope: .bounded(start: start, end: start.addingTimeInterval(604_800)),
            desired: 2
        ).payload
        for (field, raw) in [
            ("sourceKindRaw", "calendar"),
            ("roleRaw", "rest"),
            ("targetHorizonRaw", "monthly"),
            ("confirmationOriginRaw", "automatic"),
        ] {
            var payload = base
            payload[field] = .string(raw)
            try expectInvalidIntent(payload: payload, idSuffix: field)
        }
    }

    @Test("The pure flat-record decoder preserves an explicit zero minimum")
    func flatRecordDecoderPreservesMinimum() throws {
        let record = ConfirmedPlanningIntentRecord(
            sourceKindRaw: ConfirmedPlanningIntentSourceKind.routine.rawValue,
            sourceStableID: routineID,
            scopeRaw: ConfirmedPlanningIntentScopeKind.boundedOverride.rawValue,
            effectiveStart: start,
            effectiveEnd: start.addingTimeInterval(604_800),
            strengthRaw: CommitmentStrength.intended.rawValue,
            roleRaw: CommitmentRole.unspecified.rawValue,
            targetModeRaw: ConfirmedPlanningIntentTargetMode.band.rawValue,
            targetUnitRaw: ConfirmedPlanningIntentTargetUnit.occurrences.rawValue,
            minimumValue: 0,
            desiredValue: 2,
            targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue,
            targetUntil: nil,
            confirmationOriginRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue
        )

        let decoded = try ConfirmedPlanningIntentRecordDecoder().decode(record)

        #expect(decoded.policy.allocationTarget.minimum == .occurrences(.zero))
        #expect(decoded.policy.allocationTarget.desired == .occurrences(
            try PlanningOccurrenceCount(2)
        ))
    }

    @Test("The pure flat-record decoder rejects mismatched optional scope fields")
    func flatRecordDecoderRejectsMismatchedScope() throws {
        let record = ConfirmedPlanningIntentRecord(
            sourceKindRaw: ConfirmedPlanningIntentSourceKind.routine.rawValue,
            sourceStableID: routineID,
            scopeRaw: ConfirmedPlanningIntentScopeKind.persistent.rawValue,
            effectiveStart: start,
            effectiveEnd: nil,
            strengthRaw: CommitmentStrength.intended.rawValue,
            roleRaw: CommitmentRole.unspecified.rawValue,
            targetModeRaw: ConfirmedPlanningIntentTargetMode.desired.rawValue,
            targetUnitRaw: ConfirmedPlanningIntentTargetUnit.occurrences.rawValue,
            minimumValue: nil,
            desiredValue: 2,
            targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue,
            targetUntil: nil,
            confirmationOriginRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue
        )

        #expect(throws: ConfirmedPlanningIntentRecordDecodingError.self) {
            _ = try ConfirmedPlanningIntentRecordDecoder().decode(record)
        }
    }

    @Test("The pure flat-record decoder rejects reversed bounded scope without trapping")
    func flatRecordDecoderRejectsReversedScope() throws {
        let record = ConfirmedPlanningIntentRecord(
            sourceKindRaw: ConfirmedPlanningIntentSourceKind.routine.rawValue,
            sourceStableID: routineID,
            scopeRaw: ConfirmedPlanningIntentScopeKind.boundedOverride.rawValue,
            effectiveStart: start.addingTimeInterval(604_800),
            effectiveEnd: start,
            strengthRaw: CommitmentStrength.intended.rawValue,
            roleRaw: CommitmentRole.unspecified.rawValue,
            targetModeRaw: ConfirmedPlanningIntentTargetMode.desired.rawValue,
            targetUnitRaw: ConfirmedPlanningIntentTargetUnit.occurrences.rawValue,
            minimumValue: nil,
            desiredValue: 0,
            targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue,
            targetUntil: nil,
            confirmationOriginRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue
        )

        #expect(throws: ConfirmedPlanningIntentRecordDecodingError.invalidRecord) {
            _ = try ConfirmedPlanningIntentRecordDecoder().decode(record)
        }
    }

    private func intent(
        horizon: CommitmentHorizon = .weekly,
        target: AllocationTargetIntent,
        scope: CommitmentIntentScope = .persistent
    ) throws -> ConfirmedCommitmentIntent {
        try ConfirmedCommitmentIntent(
            commitmentSource: .routine(routineID: routineID),
            policy: CommitmentPolicy(
                strength: .intended,
                role: .unspecified,
                horizon: horizon,
                allocationTarget: target
            ),
            intentSource: scope == .persistent ? .explicitPersistent : .horizonOverride,
            scope: scope
        )
    }

    private func boundedScope() -> CommitmentIntentScope {
        .horizonOverride(DateInterval(
            start: start,
            end: start.addingTimeInterval(604_800)
        ))
    }

    private func rawRecord(
        scope: PlanningIntentScopeKey,
        desired: Int
    ) -> OperationalBackupRecord {
        let scopeRaw: String
        let effectiveStart: ExactBackupValue
        let effectiveEnd: ExactBackupValue
        switch scope {
        case .persistent:
            scopeRaw = ConfirmedPlanningIntentScopeKind.persistent.rawValue
            effectiveStart = .null
            effectiveEnd = .null
        case .bounded(let start, let end):
            scopeRaw = ConfirmedPlanningIntentScopeKind.boundedOverride.rawValue
            effectiveStart = .date(start)
            effectiveEnd = .date(end)
        }
        return OperationalBackupRecord(
            modelKind: .confirmedPlanningIntent,
            id: UUID(uuidString: "00000000-0000-0000-0000-00000000a103")!,
            payload: [
                "sourceKindRaw": .string(ConfirmedPlanningIntentSourceKind.routine.rawValue),
                "sourceStableID": .uuid(routineID),
                "scopeRaw": .string(scopeRaw),
                "effectiveStart": effectiveStart,
                "effectiveEnd": effectiveEnd,
                "strengthRaw": .string(CommitmentStrength.intended.rawValue),
                "roleRaw": .string(CommitmentRole.unspecified.rawValue),
                "targetModeRaw": .string(ConfirmedPlanningIntentTargetMode.desired.rawValue),
                "targetUnitRaw": .string(ConfirmedPlanningIntentTargetUnit.occurrences.rawValue),
                "minimumValue": .null,
                "desiredValue": .int(desired),
                "targetHorizonRaw": .string(ConfirmedPlanningIntentTargetHorizon.weekly.rawValue),
                "targetUntil": .null,
                "confirmationOriginRaw": .string(ConfirmedPlanningIntentOrigin.structuredUI.rawValue),
            ]
        )
    }

    private func rawDirectionRecord() -> OperationalBackupRecord {
        OperationalBackupRecord(
            modelKind: .confirmedPlanningIntent,
            id: UUID(uuidString: "00000000-0000-0000-0000-00000000a105")!,
            payload: [
                "sourceKindRaw": .string(ConfirmedPlanningIntentSourceKind.routine.rawValue),
                "sourceStableID": .uuid(routineID),
                "scopeRaw": .string(ConfirmedPlanningIntentScopeKind.persistent.rawValue),
                "effectiveStart": .null,
                "effectiveEnd": .null,
                "strengthRaw": .string(CommitmentStrength.intended.rawValue),
                "roleRaw": .string(CommitmentRole.focus.rawValue),
                "targetModeRaw": .string(ConfirmedPlanningIntentTargetMode.none.rawValue),
                "targetUnitRaw": .null,
                "minimumValue": .null,
                "desiredValue": .null,
                "targetHorizonRaw": .string(ConfirmedPlanningIntentTargetHorizon.weekly.rawValue),
                "targetUntil": .null,
                "confirmationOriginRaw": .string(ConfirmedPlanningIntentOrigin.structuredUI.rawValue),
            ]
        )
    }

    private func expectInvalidIntent(
        payload: [String: ExactBackupValue],
        idSuffix: String
    ) throws {
        let id = UUID(uuidString: "00000000-0000-0000-0000-00000000a106")!
        let record = OperationalBackupRecord(
            modelKind: .confirmedPlanningIntent,
            id: id,
            payload: payload
        )
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot:
            OperationalRealitySnapshot(
                capturedAt: start,
                recordsByModel: [.confirmedPlanningIntent: [record]]
            )
        )
        #expect(
            report.issues.contains {
                $0.code == "invalid-confirmed-intent" && $0.stableID == id.uuidString.lowercased()
            },
            Comment(rawValue: idSuffix)
        )
    }
}
