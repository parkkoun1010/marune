import SwiftUI

/// 관리 › 보통 주 (`docs/USUAL_WEEK_PLAN.md` §3.2, §9): the usual week on seven columns, the hours it
/// gives each 카테고리, 자유, 꼭 쉬는 시간, and 완충, and a sheet for each slot. A tap on empty time adds
/// a slot there, a tap on a slot opens it; dragging comes later.
struct UsualWeekEditorView: View {
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight
    @Environment(\.maruneDirectAddRevision) private var directAddRevision
    @State private var model: UsualWeekEditorModel
    @State private var editing: UsualWeekSlotDraft?

    init(
        planningOwner: PlanningPersistenceOwner,
        calendar: Calendar = .autoupdatingCurrent,
        now: @escaping () -> Date = Date.init,
        onAppliedThisWeek: @escaping UsualWeekAppliedThisWeek = { _ in }
    ) {
        _model = State(initialValue: UsualWeekEditorModel(
            owner: planningOwner, calendar: calendar, now: now, onAppliedThisWeek: onAppliedThisWeek
        ))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if model.nextWeekDiffers {
                    Picker("주", selection: $model.shown) {
                        Text("이번 주").tag(UsualWeekEditorModel.Shown.current)
                        Text("다음 주").tag(UsualWeekEditorModel.Shown.next)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("usualWeek.week")
                }
                if model.loadFailed {
                    Text("보통 주를 불러오지 못했어요.")
                        .font(.marune(.subheadline))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
                if let choices = model.choices {
                    UsualWeekGrid(
                        layout: UsualWeekGridLayout(
                            slots: model.slots, choices: choices, on: model.shownDay, calendar: model.calendar
                        ),
                        onSlot: { editing = UsualWeekSlotDraft($0, choices: choices) },
                        onEmpty: { editing = UsualWeekSlotDraft(weekday: $0, startMinute: $1, lengthMinutes: $2) }
                    )
                    UsualWeekTotalsCard(
                        totals: UsualWeekTotals(model.slots) { choices.item($0)?.lifeAreaID },
                        lifeAreas: choices.lifeAreas
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.bottom, bottomChromeHeight, for: .scrollContent)
        .background { MaruneBackground() }
        .navigationTitle("보통 주")
        .navigationBarTitleDisplayMode(.inline)
        .maruneOpaqueNavigationBar()
        .maruneAddToolbar()
        .task { await model.load() }
        // The add sheet can make a routine or a project to point a slot to.
        .onChange(of: directAddRevision) { _, _ in Task { await model.load() } }
        .sheet(item: $editing) { draft in
            UsualWeekSlotSheet(draft: draft, model: model)
        }
        .accessibilityIdentifier("usualWeek.screen")
    }
}

@MainActor
@Observable
final class UsualWeekEditorModel {
    /// The usual week in force today, or next Monday's while a change from 다음 주부터 waits for it.
    enum Shown: Hashable {
        case current
        case next
    }

    private(set) var current: [UsualWeekSlot] = []
    private(set) var next: [UsualWeekSlot] = []
    private(set) var choices: UsualWeekChoices?
    private(set) var loadFailed = false
    var shown = Shown.current

    @ObservationIgnored let calendar: Calendar
    @ObservationIgnored private let owner: PlanningPersistenceOwner
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let onAppliedThisWeek: UsualWeekAppliedThisWeek

    init(
        owner: PlanningPersistenceOwner,
        calendar: Calendar,
        now: @escaping () -> Date,
        onAppliedThisWeek: @escaping UsualWeekAppliedThisWeek
    ) {
        self.owner = owner
        self.calendar = calendar
        self.now = now
        self.onAppliedThisWeek = onAppliedThisWeek
    }

    var slots: [UsualWeekSlot] { shown == .next ? next : current }

    var nextWeekDiffers: Bool { Set(current.map(\.id)) != Set(next.map(\.id)) }

    /// The day the shown week is read on.
    var shownDay: Date { shown == .next ? nextMonday : calendar.startOfDay(for: now()) }

    private var nextMonday: Date { MaruneWeekSemantics.interval(containing: now(), calendar: calendar).end }

    /// Whether a change from 다음 주부터 can reach `slot`: a new one, or one still in force next Monday.
    func isInForceNextWeek(_ slot: UsualWeekSlot?) -> Bool {
        guard let end = slot?.activeEndDateKey else { return true }
        return end >= UsualWeekSlot.dateKey(nextMonday, calendar: calendar)
    }

    func load() async {
        do {
            current = try await owner.usualWeekSlots(inForceDuring: day(now()), calendar: calendar)
            next = try await owner.usualWeekSlots(inForceDuring: day(nextMonday), calendar: calendar)
            choices = try await owner.usualWeekChoices()
            if !nextWeekDiffers { shown = .current }
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }

    /// Saves the slot from `start` when it changed, then the item's 할 수 있는 시간 when that changed.
    func save(_ draft: UsualWeekSlotDraft, from start: UsualWeekChangeStart?) async throws {
        var change: UsualWeekChange?
        if let start, let shape = draft.shape {
            change = try await owner.saveUsualWeekSlot(
                shape, replacing: draft.original?.id, from: start, calendar: calendar, at: now()
            )
        }
        if draft.changesAvailability, let item = draft.availabilityOwner {
            try await owner.setUsualWeekAvailability(draft.availability, of: item, at: now())
        }
        try await finish(change, from: start)
    }

    func delete(_ slot: UsualWeekSlot, from start: UsualWeekChangeStart) async throws {
        let change = try await owner.deleteUsualWeekSlot(id: slot.id, from: start, calendar: calendar, at: now())
        try await finish(change, from: start)
    }

    private func finish(_ change: UsualWeekChange?, from start: UsualWeekChangeStart?) async throws {
        await load()
        if start == .nextWeek, nextWeekDiffers { shown = .next }
        if let change { try await onAppliedThisWeek(change) }
    }

    private func day(_ date: Date) -> DateInterval {
        let start = calendar.startOfDay(for: date)
        return DateInterval(start: start, end: calendar.date(byAdding: .day, value: 1, to: start) ?? start)
    }
}

/// The seven columns, Monday first: each slot, and each fixed 보호 일정 and sleep, cut to its day.
struct UsualWeekGridLayout {
    struct Block: Identifiable {
        enum Look {
            case item(ScheduleBlockStyle, ScheduleCalendarBlockCategory)
            case free(keepsFreeTime: Bool)
            case buffer
            case frame(ScheduleBlockStyle)
        }

        let id: String
        let weekday: Int
        /// Nil for a 보호 일정.
        let slot: UsualWeekSlot?
        let title: String
        let startMinute: Int
        let endMinute: Int
        let look: Look
    }

    struct Day: Identifiable {
        let weekday: Int
        let blocks: [Block]
        var id: Int { weekday }
    }

    /// Calendar weekdays, Monday first.
    static let weekdays = [2, 3, 4, 5, 6, 7, 1]
    static let weekdayNames = [1: "일", 2: "월", 3: "화", 4: "수", 5: "목", 6: "금", 7: "토"]

    let firstMinute: Int
    let days: [Day]

    init(slots: [UsualWeekSlot], choices: UsualWeekChoices, on day: Date, calendar: Calendar) {
        let colors = Dictionary(uniqueKeysWithValues: choices.lifeAreas.map { ($0.id, $0.isArchived ? nil : $0.color) })
        func color(_ lifeAreaID: UUID?) -> LifeAreaColor? { lifeAreaID.flatMap { colors[$0] ?? nil } }

        var byDay = Dictionary(uniqueKeysWithValues: Self.weekdays.map { ($0, [Block]()) })
        let key = UsualWeekSlot.dateKey(day, calendar: calendar)
        for frame in choices.frames where (frame.activeStartDateKey ?? key) <= key && key <= (frame.activeEndDateKey ?? key) {
            guard case .fixed(let start, let duration) = frame.timeShape else { continue }
            let style = ScheduleBlockStyle.of(.lifeFrame, color: color(frame.lifeAreaID))
            for weekday in 1 ... 7 where frame.weekdays.contains(calendarWeekday: weekday) {
                let startDay = RecurringTimePatternDaySemantics.occurrenceStartWeekday(
                    selectedWeekday: weekday, kind: frame.kind, timeShape: frame.timeShape
                )
                // Minutes from Monday 00:00, wrapping past Sunday into Monday.
                var from = (startDay + 5) % 7 * 1_440 + start
                var left = duration
                while left > 0 {
                    let dayStart = from % 1_440
                    let piece = min(left, 1_440 - dayStart)
                    let column = Self.weekdays[from / 1_440 % 7]
                    byDay[column]?.append(Block(
                        id: "\(frame.id)-\(weekday)-\(from)", weekday: column, slot: nil, title: frame.label,
                        startMinute: dayStart, endMinute: dayStart + piece, look: .frame(style)
                    ))
                    from += piece
                    left -= piece
                }
            }
        }
        for slot in slots {
            let title: String
            let look: Block.Look
            switch slot.shape.kind {
            case .item(let target, _, _, _):
                let item = choices.item(target)
                let category: ScheduleCalendarBlockCategory = switch target {
                case .routine: .routine
                case .project: .projectTask
                case .task: item?.projectTitle == nil ? .standaloneTask : .projectTask
                }
                title = item?.title ?? slot.label
                look = .item(ScheduleBlockStyle.of(category, color: color(item?.lifeAreaID)), category)
            case .free(let protectedMinutes):
                (title, look) = ("자유", .free(keepsFreeTime: protectedMinutes > 0))
            case .buffer:
                (title, look) = ("완충", .buffer)
            }
            for weekday in Self.weekdays where slot.shape.weekdays.contains(calendarWeekday: weekday) {
                byDay[weekday]?.append(Block(
                    id: "\(slot.id)-\(weekday)", weekday: weekday, slot: slot, title: title,
                    startMinute: slot.shape.startMinute, endMinute: slot.endMinute, look: look
                ))
            }
        }
        let earliest = slots.map(\.shape.startMinute).min() ?? 7 * 60
        let first = min(7 * 60, earliest / 60 * 60)
        firstMinute = first
        days = Self.weekdays.map { weekday in
            Day(
                weekday: weekday,
                blocks: (byDay[weekday] ?? []).filter { $0.endMinute > first }
                    .sorted { ($0.slot == nil ? 0 : 1, $0.startMinute) < ($1.slot == nil ? 0 : 1, $1.startMinute) }
            )
        }
    }
}

private struct UsualWeekGrid: View {
    let layout: UsualWeekGridLayout
    let onSlot: (UsualWeekSlot) -> Void
    let onEmpty: (_ weekday: Int, _ startMinute: Int, _ lengthMinutes: Int) -> Void

    private let hourHeight: CGFloat = 44
    private let railWidth: CGFloat = 20
    private let gap: CGFloat = 3

    var body: some View {
        let height = y(1_440)
        VStack(spacing: 6) {
            HStack(spacing: gap) {
                Color.clear.frame(width: railWidth, height: 1)
                ForEach(layout.days) { day in
                    Text(UsualWeekGridLayout.weekdayNames[day.weekday] ?? "")
                        .font(.marune(.caption, weight: .semibold))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            HStack(alignment: .top, spacing: gap) {
                ZStack(alignment: .topTrailing) {
                    ForEach(evenHours, id: \.self) { hour in
                        Text("\(hour)")
                            .font(.marune(.caption2).monospacedDigit())
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                            .offset(y: y(hour * 60) - 7)
                    }
                }
                .frame(width: railWidth, height: height, alignment: .topTrailing)
                .accessibilityHidden(true)
                ForEach(layout.days) { day in
                    column(day, height: height)
                }
            }
            .background(alignment: .topLeading) {
                Canvas { context, size in
                    for hour in evenHours {
                        let line = CGRect(x: railWidth + gap, y: y(hour * 60), width: size.width - railWidth - gap, height: 0.5)
                        context.fill(Path(line), with: .color(MaruneVisualFoundation.border.opacity(0.7)))
                    }
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(MaruneVisualFoundation.surface.opacity(0.92))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(MaruneVisualFoundation.border.opacity(0.75), lineWidth: 1)
                }
        )
    }

    private var evenHours: [Int] {
        Array(stride(from: (layout.firstMinute + 119) / 120 * 2, to: 24, by: 2))
    }

    private func y(_ minute: Int) -> CGFloat {
        CGFloat(minute - layout.firstMinute) / 60 * hourHeight
    }

    /// A block's height from where the grid starts, so a sleep from midnight shows only its morning.
    private func visibleHeight(_ block: UsualWeekGridLayout.Block) -> CGFloat {
        y(block.endMinute) - y(max(block.startMinute, layout.firstMinute))
    }

    private func column(_ day: UsualWeekGridLayout.Day, height: CGFloat) -> some View {
        ZStack(alignment: .top) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { location in tapEmpty(day, at: location.y) }
            ForEach(day.blocks) { block in
                face(block)
                    .frame(height: max(3, visibleHeight(block) - 2))
                    .offset(y: y(max(block.startMinute, layout.firstMinute)) + 1)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("usualWeek.day.\(day.weekday)")
    }

    /// Empty time takes a slot there, on the quarter hour, as long as the gap until the next block or an
    /// hour; a 보호 일정 takes none.
    private func tapEmpty(_ day: UsualWeekGridLayout.Day, at offset: CGFloat) {
        let minute = layout.firstMinute + Int(offset / hourHeight * 60) / 15 * 15
        guard minute < 1_440,
              !day.blocks.contains(where: { $0.startMinute <= minute && minute < $0.endMinute }) else { return }
        let next = day.blocks.map(\.startMinute).filter { $0 > minute }.min() ?? 1_440
        onEmpty(day.weekday, minute, min(60, next - minute))
    }

    @ViewBuilder
    private func face(_ block: UsualWeekGridLayout.Block) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let tall = visibleHeight(block) >= 15
        switch block.look {
        case .frame(let style):
            shape.fill(MaruneVisualFoundation.midnight)
                .overlay { shape.fill(style.fill) }
                .overlay(alignment: .top) {
                    if tall { label(Text(block.title), color: style.foreground(.lifeFrame)) }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        case .item(let style, let category):
            slotButton(block) {
                shape.fill(MaruneVisualFoundation.midnight)
                    .overlay { shape.fill(style.fill) }
                    .overlay(alignment: .top) {
                        if tall { label(Text(block.title), color: style.foreground(category)) }
                    }
            }
        case .free(let keepsFreeTime):
            slotButton(block) {
                shape.fill(MaruneVisualFoundation.midnight)
                    .overlay { shape.fill(MaruneVisualFoundation.slate.opacity(keepsFreeTime ? 0.18 : 0)) }
                    .overlay { shape.strokeBorder(MaruneVisualFoundation.slate, lineWidth: 1.5) }
                    .overlay(alignment: .top) {
                        if tall {
                            label(
                                keepsFreeTime ? Text("\(Image(systemName: "lock.fill")) 자유") : Text("자유"),
                                color: MaruneVisualFoundation.text
                            )
                        }
                    }
            }
        case .buffer:
            slotButton(block) {
                shape.fill(MaruneVisualFoundation.midnight)
                    .overlay {
                        shape.strokeBorder(
                            MaruneVisualFoundation.secondary,
                            style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])
                        )
                    }
                    .overlay(alignment: .top) {
                        if tall { label(Text("완충"), color: MaruneVisualFoundation.secondary) }
                    }
            }
        }
    }

    private func slotButton(_ block: UsualWeekGridLayout.Block, @ViewBuilder face: () -> some View) -> some View {
        Button { if let slot = block.slot { onSlot(slot) } } label: { face() }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel(block))
            .accessibilityIdentifier("usualWeek.slot")
    }

    private func label(_ text: Text, color: Color) -> some View {
        text
            .font(.marune(.caption2, weight: .semibold))
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 2)
            .padding(.top, 3)
    }

    /// "독서, 월 08:30–09:30", with 줄여도 됨 or 꼭 쉬는 시간 when it is.
    private func accessibilityLabel(_ block: UsualWeekGridLayout.Block) -> String {
        var parts = [
            block.title,
            "\(UsualWeekGridLayout.weekdayNames[block.weekday] ?? "") "
                + "\(UsualWeekText.clock(block.startMinute))–\(UsualWeekText.clock(block.endMinute))",
        ]
        switch block.slot?.shape.kind {
        case .item(_, true, _, _): parts.append("줄여도 됨")
        case .free(let protectedMinutes) where protectedMinutes > 0: parts.append("꼭 쉬는 시간")
        default: break
        }
        return parts.joined(separator: ", ")
    }
}

/// The hours of the shown week by 카테고리, then 자유, 꼭 쉬는 시간, and 완충.
private struct UsualWeekTotalsCard: View {
    let totals: UsualWeekTotals
    let lifeAreas: [LifeAreaListEntry]

    private enum Swatch {
        case color(Color)
        case free
        case keptFree
        case buffer
    }

    private struct Row: Identifiable {
        let id: String
        let title: String
        let minutes: Int
        let swatch: Swatch
    }

    private var rows: [Row] {
        var rows = lifeAreas.compactMap { area -> Row? in
            guard let minutes = totals.byLifeArea[area.id], minutes > 0 else { return nil }
            let color = area.isArchived ? nil : area.color
            return Row(
                id: area.id.uuidString, title: area.name, minutes: minutes,
                swatch: .color(color.map(MaruneCategoryPalette.color) ?? MaruneVisualFoundation.indigo)
            )
        }
        let named = Set(lifeAreas.map(\.id))
        let unnamed = totals.byLifeArea.filter { $0.key.map { !named.contains($0) } ?? true }.values.reduce(0, +)
        if unnamed > 0 {
            rows.append(Row(id: "none", title: "카테고리 없음", minutes: unnamed, swatch: .color(MaruneVisualFoundation.indigo)))
        }
        rows.append(Row(id: "free", title: "자유", minutes: totals.free, swatch: .free))
        rows.append(Row(id: "keptFree", title: "꼭 쉬는 시간", minutes: totals.protectedFree, swatch: .keptFree))
        rows.append(Row(id: "buffer", title: "완충", minutes: totals.buffer, swatch: .buffer))
        return rows
    }

    var body: some View {
        let rows = rows
        let longest = max(rows.map(\.minutes).max() ?? 0, 1)
        MaruneSurface {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(rows) { row in
                    HStack(spacing: 10) {
                        swatch(row.swatch)
                        Text(row.title)
                            .font(.marune(.subheadline, weight: .semibold))
                            .foregroundStyle(MaruneVisualFoundation.text)
                            .lineLimit(1)
                            .frame(width: 96, alignment: .leading)
                        Capsule()
                            .fill(MaruneVisualFoundation.shareTrack)
                            .frame(height: 6)
                            .overlay(alignment: .leading) {
                                GeometryReader { proxy in
                                    Capsule()
                                        .fill(barColor(row.swatch))
                                        .frame(width: proxy.size.width * CGFloat(row.minutes) / CGFloat(longest))
                                }
                            }
                        Text(UsualWeekText.length(row.minutes))
                            .font(.marune(.subheadline).monospacedDigit())
                            .foregroundStyle(MaruneVisualFoundation.text)
                            .frame(minWidth: 78, alignment: .trailing)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.title)
                    .accessibilityValue(UsualWeekText.length(row.minutes))
                    .accessibilityIdentifier("usualWeek.total.\(row.title)")
                }
            }
        }
    }

    @ViewBuilder
    private func swatch(_ swatch: Swatch) -> some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        switch swatch {
        case .color(let color): shape.fill(color).frame(width: 12, height: 12)
        case .free: shape.strokeBorder(MaruneVisualFoundation.slate, lineWidth: 1.5).frame(width: 12, height: 12)
        case .keptFree:
            shape.fill(MaruneVisualFoundation.slate.opacity(0.18))
                .overlay { shape.strokeBorder(MaruneVisualFoundation.slate, lineWidth: 1.5) }
                .overlay { Image(systemName: "lock.fill").font(.system(size: 6, weight: .bold)).foregroundStyle(MaruneVisualFoundation.text) }
                .frame(width: 12, height: 12)
        case .buffer:
            shape.strokeBorder(MaruneVisualFoundation.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
                .frame(width: 12, height: 12)
        }
    }

    private func barColor(_ swatch: Swatch) -> Color {
        switch swatch {
        case .color(let color): color
        case .free, .keptFree: MaruneVisualFoundation.slate
        case .buffer: MaruneVisualFoundation.secondary
        }
    }
}

/// Times and lengths as the usual week writes them.
enum UsualWeekText {
    /// "08:30", and "24:00" for midnight at the end of a day.
    static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    /// "45분", "13시간", or "12시간 30분".
    static func length(_ minutes: Int) -> String {
        switch (minutes / 60, minutes % 60) {
        case (0, let rest): "\(rest)분"
        case (let hours, 0): "\(hours)시간"
        case (let hours, let rest): "\(hours)시간 \(rest)분"
        }
    }
}
