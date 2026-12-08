import Foundation

/// A 카테고리's color (2026-11-21, schema V9). It is stored on `LifeArea.colorHex` as "#RRGGBB", six
/// uppercase hex digits of an sRGB color; a 카테고리 without one draws neutral. Opacity is never part
/// of it: the kind of item drawn decides how strongly the color fills.
struct LifeAreaColor: Hashable, Sendable {
    let red: UInt8
    let green: UInt8
    let blue: UInt8

    init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Reads the one form Marune stores, "#" and six uppercase hex digits. Anything else is nil.
    init?(hex: String) {
        let characters = Array(hex.utf8)
        guard characters.count == 7, characters[0] == UInt8(ascii: "#") else { return nil }
        var bytes: [UInt8] = []
        for index in stride(from: 1, to: 7, by: 2) {
            guard let high = Self.hexDigit(characters[index]),
                  let low = Self.hexDigit(characters[index + 1]) else { return nil }
            bytes.append(high << 4 | low)
        }
        self.init(red: bytes[0], green: bytes[1], blue: bytes[2])
    }

    /// sRGB components, each clamped to 0...1 and rounded to the nearest of 256 steps. A color
    /// picked in the system picker may be in a wider space, so the caller converts it to sRGB
    /// first; whatever is still outside sRGB is clamped here.
    init(srgbRed red: Double, green: Double, blue: Double) {
        func byte(_ value: Double) -> UInt8 {
            guard value.isFinite else { return 0 }
            return UInt8((min(max(value, 0), 1) * 255).rounded())
        }
        self.init(red: byte(red), green: byte(green), blue: byte(blue))
    }

    var hex: String {
        String(format: "#%02X%02X%02X", red, green, blue)
    }

    private static func hexDigit(_ character: UInt8) -> UInt8? {
        switch character {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): character - UInt8(ascii: "0")
        case UInt8(ascii: "A")...UInt8(ascii: "F"): character - UInt8(ascii: "A") + 10
        default: nil
        }
    }

    /// The eight presets: the colors of the eight palette slots of 2026-11-20, in their order. Slot
    /// 0 is blue because the mockup 박건 saw drew 학업 in blue; the first four stay apart under
    /// color-vision simulation too (DESIGN.md).
    static let presets: [LifeAreaColor] = [
        LifeAreaColor(red: 27, green: 118, blue: 231), // #1B76E7 blue
        LifeAreaColor(red: 199, green: 64, blue: 7), // #C74007 orange
        LifeAreaColor(red: 6, green: 125, blue: 77), // #067D4D green
        LifeAreaColor(red: 173, green: 81, blue: 167), // #AD51A7 orchid
        LifeAreaColor(red: 25, green: 79, blue: 93), // #194F5D deep teal
        LifeAreaColor(red: 155, green: 133, blue: 43), // #9B852B olive
        LifeAreaColor(red: 88, green: 30, blue: 131), // #581E83 violet
        LifeAreaColor(red: 107, green: 29, blue: 42), // #6B1D2A wine
    ]

    /// The color a new 카테고리 takes: the first preset that no active 카테고리 uses, or nil when all
    /// eight are in use. A custom color equal to a preset counts as that preset.
    static func firstUnusedPreset(activeColorHexes: some Sequence<String?>) -> LifeAreaColor? {
        let used = Set(activeColorHexes.compactMap { $0 })
        return presets.first { !used.contains($0.hex) }
    }

    /// The colors that keep what a store drew before V9, when a 카테고리 took the slot of its place
    /// among the active ones: each active 카테고리 among the first eight in list order gets the
    /// preset of its place, and every other one, archived or past the eighth, gets none. The V8 → V9
    /// step and the restore of an older backup both use it.
    static func presetsKeepingTheListOrderLook(_ areas: [LifeAreaListOrder]) -> [UUID: LifeAreaColor] {
        let active = areas.filter { !$0.isArchived }.sorted(by: LifeAreaListOrder.precedes)
        // A repeated id is a broken package, which the integrity check refuses; it must not trap here.
        return Dictionary(zip(active.map(\.id), presets), uniquingKeysWith: { first, _ in first })
    }
}

/// What places a 카테고리 in the list of 관리 › 카테고리, the order `fetchLifeAreaList()` reads:
/// active ones before archived ones, then sort order, creation, and id.
struct LifeAreaListOrder: Equatable, Sendable {
    let id: UUID
    let isArchived: Bool
    let sortOrder: Int
    let createdAt: Date

    static func precedes(_ lhs: LifeAreaListOrder, _ rhs: LifeAreaListOrder) -> Bool {
        if lhs.isArchived != rhs.isArchived { return !lhs.isArchived }
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
