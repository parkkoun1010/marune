import Foundation

struct PlanExecutionObserver: PlanExecutionObserving, Sendable {
    func observe(
        snapshot: PlanningSnapshot,
        asOf: Date
    ) throws -> PlanExecutionObservationSet {
        let blocks = snapshot.scheduledBlocks.sorted(by: Self.blockOrder)
        try Self.requireUnique(
            blocks.map(\.id),
            error: PlanExecutionObservationError.duplicateScheduledBlockID
        )
        let executions = snapshot.executions.sorted(by: Self.executionOrder)
        try Self.requireUnique(
            executions.map(\.id),
            error: PlanExecutionObservationError.duplicateExecutionRecordID
        )

        let blockIDs = Set(blocks.map(\.id))
        var linked = [UUID: [PlanningSnapshotExecution]]()
        var unlinked: [UnlinkedExecutionEvidence] = []
        var diagnostics: [ExecutionObservationDiagnostic] = []

        for execution in executions {
            if let blockID = execution.scheduledBlockID, blockIDs.contains(blockID) {
                linked[blockID, default: []].append(execution)
                continue
            }

            if let missingID = execution.scheduledBlockID {
                diagnostics.append(.missingReferencedScheduledBlock(
                    recordID: execution.id,
                    scheduledBlockID: missingID
                ))
            }
            let resolved = Self.resolve(execution, asOf: asOf)
            diagnostics.append(contentsOf: resolved.diagnostics)
            unlinked.append(UnlinkedExecutionEvidence(
                recordID: execution.id,
                declaredScheduledBlockID: execution.scheduledBlockID,
                source: execution.source,
                state: execution.state,
                routineID: execution.routineID,
                projectStepID: execution.projectStepID,
                evidence: resolved.summary,
                completion: resolved.completion
            ))
        }

        var observations: [PlanExecutionObservation] = []
        observations.reserveCapacity(blocks.count)
        for block in blocks {
            guard block.plannedStart < block.plannedEnd else {
                throw PlanExecutionObservationError.invalidPlannedInterval(block.id)
            }
            let plannedInterval = DateInterval(
                start: block.plannedStart,
                end: block.plannedEnd
            )
            let plannedDuration = try Self.duration(
                seconds: block.plannedEnd.timeIntervalSince(block.plannedStart)
            )
            let records = (linked[block.id] ?? []).sorted(by: Self.executionOrder)

            let summary: ExecutionEvidenceSummary
            let completion: CompletionEvidence
            let timing: ExecutionTimingObservation?
            let duration: ExecutionDurationObservation?

            if records.isEmpty {
                summary = .none
                completion = .unknown
                timing = nil
                duration = nil
            } else if records.count > 1 {
                let recordIDs = records.map(\.id).sorted(by: Self.uuidOrder)
                let sources = records.map {
                    ExecutionEvidenceSource.record(id: $0.id, source: $0.source)
                }.sorted { $0.canonicalOrderKey < $1.canonicalOrderKey }
                summary = .conflicting(ConflictingExecutionEvidence(
                    recordIDs: recordIDs,
                    sources: sources
                ))
                completion = .unknown
                timing = nil
                duration = nil
                diagnostics.append(.duplicateLinkedRecords(
                    scheduledBlockID: block.id,
                    recordIDs: recordIDs
                ))
            } else {
                let resolved = Self.resolve(records[0], asOf: asOf)
                summary = resolved.summary
                completion = resolved.completion
                diagnostics.append(contentsOf: resolved.diagnostics)
                timing = Self.timing(
                    intervals: resolved.intervals,
                    planned: plannedInterval
                )
                if let observed = resolved.observedDuration {
                    duration = ExecutionDurationObservation(
                        planned: plannedDuration,
                        observed: observed,
                        deviation: TimeSlack(
                            minutes: observed.minutes - plannedDuration.minutes
                        )
                    )
                } else {
                    duration = nil
                }
            }

            observations.append(PlanExecutionObservation(
                scheduledBlockID: block.id,
                source: Self.source(for: block),
                plannedInterval: plannedInterval,
                plannedDuration: plannedDuration,
                executionEvidence: summary,
                timing: timing,
                duration: duration,
                completion: completion,
                observedAsOf: asOf
            ))
        }

        return PlanExecutionObservationSet(
            revision: snapshot.revision,
            asOf: asOf,
            observations: observations,
            unlinkedEvidence: unlinked.sorted { Self.uuidOrder($0.recordID, $1.recordID) },
            diagnostics: diagnostics
        )
    }

    private struct ResolvedRecord {
        let summary: ExecutionEvidenceSummary
        let completion: CompletionEvidence
        let intervals: [DateInterval]
        let observedDuration: PlanningDuration?
        let diagnostics: [ExecutionObservationDiagnostic]
    }

    private static func resolve(
        _ record: PlanningSnapshotExecution,
        asOf: Date
    ) -> ResolvedRecord {
        let completion = completion(for: record)
        guard completion.isValid else {
            return conflict(record, diagnostics: [.inconsistentRecordEvidence(
                recordID: record.id
            )])
        }

        if record.state == .notDone {
            guard record.sessions.isEmpty,
                  !record.hasActiveSession,
                  record.actualDurationSeconds == 0 else {
                return conflict(record, diagnostics: [.inconsistentRecordEvidence(
                    recordID: record.id
                )])
            }
            return ResolvedRecord(
                summary: .explicitlyNotExecuted(ExplicitNonExecutionEvidence(
                    recordID: record.id,
                    source: record.source
                )),
                completion: completion.value,
                intervals: [],
                observedDuration: .zero,
                diagnostics: []
            )
        }

        if record.source == .exactTimer {
            return resolveTimer(record, completion: completion.value, asOf: asOf)
        }
        return resolveRecordSummary(record, completion: completion.value)
    }

    private static func resolveTimer(
        _ record: PlanningSnapshotExecution,
        completion: CompletionEvidence,
        asOf: Date
    ) -> ResolvedRecord {
        let sessions = record.sessions.sorted(by: sessionOrder)
        let open = sessions.filter { $0.endedAt == nil }
        guard !sessions.isEmpty,
              sessions.allSatisfy({ $0.source == .exactTimer && $0.durationSeconds >= 0 }),
              open.count <= 1,
              record.hasActiveSession == (open.count == 1) else {
            return conflict(record, diagnostics: [.inconsistentRecordEvidence(
                recordID: record.id
            )])
        }

        var intervals: [(id: UUID, interval: DateInterval)] = []
        var diagnostics: [ExecutionObservationDiagnostic] = []
        for session in sessions {
            let end = session.endedAt ?? asOf
            guard session.startedAt <= end else {
                diagnostics.append(.invalidExecutionInterval(
                    recordID: record.id,
                    evidenceID: session.id
                ))
                continue
            }
            if let storedEnd = session.endedAt {
                let exactSeconds = Int(storedEnd.timeIntervalSince(session.startedAt).rounded())
                guard exactSeconds == session.durationSeconds else {
                    diagnostics.append(.invalidExecutionInterval(
                        recordID: record.id,
                        evidenceID: session.id
                    ))
                    continue
                }
            } else if session.durationSeconds != 0 {
                diagnostics.append(.invalidExecutionInterval(
                    recordID: record.id,
                    evidenceID: session.id
                ))
                continue
            }
            intervals.append((session.id, DateInterval(start: session.startedAt, end: end)))
        }
        guard diagnostics.isEmpty else {
            return conflict(record, diagnostics: diagnostics)
        }

        let normalized = normalize(intervals)
        if normalized.hadOverlap {
            diagnostics.append(.overlappingIntervalsNormalized(
                recordID: record.id,
                sessionIDs: sessions.map(\.id).sorted(by: uuidOrder)
            ))
        }
        let observedSeconds = normalized.intervals.reduce(0.0) {
            $0 + $1.duration
        }
        let sources = ([ExecutionEvidenceSource.record(id: record.id, source: record.source)]
            + sessions.map { .session(id: $0.id, source: $0.source) })
            .sorted { $0.canonicalOrderKey < $1.canonicalOrderKey }
        return ResolvedRecord(
            summary: .observed(ObservedExecutionEvidence(
                recordID: record.id,
                sources: sources,
                normalizedIntervals: normalized.intervals,
                isOngoing: !open.isEmpty
            )),
            completion: completion,
            intervals: normalized.intervals,
            observedDuration: try? duration(seconds: observedSeconds),
            diagnostics: diagnostics
        )
    }

    private static func resolveRecordSummary(
        _ record: PlanningSnapshotExecution,
        completion: CompletionEvidence
    ) -> ResolvedRecord {
        guard record.sessions.isEmpty,
              !record.hasActiveSession,
              record.state != .inProgress,
              record.actualDurationSeconds.map({ $0 >= 0 }) ?? true else {
            return conflict(record, diagnostics: [.inconsistentRecordEvidence(
                recordID: record.id
            )])
        }

        let intervals: [DateInterval]
        switch (record.actualStart, record.actualEnd) {
        case (nil, nil):
            intervals = []
        case let (start?, end?) where start <= end:
            intervals = [DateInterval(start: start, end: end)]
        default:
            return conflict(record, diagnostics: [.invalidExecutionInterval(
                recordID: record.id,
                evidenceID: record.id
            )])
        }

        return ResolvedRecord(
            summary: .observed(ObservedExecutionEvidence(
                recordID: record.id,
                sources: [.record(id: record.id, source: record.source)],
                normalizedIntervals: intervals,
                isOngoing: false
            )),
            completion: completion,
            intervals: intervals,
            observedDuration: record.actualDurationSeconds.flatMap {
                try? duration(seconds: TimeInterval($0))
            },
            diagnostics: []
        )
    }

    private static func conflict(
        _ record: PlanningSnapshotExecution,
        diagnostics: [ExecutionObservationDiagnostic]
    ) -> ResolvedRecord {
        let sources = ([ExecutionEvidenceSource.record(id: record.id, source: record.source)]
            + record.sessions.map { .session(id: $0.id, source: $0.source) })
            .sorted { $0.canonicalOrderKey < $1.canonicalOrderKey }
        return ResolvedRecord(
            summary: .conflicting(ConflictingExecutionEvidence(
                recordIDs: [record.id],
                sources: sources
            )),
            completion: .unknown,
            intervals: [],
            observedDuration: nil,
            diagnostics: diagnostics
        )
    }

    private struct CompletionResolution {
        let value: CompletionEvidence
        let isValid: Bool
    }

    private static func completion(
        for record: PlanningSnapshotExecution
    ) -> CompletionResolution {
        switch record.state {
        case .inProgress:
            return CompletionResolution(value: .unknown, isValid: !record.isFinalized)
        case .completed:
            return CompletionResolution(
                value: .explicitlyCompleted(recordID: record.id),
                isValid: record.isFinalized
            )
        case .partial:
            return CompletionResolution(
                value: .explicitlyPartial(recordID: record.id),
                isValid: record.isFinalized
            )
        case .notDone:
            return CompletionResolution(
                value: .explicitlyNotExecuted(recordID: record.id),
                isValid: record.isFinalized
            )
        }
    }

    private struct NormalizedIntervals {
        let intervals: [DateInterval]
        let hadOverlap: Bool
    }

    private static func normalize(
        _ values: [(id: UUID, interval: DateInterval)]
    ) -> NormalizedIntervals {
        let sorted = values.sorted {
            if $0.interval.start != $1.interval.start {
                return $0.interval.start < $1.interval.start
            }
            if $0.interval.end != $1.interval.end {
                return $0.interval.end < $1.interval.end
            }
            return uuidOrder($0.id, $1.id)
        }
        var result: [DateInterval] = []
        var hadOverlap = false
        for value in sorted {
            guard let last = result.last else {
                result.append(value.interval)
                continue
            }
            if value.interval.start <= last.end {
                if value.interval.start < last.end { hadOverlap = true }
                result[result.count - 1] = DateInterval(
                    start: last.start,
                    end: max(last.end, value.interval.end)
                )
            } else {
                result.append(value.interval)
            }
        }
        return NormalizedIntervals(intervals: result, hadOverlap: hadOverlap)
    }

    private static func timing(
        intervals: [DateInterval],
        planned: DateInterval
    ) -> ExecutionTimingObservation? {
        guard let start = intervals.map(\.start).min(),
              let end = intervals.map(\.end).max(),
              let span = try? duration(seconds: end.timeIntervalSince(start)) else {
            return nil
        }
        return ExecutionTimingObservation(
            earliestObservedStart: start,
            latestObservedEnd: end,
            observedSpan: span,
            startDeviation: TimeSlack(
                minutes: wholeMinutes(start.timeIntervalSince(planned.start))
            ),
            endDeviation: TimeSlack(
                minutes: wholeMinutes(end.timeIntervalSince(planned.end))
            )
        )
    }

    private static func source(
        for block: PlanningSnapshotScheduledBlock
    ) -> PlanExecutionSourceSnapshot {
        if block.kind == .projectStepWork
            || block.projectID != nil
            || block.projectStepID != nil {
            return .project(
                projectID: block.projectID,
                projectStepID: block.projectStepID
            )
        }
        if block.kind == .routineOccurrence || block.routineID != nil {
            return .routine(routineID: block.routineID)
        }
        return .scheduledBlock(
            kind: block.kind,
            lifeAreaID: block.lifeAreaID,
            activityCategoryID: block.activityCategoryID
        )
    }

    private static func duration(seconds: TimeInterval) throws -> PlanningDuration {
        try PlanningDuration(minutes: wholeMinutes(seconds))
    }

    private static func wholeMinutes(_ seconds: TimeInterval) -> Int {
        Int(seconds) / 60
    }

    private static func requireUnique(
        _ ids: [UUID],
        error: (UUID) -> PlanExecutionObservationError
    ) throws {
        var seen = Set<UUID>()
        for id in ids where !seen.insert(id).inserted {
            throw error(id)
        }
    }

    private static func blockOrder(
        _ lhs: PlanningSnapshotScheduledBlock,
        _ rhs: PlanningSnapshotScheduledBlock
    ) -> Bool {
        if lhs.plannedStart != rhs.plannedStart { return lhs.plannedStart < rhs.plannedStart }
        if lhs.plannedEnd != rhs.plannedEnd { return lhs.plannedEnd < rhs.plannedEnd }
        return uuidOrder(lhs.id, rhs.id)
    }

    private static func executionOrder(
        _ lhs: PlanningSnapshotExecution,
        _ rhs: PlanningSnapshotExecution
    ) -> Bool {
        if lhs.scheduledBlockID != rhs.scheduledBlockID {
            return (lhs.scheduledBlockID?.uuidString ?? "")
                < (rhs.scheduledBlockID?.uuidString ?? "")
        }
        return uuidOrder(lhs.id, rhs.id)
    }

    private static func sessionOrder(
        _ lhs: PlanningSnapshotExecutionSession,
        _ rhs: PlanningSnapshotExecutionSession
    ) -> Bool {
        if lhs.startedAt != rhs.startedAt { return lhs.startedAt < rhs.startedAt }
        if lhs.endedAt != rhs.endedAt {
            return (lhs.endedAt ?? .distantFuture) < (rhs.endedAt ?? .distantFuture)
        }
        return uuidOrder(lhs.id, rhs.id)
    }

    private static func uuidOrder(_ lhs: UUID, _ rhs: UUID) -> Bool {
        lhs.uuidString < rhs.uuidString
    }
}
