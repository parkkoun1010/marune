import SwiftUI

/// The detail that every task opens (2026-11-22): a task of 관리 › 할 일 or 관리 › 카테고리, and a
/// project's 할 일. Each row changes in place and saves as soon as it is picked, in the patterns of a
/// project's detail: a row's name is fixed text and only its value is the control, and the stage,
/// the project, the 카테고리, the 마감, the 예상 시간, the 핵심 할 일, the 메모, and the name (from
/// the title) are all changed here. A task in a project shows the project's 카테고리 and 세부 카테고리
/// as locked rows, since they are its project's. Every change goes through the store path that owns
/// it (`WorkItemDetailWriter`), against the version the detail was read at.
struct WorkItemDetailView: View {
    let reader: StandaloneWorkItemManagementReader
    let owner: PlanningPersistenceOwner
    let workItemID: UUID
    let planningSession: PlanningInteractionSession
    let onProposalReady: @MainActor () -> Void

    @State private var detail: StandaloneWorkItemManagementReader.Detail?
    @State private var showsRequest = false
    @State private var showsDeadlinePicker = false
    @State private var route: Route?
    @State private var confirmsDelete = false
    @State private var alertMessage: String?
    /// The name picked from the title, and the day picked on the calendar, while their saves are on
    /// the way, so the title and the calendar do not jump back to the stored values in the
    /// meantime. Each is dropped when its save is done, which leaves what is stored.
    @State private var pendingTitle: String?
    @State private var pendingDay: Date?
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dismiss) private var dismiss
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight

    private enum Route: Identifiable {
        case notes
        case editor

        var id: String {
            switch self {
            case .notes: "notes"
            case .editor: "editor"
            }
        }
    }

    private var calendar: Calendar { planningSession.calendar }
    private var writer: WorkItemDetailWriter { WorkItemDetailWriter(owner: owner, calendar: calendar) }

    var body: some View {
        List {
            if let detail {
                summary(detail)
                ProjectNotesSection(text: detail.notes, identifier: "workItemDetail.notes.edit") {
                    route = .notes
                }
                if !detail.futureBlocks.isEmpty {
                    Section("이미 잡힌 시간") {
                        ForEach(detail.futureBlocks) { block in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(block.title)
                                Text(block.plannedStart.formatted(date: .abbreviated, time: .shortened))
                                    .font(.marune(.caption))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .maruneListRowSurface()
                }
                findingTime(detail)
            } else {
                ContentUnavailableView("할 일을 찾지 못했어요", systemImage: "questionmark.folder")
                    .listRowBackground(Color.clear)
            }
        }
        .maruneListCanvas()
        // The sections at its end scroll above the bottom bar, as a project's detail's do.
        .contentMargins(.bottom, bottomChromeHeight, for: .scrollContent)
        // A tap on the title offers 이름 바꾸기, which edits the name there.
        .navigationTitle(titleBinding)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarTitleMenu {
            RenameButton().labelStyle(ProjectRenameLabelStyle())
        }
        .toolbar {
            if detail != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("할 일 편집", systemImage: "pencil") { route = .editor }
                            .accessibilityIdentifier("workItemDetail.edit")
                        Divider()
                        Button("할 일 삭제", systemImage: "trash", role: .destructive) {
                            confirmsDelete = true
                        }
                        .accessibilityIdentifier("workItemDetail.delete")
                    } label: {
                        Label("할 일 작업", systemImage: "ellipsis.circle")
                    }
                    .accessibilityIdentifier("workItemDetail.actions")
                }
            }
        }
        .sheet(item: $route) { route in
            switch route {
            case .notes:
                ProjectTextEditSheet(title: "메모", text: detail?.notes ?? "") { text in
                    _ = await commit(.notes(text))
                }
            case .editor:
                if let detail {
                    WorkItemEditorSheet(detail: detail) { values in
                        await saveEditor(values)
                    }
                }
            }
        }
        .navigationDestination(isPresented: $showsRequest) {
            PlanningInteractionRequestView(
                session: planningSession,
                onProposalReady: {
                    showsRequest = false
                    onProposalReady()
                }
            )
        }
        .onChange(of: showsRequest) { _, isShown in
            // What the request applied is on the detail when it comes back.
            if !isShown { reload() }
        }
        .confirmationDialog(
            detail.map { "‘\($0.title)’ 할 일을 삭제할까요?" } ?? "할 일을 삭제할까요?",
            isPresented: $confirmsDelete,
            titleVisibility: .visible
        ) {
            Button("할 일 삭제", role: .destructive) {
                Task { @MainActor in await delete() }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("할 일은 보관함 없이 바로 삭제돼요. 되돌릴 수 없어요.")
        }
        .alert(
            "문제가 생겼어요",
            isPresented: Binding(
                get: { alertMessage != nil },
                set: { if !$0 { alertMessage = nil } }
            )
        ) {
            Button("확인", role: .cancel) { alertMessage = nil }
        } message: {
            Text(alertMessage ?? "")
        }
        .accessibilityIdentifier("workItemDetail.screen")
        .task { reload() }
    }

    // MARK: the rows

    /// The first group of the screen, with no title of its own.
    @ViewBuilder
    private func summary(_ detail: StandaloneWorkItemManagementReader.Detail) -> some View {
        let linked = detail.projectID != nil
        Section {
            statusRow(detail)
            if !detail.projectChoices.isEmpty || linked {
                projectRow(detail)
            }
            if linked {
                lockedRow(
                    "카테고리",
                    value: detail.lifeAreaName,
                    tile: detail.lifeArea,
                    identifier: "workItemDetail.lifeArea.locked"
                )
            } else {
                lifeAreaRow(detail)
            }
            if linked {
                if let name = detail.activityCategoryName {
                    lockedRow(
                        "세부 카테고리",
                        value: detail.activityCategoryIsArchived ? "\(name) · 보관됨" : name,
                        tile: nil,
                        identifier: "workItemDetail.category.locked"
                    )
                }
            } else if !detail.activityCategoryChoices.isEmpty || detail.activityCategoryID != nil {
                activityCategoryRow(detail)
            }
            deadlineRow(detail)
            if showsDeadlinePicker {
                deadlinePicker(detail)
            }
            estimateRow(detail)
            Toggle("핵심 할 일", isOn: Binding(
                get: { detail.isCritical },
                set: { isCritical in Task { @MainActor in _ = await commit(.isCritical(isCritical)) } }
            ))
            .accessibilityIdentifier("workItemDetail.critical")
            if let completedAt = detail.completedAt {
                LabeledContent(
                    "끝낸 때",
                    value: ReflectDateText.dateTime(
                        completedAt,
                        calendar: calendar,
                        referenceYear: calendar.component(.year, from: planningSession.now())
                    )
                )
                .accessibilityIdentifier("workItemDetail.completedAt")
            }
        } footer: {
            if linked {
                // The note of the locked rows is `secondary` caption, as it is under the locked 카테고리
                // of the + forms; a footer left unstyled is drawn in the text color at the body size.
                Text(detail.activityCategoryName == nil
                    ? "프로젝트의 카테고리를 따라요."
                    : "프로젝트의 카테고리와 세부 카테고리를 따라요.")
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
        }
        .maruneListRowSurface()
    }

    /// 상태: the four stages as plain words. The row shows the word of the stage that the task is at
    /// and no glyph before it (2026-11-23), as 분류 shows its word alone; 완료 is `success`.
    private func statusRow(_ detail: StandaloneWorkItemManagementReader.Detail) -> some View {
        let stage = detail.status.stage
        return ProjectMenuRow(
            title: "상태",
            spokenValue: stage.koreanName,
            identifier: "workItemDetail.status"
        ) {
            Text(stage.koreanName)
                .foregroundStyle(stage == .completed ? MaruneVisualFoundation.success : Color.secondary)
        } items: {
            Picker("상태", selection: Binding(
                get: { stage },
                set: { stage in Task { @MainActor in _ = await commit(.stage(stage)) } }
            )) {
                ForEach(WorkItemStage.allCases, id: \.self) { stage in
                    Text(stage.koreanName).tag(stage)
                }
            }
        }
    }

    /// 프로젝트: 없음, then the projects the routine and 보호 일정 pickers list.
    private func projectRow(_ detail: StandaloneWorkItemManagementReader.Detail) -> some View {
        ProjectMenuRow(
            title: "프로젝트",
            spokenValue: detail.projectTitle ?? "없음",
            identifier: "workItemDetail.project"
        ) {
            Text(detail.projectTitle ?? "없음")
        } items: {
            Picker("프로젝트", selection: Binding<UUID?>(
                get: { detail.projectID },
                set: { id in Task { @MainActor in _ = await commit(.project(id)) } }
            )) {
                Text("없음").tag(UUID?.none)
                ForEach(detail.projectChoices) { project in
                    Text(project.pickerTitle).tag(Optional(project.id))
                }
            }
        }
    }

    /// 카테고리 of a task with no project: each 카테고리 with its tile, as the project detail's menu
    /// draws it. The change is the task's and its blocks'.
    private func lifeAreaRow(_ detail: StandaloneWorkItemManagementReader.Detail) -> some View {
        ProjectMenuRow(
            title: "카테고리",
            spokenValue: detail.lifeAreaName,
            identifier: "workItemDetail.lifeArea"
        ) {
            HStack(spacing: 6) {
                if let current = detail.lifeArea {
                    LifeAreaIconTile(symbolName: current.symbolName ?? "circle", color: current.color, size: 20)
                        .accessibilityHidden(true)
                }
                Text(detail.lifeAreaName)
            }
        } items: {
            Picker("카테고리", selection: Binding<UUID?>(
                get: { detail.lifeAreaID },
                set: { id in
                    if let id { Task { @MainActor in _ = await commit(.lifeArea(id)) } }
                }
            )) {
                ForEach(detail.lifeAreaChoices) { choice in
                    Label {
                        Text(choice.name)
                    } icon: {
                        LifeAreaIconTile.menuImage(
                            symbolName: choice.symbolName,
                            color: choice.color,
                            scale: displayScale
                        )
                    }
                    .tag(Optional(choice.id))
                }
            }
        }
    }

    /// 세부 카테고리 of a task with no project: 없음 and the active ones of its 카테고리. Every
    /// block of the task takes the one picked.
    private func activityCategoryRow(_ detail: StandaloneWorkItemManagementReader.Detail) -> some View {
        let value: String = {
            guard let name = detail.activityCategoryName else { return "없음" }
            return detail.activityCategoryIsArchived ? "\(name) · 보관됨" : name
        }()
        return ProjectMenuRow(
            title: "세부 카테고리",
            spokenValue: value,
            identifier: "workItemDetail.category"
        ) {
            Text(value)
        } items: {
            Picker("세부 카테고리", selection: Binding<UUID?>(
                get: { detail.activityCategoryID },
                set: { id in Task { @MainActor in _ = await commit(.activityCategory(id)) } }
            )) {
                Text("없음").tag(UUID?.none)
                ForEach(detail.activityCategoryChoices) { choice in
                    Text(choice.name).tag(Optional(choice.id))
                }
            }
        }
    }

    /// A row of a task in a project that is not its own to change: its project's. The name is fixed
    /// text, the value follows it with a link mark in place of the menu's, and nothing opens.
    private func lockedRow(
        _ name: String,
        value: String,
        tile: StandaloneWorkItemManagementReader.LifeAreaChoice?,
        identifier: String
    ) -> some View {
        HStack(spacing: 8) {
            Text(name)
                .foregroundStyle(.primary)
            Spacer(minLength: 12)
            if let tile {
                LifeAreaIconTile(symbolName: tile.symbolName ?? "circle", color: tile.color, size: 20)
                    .accessibilityHidden(true)
            }
            Text(value)
                .foregroundStyle(.secondary)
            Image(systemName: "link")
                .font(.caption.weight(.semibold))
                .foregroundStyle(MaruneVisualFoundation.lavender)
                .accessibilityHidden(true)
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(value)
        .accessibilityIdentifier(identifier)
    }

    // MARK: 마감

    /// A tap on the row opens or closes a calendar below it, and opening writes nothing. A day picked
    /// in the calendar is saved at once. With no deadline the row reads 없음 and the calendar shows
    /// today as a draft, until a day is picked or 오늘로 정하기 is tapped, as in a project's detail.
    private func deadlineRow(_ detail: StandaloneWorkItemManagementReader.Detail) -> some View {
        let text = deadlineText(detail.deadline)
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
            .accessibilityIdentifier("workItemDetail.deadline")
        }
    }

    /// "12월 15일" for a date-only deadline, "12월 15일 14:00" for one with a time, and 없음.
    private func deadlineText(_ deadline: WorkItemDeadline) -> String {
        ReflectDateText.deadline(
            deadline,
            calendar: calendar,
            referenceYear: calendar.component(.year, from: planningSession.now())
        ) ?? "없음"
    }

    @ViewBuilder
    private func deadlinePicker(_ detail: StandaloneWorkItemManagementReader.Detail) -> some View {
        DatePicker(
            "마감일",
            selection: Binding(
                get: {
                    pendingDay
                        ?? WorkItemDeadlineEditing.selectedDay(of: detail.deadline, calendar: calendar)
                        ?? planningSession.now()
                },
                set: { day in
                    pendingDay = day
                    Task { @MainActor in
                        _ = await commit(.deadlineDay(day))
                        pendingDay = nil
                    }
                }
            ),
            displayedComponents: .date
        )
        .datePickerStyle(.graphical)
        // The months are named in Korean, and the days are those of the app's calendar.
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .accessibilityIdentifier("workItemDetail.deadline.picker")
        if detail.deadline.kind == .none {
            // A tap on the day that is already selected changes nothing in the picker, so today is
            // set from here, and the calendar closes, as 마감 없애기 closes it.
            Button("오늘로 정하기", systemImage: "calendar.badge.plus") {
                Task { @MainActor in
                    if await commit(.deadlineDay(planningSession.now())) {
                        withAnimation { showsDeadlinePicker = false }
                    }
                }
            }
            .accessibilityIdentifier("workItemDetail.deadline.today")
        } else {
            Button("마감 없애기", systemImage: "calendar.badge.minus") {
                pendingDay = nil
                Task { @MainActor in
                    if await commit(.deadlineDay(nil)) {
                        withAnimation { showsDeadlinePicker = false }
                    }
                }
            }
            .accessibilityIdentifier("workItemDetail.deadline.remove")
        }
    }

    // MARK: 예상 시간

    private func estimateRow(_ detail: StandaloneWorkItemManagementReader.Detail) -> some View {
        let text = WorkItemEstimateChoices.text(detail.estimatedMinutes)
        return ProjectMenuRow(
            title: "예상 시간",
            spokenValue: text,
            identifier: "workItemDetail.estimate"
        ) {
            Text(text)
        } items: {
            Picker("예상 시간", selection: Binding<Int?>(
                get: { detail.estimatedMinutes },
                set: { minutes in Task { @MainActor in _ = await commit(.estimatedMinutes(minutes)) } }
            )) {
                Text("없음").tag(Int?.none)
                ForEach(WorkItemEstimateChoices.lengths(including: detail.estimatedMinutes), id: \.self) { minutes in
                    Text("\(minutes)분").tag(Optional(minutes))
                }
            }
        }
    }

    // MARK: 시간 잡기

    /// 시간 잡기 for a task that is still to be done. A task on hold says why it has none, in the words
    /// of the refusal, and a finished task has none.
    @ViewBuilder
    private func findingTime(_ detail: StandaloneWorkItemManagementReader.Detail) -> some View {
        let stage = detail.status.stage
        if detail.offersFindingTime {
            Section {
                Button("시간 잡기", systemImage: "calendar.badge.clock") {
                    planningSession.begin(target: detail.planningTarget)
                    showsRequest = true
                }
                .accessibilityIdentifier("workItemDetail.findTime")
            }
            .maruneListRowSurface()
        } else if stage == .onHold {
            Section {
                Text(WorkItemStage.onHoldFindingTimeMessage)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("workItemDetail.onHold")
            }
            .maruneListRowSurface()
        }
    }

    // MARK: writes

    private var titleBinding: Binding<String> {
        Binding(
            get: { pendingTitle ?? detail?.title ?? "할 일" },
            set: { name in
                // SwiftUI sets the name twice when the rename is done, so the one on the way is
                // not saved again.
                guard name != pendingTitle else { return }
                pendingTitle = name
                Task { @MainActor in
                    _ = await commit(.title(name))
                    pendingTitle = nil
                }
            }
        )
    }

    /// Makes one change on the task as the detail last read it, and reads it again. A failed change
    /// shows its alert, and the rows read what is stored.
    private func commit(_ edit: WorkItemInPlaceEdit) async -> Bool {
        guard let detail else { return false }
        do {
            try await writer.apply(edit, to: detail, id: workItemID, at: planningSession.now())
            reload()
            return true
        } catch {
            alertMessage = Self.message(for: error, edit: edit)
            reload()
            return false
        }
    }

    private func saveEditor(_ values: WorkItemEditorValues) async -> Bool {
        guard let detail else { return false }
        do {
            try await writer.saveEditor(values, over: detail, id: workItemID, at: planningSession.now())
            reload()
            return true
        } catch {
            alertMessage = Self.message(for: error, edit: nil)
            reload()
            return false
        }
    }

    private func delete() async {
        guard let detail else { return }
        do {
            try await writer.delete(detail, id: workItemID, at: planningSession.now())
            dismiss()
        } catch {
            alertMessage = Self.message(for: error, edit: nil)
            reload()
        }
    }

    private func reload() {
        detail = try? reader.detail(for: workItemID, now: planningSession.now())
    }

    private static func message(for error: Error, edit: WorkItemInPlaceEdit?) -> String {
        guard let error = error as? DomainValidationError else {
            return DomainErrorPresentation.genericSaveFailure
        }
        if case .cannotAssignWorkItemToArchivedLifeArea = error {
            if case .lifeArea = edit {
                return "보관된 카테고리로는 옮길 수 없어요. 다른 카테고리를 골라 주세요."
            }
            return "보관된 카테고리에는 할 일을 다시 열 수 없어요. 카테고리를 먼저 복원해 주세요."
        }
        return DomainErrorPresentation.message(for: error)
    }
}

/// The full editor of a task, which the ⋯ of its detail opens: its name, 메모, 예상 시간, and 핵심 할 일
/// in one save, with 취소 and 저장. It closes after the save, whether the save worked or not; a failed
/// save shows its alert on the detail and leaves what is stored.
private struct WorkItemEditorSheet: View {
    let onSave: @MainActor (WorkItemEditorValues) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var notes: String
    @State private var estimatedMinutes: Int?
    @State private var isCritical: Bool
    @State private var isSaving = false

    init(
        detail: StandaloneWorkItemManagementReader.Detail,
        onSave: @escaping @MainActor (WorkItemEditorValues) async -> Bool
    ) {
        self.onSave = onSave
        _title = State(initialValue: detail.title)
        _notes = State(initialValue: detail.notes ?? "")
        _estimatedMinutes = State(initialValue: detail.estimatedMinutes)
        _isCritical = State(initialValue: detail.isCritical)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("할 일 정보") {
                    TextField("할 일 제목", text: $title)
                        .accessibilityIdentifier("workItemEditor.title")
                    TextField("메모", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityIdentifier("workItemEditor.notes")
                    TextField("예상 시간(분)", value: $estimatedMinutes, format: .number)
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("workItemEditor.estimatedMinutes")
                    Toggle("핵심 할 일", isOn: $isCritical)
                        .accessibilityIdentifier("workItemEditor.critical")
                }
                .maruneListRowSurface()
            }
            .maruneListCanvas()
            .navigationTitle("할 일 편집")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                        .disabled(isSaving)
                        .accessibilityIdentifier("workItemEditor.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        guard !isSaving else { return }
                        isSaving = true
                        Task { @MainActor in
                            _ = await onSave(WorkItemEditorValues(
                                title: title,
                                notes: notes,
                                // No length, or one that is not above 0, is no estimate.
                                estimatedMinutes: estimatedMinutes.flatMap { $0 > 0 ? $0 : nil },
                                isCritical: isCritical
                            ))
                            dismiss()
                        }
                    }
                    .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("workItemEditor.save")
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
        .preferredColorScheme(.dark)
    }
}
