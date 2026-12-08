import SwiftUI

struct ActivityCategoryEditorView: View {
    let viewModel: LifeStructureViewModel
    let category: ActivityCategory?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @State private var draft: ActivityCategoryEditorDraft

    init(
        viewModel: LifeStructureViewModel,
        category: ActivityCategory?,
        initialLifeArea: LifeArea? = nil
    ) {
        self.viewModel = viewModel
        self.category = category
        _draft = State(
            initialValue: category.map(ActivityCategoryEditorDraft.init)
                ?? ActivityCategoryEditorDraft(lifeAreaID: initialLifeArea?.id)
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("이름", text: $draft.name)
                        .accessibilityIdentifier("categoryEditor.name")
                    lifeAreaRow
                } header: {
                    Text("세부 카테고리 정보")
                } footer: {
                    Text("연결된 프로젝트, 할 일, 루틴의 카테고리와 맞지 않으면 다른 카테고리로 옮길 수 없어요.")
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
                .maruneListRowSurface()
            }
            .maruneListCanvas()
            .navigationTitle(category == nil ? "세부 카테고리 추가" : "세부 카테고리 편집")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        let succeeded: Bool
                        if let category {
                            succeeded = viewModel.updateActivityCategory(category, from: draft)
                        } else {
                            succeeded = viewModel.createActivityCategory(from: draft)
                        }
                        if succeeded {
                            dismiss()
                        }
                    }
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("categoryEditor.save")
                }
            }
        }
    }

    /// The 카테고리 row, drawn as the 카테고리 row of a task's and a project's detail is (2026-11-23):
    /// its name at the leading edge, and the chosen 카테고리 at the trailing edge with its tile (20pt,
    /// 6pt before the name) and ⌃⌄. The system picker draws its label's tile against the name and
    /// takes no gap. The menu lists the same choices in the same order.
    private var lifeAreaRow: some View {
        let current = viewModel.activeLifeAreas.first { $0.id == draft.lifeAreaID }
        return ProjectMenuRow(
            title: "카테고리",
            spokenValue: current?.name ?? "카테고리 없음",
            identifier: "categoryEditor.lifeArea"
        ) {
            HStack(spacing: 6) {
                if let current {
                    LifeAreaIconTile(symbolName: current.symbolName, colorHex: current.colorHex, size: 20)
                        .accessibilityHidden(true)
                }
                Text(current?.name ?? "카테고리 없음")
            }
        } items: {
            Picker("카테고리", selection: $draft.lifeAreaID) {
                Text("카테고리 없음").tag(UUID?.none)
                // Each 카테고리 with its tile, as every list of 카테고리 draws it (2026-11-21).
                ForEach(viewModel.activeLifeAreas, id: \.id) { lifeArea in
                    Label {
                        Text(lifeArea.name)
                    } icon: {
                        LifeAreaIconTile.menuImage(
                            symbolName: lifeArea.symbolName,
                            color: lifeArea.colorHex.flatMap(LifeAreaColor.init(hex:)),
                            scale: displayScale
                        )
                    }
                    .tag(Optional(lifeArea.id))
                }
            }
        }
    }
}
