import Foundation
import Testing
@testable import Marune

@Suite("The usual-week replanning engine")
struct UsualWeekEngineOracleTests {
    @Test("The engine replays U0 line for line")
    func replaysU0() {
        let expected = U0Replay.expected.components(separatedBy: "\n"), actual = U0Replay.replay().lines
        func line(_ lines: [String], _ i: Int) -> String? { i < lines.count ? lines[i] : nil }
        let first = (0..<max(expected.count, actual.count)).first { line(actual, $0) != line(expected, $0) }
        if let i = first { #expect(line(actual, i) == line(expected, i), "line \(i + 1) is the first that differs") }
    }

    @Test("Deadline progress from now counts only later item time")
    func deadlinesFromNow() {
        typealias Engine = UsualWeekEngine
        // An hour of P before now (Monday 12:00) and an hour after, and a task due at the end of the week that needs both.
        let items = [Engine.Item(key: "P", category: "C", target: .project)]
        let week = [Engine.Block(id: 0, day: 0, start: 540, end: 600, kind: .item, key: "P"),
                    Engine.Block(id: 1, day: 0, start: 840, end: 900, kind: .item, key: "P")]
        let tasks = [Engine.Task(pool: "P", name: "T", estimate: 120, due: 7 * 1440)]
        func missing(fromNow: Bool) -> [Int] {
            let engine = Engine(items: items, categories: ["C"], usualWeek: week, deadlinesFromNow: fromNow)
            return engine.assess(Engine.WeekState(blocks: week, tasks: tasks, now: 720)).deadlines.map(\.minutes)
        }
        #expect(missing(fromNow: false) == [])
        #expect(missing(fromNow: true) == [60])
        // From inside the earlier hour, only its part after that counts.
        #expect(Engine.shortages(week, tasks, from: 570).map(\.minutes) == [30])

        // Leaving `from` out counts from Monday 00:00, as U0 did.
        let shortage = { (s: Engine.Shortage) in "\(s.pool)·\(s.task) \(s.due) \(s.minutes)" }
        for st in U0Replay.replay().finals {
            #expect(Engine.shortages(st.blocks, st.tasks).map(shortage) == Engine.shortages(st.blocks, st.tasks, from: 0).map(shortage))
        }
    }
}

/// The six scenarios of the U0 experiment's model.py on the usual week as its final.py prepares it, printed as final.py prints them:
/// the text output of the driver the engine was checked with when it was ported, with its helpers kept in here.
private enum U0Replay {
    typealias Engine = UsualWeekEngine
    typealias Block = Engine.Block

    static let days = "월화수목금토일".map(String.init)
    static func t(_ s: String) -> Int { let p = s.split(separator: ":"); return Int(p[0])! * 60 + Int(p[1])! }
    static func hm(_ m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }
    static func dur(_ m: Int) -> String { let (h, r) = m.quotientAndRemainder(dividingBy: 60); return h > 0 && r > 0 ? "\(h)시간 \(r)분" : h > 0 ? "\(h)시간" : "\(r)분" }
    static func hours(_ m: Int) -> String {
        var s = String(format: "%.2f", Double(m) / 60)
        while s.hasSuffix("0") { s.removeLast() }
        while s.hasSuffix(".") { s.removeLast() }
        return s
    }

    // model.py ITEM and CATS (자유 comes last on its own); final.py CONFIRMED windows and TRAVEL_AFTER.
    static let itemRows: [(String, String, Engine.Item.Target, Bool)] = [
        ("독서", "취미", .routine, false), ("코딩테스트", "코딩/CS", .routine, false), ("CS 공부", "코딩/CS", .routine, false),
        ("기출 풀기", "시험", .routine, false), ("문제집 풀기", "시험", .task, false), ("팀 프로젝트", "개발 프로젝트", .project, false),
        ("내 프로젝트", "개발 프로젝트", .project, true), ("영어", "언어", .routine, false), ("중국어", "언어", .routine, false),
        ("드로잉", "취미", .routine, true), ("요가", "취미", .routine, false), ("뜨개질", "취미", .routine, false), ("운동", "운동", .routine, false),
    ]
    static let categories = ["코딩/CS", "개발 프로젝트", "시험", "언어", "취미", "운동"]
    static let confirmed: [String: [Int: [Range<Int>]]] = [
        "독서": Dictionary(uniqueKeysWithValues: (0..<5).map { ($0, [t("07:00")..<t("12:00"), t("22:00")..<t("24:00")]) }),
        "운동": Dictionary(uniqueKeysWithValues: (0..<5).map { ($0, [t("10:00")..<t("12:00"), t("21:00")..<t("23:00")]) } + [(6, [t("12:00")..<t("21:00")])]),
    ]
    static func items(anytime: Bool) -> [Engine.Item] {
        itemRows.map { key, category, target, shortenable in
            Engine.Item(key: key, category: category, target: target, shortenable: shortenable,
                        availability: confirmed[key].map { .windows($0) } ?? (anytime ? .anytime : .usualSlots),
                        travelAfter: key == "독서" ? 30 : 0)
        }
    }

    // The sample usual week, then model.py build_template: weekday 18:30 to 19:30 is 완충, then sleep, then the gaps left are 정리.
    static let usualRows = [
        ("월화수목금토일", "07:30", "08:00", "기상·씻기"), ("월화수목금토일", "08:00", "08:30", "아침"),
        ("월화수목금", "08:30", "09:30", "독서"), ("월화수목금", "09:30", "10:00", "이동"),
        ("월화수목금", "10:00", "11:30", "코딩테스트"), ("월화수목금", "11:30", "12:30", "CS 공부"),
        ("월화수목금", "12:30", "13:30", "점심"), ("월화수목금", "13:30", "14:00", "기출 풀기"),
        ("월수", "14:00", "16:30", "내 프로젝트"), ("화목", "14:00", "16:30", "팀 프로젝트"), ("금", "14:00", "16:30", "문제집 풀기"),
        ("월수금", "16:30", "17:00", "영어"), ("화목", "16:30", "17:00", "중국어"),
        ("월수금", "17:00", "17:45", "요가"), ("월수금", "17:45", "18:30", "뜨개질"), ("화목", "17:00", "18:30", "드로잉"),
        ("월화수목금", "18:30", "20:00", "자유"), ("월화수목금", "20:00", "20:30", "저녁"), ("월화수목금", "20:30", "21:00", "자유"),
        ("월화목금", "21:00", "22:50", "운동"), ("수", "21:00", "23:00", "자유"),
        ("월화수목금토일", "23:00", "23:30", "자기 전"),
        ("토", "08:30", "09:30", "청소"), ("토", "09:30", "12:30", "팀 프로젝트"), ("토", "12:30", "13:30", "점심"), ("토", "13:30", "19:30", "자유"),
        ("토", "19:30", "20:00", "뜨개질"), ("토", "20:00", "20:30", "저녁"), ("토", "20:30", "22:30", "드로잉"), ("토", "22:30", "23:00", "요가"),
        ("일", "08:30", "10:30", "드로잉"), ("일", "10:30", "12:30", "문제집 풀기"), ("일", "12:30", "13:30", "점심"), ("일", "13:30", "15:30", "자유"),
        ("일", "15:30", "16:15", "영어"), ("일", "16:15", "17:00", "중국어"), ("일", "17:00", "17:30", "요가"), ("일", "17:30", "18:00", "뜨개질"),
        ("일", "18:00", "19:50", "운동"), ("일", "20:00", "20:30", "저녁"), ("일", "20:30", "22:00", "주간 정리"), ("일", "22:00", "23:00", "자유"),
    ]
    static func usualWeek() -> [Block] {
        var usual: [Block] = []
        for (ds, a, z, key) in usualRows {
            for d in ds.map({ days.firstIndex(of: String($0))! }) {
                if key == "자유" && d < 5 && a == "18:30" && z == "20:00" {
                    usual.append(Block(day: d, start: t(a), end: t("19:30"), kind: .buffer, key: "완충"))
                    usual.append(Block(day: d, start: t("19:30"), end: t(z), kind: .free, key: key))
                } else {
                    usual.append(Block(day: d, start: t(a), end: t(z), kind: key == "자유" ? .free : itemRows.contains { $0.0 == key } ? .item : .life, key: key))
                }
            }
        }
        for d in 0..<7 {
            usual.append(Block(day: d, start: 0, end: Engine.awake.lowerBound, kind: .life, key: "잠"))
            usual.append(Block(day: d, start: t("23:30"), end: 1440, kind: .life, key: "잠"))
        }
        for d in 0..<7 {
            var end = 0, gaps: [(Int, Int)] = []
            for (a, z) in usual.filter({ $0.day == d }).map({ ($0.start, $0.end) }).sorted(by: <) {
                if a > end { gaps.append((end, a)) }
                end = max(end, z)
            }
            for (a, z) in gaps { usual.append(Block(day: d, start: a, end: z, kind: .life, key: "정리")) }
        }
        // final.py: the app's 15-minute grid, so 운동 is 1시간 45분 and its last 5 minutes go to 정리; then 꼭 쉬는 자유.
        let protectedSpans = [(5, "13:30", "19:30"), (2, "21:00", "23:00"), (6, "13:30", "15:30"), (6, "22:00", "23:00")]
        for i in usual.indices {
            usual[i].id = i
            if usual[i].kind == .item && usual[i].key == "운동" { usual[i].end = usual[i].start + 105 }
            if usual[i].kind == .life && usual[i].key == "정리" && usual[i].end - usual[i].start == 10 { usual[i].start -= 5 }
            let b = usual[i]
            usual[i].protected = b.kind == .free && protectedSpans.contains { $0.0 == b.day && t($0.1) <= b.start && b.end <= t($0.2) }
        }
        return usual
    }

    static func due(_ d: Int, _ at: String) -> Int { d * 1440 + t(at) }
    static let tasks = [
        Engine.Task(pool: "팀 프로젝트", name: "API 설계", estimate: 150, due: due(3, "23:59")),
        Engine.Task(pool: "팀 프로젝트", name: "리뷰 반영", estimate: 150, due: due(5, "12:30")),
        Engine.Task(pool: "팀 프로젝트", name: "배포 준비", estimate: 150, due: due(6, "23:59")),
        Engine.Task(pool: "문제집 풀기", name: "A과목 시험", estimate: 120, due: due(4, "18:00")),
        Engine.Task(pool: "문제집 풀기", name: "B과목 시험", estimate: 120, due: due(6, "23:59")),
        Engine.Task(pool: "내 프로젝트", name: "포트폴리오 앱", estimate: 300, due: nil),
    ]
    static let pools = ["팀 프로젝트", "문제집 풀기", "내 프로젝트"]  // model.py POOLS, the order final.py prints them in

    enum Step {
        case event(Int, String, String, String)
        case late(Int, String)
        case overrun(Int, String, String, String)
        case estimate(String, String, Int)
    }
    static let scenarios: [(key: String, name: String, steps: [(day: Int, at: String, step: Step)])] = [
        ("S1", "작은 약속", [(0, "09:00", .event(2, "18:00", "21:00", "저녁 약속"))]),
        ("S2", "하루 종일 외출", [(0, "09:00", .event(5, "08:30", "22:30", "가족 행사"))]),
        ("S3", "사건이 이어지는 주", [(0, "09:00", .event(1, "13:00", "17:00", "면접")), (1, "20:00", .event(2, "18:00", "22:00", "모임")),
                              (3, "10:00", .late(3, "10:00")), (3, "12:00", .event(4, "10:00", "19:00", "외부 행사"))]),
        ("S4", "늦잠", [(2, "10:30", .late(2, "10:30"))]),
        ("S5", "일이 길어짐", [(1, "18:30", .overrun(1, "팀 프로젝트", "16:30", "18:30"))]),
        ("S6", "할 일이 오래 걸림", [(1, "16:30", .estimate("팀 프로젝트", "API 설계", 330))]),
    ]

    /// model.py's add_event, late and overrun: each plan pushed out leaves whole and its span becomes 빈 시간, then `b` takes its span.
    static func occupy(_ st: inout Engine.WeekState, _ b: Block, pushing: (Block) -> Bool) {
        for x in st.blocks.filter({ $0.day == b.day && $0.kind == .item && pushing($0) }) {
            st.take(x.id)
            st.add(Block(day: x.day, start: x.start, end: x.end, kind: .empty, key: "빈 시간"))
        }
        st.carve(b.day, b.start, b.end)
        st.add(b)
    }

    static func run(_ st: inout Engine.WeekState, _ step: Step) {
        switch step {
        case let .event(d, a, z, name):
            occupy(&st, Block(day: d, start: t(a), end: t(z), kind: .event, key: name)) { $0.start < t(z) && t(a) < $0.end }
        case let .late(d, woke):
            let wake = Engine.awake.lowerBound
            occupy(&st, Block(day: d, start: wake, end: t(woke), kind: .missed, key: "늦잠")) { wake <= $0.start && $0.start < t(woke) }
        case let .overrun(d, key, a, z):
            occupy(&st, Block(day: d, start: t(a), end: t(z), kind: .item, key: key)) { $0.start < t(z) && t(a) < $0.end }
        case let .estimate(pool, name, minutes):
            for i in st.tasks.indices where st.tasks[i].pool == pool && st.tasks[i].name == name { st.tasks[i].estimate = minutes }
        }
    }

    static func phase(_ p: Engine.Phase) -> String { p == .deadline ? "마감" : "비율" }

    static func text(_ r: Engine.Move) -> String {
        guard let key = r.item else { let c = r.cut!; return "\(phase(r.phase)) \(days[r.day]) \(hm(c.start)) \(c.item) \(dur(c.end - c.start)) 빼기" }
        var from: [String] = []
        if let c = r.cut { from.append("\(c.item) \(dur(c.length))→\(dur(c.length - (c.end - c.start)))") }
        if r.buffer > 0 { from.append("완충 \(dur(r.buffer))") }
        if r.empty > 0 { from.append("빈 시간 \(dur(r.empty))") }
        if r.free > 0 { from.append("자유 \(dur(r.free))") }
        if !r.removed.isEmpty { from.append("앞선 제안 \(r.removed.count)개 뺌") }
        if r.travel > 0 { from.append("뒤 이동 \(r.travel)분") }
        return "\(phase(r.phase)) \(days[r.day]) \(hm(r.start)) \(key) \(dur(r.end - r.start)) (\(from.joined(separator: ", ")))"
    }

    static func dict(_ pairs: [(String, String)]) -> String { pairs.isEmpty ? "-" : "{" + pairs.map { "'\($0.0)': \($0.1)" }.joined(separator: ", ") + "}" }

    /// The 18 runs (each scenario without proposals, then proposing on confirmed times only, then with home activities
    /// anytime): the lines final.py prints, and each run's final state.
    static func replay() -> (lines: [String], finals: [Engine.WeekState]) {
        let usual = usualWeek()
        let confirmedOnly = Engine(items: items(anytime: false), categories: categories, usualWeek: usual)
        let homeAnytime = Engine(items: items(anytime: true), categories: categories, usualWeek: usual)
        var lines: [String] = [], finals: [Engine.WeekState] = []
        for sc in scenarios {
            lines += ["", "== \(sc.key) \(sc.name)"]
            for (label, engine, proposes) in [("안 함", confirmedOnly, false), ("C 확인된 시간만", confirmedOnly, true), ("C 집 활동 언제든", homeAnytime, true)] {
                var st = Engine.WeekState(blocks: usual, tasks: tasks)
                var moves: [Engine.Move] = [], rows: [Engine.Move] = []
                var last: Engine.Proposal?
                for s in sc.steps {
                    st.now = s.day * 1440 + t(s.at)
                    run(&st, s.step)
                    let p = proposes ? engine.propose(&st) : engine.assess(st)
                    moves += p.moves
                    rows += p.rows
                    last = p
                }
                let p = last!
                finals.append(st)
                let short = p.short.reduce(0) { $0 + $1.minutes }
                let deadlineRows = rows.filter { $0.phase == .deadline }.count
                let buffer = moves.reduce(0) { $0 + $1.buffer }, freeUsed = moves.reduce(0) { $0 + $1.free }
                let risk = p.deadlines.map { ("\($0.pool)·\($0.task)", "\($0.minutes)") }
                let cover = p.cover.map { ("\($0.pool)·\($0.task)", "'\(dur($0.short)) 모자람, 꼭 쉬는 자유 \(dur($0.protected))'") }
                let extra = p.extra.values.contains { $0 != 0 } ? " | 이번 주 더 필요 " + dict(pools.map { ($0, "\(p.extra[$0]!)") }) : ""
                lines.append("  \(label): 못 채움 \(hours(short))h | 마감 \(dict(risk)) | 마감 제안 \(deadlineRows) 균형 제안 \(rows.count - deadlineRows)"
                    + " | 완충 \(hours(buffer)) 자유 씀 \(hours(freeUsed)) 남은 자유 \(hours(p.free)) | 끝에 남은 마감 부족 \(dict(cover))" + extra)
                lines += rows.map { "      " + text($0) }
            }
        }
        return (lines, finals)
    }

    // What final.py printed (out_final.txt), verbatim.
    static let expected = #"""

== S1 작은 약속
  안 함: 못 채움 0.75h | 마감 - | 마감 제안 0 균형 제안 0 | 완충 0 자유 씀 0 남은 자유 15 | 끝에 남은 마감 부족 -
  C 확인된 시간만: 못 채움 0.75h | 마감 - | 마감 제안 0 균형 제안 1 | 완충 0 자유 씀 0 남은 자유 15 | 끝에 남은 마감 부족 -
      비율 화 18:00 뜨개질 30분 (드로잉 1시간 30분→1시간)
  C 집 활동 언제든: 못 채움 0h | 마감 - | 마감 제안 0 균형 제안 1 | 완충 0.75 자유 씀 0 남은 자유 15 | 끝에 남은 마감 부족 -
      비율 화 18:30 뜨개질 45분 (완충 45분)

== S2 하루 종일 외출
  안 함: 못 채움 5.5h | 마감 {'팀 프로젝트·배포 준비': 150} | 마감 제안 0 균형 제안 0 | 완충 0 자유 씀 0 남은 자유 10 | 끝에 남은 마감 부족 {'팀 프로젝트·배포 준비': '2시간 30분 모자람, 꼭 쉬는 자유 0분'}
  C 확인된 시간만: 못 채움 5.5h | 마감 - | 마감 제안 3 균형 제안 0 | 완충 0 자유 씀 0 남은 자유 10 | 끝에 남은 마감 부족 -
      마감 월 14:00 팀 프로젝트 1시간 (내 프로젝트 2시간 30분→1시간 30분)
      마감 일 09:30 팀 프로젝트 1시간 (드로잉 2시간→1시간)
      마감 수 14:00 팀 프로젝트 30분 (내 프로젝트 2시간 30분→2시간)
  C 집 활동 언제든: 못 채움 2h | 마감 - | 마감 제안 3 균형 제안 2 | 완충 4.25 자유 씀 0 남은 자유 10 | 끝에 남은 마감 부족 -
      마감 월 18:30 팀 프로젝트 1시간 (완충 1시간)
      마감 수 18:30 팀 프로젝트 1시간 (완충 1시간)
      마감 금 18:30 팀 프로젝트 1시간 (완충 1시간)
      비율 화 18:30 뜨개질 45분 (완충 45분)
      비율 목 18:30 요가 30분 (완충 30분)

== S3 사건이 이어지는 주
  안 함: 못 채움 12.75h | 마감 {'팀 프로젝트·배포 준비': 120, '문제집 풀기·A과목 시험': 120} | 마감 제안 0 균형 제안 0 | 완충 0 자유 씀 0 남은 자유 14 | 끝에 남은 마감 부족 {'팀 프로젝트·배포 준비': '2시간 모자람, 꼭 쉬는 자유 0분', '문제집 풀기·A과목 시험': '2시간 모자람, 꼭 쉬는 자유 0분'}
  C 확인된 시간만: 못 채움 12.75h | 마감 {'문제집 풀기·A과목 시험': 120} | 마감 제안 3 균형 제안 0 | 완충 0 자유 씀 0 남은 자유 14 | 끝에 남은 마감 부족 {'문제집 풀기·A과목 시험': '2시간 모자람, 꼭 쉬는 자유 0분'}
      마감 일 09:30 팀 프로젝트 1시간 (드로잉 2시간→1시간)
      마감 월 14:00 팀 프로젝트 30분 (내 프로젝트 2시간 30분→2시간)
      마감 수 14:00 팀 프로젝트 30분 (내 프로젝트 2시간 30분→2시간)
  C 집 활동 언제든: 못 채움 8.25h | 마감 - | 마감 제안 6 균형 제안 8 | 완충 5 자유 씀 1.25 남은 자유 12.75 | 끝에 남은 마감 부족 -
      마감 월 18:30 팀 프로젝트 1시간 (완충 1시간)
      마감 화 18:30 팀 프로젝트 1시간 (완충 1시간)
      비율 수 18:30 중국어 30분 (완충 30분)
      비율 화 19:30 기출 풀기 30분 (자유 30분)
      비율 수 19:00 팀 프로젝트 30분 (완충 30분)
      비율 금 18:30 중국어 30분 (완충 30분)
      비율 목 18:30 뜨개질 45분 (완충 45분)
      비율 금 19:00 팀 프로젝트 30분 (완충 30분)
      마감 목 19:15 문제집 풀기 30분 (완충 15분, 자유 15분)
      마감 목 20:30 문제집 풀기 30분 (자유 30분)
      마감 목 17:00 문제집 풀기 30분 (드로잉 1시간 30분→1시간)
      마감 목 18:30 문제집 풀기 30분 (앞선 제안 1개 뺌)
      비율 토 20:30 중국어 30분 (드로잉 2시간→1시간 30분)
      비율 토 21:00 영어 30분 (드로잉 1시간 30분→1시간)

== S4 늦잠
  안 함: 못 채움 2.5h | 마감 - | 마감 제안 0 균형 제안 0 | 완충 0 자유 씀 0 남은 자유 16 | 끝에 남은 마감 부족 -
  C 확인된 시간만: 못 채움 2.5h | 마감 - | 마감 제안 0 균형 제안 0 | 완충 0 자유 씀 0 남은 자유 16 | 끝에 남은 마감 부족 -
  C 집 활동 언제든: 못 채움 1h | 마감 - | 마감 제안 0 균형 제안 1 | 완충 1 자유 씀 0.5 남은 자유 15.5 | 끝에 남은 마감 부족 -
      비율 수 18:30 코딩테스트 1시간 30분 (완충 1시간, 자유 30분)

== S5 일이 길어짐
  안 함: 못 채움 2h | 마감 - | 마감 제안 0 균형 제안 0 | 완충 0 자유 씀 0 남은 자유 16 | 끝에 남은 마감 부족 -
  C 확인된 시간만: 못 채움 2h | 마감 - | 마감 제안 0 균형 제안 1 | 완충 0 자유 씀 0 남은 자유 16 | 끝에 남은 마감 부족 -
      비율 토 09:30 팀 프로젝트 2시간 빼기
  C 집 활동 언제든: 못 채움 0h | 마감 - | 마감 제안 0 균형 제안 3 | 완충 1 자유 씀 0.5 남은 자유 15.5 | 끝에 남은 마감 부족 -
      비율 토 12:00 중국어 30분 (팀 프로젝트 3시간→2시간 30분)
      비율 목 14:00 팀 프로젝트 1시간 30분 빼기
      비율 화 18:30 드로잉 1시간 30분 (완충 1시간, 자유 30분)

== S6 할 일이 오래 걸림
  안 함: 못 채움 2.5h | 마감 {'팀 프로젝트·API 설계': 30, '팀 프로젝트·배포 준비': 120} | 마감 제안 0 균형 제안 0 | 완충 0 자유 씀 0 남은 자유 16 | 끝에 남은 마감 부족 {'팀 프로젝트·API 설계': '30분 모자람, 꼭 쉬는 자유 0분', '팀 프로젝트·배포 준비': '2시간 모자람, 꼭 쉬는 자유 0분'} | 이번 주 더 필요 {'팀 프로젝트': 150, '문제집 풀기': 0, '내 프로젝트': 0}
  C 확인된 시간만: 못 채움 2.5h | 마감 - | 마감 제안 2 균형 제안 0 | 완충 0 자유 씀 0 남은 자유 16 | 끝에 남은 마감 부족 - | 이번 주 더 필요 {'팀 프로젝트': 150, '문제집 풀기': 0, '내 프로젝트': 0}
      마감 일 09:30 팀 프로젝트 1시간 (드로잉 2시간→1시간)
      마감 수 14:00 팀 프로젝트 1시간 30분 (내 프로젝트 2시간 30분→1시간)
  C 집 활동 언제든: 못 채움 0h | 마감 - | 마감 제안 3 균형 제안 0 | 완충 2.5 자유 씀 0 남은 자유 16 | 끝에 남은 마감 부족 - | 이번 주 더 필요 {'팀 프로젝트': 150, '문제집 풀기': 0, '내 프로젝트': 0}
      마감 수 18:30 팀 프로젝트 1시간 (완충 1시간)
      마감 금 18:30 팀 프로젝트 1시간 (완충 1시간)
      마감 화 18:30 팀 프로젝트 30분 (완충 30분)
"""#
}
