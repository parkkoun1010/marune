import Foundation

enum WorkItemPlanningRequestSource: Equatable, Hashable, Sendable {
    case standaloneWorkItem(workItemID: UUID, lifeAreaID: UUID)
    case projectStep(workItemID: UUID, projectID: UUID, lifeAreaID: UUID)

    var workItemID: UUID {
        switch self {
        case .standaloneWorkItem(let workItemID, _),
             .projectStep(let workItemID, _, _):
            workItemID
        }
    }

    var projectID: UUID? {
        guard case .projectStep(_, let projectID, _) = self else { return nil }
        return projectID
    }
}

enum WorkItemPlanningRequestMode: String, Equatable, Hashable, Sendable {
    case completion
    case allocation
    case buffer
}

enum WorkItemPlanningRequestPurpose: Equatable, Hashable, Sendable {
    case general
    case repairUnusedScheduledTime(scheduledBlockID: UUID)

    var canonicalComponents: [String] {
        switch self {
        case .general:
            ["general"]
        case .repairUnusedScheduledTime(let scheduledBlockID):
            ["repairUnusedScheduledTime", scheduledBlockID.uuidString.lowercased()]
        }
    }

    var usesExistingScheduleCoverage: Bool {
        self == .general
    }
}

struct WorkItemPlanningExistingCoverage: Equatable, Hashable, Sendable {
    let blockIDs: [UUID]
    let duration: PlanningDuration
    let additionalDuration: PlanningDuration
}

/// Original Project-level deficit before the transient step request consumes
/// any of it. This stays in the in-memory planning context only so a partial
/// buffer result can restore the exact aggregate residual.
struct WorkItemPlanningParentAggregateEvidence: Equatable, Sendable {
    let commitmentID: CommitmentID
    let desiredDeficit: PlanningDuration
    let minimumDeficit: PlanningDuration?
}

enum WorkItemPlanningPlacement: Equatable, Hashable, Sendable {
    case singleBlock
    case splitOptions(minimumChunk: PlanningDuration)

    var canonicalComponents: [String] {
        switch self {
        case .singleBlock:
            ["singleBlock"]
        case .splitOptions(let minimumChunk):
            ["splitOptions", String(minimumChunk.minutes)]
        }
    }
}

enum WorkItemPlanningMutationPolicy: String, Equatable, Hashable, Sendable {
    case createOnly
}

enum WorkItemPlanningRequestChoice: Equatable, Hashable, Sendable {
    case undecided
    case preferRequest(over: [CommitmentID], resolutionID: String)
    case preserveExistingDesired([CommitmentID], resolutionID: String)

    var conflictIDs: [CommitmentID] {
        switch self {
        case .undecided: []
        case .preferRequest(let values, _), .preserveExistingDesired(let values, _):
            Array(Set(values)).sorted()
        }
    }

    var resolutionID: String? {
        switch self {
        case .undecided: nil
        case .preferRequest(_, let value), .preserveExistingDesired(_, let value):
            value
        }
    }

    var canonicalComponents: [String] {
        switch self {
        case .undecided:
            ["undecided"]
        case .preferRequest(_, let resolutionID):
            ["preferRequest", resolutionID] + conflictIDs.map(\.rawValue)
        case .preserveExistingDesired(_, let resolutionID):
            ["preserveExistingDesired", resolutionID] + conflictIDs.map(\.rawValue)
        }
    }
}

/// One transient, exact planning demand. It is never a stored effort or
/// confirmed commitment intent.
struct WorkItemPlanningRequest: Equatable, Hashable, Sendable {
    let source: WorkItemPlanningRequestSource
    let mode: WorkItemPlanningRequestMode
    let purpose: WorkItemPlanningRequestPurpose
    let requestedDuration: PlanningDuration
    let selectedPeriod: PlanningTimeInterval
    let placement: WorkItemPlanningPlacement
    let mutationPolicy: WorkItemPlanningMutationPolicy
    let choice: WorkItemPlanningRequestChoice
    let existingCoverage: WorkItemPlanningExistingCoverage?

    init(
        source: WorkItemPlanningRequestSource,
        mode: WorkItemPlanningRequestMode = .completion,
        purpose: WorkItemPlanningRequestPurpose = .general,
        requestedDuration: PlanningDuration,
        selectedPeriod: PlanningTimeInterval,
        placement: WorkItemPlanningPlacement = .singleBlock,
        mutationPolicy: WorkItemPlanningMutationPolicy = .createOnly,
        choice: WorkItemPlanningRequestChoice = .undecided,
        existingCoverage: WorkItemPlanningExistingCoverage? = nil
    ) throws {
        guard requestedDuration.minutes > 0 else {
            throw PlanningError.invalidRequest
        }
        self.source = source
        self.mode = mode
        self.purpose = purpose
        self.requestedDuration = requestedDuration
        self.selectedPeriod = selectedPeriod
        self.placement = placement
        self.mutationPolicy = mutationPolicy
        self.existingCoverage = existingCoverage
        switch choice {
        case .undecided:
            self.choice = .undecided
        case .preferRequest:
            guard !choice.conflictIDs.isEmpty,
                  let resolutionID = choice.resolutionID,
                  !resolutionID.isEmpty else { throw PlanningError.invalidRequest }
            self.choice = .preferRequest(
                over: choice.conflictIDs,
                resolutionID: resolutionID
            )
        case .preserveExistingDesired:
            guard !choice.conflictIDs.isEmpty,
                  let resolutionID = choice.resolutionID,
                  !resolutionID.isEmpty else { throw PlanningError.invalidRequest }
            self.choice = .preserveExistingDesired(
                choice.conflictIDs,
                resolutionID: resolutionID
            )
        }
    }

    var workItemID: UUID { source.workItemID }

    var planningDuration: PlanningDuration {
        existingCoverage?.additionalDuration ?? requestedDuration
    }

    func resolvingExistingCoverage(
        in snapshot: PlanningSnapshot
    ) throws -> WorkItemPlanningRequest {
        guard mode == .allocation, purpose.usesExistingScheduleCoverage else { return self }
        let matching = snapshot.scheduledBlocks.filter { block in
            block.planState == .planned
                && block.projectStepID == workItemID
                && block.plannedEnd > snapshot.capturedAt
                && block.plannedStart < selectedPeriod.end
                && block.plannedEnd > selectedPeriod.start
        }
        guard Set(matching.map(\.id)).count == matching.count else {
            throw PlanningError.inconsistentSnapshot("duplicateRequestCoverageBlockID")
        }
        let clipped = matching.compactMap { block -> (id: UUID, start: Date, end: Date)? in
            let start = max(snapshot.capturedAt, selectedPeriod.start, block.plannedStart)
            let end = min(selectedPeriod.end, block.plannedEnd)
            guard start < end else { return nil }
            return (block.id, start, end)
        }.sorted { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            if lhs.end != rhs.end { return lhs.end < rhs.end }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        var coveredMinutes = 0
        var mergedIntervals: [(start: Date, end: Date)] = []
        for value in clipped {
            if let last = mergedIntervals.last, value.start <= last.end {
                mergedIntervals[mergedIntervals.count - 1].end = max(last.end, value.end)
            } else {
                mergedIntervals.append((value.start, value.end))
            }
        }
        for interval in mergedIntervals {
            let minutes = Int(floor(interval.end.timeIntervalSince(interval.start) / 60))
            let (sum, overflow) = coveredMinutes.addingReportingOverflow(minutes)
            guard !overflow else { throw PlanningError.quantityOverflow }
            coveredMinutes = sum
        }
        let coverage = try WorkItemPlanningExistingCoverage(
            blockIDs: clipped.map(\.id),
            duration: PlanningDuration(minutes: coveredMinutes),
            additionalDuration: PlanningDuration(
                minutes: max(0, requestedDuration.minutes - coveredMinutes)
            )
        )
        return try WorkItemPlanningRequest(
            source: source,
            mode: mode,
            purpose: purpose,
            requestedDuration: requestedDuration,
            selectedPeriod: selectedPeriod,
            placement: placement,
            mutationPolicy: mutationPolicy,
            choice: choice,
            existingCoverage: coverage
        )
    }

    var conditionCanonicalComponents: [String] {
        let sourceComponents: [String]
        switch source {
        case .standaloneWorkItem(let workItemID, let lifeAreaID):
            sourceComponents = [
                "standaloneWorkItem",
                workItemID.uuidString.lowercased(),
                lifeAreaID.uuidString.lowercased(),
            ]
        case .projectStep(let workItemID, let projectID, let lifeAreaID):
            sourceComponents = [
                "projectStep",
                workItemID.uuidString.lowercased(),
                projectID.uuidString.lowercased(),
                lifeAreaID.uuidString.lowercased(),
            ]
        }
        return sourceComponents + [
            mode.rawValue,
        ] + purpose.canonicalComponents + [
            String(requestedDuration.minutes),
            String(selectedPeriod.start.timeIntervalSinceReferenceDate.bitPattern),
            String(selectedPeriod.end.timeIntervalSinceReferenceDate.bitPattern),
            mutationPolicy.rawValue,
        ] + placement.canonicalComponents + existingCoverageCanonicalComponents
    }

    private var existingCoverageCanonicalComponents: [String] {
        guard let existingCoverage else { return ["coverage-unresolved"] }
        return [
            "coverage-resolved",
            String(existingCoverage.duration.minutes),
            String(existingCoverage.additionalDuration.minutes),
        ] + existingCoverage.blockIDs.map { $0.uuidString.lowercased() }
    }

    var canonicalComponents: [String] {
        conditionCanonicalComponents + choice.canonicalComponents
    }
}

struct WorkItemPlanningRequestContextOverlay: Sendable {
    struct Values: Sendable {
        let commitments: [ResolvedCommitment]
        let workGraph: WorkGraph
        let demandEstimates: [DemandEstimate]
        let parentAggregateEvidence: WorkItemPlanningParentAggregateEvidence?
    }

    func apply(
        _ request: WorkItemPlanningRequest,
        snapshot: PlanningSnapshot,
        commitments: [ResolvedCommitment],
        workGraph: WorkGraph,
        demandEstimates: [DemandEstimate]
    ) throws -> Values {
        guard request.mutationPolicy == .createOnly else {
            throw PlanningError.invalidRequest
        }
        if request.mode == .allocation,
           request.purpose.usesExistingScheduleCoverage,
           request.existingCoverage == nil {
            throw PlanningError.inconsistentSnapshot("unresolvedRequestCoverage")
        }
        let target = try target(request, snapshot: snapshot)
        guard target.status != .completed else {
            throw PlanningError.invalidRequest
        }
        guard target.status.isRemaining else {
            throw PlanningError.workItemOnHold
        }
        let period = request.selectedPeriod
        let hasOverlappingExistingSchedule = snapshot.scheduledBlocks.contains { block in
            block.planState == .planned
                && block.projectStepID == request.workItemID
                && block.plannedEnd > snapshot.capturedAt
                && block.plannedStart < period.end
                && block.plannedEnd > period.start
        }
        guard request.mode == .allocation && request.purpose.usesExistingScheduleCoverage
            || !hasOverlappingExistingSchedule
            || !request.purpose.usesExistingScheduleCoverage else {
            throw PlanningError.existingScheduleRequiresAllocation
        }

        let requestWorkItemID = target.workItemID
        let existingItem = workGraph.items.first { $0.id == requestWorkItemID }
        let existingCommitment = effectiveCommitment(
            request: request,
            target: target,
            existingItem: existingItem,
            commitments: commitments
        )
        let requestCommitmentID = CommitmentID(
            rawValue: "work-item-request:\(request.workItemID.uuidString.lowercased())"
        )
        let targetSources: Set<CommitmentSource> = [
            .workItem(workItemID: request.workItemID),
            .projectStep(projectStepID: request.workItemID),
        ]
        let policy = CommitmentPolicy(
            strength: existingCommitment?.policy.strength ?? .intended,
            role: existingCommitment?.policy.role ?? .unspecified,
            horizon: existingCommitment?.policy.horizon ?? .until(period.end),
            allocationTarget: try requestedTarget(
                request.requestedDuration,
                preserving: existingCommitment.flatMap {
                    targetSources.contains($0.source)
                        ? $0.policy.allocationTarget
                        : nil
                }
            )
        )
        let requestCommitment = ResolvedCommitment(
            id: requestCommitmentID,
            source: .explicit(sourceID: request.workItemID),
            policy: policy,
            intentSource: .workItemPlanningRequest,
            coverage: try ResolvedCommitmentCoverage(
                targetIntent: policy.allocationTarget,
                realized: .zero(kind: .duration),
                alreadyScheduled: request.mode == .allocation && request.purpose.usesExistingScheduleCoverage
                    ? .duration(request.existingCoverage?.duration ?? .zero)
                    : .zero(kind: .duration)
            )
        )
        let parentAggregateEvidence = try parentAggregateEvidence(
            commitments: commitments,
            projectID: target.projectID
        )
        let retainedCommitments: [ResolvedCommitment] = try commitments.compactMap {
            commitment -> ResolvedCommitment? in
            guard !targetSources.contains(commitment.source) else { return nil }
            return try residualizedParentCommitment(
                commitment,
                request: request,
                projectID: target.projectID,
                evidence: parentAggregateEvidence
            )
        }
        let retainedCommitmentIDs = Set(retainedCommitments.map(\.id))
        let retainedItems = workGraph.items.filter {
            !Self.isTarget($0.source, id: request.workItemID)
                && retainedCommitmentIDs.contains($0.commitmentID)
        }
        let requestDivisibility: WorkDivisibility
        switch request.placement {
        case .singleBlock:
            requestDivisibility = request.mode == .buffer
                ? .divisible(minimumChunk: try PlanningDuration(minutes: 1))
                : .atomic
        case .splitOptions(let minimumChunk):
            guard minimumChunk.minutes > 0 else { throw PlanningError.invalidRequest }
            requestDivisibility = .divisible(minimumChunk: minimumChunk)
        }
        let requestedItem = PlanningWorkItem(
            id: requestWorkItemID,
            commitmentID: requestCommitmentID,
            source: target.source,
            kind: existingItem?.kind ?? .normal,
            dependencies: existingItem?.dependencies ?? [],
            divisibility: requestDivisibility,
            executionConstraint: try executionConstraint(
                period: period,
                capturedAt: snapshot.capturedAt,
                deadline: target.deadline,
                projectDeadline: target.projectDeadline
            )
        )
        let retainedItemIDs = Set(retainedItems.map(\.id))
        let retainedEstimates = demandEstimates.filter {
            retainedItemIDs.contains($0.workItemID)
        }
        let requestEstimate = DemandEstimate(
            workItemID: requestWorkItemID,
            nominalDuration: request.planningDuration,
            planningDuration: request.planningDuration,
            confidence: .high,
            evidence: [.workItemPlanningRequest(
                source: request.source,
                requestedMinutes: request.requestedDuration.minutes
            )]
        )
        return Values(
            commitments: (retainedCommitments + [requestCommitment]).sorted {
                $0.id < $1.id
            },
            workGraph: try WorkGraph(items: retainedItems + [requestedItem]),
            demandEstimates: (retainedEstimates + [requestEstimate]).sorted {
                $0.workItemID < $1.workItemID
            },
            parentAggregateEvidence: parentAggregateEvidence
        )
    }

    private struct Target {
        let workItemID: WorkItemID
        let source: WorkItemSource
        let status: WorkItemStatus
        let deadline: WorkItemDeadline
        let projectDeadline: Date?
        let projectID: UUID?
    }

    private func target(
        _ request: WorkItemPlanningRequest,
        snapshot: PlanningSnapshot
    ) throws -> Target {
        switch request.source {
        case .standaloneWorkItem(let workItemID, let lifeAreaID):
            guard snapshot.lifeAreas.contains(where: { $0.id == lifeAreaID }),
                  let item = snapshot.standaloneWorkItems.first(where: {
                      $0.id == workItemID && $0.lifeAreaID == lifeAreaID
                  }),
                  // An 일정 that + 일정 made is no 할 일 to find time for (2026-11-23).
                  !item.isScheduleEntry else {
                throw PlanningError.invalidRequest
            }
            return Target(
                workItemID: WorkItemID(
                    rawValue: "work-item:\(workItemID.uuidString.lowercased())"
                ),
                source: .standaloneWorkItem(
                    workItemID: workItemID,
                    lifeAreaID: lifeAreaID
                ),
                status: item.status,
                deadline: item.deadline,
                projectDeadline: nil,
                projectID: nil
            )

        case .projectStep(let workItemID, let projectID, let lifeAreaID):
            guard snapshot.lifeAreas.contains(where: { $0.id == lifeAreaID }),
                  let project = snapshot.projects.first(where: {
                      $0.id == projectID
                          && $0.lifeAreaID == lifeAreaID
                          && $0.classification.isOpen
                  }),
                  let item = snapshot.projectSteps.first(where: {
                      $0.id == workItemID && $0.projectID == projectID
                  }),
                  !item.isScheduleEntry else {
                throw PlanningError.invalidRequest
            }
            return Target(
                workItemID: WorkItemID(
                    rawValue: "project-step:\(workItemID.uuidString.lowercased())"
                ),
                source: .projectStep(projectID: projectID, stepID: workItemID),
                status: item.status,
                deadline: item.deadline,
                projectDeadline: project.deadline,
                projectID: projectID
            )
        }
    }

    private func effectiveCommitment(
        request: WorkItemPlanningRequest,
        target: Target,
        existingItem: PlanningWorkItem?,
        commitments: [ResolvedCommitment]
    ) -> ResolvedCommitment? {
        if let existingItem,
           let value = commitments.first(where: { $0.id == existingItem.commitmentID }) {
            return value
        }
        let sourceOrder: [CommitmentSource]
        if let projectID = target.projectID {
            sourceOrder = [
                .workItem(workItemID: request.workItemID),
                .projectStep(projectStepID: request.workItemID),
                .project(projectID: projectID),
            ]
        } else {
            sourceOrder = [.workItem(workItemID: request.workItemID)]
        }
        return sourceOrder.lazy.compactMap { source in
            commitments.first { $0.source == source }
        }.first
    }

    private func executionConstraint(
        period: PlanningTimeInterval,
        capturedAt: Date,
        deadline: WorkItemDeadline,
        projectDeadline: Date?
    ) throws -> ExecutionConstraint {
        let boundary = try deadline.executionBoundary(
            projectDeadline: projectDeadline
        )
        let end = min(period.end, boundary ?? period.end)
        let nextMinute = Date(
            timeIntervalSinceReferenceDate:
                (capturedAt.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60
                    + 60
        )
        let start = max(period.start, nextMinute)
        guard start < end else { throw PlanningError.invalidRequest }
        return .validWindow(try PlanningTimeInterval(
            start: start,
            end: end
        ))
    }

    private func requestedTarget(
        _ duration: PlanningDuration,
        preserving existing: AllocationTargetIntent?
    ) throws -> AllocationTargetIntent {
        let requested = TargetAmount.duration(duration)
        guard let existing else { return .desired(requested) }
        switch existing {
        case .none, .desired:
            return .desired(requested)
        case .band(let band):
            guard band.minimum.kind == .duration,
                  !(try requested.isBelow(band.minimum)) else {
                throw PlanningError.invalidRequest
            }
            return .band(try AllocationTargetBand(
                minimum: band.minimum,
                desired: requested
            ))
        }
    }

    private func residualizedParentCommitment(
        _ commitment: ResolvedCommitment,
        request: WorkItemPlanningRequest,
        projectID: UUID?,
        evidence: WorkItemPlanningParentAggregateEvidence?
    ) throws -> ResolvedCommitment? {
        guard let projectID,
              commitment.source == .project(projectID: projectID),
              commitment.policy.allocationTarget != .none else {
            return commitment
        }
        guard let evidence,
              evidence.commitmentID == commitment.id else {
            throw PlanningError.inconsistentSnapshot(
                "unsupportedProjectAggregateResidual"
            )
        }
        let consumed = request.planningDuration.minutes
        let desiredMinutes = max(0, evidence.desiredDeficit.minutes - consumed)
        let minimumMinutes = max(
            0,
            (evidence.minimumDeficit?.minutes ?? 0) - consumed
        )
        if desiredMinutes == 0, request.mode != .buffer { return nil }
        let desired = TargetAmount.duration(
            try PlanningDuration(minutes: desiredMinutes)
        )
        let target: AllocationTargetIntent
        switch commitment.policy.allocationTarget {
        case .none:
            return commitment
        case .desired:
            target = .desired(desired)
        case .band:
            target = .band(try AllocationTargetBand(
                minimum: .duration(try PlanningDuration(minutes: minimumMinutes)),
                desired: desired
            ))
        }
        let policy = CommitmentPolicy(
            strength: commitment.policy.strength,
            role: commitment.policy.role,
            horizon: commitment.policy.horizon,
            allocationTarget: target
        )
        return ResolvedCommitment(
            id: commitment.id,
            source: commitment.source,
            policy: policy,
            intentSource: commitment.intentSource,
            coverage: try ResolvedCommitmentCoverage(
                targetIntent: target,
                realized: .zero(kind: .duration),
                alreadyScheduled: .zero(kind: .duration)
            )
        )
    }

    private func parentAggregateEvidence(
        commitments: [ResolvedCommitment],
        projectID: UUID?
    ) throws -> WorkItemPlanningParentAggregateEvidence? {
        guard let projectID else { return nil }
        let matches = commitments.filter {
            $0.source == .project(projectID: projectID)
                && $0.policy.allocationTarget != .none
        }
        guard matches.count <= 1 else {
            throw PlanningError.inconsistentSnapshot(
                "duplicateProjectAggregateCommitment"
            )
        }
        guard let commitment = matches.first else { return nil }
        guard case .duration(let desired) = commitment.coverage.desiredDeficit else {
            throw PlanningError.inconsistentSnapshot(
                "unsupportedProjectAggregateResidual"
            )
        }
        let minimum: PlanningDuration?
        if let value = commitment.coverage.minimumDeficit {
            guard case .duration(let duration) = value else {
                throw PlanningError.inconsistentSnapshot(
                    "unsupportedProjectAggregateResidual"
                )
            }
            minimum = duration
        } else {
            minimum = nil
        }
        return WorkItemPlanningParentAggregateEvidence(
            commitmentID: commitment.id,
            desiredDeficit: desired,
            minimumDeficit: minimum
        )
    }

    private static func isTarget(_ source: WorkItemSource, id: UUID) -> Bool {
        switch source {
        case .projectStep(_, let stepID), .projectStepUnblock(_, let stepID):
            stepID == id
        case .standaloneWorkItem(let workItemID, _):
            workItemID == id
        case .routineOccurrence, .explicit:
            false
        }
    }
}

enum WorkItemPlanningRequestContract {
    static func targetCommitmentID(
        _ request: WorkItemPlanningRequest
    ) -> CommitmentID {
        CommitmentID(
            rawValue: "work-item-request:\(request.workItemID.uuidString.lowercased())"
        )
    }

    static func targetID(_ request: WorkItemPlanningRequest) -> WorkItemID {
        switch request.source {
        case .standaloneWorkItem(let workItemID, _):
            WorkItemID(rawValue: "work-item:\(workItemID.uuidString.lowercased())")
        case .projectStep(let workItemID, _, _):
            WorkItemID(rawValue: "project-step:\(workItemID.uuidString.lowercased())")
        }
    }

    static func acceptsFeasibility(
        plan: AllocationPlan,
        request: WorkItemPlanningRequest
    ) -> Bool {
        guard !plan.deficits.contains(where: {
            $0.tier == .required || $0.tier == .intendedMinimum
        }) else { return false }
        let targetGrants = plan.grants.filter {
            $0.workItemID == targetID(request)
        }
        guard !targetGrants.isEmpty,
              targetGrants.allSatisfy({ grant in
                  grant.commitmentID == targetCommitmentID(request)
                      && grant.workItemID == targetID(request)
                      && grant.scheduleCandidate == nil
                      && grant.amount.kind == .duration
              }) else { return false }
        var totalMinutes = 0
        for grant in targetGrants {
            guard case .duration(let duration) = grant.amount else { return false }
            let (sum, overflow) = totalMinutes.addingReportingOverflow(duration.minutes)
            guard !overflow else { return false }
            totalMinutes = sum
        }
        let targetDeficits = plan.deficits.filter {
            $0.commitmentID == targetCommitmentID(request)
        }
        let deficitMinutes = targetDeficits.reduce(0) { total, deficit in
            guard case .duration(let duration) = deficit.amount else { return Int.min }
            let (sum, overflow) = total.addingReportingOverflow(duration.minutes)
            return overflow ? Int.min : sum
        }
        guard deficitMinutes != Int.min else { return false }
        switch request.mode {
        case .completion, .allocation:
            return totalMinutes == request.planningDuration.minutes
                && deficitMinutes == 0
        case .buffer:
            return totalMinutes > 0
                && totalMinutes <= request.planningDuration.minutes
                && deficitMinutes == request.planningDuration.minutes - totalMinutes
        }
    }

    static func acceptsEvaluation(
        plan: AllocationPlan,
        request: WorkItemPlanningRequest
    ) -> Bool {
        if acceptsFeasibility(plan: plan, request: request) { return true }
        guard !plan.grants.contains(where: {
            $0.workItemID == targetID(request)
        }) else { return false }
        return plan.deficits.contains {
            $0.commitmentID == targetCommitmentID(request)
                && $0.amount == .duration(request.planningDuration)
        }
    }

    static func acceptsFeasibility(
        placement: PlacementDraft,
        request: WorkItemPlanningRequest
    ) -> Bool {
        let targetCandidates = placement.scheduleCandidates.filter {
            $0.workItemID == targetID(request)
        }
        guard acceptsFeasibility(plan: placement.allocationPlan, request: request),
              acceptsCandidateCount(targetCandidates.count, request: request),
              targetCandidates.allSatisfy({ candidate in
                  candidate.workItemID == targetID(request)
                      && candidateAmountMatches(candidate)
                      && request.selectedPeriod.start <= candidate.interval.start
                      && candidate.interval.end <= request.selectedPeriod.end
              }),
              targetCandidates.reduce(0, {
                  $0 + $1.interval.durationMinutes
              }) == grantedMinutes(placement.allocationPlan, request: request),
              placement.existingBlockChanges.isEmpty,
              placement.existingBlockCancellations.isEmpty else {
            return false
        }
        return true
    }

    static func acceptsEvaluation(
        placement: PlacementDraft,
        request: WorkItemPlanningRequest
    ) -> Bool {
        if acceptsFeasibility(placement: placement, request: request) { return true }
        return acceptsEvaluation(plan: placement.allocationPlan, request: request)
            && !placement.scheduleCandidates.contains(where: {
                $0.workItemID == targetID(request)
            })
            && placement.existingBlockChanges.isEmpty
            && placement.existingBlockCancellations.isEmpty
    }

    static func acceptsMutationProjection(
        allocationPlan: AllocationPlan,
        scheduleCandidates: [ScheduleCandidate],
        existingBlockChanges: [ExistingBlockChange],
        existingBlockCancellations: [ExistingBlockCancellation],
        request: WorkItemPlanningRequest
    ) -> Bool {
        guard acceptsFeasibility(plan: allocationPlan, request: request),
              acceptsCandidateCount(scheduleCandidates.count, request: request),
              scheduleCandidates.allSatisfy({ candidate in
                  candidate.workItemID == targetID(request)
                      && candidateAmountMatches(candidate)
                      && request.selectedPeriod.start <= candidate.interval.start
                      && candidate.interval.end <= request.selectedPeriod.end
              }),
              scheduleCandidates.reduce(0, {
                  $0 + $1.interval.durationMinutes
              }) == grantedMinutes(allocationPlan, request: request),
              existingBlockChanges.isEmpty,
              existingBlockCancellations.isEmpty else {
            return false
        }
        return true
    }

    static func accepts(
        creates: [Phase6PlanningCreateMutation],
        moves: [Phase6PlanningMoveMutation],
        cancellations: [Phase6PlanningCancellationMutation],
        request: WorkItemPlanningRequest
    ) -> Bool {
        guard acceptsCandidateCount(creates.count, request: request),
              moves.isEmpty,
              cancellations.isEmpty,
              creates.allSatisfy({ create in
                  create.workItemID == targetID(request)
                      && create.plannedMinutes == create.interval.durationMinutes
                      && request.selectedPeriod.start <= create.interval.start
                      && create.interval.end <= request.selectedPeriod.end
              }),
              acceptsPlannedMinutes(
                  creates.reduce(0, { $0 + $1.plannedMinutes }),
                  request: request
              ) else {
            return false
        }
        return creates.allSatisfy { create in
            switch (request.source, create.source) {
            case let (
                .standaloneWorkItem(workItemID, lifeAreaID),
                .standaloneWorkItem(createWorkItemID, createLifeAreaID)
            ):
                return workItemID == createWorkItemID && lifeAreaID == createLifeAreaID
            case let (
                .projectStep(workItemID, projectID, _),
                .project(createProjectID, stepID)
            ):
                return workItemID == stepID && projectID == createProjectID
            case (.standaloneWorkItem, _), (.projectStep, _):
                return false
            }
        }
    }

    private static func grantedMinutes(
        _ plan: AllocationPlan,
        request: WorkItemPlanningRequest
    ) -> Int {
        plan.grants.reduce(0) { total, grant in
            guard grant.workItemID == targetID(request),
                  case .duration(let duration) = grant.amount else { return total }
            return total + duration.minutes
        }
    }

    private static func candidateAmountMatches(
        _ candidate: ScheduleCandidate
    ) -> Bool {
        guard case .duration(let duration) = candidate.allocatedAmount else {
            return false
        }
        return duration.minutes == candidate.interval.durationMinutes
    }

    private static func acceptsPlannedMinutes(
        _ minutes: Int,
        request: WorkItemPlanningRequest
    ) -> Bool {
        switch request.mode {
        case .completion, .allocation:
            return minutes == request.planningDuration.minutes
        case .buffer:
            return minutes > 0 && minutes <= request.planningDuration.minutes
        }
    }

    private static func acceptsCandidateCount(
        _ count: Int,
        request: WorkItemPlanningRequest
    ) -> Bool {
        switch request.placement {
        case .singleBlock:
            return count == 1
        case .splitOptions:
            return count > 0
        }
    }
}

struct WorkItemPlanningRequestFeasibilityWitness: Equatable, Hashable, Sendable {
    let proposalID: PlanningProposalID
    let contentFingerprint: String
    let placement: PlacementDraft
}

enum WorkItemPlanningRequestProjection {
    static func project(
        _ fullProposal: PlanningProposal,
        scope: PlanningRevisionScope
    ) -> PlanningProposal? {
        guard let request = scope.workItemRequest else { return nil }
        let targetID = WorkItemPlanningRequestContract.targetID(request)
        let targetCandidates = fullProposal.scheduleCandidates.filter {
            $0.workItemID == targetID
        }
        let projection = PlacementDraft(
            allocationPlanKey: fullProposal.allocationPlanKey,
            allocationPlan: fullProposal.allocationPlan,
            scheduleCandidates: targetCandidates,
            existingBlockChanges: [],
            existingBlockCancellations: [],
            quality: fullProposal.quality,
            searchEvidence: fullProposal.searchEvidence
        )
        guard WorkItemPlanningRequestContract.acceptsMutationProjection(
            allocationPlan: projection.allocationPlan,
            scheduleCandidates: projection.scheduleCandidates,
            existingBlockChanges: projection.existingBlockChanges,
            existingBlockCancellations: projection.existingBlockCancellations,
            request: request
        ) else { return nil }

        let fullPlacement = PlacementDraft(
            allocationPlanKey: fullProposal.allocationPlanKey,
            allocationPlan: fullProposal.allocationPlan,
            scheduleCandidates: fullProposal.scheduleCandidates,
            existingBlockChanges: fullProposal.existingBlockChanges,
            existingBlockCancellations: fullProposal.existingBlockCancellations,
            quality: fullProposal.quality,
            searchEvidence: fullProposal.searchEvidence
        )
        let witnessFingerprint = PlacementIdentity.requestFeasibilityFingerprint(
            fullPlacement
        )
        let proposalID = PlacementIdentity.proposalID(
            revision: fullProposal.revision,
            placement: projection,
            workItemRequest: request,
            requestFeasibilityFingerprint: witnessFingerprint
        )
        return PlanningProposal(
            id: proposalID,
            revision: fullProposal.revision,
            allocationPlanKey: fullProposal.allocationPlanKey,
            allocationPlan: fullProposal.allocationPlan,
            scheduleCandidates: targetCandidates,
            existingBlockChanges: [],
            existingBlockCancellations: [],
            projectedState: nil,
            tradeoffs: fullProposal.tradeoffs,
            quality: fullProposal.quality,
            searchEvidence: fullProposal.searchEvidence,
            reasons: fullProposal.reasons,
            validation: fullProposal.validation,
            revisionScope: scope,
            requestFeasibilityWitness: WorkItemPlanningRequestFeasibilityWitness(
                proposalID: proposalID,
                contentFingerprint: witnessFingerprint,
                placement: fullPlacement
            )
        )
    }
}
