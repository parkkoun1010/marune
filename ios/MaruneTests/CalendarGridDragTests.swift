import CoreGraphics
import Foundation
import Testing
@testable import Marune

/// Dragging on 일 and 주 as in Apple Calendar (박건, 2026-12-03): quarter hours, never into the past,
/// never shorter than a quarter hour.
@Suite("A drag on the time grid")
struct CalendarGridDragTests {
    private let calendar = PersonalMVPJourney.calendar
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        PersonalMVPJourney.date(day: day, hour: hour, minute: minute)
    }
    private func point(_ day: Int, _ hour: Int, _ minute: Int = 0) -> CalendarGridPoint {
        CalendarGridPoint(day: calendar.startOfDay(for: at(day, 0)), minute: Double(hour * 60 + minute))
    }
    private func drag(
        _ part: CalendarGridDragPart, from start: Date, to end: Date, grab: CalendarGridPoint
    ) -> CalendarGridDrag {
        CalendarGridDrag(part: part, original: DateInterval(start: start, end: end), grab: grab)
    }

    @Test("A block follows the finger in quarter hours and keeps its length")
    func moves() throws {
        let drag = drag(.whole, from: at(5, 17, 15), to: at(5, 18, 15), grab: point(5, 17, 30))
        let moved = try #require(drag.interval(at: point(5, 18, 49), now: at(5, 14, 31), calendar: calendar))
        #expect(moved == DateInterval(start: at(5, 18, 30), end: at(5, 19, 30)))
    }

    @Test("A block moved by less than its length may stand over where it was")
    func movesOverItself() throws {
        let drag = drag(.whole, from: at(5, 17, 15), to: at(5, 18, 15), grab: point(5, 17, 30))
        let moved = try #require(drag.interval(at: point(5, 18, 0), now: at(5, 14, 31), calendar: calendar))
        #expect(moved == DateInterval(start: at(5, 17, 45), end: at(5, 18, 45)))
    }

    @Test("A finger on another day takes the block to that day at the same height")
    func movesToAnotherDay() throws {
        let drag = drag(.whole, from: at(5, 17, 15), to: at(5, 18, 15), grab: point(5, 17, 30))
        let moved = try #require(drag.interval(at: point(7, 17, 30), now: at(5, 14, 31), calendar: calendar))
        #expect(moved == DateInterval(start: at(7, 17, 15), end: at(7, 18, 15)))
    }

    @Test("A block off the quarter hours lands on one")
    func landsOnAQuarterHour() throws {
        let drag = drag(.whole, from: at(5, 17, 8), to: at(5, 17, 48), grab: point(5, 17, 20))
        let moved = try #require(drag.interval(at: point(5, 18, 20), now: at(5, 14, 31), calendar: calendar))
        #expect(moved == DateInterval(start: at(5, 18, 15), end: at(5, 18, 55)))
    }

    @Test("Today, a block stops at the first quarter hour from now")
    func stopsAtNow() throws {
        let drag = drag(.whole, from: at(5, 17, 15), to: at(5, 18, 15), grab: point(5, 17, 30))
        let moved = try #require(drag.interval(at: point(5, 9, 0), now: at(5, 14, 31), calendar: calendar))
        #expect(moved == DateInterval(start: at(5, 14, 45), end: at(5, 15, 45)))
    }

    @Test("A day before today takes no block")
    func refusesThePast() {
        let drag = drag(.whole, from: at(5, 17, 15), to: at(5, 18, 15), grab: point(5, 17, 30))
        #expect(drag.interval(at: point(4, 17, 30), now: at(5, 14, 31), calendar: calendar) == nil)
    }

    @Test("A block stays inside the day it is dragged on")
    func staysInTheDay() throws {
        let drag = drag(.whole, from: at(5, 22), to: at(5, 23), grab: point(5, 22, 30))
        let late = try #require(drag.interval(at: point(5, 26), now: at(5, 14, 31), calendar: calendar))
        #expect(late == DateInterval(start: at(5, 23, 45), end: at(6, 0, 45)))
        let early = try #require(drag.interval(at: point(6, -3), now: at(5, 14, 31), calendar: calendar))
        #expect(early.start == at(6, 0))
    }

    @Test("The upper handle moves the start, to a quarter hour before the end and not before now")
    func startHandle() throws {
        let drag = drag(.start, from: at(5, 17, 15), to: at(5, 18, 15), grab: point(5, 17, 15))
        let now = at(5, 14, 31)
        #expect(drag.interval(at: point(5, 16, 31), now: now, calendar: calendar)
            == DateInterval(start: at(5, 16, 30), end: at(5, 18, 15)))
        #expect(drag.interval(at: point(5, 20), now: now, calendar: calendar)
            == DateInterval(start: at(5, 18), end: at(5, 18, 15)))
        #expect(drag.interval(at: point(5, 9), now: now, calendar: calendar)
            == DateInterval(start: at(5, 14, 45), end: at(5, 18, 15)))
    }

    @Test("The lower handle moves the end, to a quarter hour after the start and to midnight")
    func endHandle() throws {
        let drag = drag(.end, from: at(5, 17, 15), to: at(5, 18, 15), grab: point(5, 18, 15))
        let now = at(5, 14, 31)
        #expect(drag.interval(at: point(5, 19, 2), now: now, calendar: calendar)
            == DateInterval(start: at(5, 17, 15), end: at(5, 19)))
        #expect(drag.interval(at: point(5, 12), now: now, calendar: calendar)
            == DateInterval(start: at(5, 17, 15), end: at(5, 17, 30)))
        #expect(drag.interval(at: point(5, 26), now: now, calendar: calendar)
            == DateInterval(start: at(5, 17, 15), end: at(6, 0)))
    }

    @Test("A long press on an empty place offers an hour from the quarter hour under it")
    func newSchedule() {
        let now = at(5, 14, 31)
        #expect(CalendarGridDrag.newInterval(at: point(5, 18, 22), now: now, calendar: calendar)
            == DateInterval(start: at(5, 18, 15), end: at(5, 19, 15)))
        #expect(CalendarGridDrag.newInterval(at: point(5, 9), now: now, calendar: calendar)
            == DateInterval(start: at(5, 14, 45), end: at(5, 15, 45)))
        #expect(CalendarGridDrag.newInterval(at: point(4, 18), now: now, calendar: calendar) == nil)
    }
}
