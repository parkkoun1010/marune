import SwiftData
import SwiftUI

struct LifeStructureView: View {
    private let context: ModelContext
    private let planningOwner: PlanningPersistenceOwner
    private let operationalGate: OperationalRealityGate
    private let planningInteractionSession: PlanningInteractionSession?
    private let onProposalReady: @MainActor () -> Void
    @State private var viewModel: LifeStructureViewModel
    @State private var resolutionViewModel: LifeAreaResolutionViewModel
    /// What the project detail and the routine editor work on, as the project and routine lists do.
    @State private var projectListViewModel: ProjectListViewModel
    @State private var routineListViewModel: RoutineListViewModel
    @State private var editorRoute: EditorRoute?
    @State private var itemRoute: ItemRoute?
    @State private var archiveTarget: ArchiveTarget?
    @State private var showsReorder = false
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight

    init(
        context: ModelContext,
        planningOwner: PlanningPersistenceOwner,
        operationalGate: OperationalRealityGate,
        planningInteractionSession: PlanningInteractionSession? = nil,
        onProposalReady: @escaping @MainActor () -> Void = {}
    ) {
        self.context = context
        self.planningOwner = planningOwner
        self.operationalGate = operationalGate
        self.planningInteractionSession = planningInteractionSession
        self.onProposalReady = onProposalReady
        _viewModel = State(
            initialValue: LifeStructureViewModel(
                context: context,
                planningOwner: planningOwner,
                operationalGate: operationalGate
            )
        )
        _resolutionViewModel = State(
            initialValue: LifeAreaResolutionViewModel(owner: planningOwner)
        )
        _projectListViewModel = State(
            initialValue: ProjectListViewModel(context: context, owner: planningOwner)
        )
        _routineListViewModel = State(
            initialValue: RoutineListViewModel(context: context, owner: planningOwner)
        )
    }

    var body: some View {
        @Bindable var viewModel = viewModel

        List {
            if !viewModel.activeLifeAreas.isEmpty {
                Section {
                    Toggle("끝난 것도 보이기", isOn: $viewModel.showsFinished)
                        .accessibilityIdentifier("lifeStructure.showFinished")
                }
                .maruneListRowSurface()
            }
            if resolutionViewModel.unresolvedCount > 0 {
                Section {
                    NavigationLink {
                        LifeAreaResolutionView(viewModel: resolutionViewModel)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Label("카테고리를 정할 항목이 있어요", systemImage: "square.grid.2x2")
                                .font(.marune(.headline))
                            Text("현재 사용 중 \(resolutionViewModel.activeItems.count)개 · 보관됨 \(resolutionViewModel.archivedItems.count)개")
                                .font(.marune(.caption))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("lifeStructure.lifeAreaResolution")
                }
                .maruneListRowSurface()
            }
            if viewModel.activeLifeAreas.isEmpty,
               viewModel.activeCategories.isEmpty {
                ContentUnavailableView(
                    "카테고리가 없어요",
                    systemImage: "square.grid.2x2",
                    description: Text("카테고리나 세부 카테고리를 추가해 보세요.")
                )
                .listRowBackground(Color.clear)
            }

            ForEach(viewModel.activeLifeAreas, id: \.id) { lifeArea in
                let listing = viewModel.items(in: lifeArea)
                Section {
                    ForEach(listing.items) { row in
                        itemRow(row, isNested: false)
                    }
                    emptyState(listing.empty, in: lifeArea)
                    ForEach(viewModel.categories(in: lifeArea), id: \.id) { category in
                        CategoryRow(category: category) {
                            editorRoute = .editCategory(category)
                        } onArchive: {
                            archiveTarget = .category(category)
                        }
                        ForEach(listing.items(inCategory: category.id)) { row in
                            itemRow(row, isNested: true)
                        }
                    }
                } header: {
                    LifeAreaSectionHeader(
                        lifeArea: lifeArea,
                        categoryCount: viewModel.activeCategoryCount(in: lifeArea),
                        projectCount: listing.projectCount,
                        taskCount: listing.taskCount,
                        routineCount: listing.routineCount,
                        onEdit: { editorRoute = .editLifeArea(lifeArea) },
                        onAddCategory: { editorRoute = .createCategory(lifeArea) },
                        onArchive: { archiveTarget = .lifeArea(lifeArea) }
                    )
                }
                .maruneListRowSurface()
            }

            let unassigned = viewModel.categories(in: nil)
            if !unassigned.isEmpty {
                Section {
                    ForEach(unassigned, id: \.id) { category in
                        CategoryRow(category: category) {
                            editorRoute = .editCategory(category)
                        } onArchive: {
                            archiveTarget = .category(category)
                        }
                    }
                } header: {
                    Text("카테고리 없는 세부 카테고리")
                }
                .maruneListRowSurface()
            }
        }
        .maruneListCanvas()
        .contentMargins(.bottom, bottomChromeHeight, for: .scrollContent)
        .navigationTitle("카테고리")
        .refreshable {
            viewModel.refresh()
        }
        .onAppear {
            viewModel.refresh()
            projectListViewModel.refresh()
            routineListViewModel.refresh()
            Task { await resolutionViewModel.load() }
        }
        .navigationDestination(item: $itemRoute) { route in
            itemDestination(route)
        }
        .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showsReorder = true
                    } label: {
                        Label("순서 변경", systemImage: "arrow.up.arrow.down")
                    }
                    .accessibilityIdentifier("lifeStructure.reorder")
                }

                // The + stands apart from the item before it, as it does on every screen.
                ToolbarSpacer(.fixed, placement: .topBarTrailing)

                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            editorRoute = .createLifeArea
                        } label: {
                            Label("카테고리 추가", systemImage: "square.grid.2x2")
                        }
                        Button {
                            editorRoute = .createCategory(nil)
                        } label: {
                            Label("세부 카테고리 추가", systemImage: "tag")
                        }
                    } label: {
                        Label("추가", systemImage: "plus")
                    }
                    .accessibilityIdentifier("lifeStructure.add")
                }

                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        NavigationLink {
                            ProjectListView(
                                context: context,
                                planningOwner: planningOwner,
                                planningInteractionSession: planningInteractionSession
                            )
                        } label: {
                            Label("프로젝트 관리", systemImage: "target")
                        }
                        .accessibilityIdentifier("lifeStructure.projects")

                        NavigationLink {
                            RoutineListView(context: context, planningOwner: planningOwner)
                        } label: {
                            Label("루틴 관리", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .accessibilityIdentifier("lifeStructure.routines")

                        NavigationLink {
                            CalendarCopyImportView(viewModel: .live(store: planningOwner))
                        } label: {
                            Label("Apple 캘린더에서 가져오기", systemImage: "calendar.badge.plus")
                        }
                        .accessibilityIdentifier("lifeStructure.calendarConnection")

                        NavigationLink {
                            ArchiveView(viewModel: viewModel)
                        } label: {
                            Label("카테고리 보관함", systemImage: "archivebox")
                        }
                        .accessibilityIdentifier("lifeStructure.archive")

                        NavigationLink {
                            LifeAreaResolutionView(viewModel: resolutionViewModel)
                        } label: {
                            Label("카테고리 연결 점검", systemImage: "checklist")
                        }
                        .accessibilityIdentifier("lifeStructure.lifeAreaResolution.manage")
                    } label: {
                        Label("관리", systemImage: "ellipsis.circle")
                    }
                    .accessibilityIdentifier("lifeStructure.manage")
                }
        }
        .sheet(item: $editorRoute, onDismiss: {
            // The routine editor saves through the routine list's view model.
            viewModel.refresh()
            routineListViewModel.refresh()
        }) { route in
                switch route {
                case .createLifeArea:
                    LifeAreaEditorView(viewModel: viewModel, lifeArea: nil)
                case .editLifeArea(let lifeArea):
                    LifeAreaEditorView(viewModel: viewModel, lifeArea: lifeArea)
                case .createCategory(let lifeArea):
                    ActivityCategoryEditorView(
                        viewModel: viewModel,
                        category: nil,
                        initialLifeArea: lifeArea
                    )
                case .editCategory(let category):
                    ActivityCategoryEditorView(
                        viewModel: viewModel,
                        category: category
                    )
                case .editRoutine(let routine):
                    RoutineEditorView(viewModel: routineListViewModel, routine: routine)
                }
        }
        .sheet(isPresented: $showsReorder) {
            LifeStructureReorderView(viewModel: viewModel)
        }
        .confirmationDialog(
                archiveTitle,
                isPresented: Binding(
                    get: { archiveTarget != nil },
                    set: { if !$0 { archiveTarget = nil } }
                ),
                titleVisibility: .visible
        ) {
                Button("보관하기") {
                    performArchive()
                }
                Button("취소", role: .cancel) {
                    archiveTarget = nil
                }
        } message: {
            Text("항목은 삭제되지 않아요. 보관함에서 다시 복원할 수 있어요.")
        }
        .alert(
                "문제가 생겼어요",
                isPresented: Binding(
                    get: { viewModel.alert != nil },
                    set: { if !$0 { viewModel.clearAlert() } }
                )
        ) {
                Button("확인", role: .cancel) {
                    viewModel.clearAlert()
                }
        } message: {
            Text(viewModel.alert?.message ?? "")
        }
    }

    private func itemRow(_ row: CategoryItemRow, isNested: Bool) -> some View {
        CategoryItemRowView(
            row: row,
            isNested: isNested,
            isOpenable: row.kind != .task || planningInteractionSession != nil
        ) {
            open(row)
        }
    }

    @ViewBuilder
    private func emptyState(_ empty: CategoryItemListing.Empty?, in lifeArea: LifeArea) -> some View {
        switch empty {
        case .noItems:
            Text("아직 항목이 없어요.")
                .font(.marune(.callout))
                .foregroundStyle(.secondary)
        case .allFinished(let count):
            VStack(alignment: .leading, spacing: 8) {
                Text("진행 중인 항목이 없어요.")
                    .font(.marune(.callout))
                    .foregroundStyle(.secondary)
                Button("끝난 것 \(count)개 보기") {
                    viewModel.showsFinished = true
                }
                .font(.marune(.callout))
                .foregroundStyle(.tint)
                .buttonStyle(.borderless)
                .accessibilityIdentifier("lifeStructure.showFinishedItems.\(lifeArea.id.uuidString)")
            }
        case nil:
            EmptyView()
        }
    }

    /// A project opens its detail and a task opens its detail, which are the ones 관리 opens. A
    /// routine opens the editor that its list opens.
    private func open(_ row: CategoryItemRow) {
        switch row.kind {
        case .project:
            if project(id: row.id) != nil { itemRoute = .project(row.id) }
        case .task:
            itemRoute = .task(row.id)
        case .routine:
            if let routine = (routineListViewModel.activeRoutines + routineListViewModel.archivedRoutines)
                .first(where: { $0.id == row.id }) {
                editorRoute = .editRoutine(routine)
            }
        }
    }

    private func project(id: UUID) -> Project? {
        (projectListViewModel.activeProjects + projectListViewModel.archivedProjects)
            .first { $0.id == id }
    }

    @ViewBuilder
    private func itemDestination(_ route: ItemRoute) -> some View {
        switch route {
        case .project(let id):
            if let project = project(id: id) {
                ProjectDetailView(
                    context: context,
                    project: project,
                    listViewModel: projectListViewModel,
                    planningOwner: planningOwner,
                    planningInteractionSession: planningInteractionSession
                )
            }
        case .task(let id):
            if let planningInteractionSession {
                WorkItemDetailView(
                    reader: StandaloneWorkItemManagementReader(container: context.container),
                    owner: planningOwner,
                    workItemID: id,
                    planningSession: planningInteractionSession,
                    onProposalReady: onProposalReady
                )
            }
        }
    }

    private var archiveTitle: String {
        switch archiveTarget {
        case .lifeArea(let lifeArea):
            "‘\(lifeArea.name)’ 카테고리를 보관할까요?"
        case .category(let category):
            "‘\(category.name)’ 세부 카테고리를 보관할까요?"
        case nil:
            "보관할까요?"
        }
    }

    private func performArchive() {
        switch archiveTarget {
        case .lifeArea(let lifeArea):
            _ = viewModel.archiveLifeArea(lifeArea)
        case .category(let category):
            _ = viewModel.archiveActivityCategory(category)
        case nil:
            break
        }
        archiveTarget = nil
    }
}

private enum EditorRoute: Identifiable {
    case createLifeArea
    case editLifeArea(LifeArea)
    case createCategory(LifeArea?)
    case editCategory(ActivityCategory)
    case editRoutine(Routine)

    var id: String {
        switch self {
        case .createLifeArea:
            "create-life-area"
        case .editLifeArea(let lifeArea):
            "edit-life-area-\(lifeArea.id)"
        case .createCategory(let lifeArea):
            "create-category-\(lifeArea?.id.uuidString ?? "unassigned")"
        case .editCategory(let category):
            "edit-category-\(category.id)"
        case .editRoutine(let routine):
            "edit-routine-\(routine.id)"
        }
    }
}

private enum ItemRoute: Hashable {
    case project(UUID)
    case task(UUID)
}

private enum ArchiveTarget {
    case lifeArea(LifeArea)
    case category(ActivityCategory)
}

private struct LifeAreaSectionHeader: View {
    let lifeArea: LifeArea
    let categoryCount: Int
    let projectCount: Int
    let taskCount: Int
    let routineCount: Int
    let onEdit: () -> Void
    let onAddCategory: () -> Void
    let onArchive: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                // The icon in a square of the 카테고리's color, as its blocks draw it (2026-11-21).
                let color = lifeArea.colorHex.flatMap(LifeAreaColor.init(hex:))
                let symbolName = lifeArea.symbolName ?? "circle"
                LifeAreaIconTile(symbolName: symbolName, color: color)
                    .accessibilityHidden(true)
                    .accessibilityIdentifier("lifeArea.icon.\(symbolName)")
                Text(lifeArea.name)
                    .font(.marune(.headline))
                    .foregroundStyle(.primary)
                    .textCase(nil)
                Spacer()
                Menu {
                    Button("카테고리 편집", systemImage: "pencil", action: onEdit)
                    Button("세부 카테고리 추가", systemImage: "tag.badge.plus", action: onAddCategory)
                    Divider()
                    Button("보관", systemImage: "archivebox", action: onArchive)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.marune(.body))
                }
                .accessibilityLabel("\(lifeArea.name) 카테고리 작업")
            }
            Text("세부 카테고리 \(categoryCount) · 프로젝트 \(projectCount) · 할 일 \(taskCount) · 루틴 \(routineCount)")
                .font(.marune(.caption))
                .foregroundStyle(.secondary)
                .textCase(nil)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lifeArea.\(lifeArea.id.uuidString)")
    }
}

private struct CategoryRow: View {
    let category: ActivityCategory
    let onEdit: () -> Void
    let onArchive: () -> Void

    var body: some View {
        Button(action: onEdit) {
            Label(category.name, systemImage: "tag")
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(category.name) 세부 카테고리 편집")
        .accessibilityIdentifier("category.\(category.id.uuidString)")
        .swipeActions(edge: .trailing) {
            Button("보관", systemImage: "archivebox", action: onArchive)
                .tint(.orange)
        }
        .contextMenu {
            Button("편집", systemImage: "pencil", action: onEdit)
            Button("보관", systemImage: "archivebox", action: onArchive)
        }
    }
}

private extension CategoryItemRow.Kind {
    /// The icons 관리 gives 프로젝트, 할 일, and 루틴.
    var systemImage: String {
        switch self {
        case .project: "target"
        case .task: "checklist"
        case .routine: "arrow.triangle.2.circlepath"
        }
    }

    var koreanName: String {
        switch self {
        case .project: "프로젝트"
        case .task: "할 일"
        case .routine: "루틴"
        }
    }

    var identifierName: String {
        switch self {
        case .project: "project"
        case .task: "task"
        case .routine: "routine"
        }
    }
}

/// A project, task, or routine under a 카테고리 or a 세부 카테고리. A finished item is muted and
/// carries a word, so its state never rests on color.
private struct CategoryItemRowView: View {
    let row: CategoryItemRow
    let isNested: Bool
    let isOpenable: Bool
    let onOpen: () -> Void

    var body: some View {
        if isOpenable {
            Button(action: onOpen) { content }
                .buttonStyle(.plain)
                .accessibilityLabel("\(row.kind.koreanName) \(row.title)")
                .accessibilityValue(spokenState)
                .accessibilityIdentifier("lifeStructure.\(row.kind.identifierName).\(row.id.uuidString)")
        } else {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.kind.koreanName) \(row.title)")
                .accessibilityValue(spokenState)
                .accessibilityIdentifier("lifeStructure.\(row.kind.identifierName).\(row.id.uuidString)")
        }
    }

    private var content: some View {
        HStack(spacing: 10) {
            Image(systemName: row.kind.systemImage)
                .foregroundStyle(row.isFinished ? Color.secondary : Color.accentColor)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(row.title)
                .font(.marune(.body))
                .foregroundStyle(row.isFinished ? Color.secondary : Color.primary)
                .lineLimit(2)
            if let badge = row.badge {
                Text(badge)
                    .font(.marune(.caption))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            Spacer(minLength: 8)
            if let detail = row.detail {
                Text(detail)
                    .font(.marune(.caption))
                    .foregroundStyle(.secondary)
            }
            if isOpenable {
                Image(systemName: "chevron.right")
                    .font(.marune(.caption, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, isNested ? 24 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var spokenState: String {
        [row.badge, row.detail].compactMap { $0 }.joined(separator: ", ")
    }
}
