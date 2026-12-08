import Foundation
import SwiftData

enum UsualWeekApplyError: Error, Equatable, Sendable {
    /// The week changed after the proposal was made: nothing was written.
    case stale
    case failed
}

/// What 이대로 바꾸기 changed, for its card and its 되돌리기 (§3.3).
struct UsualWeekApplied: Equatable, Sendable {
    struct Shortened: Equatable, Sendable {
        let blockID: UUID
        let start: Date
        let end: Date
    }

    let proposalID: UUID
    let created: [UUID]
    let shortened: [Shortened]
    let cancelled: [UUID]
    /// The revision right after the change; 되돌리기 holds while the week still has it.
    let revision: UsualWeekRevision
}

/// The week's balance (USUAL_WEEK_PLAN §1.3, §2.4): read for the engine, the proposal applied, and taken back.
extension ScheduleStoreActor {
    /// Nil when no slot of the usual week is active this week.
    func usualWeekBalance(now: Date, calendar: Calendar) throws -> UsualWeekBalanceReport? {
        guard let read = try readUsualWeek(now: now, calendar: calendar) else { return nil }
        let scope = try PlanningRevisionScope(
            referenceNow: now, horizon: read.week.interval, evidenceStart: read.week.interval.start,
            entityLimit: PlanningSnapshotReadRequest.defaultEntityLimit, confirmedIntents: []
        )
        return UsualWeekBalanceReport.make(read, revision: UsualWeekRevision(scope: scope, revision: try planningRevision(scope)))
    }

    /// Applies the chosen changes in one transaction (§2.4): makes, shortens, and takes back plans, carries travel,
    /// and logs one change-log event under schedule approval. A revision that moved writes nothing.
    func applyUsualWeekChanges(
        _ changes: [UsualWeekWrites],
        against expected: UsualWeekRevision,
        calendar: Calendar,
        at date: Date
    ) throws -> UsualWeekApplied {
        let proposalID = UUID()
        var applied: UsualWeekApplied?
        do {
            try operationalGate.withWriteAccess {
                try modelContext.transaction {
                    guard try planningRevision(expected.scope) == expected.revision else { throw UsualWeekApplyError.stale }
                    var mutations: [PlanningTrustManualScheduleMutation] = []
                    var created: [ScheduledBlock] = []
                    var shortened: [UsualWeekApplied.Shortened] = []
                    var cancelled: [ScheduledBlock] = []

                    for (blockID, cuts) in Dictionary(grouping: changes.flatMap(\.cuts), by: \.blockID) {
                        let block = try usualWeekPlan(blockID, notStartedBy: date)
                        var start = block.plannedStart, end = block.plannedEnd
                        for cut in cuts.sorted(by: { $0.start < $1.start }) where cut.start == start {
                            start = cut.end
                        }
                        for cut in cuts.sorted(by: { $0.end > $1.end }) where cut.end == end {
                            end = cut.start
                        }
                        let kept = cuts.allSatisfy { $0.end <= start || $0.start >= end }
                        guard kept, start <= end else { throw UsualWeekApplyError.stale }
                        let before = PlanningTrustInterval(start: block.plannedStart, end: block.plannedEnd)
                        if start == end {
                            cancel(block, .proposalRemoved, at: date)
                            cancelled.append(block)
                            mutations.append(usualWeekMutation(.cancel, block, before: before, after: nil))
                        } else {
                            shortened.append(.init(blockID: block.id, start: block.plannedStart, end: block.plannedEnd))
                            setSpan(block, start, end, at: date)
                            mutations.append(usualWeekMutation(.update, block, before: before,
                                                               after: PlanningTrustInterval(start: start, end: end)))
                        }
                    }
                    for id in Set(changes.flatMap(\.removed)) {
                        let block = try usualWeekPlan(id, notStartedBy: date)
                        let before = PlanningTrustInterval(start: block.plannedStart, end: block.plannedEnd)
                        cancel(block, .proposalRemoved, at: date)
                        cancelled.append(block)
                        mutations.append(usualWeekMutation(.cancel, block, before: before, after: nil))
                        if let travel = try usualWeekTravel(after: block) {
                            cancel(travel, .proposalRemoved, at: date)
                            cancelled.append(travel)
                            mutations.append(usualWeekMutation(.cancel, travel, before: PlanningTrustInterval(
                                start: travel.plannedStart, end: travel.plannedEnd), after: nil))
                        }
                    }
                    for piece in changes.flatMap(\.pieces) {
                        guard piece.start >= date else { throw UsualWeekApplyError.stale }
                        let key = "\(piece.phase == .deadline ? Self.deadlineKeyPrefix : Self.balanceKeyPrefix)\(proposalID.uuidString)"
                        let block = try makeUsualWeekPlan(piece.target, piece.start, piece.end, key: key,
                                                          timeZone: calendar.timeZone, at: date)
                        created.append(block)
                        if piece.travelMinutes > 0 {
                            created.append(try makeUsualWeekTravel(
                                piece.end, piece.end.addingTimeInterval(Double(piece.travelMinutes) * 60),
                                timeZone: calendar.timeZone, at: date
                            ))
                        }
                    }
                    // Nothing new stands over a plan or an 일정 that stays.
                    let others = try usualWeekBlocks(in: expected.scope.horizon).filter {
                        $0.planState == .planned && !$0.isAllDay && $0.blocksPlanning
                    }
                    for block in created where others.contains(where: {
                        $0.id != block.id && $0.plannedStart < block.plannedEnd && block.plannedStart < $0.plannedEnd
                    }) {
                        throw UsualWeekApplyError.stale
                    }
                    mutations += created.map {
                        usualWeekMutation(.create, $0, before: nil,
                                          after: PlanningTrustInterval(start: $0.plannedStart, end: $0.plannedEnd))
                    }
                    let after = try planningRevision(expected.scope)
                    try insertTrustEvent(draft: PlanningTrustEventDraft(
                        payload: .manualSchedule(PlanningTrustManualSchedulePayload(mutations: mutations)),
                        consentBoundary: .scheduleApproval,
                        occurredAt: date,
                        revisionBinding: try PlanningTrustRevisionBinding(
                            scope: expected.scope, before: expected.revision, after: after
                        ),
                        correlationKind: .proposal,
                        correlationID: proposalID.uuidString
                    ))
                    try beforeSave?()
                    applied = UsualWeekApplied(
                        proposalID: proposalID, created: created.map(\.id), shortened: shortened,
                        cancelled: cancelled.map(\.id), revision: UsualWeekRevision(scope: expected.scope, revision: after)
                    )
                }
            }
        } catch let error as UsualWeekApplyError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw UsualWeekApplyError.failed
        }
        guard let applied else { throw UsualWeekApplyError.failed }
        return applied
    }

    /// Whether 되돌리기 still holds: nothing changed the week after `applied`.
    func usualWeekApplyIsCurrent(_ applied: UsualWeekApplied) throws -> Bool {
        try planningRevision(applied.revision.scope) == applied.revision.revision
    }

    /// 되돌리기 after 이대로 바꾸기, in one transaction: the made plans are taken back, the shortened ones get their
    /// time again, and the taken-back ones come back. Writes nothing when the week changed since.
    func undoUsualWeekChanges(_ applied: UsualWeekApplied, at date: Date) throws {
        do {
            try operationalGate.withWriteAccess {
                try modelContext.transaction {
                    guard try planningRevision(applied.revision.scope) == applied.revision.revision else {
                        throw UsualWeekApplyError.stale
                    }
                    var mutations: [PlanningTrustManualScheduleMutation] = []
                    for id in applied.created {
                        let block = try fetchUsualWeekBlock(id)
                        let before = PlanningTrustInterval(start: block.plannedStart, end: block.plannedEnd)
                        cancel(block, .userCancelled, at: date)
                        mutations.append(usualWeekMutation(.cancel, block, before: before, after: nil))
                    }
                    for value in applied.shortened {
                        let block = try fetchUsualWeekBlock(value.blockID)
                        let before = PlanningTrustInterval(start: block.plannedStart, end: block.plannedEnd)
                        setSpan(block, value.start, value.end, at: date)
                        mutations.append(usualWeekMutation(.update, block, before: before,
                                                           after: PlanningTrustInterval(start: value.start, end: value.end)))
                    }
                    for id in applied.cancelled {
                        let block = try fetchUsualWeekBlock(id)
                        restore(block, at: date)
                        mutations.append(usualWeekMutation(.restore, block, before: nil, after: PlanningTrustInterval(
                            start: block.plannedStart, end: block.plannedEnd)))
                    }
                    let after = try planningRevision(applied.revision.scope)
                    try insertTrustEvent(draft: PlanningTrustEventDraft(
                        payload: .manualSchedule(PlanningTrustManualSchedulePayload(mutations: mutations)),
                        consentBoundary: .scheduleApproval,
                        occurredAt: date,
                        revisionBinding: try? PlanningTrustRevisionBinding(
                            scope: applied.revision.scope, before: applied.revision.revision, after: after
                        ),
                        correlationKind: .proposal,
                        correlationID: applied.proposalID.uuidString
                    ))
                    try beforeSave?()
                }
            }
        } catch let error as UsualWeekApplyError {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw UsualWeekApplyError.failed
        }
    }

    // MARK: Reading the week

    static let balanceKeyPrefix = "balance:"
    static let deadlineKeyPrefix = "deadline:"

    /// The week of `now` as the engine reads it (§1.3), or nil when no slot of the usual week is active in it.
    func readUsualWeek(now: Date, calendar: Calendar) throws -> UsualWeekRead? {
        typealias Engine = UsualWeekEngine
        let week = UsualWeekCalendar(containing: now, calendar: calendar)
        let slots = try usualWeekSlots()
        let active = (0..<7).map { day in slots.filter { week.isActive($0, day: day) } }
        guard active.contains(where: { !$0.isEmpty }) else { return nil }
        let slotsByID = Dictionary(uniqueKeysWithValues: slots.map { ($0.id, $0) })
        let inRatio = try usualWeekStampable(slots)

        // Items: what an active slot points to and that takes part this week.
        struct ItemModel {
            let target: UsualWeekTarget
            let title: String
            let area: LifeArea?
            let order: (Int, Int, String)
            let windows: Data?
        }
        var models: [ItemModel] = []
        let activeTargets = Set(active.flatMap { $0 }.compactMap(UsualWeekTarget.init)).intersection(inRatio)
        for target in activeTargets {
            switch target {
            case .routine(let id):
                if let r = try usualWeekModel(Routine.self, id) {
                    models.append(.init(target: target, title: r.title, area: r.lifeArea, order: (0, r.sortOrder, r.title),
                                        windows: r.availableWindowsData))
                }
            case .project(let id):
                if let p = try usualWeekModel(Project.self, id) {
                    models.append(.init(target: target, title: p.title, area: p.lifeArea, order: (1, p.sortOrder, p.title),
                                        windows: p.availableWindowsData))
                }
            case .task(let id):
                if let t = try usualWeekModel(WorkItem.self, id) {
                    models.append(.init(target: target, title: t.title, area: t.effectiveLifeArea, order: (2, t.sortOrder, t.title),
                                        windows: t.project?.availableWindowsData))
                }
            }
        }
        let areas = Dictionary(models.compactMap { $0.area }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let orderedAreas = areas.values.sorted { ($0.sortOrder, $0.name, $0.id.uuidString) < ($1.sortOrder, $1.name, $1.id.uuidString) }
        var categories = orderedAreas.map { UsualWeekRead.Category(key: $0.id.uuidString, name: $0.name, colorHex: $0.colorHex) }
        if models.contains(where: { $0.area == nil }) {
            categories.append(.init(key: UsualWeekRead.Category.noneKey, name: "카테고리 없음", colorHex: nil))
        }
        let categoryOrder = Dictionary(uniqueKeysWithValues: categories.enumerated().map { ($1.key, $0) })
        func categoryKey(_ area: LifeArea?) -> String { area?.id.uuidString ?? UsualWeekRead.Category.noneKey }
        models.sort {
            let l = (categoryOrder[categoryKey($0.area)] ?? 0, $0.order.0, $0.order.1, $0.order.2, $0.target.key)
            let r = (categoryOrder[categoryKey($1.area)] ?? 0, $1.order.0, $1.order.1, $1.order.2, $1.target.key)
            return l < r
        }
        let itemSlots = active.flatMap { $0 }.filter { $0.treatment == .usualFixed || $0.treatment == .usualShortenable }
        let items = models.map { model -> Engine.Item in
            let own = itemSlots.filter { UsualWeekTarget($0) == model.target }
            let kind: Engine.Item.Target = switch model.target {
            case .routine: .routine
            case .project: .project
            case .task: .task
            }
            return Engine.Item(
                key: model.target.key, category: categoryKey(model.area), target: kind,
                shortenable: !own.isEmpty && own.allSatisfy { $0.treatment == .usualShortenable },
                availability: Self.engineAvailability(model.windows),
                travelAfter: own.map(\.travelAfterMinutes).max() ?? 0
            )
        }
        let info = Dictionary(uniqueKeysWithValues: models.map {
            ($0.target.key, UsualWeekRead.Item(target: $0.target, title: $0.title, categoryKey: categoryKey($0.area)))
        })

        // The usual week: item slots, 자유 (its 꼭 쉬는 시간 at its end), 완충.
        var usual: [Engine.Block] = []
        var freeSpans: [(day: Int, start: Int, end: Int, protected: Bool)] = []
        var bufferSpans: [(day: Int, start: Int, end: Int)] = []
        var roomSpans: [(day: Int, start: Int, end: Int)] = []
        for day in 0..<7 {
            for slot in active[day].sorted(by: { Self.startMinute($0) < Self.startMinute($1) }) {
                switch (slot.treatment, slot.timeShape) {
                case (.usualFixed, .fixed(let start, let minutes)), (.usualShortenable, .fixed(let start, let minutes)):
                    let end = min(start + minutes, 1_440)
                    roomSpans.append((day, start, end))
                    if let target = UsualWeekTarget(slot), info[target.key] != nil {
                        usual.append(Engine.Block(day: day, start: start, end: end, kind: .item, key: target.key))
                    }
                case (.usualFree, .flexibleProtected(let start, let length, let required)):
                    let end = min(start + length, 1_440), rest = max(start, end - required)
                    if rest > start { freeSpans.append((day, start, rest, false)) }
                    if end > rest { freeSpans.append((day, rest, end, true)) }
                case (.usualBuffer, .fixed(let start, let minutes)):
                    bufferSpans.append((day, start, min(start + minutes, 1_440)))
                default:
                    break
                }
            }
        }
        for span in freeSpans {
            usual.append(Engine.Block(day: span.day, start: span.start, end: span.end, kind: .free, key: "자유",
                                      protected: span.protected))
        }
        for span in bufferSpans {
            usual.append(Engine.Block(day: span.day, start: span.start, end: span.end, kind: .buffer, key: "완충"))
        }
        for i in usual.indices { usual[i].id = i }

        // This week's blocks.
        let blocks = try usualWeekBlocks(in: week.interval)
        var occupying: [(block: Engine.Block, store: UUID?)] = []
        var pushedOut: [UsualWeekRead.PushedOut] = []
        var unknown: [String: Int] = [:]
        var events: [String: Int] = [:]
        var eventAreas: [String: LifeArea] = [:]
        let byID = Dictionary(blocks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for block in blocks where !block.isAllDay {
            let pieces = week.pieces(from: block.plannedStart, to: block.plannedEnd)
            let minutes = pieces.reduce(0) { $0 + $1.end - $1.start }
            let key = usualWeekItemKey(block, slots: slotsByID, info: info)
            switch block.planState {
            case .superseded:
                continue
            case .cancelled:
                let reason = block.cancellationReasonRaw.flatMap(ScheduledBlockCancellationReason.init(rawValue:))
                if reason == .pushedOut || reason == .proposalRemoved {
                    roomSpans += pieces
                }
                if reason == .pushedOut, block.plannedStart >= week.interval.start {
                    let pusher = block.pushedOutByBlockID.flatMap { byID[$0] }
                    pushedOut.append(.init(
                        id: block.id, title: block.title, start: block.plannedStart, end: block.plannedEnd,
                        categoryKey: key.flatMap { info[$0]?.categoryKey } ?? categoryKey(block.lifeArea),
                        pusherTitle: pusher?.title, pusherStart: pusher?.plannedStart
                    ))
                }
                continue
            case .planned:
                break
            }
            guard block.blocksPlanning else { continue }
            if Self.isEvent(block) {
                events[categoryKey(block.lifeArea), default: 0] += minutes
                if let area = block.lifeArea { eventAreas[area.id.uuidString] = area }
                occupying += pieces.map { (Engine.Block(day: $0.day, start: $0.start, end: $0.end, kind: .event, key: block.title), nil) }
                continue
            }
            guard let key else {
                let travelKey = block.kind == .transit && block.approvalSource == .planningProposal
                    && blocks.contains { other in
                        other.planState == .planned && other.plannedEnd == block.plannedStart
                            && (other.routineOccurrence?.generationKey ?? other.projectWorkBlock?.generationKey)?
                                .hasPrefix(Self.balanceKeyPrefix) == true
                    }
                occupying += pieces.map {
                    (Engine.Block(day: $0.day, start: $0.start, end: $0.end, kind: .life, key: block.title,
                                  source: travelKey ? .proposal(.balance) : .other), nil)
                }
                continue
            }
            let generation = block.routineOccurrence?.generationKey ?? block.projectWorkBlock?.generationKey
            let record = (block.executionRecords ?? []).first { $0.voidedAt == nil }
            let source: Engine.Block.Source
            if generation?.hasPrefix(Self.balanceKeyPrefix) == true {
                source = .proposal(.balance)
            } else if generation?.hasPrefix(Self.deadlineKeyPrefix) == true || block.isUserLocked
                        || block.constraint != .flexible || block.approvalSource == .directUser || record != nil
                        || pieces.count > 1 {
                // The engine cuts only `.other` plans and takes back only balance changes: this keeps it from both.
                source = .proposal(.deadline)
            } else {
                source = .other
            }
            for piece in pieces {
                var done = piece.end - piece.start
                if block.plannedEnd <= now {
                    switch record?.executionState {
                    case .completed?, .inProgress?:
                        break
                    case .partial?:
                        done = min(done, Self.weeklyListRecordedMinutes(record!))
                    case .notDone?:
                        done = 0
                    case nil:
                        unknown[info[key]?.categoryKey ?? "", default: 0] += done
                    }
                }
                if done > 0 {
                    occupying.append((Engine.Block(day: piece.day, start: piece.start, end: piece.start + done, kind: .item,
                                                   key: key, source: source), block.id))
                }
                if piece.start + done < piece.end {
                    occupying.append((Engine.Block(day: piece.day, start: piece.start + done, end: piece.end, kind: .missed,
                                                   key: block.title), nil))
                }
            }
            // A stamped plan carries its slot's travel.
            if block.planState == .planned, let pid = UsualWeekStamp.patternID(ofKey: generation), let slot = slotsByID[pid] {
                for (a, z) in [(block.plannedStart.addingTimeInterval(-Double(slot.travelBeforeMinutes) * 60), block.plannedStart),
                               (block.plannedEnd, block.plannedEnd.addingTimeInterval(Double(slot.travelAfterMinutes) * 60))] where a < z {
                    occupying += week.pieces(from: a, to: z).map {
                        (Engine.Block(day: $0.day, start: $0.start, end: $0.end, kind: .life, key: "이동"), nil)
                    }
                }
            }
        }
        // A 카테고리 whose 일정 no slot shares gets a row of only its 일정 (§1.3); the engine never sees it.
        var eventCategories = eventAreas.values.filter { categoryOrder[$0.id.uuidString] == nil }
            .sorted { ($0.sortOrder, $0.name, $0.id.uuidString) < ($1.sortOrder, $1.name, $1.id.uuidString) }
            .map { UsualWeekRead.Category(key: $0.id.uuidString, name: $0.name, colorHex: $0.colorHex) }
        if events[UsualWeekRead.Category.noneKey] != nil, categoryOrder[UsualWeekRead.Category.noneKey] == nil {
            eventCategories.append(.init(key: UsualWeekRead.Category.noneKey, name: "카테고리 없음", colorHex: nil))
        }
        // 보호 일정 and sleep, a 유동 one over its whole window.
        let frames = try modelContext.fetch(FetchDescriptor<RecurringTimePattern>())
            .compactMap { try? $0.value() }
            .filter { !$0.treatment.isUsualWeekSlot }
        let projected = try RecurringTimePatternProjector().project(
            frames, within: PlanningTimeInterval(start: week.interval.start, end: week.interval.end), calendar: calendar
        )
        for constraint in projected {
            occupying += week.pieces(from: constraint.interval.start, to: constraint.interval.end).map {
                (Engine.Block(day: $0.day, start: $0.start, end: $0.end, kind: .life, key: "보호 일정"), nil)
            }
        }

        // Room: 자유, then 완충, then time freed by a push or a cut, each where nothing stands.
        var taken = occupying.map { ($0.block.day, $0.block.start, $0.block.end) }
        var room: [Engine.Block] = []
        func addRoom(_ day: Int, _ start: Int, _ end: Int, _ kind: Engine.Block.Kind, _ key: String, protected: Bool = false) {
            for (a, z) in Self.carve((start, end), by: taken.filter { $0.0 == day }.map { ($0.1, $0.2) }) {
                room.append(Engine.Block(day: day, start: a, end: z, kind: kind, key: key, protected: protected))
                taken.append((day, a, z))
            }
        }
        for span in freeSpans { addRoom(span.day, span.start, span.end, .free, "자유", protected: span.protected) }
        for span in bufferSpans { addRoom(span.day, span.start, span.end, .buffer, "완충") }
        for span in roomSpans.sorted(by: { ($0.day, $0.start) < ($1.day, $1.start) }) {
            addRoom(span.day, span.start, span.end, .empty, "빈 시간")
        }

        var engineBlocks = room
        var storeBlocks: [Int: UUID] = [:]
        for entry in occupying.sorted(by: { ($0.block.day, $0.block.start, $0.block.end) < ($1.block.day, $1.block.start, $1.block.end) }) {
            if let id = entry.store { storeBlocks[engineBlocks.count] = id }
            engineBlocks.append(entry.block)
        }
        for i in engineBlocks.indices { engineBlocks[i].id = i }

        // Tasks due this week (§2.5): what their records leave of their 예상 시간.
        var recorded: [UUID: Int] = [:]
        for record in try modelContext.fetch(FetchDescriptor<ExecutionRecord>()) where record.voidedAt == nil {
            if let id = record.workItemIDSnapshot { recorded[id, default: 0] += Self.weeklyListRecordedMinutes(record) }
        }
        var deadlines: [UsualWeekRead.Deadline] = [], passed: [UsualWeekRead.Deadline] = []
        for task in try modelContext.fetch(FetchDescriptor<WorkItem>()) where task.status.isRemaining && !task.isScheduleEntry {
            guard let due = try? task.deadline.executionBoundary(projectDeadline: task.project?.deadline),
                  week.interval.start <= due, due <= week.interval.end else { continue }
            let pool = info[UsualWeekTarget.task(task.id).key] != nil ? task.id.uuidString
                : task.project.flatMap { info[UsualWeekTarget.project($0.id).key] != nil ? $0.id.uuidString : nil }
            let remaining = task.estimatedMinutes.map { max(0, $0 - recorded[task.id, default: 0]) }
            if remaining == 0 { continue }
            // No time is left before a deadline that has passed, so nothing can be placed or added for it.
            if due <= now {
                passed.append(.init(taskID: task.id, title: task.title, due: due, pool: pool, remaining: remaining,
                                    ownPlannedMinutes: 0))
                continue
            }
            let own = blocks.filter { $0.planState == .planned && $0.semanticWorkItemID == task.id }.reduce(0) {
                $0 + max(0, Int((min($1.plannedEnd, due).timeIntervalSince(max($1.plannedStart, now))) / 60))
            }
            deadlines.append(.init(taskID: task.id, title: task.title, due: due, pool: pool, remaining: remaining,
                                   ownPlannedMinutes: own))
        }

        return UsualWeekRead(
            week: week, now: now, items: items, info: info, categories: categories, eventCategories: eventCategories,
            usualWeek: usual, blocks: engineBlocks, storeBlocks: storeBlocks, deadlines: deadlines, passed: passed,
            pushedOut: pushedOut.sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) },
            unknown: unknown, events: events
        )
    }

    /// An 일정: what + 일정 made, an Apple copy, or a fixed block (§1.3), never counted for an activity.
    static func isEvent(_ block: ScheduledBlock) -> Bool {
        block.kind == .appleFixed || block.approvalSource == .calendarImport || block.kind == .maruneFixed
            || (block.kind == .projectStepWork && block.approvalSource == .directUser)
    }

    /// The item a plan counts for, once (§1.3): a stamp counts for its slot's item; a project's block with no task
    /// for its project; a task's block for the task when it has slots, else for its project.
    func usualWeekItemKey(
        _ block: ScheduledBlock,
        slots: [UUID: RecurringTimePatternValue],
        info: [String: UsualWeekRead.Item]
    ) -> String? {
        func known(_ target: UsualWeekTarget?) -> String? { target.flatMap { info[$0.key] != nil ? $0.key : nil } }
        switch block.kind {
        case .routineOccurrence:
            return known((block.routineOccurrence?.routineIDSnapshot).map(UsualWeekTarget.routine))
        case .projectStepWork, .flexibleWork:
            guard !Self.isEvent(block) else { return nil }
            if let pid = UsualWeekStamp.patternID(ofKey: block.projectWorkBlock?.generationKey),
               let slot = slots[pid], let key = known(UsualWeekTarget(slot)) {
                return key
            }
            if let task = block.semanticWorkItemID, let key = known(.task(task)) { return key }
            return known(block.semanticProjectID.map(UsualWeekTarget.project))
        default:
            return nil
        }
    }

    static func engineAvailability(_ data: Data?) -> UsualWeekEngine.Item.Availability {
        guard let value = UsualWeekAvailability.decoded(from: data) else { return .usualSlots }
        if value.isAnytime { return .anytime }
        var byDay: [Int: [Range<Int>]] = [:]
        for window in value.windows where window.startMinute < window.endMinute {
            for day in 0..<7 where window.weekdayMask & (day == 6 ? 1 : 1 << (day + 1)) != 0 {
                byDay[day, default: []].append(window.startMinute..<window.endMinute)
            }
        }
        return .windows(byDay)
    }

    private static func startMinute(_ slot: RecurringTimePatternValue) -> Int {
        switch slot.timeShape {
        case .fixed(let start, _): start
        case .flexibleProtected(let start, _, _): start
        }
    }

    static func carve(_ span: (Int, Int), by taken: [(Int, Int)]) -> [(Int, Int)] {
        var parts = [span]
        for t in taken {
            parts = parts.flatMap { p -> [(Int, Int)] in
                guard t.0 < p.1, p.0 < t.1 else { return [p] }
                return [(p.0, t.0), (t.1, p.1)].filter { $0.0 < $0.1 }
            }
        }
        return parts
    }

    // MARK: Writing

    func planningRevision(_ scope: PlanningRevisionScope) throws -> PlanningRevision {
        try PlanningSnapshotService.assemble(
            scope: scope, source: try phase6PlanningSnapshotSource(request: scope.readRequest)
        ).revision
    }

    private func fetchUsualWeekBlock(_ id: UUID) throws -> ScheduledBlock {
        guard let block = try modelContext.fetch(FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate<ScheduledBlock> { $0.id == id }
        )).first else { throw UsualWeekApplyError.stale }
        return block
    }

    /// A planned Marune plan that has not started and has no record.
    private func usualWeekPlan(_ id: UUID, notStartedBy date: Date) throws -> ScheduledBlock {
        let block = try fetchUsualWeekBlock(id)
        guard block.planState == .planned, block.plannedStart >= date, (block.executionRecords ?? []).isEmpty,
              !block.isUserLocked else { throw UsualWeekApplyError.stale }
        return block
    }

    /// The travel an applied change carried after `block`.
    private func usualWeekTravel(after block: ScheduledBlock) throws -> ScheduledBlock? {
        let end = block.plannedEnd
        return try modelContext.fetch(FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate<ScheduledBlock> { $0.plannedStart == end }
        )).first {
            $0.kind == .transit && $0.approvalSource == .planningProposal && $0.planState == .planned
        }
    }

    func cancel(_ block: ScheduledBlock, _ reason: ScheduledBlockCancellationReason, at date: Date) {
        block.planState = .cancelled
        block.cancelledAt = date
        block.cancellationReasonRaw = reason.rawValue
        block.updatedAt = date
    }

    func restore(_ block: ScheduledBlock, at date: Date) {
        block.planState = .planned
        block.cancelledAt = nil
        block.cancellationReasonRaw = nil
        block.pushedOutByBlockID = nil
        block.updatedAt = date
    }

    private func setSpan(_ block: ScheduledBlock, _ start: Date, _ end: Date, at date: Date) {
        let minutes = Int(end.timeIntervalSince(start) / 60)
        block.plannedStart = start
        block.plannedEnd = end
        block.estimatedMinutes = minutes
        block.routineOccurrence?.plannedMinutesSnapshot = minutes
        block.projectWorkBlock?.estimatedMinutesSnapshot = minutes
        block.updatedAt = date
    }

    func usualWeekMutation(
        _ operation: PlanningTrustMutationOperation,
        _ block: ScheduledBlock,
        before: PlanningTrustInterval?,
        after: PlanningTrustInterval?
    ) -> PlanningTrustManualScheduleMutation {
        PlanningTrustBuilder.manualScheduleMutation(
            operation: operation, block: block, beforeInterval: before, afterInterval: after,
            beforeLocked: before == nil ? nil : block.isUserLocked, afterLocked: after == nil ? nil : block.isUserLocked,
            semanticFieldCodes: [operation.rawValue]
        )
    }

    /// A plan a change makes, shaped as a stamp of the item's slot would be.
    private func makeUsualWeekPlan(
        _ target: UsualWeekTarget, _ start: Date, _ end: Date, key: String, timeZone: TimeZone, at date: Date
    ) throws -> ScheduledBlock {
        let minutes = Int(end.timeIntervalSince(start) / 60)
        var deadline: Date?
        let (title, area, category, kind): (String, LifeArea?, ActivityCategory?, ScheduledBlockKind)
        switch target {
        case .routine(let id):
            guard let r = try usualWeekModel(Routine.self, id), r.archivedAt == nil else { throw UsualWeekApplyError.stale }
            (title, area, category, kind) = (r.title, r.lifeArea, r.activityCategory, .routineOccurrence)
        case .project(let id):
            guard let p = try usualWeekModel(Project.self, id), p.archivedAt == nil else { throw UsualWeekApplyError.stale }
            (title, area, category, kind) = (p.title, p.lifeArea, p.activityCategory, .projectStepWork)
        case .task(let id):
            guard let t = try usualWeekModel(WorkItem.self, id), t.status.isRemaining else { throw UsualWeekApplyError.stale }
            deadline = try projectWorkDeadline(for: t, proposedEnd: end)
            (title, area, category, kind) = (t.title, t.effectiveLifeArea, t.effectiveActivityCategory, .projectStepWork)
        }
        try validateClassification(lifeArea: area, activityCategory: category, requiresActiveParents: true)
        let normalized = try ScheduleValueValidator.normalizeTitle(title)
        let timing = try ScheduleValueValidator.normalizeTiming(
            plannedStart: start, plannedEnd: end, estimatedMinutes: minutes, timeSemantics: .absolute,
            timeZoneIdentifier: timeZone.identifier, allDayStartDateKey: nil, allDayEndDateKey: nil,
            deadline: deadline, earliestStart: nil, latestEnd: nil
        )
        let block = makeBlock(
            id: UUID(), title: normalized, notes: nil, location: nil, kind: kind, approvalSource: .planningProposal,
            timing: timing, availability: .busy, constraint: .flexible, isUserLocked: false,
            blocksPlanning: ScheduleValueValidator.defaultBlocksPlanning(kind: kind, timeSemantics: .absolute, availability: .busy),
            lifeArea: area, activityCategory: category, at: date
        )
        modelContext.insert(block)
        switch target {
        case .routine(let id):
            let routine = try fetchRoutine(id: id)
            modelContext.insert(RoutineOccurrence(
                routineIDSnapshot: routine.id, titleSnapshot: normalized, durationVariant: .normal,
                plannedMinutesSnapshot: minutes, generationKey: key, routine: routine, scheduledBlock: block, createdAt: date
            ))
        case .project(let id):
            let project = try usualWeekModel(Project.self, id)
            modelContext.insert(ProjectWorkBlock(
                projectIDSnapshot: project?.id, workItemIDSnapshot: nil, projectTitleSnapshot: project?.title,
                workItemTitleSnapshot: "", estimatedMinutesSnapshot: minutes, generationKey: key, workItem: nil,
                scheduledBlock: block, createdAt: date
            ))
        case .task(let id):
            let task = try usualWeekModel(WorkItem.self, id)
            modelContext.insert(ProjectWorkBlock(
                projectIDSnapshot: task?.project?.id, workItemIDSnapshot: task?.id, projectTitleSnapshot: task?.project?.title,
                workItemTitleSnapshot: normalized, estimatedMinutesSnapshot: minutes, generationKey: key, workItem: task,
                scheduledBlock: block, createdAt: date
            ))
        }
        return block
    }

    /// The travel a change carries after its plan (§2.4), as a life block.
    private func makeUsualWeekTravel(_ start: Date, _ end: Date, timeZone: TimeZone, at date: Date) throws -> ScheduledBlock {
        let timing = try ScheduleValueValidator.normalizeTiming(
            plannedStart: start, plannedEnd: end, estimatedMinutes: Int(end.timeIntervalSince(start) / 60),
            timeSemantics: .absolute, timeZoneIdentifier: timeZone.identifier, allDayStartDateKey: nil,
            allDayEndDateKey: nil, deadline: nil, earliestStart: nil, latestEnd: nil
        )
        let block = makeBlock(
            id: UUID(), title: "이동", notes: nil, location: nil, kind: .transit, approvalSource: .planningProposal,
            timing: timing, availability: .busy, constraint: .protected, isUserLocked: false,
            blocksPlanning: ScheduleValueValidator.defaultBlocksPlanning(kind: .transit, timeSemantics: .absolute, availability: .busy),
            lifeArea: nil, activityCategory: nil, at: date
        )
        modelContext.insert(block)
        return block
    }
}
