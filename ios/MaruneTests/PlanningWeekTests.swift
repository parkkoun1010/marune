import Foundation
import Testing
@testable import Marune

/// The planning week (DECISIONS 2026-11-24 rule 1), in Asia/Seoul. November 2026 starts the week of
/// Monday the 2nd; the 8th is its Sunday.
@Suite("Planning week")
struct PlanningWeekTests {
    private let week = PlanningWeek(calendar: PersonalMVPJourney.calendar)

    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        PersonalMVPJourney.date(day: day, hour: hour, minute: minute)
    }

    @Test("The plan runs from today 00:00 to next Monday 00:00", arguments: [
        (2, 9, 0), (5, 13, 7), (8, 20, 0), (8, 23, 59),
    ])
    func horizon(day: Int, hour: Int, minute: Int) throws {
        let now = date(day, hour, minute)

        #expect(try week.horizon(now: now) == DateInterval(start: date(day), end: date(9)))
    }

    @Test("This week's value is stored for Monday to next Monday, whatever day it is set")
    func overridePeriod() {
        for now in [date(2), date(2, 9), date(5, 13, 7), date(8, 23, 59)] {
            #expect(week.overridePeriod(now: now) == DateInterval(start: date(2), end: date(9)), "\(now)")
        }
        #expect(week.overridePeriod(now: date(9)) == DateInterval(start: date(9), end: date(16)))
    }

    @Test("A week value holds until the Sunday of the week it starts in")
    func boundedRowIsCurrent() {
        // 목표 수정 of an older build: Thursday 00:00 and seven days.
        let edit = (start: date(5), end: date(12))
        #expect(!week.boundedRowIsCurrent(start: edit.start, end: edit.end, at: date(4, 23, 59)))
        #expect(week.boundedRowIsCurrent(start: edit.start, end: edit.end, at: date(5, 13)))
        #expect(week.boundedRowIsCurrent(start: edit.start, end: edit.end, at: date(8, 23, 59)))
        #expect(!week.boundedRowIsCurrent(start: edit.start, end: edit.end, at: date(9)))
        #expect(!week.boundedRowIsCurrent(start: edit.start, end: edit.end, at: date(11, 9)))

        // A week row: Monday to next Monday.
        #expect(week.boundedRowIsCurrent(start: date(2), end: date(9), at: date(2)))
        #expect(week.boundedRowIsCurrent(start: date(2), end: date(9), at: date(8, 23, 59)))
        #expect(!week.boundedRowIsCurrent(start: date(2), end: date(9), at: date(9)))
    }
}
