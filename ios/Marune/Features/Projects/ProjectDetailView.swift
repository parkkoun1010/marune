import SwiftData
import SwiftUI

struct ProjectDetailView: View {
    let listViewModel: ProjectListViewModel
    @State private var viewModel: ProjectDetailViewModel
    @State private var editorRoute: ProjectDetailEditorRoute?
    @State private var deletionTarget: ProjectStep?
    @State private var showsReorder = false
    @State private var confirmsArchive = false
    @State private var detailWorkItemID: UUID?
    /// The name picked from the title while its save is on the way, so the title does not show the
    /// old name in the meantime. It is dropped when the save is done, which leaves the stored name.
    @State private var pendingTitle: String?
    /// The editors a linked routine or 보호 일정 item opens in (2026-11-21).
    @State private var routineViewModel: RoutineListViewModel
    @State private var lifeFrameModel: LifeFrameListModel
    @State private var editingRoutine: Routine?
    @State private var editingLifeFrame: LifeFrameEditDraft?
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight
    @Environment(\.dismiss) private var dismiss
    private let planningInteractionSession: PlanningInteractionSession?
    /// What a 할 일 opens its detail with (2026-11-22).
    private let planningOwner: PlanningPersistenceOwner
    private let workItemReader: StandaloneWorkItemManagementReader

    init(
        context: ModelContext,
        project: Project,
        listViewModel: ProjectListViewModel,
        planningOwner: PlanningPersistenceOwner,
        planningInteractionSession: PlanningInteractionSession? = nil
    ) {
        self.listViewModel = listViewModel
        self.planningInteractionSession = planningInteractionSession
        self.planningOwner = planningOwner
        workItemReader = StandaloneWorkItemManagementReader(container: context.container)
        _viewModel = State(
            initialValue: ProjectDetailViewModel(
                context: context,
                project: project,
                owner: planningOwner
            )
        )
        _routineViewModel = State(initialValue: RoutineListViewModel(context: context, owner: planningOwner))
        _lifeFrameModel = State(initialValue: LifeFrameListModel(owner: planningOwner))
    }

    /// The app's clock and calendar when the detail is opened from 관리, as the list has them, so
    /// the dates here and the list's agree.
    private var now: Date { planningInteractionSession?.now() ?? Date() }
    private var calendar: Calendar { planningInteractionSession?.calendar ?? .current }

    /// Saves one in-place change as the editor would and reads the project again. A failed save has
    /// shown its alert through the project list's model, and the screen reads what is stored.
    private func commit(_ change: ProjectInPlaceEdit) async -> Bool {
        let saved = await listViewModel.edit(viewModel.project, change)
        viewModel.refresh()
        return saved
    }

    private var titleBinding: Binding<String> {
        Binding(
            get: { pendingTitle ?? viewModel.project.title },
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

    var body: some View {
        @Bindable var viewModel = viewModel

        List {
            ProjectSummarySection(
                project: viewModel.project,
                listViewModel: listViewModel,
                now: now,
                calendar: calendar,
                commit: commit
            )

            // 메모 is always shown, 없음 when empty, with a pencil. The stored 기대 결과 and 완료 기준
            // are not shown (2026-11-21), and every save keeps them.
            ProjectNotesSection(text: viewModel.project.notes) {
                editorRoute = .notes
            }

            Section("할 일") {
                if viewModel.steps.isEmpty {
                    Text("아직 할 일이 없어요.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(viewModel.steps, id: \.id) { step in
                        ProjectStepRow(
                            step: step,
                            presentation: ProjectItemPresentation(
                                item: step,
                                now: now,
                                calendar: calendar
                            ),
                            onOpen: {
                                if planningInteractionSession == nil {
                                    editorRoute = .step(step)
                                } else {
                                    detailWorkItemID = step.id
                                }
                            },
                            onEdit: { editorRoute = .step(step) },
                            onStatusChange: { status in
                                Task { @MainActor in
                                    _ = await viewModel.setStepStatus(step, to: status)
                                    listViewModel.refresh()
                                }
                            },
                            onDelete: { deletionTarget = step }
                        )
                    }
                }
            }
            .maruneListRowSurface()

            // What belongs to the project besides its 할 일 and 일정 (2026-11-21). A row opens the
            // item's own editor.
            if !viewModel.routines.isEmpty {
                Section("루틴") {
                    ForEach(viewModel.routines, id: \.id) { routine in
                        Button {
                            routineViewModel.refresh()
                            editingRoutine = routine
                        } label: {
                            ProjectLinkedItemRow(
                                title: routine.title,
                                detail: ProjectLinkedItemRow.routineDetail(routine)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("projectDetail.routine.\(routine.id.uuidString)")
                    }
                }
                .maruneListRowSurface()
            }

            if !viewModel.lifeFrameRows.isEmpty {
                Section("보호 일정") {
                    ForEach(viewModel.lifeFrameRows) { row in
                        Button {
                            if let value = viewModel.lifeFrames.first(where: { $0.id == row.id }) {
                                editingLifeFrame = LifeFrameEditDraft(value)
                            }
                        } label: {
                            ProjectLinkedItemRow(title: row.title, detail: row.detail)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("projectDetail.lifeFrame.\(row.id.uuidString)")
                    }
                }
                .maruneListRowSurface()
            }
        }
        .maruneListCanvas()
        // The sections at its end scroll above the bottom bar, as 관리 › 프로젝트's groups do.
        .contentMargins(.bottom, bottomChromeHeight, for: .scrollContent)
        // A tap on the title offers 이름 바꾸기, which edits the name there.
        .navigationTitle(titleBinding)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarTitleMenu {
            RenameButton().labelStyle(ProjectRenameLabelStyle())
        }
        .refreshable {
            viewModel.refresh()
            listViewModel.refresh()
        }
        .task { await lifeFrameModel.load() }
        .sheet(item: $editingRoutine, onDismiss: { viewModel.refresh() }) { routine in
            RoutineEditorView(viewModel: routineViewModel, routine: routine)
        }
        .sheet(item: $editingLifeFrame, onDismiss: {
            viewModel.refresh()
            Task { await lifeFrameModel.load() }
        }) { draft in
            LifeFrameEditorView(draft: draft, model: lifeFrameModel)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    editorRoute = .createStep
                } label: {
                    Label("할 일 추가", systemImage: "plus")
                }
                .accessibilityIdentifier("projectDetail.addStep")

                Menu {
                    Button("프로젝트 편집", systemImage: "pencil") {
                        editorRoute = .project
                    }
                    Button("할 일 순서 변경", systemImage: "arrow.up.arrow.down") {
                        showsReorder = true
                    }
                    .disabled(viewModel.steps.count < 2)
                    Divider()
                    Button("프로젝트 보관", systemImage: "archivebox") {
                        confirmsArchive = true
                    }
                } label: {
                    Label("프로젝트 작업", systemImage: "ellipsis.circle")
                }
                .accessibilityIdentifier("projectDetail.actions")
            }
        }
        .sheet(item: $editorRoute) { route in
            switch route {
            case .project:
                ProjectEditorView(
                    viewModel: listViewModel,
                    project: viewModel.project,
                    onSaved: { viewModel.refresh() }
                )
            case .createStep:
                ProjectStepEditorView(
                    viewModel: viewModel,
                    step: nil,
                    planningSession: planningInteractionSession
                )
            case .step(let step):
                ProjectStepEditorView(
                    viewModel: viewModel,
                    step: step,
                    planningSession: planningInteractionSession
                )
            case .notes:
                ProjectTextEditSheet(
                    title: "메모",
                    text: viewModel.project.notes ?? ""
                ) { text in
                    _ = await commit(.notes(text))
                }
            }
        }
        .navigationDestination(item: $detailWorkItemID) { workItemID in
            if let planningInteractionSession {
                WorkItemDetailView(
                    reader: workItemReader,
                    owner: planningOwner,
                    workItemID: workItemID,
                    planningSession: planningInteractionSession,
                    onProposalReady: {}
                )
            }
        }
        .sheet(isPresented: $showsReorder) {
            ProjectStepReorderView(viewModel: viewModel)
        }
        .confirmationDialog(
            "‘\(viewModel.project.title)’ 프로젝트를 보관할까요?",
            isPresented: $confirmsArchive,
            titleVisibility: .visible
        ) {
            Button("보관하기") {
                Task { @MainActor in
                    if await listViewModel.archiveProject(viewModel.project) {
                        dismiss()
                    }
                }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("할 일은 삭제되지 않아요. 프로젝트 보관함에서 다시 복원할 수 있어요.")
        }
        .confirmationDialog(
            deletionTarget.map { "‘\($0.title)’ 할 일을 삭제할까요?" } ?? "할 일을 삭제할까요?",
            isPresented: Binding(
                get: { deletionTarget != nil },
                set: { if !$0 { deletionTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("할 일 삭제", role: .destructive) {
                if let deletionTarget {
                    Task { @MainActor in
                        _ = await viewModel.permanentlyDeleteStep(deletionTarget)
                        listViewModel.refresh()
                    }
                }
                deletionTarget = nil
            }
            Button("취소", role: .cancel) { deletionTarget = nil }
        } message: {
            Text("할 일은 보관함 없이 바로 삭제돼요. 되돌릴 수 없어요.")
        }
        .alert(
            "문제가 생겼어요",
            isPresented: Binding(
                get: {
                    viewModel.alert != nil || listViewModel.alert != nil || routineViewModel.alert != nil
                },
                set: {
                    if !$0 {
                        viewModel.clearAlert()
                        listViewModel.clearAlert()
                        routineViewModel.clearAlert()
                    }
                }
            )
        ) {
            Button("확인", role: .cancel) {
                viewModel.clearAlert()
                listViewModel.clearAlert()
                routineViewModel.clearAlert()
            }
        } message: {
            Text(viewModel.alert?.message ?? listViewModel.alert?.message ?? routineViewModel.alert?.message ?? "")
        }
    }
}

/// A routine or a 보호 일정 item of the project: its name and one line about it, opening its editor.
private struct ProjectLinkedItemRow: View {
    let title: String
    let detail: String

    /// "주 3회 · 한 회 30분", as 관리 › 루틴 says it.
    static func routineDetail(_ routine: Routine) -> String {
        let target = routine.targetOccurrencesPerWeek == 0
            ? "주간 목표 없음"
            : "주 \(routine.targetOccurrencesPerWeek)회"
        return "\(target) · \(routineDurationSummary(routine))"
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.marune(.headline))
                Text(detail)
                    .font(.marune(.caption))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.marune(.caption, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private enum ProjectDetailEditorRoute: Identifiable {
    case project
    case createStep
    case step(ProjectStep)
    case notes

    var id: String {
        switch self {
        case .project: "edit-project"
        case .createStep: "create-step"
        case .step(let step): "edit-step-\(step.id)"
        case .notes: "edit-notes"
        }
    }
}

private struct ProjectStepRow: View {
    let step: ProjectStep
    let presentation: ProjectItemPresentation
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onStatusChange: (WorkItemStatus) -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Menu {
                ForEach(WorkItemStage.allCases, id: \.self) { stage in
                    Button {
                        // 보류 on a 할 일 that already reads as 보류 keeps its status and writes nothing.
                        let status = stage.stored(replacing: step.status)
                        if status != step.status { onStatusChange(status) }
                    } label: {
                        if step.status.stage == stage {
                            Label(stage.koreanName, systemImage: "checkmark")
                        } else {
                            Text(stage.koreanName)
                        }
                    }
                }
            } label: {
                Image(systemName: step.status.systemImage)
                    .font(.marune(.title3))
                    .foregroundStyle(step.status == .completed ? .green : .secondary)
            }
            .accessibilityLabel("\(step.title) 상태")
            .accessibilityValue(step.status.koreanName)
            .accessibilityIdentifier("stepStatus.\(step.id.uuidString)")

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(step.title)
                            .font(.marune(.headline))
                        if step.isCritical {
                            Label("핵심 할 일", systemImage: "diamond.fill")
                                .labelStyle(.iconOnly)
                                .foregroundStyle(.orange)
                                .accessibilityLabel("핵심 할 일")
                        }
                    }
                    HStack(spacing: 10) {
                        Text(presentation.kindName)
                        if let timeText = presentation.timeText {
                            Text(timeText)
                        }
                        Text(presentation.statusText(for: step.status))
                        if let estimatedMinutes = step.estimatedMinutes {
                            Text("예상 \(estimatedMinutes)분")
                        }
                    }
                    .font(.marune(.caption))
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(step.title) \(presentation.kindName) 상세")
            .accessibilityValue(presentation.timeText ?? "")
            .accessibilityIdentifier("step.detail.\(step.id.uuidString)")

            Button(action: onEdit) {
                Image(systemName: "pencil")
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(step.title) 할 일 편집")
            .accessibilityIdentifier("step.\(step.id.uuidString)")
        }
        .padding(.vertical, 3)
        .swipeActions(edge: .trailing) {
            Button("삭제", systemImage: "trash", role: .destructive, action: onDelete)
        }
    }
}
