import Testing
import UIKit
@testable import Marune

/// The icons the 카테고리 editor's picker lists (2026-11-21): six groups of eight SF Symbols, each
/// with a Korean label for VoiceOver.
@Suite("카테고리 아이콘 목록")
struct LifeAreaIconCatalogTests {
    private func isKorean(_ label: String) -> Bool {
        // Hangul syllables and spaces only, so a symbol name or an English word cannot be a label.
        !label.trimmingCharacters(in: .whitespaces).isEmpty
            && label.allSatisfy { $0 == " " || ("가"..."힣").contains($0) }
    }

    @Test("Six groups of eight, titled and ordered as 박건 approved")
    func sixGroupsOfEight() {
        #expect(LifeAreaIconCatalog.groups.map(\.title) == [
            "공부·일", "몸·건강", "음악·창작", "생활·관계", "이동·여가", "기타",
        ])
        for group in LifeAreaIconCatalog.groups {
            #expect(group.icons.count == 8, "\(group.title) has \(group.icons.count)")
        }
        #expect(LifeAreaIconCatalog.all.count == 48)
    }

    @Test("Every symbol exists on this iOS")
    func everySymbolExists() {
        for icon in LifeAreaIconCatalog.all {
            #expect(UIImage(systemName: icon.symbolName) != nil, "\(icon.symbolName) is not an SF Symbol here")
        }
    }

    @Test("No symbol, and no label, is listed twice")
    func nothingRepeats() {
        let symbols = LifeAreaIconCatalog.all.map(\.symbolName)
        #expect(Set(symbols).count == symbols.count)
        // Two icons that read alike would be one choice to a VoiceOver user.
        let labels = LifeAreaIconCatalog.all.map(\.label)
        #expect(Set(labels).count == labels.count)
    }

    @Test("Every icon has a Korean label, and none is a symbol name")
    func everyIconHasAKoreanLabel() {
        for icon in LifeAreaIconCatalog.all {
            #expect(isKorean(icon.label), "\(icon.symbolName) is labeled \"\(icon.label)\"")
        }
    }

    @Test("A stored symbol name finds its entry, and one outside the catalog finds none")
    func lookup() {
        #expect(LifeAreaIconCatalog.icon(for: "guitars.fill")?.label == "기타")
        #expect(LifeAreaIconCatalog.icon(for: "star.fill")?.label == "별")
        // First Run's 재정 is in the catalog as 돈, which replaced the card.
        #expect(LifeAreaIconCatalog.icon(for: "banknote.fill")?.label == "돈")
        // No twin in the catalog: the card that 돈 replaced, the fallback of a 카테고리 with no icon, a
        // typed name, and nothing. The picker lists each of them first, under 지금 아이콘.
        for outside in ["creditcard.fill", "circle", "sparkles.square.fill", "", ".fill"] {
            #expect(LifeAreaIconCatalog.icon(for: outside) == nil, "\(outside)")
        }
    }

    @Test("An outline icon and its filled form are one icon, and the six default 카테고리 find theirs")
    func outlineAndFilledFormsAreOneIcon() {
        // What the default 카테고리 store: paintpalette, graduationcap, heart, house, person.2, bed.double.
        let defaults = DefaultLifeAreaDrafts.all.map(\.symbolName)
        #expect(defaults.count == 6)
        for name in defaults {
            let entry = LifeAreaIconCatalog.icon(for: name)
            #expect(entry?.symbolName == "\(name).fill", "\(name) finds \(entry?.symbolName ?? "nothing")")
            // The lookup finds the entry; it does not change the stored name, and the filled form finds the same one.
            #expect(LifeAreaIconCatalog.icon(for: "\(name).fill") == entry)
        }
        // The other way round: an icon the catalog lists as an outline is found by its filled form.
        #expect(LifeAreaIconCatalog.icon(for: "pencil.fill")?.symbolName == "pencil")
        #expect(LifeAreaIconCatalog.icon(for: "sparkles.fill")?.symbolName == "sparkles")
        // Only a trailing ".fill" counts.
        #expect(LifeAreaIconCatalog.icon(for: "fill.heart") == nil)
        #expect(LifeAreaIconCatalog.icon(for: "heart.fill.fill") == nil)
    }

    @Test("No two icons are the same icon once a trailing .fill is ignored")
    func formsDoNotCollide() {
        let bases = LifeAreaIconCatalog.all.map { LifeAreaIconCatalog.base(of: $0.symbolName) }
        #expect(Set(bases).count == bases.count)
    }
}
