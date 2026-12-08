import CoreGraphics
import Foundation

/// A place on a time grid: a day and a wall-clock minute of it.
struct CalendarGridPoint: Equatable, Sendable {
    let day: Date
    let minute: Double
}

/// What a drag on a lifted block changes: all of it, or one end of it.
enum CalendarGridDragPart: Equatable, Sendable {
    case whole
    case start
    case end
}

/// One drag on a lifted block, from where the finger went down, as in Apple Calendar (박건, 2026-12-03).
/// It moves in quarter hours, never into the past, and never makes a block shorter than a quarter hour.
struct CalendarGridDrag: Equatable, Sendable {
    static let stepMinutes = PlacementGrid.unitMinutes

    let part: CalendarGridDragPart
    let original: DateInterval
    let grab: CalendarGridPoint

    /// The block's time with the finger at `point`, or nil where it cannot go: a day before today.
    func interval(at point: CalendarGridPoint, now: Date, calendar: Calendar) -> DateInterval? {
        let moved = point.minute - grab.minute
        switch part {
        case .whole:
            let days = calendar.dateComponents([.day], from: grab.day, to: point.day).day ?? 0
            guard let day = calendar.date(byAdding: .day, value: days, to: original.start) else { return nil }
            let minute = Self.snapped(Self.minute(of: original.start, calendar: calendar) + moved)
            return Self.notBefore(
                now,
                DateInterval(
                    start: Self.date(minute: minute, on: day, calendar: calendar), duration: original.duration
                ),
                calendar: calendar
            )
        case .start:
            let start = Self.shifted(original.start, by: moved, calendar: calendar)
            let earliest = max(
                calendar.startOfDay(for: original.start), min(PlacementGrid.roundedUp(now), original.start)
            )
            return DateInterval(
                start: min(max(start, earliest), original.end.addingTimeInterval(-Self.step)),
                end: original.end
            )
        case .end:
            let end = Self.shifted(original.end, by: moved, calendar: calendar)
            // Up to midnight of the day it starts on, or to where it already ends past that.
            let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: original.start))
                ?? original.end
            return DateInterval(
                start: original.start,
                end: min(max(end, original.start.addingTimeInterval(Self.step)), max(midnight, original.end))
            )
        }
    }

    /// The hour a long press on an empty place offers for a new 일정, from the quarter hour under the
    /// finger, or nil on a day before today.
    static func newInterval(at point: CalendarGridPoint, now: Date, calendar: Calendar) -> DateInterval? {
        let minute = Int(point.minute / Double(stepMinutes)) * stepMinutes
        return notBefore(
            now,
            DateInterval(start: date(minute: minute, on: point.day, calendar: calendar), duration: 60 * 60),
            calendar: calendar
        )
    }

    private static let step = TimeInterval(stepMinutes * 60)

    /// `interval`, or on today from the first quarter hour when it would start before that.
    private static func notBefore(_ now: Date, _ interval: DateInterval, calendar: Calendar) -> DateInterval? {
        let earliest = PlacementGrid.roundedUp(now)
        if interval.start >= earliest { return interval }
        guard calendar.isDate(interval.start, inSameDayAs: earliest) else { return nil }
        return DateInterval(start: earliest, duration: interval.duration)
    }

    private static func shifted(_ date: Date, by minutes: Double, calendar: Calendar) -> Date {
        let minute = minute(of: date, calendar: calendar)
        return date.addingTimeInterval((Double(snapped(minute + minutes)) - minute) * 60)
    }

    private static func snapped(_ minute: Double) -> Int {
        Int((minute / Double(stepMinutes)).rounded()) * stepMinutes
    }

    private static func minute(of date: Date, calendar: Calendar) -> Double {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        return Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) + Double(parts.second ?? 0) / 60
    }

    /// The wall-clock minute of the day, kept inside the day.
    private static func date(minute: Int, on day: Date, calendar: Calendar) -> Date {
        let minute = min(max(minute, 0), 1_440 - stepMinutes)
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)
            ?? calendar.startOfDay(for: day).addingTimeInterval(TimeInterval(minute * 60))
    }
}

/// How a time grid is drawn, so a finger on it reads as a block or a time. 주 draws a column for each
/// of its days; 일 draws the one it shows, beside its hours.
struct CalendarGridGeometry: Equatable {
    let days: [ScheduleCalendarDayPresentation]
    let originX: CGFloat
    let columnWidth: CGFloat
    let leadingInset: CGFloat
    let trailingInset: CGFloat
    let columnSpacing: CGFloat
    let hourHeight: CGFloat

    private var contentWidth: CGFloat { max(columnWidth - leadingInset - trailingInset, 1) }

    func point(at location: CGPoint, calendar: Calendar) -> CalendarGridPoint? {
        guard let index = dayIndex(at: location) else { return nil }
        return CalendarGridPoint(
            day: calendar.startOfDay(for: days[index].date),
            minute: Double(location.y / hourHeight) * 60
        )
    }

    /// The block drawn under `location` on the day it starts on.
    func block(at location: CGPoint, context: ScheduleCalendarContext) -> ScheduleCalendarBlockPresentation? {
        guard location.x >= originX, let index = dayIndex(at: location) else { return nil }
        let day = days[index]
        guard let layout = layouts(of: day, context: context).last(where: {
            frame(of: $0, dayIndex: index).contains(location)
        }) else { return nil }
        return day.timedBlocks.first {
            $0.id == layout.id && context.calendar.isDate($0.block.plannedStart, inSameDayAs: day.date)
        }
    }

    /// Where a lifted block is drawn, over whatever else is there and as wide as its day. One that goes
    /// past midnight ends with the day it starts on. Nil when that day is not drawn.
    func frame(of interval: DateInterval, calendar: Calendar) -> CGRect? {
        guard let index = days.firstIndex(where: { calendar.isDate($0.date, inSameDayAs: interval.start) }) else {
            return nil
        }
        let day = calendar.startOfDay(for: interval.start)
        let start = interval.start.timeIntervalSince(day) / 60
        return CalendarLayoutEngine.frame(
            startMinute: start,
            endMinute: max(min(interval.end.timeIntervalSince(day) / 60, 1_440), start + 1),
            column: 0,
            columnCount: 1,
            contentWidth: contentWidth,
            hourHeight: hourHeight
        )
        .offsetBy(dx: columnX(index), dy: 0)
    }

    private func dayIndex(at location: CGPoint) -> Int? {
        guard !days.isEmpty else { return nil }
        let index = Int(((location.x - originX) / max(columnWidth, 1)).rounded(.down))
        return min(max(index, 0), days.count - 1)
    }

    private func columnX(_ index: Int) -> CGFloat {
        originX + CGFloat(index) * columnWidth + leadingInset
    }

    private func layouts(
        of day: ScheduleCalendarDayPresentation,
        context: ScheduleCalendarContext
    ) -> [CalendarTimedBlockLayout] {
        CalendarLayoutEngine.layout(
            day.timedBlocks.map {
                CalendarLayoutInput(id: $0.id, start: $0.block.plannedStart, end: $0.block.plannedEnd)
            },
            dayInterval: context.dayInterval(containing: day.date),
            calendar: context.calendar,
            minimumDisplayMinutes: CalendarLayoutEngine.minimumDisplayMinutes(hourHeight: hourHeight)
        )
    }

    private func frame(of layout: CalendarTimedBlockLayout, dayIndex: Int) -> CGRect {
        CalendarLayoutEngine.frame(
            for: layout, contentWidth: contentWidth, hourHeight: hourHeight, columnSpacing: columnSpacing
        )
        .offsetBy(dx: columnX(dayIndex), dy: 0)
    }
}
