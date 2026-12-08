import Foundation

/// One change 박건 makes on a project's detail screen without opening the editor (2026-11-21).
/// `ProjectListViewModel.edit` turns it into the editor's own save, with every other field as it is
/// stored, so validation, the Trust record, and the 카테고리 cascades are the editor's.
enum ProjectInPlaceEdit: Equatable, Sendable {
    case title(String)
    case lifeArea(UUID)
    case activityCategory(UUID?)
    /// The 분류 menu's pick, one of the six levels since step 1 S6.
    case classification(ProjectLevel)
    /// A day, or nil to remove the deadline.
    case deadline(Date?)
    case notes(String)
}

/// The 세부 카테고리 menu on a project's detail: what it lists and what its row says.
struct ProjectActivityCategoryMenu: Equatable {
    struct Choice: Identifiable, Equatable {
        let id: UUID
        /// "이름", or "이름 · 보관됨" for the project's own 세부 카테고리 that was archived since.
        let title: String
    }

    /// Listed after 없음: the active 세부 카테고리 of the project's 카테고리, in their order, then the
    /// project's own when it was archived, which it may keep.
    let choices: [Choice]
    /// The 세부 카테고리 the project has now, which the menu checks. Nil is 없음.
    let currentID: UUID?
    /// What the row says: "없음", the name, or "이름 · 보관됨".
    let value: String
    /// Shown when the 카테고리 has an active 세부 카테고리 or the project keeps one.
    let isShown: Bool

    /// `activeChoices` are the active 세부 카테고리 of the project's 카테고리.
    init(project: Project, activeChoices: [ActivityCategory]) {
        var choices = activeChoices.map { Choice(id: $0.id, title: $0.name) }
        let current = project.activityCategory
        if let current, current.archivedAt != nil {
            choices.append(Choice(id: current.id, title: "\(current.name) · 보관됨"))
        }
        self.choices = choices
        currentID = current?.id
        value = choices.first { $0.id == current?.id }?.title ?? current?.name ?? "없음"
        isShown = !activeChoices.isEmpty || current != nil
    }
}
