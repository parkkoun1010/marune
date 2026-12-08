import Foundation
import Testing
@testable import Marune

@Suite("Life frame correction")
struct LifeFrameEditingTests {
    private let created = Date(timeIntervalSince1970: 1_800_000_000)

    private func frame(
        _ label: String,
        kind: RecurringTimePatternKind,
        weekdays: Int,
        shape: RecurringLocalTimeShape,
        treatment: RecurringTimePatternTreatment,
        period: (String?, String?) = (nil, nil),
        travel: (Int, Int) = (0, 0),
        origin: RecurringTimePatternOrigin = .manual,
        provenance: RecurringTimePatternProvenance? = nil
    ) throws -> RecurringTimePatternValue {
        try RecurringTimePatternValue(
            label: label,
            kind: kind,
            weekdays: try RecurringWeekdaySet(bitmask: weekdays),
            timeShape: shape,
            treatment: treatment,
            activeStartDateKey: period.0,
            activeEndDateKey: period.1,
            travelBeforeMinutes: travel.0,
            travelAfterMinutes: travel.1,
            origin: origin,
            provenance: provenance,
            createdAt: created
        )
    }

    private func saved(_ draft: LifeFrameEditDraft) throws -> RecurringTimePatternValue {
        try draft.writeValues().value(
            id: draft.original.id,
            createdAt: draft.original.createdAt,
            updatedAt: draft.original.updatedAt
        )
    }

    private func school() throws -> RecurringTimePatternValue {
        try frame(
            "학교", kind: .fixedCommitment, weekdays: 0b0000100,
            shape: .fixed(startMinute: 13 * 60, durationMinutes: 150),
            treatment: .unavailable, period: ("2026-11-05", "2026-12-18"), travel: (30, 0)
        )
    }

    private func flexibleDinner() throws -> RecurringTimePatternValue {
        try frame(
            "저녁", kind: .meal, weekdays: 0x7f,
            shape: .flexibleProtected(
                windowStartMinute: 18 * 60 + 30,
                windowLengthMinutes: 90,
                requiredProtectedMinutes: 60
            ),
            treatment: .protected
        )
    }

    /// The stored shape of a 유동 item without a 시간대 (2026-11-20): a window of the whole day.
    private func wholeDay(_ required: Int) -> RecurringLocalTimeShape {
        .flexibleProtected(
            windowStartMinute: 0, windowLengthMinutes: 1_440, requiredProtectedMinutes: required
        )
    }

    /// 유동 without a 시간대, every day: keeps `required` minutes free in one stretch anywhere.
    private func wholeDayExercise(required: Int = 60) throws -> RecurringTimePatternValue {
        try frame(
            "운동", kind: .lifeMaintenance, weekdays: 0x7f,
            shape: wholeDay(required), treatment: .protected
        )
    }

    @Test("An untouched draft writes back exactly the stored frame")
    func untouchedRoundTrip() throws {
        let frames = [
            try frame(
                "수면", kind: .sleep, weekdays: 0b0001110,
                shape: .fixed(startMinute: 23 * 60 + 30, durationMinutes: 480),
                treatment: .unavailable
            ),
            try frame(
                "학교", kind: .fixedCommitment, weekdays: 0b0000100,
                shape: .fixed(startMinute: 13 * 60, durationMinutes: 150),
                treatment: .unavailable, period: ("2026-11-05", "2026-12-18"), travel: (30, 20),
                origin: .calendarConfirmed,
                provenance: RecurringTimePatternProvenance(
                    providerRaw: "eventKit", calendarIdentifier: "c", eventIdentifier: "e"
                )
            ),
            try flexibleDinner(),
            // A 유동 item without a 시간대 saves nothing while it is untouched.
            try wholeDayExercise(),
            // A shape longer than a day stays whole while its times are untouched.
            try frame(
                "워크숍", kind: .fixedCommitment, weekdays: 0b0100000,
                shape: .fixed(startMinute: 9 * 60, durationMinutes: 1_500),
                treatment: .unavailable
            ),
        ]
        for value in frames {
            let draft = LifeFrameEditDraft(value)
            #expect(try saved(draft) == value)
            #expect(!draft.canSave)
            #expect(draft.validationMessage == nil)
        }
    }

    @Test("Sleep is edited by the day it starts and stored by the day the user wakes")
    func sleepEditsItsNights() throws {
        // Stored on Monday, Tuesday, and Wednesday, the days the user wakes.
        let sleep = try frame(
            "수면", kind: .sleep, weekdays: 0b0001110,
            shape: .fixed(startMinute: 0, durationMinutes: 450), treatment: .unavailable
        )
        var draft = LifeFrameEditDraft(sleep)
        // It starts at 00:00, before noon, so it counts as the day before: Sunday to Tuesday.
        #expect(draft.weekdays == [1, 2, 3])
        #expect(draft.isSleep)
        #expect(draft.level == .fixed)
        #expect(!draft.editsActivePeriod)
        #expect(draft.droppedNotice == nil)

        draft.endMinute = 8 * 60
        draft.weekdays = [2]
        let value = try saved(draft)

        // Monday night is stored on Tuesday.
        #expect(value.weekdays.bitmask == 1 << 2)
        #expect(value.timeShape == .fixed(startMinute: 0, durationMinutes: 480))
        #expect(value.label == "수면")
        #expect(value.kind == .sleep)
        #expect(value.treatment == .unavailable)
        #expect(draft.canSave)
    }

    @Test("A sleep can become a 유동 window up to the length of its range")
    func sleepBecomesAFlexibleWindow() throws {
        let sleep = try frame(
            "수면", kind: .sleep, weekdays: 0x7f,
            shape: .fixed(startMinute: 23 * 60, durationMinutes: 8 * 60), treatment: .unavailable
        )
        var draft = LifeFrameEditDraft(sleep)
        draft.selectLevel(.flexible)
        // The switch alone keeps the whole range free.
        #expect(draft.requiredMinutes == 8 * 60)
        draft.endMinute = 8 * 60
        draft.requiredMinutes = 7 * 60
        let value = try saved(draft)

        #expect(value.kind == .sleep)
        #expect(value.treatment == .protected)
        #expect(value.weekdays.bitmask == 0x7f)
        #expect(value.timeShape == .flexibleProtected(
            windowStartMinute: 23 * 60,
            windowLengthMinutes: 9 * 60,
            requiredProtectedMinutes: 7 * 60
        ))

        draft.requiredMinutes = 9 * 60 + 5
        #expect(!draft.canSave)
        #expect(draft.validationMessage == "필요한 시간은 시간대보다 길 수 없어요.")
    }

    @Test("Sleep across midnight keeps the wake-day meaning of its weekdays")
    func sleepAcrossMidnight() throws {
        let sleep = try frame(
            "수면", kind: .sleep, weekdays: 0b1110000,
            shape: .fixed(startMinute: 0, durationMinutes: 480), treatment: .unavailable
        )
        var draft = LifeFrameEditDraft(sleep)
        draft.startMinute = 23 * 60 + 30

        let value = try saved(draft)

        #expect(value.timeShape == .fixed(startMinute: 23 * 60 + 30, durationMinutes: 510))
        #expect(value.weekdays == sleep.weekdays)
    }

    @Test("A fixed commitment changes its name, weekdays, times, and period and keeps the rest")
    func fixedCommitmentEdit() throws {
        let original = try school()
        var draft = LifeFrameEditDraft(original)
        #expect(draft.editsActivePeriod)
        #expect(draft.level == .fixed)
        #expect(!draft.isSleep)

        draft.label = "  학교 수업  "
        draft.weekdays = [3, 5]
        draft.startMinute = 14 * 60
        draft.endMinute = 15 * 60 + 30
        draft.activeEndDateKey = "2026-12-24"
        let value = try saved(draft)

        #expect(value.id == original.id)
        #expect(value.label == "학교 수업")
        #expect(value.weekdays.bitmask == 0b0010100)
        #expect(value.timeShape == .fixed(startMinute: 14 * 60, durationMinutes: 90))
        #expect(value.activeStartDateKey == "2026-11-05")
        #expect(value.activeEndDateKey == "2026-12-24")
        #expect(value.travelBeforeMinutes == 30)
        #expect(value.kind == .fixedCommitment)
        #expect(value.treatment == .unavailable)
    }

    @Test("A daily-life frame can become a flexible window and keeps its kind when renamed")
    func dailyLifeEdit() throws {
        let dinner = try frame(
            "저녁", kind: .meal, weekdays: 0x7f,
            shape: .fixed(startMinute: 20 * 60, durationMinutes: 30), treatment: .protected
        )
        var draft = LifeFrameEditDraft(dinner)
        #expect(draft.editsActivePeriod)

        draft.label = "늦은 휴식"
        draft.startMinute = 19 * 60
        draft.endMinute = 21 * 60
        draft.requiredMinutes = 45
        // A 유동 item has no 시간대 until one is chosen (2026-11-20).
        #expect(try saved(draft).timeShape == LifeFrameTimeBand.wholeDay(requiredMinutes: 45))
        draft.choosesTimeBand = true
        let value = try saved(draft)

        #expect(value.kind == .meal)
        #expect(value.timeShape == .flexibleProtected(
            windowStartMinute: 19 * 60,
            windowLengthMinutes: 120,
            requiredProtectedMinutes: 45
        ))

        let cleaning = try frame(
            "청소", kind: .lifeMaintenance, weekdays: 0b1000000,
            shape: .fixed(startMinute: 10 * 60, durationMinutes: 60), treatment: .protected
        )
        var renamed = LifeFrameEditDraft(cleaning)
        renamed.label = "저녁 준비"
        #expect(try saved(renamed).kind == .lifeMaintenance)
    }

    @Test("Any item can become 유동, which makes it protected")
    func anyItemCanBecomeFlexible() throws {
        let transit = try frame(
            "이동", kind: .transit, weekdays: 0b0000010,
            shape: .fixed(startMinute: 8 * 60, durationMinutes: 30), treatment: .unavailable
        )
        var draft = LifeFrameEditDraft(transit)
        draft.selectLevel(.flexible)
        let value = try saved(draft)

        #expect(value.kind == .transit)
        #expect(value.treatment == .protected)
        // No 시간대 by default (2026-11-20): the 30 minutes are kept free anywhere in the day.
        #expect(value.timeShape == LifeFrameTimeBand.wholeDay(requiredMinutes: 30))
        // Turned on, the 시간대 starts from the times the item had.
        draft.choosesTimeBand = true
        #expect(try saved(draft).timeShape == .flexibleProtected(
            windowStartMinute: 8 * 60, windowLengthMinutes: 30, requiredProtectedMinutes: 30
        ))
    }

    @Test("An invalid edit cannot be saved and says what to fix")
    func invalidEdits() throws {
        var noWeekdays = LifeFrameEditDraft(try school())
        noWeekdays.weekdays = []
        #expect(!noWeekdays.canSave)
        #expect(noWeekdays.validationMessage == "요일을 하나 이상 골라 주세요.")

        var noName = LifeFrameEditDraft(try school())
        noName.label = "  "
        #expect(!noName.canSave)
        #expect(noName.validationMessage == "이름을 입력해 주세요.")

        var noLength = LifeFrameEditDraft(try school())
        noLength.endMinute = noLength.startMinute
        #expect(!noLength.canSave)
        #expect(noLength.validationMessage == "시작과 끝을 다르게 정해 주세요.")

        var reversedPeriod = LifeFrameEditDraft(try school())
        reversedPeriod.activeEndDateKey = "2026-11-01"
        #expect(!reversedPeriod.canSave)
        #expect(reversedPeriod.validationMessage == "끝나는 날은 시작하는 날보다 앞설 수 없어요.")

        var tooMuch = LifeFrameEditDraft(try flexibleDinner())
        tooMuch.requiredMinutes = 120
        #expect(!tooMuch.canSave)
        #expect(tooMuch.validationMessage == "필요한 시간은 시간대보다 길 수 없어요.")
    }

    @Test("The list groups frames and orders rows by name, first weekday, and start")
    func listGroupsAndOrdersRows() throws {
        let frames = [
            try frame(
                "점심", kind: .meal, weekdays: 0b0000001,
                shape: .fixed(startMinute: 13 * 60, durationMinutes: 60), treatment: .protected
            ),
            try frame(
                "수면", kind: .sleep, weekdays: 0b1100001,
                shape: .fixed(startMinute: 0, durationMinutes: 480), treatment: .unavailable
            ),
            try school(),
            try frame(
                "수면", kind: .sleep, weekdays: 0b0001110,
                shape: .fixed(startMinute: 0, durationMinutes: 450), treatment: .unavailable
            ),
            try frame(
                "점심", kind: .meal, weekdays: 0b0011110,
                shape: .fixed(startMinute: 12 * 60, durationMinutes: 60), treatment: .protected
            ),
            try frame(
                "등교", kind: .fixedCommitment, weekdays: 0b0010000,
                shape: .fixed(startMinute: 8 * 60, durationMinutes: 60), treatment: .unavailable
            ),
            try flexibleDinner(),
        ]

        let groups = LifeFrameListPresentation.groups(frames)

        #expect(groups.map(\.level) == [.fixed, .flexible])
        #expect(groups.map(\.level.title) == ["고정", "유동"])
        try #require(groups.count == 2)
        // Sleep first, by the days it starts, Sunday first: stored Monday to Wednesday at 00:00
        // reads Sunday to Tuesday.
        #expect(groups[0].rows.map(\.title) == ["수면", "수면", "등교", "점심", "점심", "학교"])
        #expect(groups[0].rows.map(\.detail) == [
            "일·월·화 00:00–07:30 · 7시간 30분",
            "목·금·토 00:00–08:00 · 8시간",
            "목 08:00–09:00",
            "월·화·수·목 12:00–13:00",
            "일 13:00–14:00",
            "화 13:00–15:30",
        ])
        #expect(groups[0].rows.map(\.period) == [nil, nil, nil, nil, nil, "11월 5일~12월 18일"])
        #expect(groups[1].rows.map(\.title) == ["저녁"])
        #expect(groups[1].rows.map(\.detail) == ["매일 18:30–20:00 사이 · 약 1시간"])
    }

    @Test("A 유동 sleep sits in the 유동 section, first and by its nights")
    func flexibleSleepRow() throws {
        let sleep = try frame(
            "수면", kind: .sleep, weekdays: 0b0000110,
            shape: .flexibleProtected(
                windowStartMinute: 23 * 60, windowLengthMinutes: 9 * 60, requiredProtectedMinutes: 7 * 60
            ),
            treatment: .protected
        )
        let groups = LifeFrameListPresentation.groups([try flexibleDinner(), sleep])

        #expect(groups.map(\.level) == [.flexible])
        #expect(groups.first?.rows.map(\.title) == ["수면", "저녁"])
        #expect(groups.first?.rows.first?.detail == "일·월 23:00–08:00 사이 · 약 7시간")
    }

    @Test("A period with one end reads as from or until that day")
    func openEndedPeriods() throws {
        let fromOnly = try frame(
            "수업", kind: .fixedCommitment, weekdays: 0b0000010,
            shape: .fixed(startMinute: 9 * 60, durationMinutes: 60),
            treatment: .unavailable, period: ("2026-11-05", nil)
        )
        let untilOnly = try frame(
            "수업", kind: .fixedCommitment, weekdays: 0b0000100,
            shape: .fixed(startMinute: 9 * 60, durationMinutes: 60),
            treatment: .unavailable, period: (nil, "2026-12-18")
        )

        let rows = try #require(LifeFrameListPresentation.groups([fromOnly, untilOnly]).first).rows

        #expect(rows.map(\.period) == ["11월 5일부터", "12월 18일까지"])
    }

    // MARK: - 시간대 is optional for 유동 (2026-11-20)

    @Test("A 유동 item has no 시간대 exactly when its window is the whole day")
    func wholeDayShape() {
        #expect(LifeFrameTimeBand.wholeDay(requiredMinutes: 60) == wholeDay(60))
        #expect(LifeFrameTimeBand.isWholeDay(wholeDay(60)))
        #expect(LifeFrameTimeBand.isWholeDay(wholeDay(1_440)))
        let bands: [RecurringLocalTimeShape] = [
            .flexibleProtected(windowStartMinute: 0, windowLengthMinutes: 1_439, requiredProtectedMinutes: 60),
            .flexibleProtected(windowStartMinute: 18 * 60, windowLengthMinutes: 90, requiredProtectedMinutes: 60),
            .fixed(startMinute: 0, durationMinutes: 1_440),
        ]
        #expect(bands.allSatisfy { !LifeFrameTimeBand.isWholeDay($0) })
    }

    @Test("A stored 유동 item without a 시간대 opens with its times at 09:00 and saves nothing")
    func wholeDayItemOpensWithoutATimeBand() throws {
        let value = try wholeDayExercise()
        let draft = LifeFrameEditDraft(value)

        #expect(draft.level == .flexible)
        #expect(!draft.choosesTimeBand)
        #expect(!draft.hasTimeBand)
        #expect(draft.offersTimeBand)
        // The times a 시간대 would start with: 09:00, running for the required time.
        #expect(draft.startMinute == 9 * 60)
        #expect(draft.endMinute == 10 * 60)
        #expect(draft.requiredMinutes == 60)
        #expect(draft.droppedNotice == nil)
        #expect(draft.validationMessage == nil)
        #expect(try saved(draft) == value)
        #expect(!draft.canSave)

        // Changing only the required time keeps the whole day.
        var longer = draft
        longer.requiredMinutes = 90
        #expect(try saved(longer).timeShape == wholeDay(90))
        #expect(longer.canSave)
    }

    @Test("Turning a 시간대 on gives valid times at once, and turning it off writes the whole day again")
    func timeBandOnAWholeDayItem() throws {
        let value = try wholeDayExercise(required: 90)
        var draft = LifeFrameEditDraft(value)

        draft.choosesTimeBand = true
        #expect(draft.hasTimeBand)
        #expect(draft.validationMessage == nil)
        #expect(draft.canSave)
        // 09:00 and the required time: the band is exactly as long as the time it keeps.
        #expect(try saved(draft).timeShape == .flexibleProtected(
            windowStartMinute: 9 * 60, windowLengthMinutes: 90, requiredProtectedMinutes: 90
        ))

        draft.endMinute = 12 * 60
        #expect(try saved(draft).timeShape == .flexibleProtected(
            windowStartMinute: 9 * 60, windowLengthMinutes: 180, requiredProtectedMinutes: 90
        ))

        // The band must hold the required time, and the message says 시간대.
        draft.endMinute = 10 * 60
        #expect(!draft.canSave)
        #expect(draft.validationMessage == "필요한 시간은 시간대보다 길 수 없어요.")
        draft.endMinute = 9 * 60
        #expect(draft.validationMessage == "시작과 끝을 다르게 정해 주세요.")

        // Off again, the times the item never showed change nothing.
        draft.choosesTimeBand = false
        #expect(draft.validationMessage == nil)
        #expect(try saved(draft) == value)
        #expect(!draft.canSave)
    }

    @Test("Turning a 시간대 off on a banded item saves a whole-day window with the same required time")
    func timeBandOffOnABandedItem() throws {
        let dinner = try flexibleDinner()
        var draft = LifeFrameEditDraft(dinner)
        #expect(draft.choosesTimeBand && draft.hasTimeBand)
        #expect(draft.startMinute == 18 * 60 + 30 && draft.endMinute == 20 * 60)

        draft.choosesTimeBand = false
        #expect(!draft.hasTimeBand)
        #expect(draft.canSave)
        let value = try saved(draft)
        #expect(value.timeShape == wholeDay(60))
        // Everything else stays: kind, treatment, days, name.
        #expect(value.kind == .meal && value.treatment == .protected)
        #expect(value.weekdays == dinner.weekdays && value.label == dinner.label)

        // Turned back on, the band it had is still there and nothing changes.
        draft.choosesTimeBand = true
        #expect(try saved(draft) == dinner)
        #expect(!draft.canSave)
    }

    @Test("A non-sleep item switched from 고정 to 유동 has no 시간대, and one turned on starts from its times")
    func fixedToFlexibleHasNoTimeBandByDefault() throws {
        // 13:00–15:30 on Tuesday, with travel and a 기간.
        var draft = LifeFrameEditDraft(try school())
        draft.selectLevel(.flexible)

        #expect(draft.requiredMinutes == 150)
        #expect(!draft.hasTimeBand)
        #expect(draft.offersTimeBand)
        let anywhere = try saved(draft)
        #expect(anywhere.timeShape == wholeDay(150))
        #expect(anywhere.treatment == .protected)
        #expect(anywhere.travelBeforeMinutes == 0 && anywhere.travelAfterMinutes == 0)
        #expect(anywhere.activeStartDateKey == "2026-11-05" && anywhere.activeEndDateKey == "2026-12-18")
        #expect(draft.droppedNotice == "저장하면 이동 시간이 빠져요.")

        // The old fixed times stay in the clock fields, so a 시간대 shows them.
        draft.choosesTimeBand = true
        #expect(draft.startMinute == 13 * 60 && draft.endMinute == 15 * 60 + 30)
        #expect(try saved(draft).timeShape == .flexibleProtected(
            windowStartMinute: 13 * 60, windowLengthMinutes: 150, requiredProtectedMinutes: 150
        ))

        // A stored length wins over the fixed one, and a stored 시간대 comes back with it.
        var dinner = LifeFrameEditDraft(try flexibleDinner())
        dinner.selectLevel(.fixed)
        #expect(dinner.requiredMinutes == nil && !dinner.hasTimeBand && !dinner.offersTimeBand)
        dinner.selectLevel(.flexible)
        #expect(dinner.requiredMinutes == 60)
        #expect(dinner.hasTimeBand)
        #expect(!dinner.canSave)
    }

    @Test("A sleep switched from 고정 to 유동 keeps its range as its 시간대 and is never offered the choice")
    func flexibleSleepAlwaysHasATimeBand() throws {
        let fixedSleep = try frame(
            "수면", kind: .sleep, weekdays: 0x7f,
            shape: .fixed(startMinute: 23 * 60, durationMinutes: 8 * 60), treatment: .unavailable
        )
        var draft = LifeFrameEditDraft(fixedSleep)
        #expect(!draft.hasTimeBand && !draft.offersTimeBand)

        // As before: the range is the 시간대 and the whole of it is kept free.
        draft.selectLevel(.flexible)
        #expect(draft.hasTimeBand)
        #expect(!draft.offersTimeBand)
        #expect(draft.requiredMinutes == 8 * 60)
        // Leaving the choice off is not a way out of the 시간대.
        draft.choosesTimeBand = false
        #expect(draft.hasTimeBand)
        let value = try saved(draft)
        #expect(value.kind == .sleep && value.treatment == .protected)
        #expect(value.weekdays.bitmask == 0x7f)
        #expect(value.timeShape == .flexibleProtected(
            windowStartMinute: 23 * 60, windowLengthMinutes: 8 * 60, requiredProtectedMinutes: 8 * 60
        ))
        draft.requiredMinutes = 7 * 60
        #expect(try saved(draft).timeShape == .flexibleProtected(
            windowStartMinute: 23 * 60, windowLengthMinutes: 8 * 60, requiredProtectedMinutes: 7 * 60
        ))
    }

    @Test("A stored 유동 sleep opens with its 시간대, saves unchanged, and keeps its wake-day weekdays")
    func storedFlexibleSleepKeepsItsTimeBandAndWakeDays() throws {
        // Stored on Monday and Tuesday, the days the user wakes: the nights of Sunday and Monday.
        let stored = try frame(
            "수면", kind: .sleep, weekdays: 0b0000110,
            shape: .flexibleProtected(
                windowStartMinute: 23 * 60, windowLengthMinutes: 9 * 60, requiredProtectedMinutes: 7 * 60
            ),
            treatment: .protected
        )
        var draft = LifeFrameEditDraft(stored)
        #expect(draft.hasTimeBand && !draft.offersTimeBand)
        #expect(draft.weekdays == [1, 2])
        #expect(draft.startMinute == 23 * 60 && draft.endMinute == 8 * 60)
        #expect(try saved(draft) == stored)
        #expect(!draft.canSave)

        draft.requiredMinutes = 6 * 60
        let edited = try saved(draft)
        #expect(edited.weekdays == stored.weekdays)
        #expect(edited.timeShape == .flexibleProtected(
            windowStartMinute: 23 * 60, windowLengthMinutes: 9 * 60, requiredProtectedMinutes: 6 * 60
        ))
        #expect(draft.validationMessage == nil)
        draft.requiredMinutes = 9 * 60 + 5
        #expect(draft.validationMessage == "필요한 시간은 시간대보다 길 수 없어요.")
    }

    @Test("An item without a 시간대 switched to 고정 or renamed 수면 shows valid times at once")
    func timesOfAnItemWithoutATimeBandAreValid() throws {
        let value = try wholeDayExercise(required: 90)

        var fixed = LifeFrameEditDraft(value)
        fixed.selectLevel(.fixed)
        #expect(fixed.validationMessage == nil)
        #expect(fixed.canSave)
        let fixedValue = try saved(fixed)
        #expect(fixedValue.timeShape == .fixed(startMinute: 9 * 60, durationMinutes: 90))
        #expect(fixedValue.kind == .lifeMaintenance && fixedValue.treatment == .protected)

        // A 유동 sleep always has a 시간대, so renaming brings the times in at once.
        var sleep = LifeFrameEditDraft(value)
        sleep.label = "수면"
        #expect(sleep.isSleep && sleep.hasTimeBand && !sleep.offersTimeBand)
        #expect(sleep.validationMessage == nil)
        let renamed = try saved(sleep)
        #expect(renamed.kind == .sleep && renamed.treatment == .protected)
        #expect(renamed.timeShape == .flexibleProtected(
            windowStartMinute: 9 * 60, windowLengthMinutes: 90, requiredProtectedMinutes: 90
        ))
    }

    @Test("A 유동 item without a 시간대 reads 하루 중 어딘가 in the list, in the 유동 section")
    func wholeDayRowReadsAnywhereInTheDay() throws {
        let stretching = try frame(
            "스트레칭", kind: .lifeMaintenance, weekdays: 0b0111110,
            shape: wholeDay(45), treatment: .protected
        )
        let groups = LifeFrameListPresentation.groups([
            try flexibleDinner(), stretching, try wholeDayExercise(),
        ])

        #expect(groups.map(\.level) == [.flexible])
        let rows = try #require(groups.first).rows
        #expect(rows.map(\.title) == ["스트레칭", "운동", "저녁"])
        #expect(rows.map(\.detail) == [
            "평일 하루 중 어딘가 · 약 45분",
            "매일 하루 중 어딘가 · 약 1시간",
            "매일 18:30–20:00 사이 · 약 1시간",
        ])
    }

    @Test("The line under the level says whether the time is kept inside a 시간대 or anywhere in the day")
    func levelNoteFollowsTheState() throws {
        let fixed = "이 시간을 모두 비워 둬요."
        let anywhere = "하루 중 어딘가에 정한 시간을 한 번에 이어서 비워 둬요."
        let inBand = "시간대 안에서 정한 시간을 한 번에 이어서 비워 둬요."
        #expect(LifeFrameLevel.fixed.explanation(hasTimeBand: false) == fixed)
        #expect(LifeFrameLevel.fixed.explanation(hasTimeBand: true) == fixed)
        #expect(LifeFrameLevel.flexible.explanation(hasTimeBand: false) == anywhere)
        #expect(LifeFrameLevel.flexible.explanation(hasTimeBand: true) == inBand)

        // The editor reads it from its state: 고정, 유동 without and with a 시간대, and a 유동 sleep.
        var editor = LifeFrameEditDraft(try school())
        #expect(editor.levelNote == fixed)
        editor.selectLevel(.flexible)
        #expect(editor.levelNote == anywhere)
        editor.choosesTimeBand = true
        #expect(editor.levelNote == inBand)
        var sleep = LifeFrameEditDraft(try frame(
            "수면", kind: .sleep, weekdays: 0x7f,
            shape: .fixed(startMinute: 23 * 60, durationMinutes: 8 * 60), treatment: .unavailable
        ))
        #expect(sleep.levelNote == fixed)
        sleep.selectLevel(.flexible)
        #expect(sleep.levelNote == inBand)

        // So does the + form.
        var form = LifeFrameNewItemDraft()
        #expect(form.levelNote == fixed)
        form.level = .flexible
        #expect(form.levelNote == anywhere)
        form.choosesTimeBand = true
        #expect(form.levelNote == inBand)
        form.choosesTimeBand = false
        form.label = "수면"
        #expect(form.levelNote == inBand)
    }
}

@MainActor
@Suite("Life frame list model")
struct LifeFrameListModelTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func create(
        _ label: String,
        kind: RecurringTimePatternKind,
        weekdays: Int,
        start: Int,
        duration: Int,
        treatment: RecurringTimePatternTreatment,
        owner: PlanningPersistenceOwner
    ) async throws -> UUID {
        try await owner.createRecurringTimePattern(
            values: RecurringTimePatternWriteValues(
                label: label,
                kind: kind,
                weekdays: try RecurringWeekdaySet(bitmask: weekdays),
                timeShape: .fixed(startMinute: start, durationMinutes: duration),
                treatment: treatment,
                activeStartDateKey: nil,
                activeEndDateKey: nil,
                travelBeforeMinutes: 0,
                travelAfterMinutes: 0,
                origin: .manual,
                provenance: nil
            ),
            at: now
        ).id
    }

    @Test("Saving changes the frame in place, deleting removes it, and a night's only sleep stays")
    func saveAndDelete() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        let schoolID = try await create(
            "학교", kind: .fixedCommitment, weekdays: 0b0000100,
            start: 13 * 60, duration: 150, treatment: .unavailable, owner: owner
        )
        let sleepID = try await create(
            "수면", kind: .sleep, weekdays: 0x7f,
            start: 0, duration: 450, treatment: .unavailable, owner: owner
        )
        let model = LifeFrameListModel(owner: owner, now: { [now] in now.addingTimeInterval(60) })
        // The list must not read as empty before the first load finishes.
        #expect(!model.hasLoaded)
        await model.load()
        #expect(model.hasLoaded)
        #expect(model.groups.map(\.level) == [.fixed])

        var draft = LifeFrameEditDraft(try #require(model.pattern(id: schoolID)))
        draft.endMinute = 16 * 60
        try await model.save(draft)

        let stored = try #require(try await owner.fetchRecurringTimePatterns().first { $0.id == schoolID })
        #expect(stored.timeShape == .fixed(startMinute: 13 * 60, durationMinutes: 180))
        #expect(model.pattern(id: schoolID)?.timeShape == stored.timeShape)

        let sleep = LifeFrameEditDraft(try #require(model.pattern(id: sleepID)))
        await #expect(throws: LifeFrameEditError.leavesDaysWithoutSleep(
            try RecurringWeekdaySet(bitmask: 0x7f)
        )) {
            try await model.delete(sleep)
        }
        try await model.delete(LifeFrameEditDraft(stored))

        #expect(try await owner.fetchRecurringTimePatterns().map(\.id) == [sleepID])
        #expect(model.groups.map(\.level) == [.fixed])
    }

    @Test("A night may move to another sleep or have two, but never lose its last sleep")
    func sleepCoverageRule() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        // Every night, and a second sleep on Monday night (stored on Tuesday).
        let everyNightID = try await create(
            "수면", kind: .sleep, weekdays: 0x7f,
            start: 23 * 60, duration: 8 * 60, treatment: .unavailable, owner: owner
        )
        let mondayID = try await create(
            "수면", kind: .sleep, weekdays: 1 << 2,
            start: 1 * 60, duration: 7 * 60, treatment: .unavailable, owner: owner
        )
        let model = LifeFrameListModel(owner: owner, now: { [now] in now.addingTimeInterval(60) })
        await model.load()

        // Monday night goes to the second sleep, which already has it: allowed.
        var everyNight = LifeFrameEditDraft(try #require(model.pattern(id: everyNightID)))
        everyNight.weekdays.remove(2)
        #expect(LifeFrameSleepCoverage.refusal(saving: everyNight, in: model.patterns) == nil)
        try await model.save(everyNight)
        #expect(model.pattern(id: everyNightID)?.weekdays.bitmask == 0x7f & ~(1 << 2))

        // Now the second sleep is Monday night's only one: renaming or deleting it is refused.
        var monday = LifeFrameEditDraft(try #require(model.pattern(id: mondayID)))
        monday.label = "낮잠"
        let refusal = LifeFrameEditError.leavesDaysWithoutSleep(try RecurringWeekdaySet(bitmask: 1 << 1))
        #expect(LifeFrameSleepCoverage.refusal(saving: monday, in: model.patterns) == refusal)
        #expect(refusal.message == "월에 잠드는 수면이 없어져요. 그 요일을 먼저 다른 수면에 넣어 주세요.")
        #expect(LifeFrameEditError.leavesDaysWithoutSleep(try RecurringWeekdaySet(bitmask: 0b0000111)).message
            == "일·월·화에 잠드는 수면이 없어져요. 그 요일을 먼저 다른 수면에 넣어 주세요.")
        #expect(LifeFrameEditError.leavesDaysWithoutSleep(try RecurringWeekdaySet(bitmask: 0x7f)).message
            == "매일 잠드는 수면이 없어져요. 그 요일을 먼저 다른 수면에 넣어 주세요.")
        await #expect(throws: refusal) { try await model.save(monday) }
        await #expect(throws: refusal) {
            try await model.delete(LifeFrameEditDraft(try #require(model.pattern(id: mondayID))))
        }
        #expect(try await owner.fetchRecurringTimePatterns().count == 2)

        // Monday night moves back, so the second sleep may go.
        everyNight = LifeFrameEditDraft(try #require(model.pattern(id: everyNightID)))
        everyNight.weekdays.insert(2)
        try await model.save(everyNight)
        try await model.delete(LifeFrameEditDraft(try #require(model.pattern(id: mondayID))))
        #expect(try await owner.fetchRecurringTimePatterns().map(\.id) == [everyNightID])
    }

    @Test("Two sleeps stored on one weekday cover the different days they start on")
    func coverageComparesShownDays() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        // A 13:00–14:00 nap stored on Monday starts on Monday; a 23:00–07:00 sleep stored on Monday
        // starts on Sunday night. Both are stored on Monday.
        let napID = try await create(
            "수면", kind: .sleep, weekdays: 1 << 1,
            start: 13 * 60, duration: 60, treatment: .unavailable, owner: owner
        )
        let overnightID = try await create(
            "수면", kind: .sleep, weekdays: 1 << 1,
            start: 23 * 60, duration: 8 * 60, treatment: .unavailable, owner: owner
        )
        let model = LifeFrameListModel(owner: owner, now: { [now] in now.addingTimeInterval(60) })
        await model.load()

        // Deleting the overnight sleep would leave Sunday without one.
        let sunday = LifeFrameEditError.leavesDaysWithoutSleep(try RecurringWeekdaySet(bitmask: 1 << 0))
        await #expect(throws: sunday) {
            try await model.delete(LifeFrameEditDraft(try #require(model.pattern(id: overnightID))))
        }
        // Deleting the nap would leave Monday without one.
        let monday = LifeFrameEditError.leavesDaysWithoutSleep(try RecurringWeekdaySet(bitmask: 1 << 1))
        #expect(LifeFrameSleepCoverage.refusal(
            deleting: LifeFrameEditDraft(try #require(model.pattern(id: napID))),
            in: model.patterns
        ) == monday)
        #expect(try await owner.fetchRecurringTimePatterns().count == 2)
    }

    @Test("A sleep moved from 23:00 to 13:00 on the same shown day keeps that day covered")
    func movingASleepWithinItsDayIsAllowed() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        // Shown on Monday: stored on Tuesday, the day the user wakes.
        let sleepID = try await create(
            "수면", kind: .sleep, weekdays: 1 << 2,
            start: 23 * 60, duration: 8 * 60, treatment: .unavailable, owner: owner
        )
        let model = LifeFrameListModel(owner: owner, now: { [now] in now.addingTimeInterval(60) })
        await model.load()

        var draft = LifeFrameEditDraft(try #require(model.pattern(id: sleepID)))
        #expect(draft.weekdays == [2])
        draft.startMinute = 13 * 60
        draft.endMinute = 14 * 60
        #expect(LifeFrameSleepCoverage.refusal(saving: draft, in: model.patterns) == nil)
        try await model.save(draft)

        // Still Monday, now stored on Monday itself.
        let stored = try #require(model.pattern(id: sleepID))
        #expect(stored.weekdays.bitmask == 1 << 1)
        #expect(stored.timeShape == .fixed(startMinute: 13 * 60, durationMinutes: 60))
    }

    @Test("The + form adds next to the stored items, a second sleep included")
    func formAddsAndNeverReplaces() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        let sleepID = try await create(
            "수면", kind: .sleep, weekdays: 0x7f,
            start: 23 * 60, duration: 8 * 60, treatment: .unavailable, owner: owner
        )
        let schoolID = try await create(
            "학교", kind: .fixedCommitment, weekdays: 0b0000100,
            start: 13 * 60, duration: 150, treatment: .unavailable, owner: owner
        )
        let before = try await owner.fetchRecurringTimePatterns()

        var saturday = LifeFrameNewItemDraft()
        saturday.label = "수면"
        // A late Saturday night, after midnight.
        saturday.dayPattern = .custom(rows: [
            .init(id: "saturday", weekdays: [7], startMinute: 1 * 60, endMinute: 10 * 60),
        ])
        _ = try await owner.confirmFirstRunReality(
            try saturday.writeValues(activeStartDateKey: nil, activeEndDateKey: nil),
            at: now.addingTimeInterval(60)
        )

        let after = try await owner.fetchRecurringTimePatterns()
        #expect(after.count == 3)
        for id in [sleepID, schoolID] {
            #expect(after.first { $0.id == id } == before.first { $0.id == id })
        }
        let added = try #require(after.first { ![sleepID, schoolID].contains($0.id) })
        #expect(added.kind == .sleep)
        // Saturday night is stored on Sunday.
        #expect(added.weekdays.bitmask == 1 << 0)
    }

    @Test("A 유동 item without a 시간대 is stored as a whole-day window, and the editor turns it into a band and back")
    func formStoresAWholeDayWindow() async throws {
        let persistence = try PersistenceController.preview()
        let owner = persistence.planningOwner
        var form = LifeFrameNewItemDraft()
        form.label = "운동"
        form.level = .flexible
        _ = try await owner.confirmFirstRunReality(
            try form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil),
            at: now
        )
        let model = LifeFrameListModel(owner: owner, now: { [now] in now.addingTimeInterval(60) })
        await model.load()

        // One item for every day: 00:00 for 1,440 minutes, keeping an hour free in one stretch.
        let stored = try #require(model.patterns.first)
        #expect(model.patterns.count == 1)
        #expect(stored.timeShape == .flexibleProtected(
            windowStartMinute: 0, windowLengthMinutes: 1_440, requiredProtectedMinutes: 60
        ))
        #expect(stored.weekdays.bitmask == 0x7f)
        #expect(model.groups.map(\.level) == [.flexible])
        #expect(model.groups.first?.rows.map(\.detail) == ["매일 하루 중 어딘가 · 약 1시간"])

        // A 시간대 turned on in the editor is stored as a band.
        var band = LifeFrameEditDraft(stored)
        band.choosesTimeBand = true
        band.endMinute = 11 * 60
        band.requiredMinutes = 90
        try await model.save(band)
        #expect(model.pattern(id: stored.id)?.timeShape == .flexibleProtected(
            windowStartMinute: 9 * 60, windowLengthMinutes: 120, requiredProtectedMinutes: 90
        ))
        #expect(model.groups.first?.rows.map(\.detail) == ["매일 09:00–11:00 사이 · 약 1시간 30분"])

        // Turned off again, it is a whole day with the same required time.
        var back = LifeFrameEditDraft(try #require(model.pattern(id: stored.id)))
        back.choosesTimeBand = false
        try await model.save(back)
        #expect(model.pattern(id: stored.id)?.timeShape == .flexibleProtected(
            windowStartMinute: 0, windowLengthMinutes: 1_440, requiredProtectedMinutes: 90
        ))
        #expect(model.groups.first?.rows.map(\.detail) == ["매일 하루 중 어딘가 · 약 1시간 30분"])
        #expect(try await owner.fetchRecurringTimePatterns().count == 1)
    }
}

@Suite("Life frame kind and level")
struct LifeFrameKindRuleTests {
    private let created = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("A new item takes its kind and treatment from its name and level")
    func newItemKinds() {
        func rule(_ label: String, _ level: LifeFrameLevel) -> String {
            let value = LifeFrameKindRule.newItem(label: label, level: level)
            return "\(value.kind.rawValue) \(value.treatment.rawValue)"
        }
        #expect(rule(" 수면 ", .fixed) == "sleep unavailable")
        #expect(rule("수면", .flexible) == "sleep protected")
        #expect(rule("수업", .fixed) == "fixedCommitment unavailable")
        #expect(rule("점심", .flexible) == "meal protected")
        #expect(rule("운동", .flexible) == "lifeMaintenance protected")
        #expect(!LifeFrameKindRule.isSleep("수면 시간"))
    }

    @Test("Renaming to 수면 makes sleep and drops travel and 기간, and renaming from it does not keep sleep")
    func renameAcrossSleep() throws {
        let school = try RecurringTimePatternValue(
            label: "학교", kind: .fixedCommitment, weekdays: RecurringWeekdaySet(bitmask: 0b0000100),
            timeShape: .fixed(startMinute: 23 * 60, durationMinutes: 8 * 60), treatment: .unavailable,
            activeStartDateKey: "2026-11-05", activeEndDateKey: "2026-12-18",
            travelBeforeMinutes: 30, origin: .manual, createdAt: created
        )
        var toSleep = LifeFrameEditDraft(school)
        toSleep.label = "수면"
        #expect(toSleep.isSleep)
        #expect(toSleep.droppedNotice == "저장하면 이동 시간과 기간이 빠져요.")
        let sleep = try toSleep.savedValue()
        #expect(sleep.kind == .sleep)
        #expect(sleep.treatment == .unavailable)
        #expect(sleep.travelBeforeMinutes == 0)
        #expect(sleep.activeStartDateKey == nil && sleep.activeEndDateKey == nil)
        // The days shown stay: Tuesday becomes Tuesday night, stored on Wednesday, so the sleep
        // that starts Tuesday at 23:00 keeps its time.
        #expect(sleep.weekdays.bitmask == 1 << 3)

        var fromSleep = LifeFrameEditDraft(sleep)
        fromSleep.label = "야간 근무"
        #expect(try fromSleep.savedValue().kind == .fixedCommitment)
        #expect(try fromSleep.savedValue().weekdays.bitmask == 1 << 2)
        fromSleep.selectLevel(.flexible)
        #expect(try fromSleep.savedValue().kind == .lifeMaintenance)
        #expect(try fromSleep.savedValue().treatment == .protected)
    }

    @Test("A fixed commitment switched to 유동 becomes life time by its name and loses its travel")
    func fixedCommitmentToFlexible() throws {
        let lunch = try RecurringTimePatternValue(
            label: "점심 약속", kind: .fixedCommitment, weekdays: RecurringWeekdaySet(bitmask: 0b0000010),
            timeShape: .fixed(startMinute: 12 * 60, durationMinutes: 60), treatment: .unavailable,
            travelBeforeMinutes: 20, travelAfterMinutes: 10, origin: .manual, createdAt: created
        )
        var draft = LifeFrameEditDraft(lunch)
        #expect(draft.droppedNotice == nil)
        draft.selectLevel(.flexible)
        #expect(draft.droppedNotice == "저장하면 이동 시간이 빠져요.")
        let value = try draft.savedValue()
        #expect(value.kind == .meal)
        #expect(value.treatment == .protected)
        #expect(value.travelBeforeMinutes == 0 && value.travelAfterMinutes == 0)
    }

    @Test("A 유동 meal switched to 고정 keeps its kind and treatment")
    func flexibleToFixedKeepsKind() throws {
        let dinner = try RecurringTimePatternValue(
            label: "저녁", kind: .meal, weekdays: RecurringWeekdaySet(bitmask: 0x7f),
            timeShape: .flexibleProtected(
                windowStartMinute: 18 * 60, windowLengthMinutes: 120, requiredProtectedMinutes: 60
            ),
            treatment: .protected, origin: .manual, createdAt: created
        )
        var draft = LifeFrameEditDraft(dinner)
        draft.selectLevel(.fixed)
        let value = try draft.savedValue()
        #expect(value.kind == .meal)
        #expect(value.treatment == .protected)
        #expect(value.timeShape == .fixed(startMinute: 18 * 60, durationMinutes: 120))
        // Back to 유동, it starts from the length it was stored with.
        draft.selectLevel(.flexible)
        #expect(draft.requiredMinutes == 60)
        #expect(!draft.canSave)
    }

    @Test("The + form moves its 평일/주말 rows when the name turns into or out of 수면")
    func newItemFormPresetFollowsTheName() throws {
        var form = LifeFrameNewItemDraft()
        form.dayPattern.selectMode(.weekdayWeekend)
        #expect(form.dayPattern.rows.map(\.weekdays) == [Set(2 ... 6), Set([1, 7])])
        form.dayPattern.rows[0].startMinute = 23 * 60
        form.dayPattern.rows[1].startMinute = 60

        // Named 수면: 일–목 and 금·토 nights, with their times kept.
        form.label = "수면"
        #expect(form.dayPattern.holdsSleepDays)
        #expect(form.dayPattern.rows.map(\.weekdays) == [Set(1 ... 5), Set([6, 7])])
        #expect(form.dayPattern.rows.map(\.startMinute) == [23 * 60, 60])
        // Picking 평일/주말 again while it is 수면 gives the same groups.
        form.dayPattern.selectMode(.everyDay)
        form.dayPattern.selectMode(.weekdayWeekend)
        #expect(form.dayPattern.rows.map(\.weekdays) == [Set(1 ... 5), Set([6, 7])])

        form.label = "수업"
        #expect(!form.dayPattern.holdsSleepDays)
        #expect(form.dayPattern.rows.map(\.weekdays) == [Set(2 ... 6), Set([1, 7])])

        // 요일별 rows keep their chips, and 매일 stays every day.
        form.dayPattern.selectMode(.custom)
        form.dayPattern.rows[0].weekdays = [2, 4]
        form.label = "수면"
        #expect(form.dayPattern.rows.map(\.weekdays) == [Set([2, 4])])
        form.dayPattern.selectMode(.everyDay)
        form.label = "수업"
        #expect(form.dayPattern.rows.map(\.weekdays) == [Set(1 ... 7)])
    }

    @Test("The + form makes one item at its level, a sleep by the days it starts")
    func newItemForm() throws {
        var form = LifeFrameNewItemDraft()
        #expect(form.level == .fixed)
        #expect(!form.dayPattern.requiresCompleteWeek)

        form.label = "수면"
        form.dayPattern = .custom(rows: [
            .init(id: "weekdays", weekdays: [2, 3, 4, 5, 6], startMinute: 23 * 60, endMinute: 7 * 60),
        ])
        let fixedSleep = try #require(
            form.writeValues(activeStartDateKey: "2026-11-20", activeEndDateKey: nil).first
        )
        #expect(fixedSleep.kind == .sleep && fixedSleep.treatment == .unavailable)
        // Monday to Friday nights are stored on Tuesday to Saturday; a sleep has no 기간.
        #expect(fixedSleep.weekdays.bitmask == 0b1111100)
        #expect(fixedSleep.activeStartDateKey == nil)

        form.level = .flexible
        form.dayPattern.rows[0].endMinute = 8 * 60
        // A row without a length keeps its whole range.
        let wholeRange = try #require(form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil).first)
        #expect(wholeRange.timeShape == .flexibleProtected(
            windowStartMinute: 23 * 60, windowLengthMinutes: 9 * 60, requiredProtectedMinutes: 9 * 60
        ))
        form.dayPattern.rows[0].requiredMinutes = 7 * 60
        let flexibleSleep = try #require(
            form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil).first
        )
        #expect(flexibleSleep.kind == .sleep && flexibleSleep.treatment == .protected)
        #expect(flexibleSleep.timeShape == .flexibleProtected(
            windowStartMinute: 23 * 60, windowLengthMinutes: 9 * 60, requiredProtectedMinutes: 7 * 60
        ))
        form.dayPattern.rows[0].requiredMinutes = 9 * 60 + 5
        #expect(throws: FirstRunDayPatternError.invalidRequiredDuration) {
            _ = try form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil)
        }

        form.label = "점심"
        form.dayPattern = .everyDay(startMinute: 11 * 60 + 30, endMinute: 14 * 60)
        form.dayPattern.requiresCompleteWeek = false
        form.dayPattern.rows[0].requiredMinutes = 60
        let lunch = try #require(
            form.writeValues(activeStartDateKey: "2026-11-20", activeEndDateKey: "2026-12-20").first
        )
        #expect(lunch.kind == .meal && lunch.treatment == .protected)
        #expect(lunch.weekdays.bitmask == 0x7f)
        #expect(lunch.activeStartDateKey == "2026-11-20" && lunch.activeEndDateKey == "2026-12-20")

        form.label = "수업"
        form.level = .fixed
        form.dayPattern.rows[0].travelBeforeMinutes = 30
        let lesson = try #require(
            form.writeValues(activeStartDateKey: "2026-11-20", activeEndDateKey: nil).first
        )
        #expect(lesson.kind == .fixedCommitment && lesson.treatment == .unavailable)
        #expect(lesson.timeShape == .fixed(startMinute: 11 * 60 + 30, durationMinutes: 150))
        #expect(lesson.travelBeforeMinutes == 30)
        #expect(lesson.activeStartDateKey == "2026-11-20")
    }

    // MARK: - 시간대 is optional for 유동 (2026-11-20)

    private func wholeDay(_ required: Int) -> RecurringLocalTimeShape {
        .flexibleProtected(
            windowStartMinute: 0, windowLengthMinutes: 1_440, requiredProtectedMinutes: required
        )
    }

    @Test("The + form keeps a 유동 item's time free anywhere in the day while its 시간대 is off")
    func newItemFormWithoutATimeBand() throws {
        var form = LifeFrameNewItemDraft()
        form.label = "운동"
        form.level = .flexible
        // Off until chosen, and offered only to a 유동 item that is not sleep.
        #expect(!form.choosesTimeBand && !form.hasTimeBand)
        #expect(form.offersTimeBand)

        // The default row, 09:00–10:00, gives an hour, and 매일 is one item for the whole week.
        let everyDay = try #require(
            form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil).first
        )
        #expect(everyDay.timeShape == wholeDay(60))
        #expect(everyDay.weekdays.bitmask == 0x7f)
        #expect(everyDay.label == "운동")
        #expect(everyDay.kind == .lifeMaintenance && everyDay.treatment == .protected)
        #expect(everyDay.travelBeforeMinutes == 0 && everyDay.travelAfterMinutes == 0)
        #expect(everyDay.origin == .manual)

        // One item for each row, on the chosen days, with that row's length: the one given, or the
        // whole range the row shows. The times of a row are never read, so even equal ones write.
        form.dayPattern = .custom(rows: [
            .init(
                id: "monday-wednesday", weekdays: [2, 4],
                startMinute: 9 * 60, endMinute: 9 * 60, requiredMinutes: 30
            ),
            .init(id: "friday", weekdays: [6], startMinute: 9 * 60, endMinute: 11 * 60),
        ])
        let rows = try form.writeValues(
            activeStartDateKey: "2026-11-20", activeEndDateKey: "2026-12-20"
        )
        #expect(rows.map(\.weekdays.bitmask) == [0b0001010, 0b0100000])
        #expect(rows.map(\.timeShape) == [wholeDay(30), wholeDay(120)])
        #expect(rows.allSatisfy { $0.label == "운동" && $0.treatment == .protected })
        #expect(rows.allSatisfy {
            $0.activeStartDateKey == "2026-11-20" && $0.activeEndDateKey == "2026-12-20"
        })

        // A row with no length and no range to read one from cannot be written: the form shows it
        // with a length of 0 and asks for one.
        form.dayPattern.rows[1].endMinute = form.dayPattern.rows[1].startMinute
        #expect(throws: FirstRunDayPatternError.invalidRequiredDuration) {
            _ = try form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil)
        }
        form.dayPattern.rows[1].requiredMinutes = 45
        #expect(
            try form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil).map(\.timeShape)
                == [wholeDay(30), wholeDay(45)]
        )

        // Days and a name are still needed.
        form.dayPattern.rows[1].weekdays = []
        #expect(throws: FirstRunDayPatternError.emptyRow) {
            _ = try form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil)
        }
        form.dayPattern.rows[1].weekdays = [6]
        form.label = "  "
        #expect(throws: FirstRunDayPatternError.emptyLabel) {
            _ = try form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil)
        }

        // The name gives the kind as for any 유동 item.
        form.label = "저녁 식사"
        let meals = try form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil)
        #expect(meals.allSatisfy { $0.kind == .meal && $0.treatment == .protected })
    }

    @Test("The + form keeps the 시간대 when it is turned on, and reads its times")
    func newItemFormWithATimeBand() throws {
        var form = LifeFrameNewItemDraft()
        form.label = "운동"
        form.level = .flexible
        form.dayPattern = .everyDay(startMinute: 9 * 60, endMinute: 11 * 60)
        form.dayPattern.requiresCompleteWeek = false
        form.dayPattern.rows[0].requiredMinutes = 30
        form.choosesTimeBand = true
        #expect(form.hasTimeBand && form.offersTimeBand)

        let banded = try #require(
            form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil).first
        )
        #expect(banded.timeShape == .flexibleProtected(
            windowStartMinute: 9 * 60, windowLengthMinutes: 120, requiredProtectedMinutes: 30
        ))
        #expect(banded.kind == .lifeMaintenance && banded.treatment == .protected)
        #expect(banded.weekdays.bitmask == 0x7f)

        // A length the 시간대 cannot hold, and a 시간대 with no length, cannot be written.
        form.dayPattern.rows[0].requiredMinutes = 150
        #expect(throws: FirstRunDayPatternError.invalidRequiredDuration) {
            _ = try form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil)
        }
        form.dayPattern.rows[0].requiredMinutes = 30
        form.dayPattern.rows[0].endMinute = form.dayPattern.rows[0].startMinute
        #expect(throws: FirstRunDayPatternError.zeroDuration) {
            _ = try form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil)
        }

        // Turned off, the same rows write a whole day, and a 고정 item ignores the choice.
        form.choosesTimeBand = false
        #expect(
            try form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil).map(\.timeShape)
                == [wholeDay(30)]
        )
        form.choosesTimeBand = true
        form.level = .fixed
        #expect(!form.hasTimeBand && !form.offersTimeBand)
    }

    @Test("A 유동 sleep from the + form always has a 시간대, stored by the day the user wakes")
    func newItemFormFlexibleSleepIsAlwaysBanded() throws {
        var form = LifeFrameNewItemDraft()
        form.label = "수면"
        form.level = .flexible
        // The choice is not offered, and leaving it off changes nothing.
        #expect(form.hasTimeBand && !form.offersTimeBand && !form.choosesTimeBand)

        // Monday to Friday nights, 23:00–08:00, keeping 7 hours.
        form.dayPattern = .custom(rows: [
            .init(
                id: "weekdays", weekdays: [2, 3, 4, 5, 6],
                startMinute: 23 * 60, endMinute: 8 * 60, requiredMinutes: 7 * 60
            ),
        ])
        let sleep = try #require(
            form.writeValues(activeStartDateKey: "2026-11-20", activeEndDateKey: nil).first
        )
        #expect(sleep.kind == .sleep && sleep.treatment == .protected)
        #expect(sleep.timeShape == .flexibleProtected(
            windowStartMinute: 23 * 60, windowLengthMinutes: 9 * 60, requiredProtectedMinutes: 7 * 60
        ))
        // Nights Monday to Friday are stored on Tuesday to Saturday, the days the user wakes.
        #expect(sleep.weekdays.bitmask == 0b1111100)
        #expect(sleep.activeStartDateKey == nil && sleep.activeEndDateKey == nil)

        // A row with no length keeps its whole range, as before: never a window of the whole day.
        form.dayPattern.rows[0].requiredMinutes = nil
        let wholeRange = try #require(
            form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil).first
        )
        #expect(wholeRange.timeShape == .flexibleProtected(
            windowStartMinute: 23 * 60, windowLengthMinutes: 9 * 60, requiredProtectedMinutes: 9 * 60
        ))
        #expect(!LifeFrameTimeBand.isWholeDay(wholeRange.timeShape))

        // The times are read as for any 유동 sleep, whatever the choice says.
        form.choosesTimeBand = true
        form.dayPattern.rows[0].endMinute = form.dayPattern.rows[0].startMinute
        #expect(throws: FirstRunDayPatternError.zeroDuration) {
            _ = try form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil)
        }
        form.choosesTimeBand = false
        #expect(throws: FirstRunDayPatternError.zeroDuration) {
            _ = try form.writeValues(activeStartDateKey: nil, activeEndDateKey: nil)
        }
    }
}
