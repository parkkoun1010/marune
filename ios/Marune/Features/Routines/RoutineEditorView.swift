import SwiftUI

struct RoutineEditorView: View {
    let viewModel: RoutineListViewModel
    let routine: Routine?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var draft: RoutineEditorDraft
    @State private var showsNewArea = false

    init(viewModel: RoutineListViewModel, routine: Routine?) {
        self.viewModel = viewModel
        self.routine = routine
        _draft = State(initialValue: routine.map(viewModel.draft(for:)) ?? RoutineEditorDraft())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("기본 정보") {
                    TextField("루틴 제목", text: $draft.title)
                        .accessibilityIdentifier("routineEditor.title")
                    TextField("메모", text: $draft.notes, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityIdentifier("routineEditor.notes")
                }
                .maruneListRowSurface()

                levelSection

                Section {
                    Picker("프로젝트", selection: projectSelection) {
                        Text("없음").tag(UUID?.none)
                        ForEach(viewModel.projectOptions(current: routine?.projectID), id: \.id) { project in
                            Text(project.pickerTitle).tag(Optional(project.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("routineEditor.project")

                    // While the routine belongs to a project, its 카테고리 and 세부 카테고리 are the
                    // project's: each is one locked row, with the link mark where a menu has its ⌃⌄, and
                    // nothing else can be picked (the 카테고리 since 2026-11-21, the 세부 카테고리 the
                    // same way since 2026-11-22). 없음 brings the choices back with that 카테고리 still
                    // selected.
                    if let locked = lockedArea {
                        lockedRow(
                            "카테고리",
                            value: locked.name,
                            tile: (locked.symbolName, locked.colorHex),
                            identifier: "routineEditor.lifeArea.locked"
                        )
                    } else {
                        RequiredLifeAreaPicker(
                            areas: viewModel.lifeAreaOptions,
                            selection: lifeAreaSelection,
                            onCreate: { showsNewArea = true },
                            identifierPrefix: "routineEditor.lifeArea"
                        )
                    }

                    if lockedArea != nil {
                        lockedRow(
                            "세부 카테고리",
                            value: lockedCategoryName,
                            identifier: "routineEditor.category.locked"
                        )
                    } else {
                        Picker("세부 카테고리", selection: $draft.activityCategoryID) {
                            Text("없음").tag(UUID?.none)
                            ForEach(viewModel.categories(in: draft.lifeAreaID), id: \.id) { category in
                                Text(category.name).tag(Optional(category.id))
                            }
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("routineEditor.category")
                    }

                } header: {
                    Text("분류")
                } footer: {
                    // A footer is drawn in the list's text color at the body size unless it is styled.
                    Text(lockedArea != nil
                        ? "프로젝트의 카테고리와 세부 카테고리를 따라요."
                        : "세부 카테고리는 선택한 카테고리 안에서만 고를 수 있어요.")
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
                .maruneListRowSurface()

                // One length (2026-11-22): a tight week places fewer occurrences, and none is
                // shortened, so there is nothing to enter for 줄임 or 최소.
                Section {
                    Toggle("시간을 아직 정하지 않음", isOn: Binding(
                        get: { !draft.durationIsKnown },
                        set: { draft.durationIsKnown = !$0 }
                    ))
                    .accessibilityIdentifier("routineEditor.durationUnknown")
                    RoutineDurationRow(
                        title: "한 회",
                        minutes: draft.normalMinutes,
                        identifier: "routineEditor.normal"
                    ) { draft.stepLength(up: $0) }
                    .disabled(!draft.durationIsKnown)
                } header: {
                    Text("한 회 시간")
                } footer: {
                    if !draft.durationIsKnown {
                        Text("시간을 정하지 않으면 계획을 세울 때 물어봐요.")
                            .font(.marune(.caption))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                    }
                }
                .maruneListRowSurface()

                countsSection
            }
            .maruneListCanvas()
            .navigationTitle(routine == nil ? "루틴 추가" : "루틴 편집")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        Task { @MainActor in
                            let succeeded = if let routine {
                                await viewModel.updateRoutine(routine, from: draft)
                            } else {
                                await viewModel.createRoutine(from: draft)
                            }
                            if succeeded { dismiss() }
                        }
                    }
                    .disabled(
                        draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || draft.lifeAreaID == nil
                    )
                    .accessibilityIdentifier("routineEditor.save")
                }
            }
            .sheet(isPresented: $showsNewArea) {
                NewLifeAreaSheet(
                    color: LifeAreaColor.firstUnusedPreset(
                        activeColorHexes: viewModel.activeLifeAreas.map(\.colorHex)
                    )
                ) { name, symbolName in
                    guard let id = await viewModel.createLifeArea(
                        name: name,
                        symbolName: symbolName
                    ) else { return false }
                    _ = viewModel.updateLifeAreaSelection(
                        id,
                        in: &draft
                    )
                    return true
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: 수준 and 주간 목표 (step 1 S6)

    /// 수준: the weekly list's five words, as segments, or a menu at accessibility text sizes, where
    /// the segments cannot hold them. A routine whose project rests (보류, 완료, or archived) is locked
    /// at 쉼, as a project locks the 카테고리 of what it holds: its own level is kept as stored until
    /// 프로젝트 없음 unlocks it.
    @ViewBuilder
    private var levelSection: some View {
        let locked = viewModel.levelIsLocked(draft)
        // A named row says 수준 itself, so the section has no header then.
        let namedRow = locked || dynamicTypeSize.isAccessibilitySize
        Section {
            if locked {
                lockedRow("수준", value: PlanningLevel.rest.koreanName, identifier: "routineEditor.level.locked")
            } else if dynamicTypeSize.isAccessibilitySize {
                Picker("수준", selection: $draft.level) { levelChoices }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("routineEditor.level")
            } else {
                Picker("수준", selection: $draft.level) { levelChoices }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("routineEditor.level")
            }
        } header: {
            if !namedRow {
                Text("수준")
            }
        } footer: {
            if locked {
                Text("프로젝트를 따라 쉬어요.")
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
        }
        .maruneListRowSurface()
    }

    private var levelChoices: some View {
        ForEach(PlanningLevel.allCases, id: \.self) { level in
            Text(level.koreanName).tag(level)
        }
    }

    /// 주간 목표: "주 N회" with its −|+ and, at 집중 or 유지, "최소 …" with its −|+ at the end of the
    /// same line, as the weekly list has them (박건, 2026-11-26: "주 n회, 최소 n회가 같은 줄에 있으면
    /// 좋겠긴한데"). At accessibility text sizes they are two rows, each control at the trailing edge.
    private var countsSection: some View {
        let showsMinimum = draft.showsMinimum && !viewModel.levelIsLocked(draft)
        return Section("주간 목표") {
            if dynamicTypeSize.isAccessibilitySize {
                countRow(targetText, color: MaruneVisualFoundation.text, stepper: targetStepper)
                if showsMinimum {
                    countRow(minimumText, color: MaruneVisualFoundation.secondary, stepper: minimumStepper)
                }
            } else {
                HStack(spacing: 8) {
                    countText(targetText, color: MaruneVisualFoundation.text)
                    targetStepper
                    Spacer(minLength: 8)
                    if showsMinimum {
                        countText(minimumText, color: MaruneVisualFoundation.secondary)
                        minimumStepper
                    }
                }
            }
        }
        .maruneListRowSurface()
    }

    private func countRow(_ text: String, color: Color, stepper: CompactStepper) -> some View {
        HStack(spacing: 8) {
            countText(text, color: color)
            Spacer(minLength: 8)
            stepper
        }
    }

    /// The count a −|+ holds, shown beside it. VoiceOver reads it as the control's value, once.
    private func countText(_ text: String, color: Color) -> some View {
        Text(text)
            .monospacedDigit()
            .foregroundStyle(color)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityHidden(true)
    }

    private var targetStepper: CompactStepper {
        let count = draft.targetOccurrencesPerWeek
        return CompactStepper(
            label: "주간 목표",
            value: count == 0 ? "없음" : "\(count)회",
            identifier: "routineEditor.target",
            canDecrement: count > 0,
            canIncrement: count < 7,
            decrement: { draft.targetOccurrencesPerWeek = count - 1 },
            increment: { draft.targetOccurrencesPerWeek = count + 1 }
        )
    }

    private var minimumText: String {
        draft.minimumOccurrences.map { "최소 \($0)회" } ?? "최소 없음"
    }

    private var minimumStepper: CompactStepper {
        let minimum = draft.minimumOccurrences ?? 0
        return CompactStepper(
            label: "최소 횟수",
            value: minimum > 0 ? "\(minimum)회" : "없음",
            identifier: "routineEditor.minimumCount",
            canDecrement: minimum > 0,
            canIncrement: minimum < draft.targetOccurrencesPerWeek,
            decrement: { draft.minimumOccurrences = minimum - 1 },
            increment: { draft.minimumOccurrences = minimum + 1 }
        )
    }

    /// A row that the routine's project decides, so nothing opens (the 분류 section's two, and 수준 since
    /// step 1 S6): the name at the leading edge, the value (after its tile, if it has one) in
    /// `secondary`, and the link mark where a menu has its ⌃⌄. VoiceOver reads it as its name and its
    /// value.
    private func lockedRow(
        _ name: String,
        value: String,
        tile: (symbolName: String?, colorHex: String?)? = nil,
        identifier: String
    ) -> some View {
        HStack(spacing: 10) {
            Text(name)
                .foregroundStyle(.primary)
            Spacer(minLength: 12)
            if let tile {
                LifeAreaIconTile(symbolName: tile.symbolName, colorHex: tile.colorHex, size: 26)
                    .accessibilityHidden(true)
            }
            Text(value)
                .foregroundStyle(.secondary)
            Image(systemName: "link")
                .font(.caption.weight(.semibold))
                .foregroundStyle(MaruneVisualFoundation.lavender)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value)
        .accessibilityIdentifier(identifier)
    }

    /// The 세부 카테고리 the routine is locked to while its project locks the 카테고리: the one the draft
    /// holds, which is the project's (`RoutineListViewModel.updateProjectSelection`), or 없음.
    private var lockedCategoryName: String {
        viewModel.categories(in: draft.lifeAreaID)
            .first { $0.id == draft.activityCategoryID }?.name ?? "없음"
    }

    /// The 카테고리 the routine is locked to while it belongs to a project that exists and has one
    /// (2026-11-21), as the row shows it: the project's, which the store saves. A project that is gone
    /// reads as 없음, and a project with no 카테고리 leaves the choices as they are.
    private var lockedArea: (name: String, symbolName: String?, colorHex: String?)? {
        guard let id = viewModel.lockedLifeAreaID(for: draft) else { return nil }
        if let area = viewModel.activeLifeAreas.first(where: { $0.id == id }) {
            return (area.name, area.symbolName, area.colorHex)
        }
        return (viewModel.project(draft.projectID)?.lifeAreaName ?? "", nil, nil)
    }

    private var projectSelection: Binding<UUID?> {
        Binding(
            get: { viewModel.project(draft.projectID) == nil ? nil : draft.projectID },
            set: { viewModel.updateProjectSelection($0, in: &draft) }
        )
    }

    private var lifeAreaSelection: Binding<UUID?> {
        Binding(
            get: { draft.lifeAreaID },
            set: { newValue in
                _ = viewModel.updateLifeAreaSelection(
                    newValue,
                    in: &draft
                )
            }
        )
    }

    private var targetText: String {
        draft.targetOccurrencesPerWeek == 0
            ? "주간 목표 없음"
            : "주 \(draft.targetOccurrencesPerWeek)회"
    }
}

/// 한 회: the length and its stepper, which goes a quarter hour at a time (step 1 S12), so the length
/// is picked in quarter hours and a stored one off them, such as 20, stays until it is stepped. There is
/// no field to type minutes in. VoiceOver reads the stepper as "한 회 시간" with the length as its value.
private struct RoutineDurationRow: View {
    let title: String
    let minutes: Int
    let identifier: String
    let step: (_ up: Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                Spacer()
                Text("\(minutes)")
                    .monospacedDigit()
                Text("분")
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
            Stepper(
                "\(title) 시간",
                onIncrement: minutes < 1_440 ? { step(true) } : nil,
                onDecrement: minutes > 0 ? { step(false) } : nil
            )
            .labelsHidden()
            .accessibilityValue("\(minutes)분")
            .accessibilityIdentifier(identifier)
        }
        .accessibilityElement(children: .contain)
    }
}
