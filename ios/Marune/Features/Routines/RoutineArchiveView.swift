import SwiftUI

struct RoutineArchiveView: View {
    let viewModel: RoutineListViewModel
    @State private var deletionTarget: Routine?

    var body: some View {
        @Bindable var viewModel = viewModel

        List {
            if viewModel.archivedRoutines.isEmpty {
                ContentUnavailableView(
                    "보관된 루틴이 없어요",
                    systemImage: "archivebox"
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(viewModel.archivedRoutines, id: \.id) { routine in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(routine.title)
                            .font(.marune(.headline))
                        Text(classificationText(for: routine))
                            .font(.marune(.caption))
                            .foregroundStyle(.secondary)
                        Text("\(viewModel.storedDefault(of: routine).level.koreanName) · \(routineDurationSummary(routine))")
                            .font(.marune(.caption))
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("복원", systemImage: "arrow.uturn.backward") {
                                Task { @MainActor in
                                    _ = await viewModel.restoreRoutine(routine)
                                }
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("archivedRoutine.restore.\(routine.id.uuidString)")
                            Spacer()
                            Button("영구 삭제", systemImage: "trash", role: .destructive) {
                                deletionTarget = routine
                            }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("archivedRoutine.delete.\(routine.id.uuidString)")
                        }
                    }
                    .padding(.vertical, 4)
                }
                .maruneListRowSurface()
            }
        }
        .maruneListCanvas()
        .navigationTitle("루틴 보관함")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { viewModel.refresh() }
        .confirmationDialog(
            deletionTarget.map { "‘\($0.title)’ 루틴을 영구 삭제할까요?" } ?? "영구 삭제할까요?",
            isPresented: Binding(
                get: { deletionTarget != nil },
                set: { if !$0 { deletionTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("영구 삭제", role: .destructive) {
                if let deletionTarget {
                    Task { @MainActor in
                        _ = await viewModel.permanentlyDeleteRoutine(deletionTarget)
                    }
                }
                deletionTarget = nil
            }
            Button("취소", role: .cancel) { deletionTarget = nil }
        } message: {
            Text("루틴이 완전히 삭제돼요. 되돌릴 수 없어요.")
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
        .accessibilityIdentifier("routineArchive.list")
    }

    private func classificationText(for routine: Routine) -> String {
        let area = routine.lifeArea?.name ?? "미지정"
        guard let category = routine.activityCategory?.name else { return area }
        return "\(area) / \(category)"
    }
}
