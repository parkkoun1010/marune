import Foundation
import Testing
@testable import Marune

@Suite("Phase 8C-A.2 First Run UX v2 editing contract")
struct Phase8CA2FirstRunUXV2EditingTests {
    @Test("day grouping defaults to every day with one canonical row")
    func everyDayDefault() throws {
        let draft = FirstRunDayPatternDraft.sleepDefault()

        #expect(draft.mode == .everyDay)
        #expect(draft.rows.count == 1)
        #expect(draft.rows[0].weekdays == Set(1 ... 7))
        #expect(try draft.validatedRows().count == 1)
    }

    @Test("weekday weekend mode creates the exact two disjoint groups")
    func weekdayWeekend() throws {
        // A sleep's groups are 일–목 and 금·토 nights, which wake on 월–금 and 토·일.
        var draft = FirstRunDayPatternDraft.sleepDefault()
        #expect(draft.holdsSleepDays)
        draft.selectMode(.weekdayWeekend)

        #expect(draft.rows.map(\.weekdays) == [Set(1 ... 5), Set([6, 7])])
        #expect(try draft.validatedRows().flatMap(\.weekdays).sorted() == Array(1 ... 7))

        // Anything else keeps 월–금 and 토·일.
        var other = FirstRunDayPatternDraft.everyDay(startMinute: 9 * 60, endMinute: 10 * 60)
        #expect(!other.holdsSleepDays)
        other.selectMode(.weekdayWeekend)
        #expect(other.rows.map(\.weekdays) == [Set(2 ... 6), Set([1, 7])])
        #expect(try other.validatedRows().flatMap(\.weekdays).sorted() == Array(1 ... 7))
    }

    @Test("custom mode supports multiple multi-day rows")
    func customGroups() throws {
        var draft = FirstRunDayPatternDraft.sleepDefault()
        draft.selectMode(.custom)
        draft.rows = [
            .init(id: "a", weekdays: [2, 3, 5], startMinute: 60, endMinute: 480),
            .init(id: "b", weekdays: [4, 6], startMinute: 120, endMinute: 540),
            .init(id: "c", weekdays: [1, 7], startMinute: 180, endMinute: 660),
        ]

        #expect(try draft.validatedRows().count == 3)
        #expect(draft.unassignedWeekdays.isEmpty)
    }

    @Test("duplicate or missing custom weekdays fail clearly")
    func invalidCustomCoverage() {
        var duplicate = FirstRunDayPatternDraft.sleepDefault()
        duplicate.selectMode(.custom)
        duplicate.rows = [
            .init(id: "a", weekdays: [2, 3], startMinute: 60, endMinute: 480),
            .init(id: "b", weekdays: [3, 4, 5, 6, 7, 1], startMinute: 120, endMinute: 540),
        ]
        #expect(throws: FirstRunDayPatternError.duplicateWeekday(3)) {
            _ = try duplicate.validatedRows()
        }

        var missing = FirstRunDayPatternDraft.sleepDefault()
        missing.selectMode(.custom)
        missing.rows = [
            .init(id: "a", weekdays: [2, 3, 4, 5, 6], startMinute: 60, endMinute: 480),
        ]
        #expect(throws: FirstRunDayPatternError.unassignedWeekdays([1, 7])) {
            _ = try missing.validatedRows()
        }
    }

    @Test("switching day modes replaces stale custom rows")
    func modeSwitchClearsStaleRows() {
        var draft = FirstRunDayPatternDraft.sleepDefault()
        draft.selectMode(.custom)
        draft.rows = [
            .init(id: "old", weekdays: [2], startMinute: 123, endMinute: 456),
        ]

        draft.selectMode(.weekdayWeekend)
        #expect(draft.rows.map(\.id) == ["weekday", "weekend"])
        #expect(draft.rows.allSatisfy { $0.startMinute != 123 })

        draft.selectMode(.everyDay)
        #expect(draft.rows.map(\.id) == ["every-day"])
        #expect(draft.rows[0].weekdays == Set(1 ... 7))
    }

    @Test("sleep groups become exact cross-midnight patterns without raw duration input")
    func sleepPatternConstruction() throws {
        var draft = FirstRunDayPatternDraft.sleepDefault()
        draft.rows[0].startMinute = 23 * 60 + 35
        draft.rows[0].endMinute = 7 * 60 + 10

        let values = try FirstRunPatternFactory.sleep(from: draft)
        #expect(values.count == 1)
        #expect(values[0].weekdays.bitmask == 0x7f)
        #expect(values[0].timeShape == .fixed(
            startMinute: 23 * 60 + 35,
            durationMinutes: 7 * 60 + 35
        ))
    }

    @Test("a sleep row's days are the days it starts, so an overnight sleep starts on the night it is chosen for")
    func overnightSleepStartsOnItsChosenNight() throws {
        let draft = FirstRunDayPatternDraft.custom(rows: [
            .init(
                id: "after-midnight",
                weekdays: [2, 3, 5, 6],
                startMinute: 0,
                endMinute: 7 * 60 + 30
            ),
            .init(
                id: "wednesday-night",
                weekdays: [4],
                startMinute: 23 * 60,
                endMinute: 7 * 60
            ),
            .init(
                id: "weekend-nights",
                weekdays: [1, 7],
                startMinute: 60,
                endMinute: 9 * 60
            ),
        ], requiresCompleteWeek: true)

        let patterns = try FirstRunPatternFactory.sleep(from: draft)
        let overnight = try #require(patterns.first {
            $0.timeShape == .fixed(startMinute: 23 * 60, durationMinutes: 8 * 60)
        })
        // Wednesday night is stored on Thursday, the day the user wakes.
        #expect(overnight.weekdays.bitmask == 1 << 4)

        let entries = FirstRunWeeklyFrameModel(
            patterns: patterns,
            calendarEvents: []
        ).entries.filter { $0.kind == .sleep }

        #expect(entries.count == 8)
        // It starts on Wednesday night and ends on Thursday morning.
        #expect(entries.contains {
            $0.calendarWeekday == 4 && $0.startMinute == 23 * 60
                && $0.durationMinutes == 60
        })
        #expect(entries.contains {
            $0.calendarWeekday == 5 && $0.startMinute == 0
                && $0.durationMinutes == 7 * 60
        })
        #expect(!entries.contains {
            $0.calendarWeekday == 3 && $0.startMinute == 23 * 60
        })
        // Monday night's sleep after midnight happens on Tuesday at 00:00, not on Monday.
        #expect(entries.contains {
            $0.calendarWeekday == 3 && $0.startMinute == 0
                && $0.durationMinutes == 7 * 60 + 30
        })
        #expect(!entries.contains {
            $0.calendarWeekday == 2 && $0.startMinute == 0
                && $0.durationMinutes == 7 * 60 + 30
        })
    }

    @Test("a stored sleep comes back to the editor by the days it starts and saves the same")
    func sleepRoundTripsThroughTheEditor() throws {
        var draft = FirstRunDayPatternDraft.sleepDefault()
        draft.selectMode(.weekdayWeekend)
        draft.rows[1].startMinute = 60
        draft.rows[1].endMinute = 10 * 60
        let stored = try FirstRunPatternFactory.sleep(from: draft)
        // 일–목 nights at 23:00 wake 월–금, and 금·토 nights at 01:00, after midnight, wake 토·일:
        // what 평일/주말 stored before the days became the days sleep starts.
        #expect(stored.map(\.weekdays.bitmask) == [0b0111110, 0b1000001])

        let edited = FirstRunView.dayPattern(from: stored, requiresCompleteWeek: true)
        #expect(edited.holdsSleepDays)
        #expect(edited.mode == .weekdayWeekend)
        #expect(edited.rows.map(\.weekdays) == [Set(1 ... 5), Set([6, 7])])
        #expect(edited.rows.map(\.startMinute) == [23 * 60, 60])
        #expect(try FirstRunPatternFactory.sleep(from: edited) == stored)
        // Sleep names its days, Sunday first, and never says 평일 or 주말.
        #expect(FirstRunHumanFormatter.pattern(stored[0]) == "일·월·화·수·목 23:00–07:00 · 8시간")
        #expect(FirstRunHumanFormatter.pattern(stored[1]) == "금·토 01:00–10:00 · 9시간")

        // Something that is not sleep keeps 월–금 and 토·일 and its 평일/주말 names.
        var lesson = FirstRunFixedCommitmentEditorDraft.clean()
        lesson.label = "수업"
        lesson.dayPattern.selectMode(.weekdayWeekend)
        let lessons = try FirstRunPatternFactory.fixedCommitment(from: lesson)
        #expect(lessons.map(\.weekdays.bitmask) == [0b0111110, 0b1000001])
        let lessonRows = FirstRunView.dayPattern(from: lessons, requiresCompleteWeek: false)
        #expect(!lessonRows.holdsSleepDays)
        #expect(lessonRows.mode == .weekdayWeekend)
        #expect(lessonRows.rows.map(\.weekdays) == [Set(2 ... 6), Set([1, 7])])
        #expect(FirstRunHumanFormatter.pattern(lessons[0]).hasPrefix("평일 "))
    }

    @Test("a midnight-ending sleep slice stays inside the day column")
    func midnightSleepSliceStaysInsideDayColumn() {
        let layout = FirstRunWeeklyFrameLayout.blockMetrics(
            startMinute: 23 * 60,
            durationMinutes: 60,
            kind: .sleep,
            usableHeight: 199
        )

        #expect(layout.height > 0)
        #expect(layout.maxY <= 199)
    }

    @Test("a short block keeps its readable minimum height when space remains")
    func shortBlockKeepsMinimumHeightAwayFromBoundary() {
        let layout = FirstRunWeeklyFrameLayout.blockMetrics(
            startMinute: 12 * 60,
            durationMinutes: 30,
            kind: .sleep,
            usableHeight: 199
        )

        #expect(layout.height == 16)
        #expect(layout.maxY < 199)
    }

    @Test("exact life Reality warns about the physical walkthrough travel collisions")
    func exactRealityWarnsAboutTravelCollisions() throws {
        let tuesdayClass = RecurringTimePatternWriteValues(
            label: "사용자 인지 공학", kind: .fixedCommitment,
            weekdays: try RecurringWeekdaySet(bitmask: 1 << 2),
            timeShape: .fixed(startMinute: 10 * 60, durationMinutes: 120),
            treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
            travelBeforeMinutes: 60, travelAfterMinutes: 60,
            origin: .manual, provenance: nil
        )
        let thursdayClass = RecurringTimePatternWriteValues(
            label: "사용자 인지 공학", kind: .fixedCommitment,
            weekdays: try RecurringWeekdaySet(bitmask: 1 << 4),
            timeShape: .fixed(startMinute: 9 * 60, durationMinutes: 60),
            treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
            travelBeforeMinutes: 60, travelAfterMinutes: 60,
            origin: .manual, provenance: nil
        )
        func meal(_ label: String, start: Int, duration: Int) throws
            -> RecurringTimePatternWriteValues {
            RecurringTimePatternWriteValues(
                label: label, kind: .meal,
                weekdays: try RecurringWeekdaySet(bitmask: 0x7f),
                timeShape: .fixed(startMinute: start, durationMinutes: duration),
                treatment: .protected, activeStartDateKey: nil, activeEndDateKey: nil,
                travelBeforeMinutes: 0, travelAfterMinutes: 0,
                origin: .manual, provenance: nil
            )
        }

        let warnings = FirstRunRealityOverlapAnalyzer.warnings(patterns: [
            tuesdayClass,
            thursdayClass,
            try meal("아침", start: 8 * 60, duration: 30),
            try meal("점심", start: 12 * 60, duration: 60),
            try meal("저녁", start: 20 * 60, duration: 30),
        ])

        #expect(warnings.map(\.message) == [
            "화요일 12:00–13:00에 점심과 사용자 인지 공학 끝난 뒤 이동이 겹쳐요.",
            "목요일 08:00–08:30에 아침과 사용자 인지 공학 가기 전 이동이 겹쳐요.",
        ])
    }

    @Test("flexible windows and touching boundaries do not produce overlap warnings")
    func flexibleAndAdjacentRealityDoNotWarn() throws {
        let commitment = RecurringTimePatternWriteValues(
            label: "수업", kind: .fixedCommitment,
            weekdays: try RecurringWeekdaySet(bitmask: 1 << 2),
            timeShape: .fixed(startMinute: 10 * 60, durationMinutes: 120),
            treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
            travelBeforeMinutes: 60, travelAfterMinutes: 60,
            origin: .manual, provenance: nil
        )
        let flexibleLunch = RecurringTimePatternWriteValues(
            label: "점심", kind: .meal,
            weekdays: try RecurringWeekdaySet(bitmask: 1 << 2),
            timeShape: .flexibleProtected(
                windowStartMinute: 11 * 60 + 30,
                windowLengthMinutes: 120,
                requiredProtectedMinutes: 60
            ),
            treatment: .protected, activeStartDateKey: nil, activeEndDateKey: nil,
            travelBeforeMinutes: 0, travelAfterMinutes: 0,
            origin: .manual, provenance: nil
        )
        let adjacent = RecurringTimePatternWriteValues(
            label: "다음 일정", kind: .fixedCommitment,
            weekdays: try RecurringWeekdaySet(bitmask: 1 << 2),
            timeShape: .fixed(startMinute: 13 * 60, durationMinutes: 60),
            treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
            travelBeforeMinutes: 0, travelAfterMinutes: 0,
            origin: .manual, provenance: nil
        )

        #expect(FirstRunRealityOverlapAnalyzer.warnings(
            patterns: [commitment, flexibleLunch]
        ).isEmpty)
        #expect(FirstRunRealityOverlapAnalyzer.warnings(
            patterns: [commitment, adjacent]
        ).isEmpty)
    }

    @Test("flexible daily life preserves window and required duration")
    func flexibleDailyLife() throws {
        let draft = FirstRunDailyLifeEditorDraft(
            label: "저녁",
            dayPattern: .everyDay(startMinute: 18 * 60 + 30, endMinute: 20 * 60),
            timeMode: .flexible(requiredMinutes: 60)
        )

        let values = try FirstRunPatternFactory.dailyLife(from: draft)
        #expect(values.count == 1)
        #expect(values[0].timeShape == .flexibleProtected(
            windowStartMinute: 18 * 60 + 30,
            windowLengthMinutes: 90,
            requiredProtectedMinutes: 60
        ))
    }

    @Test("custom daily-life rows may mix exact and flexible time semantics")
    func mixedDailyLifeRows() throws {
        let draft = FirstRunDailyLifeEditorDraft(
            label: "저녁",
            dayPattern: .custom(rows: [
                .init(id: "fixed", weekdays: [2, 3, 5], startMinute: 1_140, endMinute: 1_200),
                .init(
                    id: "flexible", weekdays: [4, 6], startMinute: 1_110,
                    endMinute: 1_230, requiredMinutes: 60
                ),
            ]),
            timeMode: .fixed
        )

        let values = try FirstRunPatternFactory.dailyLife(from: draft)
        #expect(values.count == 2)
        guard case .fixed = values[0].timeShape else {
            Issue.record("The exact row must remain exact")
            return
        }
        guard case .flexibleProtected(_, let window, let required) = values[1].timeShape else {
            Issue.record("The flexible row must remain a window")
            return
        }
        #expect(window == 120)
        #expect(required == 60)
    }

    @Test("new fixed commitment editor is always a clean session")
    func cleanCommitmentSession() {
        var first = FirstRunFixedCommitmentEditorDraft.clean()
        first.label = "테스트 수업"
        first.dayPattern.rows[0].weekdays = [2, 4]
        first.dayPattern.rows[0].startMinute = 14 * 60
        first.dayPattern.rows[0].endMinute = 17 * 60
        first.dayPattern.rows[0].travelBeforeMinutes = 40
        first.dayPattern.rows[0].travelAfterMinutes = 40

        let next = FirstRunFixedCommitmentEditorDraft.clean()
        #expect(next.label.isEmpty)
        #expect(next.dayPattern.mode == .everyDay)
        #expect(next.dayPattern.rows[0].weekdays == Set(1 ... 7))
        #expect(next.dayPattern.rows[0].startMinute != first.dayPattern.rows[0].startMinute)
        #expect(next.dayPattern.rows[0].travelBeforeMinutes == 0)
        #expect(next.dayPattern.rows[0].travelAfterMinutes == 0)
    }

    @Test("fixed commitment rows keep independent user-selected travel")
    func fixedCommitmentRowsKeepIndependentTravel() throws {
        var draft = FirstRunFixedCommitmentEditorDraft.clean()
        draft.label = "사용자 인지 공학"
        draft.dayPattern = .custom(rows: [
            .init(
                id: "tuesday", weekdays: [3], startMinute: 600, endMinute: 720,
                travelBeforeMinutes: 40, travelAfterMinutes: 0
            ),
            .init(
                id: "thursday", weekdays: [5], startMinute: 540, endMinute: 600,
                travelBeforeMinutes: 0, travelAfterMinutes: 40
            ),
        ])

        let values = try FirstRunPatternFactory.fixedCommitment(from: draft)
        let tuesday = try #require(values.first { $0.weekdays.contains(calendarWeekday: 3) })
        let thursday = try #require(values.first { $0.weekdays.contains(calendarWeekday: 5) })

        #expect(tuesday.travelBeforeMinutes == 40)
        #expect(tuesday.travelAfterMinutes == 0)
        #expect(thursday.travelBeforeMinutes == 0)
        #expect(thursday.travelAfterMinutes == 40)
    }

    @Test("switching day-pattern mode does not copy travel into new rows")
    func dayPatternModeSwitchClearsRowTravel() {
        var pattern = FirstRunDayPatternDraft.custom(rows: [
            .init(
                id: "tuesday", weekdays: [3], startMinute: 600, endMinute: 720,
                travelBeforeMinutes: 40, travelAfterMinutes: 35
            ),
        ])

        pattern.selectMode(.weekdayWeekend)

        #expect(pattern.rows.count == 2)
        #expect(pattern.rows.allSatisfy {
            $0.travelBeforeMinutes == 0 && $0.travelAfterMinutes == 0
        })
    }

    @Test("fixed commitment active period resets and hydrates deterministically")
    func fixedCommitmentActivePeriodState() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Seoul"))
        let now = try #require(calendar.date(from: DateComponents(
            year: 2026, month: 8, day: 29, hour: 18
        )))

        let fresh = FirstRunActivePeriodEditorState.fresh(
            referenceNow: now,
            calendar: calendar
        )
        #expect(fresh.enabled == false)
        #expect(calendar.isDate(fresh.startDate, inSameDayAs: now))
        #expect(calendar.dateComponents([.day], from: fresh.startDate, to: fresh.endDate).day == 90)

        let hydrated = FirstRunActivePeriodEditorState.hydrated(
            startDateKey: "2026-09-01",
            endDateKey: "2026-12-15",
            referenceNow: now,
            calendar: calendar
        )
        #expect(hydrated.enabled)
        #expect(hydrated.startDateKey(calendar: calendar) == "2026-09-01")
        #expect(hydrated.endDateKey(calendar: calendar) == "2026-12-15")
    }

    @Test("human formatting uses clock ranges and durations")
    func humanFormatting() throws {
        let sleep = try #require(FirstRunPatternFactory.sleep(
            from: .everyDay(startMinute: 60, endMinute: 480)
        ).first)
        #expect(FirstRunHumanFormatter.pattern(sleep) == "매일 01:00–08:00 · 7시간")

        var commitment = FirstRunFixedCommitmentEditorDraft.clean()
        commitment.label = "수업"
        commitment.dayPattern = .custom(rows: [
            .init(
                id: "mw", weekdays: [2, 4], startMinute: 14 * 60, endMinute: 17 * 60,
                travelBeforeMinutes: 40, travelAfterMinutes: 40
            ),
        ])
        let value = try #require(FirstRunPatternFactory.fixedCommitment(from: commitment).first)
        #expect(FirstRunHumanFormatter.pattern(value).contains("월·수 14:00–17:00"))
        #expect(FirstRunHumanFormatter.pattern(value).contains("이동 앞뒤 40분"))
        #expect(FirstRunHumanFormatter.pattern(value).contains("180분") == false)

        commitment.dayPattern.rows[0].travelBeforeMinutes = 70
        commitment.dayPattern.rows[0].travelAfterMinutes = 0
        let longTravel = try #require(
            FirstRunPatternFactory.fixedCommitment(from: commitment).first
        )
        #expect(FirstRunHumanFormatter.pattern(longTravel).contains("가기 전 1시간 10분"))
        #expect(FirstRunHumanFormatter.pattern(longTravel).contains("70분") == false)
    }

    @Test("Routine desired amount and explicit minimum remain distinct")
    func routineAmountSemantics() throws {
        let desired = FirstRunRoutineTarget.desired(4)
        let band = FirstRunRoutineTarget.band(minimum: 3, desired: 4)

        #expect(desired.minimum == nil)
        #expect(band.minimum == 3)
    }

    @Test("the clock and length wheels offer the quarter hours, and keep a minute off them as one more choice")
    func wheelsOfferQuarterHours() {
        #expect(FirstRunMinuteWheel.choices(keeping: 0) == [0, 15, 30, 45])
        #expect(FirstRunMinuteWheel.choices(keeping: 30) == [0, 15, 30, 45])
        #expect(FirstRunMinuteWheel.choices(keeping: 45) == [0, 15, 30, 45])
        // An event brought in from Apple Calendar at 10:10, or 40 minutes of travel in a draft.
        #expect(FirstRunMinuteWheel.choices(keeping: 10) == [0, 10, 15, 30, 45])
        #expect(FirstRunMinuteWheel.choices(keeping: 40) == [0, 15, 30, 40, 45])
        #expect(FirstRunMinuteWheel.choices(keeping: 59) == [0, 15, 30, 45, 59])
        #expect(FirstRunMinuteWheel.shortestLength == 15)
    }

    @Test("weekly frame grows with semantic kinds and attached travel")
    func weeklyFrameProjection() throws {
        let sleep = try FirstRunPatternFactory.sleep(
            from: .everyDay(startMinute: 23 * 60, endMinute: 7 * 60)
        )
        var commitmentDraft = FirstRunFixedCommitmentEditorDraft.clean()
        commitmentDraft.label = "수업"
        commitmentDraft.dayPattern = .custom(rows: [
            .init(
                id: "mw", weekdays: [2, 4], startMinute: 14 * 60, endMinute: 17 * 60,
                travelBeforeMinutes: 40, travelAfterMinutes: 40
            ),
        ])
        let commitments = try FirstRunPatternFactory.fixedCommitment(from: commitmentDraft)
        let dinner = try FirstRunPatternFactory.dailyLife(from: FirstRunDailyLifeEditorDraft(
            label: "저녁",
            dayPattern: .everyDay(startMinute: 18 * 60 + 30, endMinute: 20 * 60),
            timeMode: .flexible(requiredMinutes: 60)
        ))

        let model = FirstRunWeeklyFrameModel(
            patterns: sleep + commitments + dinner,
            calendarEvents: []
        )
        let sleepEntries = model.entries.filter { $0.kind == .sleep }
        #expect(sleepEntries.count == 14)
        #expect(sleepEntries.contains {
            $0.calendarWeekday == 2 && $0.startMinute == 23 * 60 && $0.durationMinutes == 60
        })
        #expect(sleepEntries.contains {
            $0.calendarWeekday == 3 && $0.startMinute == 0 && $0.durationMinutes == 7 * 60
        })
        #expect(model.entries.filter { $0.kind == .fixedCommitment }.count == 2)
        #expect(model.entries.filter { $0.kind == .flexibleLife }.count == 7)
        let classEntry = try #require(model.entries.first { $0.kind == .fixedCommitment })
        #expect(classEntry.travelBeforeMinutes == 40)
        #expect(classEntry.travelAfterMinutes == 40)
    }

    @Test("life structure presentation groups children once under their Area")
    func lifeStructurePresentation() {
        let areaID = UUID()
        let projectID = UUID()
        let routineID = UUID()
        let facts = FirstRunKnownFacts(
            recurringPatterns: [],
            areas: [FirstRunExistingArea(id: areaID, name: "건강")],
            projects: [
                FirstRunExistingProject(id: projectID, title: "10km 완주", lifeAreaID: areaID),
                FirstRunExistingProject(id: projectID, title: "10km 완주", lifeAreaID: areaID),
            ],
            routines: [
                FirstRunExistingRoutine(
                    id: routineID, title: "운동", lifeAreaID: areaID,
                    targetOccurrencesPerWeek: 4,
                    normalMinutes: nil, reducedMinutes: nil, minimumMinutes: nil
                ),
            ],
            hasScheduleReality: false, hasExecutionReality: false
        )

        let model = FirstRunLifeMapModel(knownFacts: facts, draft: .init())
        #expect(model.areas.count == 1)
        #expect(model.areas[0].projects.map(\.title) == ["10km 완주"])
        #expect(model.areas[0].routines.map(\.title) == ["운동"])
    }

    @Test("confirmed life structure and its retained draft render as one semantic object")
    func committedLifeStructureDoesNotRenderTwice() {
        let areaID = UUID()
        let facts = FirstRunKnownFacts(
            recurringPatterns: [],
            areas: [FirstRunExistingArea(id: areaID, name: "건강")],
            projects: [FirstRunExistingProject(
                id: UUID(), title: "10km 완주", lifeAreaID: areaID
            )],
            routines: [FirstRunExistingRoutine(
                id: UUID(), title: "운동", lifeAreaID: areaID,
                targetOccurrencesPerWeek: 4,
                normalMinutes: nil, reducedMinutes: nil, minimumMinutes: nil
            )],
            hasScheduleReality: false, hasExecutionReality: false
        )
        let draft = FirstRunLifeStructureDraft(
            areas: [FirstRunAreaDraft(id: "health", name: "건강", symbolName: nil)],
            projects: [FirstRunProjectDraft(
                id: "race", title: "10km 완주", areaDraftID: "health", existingAreaID: nil
            )],
            routines: [FirstRunRoutineDraft(
                id: "exercise", title: "운동", target: .desired(4),
                areaDraftID: "health", existingAreaID: nil
            )]
        )

        let model = FirstRunLifeMapModel(knownFacts: facts, draft: draft)
        #expect(model.areas.count == 1)
        #expect(model.areas[0].projects.map(\.title) == ["10km 완주"])
        #expect(model.areas[0].routines.map(\.title) == ["운동"])
    }

    @Test("calendar context disappears after the same event is promoted to Reality")
    func promotedCalendarEventReplacesContext() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Seoul"))
        let start = try #require(calendar.date(from: DateComponents(
            year: 2026, month: 8, day: 31, hour: 14
        )))
        let provenance = RecurringTimePatternProvenance(
            providerRaw: "eventKit",
            calendarIdentifier: "study",
            eventIdentifier: "class-1"
        )
        let event = FirstRunCalendarEvent(
            id: "event", title: "수업", start: start,
            end: start.addingTimeInterval(3 * 3_600), isAllDay: false,
            recurrence: .weekly(try RecurringWeekdaySet(bitmask: 0b0000010)),
            provenance: provenance
        )
        let promoted = try #require(
            FirstRunCalendarPatternDraftBuilder.make(event: event, calendar: calendar)
        )

        let model = FirstRunWeeklyFrameModel(
            patterns: [promoted], calendarEvents: [event], calendar: calendar
        )
        #expect(model.entries.filter { $0.kind == .fixedCommitment }.count == 1)
        #expect(model.entries.contains { $0.kind == .calendarContext } == false)
    }
}

@Suite("Phase 8C-A.2 First Run UX v2 director contract")
struct Phase8CA2FirstRunUXV2DirectorTests {
    @Test("Life Areas keep the user's displayed order while removing semantic duplicates")
    func lifeAreasPreserveDisplayedOrder() throws {
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .lifeArea,
            knownFacts: .empty,
            draft: FirstRunDraft(),
            checkpoint: .realityConfirmed,
            failureCode: nil
        ))
        let work = FirstRunAreaDraft(id: "z-work", name: "일·커리어", symbolName: nil)
        let health = FirstRunAreaDraft(id: "a-health", name: "건강", symbolName: nil)
        let duplicateWork = FirstRunAreaDraft(id: "a-duplicate", name: " 일·커리어 ", symbolName: nil)

        _ = try director.send(.setAreas([work, health, duplicateWork]))

        #expect(director.state.draft.lifeStructure.areas == [work, health])
    }

    @Test("cancelling a new fixed commitment returns to its prompt without writing Reality")
    func cancelNewFixedCommitment() throws {
        let sleep = try FirstRunPatternFactory.sleep(
            from: .everyDay(startMinute: 23 * 60, endMinute: 7 * 60)
        )
        var draft = FirstRunDraft()
        draft.patternWrites = sleep
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .fixedCommitmentEditor,
            knownFacts: .empty,
            draft: draft,
            checkpoint: .notStarted,
            failureCode: nil
        ))

        let transition = try director.send(.cancelRealityPatternEdit)

        #expect(transition.state.chapter == .fixedCommitmentPrompt)
        #expect(transition.state.draft.patternWrites == sleep)
        #expect(transition.effects.isEmpty)
    }

    @Test("cancelling a new life time returns to its prompt without writing Reality")
    func cancelNewDailyLife() throws {
        let sleep = try FirstRunPatternFactory.sleep(
            from: .everyDay(startMinute: 23 * 60, endMinute: 7 * 60)
        )
        var draft = FirstRunDraft()
        draft.patternWrites = sleep
        draft.dailyPatternShape = .fixed
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .dailyPatternEditor,
            knownFacts: .empty,
            draft: draft,
            checkpoint: .notStarted,
            failureCode: nil
        ))

        let transition = try director.send(.cancelRealityPatternEdit)

        #expect(transition.state.chapter == .dailyPatternPrompt)
        #expect(transition.state.draft.patternWrites == sleep)
        #expect(transition.effects.isEmpty)
    }

    @Test("cancelling an item opened from Reality Review returns to the review")
    func cancelRealityReviewAddition() throws {
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .realityReview,
            knownFacts: .empty,
            draft: FirstRunDraft(),
            checkpoint: .notStarted,
            failureCode: nil
        ))

        _ = try director.send(.openRealityEditor(.fixedCommitment))
        let transition = try director.send(.cancelRealityPatternEdit)

        #expect(transition.state.chapter == .realityReview)
        #expect(transition.state.draft.patternWrites.isEmpty)
        #expect(transition.effects.isEmpty)
    }

    @Test("the sleep page needs every day shown exactly once, whatever days the sleeps are stored on")
    func sleepCoverageCountsShownDays() throws {
        func director() -> FirstRunConversationDirector {
            FirstRunConversationDirector(state: FirstRunConversationState(
                chapter: .sleepEditor,
                knownFacts: .empty,
                draft: FirstRunDraft(),
                checkpoint: .notStarted,
                failureCode: nil
            ))
        }
        func sleep(_ mask: Int, start: Int, minutes: Int) throws -> RecurringTimePatternWriteValues {
            RecurringTimePatternWriteValues(
                label: "수면", kind: .sleep, weekdays: try RecurringWeekdaySet(bitmask: mask),
                timeShape: .fixed(startMinute: start, durationMinutes: minutes),
                treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
                travelBeforeMinutes: 0, travelAfterMinutes: 0, origin: .manual, provenance: nil
            )
        }
        // Shown on 월 at 13:00 and on 일–토 except 월 overnight: every day once, though both are
        // stored on Monday.
        let nap = try sleep(1 << 1, start: 13 * 60, minutes: 60)
        let nights = try sleep(0x7f & ~(1 << 2), start: 23 * 60, minutes: 8 * 60)
        #expect(nap.weekdays.bitmask & nights.weekdays.bitmask != 0)
        var accepting = director()
        let transition = try accepting.send(.confirmSleep([nap, nights]))
        #expect(transition.state.chapter == .fixedCommitmentPrompt)

        // Stored on every day exactly once, but shown on 일 twice and on 토 never.
        let overnight = try sleep(0x7f & ~1, start: 23 * 60, minutes: 8 * 60)
        let sundayNap = try sleep(1, start: 13 * 60, minutes: 60)
        #expect(overnight.weekdays.bitmask & sundayNap.weekdays.bitmask == 0)
        #expect(overnight.weekdays.bitmask | sundayNap.weekdays.bitmask == 0x7f)
        var rejecting = director()
        #expect(throws: FirstRunDirectorError.invalidSelection) {
            _ = try rejecting.send(.confirmSleep([overnight, sundayNap]))
        }
    }

    @Test("one sleep page confirms all groups into draft only")
    func unifiedSleepPage() throws {
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .sleepEditor,
            knownFacts: .empty,
            draft: FirstRunDraft(),
            checkpoint: .notStarted,
            failureCode: nil
        ))
        let values = try FirstRunPatternFactory.sleep(
            from: .everyDay(startMinute: 23 * 60, endMinute: 7 * 60)
        )

        let transition = try director.send(.confirmSleep(values))
        #expect(transition.effects.isEmpty)
        #expect(transition.state.chapter == .fixedCommitmentPrompt)
        #expect(transition.state.draft.patternWrites == values)
    }

    @Test("inline travel commitment confirms once and returns to add prompt")
    func inlineCommitment() throws {
        var editor = FirstRunFixedCommitmentEditorDraft.clean()
        editor.label = "수업"
        editor.dayPattern = .custom(rows: [
            .init(
                id: "mw", weekdays: [2, 4], startMinute: 840, endMinute: 1020,
                travelBeforeMinutes: 40, travelAfterMinutes: 40
            ),
        ])
        let value = try #require(FirstRunPatternFactory.fixedCommitment(from: editor).first)
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .fixedCommitmentEditor,
            knownFacts: .empty,
            draft: FirstRunDraft(),
            checkpoint: .notStarted,
            failureCode: nil
        ))

        let transition = try director.send(.addFixedCommitments([value]))
        #expect(transition.effects.isEmpty)
        #expect(transition.state.chapter == .fixedCommitmentPrompt)
        #expect(transition.state.draft.patternWrites == [value])
        #expect(transition.state.draft.pendingFixedCommitment == nil)
    }

    @Test("same recurring Reality is unique within one draft batch")
    func recurringDraftDeduplicatesSameBatch() throws {
        var editor = FirstRunFixedCommitmentEditorDraft.clean()
        editor.label = "수업"
        editor.dayPattern = .custom(rows: [
            .init(id: "mw", weekdays: [2, 4], startMinute: 840, endMinute: 1020),
        ])
        let value = try #require(FirstRunPatternFactory.fixedCommitment(from: editor).first)
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .fixedCommitmentEditor,
            knownFacts: .empty,
            draft: FirstRunDraft(),
            checkpoint: .notStarted,
            failureCode: nil
        ))

        _ = try director.send(.addFixedCommitments([value, value]))
        #expect(director.state.draft.patternWrites == [value])
    }

    @Test("Reality Review removes one selected draft item without restarting questions")
    func realityReviewDirectDelete() throws {
        let sleep = try FirstRunPatternFactory.sleep(
            from: .everyDay(startMinute: 23 * 60, endMinute: 7 * 60)
        )
        var draft = FirstRunDraft()
        draft.patternWrites = sleep
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .realityReview,
            knownFacts: .empty,
            draft: draft,
            checkpoint: .notStarted,
            failureCode: nil
        ))

        let result = try director.send(.removeRealityPattern(label: "수면", kind: .sleep))
        #expect(result.state.chapter == .realityReview)
        #expect(result.state.draft.patternWrites.isEmpty)
        #expect(result.effects.isEmpty)
    }

    @Test("Reality Review edit keeps the original until save and returns directly to review")
    func realityReviewDirectEditRoundTrip() throws {
        let original = RecurringTimePatternWriteValues(
            label: "수업", kind: .fixedCommitment,
            weekdays: try RecurringWeekdaySet(bitmask: 0x0a),
            timeShape: .fixed(startMinute: 14 * 60, durationMinutes: 180),
            treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
            travelBeforeMinutes: 40, travelAfterMinutes: 40,
            origin: .manual, provenance: nil
        )
        var draft = FirstRunDraft()
        draft.patternWrites = [original]
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .realityReview, knownFacts: .empty, draft: draft,
            checkpoint: .notStarted, failureCode: nil
        ))

        _ = try director.send(.editRealityPattern(label: original.label, kind: original.kind))
        #expect(director.state.chapter == .fixedCommitmentEditor)
        #expect(director.state.draft.patternWrites == [original])

        let revised = RecurringTimePatternWriteValues(
            label: "수업", kind: .fixedCommitment,
            weekdays: try RecurringWeekdaySet(bitmask: 0x0a),
            timeShape: .fixed(startMinute: 15 * 60, durationMinutes: 120),
            treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
            travelBeforeMinutes: 20, travelAfterMinutes: 30,
            origin: .manual, provenance: nil
        )
        let result = try director.send(.addFixedCommitments([revised]))
        #expect(result.state.chapter == .realityReview)
        #expect(result.state.draft.patternWrites == [revised])
        #expect(result.state.draft.realityEdit == nil)
        #expect(result.effects.isEmpty)
    }

    @Test("cancelling Reality Review edit preserves the original draft")
    func realityReviewEditCancelPreservesOriginal() throws {
        let original = try #require(FirstRunPatternFactory.sleep(
            from: .everyDay(startMinute: 23 * 60, endMinute: 7 * 60)
        ).first)
        var draft = FirstRunDraft()
        draft.patternWrites = [original]
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .realityReview, knownFacts: .empty, draft: draft,
            checkpoint: .notStarted, failureCode: nil
        ))

        _ = try director.send(.editRealityPattern(label: original.label, kind: original.kind))
        let result = try director.send(.cancelRealityPatternEdit)
        #expect(result.state.chapter == .realityReview)
        #expect(result.state.draft.patternWrites == [original])
        #expect(result.state.draft.realityEdit == nil)
    }

    @Test("Life Structure Review updates and deletes selected drafts in place")
    func lifeStructureReviewDirectEditing() throws {
        let area = FirstRunAreaDraft(id: "health", name: "건강", symbolName: nil)
        let project = FirstRunProjectDraft(
            id: "race", title: "10km 완주", areaDraftID: "health", existingAreaID: nil
        )
        let routine = FirstRunRoutineDraft(
            id: "exercise", title: "운동", target: .desired(4),
            areaDraftID: "health", existingAreaID: nil
        )
        var draft = FirstRunDraft()
        draft.lifeStructure = FirstRunLifeStructureDraft(
            areas: [area], projects: [project], routines: [routine]
        )
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .lifeStructureReview,
            knownFacts: .empty,
            draft: draft,
            checkpoint: .realityConfirmed,
            failureCode: nil
        ))

        let revisedRoutine = FirstRunRoutineDraft(
            id: routine.id, title: "근력 운동", target: .band(minimum: 3, desired: 5),
            areaDraftID: nil, existingAreaID: nil
        )
        _ = try director.send(.updateRoutineDraft(revisedRoutine))
        #expect(director.state.chapter == .lifeStructureReview)
        #expect(director.state.draft.lifeStructure.routines == [revisedRoutine])

        _ = try director.send(.removeProjectDraft(project.id))
        #expect(director.state.chapter == .lifeStructureReview)
        #expect(director.state.draft.lifeStructure.projects.isEmpty)

        _ = try director.send(.removeLifeAreaDraft(area.id))
        #expect(director.state.draft.lifeStructure.areas.isEmpty)
        #expect(director.state.draft.lifeStructure.routines == [revisedRoutine])
    }

    @Test("Life Structure review rejects semantic rename collisions without dangling children")
    func lifeStructureReviewRejectsRenameCollisions() throws {
        let health = FirstRunAreaDraft(id: "health", name: "건강", symbolName: nil)
        let work = FirstRunAreaDraft(id: "work", name: "일", symbolName: nil)
        let projectA = FirstRunProjectDraft(
            id: "a", title: "포트폴리오", areaDraftID: "work", existingAreaID: nil
        )
        let projectB = FirstRunProjectDraft(
            id: "b", title: "취업 준비", areaDraftID: "work", existingAreaID: nil
        )
        let routineA = FirstRunRoutineDraft(
            id: "ra", title: "운동", target: .desired(3),
            areaDraftID: "health", existingAreaID: nil
        )
        let routineB = FirstRunRoutineDraft(
            id: "rb", title: "독서", target: .desired(2),
            areaDraftID: "health", existingAreaID: nil
        )
        var draft = FirstRunDraft()
        draft.lifeStructure = FirstRunLifeStructureDraft(
            areas: [health, work], projects: [projectA, projectB], routines: [routineA, routineB]
        )
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .lifeStructureReview, knownFacts: .empty, draft: draft,
            checkpoint: .realityConfirmed, failureCode: nil
        ))

        #expect(throws: FirstRunDirectorError.invalidSelection) {
            _ = try director.send(.updateLifeAreaDraft(FirstRunAreaDraft(
                id: work.id, name: "건강", symbolName: nil
            )))
        }
        #expect(director.state.draft.lifeStructure.areas == [health, work])
        #expect(director.state.draft.lifeStructure.projects.allSatisfy { $0.areaDraftID == "work" })

        #expect(throws: FirstRunDirectorError.invalidSelection) {
            _ = try director.send(.updateProjectDraft(FirstRunProjectDraft(
                id: projectB.id, title: projectA.title,
                areaDraftID: projectA.areaDraftID, existingAreaID: nil
            )))
        }
        #expect(director.state.draft.lifeStructure.projects == [projectA, projectB])

        #expect(throws: FirstRunDirectorError.invalidSelection) {
            _ = try director.send(.updateRoutineDraft(FirstRunRoutineDraft(
                id: routineB.id, title: routineA.title, target: .desired(2),
                areaDraftID: routineA.areaDraftID, existingAreaID: nil
            )))
        }
        #expect(director.state.draft.lifeStructure.routines == [routineA, routineB])
    }

    @Test("repeatable Project and Routine entries append without semantic duplicates")
    func repeatableLifeStructure() throws {
        let area = FirstRunAreaDraft(id: "health", name: "건강", symbolName: "heart")
        var draft = FirstRunDraft()
        draft.lifeStructure.areas = [area]
        var projectDirector = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .project,
            knownFacts: .empty,
            draft: draft,
            checkpoint: .realityConfirmed,
            failureCode: nil
        ))
        let project = FirstRunProjectDraft(
            id: "portfolio", title: "포트폴리오 완성", areaDraftID: "health", existingAreaID: nil
        )
        _ = try projectDirector.send(.addProject(project))
        _ = try projectDirector.send(.addProject(project))
        #expect(projectDirector.state.draft.lifeStructure.projects == [project])
        _ = try projectDirector.send(.finishProjects)
        #expect(projectDirector.state.chapter == .routine)

        let routine = FirstRunRoutineDraft(
            id: "exercise", title: "운동", target: .desired(4),
            areaDraftID: "health", existingAreaID: nil
        )
        _ = try projectDirector.send(.addRoutine(routine))
        _ = try projectDirector.send(.addRoutine(routine))
        #expect(projectDirector.state.draft.lifeStructure.routines == [routine])
        _ = try projectDirector.send(.finishRoutines)
        #expect(projectDirector.state.chapter == .lifeStructureReview)
    }

    @Test("A routine's 최소 goes with the life structure's one confirmation, and its commit leads to Ready")
    func routineMinimumNeedsNoSecondConfirmation() throws {
        let routineID = UUID()
        let areaID = UUID()
        let routine = FirstRunRoutineDraft(
            id: "exercise", title: "운동", target: .band(minimum: 3, desired: 4),
            areaDraftID: "health", existingAreaID: nil
        )
        var draft = FirstRunDraft()
        draft.lifeStructure.areas = [FirstRunAreaDraft(id: "health", name: "건강", symbolName: nil)]
        draft.lifeStructure.routines = [routine]
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .lifeStructureReview,
            knownFacts: .empty,
            draft: draft,
            checkpoint: .realityConfirmed,
            failureCode: nil
        ))

        // The draft, its 최소 with it, goes to the one write of the life structure.
        let confirmation = try director.send(.confirmLifeStructure)
        #expect(confirmation.effects == [.confirmLifeStructure(draft.lifeStructure)])
        #expect(confirmation.state.chapter == .lifeStructureReview)

        let receipt = FirstRunLifeStructureReceipt(
            areaIDsByDraftID: ["health": areaID], projectIDsByDraftID: [:],
            routineIDsByDraftID: [routine.id: routineID],
            insertedAreas: 1, insertedProjects: 0, insertedRoutines: 1
        )
        var facts = FirstRunKnownFacts.empty
        facts.areas = [FirstRunExistingArea(id: areaID, name: "건강")]
        facts.routines = [FirstRunExistingRoutine(
            id: routineID, title: "운동", lifeAreaID: areaID, targetOccurrencesPerWeek: 4,
            normalMinutes: nil, reducedMinutes: nil, minimumMinutes: nil
        )]
        let committed = try director.send(.lifeStructureCommitted(receipt, facts))

        #expect(committed.state.chapter == .ready)
        #expect(committed.state.checkpoint == .lifeStructureConfirmed)
        #expect(committed.state.knownFacts == facts)
        #expect(committed.effects == [.saveCheckpoint(.lifeStructureConfirmed)])
        #expect(try director.send(.complete).effects == [.complete])
    }

    @Test("No chapter leads into the goal chapter, and no checkpoint resumes in it")
    func noGoalChapterIsReachable() throws {
        let goalChapters: Set<String> = ["planningDirection", "planningDirectionReview"]
        #expect(Set(FirstRunChapter.allCases.map(\.rawValue)).isDisjoint(with: goalChapters))

        let areaID = UUID()
        var facts = FirstRunKnownFacts.empty
        facts.areas = [FirstRunExistingArea(id: areaID, name: "건강")]
        facts.routines = [FirstRunExistingRoutine(
            id: UUID(), title: "운동", lifeAreaID: areaID, targetOccurrencesPerWeek: 3,
            normalMinutes: nil, reducedMinutes: nil, minimumMinutes: nil
        )]
        for raw in 0 ... 4 {
            let checkpoint = try #require(FirstRunCheckpoint(rawValue: raw))
            for known in [FirstRunKnownFacts.empty, facts] {
                let chapter = FirstRunConversationDirector(knownFacts: known, checkpoint: checkpoint).state.chapter
                #expect(!goalChapters.contains(chapter.rawValue), "checkpoint \(raw)")
            }
        }

        // Every input that ends a step, from every chapter: each either is refused or leads to a
        // chapter that is not the goal chapter.
        let receipt = FirstRunLifeStructureReceipt(
            areaIDsByDraftID: [:], projectIDsByDraftID: [:], routineIDsByDraftID: [:],
            insertedAreas: 0, insertedProjects: 0, insertedRoutines: 0
        )
        let inputs: [FirstRunInput] = [
            .continueFromReflection, .acceptPromise, .chooseAcquisition(.manual),
            .chooseAddFixedCommitment(false), .chooseAddDailyPattern(false), .confirmReality,
            .realityCommitted(facts), .setAreas([]), .finishProjects, .setProject(nil),
            .finishRoutines, .setRoutine(nil), .confirmLifeStructure,
            .lifeStructureCommitted(receipt, facts), .editLifeStructure,
            .cancelRealityPatternEdit, .complete,
        ]
        var reached = Set<String>()
        for chapter in FirstRunChapter.allCases {
            for knownFacts in [FirstRunKnownFacts.empty, facts] {
                for input in inputs {
                    var director = FirstRunConversationDirector(state: FirstRunConversationState(
                        chapter: chapter,
                        knownFacts: knownFacts,
                        draft: FirstRunDraft(),
                        checkpoint: .realityConfirmed,
                        failureCode: nil
                    ))
                    guard let transition = try? director.send(input) else { continue }
                    reached.insert(transition.state.chapter.rawValue)
                    #expect(
                        !goalChapters.contains(transition.state.chapter.rawValue),
                        "\(chapter.rawValue) with \(input)"
                    )
                }
            }
        }
        // The sweep does reach the chapters after the life structure.
        #expect(reached.contains(FirstRunChapter.ready.rawValue))
    }
}
