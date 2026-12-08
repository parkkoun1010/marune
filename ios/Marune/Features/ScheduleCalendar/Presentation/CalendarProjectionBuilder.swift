import Foundation

struct ScheduleCalendarProjectionBuilder: Sendable {
    let context: ScheduleCalendarContext

    /// `categoryColors` holds the color of each active 카테고리 that has one (2026-11-21); blocks and
    /// 보호 일정 of any other 카테고리 draw neutral. `categorySymbols` holds their icons the same way.
    func makePresentation(
        snapshot: ScheduleWindowSnapshot,
        dates: [Date],
        recurringItems: [ScheduleCalendarRecurringItem] = [],
        categoryColors: [UUID: LifeAreaColor] = [:],
        categorySymbols: [UUID: String] = [:]
    ) -> ScheduleCalendarPresentation {
        let recurringItems = recurringItems.map { item in
            var item = item
            item.categoryColor = item.lifeAreaID.flatMap { categoryColors[$0] }
            return item
        }
        let planned = makeBlocks(
            snapshot: snapshot,
            categoryColors: categoryColors,
            categorySymbols: categorySymbols
        )
        let plannedTimed = planned.filter { !$0.isMemo }
        let plannedAllDay = planned.filter(\.isMemo)
        let days = dates.map { date in
            let interval = context.dayInterval(containing: date)
            let dateKey = ScheduleCalendarDateKey(date: date, calendar: context.calendar)
            let timed = plannedTimed.filter {
                $0.block.plannedStart < interval.end && $0.block.plannedEnd > interval.start
            }
            let allDay = plannedAllDay.filter {
                contains($0.block, dateKey: dateKey, fallbackInterval: interval)
            }
            return ScheduleCalendarDayPresentation(
                date: date,
                dateKey: dateKey,
                timedBlocks: stableSort(timed),
                allDayBlocks: stableSort(allDay),
                recurringItems: recurringItems.filter {
                    $0.interval.start < interval.end && $0.interval.end > interval.start
                }
            )
        }
        return ScheduleCalendarPresentation(
            range: DateInterval(start: snapshot.rangeStart, end: snapshot.rangeEnd),
            days: days
        )
    }

    /// Every planned block of `snapshot` as the calendar draws it, once each: a day picks from these,
    /// and Today's search lists them (2026-12-03).
    func makeBlocks(
        snapshot: ScheduleWindowSnapshot,
        categoryColors: [UUID: LifeAreaColor],
        categorySymbols: [UUID: String]
    ) -> [ScheduleCalendarBlockPresentation] {
        let currentExecution = Dictionary(
            uniqueKeysWithValues: snapshot.executionOverlays.map {
                ($0.blockID, $0.record)
            }
        )
        return (snapshot.timedBlocks + snapshot.allDayBlocks)
            .filter { $0.planState == .planned }
            .map { block in
                ScheduleCalendarBlockPresentation(
                    block: block,
                    execution: currentExecution[block.id],
                    categoryColor: block.lifeAreaID.flatMap { categoryColors[$0] },
                    categorySymbolName: block.lifeAreaID.flatMap { categorySymbols[$0] }
                )
            }
    }

    private func contains(
        _ block: ScheduleBlockSnapshot,
        dateKey: ScheduleCalendarDateKey,
        fallbackInterval: DateInterval
    ) -> Bool {
        if let startValue = block.allDayStartDateKey,
           let endValue = block.allDayEndDateKey,
           let start = ScheduleCalendarDateKey(canonicalValue: startValue),
           let end = ScheduleCalendarDateKey(canonicalValue: endValue) {
            return start <= dateKey && dateKey < end
        }
        return block.plannedStart < fallbackInterval.end
            && block.plannedEnd > fallbackInterval.start
    }

    private func stableSort(
        _ items: [ScheduleCalendarBlockPresentation]
    ) -> [ScheduleCalendarBlockPresentation] {
        items.sorted {
            if $0.block.plannedStart != $1.block.plannedStart {
                return $0.block.plannedStart < $1.block.plannedStart
            }
            if $0.block.plannedEnd != $1.block.plannedEnd {
                return $0.block.plannedEnd < $1.block.plannedEnd
            }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}
