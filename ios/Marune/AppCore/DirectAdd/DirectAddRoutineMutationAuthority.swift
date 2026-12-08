import Foundation
import SwiftData

extension ScheduleStoreActor {
    func createDirectRoutine(
        values: RoutineWriteValues,
        minimumOccurrencesPerWeek: Int?,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        guard (1...7).contains(values.targetOccurrencesPerWeek) else {
            throw DomainValidationError.routineTargetOccurrencesOutOfRange(
                values.targetOccurrencesPerWeek
            )
        }
        let relationships = try planningRoutineRelationships(values)
        let title = try planningRoutineTitle(values.title)
        let intentTarget = try directRoutineTarget(
            desired: values.targetOccurrencesPerWeek,
            minimum: minimumOccurrencesPerWeek
        )
        let trustBaseline = try planningTrustSourceBaseline()
        let active = try planningRoutines(scope: .activeOnly)
            .filter { $0.paceState == values.paceState }
        let trimmedNotes = values.notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        let routine = Routine(
            title: title,
            notes: trimmedNotes?.isEmpty == true ? nil : trimmedNotes,
            paceState: values.paceState,
            normalMinutes: values.normalMinutes,
            reducedMinutes: values.reducedMinutes,
            minimumMinutes: values.minimumMinutes,
            targetOccurrencesPerWeek: values.targetOccurrencesPerWeek,
            sortOrder: (active.map(\.sortOrder).max() ?? -1) + 1,
            lifeArea: relationships.lifeArea,
            activityCategory: relationships.category,
            projectID: relationships.projectID,
            createdAt: date
        )

        do {
            try operationalGate.withWriteAccess {
                try modelContext.transaction {
                    modelContext.insert(routine)

                    let prepared: Phase7PreparedMutation?
                    if let intentTarget {
                        let validated = try ValidatedConfirmedIntent(
                            intent: ConfirmedCommitmentIntent(
                                commitmentSource: .routine(routineID: routine.id),
                                policy: CommitmentPolicy(
                                    strength: .intended,
                                    role: .unspecified,
                                    horizon: .weekly,
                                    allocationTarget: intentTarget
                                ),
                                intentSource: .explicitPersistent,
                                scope: .persistent
                            ),
                            confirmationOrigin: .structuredUI,
                            confirmedAt: date
                        )
                        prepared = try phase7PrepareMutation(.upsert(validated))
                    } else {
                        prepared = nil
                    }

                    let intentTrust: PlanningTrustIntentMutation?
                    if let prepared {
                        intentTrust = try phase8IntentMutation(prepared)
                    } else {
                        intentTrust = nil
                    }
                    if let prepared {
                        try phase7Stage(prepared)
                    }
                    try directRoutineInsertTrust(
                        baseline: trustBaseline,
                        intentMutation: intentTrust,
                        routineID: routine.id,
                        occurredAt: date
                    )
                    try beforeSave?()
                }
            }
        } catch let error as TargetValidationError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch let error as DomainValidationError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch let error as PlanningError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw DirectAddMutationError.persistenceFailure
        }

        return PlanningWriteReceipt(id: routine.id, updatedAt: routine.updatedAt)
    }

    private func directRoutineTarget(
        desired: Int,
        minimum: Int?
    ) throws -> AllocationTargetIntent? {
        guard let minimum else { return nil }
        return .band(try AllocationTargetBand(
            minimum: .occurrences(minimum),
            desired: .occurrences(desired)
        ))
    }

    private func directRoutineInsertTrust(
        baseline: PlanningTrustSourceBaseline,
        intentMutation: PlanningTrustIntentMutation?,
        routineID: UUID,
        occurredAt date: Date
    ) throws {
        let after = try planningTrustSourceBaseline()
        let sourceMutations = PlanningTrustBuilder.sourceMutations(
            before: baseline,
            after: after
        )
        if !sourceMutations.isEmpty {
            try insertTrustEvent(draft: PlanningTrustEventDraft(
                payload: .planningSource(PlanningTrustPlanningSourcePayload(
                    mutations: sourceMutations
                )),
                consentBoundary: .manualPlanningSourceEdit,
                occurredAt: date,
                correlationKind: .planningSource,
                correlationID: routineID.uuidString
            ))
        }
        if let intentMutation {
            let fingerprint = PlanningTrustCodec.semanticFingerprint(
                [String(reflecting: intentMutation)]
            )
            try insertTrustEvent(draft: PlanningTrustEventDraft(
                payload: .intentBatch(PlanningTrustIntentBatchPayload(
                    originRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue,
                    batchFingerprint: fingerprint,
                    mutations: [intentMutation]
                )),
                consentBoundary: .intentConfirmation,
                occurredAt: date,
                correlationKind: .intentBatch,
                correlationID: fingerprint
            ))
        }
    }
}
