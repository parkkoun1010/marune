import Foundation
import SwiftData

extension ScheduleStoreActor: Phase6PlanningAtomicWriting {
    /// The body intentionally contains no `await`. Revision comparison,
    /// mutation, projected postcondition verification, and transaction commit
    /// remain one actor-isolated non-reentrant critical sequence.
    func applyPhase6PlanningMutationPlan(
        _ plan: Phase6PlanningMutationPlan
    ) async throws -> PlanningApplySuccess {
        do {
            var success: PlanningApplySuccess?
            try operationalGate.withWriteAccess {
                try modelContext.transaction {
                    success = try phase6ValidateAndStage(plan)
                    guard let success else { throw PlanningApplyError.atomicWriteFailed }
                    let binding = try PlanningTrustRevisionBinding(
                        scope: plan.revisionScope,
                        before: plan.expectedPersistenceRevision,
                        after: success.newRevision
                    )
                    try insertTrustEvent(draft: PlanningTrustEventDraft(
                        payload: .scheduleProposal(
                            try PlanningTrustBuilder.phase6ProposalPayload(
                                plan: plan,
                                createdBlocks: try success.createdBlockIDs.map(phase6Block),
                                movedBlocks: Dictionary(uniqueKeysWithValues:
                                    try success.movedBlockIDs.map { id in
                                        (id, try phase6Block(id: id))
                                    }
                                )
                            )
                        ),
                        consentBoundary: .scheduleApproval,
                        occurredAt: plan.approvedAt,
                        revisionBinding: binding,
                        correlationKind: .proposal,
                        correlationID: plan.proposalID.rawValue
                    ))
                    try beforeSave?()
                }
            }
            guard let success else { throw PlanningApplyError.atomicWriteFailed }
            return success
        } catch let error as PlanningApplyError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw PlanningApplyError.atomicWriteFailed
        }
    }

    private func phase6ValidateAndStage(
        _ plan: Phase6PlanningMutationPlan
    ) throws -> PlanningApplySuccess {
        let applyTime = currentTimeProvider()
        if let request = plan.revisionScope.workItemRequest {
            guard let requestFeasibilityValidUntil = plan.requestFeasibilityValidUntil,
                  requestFeasibilityValidUntil > applyTime,
                  WorkItemPlanningRequestContract.accepts(
                creates: plan.creates,
                moves: plan.moves,
                cancellations: plan.cancellations,
                request: request
            ), plan.creates.allSatisfy({ $0.interval.start > applyTime }) else {
                throw PlanningApplyError.proposalRejected([
                    .workItemRequestContractViolation(
                        WorkItemPlanningRequestContract.targetID(request)
                    ),
                ])
            }
        }
        let beforeSource = try phase6PlanningSnapshotSource(
            request: plan.revisionScope.readRequest
        )
        let beforeSnapshot = try PlanningSnapshotService.assemble(
            scope: plan.revisionScope,
            source: beforeSource
        )
        guard beforeSnapshot.revision == plan.expectedPersistenceRevision else {
            throw PlanningApplyError.staleProposal(
                proposal: plan.expectedPersistenceRevision,
                current: beforeSnapshot.revision
            )
        }

        let movedIDs = Set(plan.moves.map(\.blockID))
        let cancellationIDs = Set(plan.cancellations.map(\.blockID))
        guard cancellationIDs.count == plan.cancellations.count,
              movedIDs.isDisjoint(with: cancellationIDs) else {
            throw PlanningApplyError.proposalIntegrityMismatch
        }

        let resources: ResourceModel
        if plan.cancellations.isEmpty {
            resources = try ResourceModelBuilder().build(from: beforeSnapshot)
        } else {
            let cancellation = try phase6CancellationReadModel(
                snapshot: beforeSnapshot,
                scope: plan.revisionScope
            )
            do {
                for mutation in plan.cancellations {
                    guard Self.phase6IsCurrentBoundedOverride(
                        mutation.approved.overrideIdentity,
                        at: applyTime
                    ) else {
                        throw ProposalCancellationError.ineligibleBlock(
                            mutation.blockID,
                            .outsideOverridePeriod
                        )
                    }
                }
                try ProposalCancellationEligibilityValidator().validateSelection(
                    plan.cancellations.map(\.approved),
                    in: cancellation.model,
                    movingBlockIDs: movedIDs,
                    referenceNow: applyTime
                )
            } catch let error as ProposalCancellationError {
                throw PlanningApplyError.proposalRejected(
                    phase6CancellationFailures(error)
                )
            }
            resources = cancellation.resources
        }
        let resourcesByID = Dictionary(uniqueKeysWithValues:
            resources.existingBlocks.map { ($0.blockID, $0) }
        )
        // What planning read for the proposal, the items at 쉼 by default its week's value wakes
        // among them (S8). The revision above holds the read as it was.
        let read = Phase6ReadSources(
            routineIDs: Set(beforeSource.routines.map(\.id)),
            projectIDs: Set(beforeSource.projects.map(\.id))
        )
        let preparedMoves = try plan.moves.map { mutation in
            try phase6PrepareMove(mutation, resourcesByID: resourcesByID)
        }
        let preparedCreates = try plan.creates.map {
            try phase6PrepareCreate(
                $0,
                request: plan.revisionScope.workItemRequest,
                read: read
            )
        }
        let preparedCancellations = try plan.cancellations.map {
            try phase6PrepareCancellation($0, resourcesByID: resourcesByID, read: read)
        }
        let cancellationRetention = Dictionary(uniqueKeysWithValues:
            preparedCancellations.map { ($0.mutation.blockID, $0.retainedState) }
        )

        for move in preparedMoves {
            move.block.plannedStart = move.mutation.after.start
            move.block.plannedEnd = move.mutation.after.end
            move.block.approvedAt = plan.approvedAt
            move.block.updatedAt = plan.approvedAt
        }
        var createdIDs: [UUID] = []
        for value in preparedCreates {
            let id = try phase6StageCreate(value, approvedAt: plan.approvedAt)
            createdIDs.append(id)
        }
        for cancellation in preparedCancellations {
            cancellation.block.planState = .cancelled
            cancellation.block.cancelledAt = applyTime
            cancellation.block.updatedAt = applyTime
        }

        let afterSource = try phase6PlanningSnapshotSource(
            request: plan.revisionScope.readRequest
        )
        let afterSnapshot = try PlanningSnapshotService.assemble(
            scope: plan.revisionScope,
            source: afterSource
        )
        // The store does not promise a read order, so two reads of unchanged
        // records only compare equal in canonical order.
        try phase6ValidatePostconditions(
            before: PlanningSnapshotService.canonical(beforeSource),
            after: PlanningSnapshotService.canonical(afterSource),
            plan: plan,
            createdIDs: createdIDs,
            cancellationAppliedAt: applyTime,
            cancellationRetention: cancellationRetention,
            newRevision: afterSnapshot.revision
        )
        return PlanningApplySuccess(
            proposalID: plan.proposalID,
            previousRevision: plan.expectedRevision,
            newRevision: afterSnapshot.revision,
            createdBlockIDs: createdIDs.sorted(by: phase6UUIDOrder),
            movedBlockIDs: plan.moves.map(\.blockID).sorted(by: phase6UUIDOrder),
            cancelledBlockIDs: plan.cancellations.map(\.blockID)
                .sorted(by: phase6UUIDOrder),
            appliedAt: plan.approvedAt
        )
    }

    private struct Phase6PreparedMove {
        let mutation: Phase6PlanningMoveMutation
        let block: ScheduledBlock
    }

    private struct Phase6PreparedCancellation {
        let mutation: Phase6PlanningCancellationMutation
        let block: ScheduledBlock
        let retainedState: Phase6CancellationRetainedState
    }

    /// Every persisted cancellation target field and relation except the three
    /// fields the transaction is authorized to change: planState, cancelledAt,
    /// and updatedAt.
    private struct Phase6CancellationRetainedState: Equatable {
        let id: UUID
        let title: String
        let notes: String?
        let location: String?
        let kind: ScheduledBlockKind
        let constraint: ScheduleConstraint
        let timeSemantics: ScheduleTimeSemantics
        let availability: ScheduleAvailability
        let approvalSource: ScheduleApprovalSource
        let plannedStart: Date
        let plannedEnd: Date
        let estimatedMinutes: Int?
        let timeZoneIdentifier: String?
        let isAllDay: Bool
        let allDayStartDateKey: String?
        let allDayEndDateKey: String?
        let deadline: Date?
        let earliestStart: Date?
        let latestEnd: Date?
        let isUserLocked: Bool
        let blocksPlanning: Bool
        let approvedAt: Date?
        let supersededAt: Date?
        let supersededByBlockID: UUID?
        let createdAt: Date
        let lifeAreaID: UUID?
        let activityCategoryID: UUID?
        let externalEventLinkID: UUID?
        let executionRecordIDs: [UUID]
        let occurrenceID: UUID?
        let occurrenceRoutineIDSnapshot: UUID?
        let occurrenceTitleSnapshot: String?
        let occurrenceDurationVariantRaw: String?
        let occurrencePlannedMinutesSnapshot: Int?
        let occurrenceGenerationKey: String?
        let occurrenceCreatedAt: Date?
        let occurrenceRoutineID: UUID?
        let occurrenceBlockID: UUID?
    }

    private enum Phase6PreparedCreate {
        case project(
            mutation: Phase6PlanningCreateMutation,
            project: Project,
            step: ProjectStep,
            title: String
        )
        case routine(
            mutation: Phase6PlanningCreateMutation,
            routine: Routine,
            title: String
        )
        case standaloneWorkItem(
            mutation: Phase6PlanningCreateMutation,
            workItem: WorkItem,
            lifeArea: LifeArea,
            title: String
        )
    }

    private func phase6PrepareMove(
        _ mutation: Phase6PlanningMoveMutation,
        resourcesByID: [UUID: ExistingBlockResource]
    ) throws -> Phase6PreparedMove {
        let block = try phase6Block(id: mutation.blockID)
        guard let resource = resourcesByID[mutation.blockID],
              resource.interval == mutation.before,
              block.planState == .planned,
              block.plannedStart == mutation.before.start,
              block.plannedEnd == mutation.before.end,
              block.kind != .appleFixed,
              block.externalEventLink == nil,
              !block.isUserLocked,
              block.constraint == .flexible,
              block.blocksPlanning,
              mutation.before.durationSeconds == mutation.after.durationSeconds,
              mutation.before != mutation.after,
              resource.executionConstraint.allows(mutation.after),
              case .systemMovable(let cost) = resource.policy,
              cost == mutation.cost else {
            throw PlanningApplyError.proposalRejected([
                .illegalExistingBlockChange(mutation.blockID),
            ])
        }
        return Phase6PreparedMove(mutation: mutation, block: block)
    }

    /// The routines and projects the planning snapshot read for a proposal.
    private struct Phase6ReadSources {
        let routineIDs: Set<UUID>
        let projectIDs: Set<UUID>
    }

    /// Whether planning reads `routine` this week: not dormant and not resting with its project, or
    /// woken from rest by its value for this week, which put it in the snapshot read (S8).
    private func phase6RoutineIsPlanned(_ routine: Routine, read: Phase6ReadSources) throws -> Bool {
        if read.routineIDs.contains(routine.id) { return true }
        return try routine.paceState != .dormant && !planningRoutineRestsWithProject(routine)
    }

    private func phase6PrepareCancellation(
        _ mutation: Phase6PlanningCancellationMutation,
        resourcesByID: [UUID: ExistingBlockResource],
        read: Phase6ReadSources
    ) throws -> Phase6PreparedCancellation {
        let approved = mutation.approved
        let block = try phase6Block(id: approved.blockID)
        guard let resource = resourcesByID[approved.blockID],
              resource.interval == approved.before,
              let detail = block.routineOccurrence,
              let routine = detail.routine,
              let lifeArea = routine.lifeArea,
              block.kind == .routineOccurrence,
              approved.sourceKind == .routineOccurrence,
              block.planState == .planned,
              approved.beforePlanState == .planned,
              block.plannedStart == approved.before.start,
              block.plannedEnd == approved.before.end,
              block.approvalSource == .planningProposal,
              block.constraint == .flexible,
              block.availability == .busy,
              block.blocksPlanning,
              !block.isUserLocked,
              block.externalEventLink == nil,
              (block.executionRecords ?? []).isEmpty,
              detail.routineIDSnapshot == approved.routineID,
              routine.id == approved.routineID,
              routine.archivedAt == nil,
              try phase6RoutineIsPlanned(routine, read: read),
              lifeArea.archivedAt == nil,
              routine.activityCategory.map({
                  $0.archivedAt == nil && $0.lifeArea?.id == lifeArea.id
              }) ?? true,
              resource.occupiesCapacity,
              case .systemMovable = resource.policy else {
            throw PlanningApplyError.proposalRejected([
                .illegalExistingBlockCancellation(approved.blockID),
            ])
        }
        return Phase6PreparedCancellation(
            mutation: mutation,
            block: block,
            retainedState: Self.phase6CancellationRetainedState(block)
        )
    }

    private func phase6PrepareCreate(
        _ mutation: Phase6PlanningCreateMutation,
        request: WorkItemPlanningRequest?,
        read: Phase6ReadSources
    ) throws -> Phase6PreparedCreate {
        guard mutation.plannedMinutes > 0,
              mutation.interval.durationMinutes == mutation.plannedMinutes else {
            throw PlanningApplyError.proposalIntegrityMismatch
        }
        switch mutation.source {
        case .project(let projectID, let stepID):
            let step = try phase6ProjectStep(id: stepID)
            guard let project = step.project,
                  let lifeArea = project.lifeArea,
                  project.id == projectID,
                  project.archivedAt == nil,
                  // 집중 and 유지 take any plan. A 보류 project takes only the one request that
                  // names this step, which the next condition checks, or the plan of a week its
                  // value wakes it, when planning read it (S8); 완료 takes none.
                  (project.classification.isInWeeklyPlan
                      || (request != nil && project.classification.isOpen)
                      || (read.projectIDs.contains(project.id) && project.classification.isOpen)),
                  step.status.isRemaining,
                  Self.phase6RequestAllowsProject(
                      request,
                      projectID: project.id,
                      stepID: step.id,
                      lifeAreaID: lifeArea.id
                  ),
                  project.deadline.map({ mutation.interval.end <= $0 }) ?? true,
                  Self.phase6DeadlineAllows(
                      step.deadline,
                      proposedEnd: mutation.interval.end
                  ),
                  lifeArea.archivedAt == nil else {
                throw PlanningApplyError.proposalRejected([
                    .hardConstraintViolation(mutation.workItemID),
                ])
            }
            return .project(
                mutation: mutation,
                project: project,
                step: step,
                title: try ScheduleValueValidator.normalizeTitle(step.title)
            )

        case .routine(let routineID, _, let ordinal):
            if let request {
                throw PlanningApplyError.proposalRejected([
                    .workItemRequestContractViolation(
                        WorkItemPlanningRequestContract.targetID(request)
                    ),
                ])
            }
            let routine = try phase6Routine(id: routineID)
            guard ordinal > 0,
                  let lifeArea = routine.lifeArea,
                  routine.archivedAt == nil,
                  try phase6RoutineIsPlanned(routine, read: read),
                  lifeArea.archivedAt == nil,
                  routine.activityCategory.map({
                      $0.archivedAt == nil && $0.lifeArea?.id == lifeArea.id
                  }) ?? true else {
                throw PlanningApplyError.proposalRejected([
                    .hardConstraintViolation(mutation.workItemID),
                ])
            }
            return .routine(
                mutation: mutation,
                routine: routine,
                title: try ScheduleValueValidator.normalizeTitle(routine.title)
            )
        case .standaloneWorkItem(let workItemID, let lifeAreaID):
            let workItem = try phase6WorkItem(id: workItemID)
            guard workItem.project == nil,
                  let lifeArea = workItem.standaloneLifeArea,
                  lifeArea.id == lifeAreaID,
                  lifeArea.archivedAt == nil,
                  workItem.status.isRemaining,
                  Self.phase6RequestAllowsStandalone(
                      request,
                      workItemID: workItem.id,
                      lifeAreaID: lifeArea.id
                  ),
                  Self.phase6DeadlineAllows(
                      workItem.deadline,
                      proposedEnd: mutation.interval.end
                  ) else {
                throw PlanningApplyError.proposalRejected([
                    .hardConstraintViolation(mutation.workItemID),
                ])
            }
            return .standaloneWorkItem(
                mutation: mutation,
                workItem: workItem,
                lifeArea: lifeArea,
                title: try ScheduleValueValidator.normalizeTitle(workItem.title)
            )
        }
    }

    private static func phase6RequestAllowsProject(
        _ request: WorkItemPlanningRequest?,
        projectID: UUID,
        stepID: UUID,
        lifeAreaID: UUID
    ) -> Bool {
        guard let request else { return true }
        guard case .projectStep(
            let requestedStepID,
            let requestedProjectID,
            let requestedLifeAreaID
        ) = request.source else { return false }
        return requestedStepID == stepID
            && requestedProjectID == projectID
            && requestedLifeAreaID == lifeAreaID
    }

    private static func phase6RequestAllowsStandalone(
        _ request: WorkItemPlanningRequest?,
        workItemID: UUID,
        lifeAreaID: UUID
    ) -> Bool {
        guard let request else { return true }
        guard case .standaloneWorkItem(
            let requestedWorkItemID,
            let requestedLifeAreaID
        ) = request.source else { return false }
        return requestedWorkItemID == workItemID
            && requestedLifeAreaID == lifeAreaID
    }

    private func phase6StageCreate(
        _ prepared: Phase6PreparedCreate,
        approvedAt: Date
    ) throws -> UUID {
        switch prepared {
        case .project(let mutation, let project, let step, let title):
            let executionDeadline = try step.deadline.executionBoundary(
                projectDeadline: project.deadline
            )
            let block = ScheduledBlock(
                title: title,
                kind: .projectStepWork,
                planState: .planned,
                constraint: .flexible,
                timeSemantics: .absolute,
                availability: .busy,
                approvalSource: .planningProposal,
                plannedStart: mutation.interval.start,
                plannedEnd: mutation.interval.end,
                estimatedMinutes: mutation.plannedMinutes,
                deadline: executionDeadline,
                isUserLocked: false,
                blocksPlanning: true,
                approvedAt: approvedAt,
                lifeArea: project.lifeArea,
                activityCategory: step.effectiveActivityCategory,
                createdAt: approvedAt,
                updatedAt: approvedAt
            )
            let detail = ProjectWorkBlock(
                projectIDSnapshot: project.id,
                projectStepIDSnapshot: step.id,
                projectTitleSnapshot: project.title,
                stepTitleSnapshot: title,
                estimatedMinutesSnapshot: mutation.plannedMinutes,
                projectStep: step,
                scheduledBlock: block,
                createdAt: approvedAt
            )
            modelContext.insert(block)
            modelContext.insert(detail)
            return block.id

        case .routine(let mutation, let routine, let title):
            let block = ScheduledBlock(
                title: title,
                kind: .routineOccurrence,
                planState: .planned,
                constraint: .flexible,
                timeSemantics: .absolute,
                availability: .busy,
                approvalSource: .planningProposal,
                plannedStart: mutation.interval.start,
                plannedEnd: mutation.interval.end,
                estimatedMinutes: mutation.plannedMinutes,
                isUserLocked: false,
                blocksPlanning: true,
                approvedAt: approvedAt,
                lifeArea: routine.lifeArea,
                activityCategory: routine.activityCategory,
                createdAt: approvedAt,
                updatedAt: approvedAt
            )
            let detail = RoutineOccurrence(
                routineIDSnapshot: routine.id,
                titleSnapshot: title,
                durationVariant: .normal,
                plannedMinutesSnapshot: mutation.plannedMinutes,
                generationKey: nil,
                routine: routine,
                scheduledBlock: block,
                createdAt: approvedAt
            )
            modelContext.insert(block)
            modelContext.insert(detail)
            return block.id

        case .standaloneWorkItem(let mutation, let workItem, let lifeArea, let title):
            let executionDeadline = try workItem.deadline.executionBoundary(
                projectDeadline: nil
            )
            let block = ScheduledBlock(
                title: title,
                kind: .projectStepWork,
                planState: .planned,
                constraint: .flexible,
                timeSemantics: .absolute,
                availability: .busy,
                approvalSource: .planningProposal,
                plannedStart: mutation.interval.start,
                plannedEnd: mutation.interval.end,
                estimatedMinutes: mutation.plannedMinutes,
                deadline: executionDeadline,
                isUserLocked: false,
                blocksPlanning: true,
                approvedAt: approvedAt,
                lifeArea: lifeArea,
                activityCategory: workItem.effectiveActivityCategory,
                createdAt: approvedAt,
                updatedAt: approvedAt
            )
            let detail = ProjectWorkBlock(
                projectIDSnapshot: nil,
                workItemIDSnapshot: workItem.id,
                projectTitleSnapshot: nil,
                workItemTitleSnapshot: title,
                estimatedMinutesSnapshot: mutation.plannedMinutes,
                workItem: workItem,
                scheduledBlock: block,
                createdAt: approvedAt
            )
            modelContext.insert(block)
            modelContext.insert(detail)
            return block.id
        }
    }

    private func phase6ValidatePostconditions(
        before: PlanningSnapshotSource,
        after: PlanningSnapshotSource,
        plan: Phase6PlanningMutationPlan,
        createdIDs: [UUID],
        cancellationAppliedAt: Date,
        cancellationRetention: [UUID: Phase6CancellationRetainedState],
        newRevision: PlanningRevision
    ) throws {
        guard newRevision != plan.expectedPersistenceRevision else {
            throw PlanningApplyError.postconditionFailed
        }
        let beforeByID = Dictionary(uniqueKeysWithValues:
            before.scheduledBlocks.map { ($0.id, $0) }
        )
        let afterByID = Dictionary(uniqueKeysWithValues:
            after.scheduledBlocks.map { ($0.id, $0) }
        )
        let movedIDs = Set(plan.moves.map(\.blockID))
        let cancelledIDs = Set(plan.cancellations.map(\.blockID))
        let createdIDSet = Set(createdIDs)
        guard createdIDSet.count == createdIDs.count,
              afterByID.count == beforeByID.count + createdIDs.count else {
            throw PlanningApplyError.postconditionFailed
        }
        for move in plan.moves {
            guard let value = afterByID[move.blockID],
                  value.plannedStart == move.after.start,
                  value.plannedEnd == move.after.end else {
                throw PlanningApplyError.postconditionFailed
            }
        }
        for id in createdIDSet {
            guard let value = afterByID[id],
                  value.approvalSource == .planningProposal,
                  value.planState == .planned else {
                throw PlanningApplyError.postconditionFailed
            }
        }
        for cancellation in plan.cancellations {
            guard let beforeValue = beforeByID[cancellation.blockID],
                  let afterValue = afterByID[cancellation.blockID],
                  beforeValue.id == afterValue.id,
                  afterValue.planState == .cancelled,
                  afterValue.plannedStart == beforeValue.plannedStart,
                  afterValue.plannedEnd == beforeValue.plannedEnd,
                  afterValue.routineID == beforeValue.routineID,
                  let block = try? phase6Block(id: cancellation.blockID),
                  let retained = cancellationRetention[cancellation.blockID],
                  Self.phase6CancellationRetainedState(block) == retained,
                  block.cancelledAt == cancellationAppliedAt,
                  block.updatedAt == cancellationAppliedAt else {
                throw PlanningApplyError.postconditionFailed
            }
        }
        for (id, value) in beforeByID
            where !movedIDs.contains(id) && !cancelledIDs.contains(id) {
            guard afterByID[id] == value else {
                throw PlanningApplyError.postconditionFailed
            }
        }
        guard before.projects == after.projects,
              before.lifeAreas == after.lifeAreas,
              before.projectSteps == after.projectSteps,
              before.standaloneWorkItems == after.standaloneWorkItems,
              before.routines == after.routines,
              before.executions == after.executions,
              before.externalEvents == after.externalEvents,
              before.recurringTimePatterns == after.recurringTimePatterns,
              before.persistedIntents == after.persistedIntents else {
            throw PlanningApplyError.postconditionFailed
        }
    }

    private static func phase6CancellationRetainedState(
        _ block: ScheduledBlock
    ) -> Phase6CancellationRetainedState {
        let occurrence = block.routineOccurrence
        return Phase6CancellationRetainedState(
            id: block.id,
            title: block.title,
            notes: block.notes,
            location: block.location,
            kind: block.kind,
            constraint: block.constraint,
            timeSemantics: block.timeSemantics,
            availability: block.availability,
            approvalSource: block.approvalSource,
            plannedStart: block.plannedStart,
            plannedEnd: block.plannedEnd,
            estimatedMinutes: block.estimatedMinutes,
            timeZoneIdentifier: block.timeZoneIdentifier,
            isAllDay: block.isAllDay,
            allDayStartDateKey: block.allDayStartDateKey,
            allDayEndDateKey: block.allDayEndDateKey,
            deadline: block.deadline,
            earliestStart: block.earliestStart,
            latestEnd: block.latestEnd,
            isUserLocked: block.isUserLocked,
            blocksPlanning: block.blocksPlanning,
            approvedAt: block.approvedAt,
            supersededAt: block.supersededAt,
            supersededByBlockID: block.supersededByBlockID,
            createdAt: block.createdAt,
            lifeAreaID: block.lifeArea?.id,
            activityCategoryID: block.activityCategory?.id,
            externalEventLinkID: block.externalEventLink?.id,
            executionRecordIDs: (block.executionRecords ?? []).map(\.id).sorted {
                $0.uuidString < $1.uuidString
            },
            occurrenceID: occurrence?.id,
            occurrenceRoutineIDSnapshot: occurrence?.routineIDSnapshot,
            occurrenceTitleSnapshot: occurrence?.titleSnapshot,
            occurrenceDurationVariantRaw: occurrence?.durationVariantRaw,
            occurrencePlannedMinutesSnapshot: occurrence?.plannedMinutesSnapshot,
            occurrenceGenerationKey: occurrence?.generationKey,
            occurrenceCreatedAt: occurrence?.createdAt,
            occurrenceRoutineID: occurrence?.routine?.id,
            occurrenceBlockID: occurrence?.scheduledBlock?.id
        )
    }

    private func phase6CancellationReadModel(
        snapshot: PlanningSnapshot,
        scope: PlanningRevisionScope
    ) throws -> (resources: ResourceModel, model: ProposalCancellationReadModel) {
        let explicitResources = try ResourceModelBuilder().build(
            from: snapshot
        )
        let resources = try CandidateTimeCapacityDeriver().derive(
            from: explicitResources,
            authority: scope.capacityAuthority
        )
        let baseReality = try ResourceModelBuilder().build(
            from: PlanningSnapshot(
                capturedAt: snapshot.capturedAt,
                horizon: snapshot.horizon,
                revision: snapshot.revision,
                lifeAreas: snapshot.lifeAreas,
                activityCategories: snapshot.activityCategories,
                projects: snapshot.projects,
                projectSteps: snapshot.projectSteps,
                standaloneWorkItems: snapshot.standaloneWorkItems,
                routines: snapshot.routines,
                scheduledBlocks: [],
                executions: snapshot.executions,
                externalEvents: snapshot.externalEvents,
                recurringTimePatterns: snapshot.recurringTimePatterns,
                intentInputs: snapshot.intentInputs
            )
        )
        let evidence = try RoutinePeriodTargetEvidenceBuilder().build(
            snapshot: snapshot,
            scope: scope
        )
        // The same Calendar as the resource rebuild above. A week that differs from
        // the approved one rejects the cancellation rather than recount it.
        let calendar = Calendar.current
        let cancellationModel = try ProposalCancellationReadModel(
            snapshot: snapshot,
            resources: resources,
            baseRealityResources: baseReality,
            capacityAuthority: scope.capacityAuthority,
            scope: scope,
            routinePeriodTargetEvidence: evidence,
            commitments: try CommitmentResolver(calendar: calendar).resolve(snapshot: snapshot),
            currentWeek: MaruneWeekSemantics.interval(
                containing: snapshot.capturedAt,
                calendar: calendar
            )
        )
        return (resources, cancellationModel)
    }

    private static func phase6IsCurrentBoundedOverride(
        _ key: PlanningIntentLogicalKey,
        at date: Date
    ) -> Bool {
        guard case .bounded(let start, let end) = key.scope else { return false }
        return start <= date && date < end
    }

    private func phase6CancellationFailures(
        _ error: ProposalCancellationError
    ) -> [ValidationFailure] {
        switch error {
        case .mutationOverlap(let id):
            return [.overlappingExistingBlockMutation(id)]
        case .coverageFloorViolated(let routineID, _, _),
             .coverageUnavailable(let routineID):
            return [.routineCancellationCoverageFloor(routineID)]
        case .ineligibleBlock(let id, _), .duplicateBlockID(let id):
            return [.illegalExistingBlockCancellation(id)]
        case .emptySelection, .invalidOverrideIdentity:
            return [.userResolutionRequired]
        }
    }

    private func phase6Block(id: UUID) throws -> ScheduledBlock {
        let descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate { $0.id == id }
        )
        guard let value = try modelContext.fetch(descriptor).first else {
            throw PlanningApplyError.proposalRejected([
                .illegalExistingBlockChange(id),
            ])
        }
        return value
    }

    private func phase6ProjectStep(id: UUID) throws -> ProjectStep {
        var descriptor = FetchDescriptor<ProjectStep>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 2
        let values = try modelContext.fetch(descriptor)
        guard values.count == 1, let value = values.first else {
            throw PlanningApplyError.atomicWriteFailed
        }
        return value
    }

    private func phase6WorkItem(id: UUID) throws -> WorkItem {
        var descriptor = FetchDescriptor<WorkItem>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 2
        let values = try modelContext.fetch(descriptor)
        guard values.count == 1, let value = values.first else {
            throw PlanningApplyError.atomicWriteFailed
        }
        return value
    }

    private static func phase6DeadlineAllows(
        _ deadline: WorkItemDeadline,
        proposedEnd: Date
    ) -> Bool {
        switch deadline.kind {
        case .exactDateTime:
            return deadline.exactDate.map { proposedEnd <= $0 } ?? false
        case .dateOnly:
            guard let localDateKey = deadline.localDateKey,
                  let timeZoneIdentifier = deadline.timeZoneIdentifier,
                  let localDeadline = PlanningLocalDateDeadline(
                      localDateKey: localDateKey,
                      timeZoneIdentifier: timeZoneIdentifier
                  ) else {
                return false
            }
            return proposedEnd <= localDeadline.exclusiveEnd
        case .none:
            return true
        }
    }

    private func phase6Routine(id: UUID) throws -> Routine {
        let descriptor = FetchDescriptor<Routine>(
            predicate: #Predicate { $0.id == id }
        )
        guard let value = try modelContext.fetch(descriptor).first else {
            throw PlanningApplyError.atomicWriteFailed
        }
        return value
    }

    private func phase6UUIDOrder(_ lhs: UUID, _ rhs: UUID) -> Bool {
        lhs.uuidString < rhs.uuidString
    }
}
