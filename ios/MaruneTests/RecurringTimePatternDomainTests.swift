import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Phase 8C-A.2D recurring time pattern domain")
struct RecurringTimePatternDomainTests {
    private let seoul = Self.calendar("Asia/Seoul")

    @Test("weekly and shape validation preserves fixed and flexible semantics")
    func validation() throws {
        #expect(throws: RecurringTimePatternValidationError.self) {
            _ = try RecurringWeekdaySet(bitmask: 0)
        }
        #expect(try RecurringWeekdaySet(bitmask: 1 << 2).bitmask == 4)
        #expect(try RecurringWeekdaySet(bitmask: (1 << 1) | (1 << 3)).bitmask == 10)

        #expect(throws: RecurringTimePatternValidationError.self) {
            _ = try pattern(shape: .fixed(startMinute: 60, durationMinutes: 0))
        }
        #expect(throws: RecurringTimePatternValidationError.self) {
            _ = try pattern(shape: .fixed(
                startMinute: 60,
                durationMinutes: RecurringTimePatternValue.maximumFixedDurationMinutes + 1
            ))
        }
        _ = try pattern(shape: .fixed(startMinute: 23 * 60 + 30, durationMinutes: 450))
        let fixedProtected = try pattern(
            shape: .fixed(startMinute: 12 * 60, durationMinutes: 60),
            treatment: .protected
        )
        #expect(fixedProtected.treatment == .protected)
        _ = try pattern(
            shape: .flexibleProtected(
                windowStartMinute: 18 * 60 + 30,
                windowLengthMinutes: 90,
                requiredProtectedMinutes: 60
            ),
            treatment: .protected
        )
        #expect(throws: RecurringTimePatternValidationError.self) {
            _ = try pattern(
                shape: .flexibleProtected(
                    windowStartMinute: 1_110,
                    windowLengthMinutes: 90,
                    requiredProtectedMinutes: 91
                ),
                treatment: .protected
            )
        }
        #expect(throws: RecurringTimePatternValidationError.self) {
            _ = try pattern(
                shape: .flexibleProtected(
                    windowStartMinute: 1_110,
                    windowLengthMinutes: 90,
                    requiredProtectedMinutes: 60
                ),
                treatment: .unavailable
            )
        }
        #expect(throws: RecurringTimePatternValidationError.self) {
            _ = try pattern(
                kind: .fixedCommitment,
                travelBefore: -1
            )
        }
        _ = try pattern(
            kind: .fixedCommitment,
            travelBefore: 40,
            travelAfter: 40
        )
        #expect(throws: RecurringTimePatternValidationError.self) {
            _ = try pattern(activeStart: "2026-09-01", activeEnd: "2026-08-31")
        }
        _ = try pattern(activeStart: nil, activeEnd: nil)
    }

    @Test("a usual-week slot has its treatment's shape and target, and protected time keeps its rules")
    func usualWeekSlotValidation() throws {
        let routine = UUID()
        let project = UUID()
        let task = UUID()
        func slot(
            _ treatment: RecurringTimePatternTreatment,
            kind: RecurringTimePatternKind = .custom,
            shape: RecurringLocalTimeShape = .fixed(startMinute: 420, durationMinutes: 90),
            travel: Int = 0,
            label: String = "운동",
            routineID: UUID? = nil,
            projectID: UUID? = nil,
            workItemID: UUID? = nil
        ) throws -> RecurringTimePatternValue {
            try RecurringTimePatternValue(
                label: label, kind: kind, weekdays: RecurringWeekdaySet(bitmask: 0b0111110), timeShape: shape,
                treatment: treatment, travelBeforeMinutes: travel, travelAfterMinutes: travel, origin: .manual,
                projectID: projectID, routineID: routineID, workItemID: workItemID,
                createdAt: Date(timeIntervalSince1970: 1_700_000_000)
            )
        }
        func window(required: Int) -> RecurringLocalTimeShape {
            .flexibleProtected(windowStartMinute: 1_200, windowLengthMinutes: 120, requiredProtectedMinutes: required)
        }
        typealias Failure = RecurringTimePatternValidationError

        // A fixed or shortenable slot points to exactly one routine, project, or task, at a fixed
        // time, and may carry travel.
        for treatment in [RecurringTimePatternTreatment.usualFixed, .usualShortenable] {
            let withTravel = try slot(treatment, travel: 30, routineID: routine)
            #expect(withTravel.routineID == routine)
            #expect(withTravel.travelAfterMinutes == 30)
            #expect(try slot(treatment, projectID: project).projectID == project)
            #expect(try slot(treatment, workItemID: task).workItemID == task)
            #expect(throws: Failure.invalidUsualSlotTarget) { try slot(treatment) }
            #expect(throws: Failure.invalidUsualSlotTarget) { try slot(treatment, routineID: routine, projectID: project) }
            #expect(throws: Failure.invalidUsualSlotTarget) { try slot(treatment, projectID: project, workItemID: task) }
            #expect(throws: Failure.invalidUsualSlotShape) { try slot(treatment, kind: .fixedCommitment, routineID: routine) }
            #expect(throws: Failure.invalidUsualSlotShape) { try slot(treatment, shape: window(required: 60), routineID: routine) }
            #expect(throws: Failure.emptyLabel) { try slot(treatment, label: " ", routineID: routine) }
        }

        // 자유 is a window whose required minutes, none of it to all of it, are its 꼭 쉬는 시간. It
        // points to nothing and has no travel.
        for required in [0, 60, 120] {
            #expect(try slot(.usualFree, shape: window(required: required)).timeShape == window(required: required))
        }
        #expect(throws: Failure.invalidFlexibleWindow) { try slot(.usualFree, shape: window(required: 121)) }
        #expect(throws: Failure.invalidFlexibleWindow) { try slot(.usualFree, shape: window(required: -1)) }
        #expect(throws: Failure.invalidUsualSlotShape) { try slot(.usualFree) }
        #expect(throws: Failure.invalidUsualSlotShape) { try slot(.usualFree, kind: .meal, shape: window(required: 60)) }
        #expect(throws: Failure.invalidUsualSlotShape) { try slot(.usualFree, shape: window(required: 60), travel: 15) }
        #expect(throws: Failure.invalidUsualSlotTarget) { try slot(.usualFree, shape: window(required: 60), routineID: routine) }

        // 완충 is a fixed time that points to nothing and has no travel.
        #expect(try slot(.usualBuffer).treatment == .usualBuffer)
        #expect(throws: Failure.invalidUsualSlotShape) { try slot(.usualBuffer, shape: window(required: 60)) }
        #expect(throws: Failure.invalidUsualSlotShape) { try slot(.usualBuffer, travel: 15) }
        #expect(throws: Failure.invalidUsualSlotShape) { try slot(.usualBuffer, kind: .transit) }
        #expect(throws: Failure.invalidUsualSlotTarget) { try slot(.usualBuffer, projectID: project) }

        // Protected time keeps today's rules: a project only labels it, and it points to no routine or
        // task.
        #expect(try slot(.protected, kind: .fixedCommitment, travel: 20, projectID: project).projectID == project)
        #expect(throws: Failure.invalidUsualSlotTarget) { try slot(.protected, kind: .fixedCommitment, routineID: routine) }
        #expect(throws: Failure.invalidUsualSlotTarget) { try slot(.unavailable, kind: .fixedCommitment, workItemID: task) }
        #expect(throws: Failure.travelRequiresFixedCommitment) { try slot(.protected, travel: 10) }
        #expect(throws: Failure.flexibleMustBeProtected) { try slot(.unavailable, shape: window(required: 60)) }
        #expect(throws: Failure.invalidFlexibleWindow) { try slot(.protected, shape: window(required: 0)) }
        #expect(try slot(.protected, shape: window(required: 120)).treatment == .protected)
        #expect(RecurringTimePatternTreatment.allCases.filter(\.isUsualWeekSlot)
            == [.usualFixed, .usualShortenable, .usualFree, .usualBuffer])
    }

    @Test("weekly projection, inclusive bounds, and cross-midnight are deterministic")
    func weeklyProjection() throws {
        let horizon = try interval("2026-08-24 00:00", "2026-08-31 00:00", calendar: seoul)
        let mondayWednesday = try pattern(
            weekdays: RecurringWeekdaySet(bitmask: (1 << 1) | (1 << 3)),
            shape: .fixed(startMinute: 23 * 60 + 30, durationMinutes: 450),
            activeStart: "2026-08-24",
            activeEnd: "2026-08-26"
        )
        let projector = RecurringTimePatternProjector()
        let first = try projector.project([mondayWednesday], within: horizon, calendar: seoul)
        let second = try projector.project([mondayWednesday], within: horizon, calendar: seoul)
        #expect(first == second)
        #expect(first.map(\.occurrenceDateKey) == ["2026-08-24", "2026-08-26"])
        #expect(first.allSatisfy { $0.interval.durationMinutes == 450 })
        let end = seoul.dateComponents([.weekday, .hour, .minute], from: first[0].interval.end)
        #expect(end.weekday == 3)
        #expect(end.hour == 7)
        #expect(end.minute == 0)

        let everyDay = try pattern(
            weekdays: RecurringWeekdaySet(bitmask: 0x7f),
            shape: .fixed(startMinute: 12 * 60, durationMinutes: 30)
        )
        #expect(try projector.project([everyDay], within: horizon, calendar: seoul).count == 7)
    }

    @Test("overnight sleep weekday identifies the wake day")
    func overnightSleepUsesWakeDay() throws {
        let horizon = try interval("2026-08-25 00:00", "2026-08-27 12:00", calendar: seoul)
        let wednesdaySleep = try pattern(
            kind: .sleep,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 3),
            shape: .fixed(startMinute: 23 * 60, durationMinutes: 8 * 60)
        )

        let projected = try RecurringTimePatternProjector().project(
            [wednesdaySleep],
            within: horizon,
            calendar: seoul
        )
        #expect(projected.count == 1)
        let occurrence = try #require(projected.first)
        let start = seoul.dateComponents(
            [.weekday, .hour, .minute],
            from: occurrence.interval.start
        )
        let end = seoul.dateComponents(
            [.weekday, .hour, .minute],
            from: occurrence.interval.end
        )

        #expect(occurrence.occurrenceDateKey == "2026-08-26")
        #expect(start.weekday == 3)
        #expect(start.hour == 23)
        #expect(start.minute == 0)
        #expect(end.weekday == 4)
        #expect(end.hour == 7)
        #expect(end.minute == 0)
    }

    @Test("a sleep is shown on the day it starts, a start before noon counting as the day before")
    func sleepShownDayTable() throws {
        // Shown day -> stored weekday (the day the user wakes) -> when the sleep starts, in the
        // week of Monday 2026-08-24. Weekdays: Sunday = 1.
        struct Case {
            let name: String
            let shape: RecurringLocalTimeShape
            let shown: Int
            let stored: Int
            let startDay: Int
            let startMinute: Int
        }
        func fixed(_ start: Int, _ length: Int) -> RecurringLocalTimeShape {
            .fixed(startMinute: start, durationMinutes: length)
        }
        func window(_ start: Int, _ length: Int) -> RecurringLocalTimeShape {
            .flexibleProtected(
                windowStartMinute: start, windowLengthMinutes: length, requiredProtectedMinutes: 60
            )
        }
        let cases = [
            Case(name: "23:00–07:00", shape: fixed(23 * 60, 8 * 60), shown: 2, stored: 3, startDay: 2, startMinute: 23 * 60),
            Case(name: "01:00–09:00", shape: fixed(60, 8 * 60), shown: 7, stored: 1, startDay: 1, startMinute: 60),
            Case(name: "13:00–14:00", shape: fixed(13 * 60, 60), shown: 2, stored: 2, startDay: 2, startMinute: 13 * 60),
            Case(name: "20:00–23:30", shape: fixed(20 * 60, 210), shown: 2, stored: 2, startDay: 2, startMinute: 20 * 60),
            Case(name: "22:00–24:00", shape: fixed(22 * 60, 120), shown: 2, stored: 3, startDay: 2, startMinute: 22 * 60),
            Case(name: "11:59 start", shape: fixed(11 * 60 + 59, 60), shown: 2, stored: 3, startDay: 3, startMinute: 11 * 60 + 59),
            Case(name: "12:00 start", shape: fixed(12 * 60, 60), shown: 2, stored: 2, startDay: 2, startMinute: 12 * 60),
            Case(name: "11:00 + 13 h", shape: fixed(11 * 60, 13 * 60), shown: 2, stored: 4, startDay: 3, startMinute: 11 * 60),
            Case(name: "window 23:00 + 9 h", shape: window(23 * 60, 9 * 60), shown: 2, stored: 3, startDay: 2, startMinute: 23 * 60),
            Case(name: "window 01:00 + 9 h", shape: window(60, 9 * 60), shown: 7, stored: 1, startDay: 1, startMinute: 60),
            Case(name: "window 13:00 + 2 h", shape: window(13 * 60, 2 * 60), shown: 2, stored: 2, startDay: 2, startMinute: 13 * 60),
        ]
        let horizon = try interval("2026-08-24 00:00", "2026-08-31 00:00", calendar: seoul)
        for value in cases {
            let shown = try RecurringWeekdaySet(bitmask: 1 << (value.shown - 1))
            let stored = RecurringTimePatternDaySemantics.storedSleepWeekdays(
                ofShown: shown, shape: value.shape
            )
            #expect(stored.bitmask == 1 << (value.stored - 1), "\(value.name) is stored on the wrong day")
            #expect(
                RecurringTimePatternDaySemantics.sleepShownDays(ofStored: stored, shape: value.shape) == shown,
                "\(value.name) is not shown on the day it was given"
            )
            let projected = try RecurringTimePatternProjector().project(
                [try pattern(
                    kind: .sleep,
                    weekdays: stored,
                    shape: value.shape,
                    // A window must be protected; a fixed sleep may be too.
                    treatment: .protected
                )],
                within: horizon,
                calendar: seoul
            )
            #expect(projected.count == 1, "\(value.name) projects \(projected.count) times")
            let start = seoul.dateComponents(
                [.weekday, .hour, .minute],
                from: try #require(projected.first).interval.start
            )
            #expect(start.weekday == value.startDay, "\(value.name) starts on the wrong day")
            #expect(
                (start.hour ?? 0) * 60 + (start.minute ?? 0) == value.startMinute,
                "\(value.name) starts at the wrong time"
            )
        }
    }

    @Test("every set of days goes from shown to stored and back for each kind of sleep")
    func sleepShownDaysRoundTrip() throws {
        // One shape for each shift: none, one before noon, one past midnight, and both.
        let shapes: [(RecurringLocalTimeShape, Int)] = [
            (.fixed(startMinute: 13 * 60, durationMinutes: 60), 0),
            (.fixed(startMinute: 60, durationMinutes: 8 * 60), 1),
            (.fixed(startMinute: 23 * 60, durationMinutes: 8 * 60), 1),
            (.flexibleProtected(windowStartMinute: 23 * 60, windowLengthMinutes: 9 * 60, requiredProtectedMinutes: 420), 1),
            (.fixed(startMinute: 11 * 60, durationMinutes: 13 * 60), 2),
        ]
        for (shape, shift) in shapes {
            #expect(RecurringTimePatternDaySemantics.sleepShownDayShift(shape) == shift)
            for mask in 1 ... 0x7f {
                let days = try RecurringWeekdaySet(bitmask: mask)
                let stored = RecurringTimePatternDaySemantics.storedSleepWeekdays(ofShown: days, shape: shape)
                #expect(stored.bitmask.nonzeroBitCount == mask.nonzeroBitCount)
                #expect(RecurringTimePatternDaySemantics.sleepShownDays(ofStored: stored, shape: shape) == days)
                let shown = RecurringTimePatternDaySemantics.sleepShownDays(ofStored: days, shape: shape)
                #expect(RecurringTimePatternDaySemantics.storedSleepWeekdays(ofShown: shown, shape: shape) == days)
            }
        }
    }

    @Test("a sleep after midnight entered for Saturday night happens on Sunday")
    func sleepAfterMidnightBelongsToTheNightBefore() throws {
        let shape = RecurringLocalTimeShape.fixed(startMinute: 60, durationMinutes: 8 * 60)
        let sleep = try pattern(
            kind: .sleep,
            weekdays: RecurringTimePatternDaySemantics.storedSleepWeekdays(
                ofShown: try RecurringWeekdaySet(bitmask: 1 << 6),
                shape: shape
            ),
            shape: shape
        )
        let projected = try RecurringTimePatternProjector().project(
            [sleep],
            within: try interval("2026-08-29 00:00", "2026-08-31 00:00", calendar: seoul),
            calendar: seoul
        )

        #expect(projected.count == 1)
        let start = seoul.dateComponents(
            [.weekday, .day, .hour],
            from: try #require(projected.first).interval.start
        )
        #expect(start.weekday == 1)
        #expect(start.day == 30)
        #expect(start.hour == 1)
    }

    @Test("a flexible sleep window that reaches midnight starts the day before its wake day")
    func flexibleSleepUsesWakeDay() throws {
        let horizon = try interval("2026-08-25 00:00", "2026-08-27 12:00", calendar: seoul)
        // Stored on Wednesday: 23:00–08:00 from Tuesday night, keeping 7 hours in one stretch.
        let wednesdaySleep = try pattern(
            kind: .sleep,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 3),
            shape: .flexibleProtected(
                windowStartMinute: 23 * 60,
                windowLengthMinutes: 9 * 60,
                requiredProtectedMinutes: 7 * 60
            ),
            treatment: .protected
        )

        let projected = try RecurringTimePatternProjector().project(
            [wednesdaySleep],
            within: horizon,
            calendar: seoul
        )
        #expect(projected.count == 1)
        let occurrence = try #require(projected.first)
        let start = seoul.dateComponents([.weekday, .hour], from: occurrence.interval.start)
        let end = seoul.dateComponents([.weekday, .hour], from: occurrence.interval.end)
        #expect(occurrence.constraintKind == .flexibleProtected)
        #expect(occurrence.occurrenceDateKey == "2026-08-26")
        #expect(occurrence.requiredProtectedMinutes == 7 * 60)
        #expect(start.weekday == 3)
        #expect(start.hour == 23)
        #expect(end.weekday == 4)
        #expect(end.hour == 8)

        // A sleep window after midnight stays on its day, and a window that is not sleep never moves.
        let early = try pattern(
            kind: .sleep,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 3),
            shape: .flexibleProtected(
                windowStartMinute: 1 * 60,
                windowLengthMinutes: 9 * 60,
                requiredProtectedMinutes: 7 * 60
            ),
            treatment: .protected
        )
        let lateMeal = try pattern(
            kind: .meal,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 3),
            shape: .flexibleProtected(
                windowStartMinute: 23 * 60,
                windowLengthMinutes: 2 * 60,
                requiredProtectedMinutes: 60
            ),
            treatment: .protected
        )
        for (value, weekday, hour) in [(early, 4, 1), (lateMeal, 4, 23)] {
            let projectedStart = try #require(try RecurringTimePatternProjector().project(
                [value], within: horizon, calendar: seoul
            ).first).interval.start
            let components = seoul.dateComponents([.weekday, .hour], from: projectedStart)
            #expect(components.weekday == weekday)
            #expect(components.hour == hour)
        }
    }

    @Test("travel buffers derive around one fixed commitment and move with it")
    func travelProjection() throws {
        let horizon = try interval("2026-08-24 00:00", "2026-08-25 00:00", calendar: seoul)
        let original = try pattern(
            kind: .fixedCommitment,
            shape: .fixed(startMinute: 14 * 60, durationMinutes: 180),
            travelBefore: 40,
            travelAfter: 40
        )
        let projected = try RecurringTimePatternProjector().project(
            [original], within: horizon, calendar: seoul
        )
        #expect(projected.map(\.constraintKind) == [.travelBefore, .fixed, .travelAfter])
        #expect(projected.map { localTime($0.interval.start, calendar: seoul) }
            == ["13:20", "14:00", "17:00"])
        #expect(projected.map { localTime($0.interval.end, calendar: seoul) }
            == ["14:00", "17:00", "17:40"])
        #expect(projected.filter { $0.constraintKind != .fixed }
            .allSatisfy { $0.patternKind == .transit && $0.treatment == .unavailable })

        let moved = try pattern(
            id: original.id,
            kind: .fixedCommitment,
            shape: .fixed(startMinute: 15 * 60, durationMinutes: 180),
            travelBefore: 40,
            travelAfter: 40
        )
        let movedProjection = try RecurringTimePatternProjector().project(
            [moved], within: horizon, calendar: seoul
        )
        #expect(movedProjection.map { localTime($0.interval.start, calendar: seoul) }
            == ["14:20", "15:00", "18:00"])
    }

    @Test("floating wall clock stays local across DST and in Seoul")
    func dstProjection() throws {
        for calendar in [Self.calendar("America/Los_Angeles"), seoul] {
            let horizon = try interval("2026-03-07 00:00", "2026-03-11 00:00", calendar: calendar)
            let value = try pattern(
                weekdays: RecurringWeekdaySet(bitmask: 0x7f),
                shape: .fixed(startMinute: 8 * 60, durationMinutes: 60)
            )
            let values = try RecurringTimePatternProjector().project(
                [value], within: horizon, calendar: calendar
            )
            #expect(values.count == 4)
            #expect(values.allSatisfy {
                calendar.component(.hour, from: $0.interval.start) == 8
            })
        }
    }

    @Test("flexible window preserves one contiguous protected interval without full blocking")
    func flexibleProtection() throws {
        let window = try interval("2026-08-24 18:30", "2026-08-24 20:00", calendar: seoul)
        let constraint = FlexibleProtectedCapacity(
            patternID: UUID(),
            occurrenceDateKey: "2026-08-24",
            window: window,
            requiredMinutes: 60
        )
        #expect(FlexibleProtectedCapacityEvaluator.violations(
            constraints: [constraint], occupiedIntervals: []
        ).isEmpty)
        #expect(FlexibleProtectedCapacityEvaluator.violations(
            constraints: [constraint],
            occupiedIntervals: [try interval(
                "2026-08-24 19:30", "2026-08-24 20:00", calendar: seoul
            )]
        ).isEmpty)
        #expect(FlexibleProtectedCapacityEvaluator.violations(
            constraints: [constraint],
            occupiedIntervals: [try interval(
                "2026-08-24 19:00", "2026-08-24 20:00", calendar: seoul
            )]
        ) == [constraint.patternID])
        #expect(FlexibleProtectedCapacityEvaluator.violations(
            constraints: [constraint], occupiedIntervals: [window]
        ) == [constraint.patternID])

        let pattern = try pattern(
            shape: .flexibleProtected(
                windowStartMinute: 18 * 60 + 30,
                windowLengthMinutes: 90,
                requiredProtectedMinutes: 60
            ),
            treatment: .protected
        )
        let projected = try RecurringTimePatternProjector().project(
            [pattern],
            within: try interval("2026-08-24 00:00", "2026-08-25 00:00", calendar: seoul),
            calendar: seoul
        )
        #expect(projected.count == 1)
        #expect(projected[0].interval.durationMinutes == 90)
        #expect(projected[0].requiredProtectedMinutes == 60)
        #expect(projected[0].constraintKind == .flexibleProtected)
    }

    @Test("a flexible window of the whole day projects to that day's 00:00–24:00")
    func wholeDayFlexibleWindow() throws {
        // A 유동 item without a 시간대 (2026-11-20) keeps 60 minutes free in one stretch anywhere
        // in the day.
        let anyHour = try pattern(
            kind: .lifeMaintenance,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 1),
            shape: .flexibleProtected(
                windowStartMinute: 0,
                windowLengthMinutes: 1_440,
                requiredProtectedMinutes: 60
            ),
            treatment: .protected
        )
        // A window is at most one day long.
        #expect(throws: RecurringTimePatternValidationError.self) {
            _ = try pattern(
                shape: .flexibleProtected(
                    windowStartMinute: 0,
                    windowLengthMinutes: 1_441,
                    requiredProtectedMinutes: 60
                ),
                treatment: .protected
            )
        }

        // Monday 2026-08-24 only, from its 00:00 to the next 00:00.
        let projector = RecurringTimePatternProjector()
        let horizon = try interval("2026-08-23 00:00", "2026-08-27 00:00", calendar: seoul)
        let projected = try projector.project([anyHour], within: horizon, calendar: seoul)
        #expect(projected.map(\.occurrenceDateKey) == ["2026-08-24"])
        let monday = try #require(projected.first)
        #expect(monday.interval == (try interval("2026-08-24 00:00", "2026-08-25 00:00", calendar: seoul)))
        #expect(monday.interval.durationMinutes == 1_440)
        #expect(monday.constraintKind == .flexibleProtected)
        #expect(monday.treatment == .protected)
        #expect(monday.requiredProtectedMinutes == 60)

        // The day the clocks go forward has 23 hours, and the window is that whole day.
        let losAngeles = Self.calendar("America/Los_Angeles")
        let sunday = try pattern(
            kind: .lifeMaintenance,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 0),
            shape: .flexibleProtected(
                windowStartMinute: 0,
                windowLengthMinutes: 1_440,
                requiredProtectedMinutes: 60
            ),
            treatment: .protected
        )
        let springForward = try projector.project(
            [sunday],
            within: try interval("2026-03-07 00:00", "2026-03-10 00:00", calendar: losAngeles),
            calendar: losAngeles
        )
        #expect(springForward.map(\.occurrenceDateKey) == ["2026-03-08"])
        let shortDay = try #require(springForward.first)
        #expect(shortDay.interval == (try interval("2026-03-08 00:00", "2026-03-09 00:00", calendar: losAngeles)))
        #expect(shortDay.interval.durationMinutes == 23 * 60)
        #expect(shortDay.requiredProtectedMinutes == 60)
    }

    @Test("bounded projection scales by patterns times horizon days")
    func boundedScale() throws {
        let horizon = try interval("2026-08-24 00:00", "2026-09-21 00:00", calendar: seoul)
        let patterns = try (0 ..< 500).map { index in
            try pattern(
                id: UUID(uuidString: String(
                    format: "00000000-0000-0000-0000-%012d", index + 1
                ))!,
                weekdays: RecurringWeekdaySet(bitmask: 0x7f),
                shape: .fixed(startMinute: index % 1_440, durationMinutes: 1)
            )
        }
        let first = try RecurringTimePatternProjector().project(
            patterns, within: horizon, calendar: seoul
        )
        let second = try RecurringTimePatternProjector().project(
            patterns.reversed(), within: horizon, calendar: seoul
        )
        #expect(first.count == 14_000)
        #expect(first == second)
    }

    @MainActor
    @Test("projection is transient and creates no ScheduledBlock")
    func projectionDoesNotPersist() async throws {
        let persistence = try PersistenceController.preview()
        let horizon = try interval("2026-08-24 00:00", "2026-08-25 00:00", calendar: seoul)
        _ = try RecurringTimePatternProjector().project(
            [try pattern()], within: horizon, calendar: seoul
        )
        #expect(try persistence.container.mainContext.fetchCount(
            FetchDescriptor<ScheduledBlock>()
        ) == 0)
    }

    private func pattern(
        id: UUID = UUID(uuidString: "00000000-0000-0000-0000-00000000A2D1")!,
        kind: RecurringTimePatternKind = .fixedCommitment,
        weekdays: RecurringWeekdaySet = try! RecurringWeekdaySet(bitmask: 1 << 1),
        shape: RecurringLocalTimeShape = .fixed(startMinute: 14 * 60, durationMinutes: 180),
        treatment: RecurringTimePatternTreatment = .unavailable,
        activeStart: String? = nil,
        activeEnd: String? = nil,
        travelBefore: Int = 0,
        travelAfter: Int = 0
    ) throws -> RecurringTimePatternValue {
        try RecurringTimePatternValue(
            id: id,
            label: "Synthetic pattern",
            kind: kind,
            weekdays: weekdays,
            timeShape: shape,
            treatment: treatment,
            activeStartDateKey: activeStart,
            activeEndDateKey: activeEnd,
            travelBeforeMinutes: travelBefore,
            travelAfterMinutes: travelAfter,
            origin: .manual,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    private func interval(
        _ start: String,
        _ end: String,
        calendar: Calendar
    ) throws -> PlanningTimeInterval {
        try PlanningTimeInterval(
            start: try Self.date(start, calendar: calendar),
            end: try Self.date(end, calendar: calendar)
        )
    }

    private func localTime(_ date: Date, calendar: Calendar) -> String {
        let values = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", values.hour!, values.minute!)
    }

    private static func calendar(_ identifier: String) -> Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: identifier)!
        value.locale = Locale(identifier: "en_US_POSIX")
        return value
    }

    private static func date(_ value: String, calendar: Calendar) throws -> Date {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return try #require(formatter.date(from: value))
    }
}
