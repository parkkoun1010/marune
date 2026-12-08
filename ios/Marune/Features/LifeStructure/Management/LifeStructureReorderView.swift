import SwiftUI

struct LifeStructureReorderView: View {
    let viewModel: LifeStructureViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("카테고리") {
                    ForEach(viewModel.activeLifeAreas, id: \.id) { lifeArea in
                        Label(
                            lifeArea.name,
                            systemImage: lifeArea.symbolName ?? "circle"
                        )
                    }
                    .onMove(perform: viewModel.reorderLifeAreas)
                }
                .maruneListRowSurface()

                ForEach(viewModel.activeLifeAreas, id: \.id) { lifeArea in
                    let categories = viewModel.categories(in: lifeArea)
                    if !categories.isEmpty {
                        Section("\(lifeArea.name) 세부 카테고리") {
                            ForEach(categories, id: \.id) { category in
                                Label(category.name, systemImage: "tag")
                            }
                            .onMove { source, destination in
                                viewModel.reorderActivityCategories(
                                    in: lifeArea,
                                    fromOffsets: source,
                                    toOffset: destination
                                )
                            }
                        }
                        .maruneListRowSurface()
                    }
                }

                let unassigned = viewModel.categories(in: nil)
                if !unassigned.isEmpty {
                    Section("카테고리 없는 세부 카테고리") {
                        ForEach(unassigned, id: \.id) { category in
                            Label(category.name, systemImage: "tag")
                        }
                        .onMove { source, destination in
                            viewModel.reorderActivityCategories(
                                in: nil,
                                fromOffsets: source,
                                toOffset: destination
                            )
                        }
                    }
                    .maruneListRowSurface()
                }
            }
            .maruneListCanvas()
            .environment(\.editMode, .constant(.active))
            .navigationTitle("순서 변경")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                }
            }
        }
    }
}
