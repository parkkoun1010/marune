import Foundation

// Runs the app's UsualWeekEngine.swift on scenarios from generate-scenarios.mjs and prints what it proposes, in the
// output format of engine/scenario.js runScenario. Built with the engine source by regen-expected.sh:
//   swiftc -O -o oracle <UsualWeekEngine.swift> main.swift && ./oracle scenarios.json > results.json
// Steps change the week as U0's model.py does (an event, a late start, work that ran over, a new estimate).

typealias Engine = UsualWeekEngine
typealias Block = Engine.Block

struct Scenario: Decodable {
    struct Availability: Decodable { let kind: String; let byDay: [String: [[Int]]]? }
    struct Item: Decodable {
        let key: String, category: String, target: String, shortenable: Bool, availability: Availability, travelAfter: Int
    }
    struct BlockIn: Decodable {
        let id: Int, day: Int, start: Int, end: Int, kind: String, key: String, source: String?, protected: Bool?
    }
    struct Task: Decodable { let pool: String, name: String, estimate: Int, due: Int? }
    struct Flags: Decodable { let deadlinesFromNow: Bool, coverOnce: Bool }
    struct Step: Decodable {
        let now: Int, op: String?, day: Int?, start: Int?, end: Int?, name: String?, wake: Int?, key: String?
        let pool: String?, minutes: Int?, assess: Bool?
    }
    let id: String, flags: Flags, categories: [String], items: [Item], usualWeek: [BlockIn], blocks: [BlockIn]?
    let tasks: [Task], steps: [Step]
}

let kinds: [String: Block.Kind] = ["item": .item, "free": .free, "buffer": .buffer, "life": .life, "event": .event,
                                   "missed": .missed, "empty": .empty]
let sources: [String: Block.Source] = ["other": .other, "deadline": .proposal(.deadline), "balance": .proposal(.balance)]

func block(_ b: Scenario.BlockIn) -> Block {
    Block(id: b.id, day: b.day, start: b.start, end: b.end, kind: kinds[b.kind]!, key: b.key,
          source: sources[b.source ?? "other"]!, protected: b.protected ?? false)
}

func item(_ it: Scenario.Item) -> Engine.Item {
    let availability: Engine.Item.Availability
    switch it.availability.kind {
    case "anytime": availability = .anytime
    case "windows":
        var byDay: [Int: [Range<Int>]] = [:]
        for (d, ws) in it.availability.byDay ?? [:] { byDay[Int(d)!] = ws.map { $0[0]..<$0[1] } }
        availability = .windows(byDay)
    default: availability = .usualSlots
    }
    let target: Engine.Item.Target = it.target == "routine" ? .routine : it.target == "project" ? .project : .task
    return Engine.Item(key: it.key, category: it.category, target: target, shortenable: it.shortenable,
                       availability: availability, travelAfter: it.travelAfter)
}

extension Engine.WeekState {
    /// model.py's add_event, late and overrun: each plan pushed out leaves whole and its span becomes 빈 시간, then `b` takes its span.
    mutating func occupy(_ b: Block, pushing: (Block) -> Bool) {
        for x in blocks.filter({ $0.day == b.day && $0.kind == .item && pushing($0) }) {
            take(x.id)
            add(Block(day: x.day, start: x.start, end: x.end, kind: .empty, key: "빈 시간"))
        }
        carve(b.day, b.start, b.end)
        add(b)
    }

    mutating func run(_ s: Scenario.Step) {
        switch s.op {
        case "event":
            let (a, z) = (s.start!, s.end!)
            occupy(Block(day: s.day!, start: a, end: z, kind: .event, key: s.name!)) { $0.start < z && a < $0.end }
        case "late":
            let wake = Engine.awake.lowerBound, woke = s.wake!
            occupy(Block(day: s.day!, start: wake, end: woke, kind: .missed, key: "늦잠")) { wake <= $0.start && $0.start < woke }
        case "overrun":
            let (a, z) = (s.start!, s.end!)
            occupy(Block(day: s.day!, start: a, end: z, kind: .item, key: s.key!)) { $0.start < z && a < $0.end }
        case "estimate":
            for i in tasks.indices where tasks[i].pool == s.pool! && tasks[i].name == s.name! { tasks[i].estimate = s.minutes! }
        default:
            break
        }
    }
}

func phase(_ p: Engine.Phase) -> String { p == .deadline ? "deadline" : "balance" }
func source(_ s: Block.Source) -> String {
    switch s { case .other: "other"; case .proposal(let p): phase(p) }
}
func kindName(_ k: Block.Kind) -> String { kinds.first { $0.value == k }!.key }
func hex(_ x: Double) -> String {
    let h = String(x.bitPattern, radix: 16)
    return String(repeating: "0", count: 16 - h.count) + h
}

func moveOut(_ m: Engine.Move) -> [String: Any] {
    var cut: Any = NSNull()
    if let c = m.cut { cut = ["block": c.block, "item": c.item, "start": c.start, "end": c.end, "length": c.length] }
    return ["phase": phase(m.phase), "day": m.day, "item": m.item ?? NSNull(), "start": m.start, "end": m.end,
            "travel": m.travel, "cut": cut, "removed": m.removed, "buffer": m.buffer, "empty": m.empty, "free": m.free,
            "gain": hex(m.gain)]
}

func reportOut(_ p: Engine.Proposal) -> [String: Any] {
    ["extra": p.extra,
     "cover": p.cover.map { ["pool": $0.pool, "task": $0.task, "short": $0.short, "protected": $0.protected] },
     "short": p.short.map { ["item": $0.item, "minutes": $0.minutes] },
     "deadlines": p.deadlines.map { ["pool": $0.pool, "task": $0.task, "due": $0.due, "minutes": $0.minutes] },
     "free": p.free, "protectedFree": p.protectedFree]
}

let scenarios = try! JSONDecoder().decode([Scenario].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var results: [[String: Any]] = []
for sc in scenarios {
    let engine = Engine(items: sc.items.map(item), categories: sc.categories, usualWeek: sc.usualWeek.map(block),
                        deadlinesFromNow: sc.flags.deadlinesFromNow, coverOnce: sc.flags.coverOnce)
    var st = Engine.WeekState(blocks: (sc.blocks ?? sc.usualWeek).map(block), tasks: sc.tasks.map {
        Engine.Task(pool: $0.pool, name: $0.name, estimate: $0.estimate, due: $0.due)
    })
    var steps: [[String: Any]] = []
    for s in sc.steps {
        st.now = s.now
        st.run(s)
        let p = s.assess == true ? engine.assess(st) : engine.propose(&st)
        steps.append(["moves": p.moves.map(moveOut), "report": reportOut(p)])
    }
    let blocks = st.blocks.sorted { ($0.day, $0.start, $0.id) < ($1.day, $1.start, $1.id) }.map { b -> [Any] in
        [b.day, b.start, b.end, b.id, kindName(b.kind), b.key, source(b.source), b.protected]
    }
    results.append(["id": sc.id, "steps": steps, "nextID": st.nextID, "blocks": blocks])
}
FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: results, options: [.sortedKeys]))
