import SwiftUI

struct LifeAreaEditorView: View {
    let viewModel: LifeStructureViewModel
    let lifeArea: LifeArea?

    @Environment(\.dismiss) private var dismiss
    @State private var draft: LifeAreaEditorDraft

    init(viewModel: LifeStructureViewModel, lifeArea: LifeArea?) {
        self.viewModel = viewModel
        self.lifeArea = lifeArea
        // A new 카테고리 starts on the first preset no active 카테고리 uses (2026-11-21).
        _draft = State(
            initialValue: lifeArea.map(LifeAreaEditorDraft.init)
                ?? LifeAreaEditorDraft(color: viewModel.firstUnusedPreset)
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        // The tile 관리 › 카테고리 shows, in the draft's color, so it changes as soon as
                        // another color is picked below (2026-11-21).
                        LifeAreaIconField(
                            symbolName: $draft.symbolName,
                            color: draft.color,
                            identifier: "lifeAreaEditor.icon"
                        )
                        TextField("이름", text: $draft.name)
                            .accessibilityIdentifier("lifeAreaEditor.name")
                    }
                } header: {
                    Text("카테고리 정보")
                }
                .maruneListRowSurface()

                Section {
                    LifeAreaColorChoice(
                        selection: $draft.color,
                        usedByOthers: viewModel.colorsUsed(byOthersThan: lifeArea?.id)
                    )
                } header: {
                    Text("색")
                }
                .maruneListRowSurface()
            }
            .maruneListCanvas()
            .navigationTitle(lifeArea == nil ? "카테고리 추가" : "카테고리 편집")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("저장") {
                        let succeeded: Bool
                        if let lifeArea {
                            succeeded = viewModel.updateLifeArea(lifeArea, from: draft)
                        } else {
                            succeeded = viewModel.createLifeArea(from: draft)
                        }
                        if succeeded {
                            dismiss()
                        }
                    }
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("lifeAreaEditor.save")
                }
            }
        }
    }
}

/// The 색 row of the 카테고리 editor (2026-11-21): the eight presets as circles, then a rainbow ring
/// that opens the system color picker for any other color. Opacity is not offered: the kind of item
/// decides how strongly a color fills. The chosen preset has a ring and a check; a picked color
/// shows in the rainbow ring, which then has the ring. A dot under a preset says another active
/// 카테고리 uses it, and two may share a color.
private struct LifeAreaColorChoice: View {
    @Binding var selection: LifeAreaColor?
    let usedByOthers: Set<LifeAreaColor>

    /// For VoiceOver, in the order of the presets.
    private static let presetNames = ["파랑", "주황", "초록", "자주", "청록", "올리브", "보라", "와인"]
    private let swatchSize: CGFloat = 26

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(MaruneCategoryPalette.presets.enumerated()), id: \.offset) { index, preset in
                presetButton(preset, name: Self.presetNames[index])
                    .accessibilityIdentifier("lifeAreaEditor.color.preset.\(index)")
                    .frame(maxWidth: .infinity)
            }
            customPicker
                .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 4)
    }

    private var customColor: LifeAreaColor? {
        selection.flatMap { MaruneCategoryPalette.presets.contains($0) ? nil : $0 }
    }

    private func presetButton(_ preset: LifeAreaColor, name: String) -> some View {
        let isSelected = selection == preset
        let isUsed = usedByOthers.contains(preset)
        return Button {
            selection = preset
        } label: {
            VStack(spacing: 4) {
                Circle()
                    .fill(MaruneCategoryPalette.tileFill(preset))
                    .frame(width: swatchSize, height: swatchSize)
                    .overlay {
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(MaruneCategoryPalette.tileGlyph(preset))
                        }
                    }
                    .padding(3)
                    .overlay { selectionRing(isSelected) }
                usedDot(isUsed)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(isUsed ? "다른 카테고리가 쓰는 색" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var customPicker: some View {
        VStack(spacing: 4) {
            ColorPicker(
                "직접 고르기",
                selection: Binding(
                    get: { customColor.map(MaruneCategoryPalette.color) ?? MaruneVisualFoundation.surface },
                    set: { selection = LifeAreaColor(converting: $0) }
                ),
                supportsOpacity: false
            )
            .labelsHidden()
            .frame(width: swatchSize, height: swatchSize)
            .padding(3)
            .overlay { selectionRing(customColor != nil).allowsHitTesting(false) }
            .accessibilityAddTraits(customColor != nil ? .isSelected : [])
            .accessibilityIdentifier("lifeAreaEditor.color.custom")
            usedDot(false)
        }
    }

    private func selectionRing(_ isShown: Bool) -> some View {
        Circle()
            .strokeBorder(MaruneVisualFoundation.text, lineWidth: 2)
            .opacity(isShown ? 1 : 0)
    }

    /// The dot, or the space it takes, so every swatch stands at the same height.
    private func usedDot(_ isShown: Bool) -> some View {
        Circle()
            .fill(MaruneVisualFoundation.secondary)
            .frame(width: 4, height: 4)
            .opacity(isShown ? 1 : 0)
            .accessibilityHidden(true)
    }
}
