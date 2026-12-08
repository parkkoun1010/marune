import SwiftData
import SwiftUI

struct ProjectListView: View {
    private let context: ModelContext
    private let planningOwner: PlanningPersistenceOwner
    private let planningInteractionSession: PlanningInteractionSession?
    @State private var viewModel: ProjectListViewModel
    @State private var editorRoute: ProjectEditorRoute?
    @State private var archiveTarget: Project?
    @State private var showsReorder = false
    @State private var opensOnHold = false
    @State private var opensCompleted = false
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight

    init(
        context: ModelContext,
        planningOwner: PlanningPersistenceOwner,
        planningInteractionSession: PlanningInteractionSession? = nil
    ) {
        self.context = context
        self.planningOwner = planningOwner
        self.planningInteractionSession = planningInteractionSession
        _viewModel = State(initialValue: ProjectListViewModel(
            context: context,
            owner: planningOwner
        ))
    }

    var body: some View {
        @Bindable var viewModel = viewModel

        List {
            if viewModel.activeProjects.isEmpty {
                ContentUnavailableView(
                    "활성 프로젝트가 없어요",
                    systemImage: "target",
                    description: Text("프로젝트를 추가해 보세요.")
                )
                .listRowBackground(Color.clear)
            } else {
                // The list opens on until when: 집중 and 유지 together, the nearest deadline first.
                // 보류 and 완료 wait behind a tap.
                let inPlan = viewModel.weeklyPlanProjects(calendar: calendar)
                Section {
                    if inPlan.isEmpty {
                        Text("집중이나 유지 프로젝트가 없어요.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(inPlan, id: \.id) { project in
                        projectLink(project, showsDaysLeft: true)
                    }
                }
                .maruneListRowSurface()
                collapsedGroup(.onHold, isOpen: $opensOnHold)
                collapsedGroup(.completed, isOpen: $opensCompleted)
            }
        }
        .maruneListCanvas()
        // The groups of 보류 and 완료 end the list, so they must scroll up above the bottom bar.
        .contentMargins(.bottom, bottomChromeHeight, for: .scrollContent)
        .navigationTitle("프로젝트")
        .refreshable { viewModel.refresh() }
        .onAppear { viewModel.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink {
                    ProjectArchiveView(viewModel: viewModel)
                } label: {
                    Label("프로젝트 보관함", systemImage: "archivebox")
                }
                .accessibilityIdentifier("projectList.archive")
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showsReorder = true
                } label: {
                    Label("프로젝트 순서 변경", systemImage: "arrow.up.arrow.down")
                }
                .disabled(viewModel.activeProjects.isEmpty)
                .accessibilityIdentifier("projectList.reorder")
            }

            // The + stands apart from the item before it, as it does on every screen.
            ToolbarSpacer(.fixed, placement: .topBarTrailing)

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editorRoute = .create
                } label: {
                    Label("프로젝트 추가", systemImage: "plus")
                }
                .accessibilityIdentifier("projectList.add")
            }
        }
        .sheet(item: $editorRoute) { route in
            switch route {
            case .create:
                ProjectEditorView(viewModel: viewModel, project: nil)
            case .edit(let project):
                ProjectEditorView(viewModel: viewModel, project: project)
            }
        }
        .sheet(isPresented: $showsReorder) {
            ProjectReorderView(viewModel: viewModel)
        }
        .confirmationDialog(
            archiveTarget.map { "‘\($0.title)’ 프로젝트를 보관할까요?" } ?? "보관할까요?",
            isPresented: Binding(
                get: { archiveTarget != nil },
                set: { if !$0 { archiveTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("보관하기") {
                if let archiveTarget {
                    Task { @MainActor in
                        _ = await viewModel.archiveProject(archiveTarget)
                    }
                }
                archiveTarget = nil
            }
            Button("취소", role: .cancel) { archiveTarget = nil }
        } message: {
            Text("할 일은 삭제되지 않아요. 프로젝트 보관함에서 다시 복원할 수 있어요.")
        }
        .alert(
            "문제가 생겼어요",
            isPresented: Binding(
                get: { viewModel.alert != nil },
                set: { if !$0 { viewModel.clearAlert() } }
            )
        ) {
            Button("확인", role: .cancel) { viewModel.clearAlert() }
        } message: {
            Text(viewModel.alert?.message ?? "")
        }
    }
}

extension ProjectListView {
    /// The app's clock and calendar when the list is opened from 관리, so a fixture's frozen day
    /// is the list's today too.
    private var now: Date { planningInteractionSession?.now() ?? Date() }
    private var calendar: Calendar { planningInteractionSession?.calendar ?? .current }

    private func projectLink(_ project: Project, showsDaysLeft: Bool) -> some View {
        NavigationLink {
            ProjectDetailView(
                context: context,
                project: project,
                listViewModel: viewModel,
                planningOwner: planningOwner,
                planningInteractionSession: planningInteractionSession
            )
        } label: {
            ProjectRow(
                project: project,
                level: viewModel.level(of: project),
                now: now,
                calendar: calendar,
                showsDaysLeft: showsDaysLeft
            )
        }
        .accessibilityIdentifier("project.\(project.id.uuidString)")
        .swipeActions(edge: .trailing) {
            Button("보관", systemImage: "archivebox") {
                archiveTarget = project
            }
            .tint(.orange)
        }
    }

    /// 보류 or 완료: closed until it is tapped, and not shown at all while it has no project. A
    /// deadline here is the date alone, with no count of days left or past.
    @ViewBuilder
    private func collapsedGroup(
        _ classification: ProjectClassification,
        isOpen: Binding<Bool>
    ) -> some View {
        let projects = viewModel.projects(classifiedAs: classification)
        if !projects.isEmpty {
            Section {
                DisclosureGroup(isExpanded: isOpen) {
                    ForEach(projects, id: \.id) { project in
                        projectLink(project, showsDaysLeft: false)
                    }
                } label: {
                    // The word alone: no icon stands before a classification (2026-11-21).
                    Text("\(classification.koreanName) \(projects.count)개")
                }
                .accessibilityIdentifier(
                    classification == .onHold ? "projectList.group.onHold" : "projectList.group.completed"
                )
            }
            .maruneListRowSurface()
        }
    }
}

private enum ProjectEditorRoute: Identifiable {
    case create
    case edit(Project)

    var id: String {
        switch self {
        case .create: "create-project"
        case .edit(let project): "edit-project-\(project.id)"
        }
    }
}

private struct ProjectRow: View {
    let project: Project
    /// The level the row says (step 1 S6): 반드시, 집중, 유지, 여유, 보류, or 완료.
    let level: ProjectLevel
    let now: Date
    let calendar: Calendar
    let showsDaysLeft: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(project.title)
                    .font(.marune(.headline))
                Spacer()
                Text(level.koreanName)
                    .font(.marune(.caption))
                    .foregroundStyle(.secondary)
            }

            // Until when comes first: it is what this list is for.
            if let deadline = project.deadline {
                Label(
                    ProjectDeadlineText.text(
                        deadline: deadline,
                        now: now,
                        calendar: calendar,
                        showsDaysLeft: showsDaysLeft
                    ),
                    systemImage: "calendar"
                )
                .font(.marune(.subheadline))
            }

            HStack(spacing: 12) {
                Text(project.lifeArea?.name ?? "미지정")
                Label("할 일 \(completedStepCount)/\(stepCount)", systemImage: "checklist")
                if hasRemainingCriticalStep {
                    Label("핵심 할 일 남음", systemImage: "diamond.fill")
                }
            }
            .font(.marune(.caption))
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    private var stepCount: Int {
        ProjectRowTasks.tasks(of: project).count
    }

    private var completedStepCount: Int {
        ProjectRowTasks.tasks(of: project).count { $0.status == .completed }
    }

    private var hasRemainingCriticalStep: Bool {
        ProjectRowTasks.tasks(of: project).contains {
            $0.isCritical && $0.status.isRemaining
        }
    }
}

/// The 할 일 a project's row in 관리 › 프로젝트 counts: not an 일정 that + 일정 made (2026-11-23).
enum ProjectRowTasks {
    static func tasks(of project: Project) -> [WorkItem] {
        (project.steps ?? []).filter { !$0.isScheduleEntry }
    }
}
