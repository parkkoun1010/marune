import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Marune

/// The colors of 카테고리 on the timeline and in Reflect: the presets and the checks they must pass
/// (2026-11-20), and since 2026-11-21, when a 카테고리 stores any color, the rules that keep every
/// color legible: the text on a block and the edge of a Reflect mark. The color-vision deficiency
/// numbers are in DESIGN.md. The math here is written again on purpose, apart from the app's.
@Suite("카테고리 palette")
struct MaruneCategoryPaletteTests {
    // MARK: the presets, and the look a store keeps from before V9

    @Test("Before V9 a 카테고리 drew the slot of its place; the colors V9 gives keep that look")
    func presetsKeepTheListOrderLook() {
        let ids = (0..<4).map { _ in UUID() }
        let created = Date(timeIntervalSince1970: 1_800_000_000)
        func area(_ index: Int, order: Int, archived: Bool = false) -> LifeAreaListOrder {
            LifeAreaListOrder(id: ids[index], isArchived: archived, sortOrder: order, createdAt: created)
        }
        let presets = MaruneCategoryPalette.presets
        let colors = LifeAreaColor.presetsKeepingTheListOrderLook([
            area(0, order: 0), area(1, order: 1), area(2, order: 2), area(3, order: 3),
        ])
        #expect(colors == [ids[0]: presets[0], ids[1]: presets[1], ids[2]: presets[2], ids[3]: presets[3]])
        // The color went with the place, so a store listed in another order keeps that order's colors.
        let reordered = LifeAreaColor.presetsKeepingTheListOrderLook([
            area(1, order: 0), area(0, order: 1), area(2, order: 2), area(3, order: 3),
        ])
        #expect(reordered[ids[1]] == presets[0])
        #expect(reordered[ids[0]] == presets[1])
        // An archived 카테고리 had no slot and takes no color, and the ones after it close up.
        let withArchived = LifeAreaColor.presetsKeepingTheListOrderLook([
            area(0, order: 0), area(1, order: 1, archived: true), area(2, order: 2),
        ])
        #expect(withArchived == [ids[0]: presets[0], ids[2]: presets[1]])
        #expect(colors[UUID()] == nil)
    }

    @Test("Places past the eighth had no color and take none")
    func placesPastThePaletteTakeNone() {
        let ids = (0..<10).map { _ in UUID() }
        let created = Date(timeIntervalSince1970: 1_800_000_000)
        let colors = LifeAreaColor.presetsKeepingTheListOrderLook(ids.enumerated().map {
            LifeAreaListOrder(id: $1, isArchived: false, sortOrder: $0, createdAt: created)
        })
        #expect(colors.count == 8)
        #expect(colors[ids[7]] == MaruneCategoryPalette.presets[7])
        #expect(colors[ids[8]] == nil)
        #expect(colors[ids[9]] == nil)
    }

    @Test("The presets are the eight slots of 2026-11-20, in order")
    func presetsAreTheSlots() {
        #expect(MaruneCategoryPalette.presets.map(\.hex) == [
            "#1B76E7", "#C74007", "#067D4D", "#AD51A7", "#194F5D", "#9B852B", "#581E83", "#6B1D2A",
        ])
        for preset in MaruneCategoryPalette.presets {
            let drawn = components(MaruneCategoryPalette.color(preset))
            #expect(abs(drawn.0 - Double(preset.red) / 255) < 0.0001, "\(preset.hex)")
            #expect(abs(drawn.1 - Double(preset.green) / 255) < 0.0001, "\(preset.hex)")
            #expect(abs(drawn.2 - Double(preset.blue) / 255) < 0.0001, "\(preset.hex)")
        }
    }

    // MARK: checks of the presets

    @Test("Every preset keeps the light text in every kind: at 0.80, 0.52, and 0.30 the text, at 0.18 the quiet text, 4.5:1 or more")
    func presetsKeepTheLightText() {
        let text = components(MaruneVisualFoundation.text)
        let quiet = components(MaruneVisualFoundation.secondary)
        let midnight = components(MaruneVisualFoundation.midnight)
        #expect(MaruneCategoryPalette.presets.count == 8)
        let kinds: [(ScheduleCalendarBlockCategory, Double, RGB)] = [
            (.projectTask, 0.80, text), (.routine, 0.52, text), (.standaloneTask, 0.30, text),
            (.fixedEvent, 0.30, text), (.lifeFrame, 0.18, quiet),
        ]
        for preset in MaruneCategoryPalette.presets {
            for (kind, alpha, light) in kinds {
                let drawn = over(rgb(preset), alpha: alpha, midnight)
                #expect(contrast(light, drawn) >= 4.5, "\(preset.hex) \(kind): \(contrast(light, drawn))")
                let style = ScheduleBlockStyle.of(kind, color: preset)
                #expect(style.fillOpacity == alpha)
                #expect(!style.usesDarkInk(kind), "\(preset.hex) \(kind) takes the dark ink")
            }
        }
    }

    @Test("Every two presets are at least 15 apart, and each preset at least 10 from every reserved color")
    func normalVisionDistances() {
        let presets = MaruneCategoryPalette.presets.map(rgb)
        for i in presets.indices {
            for j in presets.indices where j > i {
                #expect(distance(presets[i], presets[j]) >= 15, "presets \(i), \(j): \(distance(presets[i], presets[j]))")
            }
        }
        let reserved: [(String, Color)] = [
            ("amber", MaruneVisualFoundation.amber),
            ("lavender", MaruneVisualFoundation.lavender),
            ("indigo", MaruneVisualFoundation.indigo),
            ("slate", MaruneVisualFoundation.slate),
            ("success", MaruneVisualFoundation.success),
            ("danger", MaruneVisualFoundation.danger),
        ]
        for (index, preset) in presets.enumerated() {
            for (name, color) in reserved {
                let value = distance(preset, components(color))
                #expect(value >= 10, "preset \(index) and \(name): \(value)")
            }
        }
    }

    @Test("The first preset is a clear blue, as the mockup drew 학업")
    func firstPresetIsBlue() {
        let (l, a, b) = oklab(rgb(MaruneCategoryPalette.presets[0]))
        let hue = atan2(b, a) * 180 / .pi
        let chroma = (a * a + b * b).squareRoot()
        #expect(l > 0.5)
        #expect((240...270).contains(hue < 0 ? hue + 360 : hue))
        #expect(chroma > 0.15)
    }

    // MARK: the rules for any color (2026-11-21)

    @Test("The rules compute with the tokens the app draws")
    func rulesUseTheTokens() {
        func same(_ value: MaruneRGB, _ color: Color, _ name: String) {
            let token = components(color)
            #expect(abs(value.red - token.0) < 0.0001 && abs(value.green - token.1) < 0.0001
                && abs(value.blue - token.2) < 0.0001, "\(name)")
        }
        same(MaruneCategoryPalette.blockBase, MaruneVisualFoundation.midnight, "base")
        same(MaruneCategoryPalette.darkInk, MaruneVisualFoundation.midnight, "ink")
        same(MaruneCategoryPalette.reflectCard, MaruneVisualFoundation.surface, "card")
        same(MaruneCategoryPalette.lightText, MaruneVisualFoundation.text, "text")
        same(MaruneCategoryPalette.quietText, MaruneVisualFoundation.secondary, "quiet text")
        #expect(ScheduleCalendarBlockCategory.lifeFrame.lightText == MaruneCategoryPalette.quietText)
        #expect(ScheduleCalendarBlockCategory.projectTask.lightText == MaruneCategoryPalette.lightText)
    }

    @Test("On a light picked color the text turns to the dark ink where the light text is under 4.5:1 and the ink reads better")
    func textRuleOnPickedColors() {
        let text = components(MaruneVisualFoundation.text)
        let midnight = components(MaruneVisualFoundation.midnight)
        func inks(_ hex: String, _ alpha: Double) -> (usesInk: Bool, light: Double, dark: Double) {
            let color = LifeAreaColor(hex: hex)!
            let drawn = over(rgb(color), alpha: alpha, midnight)
            let usesInk = MaruneCategoryPalette.usesDarkInk(
                on: MaruneRGB(color), fillOpacity: alpha, lightText: MaruneCategoryPalette.lightText
            )
            return (usesInk, contrast(text, drawn), contrast(midnight, drawn))
        }
        // A yellow: the ink at 0.80, where the light text is 2.0:1.
        let yellowStrong = inks("#F4D35E", 0.80)
        #expect(yellowStrong.light < 4.5 && yellowStrong.dark > yellowStrong.light)
        #expect(yellowStrong.usesInk)
        // At 0.52 both are under 4.5:1 and the light text reads a little better, so it stays.
        let yellowRoutine = inks("#F4D35E", 0.52)
        #expect(yellowRoutine.light < 4.5 && yellowRoutine.dark < yellowRoutine.light)
        #expect(!yellowRoutine.usesInk)
        // At 0.30 the light text is far above 4.5:1.
        #expect(!inks("#F4D35E", 0.30).usesInk)
        // White: the ink at 0.80 and 0.52, the light text at 0.30.
        #expect(inks("#FFFFFF", 0.80).usesInk)
        #expect(inks("#FFFFFF", 0.52).usesInk)
        #expect(!inks("#FFFFFF", 0.30).usesInk)
        // Two grays a step apart around the turn: the one where the ink reads better takes it.
        let lighter = inks("#8E8E8E", 0.80), darker = inks("#8A8A8A", 0.80)
        #expect(lighter.light < 4.5 && lighter.dark > lighter.light && lighter.usesInk)
        #expect(darker.light < 4.5 && darker.dark < darker.light && !darker.usesInk)
        // The neutrals never take the ink, and the style says so for every kind.
        let white = LifeAreaColor(hex: "#FFFFFF")!
        #expect(ScheduleBlockStyle.of(.projectTask, color: white).usesDarkInk(.projectTask))
        #expect(!ScheduleBlockStyle.of(.projectTask, color: nil).usesDarkInk(.projectTask))
        #expect(!ScheduleBlockStyle.of(.lifeFrame, color: white).usesDarkInk(.lifeFrame))
        #expect(!ScheduleBlockStyle.of(.external, color: white).usesDarkInk(.external))
    }

    @Test("The Reflect edge of the presets is exactly the edge of 2026-11-20")
    func presetEdgesAreTheEarlierOnes() {
        let card = components(MaruneVisualFoundation.surface)
        let edges = MaruneCategoryPalette.presets.map { MaruneCategoryPalette.edge(for: $0)?.hex }
        #expect(edges == [nil, nil, nil, nil, "#396C7B", nil, "#824CB2", "#9E4C54"])
        for preset in MaruneCategoryPalette.presets {
            if let edge = MaruneCategoryPalette.edge(for: preset) {
                #expect(contrast(rgb(preset), card) < 3)
                #expect(contrast(rgb(edge), card) >= 3)
            } else {
                #expect(contrast(rgb(preset), card) >= 3)
            }
        }
    }

    /// The expected edges are what the script that found the 2026-11-20 edges gives for these colors
    /// (b18's lift, written again in Python for b21), so they also say the lift is the smallest.
    @Test("A picked color under 3:1 on the card gets the smallest lift of its own hue that reaches 3:1")
    func pickedEdgesLiftTheirOwnHue() {
        let card = components(MaruneVisualFoundation.surface)
        for (fill, expected) in [("#0000FF", "#1350FF"), ("#400000", "#985248"), ("#2B1B4F", "#6B5D97"),
                                 ("#000000", "#656565")] {
            let color = LifeAreaColor(hex: fill)!
            let edge = MaruneCategoryPalette.edge(for: color)
            #expect(edge?.hex == expected, "\(fill): \(edge?.hex ?? "none")")
            guard let edge else { continue }
            #expect(contrast(rgb(edge), card) >= 3, "\(fill)")
            let before = oklch(rgb(color)), after = oklch(rgb(edge))
            #expect(after.l > before.l, "\(fill)")
            if before.c > 0.02 {
                #expect(abs(after.h - before.h) < 1, "\(fill): hue \(before.h) → \(after.h)")
            }
        }
        // A color that reaches 3:1 has no edge.
        #expect(MaruneCategoryPalette.edge(for: LifeAreaColor(hex: "#2A9D8F")!) == nil)
        #expect(MaruneCategoryPalette.edge(for: LifeAreaColor(hex: "#FFFFFF")!) == nil)
    }

    // MARK: color math: sRGB, WCAG 2 luminance, and OKLab (Björn Ottosson, 2020)

    private typealias RGB = (Double, Double, Double)

    private func rgb(_ color: LifeAreaColor) -> RGB {
        (Double(color.red) / 255, Double(color.green) / 255, Double(color.blue) / 255)
    }

    private func components(_ color: Color) -> RGB {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return (Double(red), Double(green), Double(blue))
    }

    /// Source-over in gamma-encoded sRGB, as iOS composites an opacity fill.
    private func over(_ top: RGB, alpha: Double, _ bottom: RGB) -> RGB {
        (alpha * top.0 + (1 - alpha) * bottom.0,
         alpha * top.1 + (1 - alpha) * bottom.1,
         alpha * top.2 + (1 - alpha) * bottom.2)
    }

    private func linear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private func luminance(_ c: RGB) -> Double {
        0.2126 * linear(c.0) + 0.7152 * linear(c.1) + 0.0722 * linear(c.2)
    }

    private func contrast(_ a: RGB, _ b: RGB) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private func oklab(_ c: RGB) -> (Double, Double, Double) {
        let r = linear(c.0), g = linear(c.1), b = linear(c.2)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    private func oklch(_ c: RGB) -> (l: Double, c: Double, h: Double) {
        let (l, a, b) = oklab(c)
        let hue = atan2(b, a) * 180 / .pi
        return (l, (a * a + b * b).squareRoot(), hue < 0 ? hue + 360 : hue)
    }

    /// OKLab Euclidean distance × 100.
    private func distance(_ a: RGB, _ b: RGB) -> Double {
        let x = oklab(a), y = oklab(b)
        return 100 * ((x.0 - y.0) * (x.0 - y.0) + (x.1 - y.1) * (x.1 - y.1) + (x.2 - y.2) * (x.2 - y.2)).squareRoot()
    }
}
