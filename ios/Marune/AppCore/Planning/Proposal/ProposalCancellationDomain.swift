import Foundation

/// Why a Proposal cancels a block. Each reason has its own fail-closed authority.
enum ExistingBlockCancellationReason: String, Equatable, Hashable, Sendable {
    /// The user's bounded Routine quantity override asks for fewer (2026-09-04).
    case routinePeriodTargetOverride
    /// The occurrence must move and has no legal place left in its week (2026-11-08).
    case noLegalPlacement
}

/// Exact, PII-free cancellation intent carried by one immutable Proposal.
/// The actor-owned apply path added in the following task remains responsible
/// for rereading these facts immediately before mutation.
struct ExistingBlockCancellation: Equatable, Hashable, Sendable {
    let blockID: UUID
    let routineID: UUID
    let sourceKind: ScheduledBlockKind
    let before: PlanningTimeInterval
    let beforePlanState: ScheduledPlanState
    /// The bounded period the cancellation belongs to: the override's period, or
    /// for `noLegalPlacement`, the occurrence's Monday-first week.
    let overrideIdentity: PlanningIntentLogicalKey
    let reason: ExistingBlockCancellationReason

    init(
        blockID: UUID,
        routineID: UUID,
        sourceKind: ScheduledBlockKind,
        before: PlanningTimeInterval,
        beforePlanState: ScheduledPlanState,
        overrideIdentity: PlanningIntentLogicalKey,
        reason: ExistingBlockCancellationReason = .routinePeriodTargetOverride
    ) {
        self.blockID = blockID
        self.routineID = routineID
        self.sourceKind = sourceKind
        self.before = before
        self.beforePlanState = beforePlanState
        self.overrideIdentity = overrideIdentity
        self.reason = reason
    }
}

/// A Routine's coverage this week and the count Planning may not cancel below:
/// the whole target when required, the intended minimum, or nothing.
struct ProposalCancellationRoutineFloorReadModel: Equatable, Sendable {
    let routineID: UUID
    let floor: PlanningOccurrenceCount
    let realized: PlanningOccurrenceCount
    let scheduled: PlanningOccurrenceCount
}

struct ProposalCancellationOverrideReadModel: Equatable, Sendable {
    let identity: PlanningIntentLogicalKey
    let routineID: UUID
    let period: PlanningTimeInterval
    let minimum: PlanningOccurrenceCount?
    let desired: PlanningOccurrenceCount
    let realized: PlanningOccurrenceCount
    let futureScheduled: PlanningOccurrenceCount
}

/// Calendar-independent exact-period observation shared by Task 2 replan
/// evidence and Task 4 cancellation coverage. The explicit bounded interval,
/// not a recomputed week, is the authority.
struct RoutinePeriodTargetEvidenceBuilder: Sendable {
    func build(
        snapshot: PlanningSnapshot,
        scope: PlanningRevisionScope
    ) throws -> [RoutinePeriodTargetEvidence] {
        guard snapshot.capturedAt == scope.referenceNow,
              snapshot.horizon == scope.horizon else {
            throw PlanningError.inconsistentSnapshot(
                "routinePeriodEvidenceScopeMismatch"
            )
        }
        // A 쉬는 중 routine is active only in a week its value wakes (S8).
        let activeRoutineIDs = Set(snapshot.routines.compactMap {
            $0.pace == .dormant && !snapshot.wakes(.routine(routineID: $0.id)) ? nil : $0.id
        })
        let bounded = Array(Set(snapshot.intentInputs.filter { intent in
            guard intent.intentSource == .horizonOverride,
                  case .routine(let routineID) = intent.commitmentSource,
                  activeRoutineIDs.contains(routineID),
                  case .horizonOverride = intent.scope,
                  case .occurrences = intent.policy.allocationTarget.desired else {
                return false
            }
            return intent.scope.isCurrent(
                at: snapshot.capturedAt,
                planningHorizon: snapshot.horizon
            )
        })).sorted { $0.canonicalOrderKey < $1.canonicalOrderKey }
        for group in Dictionary(grouping: bounded, by: \.commitmentSource).values
            where group.count > 1 {
            guard let source = group.first?.commitmentSource else { continue }
            throw PlanningError.ambiguousCommitmentIntent(source)
        }

        let fullyObserved = bounded.filter { intent in
            guard case .horizonOverride(let period) = intent.scope else {
                return false
            }
            return scope.evidenceStart <= period.start
                && snapshot.horizon.end >= period.end
        }

        return try fullyObserved.map { intent in
            guard case .routine(let routineID) = intent.commitmentSource,
                  case .horizonOverride(let period) = intent.scope,
                  case .occurrences(let desired) = intent.policy.allocationTarget.desired else {
                throw PlanningError.inconsistentSnapshot(
                    "invalidRoutinePeriodEvidenceIntent"
                )
            }
            let completed = snapshot.executions.filter {
                $0.routineID == routineID
                    && $0.isFinalized
                    && $0.state == .completed
                    && Self.executionDate(in: period, of: $0) != nil
            }
            let realizedIDs = Set(completed.map {
                $0.scheduledBlockID ?? $0.id
            })
            let finalizedBlockIDs = Set(snapshot.executions.compactMap {
                $0.isFinalized ? $0.scheduledBlockID : nil
            })
            let futureIDs = Set(snapshot.scheduledBlocks.compactMap { block -> UUID? in
                guard block.routineID == routineID,
                      block.planState == .planned,
                      block.plannedEnd > snapshot.capturedAt,
                      block.plannedEnd > period.start,
                      block.plannedStart < period.end,
                      !finalizedBlockIDs.contains(block.id) else {
                    return nil
                }
                return block.id
            })
            return RoutinePeriodTargetEvidence(
                routineID: routineID,
                period: period,
                desired: desired,
                realized: try PlanningOccurrenceCount(realizedIDs.count),
                futureScheduled: try PlanningOccurrenceCount(futureIDs.count)
            )
        }.sorted {
            if $0.routineID != $1.routineID {
                return $0.routineID.uuidString < $1.routineID.uuidString
            }
            return $0.period.start < $1.period.start
        }
    }

    private static func executionDate(
        in period: DateInterval,
        of execution: PlanningSnapshotExecution
    ) -> Date? {
        guard let date = execution.actualStart ?? execution.plannedStart else {
            return nil
        }
        return date >= period.start && date < period.end ? date : nil
    }
}

struct ProposalCancellationBlockReadModel: Equatable, Sendable {
    let blockID: UUID
    let kind: ScheduledBlockKind
    let planState: ScheduledPlanState
    let constraint: ScheduleConstraint
    let availability: ScheduleAvailability
    let approvalSource: ScheduleApprovalSource
    let interval: PlanningTimeInterval?
    let isUserLocked: Bool
    let blocksPlanning: Bool
    let routineID: UUID?
    let hasExternalLink: Bool
    let hasLinkedExecutionEvidence: Bool
    let resourceInterval: PlanningTimeInterval?
    let resourcePolicy: ExistingBlockPolicy?
    let resourceOccupiesCapacity: Bool
    let resourceWindowKind: ResourceWindowKind?
}

/// Canonical cancellation facts derived once from the same snapshot and
/// ResourceModel as PlanningContext. It retains no titles, notes, locations,
/// Calendar identifiers, or persistence models.
struct ProposalCancellationReadModel: Equatable, Sendable {
    let referenceNow: Date?
    let proposalHorizon: PlanningTimeInterval?
    let capacityAuthority: PlanningCapacityAuthority
    let baseRealityResources: ResourceModel?
    let activeRoutineIDs: [UUID]
    let overrides: [ProposalCancellationOverrideReadModel]
    let blocks: [ProposalCancellationBlockReadModel]
    /// The Monday-first week containing `referenceNow`. Without it, no occurrence
    /// may be cancelled for lack of a place.
    let currentWeek: PlanningTimeInterval?
    let routineFloors: [ProposalCancellationRoutineFloorReadModel]

    static let empty = ProposalCancellationReadModel(
        referenceNow: nil,
        proposalHorizon: nil,
        capacityAuthority: .explicitFactsOnly,
        baseRealityResources: nil,
        activeRoutineIDs: [],
        overrides: [],
        blocks: [],
        currentWeek: nil,
        routineFloors: []
    )

    /// `commitments` and `currentWeek` must come from the same Calendar: the
    /// commitments' weekly coverage is counted in that week.
    init(
        snapshot: PlanningSnapshot,
        resources: ResourceModel,
        baseRealityResources: ResourceModel,
        capacityAuthority: PlanningCapacityAuthority,
        scope: PlanningRevisionScope,
        routinePeriodTargetEvidence: [RoutinePeriodTargetEvidence],
        commitments: [ResolvedCommitment] = [],
        currentWeek: DateInterval? = nil
    ) throws {
        guard baseRealityResources.horizon == resources.horizon,
              baseRealityResources.existingBlocks.isEmpty else {
            throw PlanningError.inconsistentSnapshot(
                "invalidCancellationBaseRealityResources"
            )
        }
        referenceNow = snapshot.capturedAt
        proposalHorizon = resources.horizon
        self.capacityAuthority = capacityAuthority
        self.baseRealityResources = baseRealityResources
        let activeLifeAreaIDs = Set(snapshot.lifeAreas.map(\.id))
        let activeCategoriesByID = Dictionary(
            uniqueKeysWithValues: snapshot.activityCategories.map { ($0.id, $0) }
        )
        let activeIDs = snapshot.routines
            .filter { routine in
                // A 쉬는 중 routine is active only in a week its value wakes (S8).
                guard routine.pace != .dormant || snapshot.wakes(.routine(routineID: routine.id)),
                      let areaID = routine.lifeAreaID,
                      activeLifeAreaIDs.contains(areaID) else {
                    return false
                }
                guard let categoryID = routine.activityCategoryID else {
                    return true
                }
                return activeCategoriesByID[categoryID]?.lifeAreaID == areaID
            }
            .map(\.id)
            .sorted { $0.uuidString < $1.uuidString }
        activeRoutineIDs = activeIDs

        let canonicalEvidence = try RoutinePeriodTargetEvidenceBuilder().build(
            snapshot: snapshot,
            scope: scope
        )
        guard canonicalEvidence == routinePeriodTargetEvidence else {
            throw PlanningError.inconsistentSnapshot(
                "cancellationRoutinePeriodEvidenceMismatch"
            )
        }
        let uniqueIntents = Array(Set(snapshot.intentInputs)).sorted {
            $0.canonicalOrderKey < $1.canonicalOrderKey
        }
        overrides = try uniqueIntents.compactMap { intent in
            guard intent.intentSource == .horizonOverride,
                  case .routine(let routineID) = intent.commitmentSource,
                  case .horizonOverride(let rawPeriod) = intent.scope,
                  let desired = Self.occurrenceCount(
                    intent.policy.allocationTarget.desired
                  ) else {
                return nil
            }
            let evidence = canonicalEvidence.first(where: {
                $0.routineID == routineID && $0.period == rawPeriod
            })
            guard let evidence else {
                return nil
            }
            return ProposalCancellationOverrideReadModel(
                identity: intent.logicalKey,
                routineID: routineID,
                period: try PlanningTimeInterval(
                    start: rawPeriod.start,
                    end: rawPeriod.end
                ),
                minimum: Self.occurrenceCount(
                    intent.policy.allocationTarget.minimum
                ),
                desired: desired,
                realized: evidence.realized,
                futureScheduled: evidence.futureScheduled
            )
        }.sorted { $0.identity.canonicalOrderKey < $1.identity.canonicalOrderKey }

        var resourcesByID: [UUID: ExistingBlockResource] = [:]
        for resource in resources.existingBlocks {
            guard resourcesByID.updateValue(resource, forKey: resource.blockID) == nil else {
                throw PlanningError.inconsistentSnapshot("duplicateExistingBlockResource")
            }
        }
        let externalBlockIDs = Set(snapshot.externalEvents.map(\.scheduledBlockID))
        let executionBlockIDs = Set(snapshot.executions.compactMap(\.scheduledBlockID))
        blocks = snapshot.scheduledBlocks.map { block in
            let resource = resourcesByID[block.id]
            return ProposalCancellationBlockReadModel(
                blockID: block.id,
                kind: block.kind,
                planState: block.planState,
                constraint: block.constraint,
                availability: block.availability,
                approvalSource: block.approvalSource,
                interval: try? PlanningTimeInterval(
                    start: block.plannedStart,
                    end: block.plannedEnd
                ),
                isUserLocked: block.isUserLocked,
                blocksPlanning: block.blocksPlanning,
                routineID: block.routineID,
                hasExternalLink: externalBlockIDs.contains(block.id),
                hasLinkedExecutionEvidence: block.hasLinkedExecutionEvidence
                    || executionBlockIDs.contains(block.id),
                resourceInterval: resource?.interval,
                resourcePolicy: resource?.policy,
                resourceOccupiesCapacity: resource?.occupiesCapacity == true,
                resourceWindowKind: resource?.occupiesCapacity == true
                    ? ResourceModelBuilder.scheduledBlockWindowKind(for: block) : nil
            )
        }.sorted { lhs, rhs in
            if lhs.interval?.start != rhs.interval?.start {
                return (lhs.interval?.start ?? .distantPast)
                    < (rhs.interval?.start ?? .distantPast)
            }
            return lhs.blockID.uuidString < rhs.blockID.uuidString
        }
        self.currentWeek = try currentWeek.map {
            try PlanningTimeInterval(start: $0.start, end: $0.end)
        }
        let activeIDSet = Set(activeIDs)
        routineFloors = commitments.compactMap { commitment in
            Self.routineFloor(commitment, activeRoutineIDs: activeIDSet)
        }.sorted { $0.routineID.uuidString < $1.routineID.uuidString }
    }

    private init(
        referenceNow: Date?,
        proposalHorizon: PlanningTimeInterval?,
        capacityAuthority: PlanningCapacityAuthority,
        baseRealityResources: ResourceModel?,
        activeRoutineIDs: [UUID],
        overrides: [ProposalCancellationOverrideReadModel],
        blocks: [ProposalCancellationBlockReadModel],
        currentWeek: PlanningTimeInterval?,
        routineFloors: [ProposalCancellationRoutineFloorReadModel]
    ) {
        self.referenceNow = referenceNow
        self.proposalHorizon = proposalHorizon
        self.capacityAuthority = capacityAuthority
        self.baseRealityResources = baseRealityResources
        self.activeRoutineIDs = activeRoutineIDs
        self.overrides = overrides
        self.blocks = blocks
        self.currentWeek = currentWeek
        self.routineFloors = routineFloors
    }

    /// Only an occurrence count can be checked against a floor, so a Routine
    /// counted in minutes or without coverage gets none and cannot be cancelled.
    private static func routineFloor(
        _ commitment: ResolvedCommitment,
        activeRoutineIDs: Set<UUID>
    ) -> ProposalCancellationRoutineFloorReadModel? {
        guard case .routine(let routineID) = commitment.source,
              activeRoutineIDs.contains(routineID),
              case .occurrences(let desired)? = commitment.policy.allocationTarget.desired,
              case .occurrences(let realized)? = commitment.coverage.realized,
              case .occurrences(let scheduled)? = commitment.coverage.alreadyScheduled else {
            return nil
        }
        let floor: PlanningOccurrenceCount
        if commitment.policy.strength == .required {
            floor = desired
        } else if case .band(let band) = commitment.policy.allocationTarget,
                  case .occurrences(let minimum) = band.minimum {
            floor = minimum
        } else {
            floor = .zero
        }
        return ProposalCancellationRoutineFloorReadModel(
            routineID: routineID,
            floor: floor,
            realized: realized,
            scheduled: scheduled
        )
    }

    private static func occurrenceCount(
        _ amount: TargetAmount?
    ) -> PlanningOccurrenceCount? {
        guard case .occurrences(let count) = amount else { return nil }
        return count
    }
}

enum ProposalCancellationIneligibility: String, Equatable, Hashable, Sendable {
    case missingCanonicalBlock
    case invalidInterval
    case sourceKindMismatch
    case planStateMismatch
    case approvalSourceMismatch
    case sourceRoutineMismatch
    case inactiveRoutine
    case constraintMismatch
    case availabilityMismatch
    case capacityMismatch
    case userLocked
    case policyMismatch
    case notFullyFuture
    case outsideOverridePeriod
    case outsideProposalHorizon
    case externalLink
    case executionEvidence
    case beforeStateMismatch
    /// Cancelling for lack of a place needs the user's candidate-time authority;
    /// without it Planning sees no free time at all.
    case candidateTimeRequired
    /// The occurrence can stay or still has a legal place to move to.
    case legalPlacementAvailable
}

enum ProposalCancellationError: Error, Equatable, Sendable {
    case emptySelection
    case invalidOverrideIdentity
    case ineligibleBlock(UUID, ProposalCancellationIneligibility)
    case duplicateBlockID(UUID)
    case mutationOverlap(UUID)
    case coverageUnavailable(UUID)
    case coverageFloorViolated(
        routineID: UUID,
        requiredFuture: Int,
        remainingFuture: Int
    )
}

struct ProposalCancellationEligibilityValidator: Sendable {
    /// The context adds what the read model cannot hold: whether an occurrence
    /// cancelled for lack of a place really has none.
    func validateSelection(
        _ cancellations: [ExistingBlockCancellation],
        in context: PlanningContext,
        movingBlockIDs: Set<UUID>,
        referenceNow: Date? = nil
    ) throws {
        let now = referenceNow ?? context.now
        try validateSelection(
            cancellations,
            in: context.proposalCancellationReadModel,
            movingBlockIDs: movingBlockIDs,
            referenceNow: now
        )
        for cancellation in cancellations.sorted(by: PlacementIdentity.cancellationOrder)
        where cancellation.reason == .noLegalPlacement {
            guard let block = context.resources.existingBlocks.first(where: {
                $0.blockID == cancellation.blockID
            }), try ExistingBlockRehome.hasNoLegalPlacement(
                block,
                in: context,
                notBefore: now
            ) else {
                throw ProposalCancellationError.ineligibleBlock(
                    cancellation.blockID,
                    .legalPlacementAvailable
                )
            }
        }
    }

    func validateSelection(
        _ cancellations: [ExistingBlockCancellation],
        in model: ProposalCancellationReadModel,
        movingBlockIDs: Set<UUID>,
        referenceNow: Date
    ) throws {
        var seen = Set<UUID>()
        for cancellation in cancellations.sorted(by: PlacementIdentity.cancellationOrder) {
            guard seen.insert(cancellation.blockID).inserted else {
                throw ProposalCancellationError.duplicateBlockID(cancellation.blockID)
            }
            guard !movingBlockIDs.contains(cancellation.blockID) else {
                throw ProposalCancellationError.mutationOverlap(cancellation.blockID)
            }
            if let reason = ineligibility(
                of: cancellation,
                in: model,
                referenceNow: referenceNow
            ) {
                throw ProposalCancellationError.ineligibleBlock(
                    cancellation.blockID,
                    reason
                )
            }
        }
        try validateCoverage(cancellations, in: model)
    }

    func ineligibility(
        of cancellation: ExistingBlockCancellation,
        in model: ProposalCancellationReadModel,
        referenceNow: Date
    ) -> ProposalCancellationIneligibility? {
        guard let block = model.blocks.first(where: {
            $0.blockID == cancellation.blockID
        }) else { return .missingCanonicalBlock }
        guard let interval = block.interval else { return .invalidInterval }
        let routineID: UUID
        let period: PlanningTimeInterval
        switch cancellation.reason {
        case .routinePeriodTargetOverride:
            guard let override = model.overrides.first(where: {
                $0.identity == cancellation.overrideIdentity
            }) else { return .outsideOverridePeriod }
            routineID = override.routineID
            period = override.period
        case .noLegalPlacement:
            guard model.capacityAuthority == .userRequestedCandidateTime else {
                return .candidateTimeRequired
            }
            // Only this week: its floor is what the read model counts.
            guard let week = model.currentWeek,
                  cancellation.overrideIdentity == PlanningIntentLogicalKey(
                      source: .routine(routineID: cancellation.routineID),
                      scope: .bounded(start: week.start, end: week.end)
                  ) else { return .outsideOverridePeriod }
            routineID = cancellation.routineID
            period = week
        }
        guard block.kind == .routineOccurrence,
              cancellation.sourceKind == .routineOccurrence else {
            return .sourceKindMismatch
        }
        guard block.planState == .planned,
              cancellation.beforePlanState == .planned else {
            return .planStateMismatch
        }
        guard block.approvalSource == .planningProposal else {
            return .approvalSourceMismatch
        }
        guard block.routineID == routineID,
              cancellation.routineID == routineID else {
            return .sourceRoutineMismatch
        }
        guard model.activeRoutineIDs.contains(routineID) else {
            return .inactiveRoutine
        }
        guard block.constraint == .flexible else { return .constraintMismatch }
        guard block.availability == .busy else { return .availabilityMismatch }
        guard block.blocksPlanning,
              block.resourceOccupiesCapacity else { return .capacityMismatch }
        guard !block.isUserLocked else { return .userLocked }
        guard case .systemMovable = block.resourcePolicy else {
            return .policyMismatch
        }
        guard interval == block.resourceInterval else { return .capacityMismatch }
        guard interval.start > referenceNow else { return .notFullyFuture }
        guard PlacementIntervalGeometry.contains(period, interval) else {
            return .outsideOverridePeriod
        }
        guard let proposalHorizon = model.proposalHorizon,
              PlacementIntervalGeometry.contains(proposalHorizon, interval) else {
            return .outsideProposalHorizon
        }
        guard !block.hasExternalLink else { return .externalLink }
        guard !block.hasLinkedExecutionEvidence else { return .executionEvidence }
        guard cancellation.before == interval else { return .beforeStateMismatch }
        return nil
    }

    private func validateCoverage(
        _ cancellations: [ExistingBlockCancellation],
        in model: ProposalCancellationReadModel
    ) throws {
        let overridden = cancellations.filter { $0.reason == .routinePeriodTargetOverride }
        for group in Dictionary(grouping: overridden, by: \.overrideIdentity).values {
            guard let first = group.first else { continue }
            guard let override = model.overrides.first(where: {
                    $0.identity == first.overrideIdentity
                  }) else {
                throw ProposalCancellationError.coverageUnavailable(first.routineID)
            }
            let remaining = override.futureScheduled.value - group.count
            guard remaining >= 0 else {
                throw ProposalCancellationError.coverageUnavailable(override.routineID)
            }
            let required = max(0, override.desired.value - override.realized.value)
            guard remaining >= required else {
                throw ProposalCancellationError.coverageFloorViolated(
                    routineID: override.routineID,
                    requiredFuture: required,
                    remainingFuture: remaining
                )
            }
        }
        // Required and intended-minimum amounts are never left out (2026-11-06).
        let unplaceable = Dictionary(
            grouping: cancellations.filter { $0.reason == .noLegalPlacement },
            by: \.routineID
        )
        for routineID in unplaceable.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            let count = unplaceable[routineID, default: []].count
            guard let floor = model.routineFloors.first(where: {
                $0.routineID == routineID
            }) else {
                throw ProposalCancellationError.coverageUnavailable(routineID)
            }
            let remaining = floor.scheduled.value - count
            guard remaining >= 0 else {
                throw ProposalCancellationError.coverageUnavailable(routineID)
            }
            let required = max(0, floor.floor.value - floor.realized.value)
            guard remaining >= required else {
                throw ProposalCancellationError.coverageFloorViolated(
                    routineID: routineID,
                    requiredFuture: required,
                    remainingFuture: remaining
                )
            }
        }
    }
}

/// Builds only the exact caller-selected cancellation set. It performs no
/// ranking, surplus derivation, or implicit completion of a partial selection.
struct ExactProposalCancellationBuilder: Sendable {
    func build(
        from canonical: PlanningContextBuildResult,
        overrideIdentity: PlanningIntentLogicalKey,
        selectedBlockIDs: Set<UUID>,
        composing draft: PlacementDraft? = nil
    ) throws -> PlacementDraft {
        guard !selectedBlockIDs.isEmpty else {
            throw ProposalCancellationError.emptySelection
        }
        guard canonical.snapshot.revision == canonical.context.revision,
              canonical.snapshot.capturedAt == canonical.context.now,
              canonical.snapshot.horizon == canonical.context.horizon else {
            throw PlanningError.inconsistentSnapshot("cancellationContextOriginMismatch")
        }
        if case .routine(let routineID) = overrideIdentity.source,
           !canonical.context.proposalCancellationReadModel.activeRoutineIDs.contains(routineID),
           let firstBlockID = selectedBlockIDs.sorted(by: {
               $0.uuidString < $1.uuidString
           }).first {
            throw ProposalCancellationError.ineligibleBlock(
                firstBlockID,
                .inactiveRoutine
            )
        }
        let matchingOverrides = canonical.context.proposalCancellationReadModel.overrides
            .filter { $0.identity == overrideIdentity }
        guard matchingOverrides.count == 1 else {
            throw ProposalCancellationError.invalidOverrideIdentity
        }
        let override = matchingOverrides[0]
        let records = canonical.context.proposalCancellationReadModel.blocks
        var cancellations: [ExistingBlockCancellation] = []
        for blockID in selectedBlockIDs.sorted(by: {
            $0.uuidString < $1.uuidString
        }) {
            guard let record = records.first(where: { $0.blockID == blockID }),
                  let before = record.interval else {
                throw ProposalCancellationError.ineligibleBlock(
                    blockID,
                    .missingCanonicalBlock
                )
            }
            cancellations.append(ExistingBlockCancellation(
                blockID: blockID,
                routineID: override.routineID,
                sourceKind: record.kind,
                before: before,
                beforePlanState: record.planState,
                overrideIdentity: override.identity
            ))
        }
        cancellations.sort(by: PlacementIdentity.cancellationOrder)

        let base: PlacementDraft
        if let draft {
            base = draft
        } else {
            let plan = AllocationPlan(grants: [], deficits: [], tradeoffs: [])
            base = PlacementDraft(
                allocationPlanKey: PlacementIdentity.allocationPlanKey(plan),
                allocationPlan: plan,
                scheduleCandidates: [],
                existingBlockChanges: [],
                quality: .neutral,
                searchEvidence: .none
            )
        }
        try ProposalCancellationEligibilityValidator().validateSelection(
            cancellations,
            in: canonical.context,
            movingBlockIDs: Set(base.existingBlockChanges.map(\.blockID))
        )
        return PlacementDraft(
            allocationPlanKey: base.allocationPlanKey,
            allocationPlan: base.allocationPlan,
            scheduleCandidates: base.scheduleCandidates,
            existingBlockChanges: base.existingBlockChanges,
            existingBlockCancellations: cancellations,
            quality: base.quality,
            searchEvidence: base.searchEvidence
        )
    }
}
