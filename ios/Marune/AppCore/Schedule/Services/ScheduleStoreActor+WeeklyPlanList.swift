import Foundation
import SwiftData

/// Everything the weekly list shows, as plain values (step 1 S4): every routine that is not
/// archived, every open project (집중, 유지, 보류) with its remaining tasks, the standalone remaining
/// tasks, and the stored defaults and this week's values. `WeeklyPlanListBuilder` turns it into rows.
struct WeeklyPlanListSource: Equatable, Sendable {
    struct Routine: Equatable, Sendable {
        let id: UUID
        let title: String
        let pace: PaceState
        let targetOccurrencesPerWeek: Int
        let sortOrder: Int
        let createdAt: Date
        /// Linked to a 보류, 완료, or archived project, so planning gives it nothing (2026-11-21)
        /// unless its own value for this week wakes it (S8).
        let restsWithProject: Bool
        /// Its occurrences of this week done (a finalized 완료 record) and placed (a planned block
        /// not over yet, with no finalized record), as planning counts its coverage (S5).
        var doneThisWeek = 0
        var placedThisWeek = 0
    }

    struct Project: Equatable, Sendable {
        let id: UUID
        let title: String
        /// 집중, 유지, or 보류: a 완료 project is not in the list.
        let classification: ProjectClassification
        let deadline: Date?
        let sortOrder: Int
        let createdAt: Date
    }

    /// A remaining task (시작 전 or 진행 중) that is not an 일정.
    struct Task: Equatable, Sendable {
        let id: UUID
        let title: String
        /// Its project, or nil for a standalone task.
        let projectID: UUID?
        /// A standalone task's 카테고리, whose goal is its default level. Nil for a project's task.
        let lifeAreaID: UUID?
        let estimatedMinutes: Int?
        let deadline: WorkItemDeadline
        let sortOrder: Int
        let createdAt: Date
        /// 진행 중, a running record, an 일부 record, or a piece done, read as planning reads them:
        /// records from this week's Monday and a running one of any day (`phase6Executions`), a
        /// standing 일부 of any week (`planningPartialRecordWorkItemIDs`), and a piece done of any
        /// week (`planningDonePieceWorkItemIDs`, S11).
        let isBegun: Bool
        /// The 기록 of every finalized record, as Reflect's 한 것 counts it: a 완료 block at its
        /// planned length and an 일부 at its entered minutes.
        let recordedMinutes: Int
        /// The start of its first planned block later this week, or nil for none (S5).
        let placedStart: Date?
        /// The minutes of its planned blocks later this week, its pieces (S11). Planning asks only
        /// for the rest of its time, and not at all once they hold it.
        var placedMinutes = 0
        /// The minutes recorded for it after its stored 남은 시간 was confirmed, read as planning
        /// reads them (`planningRecordedSinceRemaining`): the 남은 시간 counts down by them (after
        /// S11).
        var recordedSinceRemaining = 0

        var hasBlockLaterThisWeek: Bool { placedStart != nil }
    }

    let now: Date
    /// The Monday week the list is for.
    let week: DateInterval
    let routines: [Routine]
    let projects: [Project]
    let tasks: [Task]
    /// Stored defaults (persistent rows) and this week's values, as planning reads them.
    let intents: [ConfirmedCommitmentIntent]
}

/// The default a save from 관리 writes beside an item's fields (step 1 S6), by the rules of
/// `updatePlanningDefault`, in the same save.
struct PlanningDefaultValues: Equatable, Sendable {
    /// The level, or nil for a project's 완료, which keeps no row.
    let level: PlanningLevel?
    /// A routine's 최소, kept only at 집중 or 유지; nil or 0 is none.
    var minimum: Int? = nil
}

extension ScheduleStoreActor {
    /// The weekly list's one read, in one actor turn, which writes nothing. The store has
    /// no calendar, so `week` is the Monday week that holds `now` (`PlanningWeek`). Stored rows are
    /// read as planning reads them (`phase7ApplicableConfirmedIntents` with the week's Monday), and
    /// a malformed task fails the read as it fails planning's.
    func weeklyPlanListSource(
        now: Date,
        week: DateInterval,
        entityLimit limit: Int = PlanningSnapshotReadRequest.defaultEntityLimit
    ) throws -> WeeklyPlanListSource {
        guard week.start <= now, now < week.end else { throw PlanningError.invalidSnapshotHorizon }

        let routines = try weeklyListFetch(
            FetchDescriptor<Routine>(predicate: #Predicate { $0.archivedAt == nil }),
            entity: .routines,
            limit: limit
        )
        let projects = try weeklyListFetch(
            FetchDescriptor<Project>(predicate: #Predicate { $0.archivedAt == nil }),
            entity: .projects,
            limit: limit
        ).filter(\.classification.isOpen)
        // Every 할 일, and of the 일정 only this week's, by planning's rule (`planningStandaloneWorkItems`).
        let standaloneRead = try planningStandaloneWorkItems(overlapping: week.start, week.end, limit: limit)
        let standalone = standaloneRead.items
        let lifeAreaIDs = Set(try weeklyListFetch(
            FetchDescriptor<LifeArea>(predicate: #Predicate { $0.archivedAt == nil }),
            entity: .lifeAreas,
            limit: limit
        ).map(\.id))

        let projectItems = projects.flatMap { $0.steps ?? [] }
        let items = projectItems + standalone
        guard items.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(entity: .workItems, limit: limit)
        }
        guard Set(items.map(\.id)).count == items.count else {
            throw PlanningError.inconsistentSnapshot("duplicateWorkItemID")
        }
        guard items.allSatisfy(\.hasValidPersistedStatus) else {
            throw PlanningError.inconsistentSnapshot("invalidWorkItemStatus")
        }
        guard items.allSatisfy(\.hasValidPersistedDeadline) else {
            throw PlanningError.inconsistentSnapshot("invalidWorkItemDeadline")
        }
        guard items.allSatisfy({ (try? WorkItemDomainValidator.validate($0)) != nil }) else {
            throw PlanningError.inconsistentSnapshot("invalidWorkItemDomain")
        }
        guard standalone.allSatisfy({ $0.standaloneLifeArea != nil }) else {
            throw PlanningFoundationError.inconsistentRealitySnapshot
        }
        let remaining = projectItems.filter { $0.status.isRemaining && !$0.isScheduleEntry }
            + standalone.filter { $0.status.isRemaining && !standaloneRead.scheduleEntryIDs.contains($0.id) }
        let remainingIDs = Set(remaining.map(\.id))

        var recordDescriptor = FetchDescriptor<ExecutionRecord>(
            predicate: #Predicate { $0.voidedAt == nil && $0.workItemIDSnapshot != nil }
        )
        recordDescriptor.fetchLimit = limit + 1
        let records = try modelContext.fetch(recordDescriptor)
        guard records.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(entity: .executionRecords, limit: limit)
        }
        var recordsByTask: [UUID: [ExecutionRecord]] = [:]
        for record in records {
            guard let id = record.workItemIDSnapshot, remainingIDs.contains(id) else { continue }
            recordsByTask[id, default: []].append(record)
        }
        let partialRecordTaskIDs = try planningPartialRecordWorkItemIDs(limit: limit)
        let donePieceTaskIDs = try planningDonePieceWorkItemIDs(
            estimates: Dictionary(items.compactMap { item in
                item.estimatedMinutes.map { (item.id, $0) }
            }) { first, _ in first },
            limit: limit
        )

        let intents = try phase7ApplicableConfirmedIntents(
            request: PlanningSnapshotReadRequest(
                now: now,
                horizon: week,
                evidenceStart: week.start,
                entityLimit: limit
            ),
            activeLifeAreaIDs: lifeAreaIDs,
            activeProjectIDs: Set(projects.map(\.id)),
            activeStepIDs: Set(remaining.filter { $0.project != nil }.map(\.id)),
            activeWorkItemIDs: remainingIDs,
            activeRoutineIDs: Set(routines.map(\.id))
        )

        let recordedSinceRemaining = try planningRecordedSinceRemaining(intents, limit: limit)

        let resting = try planningRestingProjectIDs()
        let routineWeek = try weeklyListRoutineWeek(Set(routines.map(\.id)), now: now, week: week, limit: limit)
        return WeeklyPlanListSource(
            now: now,
            week: week,
            routines: routines.map { routine in
                WeeklyPlanListSource.Routine(
                    id: routine.id,
                    title: routine.title,
                    pace: routine.paceState,
                    targetOccurrencesPerWeek: routine.targetOccurrencesPerWeek,
                    sortOrder: routine.sortOrder,
                    createdAt: routine.createdAt,
                    restsWithProject: routine.projectID.map(resting.contains) == true,
                    doneThisWeek: routineWeek.done[routine.id, default: 0],
                    placedThisWeek: routineWeek.placed[routine.id, default: 0]
                )
            },
            projects: projects.map { project in
                WeeklyPlanListSource.Project(
                    id: project.id,
                    title: project.title,
                    classification: project.classification,
                    deadline: project.deadline,
                    sortOrder: project.sortOrder,
                    createdAt: project.createdAt
                )
            },
            tasks: remaining.map { item in
                let taskRecords = recordsByTask[item.id] ?? []
                let pieces = planningBlocks(of: item).filter {
                    $0.planState == .planned && $0.kind == .projectStepWork
                        && $0.plannedEnd > now && $0.plannedStart < week.end
                }
                return WeeklyPlanListSource.Task(
                    id: item.id,
                    title: item.title,
                    projectID: item.project?.id,
                    lifeAreaID: item.project == nil ? item.standaloneLifeArea?.id : nil,
                    estimatedMinutes: item.estimatedMinutes,
                    deadline: item.deadline,
                    sortOrder: item.sortOrder,
                    createdAt: item.createdAt,
                    isBegun: TaskWorkState.isBegun(
                        workItemID: item.id,
                        status: item.status,
                        hasPartialRecord: partialRecordTaskIDs.contains(item.id),
                        hasDonePiece: donePieceTaskIDs.contains(item.id),
                        executions: taskRecords
                            .filter { Self.weeklyListPlanningReads($0, week: week) }
                            .map(Self.phase6ExecutionSnapshot)
                    ),
                    recordedMinutes: taskRecords.reduce(0) { $0 + Self.weeklyListRecordedMinutes($1) },
                    placedStart: pieces.map(\.plannedStart).min(),
                    placedMinutes: pieces.reduce(0) {
                        $0 + Int($1.plannedEnd.timeIntervalSince($1.plannedStart) / 60)
                    },
                    recordedSinceRemaining: recordedSinceRemaining[item.id, default: 0]
                )
            },
            intents: intents
        )
    }

    /// The one writer of an item's default (step 1 plan §1.2): its fields, its stored row, and
    /// their Trust events in one transaction, as `createDirectRoutine` writes a routine with its
    /// 최소. 관리 (S6) writes through it with the item's other fields (`planningStage`); the weekly
    /// list writes only this week's values.
    ///
    /// - A routine's pace mirrors the level (반드시 and 집중 → 집중, 유지 and 여유 → 유지, 쉼 → 쉬는
    ///   중), `amount` is its weekly target, and it keeps a row only for what the fields cannot hold:
    ///   반드시 or 여유 (their strength and role, with the target), or a 최소 at 집중 or 유지 (a band
    ///   with no level, as + 루틴 stores one). Otherwise its row is cleared.
    /// - A project's 분류 mirrors the level (반드시 → 집중, 여유 → 유지, 쉼 → 보류), with a row only
    ///   for 반드시 or 여유. It has no amount.
    @discardableResult
    func updatePlanningDefault(
        source: CommitmentSource,
        level: PlanningLevel,
        amount: Int?,
        minimum: Int?,
        at date: Date
    ) throws -> PlanningWriteReceipt {
        do {
            var receipt: PlanningWriteReceipt?
            try operationalGate.withWriteAccess {
                try modelContext.transaction {
                    let trustBaseline = try planningTrustSourceBaseline()
                    let staged = try planningStageDefault(
                        source: source, level: level, amount: amount, minimum: minimum, at: date
                    )
                    receipt = staged.receipt

                    let sourceMutations = PlanningTrustBuilder.sourceMutations(
                        before: trustBaseline,
                        after: try planningTrustSourceBaseline()
                    )
                    if !sourceMutations.isEmpty {
                        let correlation = sourceMutations.count == 1
                            ? sourceMutations[0].source.id.uuidString
                            : PlanningTrustCodec.semanticFingerprint(
                                sourceMutations.map(String.init(reflecting:))
                            )
                        try insertTrustEvent(draft: PlanningTrustEventDraft(
                            payload: .planningSource(PlanningTrustPlanningSourcePayload(
                                mutations: sourceMutations
                            )),
                            consentBoundary: .manualPlanningSourceEdit,
                            occurredAt: date,
                            correlationKind: .planningSource,
                            correlationID: correlation
                        ))
                    }
                    if let intentTrust = staged.intentTrust {
                        try planningInsertIntentTrust([intentTrust], at: date)
                    }
                    try beforeSave?()
                }
            }
            guard let receipt else { throw ConfirmedIntentStoreError.atomicWriteFailed }
            return receipt
        } catch let error as ConfirmedIntentStoreError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch let error as DomainValidationError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch let error as TargetValidationError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch let error as PlanningError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw ConfirmedIntentStoreError.atomicWriteFailed
        }
    }

    /// Writes an item's default fields and stages its row (plan §1.2) without saving, for
    /// `updatePlanningDefault` and for the saves of 관리 (S6), which add the Trust events and save
    /// once, with the item's other fields. A routine that rests with its project (보류, 완료, or
    /// archived) keeps its level as stored: a change of it is refused, as a row for it always was, and
    /// the routine editor locks it (S6).
    func planningStageDefault(
        source: CommitmentSource,
        level: PlanningLevel,
        amount: Int?,
        minimum: Int?,
        at date: Date
    ) throws -> (receipt: PlanningWriteReceipt, intentTrust: PlanningTrustIntentMutation?) {
        let policy: CommitmentPolicy?
        let receipt: PlanningWriteReceipt
        switch source {
        case .routine(let id):
            let routine = try weeklyListRoutine(id: id, source: source)
            guard try !planningRoutineRestsWithProject(routine) else {
                throw ConfirmedIntentStoreError.sourceUnavailable(source)
            }
            policy = try updateRoutineDefault(routine, level: level, amount: amount, minimum: minimum, at: date)
            receipt = PlanningWriteReceipt(id: routine.id, updatedAt: routine.updatedAt)
        case .project(let id):
            let project = try weeklyListProject(id: id, source: source)
            policy = try updateProjectDefault(project, level: level, at: date)
            receipt = PlanningWriteReceipt(id: project.id, updatedAt: project.updatedAt)
        case .lifeArea, .projectStep, .workItem, .explicit:
            throw ConfirmedIntentStoreError.unsupportedSource
        }

        let mutation: ConfirmedIntentMutation
        if let policy {
            mutation = .upsert(try ValidatedConfirmedIntent(
                intent: ConfirmedCommitmentIntent(
                    commitmentSource: source,
                    policy: policy,
                    intentSource: .explicitPersistent,
                    scope: .persistent
                ),
                confirmationOrigin: .structuredUI,
                confirmedAt: date
            ))
        } else {
            mutation = .clear(PlanningIntentLogicalKey(source: source, scope: .persistent))
        }
        return (receipt, try planningStageDefaultRow(mutation))
    }

    /// Stages the default a save from 관리 writes beside an item's fields (S6): its level, by the rules
    /// of `planningStageDefault`, or, for a project's 완료, which has no level, the clear of its row.
    func planningStage(
        _ values: PlanningDefaultValues,
        of source: CommitmentSource,
        amount: Int?,
        at date: Date
    ) throws -> PlanningTrustIntentMutation? {
        guard let level = values.level else {
            return try planningStageDefaultRow(.clear(PlanningIntentLogicalKey(source: source, scope: .persistent)))
        }
        return try planningStageDefault(
            source: source, level: level, amount: amount, minimum: values.minimum, at: date
        ).intentTrust
    }

    /// The Trust event of the changes of default rows made by one confirmation: a save from 관리's
    /// screens (one row), or First Run's life structure (S7).
    func planningInsertIntentTrust(_ mutations: [PlanningTrustIntentMutation], at date: Date) throws {
        let fingerprint = PlanningTrustCodec.semanticFingerprint(mutations.map(String.init(reflecting:)).sorted())
        try insertTrustEvent(draft: PlanningTrustEventDraft(
            payload: .intentBatch(PlanningTrustIntentBatchPayload(
                originRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue,
                batchFingerprint: fingerprint,
                mutations: mutations
            )),
            consentBoundary: .intentConfirmation,
            occurredAt: date,
            correlationKind: .intentBatch,
            correlationID: fingerprint
        ))
    }

    /// Stages one change of a default row and returns its Trust mutation, nil when it changes nothing.
    private func planningStageDefaultRow(_ mutation: ConfirmedIntentMutation) throws -> PlanningTrustIntentMutation? {
        let prepared = try phase7PrepareMutation(mutation)
        let intentTrust = try phase8IntentMutation(prepared)
        try phase7Stage(prepared)
        return intentTrust
    }

    /// Sets a routine's pace and weekly target for `level` and returns the row it keeps, if any.
    /// A pace change moves the routine to the end of its new group, as `updateRoutine` does.
    private func updateRoutineDefault(
        _ routine: Routine,
        level: PlanningLevel,
        amount: Int?,
        minimum: Int?,
        at date: Date
    ) throws -> CommitmentPolicy? {
        let count = amount ?? routine.targetOccurrencesPerWeek
        guard (0...7).contains(count) else {
            throw DomainValidationError.routineTargetOccurrencesOutOfRange(count)
        }
        let pace = level.routinePace
        var changed = false
        if routine.paceState != pace {
            let originalPace = routine.paceState
            let active = try planningRoutines(scope: .activeOnly)
            let origin = active.filter { $0.paceState == originalPace && $0.id != routine.id }
            routine.sortOrder = (active.filter { $0.paceState == pace }.map(\.sortOrder).max() ?? -1) + 1
            routine.paceState = pace
            planningNormalizeRoutines(origin, at: date)
            changed = true
        }
        if routine.targetOccurrencesPerWeek != count {
            routine.targetOccurrencesPerWeek = count
            changed = true
        }
        if changed { routine.updatedAt = date }

        // 최소 means something only at 집중 or 유지, at most the target; a 0 is none.
        let floor = (level == .focus || level == .maintain)
            ? minimum.flatMap { $0 > 0 && count > 0 ? min($0, count) : nil }
            : nil
        switch level {
        case .required, .optional:
            guard let pair = level.commitment else { return nil }
            return CommitmentPolicy(
                strength: pair.strength,
                role: pair.role,
                horizon: .weekly,
                allocationTarget: count > 0 ? .desired(try .occurrences(count)) : .none
            )
        case .focus, .maintain:
            guard let floor else { return nil }
            return CommitmentPolicy(
                strength: .intended,
                role: .unspecified,
                horizon: .weekly,
                allocationTarget: .band(try AllocationTargetBand(
                    minimum: .occurrences(floor),
                    desired: .occurrences(count)
                ))
            )
        case .rest:
            return nil
        }
    }

    /// Sets a project's 분류 for `level` and returns the row it keeps, if any. A pace change moves
    /// the project to the end of its new group, as `updateProject` does.
    private func updateProjectDefault(
        _ project: Project,
        level: PlanningLevel,
        at date: Date
    ) throws -> CommitmentPolicy? {
        let stored = ProjectLevel(level).classification.stored(keepingPace: project.paceState)
        if project.status != stored.status || project.paceState != stored.pace {
            if project.paceState != stored.pace {
                let originalPace = project.paceState
                let active = try planningProjects(scope: .activeOnly)
                let origin = active.filter { $0.paceState == originalPace && $0.id != project.id }
                project.sortOrder = (active.filter { $0.paceState == stored.pace }.map(\.sortOrder).max() ?? -1) + 1
                project.paceState = stored.pace
                planningNormalizeProjects(origin, at: date)
            }
            project.status = stored.status
            project.updatedAt = date
        }
        guard level == .required || level == .optional, let pair = level.commitment else { return nil }
        return CommitmentPolicy(
            strength: pair.strength,
            role: pair.role,
            horizon: .weekly,
            allocationTarget: .none
        )
    }

    private func weeklyListRoutine(id: UUID, source: CommitmentSource) throws -> Routine {
        var descriptor = FetchDescriptor<Routine>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 2
        let matches = try modelContext.fetch(descriptor)
        guard matches.count == 1, let routine = matches.first, routine.archivedAt == nil else {
            throw ConfirmedIntentStoreError.sourceUnavailable(source)
        }
        return routine
    }

    private func weeklyListProject(id: UUID, source: CommitmentSource) throws -> Project {
        var descriptor = FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 2
        let matches = try modelContext.fetch(descriptor)
        guard matches.count == 1, let project = matches.first, project.archivedAt == nil else {
            throw ConfirmedIntentStoreError.sourceUnavailable(source)
        }
        return project
    }

    private func weeklyListFetch<T: PersistentModel>(
        _ descriptor: FetchDescriptor<T>,
        entity: PlanningRealityEntity,
        limit: Int
    ) throws -> [T] {
        var descriptor = descriptor
        descriptor.fetchLimit = limit + 1
        let values = try modelContext.fetch(descriptor)
        guard values.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(entity: entity, limit: limit)
        }
        return values
    }

    /// Each routine's occurrences of the week done and placed, counted as planning counts a
    /// routine's coverage (`CommitmentResolver.linkedCoverage`): done is a finalized 완료 record
    /// started, or planned, in the week, one per block; placed is a planned block that is not over
    /// and has no finalized record. A block in the past with no record is neither.
    private func weeklyListRoutineWeek(
        _ routineIDs: Set<UUID>,
        now: Date,
        week: DateInterval,
        limit: Int
    ) throws -> (done: [UUID: Int], placed: [UUID: Int]) {
        // Planning reads a routine's records planned from 7 days before the week to its end
        // (`fetchPlanningExecutionModels`), so earlier weeks' records never fill the limit. A day
        // more keeps a clock change from cutting off one planning reads.
        let missingPlannedStart = Date.distantPast
        let rangeStart = week.start.addingTimeInterval(-8 * 86_400)
        let rangeEnd = week.end
        var recordDescriptor = FetchDescriptor<ExecutionRecord>(
            predicate: #Predicate {
                $0.voidedAt == nil
                    && $0.routineIDSnapshot != nil
                    && ($0.plannedStartSnapshot ?? missingPlannedStart) >= rangeStart
                    && ($0.plannedStartSnapshot ?? missingPlannedStart) < rangeEnd
            }
        )
        recordDescriptor.fetchLimit = limit + 1
        let records = try modelContext.fetch(recordDescriptor)
        guard records.count <= limit else {
            throw PlanningFoundationError.planningRealityLimitExceeded(entity: .executionRecords, limit: limit)
        }
        var done: [UUID: Set<UUID>] = [:]
        for record in records {
            guard let id = record.routineIDSnapshot, routineIDs.contains(id),
                  record.finalizedAt != nil, record.executionState == .completed,
                  let date = record.actualStart ?? record.plannedStartSnapshot,
                  week.start <= date, date < week.end else { continue }
            done[id, default: []].insert(record.scheduledBlockIDSnapshot ?? record.id)
        }

        let weekEnd = week.end
        let blocks = try weeklyListFetch(
            FetchDescriptor<ScheduledBlock>(predicate: #Predicate {
                $0.plannedStart < weekEnd && $0.plannedEnd > now
            }),
            entity: .scheduledBlocks,
            limit: limit
        )
        var placed: [UUID: Int] = [:]
        for block in blocks where block.planState == .planned {
            guard let id = block.routineOccurrence?.routineIDSnapshot, routineIDs.contains(id),
                  !(block.executionRecords ?? []).contains(where: { $0.voidedAt == nil && $0.finalizedAt != nil })
            else { continue }
            placed[id, default: 0] += 1
        }
        return (done.mapValues(\.count), placed)
    }

    /// Whether planning's snapshot holds the record (`phase6Executions`): a running one, or one
    /// planned or started in the week.
    private static func weeklyListPlanningReads(_ record: ExecutionRecord, week: DateInterval) -> Bool {
        if record.executionState == .inProgress { return true }
        let inWeek = { (date: Date?) in date.map { week.start <= $0 && $0 < week.end } == true }
        return inWeek(record.plannedStartSnapshot) || inWeek(record.actualStart)
    }

    /// A finalized record's 기록, as Reflect's 한 것 counts a block (`AreaTimeShareCalculator.doneMinutes`):
    /// a 완료 at its block's planned length, an 일부 at its entered minutes, and nothing else. The
    /// 남은 시간's count down reads it too (`planningRecordedSince`).
    static func weeklyListRecordedMinutes(_ record: ExecutionRecord) -> Int {
        guard record.finalizedAt != nil else { return 0 }
        switch record.executionState {
        case .completed:
            let start = record.scheduledBlock?.plannedStart ?? record.plannedStartSnapshot
            let end = record.scheduledBlock?.plannedEnd ?? record.plannedEndSnapshot
            guard let start, let end, start < end else { return 0 }
            return Int(end.timeIntervalSince(start)) / 60
        case .partial:
            return max(0, record.actualDurationSeconds ?? 0) / 60
        case .inProgress, .notDone:
            return 0
        }
    }
}
