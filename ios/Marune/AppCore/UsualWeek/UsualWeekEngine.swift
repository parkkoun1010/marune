import Foundation

/// Replanning proposals for a week stamped from the usual week (USUAL_WEEK_PLAN §1.2, §1.3, §2.4), ported from the
/// U0 experiment's model the user approved (final.py over model.py). It keeps that
/// model's order, tie-breaks and floating-point arithmetic, so it makes the same proposals from the same input.
/// All times are minutes: a block's start and end from its day's 00:00 (Monday is day 0), `now` and dues from Monday 00:00.
struct UsualWeekEngine {
    enum Phase: Equatable { case deadline, balance }

    struct Item {
        enum Target { case routine, project, task }
        enum Availability {
            case usualSlots                    // nothing unconfirmed counts: only its own slots' times on the same kind of day
            case anytime
            case windows([Int: [Range<Int>]])  // by weekday
        }
        var key: String
        var category: String
        var target: Target
        var shortenable = false
        var availability = Availability.usualSlots
        var travelAfter = 0
    }

    struct Task {
        var pool: String  // the project or task item whose slots serve it
        var name: String
        var estimate: Int
        var due: Int?
    }

    struct Block {
        enum Kind { case item, free, buffer, life, event, missed, empty }
        enum Source: Equatable { case other, proposal(Phase) }  // a balance proposal may be taken back for a deadline
        var id = -1
        var day: Int
        var start: Int
        var end: Int
        var kind: Kind
        var key: String
        var source = Source.other
        var protected = false  // 꼭 쉬는 자유
    }

    struct WeekState {
        var blocks: [Block]
        var tasks: [Task]
        var now: Int
        private(set) var nextID: Int

        init(blocks: [Block], tasks: [Task], now: Int = 0) {
            self.blocks = blocks
            self.tasks = tasks
            self.now = now
            nextID = (blocks.map(\.id).max() ?? -1) + 1
        }

        mutating func add(_ b: Block) {
            var b = b
            b.id = nextID
            nextID += 1
            blocks.append(b)
        }

        @discardableResult mutating func take(_ id: Int) -> Block {
            blocks.remove(at: blocks.firstIndex { $0.id == id }!)
        }

        /// Blocks meeting the span keep their parts outside it, under new ids and in their place, since list order settles exact ties.
        mutating func carve(_ day: Int, _ start: Int, _ end: Int) {
            var keep: [Block] = []
            for x in blocks {
                guard x.day == day, x.end > start, x.start < end else { keep.append(x); continue }
                if x.start < start { var p = x; p.end = start; p.id = nextID; nextID += 1; keep.append(p) }
                if x.end > end { var p = x; p.start = end; p.id = nextID; nextID += 1; keep.append(p) }
            }
            blocks = keep
        }
    }

    struct Cut { var block: Int; var item: String; var start: Int; var end: Int; var length: Int }

    struct Move {
        enum Kind { case place, shortenAndPlace, release, removeEarlier }
        var phase: Phase
        var day: Int
        var item: String?  // nil: the cut is released and becomes 빈 시간
        var start: Int
        var end: Int
        var travel = 0
        var cut: Cut?
        var removed: [Int] = []
        var buffer = 0, empty = 0, free = 0  // travel minutes included
        var gain = 0.0
        var kind: Kind { item == nil ? .release : !removed.isEmpty ? .removeEarlier : cut != nil ? .shortenAndPlace : .place }
    }

    struct Shortage { var pool: String; var task: String; var due: Int; var minutes: Int }
    struct Cover { var pool: String; var task: String; var short: Int; var protected: Int }

    struct Proposal {
        var moves: [Move]
        var extra: [String: Int]  // per project or task: what its deadlines add to this week's target
        var cover: [Cover]  // when the deadline phase ends, before balance moves
        var short: [(item: String, minutes: Int)]  // against this week's target
        var deadlines: [Shortage]
        var free: Int
        var protectedFree: Int

        /// Touching pieces of one item in one phase and day make one row; a merged cut keeps the first piece's length.
        var rows: [Move] {
            var out: [Move] = []
            for p in moves {
                guard var q = out.last, let key = p.item, q.item == key, q.phase == p.phase, q.day == p.day,
                      q.end == p.start || p.end == q.start else { out.append(p); continue }
                if let c = p.cut {
                    let first = q.cut ?? c
                    q.cut = Cut(block: c.block, item: c.item, start: min(c.start, first.start), end: max(c.end, first.end), length: first.length)
                }
                q.start = min(q.start, p.start)
                q.end = max(q.end, p.end)
                q.buffer += p.buffer
                q.empty += p.empty
                q.free += p.free
                q.removed += p.removed
                out[out.count - 1] = q
            }
            return out
        }
    }

    static let awake = 450..<1380  // 07:30 to 23:00: from 23:00 comes getting ready for bed, then sleep
    static let pieceLengths = [30, 60, 90, 120, 150, 180]
    static let deadlineCap = 8, balanceLimit = 3, balanceMinGain = 0.05, eps = 1e-4

    let items: [Item]
    /// Deadline progress counts only item time from `now` on (USUAL_WEEK_PLAN §2.5, §1.3): the app passes each task's
    /// remaining minutes from its records, which already hold what was done. Off, the default, keeps U0's counting,
    /// which the oracle test replays.
    let deadlinesFromNow: Bool
    /// 꼭 쉬는 시간 is offered to a short deadline once (§2.4 step 2): each quarter hour after now goes to the task due
    /// first that still needs it and can use it, inside that task's available time. Off, the default, keeps U0's count,
    /// which offers the same time to every task and which the oracle test replays.
    let coverOnce: Bool
    private let index: [String: Int]
    private let groups: [[Int]]  // categories as given, items in list order, 자유 last: the float sums follow this order
    private let base: [Int]      // usual minutes per item, then 자유
    private let lengths: [[Int]]
    private let usualStarts: [[Int]]
    private let slotWindows: [[[Range<Int>]]]

    init(items: [Item], categories: [String], usualWeek: [Block], deadlinesFromNow: Bool = false, coverOnce: Bool = false) {
        self.items = items
        self.deadlinesFromNow = deadlinesFromNow
        self.coverOnce = coverOnce
        index = Dictionary(uniqueKeysWithValues: items.indices.map { (items[$0].key, $0) })
        groups = categories.map { c in items.indices.filter { items[$0].category == c } } + [[items.count]]
        let slots = items.map { it in usualWeek.filter { $0.kind == .item && $0.key == it.key } }
        base = slots.map { $0.reduce(0) { $0 + $1.end - $1.start } }
            + [usualWeek.filter { $0.kind == .free }.reduce(0) { $0 + $1.end - $1.start }]
        lengths = items.indices.map { items[$0].target == .routine ? Set(slots[$0].map { $0.end - $0.start }).sorted() : Self.pieceLengths }
        usualStarts = slots.map { $0.map(\.start) }
        slotWindows = slots.map { ss in [ss.filter { $0.day < 5 }, ss.filter { $0.day >= 5 }].map { $0.map { $0.start..<$0.end } } }
    }

    // MARK: Deadlines

    /// Minutes each task with a due still misses; each slot minute of its pool serves one task, the one due first.
    static func shortages(_ blocks: [Block], _ tasks: [Task], from start: Int = 0) -> [Shortage] {
        var pools: [String] = []
        for t in tasks where !pools.contains(t.pool) { pools.append(t.pool) }
        var out: [Shortage] = []
        for pool in pools {
            var rem = tasks.indices.filter { tasks[$0].pool == pool }
                .sorted { (tasks[$0].due ?? .max, $0) < (tasks[$1].due ?? .max, $1) }
                .map { (task: tasks[$0], left: tasks[$0].estimate) }
            let segs = blocks.filter { $0.kind == .item && $0.key == pool }
                .map { (max($0.day * 1440 + $0.start, start), $0.day * 1440 + $0.end) }.filter { $0.0 < $0.1 }.sorted(by: <)
            for (a, z) in segs {
                var t = a
                for i in rem.indices {
                    if t >= z { break }
                    let due = rem[i].task.due ?? .max
                    if rem[i].left <= 0 || t >= due { continue }
                    let g = min(rem[i].left, min(z, due) - t)
                    rem[i].left -= g
                    t += g
                }
            }
            out += rem.compactMap { r in r.task.due.map { Shortage(pool: pool, task: r.task.name, due: $0, minutes: r.left) } }
        }
        return out
    }

    private func shortages(_ s: WeekState, _ blocks: [Block]) -> [Shortage] {
        Self.shortages(blocks, s.tasks, from: deadlinesFromNow ? s.now : 0)
    }

    static func total(_ s: [Shortage]) -> Int { s.reduce(0) { $0 + $1.minutes } }

    /// This week's target: a deadline adds only what it needs beyond the slots already lost, so a lost slot counts once.
    private func target(_ n: [Int], _ short: [Shortage]) -> [Int] {
        var b = base
        for k in items.indices where items[k].target != .routine {
            let need = Self.total(short.filter { $0.pool == items[k].key })
            b[k] += max(0, need - max(0, base[k] - n[k]))
        }
        return b
    }

    // MARK: Measure C

    private func amounts(_ blocks: [Block]) -> [Int] {
        var n = [Int](repeating: 0, count: items.count + 1)
        for x in blocks {
            if x.kind == .item { n[index[x.key]!] += x.end - x.start } else if x.kind == .free { n[items.count] += x.end - x.start }
        }
        return n
    }

    /// Weighted by each item's share of its category, so splitting an activity does not make its category weigh more.
    private func activityLoss(_ n: [Int], _ b: [Int]) -> Double {
        var g = 0.0
        for ks in groups {
            let live = ks.filter { b[$0] != 0 }
            let bc = live.reduce(0) { $0 + b[$1] }
            for k in live { g += Double(b[k]) / Double(bc) * Self.square(Double(b[k] - n[k]) / Double(b[k])) }
        }
        return g
    }

    private func categoryLoss(_ n: [Int], _ b: [Int]) -> Double {
        var g = 0.0
        for ks in groups {
            let bc = ks.reduce(0) { $0 + b[$1] }
            if bc == 0 { continue }
            g += Self.square(Double(bc - ks.reduce(0) { $0 + n[$1] }) / Double(bc))
        }
        return g
    }

    private func measure(_ n: [Int], _ b: [Int], _ z: (Double, Double)) -> Double {
        0.5 * (activityLoss(n, b) / max(z.0, Self.eps) + categoryLoss(n, b) / max(z.1, Self.eps))
    }

    /// 자유 an event took cannot be given back, so the values C divides by leave 자유 out.
    private func startingLoss(_ n: [Int], _ b: [Int]) -> (Double, Double) {
        var bf = b
        bf[items.count] = 0
        return (activityLoss(n, bf), categoryLoss(n, bf))
    }

    /// Python's x ** 2 is libm pow(|x|, 2), which differs from x * x in the last bit for about 0.1% of values, and
    /// near-ties between proposals depend on it. The optimizer rewrites pow(x, 2) into x * x unless this stays unoptimized.
    @_optimize(none) private static func square(_ x: Double) -> Double { pow(abs(x), 2) }

    // MARK: Candidates

    private enum Cell { case blocked, buffer, empty, free, earlier, cut }

    private func windows(_ k: Int, _ d: Int) -> [Range<Int>] {
        switch items[k].availability {
        case .usualSlots: return slotWindows[k][d < 5 ? 0 : 1]
        case .anytime: return [Self.awake]
        case .windows(let w): return w[d] ?? []
        }
    }

    private func available(_ k: Int, _ d: Int, _ s: Int, _ e: Int) -> Bool {
        Self.awake.lowerBound <= s && e + items[k].travelAfter <= Self.awake.upperBound
            && windows(k, d).contains { $0.lowerBound <= s && e <= $0.upperBound }
    }

    private static func ceil15(_ t: Int) -> Int { (t / 15 + (t % 15 > 0 ? 1 : 0)) * 15 }

    private func candidates(_ s: WeekState, _ n: [Int], _ b: [Int], deadline: Bool) -> [(move: Move, tie: [Double])] {
        let phase: Phase = deadline ? .deadline : .balance
        let (nowDay, nowTime) = s.now.quotientAndRemainder(dividingBy: 1440)
        let before = Self.total(shortages(s, s.blocks))
        var daysOf = [Set<Int>](repeating: [], count: items.count)
        for x in s.blocks where x.kind == .item { daysOf[index[x.key]!].insert(x.day) }
        var out: [(move: Move, tie: [Double])] = []
        for d in nowDay..<7 {
            let lo = Self.ceil15(max(Self.awake.lowerBound, d == nowDay ? nowTime : 0))
            var cells = [Cell](repeating: .blocked, count: 288)
            var owner = [Int](repeating: -1, count: 288)
            for x in s.blocks where x.day == d {
                var t = Cell.blocked
                switch x.kind {
                case .buffer: t = .buffer
                case .empty: t = .empty
                case .free: if !x.protected { t = .free }
                case .item, .life: if deadline && x.source == .proposal(.balance) { t = .earlier }
                default: break
                }
                for c in x.start / 5..<x.end / 5 { cells[c] = t; owner[c] = x.id }
            }
            for c in 0..<lo / 5 { cells[c] = .blocked }
            for c in Self.awake.upperBound / 5..<288 { cells[c] = .blocked }
            let onDay = Set(s.blocks.filter { $0.day == d && $0.kind == .item }.map(\.key))

            // Rule 10 spreads an item's days, then the earlier day, the usual start, list order, the earlier start.
            func tie(_ m: Move) -> [Double] {
                guard let key = m.item else { return [0, Double(d), 0, -1, Double(m.start)] }
                let k = index[key]!
                let spread = daysOf[k].map { abs(d - $0) }.min() ?? 7
                let dev = usualStarts[k].map { abs(m.start - $0) }.min() ?? 0
                return [Double(-spread), Double(d), Double(dev), Double(k), Double(m.start)]
            }

            func scan(_ cells: [Cell], cut: Cut? = nil) {
                let need = cut.map { ($0.end - $0.start) / 5 } ?? 0
                let skip = cut.map { index[$0.item]! }
                for k in items.indices where k != skip && !(items[k].target == .routine && onDay.contains(items[k].key)) {
                    let tr = items[k].travelAfter
                    for len in lengths[k] where len >= need * 5 {
                        let s0 = cut.map { max(lo, Self.ceil15($0.end - len)) } ?? lo
                        let s1 = min(cut?.start ?? .max, Self.awake.upperBound - len - tr)
                        for st in stride(from: s0, through: s1, by: 15) where available(k, d, st, st + len) {
                            let seg = cells[st / 5..<(st + len + tr) / 5]
                            guard !seg.contains(.blocked), seg.filter({ $0 == .cut }).count == need else { continue }
                            var m = Move(phase: phase, day: d, item: items[k].key, start: st, end: st + len, travel: tr, cut: cut)
                            m.removed = Set(seg.indices.filter { cells[$0] == .earlier }.map { owner[$0] }).sorted()
                            m.buffer = seg.filter { $0 == .buffer }.count * 5
                            m.empty = seg.filter { $0 == .empty }.count * 5
                            m.free = seg.filter { $0 == .free }.count * 5
                            out.append((m, tie(m)))
                        }
                    }
                }
            }

            scan(cells)
            // Room from a cut: a shortenable block, or a project or task block over its target, if no deadline gets worse.
            for x in s.blocks where x.day == d && x.kind == .item && x.start >= lo && x.source == .other {
                let k0 = index[x.key]!, len0 = x.end - x.start, over = n[k0] - b[k0], pool = items[k0].target != .routine
                let shrink = items[k0].shortenable ? Array(stride(from: 30, through: len0 - 60, by: 30)) : []
                let release = over > 0 && pool ? stride(from: 30, through: min(len0, over), by: 30).filter { len0 - $0 >= 60 || $0 == len0 } : []
                for c in Set(shrink + release).sorted() {
                    for isRelease in [true, false] where isRelease ? release.contains(c) : shrink.contains(c) {
                        for tail in [true, false] where tail || c != len0 {
                            let (cs, ce) = tail ? (x.end - c, x.end) : (x.start, x.start + c)
                            let cut = Cut(block: x.id, item: x.key, start: cs, end: ce, length: len0)
                            let freed = Move(phase: phase, day: d, item: nil, start: cs, end: ce, cut: cut)
                            if pool && Self.total(shortages(s, blocksAfter(s.blocks, freed))) > before { continue }
                            if isRelease { out.append((freed, tie(freed))) }
                            var cutCells = cells
                            for cc in cs / 5..<ce / 5 { cutCells[cc] = .cut }
                            scan(cutCells, cut: cut)
                        }
                    }
                }
            }
        }
        return out
    }

    private func amountsAfter(_ n: [Int], _ m: Move) -> [Int] {
        var n = n
        if let key = m.item { n[index[key]!] += m.end - m.start }
        n[items.count] -= m.free
        if let c = m.cut { n[index[c.item]!] -= c.end - c.start }
        return n
    }

    private func blocksAfter(_ blocks: [Block], _ m: Move) -> [Block] {
        var bl = blocks
        if let c = m.cut {
            let x = bl.remove(at: bl.firstIndex { $0.id == c.block }!)
            if c.start > x.start { var p = x; p.end = c.start; bl.append(p) }
            if c.end < x.end { var p = x; p.start = c.end; bl.append(p) }
        }
        if let key = m.item { bl.append(Block(day: m.day, start: m.start, end: m.end, kind: .item, key: key)) }
        return bl.filter { !m.removed.contains($0.id) }
    }

    private func apply(_ m: Move, to s: inout WeekState) {
        for id in m.removed {
            let x = s.take(id)
            s.add(Block(day: x.day, start: x.start, end: x.end, kind: .empty, key: "빈 시간"))
        }
        if let c = m.cut {
            let x = s.take(c.block)
            if c.start > x.start { var p = x; p.end = c.start; s.add(p) }
            if c.end < x.end { var p = x; p.start = c.end; s.add(p) }
            if m.item == nil { s.add(Block(day: m.day, start: c.start, end: c.end, kind: .empty, key: "빈 시간")) }
        }
        guard let key = m.item else { return }
        s.carve(m.day, m.start, m.end)
        s.add(Block(day: m.day, start: m.start, end: m.end, kind: .item, key: key, source: .proposal(m.phase)))
        if m.travel > 0 {
            s.carve(m.day, m.end, m.end + m.travel)
            s.add(Block(day: m.day, start: m.end, end: m.end + m.travel, kind: .life, key: "이동", source: .proposal(m.phase)))
        }
    }

    // MARK: Proposing

    /// What a deadline still short could take from 꼭 쉬는 시간 before its due; shown, never used.
    private func protectedCover(_ s: WeekState) -> [Cover] {
        let short = shortages(s, s.blocks).filter { $0.minutes > 0 }
        guard coverOnce else {
            return short.map { t in
                var mins = 0
                for x in s.blocks where x.protected && x.kind == .free {
                    let a = max(x.start, s.now - x.day * 1440), z = min(x.end, t.due - x.day * 1440)
                    for w in windows(index[t.pool]!, x.day) { mins += max(0, min(z, w.upperBound) - max(a, w.lowerBound)) }
                }
                return Cover(pool: t.pool, task: t.task, short: t.minutes, protected: max(0, mins))
            }
        }
        // Whole quarter hours from Monday 00:00, each given once, in deadline order, up to what the task is short.
        var rest = Set<Int>()
        for x in s.blocks where x.protected && x.kind == .free {
            for m in stride(from: Self.ceil15(x.start), through: x.end - 15, by: 15) { rest.insert(x.day * 96 + m / 15) }
        }
        let order = { (t: Shortage) in (t.due, s.tasks.firstIndex { $0.pool == t.pool && $0.name == t.task } ?? .max) }
        var given = [Int](repeating: 0, count: short.count)
        for i in short.indices.sorted(by: { order(short[$0]) < order(short[$1]) }) {
            let t = short[i]
            for q in stride(from: Self.ceil15(s.now) / 15, to: t.due / 15, by: 1) where given[i] < t.minutes && rest.contains(q) {
                let (d, m) = (q / 96, q % 96 * 15)
                guard Self.awake.lowerBound <= m, m + 15 <= Self.awake.upperBound,
                      windows(index[t.pool]!, d).contains(where: { $0.lowerBound <= m && m + 15 <= $0.upperBound }) else { continue }
                rest.remove(q)
                given[i] += 15
            }
        }
        return short.indices.map { Cover(pool: short[$0].pool, task: short[$0].task, short: short[$0].minutes, protected: given[$0]) }
    }

    private func report(_ s: WeekState, _ b: [Int], _ moves: [Move], _ cover: [Cover]) -> Proposal {
        let n = amounts(s.blocks)
        return Proposal(
            moves: moves,
            extra: Dictionary(uniqueKeysWithValues: items.indices.filter { items[$0].target != .routine }.map { (items[$0].key, b[$0] - base[$0]) }),
            cover: cover,
            short: items.indices.filter { b[$0] > n[$0] }.map { (items[$0].key, b[$0] - n[$0]) },
            deadlines: shortages(s, s.blocks).filter { $0.minutes > 0 },
            free: n[items.count],
            protectedFree: s.blocks.filter { $0.protected && $0.kind == .free }.reduce(0) { $0 + $1.end - $1.start })
    }

    /// No proposal: what is short now.
    func assess(_ s: WeekState) -> Proposal {
        report(s, target(amounts(s.blocks), shortages(s, s.blocks)), [], protectedCover(s))
    }

    func propose(_ s: inout WeekState) -> Proposal {
        var n = amounts(s.blocks)
        let b = target(n, shortages(s, s.blocks))
        var moves: [Move] = []
        var z = startingLoss(n, b)
        // Deadlines first, with no count limit and no 5% test; room comes in a fixed order and C only breaks ties within it.
        while moves.count < Self.deadlineCap {
            let short = shortages(s, s.blocks)
            let missing = Self.total(short)
            if missing <= 0 { break }
            let risky = Set(short.filter { $0.minutes > 0 }.map(\.pool))
            var best: (rank: [Double], move: Move)?
            for (m, tie) in candidates(s, n, b, deadline: true) {
                guard let key = m.item, risky.contains(key) else { continue }
                let reduced = missing - Self.total(shortages(s, blocksAfter(s.blocks, m)))
                if reduced <= 0 { continue }
                let room: Double = !m.removed.isEmpty ? 3 : m.cut != nil ? 2 : m.free > 0 ? 1 : 0
                let rank = [room, measure(amountsAfter(n, m), b, z), Double(-reduced)] + tie
                if best.map({ rank.lexicographicallyPrecedes($0.rank) }) ?? true { best = (rank, m) }
            }
            guard let m = best?.move else { break }
            apply(m, to: &s)
            moves.append(m)
            n = amounts(s.blocks)
        }
        let cover = protectedCover(s)
        z = startingLoss(n, b)
        for _ in 0..<Self.balanceLimit {
            let c0 = measure(n, b, z)
            var best: (rank: [Double], move: Move)?
            for (m, tie) in candidates(s, n, b, deadline: false) {
                let c1 = measure(amountsAfter(n, m), b, z)
                if c1 >= c0 { continue }
                let rank = [c1] + tie
                if best.map({ rank.lexicographicallyPrecedes($0.rank) }) ?? true { best = (rank, m) }
            }
            guard var m = best?.move, c0 - best!.rank[0] >= Self.balanceMinGain else { break }
            m.gain = c0 - best!.rank[0]
            apply(m, to: &s)
            moves.append(m)
            n = amounts(s.blocks)
        }
        return report(s, b, moves, cover)
    }
}
