import SwiftUI

struct MaruneTextInput: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var accessibilityIdentifier: String? = nil
    var focus: FocusState<Bool>.Binding? = nil
    var errorMessage: String? = nil
    var errorAccessibilityIdentifier: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.marune(.subheadline, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.text)
            focusedTextField
            if let errorMessage {
                Text(errorMessage)
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(errorAccessibilityIdentifier ?? "")
            }
        }
    }

    @ViewBuilder
    private var focusedTextField: some View {
        if let focus {
            styledTextField.focused(focus)
        } else {
            styledTextField
        }
    }

    private var styledTextField: some View {
        TextField(
            "",
            text: $text,
            prompt: Text(placeholder).foregroundStyle(MaruneVisualFoundation.secondary)
        )
        .textInputAutocapitalization(.sentences)
        .autocorrectionDisabled(false)
        .foregroundStyle(MaruneVisualFoundation.text)
        .tint(MaruneVisualFoundation.amber)
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(MaruneVisualFoundation.surfaceRaised.opacity(0.92))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(
                            errorMessage == nil
                                ? MaruneVisualFoundation.lavender.opacity(0.24)
                                : MaruneVisualFoundation.danger,
                            lineWidth: errorMessage == nil ? 1 : 1.5
                        )
                }
        )
        .accessibilityIdentifier(accessibilityIdentifier ?? "")
    }
}

struct FirstRunModePicker: View {
    @Binding var selection: FirstRunDayPatternMode

    var body: some View {
        HStack(spacing: 5) {
            ForEach(FirstRunDayPatternMode.allCases, id: \.self) { mode in
                let isSelected = selection == mode
                Button {
                    selection = mode
                } label: {
                    HStack(spacing: 4) {
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.marune(.caption2, weight: .bold))
                        }
                        Text(label(for: mode))
                            .font(.marune(.subheadline, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                    .foregroundStyle(
                        isSelected
                            ? MaruneVisualFoundation.text
                            : MaruneVisualFoundation.secondary
                    )
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .background(
                        isSelected
                            ? MaruneVisualFoundation.indigo.opacity(0.92)
                            : MaruneVisualFoundation.surfaceRaised.opacity(0.82),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(
                                isSelected
                                    ? MaruneVisualFoundation.lavender.opacity(0.72)
                                    : MaruneVisualFoundation.border.opacity(0.9),
                                lineWidth: isSelected ? 1.5 : 1
                            )
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("firstRun.dayPattern.mode.\(mode.rawValue)")
                .accessibilityLabel(label(for: mode))
                .accessibilityValue(isSelected ? "선택됨" : "선택 안 됨")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("요일 나누기")
        .accessibilityIdentifier("firstRun.dayPattern.mode")
    }

    private func label(for mode: FirstRunDayPatternMode) -> String {
        switch mode {
        case .everyDay:
            "매일"
        case .weekdayWeekend:
            "평일/주말"
        case .custom:
            "요일별 지정"
        }
    }
}

/// The minutes the clock and length wheels offer: the quarter hours of the one 15-minute unit
/// (2026-11-25). A minute already set off them, such as an Apple Calendar event at 10:10 or 40
/// minutes of travel, is one more choice, so it shows and stays until the wheel moves. The unit and
/// the choices are the app's (`QuarterHourChoices`, step 1 S12), so First Run cannot drift from them.
enum FirstRunMinuteWheel {
    /// The shortest length a length wheel keeps.
    static let shortestLength = QuarterHourChoices.unitMinutes

    static func choices(keeping minute: Int) -> [Int] {
        QuarterHourChoices.minutes(keeping: [minute])
    }
}

struct FirstRunClockPicker: View {
    let title: String
    @Binding var minute: Int

    private var hour: Binding<Int> {
        Binding(
            get: { minute / 60 },
            set: { minute = $0 * 60 + minute % 60 }
        )
    }

    private var minutePart: Binding<Int> {
        Binding(
            get: { minute % 60 },
            set: { minute = (minute / 60) * 60 + $0 }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.marune(.caption, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            HStack(spacing: 0) {
                Picker("시", selection: hour) {
                    ForEach(0 ..< 24, id: \.self) {
                        Text(String(format: "%02d", $0))
                            .foregroundStyle(MaruneVisualFoundation.text)
                            .tag($0)
                    }
                }
                .pickerStyle(.wheel)
                .colorScheme(.dark)
                .frame(maxWidth: .infinity)
                Text(":").font(.marune(.title2, weight: .semibold))
                Picker("분", selection: minutePart) {
                    ForEach(FirstRunMinuteWheel.choices(keeping: minute % 60), id: \.self) {
                        Text(String(format: "%02d", $0))
                            .foregroundStyle(MaruneVisualFoundation.text)
                            .tag($0)
                    }
                }
                .pickerStyle(.wheel)
                .colorScheme(.dark)
                .frame(maxWidth: .infinity)
            }
            .frame(height: 92)
            .clipped()
            .foregroundStyle(MaruneVisualFoundation.text)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(MaruneVisualFoundation.surfaceRaised.opacity(0.72))
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("firstRun.clock.\(title)")
        .accessibilityValue(FirstRunHumanFormatter.clock(minute))
    }
}

struct FirstRunDurationPicker: View {
    let title: String
    @Binding var minutes: Int
    var allowsZero = true
    var maximumHours = 4
    var accessibilityIdentifier: String?

    private var hour: Binding<Int> {
        Binding(
            get: { minutes / 60 },
            set: { minutes = $0 * 60 + minutes % 60 }
        )
    }

    private var minutePart: Binding<Int> {
        Binding(
            get: { minutes % 60 },
            set: { minutes = (minutes / 60) * 60 + $0 }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.marune(.caption, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            HStack(spacing: 4) {
                Picker("시간", selection: hour) {
                    ForEach(0 ... maximumHours, id: \.self) {
                        Text("\($0)")
                            .foregroundStyle(MaruneVisualFoundation.text)
                            .tag($0)
                    }
                }
                .pickerStyle(.wheel)
                .colorScheme(.dark)
                .frame(maxWidth: .infinity)
                Text("시간").font(.marune(.caption))
                Picker("분", selection: minutePart) {
                    ForEach(FirstRunMinuteWheel.choices(keeping: minutes % 60), id: \.self) {
                        Text(String(format: "%02d", $0))
                            .foregroundStyle(MaruneVisualFoundation.text)
                            .tag($0)
                    }
                }
                .pickerStyle(.wheel)
                .colorScheme(.dark)
                .frame(maxWidth: .infinity)
                Text("분").font(.marune(.caption))
            }
            .frame(height: 92)
            .clipped()
            .foregroundStyle(MaruneVisualFoundation.text)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(MaruneVisualFoundation.surfaceRaised.opacity(0.72))
            )
            if !allowsZero, minutes == 0 {
                Text("시간을 선택해 주세요.")
                    .font(.marune(.caption2))
                    .foregroundStyle(MaruneVisualFoundation.danger)
            }
        }
        .accessibilityIdentifier(accessibilityIdentifier ?? "firstRun.duration.\(title)")
        .accessibilityValue(FirstRunHumanFormatter.durationLabel(minutes))
    }
}

struct FirstRunWeekdayChips: View {
    @Binding var selection: Set<Int>
    var disabledWeekdays: Set<Int> = []

    private static let values = [
        (2, "월"), (3, "화"), (4, "수"), (5, "목"),
        (6, "금"), (7, "토"), (1, "일"),
    ]

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Self.values, id: \.0) { weekday, label in
                let isSelected = selection.contains(weekday)
                let isDisabled = disabledWeekdays.contains(weekday) && !isSelected
                Button {
                    if isSelected { selection.remove(weekday) }
                    else if !isDisabled { selection.insert(weekday) }
                } label: {
                    Text(label)
                        .font(.marune(.caption2, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(
                            isSelected
                                ? MaruneVisualFoundation.indigo.opacity(0.9)
                                : MaruneVisualFoundation.surfaceRaised.opacity(0.8),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(
                                    isSelected ? MaruneVisualFoundation.lavender.opacity(0.5) : .clear,
                                    lineWidth: 1
                                )
                        }
                }
                .buttonStyle(.plain)
                .disabled(isDisabled)
                .opacity(isDisabled ? 0.34 : 1)
                .accessibilityIdentifier("firstRun.weekday.\(weekday)")
            }
        }
    }
}

struct FirstRunDayGroupEditor: View {
    @Binding var draft: FirstRunDayPatternDraft
    let startTitle: String
    let endTitle: String
    var allowsFlexibleRows = false
    var allowsTravelRows = false
    /// Every row is 유동 with the length kept free, and no row picks its own level (the + form of
    /// 보호 일정). A row without a length shows its whole range.
    var rowsAreRanges = false
    /// Whether those rows keep the length inside a 시간대 (2026-11-20). Without one a row shows
    /// only its length: the time is kept free somewhere in the day.
    var rowsHaveTimeBand = true
    /// A line under the choice of days, such as what a sleep's days mean.
    var dayNote: String? = nil
    @State private var travelExpandedRowIDs = Set<String>()

    var body: some View {
        VStack(spacing: 12) {
            FirstRunModePicker(selection: Binding(
                get: { draft.mode },
                set: {
                    draft.selectMode($0)
                    travelExpandedRowIDs.removeAll()
                }
            ))
            if let dayNote {
                Text(dayNote)
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("firstRun.dayPattern.note")
            }
            ForEach(draft.rows.indices, id: \.self) { index in
                MaruneSurface {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(rowTitle(index))
                                .font(.marune(.subheadline, weight: .semibold))
                            Spacer()
                            if draft.mode == .custom, draft.rows.count > 1 {
                                Button("삭제") {
                                    travelExpandedRowIDs.remove(draft.rows[index].id)
                                    draft.rows.remove(at: index)
                                }
                                    .font(.marune(.caption))
                                    .foregroundStyle(MaruneVisualFoundation.lavender)
                            }
                        }
                        if draft.mode == .custom {
                            FirstRunWeekdayChips(
                                selection: Binding(
                                    get: { draft.rows[index].weekdays },
                                    set: { draft.rows[index].weekdays = $0 }
                                ),
                                disabledWeekdays: assignedOutside(index)
                            )
                        }
                        if allowsFlexibleRows {
                            FirstRunPillSelector(
                                values: [
                                    ("정해진 시간", false),
                                    ("범위 안 어디든", true),
                                ],
                                selection: Binding(
                                    get: { draft.rows[index].requiredMinutes != nil },
                                    set: { isFlexible in
                                        draft.rows[index].requiredMinutes = isFlexible ? 60 : nil
                                    }
                                )
                            )
                            if draft.rows[index].requiredMinutes != nil {
                                FirstRunDurationPicker(
                                    title: "그 안에서 필요한 시간",
                                    minutes: Binding(
                                        get: { draft.rows[index].requiredMinutes ?? 60 },
                                        set: {
                                            draft.rows[index].requiredMinutes = max(FirstRunMinuteWheel.shortestLength, $0)
                                        }
                                    ),
                                    allowsZero: false,
                                    maximumHours: 4
                                )
                            }
                        }
                        if rowsAreRanges {
                            // Up to a whole day, so a sleep's length fits; a length longer than its
                            // 시간대 is refused when the form is saved.
                            FirstRunDurationPicker(
                                title: rowsHaveTimeBand ? "그 안에서 필요한 시간" : "필요한 시간",
                                minutes: Binding(
                                    get: { requiredMinutes(index) },
                                    set: {
                                        draft.rows[index].requiredMinutes = max(FirstRunMinuteWheel.shortestLength, $0)
                                    }
                                ),
                                allowsZero: false,
                                maximumHours: 23
                            )
                        }
                        if !rowsAreRanges || rowsHaveTimeBand {
                            HStack(spacing: 10) {
                                FirstRunClockPicker(
                                    title: rowStartTitle(index),
                                    minute: Binding(
                                        get: { draft.rows[index].startMinute },
                                        set: { draft.rows[index].startMinute = $0 }
                                    )
                                )
                                FirstRunClockPicker(
                                    title: rowEndTitle(index),
                                    minute: Binding(
                                        get: { draft.rows[index].endMinute },
                                        set: { draft.rows[index].endMinute = $0 }
                                    )
                                )
                            }
                        }
                        if allowsTravelRows {
                            Divider()
                                .overlay(MaruneVisualFoundation.border.opacity(0.45))
                            Toggle("이 시간 패턴에 이동시간 추가", isOn: travelToggle(index))
                                .tint(MaruneVisualFoundation.amber)
                                .foregroundStyle(MaruneVisualFoundation.text)
                                .accessibilityIdentifier(
                                    "firstRun.dayPattern.row.\(index).travelToggle"
                                )
                            if isTravelExpanded(index) {
                                HStack(spacing: 10) {
                                    FirstRunDurationPicker(
                                        title: "가기 전 이동",
                                        minutes: Binding(
                                            get: { draft.rows[index].travelBeforeMinutes },
                                            set: { draft.rows[index].travelBeforeMinutes = $0 }
                                        ),
                                        accessibilityIdentifier:
                                            "firstRun.dayPattern.row.\(index).travelBefore"
                                    )
                                    FirstRunDurationPicker(
                                        title: "끝난 뒤 이동",
                                        minutes: Binding(
                                            get: { draft.rows[index].travelAfterMinutes },
                                            set: { draft.rows[index].travelAfterMinutes = $0 }
                                        ),
                                        accessibilityIdentifier:
                                            "firstRun.dayPattern.row.\(index).travelAfter"
                                    )
                                }
                                Text("이동시간은 이 요일과 시간에만 붙어요.")
                                    .font(.marune(.caption))
                                    .foregroundStyle(MaruneVisualFoundation.secondary)
                            }
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("firstRun.dayPattern.row.\(index)")
                .accessibilityValue(dayRowAccessibilityValue(index))
            }
            if draft.mode == .custom, !draft.unassignedWeekdays.isEmpty {
                Button {
                    let next = draft.unassignedWeekdays.first.map { Set([$0]) } ?? []
                    draft.rows.append(FirstRunClockRowDraft(
                        id: "custom-\(draft.rows.count + 1)",
                        weekdays: next,
                        startMinute: draft.rows.last?.startMinute ?? 9 * 60,
                        endMinute: draft.rows.last?.endMinute ?? 10 * 60
                    ))
                } label: {
                    Label("시간 패턴 추가", systemImage: "plus")
                        .font(.marune(.subheadline, weight: .semibold))
                        .foregroundStyle(MaruneVisualFoundation.lavender)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(MaruneVisualFoundation.lavender.opacity(0.36))
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("firstRun.dayPattern.addRow")
            }
            if draft.mode == .custom, !draft.unassignedWeekdays.isEmpty {
                Text("아직 시간을 정하지 않은 요일: \(weekdayLabels(draft.unassignedWeekdays))")
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
        }
    }

    private func rowTitle(_ index: Int) -> String {
        switch draft.mode {
        case .everyDay: return "매일"
        case .weekdayWeekend:
            // A sleep's two groups are 일–목 and 금·토, not 평일 and 주말, and their chips are hidden
            // here, so the rows name their days.
            if draft.holdsSleepDays {
                return FirstRunHumanFormatter.sleepDayLabel(draft.rows[index].weekdays)
            }
            return index == 0 ? "평일" : "주말"
        case .custom:
            let values = draft.rows[index].weekdays.sorted()
            return values.isEmpty ? "요일을 선택해 주세요" : weekdayLabels(values)
        }
    }

    private func isTravelExpanded(_ index: Int) -> Bool {
        isTravelExpanded(rowID: draft.rows[index].id)
    }

    // Toggle bindings can be read after a mode switch removes their row, so
    // they resolve the row by identity instead of a stale index.
    private func isTravelExpanded(rowID: String) -> Bool {
        guard let row = draft.rows.first(where: { $0.id == rowID }) else { return false }
        return travelExpandedRowIDs.contains(row.id)
            || row.travelBeforeMinutes > 0
            || row.travelAfterMinutes > 0
    }

    private func travelToggle(_ index: Int) -> Binding<Bool> {
        let rowID = draft.rows[index].id
        return Binding(
            get: { isTravelExpanded(rowID: rowID) },
            set: { isEnabled in
                if isEnabled {
                    travelExpandedRowIDs.insert(rowID)
                } else {
                    travelExpandedRowIDs.remove(rowID)
                    guard let rowIndex = draft.rows.firstIndex(where: { $0.id == rowID }) else {
                        return
                    }
                    draft.rows[rowIndex].travelBeforeMinutes = 0
                    draft.rows[rowIndex].travelAfterMinutes = 0
                }
            }
        )
    }

    private func rowStartTitle(_ index: Int) -> String {
        if rowsAreRanges { return "시간대 시작" }
        return allowsFlexibleRows && draft.rows[index].requiredMinutes != nil
            ? "범위 시작" : startTitle
    }

    /// The length a range row keeps free: the one given, or the whole range.
    private func requiredMinutes(_ index: Int) -> Int {
        let row = draft.rows[index]
        return row.requiredMinutes ?? (row.endMinute - row.startMinute + 1_440) % 1_440
    }

    private func dayRowAccessibilityValue(_ index: Int) -> String {
        let row = draft.rows[index]
        // A row keeps a length, times, or travel it was given while it showed them, which it may
        // no longer do, so only what the row shows is read out.
        if rowsAreRanges, !rowsHaveTimeBand {
            return "하루 중 어딘가 · \(FirstRunHumanFormatter.durationLabel(requiredMinutes(index)))"
        }
        var value = "\(FirstRunHumanFormatter.clock(row.startMinute))–"
            + FirstRunHumanFormatter.clock(row.endMinute)
        let kept: Int? = rowsAreRanges
            ? requiredMinutes(index)
            : (allowsFlexibleRows ? row.requiredMinutes : nil)
        if let kept {
            value += " · \(rowsAreRanges ? "시간대" : "범위") 안에서 "
                + FirstRunHumanFormatter.durationLabel(kept)
        }
        if allowsTravelRows, row.travelBeforeMinutes > 0 {
            value += " · 가기 전 이동 \(FirstRunHumanFormatter.durationLabel(row.travelBeforeMinutes))"
        }
        if allowsTravelRows, row.travelAfterMinutes > 0 {
            value += " · 끝난 뒤 이동 \(FirstRunHumanFormatter.durationLabel(row.travelAfterMinutes))"
        }
        return value
    }

    private func rowEndTitle(_ index: Int) -> String {
        if rowsAreRanges { return "시간대 끝" }
        return allowsFlexibleRows && draft.rows[index].requiredMinutes != nil
            ? "범위 끝" : endTitle
    }

    private func assignedOutside(_ index: Int) -> Set<Int> {
        draft.rows.indices.reduce(into: Set<Int>()) { result, candidate in
            if candidate != index { result.formUnion(draft.rows[candidate].weekdays) }
        }
    }

    private func weekdayLabels(_ values: [Int]) -> String {
        let labels = [2: "월", 3: "화", 4: "수", 5: "목", 6: "금", 7: "토", 1: "일"]
        let order = [2, 3, 4, 5, 6, 7, 1]
        let selected = Set(values)
        return order.compactMap { selected.contains($0) ? labels[$0] : nil }
            .joined(separator: "·")
    }
}

struct FirstRunPillSelector<Value: Hashable>: View {
    let values: [(String, Value)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                Button {
                    selection = value.1
                } label: {
                    Text(value.0)
                        .font(.marune(.caption, weight: .semibold))
                        .foregroundStyle(
                            selection == value.1
                                ? MaruneVisualFoundation.midnight
                                : MaruneVisualFoundation.text
                        )
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            selection == value.1
                                ? MaruneVisualFoundation.coreGradient
                                : LinearGradient(
                                    colors: [MaruneVisualFoundation.surfaceRaised],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }
}
