import Foundation

/// The bars that draw the 메모 of a run of consecutive days (2026-11-20): the days the Week view has
/// loaded, or one week row of the Month view. A 메모 over several days is one bar across them, and a
/// bar keeps its row on every day it covers.
///
/// The layout is pure. It reads no Calendar and no clock, so the same 메모 in any order give the same
/// bars.
struct MemoBarLayout: Equatable, Sendable {
    /// How many rows are drawn. A 메모 placed lower is not drawn, and each of its days counts it as
    /// hidden.
    static let visibleRows = 2

    /// One 메모. The offsets count days from the first day of the run and may lie outside it: a 메모
    /// that began the week before has a negative `startOffset`. `endOffset` is exclusive, as Apple
    /// Calendar keeps the end of an all-day event. `plannedStart`, `plannedEnd`, and `id` settle ties
    /// in the order the rest of the calendar sorts blocks.
    struct Entry: Equatable, Sendable {
        let id: UUID
        let startOffset: Int
        let endOffset: Int
        let plannedStart: Date
        let plannedEnd: Date

        /// The 메모's own length in days, whatever part of it the run shows.
        var length: Int { endOffset - startOffset }
    }

    struct Bar: Equatable, Identifiable, Sendable {
        let id: UUID
        /// 0 is the top row.
        let row: Int
        /// The days of the run the bar covers, as indices; `lastDay` is covered too.
        let firstDay: Int
        let lastDay: Int
        /// Whether the 메모 itself starts on `firstDay`, and ends on `lastDay`. A bar that goes on past
        /// an edge of the run is drawn square there.
        let startsHere: Bool
        let endsHere: Bool

        var dayCount: Int { lastDay - firstDay + 1 }
        var isDrawn: Bool { row < MemoBarLayout.visibleRows }
    }

    let dayCount: Int
    /// Every 메모 that touches the run, the ones in a row that is not drawn included.
    let bars: [Bar]
    /// For each day of the run, how many of its 메모 sit below the drawn rows.
    let hiddenCounts: [Int]

    var drawnBars: [Bar] { bars.filter(\.isDrawn) }

    /// How many rows the drawn bars take: 0 when there are none.
    var drawnRowCount: Int { (drawnBars.map(\.row).max() ?? -1) + 1 }

    /// The longer 메모 first, by its own length in days and its own start, never by the part the run
    /// shows of it: a 메모 ranks the same in the Week view and in every Month week row it touches.
    /// Then `plannedStart`, `plannedEnd`, and `id`. Each 메모 takes the lowest row that is free on
    /// every day it covers. Clipping to the run decides only where a bar is drawn.
    init(dayCount: Int, entries: [Entry]) {
        let dayCount = max(dayCount, 0)
        self.dayCount = dayCount

        struct Clipped {
            let entry: Entry
            let firstDay: Int
            let lastDay: Int
        }
        let clipped = entries
            .compactMap { entry -> Clipped? in
                let firstDay = max(entry.startOffset, 0)
                let lastDay = min(entry.endOffset - 1, dayCount - 1)
                return firstDay <= lastDay
                    ? Clipped(entry: entry, firstDay: firstDay, lastDay: lastDay)
                    : nil
            }
            .sorted { lhs, rhs in
                if lhs.entry.length != rhs.entry.length {
                    return lhs.entry.length > rhs.entry.length
                }
                if lhs.entry.startOffset != rhs.entry.startOffset {
                    return lhs.entry.startOffset < rhs.entry.startOffset
                }
                if lhs.entry.plannedStart != rhs.entry.plannedStart {
                    return lhs.entry.plannedStart < rhs.entry.plannedStart
                }
                if lhs.entry.plannedEnd != rhs.entry.plannedEnd {
                    return lhs.entry.plannedEnd < rhs.entry.plannedEnd
                }
                return lhs.entry.id.uuidString < rhs.entry.id.uuidString
            }

        var occupied: [[Bool]] = []
        var hidden = Array(repeating: 0, count: dayCount)
        var bars: [Bar] = []
        for span in clipped {
            let days = span.firstDay ... span.lastDay
            var row = 0
            while row < occupied.count, days.contains(where: { occupied[row][$0] }) {
                row += 1
            }
            if row == occupied.count {
                occupied.append(Array(repeating: false, count: dayCount))
            }
            for day in days {
                occupied[row][day] = true
                if row >= Self.visibleRows { hidden[day] += 1 }
            }
            bars.append(Bar(
                id: span.entry.id,
                row: row,
                firstDay: span.firstDay,
                lastDay: span.lastDay,
                startsHere: span.entry.startOffset >= 0,
                endsHere: span.entry.endOffset <= dayCount
            ))
        }
        self.bars = bars
        hiddenCounts = hidden
    }
}

/// The 메모 of a run of days, ready to draw: the layout, and the item each bar stands for. The days
/// must be consecutive.
struct ScheduleMemoRun: Sendable {
    let layout: MemoBarLayout
    private let itemsByID: [UUID: ScheduleCalendarBlockPresentation]

    init(days: [ScheduleCalendarDayPresentation], calendar: Calendar) {
        var itemsByID: [UUID: ScheduleCalendarBlockPresentation] = [:]
        var entries: [MemoBarLayout.Entry] = []
        if let firstDay = days.first?.dateKey.dayNumber {
            for day in days {
                for item in day.allDayBlocks where item.isMemo && itemsByID[item.id] == nil {
                    itemsByID[item.id] = item
                    let dates = item.memoDates(calendar: calendar)
                    entries.append(MemoBarLayout.Entry(
                        id: item.id,
                        startOffset: dates.first.dayNumber - firstDay,
                        endOffset: dates.end.dayNumber - firstDay,
                        plannedStart: item.block.plannedStart,
                        plannedEnd: item.block.plannedEnd
                    ))
                }
            }
        }
        layout = MemoBarLayout(dayCount: days.count, entries: entries)
        self.itemsByID = itemsByID
    }

    func item(for bar: MemoBarLayout.Bar) -> ScheduleCalendarBlockPresentation? {
        itemsByID[bar.id]
    }
}
