import Foundation
import SwiftData
import Testing
@testable import Marune

struct StoredOccurrence: Equatable {
    let variant: RoutineDurationVariant
    let plannedMinutes: Int
    let estimatedMinutes: Int?
    let spanMinutes: Int

    /// An occurrence whose stored length agrees everywhere.
    init(_ variant: RoutineDurationVariant, minutes: Int) {
        self.variant = variant
        plannedMinutes = minutes
        estimatedMinutes = minutes
        spanMinutes = minutes
    }

    init(variant: RoutineDurationVariant, plannedMinutes: Int, estimatedMinutes: Int?, spanMinutes: Int) {
        self.variant = variant
        self.plannedMinutes = plannedMinutes
        self.estimatedMinutes = estimatedMinutes
        self.spanMinutes = spanMinutes
    }
}

@MainActor
struct PersonalMVPJourney {
    nonisolated static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Seoul") ?? .current
        value.locale = Locale(identifier: "ko_KR")
        return value
    }()

    /// A local time in November 2026, where the 5th is a Thursday and the 8th
    /// is the Sunday that ends the Monday-first week.
    nonisolated static func date(day: Int, hour: Int = 6, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            year: 2026, month: 11, day: day, hour: hour, minute: minute
        )) ?? .distantPast
    }

    let root: URL
    let now: Date
    let persistence: PersistenceController
    let dataSource: PlanningCommandDataSource

    /// Thursday morning by default, leaving the rest of the week to plan into.
    static func open(
        now: Date = PersonalMVPJourney.date(day: 5)
    ) async throws -> PersonalMVPJourney {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "PersonalMVP-\(UUID().uuidString)",
            isDirectory: true
        )
        let persistence = try PersistenceController(
            store: .onDisk(root.appendingPathComponent("Marune.store")),
            currentTimeProvider: { now }
        )
        return PersonalMVPJourney(
            root: root,
            now: now,
            persistence: persistence,
            dataSource: PlanningCommandDataSource(
                store: persistence.planningOwner,
                calendar: calendar,
                currentTimeProvider: { now }
            )
        )
    }

    /// Thursday night of the week that exposed the all-or-nothing plan. A
    /// week's Monday to Wednesday have passed, and Friday holds less than all
    /// its candidates need.
    static func openDenseEvening() async throws -> PersonalMVPJourney {
        let journey = try await open(now: date(day: 5, hour: 21, minute: 24))
        try await journey.leaveFree(weekday: thursday, [(22 * 60, 23 * 60 + 30)])
        try await journey.leaveFree(weekday: friday, [
            (8 * 60 + 30, 10 * 60), (19 * 60, 20 * 60), (20 * 60 + 30, 23 * 60 + 30),
        ])
        try await journey.leaveFree(weekday: saturday, [
            (8 * 60 + 30, 10 * 60), (12 * 60, 20 * 60), (20 * 60 + 30, 23 * 60 + 30),
        ])
        try await journey.leaveFree(weekday: sunday, [
            (8 * 60 + 30, 13 * 60), (14 * 60, 17 * 60), (19 * 60, 20 * 60), (20 * 60 + 30, 22 * 60),
        ])
        return journey
    }

    /// Room for one occurrence of an hour on each of the three days left in the week: an hour and
    /// a half free, since two need two hours. The half hours left over keep the allocator, which
    /// counts minutes, from running short, so placement decides what is left out. Until step 1 a
    /// free next Monday to Wednesday in the seven-day horizon did that; the plan now ends on Sunday.
    static func openWithThreeFreeHours() async throws -> PersonalMVPJourney {
        let journey = try await open(now: date(day: 5, hour: 21))
        try await journey.leaveFree(weekday: thursday, [])
        for weekday in [friday, saturday, sunday] {
            try await journey.leaveFree(weekday: weekday, [(9 * 60, 10 * 60 + 30)])
        }
        return journey
    }

    /// Thursday night, with only the given windows free in what is left of the week.
    static func openLeavingFree(
        _ windows: [Int: [(start: Int, end: Int)]]
    ) async throws -> PersonalMVPJourney {
        let journey = try await open(now: date(day: 5, hour: 21))
        for weekday in [thursday, friday, saturday, sunday] {
            try await journey.leaveFree(weekday: weekday, windows[weekday] ?? [])
        }
        return journey
    }

    /// One free hour on each of three days and no other time in the horizon, so
    /// the allocator, which counts minutes, runs out too.
    static func openWithThreeFreeHoursInTheHorizon() async throws -> PersonalMVPJourney {
        let journey = try await open(now: date(day: 5, hour: 21))
        try await journey.leaveFree(weekday: thursday, [])
        for weekday in [friday, saturday, sunday] {
            try await journey.leaveFree(weekday: weekday, [(9 * 60, 10 * 60)])
        }
        for weekday in [monday, tuesday, wednesday] {
            try await journey.leaveFree(weekday: weekday, [])
        }
        return journey
    }

    /// The blocks of the Saturday that the user's new 16:00 block displaces.
    struct DisplacedSaturday {
        let reading: UUID
        let calligraphy: UUID
        let knitting: UUID
        let calligraphyRoutine: UUID
    }

    /// Saturday 2026-11-07 at 14:30, a sample week with synthetic IDs. The user
    /// then added 16:00–20:00, 20:30–21:00, and a one-day 21:00–23:30. 독서, 서예,
    /// and 뜨개질 must move. Today only 15:20–16:00 is free and Sunday already holds a
    /// 독서, so before the week ends only 독서 has no place left.
    static func openDisplacedSaturday(
        readingMinimum: Int? = nil
    ) async throws -> (PersonalMVPJourney, DisplacedSaturday) {
        let journey = try await open(now: date(day: 7, hour: 14, minute: 30))
        let hobby = try await journey.area("취미")
        let health = try await journey.area("운동")
        let knitting = try await journey.routine("뜨개질 연습", area: hobby, minutes: 60, occurrencesPerWeek: 2)
        let reading = try await journey.routine("독서 연습", area: hobby, minutes: 60, occurrencesPerWeek: 7)
        let calligraphy = try await journey.routine("서예 연습", area: hobby, minutes: 60, occurrencesPerWeek: 1)
        let yoga = try await journey.routine("요가 연습", area: hobby, minutes: 90, occurrencesPerWeek: 3)
        let gym = try await journey.routine("헬스/샤워", area: health, minutes: 110, occurrencesPerWeek: 6)
        let drawing = try await journey.routine("드로잉", area: hobby, minutes: 90, occurrencesPerWeek: 3)

        let saturdays = try RecurringWeekdaySet(bitmask: 1 << (saturday - 1))
        let sundays = try RecurringWeekdaySet(bitmask: 1 << (sunday - 1))
        let weekend = try RecurringWeekdaySet(bitmask: saturdays.bitmask | sundays.bitmask)
        let patterns: [(String, RecurringTimePatternKind, RecurringWeekdaySet, Int, Int)] = [
            ("수면", .sleep, weekend, 0, 8 * 60),
            ("아침", .meal, weekend, 8 * 60, 30),
            ("청소", .lifeMaintenance, saturdays, 10 * 60, 60),
            ("점심", .meal, saturdays, 11 * 60, 60),
            ("점심", .meal, sundays, 13 * 60, 60),
            ("프로젝트 풀", .fixedCommitment, sundays, 17 * 60, 2 * 60),
            ("저녁", .meal, weekend, 20 * 60, 30),
            ("주간 정리", .lifeMaintenance, sundays, 22 * 60, 90),
            ("자기 전", .lifeMaintenance, weekend, 23 * 60 + 30, 30),
        ]
        for (label, kind, weekdays, start, minutes) in patterns {
            try await journey.recurring(
                label, kind: kind, weekdays: weekdays, startMinute: start, durationMinutes: minutes
            )
        }

        func onSaturday(_ hour: Int, _ minute: Int = 0) -> Date { date(day: 7, hour: hour, minute: minute) }
        func onSunday(_ hour: Int, _ minute: Int = 0) -> Date { date(day: 8, hour: hour, minute: minute) }
        // 요가 and 헬스 have passed with no result, and 드로잉 is under way.
        try journey.approvedOccurrence(of: yoga, at: onSaturday(8, 30), minutes: 90)
        try journey.approvedOccurrence(of: gym, at: onSaturday(12), minutes: 110)
        try journey.approvedOccurrence(of: drawing, at: onSaturday(13, 50), minutes: 90)
        let readingBlock = try journey.approvedOccurrence(of: reading, at: onSaturday(15, 20), minutes: 60)
        let calligraphyBlock = try journey.approvedOccurrence(of: calligraphy, at: onSaturday(16, 20), minutes: 60)
        let knittingBlock = try journey.approvedOccurrence(of: knitting, at: onSaturday(17, 20), minutes: 60)
        try journey.approvedOccurrence(of: gym, at: onSunday(8, 30), minutes: 110)
        try journey.approvedOccurrence(of: yoga, at: onSunday(10, 20), minutes: 90)
        try journey.approvedOccurrence(of: reading, at: onSunday(11, 50), minutes: 60)
        try journey.approvedOccurrence(of: drawing, at: onSunday(14), minutes: 90)

        try await journey.fixedBlock("직접 일정", from: onSaturday(16), to: onSaturday(20))
        try await journey.fixedBlock("직접 일정", from: onSaturday(20, 30), to: onSaturday(21))
        try await journey.recurring(
            "하루 약속", kind: .fixedCommitment, weekdays: saturdays,
            startMinute: 21 * 60, durationMinutes: 150, onlyOn: "2026-11-07"
        )
        if let readingMinimum {
            try await journey.confirmTarget(
                source: .routine(routineID: reading),
                target: .band(try AllocationTargetBand(
                    minimum: .occurrences(try PlanningOccurrenceCount(readingMinimum)),
                    desired: .occurrences(try PlanningOccurrenceCount(7))
                ))
            )
        }
        return (journey, DisplacedSaturday(
            reading: readingBlock,
            calligraphy: calligraphyBlock,
            knitting: knittingBlock,
            calligraphyRoutine: calligraphy
        ))
    }

    static let sunday = 1
    static let monday = 2
    static let tuesday = 3
    static let wednesday = 4
    static let thursday = 5
    static let friday = 6
    static let saturday = 7

    func close() {
        try? FileManager.default.removeItem(at: root)
    }

    /// The same store at a later moment, as when the user comes back on another day.
    func at(_ later: Date) -> PersonalMVPJourney {
        PersonalMVPJourney(
            root: root,
            now: later,
            persistence: persistence,
            dataSource: PlanningCommandDataSource(
                store: persistence.planningOwner,
                calendar: Self.calendar,
                currentTimeProvider: { later }
            )
        )
    }

    /// Every goal stored for one item, current or not.
    func storedGoalCount(of sourceID: UUID) throws -> Int {
        try persistence.container.mainContext.fetch(FetchDescriptor<ConfirmedPlanningIntent>())
            .filter { $0.sourceStableID == sourceID }
            .count
    }

    /// A 집중 project with a deadline, which puts its 할 일 in the plan's work with no goal.
    func deadlineProject(_ title: String, area: UUID, deadline: Date) async throws -> UUID {
        try await persistence.planningOwner.createProject(
            values: ProjectWriteValues(
                title: title, notes: nil, outcome: nil, completionCriteria: nil, deadline: deadline,
                status: .active, paceState: .frontline, lifeAreaID: area, activityCategoryID: nil
            ),
            at: now
        ).id
    }

    /// A 할 일 of a project typed in the day before, so no block a plan gives it reads as an 일정.
    func task(
        _ title: String,
        minutes: Int?,
        project: UUID,
        deadline: WorkItemDeadline = .none
    ) async throws -> PlanningWriteReceipt {
        try await persistence.planningOwner.createWorkItem(
            values: WorkItemWriteValues(
                title: title, notes: nil, status: .notStarted, estimatedMinutes: minutes,
                isCritical: false, deadline: deadline, placement: .project(projectID: project)
            ),
            at: now.addingTimeInterval(-86_400)
        )
    }

    /// A deadline on a local date of the journey's November.
    func dueOn(day: Int) throws -> WorkItemDeadline {
        try WorkItemDeadline.dateOnly(on: Self.date(day: day, hour: 12), calendar: Self.calendar)
    }

    func markInProgress(_ task: PlanningWriteReceipt) async throws {
        _ = try await persistence.planningOwner.setWorkItemStatus(
            id: task.id, expectedUpdatedAt: task.updatedAt, status: .inProgress, at: now
        )
    }

    /// Blocks a calendar weekday except the given windows, in minutes from midnight.
    func leaveFree(weekday: Int, _ windows: [(start: Int, end: Int)]) async throws {
        let days = try RecurringWeekdaySet(bitmask: 1 << (weekday - 1))
        var cursor = 0
        for window in windows + [(start: 24 * 60, end: 24 * 60)] {
            if window.start > cursor {
                try await recurring(
                    "막힌 시간", kind: .fixedCommitment, weekdays: days,
                    startMinute: cursor, durationMinutes: window.start - cursor
                )
            }
            cursor = window.end
        }
    }

    /// Keeps a contiguous stretch of a weekday's window unplanned.
    func flexibleProtection(
        weekday: Int,
        startMinute: Int,
        windowMinutes: Int,
        requiredMinutes: Int
    ) async throws {
        _ = try await persistence.planningOwner.createRecurringTimePattern(
            values: RecurringTimePatternWriteValues(
                label: "식사",
                kind: .meal,
                weekdays: try RecurringWeekdaySet(bitmask: 1 << (weekday - 1)),
                timeShape: .flexibleProtected(
                    windowStartMinute: startMinute,
                    windowLengthMinutes: windowMinutes,
                    requiredProtectedMinutes: requiredMinutes
                ),
                treatment: .protected,
                activeStartDateKey: nil,
                activeEndDateKey: nil,
                travelBeforeMinutes: 0,
                travelAfterMinutes: 0,
                origin: .manual,
                provenance: nil
            ),
            at: now
        )
    }

    /// A 유동 item on every day of the week. A window of the whole day is an item
    /// without a 시간대 (2026-11-20).
    func flexibleProtectionEveryDay(
        startMinute: Int,
        windowMinutes: Int,
        requiredMinutes: Int
    ) async throws {
        _ = try await persistence.planningOwner.createRecurringTimePattern(
            values: RecurringTimePatternWriteValues(
                label: "운동 시간",
                kind: .lifeMaintenance,
                weekdays: try RecurringWeekdaySet(bitmask: 0x7f),
                timeShape: .flexibleProtected(
                    windowStartMinute: startMinute,
                    windowLengthMinutes: windowMinutes,
                    requiredProtectedMinutes: requiredMinutes
                ),
                treatment: .protected,
                activeStartDateKey: nil,
                activeEndDateKey: nil,
                travelBeforeMinutes: 0,
                travelAfterMinutes: 0,
                origin: .manual,
                provenance: nil
            ),
            at: now
        )
    }

    /// The routines of the dense week in list order, 16 occurrences in all.
    func denseWeekRoutines() async throws -> [UUID] {
        let area = try await area("생활")
        var routines: [UUID] = []
        for (title, lengths, times) in [
            ("헬스", [110, 73, 37], 3),
            ("독서", [60, 40, 20], 4),
            ("드로잉", [90, 60, 30], 3),
            ("요가", [90, 60, 30], 3),
            ("뜨개질", [60, 40, 20], 2),
            ("서예", [60, 40, 20], 1),
        ] {
            routines.append(try await routine(
                title, area: area, normal: lengths[0], reduced: lengths[1], minimum: lengths[2],
                occurrencesPerWeek: times
            ))
        }
        return routines
    }

    func commitmentID(of routine: UUID) -> CommitmentID {
        CommitmentID(rawValue: "routine:\(routine.uuidString.lowercased())")
    }

    func occurrences(of routine: UUID, in proposal: PlanningProposal) -> Int {
        proposal.scheduleCandidates.filter { $0.commitmentID == commitmentID(of: routine) }.count
    }

    /// The occurrences the proposal leaves out, by routine commitment: the largest deficit of each,
    /// as the proposal names them.
    func leftOut(in proposal: PlanningProposal) -> [CommitmentID: Int] {
        var result: [CommitmentID: Int] = [:]
        for deficit in proposal.allocationPlan.deficits {
            guard case .occurrences(let count) = deficit.amount else { continue }
            result[deficit.commitmentID] = max(result[deficit.commitmentID] ?? 0, count.value)
        }
        return result
    }

    /// Every new block any proposal of the outcome would place.
    func scheduled(in outcome: PlanningOutcome) -> [ScheduleCandidate] {
        guard case .proposals(let set) = outcome else { return [] }
        return ([set.primary].compactMap { $0 } + set.alternatives).flatMap(\.scheduleCandidates)
    }

    /// The left-out work of `proposal` that still has a place in the free time the proposal leaves,
    /// one line each (2026-11-25). Left out is work with no block in the proposal whose commitment
    /// the proposal names as short for lack of room. A place keeps the rules placement keeps: free
    /// in the proposal's final layout, inside the work's valid windows (a task's deadline, a
    /// routine's week) and after the plan's earliest start, off every day its routine holds before
    /// this plan or in it, and leaving each 유동 item its stretch. Places are tried at either end of
    /// each free stretch, where placement tries them. A task that can go in pieces (S11) fits when
    /// it fits whole or in pieces, as placement tries them.
    func leftOutWorkThatFits(in proposal: PlanningProposal) async throws -> [String] {
        let context = try await dataSource.load(request).build.context
        try #require(context.revision == proposal.revision)
        let resources = context.resources
        let horizon = resources.horizon
        let moved = Dictionary(uniqueKeysWithValues: proposal.existingBlockChanges.map {
            ($0.blockID, $0.after)
        })
        let cancelled = Set(proposal.existingBlockCancellations.map(\.blockID))
        let blocks = resources.existingBlocks.filter {
            $0.occupiesCapacity && !cancelled.contains($0.blockID)
        }
        let occupied = blocks.map { moved[$0.blockID] ?? $0.interval }
            + proposal.scheduleCandidates.map(\.interval)
        let unavailable = resources.windows.filter { $0.kind != .allocatable }.map(\.interval)
        let free = try PlacementIntervalGeometry.subtract(
            occupied,
            from: PlanningIntervalNormalizer.normalize(
                resources.windows.filter { $0.kind == .allocatable }.map(\.interval),
                clippedTo: horizon
            ),
            horizon: horizon
        )
        let items = Dictionary(uniqueKeysWithValues: context.workGraph.items.map { ($0.id, $0) })
        let days = resources.routineLocalDays
        var held = days.reservedByRoutine.mapValues(Set.init)
        for candidate in proposal.scheduleCandidates {
            guard case .routineOccurrence(let routineID, _, _)? = items[candidate.workItemID]?.source,
                  let day = days.day(containing: candidate.interval.start) else { continue }
            held[routineID, default: []].insert(day)
        }
        for block in blocks {
            guard let routineID = block.routineID, let after = moved[block.blockID],
                  let day = days.day(containing: after.start) else { continue }
            held[routineID, default: []].insert(day)
        }
        var shortForRoom: [CommitmentID: TargetAmount] = [:]
        for deficit in proposal.allocationPlan.deficits
        where deficit.failure == .allocationCapacityExhausted {
            if let current = shortForRoom[deficit.commitmentID],
               try !current.isBelow(deficit.amount) { continue }
            shortForRoom[deficit.commitmentID] = deficit.amount
        }
        let minutes = Dictionary(uniqueKeysWithValues: context.demandEstimates.map {
            ($0.workItemID, $0.planningDuration.minutes)
        })
        let ends = Dictionary(grouping: proposal.scheduleCandidates, by: \.workItemID).compactMapValues {
            $0.map(\.interval.end).max()
        }
        let earliest = ExistingBlockRehome.earliestStart(after: context.now)
        func stamp(_ date: Date) -> String {
            let parts = Self.calendar.dateComponents([.month, .day, .hour, .minute], from: date)
            return String(
                format: "%d/%d %02d:%02d",
                parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0
            )
        }
        var result: [String] = []
        for item in context.workGraph.items
        where ends[item.id] == nil && (item.divisibility == .atomic || item.divisibility == .pieces) {
            guard let length = minutes[item.id], let short = shortForRoom[item.commitmentID],
                  item.dependencies.allSatisfy({ ends[$0] != nil }) else { continue }
            // A whole task longer than its commitment's shortfall is not what was left out.
            if case .duration(let shortfall) = short, length > shortfall.minutes { continue }
            var eligible = try PlacementIntervalGeometry.eligibleFreeIntervals(
                free: free,
                valid: PlacementIntervalGeometry.validIntervals(for: item, horizon: horizon),
                horizon: horizon,
                notBefore: ([earliest] + item.dependencies.compactMap { ends[$0] }).max()
            )
            let what: String
            if case .routineOccurrence(let routineID, _, let ordinal) = item.source {
                eligible = try PlacementIntervalGeometry.subtract(
                    Array(held[routineID] ?? []), from: eligible, horizon: horizon
                )
                what = "occurrence \(ordinal) of routine \(days.listOrder[routineID] ?? -1) in list order"
            } else {
                what = "task \(item.id.rawValue.suffix(4))"
                    + (item.executionConstraint.deadlineEnd.map { " due before \(stamp($0))" } ?? "")
            }
            let places = item.divisibility == .pieces
                ? try PlacementPackingGenerator.pieces(totalMinutes: length, windows: eligible)
                : try PlacementPackingGenerator.atomic(durationMinutes: length, windows: eligible)
            let place = places.first { place in
                FlexibleProtectedCapacityEvaluator.violations(
                    constraints: resources.flexibleProtectedCapacities,
                    occupiedIntervals: occupied + unavailable + place
                ).isEmpty
            }
            if let place {
                let spans = place.map { "\(stamp($0.start))–\(stamp($0.end))" }.joined(separator: " + ")
                result.append("\(what), \(length) min, fits \(spans)")
            }
        }
        return result
    }

    /// Each commitment whose blocks in `proposal` and the shortfall the proposal names for it do
    /// not add up to what the week asks of it, one line each (2026-11-25). The review's "못 넣음"
    /// lines read that shortfall, so a line here is work the review names though the proposal
    /// places it, or work left out that the review does not name.
    func shortfallsThatDoNotAddUp(in proposal: PlanningProposal) async throws -> [String] {
        let context = try await dataSource.load(request).build.context
        try #require(context.revision == proposal.revision)
        func value(_ amount: TargetAmount) -> Int {
            switch amount {
            case .duration(let duration): duration.minutes
            case .occurrences(let count): count.value
            }
        }
        return context.timeState.allocationAlignment.commitments.compactMap { alignment in
            guard let wanted = alignment.desiredDeficit.map(value), wanted > 0 else { return nil }
            let placed = proposal.scheduleCandidates.filter { $0.commitmentID == alignment.commitmentID }
                .reduce(0) { $0 + value($1.allocatedAmount) }
            let named = proposal.allocationPlan.deficits.filter { $0.commitmentID == alignment.commitmentID }
                .map { value($0.amount) }.max() ?? 0
            return placed + named == wanted
                ? nil : "\(alignment.commitmentID.rawValue): placed \(placed), named \(named), wanted \(wanted)"
        }
    }

    /// True when every proposed occurrence of these routines has its routine's one length.
    func keepsTheOneLength(_ routines: [UUID], in proposal: PlanningProposal) throws -> Bool {
        let stored = try persistence.container.mainContext.fetch(FetchDescriptor<Routine>())
        return try routines.allSatisfy { id in
            let minutes = try #require(stored.first { $0.id == id }?.normalMinutes)
            return lengths(of: id, in: proposal).allSatisfy { $0 == minutes }
        }
    }

    /// The proposed minutes of a routine's occurrences, longest first.
    func lengths(of routine: UUID, in proposal: PlanningProposal) -> [Int] {
        proposal.scheduleCandidates.filter { $0.commitmentID == commitmentID(of: routine) }
            .map(\.interval.durationMinutes)
            .sorted(by: >)
    }

    /// Approves the proposal and returns what it stored for each routine, longest first.
    func storedOccurrences(
        approving proposal: PlanningProposal
    ) async throws -> [UUID: [StoredOccurrence]] {
        var result: [UUID: [StoredOccurrence]] = [:]
        for id in try await approvedBlockIDs(proposal) {
            let block = try await persistence.planningOwner.fetchBlock(id: id)
            let occurrence = try #require(block.routineOccurrence)
            let routine = try #require(occurrence.routineIDSnapshot)
            result[routine, default: []].append(StoredOccurrence(
                variant: occurrence.durationVariant,
                plannedMinutes: occurrence.plannedMinutesSnapshot,
                estimatedMinutes: block.estimatedMinutes,
                spanMinutes: Int(block.plannedEnd.timeIntervalSince(block.plannedStart) / 60)
            ))
        }
        return result.mapValues { $0.sorted { $0.plannedMinutes > $1.plannedMinutes } }
    }

    func draft(
        of proposal: PlanningProposal,
        candidates: [ScheduleCandidate]
    ) -> PlacementDraft {
        PlacementDraft(
            allocationPlanKey: proposal.allocationPlanKey,
            allocationPlan: proposal.allocationPlan,
            scheduleCandidates: candidates,
            existingBlockChanges: proposal.existingBlockChanges,
            quality: proposal.quality,
            searchEvidence: proposal.searchEvidence
        )
    }

    /// What 계획 세우기 asks for: the rest of this Monday week.
    var request: PlanningRequest {
        PlanningRequest(
            now: now,
            horizon: (try? PlanningWeek(calendar: Self.calendar).horizon(now: now))
                ?? DateInterval(start: now, duration: 0),
            capacityAuthority: .userRequestedCandidateTime
        )
    }

    func area(_ name: String) async throws -> UUID {
        try await persistence.planningOwner.createLifeAreaForAssignment(
            name: name,
            symbolName: nil,
            at: now
        ).id
    }

    @discardableResult
    func routine(
        _ title: String,
        area: UUID,
        minutes: Int = 30,
        occurrencesPerWeek: Int = 3,
        pace: PaceState = .maintenance
    ) async throws -> UUID {
        try await persistence.planningOwner.createRoutine(
            values: RoutineWriteValues(
                title: title,
                notes: nil,
                paceState: pace,
                normalMinutes: minutes,
                reducedMinutes: minutes,
                minimumMinutes: minutes,
                targetOccurrencesPerWeek: occurrencesPerWeek,
                lifeAreaID: area,
                activityCategoryID: nil
            ),
            at: now
        ).id
    }

    @discardableResult
    func routine(
        _ title: String,
        area: UUID,
        normal: Int,
        reduced: Int,
        minimum: Int,
        occurrencesPerWeek: Int
    ) async throws -> UUID {
        try await persistence.planningOwner.createRoutine(
            values: RoutineWriteValues(
                title: title,
                notes: nil,
                paceState: .maintenance,
                normalMinutes: normal,
                reducedMinutes: reduced,
                minimumMinutes: minimum,
                targetOccurrencesPerWeek: occurrencesPerWeek,
                lifeAreaID: area,
                activityCategoryID: nil
            ),
            at: now
        ).id
    }

    /// A routine of 60 minutes that stores 30 and 15 as its reduced and minimum lengths, as
    /// routines made before 2026-11-22 do. Planning reads neither (2026-11-22).
    @discardableResult
    func shortenable(
        _ title: String,
        area: UUID,
        occurrencesPerWeek: Int
    ) async throws -> UUID {
        try await routine(
            title, area: area, normal: 60, reduced: 30, minimum: 15,
            occurrencesPerWeek: occurrencesPerWeek
        )
    }

    /// A task typed in at `at`, the journey's clock unless given. A task a plan of this clock gives a
    /// block must be typed in earlier, or it reads as an 일정 that + 일정 made (`WorkItem.isScheduleEntry`).
    @discardableResult
    func workItem(
        _ title: String,
        minutes: Int,
        area: UUID,
        at: Date? = nil,
        deadline: WorkItemDeadline = .none
    ) async throws -> UUID {
        try await persistence.planningOwner.createWorkItem(
            values: WorkItemWriteValues(
                title: title,
                notes: nil,
                status: .notStarted,
                estimatedMinutes: minutes,
                isCritical: false,
                deadline: deadline,
                placement: .standalone(lifeAreaID: area)
            ),
            at: at ?? now
        ).id
    }

    /// A 할 일 of a project.
    @discardableResult
    func step(_ title: String, minutes: Int, project: UUID) async throws -> UUID {
        try await persistence.planningOwner.createWorkItem(
            values: WorkItemWriteValues(
                title: title,
                notes: nil,
                status: .notStarted,
                estimatedMinutes: minutes,
                isCritical: false,
                deadline: .none,
                placement: .project(projectID: project)
            ),
            at: now
        ).id
    }

    /// An open project of the weekly plan.
    func project(
        _ title: String,
        area: UUID,
        classification: ProjectClassification = .maintenance
    ) async throws -> UUID {
        let stored = classification.stored(keepingPace: .maintenance)
        return try await persistence.planningOwner.createProject(
            values: ProjectWriteValues(
                title: title, notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
                status: stored.status, paceState: stored.pace, lifeAreaID: area, activityCategoryID: nil
            ),
            at: now
        ).id
    }

    /// What `+` › 일정 › 새 일정 saves: the item and its block in one write, with no 예상 시간 of
    /// its own, as the form leaves it.
    @discardableResult
    func scheduleEntry(
        _ title: String,
        placement: WorkItemPlacement,
        from start: Date,
        to end: Date
    ) async throws -> (workItemID: UUID, scheduledBlockID: UUID) {
        let receipt = try await persistence.planningOwner.createDirectScheduledWorkItem(
            workItem: WorkItemWriteValues(
                title: title, notes: nil, status: .notStarted, estimatedMinutes: nil,
                isCritical: false, deadline: .none, placement: placement
            ),
            schedule: DirectScheduleWriteValues(
                plannedStart: start, plannedEnd: end,
                timeZoneIdentifier: Self.calendar.timeZone.identifier
            ),
            conflictSnapshot: PlanningSnapshot(
                capturedAt: now, horizon: request.horizon,
                revision: PlanningRevision(rawValue: "journey-schedule-entry"),
                projects: [], projectSteps: [], routines: [], scheduledBlocks: [],
                executions: [], externalEvents: [], intentInputs: []
            ),
            calendar: Self.calendar,
            at: now
        )
        return (try #require(receipt.workItemID), receipt.scheduledBlockID)
    }

    /// The work the plan would place for an item: a standalone task or a project's step.
    func workItems(for itemID: UUID, in context: PlanningContext) -> [PlanningWorkItem] {
        context.workGraph.items.filter { item in
            switch item.source {
            case .standaloneWorkItem(let id, _): id == itemID
            case .projectStep(_, let id), .projectStepUnblock(_, let id): id == itemID
            default: false
            }
        }
    }

    /// Sleep every night and classes on weekdays, as a typical week has.
    func typicalWeek() async throws {
        let everyDay = try RecurringWeekdaySet(bitmask: 0b111_1111)
        let weekdays = try RecurringWeekdaySet(bitmask: 0b011_1110)
        try await recurring(
            "수면", kind: .sleep, weekdays: everyDay, startMinute: 23 * 60, durationMinutes: 8 * 60
        )
        try await recurring(
            "수업", kind: .fixedCommitment, weekdays: weekdays,
            startMinute: 10 * 60, durationMinutes: 2 * 60
        )
        try await recurring(
            "오후 수업", kind: .fixedCommitment, weekdays: weekdays,
            startMinute: 14 * 60, durationMinutes: 2 * 60
        )
    }

    /// `onlyOn` limits the pattern to one local date, such as `2026-11-07`.
    @discardableResult
    func recurring(
        _ label: String,
        kind: RecurringTimePatternKind,
        weekdays: RecurringWeekdaySet,
        startMinute: Int,
        durationMinutes: Int,
        onlyOn dateKey: String? = nil
    ) async throws -> UUID {
        try await persistence.planningOwner.createRecurringTimePattern(
            values: RecurringTimePatternWriteValues(
                label: label,
                kind: kind,
                weekdays: weekdays,
                timeShape: .fixed(startMinute: startMinute, durationMinutes: durationMinutes),
                treatment: .unavailable,
                activeStartDateKey: dateKey,
                activeEndDateKey: dateKey,
                travelBeforeMinutes: 0,
                travelAfterMinutes: 0,
                origin: .manual,
                provenance: nil
            ),
            at: now
        ).id
    }

    func fixedBlock(_ title: String, from start: Date, to end: Date) async throws {
        _ = try await persistence.planningOwner.createMaruneFixedBlock(
            ScheduleBlockDraft(title: title, plannedStart: start, plannedEnd: end),
            at: now
        )
    }

    /// A direct block the user may still move, which Planning may not.
    func adjustableBlock(_ title: String, from start: Date, to end: Date) async throws {
        _ = try await persistence.planningOwner.createFlexibleWorkBlock(
            ScheduleBlockDraft(title: title, plannedStart: start, plannedEnd: end),
            at: now
        )
    }

    @discardableResult
    func occurrence(
        of routine: UUID,
        at start: Date,
        variant: RoutineDurationVariant = .normal,
        minutes: Int = 30
    ) async throws -> ScheduleBlockSnapshot {
        try await persistence.planningOwner.createRoutineOccurrenceBlock(
            RoutineOccurrenceBlockDraft(
                routineID: routine,
                durationVariant: variant,
                plannedStart: start,
                plannedEnd: start.addingTimeInterval(Double(minutes * 60))
            ),
            at: now
        )
    }

    /// An occurrence an earlier approved Proposal placed, so Planning may move it.
    /// The store's own create path records a direct user block, which it may not.
    @discardableResult
    func approvedOccurrence(of routineID: UUID, at start: Date, minutes: Int) throws -> UUID {
        let context = persistence.container.mainContext
        let routine = try #require(try context.fetch(FetchDescriptor<Routine>(
            predicate: #Predicate { $0.id == routineID }
        )).first)
        let block = ScheduledBlock(
            title: routine.title,
            kind: .routineOccurrence,
            planState: .planned,
            constraint: .flexible,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(Double(minutes * 60)),
            estimatedMinutes: minutes,
            isUserLocked: false,
            blocksPlanning: true,
            approvedAt: now,
            lifeArea: routine.lifeArea,
            activityCategory: routine.activityCategory,
            createdAt: now,
            updatedAt: now
        )
        let occurrence = RoutineOccurrence(
            routineIDSnapshot: routine.id,
            titleSnapshot: routine.title,
            durationVariant: .normal,
            plannedMinutesSnapshot: minutes,
            routine: routine,
            scheduledBlock: block,
            createdAt: now
        )
        block.routineOccurrence = occurrence
        context.insert(block)
        context.insert(occurrence)
        try context.save()
        return block.id
    }

    /// 일정 상세's time change on the detail's own path (`ScheduleBlockTimeChangeHandler`), saved at once or
    /// confirmed when it asks to review an overlap. Returns the block that stands in its place.
    @discardableResult
    func changeTime(of blockID: UUID, to start: Date, minutes: Int) async throws -> ScheduleBlockSnapshot {
        let owner = persistence.planningOwner
        let block = try await owner.fetchBlock(id: blockID)
        let now = now
        let handler = ScheduleBlockTimeChangeHandler(
            scheduleStore: owner,
            planningDataSource: dataSource,
            calendar: Self.calendar,
            now: { now }
        )
        let request = ScheduleBlockTimeChangeRequest(
            blockID: blockID,
            expectedUpdatedAt: block.updatedAt,
            schedule: DirectScheduleWriteValues(
                plannedStart: start,
                plannedEnd: start.addingTimeInterval(Double(minutes * 60)),
                timeZoneIdentifier: Self.calendar.timeZone.identifier
            )
        )
        if case .review(let review) = try await handler.submit(request) {
            try await handler.confirm(request, review)
        }
        let successor = try #require(try await owner.fetchBlock(id: blockID).supersededByBlockID)
        return try await owner.fetchBlock(id: successor)
    }

    func completedOccurrence(
        of routine: UUID,
        at start: Date,
        variant: RoutineDurationVariant = .normal,
        plannedMinutes: Int = 30,
        actualMinutes: Int = 30
    ) async throws {
        let block = try await occurrence(
            of: routine, at: start, variant: variant, minutes: plannedMinutes
        )
        _ = try await persistence.planningOwner.logManualExecution(
            draft: ManualExecutionDraft(
                blockID: block.id,
                durationSeconds: actualMinutes * 60,
                state: .completed
            ),
            expectedBlockUpdatedAt: block.updatedAt,
            at: now
        )
    }

    /// The local days the proposal schedules new work on, as each day's start.
    func days(of proposal: PlanningProposal) -> Set<Date> {
        Set(proposal.scheduleCandidates.map {
            Self.calendar.startOfDay(for: $0.interval.start)
        })
    }

    func confirmTarget(routine: UUID, occurrences: Int) async throws {
        try await confirmTarget(
            source: .routine(routineID: routine),
            target: .desired(try .occurrences(occurrences))
        )
    }

    /// 목표 수정: a goal for this Monday week. `period` stores it for another period instead, as an
    /// older build stored today and seven days.
    func confirmTarget(
        source: CommitmentSource,
        target: AllocationTargetIntent,
        role: CommitmentRole? = nil,
        strength: CommitmentStrength? = nil,
        period: DateInterval? = nil
    ) async throws {
        let loaded = try await dataSource.load(request)
        let policy = loaded.build.context.commitments.first { $0.source == source }?.policy
        let draft = try StructuredIntentDraftBuilder().make(
            source: source,
            title: "목표",
            strength: strength ?? policy?.strength ?? .intended,
            role: role ?? policy?.role ?? .maintain,
            target: target
        )
        _ = try await dataSource.confirm(ConfirmedIntentConfirmationDraft(
            intents: try IruIntentConfirmation().confirm(
                draft,
                horizon: period ?? PlanningWeek(calendar: Self.calendar).overridePeriod(now: now)
            ),
            origin: .iruConfirmed,
            confirmedAt: now,
            basedOnRevision: loaded.build.context.revision,
            revisionScope: loaded.build.scope
        ))
    }

    /// A goal with no end, as First Run's 계속 and + 루틴's 최소 store one.
    func confirmDefault(
        source: CommitmentSource,
        strength: CommitmentStrength = .intended,
        role: CommitmentRole,
        target: AllocationTargetIntent
    ) async throws {
        let loaded = try await dataSource.load(request)
        _ = try await dataSource.confirm(ConfirmedIntentConfirmationDraft(
            intents: [try ConfirmedCommitmentIntent(
                commitmentSource: source,
                policy: CommitmentPolicy(
                    strength: strength, role: role, horizon: .weekly, allocationTarget: target
                ),
                intentSource: .explicitPersistent,
                scope: .persistent
            )],
            origin: .structuredUI,
            confirmedAt: now,
            basedOnRevision: loaded.build.context.revision,
            revisionScope: loaded.build.scope
        ))
    }

    /// 관리 › 루틴: a new weekly target, everything else as stored.
    func editWeeklyTarget(of routineID: UUID, to occurrences: Int) async throws {
        let routine = try #require(try persistence.container.mainContext.fetch(
            FetchDescriptor<Routine>(predicate: #Predicate { $0.id == routineID })
        ).first)
        _ = try await persistence.planningOwner.updateRoutine(
            id: routineID,
            values: RoutineWriteValues(
                title: routine.title,
                notes: routine.notes,
                paceState: routine.paceState,
                normalMinutes: routine.normalMinutes,
                reducedMinutes: routine.reducedMinutes,
                minimumMinutes: routine.minimumMinutes,
                targetOccurrencesPerWeek: occurrences,
                lifeAreaID: routine.lifeArea?.id,
                activityCategoryID: routine.activityCategory?.id,
                projectID: routine.projectID
            ),
            at: now
        )
    }

    /// A recovery block that runs now, which makes planning hold everything but required work.
    func runningRecoveryBlock(minutes: Int = 60) throws {
        let context = persistence.container.mainContext
        let block = ScheduledBlock(
            title: "회복",
            kind: .recovery,
            planState: .planned,
            constraint: .protected,
            availability: .busy,
            approvalSource: .planningProposal,
            plannedStart: now.addingTimeInterval(-600),
            plannedEnd: now.addingTimeInterval(Double(minutes * 60)),
            estimatedMinutes: minutes,
            isUserLocked: false,
            blocksPlanning: true,
            approvedAt: now,
            createdAt: now,
            updatedAt: now
        )
        context.insert(block)
        try context.save()
    }

    func session() async throws -> PlanningCommandSession {
        let loaded = try await dataSource.load(request)
        return PlanningCommandSession(
            loaded: loaded,
            confirmedIntents: loaded.build.snapshot.intentInputs
        )
    }

    func command() async throws -> PlanningCommandScreenPresentation {
        PlanningCommandPresentationMapper().command(try await session())
    }

    func review(_ proposal: PlanningProposal) async throws -> ProposalReviewViewData {
        PlanningCommandPresentationMapper().proposal(proposal, session: try await session())
    }

    func primaryProposal() async -> PlanningProposal? {
        guard case .proposals(let set)? = try? await dataSource.plan(request) else {
            return nil
        }
        return set.primary
    }

    /// Approves the proposal and returns the blocks it created.
    func approvedBlockIDs(_ proposal: PlanningProposal) async throws -> [UUID] {
        guard case .applied(let success) = try await approve(proposal) else {
            throw PlanningError.invalidRequest
        }
        return success.createdBlockIDs
    }

    func block(on day: Int, among ids: [UUID]) async throws -> ScheduleBlockSnapshot? {
        let start = Self.date(day: day, hour: 0)
        let end = Self.date(day: day + 1, hour: 0)
        for id in ids {
            let block = try await persistence.planningOwner.fetchBlock(id: id)
            if block.plannedStart >= start, block.plannedStart < end { return block }
        }
        return nil
    }

    func approve(
        _ proposal: PlanningProposal,
        context: PlanningApprovalContext = .initial
    ) async throws -> PlanningApplyResult {
        try await dataSource.apply(proposal, PlanningApproval(
            proposalID: proposal.id,
            proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
            revision: proposal.revision,
            approvedAt: now,
            context: context
        ))
    }

    func feedbackCoordinator() throws -> ExecutionFeedbackCoordinator {
        let now = now
        return ExecutionFeedbackCoordinator(
            dataSource: try #require(dataSource.executionFeedback),
            calendar: Self.calendar,
            now: { now }
        )
    }
}
