import EventKit
import Foundation
import Testing
@testable import Marune

/// 2026-12-02, slice 7 of the Apple copy-once plan: one event EventKit returns without a calendar or
/// dates no longer stops a read. The events are made in memory and never saved.
@Suite("EventKit's read of events")
struct EventKitAccessActorTests {
    @Test("An event without a calendar or without dates is left out and counted, and the rest are read")
    func unreadableEventsAreLeftOutAndCounted() throws {
        let store = EKEventStore()
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = "업무"
        let start = Date(timeIntervalSince1970: 1_800_000_000)

        let meeting = EKEvent(eventStore: store)
        meeting.calendar = calendar
        meeting.title = "팀 회의"
        meeting.startDate = start
        meeting.endDate = start.addingTimeInterval(3_600)

        let withoutCalendar = EKEvent(eventStore: store)
        withoutCalendar.title = "캘린더 없음"
        withoutCalendar.startDate = start
        withoutCalendar.endDate = start.addingTimeInterval(3_600)

        let withoutDates = EKEvent(eventStore: store)
        withoutDates.calendar = calendar
        withoutDates.title = "날짜 없음"

        let read = EventKitAccessActor.readableEvents([withoutCalendar, meeting, withoutDates])

        #expect(read.unreadable == 2)
        #expect(read.events.map(\.title) == ["팀 회의"])
        #expect(read.events.first?.calendarIdentifier == calendar.calendarIdentifier)
    }
}
