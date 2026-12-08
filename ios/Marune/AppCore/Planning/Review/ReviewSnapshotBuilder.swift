import Foundation

struct ReviewTargetResolver: Sendable {
    func resolve(
        source: ReviewCommitmentSource,
        period: DateInterval,
        selection: ReviewPeriodSelection,
        asOf: Date,
        intents: [ReviewPersistedIntentSnapshot],
        metadata: ReviewSourceMetadata?
    ) -> ReviewTargetEvidence {
        guard let commitmentSource = source.commitmentSource else {
            return .unavailable(.unsupportedSource)
        }
        // A target is a weekly number: a bounded intent holds a week, and a routine's target counts
        // per week. It says nothing about a month or a year, so no period but a week has one.
        guard selection.unit == .week else { return .unavailable(.noHistoricallyExactTarget) }
        let candidates = intents.filter { $0.intent.commitmentSource == commitmentSource }
        let bounded = candidates.filter {
            guard case .horizonOverride(let interval) = $0.intent.scope else { return false }
            if selection.isCurrentWeek {
                // This week's values as planning reads them: a value counts in the Monday week it
                // starts in, and this week's period starts on its Monday (step 1).
                return PlanningWeek.boundedRowIsCurrent(
                    start: interval.start,
                    end: interval.end,
                    at: asOf,
                    weekStart: period.start
                )
            }
            return interval.start <= period.start && interval.end >= period.end
                && $0.confirmedAt <= period.start
                && $0.createdAt <= period.start
                && $0.updatedAt <= period.start
        }
        // Of two values current this week, the one confirmed last applies, as in planning
        // (2026-11-24). A past week keeps calling two of them ambiguous.
        if selection.isCurrentWeek, let latest = bounded.max(by: Self.confirmedEarlier) {
            return .exact(
                target: latest.intent.policy.allocationTarget,
                provenance: .exactBoundedIntent
            )
        }
        if bounded.count > 1 { return .unavailable(.ambiguousIntent) }
        if let bounded = bounded.first {
            return .exact(
                target: bounded.intent.policy.allocationTarget,
                provenance: .exactBoundedIntent
            )
        }

        let persistent = candidates.filter { $0.intent.scope == .persistent }
        if persistent.count > 1 { return .unavailable(.ambiguousIntent) }
        // This week's goal of a routine is the one planning reads: its own weekly target, with the
        // 최소 of its stored default (step 1). A past week keeps the stored target.
        if selection.isCurrentWeek, case .routine = source,
           let metadata, let count = metadata.routineTargetOccurrences {
            let stored = persistent.first
            guard metadata.createdAt <= asOf, metadata.updatedAt <= asOf,
                  stored.map({ $0.confirmedAt <= asOf && $0.updatedAt <= asOf }) ?? true else {
                return .unavailable(.changedDuringOrAfterPeriod)
            }
            return .exact(
                target: Self.routineTarget(
                    count: count,
                    minimum: stored?.intent.policy.allocationTarget.minimum
                ),
                provenance: .unchangedRoutineFallback
            )
        }
        if let persistent = persistent.first {
            let exact: Bool
            if selection.isCurrentWeek {
                exact = persistent.confirmedAt <= asOf && persistent.updatedAt <= asOf
            } else {
                exact = persistent.confirmedAt <= period.start
                    && persistent.createdAt <= period.start
                    && persistent.updatedAt <= period.start
            }
            return exact
                ? .exact(
                    target: persistent.intent.policy.allocationTarget,
                    provenance: .unchangedPersistentIntent
                )
                : .unavailable(.changedDuringOrAfterPeriod)
        }

        guard case .routine = source,
              let metadata,
              let count = metadata.routineTargetOccurrences else {
            return .unavailable(.noHistoricallyExactTarget)
        }
        let exact: Bool
        if selection.isCurrentWeek {
            exact = metadata.createdAt <= asOf && metadata.updatedAt <= asOf
        } else {
            exact = metadata.createdAt <= period.start && metadata.updatedAt <= period.start
        }
        guard exact else { return .unavailable(.changedDuringOrAfterPeriod) }
        let target: AllocationTargetIntent
        if count > 0, let amount = try? TargetAmount.occurrences(count) {
            target = .desired(amount)
        } else {
            target = .none
        }
        return .exact(target: target, provenance: .unchangedRoutineFallback)
    }

    /// A routine's weekly count with a stored 최소, clamped to the count as planning clamps it.
    private static func routineTarget(count: Int, minimum: TargetAmount?) -> AllocationTargetIntent {
        guard count > 0, let desired = try? TargetAmount.occurrences(count) else { return .none }
        guard case .occurrences(let floor)? = minimum, floor.value > 0,
              let clamped = try? TargetAmount.occurrences(min(floor.value, count)),
              let band = try? AllocationTargetBand(minimum: clamped, desired: desired) else {
            return .desired(desired)
        }
        return .band(band)
    }

    /// The order the store reads two overrides of one item in: confirmation time, then the later
    /// period (`phase7ConfirmedLater`).
    private static func confirmedEarlier(
        _ lhs: ReviewPersistedIntentSnapshot,
        _ rhs: ReviewPersistedIntentSnapshot
    ) -> Bool {
        if lhs.confirmedAt != rhs.confirmedAt { return lhs.confirmedAt < rhs.confirmedAt }
        guard case .horizonOverride(let left) = lhs.intent.scope,
              case .horizonOverride(let right) = rhs.intent.scope else { return false }
        if left.start != right.start { return left.start < right.start }
        return left.end < right.end
    }
}

struct ReviewSnapshotBuilder: Sendable {
    func build(
        reality: Phase7FReviewReality,
        selection: ReviewPeriodSelection,
        period: DateInterval,
        asOf: Date
    ) throws -> ReviewSnapshot {
        let periodObservations = try PlanExecutionObserver().observe(
            snapshot: reality.periodSnapshot,
            asOf: asOf
        )
        let calibrationObservations = try PlanExecutionObserver().observe(
            snapshot: reality.calibrationSnapshot,
            asOf: asOf
        )
        let metadataBySource = Dictionary(
            uniqueKeysWithValues: reality.sources.map { ($0.source, $0) }
        )
        let intentSources = Set(reality.persistedIntents.compactMap {
            reviewSource($0.intent.commitmentSource)
        })

        let facts = periodObservations.observations.map { observation in
            fact(
                observation,
                title: reality.titlesByBlockID[observation.scheduledBlockID] ?? "일정",
                intentSources: intentSources
            )
        }.sorted(by: factOrder)
        let grouped = Dictionary(grouping: facts, by: \.source)
        let targetResolver = ReviewTargetResolver()
        let summaries = try grouped.keys.sorted {
            $0.canonicalOrderKey < $1.canonicalOrderKey
        }.map { source in
            let target = targetResolver.resolve(
                source: source,
                period: period,
                selection: selection,
                asOf: asOf,
                intents: reality.persistedIntents,
                metadata: metadataBySource[source]
            )
            return try summary(
                source: source,
                facts: grouped[source, default: []],
                target: target,
                metadata: metadataBySource[source],
                selection: selection
            )
        }

        let unlinked = periodObservations.unlinkedEvidence.map {
            UnlinkedExecutionReviewFact(
                recordID: $0.recordID,
                state: $0.state,
                projectStepID: $0.projectStepID,
                routineID: $0.routineID
            )
        }.sorted { $0.recordID.uuidString < $1.recordID.uuidString }
        let calibrationFacts = try calibrationFacts(
            observations: calibrationObservations,
            shortenedRecordIDs: Set(reality.calibrationSnapshot.executions.filter {
                ($0.durationVariant ?? .normal) != .normal
            }.map(\.id)),
            metadata: reality.sources
        )
        let areaBlocks = areaTimeBlocks(reality: reality, facts: facts)
        let areaTime = AreaTimeShareCalculator().areaTime(blocks: areaBlocks, areas: reality.lifeAreas)
        let workCards = makeWorkCards(
            reality: reality,
            areaBlocks: areaBlocks,
            countedBlockIDs: areaTime.countedBlockIDs,
            observations: periodObservations,
            selection: selection,
            period: period,
            asOf: asOf
        )
        let revision = Phase7FReviewIdentity.reviewRevision(
            period: period,
            selection: selection,
            asOf: asOf,
            planningRevision: reality.planningSnapshot.revision,
            summaries: summaries,
            facts: facts,
            unlinked: unlinked,
            calibrations: calibrationFacts
        )
        let suggestions = try suggestions(
            facts: calibrationFacts,
            metadata: reality.sources,
            period: period,
            selection: selection,
            asOf: asOf,
            revision: revision,
            planningSnapshot: reality.planningSnapshot,
            planningScope: reality.planningRevisionScope
        )
        var diagnostics = periodObservations.diagnostics.map(ReviewDiagnostic.execution)
        diagnostics += summaries.compactMap { summary in
            guard case .unavailable(let reason) = summary.targetEvidence else { return nil }
            return .targetUnavailable(summary.source, reason)
        }
        return ReviewSnapshot(
            period: period,
            periodSelection: selection,
            generatedAsOf: asOf,
            reviewRevision: revision,
            basedOnPlanningRevision: reality.planningSnapshot.revision,
            commitmentSummaries: summaries,
            planExecutionFacts: facts,
            unlinkedExecution: unlinked,
            areaTime: areaTime,
            calibrationFacts: calibrationFacts,
            calibrationSuggestions: suggestions,
            diagnostics: diagnostics,
            workCards: workCards
        )
    }

    /// Joins each period block with its outcome. Which blocks count, and how, is the
    /// calculator's rule.
    private func areaTimeBlocks(
        reality: Phase7FReviewReality,
        facts: [PlanExecutionReviewFact]
    ) -> [AreaTimeBlock] {
        let factsByBlockID = Dictionary(
            facts.map { ($0.scheduledBlockID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return reality.periodSnapshot.scheduledBlocks.compactMap { block -> AreaTimeBlock? in
            guard let fact = factsByBlockID[block.id] else { return nil }
            return AreaTimeBlock(
                blockID: block.id,
                kind: block.kind,
                planState: block.planState,
                approvalSource: block.approvalSource,
                lifeAreaID: reality.lifeAreaIDsByBlockID[block.id],
                plannedMinutes: fact.plannedDuration.minutes,
                outcome: fact.outcome,
                observedMinutes: fact.observedDuration?.minutes
            )
        }
    }

    /// Gives each block the share of time counts its owner and, for a completed routine
    /// occurrence, its size, then lets the calculator count the cards. The owner is read from the
    /// block's own routine and project ids and not from a fact's source, which becomes the step
    /// when an intent exists for it. A size is the one the record was written with, else the one of
    /// the occurrence, else 평소.
    private func makeWorkCards(
        reality: Phase7FReviewReality,
        areaBlocks: [AreaTimeBlock],
        countedBlockIDs: Set<UUID>,
        observations: PlanExecutionObservationSet,
        selection: ReviewPeriodSelection,
        period: DateInterval,
        asOf: Date
    ) -> ReviewWorkCards {
        var ownerByBlockID = [UUID: ReviewWorkBlockOwner]()
        for block in reality.periodSnapshot.scheduledBlocks {
            if block.kind == .routineOccurrence, let routineID = block.routineID {
                ownerByBlockID[block.id] = .routine(routineID)
            } else if block.kind == .projectStepWork, let projectID = block.projectID {
                ownerByBlockID[block.id] = .project(projectID)
            }
        }
        var completedRecordByBlockID = [UUID: UUID]()
        for observation in observations.observations {
            if case .explicitlyCompleted(let recordID) = observation.completion {
                completedRecordByBlockID[observation.scheduledBlockID] = recordID
            }
        }
        var variantByRecordID = [UUID: RoutineDurationVariant]()
        for execution in reality.periodSnapshot.executions {
            if let variant = execution.durationVariant { variantByRecordID[execution.id] = variant }
        }
        let blocks = areaBlocks.map { block -> ReviewWorkBlock in
            let owner = ownerByBlockID[block.blockID] ?? .other
            var size: RoutineDurationVariant?
            if case .routine = owner, block.outcome == .completed {
                size = completedRecordByBlockID[block.blockID].flatMap { variantByRecordID[$0] }
                    ?? reality.routineVariantsByBlockID[block.blockID]
                    ?? .normal
            }
            return ReviewWorkBlock(block: block, owner: owner, size: size)
        }
        return ReviewWorkCardsCalculator().cards(
            sources: reality.workSources,
            blocks: blocks,
            countedBlockIDs: countedBlockIDs,
            period: period,
            isCurrentPeriod: selection.isCurrentPeriod,
            asOf: asOf
        )
    }

    private func fact(
        _ observation: PlanExecutionObservation,
        title: String,
        intentSources: Set<ReviewCommitmentSource>
    ) -> PlanExecutionReviewFact {
        let source = reviewSource(
            observation.source,
            fallbackBlockID: observation.scheduledBlockID,
            intentSources: intentSources
        )
        let outcome: PlanExecutionReviewOutcome
        if case .observed(let evidence) = observation.executionEvidence, evidence.isOngoing {
            outcome = .ongoing
        } else if case .conflicting = observation.executionEvidence {
            outcome = .conflicting
        } else {
            switch observation.completion {
            case .explicitlyCompleted: outcome = .completed
            case .explicitlyPartial: outcome = .partial
            case .explicitlyNotExecuted: outcome = .explicitlyNotDone
            case .unknown: outcome = .unknown
            }
        }
        return PlanExecutionReviewFact(
            scheduledBlockID: observation.scheduledBlockID,
            source: source,
            displayTitle: title,
            plannedInterval: observation.plannedInterval,
            plannedDuration: observation.plannedDuration,
            observedStart: observation.timing?.earliestObservedStart,
            observedEnd: observation.timing?.latestObservedEnd,
            observedDuration: observation.duration?.observed,
            startDeviation: observation.timing?.startDeviation,
            endDeviation: observation.timing?.endDeviation,
            outcome: outcome
        )
    }

    private func summary(
        source: ReviewCommitmentSource,
        facts: [PlanExecutionReviewFact],
        target: ReviewTargetEvidence,
        metadata: ReviewSourceMetadata?,
        selection: ReviewPeriodSelection
    ) throws -> CommitmentReviewSummary {
        let duration = try durationBuckets(facts)
        let unresolved = facts.contains {
            $0.outcome == .unknown || $0.outcome == .conflicting || $0.outcome == .ongoing
                || (($0.outcome == .completed || $0.outcome == .partial)
                    && $0.observedDuration == nil)
        }
        let completeness: ReviewCoverageCompleteness = unresolved
            ? .incomplete
            : (selection.isCurrentPeriod ? .provisional : .exact)
        let coverage: ReviewCoverage
        let delta: ReviewTargetDelta?
        switch target {
        case .unavailable:
            coverage = .factualOnly(duration)
            delta = nil
        case .exact(let intent, _):
            switch intent.desired?.kind {
            case .duration:
                coverage = .duration(duration)
                delta = unresolved ? nil : try targetDelta(
                    intent,
                    realized: .duration(try duration.completedActual.adding(duration.partialActual))
                )
            case .occurrences:
                let occurrences = occurrenceBuckets(facts)
                coverage = .occurrences(occurrences)
                delta = unresolved ? nil : try targetDelta(
                    intent,
                    realized: .occurrences(try PlanningOccurrenceCount(occurrences.completed))
                )
            case nil:
                coverage = .factualOnly(duration)
                delta = nil
            }
        }
        return CommitmentReviewSummary(
            source: source,
            displayTitle: metadata?.displayTitle ?? facts.first?.displayTitle ?? "일정",
            targetEvidence: target,
            coverage: coverage,
            targetDelta: delta,
            completeness: completeness
        )
    }

    private func durationBuckets(
        _ facts: [PlanExecutionReviewFact]
    ) throws -> DurationReviewBuckets {
        func sum(_ values: [PlanningDuration]) throws -> PlanningDuration {
            var total = 0
            for value in values {
                let next = total.addingReportingOverflow(value.minutes)
                guard !next.overflow else { throw PlanningError.quantityOverflow }
                total = next.partialValue
            }
            return try PlanningDuration(minutes: total)
        }
        return DurationReviewBuckets(
            planned: try sum(facts.map(\.plannedDuration)),
            completedActual: try sum(facts.compactMap {
                $0.outcome == .completed ? $0.observedDuration : nil
            }),
            partialActual: try sum(facts.compactMap {
                $0.outcome == .partial ? $0.observedDuration : nil
            }),
            explicitlyNotDonePlanned: try sum(facts.compactMap {
                $0.outcome == .explicitlyNotDone ? $0.plannedDuration : nil
            }),
            unknownPlanned: try sum(facts.compactMap {
                $0.outcome == .unknown ? $0.plannedDuration : nil
            }),
            conflictingPlanned: try sum(facts.compactMap {
                $0.outcome == .conflicting ? $0.plannedDuration : nil
            }),
            ongoingObserved: try sum(facts.compactMap {
                $0.outcome == .ongoing ? $0.observedDuration : nil
            })
        )
    }

    private func occurrenceBuckets(
        _ facts: [PlanExecutionReviewFact]
    ) -> OccurrenceReviewBuckets {
        OccurrenceReviewBuckets(
            planned: facts.count,
            completed: facts.filter { $0.outcome == .completed }.count,
            partial: facts.filter { $0.outcome == .partial }.count,
            explicitlyNotDone: facts.filter { $0.outcome == .explicitlyNotDone }.count,
            unknown: facts.filter { $0.outcome == .unknown }.count,
            conflicting: facts.filter { $0.outcome == .conflicting }.count,
            ongoing: facts.filter { $0.outcome == .ongoing }.count
        )
    }

    private func targetDelta(
        _ intent: AllocationTargetIntent,
        realized: TargetAmount
    ) throws -> ReviewTargetDelta {
        ReviewTargetDelta(
            minimumDeficit: try intent.minimum?.deficit(after: realized),
            desiredDeficit: try intent.desired?.deficit(after: realized)
        )
    }

    private func calibrationFacts(
        observations: PlanExecutionObservationSet,
        shortenedRecordIDs: Set<UUID>,
        metadata: [ReviewSourceMetadata]
    ) throws -> [DurationCalibrationFact] {
        let pairs: [(DurationCalibrationSource, ReviewSourceMetadata)] = metadata.compactMap {
            guard let source = calibrationSource($0.source) else { return nil }
            return (source, $0)
        }
        let metadataByCalibration = Dictionary(uniqueKeysWithValues: pairs)
        var samples = [DurationCalibrationSource: [DurationCalibrationSample]]()
        for observation in observations.observations {
            // A shortened occurrence says nothing about how long a normal one takes.
            guard case .explicitlyCompleted(let recordID) = observation.completion,
                  !shortenedRecordIDs.contains(recordID),
                  case .observed(let evidence) = observation.executionEvidence,
                  !evidence.isOngoing,
                  evidence.sources.allSatisfy(Self.isDurationCalibrationEvidence),
                  let duration = observation.duration?.observed,
                  duration.minutes > 0,
                  let source = calibrationSource(observation.source) else { continue }
            samples[source, default: []].append(DurationCalibrationSample(
                evidenceID: recordID,
                duration: duration
            ))
        }
        // A task's completed pieces are one sample, their observed minutes summed, so a task done in
        // pieces is not offered one piece's length (박건, 2026-11-26). A routine's occurrences stay a
        // sample each.
        for (source, pieces) in samples where pieces.count > 1 {
            if case .routine = source { continue }
            samples[source] = [try Self.taskSample(pieces)]
        }
        return try metadataByCalibration.keys.sorted {
            $0.canonicalOrderKey < $1.canonicalOrderKey
        }.compactMap { source in
            guard let metadata = metadataByCalibration[source],
                  let nominal = metadata.currentDuration,
                  nominal.minutes > 0 else { return nil }
            let evaluation = try DurationCalibrationPolicy().evaluate(
                nominal: nominal,
                samples: samples[source, default: []]
            )
            return DurationCalibrationFact(
                source: source,
                displayTitle: metadata.displayTitle,
                currentDuration: nominal,
                samples: evaluation.samples,
                observedMedian: evaluation.medianDuration,
                confidence: evaluation.confidence
            )
        }
    }

    /// A task's pieces as one sample: their observed minutes summed, under the first record's ID in
    /// canonical order, so the sample does not depend on the order the pieces are read in.
    private static func taskSample(
        _ pieces: [DurationCalibrationSample]
    ) throws -> DurationCalibrationSample {
        let ordered = pieces.sorted { $0.evidenceID.uuidString < $1.evidenceID.uuidString }
        let total = try ordered.dropFirst().reduce(ordered[0].duration) { try $0.adding($1.duration) }
        return DurationCalibrationSample(evidenceID: ordered[0].evidenceID, duration: total)
    }

    private static func isDurationCalibrationEvidence(
        _ evidence: ExecutionEvidenceSource
    ) -> Bool {
        let source: ExecutionSource
        switch evidence {
        case .record(_, let value), .session(_, let value): source = value
        }
        return switch source {
        case .exactTimer, .manualDuration: true
        case .plannedPercentageEstimate, .importedFixedEventAttendance, .unknown: false
        }
    }

    private func suggestions(
        facts: [DurationCalibrationFact],
        metadata: [ReviewSourceMetadata],
        period: DateInterval,
        selection: ReviewPeriodSelection,
        asOf: Date,
        revision: ReviewRevision,
        planningSnapshot: PlanningSnapshot,
        planningScope: PlanningRevisionScope
    ) throws -> [DurationCalibrationSuggestion] {
        let pairs: [(DurationCalibrationSource, ReviewSourceMetadata)] = metadata.compactMap {
            guard let source = calibrationSource($0.source) else { return nil }
            return (source, $0)
        }
        let metadataBySource = Dictionary(uniqueKeysWithValues: pairs)
        return try facts.compactMap { fact in
            guard let metadata = metadataBySource[fact.source],
                  metadata.lifecycle == .eligible else { return nil }
            let evaluation = try DurationCalibrationPolicy().evaluate(
                nominal: fact.currentDuration,
                samples: fact.samples
            )
            guard evaluation.samples.count >= 3,
                  evaluation.confidence == .high,
                  evaluation.planningDuration != fact.currentDuration,
                  evaluation.nominalIsOutsideConsistencyBand,
                  let median = evaluation.medianDuration else { return nil }
            let evidence = Phase7FReviewIdentity.evidenceFingerprint(
                source: fact.source,
                samples: evaluation.samples
            )
            let sourceValue = Phase7FReviewIdentity.sourceValueFingerprint(metadata: metadata)
            return DurationCalibrationSuggestion(
                id: Phase7FReviewIdentity.suggestionID(
                    source: fact.source,
                    current: fact.currentDuration,
                    suggested: evaluation.planningDuration,
                    reviewRevision: revision,
                    planningRevision: planningSnapshot.revision,
                    evidence: evidence,
                    sourceValue: sourceValue
                ),
                source: fact.source,
                displayTitle: fact.displayTitle,
                currentDuration: fact.currentDuration,
                suggestedDuration: evaluation.planningDuration,
                evidenceCount: evaluation.samples.count,
                observedMedian: median,
                confidence: evaluation.confidence,
                reviewPeriod: period,
                periodSelection: selection,
                generatedAsOf: asOf,
                reviewRevision: revision,
                basedOnPlanningRevision: planningSnapshot.revision,
                planningRevisionScope: planningScope,
                evidenceFingerprint: evidence,
                sourceValueFingerprint: sourceValue
            )
        }.sorted { $0.source.canonicalOrderKey < $1.source.canonicalOrderKey }
    }

    private func reviewSource(
        _ source: PlanExecutionSourceSnapshot,
        fallbackBlockID: UUID,
        intentSources: Set<ReviewCommitmentSource>
    ) -> ReviewCommitmentSource {
        switch source {
        case .project(let projectID, let stepID):
            if projectID == nil, let stepID { return .workItem(stepID) }
            if let stepID, intentSources.contains(.workItem(stepID)) {
                return .workItem(stepID)
            }
            if let stepID, intentSources.contains(.projectStep(stepID)) {
                return .projectStep(stepID)
            }
            if let projectID { return .project(projectID) }
            if let stepID { return .projectStep(stepID) }
        case .routine(let routineID):
            if let routineID { return .routine(routineID) }
        case .scheduledBlock:
            break
        }
        return .scheduledBlock(fallbackBlockID)
    }

    private func reviewSource(_ source: CommitmentSource) -> ReviewCommitmentSource? {
        switch source {
        case .lifeArea: nil
        case .project(let id): .project(id)
        case .projectStep(let id): .projectStep(id)
        case .workItem(let id): .workItem(id)
        case .routine(let id): .routine(id)
        case .explicit(let id): .scheduledBlock(id)
        }
    }

    private func calibrationSource(
        _ source: ReviewCommitmentSource
    ) -> DurationCalibrationSource? {
        switch source {
        case .projectStep(let id): .projectStep(id)
        case .workItem(let id): .workItem(id)
        case .routine(let id): .routine(id)
        case .project, .scheduledBlock: nil
        }
    }

    private func calibrationSource(
        _ source: PlanExecutionSourceSnapshot
    ) -> DurationCalibrationSource? {
        switch source {
        case .project(_, let stepID): stepID.map(DurationCalibrationSource.workItem)
        case .routine(let routineID): routineID.map(DurationCalibrationSource.routine)
        case .scheduledBlock: nil
        }
    }

    private func factOrder(_ lhs: PlanExecutionReviewFact, _ rhs: PlanExecutionReviewFact) -> Bool {
        if lhs.plannedInterval.start != rhs.plannedInterval.start {
            return lhs.plannedInterval.start < rhs.plannedInterval.start
        }
        if lhs.plannedInterval.end != rhs.plannedInterval.end {
            return lhs.plannedInterval.end < rhs.plannedInterval.end
        }
        return lhs.scheduledBlockID.uuidString < rhs.scheduledBlockID.uuidString
    }
}

private extension PlanningDuration {
    func adding(_ other: PlanningDuration) throws -> PlanningDuration {
        let next = minutes.addingReportingOverflow(other.minutes)
        guard !next.overflow else { throw PlanningError.quantityOverflow }
        return try PlanningDuration(minutes: next.partialValue)
    }
}
