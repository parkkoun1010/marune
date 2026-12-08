import SwiftUI

// What a project's detail changes in place (2026-11-21): the summary's choices save as soon as they
// are picked, and 메모 has a pencil that opens a small sheet. Every change is a `ProjectInPlaceEdit`,
// which `ProjectListViewModel.edit` saves as the editor would. The stored 기대 결과 and 완료 기준 are
// not shown here or in the editor, and every save keeps them.

/// The label of 이름 바꾸기 in the title's menu. `RenameButton` is the one that starts the title's own
/// editing, and it says "Rename" because the app has no Korean localization, so this style gives it
/// a Korean name. The menu shows the name only, as it does for the status menus.
struct ProjectRenameLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Text("이름 바꾸기")
    }
}

/// The control of a summary row: only the value and its ⌃⌄ or ⌄ mark are drawn. The row's name is
/// fixed text under the control, so a copy of it is laid out here, invisible, to keep a long value from
/// running under the name and to make a tap on the name reach the control. A changed value fades in
/// and out on its own, and nothing else on the row moves.
struct ProjectRowValue<Value: View>: View {
    let name: String
    /// What the value says. A change of it is what fades.
    let valueKey: String
    let mark: String
    @ViewBuilder let value: () -> Value

    var body: some View {
        HStack(spacing: 8) {
            Text(name)
                .hidden()
            Spacer(minLength: 12)
            ZStack {
                value()
                    .id(valueKey)
                    .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.2), value: valueKey)
            .foregroundStyle(.secondary)
            Image(systemName: mark)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}

/// A row of the summary: its name is plain text that is never part of the control, so it does not fade,
/// morph, or dim when the menu opens or closes, when a choice is made, or when the row is tapped. The
/// control spans the whole row over it. VoiceOver reads the control alone, as its name and then its
/// value ("분류, 집중").
struct ProjectSummaryRow<Control: View>: View {
    let name: String
    @ViewBuilder let control: () -> Control

    var body: some View {
        ZStack(alignment: .leading) {
            Text(name)
                .foregroundStyle(.primary)
                .accessibilityHidden(true)
            control()
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }
}

/// A summary row whose control is a menu, as the status row of a task's detail is.
struct ProjectMenuRow<Value: View, Items: View>: View {
    let title: String
    let spokenValue: String
    let identifier: String
    @ViewBuilder let value: () -> Value
    @ViewBuilder let items: () -> Items

    var body: some View {
        ProjectSummaryRow(name: title) {
            Menu {
                items()
            } label: {
                ProjectRowValue(
                    name: title,
                    valueKey: spokenValue,
                    mark: "chevron.up.chevron.down",
                    value: value
                )
            }
            .accessibilityLabel(title)
            .accessibilityValue(spokenValue)
            .accessibilityIdentifier(identifier)
        }
    }
}

/// 프로젝트 요약: 카테고리, 세부 카테고리, 분류, and 마감. A choice is saved when it is picked, with no
/// 저장 button. `commit` saves it and says whether it was saved; a failed save has shown its alert, and
/// the rows read the project as it is stored.
struct ProjectSummarySection: View {
    let project: Project
    let listViewModel: ProjectListViewModel
    let now: Date
    let calendar: Calendar
    let commit: @MainActor (ProjectInPlaceEdit) async -> Bool

    @Environment(\.displayScale) private var displayScale
    @State private var showsDeadlinePicker = false
    /// The day picked while its save is on the way, so the picker does not jump back to the stored
    /// day in the meantime. It is dropped when the save is done, which leaves the stored day.
    @State private var pendingDeadline: Date?

    var body: some View {
        // The rows are the first group of the screen, with no title of their own.
        Section {
            lifeAreaRow
            let activityMenu = ProjectActivityCategoryMenu(
                project: project,
                activeChoices: listViewModel.categories(in: project.lifeArea?.id)
            )
            if activityMenu.isShown {
                activityCategoryRow(activityMenu)
            }
            classificationRow
            deadlineRow
            if showsDeadlinePicker {
                DatePicker(
                    "마감일",
                    selection: deadlineSelection,
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                // The months are named in Korean, as in the editor's picker.
                .environment(\.locale, Locale(identifier: "ko_KR"))
                .accessibilityIdentifier("projectDetail.deadline.picker")
                if project.deadline == nil {
                    // The calendar shows today as a draft, and a tap on the day that is already selected
                    // changes nothing, so today is set from here. It saves the day the picker would
                    // save and closes the calendar, as 마감 없애기 does, so a quick second tap cannot
                    // land on 마감 없애기.
                    Button("오늘로 정하기", systemImage: "calendar.badge.plus") {
                        Task { @MainActor in
                            if await commit(.deadline(now)) {
                                withAnimation { showsDeadlinePicker = false }
                            }
                        }
                    }
                    .accessibilityIdentifier("projectDetail.deadline.today")
                } else {
                    Button("마감 없애기", systemImage: "calendar.badge.minus") {
                        pendingDeadline = nil
                        Task { @MainActor in
                            if await commit(.deadline(nil)) {
                                withAnimation { showsDeadlinePicker = false }
                            }
                        }
                    }
                    .accessibilityIdentifier("projectDetail.deadline.remove")
                }
            }
        }
        .maruneListRowSurface()
    }

    // MARK: 카테고리

    private var lifeAreaRow: some View {
        let current = project.lifeArea
        return ProjectMenuRow(
            title: "카테고리",
            spokenValue: current?.name ?? "미지정",
            identifier: "projectDetail.lifeArea"
        ) {
            HStack(spacing: 6) {
                if let current {
                    LifeAreaIconTile(symbolName: current.symbolName, colorHex: current.colorHex, size: 20)
                        .accessibilityHidden(true)
                }
                Text(current?.name ?? "미지정")
            }
        } items: {
            Picker("카테고리", selection: lifeAreaSelection) {
                ForEach(listViewModel.activeLifeAreas, id: \.id) { area in
                    Label {
                        Text(area.name)
                    } icon: {
                        LifeAreaIconTile.menuImage(
                            symbolName: area.symbolName,
                            color: area.colorHex.flatMap(LifeAreaColor.init(hex:)),
                            scale: displayScale
                        )
                    }
                    .tag(Optional(area.id))
                }
            }
        }
    }

    private var lifeAreaSelection: Binding<UUID?> {
        Binding(
            get: { project.lifeArea?.id },
            set: { id in
                guard let id else { return }
                Task { @MainActor in _ = await commit(.lifeArea(id)) }
            }
        )
    }

    // MARK: 세부 카테고리

    private func activityCategoryRow(_ menu: ProjectActivityCategoryMenu) -> some View {
        ProjectMenuRow(
            title: "세부 카테고리",
            spokenValue: menu.value,
            identifier: "projectDetail.activityCategory"
        ) {
            Text(menu.value)
        } items: {
            Picker("세부 카테고리", selection: activityCategorySelection) {
                Text("없음").tag(UUID?.none)
                ForEach(menu.choices) { choice in
                    Text(choice.title).tag(Optional(choice.id))
                }
            }
        }
    }

    private var activityCategorySelection: Binding<UUID?> {
        Binding(
            get: { project.activityCategory?.id },
            set: { id in Task { @MainActor in _ = await commit(.activityCategory(id)) } }
        )
    }

    // MARK: 분류

    /// The project's level since step 1 S6: 반드시, 집중, 유지, 여유, 보류, and 완료, the weekly list's
    /// words with 보류 for 쉼 and 완료 apart.
    private var classificationRow: some View {
        let current = listViewModel.level(of: project)
        return ProjectMenuRow(
            title: "분류",
            spokenValue: current.koreanName,
            identifier: "projectDetail.classification"
        ) {
            Text(current.koreanName)
        } items: {
            // The word alone, in the row and in the menu: no icon stands before a classification
            // (2026-11-21). With an icon on each item the 완료 item, whose icon was a check mark, was
            // marked selected in the accessibility tree even when it was not the current one.
            Picker("분류", selection: classificationSelection) {
                ForEach(ProjectLevel.allCases, id: \.self) { level in
                    Text(level.koreanName)
                        .tag(level)
                }
            }
        }
    }

    private var classificationSelection: Binding<ProjectLevel> {
        Binding(
            get: { listViewModel.level(of: project) },
            set: { level in
                Task { @MainActor in _ = await commit(.classification(level)) }
            }
        )
    }

    // MARK: 마감

    /// A tap on the row opens or closes a calendar below it, and opening writes nothing. A day picked in
    /// the calendar is saved at once. With no deadline the row reads 없음 and the calendar shows today as
    /// a draft, until a day is picked or 오늘로 정하기 is tapped. As in the other rows, the name is fixed
    /// text and only the value with its mark is the button.
    private var deadlineRow: some View {
        let text = project.deadline.map {
            ReflectDateText.date(
                $0,
                calendar: calendar,
                referenceYear: calendar.component(.year, from: now)
            )
        } ?? "없음"
        return ProjectSummaryRow(name: "마감") {
            Button {
                withAnimation { showsDeadlinePicker.toggle() }
            } label: {
                ProjectRowValue(
                    name: "마감",
                    valueKey: text,
                    mark: showsDeadlinePicker ? "chevron.up" : "chevron.down"
                ) {
                    Text(text)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("마감")
            .accessibilityValue(text)
            .accessibilityIdentifier("projectDetail.deadline")
        }
    }

    private var deadlineSelection: Binding<Date> {
        Binding(
            get: { pendingDeadline ?? project.deadline ?? now },
            set: { day in
                pendingDeadline = day
                Task { @MainActor in
                    _ = await commit(.deadline(day))
                    pendingDeadline = nil
                }
            }
        )
    }
}

/// 메모: its text, or 없음 in the quiet color, and the pencil that edits it. A task's detail uses it
/// with its own identifier.
struct ProjectNotesSection: View {
    let text: String?
    var identifier = "projectDetail.notes.edit"
    let onEdit: () -> Void

    var body: some View {
        Section("메모") {
            HStack(spacing: 8) {
                Text(text ?? "없음")
                    .foregroundStyle(text == nil ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // The pencil is a 44pt touch target; the row's insets are trimmed so it stays a
                // row of about the height of the others.
                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("메모 편집")
                .accessibilityIdentifier(identifier)
            }
            .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 4))
        }
        .maruneListRowSurface()
    }
}

/// The small sheet a pencil opens: one field, 취소 and 저장. It closes after the save, whether the
/// save worked or not; a failed save shows its alert on the detail and leaves the stored text.
struct ProjectTextEditSheet: View {
    let title: String
    let onSave: @MainActor (String) async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var isSaving = false
    @FocusState private var isFocused: Bool

    init(title: String, text: String, onSave: @escaping @MainActor (String) async -> Void) {
        self.title = title
        self.onSave = onSave
        _text = State(initialValue: text)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(title, text: $text, axis: .vertical)
                        .lineLimit(3...8)
                        .focused($isFocused)
                        .accessibilityIdentifier("projectTextEdit.field")
                }
                .maruneListRowSurface()
            }
            .maruneListCanvas()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                        .disabled(isSaving)
                        .accessibilityIdentifier("projectTextEdit.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        guard !isSaving else { return }
                        isSaving = true
                        Task { @MainActor in
                            await onSave(text)
                            dismiss()
                        }
                    }
                    .disabled(isSaving)
                    .accessibilityIdentifier("projectTextEdit.save")
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
        .presentationDetents([.medium])
        .preferredColorScheme(.dark)
        .onAppear { isFocused = true }
    }
}
