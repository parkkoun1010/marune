import Foundation

struct RoutineEditorDraft: Equatable, Sendable {
    var title: String
    var notes: String
    /// The routine's own level (step 1 S6): 반드시, 집중, 유지, 여유, or 쉼, the weekly list's words.
    /// Its pace follows it (`paceState`), so 관리 › 루틴 keeps its groups.
    var level: PlanningLevel
    var durationIsKnown: Bool
    /// The routine's one length, 한 회 시간 (2026-11-22). A save stores the reduced and minimum
    /// lengths planning no longer reads (`RoutineWriteValues.storedShorterLengths`).
    var normalMinutes: Int
    /// 0 to 7. 최소 stays at or under it, and goes at 0.
    var targetOccurrencesPerWeek: Int {
        didSet { minimumOccurrences = Self.clamped(minimumOccurrences, to: targetOccurrencesPerWeek) }
    }
    /// 최소 (step 1 S6): from 1 up to the weekly target, or nil for none. It means something at 집중
    /// or 유지 only, where the editor shows it; at another level it is kept for when one of them comes
    /// back, and the store keeps none.
    var minimumOccurrences: Int? {
        didSet {
            let clamped = Self.clamped(minimumOccurrences, to: targetOccurrencesPerWeek)
            if clamped != minimumOccurrences { minimumOccurrences = clamped }
        }
    }
    var lifeAreaID: UUID?
    var activityCategoryID: UUID?
    /// The project the routine belongs to, or nil (2026-11-21). While it is set, the 카테고리 and the
    /// 세부 카테고리 are the project's. It starts as stored, even when that project is 완료, archived,
    /// or gone, so a save that does not touch it keeps it.
    var projectID: UUID?
    /// The default the draft was opened with, to tell whether a save changes it.
    private let storedLevel: PlanningLevel
    private let storedMinimum: Int?
    private let storedTarget: Int

    init(
        title: String = "",
        notes: String = "",
        level: PlanningLevel = .maintain,
        durationIsKnown: Bool = true,
        normalMinutes: Int = 30,
        targetOccurrencesPerWeek: Int = 3,
        minimumOccurrences: Int? = nil,
        lifeAreaID: UUID? = nil,
        activityCategoryID: UUID? = nil,
        projectID: UUID? = nil
    ) {
        self.title = title
        self.notes = notes
        self.level = level
        self.durationIsKnown = durationIsKnown
        self.normalMinutes = normalMinutes
        self.targetOccurrencesPerWeek = targetOccurrencesPerWeek
        self.minimumOccurrences = Self.clamped(minimumOccurrences, to: targetOccurrencesPerWeek)
        self.lifeAreaID = lifeAreaID
        self.activityCategoryID = activityCategoryID
        self.projectID = projectID
        storedLevel = level
        storedMinimum = self.minimumOccurrences
        storedTarget = targetOccurrencesPerWeek
    }

    /// The draft of a stored routine. `planningDefault` is its level and 최소 as
    /// `RoutineListViewModel.storedDefault(of:)` reads them; nil reads them from its fields alone,
    /// which is right only for a routine with no default row.
    init(routine: Routine, planningDefault: RoutinePlanningDefault? = nil) {
        let stored = planningDefault ?? PlanningDefaultReader.routine(
            pace: routine.paceState,
            target: routine.targetOccurrencesPerWeek,
            row: nil
        )
        title = routine.title
        notes = routine.notes ?? ""
        level = stored.level
        durationIsKnown = routine.normalMinutes != nil
        normalMinutes = routine.normalMinutes ?? 30
        targetOccurrencesPerWeek = routine.targetOccurrencesPerWeek
        minimumOccurrences = Self.clamped(stored.minimum, to: routine.targetOccurrencesPerWeek)
        lifeAreaID = routine.lifeArea?.id
        activityCategoryID = routine.activityCategory?.id
        projectID = routine.projectID
        storedLevel = stored.level
        storedMinimum = minimumOccurrences
        storedTarget = routine.targetOccurrencesPerWeek
    }

    /// The pace the level is stored with (plan §1.2): 반드시 and 집중 `frontline`, 유지 and 여유
    /// `maintenance`, 쉼 `dormant`.
    var paceState: PaceState { level.routinePace }

    /// 한 회's stepper (step 1 S12): to the next quarter hour up or down, so a stored 20 goes to 30 or
    /// 15, within the 0 to 24 hours the stepper had.
    mutating func stepLength(up: Bool) {
        let next = up ? QuarterHourChoices.up(from: normalMinutes) : QuarterHourChoices.down(from: normalMinutes)
        normalMinutes = min(max(next, 0), 24 * 60)
    }

    /// Whether the editor shows 최소: at 집중 or 유지, with a weekly target to stay under.
    var showsMinimum: Bool {
        (level == .focus || level == .maintain) && targetOccurrencesPerWeek > 0
    }

    /// Whether a save changes the routine's default: its level, 최소, or weekly target differ from
    /// what the draft was opened with.
    var changesDefault: Bool {
        level != storedLevel
            || minimumOccurrences != storedMinimum
            || targetOccurrencesPerWeek != storedTarget
    }

    /// A 최소 at most the target, and none of 0 or with no target.
    private static func clamped(_ minimum: Int?, to target: Int) -> Int? {
        guard let minimum, minimum > 0, target > 0 else { return nil }
        return min(minimum, target)
    }
}

struct RoutineDeletionImpact: Equatable, Sendable {
    let deletesRoutineOnly: Bool
}
