import Foundation
import Testing
@testable import Marune

/// Dates and calendars for the period unit suites.
private enum PeriodUnitFixture {
    /// Asia/Seoul, a week that starts on Monday.
    static var calendar: Calendar { ReflectRealityFixture.calendar }

    static var utc: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "UTC")!
        return value
    }

    static var newYork: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "ko_KR")
        value.timeZone = TimeZone(identifier: "America/New_York")!
        return value
    }

    static func date(
        _ year: Int, _ month: Int, _ day: Int,
        _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0,
        in calendar: Calendar = PeriodUnitFixture.calendar
    ) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: year, month: month, day: day, hour: hour, minute: minute, second: second
        ))!
    }
}

@Suite("Reflect period units: boundaries")
struct ReflectPeriodUnitBoundaryTests {
    private let calendar = PeriodUnitFixture.calendar

    private func d(
        _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0
    ) -> Date {
        PeriodUnitFixture.date(year, month, day, hour, minute, second)
    }

    private func resolver(_ calendar: Calendar? = nil) -> ReviewPeriodResolver {
        ReviewPeriodResolver(calendar: calendar ?? self.calendar)
    }

    private func resolve(
        _ unit: ReviewPeriodUnit,
        back: Int,
        asOf: Date,
        in calendar: Calendar? = nil
    ) throws -> DateInterval {
        try resolver(calendar).resolve(ReviewPeriodSelection(unit: unit, periodsBack: back), asOf: asOf)
    }

    @Test("a month, a quarter, a half, and a year are calendar periods from midnight to midnight, and a week stays a Monday week")
    func periodsHoldingADate() {
        // Wednesday 2026-11-18 10:00.
        let date = d(2026, 11, 18, 10)
        let seoul = resolver()
        #expect(seoul.interval(of: .week, containing: date)
            == DateInterval(start: d(2026, 11, 16), end: d(2026, 11, 23)))
        #expect(seoul.interval(of: .month, containing: date)
            == DateInterval(start: d(2026, 11, 1), end: d(2026, 12, 1)))
        #expect(seoul.interval(of: .quarter, containing: date)
            == DateInterval(start: d(2026, 10, 1), end: d(2027, 1, 1)))
        #expect(seoul.interval(of: .half, containing: date)
            == DateInterval(start: d(2026, 7, 1), end: d(2027, 1, 1)))
        #expect(seoul.interval(of: .year, containing: date)
            == DateInterval(start: d(2026, 1, 1), end: d(2027, 1, 1)))
    }

    @Test("every month belongs to the quarter and the half it should")
    func monthsBelongToTheirQuarterAndHalf() {
        let quarterStart = [1, 1, 1, 4, 4, 4, 7, 7, 7, 10, 10, 10]
        let halfStart = [1, 1, 1, 1, 1, 1, 7, 7, 7, 7, 7, 7]
        for month in 1...12 {
            // The first instant of the month and the last second of it.
            let nextMonth = month == 12 ? d(2027, 1, 1) : d(2026, month + 1, 1)
            let lastSecond = calendar.date(byAdding: .second, value: -1, to: nextMonth)!
            for date in [d(2026, month, 1), lastSecond] {
                #expect(resolver().interval(of: .quarter, containing: date).start
                    == d(2026, quarterStart[month - 1], 1), "quarter of month \(month)")
                #expect(resolver().interval(of: .half, containing: date).start
                    == d(2026, halfStart[month - 1], 1), "half of month \(month)")
                #expect(resolver().interval(of: .month, containing: date).start
                    == d(2026, month, 1), "month \(month)")
            }
        }
    }

    @Test("the last second of a period belongs to it and the next instant to the next one")
    func edges() {
        let seoul = resolver()
        #expect(seoul.interval(of: .half, containing: d(2026, 6, 30, 23, 59, 59)).start == d(2026, 1, 1))
        #expect(seoul.interval(of: .half, containing: d(2026, 7, 1)).start == d(2026, 7, 1))
        #expect(seoul.interval(of: .quarter, containing: d(2026, 12, 31, 23, 59, 59))
            == DateInterval(start: d(2026, 10, 1), end: d(2027, 1, 1)))
        #expect(seoul.interval(of: .year, containing: d(2026, 12, 31, 23, 59, 59)).end == d(2027, 1, 1))
        #expect(seoul.interval(of: .year, containing: d(2027, 1, 1)).start == d(2027, 1, 1))
        #expect(seoul.interval(of: .month, containing: d(2026, 2, 28, 23, 59, 59)).end == d(2026, 3, 1))
    }

    @Test("February has 28 days in 2026 and 29 in 2028, and the year follows")
    func februaryAndLeapYears() {
        let seoul = resolver()
        #expect(seoul.interval(of: .month, containing: d(2026, 2, 10)).duration == 28 * 86_400)
        #expect(seoul.interval(of: .month, containing: d(2028, 2, 10)).duration == 29 * 86_400)
        #expect(seoul.interval(of: .year, containing: d(2026, 5, 1)).duration == 365 * 86_400)
        #expect(seoul.interval(of: .year, containing: d(2028, 5, 1)).duration == 366 * 86_400)
    }

    @Test("completed periods of every unit are contiguous, start at midnight, and have the right length")
    func completedPeriodsAreContiguous() throws {
        let asOf = d(2026, 11, 15, 21)
        let days: [ReviewPeriodUnit: ClosedRange<Int>] = [
            .week: 7...7, .month: 28...31, .quarter: 89...92, .half: 181...184, .year: 365...366,
        ]
        for unit in ReviewPeriodUnit.allCases {
            var following = try resolve(unit, back: 1, asOf: asOf)
            #expect(following.end == resolver().interval(of: unit, containing: asOf).start,
                    "\(unit): the last completed period ends where the current one starts")
            for back in 2...min(120, unit.farthest) {
                let period = try resolve(unit, back: back, asOf: asOf)
                #expect(period.end == following.start, "\(unit) \(back) back")
                #expect(calendar.startOfDay(for: period.start) == period.start, "\(unit) \(back) back starts at midnight")
                let length = calendar.dateComponents([.day], from: period.start, to: period.end).day ?? 0
                #expect(days[unit]!.contains(length), "\(unit) \(back) back is \(length) days")
                following = period
            }
        }
    }

    @Test("the last completed period is the whole one before the current period")
    func lastCompleted() throws {
        let asOf = d(2026, 11, 18, 10)
        #expect(try resolve(.month, back: 1, asOf: asOf)
            == DateInterval(start: d(2026, 10, 1), end: d(2026, 11, 1)))
        #expect(try resolve(.quarter, back: 1, asOf: asOf)
            == DateInterval(start: d(2026, 7, 1), end: d(2026, 10, 1)))
        #expect(try resolve(.half, back: 1, asOf: asOf)
            == DateInterval(start: d(2026, 1, 1), end: d(2026, 7, 1)))
        #expect(try resolve(.year, back: 1, asOf: asOf)
            == DateInterval(start: d(2025, 1, 1), end: d(2026, 1, 1)))
        #expect(try resolve(.month, back: 3, asOf: asOf)
            == DateInterval(start: d(2026, 8, 1), end: d(2026, 9, 1)))

        // Across the new year: Thursday 2027-01-07.
        let january = d(2027, 1, 7, 9)
        #expect(try resolve(.month, back: 1, asOf: january)
            == DateInterval(start: d(2026, 12, 1), end: d(2027, 1, 1)))
        #expect(try resolve(.quarter, back: 1, asOf: january)
            == DateInterval(start: d(2026, 10, 1), end: d(2027, 1, 1)))
        #expect(try resolve(.half, back: 1, asOf: january)
            == DateInterval(start: d(2026, 7, 1), end: d(2027, 1, 1)))
        #expect(try resolve(.year, back: 1, asOf: january)
            == DateInterval(start: d(2026, 1, 1), end: d(2027, 1, 1)))
        #expect(try resolve(.month, back: 4, asOf: january)
            == DateInterval(start: d(2026, 9, 1), end: d(2026, 10, 1)))
    }

    @Test("the current period of every unit runs from its start to asOf")
    func currentPeriodIsClipped() throws {
        let asOf = d(2026, 11, 18, 10)
        let starts: [ReviewPeriodUnit: Date] = [
            .week: d(2026, 11, 16), .month: d(2026, 11, 1), .quarter: d(2026, 10, 1),
            .half: d(2026, 7, 1), .year: d(2026, 1, 1),
        ]
        for unit in ReviewPeriodUnit.allCases {
            #expect(try resolve(unit, back: 0, asOf: asOf) == DateInterval(start: starts[unit]!, end: asOf), "\(unit)")
        }
        // One second into a period it is a period of one second.
        let oneSecondInto: [ReviewPeriodUnit: Date] = [
            .week: d(2026, 11, 16, 0, 0, 1), .month: d(2026, 11, 1, 0, 0, 1),
            .quarter: d(2026, 10, 1, 0, 0, 1), .half: d(2026, 7, 1, 0, 0, 1),
            .year: d(2026, 1, 1, 0, 0, 1),
        ]
        for unit in ReviewPeriodUnit.allCases {
            let instant = oneSecondInto[unit]!
            #expect(try resolve(unit, back: 0, asOf: instant)
                == DateInterval(start: starts[unit]!, end: instant), "\(unit) one second in")
        }
    }

    @Test("a period that has not started, is not before the current one, or is out of range, is refused")
    func refusedSelections() throws {
        let asOf = d(2026, 11, 18, 10)
        for unit in ReviewPeriodUnit.allCases {
            #expect(throws: PlanningError.self) { try resolve(unit, back: -1, asOf: asOf) }
            #expect(throws: PlanningError.self) { try resolve(unit, back: unit.farthest + 1, asOf: asOf) }
            #expect(throws: PlanningError.self) { try resolve(unit, back: Int.max, asOf: asOf) }
            // The farthest one still resolves, and ends where the one after it starts.
            let farthest = try resolve(unit, back: unit.farthest, asOf: asOf)
            let nearer = try resolve(unit, back: unit.farthest - 1, asOf: asOf)
            #expect(farthest.end == nearer.start, "\(unit)")
        }
        // At the first instant of a period the current period has not started yet.
        let firstInstants: [(ReviewPeriodUnit, Date)] = [
            (.week, d(2026, 11, 16)), (.month, d(2026, 11, 1)), (.quarter, d(2026, 10, 1)),
            (.half, d(2026, 7, 1)), (.year, d(2026, 1, 1)),
        ]
        for (unit, instant) in firstInstants {
            #expect(throws: PlanningError.self) { try resolve(unit, back: 0, asOf: instant) }
        }
    }

    @Test("the injected time zone decides which period an instant is in")
    func timeZoneDecides() {
        let utc = PeriodUnitFixture.utc
        let seoul = resolver()
        let inUTC = resolver(utc)
        // 2026-07-31 15:30 UTC is 2026-08-01 00:30 in Seoul.
        let month = PeriodUnitFixture.date(2026, 7, 31, 15, 30, in: utc)
        #expect(seoul.interval(of: .month, containing: month).start == d(2026, 8, 1))
        #expect(inUTC.interval(of: .month, containing: month).start == PeriodUnitFixture.date(2026, 7, 1, in: utc))
        // 2026-06-30 15:30 UTC is 2026-07-01 00:30 in Seoul: the second half there, the first in UTC.
        let half = PeriodUnitFixture.date(2026, 6, 30, 15, 30, in: utc)
        #expect(seoul.interval(of: .half, containing: half).start == d(2026, 7, 1))
        #expect(inUTC.interval(of: .half, containing: half).start == PeriodUnitFixture.date(2026, 1, 1, in: utc))
        // 2025-12-31 15:30 UTC is 2026-01-01 00:30 in Seoul.
        let year = PeriodUnitFixture.date(2025, 12, 31, 15, 30, in: utc)
        #expect(seoul.interval(of: .year, containing: year).start == d(2026, 1, 1))
        #expect(inUTC.interval(of: .year, containing: year).start == PeriodUnitFixture.date(2025, 1, 1, in: utc))
    }

    @Test("a month with a daylight saving change keeps its midnights")
    func daylightSavingMonths() throws {
        let newYork = PeriodUnitFixture.newYork
        let resolver = ReviewPeriodResolver(calendar: newYork)
        // The clocks go forward on Sunday 2026-03-08 and back on Sunday 2026-11-01.
        let march = resolver.interval(of: .month, containing: PeriodUnitFixture.date(2026, 3, 15, in: newYork))
        #expect(march.duration == 743 * 3_600)
        let november = resolver.interval(of: .month, containing: PeriodUnitFixture.date(2026, 11, 15, in: newYork))
        #expect(november.duration == 721 * 3_600)
        for period in [march, november] {
            #expect(newYork.startOfDay(for: period.start) == period.start)
            #expect(newYork.startOfDay(for: period.end) == period.end)
        }
        // A completed quarter and half counted back across the change still start and end at midnight.
        let asOf = PeriodUnitFixture.date(2026, 11, 18, 10, in: newYork)
        for unit in [ReviewPeriodUnit.quarter, .half, .year] {
            for back in 1...4 {
                let period = try resolver.resolve(ReviewPeriodSelection(unit: unit, periodsBack: back), asOf: asOf)
                #expect(newYork.startOfDay(for: period.start) == period.start, "\(unit) \(back)")
                #expect(newYork.startOfDay(for: period.end) == period.end, "\(unit) \(back)")
            }
        }
    }

    @Test("a device calendar that starts its week on Sunday changes no period")
    func sundayFirstCalendar() throws {
        var sundayFirst = calendar
        sundayFirst.firstWeekday = 1
        // A Sunday evening, when a Sunday-first calendar would already be in the next week.
        let asOf = d(2026, 11, 15, 21)
        for unit in ReviewPeriodUnit.allCases {
            for back in 0...5 {
                let sunday = try resolve(unit, back: back, asOf: asOf, in: sundayFirst)
                let monday = try resolve(unit, back: back, asOf: asOf)
                #expect(sunday == monday, "\(unit) \(back) back")
            }
        }
    }
}

@Suite("Reflect period units: labels and names")
struct ReflectPeriodUnitLabelTests {
    private let calendar = PeriodUnitFixture.calendar

    private func label(_ unit: ReviewPeriodUnit, back: Int, asOf: Date) throws -> String {
        let selection = ReviewPeriodSelection(unit: unit, periodsBack: back)
        let period = try ReviewPeriodResolver(calendar: calendar).resolve(selection, asOf: asOf)
        return ReviewPeriodLabel.text(for: period, selection: selection, calendar: calendar)
    }

    private func d(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        PeriodUnitFixture.date(year, month, day, hour)
    }

    @Test("the current period of every unit is named, with 진행 중")
    func currentPeriodLabels() throws {
        let asOf = d(2026, 11, 18, 10)
        #expect(try label(.week, back: 0, asOf: asOf) == "11월 16일–18일 · 진행 중")
        #expect(try label(.month, back: 0, asOf: asOf) == "2026년 11월 · 진행 중")
        #expect(try label(.quarter, back: 0, asOf: asOf) == "2026년 4분기 · 진행 중")
        #expect(try label(.half, back: 0, asOf: asOf) == "2026년 하반기 · 진행 중")
        #expect(try label(.year, back: 0, asOf: asOf) == "2026년 · 진행 중")
    }

    @Test("a completed period has no mark, and names its own year")
    func completedPeriodLabels() throws {
        let asOf = d(2026, 11, 18, 10)
        #expect(try label(.week, back: 1, asOf: asOf) == "11월 9일–15일")
        #expect(try label(.month, back: 1, asOf: asOf) == "2026년 10월")
        #expect(try label(.quarter, back: 1, asOf: asOf) == "2026년 3분기")
        #expect(try label(.half, back: 1, asOf: asOf) == "2026년 상반기")
        #expect(try label(.year, back: 1, asOf: asOf) == "2025년")
        // Across the new year the label names the year the period is in, not the year it is read in.
        let january = d(2027, 1, 7, 9)
        #expect(try label(.month, back: 1, asOf: january) == "2026년 12월")
        #expect(try label(.quarter, back: 1, asOf: january) == "2026년 4분기")
        #expect(try label(.half, back: 1, asOf: january) == "2026년 하반기")
        #expect(try label(.year, back: 1, asOf: january) == "2026년")
        #expect(try label(.month, back: 0, asOf: january) == "2027년 1월 · 진행 중")
    }

    @Test("only the current period is marked 진행 중, in every unit")
    func onlyTheCurrentPeriodIsMarked() throws {
        let asOf = d(2026, 11, 18, 10)
        for unit in ReviewPeriodUnit.allCases {
            #expect(try label(unit, back: 0, asOf: asOf).hasSuffix(" · 진행 중"), "\(unit) now")
            for back in 1...3 {
                #expect(try !label(unit, back: back, asOf: asOf).contains("진행 중"), "\(unit) \(back) back")
            }
        }
    }

    @Test("every month names the quarter and the half it belongs to")
    func quartersAndHalvesByMonth() throws {
        for month in 1...12 {
            // Read on the 15th of the month, its quarter and its half are the current ones.
            let quarter = try label(.quarter, back: 0, asOf: d(2026, month, 15, 10))
            let half = try label(.half, back: 0, asOf: d(2026, month, 15, 10))
            #expect(quarter == "2026년 \((month - 1) / 3 + 1)분기 · 진행 중", "month \(month)")
            #expect(half == "2026년 \(month <= 6 ? "상반기" : "하반기") · 진행 중", "month \(month)")
        }
    }

    @Test("the selector names are the decided five, in order")
    func selectorNames() {
        #expect(ReviewPeriodUnit.allCases.map(\.title) == ["주", "월", "분기", "반기", "년"])
    }

    @Test("the arrows say which unit they step by, and a week keeps its words")
    func arrowLabels() {
        #expect(ReviewPeriodUnit.allCases.map(\.previousLabel)
            == ["이전 주", "이전 달", "이전 분기", "이전 반기", "이전 해"])
        #expect(ReviewPeriodUnit.allCases.map(\.nextLabel)
            == ["다음 주", "다음 달", "다음 분기", "다음 반기", "다음 해"])
    }

    @Test("the week selections keep their identities and every other unit has its own")
    func identities() {
        #expect(ReviewPeriodSelection.currentWeekToDate.identity == "currentWeekToDate")
        #expect(ReviewPeriodSelection.lastCompletedWeek.identity == "lastCompletedWeek")
        #expect(ReviewPeriodSelection.completedWeek(weeksBack: 2).identity == "completedWeek|2")
        #expect(ReviewPeriodSelection(unit: .month, periodsBack: 0).identity == "month|0")
        #expect(ReviewPeriodSelection(unit: .quarter, periodsBack: 3).identity == "quarter|3")
        #expect(ReviewPeriodSelection(unit: .half, periodsBack: 1).identity == "half|1")
        #expect(ReviewPeriodSelection(unit: .year, periodsBack: 0).identity == "year|0")
        let identities = ReviewPeriodUnit.allCases.flatMap { unit in
            (0..<31).map { ReviewPeriodSelection(unit: unit, periodsBack: $0).identity }
        }
        #expect(Set(identities).count == identities.count)
    }

    @Test("a week selection is still a week, and a month counting back the same number is not")
    func weekMeaningIsKept() {
        #expect(ReviewPeriodSelection.currentWeekToDate.isCurrentWeek)
        #expect(ReviewPeriodSelection.currentWeekToDate.isCurrentPeriod)
        #expect(!ReviewPeriodSelection.lastCompletedWeek.isCurrentPeriod)
        let thisMonth = ReviewPeriodSelection(unit: .month, periodsBack: 0)
        #expect(!thisMonth.isCurrentWeek)
        #expect(thisMonth.isCurrentPeriod)
        #expect(ReviewPeriodSelection(unit: .month, periodsBack: 1) != .lastCompletedWeek)
        #expect(ReviewPeriodSelection.completedWeek(weeksBack: 4) == ReviewPeriodSelection(unit: .week, periodsBack: 4))
    }

    @Test("a review of another unit has a revision of its own")
    func revisionsDifferByUnit() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func revision(_ selection: ReviewPeriodSelection) -> String {
            Phase7FReviewIdentity.reviewRevision(
                period: DateInterval(start: start, end: start.addingTimeInterval(7 * 86_400)),
                selection: selection,
                asOf: start.addingTimeInterval(20 * 86_400),
                planningRevision: PlanningRevision(rawValue: "golden-planning-revision"),
                summaries: [], facts: [], unlinked: [], calibrations: []
            ).rawValue
        }
        let revisions = ReviewPeriodUnit.allCases.map { revision(ReviewPeriodSelection(unit: $0, periodsBack: 2)) }
        #expect(Set(revisions).count == ReviewPeriodUnit.allCases.count)
    }
}

@Suite("Reflect period units: switching")
struct ReflectPeriodUnitSwitchTests {
    private let calendar = PeriodUnitFixture.calendar
    private var resolver: ReviewPeriodResolver { ReviewPeriodResolver(calendar: calendar) }

    private func d(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        PeriodUnitFixture.date(year, month, day, hour)
    }

    private func label(_ selection: ReviewPeriodSelection, asOf: Date) throws -> String {
        let period = try resolver.resolve(selection, asOf: asOf)
        return ReviewPeriodLabel.text(for: period, selection: selection, calendar: calendar)
    }

    private struct Switch {
        let from: ReviewPeriodSelection
        let to: ReviewPeriodUnit
        let periodsBack: Int
        let label: String
    }

    @Test("a new unit shows the period that holds the start of the period on screen")
    func followsTheStartOfThePeriodOnScreen() throws {
        // Wednesday 2026-11-18: the current week starts on Monday 11-16.
        let asOf = d(2026, 11, 18, 10)
        let cases: [Switch] = [
            // The week of 10-26 to 11-01 starts in October, so it reads as October.
            Switch(from: .completedWeek(weeksBack: 3), to: .month, periodsBack: 1, label: "2026년 10월"),
            Switch(from: .completedWeek(weeksBack: 3), to: .quarter, periodsBack: 0, label: "2026년 4분기 · 진행 중"),
            Switch(from: .completedWeek(weeksBack: 3), to: .half, periodsBack: 0, label: "2026년 하반기 · 진행 중"),
            Switch(from: .completedWeek(weeksBack: 3), to: .year, periodsBack: 0, label: "2026년 · 진행 중"),
            Switch(from: .completedWeek(weeksBack: 2), to: .month, periodsBack: 0, label: "2026년 11월 · 진행 중"),
            // October 2026 starts on a Thursday, so its first week is the one of Monday 09-28.
            Switch(from: ReviewPeriodSelection(unit: .month, periodsBack: 1), to: .week,
                   periodsBack: 7, label: "9월 28일–10월 4일"),
            Switch(from: ReviewPeriodSelection(unit: .month, periodsBack: 1), to: .quarter,
                   periodsBack: 0, label: "2026년 4분기 · 진행 중"),
            // The second quarter starts on a Wednesday, 04-01.
            Switch(from: ReviewPeriodSelection(unit: .quarter, periodsBack: 2), to: .month,
                   periodsBack: 7, label: "2026년 4월"),
            Switch(from: ReviewPeriodSelection(unit: .quarter, periodsBack: 2), to: .week,
                   periodsBack: 33, label: "3월 30일–4월 5일"),
            Switch(from: ReviewPeriodSelection(unit: .quarter, periodsBack: 2), to: .half,
                   periodsBack: 1, label: "2026년 상반기"),
            Switch(from: ReviewPeriodSelection(unit: .quarter, periodsBack: 2), to: .year,
                   periodsBack: 0, label: "2026년 · 진행 중"),
            // The first half starts on Thursday 2026-01-01, in the week of Monday 2025-12-29.
            Switch(from: ReviewPeriodSelection(unit: .half, periodsBack: 1), to: .quarter,
                   periodsBack: 3, label: "2026년 1분기"),
            Switch(from: ReviewPeriodSelection(unit: .half, periodsBack: 1), to: .month,
                   periodsBack: 10, label: "2026년 1월"),
            Switch(from: ReviewPeriodSelection(unit: .half, periodsBack: 1), to: .week,
                   periodsBack: 46, label: "12월 29일–1월 4일"),
            Switch(from: ReviewPeriodSelection(unit: .half, periodsBack: 1), to: .year,
                   periodsBack: 0, label: "2026년 · 진행 중"),
            Switch(from: ReviewPeriodSelection(unit: .year, periodsBack: 1), to: .half,
                   periodsBack: 3, label: "2025년 상반기"),
            Switch(from: ReviewPeriodSelection(unit: .year, periodsBack: 1), to: .quarter,
                   periodsBack: 7, label: "2025년 1분기"),
            Switch(from: ReviewPeriodSelection(unit: .year, periodsBack: 1), to: .month,
                   periodsBack: 22, label: "2025년 1월"),
            Switch(from: ReviewPeriodSelection(unit: .year, periodsBack: 1), to: .week,
                   periodsBack: 98, label: "12월 30일–1월 5일"),
        ]
        for value in cases {
            let shown = try resolver.resolve(value.from, asOf: asOf)
            let selection = resolver.selection(of: value.to, containing: shown.start, asOf: asOf)
            #expect(selection == ReviewPeriodSelection(unit: value.to, periodsBack: value.periodsBack),
                    "\(value.from.identity) to \(value.to): \(selection.identity)")
            #expect(try label(selection, asOf: asOf) == value.label, "\(value.from.identity) to \(value.to)")
        }
    }

    @Test("a week that starts in the month before reads as that month, and a week across the new year as the year before")
    func weeksAcrossAnEdge() throws {
        // Wednesday 2026-12-02: the current week starts on Monday 11-30.
        let december = d(2026, 12, 2, 10)
        let shownWeek = try resolver.resolve(.currentWeekToDate, asOf: december)
        #expect(resolver.selection(of: .month, containing: shownWeek.start, asOf: december)
            == ReviewPeriodSelection(unit: .month, periodsBack: 1))
        #expect(resolver.selection(of: .quarter, containing: shownWeek.start, asOf: december)
            == ReviewPeriodSelection(unit: .quarter, periodsBack: 0))
        // Saturday 2027-01-02: the current week starts on Monday 2026-12-28.
        let january = d(2027, 1, 2, 10)
        let newYearWeek = try resolver.resolve(.currentWeekToDate, asOf: january)
        for unit in [ReviewPeriodUnit.month, .quarter, .half, .year] {
            #expect(resolver.selection(of: unit, containing: newYearWeek.start, asOf: january)
                == ReviewPeriodSelection(unit: unit, periodsBack: 1), "\(unit)")
        }
    }

    @Test("the new period always holds the start of the period it was chosen from, for every pair of units")
    func holdsTheStartForEveryPair() throws {
        let asOf = d(2026, 11, 18, 10)
        for from in ReviewPeriodUnit.allCases {
            for back in 0...min(60, from.farthest) {
                let shown = try resolver.resolve(ReviewPeriodSelection(unit: from, periodsBack: back), asOf: asOf)
                for to in ReviewPeriodUnit.allCases {
                    let selection = resolver.selection(of: to, containing: shown.start, asOf: asOf)
                    let period = try resolver.resolve(selection, asOf: asOf)
                    #expect(period.start <= shown.start && shown.start <= period.end,
                            "\(from) \(back) back to \(to): \(selection.identity)")
                }
            }
        }
    }

    @Test("the same unit gives the same period back")
    func sameUnitIsTheSamePeriod() throws {
        let asOf = d(2026, 11, 18, 10)
        for unit in ReviewPeriodUnit.allCases {
            for back in 0...10 {
                let selection = ReviewPeriodSelection(unit: unit, periodsBack: back)
                let shown = try resolver.resolve(selection, asOf: asOf)
                #expect(resolver.selection(of: unit, containing: shown.start, asOf: asOf) == selection, "\(unit) \(back)")
            }
        }
    }

    @Test("an instant after the current period gives the current period")
    func aLaterInstantClampsToTheCurrentPeriod() {
        let asOf = d(2026, 11, 18, 10)
        for unit in ReviewPeriodUnit.allCases {
            #expect(resolver.selection(of: unit, containing: d(2027, 6, 1), asOf: asOf)
                == ReviewPeriodSelection(unit: unit, periodsBack: 0), "\(unit)")
        }
    }
}
