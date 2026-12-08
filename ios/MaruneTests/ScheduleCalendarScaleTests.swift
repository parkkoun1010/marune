import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct ScheduleCalendarScaleTests {
    private let support = ScheduleCalendarTestSupport.self

    @Test("Day 100-block fixture를 정확히 투영한다")
    func dayOneHundred() {
        let blocks = (0..<100).map { index in
            support.block(
                suffix: 2_100 + index,
                hour: index % 24,
                minute: index % 60,
                duration: 1 + index % 120
            )
        }
        let day = support.presentation(timed: blocks).days[0]
        #expect(day.timedBlocks.count == 100)
        #expect(day.timedBlocks == day.timedBlocks.sorted {
            if $0.block.plannedStart != $1.block.plannedStart {
                return $0.block.plannedStart < $1.block.plannedStart
            }
            if $0.block.plannedEnd != $1.block.plannedEnd {
                return $0.block.plannedEnd < $1.block.plannedEnd
            }
            return $0.id.uuidString < $1.id.uuidString
        })
    }

    @Test("Week 500-block fixture를 7개 date column에 투영한다")
    func weekFiveHundred() {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let dates = context.dates(in: context.weekInterval(containing: support.date(day: 9)))
        let blocks = (0..<500).map { index in
            support.block(
                suffix: 2_300 + index,
                day: 3 + index % 7,
                hour: index % 24,
                minute: index % 60,
                duration: 1
            )
        }
        let result = support.presentation(timed: blocks, dates: dates)
        #expect(result.days.count == 7)
        #expect(result.blockCount == 500)
    }

    @Test("Week rolling fixture는 렌더 범위를 5주 35개 date column으로 제한한다")
    func weekRollingWindowIsBoundedToFiveWeeks() {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let interval = context.rollingWeekInterval(containing: support.now)
        let dates = context.dates(in: interval)
        let blocks = (0..<2_500).map { index in
            support.block(
                suffix: 30_000 + index,
                day: 1 + index % 23,
                hour: index % 24,
                minute: index % 60,
                duration: 1
            )
        }
        let result = support.presentation(timed: blocks, dates: dates)

        #expect(result.days.count == 35)
        #expect(result.blockCount == 2_500)
        #expect(result.days.first?.dateKey.canonicalValue == "2026-07-20")
        #expect(result.days.last?.dateKey.canonicalValue == "2026-08-23")
    }

    @Test("Month 500 timed + 5 date fixture는 date-semantic 5개만 요약한다")
    func monthFiveHundred() {
        let context = ScheduleCalendarContext(calendar: support.calendar)
        let dates = context.dates(in: context.monthGridInterval(containing: support.now))
        let timed = (0 ..< 500).map { index in
            support.block(
                suffix: 8_000 + index,
                day: 1 + index % 31,
                hour: index % 24,
                minute: index % 60,
                duration: 1
            )
        }
        let allDay = [5, 9, 15, 22, 29].enumerated().map { index, day in
            support.block(
                suffix: 8_600 + index,
                day: day,
                isAllDay: true,
                allDayStart: String(format: "2026-08-%02d", day),
                allDayEnd: String(format: "2026-08-%02d", day + 1)
            )
        }
        let result = support.presentation(timed: timed, allDay: allDay, dates: dates)
        #expect(result.days.count == 42)
        #expect(result.blockCount == 505)
        #expect(result.days.reduce(0) {
            $0 + ScheduleMonthDaySummary(day: $1).totalCount
        } == 5)
    }

    @Test("2,000 domain rows는 SwiftData range predicate에서 먼저 제한된다")
    func twoThousandDomainRowsUseRangeRead() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        for index in 0..<2_000 {
            let insideRange = index < 1_000
            let start = insideRange
                ? support.date(day: 9, hour: index % 24, minute: index % 60)
                : support.date(day: 20, hour: index % 24, minute: index % 60)
            context.insert(
                ScheduledBlock(
                    id: ScheduleCalendarFixture.id(3_000 + index),
                    title: "scale-\(index)",
                    plannedStart: start,
                    plannedEnd: start.addingTimeInterval(60),
                    estimatedMinutes: 1,
                    createdAt: support.now
                )
            )
        }
        try context.save()

        let actor = ScheduleTestSupport.makeActor(persistence)
        let result = try await actor.fetchDaySchedule(
            query: ScheduleQuery(
                start: support.date(day: 9),
                end: support.date(day: 10)
            )
        )

        #expect(result.timedBlocks.count == 1_000)
        #expect(result.allDayBlocks.isEmpty)
        #expect(result.timedBlocks.allSatisfy {
            $0.plannedStart >= support.date(day: 9)
                && $0.plannedStart < support.date(day: 10)
        })
    }

    @Test("Month visible grid는 2,000 domain rows 중 exact range만 읽는다")
    func monthTwoThousandDomainRowsUseVisibleRangeRead() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let modelContext = persistence.container.mainContext
        for index in 0 ..< 2_000 {
            let insideRange = index < 1_000
            let start = insideRange
                ? support.date(day: 9, hour: index % 24, minute: index % 60)
                : support.calendar.date(
                    from: DateComponents(
                        year: 2026,
                        month: 10,
                        day: 9,
                        hour: index % 24,
                        minute: index % 60
                    )
                )!
            modelContext.insert(
                ScheduledBlock(
                    id: ScheduleCalendarFixture.id(10_000 + index),
                    title: "month-scale-\(index)",
                    plannedStart: start,
                    plannedEnd: start.addingTimeInterval(60),
                    estimatedMinutes: 1,
                    createdAt: support.now
                )
            )
        }
        try modelContext.save()

        let actor = ScheduleTestSupport.makeActor(persistence)
        let interval = ScheduleCalendarContext(calendar: support.calendar)
            .monthGridInterval(containing: support.now)
        let result = try await actor.fetchMonthSchedule(
            query: ScheduleQuery(start: interval.start, end: interval.end)
        )

        #expect(result.timedBlocks.count == 1_000)
        #expect(result.timedBlocks.allSatisfy {
            $0.plannedStart >= interval.start && $0.plannedStart < interval.end
        })
        let dates = ScheduleCalendarContext(calendar: support.calendar).dates(in: interval)
        let presentation = ScheduleCalendarProjectionBuilder(
            context: ScheduleCalendarContext(calendar: support.calendar)
        ).makePresentation(snapshot: result, dates: dates)
        #expect(presentation.days.allSatisfy {
            ScheduleMonthDaySummary(day: $0).totalCount == 0
        })
    }
}
