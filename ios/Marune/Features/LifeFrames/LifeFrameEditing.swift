import Foundation
import Observation

/// How a 보호 일정 item keeps its time (2026-11-19). 고정 keeps all of it free; 유동 keeps a length
/// free in one stretch somewhere in a range. The list has a section for each, by the stored shape.
enum LifeFrameLevel: CaseIterable, Hashable, Sendable {
    case fixed
    case flexible

    init(_ shape: RecurringLocalTimeShape) {
        switch shape {
        case .fixed: self = .fixed
        case .flexibleProtected: self = .flexible
        }
    }

    var title: String {
        switch self {
        case .fixed: "고정"
        case .flexible: "유동"
        }
    }

    /// The line under the choice of level. A 유동 item says whether its time is kept inside a
    /// 시간대 or anywhere in the day.
    func explanation(hasTimeBand: Bool) -> String {
        switch self {
        case .fixed:
            "이 시간을 모두 비워 둬요."
        case .flexible:
            hasTimeBand
                ? "시간대 안에서 정한 시간을 한 번에 이어서 비워 둬요."
                : "하루 중 어딘가에 정한 시간을 한 번에 이어서 비워 둬요."
        }
    }
}

/// A 유동 item has a 시간대 unless its window is the whole day (2026-11-20). Nothing new is
/// stored: an item without one keeps the `flexibleProtected` shape every 유동 item has, with a
/// window from 00:00 for 1,440 minutes, which the planner reads like any other window.
enum LifeFrameTimeBand {
    static let wholeDayMinutes = RecurringTimePatternValue.maximumFlexibleWindowMinutes

    static func wholeDay(requiredMinutes: Int) -> RecurringLocalTimeShape {
        .flexibleProtected(
            windowStartMinute: 0,
            windowLengthMinutes: wholeDayMinutes,
            requiredProtectedMinutes: requiredMinutes
        )
    }

    /// Whether `shape` is a window of the whole day, which is how a 유동 item has no 시간대.
    static func isWholeDay(_ shape: RecurringLocalTimeShape) -> Bool {
        guard case .flexibleProtected(let start, let length, _) = shape else { return false }
        return start == 0 && length == wholeDayMinutes
    }
}

/// What makes a 보호 일정 item sleep, and the kind and treatment the app gives an item from its
/// name and level instead of asking (2026-11-19). Nothing new is stored: kind and treatment are
/// the fields every item already has.
enum LifeFrameKindRule {
    /// The line by a sleep's days, which are the days it starts (`RecurringTimePatternDaySemantics`).
    static let sleepNightNote = "요일은 잠드는 날이에요. 자정 넘어 낮 12시 전에 잠들면 전날로 쳐요."

    /// An item named exactly 수면 is sleep.
    static func isSleep(_ label: String) -> Bool {
        label.trimmingCharacters(in: .whitespacesAndNewlines) == "수면"
    }

    /// A new item: 수면 is sleep, protected when it is 유동; any other 고정 item is a fixed
    /// commitment; any other 유동 item is a meal or life time, by its name.
    static func newItem(
        label: String,
        level: LifeFrameLevel
    ) -> (kind: RecurringTimePatternKind, treatment: RecurringTimePatternTreatment) {
        switch (isSleep(label), level) {
        case (true, .fixed): (.sleep, .unavailable)
        case (true, .flexible): (.sleep, .protected)
        case (false, .fixed): (.fixedCommitment, .unavailable)
        case (false, .flexible): (FirstRunPatternFactory.dailyLifeKind(label: label), .protected)
        }
    }

    /// An edited item keeps its kind and treatment unless a rule forces a change: a rename to or
    /// from 수면 takes the rule of a new item, and a switch to 유동 makes the item protected, which a
    /// window always is, and turns a fixed commitment into a meal or life time by its name.
    static func edited(
        _ original: RecurringTimePatternValue,
        label: String,
        level: LifeFrameLevel
    ) -> (kind: RecurringTimePatternKind, treatment: RecurringTimePatternTreatment) {
        if isSleep(label) != isSleep(original.label) {
            return newItem(label: label, level: level)
        }
        guard level == .flexible, LifeFrameLevel(original.timeShape) == .fixed else {
            return (original.kind, original.treatment)
        }
        let kind = original.kind == .fixedCommitment
            ? FirstRunPatternFactory.dailyLifeKind(label: label)
            : original.kind
        return (kind, .protected)
    }
}

enum LifeFrameEditError: Error, Equatable {
    /// The change would leave these shown days without any sleep.
    case leavesDaysWithoutSleep(RecurringWeekdaySet)

    var message: String {
        switch self {
        case .leavesDaysWithoutSleep(let days):
            (days.bitmask == 0x7f ? "매일" : "\(FirstRunHumanFormatter.sleepDayLabel(days))에")
                + " 잠드는 수면이 없어져요. 그 요일을 먼저 다른 수면에 넣어 주세요."
        }
    }
}

/// Every day that has a sleep keeps one (2026-11-19). A change may move a day to another sleep or
/// give a day two sleeps, but it may not leave a day that has sleep without it. A day here is a
/// shown day, the day a sleep starts (`RecurringTimePatternDaySemantics`): two sleeps can share a
/// stored weekday and still start on different days.
enum LifeFrameSleepCoverage {
    /// Why saving `draft` over the stored items `current` is refused, or nil when it is not.
    static func refusal(
        saving draft: LifeFrameEditDraft,
        in current: [RecurringTimePatternValue]
    ) -> LifeFrameEditError? {
        guard let edited = try? draft.savedValue() else { return nil }
        return refusal(before: current, after: current.map { $0.id == edited.id ? edited : $0 })
    }

    /// Why deleting the item of `draft` from the stored items `current` is refused, or nil.
    static func refusal(
        deleting draft: LifeFrameEditDraft,
        in current: [RecurringTimePatternValue]
    ) -> LifeFrameEditError? {
        refusal(before: current, after: current.filter { $0.id != draft.original.id })
    }

    static func refusal(
        before: [RecurringTimePatternValue],
        after: [RecurringTimePatternValue]
    ) -> LifeFrameEditError? {
        let lost = coveredDays(before) & ~coveredDays(after)
        guard lost != 0, let days = try? RecurringWeekdaySet(bitmask: lost) else { return nil }
        return .leavesDaysWithoutSleep(days)
    }

    /// The union of each sleep's own shown days.
    private static func coveredDays(_ patterns: [RecurringTimePatternValue]) -> Int {
        patterns.filter { $0.kind == .sleep }.reduce(0) {
            $0 | RecurringTimePatternDaySemantics.sleepShownDays(
                ofStored: $1.weekdays,
                shape: $1.timeShape
            ).bitmask
        }
    }
}

/// One stored 보호 일정 item opened in the editor. Its name, days, level, times, length, and 기간
/// change; kind and treatment follow `LifeFrameKindRule`; the id, origin, and provenance stay.
/// Travel changes while the item is a 고정 fixed commitment and goes when it stops being one.
struct LifeFrameEditDraft: Identifiable, Equatable, Sendable {
    let original: RecurringTimePatternValue
    var label: String
    /// Calendar weekdays, Sunday = 1, as the editor shows them: a sleep's are the days it starts.
    var weekdays: Set<Int>
    /// The times of a 고정 item, or the 시간대 of a 유동 one. An item without a 시간대 starts at
    /// 09:00 and runs for its required time, so turning one on, switching to 고정, or renaming to
    /// 수면 shows valid times at once.
    var startMinute: Int
    var endMinute: Int
    /// Set while the item is 유동: the minutes kept free in one stretch.
    var requiredMinutes: Int?
    /// Whether a 유동 item that is not sleep keeps its time inside a 시간대 (2026-11-20). Without
    /// one it keeps it anywhere in the day. A 유동 sleep always has one.
    var choosesTimeBand: Bool
    var activeStartDateKey: String?
    var activeEndDateKey: String?
    /// The item's 카테고리, or nil for none (2026-11-20). It starts as stored, even when that
    /// 카테고리 is archived or gone, so a save that does not touch it keeps it.
    var lifeAreaID: UUID?
    /// The project the item belongs to, or nil (2026-11-21). It starts as stored, the same way, and
    /// while it is set the 카테고리 is the project's.
    var projectID: UUID?
    /// The travel before and after a 고정 fixed commitment, in minutes (박건, 2026-12-01). They start
    /// as stored and are saved only while the item is one.
    var travelBeforeMinutes: Int
    var travelAfterMinutes: Int

    private let storedStartMinute: Int
    private let storedEndMinute: Int
    private let storedRequiredMinutes: Int?
    private let storedHasTimeBand: Bool

    init(_ pattern: RecurringTimePatternValue) {
        original = pattern
        label = pattern.label
        let shown = pattern.kind == .sleep
            ? RecurringTimePatternDaySemantics.sleepShownDays(
                ofStored: pattern.weekdays,
                shape: pattern.timeShape
            )
            : pattern.weekdays
        weekdays = Set((1 ... 7).filter { shown.contains(calendarWeekday: $0) })
        var banded = false
        switch pattern.timeShape {
        case .fixed(let start, let duration):
            startMinute = start
            endMinute = (start + duration) % 1_440
            requiredMinutes = nil
        case .flexibleProtected(let start, let length, let required):
            requiredMinutes = required
            if LifeFrameTimeBand.isWholeDay(pattern.timeShape) {
                startMinute = 9 * 60
                endMinute = (9 * 60 + required) % 1_440
            } else {
                startMinute = start
                endMinute = (start + length) % 1_440
                banded = true
            }
        }
        choosesTimeBand = banded
        activeStartDateKey = pattern.activeStartDateKey
        activeEndDateKey = pattern.activeEndDateKey
        lifeAreaID = pattern.lifeAreaID
        projectID = pattern.projectID
        travelBeforeMinutes = pattern.travelBeforeMinutes
        travelAfterMinutes = pattern.travelAfterMinutes
        storedStartMinute = startMinute
        storedEndMinute = endMinute
        storedRequiredMinutes = requiredMinutes
        storedHasTimeBand = banded
    }

    var id: UUID { original.id }
    var level: LifeFrameLevel { requiredMinutes == nil ? .fixed : .flexible }
    /// Whether the required time is kept inside a 시간대: a 유동 sleep always has one, and any other
    /// 유동 item when it chose one. A 고정 item has times, not a 시간대.
    var hasTimeBand: Bool { level == .flexible && (isSleep || choosesTimeBand) }
    /// The choice of a 시간대 is offered to a 유동 item that is not sleep.
    var offersTimeBand: Bool { level == .flexible && !isSleep }
    /// The line under the choice of level.
    var levelNote: String { level.explanation(hasTimeBand: hasTimeBand) }
    /// The kind the item is saved with.
    var kind: RecurringTimePatternKind {
        LifeFrameKindRule.edited(original, label: label, level: level).kind
    }
    /// Saved as sleep: its days are the days it starts, and it has no travel or 기간.
    var isSleep: Bool { kind == .sleep }
    var editsActivePeriod: Bool { !isSleep }

    /// Picking a project gives the item the project's 카테고리, which the form then locks; 없음 keeps
    /// the one it has (2026-11-21). A project with no 카테고리 leaves it as it is.
    mutating func selectProject(_ project: ProjectLinkEntry?) {
        projectID = project?.id
        if let area = project?.lifeAreaID { lifeAreaID = area }
    }

    /// 유동 starts with the length it was stored with, or with its whole range, so the switch alone
    /// keeps as much time free as before. The least is 15 minutes, the length wheel's least (step 1 S12).
    mutating func selectLevel(_ level: LifeFrameLevel) {
        switch level {
        case .fixed: requiredMinutes = nil
        case .flexible:
            requiredMinutes = requiredMinutes ?? storedRequiredMinutes
                ?? max(QuarterHourChoices.unitMinutes, windowMinutes)
        }
    }

    /// What saving drops that the editor does not show, said before saving.
    var droppedNotice: String? {
        let travel = !keepsTravel
            && (original.travelBeforeMinutes > 0 || original.travelAfterMinutes > 0)
        let period = dropsActivePeriod
            && (original.activeStartDateKey != nil || original.activeEndDateKey != nil)
        switch (travel, period) {
        case (true, true): return "저장하면 이동 시간과 기간이 빠져요."
        case (true, false): return "저장하면 이동 시간이 빠져요."
        case (false, true): return "저장하면 기간이 빠져요."
        case (false, false): return nil
        }
    }

    var canSave: Bool {
        guard let value = try? savedValue() else { return false }
        return value != original
    }

    var validationMessage: String? {
        do {
            _ = try savedValue()
            return nil
        } catch RecurringTimePatternValidationError.emptyLabel {
            return "이름을 입력해 주세요."
        } catch RecurringTimePatternValidationError.emptyWeekdays {
            return "요일을 하나 이상 골라 주세요."
        } catch RecurringTimePatternValidationError.invalidActiveRange {
            return "끝나는 날은 시작하는 날보다 앞설 수 없어요."
        } catch RecurringTimePatternValidationError.invalidFlexibleWindow where hasTimeBand && windowMinutes > 0 {
            return "필요한 시간은 시간대보다 길 수 없어요."
        } catch RecurringTimePatternValidationError.invalidDuration,
                RecurringTimePatternValidationError.invalidFlexibleWindow {
            return "시작과 끝을 다르게 정해 주세요."
        } catch {
            return "이름·요일·시간을 다시 확인해 주세요."
        }
    }

    func writeValues() throws -> RecurringTimePatternWriteValues {
        let rule = LifeFrameKindRule.edited(original, label: label, level: level)
        let shown = try RecurringWeekdaySet(bitmask: weekdays.reduce(0) { $0 | (1 << ($1 - 1)) })
        let shape = timeShape
        return RecurringTimePatternWriteValues(
            label: label,
            kind: rule.kind,
            // A sleep is stored by the edited times, which decide its wake day.
            weekdays: rule.kind == .sleep
                ? RecurringTimePatternDaySemantics.storedSleepWeekdays(ofShown: shown, shape: shape)
                : shown,
            timeShape: shape,
            treatment: rule.treatment,
            activeStartDateKey: dropsActivePeriod ? nil : activeStartDateKey,
            activeEndDateKey: dropsActivePeriod ? nil : activeEndDateKey,
            travelBeforeMinutes: keepsTravel ? travelBeforeMinutes : 0,
            travelAfterMinutes: keepsTravel ? travelAfterMinutes : 0,
            origin: original.origin,
            provenance: original.provenance,
            lifeAreaID: lifeAreaID,
            projectID: projectID
        )
    }

    /// The stored item as saving would leave it.
    func savedValue() throws -> RecurringTimePatternValue {
        try writeValues().value(
            id: original.id,
            createdAt: original.createdAt,
            updatedAt: original.updatedAt
        )
    }

    /// Only a 고정 fixed commitment can have travel, so only one shows it in the editor.
    var keepsTravel: Bool { kind == .fixedCommitment && level == .fixed }

    /// A 기간 goes when the item becomes sleep. A sleep stored with one keeps it.
    private var dropsActivePeriod: Bool { isSleep && original.kind != .sleep }

    private var windowMinutes: Int { (endMinute - startMinute + 1_440) % 1_440 }

    /// Untouched times keep the stored shape, even one longer than a day or a whole-day window.
    private var timeShape: RecurringLocalTimeShape {
        guard startMinute != storedStartMinute
            || endMinute != storedEndMinute
            || requiredMinutes != storedRequiredMinutes
            || hasTimeBand != storedHasTimeBand else {
            return original.timeShape
        }
        if let requiredMinutes {
            guard hasTimeBand else {
                return LifeFrameTimeBand.wholeDay(requiredMinutes: requiredMinutes)
            }
            return .flexibleProtected(
                windowStartMinute: startMinute,
                windowLengthMinutes: windowMinutes,
                requiredProtectedMinutes: requiredMinutes
            )
        }
        return .fixed(startMinute: startMinute, durationMinutes: windowMinutes)
    }
}

/// The + form of 보호 일정 (2026-11-19): one item with a name, a level, and rows of days and times
/// that all follow the level. Kind and treatment come from `LifeFrameKindRule.newItem`.
struct LifeFrameNewItemDraft: Equatable, Sendable {
    /// Named 수면, the rows are a sleep's days, whose 평일/주말 groups are 일–목 and 금·토.
    var label = "" {
        didSet { dayPattern.setHoldsSleepDays(isSleep) }
    }
    var level = LifeFrameLevel.fixed
    /// Whether a 유동 item that is not sleep keeps its time inside a 시간대 (2026-11-20). Off until
    /// chosen: the item then keeps it anywhere in the day. A 유동 sleep always has one.
    var choosesTimeBand = false
    /// No full week: a new sleep joins the one that already covers every night.
    var dayPattern: FirstRunDayPatternDraft = {
        var value = FirstRunDayPatternDraft.everyDay(startMinute: 9 * 60, endMinute: 10 * 60)
        value.requiresCompleteWeek = false
        return value
    }()
    /// The item's 카테고리, or nil for none (2026-11-20). One item has one: every row it saves,
    /// such as sleep's 평일 and 주말 or each group of days, takes the same one.
    var lifeAreaID: UUID?
    /// The project the item belongs to, or nil (2026-11-21). Every row takes it too, and while it is
    /// set the 카테고리 is the project's.
    var projectID: UUID?

    var isSleep: Bool { LifeFrameKindRule.isSleep(label) }
    /// Whether the rows have a 시간대: a 유동 sleep always does, and any other 유동 item when chosen.
    var hasTimeBand: Bool { level == .flexible && (isSleep || choosesTimeBand) }
    /// The choice of a 시간대 is offered to a 유동 item that is not sleep.
    var offersTimeBand: Bool { level == .flexible && !isSleep }
    /// The line under the choice of level.
    var levelNote: String { level.explanation(hasTimeBand: hasTimeBand) }

    /// Picking a project gives the item the project's 카테고리, which the form then locks; 없음 keeps
    /// the one it has (2026-11-21). A project with no 카테고리 leaves it as it is.
    mutating func selectProject(_ project: ProjectLinkEntry?) {
        projectID = project?.id
        if let area = project?.lifeAreaID { lifeAreaID = area }
    }

    /// The items to save. A 기간 applies to an item that is not sleep; the 카테고리 and the project to
    /// every row.
    func writeValues(
        activeStartDateKey: String?,
        activeEndDateKey: String?
    ) throws -> [RecurringTimePatternWriteValues] {
        try rowValues(activeStartDateKey: activeStartDateKey, activeEndDateKey: activeEndDateKey)
            .map { row in
                var row = row
                row.lifeAreaID = lifeAreaID
                row.projectID = projectID
                return row
            }
    }

    private func rowValues(
        activeStartDateKey: String?,
        activeEndDateKey: String?
    ) throws -> [RecurringTimePatternWriteValues] {
        if isSleep { return try FirstRunPatternFactory.sleep(from: leveledDayPattern) }
        switch level {
        case .fixed:
            return try FirstRunPatternFactory.fixedCommitment(from: FirstRunFixedCommitmentEditorDraft(
                label: label,
                dayPattern: leveledDayPattern,
                activeStartDateKey: activeStartDateKey,
                activeEndDateKey: activeEndDateKey
            ))
        case .flexible where hasTimeBand:
            return try FirstRunPatternFactory.dailyLife(from: FirstRunDailyLifeEditorDraft(
                label: label,
                dayPattern: leveledDayPattern,
                timeMode: .fixed,
                activeStartDateKey: activeStartDateKey,
                activeEndDateKey: activeEndDateKey
            ))
        case .flexible:
            return try wholeDayItems(
                activeStartDateKey: activeStartDateKey,
                activeEndDateKey: activeEndDateKey
            )
        }
    }

    /// 유동 without a 시간대: a window of the whole day for each row, keeping the row's length free
    /// in one stretch. The rows' times are not read, so only their days and lengths are checked.
    private func wholeDayItems(
        activeStartDateKey: String?,
        activeEndDateKey: String?
    ) throws -> [RecurringTimePatternWriteValues] {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw FirstRunDayPatternError.emptyLabel }
        let rule = LifeFrameKindRule.newItem(label: name, level: .flexible)
        var days = leveledDayPattern
        // `validatedRows` also checks a row's times, which a row without a 시간대 does not use.
        for index in days.rows.indices {
            days.rows[index].startMinute = 0
            days.rows[index].endMinute = 1
        }
        return try days.validatedRows().map { row in
            guard let required = row.requiredMinutes, required > 0,
                  required <= LifeFrameTimeBand.wholeDayMinutes else {
                throw FirstRunDayPatternError.invalidRequiredDuration
            }
            return RecurringTimePatternWriteValues(
                label: name,
                kind: rule.kind,
                weekdays: try RecurringWeekdaySet(
                    bitmask: row.weekdays.reduce(0) { $0 | (1 << ($1 - 1)) }
                ),
                timeShape: LifeFrameTimeBand.wholeDay(requiredMinutes: required),
                treatment: rule.treatment,
                activeStartDateKey: activeStartDateKey,
                activeEndDateKey: activeEndDateKey,
                travelBeforeMinutes: 0,
                travelAfterMinutes: 0,
                origin: .manual,
                provenance: nil
            )
        }
    }

    /// The rows at the chosen level: 고정 rows keep no length. A 유동 row without one keeps its
    /// whole range, which is what the form shows for it, with or without a 시간대.
    private var leveledDayPattern: FirstRunDayPatternDraft {
        var value = dayPattern
        for index in value.rows.indices {
            let row = value.rows[index]
            value.rows[index].requiredMinutes = level == .flexible
                ? row.requiredMinutes ?? (row.endMinute - row.startMinute + 1_440) % 1_440
                : nil
        }
        return value
    }
}

struct LifeFrameListRow: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let detail: String
    let period: String?
}

struct LifeFrameListGroup: Identifiable, Equatable, Sendable {
    let level: LifeFrameLevel
    let rows: [LifeFrameListRow]

    var id: LifeFrameLevel { level }
}

enum LifeFrameListPresentation {
    /// A 고정 section and a 유동 section, by each item's stored shape. Nothing is rewritten.
    static func groups(_ patterns: [RecurringTimePatternValue]) -> [LifeFrameListGroup] {
        LifeFrameLevel.allCases.compactMap { level in
            let rows = patterns
                .filter { LifeFrameLevel($0.timeShape) == level }
                .sorted(by: precedes)
                .map(row)
            return rows.isEmpty ? nil : LifeFrameListGroup(level: level, rows: rows)
        }
    }

    /// A sleep row is named 수면 and reads the days it starts, Sunday first, its time, and length.
    static func row(_ pattern: RecurringTimePatternValue) -> LifeFrameListRow {
        let isSleep = pattern.kind == .sleep
        let days = isSleep
            ? FirstRunHumanFormatter.sleepDayLabel(shownWeekdays(pattern))
            : FirstRunHumanFormatter.weekdayLabel(pattern.weekdays)
        let clock = FirstRunHumanFormatter.clock
        let detail: String
        switch pattern.timeShape {
        case .fixed(let start, let duration):
            let interval = "\(clock(start))–\(clock((start + duration) % 1_440))"
            detail = isSleep
                ? "\(days) \(interval) · \(FirstRunHumanFormatter.durationLabel(duration))"
                : "\(days) \(interval)"
        case .flexibleProtected(let start, let length, let required):
            let kept = "약 \(FirstRunHumanFormatter.durationLabel(required))"
            detail = LifeFrameTimeBand.isWholeDay(pattern.timeShape)
                ? "\(days) 하루 중 어딘가 · \(kept)"
                : "\(days) \(clock(start))–\(clock((start + length) % 1_440)) 사이 · \(kept)"
        }
        return LifeFrameListRow(
            id: pattern.id,
            title: isSleep ? "수면" : pattern.label,
            detail: detail,
            period: period(pattern)
        )
    }

    /// The days a row stands for: a sleep's are the days it starts.
    private static func shownWeekdays(_ pattern: RecurringTimePatternValue) -> RecurringWeekdaySet {
        pattern.kind == .sleep
            ? RecurringTimePatternDaySemantics.sleepShownDays(
                ofStored: pattern.weekdays,
                shape: pattern.timeShape
            )
            : pattern.weekdays
    }

    private static func period(_ pattern: RecurringTimePatternValue) -> String? {
        switch (pattern.activeStartDateKey.flatMap(day), pattern.activeEndDateKey.flatMap(day)) {
        case let (start?, end?): "\(start)~\(end)"
        case let (start?, nil): "\(start)부터"
        case let (nil, end?): "\(end)까지"
        case (nil, nil): nil
        }
    }

    /// Reads a date key such as "2026-11-05" as "11월 5일".
    private static func day(_ key: String) -> String? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return "\(parts[1])월 \(parts[2])일"
    }

    /// Sleep comes first. Then items with the same name stay together and go by their first
    /// weekday as shown (Monday first) and start time.
    private static func precedes(
        _ lhs: RecurringTimePatternValue,
        _ rhs: RecurringTimePatternValue
    ) -> Bool {
        if (lhs.kind == .sleep) != (rhs.kind == .sleep) { return lhs.kind == .sleep }
        if lhs.label != rhs.label { return lhs.label < rhs.label }
        let lhsDay = firstWeekdayIndex(shownWeekdays(lhs))
        let rhsDay = firstWeekdayIndex(shownWeekdays(rhs))
        if lhsDay != rhsDay { return lhsDay < rhsDay }
        if startMinute(lhs) != startMinute(rhs) { return startMinute(lhs) < startMinute(rhs) }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func firstWeekdayIndex(_ weekdays: RecurringWeekdaySet) -> Int {
        [2, 3, 4, 5, 6, 7, 1].firstIndex { weekdays.contains(calendarWeekday: $0) } ?? 7
    }

    private static func startMinute(_ pattern: RecurringTimePatternValue) -> Int {
        switch pattern.timeShape {
        case .fixed(let start, _): start
        case .flexibleProtected(let start, _, _): start
        }
    }
}

/// Loads the stored 보호 일정 items and writes one correction at a time through the planning
/// persistence owner.
@MainActor
@Observable
final class LifeFrameListModel {
    private(set) var patterns: [RecurringTimePatternValue] = []
    /// Every 카테고리, active ones first in list order, for the editor's picker (2026-11-20).
    private(set) var lifeAreas: [LifeAreaListEntry] = []
    /// Every project, in the order the editor's 프로젝트 picker lists them (2026-11-21).
    private(set) var projects: [ProjectLinkEntry] = []
    private(set) var loadFailed = false
    /// False until the first load ends, so the list never reads as empty early.
    private(set) var hasLoaded = false

    @ObservationIgnored private let owner: PlanningPersistenceOwner
    @ObservationIgnored private let now: () -> Date

    init(owner: PlanningPersistenceOwner, now: @escaping () -> Date = Date.init) {
        self.owner = owner
        self.now = now
    }

    var groups: [LifeFrameListGroup] { LifeFrameListPresentation.groups(patterns) }

    func pattern(id: UUID) -> RecurringTimePatternValue? {
        patterns.first { $0.id == id }
    }

    /// What the editor's 카테고리 picker offers for `draft`: the active 카테고리 in list order, and
    /// the archived one the item has, if any, last.
    func categoryOptions(for draft: LifeFrameEditDraft) -> [LifeAreaListEntry] {
        lifeAreas.filter { !$0.isArchived || $0.id == draft.original.lifeAreaID }
    }

    /// What the editor's 프로젝트 picker offers after 없음 for `draft`: the 집중, 유지, and 보류
    /// projects, and the 완료 or archived one the item has, if any, last.
    func projectOptions(for draft: LifeFrameEditDraft) -> [ProjectLinkEntry] {
        ProjectLinkEntry.options(in: projects, current: draft.original.projectID)
    }

    func project(_ id: UUID?) -> ProjectLinkEntry? {
        guard let id else { return nil }
        return projects.first { $0.id == id }
    }

    func load() async {
        do {
            patterns = try await owner.fetchRecurringTimePatterns()
            lifeAreas = try await owner.fetchLifeAreaList()
            projects = try await owner.fetchProjectLinkList()
            loadFailed = false
        } catch {
            loadFailed = true
        }
        hasLoaded = true
    }

    /// Refused with `LifeFrameEditError` when a night would lose its sleep; the check reads the
    /// stored items again first.
    func save(_ draft: LifeFrameEditDraft) async throws {
        if let refusal = LifeFrameSleepCoverage.refusal(
            saving: draft,
            in: try await owner.fetchRecurringTimePatterns()
        ) {
            throw refusal
        }
        _ = try await owner.updateRecurringTimePattern(
            id: draft.original.id,
            values: try draft.writeValues(),
            at: now()
        )
        await load()
    }

    /// Refused with `LifeFrameEditError` when a night would lose its sleep.
    func delete(_ draft: LifeFrameEditDraft) async throws {
        if let refusal = LifeFrameSleepCoverage.refusal(
            deleting: draft,
            in: try await owner.fetchRecurringTimePatterns()
        ) {
            throw refusal
        }
        try await owner.deleteRecurringTimePattern(id: draft.original.id, at: now())
        await load()
    }
}
