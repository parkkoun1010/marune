import SwiftUI

struct DayCalendarPagerView: View {
    let presentation: ScheduleCalendarPresentation
    let pageDates: [Date]
    let selectedDateKey: ScheduleCalendarDateKey
    let context: ScheduleCalendarContext
    let now: @Sendable () -> Date
    let onVisibleDateChange: (ScheduleCalendarDateKey) -> Void
    let onPagingSettled: () -> Void
    let onSelectBlock: (ScheduleCalendarBlockPresentation) -> Void

    @Binding private var horizontalAnchor: ScheduleCalendarDateKey?
    @Binding private var verticalOffset: CGFloat?

    init(
        presentation: ScheduleCalendarPresentation,
        pageDates: [Date],
        selectedDateKey: ScheduleCalendarDateKey,
        context: ScheduleCalendarContext,
        now: @escaping @Sendable () -> Date,
        horizontalAnchor: Binding<ScheduleCalendarDateKey?>,
        verticalOffset: Binding<CGFloat?>,
        onVisibleDateChange: @escaping (ScheduleCalendarDateKey) -> Void,
        onPagingSettled: @escaping () -> Void,
        onSelectBlock: @escaping (ScheduleCalendarBlockPresentation) -> Void
    ) {
        self.presentation = presentation
        self.pageDates = pageDates
        self.selectedDateKey = selectedDateKey
        self.context = context
        self.now = now
        _horizontalAnchor = horizontalAnchor
        _verticalOffset = verticalOffset
        self.onVisibleDateChange = onVisibleDateChange
        self.onPagingSettled = onPagingSettled
        self.onSelectBlock = onSelectBlock
    }

    var body: some View {
        VStack(spacing: 0) {
            if let selectedDay, !selectedDay.allDayBlocks.isEmpty {
                DayAllDayLane(
                    day: selectedDay,
                    calendar: context.calendar,
                    onSelectBlock: onSelectBlock
                )
                Divider().overlay(MaruneVisualFoundation.border.opacity(0.45))
            }

            DayTimelinePagerView(
                days: pageDays,
                selectedDateKey: selectedDateKey,
                context: context,
                now: now,
                horizontalAnchor: $horizontalAnchor,
                verticalOffset: $verticalOffset,
                onVisibleDateChange: onVisibleDateChange,
                onPagingSettled: onPagingSettled,
                onSelectBlock: onSelectBlock
            )
        }
    }

    private var pageDateKeys: [ScheduleCalendarDateKey] {
        pageDates.map { ScheduleCalendarDateKey(date: $0, calendar: context.calendar) }
    }

    private var pageDays: [ScheduleCalendarDayPresentation] {
        let byKey = Dictionary(uniqueKeysWithValues: presentation.days.map { ($0.dateKey, $0) })
        return pageDateKeys.compactMap { byKey[$0] }
    }

    private var selectedDay: ScheduleCalendarDayPresentation? {
        pageDays.first { $0.dateKey == selectedDateKey }
    }
}

struct DayCalendarView: View {
    let day: ScheduleCalendarDayPresentation
    let context: ScheduleCalendarContext
    let now: @Sendable () -> Date
    let timelineAccessibilityIdentifier: String
    let onSelectBlock: (ScheduleCalendarBlockPresentation) -> Void

    init(
        day: ScheduleCalendarDayPresentation,
        context: ScheduleCalendarContext,
        now: @escaping @Sendable () -> Date,
        timelineAccessibilityIdentifier: String = "scheduleCalendar.day.timeline",
        onSelectBlock: @escaping (ScheduleCalendarBlockPresentation) -> Void
    ) {
        self.day = day
        self.context = context
        self.now = now
        self.timelineAccessibilityIdentifier = timelineAccessibilityIdentifier
        self.onSelectBlock = onSelectBlock
    }

    var body: some View {
        VStack(spacing: 0) {
            if !day.allDayBlocks.isEmpty {
                DayAllDayLane(
                    day: day,
                    calendar: context.calendar,
                    onSelectBlock: onSelectBlock
                )
                Divider().overlay(MaruneVisualFoundation.border.opacity(0.45))
            }
            DayTimelineView(
                day: day,
                context: context,
                now: now,
                accessibilityIdentifier: timelineAccessibilityIdentifier,
                onSelectBlock: onSelectBlock
            )
        }
    }
}

enum DayCalendarMetrics {
    static let railWidth: CGFloat = 54
    static let trailingContentInset: CGFloat = 8
    static let hourHeight: CGFloat = 64
    /// How far a time on the rail may shrink to stay on one line. "00:00" at the largest
    /// accessibility text size needs about 0.42 of its size to fit the 46pt label.
    static let railMinimumScaleFactor: CGFloat = 0.4
}
