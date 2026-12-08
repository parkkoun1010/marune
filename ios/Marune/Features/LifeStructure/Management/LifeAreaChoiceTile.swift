import SwiftUI

// A 카테고리's icon tile wherever a 카테고리 is offered as a choice or named as the one an item is in
// (2026-11-21): its icon in its color, as 관리 › 카테고리 draws it. One place makes it, so a 카테고리
// looks the same in every form and menu.

extension LifeAreaIconTile {
    /// The tile of a 카테고리 from what its record stores: `circle` for a 카테고리 with no icon, and the
    /// gray of no color for one with no color.
    init(symbolName: String?, colorHex: String?, size: CGFloat = 26) {
        self.init(
            symbolName: symbolName ?? "circle",
            color: colorHex.flatMap(LifeAreaColor.init(hex:)),
            size: size
        )
    }

    /// The tile as an item of a menu can take it. A menu takes an image, so the tile is drawn once and
    /// kept in its own colors instead of the menu's tint.
    @MainActor
    static func menuImage(
        symbolName: String?,
        color: LifeAreaColor?,
        size: CGFloat = 24,
        scale: CGFloat
    ) -> Image {
        let name = symbolName ?? "circle"
        let renderer = ImageRenderer(
            content: LifeAreaIconTile(symbolName: name, color: color, size: size)
        )
        renderer.scale = scale
        guard let image = renderer.uiImage else { return Image(systemName: name) }
        return Image(uiImage: image.withRenderingMode(.alwaysOriginal))
    }
}

/// The 카테고리 a 보호 일정 item, a routine, a 할 일, or an 일정 follows while it belongs to a project:
/// the one row the form shows in place of its choices, with the 카테고리's tile before its name. The
/// choices come back when the project does (2026-11-21).
struct LifeAreaLockedRow: View {
    let name: String
    let symbolName: String?
    let color: LifeAreaColor?
    let identifier: String

    var body: some View {
        HStack(spacing: 10) {
            LifeAreaIconTile(symbolName: symbolName ?? "circle", color: color, size: 28)
                .accessibilityHidden(true)
            Text(name)
                .font(.marune(.subheadline, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.text)
            Spacer(minLength: 8)
            Image(systemName: "link")
                .font(.marune(.caption, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.lavender)
                .accessibilityHidden(true)
        }
        .padding(12)
        .background(
            MaruneVisualFoundation.indigo.opacity(0.34),
            in: RoundedRectangle(cornerRadius: 14)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(MaruneVisualFoundation.lavender.opacity(0.65))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("카테고리")
        .accessibilityValue(name)
        .accessibilityIdentifier(identifier)
    }
}
