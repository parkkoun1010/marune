import CoreText
import SwiftUI
import UIKit

/// Marune type: MaruBuri for large display titles, SUIT for everything else,
/// the same pairing as the landing page. Sizes follow the system text styles and
/// scale with Dynamic Type. Only Regular, Medium, and SemiBold ship, so bolder
/// weights use SemiBold.
enum MaruneTypography {
    static func font(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        let size = pointSize(style)
        if style == .largeTitle {
            let name = weight == .regular ? "MaruBuriot-Regular" : "MaruBuriot-SemiBold"
            return .custom(name, size: size, relativeTo: style)
        }
        return .custom(suitName(weight ?? defaultWeight(style)), size: size, relativeTo: style)
    }

    static func suitName(_ weight: Font.Weight) -> String {
        switch weight {
        case .medium: "SUIT-Medium"
        case .semibold, .bold, .heavy, .black: "SUIT-SemiBold"
        default: "SUIT-Regular"
        }
    }

    private static func defaultWeight(_ style: Font.TextStyle) -> Font.Weight {
        style == .headline ? .semibold : .regular
    }

    private static func pointSize(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline, .body: 17
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        @unknown default: 17
        }
    }
}

extension Font {
    static func marune(_ style: Font.TextStyle, weight: Font.Weight? = nil) -> Font {
        MaruneTypography.font(style, weight: weight)
    }

    /// For the few tiny labels drawn at a fixed size inside dense grids.
    static func marune(fixedSize size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom(MaruneTypography.suitName(weight), fixedSize: size)
    }
}

@MainActor
enum MaruneFontRegistrar {
    private static let files = [
        ("MaruBuri", "MaruBuri-Regular"),
        ("MaruBuri", "MaruBuri-SemiBold"),
        ("SUIT", "SUIT-Regular"),
        ("SUIT", "SUIT-Medium"),
        ("SUIT", "SUIT-SemiBold")
    ]

    private static let registration: Void = {
        for (family, filename) in files {
            let subdirectory = "MaruneAppResources/Fonts/\(family)"
            guard let url = Bundle.main.url(
                forResource: filename,
                withExtension: "otf",
                subdirectory: subdirectory
            ) else {
                assertionFailure("Missing Marune font: \(subdirectory)/\(filename).otf")
                continue
            }
            var error: Unmanaged<CFError>?
            _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
        }
        // UIKit draws navigation titles, bar buttons, and segmented controls itself.
        if let title = UIFont(name: "SUIT-SemiBold", size: 17),
           let largeTitle = UIFont(name: "MaruBuriot-SemiBold", size: 34),
           let button = UIFont(name: "SUIT-Medium", size: 17),
           let segment = UIFont(name: "SUIT-Medium", size: 13) {
            UINavigationBar.appearance().titleTextAttributes = [.font: title]
            UINavigationBar.appearance().largeTitleTextAttributes = [.font: largeTitle]
            UIBarButtonItem.appearance().setTitleTextAttributes([.font: button], for: .normal)
            UIBarButtonItem.appearance().setTitleTextAttributes([.font: button], for: .highlighted)
            UISegmentedControl.appearance().setTitleTextAttributes([.font: segment], for: .normal)
        }
    }()

    /// Registers once per process; call before the first view appears.
    static func register() {
        _ = registration
    }
}

enum MaruneVisualFoundation {
    static let midnight = Color(red: 0.02, green: 0.03, blue: 0.10)
    static let deep = Color(red: 0.04, green: 0.06, blue: 0.16)
    static let surface = Color(red: 0.08, green: 0.09, blue: 0.20)
    static let surfaceRaised = Color(red: 0.11, green: 0.12, blue: 0.26)
    static let border = Color(red: 0.19, green: 0.20, blue: 0.34)
    static let text = Color(red: 0.95, green: 0.94, blue: 0.99)
    static let secondary = Color(red: 0.62, green: 0.62, blue: 0.76)
    static let amber = Color(red: 1.00, green: 0.70, blue: 0.30)
    static let lavender = Color(red: 0.64, green: 0.48, blue: 1.00)
    static let indigo = Color(red: 0.30, green: 0.26, blue: 0.76)
    static let slate = Color(red: 0.48, green: 0.55, blue: 0.77)
    static let success = Color(red: 0.38, green: 0.82, blue: 0.66)
    static let danger = Color(red: 0.96, green: 0.40, blue: 0.48)
    /// A neutral gray for a block that was not done, #6B7396. It is not red, and it is not
    /// `slate`, which stands for fixed reality on the timeline.
    static let notDone = Color(red: 107 / 255, green: 115 / 255, blue: 150 / 255)

    /// The neutral color of Reflect's share of time, #7A8CC4, for a 카테고리 with no color to draw: an
    /// archived one, or one with none. Plan's own neutral for work is `indigo`, but on the card
    /// (#141733) that is 2.4:1 and 10.2 ΔE from violet's edge shade, so Reflect keeps this one,
    /// which is 5.31:1.
    static let otherArea = Color(red: 122 / 255, green: 140 / 255, blue: 196 / 255)
    /// An empty bar of the share of time, #262949.
    static let shareTrack = Color(red: 38 / 255, green: 41 / 255, blue: 73 / 255)

    /// The color of an area in Reflect's share of time: the one Plan's timeline draws for it, and
    /// the neutral `otherArea` for one with no color.
    static func areaColor(_ color: LifeAreaColor?) -> Color {
        color.map(MaruneCategoryPalette.color) ?? otherArea
    }

    static let background = LinearGradient(
        colors: [midnight, deep, midnight],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let coreGradient = LinearGradient(
        colors: [Color(red: 1.00, green: 0.80, blue: 0.45), amber],
        startPoint: .leading,
        endPoint: .trailing
    )
}

/// The colors of 카테고리 on the timeline and in Reflect's share of time. Since 2026-11-21 each
/// 카테고리 stores its color (`LifeAreaColor`, schema V9): one of the eight presets or any color the
/// user picks, and two may share one. An active 카테고리 draws it; an archived or unknown one, or
/// one with none, draws neutral. Hue says which 카테고리; fill strength, border, and icon say what
/// kind of item it is. The rules that keep any color legible are in `MaruneCategoryColorRules.swift`.
enum MaruneCategoryPalette {
    /// The colors the editor offers first: the eight slots of 2026-11-20, in their order. #1B76E7
    /// blue, #C74007 orange, #067D4D green, #AD51A7 orchid, #194F5D deep teal, #9B852B olive,
    /// #581E83 violet, #6B1D2A wine. The first four stay apart under protan, deutan, and tritan
    /// simulation too. None reads as amber, lavender, indigo, slate, success, or danger. The checks
    /// and their numbers are in DESIGN.md and `MaruneCategoryPaletteTests`.
    static var presets: [LifeAreaColor] { LifeAreaColor.presets }

    /// Fill strengths by kind: a 프로젝트 할 일, a 루틴, a 할 일 or an 일정, and a 보호 일정, which
    /// stays quieter than any planned work.
    static let projectTaskFill = 0.80
    static let routineFill = 0.52
    static let taskFill = 0.30
    static let protectedFill = 0.18

    static func color(_ color: LifeAreaColor) -> Color {
        MaruneRGB(color).color
    }
}

struct MaruneBackground: View {
    var body: some View {
        ZStack {
            MaruneVisualFoundation.background
            RadialGradient(
                colors: [MaruneVisualFoundation.indigo.opacity(0.20), .clear],
                center: .topTrailing,
                startRadius: 10,
                endRadius: 430
            )
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// Apply to the ScrollView of Now, Plan and Reflect. Once the large title has scrolled
    /// up under the toolbar, an opaque bar fades in behind the status bar and toolbar, like
    /// the bottom bar: midnight with a 1pt border, and `title` small and centered. A screen
    /// without toolbar items has no toolbar row in its top safe area, so it passes
    /// `hasToolbar: false` and the bar adds that row below the status bar.
    func maruneTopBar(title: String, hasToolbar: Bool = true) -> some View {
        modifier(MaruneTopBar(title: title, hasToolbar: hasToolbar))
    }

    /// The same, only while `isEnabled`: the planning screen has it at Plan's root alone.
    @ViewBuilder
    func maruneTopBar(title: String, hasToolbar: Bool, isEnabled: Bool) -> some View {
        if isEnabled {
            modifier(MaruneTopBar(title: title, hasToolbar: hasToolbar))
        } else {
            self
        }
    }
}

private struct MaruneTopBar: ViewModifier {
    let title: String
    let hasToolbar: Bool
    @State private var isShown = false
    /// The scroll distance at which the large title is entirely under the toolbar: the
    /// 10pt top margin plus a large-title line, scaled with the title.
    @ScaledMetric(relativeTo: .largeTitle) private var titleScroll: CGFloat = 52

    /// The iOS 26 toolbar is 54pt tall, with its 44pt buttons in the upper part.
    private let toolbarHeight: CGFloat = 54
    private let toolbarButtonHeight: CGFloat = 44

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top >= titleScroll
            } action: { _, scrolled in
                isShown = scrolled
            }
            .safeAreaInset(edge: .top, spacing: 0) { bar }
    }

    /// Zero height, so nothing moves. It sits on the bottom edge of the toolbar, and the
    /// background grows from there over the whole top safe area (status bar and toolbar).
    /// The toolbar-sized part with the border and the title is drawn upward from that edge,
    /// or downward from it where the screen has no toolbar of its own. The title is
    /// centered in the row of the buttons.
    private var bar: some View {
        Color.clear
            .frame(height: 0)
            .overlay(alignment: .bottom) {
                MaruneVisualFoundation.midnight
                    .overlay(alignment: .top) {
                        // Drawn, not a Text view: XCUITest still lists a Text that is hidden
                        // from accessibility, and the large title must stay the only static
                        // text with this label.
                        Canvas { context, size in
                            context.draw(
                                Text(title)
                                    .font(.marune(.headline))
                                    .foregroundStyle(MaruneVisualFoundation.text),
                                at: CGPoint(x: size.width / 2, y: size.height / 2)
                            )
                        }
                        .padding(.horizontal, 72)
                        .frame(height: toolbarButtonHeight)
                    }
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(MaruneVisualFoundation.border).frame(height: 1)
                    }
                    .frame(height: toolbarHeight)
                    .offset(y: hasToolbar ? 0 : toolbarHeight)
            }
            .background(MaruneVisualFoundation.midnight, ignoresSafeAreaEdges: .top)
            .opacity(isShown ? 1 : 0)
            .animation(.smooth(duration: 0.2), value: isShown)
            // While it shows it covers content, so it takes the touches the content would get.
            .allowsHitTesting(isShown)
            .accessibilityHidden(true)
    }
}

extension View {
    /// For a screen pushed onto a navigation stack, whose inline title and back button stay the
    /// system's: the top bar of `maruneTopBar`, always shown. The status bar and the navigation
    /// bar are opaque midnight, so rows that scroll up under them never show, with a 1pt border
    /// line under them. On iOS 26 the system's own bar background draws opaque in a given color,
    /// but it draws no line, so the line hangs from the bottom edge of the bar here, over the
    /// content, in a view with no height that moves nothing.
    func maruneOpaqueNavigationBar() -> some View {
        toolbarBackground(MaruneVisualFoundation.midnight, for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear
                    .frame(height: 0)
                    .overlay(alignment: .top) {
                        Rectangle().fill(MaruneVisualFoundation.border).frame(height: 1)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }
}

extension View {
    func maruneAppVisualFoundation() -> some View {
        MaruneFontRegistrar.register()
        return self.preferredColorScheme(.dark)
            .tint(MaruneVisualFoundation.amber)
            .font(.marune(.body))
            .background { MaruneBackground() }
    }

    /// Puts a List or Form on the Marune canvas. Its rows take `maruneListRowSurface()`.
    /// Text follows the Marune text color, so `.secondary` derives from it too.
    func maruneListCanvas() -> some View {
        scrollContentBackground(.hidden)
            .foregroundStyle(MaruneVisualFoundation.text)
            .background { MaruneBackground() }
    }

    func maruneListRowSurface() -> some View {
        listRowBackground(MaruneVisualFoundation.surface.opacity(0.92))
            .listRowSeparatorTint(MaruneVisualFoundation.border)
    }
}

struct MaruneSurface<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(MaruneVisualFoundation.surface.opacity(0.92))
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .stroke(MaruneVisualFoundation.border.opacity(0.75), lineWidth: 1)
                    }
            )
    }
}

struct MaruneIruAvatar: View {
    let size: CGFloat

    var body: some View {
        Image("Iru")
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay { Circle().stroke(MaruneVisualFoundation.lavender.opacity(0.5)) }
            .shadow(color: MaruneVisualFoundation.lavender.opacity(0.35), radius: 10)
            .accessibilityLabel("Iru")
    }
}

struct MaruneIruMessage: View {
    let message: String

    var body: some View {
        HStack(spacing: 12) {
            MaruneIruAvatar(size: 48)
            Text(message)
                .font(.marune(.callout))
                .foregroundStyle(MaruneVisualFoundation.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(MaruneVisualFoundation.surface.opacity(0.86))
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(MaruneVisualFoundation.lavender.opacity(0.24))
                }
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("core.iru.message")
    }
}

struct MarunePrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.marune(.headline))
            .foregroundStyle(MaruneVisualFoundation.midnight)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(MaruneVisualFoundation.coreGradient)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.45)
    }
}

struct MaruneSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.marune(.subheadline, weight: .semibold))
            .foregroundStyle(MaruneVisualFoundation.lavender)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(MaruneVisualFoundation.surfaceRaised.opacity(0.72))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(MaruneVisualFoundation.border.opacity(0.9))
                    }
            )
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.45)
    }
}
