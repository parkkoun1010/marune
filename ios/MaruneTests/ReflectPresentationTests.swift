import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Marune

@Suite("Reflect period label")
struct ReflectPeriodLabelTests {
    /// A Korean device's calendar: its week starts on Sunday.
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "ko_KR")
        value.timeZone = TimeZone(identifier: "Asia/Seoul")!
        value.firstWeekday = 1
        return value
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: year, month: month, day: day, hour: hour
        ))!
    }

    private func label(_ selection: ReviewPeriodSelection, asOf: Date) throws -> String {
        let period = try ReviewPeriodResolver(calendar: calendar).resolve(selection, asOf: asOf)
        return ReviewPeriodLabel.text(for: period, selection: selection, calendar: calendar)
    }

    @Test("the label names the Monday week the review counts, not the Sunday week of the device")
    func mondayStart() throws {
        let asOf = date(2026, 11, 15, 21)
        // What the old header used: on a Sunday evening it started the week that same day.
        let deviceWeek = try #require(calendar.dateInterval(of: .weekOfYear, for: asOf))
        #expect(calendar.component(.weekday, from: deviceWeek.start) == 1)

        #expect(try label(.currentWeekToDate, asOf: asOf) == "11월 9일–15일 · 진행 중")
        #expect(try label(.lastCompletedWeek, asOf: asOf) == "11월 2일–8일")
    }

    @Test("a week across two months names both months")
    func crossMonth() throws {
        let asOf = date(2025, 11, 5, 10)
        #expect(try label(.lastCompletedWeek, asOf: asOf) == "10월 27일–11월 2일")
        #expect(try label(.currentWeekToDate, asOf: asOf) == "11월 3일–5일 · 진행 중")
    }

    @Test("a week across the new year still shows month and day only")
    func crossYear() throws {
        #expect(try label(.lastCompletedWeek, asOf: date(2027, 1, 7, 10)) == "12월 28일–1월 3일")
    }

    @Test("only the current week is marked 진행 중")
    func inProgressSuffix() throws {
        let asOf = date(2026, 11, 11, 15)
        #expect(try label(.currentWeekToDate, asOf: asOf).hasSuffix(" · 진행 중"))
        #expect(try !label(.lastCompletedWeek, asOf: asOf).contains("진행 중"))
    }

    @Test("the label follows the days counted so far, and one day has no range")
    func currentWeekToDate() throws {
        #expect(try label(.currentWeekToDate, asOf: date(2026, 11, 11, 15)) == "11월 9일–11일 · 진행 중")
        #expect(try label(.currentWeekToDate, asOf: date(2026, 11, 9, 9)) == "11월 9일 · 진행 중")
    }
}

@Suite("Reflect interval label")
struct ReflectIntervalLabelTests {
    /// The calendar of a device in English: the label must still be Korean, on a 24-hour clock.
    private func calendar(timeZone: String = "Asia/Seoul") -> Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "en_US")
        value.timeZone = TimeZone(identifier: timeZone)!
        return value
    }

    private func interval(
        _ calendar: Calendar,
        from start: (Int, Int, Int, Int),
        to end: (Int, Int, Int, Int)
    ) -> DateInterval {
        func date(_ value: (Int, Int, Int, Int)) -> Date {
            calendar.date(from: DateComponents(
                timeZone: calendar.timeZone, year: 2026, month: value.0, day: value.1,
                hour: value.2, minute: value.3
            ))!
        }
        return DateInterval(start: date(start), end: date(end))
    }

    @Test("one day reads month, day, weekday, and the clock of both ends")
    func sameDay() {
        let calendar = calendar()
        // 2026-08-13 is a Thursday.
        let text = ReviewIntervalLabel.text(
            for: interval(calendar, from: (8, 13, 9, 0), to: (8, 13, 10, 0)),
            calendar: calendar
        )
        #expect(text == "8월 13일 목 09:00–10:00")
    }

    @Test("past midnight the end names its own date")
    func pastMidnight() {
        let calendar = calendar()
        #expect(ReviewIntervalLabel.text(
            for: interval(calendar, from: (8, 13, 23, 0), to: (8, 14, 1, 0)),
            calendar: calendar
        ) == "8월 13일 목 23:00–8월 14일 금 01:00")
        #expect(ReviewIntervalLabel.text(
            for: interval(calendar, from: (8, 31, 23, 30), to: (9, 1, 0, 30)),
            calendar: calendar
        ) == "8월 31일 월 23:30–9월 1일 화 00:30")
        // Ending at midnight is the next date.
        #expect(ReviewIntervalLabel.text(
            for: interval(calendar, from: (8, 13, 23, 0), to: (8, 14, 0, 0)),
            calendar: calendar
        ) == "8월 13일 목 23:00–8월 14일 금 00:00")
    }

    @Test("the clock has 24 hours with two digits, and never AM or PM")
    func twentyFourHourClock() {
        let calendar = calendar()
        let afternoon = ReviewIntervalLabel.text(
            for: interval(calendar, from: (8, 16, 15, 5), to: (8, 16, 16, 30)),
            calendar: calendar
        )
        #expect(afternoon == "8월 16일 일 15:05–16:30")
        let morning = ReviewIntervalLabel.text(
            for: interval(calendar, from: (8, 10, 7, 0), to: (8, 10, 7, 30)),
            calendar: calendar
        )
        #expect(morning == "8월 10일 월 07:00–07:30")
        #expect(![afternoon, morning].contains { $0.contains("AM") || $0.contains("PM") })
    }

    @Test("the calendar's time zone decides the date and the clock")
    func timeZone() {
        let seoul = calendar()
        // 15:30 UTC on 08-13 is 00:30 on 08-14 in Seoul.
        let instant = DateInterval(
            start: Date(timeIntervalSince1970: 1_786_635_000),
            duration: 3_600
        )
        var utc = calendar()
        utc.timeZone = TimeZone(identifier: "UTC")!
        #expect(ReviewIntervalLabel.text(for: instant, calendar: utc) == "8월 13일 목 15:30–16:30")
        #expect(ReviewIntervalLabel.text(for: instant, calendar: seoul) == "8월 14일 금 00:30–01:30")
    }
}

@Suite("Reflect presentation")
struct ReflectPresentationTests {
    private let mapper = ReviewPresentationMapper(calendar: ReflectRealityFixture.calendar)

    private func snapshot(
        areaTime: ReviewAreaTime,
        facts: [PlanExecutionReviewFact] = [],
        selection: ReviewPeriodSelection = .currentWeekToDate
    ) throws -> ReviewSnapshot {
        let period = try ReviewPeriodResolver(calendar: ReflectRealityFixture.calendar)
            .resolve(selection, asOf: ReflectRealityFixture.asOf)
        return ReviewSnapshot(
            period: period,
            periodSelection: selection,
            generatedAsOf: ReflectRealityFixture.asOf,
            reviewRevision: ReviewRevision(rawValue: "reflect-presentation-test"),
            basedOnPlanningRevision: PlanningRevision(rawValue: "reflect-presentation-test"),
            commitmentSummaries: [],
            planExecutionFacts: facts,
            unlinkedExecution: [],
            areaTime: areaTime,
            calibrationFacts: [],
            calibrationSuggestions: [],
            diagnostics: []
        )
    }

    /// One counted fact built by hand, for the text of a single row.
    private func presentation(
        of fact: PlanExecutionReviewFact
    ) throws -> ReviewPresentation {
        mapper.map(try snapshot(
            areaTime: ReviewAreaTime(entries: [], countedBlockIDs: [fact.scheduledBlockID]),
            facts: [fact]
        ))
    }

    private func fact(
        outcome: PlanExecutionReviewOutcome,
        planned: (start: Date, minutes: Int),
        observed: (start: Date, end: Date, minutes: Int)? = nil,
        enteredMinutes: Int? = nil,
        startDeviation: Int? = nil,
        endDeviation: Int? = nil
    ) throws -> PlanExecutionReviewFact {
        PlanExecutionReviewFact(
            scheduledBlockID: ReflectShareFixture.id(7_000),
            source: .project(ReflectRealityFixture.projectID),
            displayTitle: "포트폴리오",
            plannedInterval: DateInterval(
                start: planned.start,
                end: planned.start.addingTimeInterval(Double(planned.minutes * 60))
            ),
            plannedDuration: try PlanningDuration(minutes: planned.minutes),
            observedStart: observed?.start,
            observedEnd: observed?.end,
            observedDuration: try (observed?.minutes ?? enteredMinutes).map {
                try PlanningDuration(minutes: $0)
            },
            startDeviation: startDeviation.map { TimeSlack(minutes: $0) },
            endDeviation: endDeviation.map { TimeSlack(minutes: $0) },
            outcome: outcome
        )
    }

    @Test("the period line comes from the snapshot's own interval")
    func periodFromTheSnapshot() throws {
        let current = mapper.map(try snapshot(areaTime: .empty, selection: .currentWeekToDate))
        let last = mapper.map(try snapshot(areaTime: .empty, selection: .lastCompletedWeek))
        // Wednesday 2026-08-19 15:00.
        #expect(current.period == "8월 17일–19일 · 진행 중")
        #expect(last.period == "8월 10일–16일")
        #expect(current.title == "이번 주 현재까지")
        #expect(last.title == "지난주 돌아보기")

        // A week further back names its own days, with no 진행 중 and no claim to be last week.
        let earlier = mapper.map(try snapshot(areaTime: .empty, selection: .completedWeek(weeksBack: 2)))
        #expect(earlier.period == "8월 3일–9일")
        #expect(earlier.title == "8월 3일–9일 돌아보기")
    }

    private func entry(
        _ id: Int,
        _ name: String,
        order: Int,
        planned: Int,
        done: Int,
        archived: Bool = false,
        color: LifeAreaColor? = nil
    ) -> ReviewAreaTime.Entry {
        ReviewAreaTime.Entry(
            area: ReflectShareFixture.area(id, name, order: order, archived: archived, color: color),
            plannedMinutes: planned,
            doneMinutes: done
        )
    }

    private let presets = LifeAreaColor.presets

    /// The card for entries that are already in the stable area order.
    private func areaShare(_ entries: [ReviewAreaTime.Entry]) throws -> ReviewAreaShareViewData {
        mapper.map(try snapshot(areaTime: ReviewAreaTime(entries: entries, countedBlockIDs: []))).areaShare
    }

    @Test("영역별 시간 shows the plan and the done as two bars, with a column of shares for each")
    func areaShareBarsAndColumns() throws {
        let share = try areaShare([
            entry(1, "학업", order: 0, planned: 285, done: 105, color: presets[0]),
            entry(2, "건강", order: 1, planned: 180, done: 0, color: presets[1]),
            entry(3, "쉼", order: 2, planned: 0, done: 0, color: presets[2]),
        ])

        #expect(share.emptyText == nil)
        #expect(share.plan.title == "계획")
        #expect(share.plan.totalText == "7시간 45분")
        #expect(share.plan.segments == [
            ReviewAreaShareViewData.Segment(color: presets[0], minutes: 285),
            ReviewAreaShareViewData.Segment(color: presets[1], minutes: 180),
        ])
        #expect(share.plan.accessibilityLabel == "계획 7시간 45분, 학업 61%, 건강 39%")
        #expect(share.done.title == "한 것")
        #expect(share.done.totalText == "1시간 45분")
        #expect(share.done.segments == [ReviewAreaShareViewData.Segment(color: presets[0], minutes: 105)])
        #expect(share.done.accessibilityLabel == "한 것 1시간 45분, 학업 100%")

        #expect(share.rows.map(\.name) == ["학업", "건강", "쉼"])
        #expect(share.rows.map(\.planPercentText) == ["61%", "39%", "0%"])
        #expect(share.rows.map(\.donePercentText) == ["100%", "0%", "0%"])
        // An area with nothing in either basis is the one muted row.
        #expect(share.rows.map(\.isEmpty) == [false, false, true])
        #expect(share.rows.map(\.accessibilityLabel) == [
            "학업, 계획 61%, 한 것 100%", "건강, 계획 39%, 한 것 0%", "쉼, 계획 0%, 한 것 0%",
        ])
        #expect(share.footnote == "완료는 계획한 길이로 셈 · 보호 일정과 캘린더 일정은 빼고 계산")
    }

    @Test("the order and the colors of the areas do not move with the minutes of the week")
    func areaOrderAndColorsAreStable() throws {
        func week(_ minutes: [Int]) throws -> ReviewAreaShareViewData {
            try areaShare(minutes.enumerated().map {
                entry(
                    10 + $0.offset, "영역 \($0.offset)", order: $0.offset, planned: $0.element,
                    done: $0.element / 2, color: presets[$0.offset]
                )
            })
        }
        let first = try week([300, 30, 120])
        let second = try week([20, 200, 40])

        // Not the biggest first: the second week's biggest is the second area.
        #expect(first.rows.map(\.name) == ["영역 0", "영역 1", "영역 2"])
        #expect(second.rows.map(\.name) == ["영역 0", "영역 1", "영역 2"])
        #expect(first.rows.map(\.color) == Array(presets.prefix(3)))
        #expect(second.rows.map(\.color) == Array(presets.prefix(3)))
        #expect(first.plan.segments.map(\.color) == Array(presets.prefix(3)))
        #expect(second.plan.segments.map(\.color) == Array(presets.prefix(3)))
        #expect(second.plan.segments.map(\.minutes) == [20, 200, 40])
    }

    /// 2026-11-21: an area draws its stored color, so one with none, such as the ninth and tenth that
    /// a V8 store carried over, is neutral. Neighboring neutral parts merge; two areas that share a
    /// color stay two parts.
    @Test("areas with no color share the neutral color, and next to each other they are one part of a bar")
    func areasWithNoColorShareOneColor() throws {
        let planned = [400, 200, 100, 80, 60, 50, 40, 30, 20, 20]
        let done = [200, 100, 50, 40, 0, 25, 20, 15, 10, 0]
        let colors: [LifeAreaColor?] = presets + [nil, nil]
        let share = try areaShare(planned.indices.map {
            entry(1 + $0, "영역 \($0)", order: $0, planned: planned[$0], done: done[$0], color: colors[$0])
        })
        let none: LifeAreaColor? = nil

        // The ninth and tenth areas are one part of the plan bar, and the ninth alone is the last
        // part of the done bar. The fifth has no done time, so it has no part there.
        #expect(share.plan.segments.map(\.color) == presets + [none])
        #expect(share.plan.segments.map(\.minutes) == [400, 200, 100, 80, 60, 50, 40, 30, 40])
        #expect(share.done.segments.map(\.color) == [0, 1, 2, 3, 5, 6, 7].map { presets[$0] } + [none])
        #expect(share.done.segments.map(\.minutes) == [200, 100, 50, 40, 25, 20, 15, 10])
        // Each of them still has its own row, with the same neutral color.
        #expect(share.rows.map(\.name) == (0..<10).map { "영역 \($0)" })
        #expect(share.rows.map(\.color) == presets + [none, none])
        // The label of a bar names every area that has time, merged or not.
        #expect(share.plan.accessibilityLabel.hasSuffix("영역 7 3%, 영역 8 2%, 영역 9 2%"))

        // Two areas of one color are two parts, side by side.
        let shared = try areaShare([
            entry(1, "학업", order: 0, planned: 60, done: 0, color: presets[1]),
            entry(2, "운동", order: 1, planned: 30, done: 0, color: presets[1]),
        ])
        #expect(shared.plan.segments == [
            ReviewAreaShareViewData.Segment(color: presets[1], minutes: 60),
            ReviewAreaShareViewData.Segment(color: presets[1], minutes: 30),
        ])
    }

    @Test("an archived area is neutral, whatever color it keeps, and the active ones keep theirs")
    func archivedAreasAreNeutral() throws {
        let calculator = AreaTimeShareCalculator()
        let active = (0..<3).map {
            ReflectShareFixture.area(1 + $0, "활성 \($0)", order: $0, color: presets[$0])
        }
        // Archived areas come after every active one, by sort order. The first has no time. Both
        // keep a stored color, which Reflect does not draw.
        let hidden = ReflectShareFixture.area(10, "숨은 옛 영역", order: 0, archived: true, color: presets[3])
        let shown = ReflectShareFixture.area(11, "보이는 옛 영역", order: 1, archived: true, color: presets[4])
        let blocks = [
            ReflectShareFixture.block(active[0], minutes: 60, outcome: .completed),
            ReflectShareFixture.block(shown, minutes: 30, outcome: .completed),
        ]
        let areaTime = calculator.areaTime(blocks: blocks, areas: [shown, hidden] + active.reversed())
        let share = mapper.map(try snapshot(areaTime: areaTime)).areaShare
        let none: LifeAreaColor? = nil

        // The active areas draw their own colors, as they do on Plan's timeline. The archived area
        // that shows is neutral, in its row and in its part of the bar, and the hidden one is no row.
        #expect(share.rows.map(\.name) == ["활성 0", "활성 1", "활성 2", "보이는 옛 영역"])
        #expect(share.rows.map(\.color) == Array(presets.prefix(3)) + [none])
        #expect(share.plan.segments.map(\.color) == [presets[0], none])
    }

    @Test("an archived area is a row only while it has time in the week")
    func archivedAreasAreRowsWhileTheyHaveTime() throws {
        let share = try areaShare([
            entry(1, "활성", order: 0, planned: 60, done: 60),
            entry(2, "계획만 있던 옛 영역", order: 0, planned: 30, done: 0, archived: true),
            entry(3, "한 것만 있는 옛 영역", order: 1, planned: 0, done: 10, archived: true),
            entry(4, "빈 옛 영역", order: 2, planned: 0, done: 0, archived: true),
        ])

        #expect(share.rows.map(\.name) == ["활성", "계획만 있던 옛 영역", "한 것만 있는 옛 영역"])
        #expect(share.rows.map(\.isEmpty) == [false, false, false])
    }

    @Test("with nothing planned there is one plain line instead of bars and rows")
    func nothingPlanned() throws {
        let share = try areaShare([entry(1, "쉼", order: 0, planned: 0, done: 0)])

        #expect(share.emptyText == "이 기간에 계획한 시간이 없어요.")
        #expect(share.rows.isEmpty)
        #expect(share.plan.segments.isEmpty)
        #expect(share.done.segments.isEmpty)
        #expect(share.footnote == "완료는 계획한 길이로 셈 · 보호 일정과 캘린더 일정은 빼고 계산")
    }

    @Test("planned time with nothing done leaves an empty done bar that reads 0분")
    func plannedButNothingDone() throws {
        let share = try areaShare([
            entry(1, "학업", order: 0, planned: 120, done: 0),
            entry(2, "쉼", order: 1, planned: 0, done: 0),
        ])

        #expect(share.emptyText == nil)
        #expect(share.plan.totalText == "2시간")
        #expect(share.done.segments.isEmpty)
        #expect(share.done.totalText == "0분")
        #expect(share.done.accessibilityLabel == "한 것 0분")
        #expect(share.rows.map(\.planPercentText) == ["100%", "0%"])
        #expect(share.rows.map(\.donePercentText) == ["0%", "0%"])
    }

    @Test("the shares are the calculator's largest-remainder shares, with no rounding of their own")
    func sharesComeFromTheCalculator() throws {
        let calculator = AreaTimeShareCalculator()
        let areas = (0..<6).map { ReflectShareFixture.area(30 + $0, "영역 \($0)", order: $0) }
        let minutes = [101, 203, 47, 330, 19, 7]
        let outcomes: [PlanExecutionReviewOutcome] = [.completed, .partial, .completed, .unknown, .completed, .partial]
        let blocks = zip(areas, zip(minutes, outcomes)).map { area, value in
            ReflectShareFixture.block(area, minutes: value.0, outcome: value.1, observed: value.0 / 3)
        }
        let areaTime = calculator.areaTime(blocks: blocks, areas: areas)
        let share = mapper.map(try snapshot(areaTime: areaTime)).areaShare

        for (basis, texts) in [
            (AreaTimeBasis.planned, share.rows.map(\.planPercentText)),
            (.done, share.rows.map(\.donePercentText)),
        ] {
            let table = calculator.table(for: areaTime, basis: basis)
            #expect(texts == table.rows.map { "\($0.percent)%" }, "\(basis)")
            #expect(table.rows.map(\.percent).reduce(0, +) == 100)
        }
    }

    /// A color as 0 to 1 components in sRGB.
    private func components(_ color: Color) -> (red: Double, green: Double, blue: Double) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return (Double(red), Double(green), Double(blue))
    }

    private func hex(_ color: Color) -> String {
        let rgb = components(color)
        return String(
            format: "#%02X%02X%02X",
            Int((rgb.red * 255).rounded()), Int((rgb.green * 255).rounded()), Int((rgb.blue * 255).rounded())
        )
    }

    /// The WCAG 2 contrast of two colors, as `MaruneCategoryPaletteTests` computes it.
    private func contrast(_ a: Color, _ b: Color) -> Double {
        func luminance(_ color: Color) -> Double {
            func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            let rgb = components(color)
            return 0.2126 * linear(rgb.red) + 0.7152 * linear(rgb.green) + 0.0722 * linear(rgb.blue)
        }
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    @Test("Reflect fills an area as Plan's timeline does, with an edge only on a color too dark for the card")
    func reflectTakesPlansColors() {
        // The eight presets, in order. Reflect fills with exactly the stored color.
        let timeline = [
            "#1B76E7", "#C74007", "#067D4D", "#AD51A7", "#194F5D", "#9B852B", "#581E83", "#6B1D2A",
        ]
        #expect(MaruneCategoryPalette.presets.map(\.hex) == timeline)
        for preset in MaruneCategoryPalette.presets {
            #expect(hex(MaruneVisualFoundation.areaColor(preset)) == preset.hex)
            #expect(hex(MaruneCategoryPalette.color(preset)) == preset.hex)
        }
        let picked = LifeAreaColor(red: 0x2A, green: 0x9D, blue: 0x8F)
        #expect(hex(MaruneVisualFoundation.areaColor(picked)) == "#2A9D8F")
        // The neutral color is Reflect's own and stays #7A8CC4: Plan's indigo is too dark on the card.
        #expect(hex(MaruneVisualFoundation.otherArea) == "#7A8CC4")
        #expect(hex(MaruneVisualFoundation.areaColor(nil)) == "#7A8CC4")
        #expect(hex(MaruneVisualFoundation.shareTrack) == "#262949")

        // Only teal, violet, and wine have an edge: a lighter shade of the same hue, the edges of
        // 2026-11-20 exactly. The neutral has none.
        let edges = MaruneCategoryPalette.presets.enumerated().compactMap { index, preset in
            MaruneCategoryPalette.edge(for: preset).map { (index, $0.hex) }
        }
        #expect(edges.map(\.0) == [4, 6, 7])
        #expect(edges.map(\.1) == ["#396C7B", "#824CB2", "#9E4C54"])

        // A mark has no text on it, so it wants 3:1 against the card (WCAG 1.4.11): a color has an
        // edge exactly when its fill is under that, and the edge reaches it.
        let card = MaruneVisualFoundation.surface
        #expect(hex(card) == "#141733")
        for preset in MaruneCategoryPalette.presets {
            let fill = MaruneCategoryPalette.color(preset)
            if let edge = MaruneCategoryPalette.edge(for: preset).map(MaruneCategoryPalette.color) {
                #expect(contrast(fill, card) < 3, "\(preset.hex) has an edge it does not need")
                #expect(contrast(edge, card) >= 3, "\(preset.hex) edge: \(contrast(edge, card))")
            } else {
                #expect(contrast(fill, card) >= 3, "\(preset.hex): \(contrast(fill, card))")
            }
        }
        #expect(contrast(MaruneVisualFoundation.otherArea, card) >= 3)
    }

    @Test("the review joins each block with its area and its outcome")
    func reviewJoinsBlocksWithAreas() throws {
        let world = ReflectRealityFixture.mixedWeek()
        let review = try world.review()

        // Counted: the project step, the routine, and the added 일정. Left out: the calendar
        // event and the sleep block. Planned: work 60, health 30 + 90. Done: work 60 for the
        // completed step at its planned length (not the 45 observed), health 10 for the partial.
        let entries = Dictionary(uniqueKeysWithValues: review.areaTime.entries.map { ($0.area.name, $0) })
        #expect(entries["일"]?.plannedMinutes == 60)
        #expect(entries["일"]?.doneMinutes == 60)
        #expect(entries["건강"]?.plannedMinutes == 120)
        #expect(entries["건강"]?.doneMinutes == 10)
        #expect(entries["쉼"]?.plannedMinutes == 0)
        #expect(review.areaTime.countedBlockIDs == [
            world.ids["step"]!, world.ids["routine"]!, world.ids["added"]!,
        ])
        // Every block of the period is a fact, counted in the share or not.
        #expect(review.planExecutionFacts.count == 5)
        #expect(review.planExecutionFacts.contains { $0.scheduledBlockID == world.addedScheduleID })

        // The areas are in their stable order, 일 then 건강 then 쉼, whatever their minutes.
        let share = mapper.map(review).areaShare
        #expect(share.rows.map(\.name) == ["일", "건강", "쉼"])
        #expect(share.rows.map(\.planPercentText) == ["33%", "67%", "0%"])
        #expect(share.rows.map(\.donePercentText) == ["86%", "14%", "0%"])
    }

    @Test("Reflect lists and counts the counted blocks only, while the review keeps every fact")
    func reflectCountsTheCountedBlocks() throws {
        let world = ReflectRealityFixture.mixedWeek()
        let review = try world.review()
        let presentation = mapper.map(review)

        // The domain and the older review screen read every block of the period.
        #expect(review.planExecutionFacts.count == 5)
        #expect(presentation.executionFacts.count == 5)
        #expect(presentation.commitments.count == 5)
        // Reflect reads the blocks of 영역별 시간: the step, the routine, the added 일정.
        #expect(presentation.reflectFacts.map(\.id) == [
            world.ids["step"]!, world.ids["routine"]!, world.ids["added"]!,
        ])
        // Completed: the step. Partial: the routine. Without a record: the added 일정. The
        // calendar event and the sleep block are not in any count.
        #expect(presentation.records.entries.map(\.text) == ["완료 1", "일부 1", "못 함 0", "기록 없음 1"])
        #expect(presentation.records.needsCheck == 0)
        #expect(presentation.records.ongoing == 0)
        #expect(presentation.records.segments.map(\.weight) == [1, 1, 0, 1])
        #expect(!presentation.items.contains { $0.title == "치과" || $0.title == "수면" })
    }

    @Test("항목별 reads the counted blocks: plan, bar, dots, and text from the same facts")
    func itemRows() throws {
        let world = ReflectRealityFixture.mixedWeek()
        let items = mapper.map(try world.review()).items

        #expect(items.map(\.title) == ["독주회", "포트폴리오", "운동"])
        #expect(items.map(\.amountText) == ["계획 1시간 30분", "계획 1시간", "목표 3회"])
        // A project or 할 일: planned minutes by how the blocks ended.
        #expect(items[0].visual == .bar([ReviewRecordSegment(kind: .unknown, weight: 90)]))
        #expect(items[1].visual == .bar([ReviewRecordSegment(kind: .completed, weight: 60)]))
        // A routine: one dot per occurrence.
        #expect(items[2].visual == .dots([.partial]))
        #expect(items[0].figures == "기록 없음 1시간 30분")
        #expect(items[1].figures == "완료 1시간")
        #expect(items[2].figures == "일부 1회")
        #expect(items[0].accessibilityLabel == "독주회, 계획 1시간 30분, 기록 없음 1시간 30분")
    }

    @Test("a project's text gives 완료 at its plan and 일부 at the minutes entered, while the bar stays at the plan")
    func projectFiguresGiveEnteredMinutesForPartial() throws {
        let world = ReflectRealityFixture.projectWeek()
        let item = try #require(mapper.map(try world.review()).items.first)

        #expect(item.title == "포트폴리오")
        #expect(item.amountText == "계획 4시간 30분")
        // 완료 1시간 (planned), 일부 45분 (the minutes entered, not the block's 1시간 of plan),
        // 못 함 30분 and 기록 없음 2시간 (planned).
        #expect(item.figures == "완료 1시간 · 일부 45분 · 못 함 30분 · 기록 없음 2시간")
        // The bar sizes every part by planned minutes, 일부 included.
        #expect(item.visual == .bar([
            ReviewRecordSegment(kind: .completed, weight: 60),
            ReviewRecordSegment(kind: .partial, weight: 60),
            ReviewRecordSegment(kind: .notDone, weight: 30),
            ReviewRecordSegment(kind: .unknown, weight: 120),
        ]))
    }

    @Test("일부 adds up the minutes entered, the same minutes the 한 것 share counts")
    func partialIsTheSumOfTheMinutesEntered() throws {
        let world = ReflectRealityFixture.partialWeek(entered: [45, 20])
        let presentation = mapper.map(try world.review())
        let item = try #require(presentation.items.first)

        // 완료 1시간 at its plan, 일부 45 + 20 = 1시간 5분 entered, 기록 없음 30분 at its plan.
        #expect(item.figures == "완료 1시간 · 일부 1시간 5분 · 기록 없음 30분")
        #expect(item.amountText == "계획 3시간 30분")
        #expect(item.visual == .bar([
            ReviewRecordSegment(kind: .completed, weight: 60),
            ReviewRecordSegment(kind: .partial, weight: 120),
            ReviewRecordSegment(kind: .unknown, weight: 30),
        ]))
        // 완료 and 일부 in the text are the 한 것 of the share: 60 + 65 minutes.
        #expect(presentation.areaShare.done.totalText == "2시간 5분")
        // Each block of the list says its own minutes, and they add up to the text.
        let partial = presentation.reflectFacts.filter { $0.kind == .partial }.map(\.outcome)
        #expect(partial == ["일부 45분", "일부 20분"])
    }

    @Test("일부 with no minutes entered has no number")
    func partialWithoutMinutesHasNoNumber() throws {
        // Nothing entered, and an entered 0: neither gives a number.
        for entered: [Int?] in [[nil], [0], [nil, 0]] {
            let presentation = mapper.map(try ReflectRealityFixture.partialWeek(entered: entered).review())
            let item = try #require(presentation.items.first)
            #expect(item.figures == "완료 1시간 · 일부 · 기록 없음 30분", "entered \(entered)")
            // The bar still draws the part, at its plan.
            #expect(item.visual == .bar([
                ReviewRecordSegment(kind: .completed, weight: 60),
                ReviewRecordSegment(kind: .partial, weight: 60 * entered.count),
                ReviewRecordSegment(kind: .unknown, weight: 30),
            ]))
            #expect(presentation.areaShare.done.totalText == "1시간")
        }
        // One block with minutes and one without: only the minutes that were entered count.
        let mixed = mapper.map(try ReflectRealityFixture.partialWeek(entered: [45, nil]).review())
        #expect(mixed.items.first?.figures == "완료 1시간 · 일부 45분 · 기록 없음 30분")
        #expect(mixed.areaShare.done.totalText == "1시간 45분")
    }

    @Test("기록 확인 필요 and 진행 중 join the text only when there is one")
    func figuresAddTheTwoExtrasOnlyWhenPresent() throws {
        let plain = try #require(mapper.map(try ReflectRealityFixture.projectWeek().review()).items.first)
        #expect(!plain.figures.contains("기록 확인 필요"))
        #expect(!plain.figures.contains("진행 중"))

        let world = ReflectRealityFixture.openEndsWeek()
        let presentation = mapper.map(try world.review())
        let item = try #require(presentation.items.first)
        #expect(item.figures == "완료 1시간 · 기록 확인 필요 1시간 · 진행 중 30분")
        // The bar draws the four results only; the two extras are text.
        #expect(item.visual == .bar([ReviewRecordSegment(kind: .completed, weight: 60)]))
        #expect(presentation.records.needsCheck == 1)
        #expect(presentation.records.ongoing == 1)
    }

    @Test("a routine counts every result in times")
    func routineFiguresCountTimes() throws {
        let world = ReflectRealityFixture.routineWeek()
        let item = try #require(mapper.map(try world.review()).items.first)

        #expect(item.title == "운동")
        #expect(item.amountText == "목표 3회")
        #expect(item.figures == "완료 1회 · 못 함 1회 · 기록 없음 1회")
        #expect(item.visual == .dots([.completed, .notDone, .unknown]))
    }

    @Test("a block moved by a proposal is one row, one count, and one length of plan")
    func movedBlocksAreCountedOnce() throws {
        let world = ReflectRealityFixture.movedWeek()
        let review = try world.review()
        let presentation = mapper.map(review)

        // The review keeps the superseded originals as facts, as it always did.
        #expect(review.planExecutionFacts.count == 4)
        #expect(presentation.executionFacts.count == 4)
        #expect(review.areaTime.countedBlockIDs == [world.ids["projectNew"]!, world.ids["routineNew"]!])
        // Reflect lists each moved block once, at its new time.
        #expect(presentation.reflectFacts.map(\.id) == [world.ids["projectNew"]!, world.ids["routineNew"]!])
        #expect(presentation.reflectFacts.map(\.interval) == [
            "8월 12일 수 10:00–11:00", "8월 14일 금 09:00–09:30",
        ])
        #expect(presentation.records.entries.map(\.text) == ["완료 1", "일부 0", "못 함 0", "기록 없음 1"])
        #expect(presentation.areaShare.plan.totalText == "1시간 30분")
        #expect(presentation.items.map(\.amountText) == ["계획 1시간", "계획 1회"])
        #expect(presentation.items.map(\.figures) == ["기록 없음 1시간", "완료 1회"])
    }

    @Test("a started block without a record is 진행 중 in Reflect, and 영역별 시간 is unchanged")
    func startedBlocksAreInProgress() throws {
        let world = ReflectRealityFixture.inProgressWeek()
        let review = try world.review()
        let presentation = mapper.map(review)

        // 14:00–16:00 with no record at 15:00 has started and not ended: 진행 중. 09:00–10:00 and
        // 14:00–15:00 (it ends exactly now) have ended with no record: 기록 없음. 14:00–15:30 has a
        // record: 완료.
        let outcomes = Dictionary(uniqueKeysWithValues: presentation.reflectFacts.map { ($0.id, $0.outcome) })
        #expect(outcomes[world.ids["started"]!] == "진행 중")
        #expect(outcomes[world.ids["over"]!] == "기록 없음")
        #expect(outcomes[world.ids["endsNow"]!] == "기록 없음")
        #expect(outcomes[world.ids["done"]!] == "완료")
        #expect(outcomes.count == 4)
        #expect(presentation.records.entries.map(\.text) == ["완료 1", "일부 0", "못 함 0", "기록 없음 2"])
        #expect(presentation.records.ongoing == 1)
        let project = try #require(presentation.items.first { $0.title == "포트폴리오" })
        #expect(project.figures == "기록 없음 1시간 · 진행 중 2시간")
        #expect(project.visual == .bar([ReviewRecordSegment(kind: .unknown, weight: 60)]))
        let routine = try #require(presentation.items.first { $0.title == "운동" })
        #expect(routine.figures == "완료 1회 · 기록 없음 1회")
        #expect(routine.visual == .dots([.unknown, .completed]))
        // The planned minutes count them all, as before: 120 + 60 + 60 + 90.
        #expect(presentation.areaShare.plan.totalText == "5시간 30분")
        // The older screen shows the domain's outcome.
        #expect(presentation.executionFacts.filter { $0.kind == .unknown }.count == 3)
    }

    @Test("nothing is in progress in a week that is over")
    func nothingIsInProgressInALastWeek() throws {
        let world = ReflectRealityFixture.mixedWeek()
        let presentation = mapper.map(try world.review())
        #expect(presentation.records.ongoing == 0)
        #expect(!presentation.reflectFacts.contains { $0.kind == .ongoing })
    }

    @Test("an actual time is shown only when an observed interval backs it")
    func actualOnlyWithAnObservedInterval() throws {
        let rows = mapper.map(try ReflectRealityFixture.projectWeek().review()).reflectFacts

        // Now's 완료 stores the planned length with no start or end: it is not a measurement.
        #expect(rows[0].outcome == "완료")
        #expect(rows[0].actual == nil)
        // 일부 carries the minutes that were entered; they are no measured interval either.
        #expect(rows[1].outcome == "일부 45분")
        #expect(rows[1].actual == nil)
        #expect(rows[2].outcome == "못 함")
        #expect(rows[2].actual == nil)
        #expect(rows[3].outcome == "기록 없음")
        #expect(rows[3].actual == nil)
        #expect(!rows.contains { $0.actual?.contains("시간 기록 없음") == true })
        #expect(rows.map(\.deviation) == [nil, nil, nil, nil])

        // A record with a start and an end is a measurement.
        let measured = mapper.map(try ReflectRealityFixture.mixedWeek().review()).reflectFacts
        #expect(measured[0].actual == "실제 45분")
        #expect(measured[0].deviation == "시작 +0분 · 종료 -15분")
    }

    @Test("a row's text is one format for every length, and 일부 carries its minutes")
    func factRowText() throws {
        let start = ReflectRealityFixture.date(day: 13, hour: 9)
        let late = try presentation(of: fact(
            outcome: .completed,
            planned: (start, 60),
            observed: (start.addingTimeInterval(600), start.addingTimeInterval(9_600), 150),
            startDeviation: 10,
            endDeviation: 90
        )).reflectFacts[0]
        #expect(late.outcome == "완료")
        #expect(late.actual == "실제 2시간 30분")
        #expect(late.deviation == "시작 +10분 · 종료 +1시간 30분")
        #expect(late.interval == "8월 13일 목 09:00–10:00")

        let partial = try presentation(of: fact(
            outcome: .partial, planned: (start, 120), enteredMinutes: 75
        )).reflectFacts[0]
        #expect(partial.outcome == "일부 1시간 15분")
        #expect(partial.actual == nil)

        let bare = try presentation(of: fact(
            outcome: .partial, planned: (start, 120)
        )).reflectFacts[0]
        #expect(bare.outcome == "일부")
    }

    @Test("the names the review shows are the decided ones")
    func decidedNames() throws {
        let world = ReflectRealityFixture.mixedWeek()
        let presentation = mapper.map(try world.review())

        #expect(Set(presentation.executionFacts.map(\.outcome)) == ["완료", "일부 10분", "기록 없음"])
        #expect(ReviewRecordKind.notDone.label == "못 함")
        #expect(ReviewRecordKind.conflicting.label == "기록 확인 필요")
        let retired = ["일부 진행", "하지 못함", "결과 미확인", "기록 충돌", "미확인", "시간 기록 없음"]
        var strings: [String] = []
        for commitment in presentation.commitments {
            strings += commitment.coverage
            strings.append(commitment.status)
        }
        for fact in presentation.executionFacts + presentation.reflectFacts {
            strings.append(fact.outcome)
            if let actual = fact.actual { strings.append(actual) }
        }
        #expect(strings.allSatisfy { text in !retired.contains { text.contains($0) } })
    }
}

/// Draws the bar of the share of time and reads its pixels: the edge of a dark color is a drawing, so
/// only a render shows that it sits inside the part and has the width and color it should.
@MainActor
@Suite("Reflect area bar drawing")
struct ReflectAreaBarDrawingTests {
    private typealias Render = (data: [UInt8], width: Int)

    /// Nine equal parts of 38pt and eight gaps of 2pt, so every part starts on a whole point and, at
    /// scale 3, on a whole pixel. Part `i` is preset `i`, and the ninth is the neutral color.
    private let barWidth: CGFloat = 358
    private let scale: CGFloat = 3
    private let partStep: CGFloat = 40

    private func render() throws -> Render {
        let colors: [LifeAreaColor?] = LifeAreaColor.presets + [nil]
        let segments = colors.map { ReviewAreaShareViewData.Segment(color: $0, minutes: 60) }
        let renderer = ImageRenderer(content: ReflectAreaBar(segments: segments).frame(width: barWidth))
        renderer.scale = scale
        let image = try #require(renderer.cgImage)
        #expect(image.width == Int(barWidth * scale))
        #expect(image.height == Int(14 * scale))
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(
            data: &data, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (data, image.width)
    }

    /// Red, green, blue, and alpha at `offset` points from the left end of `part`, on the middle row.
    private func pixel(_ bar: Render, part: Int, offset: CGFloat) -> [Int] {
        let column = Int((CGFloat(part) * partStep + offset) * scale)
        let start = (Int(7 * scale) * bar.width + column) * 4
        return bar.data[start..<start + 4].map(Int.init)
    }

    private func bytes(_ color: Color) -> [Int] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue].map { Int(($0 * 255).rounded()) } + [255]
    }

    /// Expects the pixel to be `expected` in every channel, give or take 2 for color management.
    private func expectPixel(
        _ bar: Render, part: Int, offset: CGFloat, is expected: [Int], _ what: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let actual = pixel(bar, part: part, offset: offset)
        let isClose = zip(actual, expected).allSatisfy { abs($0 - $1) <= 2 }
        #expect(isClose, "\(what): \(actual), expected \(expected)", sourceLocation: sourceLocation)
    }

    @Test("the edge of a dark color is drawn inside its part, 1pt wide, and the other colors have none")
    func edgeIsDrawnInsideThePart() throws {
        let bar = try render()

        // Slot 7, wine: a pixel just inside the left end is the lighter #9E4C54, the center is the
        // fill #6B1D2A, and 1.5pt in is the fill again, so the edge is 1pt wide.
        expectPixel(bar, part: 7, offset: 0.5, is: [0x9E, 0x4C, 0x54, 255], "slot 7 just inside its end")
        expectPixel(bar, part: 7, offset: 19, is: [0x6B, 0x1D, 0x2A, 255], "slot 7 center")
        expectPixel(bar, part: 7, offset: 1.5, is: [0x6B, 0x1D, 0x2A, 255], "slot 7 1.5pt in")
        // The edge does not spill into the gap before the part.
        #expect(pixel(bar, part: 7, offset: -1)[3] == 0, "the gap before slot 7 is drawn on")

        // Slot 0, blue, has no edge: just inside its end is the fill.
        expectPixel(bar, part: 0, offset: 0.5, is: [0x1B, 0x76, 0xE7, 255], "slot 0 just inside its end")
        expectPixel(bar, part: 0, offset: 19, is: [0x1B, 0x76, 0xE7, 255], "slot 0 center")

        // Every part: the fill at its center, and just inside its end the color's edge, or the fill
        // again where the color has none. The ninth part is the neutral color.
        let colors: [LifeAreaColor?] = LifeAreaColor.presets + [nil]
        for (part, color) in colors.enumerated() {
            let fill = bytes(MaruneVisualFoundation.areaColor(color))
            let edge = color.flatMap(MaruneCategoryPalette.edge(for:)).map { bytes(MaruneCategoryPalette.color($0)) }
                ?? fill
            expectPixel(bar, part: part, offset: 19, is: fill, "part \(part) center")
            expectPixel(bar, part: part, offset: 0.5, is: edge, "part \(part) just inside its end")
        }
    }
}

/// A week of the kinds of blocks Reflect meets, as the store hands them over.
enum ReflectRealityFixture {
    struct World {
        let reality: Phase7FReviewReality
        let ids: [String: UUID]
        var selection: ReviewPeriodSelection = .lastCompletedWeek

        var addedScheduleID: UUID { ids["added"]! }

        func review() throws -> ReviewSnapshot {
            try ReviewSnapshotBuilder().build(
                reality: reality,
                selection: selection,
                period: selection == .lastCompletedWeek
                    ? ReflectRealityFixture.lastWeek : ReflectRealityFixture.currentWeek,
                asOf: ReflectRealityFixture.asOf
            )
        }
    }

    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "ko_KR")
        value.timeZone = TimeZone(identifier: "Asia/Seoul")!
        value.firstWeekday = 2
        value.minimumDaysInFirstWeek = 4
        return value
    }

    static func date(day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: 2026, month: 8, day: day, hour: hour
        ))!
    }

    /// Wednesday 2026-08-19 15:00. The last completed week is 08-10 through 08-16, and the
    /// current week so far is 08-17 until now.
    static var asOf: Date { date(day: 19, hour: 15) }
    static var lastWeek: DateInterval { DateInterval(start: date(day: 10), end: date(day: 17)) }
    static var currentWeek: DateInterval { DateInterval(start: date(day: 17), end: asOf) }

    static let projectID = ReflectShareFixture.id(900)
    static let stepID = ReflectShareFixture.id(901)
    static let routineID = ReflectShareFixture.id(902)
    static let addedWorkItemID = ReflectShareFixture.id(903)

    static func block(
        _ ordinal: Int,
        kind: ScheduledBlockKind,
        approval: ScheduleApprovalSource,
        planState: ScheduledPlanState = .planned,
        day: Int,
        hour: Int = 10,
        minutes: Int,
        projectID: UUID? = nil,
        stepID: UUID? = nil,
        routineID: UUID? = nil
    ) -> PlanningSnapshotScheduledBlock {
        let start = date(day: day, hour: hour)
        return PlanningSnapshotScheduledBlock(
            id: ReflectShareFixture.id(1_000 + ordinal), kind: kind, planState: planState,
            constraint: .flexible, timeSemantics: .absolute, availability: .busy,
            approvalSource: approval, plannedStart: start,
            plannedEnd: start.addingTimeInterval(Double(minutes * 60)),
            estimatedMinutes: minutes, timeZoneIdentifier: calendar.timeZone.identifier,
            isAllDay: false, allDayStartDateKey: nil, allDayEndDateKey: nil, deadline: nil,
            earliestStart: nil, latestEnd: nil, isUserLocked: false, blocksPlanning: true,
            lifeAreaID: nil, activityCategoryID: nil,
            projectID: projectID, projectStepID: stepID, routineID: routineID
        )
    }

    /// A record with a start and an end, as a timer or a typed-in span would leave.
    static func execution(
        _ ordinal: Int,
        block: PlanningSnapshotScheduledBlock,
        state: ExecutionState,
        minutes: Int
    ) -> PlanningSnapshotExecution {
        PlanningSnapshotExecution(
            id: ReflectShareFixture.id(2_000 + ordinal), scheduledBlockID: block.id, state: state,
            source: .manualDuration, routineID: block.routineID, projectStepID: block.projectStepID,
            plannedStart: block.plannedStart, actualStart: block.plannedStart,
            actualEnd: block.plannedStart.addingTimeInterval(Double(minutes * 60)),
            actualDurationSeconds: minutes * 60, isFinalized: true, hasActiveSession: false
        )
    }

    /// A record as Now writes 완료: the planned length as the time, with no start and no end.
    static func nowRecord(
        _ ordinal: Int,
        block: PlanningSnapshotScheduledBlock
    ) -> PlanningSnapshotExecution {
        let seconds = Int(block.plannedEnd.timeIntervalSince(block.plannedStart))
        return PlanningSnapshotExecution(
            id: ReflectShareFixture.id(2_000 + ordinal), scheduledBlockID: block.id,
            state: .completed, source: .plannedPercentageEstimate,
            routineID: block.routineID, projectStepID: block.projectStepID,
            plannedStart: block.plannedStart, actualStart: nil, actualEnd: nil,
            actualDurationSeconds: seconds, isFinalized: true, hasActiveSession: false
        )
    }

    /// A record of minutes that were typed in, with no start and no end. 못 함 is 0 minutes. A
    /// record with no minutes at all has no duration.
    static func enteredRecord(
        _ ordinal: Int,
        block: PlanningSnapshotScheduledBlock,
        state: ExecutionState,
        minutes: Int?
    ) -> PlanningSnapshotExecution {
        PlanningSnapshotExecution(
            id: ReflectShareFixture.id(2_000 + ordinal), scheduledBlockID: block.id, state: state,
            source: .manualDuration, routineID: block.routineID, projectStepID: block.projectStepID,
            plannedStart: block.plannedStart, actualStart: nil, actualEnd: nil,
            actualDurationSeconds: minutes.map { $0 * 60 }, isFinalized: true, hasActiveSession: false
        )
    }

    /// A timer that is still running.
    static func openTimer(
        _ ordinal: Int,
        block: PlanningSnapshotScheduledBlock
    ) -> PlanningSnapshotExecution {
        PlanningSnapshotExecution(
            id: ReflectShareFixture.id(2_000 + ordinal), scheduledBlockID: block.id,
            state: .inProgress, source: .exactTimer,
            routineID: block.routineID, projectStepID: block.projectStepID,
            plannedStart: block.plannedStart, actualStart: block.plannedStart, actualEnd: nil,
            actualDurationSeconds: nil, isFinalized: false, hasActiveSession: true,
            sessions: [PlanningSnapshotExecutionSession(
                id: ReflectShareFixture.id(3_000 + ordinal), startedAt: block.plannedStart,
                endedAt: nil, durationSeconds: 0, source: .exactTimer
            )]
        )
    }

    private static let work = ReflectShareFixture.area(1, "일", order: 0)
    private static let health = ReflectShareFixture.area(2, "건강", order: 1)
    private static let rest = ReflectShareFixture.area(3, "쉼", order: 2)

    private static var routineMetadata: ReviewSourceMetadata {
        ReviewSourceMetadata(
            source: .routine(routineID), displayTitle: "운동",
            createdAt: date(day: 1), updatedAt: date(day: 1), lifecycle: .eligible,
            currentDuration: try? PlanningDuration(minutes: 30), routineTargetOccurrences: 3
        )
    }

    private static func world(
        _ named: [(String, PlanningSnapshotScheduledBlock)],
        executions: [PlanningSnapshotExecution] = [],
        titles: [String: String],
        areaOf: [String: ReviewLifeAreaMetadata],
        sources: [ReviewSourceMetadata] = [],
        selection: ReviewPeriodSelection = .lastCompletedWeek
    ) -> World {
        let blocks = named.map(\.1)
        return World(
            reality: reality(
                period: selection == .lastCompletedWeek ? lastWeek : currentWeek,
                blocks: blocks,
                executions: executions,
                titles: Dictionary(uniqueKeysWithValues: named.map { ($0.1.id, titles[$0.0] ?? $0.0) }),
                areas: [work, health, rest],
                areaIDs: Dictionary(uniqueKeysWithValues: named.compactMap { name, block in
                    areaOf[name].map { (block.id, $0.id) }
                }),
                sources: sources
            ),
            ids: Dictionary(uniqueKeysWithValues: named.map { ($0.0, $0.1.id) }),
            selection: selection
        )
    }

    /// Five blocks: a project step done (60 planned, 45 observed), a routine occurrence done
    /// in part (30 planned, 10 entered), a 일정 added directly with no record (90), an imported
    /// calendar event (120), and a sleep block (480). The last two belong to no area.
    static func mixedWeek() -> World {
        let step = block(1, kind: .projectStepWork, approval: .planningProposal, day: 10,
                         minutes: 60, projectID: projectID, stepID: stepID)
        let routine = block(2, kind: .routineOccurrence, approval: .planningProposal, day: 11,
                            minutes: 30, routineID: routineID)
        let added = block(3, kind: .projectStepWork, approval: .directUser, day: 12,
                          minutes: 90, stepID: addedWorkItemID)
        let calendarEvent = block(4, kind: .appleFixed, approval: .calendarImport, day: 13, minutes: 120)
        let sleep = block(5, kind: .sleep, approval: .directUser, day: 14, minutes: 480)
        return world(
            [("step", step), ("routine", routine), ("added", added),
             ("calendarEvent", calendarEvent), ("sleep", sleep)],
            executions: [
                execution(1, block: step, state: .completed, minutes: 45),
                execution(2, block: routine, state: .partial, minutes: 10),
            ],
            titles: ["step": "포트폴리오", "routine": "운동", "added": "독주회",
                     "calendarEvent": "치과", "sleep": "수면"],
            // The calendar event and the sleep block carry no area at all.
            areaOf: ["step": work, "routine": health, "added": health],
            sources: [routineMetadata]
        )
    }

    /// One project step in four blocks: 완료 (60, as Now writes it), 일부 (60 planned, 45
    /// entered), 못 함 (30), and no record (120).
    static func projectWeek() -> World {
        func step(_ ordinal: Int, day: Int, minutes: Int) -> PlanningSnapshotScheduledBlock {
            block(ordinal, kind: .projectStepWork, approval: .planningProposal, day: day,
                  minutes: minutes, projectID: projectID, stepID: stepID)
        }
        let done = step(1, day: 10, minutes: 60)
        let partial = step(2, day: 11, minutes: 60)
        let notDone = step(3, day: 12, minutes: 30)
        let unknown = step(4, day: 13, minutes: 120)
        return world(
            [("done", done), ("partial", partial), ("notDone", notDone), ("unknown", unknown)],
            executions: [
                nowRecord(1, block: done),
                enteredRecord(2, block: partial, state: .partial, minutes: 45),
                enteredRecord(3, block: notDone, state: .notDone, minutes: 0),
            ],
            titles: ["done": "포트폴리오", "partial": "포트폴리오", "notDone": "포트폴리오",
                     "unknown": "포트폴리오"],
            areaOf: ["done": work, "partial": work, "notDone": work, "unknown": work]
        )
    }

    /// One project step: 완료 (60, as Now writes it), a 일부 block of 60 planned minutes for each
    /// entry of `entered` (the minutes typed in, or none), and a block with no record (30).
    static func partialWeek(entered: [Int?]) -> World {
        func step(_ ordinal: Int, day: Int, minutes: Int) -> PlanningSnapshotScheduledBlock {
            block(ordinal, kind: .projectStepWork, approval: .planningProposal, day: day,
                  minutes: minutes, projectID: projectID, stepID: stepID)
        }
        let done = step(1, day: 10, minutes: 60)
        let partials = entered.indices.map { step(10 + $0, day: 11 + $0, minutes: 60) }
        let unknown = step(2, day: 16, minutes: 30)
        var named: [(String, PlanningSnapshotScheduledBlock)] = [("done", done)]
        named += partials.indices.map { ("partial\($0)", partials[$0]) }
        named.append(("unknown", unknown))
        var executions = [nowRecord(1, block: done)]
        for index in partials.indices {
            executions.append(enteredRecord(
                10 + index, block: partials[index], state: .partial, minutes: entered[index]
            ))
        }
        return world(
            named,
            executions: executions,
            titles: Dictionary(uniqueKeysWithValues: named.map { ($0.0, "포트폴리오") }),
            areaOf: Dictionary(uniqueKeysWithValues: named.map { ($0.0, work) })
        )
    }

    /// One project step: 완료 (60), a block whose records disagree (60), and a timer that is
    /// still running (30).
    static func openEndsWeek() -> World {
        func step(_ ordinal: Int, day: Int, minutes: Int) -> PlanningSnapshotScheduledBlock {
            block(ordinal, kind: .projectStepWork, approval: .planningProposal, day: day,
                  minutes: minutes, projectID: projectID, stepID: stepID)
        }
        let done = step(1, day: 10, minutes: 60)
        let disagreeing = step(2, day: 11, minutes: 60)
        let running = step(3, day: 12, minutes: 30)
        return world(
            [("done", done), ("disagreeing", disagreeing), ("running", running)],
            executions: [
                nowRecord(1, block: done),
                enteredRecord(2, block: disagreeing, state: .completed, minutes: 60),
                enteredRecord(3, block: disagreeing, state: .notDone, minutes: 0),
                openTimer(4, block: running),
            ],
            titles: ["done": "포트폴리오", "disagreeing": "포트폴리오", "running": "포트폴리오"],
            areaOf: ["done": work, "disagreeing": work, "running": work]
        )
    }

    /// A routine with a target of 3 and three occurrences: 완료, 못 함, and no record.
    static func routineWeek() -> World {
        func occurrence(_ ordinal: Int, day: Int) -> PlanningSnapshotScheduledBlock {
            block(ordinal, kind: .routineOccurrence, approval: .planningProposal, day: day,
                  hour: 8, minutes: 30, routineID: routineID)
        }
        let done = occurrence(1, day: 10)
        let notDone = occurrence(2, day: 11)
        let unknown = occurrence(3, day: 12)
        return world(
            [("done", done), ("notDone", notDone), ("unknown", unknown)],
            executions: [
                nowRecord(1, block: done),
                enteredRecord(2, block: notDone, state: .notDone, minutes: 0),
            ],
            titles: ["done": "운동", "notDone": "운동", "unknown": "운동"],
            areaOf: ["done": health, "notDone": health, "unknown": health],
            sources: [routineMetadata]
        )
    }

    /// Two plans moved to another time, as a proposal leaves them: each original is superseded
    /// and a planned successor stands in its place. The routine's successor is done.
    static func movedWeek() -> World {
        let projectOld = block(1, kind: .projectStepWork, approval: .planningProposal,
                               planState: .superseded, day: 11, minutes: 60,
                               projectID: projectID, stepID: stepID)
        let projectNew = block(2, kind: .projectStepWork, approval: .planningProposal,
                               day: 12, minutes: 60, projectID: projectID, stepID: stepID)
        let routineOld = block(3, kind: .routineOccurrence, approval: .planningProposal,
                               planState: .superseded, day: 13, hour: 8, minutes: 30,
                               routineID: routineID)
        let routineNew = block(4, kind: .routineOccurrence, approval: .planningProposal,
                               day: 14, hour: 9, minutes: 30, routineID: routineID)
        return world(
            [("projectOld", projectOld), ("projectNew", projectNew),
             ("routineOld", routineOld), ("routineNew", routineNew)],
            executions: [nowRecord(1, block: routineNew)],
            titles: ["projectOld": "포트폴리오", "projectNew": "포트폴리오",
                     "routineOld": "운동", "routineNew": "운동"],
            areaOf: ["projectOld": work, "projectNew": work, "routineOld": health, "routineNew": health]
        )
    }

    /// Wednesday 15:00, this week so far. A project: 14:00–16:00 with no record has started and
    /// not ended, and 09:00–10:00 with no record is over. A routine: 14:00–15:00 with no record
    /// ends exactly now, and 14:00–15:30 is done.
    static func inProgressWeek() -> World {
        let started = block(1, kind: .projectStepWork, approval: .planningProposal, day: 19,
                            hour: 14, minutes: 120, projectID: projectID, stepID: stepID)
        let over = block(2, kind: .projectStepWork, approval: .planningProposal, day: 19,
                         hour: 9, minutes: 60, projectID: projectID, stepID: stepID)
        let endsNow = block(3, kind: .routineOccurrence, approval: .planningProposal, day: 19,
                            hour: 14, minutes: 60, routineID: routineID)
        let done = block(4, kind: .routineOccurrence, approval: .planningProposal, day: 19,
                         hour: 14, minutes: 90, routineID: routineID)
        return world(
            [("started", started), ("over", over), ("endsNow", endsNow), ("done", done)],
            executions: [nowRecord(1, block: done)],
            titles: ["started": "포트폴리오", "over": "포트폴리오", "endsNow": "운동", "done": "운동"],
            areaOf: ["started": work, "over": work, "endsNow": health, "done": health],
            selection: .currentWeekToDate
        )
    }

    static func reality(
        period: DateInterval,
        blocks: [PlanningSnapshotScheduledBlock],
        executions: [PlanningSnapshotExecution],
        titles: [UUID: String],
        areas: [ReviewLifeAreaMetadata],
        areaIDs: [UUID: UUID],
        sources: [ReviewSourceMetadata]
    ) -> Phase7FReviewReality {
        let planningHorizon = DateInterval(start: date(day: 19), end: date(day: 26))
        let revision = PlanningRevision(rawValue: "reflect-test-revision")
        let scope = try! PlanningRevisionScope(
            referenceNow: asOf, horizon: planningHorizon, evidenceStart: period.start,
            entityLimit: 10_000, confirmedIntents: []
        )
        func snapshot(_ horizon: DateInterval, _ blocks: [PlanningSnapshotScheduledBlock],
                      _ executions: [PlanningSnapshotExecution]) -> PlanningSnapshot {
            PlanningSnapshot(
                capturedAt: asOf, horizon: horizon, revision: revision,
                projects: [], projectSteps: [], routines: [], scheduledBlocks: blocks,
                executions: executions, externalEvents: [], intentInputs: []
            )
        }
        return Phase7FReviewReality(
            periodSnapshot: snapshot(period, blocks, executions),
            calibrationSnapshot: snapshot(
                DateInterval(start: date(day: 1), end: asOf), blocks, executions
            ),
            planningSnapshot: snapshot(planningHorizon, [], []),
            planningRevisionScope: scope,
            persistedIntents: [],
            sources: sources,
            titlesByBlockID: titles,
            lifeAreas: areas,
            lifeAreaIDsByBlockID: areaIDs
        )
    }
}
