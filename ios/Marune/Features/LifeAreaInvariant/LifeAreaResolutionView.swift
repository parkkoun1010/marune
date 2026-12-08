import SwiftUI

struct LifeAreaResolutionView: View {
    @State var viewModel: LifeAreaResolutionViewModel
    @State private var createTarget: LifeAreaUnresolvedItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("어느 카테고리에 둘까요?")
                        .font(.marune(.title2, weight: .bold))
                        .foregroundStyle(MaruneVisualFoundation.text)
                    Text("모든 항목에 카테고리를 정해 주세요.")
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }

                if viewModel.isLoading {
                    ProgressView().tint(MaruneVisualFoundation.amber)
                } else if viewModel.isResolved {
                    ContentUnavailableView(
                        "모두 정리됐어요",
                        systemImage: "checkmark.circle.fill",
                        description: Text("모든 프로젝트와 루틴에 카테고리가 있어요.")
                    )
                    .foregroundStyle(MaruneVisualFoundation.text)
                    .accessibilityIdentifier("lifeAreaResolution.resolved")
                } else {
                    itemSection(
                        title: "현재 사용 중",
                        caption: "지금 계획에 쓰이는 프로젝트와 루틴",
                        items: viewModel.activeItems,
                        archived: false
                    )
                    if !viewModel.archivedItems.isEmpty {
                        itemSection(
                            title: "보관한 항목",
                            caption: "지금 계획에 쓰이지 않는 항목",
                            items: viewModel.archivedItems,
                            archived: true
                        )
                    }

                    Button {
                        Task { await viewModel.confirm() }
                    } label: {
                        Text(viewModel.isSaving ? "정리하는 중…" : "이대로 정리하기")
                            .font(.marune(.headline))
                            .foregroundStyle(Color.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(MaruneVisualFoundation.amber, in: Capsule())
                    }
                    .disabled(!viewModel.canConfirm)
                    .opacity(viewModel.canConfirm ? 1 : 0.45)
                    .accessibilityIdentifier("lifeAreaResolution.confirm")
                }

                if let message = viewModel.errorMessage {
                    Text(message)
                        .font(.marune(.callout))
                        .foregroundStyle(MaruneVisualFoundation.danger)
                }
            }
            .padding(20)
        }
        .background { MaruneBackground() }
        .navigationTitle("카테고리 정리")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.load() }
        .sheet(item: $createTarget) { item in
            // The snapshot's areas carry no color, so this view cannot say which one the new
            // 카테고리 will get, and the tile is gray.
            NewLifeAreaSheet(color: nil) { name, symbolName in
                await viewModel.createArea(
                    name: name,
                    symbolName: symbolName,
                    selectingFor: item
                )
            }
        }
        .preferredColorScheme(.dark)
    }

    private func itemSection(
        title: String,
        caption: String,
        items: [LifeAreaUnresolvedItem],
        archived: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.marune(.headline))
                        .foregroundStyle(MaruneVisualFoundation.text)
                    Text(caption)
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
                Spacer()
                if archived {
                    Label("보관됨", systemImage: "archivebox")
                        .font(.marune(.caption, weight: .semibold))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
            }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 12) {
                    Label(
                        item.title,
                        systemImage: item.kind == .project
                            ? "target"
                            : "arrow.triangle.2.circlepath"
                    )
                    .font(.marune(.headline))
                    .foregroundStyle(MaruneVisualFoundation.text)
                    RequiredLifeAreaPicker(
                        areas: viewModel.areas,
                        selection: Binding(
                            get: { viewModel.selection(for: item) },
                            set: { if let value = $0 { viewModel.select(areaID: value, for: item) } }
                        ),
                        onCreate: { createTarget = item }
                    )
                }
                .padding(16)
                .background(
                    archived
                        ? MaruneVisualFoundation.surface.opacity(0.62)
                        : MaruneVisualFoundation.surface,
                    in: RoundedRectangle(cornerRadius: 18)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 18)
                        .stroke(archived
                            ? MaruneVisualFoundation.border.opacity(0.6)
                            : MaruneVisualFoundation.border)
                }
            }
        }
    }
}
