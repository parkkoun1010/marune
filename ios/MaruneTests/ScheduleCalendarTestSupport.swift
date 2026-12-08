import Foundation
@testable import Marune

enum ScheduleCalendarTestSupport {
    static let calendar = ScheduleCalendarFixture.calendar
    static let now = ScheduleCalendarFixture.now

    static func date(day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        ScheduleCalendarFixture.fixtureDate(day: day, hour: hour, minute: minute)
    }

    static func block(
        suffix: Int,
        title: String = "테스트 일정",
        day: Int = 9,
        hour: Int = 9,
        minute: Int = 0,
        duration: Int = 60,
        kind: ScheduledBlockKind = .maruneFixed,
        approvalSource: ScheduleApprovalSource = .directUser,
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
            approvalSource: approvalSource,
            isAllDay: isAllDay,
            allDayStartDateKey: allDayStart,
            allDayEndDateKey: allDayEnd,
            planState: planState
        )
    }

    static func window(
        start: Date? = nil,
        end: Date? = nil,
        timed: [ScheduleBlockSnapshot] = [],
        allDay: [ScheduleBlockSnapshot] = [],
        executions: [ScheduleExecutionOverlaySnapshot] = []
    ) -> ScheduleWindowSnapshot {
        ScheduleWindowSnapshot(
            rangeStart: start ?? date(day: 9),
            rangeEnd: end ?? date(day: 10),
            timedBlocks: timed,
            allDayBlocks: allDay,
            planningBlocks: (timed + allDay).filter(\.blocksPlanning),
            executionOverlays: executions
        )
    }

    static func presentation(
        timed: [ScheduleBlockSnapshot] = [],
        allDay: [ScheduleBlockSnapshot] = [],
        executions: [ScheduleExecutionOverlaySnapshot] = [],
        dates: [Date]? = nil
    ) -> ScheduleCalendarPresentation {
        let context = ScheduleCalendarContext(calendar: calendar)
        return ScheduleCalendarProjectionBuilder(context: context).makePresentation(
            snapshot: window(
                start: date(day: 8),
                end: date(day: 16),
                timed: timed,
                allDay: allDay,
                executions: executions
            ),
            dates: dates ?? [date(day: 9)]
        )
    }

    static func execution(
        block: ScheduleBlockSnapshot,
        state: ExecutionState,
        percentage: Double? = nil
    ) -> ScheduleExecutionOverlaySnapshot {
        let all = ScheduleCalendarFixture.fixtureExecutions(blocks: [block])
        if let existing = all.first { return existing }
        return ScheduleExecutionOverlaySnapshot(
            blockID: block.id,
            record: ExecutionRecordSnapshot(
                id: ScheduleCalendarFixture.id(700 + Int(block.id.uuidString.suffix(2), radix: 16)!),
                executionState: state,
                source: .manualDuration,
                scheduledBlockID: block.id,
                scheduledBlockIDSnapshot: block.id,
                actualStart: block.plannedStart,
                actualEnd: state == .inProgress ? nil : block.plannedEnd,
                actualDurationSeconds: percentage.map { Int(Double(block.estimatedMinutes ?? 0) * 60 * $0) },
                plannedPercentage: percentage,
                titleSnapshot: block.title,
                originKind: block.kind,
                routineIDSnapshot: nil,
                projectStepIDSnapshot: nil,
                lifeAreaIDSnapshot: nil,
                categoryIDSnapshot: nil,
                plannedStartSnapshot: block.plannedStart,
                plannedEndSnapshot: block.plannedEnd,
                durationVariant: nil,
                finalizedAt: state == .inProgress ? nil : block.plannedEnd,
                voidedAt: nil,
                supersedesRecordID: nil,
                sessions: [],
                createdAt: block.plannedStart,
                updatedAt: block.plannedEnd
            )
        )
    }
}
