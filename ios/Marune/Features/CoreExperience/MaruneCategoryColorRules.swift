import Foundation
import SwiftUI
import UIKit

/// A gamma-encoded sRGB color as 0–1 components, for the rules that keep any 카테고리 color
/// legible (2026-11-21). Contrast is WCAG 2; OKLab and OKLCH are Björn Ottosson's (2020).
struct MaruneRGB: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    init(_ red: Double, _ green: Double, _ blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(_ color: LifeAreaColor) {
        self.init(Double(color.red) / 255, Double(color.green) / 255, Double(color.blue) / 255)
    }

    var color: Color {
        Color(red: red, green: green, blue: blue)
    }

    /// Source-over in gamma-encoded sRGB, which is how iOS composites an opacity fill.
    func drawn(at alpha: Double, over base: MaruneRGB) -> MaruneRGB {
        MaruneRGB(
            alpha * red + (1 - alpha) * base.red,
            alpha * green + (1 - alpha) * base.green,
            alpha * blue + (1 - alpha) * base.blue
        )
    }

    var luminance: Double {
        0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue)
    }

    func contrast(with other: MaruneRGB) -> Double {
        let lighter = max(luminance, other.luminance)
        let darker = min(luminance, other.luminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    static func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    static func encoded(_ value: Double) -> Double {
        let value = min(max(value, 0), 1)
        return value <= 0.0031308 ? 12.92 * value : 1.055 * pow(value, 1 / 2.4) - 0.055
    }

    /// OKLCH lightness, chroma, and hue in degrees.
    var oklch: (lightness: Double, chroma: Double, hue: Double) {
        let r = Self.linear(red), g = Self.linear(green), b = Self.linear(blue)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bAxis = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let hue = (atan2(bAxis, a) * (180 / .pi)).truncatingRemainder(dividingBy: 360)
        return (lightness, (a * a + bAxis * bAxis).squareRoot(), hue < 0 ? hue + 360 : hue)
    }

    /// Linear sRGB components of an OKLCH color, which may lie outside 0...1.
    static func linearComponents(lightness: Double, chroma: Double, hue: Double) -> [Double] {
        let a = chroma * cos(hue * (.pi / 180))
        let b = chroma * sin(hue * (.pi / 180))
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        return [
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
        ]
    }
}

extension MaruneCategoryPalette {
    /// The `MaruneVisualFoundation` tokens the rules compute with, as values: `midnight`, the
    /// opaque base under every block and the dark ink; `surface`, Reflect's card (#141733); and
    /// `text` and `secondary`, the light text of blocks and the quiet text of 보호 일정.
    /// `MaruneCategoryPaletteTests` keeps them equal to the tokens.
    static let blockBase = MaruneRGB(0.02, 0.03, 0.10)
    static let reflectCard = MaruneRGB(0.08, 0.09, 0.20)
    static let lightText = MaruneRGB(0.95, 0.94, 0.99)
    static let quietText = MaruneRGB(0.62, 0.62, 0.76)
    static let darkInk = MaruneRGB(0.02, 0.03, 0.10)
    /// The gray 관리 shows for a 카테고리 with no color, #636366.
    static let noColor = MaruneRGB(99 / 255, 99 / 255, 102 / 255)

    /// The text rule (2026-11-21): on `color` filled at `fillOpacity` over the opaque base, the
    /// kind's light text stays when it reaches 4.5:1; under that, the dark ink is used if it reads
    /// better. Every preset keeps the light text at every strength (`MaruneCategoryPaletteTests`).
    static func usesDarkInk(on color: MaruneRGB, fillOpacity: Double, lightText: MaruneRGB) -> Bool {
        let drawn = color.drawn(at: fillOpacity, over: blockBase)
        let light = lightText.contrast(with: drawn)
        return light < 4.5 && darkInk.contrast(with: drawn) > light
    }

    /// How 관리 shows a 카테고리's color, in the icon of its section and the editor's swatches: as a
    /// 프로젝트 할 일 block fills it, at 0.80 over the opaque base, or the gray for none.
    static func tileFill(_ color: LifeAreaColor?) -> Color {
        (color.map(MaruneRGB.init) ?? noColor).drawn(at: projectTaskFill, over: blockBase).color
    }

    /// The glyph on `tileFill`, by the text rule.
    static func tileGlyph(_ color: LifeAreaColor?) -> Color {
        usesDarkInk(on: color.map(MaruneRGB.init) ?? noColor, fillOpacity: projectTaskFill, lightText: lightText)
            ? darkInk.color : lightText.color
    }

    /// The edge rule of Reflect (2026-11-21): a mark there sits on the card with no text on it, so it
    /// wants 3:1 against the card (WCAG 1.4.11). A color under that gets a 1pt edge inside the mark
    /// in the smallest OKLCH lightness lift of its own hue that reaches 3:1, in steps of 0.002, with
    /// the chroma cut only as far as sRGB needs. For the presets this gives exactly the edges of
    /// 2026-11-20: #396C7B, #824CB2, and #9E4C54. A color that reaches 3:1 has none.
    static func edge(for color: LifeAreaColor) -> LifeAreaColor? {
        let fill = MaruneRGB(color)
        guard fill.contrast(with: reflectCard) < 3 else { return nil }
        let start = fill.oklch
        var lightness = start.lightness
        while lightness < 1 {
            lightness += 0.002
            var chroma = start.chroma
            var linear = MaruneRGB.linearComponents(lightness: lightness, chroma: chroma, hue: start.hue)
            while !linear.allSatisfy({ (-1e-9)...(1 + 1e-9) ~= $0 }), chroma > 0 {
                chroma = max(0, chroma - 0.002)
                linear = MaruneRGB.linearComponents(lightness: lightness, chroma: chroma, hue: start.hue)
            }
            let candidate = LifeAreaColor(
                srgbRed: MaruneRGB.encoded(linear[0]),
                green: MaruneRGB.encoded(linear[1]),
                blue: MaruneRGB.encoded(linear[2])
            )
            if MaruneRGB(candidate).contrast(with: reflectCard) >= 3 { return candidate }
        }
        return LifeAreaColor(red: 255, green: 255, blue: 255)
    }
}

extension LifeAreaColor {
    /// A color picked in the system picker, in sRGB (2026-11-21). The picker may give a Display P3
    /// or extended-range color; it is converted to sRGB, and what still falls outside is clamped.
    init(converting color: Color) {
        let uiColor = UIColor(color)
        if let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
           let converted = uiColor.cgColor.converted(to: sRGB, intent: .defaultIntent, options: nil),
           let components = converted.components, components.count >= 3 {
            self.init(
                srgbRed: Double(components[0]),
                green: Double(components[1]),
                blue: Double(components[2])
            )
            return
        }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        self.init(srgbRed: Double(red), green: Double(green), blue: Double(blue))
    }
}
