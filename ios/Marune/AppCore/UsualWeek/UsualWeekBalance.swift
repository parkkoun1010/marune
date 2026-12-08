import Foundation

/// One week as the engine reads it (USUAL_WEEK_PLAN §1.3), built from the store by `readUsualWeek`, with what
/// 이번 주 맞추기 says about each part.
struct UsualWeekRead: Sendable {
    struct Item: Equatable, Sendable {
        let target: UsualWeekTarget
        let title: String
        let categoryKey: String
    }

    struct Category: Equatable, Sendable {
        static let noneKey = "none"
        let key: String
        let name: String
        let colorHex: String?
    }

    /// A task due this week (§2.5).
    struct Deadline: Equatable, Sendable {
        let taskID: UUID
        let title: String
        let due: Date
        /// The item whose slots serve it, the task's own or else its project's; nil when no slot does.
        let pool: String?
        /// Its 예상 시간 less what its records hold; nil when it has no 예상 시간.
        let remaining: Int?
        /// Its own plans from now until its deadline.
        let ownPlannedMinutes: Int
    }

    struct PushedOut: Equatable, Sendable, Identifiable {
        let id: UUID
        let title: String
        let start: Date
        let end: Date
        let categoryKey: String
        let pusherTitle: String?
        let pusherStart: Date?
    }

    let week: UsualWeekCalendar
    let now: Date
    let items: [UsualWeekEngine.Item]
    let info: [String: Item]
    let categories: [Category]
    /// 카테고리 with 일정 this week and no slot: shown with their 일정 only, never in the engine (§1.3).
    let eventCategories: [Category]
    let usualWeek: [UsualWeekEngine.Block]
    let blocks: [UsualWeekEngine.Block]
    /// The store block of each engine block that is a plan of an item.
    let storeBlocks: [Int: UUID]
    /// Due after now: what the engine checks and places for.
    let deadlines: [Deadline]
    /// Due this week at or before now: shown with what is left, never given to the engine.
    let passed: [Deadline]
    let pushedOut: [PushedOut]
    /// Per 카테고리, plans that have ended with no record: counted as planned, shown apart (§1.3, §6 Q3).
    let unknown: [String: Int]
    /// Per 카테고리, this week's 일정: their own segment, never an activity's (§1.3).
    let events: [String: Int]

    var tasks: [UsualWeekEngine.Task] {
        deadlines.compactMap { deadline in
            guard let pool = deadline.pool, let remaining = deadline.remaining else { return nil }
            return UsualWeekEngine.Task(
                pool: pool, name: deadline.taskID.uuidString, estimate: remaining, due: week.minute(deadline.due)
            )
        }
    }

    var engine: UsualWeekEngine {
        UsualWeekEngine(items: items, categories: categories.map(\.key), usualWeek: usualWeek, deadlinesFromNow: true,
                        coverOnce: true)
    }

    var state: UsualWeekEngine.WeekState {
        UsualWeekEngine.WeekState(blocks: blocks, tasks: tasks, now: week.minute(now))
    }

    /// Minutes per item key, and 자유 under `freeKey`, as the engine counts them.
    static let freeKey = "free"

    static func amounts(_ blocks: [UsualWeekEngine.Block]) -> [String: Int] {
        var result: [String: Int] = [:]
        for block in blocks {
            switch block.kind {
            case .item: result[block.key, default: 0] += block.end - block.start
            case .free: result[freeKey, default: 0] += block.end - block.start
            default: break
            }
        }
        return result
    }
}

/// The planning revision a proposal was made against; applying it checks it first (§2.4).
struct UsualWeekRevision: Equatable, Sendable {
    let scope: PlanningRevisionScope
    let revision: PlanningRevision
}

/// What one change of the proposal writes (§2.4): blocks to make, plans to shorten, plans to take back.
struct UsualWeekWrites: Equatable, Sendable {
    struct Piece: Equatable, Sendable {
        let target: UsualWeekTarget
        let start: Date
        let end: Date
        let travelMinutes: Int
        let phase: UsualWeekEngine.Phase
    }

    /// The part [start, end) of a plan to give up, at its start or at its end.
    struct Cut: Equatable, Sendable {
        let blockID: UUID
        let itemKey: String
        let start: Date
        let end: Date
    }

    var pieces: [Piece] = []
    var cuts: [Cut] = []
    var removed: [UUID] = []
}

/// 이번 주 맞추기 (§3.3): this week against the usual week, and the proposal by measure C (§2.4).
struct UsualWeekBalanceReport: Sendable {
    struct Bar: Equatable, Sendable, Identifiable {
        let id: String
        let name: String
        let colorHex: String?
        /// The usual week's minutes.
        let usual: Int
        /// This week's target: the usual minutes and what a deadline adds.
        let target: Int
        /// Done and planned now.
        let now: Int
        /// Of `now`, plans that have ended with no record.
        let unknown: Int
        /// This week's 일정 in the 카테고리.
        let events: Int

        /// A 카테고리 with no slot of the usual week: the row shows its 일정 only.
        var hasOnlyEvents: Bool { usual == 0 && events > 0 }
    }

    struct Change: Equatable, Sendable, Identifiable {
        let id: Int
        let phase: UsualWeekEngine.Phase
        let itemKey: String?
        let title: String
        let detail: String
        /// Minutes per bar it adds, or takes away when negative.
        let minutes: [String: Int]
        /// Changes whose freed time it takes.
        let requires: [Int]
        let writes: UsualWeekWrites
    }

    struct DeadlineRow: Equatable, Sendable, Identifiable {
        enum Status: Equatable, Sendable {
            case met
            /// Met with the deadline changes for its pool.
            case metByChanges(pool: String, short: Int)
            case short(Int)
            /// No 예상 시간, so nothing can be checked.
            case unchecked
            /// The deadline has passed; what its 예상 시간 still leaves, if it has one. No change can meet it.
            case passed(left: Int?)
        }

        let id: UUID
        let title: String
        let due: Date
        let status: Status
        let note: String?
    }

    struct Left: Equatable, Sendable, Identifiable {
        let id: String
        let title: String
        let minutes: Int
        let reason: String
    }

    let bars: [Bar]
    let free: Bar
    let pushedOut: [UsualWeekRead.PushedOut]
    let deadlines: [DeadlineRow]
    /// Deadlines already past, after the ones still ahead and their changes.
    let passed: [DeadlineRow]
    /// Deadline changes first, then up to three balance changes.
    let changes: [Change]
    let left: [Left]
    let revision: UsualWeekRevision
    let titles: [String: String]

    var hasChanges: Bool { !changes.isEmpty }

    /// A bar's minutes once `selected` changes are applied.
    func after(_ bar: Bar, selected: Set<Int>) -> Int {
        bar.now + changes.filter { selected.contains($0.id) }.reduce(0) { $0 + ($1.minutes[bar.id] ?? 0) }
    }

    /// `selected` with what `change` needs, or without what needs it.
    func toggled(_ change: Int, in selected: Set<Int>) -> Set<Int> {
        var result = selected
        if selected.contains(change) {
            var drop = [change]
            while let id = drop.popLast() {
                result.remove(id)
                drop += changes.filter { result.contains($0.id) && $0.requires.contains(id) }.map(\.id)
            }
        } else {
            var add = [change]
            while let id = add.popLast() {
                result.insert(id)
                add += (changes.first { $0.id == id }?.requires ?? []).filter { !result.contains($0) }
            }
        }
        return result
    }

    /// A deadline row as `selected` leaves it: one whose pool's deadline changes are not all kept is short again.
    func status(_ row: DeadlineRow, selected: Set<Int>) -> DeadlineRow.Status {
        guard case .metByChanges(let pool, let short) = row.status else { return row.status }
        let needed = changes.filter { $0.phase == .deadline && $0.itemKey == pool }
        return needed.allSatisfy { selected.contains($0.id) } ? row.status : .short(short)
    }
}

extension UsualWeekBalanceReport {
    private typealias Engine = UsualWeekEngine

    /// Runs the engine on the week and words its proposal.
    static func make(_ read: UsualWeekRead, revision: UsualWeekRevision) -> UsualWeekBalanceReport {
        let engine = read.engine
        let start = read.state
        let before = engine.assess(start)
        var end = start
        let proposal = engine.propose(&end)
        let titles = read.info.mapValues(\.title)
        let category = read.info.mapValues(\.categoryKey)

        let now = UsualWeekRead.amounts(read.blocks)
        let usual = UsualWeekRead.amounts(read.usualWeek)
        func sum(_ values: [String: Int], _ key: String) -> Int {
            read.info.filter { $0.value.categoryKey == key }.keys.reduce(0) { $0 + (values[$1] ?? 0) }
        }
        let bars = (read.categories + read.eventCategories).compactMap { c -> Bar? in
            let base = sum(usual, c.key)
            guard base > 0 || read.events[c.key, default: 0] > 0 else { return nil }
            return Bar(
                id: c.key, name: c.name, colorHex: c.colorHex, usual: base,
                target: base + sum(proposal.extra, c.key), now: sum(now, c.key),
                unknown: read.unknown[c.key] ?? 0, events: read.events[c.key] ?? 0
            )
        }
        let freeBase = usual[UsualWeekRead.freeKey] ?? 0
        let free = Bar(
            id: UsualWeekRead.freeKey, name: "자유 시간", colorHex: nil, usual: freeBase, target: freeBase,
            now: now[UsualWeekRead.freeKey] ?? 0, unknown: 0, events: 0
        )

        let changes = Self.changes(proposal, read: read, titles: titles, category: category)
        let deadlines = read.deadlines.sorted { ($0.due, $0.title) < ($1.due, $1.title) }.map { deadline -> DeadlineRow in
            let shortBefore = before.deadlines.first { $0.task == deadline.taskID.uuidString }?.minutes ?? 0
            let shortAfter = proposal.deadlines.first { $0.task == deadline.taskID.uuidString }?.minutes ?? 0
            guard let remaining = deadline.remaining else {
                return DeadlineRow(id: deadline.taskID, title: deadline.title, due: deadline.due, status: .unchecked,
                                   note: "예상 시간이 없어 확인하지 못했어요")
            }
            guard let pool = deadline.pool else {
                let short = max(0, remaining - deadline.ownPlannedMinutes)
                return DeadlineRow(id: deadline.taskID, title: deadline.title, due: deadline.due,
                                   status: short > 0 ? .short(short) : .met, note: "이 할 일을 하는 칸이 없어요")
            }
            if shortAfter > 0 {
                let cover = proposal.cover.first { $0.task == deadline.taskID.uuidString }?.protected ?? 0
                return DeadlineRow(
                    id: deadline.taskID, title: deadline.title, due: deadline.due, status: .short(shortAfter),
                    note: cover > 0 ? "마감 전 꼭 쉬는 시간이 \(Self.duration(cover)) 있어요" : nil
                )
            }
            return DeadlineRow(
                id: deadline.taskID, title: deadline.title, due: deadline.due,
                status: shortBefore > 0 ? .metByChanges(pool: pool, short: shortBefore) : .met, note: nil
            )
        }
        let passed = read.passed.sorted { ($0.due, $0.title) < ($1.due, $1.title) }.map {
            DeadlineRow(id: $0.taskID, title: $0.title, due: $0.due, status: .passed(left: $0.remaining), note: nil)
        }

        // What is left below this week's target, and why.
        let lo = read.week.minute(read.now)
        func room(_ protected: Bool) -> Int {
            end.blocks.reduce(0) { total, b in
                let usable = protected ? (b.kind == .free && b.protected)
                    : (b.kind == .buffer || b.kind == .empty || (b.kind == .free && !b.protected))
                guard usable else { return total }
                let a = max(b.day * 1_440 + max(b.start, Engine.awake.lowerBound), lo)
                let z = b.day * 1_440 + min(b.end, Engine.awake.upperBound)
                return total + max(0, z - a)
            }
        }
        let open = room(false), resting = room(true)
        let balanceCount = changes.filter { $0.phase == .balance }.count
        let left = proposal.short.map { short -> Left in
            let item = read.items.first { $0.key == short.item }
            let shortest = item?.target == .routine
                ? read.usualWeek.filter { $0.kind == .item && $0.key == short.item }.map { $0.end - $0.start }.min() ?? 30
                : 30
            let reason = open < shortest
                ? (resting >= shortest ? "남은 시간은 꼭 쉬는 시간이에요" : "남은 빈 시간이 없어요")
                : balanceCount >= Engine.balanceLimit ? "제안은 세 개까지예요" : "할 수 있는 시간에 맞는 자리가 없거나 효과가 작아요"
            return Left(id: short.item, title: titles[short.item] ?? "", minutes: short.minutes, reason: reason)
        }

        return UsualWeekBalanceReport(
            bars: bars, free: free, pushedOut: read.pushedOut, deadlines: deadlines, passed: passed, changes: changes,
            left: left, revision: revision, titles: titles
        )
    }

    /// The proposal's rows as changes, each with the writes of its moves. A row whose plans cannot be found in the
    /// store is left out, with every row that needs it.
    private static func changes(
        _ proposal: Engine.Proposal,
        read: UsualWeekRead,
        titles: [String: String],
        category: [String: String]
    ) -> [Change] {
        let week = read.week
        let original = Dictionary(uniqueKeysWithValues: read.blocks.map { ($0.id, $0) })
        // The store plan a cut comes from: the item's plan of that day whose span holds it.
        func cutBlock(_ cut: Engine.Cut, day: Int) -> Engine.Block? {
            read.blocks.first {
                $0.kind == .item && $0.key == cut.item && $0.day == day && $0.source == .other
                    && $0.start <= cut.start && cut.end <= $0.end && read.storeBlocks[$0.id] != nil
            }
        }

        var result: [Change] = []
        var freed: [Int: [(Int, Int, Int)]] = [:]  // per change: (day, start, end) it frees
        var cutsByBlock: [UUID: [Int]] = [:]
        var dropped = Set<Int>()
        for (index, row) in proposal.rows.enumerated() {
            let moves = proposal.moves.filter { m in
                m.phase == row.phase && m.item == row.item && m.day == row.day
                    && (row.item == nil ? m.cut?.start == row.cut?.start && m.cut?.end == row.cut?.end
                        : row.start <= m.start && m.end <= row.end)
            }
            var writes = UsualWeekWrites()
            var minutes: [String: Int] = [:]
            var requires = Set<Int>()
            var ok = !moves.isEmpty
            var spans: [(Int, Int, Int)] = []
            for m in moves {
                if let key = m.item, let item = read.info[key] {
                    writes.pieces.append(.init(
                        target: item.target, start: week.date(day: m.day, minute: m.start),
                        end: week.date(day: m.day, minute: m.end), travelMinutes: m.travel, phase: m.phase
                    ))
                    minutes[item.categoryKey, default: 0] += m.end - m.start
                    spans.append((m.day, m.start, m.end + m.travel))
                } else if m.item != nil {
                    ok = false
                }
                minutes[UsualWeekRead.freeKey, default: 0] -= m.free
                if let c = m.cut {
                    guard let block = cutBlock(c, day: m.day), let id = read.storeBlocks[block.id] else { ok = false; continue }
                    writes.cuts.append(.init(
                        blockID: id, itemKey: c.item, start: week.date(day: m.day, minute: c.start),
                        end: week.date(day: m.day, minute: c.end)
                    ))
                    minutes[category[c.item] ?? "", default: 0] -= c.end - c.start
                    freed[index, default: []].append((m.day, c.start, c.end))
                    // A cut inside what an earlier cut of the same plan left needs that cut.
                    if c.start != block.start && c.end != block.end { requires.formUnion(cutsByBlock[id] ?? []) }
                    cutsByBlock[id, default: []].append(index)
                }
                for removed in m.removed {
                    guard let block = original[removed] else { ok = false; continue }
                    if block.kind == .item {
                        guard let id = read.storeBlocks[removed] else { ok = false; continue }
                        writes.removed.append(id)
                        minutes[category[block.key] ?? "", default: 0] -= block.end - block.start
                    }
                    freed[index, default: []].append((block.day, block.start, block.end))
                }
            }
            for (i, list) in freed where i < index {
                if spans.contains(where: { s in list.contains { $0.0 == s.0 && $0.1 < s.2 && s.1 < $0.2 } }) {
                    requires.insert(i)
                }
            }
            if !ok || !requires.isDisjoint(with: dropped) {
                dropped.insert(index)
                continue
            }
            let (title, detail) = words(row, titles: titles)
            result.append(Change(
                id: index, phase: row.phase, itemKey: row.item, title: title, detail: detail,
                minutes: minutes.filter { $0.value != 0 }, requires: requires.sorted(), writes: writes
            ))
        }
        return result
    }

    static let dayNames = ["월요일", "화요일", "수요일", "목요일", "금요일", "토요일", "일요일"]

    static func duration(_ minutes: Int) -> String {
        let (h, m) = minutes.quotientAndRemainder(dividingBy: 60)
        return h > 0 && m > 0 ? "\(h)시간 \(m)분" : h > 0 ? "\(h)시간" : "\(m)분"
    }

    static func clock(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    private static func words(_ row: Engine.Move, titles: [String: String]) -> (String, String) {
        let day = dayNames[row.day]
        guard let key = row.item else {
            let cut = row.cut!
            return ("\(day) \(clock(cut.start)) \(titles[cut.item] ?? "") \(duration(cut.end - cut.start)) 빼기",
                    "이번 주 목표보다 많아요")
        }
        let title = "\(day) \(clock(row.start)) \(titles[key] ?? "") \(duration(row.end - row.start))"
        var detail: String
        if let c = row.cut {
            detail = "\(titles[c.item] ?? "") \(duration(c.length))을 \(duration(c.length - (c.end - c.start)))으로 줄이고 넣어요"
        } else if !row.removed.isEmpty {
            detail = "앞선 제안 \(row.removed.count)개를 빼고 넣어요"
        } else {
            let parts = [(row.buffer, "완충"), (row.empty, "빈 시간"), (row.free, "자유 시간")].filter { $0.0 > 0 }
            if parts.count == 1, parts[0].1 == "빈 시간" {
                detail = "빈 시간에 넣어요"
            } else {
                let named = parts.map { "\($0.1) \(duration($0.0))" }.joined(separator: "과 ")
                detail = row.free > 0 ? "\(named)을 써요" : "\(named)에 넣어요"
            }
        }
        if row.travel > 0 { detail += " · 뒤에 이동 \(duration(row.travel))" }
        return (title, detail)
    }
}
