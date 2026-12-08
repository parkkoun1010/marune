import SwiftUI

/// What Plan and 이번 주 맞추기 read and write (USUAL_WEEK_PLAN §3.1, §3.3).
struct WeekBalanceDataSource: Sendable {
    let hasUsualWeek: @Sendable () async throws -> Bool
    let report: @Sendable (Date) async throws -> UsualWeekBalanceReport?
    let apply: @Sendable ([UsualWeekWrites], UsualWeekRevision, Date) async throws -> UsualWeekApplied
    let isCurrent: @Sendable (UsualWeekApplied) async throws -> Bool
    let undo: @Sendable (UsualWeekApplied, Date) async throws -> Void

    static func live(store: ScheduleStoreActor, calendar: Calendar) -> WeekBalanceDataSource {
        WeekBalanceDataSource(
            hasUsualWeek: { try await store.hasUsualWeek() },
            report: { try await store.usualWeekBalance(now: $0, calendar: calendar) },
            apply: { try await store.applyUsualWeekChanges($0, against: $1, calendar: calendar, at: $2) },
            isCurrent: { try await store.usualWeekApplyIsCurrent($0) },
            undo: { try await store.undoUsualWeekChanges($0, at: $1) }
        )
    }
}

private struct WeekBalanceDataSourceKey: EnvironmentKey {
    static let defaultValue: WeekBalanceDataSource? = nil
}

extension EnvironmentValues {
    var maruneWeekBalance: WeekBalanceDataSource? {
        get { self[WeekBalanceDataSourceKey.self] }
        set { self[WeekBalanceDataSourceKey.self] = newValue }
    }
}

/// What 이대로 바꾸기 changed, as Plan's card says it, with its 되돌리기 (§3.3).
struct WeekBalanceAppliedNotice: Equatable {
    let applied: UsualWeekApplied
    let title: String
    let detail: String?
    /// Why 되돌리기 did not happen; the change stays.
    private(set) var undoFailure: String?

    init(applied: UsualWeekApplied, changes: [UsualWeekBalanceReport.Change], titles: [String: String], calendar: Calendar) {
        self.applied = applied
        func day(_ date: Date) -> String {
            UsualWeekBalanceReport.dayNames[(calendar.component(.weekday, from: date) + 5) % 7]
        }
        var days: [(key: String, days: [Int])] = []
        for piece in changes.flatMap(\.writes.pieces) {
            let index = (calendar.component(.weekday, from: piece.start) + 5) % 7
            if let i = days.firstIndex(where: { $0.key == piece.target.key }) {
                if !days[i].days.contains(index) { days[i].days.append(index) }
            } else {
                days.append((piece.target.key, [index]))
            }
        }
        let unique = days.map { entry -> String in
            let sorted = entry.days.sorted()
            let when = sorted.count == 1 ? UsualWeekBalanceReport.dayNames[sorted[0]]
                : sorted.map { String(UsualWeekBalanceReport.dayNames[$0].prefix(1)) }.joined(separator: "·") + "요일"
            return "\(when)에 \(titles[entry.key] ?? "")"
        }
        let cuts = changes.flatMap(\.writes.cuts).map { cut -> String in
            let name = titles[cut.itemKey] ?? ""
            return "\(name)\(Self.topic(name)) \(day(cut.start))에 \(UsualWeekBalanceReport.duration(Int(cut.end.timeIntervalSince(cut.start) / 60))) 줄었어요"
        }
        let removed = changes.flatMap(\.writes.removed).count
        let last = unique.last.map { Self.object($0) } ?? "를"
        title = unique.isEmpty ? (cuts.isEmpty ? "이번 주를 맞췄어요" : cuts[0])
            : "\(unique.joined(separator: ", "))\(last) 넣었어요"
        let rest = (unique.isEmpty ? Array(cuts.dropFirst()) : cuts) + (removed > 0 ? ["앞선 제안 \(removed)개를 뺐어요"] : [])
        detail = rest.isEmpty ? nil : rest.joined(separator: " · ")
    }

    /// 되돌리기 from Plan's card: nil once the week is back; when it fails, this notice with what went wrong.
    func undone(by dataSource: WeekBalanceDataSource, at date: Date) async -> WeekBalanceAppliedNotice? {
        var kept = self
        do {
            try await dataSource.undo(applied, date)
            return nil
        } catch UsualWeekApplyError.stale {
            kept.undoFailure = "그사이 이번 주가 바뀌어서 되돌리지 못했어요"
        } catch {
            kept.undoFailure = "되돌리지 못했어요. 다시 해 주세요."
        }
        return kept
    }

    /// 은 or 는, by whether the last syllable closes on a consonant.
    static func topic(_ word: String) -> String { closes(word) ? "은" : "는" }
    static func object(_ word: String) -> String { closes(word) ? "을" : "를" }

    private static func closes(_ word: String) -> Bool {
        guard let last = word.unicodeScalars.last, (0xAC00...0xD7A3).contains(last.value) else { return false }
        return (last.value - 0xAC00) % 28 != 0
    }
}

/// 이번 주 맞추기 (§3.3): the bars per 카테고리, what was pushed out, the deadlines, up to three balance changes with
/// checks, what is left, and 이대로 바꾸기 or 그대로 두기.
struct WeekBalanceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let dataSource: WeekBalanceDataSource
    let calendar: Calendar
    let now: @Sendable () -> Date
    let onApplied: (WeekBalanceAppliedNotice) -> Void

    @State private var report: UsualWeekBalanceReport?
    @State private var selected: Set<Int> = []
    @State private var isLoading = true
    @State private var isApplying = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ZStack {
                MaruneBackground()
                if let report {
                    content(report)
                } else if isLoading {
                    ProgressView().tint(MaruneVisualFoundation.lavender)
                } else {
                    Text("이번 주에 맞출 보통 주가 없어요")
                        .font(.marune(.headline))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .maruneOpaqueNavigationBar()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("닫기") { dismiss() }
                        .foregroundStyle(MaruneVisualFoundation.lavender)
                        .accessibilityIdentifier("weekBalance.close")
                }
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .task { await load() }
    }

    private func content(_ report: UsualWeekBalanceReport) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("이번 주 맞추기")
                    .font(.marune(.largeTitle, weight: .bold))
                    .foregroundStyle(MaruneVisualFoundation.text)
                    .accessibilityAddTraits(.isHeader)

                section("이번 주 시간, 흰 줄이 보통 주") {
                    VStack(spacing: 18) {
                        ForEach(report.bars + [report.free]) { bar in
                            WeekBalanceBarRow(bar: bar, after: report.after(bar, selected: selected))
                        }
                    }
                }

                if !report.pushedOut.isEmpty {
                    section("빠진 계획") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(report.pushedOut) { plan in
                                HStack {
                                    Text(plan.title)
                                        .font(.marune(.headline))
                                        .foregroundStyle(MaruneVisualFoundation.text)
                                    Spacer(minLength: 8)
                                    Text(timeText(plan.start, plan.end))
                                        .font(.marune(.callout).monospacedDigit())
                                        .foregroundStyle(MaruneVisualFoundation.secondary)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("weekBalance.pushedOut")
                }

                if !report.deadlines.isEmpty || !report.passed.isEmpty {
                    section("마감") {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(report.deadlines) { row in deadlineRow(row, report: report) }
                            changeRows(report.changes.filter { $0.phase == .deadline }, report: report)
                            ForEach(report.passed) { row in deadlineRow(row, report: report) }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("weekBalance.deadlines")
                }

                let balance = report.changes.filter { $0.phase == .balance }
                if !balance.isEmpty {
                    section("이렇게 맞추면 어떨까요") {
                        VStack(alignment: .leading, spacing: 14) { changeRows(balance, report: report) }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("weekBalance.changes")
                }

                if !report.left.isEmpty {
                    section("이번 주에는 못 채워요") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(report.left) { left in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(left.title) \(UsualWeekBalanceReport.duration(left.minutes))")
                                        .font(.marune(.headline))
                                        .foregroundStyle(MaruneVisualFoundation.text)
                                    Text(left.reason)
                                        .font(.marune(.subheadline))
                                        .foregroundStyle(MaruneVisualFoundation.secondary)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("weekBalance.left")
                }

                if let message {
                    Text(message)
                        .font(.marune(.subheadline))
                        .foregroundStyle(MaruneVisualFoundation.amber)
                        .accessibilityIdentifier("weekBalance.message")
                }

                VStack(spacing: 12) {
                    if report.hasChanges {
                        Button {
                            Task { await apply(report) }
                        } label: {
                            Group {
                                if isApplying { ProgressView().tint(MaruneVisualFoundation.midnight) } else { Text("이대로 바꾸기") }
                            }
                            .font(.marune(.headline))
                            .foregroundStyle(MaruneVisualFoundation.midnight)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(MaruneVisualFoundation.lavender, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .disabled(selected.isEmpty || isApplying)
                        .opacity(selected.isEmpty ? 0.45 : 1)
                        .accessibilityIdentifier("weekBalance.apply")
                    }
                    Button { dismiss() } label: { Text("그대로 두기").frame(maxWidth: .infinity) }
                        .buttonStyle(MaruneSecondaryButtonStyle())
                        .disabled(isApplying)
                        .accessibilityIdentifier("weekBalance.keep")
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.marune(.subheadline))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            MaruneSurface {
                content().frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func changeRows(_ changes: [UsualWeekBalanceReport.Change], report: UsualWeekBalanceReport) -> some View {
        ForEach(changes) { change in
            let isOn = selected.contains(change.id)
            Button {
                selected = report.toggled(change.id, in: selected)
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: isOn ? "checkmark.square.fill" : "square")
                        .font(.system(size: 24))
                        .foregroundStyle(MaruneVisualFoundation.lavender)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(change.title)
                            .font(.marune(.headline))
                            .foregroundStyle(MaruneVisualFoundation.text)
                            .multilineTextAlignment(.leading)
                        Text(change.detail)
                            .font(.marune(.subheadline))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .accessibilityIdentifier("weekBalance.change.\(change.id)")
        }
    }

    private func deadlineRow(_ row: UsualWeekBalanceReport.DeadlineRow, report: UsualWeekBalanceReport) -> some View {
        let status = report.status(row, selected: selected)
        let (text, color): (String, Color) = switch status {
        case .met: ("맞출 수 있어요", MaruneVisualFoundation.secondary)
        case .metByChanges: ("아래처럼 넣으면 맞춰요", MaruneVisualFoundation.lavender)
        case .short(let minutes): ("\(UsualWeekBalanceReport.duration(minutes)) 모자라요", MaruneVisualFoundation.amber)
        case .unchecked: ("확인하지 못했어요", MaruneVisualFoundation.amber)
        case .passed(let left): (left.map { "마감 지남 · \(UsualWeekBalanceReport.duration($0)) 남음" } ?? "마감 지남",
                                 MaruneVisualFoundation.secondary)
        }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.title)
                    .font(.marune(.headline))
                    .foregroundStyle(MaruneVisualFoundation.text)
                Spacer(minLength: 8)
                Text("\(dayText(row.due)) \(clockText(row.due))까지")
                    .font(.marune(.callout).monospacedDigit())
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
            Text(text)
                .font(.marune(.subheadline, weight: .semibold))
                .foregroundStyle(color)
            if let note = row.note {
                Text(note)
                    .font(.marune(.subheadline))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("weekBalance.deadline.\(row.id.uuidString)")
    }

    private func dayText(_ date: Date) -> String {
        String(UsualWeekBalanceReport.dayNames[(calendar.component(.weekday, from: date) + 5) % 7].prefix(1))
    }

    private func clockText(_ date: Date) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    private func timeText(_ start: Date, _ end: Date) -> String {
        "(\(dayText(start))) \(clockText(start))–\(clockText(end))"
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let value = try await dataSource.report(now())
            report = value
            selected = Set(value?.changes.map(\.id) ?? [])
        } catch {
            message = "이번 주를 읽지 못했어요"
        }
    }

    private func apply(_ report: UsualWeekBalanceReport) async {
        isApplying = true
        defer { isApplying = false }
        let chosen = report.changes.filter { selected.contains($0.id) }
        do {
            let applied = try await dataSource.apply(chosen.map(\.writes), report.revision, now())
            onApplied(WeekBalanceAppliedNotice(applied: applied, changes: chosen, titles: report.titles, calendar: calendar))
            dismiss()
        } catch UsualWeekApplyError.stale {
            message = "그사이 이번 주가 바뀌어서 다시 맞춰 봤어요"
            await load()
        } catch {
            message = "바꾸지 못했어요. 다시 해 주세요."
        }
    }
}

/// One 카테고리's week: what is done and planned, the proposal hatched, the 일정 apart, a white line at the usual week,
/// and an amber one at this week's target where it differs.
struct WeekBalanceBarRow: View {
    let bar: UsualWeekBalanceReport.Bar
    let after: Int

    var body: some View {
        HStack(spacing: 12) {
            Text(bar.name)
                .font(.marune(.headline))
                .foregroundStyle(MaruneVisualFoundation.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 76, alignment: .leading)
            track.frame(height: 22)
            VStack(alignment: .trailing, spacing: 2) {
                Group {
                    if bar.hasOnlyEvents {
                        Text(Self.hours(bar.events))
                    } else if after == bar.now {
                        Text(Self.hours(bar.now))
                    } else {
                        Text("\(Self.hours(bar.now)) ") + Text(Image(systemName: "arrow.right")) + Text(" \(Self.hours(after))")
                    }
                }
                    .font(.marune(.headline).monospacedDigit())
                    .foregroundStyle(MaruneVisualFoundation.text)
                Text(bar.hasOnlyEvents ? "일정" : bar.target != bar.usual
                     ? "보통 \(Self.hours(bar.usual)) · 이번 주 \(Self.hours(bar.target))" : "보통 \(Self.hours(bar.usual))")
                    .font(.marune(.caption).monospacedDigit())
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
            .frame(minWidth: 84, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityIdentifier("weekBalance.bar.\(bar.id)")
    }

    private var color: Color {
        bar.id == UsualWeekRead.freeKey ? MaruneVisualFoundation.slate
            : MaruneCategoryPalette.tileFill(bar.colorHex.flatMap(LifeAreaColor.init(hex:)))
    }

    private var track: some View {
        GeometryReader { geometry in
            let scale = max(bar.usual, bar.target, max(bar.now, after) + bar.events, 1)
            let unit = geometry.size.width / (CGFloat(scale) * 1.08)
            let kept = min(bar.now, after)
            let unknown = min(bar.unknown, kept)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6).fill(MaruneVisualFoundation.surfaceRaised)
                HStack(spacing: 0) {
                    Rectangle().fill(color).frame(width: unit * CGFloat(kept - unknown))
                    Rectangle().fill(color.opacity(0.45)).frame(width: unit * CGFloat(unknown))
                    if after != bar.now {
                        WeekBalanceHatch()
                            .stroke(after > bar.now ? color : MaruneVisualFoundation.secondary, lineWidth: 2)
                            .frame(width: unit * CGFloat(abs(after - bar.now)))
                            .clipped()
                            .overlay(Rectangle().stroke(after > bar.now ? color : MaruneVisualFoundation.secondary, lineWidth: 1))
                    }
                    if bar.events > 0 {
                        Rectangle()
                            .fill(color.opacity(0.3))
                            .overlay(Rectangle().stroke(color, lineWidth: 1))
                            .frame(width: unit * CGFloat(bar.events))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                if !bar.hasOnlyEvents {
                    mark(at: unit * CGFloat(bar.usual), color: MaruneVisualFoundation.text)
                }
                if bar.target != bar.usual {
                    mark(at: unit * CGFloat(bar.target), color: MaruneVisualFoundation.amber)
                }
            }
        }
    }

    private func mark(at x: CGFloat, color: Color) -> some View {
        Rectangle().fill(color).frame(width: 2, height: 30).offset(x: max(0, x - 1), y: 0)
    }

    private var accessibilityText: String {
        if bar.hasOnlyEvents { return "\(bar.name), 일정 \(Self.hours(bar.events))시간" }
        var parts = [bar.name, "지금 \(Self.hours(bar.now))시간"]
        if after != bar.now { parts.append("바꾸면 \(Self.hours(after))시간") }
        parts.append("보통 \(Self.hours(bar.usual))시간")
        if bar.target != bar.usual { parts.append("이번 주 목표 \(Self.hours(bar.target))시간") }
        if bar.unknown > 0 { parts.append("기록 없음 \(Self.hours(bar.unknown))시간") }
        if bar.events > 0 { parts.append("일정 \(Self.hours(bar.events))시간") }
        return parts.joined(separator: ", ")
    }

    /// Hours with up to two decimals, as U0 printed them.
    static func hours(_ minutes: Int) -> String {
        var text = String(format: "%.2f", Double(minutes) / 60)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}

private struct WeekBalanceHatch: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += 6
        }
        return path
    }
}
