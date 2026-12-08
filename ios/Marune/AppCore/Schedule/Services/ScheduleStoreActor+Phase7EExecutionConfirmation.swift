import Foundation
import SwiftData

extension ScheduleStoreActor: ExecutionOutcomeConfirmationWriting {
    /// Revision/evidence comparison and execution mutation intentionally contain
    /// no suspension point. They share the same actor and ModelContext as
    /// schedule apply and confirmed-intent persistence.
    func confirmPhase7EExecutionOutcome(
        _ confirmation: ExecutionOutcomeConfirmation
    ) async throws -> ExecutionOutcomeConfirmationResult {
        do {
            var result: ExecutionOutcomeConfirmationResult?
            try operationalGate.withWriteAccess {
                try modelContext.transaction {
                    result = try phase7EValidateAndStage(confirmation)
                }
            }
            guard let result else {
                throw ExecutionOutcomeConfirmationError.atomicWriteFailed
            }
            return result
        } catch let error as ExecutionOutcomeConfirmationError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch let error as PlanningError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch let error as ExecutionServiceError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw ExecutionOutcomeConfirmationError.atomicWriteFailed
        }
    }

    private func phase7EValidateAndStage(
        _ confirmation: ExecutionOutcomeConfirmation
    ) throws -> ExecutionOutcomeConfirmationResult {
        let source = try phase6PlanningSnapshotSource(
            request: confirmation.revisionScope.readRequest
        )
        let snapshot = try PlanningSnapshotService.assemble(
            scope: confirmation.revisionScope,
            source: source
        )
        guard snapshot.revision == confirmation.basedOnRevision else {
            return .stale(currentRevision: snapshot.revision)
        }
        let observations = try PlanExecutionObserver().observe(
            snapshot: snapshot,
            asOf: confirmation.revisionScope.referenceNow
        )
        guard let observation = observations.observations.first(where: {
            $0.scheduledBlockID == confirmation.scheduledBlockID
        }) else {
            throw ExecutionOutcomeConfirmationError.targetObservationMissing(
                confirmation.scheduledBlockID
            )
        }
        guard ExecutionObservationFingerprintGenerator.make(observation: observation)
                == confirmation.observationFingerprint else {
            return .stale(currentRevision: snapshot.revision)
        }

        let block = try phase7EBlock(id: confirmation.scheduledBlockID)
        guard block.planState == .planned,
              block.kind != .appleFixed,
              block.approvalSource != .calendarImport,
              block.plannedStart == observation.plannedInterval.start,
              block.plannedEnd == observation.plannedInterval.end else {
            throw ExecutionOutcomeConfirmationError.sourceLifecycleChanged(block.id)
        }

        let record: ExecutionRecord
        var trustBefore: PlanningTrustExecutionOutcomeState?
        switch observation.executionEvidence {
        case .none:
            let current = try phase7ECurrentRecords(blockID: block.id)
            guard current.isEmpty else {
                return .correctionRequired(recordIDs: current.map(\.id).sorted(by: phase7EUUIDOrder))
            }
            record = try phase7ECreateManualRecord(
                block: block,
                confirmation: confirmation
            )

        case .observed(let evidence):
            let current = try phase7ECurrentRecords(blockID: block.id)
            guard current.count == 1,
                  current[0].id == evidence.recordID else {
                return .correctionRequired(
                    recordIDs: current.map(\.id).sorted(by: phase7EUUIDOrder)
                )
            }
            guard confirmation.outcome != .notDone,
                  !evidence.isOngoing,
                  current[0].source == .exactTimer,
                  current[0].executionState == .inProgress,
                  current[0].finalizedAt == nil else {
                return .correctionRequired(recordIDs: [current[0].id])
            }
            trustBefore = PlanningTrustExecutionOutcomeState(current[0])
            record = try phase7EFinalizeAuthoritativeTimer(
                current[0],
                confirmation: confirmation,
                observedDuration: observation.duration?.observed
            )

        case .explicitlyNotExecuted(let evidence):
            return .correctionRequired(recordIDs: [evidence.recordID])

        case .conflicting(let evidence):
            return .correctionRequired(
                recordIDs: evidence.recordIDs.sorted(by: phase7EUUIDOrder)
            )
        }

        let confirmationFingerprint = PlanningTrustCodec.semanticFingerprint([
            confirmation.scheduledBlockID.uuidString.lowercased(),
            confirmation.basedOnRevision.fingerprint,
            confirmation.observationFingerprint.rawValue,
            confirmation.outcome.rawValue,
            confirmation.confirmedDuration.map { String($0.minutes) } ?? "none",
        ])
        try insertTrustEvent(draft: executionOutcomeTrustDraft(
            operation: trustBefore == nil ? .finalize : .correct,
            originRaw: "explicitConfirmation",
            before: trustBefore,
            after: record,
            confirmationFingerprint: confirmationFingerprint,
            observationFingerprint: confirmation.observationFingerprint.rawValue,
            revisionBinding: try PlanningTrustRevisionBinding(
                scope: confirmation.revisionScope,
                before: snapshot.revision,
                after: try PlanningSnapshotService.assemble(
                    scope: confirmation.revisionScope,
                    source: phase6PlanningSnapshotSource(
                        request: confirmation.revisionScope.readRequest
                    )
                ).revision
            ),
            at: confirmation.confirmedAt
        ))

        try beforeSave?()

        let afterSource = try phase6PlanningSnapshotSource(
            request: confirmation.revisionScope.readRequest
        )
        let after = try PlanningSnapshotService.assemble(
            scope: confirmation.revisionScope,
            source: afterSource
        )
        let afterObservations = try PlanExecutionObserver().observe(
            snapshot: after,
            asOf: confirmation.revisionScope.referenceNow
        )
        guard after.revision != confirmation.basedOnRevision,
              let afterObservation = afterObservations.observations.first(where: {
                  $0.scheduledBlockID == confirmation.scheduledBlockID
              }),
              phase7ECompletionMatches(
                afterObservation.completion,
                expected: confirmation.outcome,
                recordID: record.id
              ) else {
            throw ExecutionOutcomeConfirmationError.observationPostconditionFailed
        }
        return .confirmed(
            record: try executionSnapshot(for: record),
            previousRevision: confirmation.basedOnRevision,
            newRevision: after.revision
        )
    }

    private func phase7ECreateManualRecord(
        block: ScheduledBlock,
        confirmation: ExecutionOutcomeConfirmation
    ) throws -> ExecutionRecord {
        let durationSeconds: Int
        switch confirmation.outcome {
        case .completed, .partial:
            guard let duration = confirmation.confirmedDuration,
                  duration.minutes > 0 else {
                throw ExecutionOutcomeConfirmationError.outcomeRequiresPositiveDuration
            }
            durationSeconds = duration.minutes * 60
        case .notDone:
            guard confirmation.confirmedDuration == nil else {
                throw ExecutionOutcomeConfirmationError.notDoneMustNotHaveDuration
            }
            durationSeconds = 0
        }
        let record = ExecutionRecord(
            executionState: confirmation.outcome.executionState,
            source: .manualDuration,
            scheduledBlockIDSnapshot: block.id,
            actualStart: nil,
            actualEnd: nil,
            actualDurationSeconds: durationSeconds,
            plannedPercentage: nil,
            titleSnapshot: block.title,
            originKind: block.kind,
            routineIDSnapshot: block.routineOccurrence?.routineIDSnapshot,
            projectStepIDSnapshot: block.semanticWorkItemID,
            lifeAreaIDSnapshot: block.semanticLifeArea?.id,
            categoryIDSnapshot: block.activityCategory?.id,
            plannedStartSnapshot: block.plannedStart,
            plannedEndSnapshot: block.plannedEnd,
            durationVariant: block.routineOccurrence?.durationVariant,
            finalizedAt: confirmation.confirmedAt,
            supersedesRecordID: try clearedExecutionID(forBlockID: block.id),
            scheduledBlock: block,
            createdAt: confirmation.confirmedAt
        )
        modelContext.insert(record)
        return record
    }

    private func phase7EFinalizeAuthoritativeTimer(
        _ record: ExecutionRecord,
        confirmation: ExecutionOutcomeConfirmation,
        observedDuration: PlanningDuration?
    ) throws -> ExecutionRecord {
        let sessions = (record.sessions ?? []).sorted {
            if $0.startedAt != $1.startedAt { return $0.startedAt < $1.startedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
        guard !sessions.isEmpty,
              sessions.allSatisfy({ $0.endedAt != nil && $0.durationSeconds >= 0 }),
              let first = sessions.map(\.startedAt).min(),
              let last = sessions.compactMap(\.endedAt).max() else {
            return try phase7EUnsupportedTimer(record)
        }
        let totalSeconds = sessions.reduce(0) { $0 + $1.durationSeconds }
        guard totalSeconds > 0,
              let authoritative = observedDuration else {
            return try phase7EUnsupportedTimer(record)
        }
        if let supplied = confirmation.confirmedDuration,
           supplied != authoritative {
            throw ExecutionOutcomeConfirmationError.authoritativeDurationMismatch
        }
        record.executionState = confirmation.outcome.executionState
        record.actualStart = first
        record.actualEnd = last
        record.actualDurationSeconds = totalSeconds
        record.finalizedAt = confirmation.confirmedAt
        record.updatedAt = confirmation.confirmedAt
        return record
    }

    private func phase7EUnsupportedTimer(
        _ record: ExecutionRecord
    ) throws -> ExecutionRecord {
        throw ExecutionOutcomeConfirmationError.unsupportedExecutionSource(record.source)
    }

    private func phase7EBlock(id: UUID) throws -> ScheduledBlock {
        var descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 2
        let values = try modelContext.fetch(descriptor)
        guard values.count == 1, let value = values.first else {
            throw ExecutionOutcomeConfirmationError.sourceLifecycleChanged(id)
        }
        return value
    }

    private func phase7ECurrentRecords(blockID: UUID) throws -> [ExecutionRecord] {
        let descriptor = FetchDescriptor<ExecutionRecord>(
            predicate: #Predicate {
                $0.scheduledBlockIDSnapshot == blockID && $0.voidedAt == nil
            }
        )
        return try modelContext.fetch(descriptor).sorted {
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return phase7EUUIDOrder($0.id, $1.id)
        }
    }

    private func phase7ECompletionMatches(
        _ completion: CompletionEvidence,
        expected: ConfirmedExecutionOutcome,
        recordID: UUID
    ) -> Bool {
        switch (completion, expected) {
        case (.explicitlyCompleted(let id), .completed),
             (.explicitlyPartial(let id), .partial),
             (.explicitlyNotExecuted(let id), .notDone):
            id == recordID
        default:
            false
        }
    }

    private func phase7EUUIDOrder(_ lhs: UUID, _ rhs: UUID) -> Bool {
        lhs.uuidString < rhs.uuidString
    }
}
