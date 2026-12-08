import SwiftUI

/// The weekly list on the 계획 screen (step 1 S5, DECISIONS 2026-11-24 rule 4): every item of the
/// week, each with its level and amount for this week only. It reads by level (B1, 박건 2026-11-27):
/// a section for each level, 쉼 last and folded, and a row shows its controls only while it is open.
/// A change stores nothing until 계획 세우기; a changed row says 이번 주만 and offers 기본으로.
struct WeeklyPlanListView: View {
    let coordinator: PlanningCommandCoordinator
    let list: WeeklyPlanList
    /// The screen's scroll view, to bring a row into view in the section a change moved it to.
    let scroll: ScrollViewProxy

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The column of a row's kind icon, so that the names line up at every text size.
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 22
    @State private var showsRest = false
    @State private var openedOtherTasks: Set<String> = []
    /// The one row whose controls are shown.
    @State private var openRow: CommitmentSource?
    @State private var places = RowPlaces()
    @State private var flight: Flight?
    /// A row in its new section, to bring into view once it is there and its flight has gone,
    /// since the flight's copy carries the row's identifiers.
    @State private var arrival: WeeklyPlanListFocus?

    /// Where each item's row is in the list, read when a level moves the row. Layout writes it and
    /// nothing on screen reads it, so it is a plain object and not view state.
    private final class RowPlaces {
        var frames: [CommitmentSource: CGRect] = [:]
    }

    /// A row a level moved to another section: a copy of it glides over the list from its old
    /// place to its new one while the row waits there unseen. SwiftUI's matched geometry did not
    /// pair a row's two places across the sections' cards (2026-11-27), so the list draws it.
    private struct Flight {
        let serial: Int
        let source: CommitmentSource
        var frame: CGRect
        var isLanding = false
    }

    nonisolated private static let space = "weeklyList"

    /// The id a row is scrolled to by, from its item.
    static func rowID(_ source: CommitmentSource) -> String {
        "weeklyList.row.\(key(source))"
    }

    /// An item as the list's identifiers name it, as "routine.<id>".
    static func key(_ source: CommitmentSource) -> String {
        switch source {
        case .routine(let id): "routine.\(id.uuidString.lowercased())"
        case .project(let id): "project.\(id.uuidString.lowercased())"
        case .workItem(let id), .projectStep(let id): "workItem.\(id.uuidString.lowercased())"
        case .lifeArea(let id): "lifeArea.\(id.uuidString.lowercased())"
        case .explicit(let id): "explicit.\(id.uuidString.lowercased())"
        }
    }

    var body: some View {
        let groups = list.levelGroups
        VStack(alignment: .leading, spacing: 12) {
            Text("이번 주")
                .font(.marune(.title3, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("weeklyList.header")
            ForEach(groups.filter { $0.level != .rest }, id: \.level) { group in
                levelSection(group)
            }
            placedSection
            if let rest = groups.last, rest.level == .rest {
                levelSection(rest)
            }
        }
        .coordinateSpace(.named(Self.space))
        .overlay(alignment: .topLeading) {
            if let flight,
               let entry = list.levelGroups.lazy.flatMap(\.entries).first(where: { $0.row.source == flight.source }) {
                entryView(entry)
                    .frame(width: flight.frame.width, alignment: .topLeading)
                    .background {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(MaruneVisualFoundation.surface)
                            .padding(-8)
                    }
                    .offset(x: flight.frame.minX, y: flight.frame.minY)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.identity)
            }
        }
        .disabled(!coordinator.canChangeList)
        .onChange(of: arrival) { _, arrival in
            // The least scroll that shows the whole row.
            guard let arrival else { return }
            withAnimation(motion) { scroll.scrollTo(Self.rowID(arrival.source)) }
        }
    }

    // MARK: - Sections

    /// A level's card, titled with its word. 쉼's is "쉼 N개", folded until it is opened.
    private func levelSection(_ group: WeeklyPlanListLevelGroup) -> some View {
        let isRest = group.level == .rest
        return card(
            title: isRest ? nil : group.level.koreanName,
            identifier: "weeklyList.section.\(group.level.rawValue)"
        ) {
            if isRest {
                foldButton(
                    "쉼 \(group.count)개",
                    font: .marune(.headline),
                    isOpen: showsRest,
                    identifier: "weeklyList.resting"
                ) {
                    withAnimation(motion) { showsRest.toggle() }
                }
                .accessibilityAddTraits(.isHeader)
            }
            if !isRest || showsRest {
                ForEach(Array(group.entries.enumerated()), id: \.element.row.source) { index, entry in
                    if index > 0 { divider }
                    entryView(entry)
                        .onGeometryChange(for: CGRect.self) {
                            $0.frame(in: .named(Self.space))
                        } action: { frame in
                            places.frames[entry.row.source] = frame
                            land(entry.row.source, at: frame)
                        }
                        // A row's flight takes over from it at once, and it waits unseen in its
                        // new place until the flight lands.
                        .opacity(flight?.source == entry.row.source ? 0 : 1)
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
                if !group.otherTasks.isEmpty {
                    if !group.entries.isEmpty { divider }
                    otherTasks(group.otherTasks, fold: "standalone", project: nil)
                }
            }
        }
    }

    /// 잡힌 할 일 (박건, 2026-11-27): the tasks of their own already placed, always open, right above
    /// 쉼.
    @ViewBuilder
    private var placedSection: some View {
        let rows = list.placedTasks
        if !rows.isEmpty {
            card(title: "잡힌 할 일", identifier: "weeklyList.section.placed") {
                ForEach(Array(rows.enumerated()), id: \.element.source) { index, row in
                    if index > 0 { divider }
                    standaloneTaskRow(row)
                }
            }
        }
    }

    @ViewBuilder
    private func entryView(_ entry: WeeklyPlanListLevelGroup.Entry) -> some View {
        switch entry {
        case .routine(let row): routineRow(row)
        case .project(let section): projectEntry(section)
        case .task(let row): standaloneTaskRow(row)
        }
    }

    @ViewBuilder
    private func otherTasks(
        _ rows: [WeeklyPlanListRow],
        fold: String,
        project: WeeklyPlanListRow?
    ) -> some View {
        let isOpen = openedOtherTasks.contains(fold)
        foldButton(
            "다른 할 일 \(rows.count)개",
            isOpen: isOpen,
            identifier: "weeklyList.otherTasks.\(fold)"
        ) {
            if isOpen { openedOtherTasks.remove(fold) } else { openedOtherTasks.insert(fold) }
        }
        .padding(.leading, project == nil ? 0 : Self.taskNameColumn)
        if isOpen {
            ForEach(rows, id: \.source) { row in
                if let project {
                    taskRow(row, project: project)
                } else {
                    standaloneTaskRow(row)
                }
            }
        }
    }

    // MARK: - Rows

    /// At accessibility text sizes a row's controls go under its name instead of beside it.
    private var stacks: Bool { dynamicTypeSize.isAccessibilitySize }

    /// Where a row's name starts, after its kind icon. What a row shows under its line starts there
    /// too.
    private var nameColumn: CGFloat { iconWidth + 8 }

    /// Where the name of a project's task starts, after its 44pt circle: the lines between a
    /// project's tasks start there, apart from the full lines between items.
    private static let taskNameColumn: CGFloat = 54

    /// A routine: its line ends with its count, and while it is open its level and its 주 N회 and
    /// 최소 follow.
    private func routineRow(_ row: WeeklyPlanListRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            rowLine(row, trailing: Amount(label: "주", value: "\(row.amount ?? 0)회"))
            Group {
                if isOpen(row) {
                    levelControl(row)
                    countsLine(row)
                }
                changeLine(row)
            }
            .padding(.leading, nameColumn)
        }
        .id(Self.rowID(row.source))
    }

    /// A project has a level and no amount (Q3): its line ends with the time of the tasks picked
    /// under it, and its tasks follow it at its level. A 보류 project shows 보류 in its five words
    /// and can be woken for this week (S8).
    private func projectEntry(_ section: WeeklyPlanList.ProjectSection) -> some View {
        let project = section.project
        let fold = Self.key(project.source)
        let trailing: Amount? = if !project.canChange {
            Amount(label: Self.word(project.level, of: project.kind), value: nil)
        } else if let amount = project.amount, amount > 0 {
            Amount(label: "고른 할 일", value: Self.durationText(amount))
        } else {
            nil
        }
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                rowLine(project, trailing: trailing)
                Group {
                    if isOpen(project) {
                        levelControl(project)
                    }
                    changeLine(project)
                }
                .padding(.leading, nameColumn)
            }
            .id(Self.rowID(project.source))
            ForEach(section.tasks, id: \.source) { row in
                divider.padding(.leading, Self.taskNameColumn)
                taskRow(row, project: project)
            }
            if !section.otherTasks.isEmpty {
                divider.padding(.leading, Self.taskNameColumn)
                otherTasks(section.otherTasks, fold: fold, project: project)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("weeklyList.section.\(fold)")
    }

    /// A project's task is picked for the week, or left at 쉼, at its project's level; one already
    /// placed later this week says when.
    @ViewBuilder
    private func taskRow(_ row: WeeklyPlanListRow, project: WeeklyPlanListRow) -> some View {
        if row.placedStart != nil {
            placedRow(row, project: project)
        } else {
            pickedTaskRow(row, project: project)
        }
    }

    /// A row's line: the kind's icon, the name, its caption lines, and `trailing` at the end, or
    /// under the captions at accessibility text sizes. A row that can change is one button that
    /// opens and closes its controls, which VoiceOver reads with its level as the value.
    @ViewBuilder
    private func rowLine(_ row: WeeklyPlanListRow, trailing: Amount?) -> some View {
        let lines = spokenCaptionLines(of: row, project: nil)
        let line = HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: Self.symbol(of: row.kind))
                .font(.marune(.callout))
                .foregroundStyle(MaruneVisualFoundation.secondary)
                .frame(width: iconWidth)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.marune(.headline))
                captions(of: row, project: nil)
                if stacks, let trailing { amountText(trailing) }
            }
            Spacer(minLength: 8)
            if !stacks, let trailing { amountText(trailing) }
        }
        .contentShape(Rectangle())
        let label = ([row.title, Self.kindWord(of: row.kind)] + lines + [trailing?.text].compactMap { $0 })
            .joined(separator: ", ")
        if row.canChange {
            Button {
                toggle(row)
            } label: {
                line
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(Self.word(row.level, of: row.kind))
            .accessibilityHint(isOpen(row) ? "두 번 탭하면 접혀요" : "두 번 탭하면 펼쳐져요")
            .accessibilityIdentifier("weeklyList.item.\(Self.key(row.source))")
        } else {
            line
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityIdentifier(
                    row.placedStart == nil
                        ? "weeklyList.item.\(Self.key(row.source))"
                        : "weeklyList.placed.\(Self.key(row.source))"
                )
        }
    }

    /// An amount, "주 4회", "고른 할 일 3시간", or "예상 1시간": the word is quiet and the value reads in
    /// the text color (박건, 2026-11-27). A 보류 project's word is all there is.
    private struct Amount {
        let label: String
        let value: String?
        var text: String { [label, value].compactMap { $0 }.joined(separator: " ") }
    }

    private func amountText(_ amount: Amount) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(amount.label)
                .font(.marune(.callout))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            if let value = amount.value {
                Text(value)
                    .font(.marune(.callout).monospacedDigit())
                    .foregroundStyle(MaruneVisualFoundation.text)
            }
        }
    }

    /// A project's task is picked for the week, or left at 쉼, at its project's level.
    private func pickedTaskRow(_ row: WeeklyPlanListRow, project: WeeklyPlanListRow) -> some View {
        HStack(alignment: stacks ? .top : .center, spacing: 10) {
            pickButton(row)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.marune(.body))
                captions(of: row, project: project)
                if stacks { amountControl(row) }
                changeLine(row)
            }
            if !stacks {
                Spacer(minLength: 8)
                amountControl(row)
            }
        }
        .id(Self.rowID(row.source))
    }

    /// A task of its own: its line ends with its amount, and while it is open its level follows.
    /// One already placed later this week says when and has neither, since a placed block is
    /// changed in the calendar.
    private func standaloneTaskRow(_ row: WeeklyPlanListRow) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if row.placedStart != nil {
                rowLine(row, trailing: nil)
            } else if stacks {
                rowLine(row, trailing: nil)
                amountControl(row)
                    .padding(.leading, nameColumn)
            } else {
                HStack(alignment: .center, spacing: 8) {
                    rowLine(row, trailing: nil)
                    amountControl(row)
                }
            }
            Group {
                if isOpen(row) {
                    levelControl(row)
                }
                changeLine(row)
            }
            .padding(.leading, nameColumn)
        }
        .id(Self.rowID(row.source))
    }

    /// A task already placed later this week: when it is placed, and no level, since a placed
    /// block is changed in the calendar.
    private func placedRow(_ row: WeeklyPlanListRow, project: WeeklyPlanListRow?) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "calendar")
                .font(.marune(.callout))
                .foregroundStyle(MaruneVisualFoundation.secondary)
                .frame(width: 28, height: 28)
                .frame(minWidth: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.marune(.body))
                captions(of: row, project: project)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([row.title] + spokenCaptionLines(of: row, project: project)).joined(separator: ", "))
        .accessibilityIdentifier("weeklyList.placed.\(Self.key(row.source))")
        .id(Self.rowID(row.source))
    }

    // MARK: - Controls

    @ViewBuilder
    private func levelControl(_ row: WeeklyPlanListRow) -> some View {
        let selection = Binding(
            get: { row.level },
            set: { level in change(row) { coordinator.setLevel(level, of: row) } }
        )
        let picker = Picker("\(row.title) 수준", selection: selection) {
            ForEach(PlanningLevel.allCases, id: \.self) { level in
                Text(Self.word(level, of: row.kind)).tag(level)
            }
        }
        if dynamicTypeSize.isAccessibilitySize {
            HStack {
                Text("수준")
                    .font(.marune(.body))
                Spacer(minLength: 8)
                picker
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .accessibilityLabel("\(row.title) 수준")
                    .accessibilityValue(Self.word(row.level, of: row.kind))
                    .accessibilityIdentifier("weeklyList.level.\(Self.key(row.source))")
            }
        } else {
            picker
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("\(row.title) 수준")
                .accessibilityIdentifier("weeklyList.level.\(Self.key(row.source))")
        }
    }

    /// "주 N회" and, at 집중 or 유지, "최소 …", each with its −|+, on one line under the level. At
    /// accessibility text sizes they are two lines, the controls at the trailing edge.
    @ViewBuilder
    private func countsLine(_ row: WeeklyPlanListRow) -> some View {
        let showsMinimum = row.level == .focus || row.level == .maintain
        if stacks {
            VStack(alignment: .leading, spacing: 0) {
                countControl(row)
                if showsMinimum { minimumControl(row) }
            }
        } else {
            HStack(spacing: 8) {
                countControl(row)
                Spacer(minLength: 8)
                if showsMinimum { minimumControl(row) }
            }
        }
    }

    /// "주 N회" and its −|+. The count shown is the control's value, so VoiceOver reads it once.
    private func countControl(_ row: WeeklyPlanListRow) -> some View {
        let count = row.amount ?? 0
        return labeledStepper(
            "주 \(count)회",
            color: MaruneVisualFoundation.text,
            stepper: CompactStepper(
                label: "\(row.title) 이번 주 횟수",
                value: "\(count)회",
                identifier: "weeklyList.count.\(Self.key(row.source))",
                canDecrement: count > 0,
                canIncrement: count < 7,
                decrement: { change(row) { coordinator.setCount(count - 1, of: row) } },
                increment: { change(row) { coordinator.setCount(count + 1, of: row) } }
            )
        )
    }

    private func minimumControl(_ row: WeeklyPlanListRow) -> some View {
        let minimum = row.minimum ?? 0
        return labeledStepper(
            minimum > 0 ? "최소 \(minimum)회" : "최소 없음",
            color: MaruneVisualFoundation.secondary,
            stepper: CompactStepper(
                label: "\(row.title) 최소 횟수",
                value: minimum > 0 ? "\(minimum)회" : "없음",
                identifier: "weeklyList.minimum.\(Self.key(row.source))",
                canDecrement: minimum > 0,
                canIncrement: minimum < max(0, row.amount ?? 0),
                decrement: { coordinator.setMinimum(minimum > 1 ? minimum - 1 : nil, of: row) },
                increment: { coordinator.setMinimum(minimum + 1, of: row) }
            )
        )
    }

    private func labeledStepper(
        _ text: String,
        color: Color,
        stepper: CompactStepper
    ) -> some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.marune(.callout).monospacedDigit())
                .foregroundStyle(color)
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityHidden(true)
            if stacks { Spacer(minLength: 8) }
            stepper
        }
    }

    private func pickButton(_ row: WeeklyPlanListRow) -> some View {
        let picked = row.level != .rest
        return Button {
            coordinator.setPicked(!picked, of: row)
        } label: {
            Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                .font(.marune(.title3))
                .foregroundStyle(picked ? MaruneVisualFoundation.amber : MaruneVisualFoundation.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minWidth: 44, minHeight: 44)
        .disabled(!row.canChange)
        .accessibilityLabel(row.title)
        .accessibilityValue(Self.word(row.level, of: row.kind))
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityIdentifier("weeklyList.pick.\(Self.key(row.source))")
    }

    /// A task's amount: 남은 시간 for a begun task, kept for this week, and 예상 시간 otherwise, a
    /// fact of the task saved at once.
    @ViewBuilder
    private func amountControl(_ row: WeeklyPlanListRow) -> some View {
        if row.isBegun {
            let minutes = row.week.remainingMinutes
            durationMenu(
                prefix: "남은 시간",
                minutes: minutes,
                label: "\(row.title) 남은 시간",
                identifier: "weeklyList.remaining.\(Self.key(row.source))"
            ) { coordinator.setRemaining($0, of: row) }
            .disabled(!row.canChange)
        } else if coordinator.canSaveEstimates {
            durationMenu(
                prefix: "예상",
                minutes: row.estimatedMinutes,
                label: "\(row.title) 예상 시간",
                identifier: "weeklyList.estimate.\(Self.key(row.source))"
            ) { coordinator.setEstimate($0, of: row) }
        } else {
            amountText(Amount(
                label: row.estimatedMinutes == nil ? "예상 없음" : "예상",
                value: row.estimatedMinutes.map(Self.durationText)
            ))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(row.title) 예상 시간")
        }
    }

    private func durationMenu(
        prefix: String,
        minutes: Int?,
        label: String,
        identifier: String,
        choose: @escaping (Int?) -> Void
    ) -> some View {
        let value = minutes.map(Self.durationText) ?? "없음"
        return Menu {
            Button {
                choose(nil)
            } label: {
                if minutes == nil { Label("없음", systemImage: "checkmark") } else { Text("없음") }
            }
            ForEach(WorkItemEstimateChoices.lengths(including: minutes), id: \.self) { length in
                Button {
                    choose(length)
                } label: {
                    if length == minutes {
                        Label(Self.durationText(length), systemImage: "checkmark")
                    } else {
                        Text(Self.durationText(length))
                    }
                }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                amountText(Amount(
                    label: minutes == nil ? "\(prefix) 없음" : prefix,
                    value: minutes.map(Self.durationText)
                ))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.marune(.caption2))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .fixedSize()
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func changeLine(_ row: WeeklyPlanListRow) -> some View {
        if row.isThisWeekOnly {
            HStack(spacing: 14) {
                Text("이번 주만")
                    .font(.marune(.subheadline, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                    .accessibilityIdentifier("weeklyList.thisWeekOnly.\(Self.key(row.source))")
                Button("기본으로") {
                    change(row) { coordinator.resetToDefault(row) }
                }
                .font(.marune(.subheadline, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.amber)
                .frame(minHeight: 32)
                .accessibilityLabel("\(row.title) 기본으로")
                .accessibilityIdentifier("weeklyList.reset.\(Self.key(row.source))")
            }
        }
    }

    @ViewBuilder
    private func captions(of row: WeeklyPlanListRow, project: WeeklyPlanListRow?) -> some View {
        ForEach(captionLines(of: row, project: project), id: \.self) { line in
            Text(line)
                .font(.marune(.subheadline))
                .foregroundStyle(MaruneVisualFoundation.secondary)
        }
    }

    private func foldButton(
        _ title: String,
        font: Font = .marune(.callout, weight: .semibold),
        isOpen: Bool,
        identifier: String,
        toggle: @escaping () -> Void
    ) -> some View {
        Button(action: toggle) {
            HStack {
                Text(title)
                    .font(font)
                Spacer(minLength: 8)
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .font(.marune(.caption))
            }
            .foregroundStyle(MaruneVisualFoundation.secondary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private var divider: some View {
        Divider().overlay(MaruneVisualFoundation.border.opacity(0.45))
    }

    /// A card titled with its level's word, or 잡힌 할 일: the title fills a band across the card's top,
    /// cut by its corners, so the sections read apart by their area (박건, 2026-11-27). The fill, line,
    /// corners, and padding are `MaruneSurface`'s.
    private func card<Content: View>(
        title: String?,
        identifier: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title)
                    .font(.marune(.title3, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.text)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(MaruneVisualFoundation.border.opacity(0.55))
            }
            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .background(shape.fill(MaruneVisualFoundation.surface.opacity(0.92)))
        .clipShape(shape)
        .overlay { shape.stroke(MaruneVisualFoundation.border.opacity(0.75), lineWidth: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Opening and moving rows

    private func isOpen(_ row: WeeklyPlanListRow) -> Bool {
        openRow == row.source && row.canChange
    }

    /// Opens a row's controls and closes the row open before, or closes them on a second tap.
    private func toggle(_ row: WeeklyPlanListRow) {
        withAnimation(motion) { openRow = openRow == row.source ? nil : row.source }
    }

    /// A change made in a row. A row whose level moves it to another section glides there, open
    /// as it was, and is then brought into view; one moved to 쉼 opens 쉼.
    private func change(_ row: WeeklyPlanListRow, _ apply: () -> Void) {
        let from = places.frames[row.source]
        withAnimation(motion) {
            apply()
            guard let level = coordinator.weeklyList?.rows.first(where: { $0.source == row.source })?.level,
                  level != row.level else { return }
            if level == .rest { showsRest = true }
            if motion != nil, let from {
                flight = Flight(serial: (flight?.serial ?? 0) + 1, source: row.source, frame: from)
            } else {
                flight = nil
                arrival = WeeklyPlanListFocus(serial: (arrival?.serial ?? 0) + 1, source: row.source)
            }
        }
    }

    /// The row of a flight has its new place: the copy glides there and gives way to the row.
    private func land(_ source: CommitmentSource, at frame: CGRect) {
        guard let current = flight, current.source == source, !current.isLanding else { return }
        flight?.isLanding = true
        withAnimation(motion, completionCriteria: .logicallyComplete) {
            flight?.frame = frame
        } completion: {
            guard flight?.serial == current.serial else { return }
            flight = nil
            arrival = WeeklyPlanListFocus(serial: (arrival?.serial ?? 0) + 1, source: source)
        }
    }

    /// 박건's glide, cubic-bezier(.32, .72, 0, 1), which does not overshoot. Under Reduce Motion
    /// nothing moves.
    private var motion: Animation? {
        reduceMotion ? nil : .timingCurve(0.32, 0.72, 0, 1, duration: 0.5)
    }

    // MARK: - Words

    /// The five words. A project says 보류 where a routine and a task say 쉼 (박건, 2026-11-25). 관리
    /// reads the same ones (S6).
    static func word(_ level: PlanningLevel, of kind: WeeklyPlanListRow.Kind) -> String {
        kind == .project ? ProjectLevel(level).koreanName : level.koreanName
    }

    /// The kind's icon: the timeline's for a routine, 관리's for a project, and the block detail's
    /// checklist for a task.
    private static func symbol(of kind: WeeklyPlanListRow.Kind) -> String {
        switch kind {
        case .routine: "arrow.triangle.2.circlepath"
        case .project: "target"
        case .task: "checklist"
        }
    }

    /// The kind's word, which VoiceOver reads in place of the icon.
    private static func kindWord(of kind: WeeklyPlanListRow.Kind) -> String {
        switch kind {
        case .routine: "루틴"
        case .project: "프로젝트"
        case .task: "할 일"
        }
    }

    /// One short fact per line: when a task is placed, its deadline, how much of it is placed, or a
    /// routine's week so far.
    /// A task of a project does not repeat the deadline it takes from its project, which the
    /// project's own row gives, nor its project's 보류.
    private func captionLines(of row: WeeklyPlanListRow, project: WeeklyPlanListRow?) -> [String] {
        let year = calendar.component(.year, from: list.week.start)
        switch row.kind {
        case .routine:
            var lines: [String] = []
            if row.caption == .projectRests { lines.append("프로젝트 보류") }
            if let week = Self.weekSoFar(done: row.doneThisWeek, placed: row.placedThisWeek) {
                lines.append(week)
            }
            return lines
        case .project:
            return deadlineText(row.deadline, year: year).map { [$0] } ?? []
        case .task:
            if let start = row.placedStart {
                return [ReflectDateText.dateTime(start, calendar: calendar, referenceYear: year)]
            }
            var lines: [String] = []
            switch row.caption {
            case .pastDeadline:
                lines.append("마감 지남")
            case .projectRests where project == nil:
                lines.append("프로젝트 보류")
            default:
                if row.deadline != project?.deadline,
                   let deadline = deadlineText(row.deadline, year: year) {
                    lines.append(deadline)
                }
            }
            // Pieces already placed later this week that do not yet hold its time (S11).
            if row.placedMinutes > 0 { lines.append(Self.partlyPlacedText(row.placedMinutes)) }
            if row.isBegun { lines.append(Self.begunText(row)) }
            return lines
        }
    }

    /// What VoiceOver reads for the captions: a placed task's day and time say 잡혀 있어요, which its
    /// calendar glyph or the 잡힌 할 일 card says on screen.
    private func spokenCaptionLines(of row: WeeklyPlanListRow, project: WeeklyPlanListRow?) -> [String] {
        let lines = captionLines(of: row, project: project)
        return row.placedStart == nil ? lines : lines.map { "\($0)에 잡혀 있어요" }
    }

    private var calendar: Calendar { coordinator.calendar }

    /// "12월 1일까지", or "오늘까지". A deadline reads as its day, as 관리 › 프로젝트 reads it.
    private func deadlineText(_ deadline: ExecutionConstraint, year: Int) -> String? {
        let day: (year: Int, month: Int, day: Int)?
        switch deadline {
        case .mustFinishOnLocalDate(let local):
            day = (local.localDateKey.year, local.localDateKey.month, local.localDateKey.day)
        case .mustFinishBy(let date):
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            day = (parts.year ?? year, parts.month ?? 1, parts.day ?? 1)
        case .unconstrained, .validWindow, .validWindows:
            day = nil
        }
        guard let day else { return nil }
        let today = calendar.dateComponents([.year, .month, .day], from: coordinator.listReadAt ?? list.week.start)
        if today.year == day.year, today.month == day.month, today.day == day.day {
            return "오늘까지"
        }
        return ReflectDateText.monthDay(year: day.year, month: day.month, day: day.day, referenceYear: year) + "까지"
    }

    /// "1회 했어요", "2회 잡혀 있어요", "1회 했고 1회 잡혀 있어요", or nil for none.
    static func weekSoFar(done: Int, placed: Int) -> String? {
        switch (done, placed) {
        case (0, 0): nil
        case (_, 0): "\(done)회 했어요"
        case (0, _): "\(placed)회 잡혀 있어요"
        default: "\(done)회 했고 \(placed)회 잡혀 있어요"
        }
    }

    /// "1시간 30분 잡혀 있어요": the pieces of a task already placed later this week, when they do not
    /// yet hold its time (S11).
    static func partlyPlacedText(_ minutes: Int) -> String {
        "\(durationText(minutes)) 잡혀 있어요"
    }

    /// "1시간 했어요" for a begun task with 기록, since its 남은 시간 stands at the row's end (박건,
    /// 2026-11-28; it was "예상 3시간 중 1시간 했어요"), and "진행 중" with no 기록.
    static func begunText(_ row: WeeklyPlanListRow) -> String {
        row.recordedMinutes > 0 ? "\(durationText(row.recordedMinutes)) 했어요" : "진행 중"
    }

    /// "45분", "2시간", or "1시간 30분", as the planning screen writes a length.
    static func durationText(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)분" }
        if minutes.isMultiple(of: 60) { return "\(minutes / 60)시간" }
        return "\(minutes / 60)시간 \(minutes % 60)분"
    }
}

/// The −|+ of a weekly count (박건, 2026-11-26: the system stepper looked too big). The pill is
/// 60 × 28 pt where the system stepper is about 93 × 32, and each half keeps a 44 × 44 pt tap area:
/// the part outside the pill reaches 14 pt past its outer edge, which the layout does not count.
/// One accessibility element, as the system stepper is: its label and value, adjusted by swiping
/// up or down. The routine editor of 관리 uses it too, for 주 N회 and 최소 on one line (S6).
struct CompactStepper: View {
    let label: String
    let value: String
    let identifier: String
    let canDecrement: Bool
    let canIncrement: Bool
    let decrement: () -> Void
    let increment: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    private let pillWidth: CGFloat = 60
    private let pillHeight: CGFloat = 28
    private let tapSize: CGFloat = 44

    var body: some View {
        HStack(spacing: 0) {
            half("minus", canStep: canDecrement, alignment: .trailing, action: decrement)
            half("plus", canStep: canIncrement, alignment: .leading, action: increment)
        }
        .background {
            Capsule()
                .fill(MaruneVisualFoundation.surfaceRaised)
                .overlay { Capsule().stroke(MaruneVisualFoundation.border, lineWidth: 1) }
                .frame(width: pillWidth, height: pillHeight)
        }
        .overlay {
            Rectangle()
                .fill(MaruneVisualFoundation.border)
                .frame(width: 1, height: pillHeight / 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            switch direction {
            case .increment: if canIncrement { increment() }
            case .decrement: if canDecrement { decrement() }
            @unknown default: break
            }
        }
        .accessibilityIdentifier(identifier)
        .padding(.horizontal, -(tapSize * 2 - pillWidth) / 2)
    }

    /// One half: the glyph sits in its half of the pill, at the inner side of its tap area.
    private func half(
        _ symbol: String,
        canStep: Bool,
        alignment: Alignment,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.text)
                .frame(width: pillWidth / 2, height: pillHeight)
                .frame(width: tapSize, height: tapSize, alignment: alignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canStep)
        .opacity(isEnabled && canStep ? 1 : 0.3)
    }
}
