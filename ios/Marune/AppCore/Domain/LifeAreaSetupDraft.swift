import Foundation

struct LifeAreaSetupDraft: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var symbolName: String
    var isIncluded: Bool
    var sortOrder: Int

    init(
        id: UUID,
        name: String,
        symbolName: String,
        isIncluded: Bool = true,
        sortOrder: Int
    ) {
        self.id = id
        self.name = name
        self.symbolName = symbolName
        self.isIncluded = isIncluded
        self.sortOrder = sortOrder
    }
}

extension LifeAreaSetupDraft {
    /// The order the setup creates the included drafts in: by sort order, then by id. The first
    /// preset no earlier 카테고리 takes goes to each in turn, so this order also decides the colors.
    static func creationOrder(_ lhs: LifeAreaSetupDraft, _ rhs: LifeAreaSetupDraft) -> Bool {
        if lhs.sortOrder == rhs.sortOrder {
            return lhs.id.uuidString < rhs.id.uuidString
        }
        return lhs.sortOrder < rhs.sortOrder
    }

    static var defaults: [LifeAreaSetupDraft] {
        DefaultLifeAreaDrafts.all.map {
            LifeAreaSetupDraft(
                id: $0.id,
                name: $0.name,
                symbolName: $0.symbolName,
                sortOrder: $0.sortOrder
            )
        }
    }
}
