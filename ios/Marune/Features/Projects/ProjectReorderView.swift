import SwiftUI

struct ProjectReorderView: View {
    let viewModel: ProjectListViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                // Only 집중 and 유지 are ordered here: the weekly plan breaks a tie by this order,
                // and the list shows 보류 and 완료 in it without asking for more.
                ForEach([ProjectClassification.focus, .maintenance], id: \.self) { classification in
                    let projects = viewModel.projects(classifiedAs: classification)
                    if !projects.isEmpty {
                        Section(classification.koreanName) {
                            ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                                ReorderRow(
                                    title: project.title,
                                    canMoveUp: index > 0,
                                    canMoveDown: index < projects.count - 1,
                                    onMoveUp: { Task { @MainActor in await viewModel.moveProject(project, by: -1) } },
                                    onMoveDown: { Task { @MainActor in await viewModel.moveProject(project, by: 1) } },
                                    identifier: "projectReorder.\(project.id.uuidString)"
                                )
                            }
                        }
                        .maruneListRowSurface()
                    }
                }
            }
            .maruneListCanvas()
            .navigationTitle("프로젝트 순서")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                }
            }
        }
    }
}

struct ProjectStepReorderView: View {
    let viewModel: ProjectDetailViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(viewModel.steps.enumerated()), id: \.element.id) { index, step in
                    ReorderRow(
                        title: step.title,
                        canMoveUp: index > 0,
                        canMoveDown: index < viewModel.steps.count - 1,
                        onMoveUp: { Task { @MainActor in await viewModel.moveStep(step, by: -1) } },
                        onMoveDown: { Task { @MainActor in await viewModel.moveStep(step, by: 1) } },
                        identifier: "stepReorder.\(step.id.uuidString)"
                    )
                }
                .maruneListRowSurface()
            }
            .maruneListCanvas()
            .navigationTitle("할 일 순서")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                }
            }
        }
    }
}

private struct ReorderRow: View {
    let title: String
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let identifier: String

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Button("위로", systemImage: "chevron.up", action: onMoveUp)
                .labelStyle(.iconOnly)
                .disabled(!canMoveUp)
                .accessibilityLabel("\(title) 위로 이동")
                .accessibilityIdentifier("\(identifier).up")
            Button("아래로", systemImage: "chevron.down", action: onMoveDown)
                .labelStyle(.iconOnly)
                .disabled(!canMoveDown)
                .accessibilityLabel("\(title) 아래로 이동")
                .accessibilityIdentifier("\(identifier).down")
        }
    }
}
