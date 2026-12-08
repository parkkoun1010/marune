import SwiftData
import SwiftUI

struct RoutineListView: View {
    @State private var viewModel: RoutineListViewModel
    @State private var editorTarget: RoutineEditorTarget?
    @State private var archiveTarget: Routine?
    @State private var showsReorder = false

    init(context: ModelContext, planningOwner: PlanningPersistenceOwner) {
        _viewModel = State(initialValue: RoutineListViewModel(
            context: context,
            owner: planningOwner
        ))
    }

    var body: some View {
        @Bindable var viewModel = viewModel

        List {
            if viewModel.activeRoutines.isEmpty {
                ContentUnavailableView(
                    "활성 루틴이 없어요",
                    systemImage: "arrow.triangle.2.circlepath",
                    description: Text("루틴을 추가해 보세요.")
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(PaceState.allCases, id: \.self) { paceState in
                    let routines = viewModel.routines(in: paceState)
                    if !routines.isEmpty {
                        Section {
                            ForEach(routines, id: \.id) { routine in
                                Button {
                                    editorTarget = .edit(routine)
                                } label: {
                                    RoutineRow(routine: routine, level: viewModel.level(of: routine))
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("routine.\(routine.id.uuidString)")
                                .accessibilityValue(routineDurationSummary(routine))
                                .swipeActions(edge: .trailing) {
                                    Button("보관", systemImage: "archivebox") {
                                        archiveTarget = routine
                                    }
                                    .tint(.orange)
                                }
                            }
                        } header: {
                            // The group's word alone, with no icon before it (2026-11-22): 집중, 유지,
                            // or 쉼 (step 1 S6). A routine at 반드시 is in 집중's group and one at
                            // 여유 in 유지's, and each row says its own level.
                            Text(paceState.routineKoreanName)
                                .accessibilityIdentifier("routineList.group.\(paceState.rawValue)")
                        }
                        .maruneListRowSurface()
                    }
                }
            }
        }
        .maruneListCanvas()
        .navigationTitle("루틴")
        .refreshable { viewModel.refresh() }
        .onAppear { viewModel.refresh() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink {
                    RoutineArchiveView(viewModel: viewModel)
                } label: {
                    Label("루틴 보관함", systemImage: "archivebox")
                }
                .accessibilityIdentifier("routineList.archive")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showsReorder = true
                } label: {
                    Label("루틴 순서 변경", systemImage: "arrow.up.arrow.down")
                }
                .disabled(viewModel.activeRoutines.isEmpty)
                .accessibilityIdentifier("routineList.reorder")
            }

            // The + stands apart from the item before it, as it does on every screen.
            ToolbarSpacer(.fixed, placement: .topBarTrailing)

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editorTarget = .create
                } label: {
                    Label("루틴 추가", systemImage: "plus")
                }
                .accessibilityIdentifier("routineList.add")
            }
        }
        .sheet(item: $editorTarget) { target in
            switch target {
            case .create:
                RoutineEditorView(viewModel: viewModel, routine: nil)
            case .edit(let routine):
                RoutineEditorView(viewModel: viewModel, routine: routine)
            }
        }
        .sheet(isPresented: $showsReorder) {
            RoutineReorderView(viewModel: viewModel)
        }
        .confirmationDialog(
            archiveTarget.map { "‘\($0.title)’ 루틴을 보관할까요?" } ?? "보관할까요?",
            isPresented: Binding(
                get: { archiveTarget != nil },
                set: { if !$0 { archiveTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("보관하기") {
                if let archiveTarget {
                    Task { @MainActor in
                        _ = await viewModel.archiveRoutine(archiveTarget)
                    }
                }
                archiveTarget = nil
            }
            Button("취소", role: .cancel) { archiveTarget = nil }
        } message: {
            Text("루틴은 삭제되지 않아요. 보관함에서 다시 복원할 수 있어요.")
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

private enum RoutineEditorTarget: Identifiable {
    case create
    case edit(Routine)

    var id: String {
        switch self {
        case .create: "create-routine"
        case .edit(let routine): "edit-routine-\(routine.id)"
        }
    }
}

private struct RoutineRow: View {
    let routine: Routine
    /// The level the row says (step 1 S6): 반드시 to 쉼, 쉼 too while its project rests.
    let level: PlanningLevel

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            // The level at the right of the title, the word alone, as a project's row has it.
            HStack(alignment: .firstTextBaseline) {
                Text(routine.title)
                    .font(.marune(.headline))
                Spacer()
                Text(level.koreanName)
                    .font(.marune(.caption))
                    .foregroundStyle(.secondary)
            }
            Text(classificationText)
                .font(.marune(.subheadline))
                .foregroundStyle(.secondary)
            Text(durationText)
                .font(.marune(.caption))
                .foregroundStyle(.secondary)
            Text(targetText)
                .font(.marune(.caption))
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        // A plain-style button only hits drawn text unless the row claims its width.
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(routine.title), \(level.koreanName), \(classificationText), \(durationText), \(targetText)")
    }

    private var classificationText: String {
        let area = routine.lifeArea?.name ?? "미지정"
        guard let category = routine.activityCategory?.name else { return area }
        return "\(area) / \(category)"
    }

    private var targetText: String {
        routine.targetOccurrencesPerWeek == 0
            ? "주간 목표 없음"
            : "주 \(routine.targetOccurrencesPerWeek)회"
    }

    private var durationText: String {
        routineDurationSummary(routine)
    }
}

/// "한 회 30분": a routine's one length (2026-11-22). The stored reduced and minimum lengths
/// are not shown.
func routineDurationSummary(_ routine: Routine) -> String {
    guard let normal = routine.normalMinutes else { return "시간 미정" }
    return "한 회 \(normal)분"
}
