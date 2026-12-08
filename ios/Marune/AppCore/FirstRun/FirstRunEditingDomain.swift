import Foundation

enum FirstRunDayPatternMode: String, CaseIterable, Sendable {
    case everyDay
    case weekdayWeekend
    case custom
}

enum FirstRunDayPatternError: Error, Equatable, Sendable {
    case emptyRow
    case invalidWeekday(Int)
    case duplicateWeekday(Int)
    case unassignedWeekdays([Int])
    case invalidClockMinute(Int)
    case zeroDuration
    case emptyLabel
    case invalidRequiredDuration
    case invalidTravelDuration
}

struct FirstRunClockRowDraft: Identifiable, Equatable, Sendable {
    let id: String
    var weekdays: Set<Int>
    var startMinute: Int
    var endMinute: Int
    /// Daily-life rows use a value to mean a flexible window. Sleep and fixed
    /// commitments leave it nil, so the shared day-group shell stays typed.
    var requiredMinutes: Int?
    /// Fixed commitments may have different travel at each day/time pattern.
    /// Sleep and daily-life rows leave these values at zero.
    var travelBeforeMinutes: Int
    var travelAfterMinutes: Int

    init(
        id: String,
        weekdays: Set<Int>,
        startMinute: Int,
        endMinute: Int,
        requiredMinutes: Int? = nil,
        travelBeforeMinutes: Int = 0,
        travelAfterMinutes: Int = 0
    ) {
        self.id = id
        self.weekdays = weekdays
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.requiredMinutes = requiredMinutes
        self.travelBeforeMinutes = travelBeforeMinutes
        self.travelAfterMinutes = travelAfterMinutes
    }
}

struct FirstRunDayPatternDraft: Equatable, Sendable {
    var mode: FirstRunDayPatternMode
    var rows: [FirstRunClockRowDraft]
    var requiresCompleteWeek: Bool
    /// The rows are a sleep's days, the days it starts (`RecurringTimePatternDaySemantics`). Then
    /// 평일/주말 groups 일–목 and 금·토 nights, which wake on 월–금 and 토·일 (2026-11-19).
    var holdsSleepDays = false
    private let canonicalStartMinute: Int
    private let canonicalEndMinute: Int

    init(
        mode: FirstRunDayPatternMode,
        rows: [FirstRunClockRowDraft],
        requiresCompleteWeek: Bool,
        canonicalStartMinute: Int,
        canonicalEndMinute: Int
    ) {
        self.mode = mode
        self.rows = rows
        self.requiresCompleteWeek = requiresCompleteWeek
        self.canonicalStartMinute = canonicalStartMinute
        self.canonicalEndMinute = canonicalEndMinute
    }

    static func sleepDefault() -> Self {
        var value = everyDay(startMinute: 23 * 60, endMinute: 7 * 60)
        value.holdsSleepDays = true
        return value
    }

    /// The two groups of 평일/주말: 월–금 and 토·일, or for sleep 일–목 and 금·토 nights.
    static func weekdayWeekendDays(sleep: Bool) -> (weekday: Set<Int>, weekend: Set<Int>) {
        sleep ? (Set(1 ... 5), Set([6, 7])) : (Set(2 ... 6), Set([1, 7]))
    }

    static func everyDay(startMinute: Int, endMinute: Int) -> Self {
        return Self(
            mode: .everyDay,
            rows: [FirstRunClockRowDraft(
                id: "every-day",
                weekdays: Set(1 ... 7),
                startMinute: startMinute,
                endMinute: endMinute
            )],
            requiresCompleteWeek: true,
            canonicalStartMinute: startMinute,
            canonicalEndMinute: endMinute
        )
    }

    static func custom(
        rows: [FirstRunClockRowDraft],
        requiresCompleteWeek: Bool = false
    ) -> Self {
        let first = rows.first
        return Self(
            mode: .custom,
            rows: rows,
            requiresCompleteWeek: requiresCompleteWeek,
            canonicalStartMinute: first?.startMinute ?? 9 * 60,
            canonicalEndMinute: first?.endMinute ?? 10 * 60
        )
    }

    mutating func selectMode(_ newMode: FirstRunDayPatternMode) {
        guard mode != newMode else { return }
        mode = newMode
        switch newMode {
        case .everyDay:
            rows = [FirstRunClockRowDraft(
                id: "every-day",
                weekdays: Set(1 ... 7),
                startMinute: canonicalStartMinute,
                endMinute: canonicalEndMinute
            )]
        case .weekdayWeekend:
            let days = Self.weekdayWeekendDays(sleep: holdsSleepDays)
            rows = [
                FirstRunClockRowDraft(
                    id: "weekday",
                    weekdays: days.weekday,
                    startMinute: canonicalStartMinute,
                    endMinute: canonicalEndMinute
                ),
                FirstRunClockRowDraft(
                    id: "weekend",
                    weekdays: days.weekend,
                    startMinute: canonicalStartMinute,
                    endMinute: canonicalEndMinute
                ),
            ]
        case .custom:
            rows = [FirstRunClockRowDraft(
                id: "custom-1",
                weekdays: [],
                startMinute: canonicalStartMinute,
                endMinute: canonicalEndMinute
            )]
        }
    }

    /// Marks the rows as a sleep's days or not. In 평일/주말 the two rows move to the matching groups
    /// and keep their times; 매일 and 요일별 rows stay as they are.
    mutating func setHoldsSleepDays(_ value: Bool) {
        guard holdsSleepDays != value else { return }
        holdsSleepDays = value
        guard mode == .weekdayWeekend, rows.count == 2 else { return }
        let days = Self.weekdayWeekendDays(sleep: value)
        rows[0].weekdays = days.weekday
        rows[1].weekdays = days.weekend
    }

    var assignedWeekdays: Set<Int> {
        rows.reduce(into: Set<Int>()) { $0.formUnion($1.weekdays) }
    }

    var unassignedWeekdays: [Int] {
        Array(Set(1 ... 7).subtracting(assignedWeekdays)).sorted()
    }

    func validatedRows() throws -> [FirstRunClockRowDraft] {
        var assigned = Set<Int>()
        for row in rows {
            guard !row.weekdays.isEmpty else { throw FirstRunDayPatternError.emptyRow }
            for weekday in row.weekdays.sorted() {
                guard (1 ... 7).contains(weekday) else {
                    throw FirstRunDayPatternError.invalidWeekday(weekday)
                }
                guard assigned.insert(weekday).inserted else {
                    throw FirstRunDayPatternError.duplicateWeekday(weekday)
                }
            }
            for minute in [row.startMinute, row.endMinute] {
                guard (0 ..< 1_440).contains(minute) else {
                    throw FirstRunDayPatternError.invalidClockMinute(minute)
                }
            }
            guard row.startMinute != row.endMinute else {
                throw FirstRunDayPatternError.zeroDuration
            }
            guard row.travelBeforeMinutes >= 0, row.travelAfterMinutes >= 0 else {
                throw FirstRunDayPatternError.invalidTravelDuration
            }
        }
        if requiresCompleteWeek {
            let missing = Array(Set(1 ... 7).subtracting(assigned)).sorted()
            guard missing.isEmpty else {
                throw FirstRunDayPatternError.unassignedWeekdays(missing)
            }
        }
        return rows
    }
}

struct FirstRunFixedCommitmentEditorDraft: Equatable, Sendable {
    var label: String
    var dayPattern: FirstRunDayPatternDraft
    var activeStartDateKey: String?
    var activeEndDateKey: String?

    static func clean() -> Self {
        var dayPattern = FirstRunDayPatternDraft.everyDay(
            startMinute: 9 * 60,
            endMinute: 10 * 60
        )
        dayPattern.requiresCompleteWeek = false
        return Self(
            label: "",
            dayPattern: dayPattern,
            activeStartDateKey: nil,
            activeEndDateKey: nil
        )
    }
}

struct FirstRunActivePeriodEditorState: Equatable, Sendable {
    var enabled: Bool
    var startDate: Date
    var endDate: Date

    static func fresh(
        referenceNow: Date,
        calendar: Calendar
    ) -> FirstRunActivePeriodEditorState {
        let start = calendar.startOfDay(for: referenceNow)
        let end = calendar.date(byAdding: .day, value: 90, to: start)
            ?? start.addingTimeInterval(90 * 86_400)
        return FirstRunActivePeriodEditorState(
            enabled: false,
            startDate: start,
            endDate: end
        )
    }

    static func hydrated(
        startDateKey: String?,
        endDateKey: String?,
        referenceNow: Date,
        calendar: Calendar
    ) -> FirstRunActivePeriodEditorState {
        var state = fresh(referenceNow: referenceNow, calendar: calendar)
        guard startDateKey != nil || endDateKey != nil else { return state }
        state.enabled = true
        if let startDateKey, let parsed = date(from: startDateKey, calendar: calendar) {
            state.startDate = parsed
        }
        if let endDateKey, let parsed = date(from: endDateKey, calendar: calendar) {
            state.endDate = max(parsed, state.startDate)
        } else if state.endDate < state.startDate {
            state.endDate = state.startDate
        }
        return state
    }

    func startDateKey(calendar: Calendar) -> String {
        Self.dateKey(startDate, calendar: calendar)
    }

    func endDateKey(calendar: Calendar) -> String {
        Self.dateKey(endDate, calendar: calendar)
    }

    private static func date(from key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(
            year: parts[0], month: parts[1], day: parts[2]
        ))
    }

    private static func dateKey(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }
}

enum FirstRunDailyLifeTimeMode: Equatable, Sendable {
    case fixed
    case flexible(requiredMinutes: Int)
}

struct FirstRunDailyLifeEditorDraft: Equatable, Sendable {
    var label: String
    var dayPattern: FirstRunDayPatternDraft
    var timeMode: FirstRunDailyLifeTimeMode
    /// A 기간, which only the + form of 보호 일정 gives; First Run leaves it open.
    var activeStartDateKey: String? = nil
    var activeEndDateKey: String? = nil

    static func clean() -> Self {
        var dayPattern = FirstRunDayPatternDraft.everyDay(
            startMinute: 19 * 60,
            endMinute: 20 * 60
        )
        dayPattern.requiresCompleteWeek = false
        return Self(
            label: "",
            dayPattern: dayPattern,
            timeMode: .fixed
        )
    }
}

enum FirstRunPatternFactory {
    /// The rows' weekdays are the days each sleep starts, stored as the days the user wakes, by the
    /// row's own times (`RecurringTimePatternDaySemantics`). A row with a required length is a 유동
    /// window that keeps that length free in one stretch; First Run never gives one.
    static func sleep(
        from draft: FirstRunDayPatternDraft
    ) throws -> [RecurringTimePatternWriteValues] {
        try draft.validatedRows().map { row in
            let interval = try duration(from: row.startMinute, to: row.endMinute)
            let shape: RecurringLocalTimeShape
            if let required = row.requiredMinutes {
                guard required > 0, required <= interval else {
                    throw FirstRunDayPatternError.invalidRequiredDuration
                }
                shape = .flexibleProtected(
                    windowStartMinute: row.startMinute,
                    windowLengthMinutes: interval,
                    requiredProtectedMinutes: required
                )
            } else {
                shape = .fixed(startMinute: row.startMinute, durationMinutes: interval)
            }
            return RecurringTimePatternWriteValues(
                label: "수면",
                kind: .sleep,
                weekdays: RecurringTimePatternDaySemantics.storedSleepWeekdays(
                    ofShown: try weekdays(row.weekdays),
                    shape: shape
                ),
                timeShape: shape,
                treatment: row.requiredMinutes == nil ? .unavailable : .protected,
                activeStartDateKey: nil,
                activeEndDateKey: nil,
                travelBeforeMinutes: 0,
                travelAfterMinutes: 0,
                origin: .manual,
                provenance: nil
            )
        }
    }

    static func fixedCommitment(
        from draft: FirstRunFixedCommitmentEditorDraft
    ) throws -> [RecurringTimePatternWriteValues] {
        let label = try normalizedLabel(draft.label)
        return try draft.dayPattern.validatedRows().map { row in
            RecurringTimePatternWriteValues(
                label: label,
                kind: .fixedCommitment,
                weekdays: try weekdays(row.weekdays),
                timeShape: .fixed(
                    startMinute: row.startMinute,
                    durationMinutes: try duration(from: row.startMinute, to: row.endMinute)
                ),
                treatment: .unavailable,
                activeStartDateKey: draft.activeStartDateKey,
                activeEndDateKey: draft.activeEndDateKey,
                travelBeforeMinutes: row.travelBeforeMinutes,
                travelAfterMinutes: row.travelAfterMinutes,
                origin: .manual,
                provenance: nil
            )
        }
    }

    static func dailyLife(
        from draft: FirstRunDailyLifeEditorDraft
    ) throws -> [RecurringTimePatternWriteValues] {
        let label = try normalizedLabel(draft.label)
        return try draft.dayPattern.validatedRows().map { row in
            let interval = try duration(from: row.startMinute, to: row.endMinute)
            let shape: RecurringLocalTimeShape
            switch row.requiredMinutes.map(FirstRunDailyLifeTimeMode.flexible)
                ?? draft.timeMode {
            case .fixed:
                shape = .fixed(startMinute: row.startMinute, durationMinutes: interval)
            case .flexible(let required):
                guard required > 0, required <= interval else {
                    throw FirstRunDayPatternError.invalidRequiredDuration
                }
                shape = .flexibleProtected(
                    windowStartMinute: row.startMinute,
                    windowLengthMinutes: interval,
                    requiredProtectedMinutes: required
                )
            }
            return RecurringTimePatternWriteValues(
                label: label,
                kind: dailyLifeKind(label: label),
                weekdays: try weekdays(row.weekdays),
                timeShape: shape,
                treatment: .protected,
                activeStartDateKey: draft.activeStartDateKey,
                activeEndDateKey: draft.activeEndDateKey,
                travelBeforeMinutes: 0,
                travelAfterMinutes: 0,
                origin: .manual,
                provenance: nil
            )
        }
    }

    /// The kind a daily-life item takes from its name: a meal when it names one, otherwise time to
    /// keep life running.
    static func dailyLifeKind(label: String) -> RecurringTimePatternKind {
        label.contains("식사") || label.contains("아침")
            || label.contains("점심") || label.contains("저녁") ? .meal : .lifeMaintenance
    }

    private static func duration(from start: Int, to end: Int) throws -> Int {
        guard (0 ..< 1_440).contains(start), (0 ..< 1_440).contains(end) else {
            throw FirstRunDayPatternError.invalidClockMinute(
                !(0 ..< 1_440).contains(start) ? start : end
            )
        }
        let value = (end - start + 1_440) % 1_440
        guard value > 0 else { throw FirstRunDayPatternError.zeroDuration }
        return value
    }

    private static func weekdays(_ values: Set<Int>) throws -> RecurringWeekdaySet {
        let mask = values.reduce(0) { $0 | (1 << ($1 - 1)) }
        return try RecurringWeekdaySet(bitmask: mask)
    }

    private static func normalizedLabel(_ value: String) throws -> String {
        let label = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { throw FirstRunDayPatternError.emptyLabel }
        return label
    }
}

enum FirstRunHumanFormatter {
    static func pattern(_ value: RecurringTimePatternWriteValues) -> String {
        // A sleep reads by the days it starts (`RecurringTimePatternDaySemantics`).
        let days = value.kind == .sleep
            ? sleepDayLabel(RecurringTimePatternDaySemantics.sleepShownDays(
                ofStored: value.weekdays,
                shape: value.timeShape
            ))
            : weekdayLabel(value.weekdays)
        let travel: String
        if value.travelBeforeMinutes == value.travelAfterMinutes,
           value.travelBeforeMinutes > 0 {
            travel = " · 이동 앞뒤 \(durationLabel(value.travelBeforeMinutes))"
        } else {
            var pieces: [String] = []
            if value.travelBeforeMinutes > 0 {
                pieces.append("가기 전 \(durationLabel(value.travelBeforeMinutes))")
            }
            if value.travelAfterMinutes > 0 {
                pieces.append("끝난 뒤 \(durationLabel(value.travelAfterMinutes))")
            }
            travel = pieces.isEmpty ? "" : " · 이동 " + pieces.joined(separator: " / ")
        }

        switch value.timeShape {
        case .fixed(let start, let duration):
            let end = (start + duration) % 1_440
            let interval = "\(clock(start))–\(clock(end))"
            if value.kind == .sleep {
                return "\(days) \(interval) · \(durationLabel(duration))"
            }
            return "\(days) \(interval) \(value.label) · \(durationLabel(duration))\(travel)"
        case .flexibleProtected(let start, let window, let required):
            let end = (start + window) % 1_440
            return "\(days) \(clock(start))–\(clock(end)) 사이 · \(value.label) 약 \(durationLabel(required))"
        }
    }

    static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", (minute / 60) % 24, minute % 60)
    }

    static func durationLabel(_ minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        switch (hours, remainder) {
        case (0, let value): return "\(value)분"
        case (let value, 0): return "\(value)시간"
        default: return "\(hours)시간 \(remainder)분"
        }
    }

    /// A sleep's days, Sunday first. It never says 평일 or 주말, which would read like the 평일/주말
    /// choice that groups 일–목 and 금·토 for sleep; all seven read 매일.
    static func sleepDayLabel(_ days: Set<Int>) -> String {
        if days == Set(1 ... 7) { return "매일" }
        let order = [(1, "일"), (2, "월"), (3, "화"), (4, "수"), (5, "목"), (6, "금"), (7, "토")]
        return order.compactMap { days.contains($0.0) ? $0.1 : nil }.joined(separator: "·")
    }

    static func sleepDayLabel(_ days: RecurringWeekdaySet) -> String {
        sleepDayLabel(Set((1 ... 7).filter { days.contains(calendarWeekday: $0) }))
    }

    static func weekdayLabel(_ weekdays: RecurringWeekdaySet) -> String {
        if weekdays.bitmask == 0x7f { return "매일" }
        if weekdays.bitmask == 0b0111110 { return "평일" }
        if weekdays.bitmask == 0b1000001 { return "주말" }
        let order = [(2, "월"), (3, "화"), (4, "수"), (5, "목"),
                     (6, "금"), (7, "토"), (1, "일")]
        return order.compactMap { weekday, label in
            weekdays.contains(calendarWeekday: weekday) ? label : nil
        }.joined(separator: "·")
    }
}

struct FirstRunRealityOverlapWarning: Identifiable, Equatable, Sendable {
    let id: String
    let calendarWeekday: Int
    let overlapStartMinute: Int
    let overlapEndMinute: Int
    let firstLabel: String
    let secondLabel: String

    var message: String {
        "\(Self.weekdayName(calendarWeekday)) "
            + "\(FirstRunHumanFormatter.clock(overlapStartMinute))–"
            + "\(FirstRunHumanFormatter.clock(overlapEndMinute))에 "
            + "\(firstLabel)과 \(secondLabel)이 겹쳐요."
    }

    private static func weekdayName(_ weekday: Int) -> String {
        switch weekday {
        case 1: "일요일"
        case 2: "월요일"
        case 3: "화요일"
        case 4: "수요일"
        case 5: "목요일"
        case 6: "금요일"
        case 7: "토요일"
        default: "선택한 날"
        }
    }
}

/// Pure First Run draft analysis. It explains collisions between exact Reality
/// without becoming persistence or scheduling authority. Flexible life windows
/// are intentionally excluded because their meaning is that they may move
/// within the declared range.
enum FirstRunRealityOverlapAnalyzer {
    private static let minutesPerDay = 1_440
    private static let minutesPerWeek = 7 * minutesPerDay

    private enum ComponentKind: Int, Sendable {
        case main = 0
        case travelBefore = 1
        case travelAfter = 2
    }

    private struct Segment: Sendable {
        let patternIndex: Int
        let calendarWeekday: Int
        let startMinute: Int
        let endMinute: Int
        let label: String
        let component: ComponentKind
    }

    static func warnings(
        patterns: [RecurringTimePatternWriteValues]
    ) -> [FirstRunRealityOverlapWarning] {
        let segments = patterns.enumerated().flatMap { patternIndex, pattern in
            exactSegments(patternIndex: patternIndex, pattern: pattern)
        }
        var result: [FirstRunRealityOverlapWarning] = []

        for leftIndex in segments.indices {
            let left = segments[leftIndex]
            for rightIndex in segments.indices where rightIndex > leftIndex {
                let right = segments[rightIndex]
                guard left.patternIndex != right.patternIndex,
                      left.calendarWeekday == right.calendarWeekday,
                      activeRangesOverlap(
                          patterns[left.patternIndex],
                          patterns[right.patternIndex]
                      ) else { continue }
                let overlapStart = max(left.startMinute, right.startMinute)
                let overlapEnd = min(left.endMinute, right.endMinute)
                guard overlapStart < overlapEnd else { continue }

                let ordered = orderedLabels(left, right)
                result.append(FirstRunRealityOverlapWarning(
                    id: [
                        String(left.calendarWeekday), String(overlapStart),
                        String(overlapEnd), String(left.patternIndex),
                        String(right.patternIndex), left.component.rawValue.description,
                        right.component.rawValue.description,
                    ].joined(separator: "-"),
                    calendarWeekday: left.calendarWeekday,
                    overlapStartMinute: overlapStart,
                    overlapEndMinute: overlapEnd,
                    firstLabel: ordered.0,
                    secondLabel: ordered.1
                ))
            }
        }

        return result.sorted {
            let leftDay = mondayFirstIndex($0.calendarWeekday)
            let rightDay = mondayFirstIndex($1.calendarWeekday)
            if leftDay != rightDay { return leftDay < rightDay }
            if $0.overlapStartMinute != $1.overlapStartMinute {
                return $0.overlapStartMinute < $1.overlapStartMinute
            }
            if $0.overlapEndMinute != $1.overlapEndMinute {
                return $0.overlapEndMinute < $1.overlapEndMinute
            }
            return $0.id < $1.id
        }
    }

    private static func exactSegments(
        patternIndex: Int,
        pattern: RecurringTimePatternWriteValues
    ) -> [Segment] {
        guard case .fixed(let startMinute, let durationMinutes) = pattern.timeShape else {
            return []
        }
        var result: [Segment] = []
        for selectedWeekday in 1 ... 7
            where pattern.weekdays.contains(calendarWeekday: selectedWeekday) {
            let startWeekday = RecurringTimePatternDaySemantics.occurrenceStartWeekday(
                selectedWeekday: selectedWeekday,
                kind: pattern.kind,
                timeShape: pattern.timeShape
            )
            let baseStart = mondayFirstIndex(startWeekday) * minutesPerDay + startMinute
            append(
                to: &result,
                patternIndex: patternIndex,
                absoluteStart: baseStart,
                duration: durationMinutes,
                label: pattern.label,
                component: .main
            )
            if pattern.travelBeforeMinutes > 0 {
                append(
                    to: &result,
                    patternIndex: patternIndex,
                    absoluteStart: baseStart - pattern.travelBeforeMinutes,
                    duration: pattern.travelBeforeMinutes,
                    label: "\(pattern.label) 가기 전 이동",
                    component: .travelBefore
                )
            }
            if pattern.travelAfterMinutes > 0 {
                append(
                    to: &result,
                    patternIndex: patternIndex,
                    absoluteStart: baseStart + durationMinutes,
                    duration: pattern.travelAfterMinutes,
                    label: "\(pattern.label) 끝난 뒤 이동",
                    component: .travelAfter
                )
            }
        }
        return result
    }

    private static func append(
        to output: inout [Segment],
        patternIndex: Int,
        absoluteStart: Int,
        duration: Int,
        label: String,
        component: ComponentKind
    ) {
        guard duration > 0 else { return }
        var cursor = positiveModulo(absoluteStart, minutesPerWeek)
        var remaining = min(duration, minutesPerWeek)
        while remaining > 0 {
            let dayIndex = cursor / minutesPerDay
            let startMinute = cursor % minutesPerDay
            let sliceLength = min(remaining, minutesPerDay - startMinute)
            output.append(Segment(
                patternIndex: patternIndex,
                calendarWeekday: calendarWeekday(dayIndex),
                startMinute: startMinute,
                endMinute: startMinute + sliceLength,
                label: label,
                component: component
            ))
            remaining -= sliceLength
            cursor = (cursor + sliceLength) % minutesPerWeek
        }
    }

    private static func orderedLabels(_ left: Segment, _ right: Segment) -> (String, String) {
        let leftKey = (left.component == .main ? 0 : 1, left.label)
        let rightKey = (right.component == .main ? 0 : 1, right.label)
        return leftKey <= rightKey ? (left.label, right.label) : (right.label, left.label)
    }

    private static func activeRangesOverlap(
        _ left: RecurringTimePatternWriteValues,
        _ right: RecurringTimePatternWriteValues
    ) -> Bool {
        if let leftEnd = left.activeEndDateKey,
           let rightStart = right.activeStartDateKey,
           leftEnd < rightStart { return false }
        if let rightEnd = right.activeEndDateKey,
           let leftStart = left.activeStartDateKey,
           rightEnd < leftStart { return false }
        return true
    }

    private static func mondayFirstIndex(_ calendarWeekday: Int) -> Int {
        calendarWeekday == 1 ? 6 : calendarWeekday - 2
    }

    private static func calendarWeekday(_ mondayFirstIndex: Int) -> Int {
        mondayFirstIndex == 6 ? 1 : mondayFirstIndex + 2
    }

    private static func positiveModulo(_ value: Int, _ divisor: Int) -> Int {
        let remainder = value % divisor
        return remainder >= 0 ? remainder : remainder + divisor
    }
}

enum FirstRunWeeklyFrameEntryKind: String, Equatable, Sendable {
    case sleep
    case fixedCommitment
    case fixedLife
    case flexibleLife
    case calendarContext
}

struct FirstRunWeeklyFrameEntry: Identifiable, Equatable, Sendable {
    let id: String
    let calendarWeekday: Int
    let startMinute: Int
    let durationMinutes: Int
    let requiredMinutes: Int?
    let label: String
    let kind: FirstRunWeeklyFrameEntryKind
    let travelBeforeMinutes: Int
    let travelAfterMinutes: Int
}

struct FirstRunWeeklyFrameModel: Equatable, Sendable {
    let entries: [FirstRunWeeklyFrameEntry]

    init(
        patterns: [RecurringTimePatternWriteValues],
        calendarEvents: [FirstRunCalendarEvent],
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) {
        var values: [FirstRunWeeklyFrameEntry] = []
        for (patternIndex, pattern) in patterns.enumerated() {
            for weekday in 1 ... 7 where pattern.weekdays.contains(calendarWeekday: weekday) {
                let occurrenceStartWeekday = RecurringTimePatternDaySemantics
                    .occurrenceStartWeekday(
                        selectedWeekday: weekday,
                        kind: pattern.kind,
                        timeShape: pattern.timeShape
                    )
                let start: Int
                let duration: Int
                let required: Int?
                let kind: FirstRunWeeklyFrameEntryKind
                switch pattern.timeShape {
                case .fixed(let minute, let length):
                    start = minute
                    duration = length
                    required = nil
                    switch pattern.kind {
                    case .sleep: kind = .sleep
                    case .fixedCommitment: kind = .fixedCommitment
                    default: kind = .fixedLife
                    }
                case .flexibleProtected(let minute, let window, let protected):
                    start = minute
                    duration = window
                    required = protected
                    kind = .flexibleLife
                }
                values.append(contentsOf: Self.slices(
                    baseID: "pattern-\(patternIndex)-day-\(weekday)",
                    calendarWeekday: occurrenceStartWeekday,
                    startMinute: start,
                    durationMinutes: duration,
                    requiredMinutes: required,
                    label: pattern.label,
                    kind: kind,
                    travelBeforeMinutes: pattern.travelBeforeMinutes,
                    travelAfterMinutes: pattern.travelAfterMinutes
                ))
            }
        }
        let promotedProvenance = Set(patterns.compactMap { pattern in
            pattern.origin == .calendarConfirmed ? pattern.provenance : nil
        })
        for (eventIndex, event) in calendarEvents.enumerated()
            where !event.isAllDay && !promotedProvenance.contains(event.provenance) {
            let components = calendar.dateComponents([.weekday, .hour, .minute], from: event.start)
            let duration = max(1, Int(event.end.timeIntervalSince(event.start) / 60))
            values.append(contentsOf: Self.slices(
                baseID: "calendar-\(eventIndex)-\(event.id)",
                calendarWeekday: components.weekday ?? 1,
                startMinute: (components.hour ?? 0) * 60 + (components.minute ?? 0),
                durationMinutes: duration,
                requiredMinutes: nil,
                label: event.title,
                kind: .calendarContext,
                travelBeforeMinutes: 0,
                travelAfterMinutes: 0
            ))
        }
        entries = values.sorted {
            if $0.calendarWeekday != $1.calendarWeekday {
                return $0.calendarWeekday < $1.calendarWeekday
            }
            if $0.startMinute != $1.startMinute { return $0.startMinute < $1.startMinute }
            if $0.kind.rawValue != $1.kind.rawValue { return $0.kind.rawValue < $1.kind.rawValue }
            return $0.id < $1.id
        }
    }

    private static func slices(
        baseID: String,
        calendarWeekday: Int,
        startMinute: Int,
        durationMinutes: Int,
        requiredMinutes: Int?,
        label: String,
        kind: FirstRunWeeklyFrameEntryKind,
        travelBeforeMinutes: Int,
        travelAfterMinutes: Int
    ) -> [FirstRunWeeklyFrameEntry] {
        var output: [FirstRunWeeklyFrameEntry] = []
        var weekday = calendarWeekday
        var start = startMinute
        var remaining = durationMinutes
        var requiredRemaining = requiredMinutes
        var sliceIndex = 0
        while remaining > 0 {
            let length = min(remaining, 1_440 - start)
            let isFirst = sliceIndex == 0
            let isLast = remaining == length
            let sliceRequired: Int?
            if let remainingRequired = requiredRemaining {
                let value = isLast
                    ? remainingRequired
                    : min(remainingRequired, Int(
                        (Double(requiredMinutes ?? 0) * Double(length)
                            / Double(max(1, durationMinutes))).rounded()
                    ))
                sliceRequired = value > 0 ? value : nil
                requiredRemaining = max(0, remainingRequired - value)
            } else {
                sliceRequired = nil
            }
            output.append(FirstRunWeeklyFrameEntry(
                id: "\(baseID)-slice-\(sliceIndex)",
                calendarWeekday: weekday,
                startMinute: start,
                durationMinutes: length,
                requiredMinutes: sliceRequired,
                label: label,
                kind: kind,
                travelBeforeMinutes: isFirst ? travelBeforeMinutes : 0,
                travelAfterMinutes: isLast ? travelAfterMinutes : 0
            ))
            remaining -= length
            start = 0
            weekday = weekday == 7 ? 1 : weekday + 1
            sliceIndex += 1
        }
        return output
    }
}

enum FirstRunLifeMapLeafDraft: Equatable, Sendable {
    case project(FirstRunProjectDraft)
    case routine(FirstRunRoutineDraft)
}

struct FirstRunLifeMapLeaf: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let detail: String?
    var draft: FirstRunLifeMapLeafDraft? = nil
}

struct FirstRunLifeMapArea: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    var projects: [FirstRunLifeMapLeaf]
    var routines: [FirstRunLifeMapLeaf]
    var draft: FirstRunAreaDraft? = nil
}

struct FirstRunLifeMapModel: Equatable, Sendable {
    let areas: [FirstRunLifeMapArea]
    let unassignedProjects: [FirstRunLifeMapLeaf]
    let unassignedRoutines: [FirstRunLifeMapLeaf]

    init(knownFacts: FirstRunKnownFacts, draft: FirstRunLifeStructureDraft) {
        var result: [String: FirstRunLifeMapArea] = [:]
        var order: [String] = []
        var areaKeyByExistingID: [UUID: String] = [:]
        var areaKeyByDraftID: [String: String] = [:]

        for area in knownFacts.areas {
            let key = "existing:\(area.id.uuidString)"
            guard result[key] == nil else { continue }
            order.append(key)
            areaKeyByExistingID[area.id] = key
            result[key] = FirstRunLifeMapArea(
                id: key, name: area.name, projects: [], routines: []
            )
        }
        for area in draft.areas {
            let normalized = area.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let existingKey = order.first(where: { result[$0]?.name.lowercased() == normalized }) {
                areaKeyByDraftID[area.id] = existingKey
                continue
            }
            let key = "draft:\(area.id)"
            guard result[key] == nil else { continue }
            order.append(key)
            areaKeyByDraftID[area.id] = key
            result[key] = FirstRunLifeMapArea(
                id: key, name: area.name, projects: [], routines: [], draft: area
            )
        }

        var unassignedProjects: [FirstRunLifeMapLeaf] = []
        var projectKeys = Set<String>()
        for project in knownFacts.projects {
            let key = "existing:\(project.id.uuidString)"
            let areaKey = project.lifeAreaID.flatMap { areaKeyByExistingID[$0] }
            let semantic = project.title.trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard projectKeys.insert("\(areaKey ?? "none")|\(semantic)").inserted else {
                continue
            }
            let leaf = FirstRunLifeMapLeaf(
                id: key, title: project.title, detail: nil
            )
            if let areaKey {
                result[areaKey]?.projects.append(leaf)
            } else {
                unassignedProjects.append(leaf)
            }
        }
        for project in draft.projects {
            let semantic = project.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let areaKey = project.areaDraftID.flatMap { areaKeyByDraftID[$0] }
                ?? project.existingAreaID.flatMap { areaKeyByExistingID[$0] }
            let key = "draft:\(project.id)"
            guard projectKeys.insert("\(areaKey ?? "none")|\(semantic)").inserted else { continue }
            let leaf = FirstRunLifeMapLeaf(
                id: key, title: project.title, detail: nil, draft: .project(project)
            )
            if let areaKey { result[areaKey]?.projects.append(leaf) }
            else { unassignedProjects.append(leaf) }
        }

        var unassignedRoutines: [FirstRunLifeMapLeaf] = []
        var routineKeys = Set<String>()
        for routine in knownFacts.routines {
            let key = "existing:\(routine.id.uuidString)"
            let areaKey = routine.lifeAreaID.flatMap { areaKeyByExistingID[$0] }
            let semantic = routine.title.trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard routineKeys.insert("\(areaKey ?? "none")|\(semantic)").inserted else {
                continue
            }
            let leaf = FirstRunLifeMapLeaf(
                id: key,
                title: routine.title,
                detail: "주 \(routine.targetOccurrencesPerWeek)회 목표"
            )
            if let areaKey {
                result[areaKey]?.routines.append(leaf)
            } else {
                unassignedRoutines.append(leaf)
            }
        }
        for routine in draft.routines {
            let semantic = routine.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let areaKey = routine.areaDraftID.flatMap { areaKeyByDraftID[$0] }
                ?? routine.existingAreaID.flatMap { areaKeyByExistingID[$0] }
            let key = "draft:\(routine.id)"
            guard routineKeys.insert("\(areaKey ?? "none")|\(semantic)").inserted else { continue }
            let detail: String
            switch routine.target {
            case .desired(let desired): detail = "주 \(desired)회 목표"
            case .band(let minimum, let desired): detail = "최소 \(minimum)회 · 목표 \(desired)회"
            }
            let leaf = FirstRunLifeMapLeaf(
                id: key, title: routine.title, detail: detail, draft: .routine(routine)
            )
            if let areaKey { result[areaKey]?.routines.append(leaf) }
            else { unassignedRoutines.append(leaf) }
        }

        areas = order.compactMap { key in
            guard var area = result[key] else { return nil }
            area.projects.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            area.routines.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            return area
        }
        self.unassignedProjects = unassignedProjects.sorted { $0.title < $1.title }
        self.unassignedRoutines = unassignedRoutines.sorted { $0.title < $1.title }
    }
}
