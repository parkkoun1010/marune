import SwiftUI

struct ProjectArchiveView: View {
    let viewModel: ProjectListViewModel
    @State private var deletionTarget: Project?

    var body: some View {
        @Bindable var viewModel = viewModel

        List {
            if viewModel.archivedProjects.isEmpty {
                ContentUnavailableView(
                    "보관된 프로젝트가 없어요",
                    systemImage: "archivebox"
                )
                .listRowBackground(Color.clear)
            } else {
                ForEach(viewModel.archivedProjects, id: \.id) { project in
                    let impact = viewModel.deletionImpact(for: project)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(project.title)
                            .font(.marune(.headline))
                        Text("\(project.lifeArea?.name ?? "미지정") · \(viewModel.level(of: project).koreanName) · 할 일 \(impact.steps)개")
                            .font(.marune(.caption))
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("복원", systemImage: "arrow.uturn.backward") {
                                Task { @MainActor in
                                    _ = await viewModel.restoreProject(project)
                                }
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("archivedProject.restore.\(project.id.uuidString)")
                            Spacer()
                            Button("영구 삭제", systemImage: "trash", role: .destructive) {
                                deletionTarget = project
                            }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("archivedProject.delete.\(project.id.uuidString)")
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("archivedProject.\(project.id.uuidString)")
                }
                .maruneListRowSurface()
            }
        }
        .maruneListCanvas()
        .navigationTitle("프로젝트 보관함")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { viewModel.refresh() }
        .confirmationDialog(
            deletionTarget.map { "‘\($0.title)’ 프로젝트를 영구 삭제할까요?" } ?? "영구 삭제할까요?",
            isPresented: Binding(
                get: { deletionTarget != nil },
                set: { if !$0 { deletionTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("영구 삭제", role: .destructive) {
                if let deletionTarget {
                    Task { @MainActor in
                        _ = await viewModel.permanentlyDeleteProject(deletionTarget)
                    }
                }
                deletionTarget = nil
            }
            Button("취소", role: .cancel) { deletionTarget = nil }
        } message: {
            let count = deletionTarget.map { viewModel.deletionImpact(for: $0).steps } ?? 0
            Text("프로젝트와 할 일 \(count)개가 함께 삭제돼요. 되돌릴 수 없어요.")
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
        .accessibilityIdentifier("projectArchive.list")
    }
}
