import Foundation
import SwiftData

extension ScheduleStoreActor: DurationCalibrationWriting {
    func applyPhase7FDurationCalibration(
        suggestion: DurationCalibrationSuggestion,
        approval: DurationCalibrationApproval
    ) async throws -> DurationCalibrationApplyResult {
        do {
            var result: DurationCalibrationApplyResult?
            try operationalGate.withWriteAccess {
                try modelContext.transaction {
                    result = try phase7FValidateAndStageCalibration(
                        suggestion: suggestion,
                        approval: approval
                    )
                }
            }
            guard let result else { throw DurationCalibrationApplyError.atomicWriteFailure }
            return result
        } catch let error as DurationCalibrationApplyError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw DurationCalibrationApplyError.atomicWriteFailure
        }
    }

    private func phase7FValidateAndStageCalibration(
        suggestion: DurationCalibrationSuggestion,
        approval: DurationCalibrationApproval
    ) throws -> DurationCalibrationApplyResult {
        guard approval.suggestionID == suggestion.id,
              approval.source == suggestion.source,
              approval.currentDuration == suggestion.currentDuration,
              approval.suggestedDuration == suggestion.suggestedDuration,
              approval.reviewRevision == suggestion.reviewRevision,
              approval.basedOnPlanningRevision == suggestion.basedOnPlanningRevision,
              approval.evidenceFingerprint == suggestion.evidenceFingerprint,
              approval.sourceValueFingerprint == suggestion.sourceValueFingerprint else {
            throw DurationCalibrationApplyError.approvalMismatch
        }
        guard suggestion.currentDuration != suggestion.suggestedDuration else {
            return .unchanged(currentRevision: suggestion.basedOnPlanningRevision)
        }
        let request = Phase7FReviewReadRequest(
            period: suggestion.reviewPeriod,
            periodSelection: suggestion.periodSelection,
            asOf: suggestion.generatedAsOf,
            planningRevisionScope: suggestion.planningRevisionScope,
            entityLimit: suggestion.planningRevisionScope.entityLimit
        )
        let reality = try phase7FReviewReality(request: request)
        guard reality.planningSnapshot.revision == suggestion.basedOnPlanningRevision else {
            return .stale(currentRevision: reality.planningSnapshot.revision)
        }
        let currentReview = try ReviewSnapshotBuilder().build(
            reality: reality,
            selection: suggestion.periodSelection,
            period: suggestion.reviewPeriod,
            asOf: suggestion.generatedAsOf
        )
        guard currentReview.reviewRevision == suggestion.reviewRevision else {
            return .stale(currentRevision: reality.planningSnapshot.revision)
        }
        guard let currentSuggestion = currentReview.calibrationSuggestions.first(where: {
            $0.id == suggestion.id
        }),
              currentSuggestion.evidenceFingerprint == suggestion.evidenceFingerprint,
              currentSuggestion.sourceValueFingerprint == suggestion.sourceValueFingerprint,
              currentSuggestion.currentDuration == suggestion.currentDuration,
              currentSuggestion.suggestedDuration == suggestion.suggestedDuration else {
            return .stale(currentRevision: reality.planningSnapshot.revision)
        }

        switch suggestion.source {
        case .projectStep(let id):
            let step = try phase7FProjectStep(id: id)
            guard step.estimatedMinutes == suggestion.currentDuration.minutes,
                  step.status.isRemaining,
                  let project = step.project,
                  project.archivedAt == nil,
                  project.status == .active,
                  project.paceState != .dormant else {
                throw DurationCalibrationApplyError.sourceNoLongerEligible
            }
            step.estimatedMinutes = suggestion.suggestedDuration.minutes
            step.updatedAt = approval.approvedAt

        case .routine(let id):
            let routine = try phase7FRoutine(id: id)
            guard routine.normalMinutes == suggestion.currentDuration.minutes,
                  routine.archivedAt == nil,
                  routine.paceState != .dormant,
                  try !planningRoutineRestsWithProject(routine) else {
                throw DurationCalibrationApplyError.sourceNoLongerEligible
            }
            routine.normalMinutes = suggestion.suggestedDuration.minutes
            // A shorter length lowers the stored reduced and minimum lengths, which planning no
            // longer reads, just enough to keep their order, so the save never fails because of
            // them (2026-11-22).
            let shorter = RoutineWriteValues.storedShorterLengths(
                normal: suggestion.suggestedDuration.minutes,
                reduced: routine.reducedMinutes,
                minimum: routine.minimumMinutes
            )
            routine.reducedMinutes = shorter.reduced
            routine.minimumMinutes = shorter.minimum
            routine.updatedAt = approval.approvedAt
        case .workItem(let id):
            let workItem = try phase7FWorkItem(id: id)
            guard workItem.estimatedMinutes == suggestion.currentDuration.minutes,
                  workItem.status.isRemaining,
                  workItem.effectiveLifeArea?.archivedAt == nil else {
                throw DurationCalibrationApplyError.sourceNoLongerEligible
            }
            workItem.estimatedMinutes = suggestion.suggestedDuration.minutes
            workItem.updatedAt = approval.approvedAt
        }

        try beforeSave?()
        let afterSource = try phase6PlanningSnapshotSource(
            request: suggestion.planningRevisionScope.readRequest
        )
        let after = try PlanningSnapshotService.assemble(
            scope: suggestion.planningRevisionScope,
            source: afterSource
        )
        guard after.revision != suggestion.basedOnPlanningRevision,
              try phase7FCurrentDuration(for: suggestion.source)
                == suggestion.suggestedDuration.minutes else {
            throw DurationCalibrationApplyError.postconditionFailure
        }
        let trustSource: PlanningTrustSourceIdentity
        switch suggestion.source {
        case .projectStep(let id):
            trustSource = PlanningTrustSourceIdentity(kind: .projectStep, id: id)
        case .workItem(let id):
            trustSource = PlanningTrustSourceIdentity(kind: .workItem, id: id)
        case .routine(let id):
            trustSource = PlanningTrustSourceIdentity(kind: .routine, id: id)
        }
        try insertTrustEvent(draft: PlanningTrustEventDraft(
            payload: .durationCalibration(PlanningTrustDurationCalibrationPayload(
                source: trustSource,
                oldMinutes: suggestion.currentDuration.minutes,
                newMinutes: suggestion.suggestedDuration.minutes,
                suggestionID: suggestion.id.rawValue,
                reviewRevision: suggestion.reviewRevision.rawValue,
                evidenceFingerprint: suggestion.evidenceFingerprint.rawValue,
                sourceValueFingerprint: suggestion.sourceValueFingerprint.rawValue,
                evidenceCount: suggestion.evidenceCount,
                medianMinutes: suggestion.observedMedian.minutes,
                confidenceRaw: suggestion.confidence.rawValue
            )),
            consentBoundary: .durationCalibration,
            occurredAt: approval.approvedAt,
            revisionBinding: try PlanningTrustRevisionBinding(
                scope: suggestion.planningRevisionScope,
                before: suggestion.basedOnPlanningRevision,
                after: after.revision
            ),
            correlationKind: .calibrationSuggestion,
            correlationID: suggestion.id.rawValue
        ))
        return .applied(
            previousRevision: suggestion.basedOnPlanningRevision,
            newRevision: after.revision
        )
    }

    private func phase7FProjectStep(id: UUID) throws -> ProjectStep {
        var descriptor = FetchDescriptor<ProjectStep>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 2
        let values = try modelContext.fetch(descriptor)
        guard values.count == 1, let value = values.first else {
            throw DurationCalibrationApplyError.sourceNoLongerEligible
        }
        return value
    }

    private func phase7FWorkItem(id: UUID) throws -> WorkItem {
        var descriptor = FetchDescriptor<WorkItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 2
        let values = try modelContext.fetch(descriptor)
        guard values.count == 1, let value = values.first else {
            throw DurationCalibrationApplyError.sourceNoLongerEligible
        }
        return value
    }

    private func phase7FRoutine(id: UUID) throws -> Routine {
        var descriptor = FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 2
        let values = try modelContext.fetch(descriptor)
        guard values.count == 1, let value = values.first else {
            throw DurationCalibrationApplyError.sourceNoLongerEligible
        }
        return value
    }

    private func phase7FCurrentDuration(
        for source: DurationCalibrationSource
    ) throws -> Int {
        switch source {
        case .projectStep(let id):
            guard let minutes = try phase7FProjectStep(id: id).estimatedMinutes else {
                throw DurationCalibrationApplyError.sourceNoLongerEligible
            }
            return minutes
        case .routine(let id):
            guard let minutes = try phase7FRoutine(id: id).normalMinutes else {
                throw DurationCalibrationApplyError.sourceNoLongerEligible
            }
            return minutes
        case .workItem(let id):
            guard let minutes = try phase7FWorkItem(id: id).estimatedMinutes else {
                throw DurationCalibrationApplyError.sourceNoLongerEligible
            }
            return minutes
        }
    }
}
