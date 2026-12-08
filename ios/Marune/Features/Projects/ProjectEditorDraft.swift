import Foundation

struct ProjectEditorDraft: Equatable, Sendable {
    var title: String
    var notes: String
    /// 기대 결과 and 완료 기준 are not on any screen since 2026-11-21, but the project keeps what it
    /// stores, so the draft starts from it and a save writes it back as it was.
    var outcome: String
    var completionCriteria: String
    var usesDeadline: Bool
    var deadline: Date
    /// The project's level (step 1 S6): 반드시, 집중, 유지, 여유, 보류, or 완료. 반드시 and 여유 are
    /// stored as 집중's and 유지's pair with a default row.
    var level: ProjectLevel
    var lifeAreaID: UUID?
    var activityCategoryID: UUID?
    /// What the project stored when the editor opened, or a new project's start. A save that leaves
    /// the level as it was keeps these two as they are, so changing a title rewrites no status: an
    /// old 예정 stays 예정.
    private let storedStatus: ProjectStatus
    private let storedPace: PaceState
    private let storedLevel: ProjectLevel

    init(
        title: String = "",
        notes: String = "",
        outcome: String = "",
        completionCriteria: String = "",
        usesDeadline: Bool = false,
        deadline: Date = Date(),
        classification: ProjectClassification = .initial,
        lifeAreaID: UUID? = nil,
        activityCategoryID: UUID? = nil
    ) {
        self.title = title
        self.notes = notes
        self.outcome = outcome
        self.completionCriteria = completionCriteria
        self.usesDeadline = usesDeadline
        self.deadline = deadline
        level = ProjectLevel(classification)
        self.lifeAreaID = lifeAreaID
        self.activityCategoryID = activityCategoryID
        storedStatus = ProjectClassification.initialStored.status
        storedPace = ProjectClassification.initialStored.pace
        storedLevel = ProjectLevel(ProjectClassification.initial)
    }

    /// The draft of a stored project. `level` is its level as `ProjectListViewModel.level(of:)` reads
    /// it; nil reads it from the stored pair alone, which is right only for a project with no default
    /// row.
    init(project: Project, level: ProjectLevel? = nil) {
        title = project.title
        notes = project.notes ?? ""
        outcome = project.outcome ?? ""
        completionCriteria = project.completionCriteria ?? ""
        usesDeadline = project.deadline != nil
        deadline = project.deadline ?? Date()
        self.level = level ?? ProjectLevel(project.classification)
        lifeAreaID = project.lifeArea?.id
        activityCategoryID = project.activityCategory?.id
        storedStatus = project.status
        storedPace = project.paceState
        storedLevel = self.level
    }

    /// The 분류 of the pair the level is stored as: 반드시 is 집중's, 여유 is 유지's. Setting it sets the
    /// level of that name.
    var classification: ProjectClassification {
        get { level.classification }
        set { level = ProjectLevel(newValue) }
    }

    /// Whether the level differs from the one the draft was opened with, so a save writes the
    /// project's default (step 1 S6).
    var changesLevel: Bool { level != storedLevel }

    /// The status and pace to store for the level picked.
    var storedValues: (status: ProjectStatus, pace: PaceState) {
        if level == storedLevel {
            return (storedStatus, storedPace)
        }
        return classification.stored(keepingPace: storedPace)
    }
}

struct ProjectStepEditorDraft: Equatable, Sendable {
    var title: String
    var notes: String
    var estimatedMinutes: Int
    var isCritical: Bool

    init(
        title: String = "",
        notes: String = "",
        estimatedMinutes: Int = 0,
        isCritical: Bool = false
    ) {
        self.title = title
        self.notes = notes
        self.estimatedMinutes = estimatedMinutes
        self.isCritical = isCritical
    }

    init(step: ProjectStep) {
        title = step.title
        notes = step.notes ?? ""
        estimatedMinutes = step.estimatedMinutes ?? 0
        isCritical = step.isCritical
    }
}

struct ProjectDeletionImpact: Equatable, Sendable {
    let steps: Int
}
