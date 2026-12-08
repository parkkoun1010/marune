import Foundation
import SwiftData

/// This week from the usual week (USUAL_WEEK_PLAN §1.4, §2.1).
extension ScheduleStoreActor {
    /// Stamps the whole week of `now` from Monday, in one save. It makes only what the week does not hold yet, so it
    /// runs at every open; a slot whose time has passed is made as a plan with no record. Returns the blocks it made.
    @discardableResult
    func stampUsualWeek(now: Date, calendar: Calendar) throws -> Int {
        try stamp(week: UsualWeekCalendar(containing: now, calendar: calendar), from: nil, at: now)
    }

    /// For a usual-week save marked 이번 주부터, which the editor's `onAppliedThisWeek` calls: the stamped blocks from
    /// `date` on of slots that changed or ended, which have not started, have no record, and are not pinned, are
    /// cancelled, and what the slots give now is stamped, in one save.
    @discardableResult
    func restampUsualWeek(from date: Date, calendar: Calendar) throws -> Int {
        let week = UsualWeekCalendar(containing: date, calendar: calendar)
        let slots = try usualWeekSlots()
        let byID = Dictionary(uniqueKeysWithValues: slots.map { ($0.id, $0) })
        let stampable = try usualWeekStampable(slots)
        var cancelled: [ScheduledBlock] = []
        for block in try usualWeekBlocks(in: week.interval) where block.planState == .planned
            && block.plannedStart >= date && !block.isUserLocked && (block.executionRecords ?? []).isEmpty {
            guard let key = usualWeekStampKey(block), let patternID = UsualWeekStamp.patternID(ofKey: key) else { continue }
            if let slot = byID[patternID], let target = UsualWeekTarget(slot), stampable.contains(target),
               let day = week.pieces(from: block.plannedStart, to: block.plannedEnd).first?.day,
               week.isActive(slot, day: day), UsualWeekStamp.key(patternID: slot.id, dateKey: week.dateKey(day: day)) == key,
               case .fixed(let start, let minutes) = slot.timeShape,
               block.plannedStart == week.date(day: day, minute: start),
               block.plannedEnd == block.plannedStart.addingTimeInterval(Double(minutes) * 60) {
                continue
            }
            block.planState = .cancelled
            block.cancelledAt = date
            block.cancellationReasonRaw = ScheduledBlockCancellationReason.userCancelled.rawValue
            block.updatedAt = date
            // The slot gives that date something else now, which is stamped under the same key.
            block.routineOccurrence?.generationKey = nil
            block.projectWorkBlock?.generationKey = nil
            cancelled.append(block)
        }
        return try stamp(week: week, from: date, at: date, cancelled: cancelled)
    }

    /// Makes the stamps the week still needs, in one save with `cancelled`, the plans a restamp took back.
    private func stamp(week: UsualWeekCalendar, from: Date?, at date: Date, cancelled: [ScheduledBlock] = []) throws -> Int {
        let slots = try usualWeekSlots()
        let stampable = try usualWeekStampable(slots)
        let blocks = try usualWeekBlocks(in: week.interval)
        let occupied = blocks
            .filter { $0.planState == .planned && !$0.isAllDay && $0.blocksPlanning }
            .map { (id: $0.id, start: $0.plannedStart, end: $0.plannedEnd) }
        let stamps = UsualWeekStamp.plan(
            week: week, slots: slots, stampable: stampable, existingKeys: try usualWeekStampKeys(),
            occupied: occupied, from: from
        )
        var made: [ScheduledBlock] = []
        do {
            for stamp in stamps {
                if let block = try makeStampedBlock(stamp, timeZone: week.calendar.timeZone, at: date) {
                    made.append(block)
                }
            }
            guard !made.isEmpty || !cancelled.isEmpty else { return 0 }
            let mutations = cancelled.map { block in
                usualWeekMutation(.cancel, block, before: PlanningTrustInterval(
                    start: block.plannedStart, end: block.plannedEnd
                ), after: nil)
            } + made.map { block in
                PlanningTrustBuilder.manualScheduleMutation(
                    operation: .create, block: block, beforeInterval: nil,
                    afterInterval: PlanningTrustInterval(start: block.plannedStart, end: block.plannedEnd),
                    beforeLocked: nil, afterLocked: block.isUserLocked, semanticFieldCodes: ["create"]
                )
            }
            if !mutations.isEmpty {
                try insertTrustEvent(draft: PlanningTrustEventDraft(
                    payload: .manualSchedule(PlanningTrustManualSchedulePayload(mutations: mutations)),
                    consentBoundary: .usualWeek,
                    occurredAt: date,
                    correlationKind: .scheduledBlock,
                    correlationID: PlanningTrustCodec.semanticFingerprint(mutations.map(String.init(reflecting:)))
                ))
            }
            try beforeSave?()
            try operationalGate.withWriteAccess { try modelContext.save() }
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw ScheduleServiceError.persistenceFailure
        }
        return made.count
    }

    /// One stamp's block: the routine's occurrence, the project's block with no task (B report R5), or the task's
    /// block, a flexible Marune plan keyed by its slot and date. Nil when its item cannot hold it now.
    private func makeStampedBlock(_ stamp: UsualWeekStamp, timeZone: TimeZone, at date: Date) throws -> ScheduledBlock? {
        let title: String
        let lifeArea: LifeArea?
        let category: ActivityCategory?
        let kind: ScheduledBlockKind
        var deadline: Date?
        switch stamp.target {
        case .routine(let id):
            guard let routine = try? fetchRoutine(id: id) else { return nil }
            (title, lifeArea, category, kind) = (routine.title, routine.lifeArea, routine.activityCategory, .routineOccurrence)
        case .project(let id):
            guard let project = try usualWeekModel(Project.self, id) else { return nil }
            (title, lifeArea, category, kind) = (project.title, project.lifeArea, project.activityCategory, .projectStepWork)
        case .task(let id):
            guard let task = try usualWeekModel(WorkItem.self, id) else { return nil }
            // A task's block may not end after its deadline; that date's slot then gives it nothing.
            do { deadline = try projectWorkDeadline(for: task, proposedEnd: stamp.end) } catch { return nil }
            (title, lifeArea, category, kind) = (task.title, task.effectiveLifeArea, task.effectiveActivityCategory, .projectStepWork)
        }
        guard (try? validateClassification(lifeArea: lifeArea, activityCategory: category, requiresActiveParents: true)) != nil,
              let normalized = try? ScheduleValueValidator.normalizeTitle(title) else { return nil }
        let timing = try ScheduleValueValidator.normalizeTiming(
            plannedStart: stamp.start, plannedEnd: stamp.end, estimatedMinutes: stamp.minutes,
            timeSemantics: .absolute, timeZoneIdentifier: timeZone.identifier, allDayStartDateKey: nil,
            allDayEndDateKey: nil, deadline: deadline, earliestStart: nil, latestEnd: nil
        )
        let block = makeBlock(
            id: stamp.id, title: normalized, notes: nil, location: nil, kind: kind, approvalSource: .planningProposal,
            timing: timing, availability: .busy, constraint: .flexible, isUserLocked: false,
            blocksPlanning: ScheduleValueValidator.defaultBlocksPlanning(kind: kind, timeSemantics: .absolute, availability: .busy),
            lifeArea: lifeArea, activityCategory: category, at: date
        )
        if let pusher = stamp.pushedOutBy {
            block.planState = .cancelled
            block.cancelledAt = date
            block.cancellationReasonRaw = ScheduledBlockCancellationReason.pushedOut.rawValue
            block.pushedOutByBlockID = pusher
        }
        modelContext.insert(block)
        switch stamp.target {
        case .routine(let id):
            let routine = try fetchRoutine(id: id)
            modelContext.insert(RoutineOccurrence(
                routineIDSnapshot: routine.id, titleSnapshot: normalized, durationVariant: .normal,
                plannedMinutesSnapshot: stamp.minutes, generationKey: stamp.key, routine: routine,
                scheduledBlock: block, createdAt: date
            ))
        case .project(let id):
            let project = try usualWeekModel(Project.self, id)
            modelContext.insert(ProjectWorkBlock(
                projectIDSnapshot: project?.id, workItemIDSnapshot: nil, projectTitleSnapshot: project?.title,
                workItemTitleSnapshot: "", estimatedMinutesSnapshot: stamp.minutes, generationKey: stamp.key,
                workItem: nil, scheduledBlock: block, createdAt: date
            ))
        case .task(let id):
            let task = try usualWeekModel(WorkItem.self, id)
            modelContext.insert(ProjectWorkBlock(
                projectIDSnapshot: task?.project?.id, workItemIDSnapshot: task?.id,
                projectTitleSnapshot: task?.project?.title, workItemTitleSnapshot: normalized,
                estimatedMinutesSnapshot: stamp.minutes, generationKey: stamp.key, workItem: task,
                scheduledBlock: block, createdAt: date
            ))
        }
        return block
    }

    // MARK: Reads shared with the week's balance

    /// Every row of the usual week, in any period.
    func usualWeekSlots() throws -> [RecurringTimePatternValue] {
        try modelContext.fetch(FetchDescriptor<RecurringTimePattern>())
            .compactMap { try? $0.value() }
            .filter { $0.treatment.isUsualWeekSlot }
            .sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// The items the slots point to that take part this week: a routine not at 쉼 by default, a project at 집중 or 유지,
    /// a task not done (§1.4).
    func usualWeekStampable(_ slots: [RecurringTimePatternValue]) throws -> Set<UsualWeekTarget> {
        var result = Set<UsualWeekTarget>()
        for target in Set(slots.compactMap(UsualWeekTarget.init)) {
            switch target {
            case .routine(let id):
                if let routine = try usualWeekModel(Routine.self, id), routine.archivedAt == nil,
                   routine.paceState != .dormant { result.insert(target) }
            case .project(let id):
                if let project = try usualWeekModel(Project.self, id), project.archivedAt == nil,
                   project.classification.isInWeeklyPlan { result.insert(target) }
            case .task(let id):
                if let task = try usualWeekModel(WorkItem.self, id), task.status.isRemaining,
                   task.project?.archivedAt == nil { result.insert(target) }
            }
        }
        return result
    }

    /// Every block that overlaps `interval`, in any state.
    func usualWeekBlocks(in interval: DateInterval) throws -> [ScheduledBlock] {
        let start = interval.start, end = interval.end
        return try modelContext.fetch(FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate<ScheduledBlock> { $0.plannedStart < end && $0.plannedEnd > start }
        ))
    }

    func usualWeekStampKey(_ block: ScheduledBlock) -> String? {
        let key = block.routineOccurrence?.generationKey ?? block.projectWorkBlock?.generationKey
        return key?.hasPrefix(UsualWeekStamp.keyPrefix) == true ? key : nil
    }

    func usualWeekModel<M: PersistentModel>(_ type: M.Type, _ id: UUID) throws -> M? where M: UsualWeekIdentified {
        try modelContext.fetch(FetchDescriptor<M>(predicate: M.idPredicate(id))).first
    }

    private func usualWeekStampKeys() throws -> Set<String> {
        let occurrences = try modelContext.fetch(FetchDescriptor<RoutineOccurrence>(
            predicate: #Predicate<RoutineOccurrence> { $0.generationKey != nil }
        )).compactMap(\.generationKey)
        let details = try modelContext.fetch(FetchDescriptor<ProjectWorkBlock>(
            predicate: #Predicate<ProjectWorkBlock> { $0.generationKey != nil }
        )).compactMap(\.generationKey)
        return Set((occurrences + details).filter { $0.hasPrefix(UsualWeekStamp.keyPrefix) })
    }
}

/// A model fetched by its ID.
protocol UsualWeekIdentified {
    static func idPredicate(_ id: UUID) -> Predicate<Self>
}

extension Routine: UsualWeekIdentified {
    static func idPredicate(_ id: UUID) -> Predicate<Routine> { #Predicate { $0.id == id } }
}

extension Project: UsualWeekIdentified {
    static func idPredicate(_ id: UUID) -> Predicate<Project> { #Predicate { $0.id == id } }
}

extension WorkItem: UsualWeekIdentified {
    static func idPredicate(_ id: UUID) -> Predicate<WorkItem> { #Predicate { $0.id == id } }
}
