import SwiftUI

struct RequiredLifeAreaPicker: View {
    let areas: [LifeAreaResolutionArea]
    @Binding var selection: UUID?
    let onCreate: () -> Void
    let identifierPrefix: String

    @Environment(\.displayScale) private var displayScale

    init(
        areas: [LifeAreaResolutionArea],
        selection: Binding<UUID?>,
        onCreate: @escaping () -> Void,
        identifierPrefix: String = "requiredLifeAreaPicker"
    ) {
        self.areas = areas
        _selection = selection
        self.onCreate = onCreate
        self.identifierPrefix = identifierPrefix
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("카테고리")
                .font(.marune(.caption, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            Menu {
                // Each 카테고리 with its tile, the current one checked (2026-11-21).
                Picker("카테고리", selection: $selection) {
                    ForEach(areas) { area in
                        Label {
                            Text(area.name)
                        } icon: {
                            LifeAreaIconTile.menuImage(
                                symbolName: area.symbolName,
                                color: area.color,
                                scale: displayScale
                            )
                        }
                        .tag(Optional(area.id))
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    if let area = areas.first(where: { $0.id == selection }) {
                        LifeAreaIconTile(symbolName: area.symbolName ?? "circle", color: area.color, size: 26)
                            .accessibilityHidden(true)
                        Text(area.name)
                            .foregroundStyle(MaruneVisualFoundation.text)
                    } else {
                        Image(systemName: "square.grid.2x2")
                        Text("카테고리를 선택해 주세요")
                            .foregroundStyle(MaruneVisualFoundation.amber)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.lavender)
                }
                .padding(14)
                .background(MaruneVisualFoundation.surfaceRaised, in: RoundedRectangle(cornerRadius: 14))
                .overlay {
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(selection == nil
                            ? MaruneVisualFoundation.amber.opacity(0.7)
                            : MaruneVisualFoundation.border)
                }
            }
            .accessibilityIdentifier(identifierPrefix)

            Button(action: onCreate) {
                Label("새 카테고리 만들기", systemImage: "plus")
                    .font(.marune(.callout, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.lavender)
            }
            .accessibilityIdentifier("\(identifierPrefix).create")
        }
    }
}

/// The sheet that makes a 카테고리 where a project, a routine, or the 카테고리 연결 점검 needs one. The icon
/// is the tile before the name, which opens the icon picker as in the 카테고리 editor (2026-11-21).
struct NewLifeAreaSheet: View {
    /// The color the new 카테고리 will get, for the tile: the first preset no active 카테고리 uses. A
    /// caller that cannot know it passes nil, and the tile is the gray 관리 draws for no color.
    let color: LifeAreaColor?
    let onCreate: (String, String?) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    /// Nil until an icon is picked, so a 카테고리 made without one keeps no icon, as before.
    @State private var symbolName: String?
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        LifeAreaIconField(
                            symbolName: Binding(
                                get: { symbolName ?? "circle" },
                                set: { symbolName = $0 }
                            ),
                            color: color,
                            identifier: "newLifeArea.icon"
                        )
                        TextField("예: 연구, 창작, 여행", text: $name)
                            .foregroundStyle(MaruneVisualFoundation.text)
                            .accessibilityIdentifier("newLifeArea.name")
                    }
                } header: {
                    Text("카테고리 정보")
                } footer: {
                    Text("아이콘을 누르면 고를 수 있어요.")
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
                .maruneListRowSurface()
            }
            .maruneListCanvas()
            .scrollContentBackground(.hidden)
            .background(MaruneVisualFoundation.midnight)
            .navigationTitle("새 카테고리")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("만들기") {
                        isSaving = true
                        Task { @MainActor in
                            if await onCreate(name, symbolName) { dismiss() }
                            isSaving = false
                        }
                    }
                    .disabled(
                        isSaving
                            || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                    .accessibilityIdentifier("newLifeArea.confirm")
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
