import Foundation
import SwiftData
import SwiftUI
import Testing
@testable import Marune

/// A 카테고리's stored color (2026-11-21, schema V9): the one form it is stored in, the color a picked
/// one becomes, and the color a new 카테고리 takes.
@Suite("카테고리 색 값")
struct LifeAreaColorValueTests {
    @Test("A color is stored as # and six uppercase hex digits, and only that form reads back")
    func hexForm() {
        let color = LifeAreaColor(red: 0x2A, green: 0x9D, blue: 0x8F)
        #expect(color.hex == "#2A9D8F")
        #expect(LifeAreaColor(hex: "#2A9D8F") == color)
        #expect(LifeAreaColor(hex: "#000000") == LifeAreaColor(red: 0, green: 0, blue: 0))
        #expect(LifeAreaColor(hex: "#FFFFFF") == LifeAreaColor(red: 255, green: 255, blue: 255))
        for malformed in ["#2a9d8f", "2A9D8F", "#2A9D8", "#2A9D8F0", "#2A9D8G", "", "#", "학업", "#2A9D8FFF"] {
            #expect(LifeAreaColor(hex: malformed) == nil, "\(malformed)")
        }
        for preset in LifeAreaColor.presets {
            #expect(LifeAreaColor(hex: preset.hex) == preset)
        }
    }

    @Test("sRGB components are clamped to 0...1 and rounded to the nearest step")
    func componentsAreClampedAndRounded() {
        #expect(LifeAreaColor(srgbRed: 1.2, green: -0.1, blue: 0.5).hex == "#FF0080")
        #expect(LifeAreaColor(srgbRed: 0.1645, green: 0.6157, blue: 0.5608).hex == "#2A9D8F")
        #expect(LifeAreaColor(srgbRed: .nan, green: .infinity, blue: -.infinity).hex == "#000000")
    }

    /// The system picker cannot be driven reliably in a UI test, so the custom path is checked here:
    /// whatever color the picker gives is stored as sRGB.
    @Test("A picked color is converted to sRGB and clamped before it is stored")
    func pickedColorsBecomeSRGB() {
        #expect(LifeAreaColor(converting: Color(.sRGB, red: 0x2A / 255, green: 0x9D / 255, blue: 0x8F / 255)).hex
            == "#2A9D8F")
        #expect(LifeAreaColor(converting: Color(.sRGB, white: 0.5)).hex == "#808080")
        // An extended-range color keeps what sRGB can show.
        #expect(LifeAreaColor(converting: Color(.sRGB, red: 1.2, green: -0.1, blue: 0.5)).hex == "#FF0080")
        // Display P3's pure red lies outside sRGB: it becomes sRGB's red.
        let p3Red = LifeAreaColor(converting: Color(.displayP3, red: 1, green: 0, blue: 0))
        #expect(p3Red.red == 255)
        #expect(p3Red.green <= 2 && p3Red.blue <= 2, "\(p3Red.hex)")
        // A P3 color inside sRGB comes back as that sRGB color, give or take a step.
        let inside = LifeAreaColor(converting: Color(.displayP3, red: 0.4, green: 0.5, blue: 0.6))
        // Display P3 → linear → sRGB, both D65 (worked out by hand: 95.1, 128.4, 155.5).
        let expected = (red: 0.3729, green: 0.5037, blue: 0.6100)
        #expect(abs(Double(inside.red) - expected.red * 255) <= 1.5, "\(inside.hex)")
        #expect(abs(Double(inside.green) - expected.green * 255) <= 1.5, "\(inside.hex)")
        #expect(abs(Double(inside.blue) - expected.blue * 255) <= 1.5, "\(inside.hex)")
    }

    @Test("A new 카테고리 takes the first preset no active 카테고리 uses, and none when all eight are in use")
    func firstUnusedPreset() {
        let presets = LifeAreaColor.presets
        #expect(LifeAreaColor.firstUnusedPreset(activeColorHexes: []) == presets[0])
        #expect(LifeAreaColor.firstUnusedPreset(activeColorHexes: [presets[0].hex, nil, presets[2].hex])
            == presets[1])
        // A picked color that is not a preset uses none of them; one equal to a preset uses it.
        #expect(LifeAreaColor.firstUnusedPreset(activeColorHexes: ["#2A9D8F"]) == presets[0])
        #expect(LifeAreaColor.firstUnusedPreset(activeColorHexes: ["#1B76E7"]) == presets[1])
        #expect(LifeAreaColor.firstUnusedPreset(activeColorHexes: presets.map(\.hex)) == nil)
        #expect(LifeAreaColor.firstUnusedPreset(activeColorHexes: presets.dropLast().map(\.hex)) == presets[7])
    }
}

/// Where a 카테고리's color is written (2026-11-21, rules 4 and 8): a new 카테고리, an edit, archiving,
/// unarchiving, reordering, and the other ways a 카테고리 is made.
@MainActor
@Suite("카테고리 색 쓰기")
struct LifeAreaColorWriteTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let presets = LifeAreaColor.presets

    /// A store and the service over it. Keep the returned value while the service is used: the
    /// context does not keep its container alive.
    private func open() throws -> (persistence: PersistenceController, service: LifeStructureService) {
        let persistence = try PersistenceController.preview(currentTimeProvider: { [now] in now })
        return (persistence, LifeStructureService(
            context: persistence.container.mainContext,
            operationalGate: persistence.operationalGate
        ))
    }

    @Test("A new 카테고리 takes the first unused preset or the color given, and an archived one's color is free")
    func newCategoriesTakeTheFirstUnusedPreset() throws {
        let store = try open()
        let service = store.service
        let study = try service.createLifeArea(name: "학업", at: now)
        let exercise = try service.createLifeArea(name: "운동", color: presets[2], at: now)
        let music = try service.createLifeArea(name: "음악", at: now)
        let picked = try service.createLifeArea(name: "독서", color: LifeAreaColor(hex: "#2A9D8F"), at: now)
        #expect(study.colorHex == presets[0].hex)
        #expect(exercise.colorHex == presets[2].hex)
        #expect(music.colorHex == presets[1].hex)
        #expect(picked.colorHex == "#2A9D8F")
        // The same color twice is allowed.
        let twin = try service.createLifeArea(name: "합주", color: presets[1], at: now)
        #expect(twin.colorHex == presets[1].hex)

        // An archived 카테고리 keeps its color, and that color is free for a new one.
        try service.archiveLifeArea(study, at: now)
        #expect(study.colorHex == presets[0].hex)
        let rest = try service.createLifeArea(name: "쉼", at: now)
        #expect(rest.colorHex == presets[0].hex)

        // Once all eight are in use, a new 카테고리 has none. The five made here take presets 3 to 7.
        for name in ["가", "나", "다", "라", "바"] { _ = try service.createLifeArea(name: name, at: now) }
        let active = try service.fetchLifeAreas(scope: .activeOnly)
        #expect(Set(active.compactMap(\.colorHex)).isSuperset(of: presets.map(\.hex)))
        let ninth = try service.createLifeArea(name: "마", at: now)
        #expect(ninth.colorHex == nil)
        withExtendedLifetime(store) {}
    }

    @Test("The other ways a 카테고리 is made take the first unused preset too")
    func otherWaysOfMakingACategory() async throws {
        let (persistence, _) = try open()
        let owner = persistence.planningOwner
        let first = try await owner.createLifeAreaForAssignment(name: "학업", symbolName: nil, at: now)
        _ = try await owner.confirmFirstRunLifeStructure(
            FirstRunLifeStructureDraft(areas: [
                FirstRunAreaDraft(id: "a", name: "운동", symbolName: nil),
                FirstRunAreaDraft(id: "b", name: "음악", symbolName: nil),
            ]),
            at: now
        )
        let list = try await owner.fetchLifeAreaList()
        #expect(list.map(\.name) == ["학업", "운동", "음악"])
        #expect(list.map(\.color) == [presets[0], presets[1], presets[2]])
        #expect(list.first?.id == first.id)

        // The default 카테고리 of a fresh store, in their order.
        let fresh = try open()
        let seeded = try fresh.service.seedDefaultLifeAreas(at: now).sorted { $0.sortOrder < $1.sortOrder }
        #expect(seeded.map(\.colorHex) == presets.prefix(6).map(\.hex))
        withExtendedLifetime(fresh) {}
        // The 카테고리 the first launch sets up, in their order.
        let initial = try open()
        let created = try initial.service.createInitialLifeAreas(from: [
            LifeAreaSetupDraft(id: UUID(), name: "학업", symbolName: "book", sortOrder: 0),
            LifeAreaSetupDraft(id: UUID(), name: "건강", symbolName: "heart", sortOrder: 1),
        ], at: now)
        #expect(created.map(\.colorHex) == [presets[0].hex, presets[1].hex])
        withExtendedLifetime(initial) {}
    }

    @Test("The first setup shows each draft the color it gets when saved, whichever are left out or moved")
    func setupShowsTheColorsItWillGive() throws {
        let hexes: [String?] = presets.map(\.hex)

        // The six defaults, all included: the first six presets, in their order.
        let defaults = try open()
        let all = LifeAreaSetupViewModel(
            context: defaults.persistence.container.mainContext,
            operationalGate: defaults.persistence.operationalGate
        )
        #expect(all.drafts.map { all.color(of: $0)?.hex } == Array(hexes.prefix(6)))
        #expect(all.complete(at: now))
        let savedDefaults = try defaults.service.fetchLifeAreas(scope: .all).sorted { $0.sortOrder < $1.sortOrder }
        #expect(savedDefaults.map(\.colorHex) == Array(hexes.prefix(6)))
        withExtendedLifetime(defaults) {}

        // The second draft left out and the last one moved up: the colors follow the drafts that are
        // saved, in their order, and the draft that is left out has none and makes no 카테고리.
        let reordered = try open()
        let viewModel = LifeAreaSetupViewModel(
            context: reordered.persistence.container.mainContext,
            operationalGate: reordered.persistence.operationalGate
        )
        let leftOut = viewModel.drafts[1]
        viewModel.drafts[1].isIncluded = false
        viewModel.move(fromOffsets: IndexSet(integer: 5), toOffset: 2)
        #expect(viewModel.drafts.map { viewModel.color(of: $0)?.hex } == [hexes[0], nil, hexes[1], hexes[2], hexes[3], hexes[4]])
        let included = viewModel.drafts.filter(\.isIncluded)
        #expect(viewModel.complete(at: now))
        let saved = try reordered.service.fetchLifeAreas(scope: .all).sorted { $0.sortOrder < $1.sortOrder }
        #expect(saved.map(\.id) == included.map(\.id))
        #expect(saved.map(\.colorHex) == Array(hexes.prefix(5)))
        #expect(!saved.contains { $0.id == leftOut.id })
        withExtendedLifetime(reordered) {}

        // Past the eighth every preset is taken, so a draft has none.
        let many = try open()
        let nine = (0..<9).map {
            LifeAreaSetupDraft(id: UUID(), name: "가\($0)", symbolName: "circle", sortOrder: $0)
        }
        let crowded = LifeAreaSetupViewModel(
            context: many.persistence.container.mainContext,
            operationalGate: many.persistence.operationalGate,
            drafts: nine
        )
        let shown = nine.map { crowded.color(of: $0)?.hex }
        #expect(shown == hexes + [nil])
        #expect(crowded.complete(at: now))
        let savedNine = try many.service.fetchLifeAreas(scope: .all).sorted { $0.sortOrder < $1.sortOrder }
        #expect(savedNine.map(\.colorHex) == shown)
        withExtendedLifetime(many) {}
    }

    @Test("A change of the color alone keeps the version and records nothing; a rename moves the version as before")
    func colorOnlyChangeKeepsTheVersion() throws {
        let (persistence, service) = try open()
        let area = try service.createLifeArea(name: "학업", symbolName: "book", at: now)
        let context = ModelContext(persistence.container)
        let events = try context.fetchCount(FetchDescriptor<PlanningTrustEvent>())
        let later = now.addingTimeInterval(3_600)

        try service.updateLifeArea(area, name: "학업", symbolName: "book", color: presets[5], at: later)
        #expect(area.colorHex == presets[5].hex)
        #expect(area.updatedAt == now)
        // A custom color, and back to none.
        try service.updateLifeArea(area, name: "학업", symbolName: "book", color: LifeAreaColor(hex: "#F4D35E"), at: later)
        #expect(area.colorHex == "#F4D35E")
        try service.updateLifeArea(area, name: "학업", symbolName: "book", color: nil, at: later)
        #expect(area.colorHex == nil)
        #expect(area.updatedAt == now)
        #expect(try ModelContext(persistence.container).fetchCount(FetchDescriptor<PlanningTrustEvent>()) == events)

        try service.updateLifeArea(area, name: "전공", symbolName: "book", color: presets[3], at: later)
        #expect(area.updatedAt == later)
        #expect(area.colorHex == presets[3].hex)
        // An edit that does not name a color keeps the one stored.
        try service.updateLifeArea(area, name: "전공 수업", symbolName: "book", at: later)
        #expect(area.colorHex == presets[3].hex)
    }

    @Test("Archiving keeps the color, the timeline draws none for it, and unarchiving gives one without a color the first unused preset")
    func archiveAndRestore() async throws {
        let (persistence, service) = try open()
        let owner = persistence.planningOwner
        let study = try service.createLifeArea(name: "학업", at: now)
        let music = try service.createLifeArea(name: "음악", at: now)
        let plain = try service.createLifeArea(name: "쉼", at: now)
        try service.updateLifeArea(plain, name: "쉼", symbolName: nil, color: nil, at: now)

        try service.archiveLifeArea(study, at: now)
        try service.archiveLifeArea(plain, at: now)
        let archivedEntry = try #require(try await owner.fetchLifeAreaList().first { $0.id == study.id })
        #expect(archivedEntry.isArchived)
        #expect(archivedEntry.color == presets[0])

        // While 학업 is away, a new 카테고리 takes its preset.
        let reading = try service.createLifeArea(name: "독서", at: now)
        #expect(reading.colorHex == presets[0].hex)
        // 학업 comes back with its own color, now shared; 쉼 had none and takes the first one free.
        try service.restoreLifeArea(study, at: now)
        #expect(study.colorHex == presets[0].hex)
        try service.restoreLifeArea(plain, at: now)
        #expect(plain.colorHex == presets[2].hex)
        #expect(music.colorHex == presets[1].hex)
    }

    @Test("Reordering the 카테고리 recolors none of them")
    func reorderKeepsColors() throws {
        let store = try open()
        let service = store.service
        let areas = try ["학업", "음악", "운동"].map { try service.createLifeArea(name: $0, at: now) }
        let before = areas.map(\.colorHex)
        try service.reorderLifeAreas([areas[2], areas[0], areas[1]], at: now)
        #expect(areas.map(\.colorHex) == before)
        #expect(try service.fetchLifeAreas(scope: .activeOnly).map(\.colorHex)
            == [before[2], before[0], before[1]])
        withExtendedLifetime(store) {}
    }

    @Test("The editor starts a new 카테고리 on the first unused preset, marks the colors others use, and saves what it shows")
    func editorDraft() throws {
        let (persistence, service) = try open()
        let study = try service.createLifeArea(name: "학업", at: now)
        _ = try service.createLifeArea(name: "음악", color: presets[3], at: now)
        let viewModel = LifeStructureViewModel(
            context: persistence.container.mainContext,
            planningOwner: persistence.planningOwner,
            operationalGate: persistence.operationalGate
        )
        #expect(viewModel.firstUnusedPreset == presets[1])
        #expect(viewModel.colorsUsed(byOthersThan: nil) == [presets[0], presets[3]])
        #expect(viewModel.colorsUsed(byOthersThan: study.id) == [presets[3]])

        var draft = LifeAreaEditorDraft(name: "운동", color: viewModel.firstUnusedPreset)
        #expect(viewModel.createLifeArea(from: draft, at: now))
        #expect(viewModel.activeLifeAreas.last?.colorHex == presets[1].hex)

        draft = LifeAreaEditorDraft(lifeArea: study)
        #expect(draft.color == presets[0])
        draft.color = LifeAreaColor(hex: "#2A9D8F")
        #expect(viewModel.updateLifeArea(study, from: draft, at: now.addingTimeInterval(60)))
        #expect(study.colorHex == "#2A9D8F")
        #expect(study.updatedAt == now)
    }
}

