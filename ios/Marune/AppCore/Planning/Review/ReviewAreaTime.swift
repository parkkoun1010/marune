import Foundation

/// A life area as Reflect's area time reads it.
struct ReviewLifeAreaMetadata: Equatable, Hashable, Sendable {
    let id: UUID
    let name: String
    let sortOrder: Int
    let isArchived: Bool
    /// Settles two areas with the same sort order, as it does in 관리 › 카테고리.
    let createdAt: Date
    /// The stored color (2026-11-21), which Reflect draws while the area is active, as Plan does.
    var color: LifeAreaColor? = nil

    /// The order of 관리 › 카테고리, which is the order of `fetchLifeAreaList()`: active areas before
    /// archived ones, each by sort order, then creation, then id. Reflect's rows and the parts of a
    /// bar follow it.
    static func areInListOrder(_ lhs: ReviewLifeAreaMetadata, _ rhs: ReviewLifeAreaMetadata) -> Bool {
        if lhs.isArchived != rhs.isArchived { return !lhs.isArchived }
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

/// One scheduled block of the review period, reduced to what the area time needs.
struct AreaTimeBlock: Equatable, Hashable, Sendable {
    let blockID: UUID
    let kind: ScheduledBlockKind
    let planState: ScheduledPlanState
    let approvalSource: ScheduleApprovalSource
    /// The area the block's item belongs to. Nil when the item has none.
    let lifeAreaID: UUID?
    let plannedMinutes: Int
    let outcome: PlanExecutionReviewOutcome
    let observedMinutes: Int?
}

/// What the shares of time are counted in.
enum AreaTimeBasis: String, CaseIterable, Equatable, Hashable, Sendable {
    /// 계획: the length each counted block was planned at.
    case planned
    /// 한 것: a completed block at its planned length, a partial block at its entered
    /// minutes, and nothing for a block that was not done, has no record, conflicts, or
    /// is still running. It is the one place where planned length stands in for done time.
    case done
}

/// The minutes of every area for both bases, before any rounding.
struct ReviewAreaTime: Equatable, Hashable, Sendable {
    struct Entry: Equatable, Hashable, Sendable {
        let area: ReviewLifeAreaMetadata
        let plannedMinutes: Int
        let doneMinutes: Int

        func minutes(for basis: AreaTimeBasis) -> Int {
            switch basis {
            case .planned: plannedMinutes
            case .done: doneMinutes
            }
        }
    }

    /// Every area that was given, active or archived, in the stable area order, which is the order
    /// of 관리 › 카테고리: active areas by sort order, creation, and id, followed by archived areas
    /// the same way. Reflect's colors follow the active part of it, as Plan's timeline does, so an
    /// area keeps its color from week to week.
    let entries: [Entry]
    /// The blocks whose minutes are in `entries`. It is the one answer to which blocks Reflect
    /// counts: the 기록 card, the lists, and 항목별 use these blocks and no others.
    let countedBlockIDs: Set<UUID>

    static let empty = ReviewAreaTime(entries: [], countedBlockIDs: [])
}

struct AreaShareRow: Equatable, Hashable, Sendable {
    let area: ReviewLifeAreaMetadata
    let minutes: Int
    let percent: Int
}

struct AreaShareTable: Equatable, Hashable, Sendable {
    let basis: AreaTimeBasis
    let totalMinutes: Int
    /// In the stable area order of `ReviewAreaTime.entries`, not by minutes. Empty when the
    /// total is zero.
    let rows: [AreaShareRow]
}

/// The share of time by life area that Reflect shows. Pure and deterministic: the same
/// blocks and areas give the same table in any order.
///
/// Counted blocks are planned blocks whose item belongs to an area: project work,
/// routines, 할 일, and 일정 added directly (a work block approved by `directUser`).
/// Fixed time (life-frame blocks) and imported calendar events are left out.
struct AreaTimeShareCalculator: Sendable {
    func countsTowardAreaTime(_ block: AreaTimeBlock) -> Bool {
        guard block.planState == .planned,
              block.approvalSource != .calendarImport,
              block.lifeAreaID != nil else { return false }
        switch block.kind {
        case .projectStepWork, .routineOccurrence:
            return true
        // These carry no item, so they belong to no area.
        case .appleFixed, .maruneFixed, .flexibleWork,
             .sleep, .meal, .transit, .lifeMaintenance, .recovery, .intentionalBuffer:
            return false
        }
    }

    /// The area the minutes of a counted block go to, which is one of `knownAreaIDs`. A block that
    /// does not count, or whose area is not known, goes to none.
    private func countedAreaID(_ block: AreaTimeBlock, knownAreaIDs: Set<UUID>) -> UUID? {
        guard countsTowardAreaTime(block),
              let areaID = block.lifeAreaID,
              knownAreaIDs.contains(areaID) else { return nil }
        return areaID
    }

    /// Whether the block puts planned minutes into the share of time: it is counted, its area
    /// is one of `knownAreaIDs`, and it has planned minutes. A week with such a block has area time.
    func hasAreaTime(_ block: AreaTimeBlock, knownAreaIDs: Set<UUID>) -> Bool {
        countedAreaID(block, knownAreaIDs: knownAreaIDs) != nil && block.plannedMinutes > 0
    }

    func doneMinutes(_ block: AreaTimeBlock) -> Int {
        switch block.outcome {
        case .completed: block.plannedMinutes
        case .partial: max(0, block.observedMinutes ?? 0)
        case .explicitlyNotDone, .unknown, .conflicting, .ongoing: 0
        }
    }

    /// Sums counted blocks per area. A block whose area is not in `areas` is dropped, and it
    /// is not among the counted blocks either: a block is counted exactly when its minutes
    /// are in a row.
    func areaTime(blocks: [AreaTimeBlock], areas: [ReviewLifeAreaMetadata]) -> ReviewAreaTime {
        let knownAreaIDs = Set(areas.map(\.id))
        var planned = [UUID: Int]()
        var done = [UUID: Int]()
        var counted = Set<UUID>()
        for block in blocks {
            guard let areaID = countedAreaID(block, knownAreaIDs: knownAreaIDs) else { continue }
            planned[areaID, default: 0] += block.plannedMinutes
            done[areaID, default: 0] += doneMinutes(block)
            counted.insert(block.blockID)
        }
        return ReviewAreaTime(entries: areas.sorted(by: ReviewLifeAreaMetadata.areInListOrder).map {
            ReviewAreaTime.Entry(
                area: $0,
                plannedMinutes: planned[$0.id] ?? 0,
                doneMinutes: done[$0.id] ?? 0
            )
        }, countedBlockIDs: counted)
    }

    /// Every active area is a row, plus an archived area that has time in this basis, in the
    /// stable area order of the entries. The percents are the largest remainder of the exact
    /// minutes and always sum to 100; with a total of zero there are no rows. The points are
    /// given out from the largest minutes down, and the rows then go back to the stable order.
    func table(for areaTime: ReviewAreaTime, basis: AreaTimeBasis) -> AreaShareTable {
        let shown = areaTime.entries.filter {
            !$0.area.isArchived || $0.minutes(for: basis) > 0
        }
        let total = shown.reduce(0) { $0 + $1.minutes(for: basis) }
        guard total > 0 else {
            return AreaShareTable(basis: basis, totalMinutes: 0, rows: [])
        }
        let byMinutes = shown.sorted { lhs, rhs in
            let left = lhs.minutes(for: basis)
            let right = rhs.minutes(for: basis)
            return left != right ? left > right : ReviewLifeAreaMetadata.areInListOrder(lhs.area, rhs.area)
        }
        let percents = Self.percents(byMinutes.map { $0.minutes(for: basis) }, total: total)
        let percentByArea = Dictionary(uniqueKeysWithValues: zip(byMinutes, percents).map {
            ($0.area.id, $1)
        })
        return AreaShareTable(
            basis: basis,
            totalMinutes: total,
            rows: shown.map {
                AreaShareRow(
                    area: $0.area,
                    minutes: $0.minutes(for: basis),
                    percent: percentByArea[$0.area.id] ?? 0
                )
            }
        )
    }

    /// Floors every share, then gives the missing points to the largest remainders. Equal
    /// remainders go to the earlier position, which is the larger minutes and then the stable
    /// area order because the caller passes `minutes` in that order. Integer arithmetic only.
    private static func percents(_ minutes: [Int], total: Int) -> [Int] {
        var result = minutes.map { $0 * 100 / total }
        let remainders = minutes.map { $0 * 100 % total }
        let missing = 100 - result.reduce(0, +)
        let ranked = minutes.indices.sorted {
            remainders[$0] != remainders[$1] ? remainders[$0] > remainders[$1] : $0 < $1
        }
        for index in ranked.prefix(missing) { result[index] += 1 }
        return result
    }
}

/// Which periods before the current one have area time, by the same rule as the share of time,
/// for every unit at once.
struct AreaTimePeriodFinder: Sendable {
    let calendar: Calendar

    /// For each unit, the periods back of every period before the one that holds `asOf` and has
    /// a block with area time: 1 is the last completed period. Nearest first. A block belongs to
    /// every period it overlaps, as the review of a period reads the blocks that overlap it. Every
    /// unit has an entry, empty when no earlier period has area time.
    func periodsBack(
        in history: Phase7FAreaTimeHistory,
        asOf: Date
    ) -> [ReviewPeriodUnit: [Int]] {
        let calculator = AreaTimeShareCalculator()
        let resolver = ReviewPeriodResolver(calendar: calendar)
        let knownAreaIDs = Set(history.lifeAreas.map(\.id))
        let currentWeekStart = resolver.interval(of: .week, containing: asOf).start
        let currentMonth = resolver.monthNumber(asOf)
        var found = [ReviewPeriodUnit: Set<Int>]()
        for dated in history.blocks
        where calculator.hasAreaTime(dated.block, knownAreaIDs: knownAreaIDs) {
            // The last instant of a block is just before its end, so a block that ends at
            // Monday 00:00, or at midnight of the first of a month, stays in the period before.
            let lastInstant = max(dated.interval.start, dated.interval.end.addingTimeInterval(-1))

            let lastWeekStart = MaruneWeekSemantics.interval(
                containing: lastInstant, calendar: calendar
            ).start
            var weekStart = MaruneWeekSemantics.interval(
                containing: dated.interval.start, calendar: calendar
            ).start
            while weekStart <= lastWeekStart {
                let days = calendar.dateComponents([.day], from: weekStart, to: currentWeekStart).day ?? 0
                if days > 0 { found[.week, default: []].insert(days / 7) }
                guard let next = calendar.date(byAdding: .day, value: 7, to: weekStart) else { break }
                weekStart = next
            }

            // The calendar periods are runs of months, so one pair of month numbers serves all four.
            let firstMonth = resolver.monthNumber(dated.interval.start)
            let lastMonth = resolver.monthNumber(lastInstant)
            for unit in ReviewPeriodUnit.allCases {
                guard let span = unit.months else { continue }
                let currentPeriod = currentMonth / span
                var period = firstMonth / span
                while period <= lastMonth / span {
                    if currentPeriod - period > 0 { found[unit, default: []].insert(currentPeriod - period) }
                    period += 1
                }
            }
        }
        return Dictionary(uniqueKeysWithValues: ReviewPeriodUnit.allCases.map {
            ($0, (found[$0] ?? []).sorted())
        })
    }
}
