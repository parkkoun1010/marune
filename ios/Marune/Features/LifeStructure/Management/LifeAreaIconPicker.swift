import SwiftUI

/// An icon in a rounded square: the tile 관리 › 카테고리 draws at the head of each 카테고리, the
/// button that opens the icon picker in the 카테고리 editor, and a cell of the picker (2026-11-21).
struct LifeAreaIconTile: View {
    let symbolName: String
    let fill: Color
    let glyph: Color
    let size: CGFloat

    init(symbolName: String, fill: Color, glyph: Color, size: CGFloat = 26) {
        self.symbolName = symbolName
        self.fill = fill
        self.glyph = glyph
        self.size = size
    }

    /// A 카테고리's own tile: its color as a 프로젝트 할 일 block fills it, gray with none, and the
    /// glyph the text rule picks for that fill.
    init(symbolName: String, color: LifeAreaColor?, size: CGFloat = 26) {
        self.init(
            symbolName: symbolName,
            fill: MaruneCategoryPalette.tileFill(color),
            glyph: MaruneCategoryPalette.tileGlyph(color),
            size: size
        )
    }

    /// Every size keeps the corner of the 26pt tile in 관리, 7pt, in proportion.
    static func cornerRadius(forSize size: CGFloat) -> CGFloat {
        size * 7 / 26
    }

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: size / 2, weight: .semibold))
            .foregroundStyle(glyph)
            .frame(width: size, height: size)
            .background(
                fill,
                in: RoundedRectangle(cornerRadius: Self.cornerRadius(forSize: size), style: .continuous)
            )
    }
}

/// The sheet the 카테고리 editor, the new-카테고리 sheet, and the first setup open from their icon
/// tile (2026-11-21): the catalog's six groups as a grid. A tap sets the draft's icon and closes the
/// sheet; nothing is saved until the screen's own save. The current icon sits on the draft's color
/// tile with a ring, the others on a quiet raised surface, so what is chosen never rests on color
/// alone. An outline icon and its filled form are one icon: the six default 카테고리 store
/// `paintpalette`, and the sheet marks `paintpalette.fill` without changing the stored name. An icon
/// with no such twin in the catalog, such as a name typed before this picker or `circle`, is listed
/// first as 지금 아이콘, so the icon the tile shows is always in the sheet.
struct LifeAreaIconPicker: View {
    @Binding var symbolName: String
    let color: LifeAreaColor?

    @Environment(\.dismiss) private var dismiss

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
    private let tileSize: CGFloat = 56
    private let ringGap: CGFloat = 3

    private var current: String {
        symbolName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The catalog's icon for the current one, which may be its filled form.
    private var currentEntry: LifeAreaIconCatalog.Icon? {
        LifeAreaIconCatalog.icon(for: current)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if currentEntry == nil {
                        section("지금 아이콘", [LifeAreaIconCatalog.Icon(current, "지금 아이콘")])
                    }
                    ForEach(LifeAreaIconCatalog.groups, id: \.title) { group in
                        section(group.title, group.icons)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .navigationTitle("아이콘")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                        .accessibilityIdentifier("lifeAreaIcon.close")
                }
            }
        }
        .maruneAppVisualFoundation()
    }

    private func section(_ title: String, _ icons: [LifeAreaIconCatalog.Icon]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.marune(.subheadline, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.secondary)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(icons, id: \.symbolName) { icon in
                    cell(icon)
                }
            }
        }
    }

    private func cell(_ icon: LifeAreaIconCatalog.Icon) -> some View {
        let isCurrent = icon.symbolName == (currentEntry?.symbolName ?? current)
        return Button {
            symbolName = icon.symbolName
            dismiss()
        } label: {
            LifeAreaIconTile(
                symbolName: icon.symbolName,
                fill: isCurrent ? MaruneCategoryPalette.tileFill(color) : MaruneVisualFoundation.surfaceRaised,
                glyph: isCurrent ? MaruneCategoryPalette.tileGlyph(color) : MaruneVisualFoundation.text,
                size: tileSize
            )
            .padding(ringGap)
            .overlay {
                RoundedRectangle(
                    cornerRadius: LifeAreaIconTile.cornerRadius(forSize: tileSize) + ringGap,
                    style: .continuous
                )
                .strokeBorder(MaruneVisualFoundation.text, lineWidth: 2)
                .opacity(isCurrent ? 1 : 0)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(icon.label)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityIdentifier("lifeAreaIcon.\(icon.symbolName)")
    }
}

/// The icon tile with the chevron badge, as it sits before the name field of the 카테고리 editor, the
/// new-카테고리 sheet, and each row of the first setup (2026-11-21). A tap opens `LifeAreaIconPicker`.
/// The tile and the badge fill 44pt together, the size of a touch. `identifier` is the screen's own,
/// such as `lifeAreaEditor.icon`; the picker's cells are `lifeAreaIcon.<symbol name>` everywhere.
struct LifeAreaIconField: View {
    @Binding var symbolName: String
    let color: LifeAreaColor?
    let identifier: String

    @State private var showsPicker = false

    var body: some View {
        Button {
            showsPicker = true
        } label: {
            LifeAreaIconTile(symbolName: symbolName, color: color, size: 40)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(MaruneVisualFoundation.midnight)
                        .frame(width: 16, height: 16)
                        .background(MaruneVisualFoundation.text, in: Circle())
                        .overlay { Circle().strokeBorder(MaruneVisualFoundation.surface, lineWidth: 2) }
                        .offset(x: 4, y: 4)
                }
                .frame(width: 44, height: 44, alignment: .topLeading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // For VoiceOver the icon is named by its catalog label; one with no twin in the catalog has none.
        .accessibilityLabel("아이콘")
        .accessibilityValue(LifeAreaIconCatalog.icon(for: symbolName)?.label ?? "")
        .accessibilityIdentifier(identifier)
        .sheet(isPresented: $showsPicker) {
            LifeAreaIconPicker(symbolName: $symbolName, color: color)
        }
    }
}
