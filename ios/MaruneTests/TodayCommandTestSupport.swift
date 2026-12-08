import Foundation
@testable import Marune

enum TodayCommandTestSupport {
    static let now = ScheduleCalendarFixture.now

    static func date(day: Int = 9, hour: Int = 0, minute: Int = 0) -> Date {
        ScheduleCalendarFixture.fixtureDate(day: day, hour: hour, minute: minute)
    }

    static func block(
        suffix: Int,
        title: String = "테스트 일정",
        day: Int = 9,
        hour: Int,
        minute: Int = 0,
        duration: Int = 60,
        kind: ScheduledBlockKind = .maruneFixed,
        isAllDay: Bool = false,
        allDayStart: String? = nil,
        allDayEnd: String? = nil,
        planState: ScheduledPlanState = .planned
    ) -> ScheduleBlockSnapshot {
        ScheduleCalendarFixture.block(
            suffix: suffix,
            title: title,
            day: day,
            startHour: hour,
            startMinute: minute,
            durationMinutes: duration,
            kind: kind,
            isAllDay: isAllDay,
            allDayStartDateKey: allDayStart,
            allDayEndDateKey: allDayEnd,
            planState: planState
        )
    }
}
