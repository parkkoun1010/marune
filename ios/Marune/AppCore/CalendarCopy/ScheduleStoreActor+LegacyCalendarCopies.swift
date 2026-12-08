import Foundation
import SwiftData

/// The blocks an import made before Marune copied calendars once (DECISIONS 2026-12-01, rule 5): a
/// block that is `.appleFixed`, came from `.calendarImport`, or has an `ExternalEventLink`, a detached
/// one included. They are read by the calendar they came from.
struct LegacyCalendarCopies: Equatable, Sendable {
    struct Group: Identifiable, Equatable, Sendable {
        /// The calendar's fingerprint, else its name, as `legacyCalendarGroupID` writes it; "" for the
        /// blocks with neither.
        let id: String
        /// The calendar's name as its link saw it last, or nil.
        let calendarTitle: String?
        let timedCount: Int
        let allDayCount: Int
    }

    /// One earlier import as it was read, so that a move refuses a store that changed since.
    struct Version: Equatable, Sendable {
        let blockID: UUID
        let blockUpdatedAt: Date
        let linkUpdatedAt: Date?
    }

    let groups: [Group]
    let versions: [Version]

    var isEmpty: Bool { versions.isEmpty }
}

/// What `convertLegacyCalendarCopies` wrote.
struct LegacyCalendarCopyMoveReceipt: Equatable, Sendable {
    /// Timed blocks that are 일정 now.
    let scheduleEntries: Int
    /// All-day blocks that are 메모 now.
    let memos: Int
    /// Timed blocks replaced earlier, which only lost their link.
    let replaced: Int
    /// Blocks moved with no origin kept, for a link without the event's identifier or no link:
    /// importing that event again copies it again.
    let withoutOrigin: Int
}

enum LegacyCalendarCopyMoveError: Error, Equatable, Sendable {
    /// The earlier imports are not the ones the move was given.
    case changedSinceRead
    /// A calendar has no 카테고리.
    case categoryMissing(groupID: String)
    /// A timer runs on one of them.
    case timerRunning
}

extension ScheduleStoreActor {
    /// Every earlier import, grouped by the calendar it came from.
    func fetchLegacyCalendarCopies() throws -> LegacyCalendarCopies {
        legacyCalendarCopies(of: try legacyCalendarCopyBlocks())
    }

    /// Moves every earlier import into what a copy writes today, in place and in one save (rule 5):
    /// a timed block, planned or cancelled, becomes an 일정 in its calendar's 카테고리, one replaced
    /// earlier only loses its link, and an all-day block becomes a 메모 that keeps the 카테고리 it was
    /// given or takes its calendar's. Each link's event is kept as an `ImportOrigin` with the copy's
    /// key, so an import of it later writes nothing, and the link is deleted. Execution records and
    /// earlier trust events stay as they are. `categories` maps each group's ID to a 카테고리, and
    /// `expected` is the read the user saw; a floating time takes `timeZone`, as the copy reads it.
    /// Refuses with nothing written when the earlier imports changed since that read or a timer runs
    /// on one of them.
    func convertLegacyCalendarCopies(
        categories: [String: UUID],
        expected: LegacyCalendarCopies,
        timeZone: TimeZone,
        at date: Date
    ) throws -> LegacyCalendarCopyMoveReceipt {
        do {
            let blocks = try legacyCalendarCopyBlocks()
            let current = legacyCalendarCopies(of: blocks)
            guard current == expected else {
                throw LegacyCalendarCopyMoveError.changedSinceRead
            }
            guard !blocks.isEmpty else {
                return LegacyCalendarCopyMoveReceipt(scheduleEntries: 0, memos: 0, replaced: 0, withoutOrigin: 0)
            }
            try requireNoRunningTimer(on: blocks)
            var areas: [String: LifeArea] = [:]
            for group in current.groups {
                guard let lifeAreaID = categories[group.id] else {
                    throw LegacyCalendarCopyMoveError.categoryMissing(groupID: group.id)
                }
                guard let area = try workItemRelationships(.standalone(lifeAreaID: lifeAreaID)).lifeArea else {
                    throw DomainValidationError.workItemLifeAreaRequired
                }
                areas[group.id] = area
            }

            let trustBaseline = try planningTrustSourceBaseline()
            var sortOrders: [UUID: Int] = [:]
            var mutations: [PlanningTrustManualScheduleMutation] = []
            var scheduleEntries = 0
            var memos = 0
            var replaced = 0
            var withoutOrigin = 0
            for block in blocks {
                let link = block.externalEventLink
                guard let area = areas[Self.legacyCalendarGroupID(link)] else {
                    throw LegacyCalendarCopyMoveError.changedSinceRead
                }
                let before = PlanningTrustScheduleState(block)
                if block.isAllDay {
                    makeLegacyMemo(block, area: area)
                    memos += 1
                } else if block.planState == .superseded {
                    replaced += 1
                } else {
                    try makeLegacyScheduleEntry(
                        block,
                        area: area,
                        timeZone: timeZone,
                        sortOrders: &sortOrders,
                        at: date
                    )
                    scheduleEntries += 1
                }
                if let link {
                    if let key = Self.legacyOriginKey(link) {
                        modelContext.insert(ImportOrigin(originKey: key, scheduledBlockID: block.id, createdAt: date))
                    } else {
                        withoutOrigin += 1
                    }
                    block.externalEventLink = nil
                    modelContext.delete(link)
                } else {
                    withoutOrigin += 1
                }
                block.updatedAt = date
                try validateStoredBlock(block)
                let after = PlanningTrustScheduleState(block)
                let fields = after.changedFieldCodes(from: before) + (link == nil ? [] : ["externalLink"])
                mutations.append(PlanningTrustBuilder.manualScheduleMutation(
                    operation: .update,
                    block: block,
                    beforeInterval: nil,
                    afterInterval: nil,
                    beforeLocked: fields.contains("isUserLocked") ? before.isUserLocked : nil,
                    afterLocked: fields.contains("isUserLocked") ? after.isUserLocked : nil,
                    semanticFieldCodes: fields
                ))
            }
            try legacyMoveSaveOrRollback(trustBaseline: trustBaseline, mutations: mutations, at: date)
            return LegacyCalendarCopyMoveReceipt(
                scheduleEntries: scheduleEntries,
                memos: memos,
                replaced: replaced,
                withoutOrigin: withoutOrigin
            )
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw error
        }
    }

    /// The group of a link's calendar: its fingerprint, else its name, else "" with the blocks that
    /// have no link.
    static func legacyCalendarGroupID(_ link: ExternalEventLink?) -> String {
        if let fingerprint = ScheduleValueValidator.normalizeOptionalText(link?.calendarFingerprint) {
            return "calendar:" + fingerprint
        }
        if let title = ScheduleValueValidator.normalizeOptionalText(link?.calendarTitleSnapshot) {
            return "title:" + title
        }
        return ""
    }

    /// The key the copy keeps for the event a link names (`OutsideCalendarEvent.originKey`), with the
    /// original occurrence's date for an occurrence of a repeat or a detached one, as the copy reads
    /// them. Nil for a link without the event's identifier, or an occurrence without its date.
    static func legacyOriginKey(_ link: ExternalEventLink) -> String? {
        guard let identifier = link.externalIdentifier, !identifier.isEmpty else { return nil }
        // The import kept a series key only for an event with a repeat rule.
        guard link.seriesKey != nil || link.isDetachedOccurrence else {
            return OutsideCalendarEvent.originKey(
                source: OutsideCalendarEvent.eventKitSource,
                identifier: identifier,
                occurrenceDateKey: nil
            )
        }
        guard let dateKey = link.originalOccurrenceLocalDateKey, !dateKey.isEmpty else { return nil }
        return OutsideCalendarEvent.originKey(
            source: OutsideCalendarEvent.eventKitSource,
            identifier: identifier,
            occurrenceDateKey: dateKey
        )
    }

    /// Every earlier import, by start, so the tasks a move writes take their order in time.
    private func legacyCalendarCopyBlocks() throws -> [ScheduledBlock] {
        let appleFixed = ScheduledBlockKind.appleFixed.rawValue
        let calendarImport = ScheduleApprovalSource.calendarImport.rawValue
        let marked = try modelContext.fetch(FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate { $0.kindRaw == appleFixed || $0.approvalSourceRaw == calendarImport }
        ))
        let linked = try modelContext.fetch(FetchDescriptor<ExternalEventLink>()).compactMap(\.scheduledBlock)
        var seen: Set<UUID> = []
        return (marked + linked)
            .filter { seen.insert($0.id).inserted }
            .sorted { ($0.plannedStart, $0.id.uuidString) < ($1.plannedStart, $1.id.uuidString) }
    }

    private func legacyCalendarCopies(of blocks: [ScheduledBlock]) -> LegacyCalendarCopies {
        let groups = Dictionary(grouping: blocks) { Self.legacyCalendarGroupID($0.externalEventLink) }
            .map { id, members in
                let named = members.compactMap(\.externalEventLink).filter {
                    ScheduleValueValidator.normalizeOptionalText($0.calendarTitleSnapshot) != nil
                }
                let latest = named.max { ($0.updatedAt, $0.id.uuidString) < ($1.updatedAt, $1.id.uuidString) }
                return LegacyCalendarCopies.Group(
                    id: id,
                    calendarTitle: ScheduleValueValidator.normalizeOptionalText(latest?.calendarTitleSnapshot),
                    timedCount: members.count(where: { !$0.isAllDay }),
                    allDayCount: members.count(where: { $0.isAllDay })
                )
            }
            .sorted { lhs, rhs in
                switch (lhs.calendarTitle, rhs.calendarTitle) {
                case let (left?, right?) where left != right:
                    return left.localizedStandardCompare(right) == .orderedAscending
                case (.some, nil):
                    return true
                case (nil, .some):
                    return false
                default:
                    return lhs.id < rhs.id
                }
            }
        let versions = blocks
            .map {
                LegacyCalendarCopies.Version(
                    blockID: $0.id,
                    blockUpdatedAt: $0.updatedAt,
                    linkUpdatedAt: $0.externalEventLink?.updatedAt
                )
            }
            .sorted { $0.blockID.uuidString < $1.blockID.uuidString }
        return LegacyCalendarCopies(groups: groups, versions: versions)
    }

    private func requireNoRunningTimer(on blocks: [ScheduledBlock]) throws {
        let inProgress = ExecutionState.inProgress.rawValue
        let running = Set(try modelContext.fetch(FetchDescriptor<ExecutionRecord>(
            predicate: #Predicate { $0.voidedAt == nil && $0.executionStateRaw == inProgress }
        )).compactMap(\.scheduledBlockIDSnapshot))
        guard !blocks.contains(where: { running.contains($0.id) }) else {
            throw LegacyCalendarCopyMoveError.timerRunning
        }
    }

    /// A 메모 as Marune keeps one (`isMaruneMemo`), on its own dates, in the 카테고리 it was given or
    /// else its calendar's.
    private func makeLegacyMemo(_ block: ScheduledBlock, area: LifeArea) {
        block.kind = .maruneFixed
        block.approvalSource = .directUser
        block.constraint = .hard
        block.availability = .free
        block.isUserLocked = false
        block.blocksPlanning = false
        if block.lifeArea == nil {
            block.lifeArea = area
        }
    }

    /// An 일정 as `copyScheduleEntries` writes one, made in place: a task of its own in the calendar's
    /// 카테고리 and the block's detail, both created when the block was, which is what makes the task
    /// read as an 일정 (`WorkItem.isScheduleEntry`). The block keeps its times, plan state, and
    /// cancellation, and a floating time is fixed in `timeZone`.
    private func makeLegacyScheduleEntry(
        _ block: ScheduledBlock,
        area: LifeArea,
        timeZone: TimeZone,
        sortOrders: inout [UUID: Int],
        at date: Date
    ) throws {
        // An event under a minute still holds one: a task's estimate is never zero.
        let minutes = max(1, Int(block.plannedEnd.timeIntervalSince(block.plannedStart) / 60))
        if sortOrders[area.id] == nil {
            sortOrders[area.id] = try nextWorkItemSortOrder(for: .standalone(lifeAreaID: area.id))
        }
        let sortOrder = sortOrders[area.id, default: 0]
        sortOrders[area.id] = sortOrder + 1
        let item = WorkItem(
            title: try ScheduleValueValidator.normalizeTitle(block.title),
            status: .notStarted,
            estimatedMinutes: minutes,
            sortOrder: sortOrder,
            standaloneLifeArea: area,
            createdAt: block.createdAt,
            updatedAt: date
        )
        _ = try WorkItemDomainValidator.validate(item)
        let detail = ProjectWorkBlock(
            workItemIDSnapshot: item.id,
            workItemTitleSnapshot: item.title,
            estimatedMinutesSnapshot: minutes,
            workItem: item,
            scheduledBlock: block,
            createdAt: block.createdAt
        )
        modelContext.insert(item)
        modelContext.insert(detail)
        block.projectWorkBlock = detail
        block.kind = .projectStepWork
        block.approvalSource = .directUser
        block.constraint = .hard
        block.availability = .busy
        block.isUserLocked = true
        block.blocksPlanning = true
        block.timeSemantics = .absolute
        block.timeZoneIdentifier = block.timeZoneIdentifier ?? timeZone.identifier
        block.estimatedMinutes = minutes
        block.deadline = nil
        block.earliestStart = nil
        block.latestEnd = nil
        block.lifeArea = area
        block.activityCategory = nil
        area.updatedAt = date
    }

    /// One planningSource event for the tasks the move made, one manualSchedule event that updates
    /// every block, and one gated save, as `directAddSaveOrRollback` writes a copy's; any failure
    /// rolls all of it back.
    private func legacyMoveSaveOrRollback(
        trustBaseline: PlanningTrustSourceBaseline,
        mutations: [PlanningTrustManualScheduleMutation],
        at date: Date
    ) throws {
        do {
            let sourceMutations = PlanningTrustBuilder.sourceMutations(
                before: trustBaseline,
                after: try planningTrustSourceBaseline()
            )
            if !sourceMutations.isEmpty {
                try insertTrustEvent(draft: PlanningTrustEventDraft(
                    payload: .planningSource(PlanningTrustPlanningSourcePayload(mutations: sourceMutations)),
                    consentBoundary: .manualPlanningSourceEdit,
                    occurredAt: date,
                    correlationKind: .planningSource,
                    correlationID: sourceMutations.count == 1
                        ? sourceMutations[0].source.id.uuidString
                        : PlanningTrustCodec.semanticFingerprint(
                            sourceMutations.map(String.init(reflecting:))
                        )
                ))
            }
            let payload = PlanningTrustManualSchedulePayload(mutations: mutations)
            try insertTrustEvent(draft: PlanningTrustEventDraft(
                payload: .manualSchedule(payload),
                consentBoundary: .manualScheduleEdit,
                occurredAt: date,
                correlationKind: .scheduledBlock,
                correlationID: payload.mutations.count == 1
                    ? payload.mutations[0].blockID.uuidString
                    : PlanningTrustCodec.semanticFingerprint(payload.mutations.map(String.init(reflecting:)))
            ))
            try beforeSave?()
            try operationalGate.withWriteAccess {
                try modelContext.save()
            }
        } catch {
            rollbackModelContextAndTrustLedgerPosition()
            throw ScheduleServiceError.persistenceFailure
        }
    }
}
