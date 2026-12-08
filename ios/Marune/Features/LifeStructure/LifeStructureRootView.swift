import SwiftData
import SwiftUI

struct ManagementView: View {
    private let context: ModelContext
    private let planningOwner: PlanningPersistenceOwner
    private let operationalGate: OperationalRealityGate
    private let generationBootstrap: StoreGenerationBootstrap?
    private let activeGeneration: StoreGenerationDescriptor?
    private let restoreActivationNotice: RestoreActivationNotice?
    private let planningInteractionSession: PlanningInteractionSession?
    private let onProposalReady: @MainActor () -> Void
    /// The move of earlier imports (DECISIONS 2026-12-01, rule 5), whose row shows while any exist.
    private let legacyCalendarMove: LegacyCalendarMoveGate?
    @Environment(ScheduleAlerts.self) private var scheduleAlerts: ScheduleAlerts?

    init(
        context: ModelContext,
        planningOwner: PlanningPersistenceOwner,
        operationalGate: OperationalRealityGate,
        generationBootstrap: StoreGenerationBootstrap? = nil,
        activeGeneration: StoreGenerationDescriptor? = nil,
        restoreActivationNotice: RestoreActivationNotice? = nil,
        planningInteractionSession: PlanningInteractionSession? = nil,
        onProposalReady: @escaping @MainActor () -> Void = {},
        legacyCalendarMove: LegacyCalendarMoveGate? = nil
    ) {
        self.context = context
        self.planningOwner = planningOwner
        self.operationalGate = operationalGate
        self.generationBootstrap = generationBootstrap
        self.activeGeneration = activeGeneration
        self.restoreActivationNotice = restoreActivationNotice
        self.planningInteractionSession = planningInteractionSession
        self.onProposalReady = onProposalReady
        self.legacyCalendarMove = legacyCalendarMove
    }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    LifeStructureRootView(
                        context: context,
                        planningOwner: planningOwner,
                        operationalGate: operationalGate,
                        planningInteractionSession: planningInteractionSession,
                        onProposalReady: onProposalReady
                    )
                } label: {
                    Label("카테고리", systemImage: "square.grid.2x2")
                }
                .accessibilityIdentifier("management.lifeStructure")

                NavigationLink {
                    LifeFrameListView(planningOwner: planningOwner)
                } label: {
                    Label("보호 일정", systemImage: "shield")
                }
                .accessibilityIdentifier("management.lifeFrames")

                NavigationLink {
                    // A save marked 이번 주부터 refills the rest of this week from the changed slots.
                    UsualWeekEditorView(planningOwner: planningOwner, onAppliedThisWeek: { [planningOwner] _ in
                        _ = try await planningOwner.restampUsualWeek(from: Date(), calendar: .autoupdatingCurrent)
                    })
                } label: {
                    Label("보통 주", systemImage: "calendar.day.timeline.left")
                }
                .accessibilityIdentifier("management.usualWeek")

                NavigationLink {
                    ProjectListView(
                        context: context,
                        planningOwner: planningOwner,
                        planningInteractionSession: planningInteractionSession
                    )
                } label: {
                    Label("프로젝트", systemImage: "target")
                }
                .accessibilityIdentifier("management.projects")

                if let planningInteractionSession {
                    NavigationLink {
                        StandaloneWorkItemListView(
                            container: context.container,
                            owner: planningOwner,
                            planningInteractionSession: planningInteractionSession,
                            onProposalReady: onProposalReady
                        )
                    } label: {
                        Label("할 일", systemImage: "checklist")
                    }
                    .accessibilityIdentifier("management.workItems")
                }

                NavigationLink {
                    RoutineListView(context: context, planningOwner: planningOwner)
                } label: {
                    Label("루틴", systemImage: "arrow.triangle.2.circlepath")
                }
                .accessibilityIdentifier("management.routines")
            }
            .maruneListRowSurface()

            Section("캘린더") {
                if let scheduleAlerts {
                    NavigationLink {
                        ScheduleAlertSettingsView(alerts: scheduleAlerts)
                    } label: {
                        Label("알림", systemImage: "bell")
                    }
                    .accessibilityIdentifier("management.scheduleAlerts")
                }

                NavigationLink {
                    CalendarCopyImportView(viewModel: .live(store: planningOwner))
                } label: {
                    Label("Apple 캘린더에서 가져오기", systemImage: "calendar.badge.plus")
                }
                .accessibilityIdentifier("management.calendarConnection")

                if let legacyCalendarMove, legacyCalendarMove.exists {
                    Button { legacyCalendarMove.isPresented = true } label: {
                        Label {
                            Text("가져온 일정 옮기기")
                                .foregroundStyle(MaruneVisualFoundation.text)
                        } icon: {
                            Image(systemName: "tray.and.arrow.down")
                        }
                    }
                    .accessibilityIdentifier("management.legacyCalendarMove")
                }
            }
            .maruneListRowSurface()

            Section("백업과 기록") {
                NavigationLink {
                    DataSafetyView(
                        store: planningOwner,
                        gate: operationalGate,
                        bootstrap: generationBootstrap,
                        activeGeneration: activeGeneration,
                        restoreActivationNotice: restoreActivationNotice
                    )
                } label: {
                    Label("백업", systemImage: "externaldrive.badge.checkmark")
                }
                .accessibilityIdentifier("management.dataSafety")

                NavigationLink {
                    PlanningTrustLedgerView(store: planningOwner)
                } label: {
                    Label("변경 기록", systemImage: "clock.arrow.circlepath")
                }
                .accessibilityIdentifier("trust-ledger-entry")
            }
            .maruneListRowSurface()
        }
        .maruneListCanvas()
        .navigationTitle("관리")
        .navigationBarTitleDisplayMode(.large)
        .maruneAddToolbar()
        .accessibilityIdentifier("management.screen")
    }
}

private struct StandaloneWorkItemListView: View {
    let reader: StandaloneWorkItemManagementReader
    let owner: PlanningPersistenceOwner
    let planningInteractionSession: PlanningInteractionSession
    let onProposalReady: @MainActor () -> Void
    @Environment(\.maruneDirectAddRevision) private var directAddRevision
    @State private var rows: [StandaloneWorkItemManagementReader.Row] = []
    @State private var doneRows: [StandaloneWorkItemManagementReader.Row] = []
    @State private var queryContext: ModelContext

    init(
        container: ModelContainer,
        owner: PlanningPersistenceOwner,
        planningInteractionSession: PlanningInteractionSession,
        onProposalReady: @escaping @MainActor () -> Void
    ) {
        let reader = StandaloneWorkItemManagementReader(container: container)
        self.reader = reader
        self.owner = owner
        self.planningInteractionSession = planningInteractionSession
        self.onProposalReady = onProposalReady
        _queryContext = State(initialValue: reader.makeReadContext())
    }

    var body: some View {
        List {
            if rows.isEmpty && doneRows.isEmpty {
                ContentUnavailableView(
                    "할 일이 없어요",
                    systemImage: "checklist",
                    description: Text("추가 버튼에서 할 일을 만들 수 있어요.")
                )
                .listRowBackground(Color.clear)
            } else {
                if rows.isEmpty {
                    Section {
                        Text("남은 할 일이 없어요.")
                            .foregroundStyle(.secondary)
                    }
                    .maruneListRowSurface()
                } else {
                    ForEach(rows) { row in link(to: row) }
                        .maruneListRowSurface()
                }
                if !doneRows.isEmpty {
                    Section {
                        ForEach(doneRows) { row in link(to: row) }
                    } header: {
                        Text("완료한 할 일")
                            .accessibilityIdentifier("workItemList.done")
                    }
                    .maruneListRowSurface()
                }
            }
        }
        .maruneListCanvas()
        .navigationTitle("할 일")
        .maruneAddToolbar(kind: .task)
        .refreshable { reload() }
        .accessibilityIdentifier("workItemList.screen")
        .task { reload() }
        // The add sheet leaves this list where it is, so it reads the new task.
        .onChange(of: directAddRevision) { _, _ in reload() }
        .environment(\.modelContext, queryContext)
    }

    private func link(to row: StandaloneWorkItemManagementReader.Row) -> some View {
        NavigationLink {
            WorkItemDetailView(
                reader: reader,
                owner: owner,
                workItemID: row.id,
                planningSession: planningInteractionSession,
                onProposalReady: onProposalReady
            )
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(row.title)
                    .font(.marune(.headline))
                HStack(spacing: 10) {
                    Text(row.lifeAreaName)
                    Text(row.status.koreanName)
                }
                .font(.marune(.caption))
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("workItem.\(row.id.uuidString)")
    }

    private func reload() {
        rows = (try? reader.rows()) ?? []
        doneRows = (try? reader.doneRows()) ?? []
    }
}

@MainActor
struct StandaloneWorkItemManagementReader {
    struct Row: Identifiable, Equatable {
        let id: UUID
        let title: String
        let lifeAreaName: String
        let status: WorkItemStatus
    }

    struct FutureBlock: Identifiable, Equatable {
        let id: UUID
        let workItemID: UUID
        let title: String
        let plannedStart: Date
        let plannedEnd: Date
    }

    /// A 카테고리 a task can be moved to.
    struct LifeAreaChoice: Identifiable, Equatable {
        let id: UUID
        let name: String
        let symbolName: String?
        let color: LifeAreaColor?
    }

    /// A 세부 카테고리 of the task's 카테고리 it can be given.
    struct ActivityCategoryChoice: Identifiable, Equatable {
        let id: UUID
        let name: String
    }

    struct Detail: Equatable {
        let title: String
        let lifeAreaName: String
        /// The 카테고리 the task is in, which the 카테고리 menu checks: its project's for a project's
        /// 할 일, its own for a task.
        let lifeAreaID: UUID?
        /// That 카테고리 as a row draws it, with its tile. Nil when it has none.
        let lifeArea: LifeAreaChoice?
        /// The active 카테고리, in their order.
        let lifeAreaChoices: [LifeAreaChoice]
        /// The task's 세부 카테고리, which the 세부 카테고리 menu checks, with its name and whether it
        /// was archived since it was given. A project's 할 일 shows its project's.
        let activityCategoryID: UUID?
        let activityCategoryName: String?
        let activityCategoryIsArchived: Bool
        /// The active 세부 카테고리 of the task's 카테고리, in their order. None for a project's 할 일,
        /// whose 세부 카테고리 is its project's.
        let activityCategoryChoices: [ActivityCategoryChoice]
        let status: WorkItemStatus
        let notes: String?
        let planningTarget: PlanningInteractionTarget
        let futureBlocks: [FutureBlock]
        /// The version every write of the detail is made against.
        let updatedAt: Date
        /// When the status was set to 완료. Nil in every other status.
        let completedAt: Date?
        /// The project the task belongs to, or nil for a task of its own (2026-11-22).
        let projectID: UUID?
        let projectTitle: String?
        /// What the 프로젝트 menu offers after 없음: the projects a new link may take, and the one the
        /// task has when it is 완료 or archived.
        let projectChoices: [ProjectLinkEntry]
        let estimatedMinutes: Int?
        let isCritical: Bool
        let deadline: WorkItemDeadline

        /// Whether `+` › 일정 made this item. Its detail still opens, from its project's 일정 row,
        /// and it is no 할 일 to find time for (2026-11-23).
        var isScheduleEntry = false

        /// Whether the detail offers 시간 잡기: to a task that is still to be done, and never to an 일정.
        var offersFindingTime: Bool { status.stage.isRemaining && !isScheduleEntry }

        /// Where the task stands in the store, as a write of the whole task names it.
        var placement: WorkItemPlacement? {
            if let projectID { return .project(projectID: projectID) }
            return lifeAreaID.map { .standalone(lifeAreaID: $0) }
        }
    }

    let container: ModelContainer

    /// The tasks that are not finished: 시작 전, 진행 중, and 보류, which is stored 막힘 or 제외.
    func rows() throws -> [Row] {
        try standaloneItems(in: makeReadContext())
            .filter { !$0.status.stage.isFinished }
            .sorted {
                if $0.sortOrder == $1.sortOrder {
                    return $0.createdAt < $1.createdAt
                }
                return $0.sortOrder < $1.sortOrder
            }
            .map(row)
    }

    /// The tasks that are finished: 완료, the latest first.
    func doneRows() throws -> [Row] {
        try standaloneItems(in: makeReadContext())
            .filter { $0.status.stage.isFinished }
            .sorted {
                let lhs = $0.completedAt ?? .distantPast
                let rhs = $1.completedAt ?? .distantPast
                if lhs != rhs { return lhs > rhs }
                return $0.title < $1.title
            }
            .map(row)
    }

    /// A task by its id, in whatever status it is in and whether or not it belongs to a project
    /// (2026-11-22, the one detail that every task opens).
    func detail(for id: UUID, now: Date) throws -> Detail? {
        let context = makeReadContext()
        guard let item = try context.fetch(FetchDescriptor<WorkItem>()).first(where: { $0.id == id }),
              let planningTarget = PlanningInteractionTarget(item: item) else {
            return nil
        }
        let futureBlocks = try context.fetch(FetchDescriptor<ScheduledBlock>())
            .filter {
                $0.planState == .planned
                    && $0.plannedEnd > now
                    && $0.semanticWorkItemID == id
            }
            .sorted { $0.plannedStart < $1.plannedStart }
            .map {
                FutureBlock(
                    id: $0.id,
                    workItemID: id,
                    title: $0.title,
                    plannedStart: $0.plannedStart,
                    plannedEnd: $0.plannedEnd
                )
            }
        let lifeAreaChoices = try context.fetch(FetchDescriptor<LifeArea>())
            .filter { $0.archivedAt == nil }
            .sorted {
                ($0.sortOrder, $0.createdAt, $0.id.uuidString) < ($1.sortOrder, $1.createdAt, $1.id.uuidString)
            }
            .compactMap { lifeAreaChoice($0) }
        let areaID = item.effectiveLifeArea?.id
        // A project's 할 일 has no 세부 카테고리 to pick: it shows its project's.
        let activityCategoryChoices = try context.fetch(FetchDescriptor<ActivityCategory>())
            .filter {
                item.project == nil && $0.archivedAt == nil && $0.lifeArea != nil
                    && $0.lifeArea?.id == areaID
            }
            .sorted {
                ($0.sortOrder, $0.createdAt, $0.id.uuidString) < ($1.sortOrder, $1.createdAt, $1.id.uuidString)
            }
            .map { ActivityCategoryChoice(id: $0.id, name: $0.name) }
        let activityCategory = item.effectiveActivityCategory
        let projectChoices = ProjectLinkEntry.options(
            in: ProjectLinkEntry.list(try context.fetch(FetchDescriptor<Project>())),
            current: item.project?.id
        )
        return Detail(
            title: item.title,
            lifeAreaName: item.effectiveLifeArea?.name ?? "미지정",
            lifeAreaID: areaID,
            lifeArea: lifeAreaChoice(item.effectiveLifeArea),
            lifeAreaChoices: lifeAreaChoices,
            activityCategoryID: activityCategory?.id,
            activityCategoryName: activityCategory?.name,
            activityCategoryIsArchived: activityCategory?.archivedAt != nil,
            activityCategoryChoices: activityCategoryChoices,
            status: item.status,
            notes: item.notes,
            planningTarget: planningTarget,
            futureBlocks: futureBlocks,
            updatedAt: item.updatedAt,
            completedAt: item.completedAt,
            projectID: item.project?.id,
            projectTitle: item.project?.title,
            projectChoices: projectChoices,
            estimatedMinutes: item.estimatedMinutes,
            isCritical: item.isCritical,
            deadline: item.deadline,
            isScheduleEntry: item.isScheduleEntry
        )
    }

    func makeReadContext() -> ModelContext {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return context
    }

    private func lifeAreaChoice(_ area: LifeArea?) -> LifeAreaChoice? {
        area.map {
            LifeAreaChoice(
                id: $0.id,
                name: $0.name,
                symbolName: $0.symbolName,
                color: $0.colorHex.flatMap(LifeAreaColor.init(hex:))
            )
        }
    }

    private func row(_ item: WorkItem) -> Row {
        Row(
            id: item.id,
            title: item.title,
            lifeAreaName: item.effectiveLifeArea?.name ?? "미지정",
            status: item.status
        )
    }

    /// The tasks of no project. An 일정 that + 일정 made is no 할 일, so neither list shows it
    /// (2026-11-23).
    private func standaloneItems(in context: ModelContext) throws -> [WorkItem] {
        try context.fetch(FetchDescriptor<WorkItem>()).filter { $0.project == nil && !$0.isScheduleEntry }
    }
}

struct LifeStructureRootView: View {
    private let context: ModelContext
    private let planningOwner: PlanningPersistenceOwner
    private let operationalGate: OperationalRealityGate
    private let planningInteractionSession: PlanningInteractionSession?
    private let onProposalReady: @MainActor () -> Void
    @State private var viewModel: LifeStructureRootViewModel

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
            initialValue: LifeStructureRootViewModel(context: context)
        )
    }

    var body: some View {
        @Bindable var viewModel = viewModel

        Group {
            switch viewModel.destination {
            case .setup:
                LifeAreaSetupView(context: context, operationalGate: operationalGate) {
                    viewModel.refresh()
                }
            case .management:
                LifeStructureView(
                    context: context,
                    planningOwner: planningOwner,
                    operationalGate: operationalGate,
                    planningInteractionSession: planningInteractionSession,
                    onProposalReady: onProposalReady
                )
            }
        }
        // 관리 makes this screen, and its model, when 관리 is drawn, which may be before the first 카테고리.
        .onAppear { viewModel.refresh() }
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
}
