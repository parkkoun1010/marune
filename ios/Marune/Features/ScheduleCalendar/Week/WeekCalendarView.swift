import SwiftUI

struct WeekCalendarView: View {
    let presentation: ScheduleCalendarPresentation
    let selectedDateKey: ScheduleCalendarDateKey
    let context: ScheduleCalendarContext
    let now: @Sendable () -> Date
    let onVisibleDateChange: (ScheduleCalendarDateKey) -> Void
    let onSelectDay: (Date) -> Void
    let onSelectBlock: (ScheduleCalendarBlockPresentation) -> Void

    @Binding private var horizontalAnchor: ScheduleCalendarDateKey?
    @Binding private var verticalOffset: CGFloat
    @State private var verticalPosition = ScrollPosition(edge: .top)
    /// The date a scroll reached in the first or last loaded week, reported when the scroll rests.
    @State private var dateToReportAtRest: ScheduleCalendarDateKey?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(CalendarGridEditor.self) private var editor: CalendarGridEditor?
    @AppStorage(CalendarGridZoom.storageKey) private var zoom = 1.0
    /// Where the columns and the part of them on screen are, in the screen's space, so a finger that
    /// moves outside them, or scrolls them, still reads as a day and a time.
    @State private var gridFrame = CGRect.zero
    @State private var viewport = CGRect.zero
    @State private var zoomAtPinchStart: Double?

    private let dayWidth: CGFloat = 156
    private var hourHeight: CGFloat { 56 * CGFloat(zoom) }
    // The date button's row and the count under the bars grow with the text, and the header with
    // them, so the bars stay right under the date button at any text size (2026-11-20).
    @ScaledMetric(relativeTo: .subheadline) private var dateRowHeight: CGFloat = 28
    @ScaledMetric(relativeTo: .caption2) private var hiddenCountHeight: CGFloat = 14

    init(
        presentation: ScheduleCalendarPresentation,
        selectedDateKey: ScheduleCalendarDateKey,
        context: ScheduleCalendarContext,
        now: @escaping @Sendable () -> Date,
        horizontalAnchor: Binding<ScheduleCalendarDateKey?> = .constant(nil),
        verticalOffset: Binding<CGFloat> = .constant(0),
        onVisibleDateChange: @escaping (ScheduleCalendarDateKey) -> Void = { _ in },
        onSelectDay: @escaping (Date) -> Void,
        onSelectBlock: @escaping (ScheduleCalendarBlockPresentation) -> Void
    ) {
        self.presentation = presentation
        self.selectedDateKey = selectedDateKey
        self.context = context
        self.now = now
        _horizontalAnchor = horizontalAnchor
        _verticalOffset = verticalOffset
        self.onVisibleDateChange = onVisibleDateChange
        self.onSelectDay = onSelectDay
        self.onSelectBlock = onSelectBlock
    }

    var body: some View {
        GeometryReader { geometry in
            let memoRun = ScheduleMemoRun(days: presentation.days, calendar: context.calendar)
            HStack(alignment: .top, spacing: 0) {
                fixedLabelColumn(timelineHeight: timelineHeight(in: geometry.size))

                ScrollView(.horizontal) {
                    VStack(spacing: 0) {
                        // The 메모 bars are one layer over the date header, not part of a day's
                        // column, because a bar spans several days (2026-11-20).
                        ZStack(alignment: .topLeading) {
                            LazyHStack(alignment: .top, spacing: 0) {
                                ForEach(
                                    Array(presentation.days.enumerated()),
                                    id: \.element.id
                                ) { index, day in
                                    WeekDayHeaderColumn(
                                        day: day,
                                        isSelected: day.dateKey == selectedDateKey,
                                        calendar: context.calendar,
                                        width: dayWidth,
                                        height: headerHeight,
                                        dateRowHeight: dateRowHeight,
                                        hiddenMemoCount: memoRun.layout.hiddenCounts[index],
                                        hiddenCountHeight: hiddenCountHeight,
                                        onSelectDay: onSelectDay
                                    )
                                    .id(day.dateKey)
                                }
                            }
                            .scrollTargetLayout()

                            WeekMemoBarLayer(
                                run: memoRun,
                                calendar: context.calendar,
                                dayWidth: dayWidth,
                                top: memoLaneTop,
                                onSelectBlock: onSelectBlock
                            )
                            .frame(width: totalDayWidth, height: headerHeight, alignment: .topLeading)
                        }

                        Divider().overlay(MaruneVisualFoundation.border.opacity(0.45))

                        ScrollView(.vertical) {
                            // Not lazy (2026-11-20): reached from 일, a LazyHStack here drew no column
                            // on screen, so today's column had no hour lines, blocks, or current-time
                            // line, and a vertical drag did not bring them back.
                            HStack(alignment: .top, spacing: 0) {
                                ForEach(presentation.days) { day in
                                    WeekDayTimelineColumn(
                                        day: day,
                                        context: context,
                                        width: dayWidth,
                                        hourHeight: hourHeight,
                                        now: now,
                                        onSelectBlock: onSelectBlock
                                    )
                                }
                            }
                            .frame(width: totalDayWidth, alignment: .leading)
                            .overlay {
                                if let editor {
                                    CalendarGridEditingLayer(
                                        editor: editor,
                                        geometry: gridGeometry,
                                        context: context,
                                        gridPoint: gridPoint,
                                        now: now
                                    )
                                }
                            }
                            .contentShape(Rectangle())
                            .gesture(pressGesture)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                gridFrame = $0
                                followFinger()
                            }
                        }
                        .gesture(pinchGesture)
                        .scrollDisabled(zoomAtPinchStart != nil)
                        .scrollPosition($verticalPosition)
                        .onScrollGeometryChange(for: CGFloat.self) { scrollGeometry in
                            max(
                                0,
                                scrollGeometry.contentOffset.y
                                    + scrollGeometry.contentInsets.top
                            )
                        } action: { _, newOffset in
                            if abs(verticalOffset - newOffset) > 0.5 {
                                verticalOffset = newOffset
                            }
                        }
                        .frame(
                            width: totalDayWidth,
                            height: timelineHeight(in: geometry.size)
                        )
                        .scrollIndicators(.visible)
                        .accessibilityLabel("주간 시간 일정")
                        .accessibilityIdentifier("scheduleCalendar.week.timedVerticalScroll")
                    }
                    .frame(width: totalDayWidth)
                }
                .scrollIndicators(.visible)
                // The selected date's column is the first one. Without the anchor nothing said where the
                // date sits, so the scroll could stop a column short, or part of one, once the loaded days
                // had changed (2026-11-23).
                .scrollPosition(id: $horizontalAnchor, anchor: .leading)
                .scrollTargetBehavior(.viewAligned)
                .onScrollPhaseChange { _, newPhase in
                    // The date held back in `onChange(of: horizontalAnchor)`.
                    guard newPhase == .idle, let date = dateToReportAtRest else { return }
                    dateToReportAtRest = nil
                    if date != selectedDateKey { onVisibleDateChange(date) }
                }
                .accessibilityLabel("주간 날짜와 일정")
                .accessibilityIdentifier("scheduleCalendar.week.horizontalScroll")
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    viewport = CGRect(
                        x: frame.minX,
                        y: frame.minY + headerHeight,
                        width: frame.width,
                        height: max(frame.height - headerHeight, 0)
                    )
                }
                .task(id: editor?.isInteracting == true) { await followEdges() }
            }
        }
        .onAppear {
            // The anchor is nil on every opening (see onDisappear), so this is a change, and the scroll
            // goes to the selected date's column (2026-11-23).
            horizontalAnchor = selectedDateKey
            if verticalOffset > 0 {
                verticalPosition.scrollTo(y: verticalOffset)
            } else {
                // The first time, the hour the Day view opens on, not midnight (2026-11-20).
                let hour = DayCalendarInitialScrollPolicy.initialHour(
                    for: presentation.days.first { $0.dateKey == selectedDateKey },
                    context: context,
                    referenceNow: now()
                )
                verticalPosition.scrollTo(y: CGFloat(hour) * hourHeight)
            }
        }
        .onDisappear {
            // The host keeps the anchor while 일 or 월 is shown. A new scroll starts at its first column
            // wherever the anchor is, and assigning the date the anchor already held moved nothing: 주
            // opened again on the same date with that date third (2026-11-23).
            horizontalAnchor = nil
        }
        .onChange(of: selectedDateKey) {
            dateToReportAtRest = nil
            // The arrows, 오늘, and a picked date have the view model load the days around the date, and
            // those replace the loaded days a moment later. A slide that was still running then ended
            // where its offset showed other dates, a week off, so the scroll goes at once (2026-11-23).
            horizontalAnchor = selectedDateKey
        }
        .onChange(of: horizontalAnchor) { _, newAnchor in
            dateToReportAtRest = nil
            guard let newAnchor, newAnchor != selectedDateKey else { return }
            // The view model loads the days around a date in the first or last loaded week. Replaced
            // under a scroll that was still moving, the same offset named a date two weeks on, which
            // was reported in turn, week after week (2026-11-23). So such a date waits for the scroll
            // to rest.
            if isInOuterWeek(newAnchor) {
                dateToReportAtRest = newAnchor
            } else {
                onVisibleDateChange(newAnchor)
            }
        }
    }

    /// The first or the last of the loaded weeks, where the view model loads the days around a date.
    private func isInOuterWeek(_ date: ScheduleCalendarDateKey) -> Bool {
        guard let index = presentation.days.firstIndex(where: { $0.dateKey == date }) else { return true }
        return index < 7 || index >= presentation.days.count - 7
    }

    private var labelWidth: CGFloat {
        WeekCalendarMetrics.labelWidth(for: dynamicTypeSize)
    }

    private var totalDayWidth: CGFloat {
        dayWidth * CGFloat(presentation.days.count)
    }

    /// Where the first 메모 bar starts: under the date button.
    private var memoLaneTop: CGFloat {
        WeekCalendarMetrics.headerInset + dateRowHeight + WeekCalendarMetrics.headerSpacing
    }

    /// The date button, the two rows of 메모 bars, and the count of the ones that do not fit. It is
    /// 116pt at the standard text size.
    private var headerHeight: CGFloat {
        memoLaneTop + WeekCalendarMetrics.memoLaneHeight + WeekCalendarMetrics.headerSpacing
            + hiddenCountHeight + WeekCalendarMetrics.headerBottomInset
    }

    private func timelineHeight(in size: CGSize) -> CGFloat {
        max(hourHeight * 3, size.height - headerHeight - 1)
    }

    private func fixedLabelColumn(timelineHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text("메모")
                .font(.marune(.caption2))
                .foregroundStyle(MaruneVisualFoundation.secondary)
                .frame(width: labelWidth, height: headerHeight, alignment: .bottom)
                .offset(y: -8)
                .accessibilityIdentifier("scheduleCalendar.week.allDayRail")
            Divider().overlay(MaruneVisualFoundation.border.opacity(0.45))
            hourRail(height: timelineHeight)
        }
        .frame(width: labelWidth)
        .zIndex(1)
    }

    private func hourRail(height: CGFloat) -> some View {
        // The current time sits on the rail as in the Day view, ticking with the status bar.
        TimelineView(.everyMinute) { _ in
            let referenceNow = now()
            let currentMinute = currentMinute(referenceNow)
            let hiddenHour = currentMinute.flatMap {
                MaruneTimelineClock.hiddenHour(atMinuteOfDay: $0, hours: 0..<24)
            }
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 0) {
                    ForEach(0..<24, id: \.self) { hour in
                        Text(String(format: "%02d:00", hour))
                            .font(.marune(.caption2).monospacedDigit())
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .opacity(hour == hiddenHour ? 0 : 1)
                            .frame(
                                width: labelWidth - 4,
                                height: hourHeight,
                                alignment: .topTrailing
                            )
                            .offset(y: -5)
                            .accessibilityLabel("\(hour)시")
                            .accessibilityValue(String(format: "%02d:00", hour))
                            .accessibilityIdentifier("scheduleCalendar.week.hour.\(hour)")
                    }
                }

                if let currentMinute {
                    let time = ScheduleCalendarPresentationText.time(referenceNow, calendar: context.calendar)
                    Text(time)
                        .font(.marune(.caption2, weight: .bold).monospacedDigit())
                        .foregroundStyle(MaruneVisualFoundation.amber)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.trailing, 4)
                        .offset(y: CGFloat(currentMinute / 60) * hourHeight - 5)
                        .accessibilityLabel("현재 시간 \(time)")
                        .accessibilityIdentifier("scheduleCalendar.week.currentTime")
                }

                CalendarGridMinuteMark(
                    minute: editor?.markedMinute(calendar: context.calendar),
                    hourHeight: hourHeight
                )
                .padding(.trailing, 4)
            }
            .offset(y: -verticalOffset)
        }
        .frame(width: labelWidth, height: height, alignment: .topTrailing)
        .clipped()
        .background(MaruneVisualFoundation.midnight.opacity(0.35))
        .zIndex(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("24시간 시간축")
        .accessibilityIdentifier("scheduleCalendar.week.hourRail")
    }

    // MARK: Editing

    private var gridGeometry: CalendarGridGeometry {
        CalendarGridGeometry(
            days: presentation.days,
            originX: 0,
            columnWidth: dayWidth,
            leadingInset: 3,
            trailingInset: 3,
            columnSpacing: 2,
            hourHeight: hourHeight
        )
    }

    private func gridPoint(_ global: CGPoint) -> CalendarGridPoint? {
        gridGeometry.point(
            at: CGPoint(x: global.x - gridFrame.minX, y: global.y - gridFrame.minY),
            calendar: context.calendar
        )
    }

    private var pressGesture: CalendarGridPressGesture {
        CalendarGridPressGesture(
            minimumDuration: 0.35,
            isEnabled: editor != nil,
            began: { touch in
                guard let editor, let point = gridPoint(touch.global) else { return }
                editor.press(
                    on: gridGeometry.block(at: touch.local, context: context),
                    at: point,
                    finger: touch.global,
                    now: now(),
                    calendar: context.calendar
                )
            },
            changed: { touch in
                guard let point = gridPoint(touch.global) else { return }
                editor?.move(to: point, finger: touch.global, now: now(), calendar: context.calendar)
            },
            ended: { completed in
                completed ? editor?.release(calendar: context.calendar) : editor?.cancelTouch()
            }
        )
    }

    private var pinchGesture: CalendarGridPinchGesture {
        CalendarGridPinchGesture(
            began: {
                zoomAtPinchStart = zoom
                editor?.beginPinch()
            },
            changed: { scale, center in
                guard let start = zoomAtPinchStart else { return }
                let value = CalendarGridZoom.clamped(start * scale)
                // The hour between the fingers stays between them.
                let fingers = center.y - viewport.minY
                let hours = (verticalOffset + fingers) / hourHeight
                zoom = value
                verticalPosition.scrollTo(y: max(hours * 56 * CGFloat(value) - fingers, 0))
            },
            ended: {
                zoomAtPinchStart = nil
                editor?.endPinch()
            }
        )
    }

    /// The grid moved under a finger that did not: what it holds moves with the grid.
    private func followFinger() {
        guard let editor, editor.isInteracting, let finger = editor.finger,
              let point = gridPoint(finger) else { return }
        editor.move(to: point, finger: nil, now: now(), calendar: context.calendar)
    }

    /// A finger held near an edge scrolls the hours, and near a side, after half a second, a day.
    private func followEdges() async {
        var sideSince: Date?
        while !Task.isCancelled, let editor, editor.isInteracting {
            try? await Task.sleep(for: .milliseconds(16))
            guard let finger = editor.finger else { continue }
            let step = CalendarGridAutoScroll.step(finger.y, from: viewport.minY, to: viewport.maxY)
            if step != 0 {
                let limit = max(hourHeight * 24 - viewport.height, 0)
                verticalPosition.scrollTo(y: min(max(verticalOffset + step, 0), limit))
            }
            let side = CalendarGridAutoScroll.side(finger.x, from: viewport.minX, to: viewport.maxX)
            guard side != 0 else {
                sideSince = nil
                continue
            }
            let since = sideSince ?? Date()
            sideSince = since
            if Date().timeIntervalSince(since) >= CalendarGridAutoScroll.sideDelay {
                sideSince = Date()
                moveColumn(by: side)
            }
        }
    }

    private func moveColumn(by offset: Int) {
        guard let anchor = horizontalAnchor ?? Optional(selectedDateKey),
              let index = presentation.days.firstIndex(where: { $0.dateKey == anchor }),
              presentation.days.indices.contains(index + offset) else { return }
        horizontalAnchor = presentation.days[index + offset].dateKey
    }

    /// The wall-clock minute of `referenceNow` while today is one of the days shown; nil otherwise.
    private func currentMinute(_ referenceNow: Date) -> Double? {
        guard let today = presentation.days.first(where: {
            context.isToday($0.date, now: referenceNow)
        }) else { return nil }
        return CalendarLayoutEngine.wallClockMinute(
            referenceNow,
            dayInterval: context.dayInterval(containing: today.date),
            calendar: context.calendar,
            isEnd: false
        )
    }
}

enum WeekCalendarMetrics {
    static let regularLabelWidth: CGFloat = 46
    static let accessibilityLabelWidth: CGFloat = 76

    /// The date header's space around its parts, and the 메모 bars it holds: two rows of 26pt bars
    /// 5pt apart, as the compact cards were laid out before the bars (2026-11-20).
    static let headerInset: CGFloat = 4
    static let headerSpacing: CGFloat = 5
    static let headerBottomInset: CGFloat = 3
    /// Each day's column keeps 4pt clear on both sides; a bar keeps it where the 메모 starts or ends.
    static let columnInset: CGFloat = 4
    static let memoBarHeight: CGFloat = 26
    static let memoLaneHeight: CGFloat = CGFloat(MemoBarLayout.visibleRows) * memoBarHeight
        + CGFloat(MemoBarLayout.visibleRows - 1) * headerSpacing

    static func labelWidth(for dynamicTypeSize: DynamicTypeSize) -> CGFloat {
        switch dynamicTypeSize {
        case .xSmall, .small, .medium, .large:
            regularLabelWidth
        case .xLarge:
            50
        case .xxLarge:
            54
        case .xxxLarge:
            58
        default:
            accessibilityLabelWidth
        }
    }
}

private struct WeekDayHeaderColumn: View {
    let day: ScheduleCalendarDayPresentation
    let isSelected: Bool
    let calendar: Calendar
    let width: CGFloat
    let height: CGFloat
    let dateRowHeight: CGFloat
    /// How many of the day's 메모 sit below the two drawn rows of bars.
    let hiddenMemoCount: Int
    let hiddenCountHeight: CGFloat
    let onSelectDay: (Date) -> Void

    var body: some View {
        VStack(spacing: WeekCalendarMetrics.headerSpacing) {
            Button {
                onSelectDay(day.date)
            } label: {
                Text(ScheduleCalendarPresentationText.dayHeader(day.date, calendar: calendar))
                    .font(.marune(.subheadline, weight: isSelected ? .bold : .medium))
                    .foregroundStyle(
                        isSelected ? MaruneVisualFoundation.amber : MaruneVisualFoundation.text
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: dateRowHeight)
                    .background(
                        isSelected ? MaruneVisualFoundation.amber.opacity(0.12) : Color.clear,
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                "\(ScheduleCalendarPresentationText.dateTitle(day.date, calendar: calendar)), 일간 보기"
            )
            .accessibilityIdentifier("scheduleCalendar.week.day.\(day.dateKey.canonicalValue)")

            // Where the 메모 bars of the week are drawn, over this space (WeekMemoBarLayer). The
            // element stands for the day's lane and says how many 메모 the day has.
            Color.clear
                .frame(height: WeekCalendarMetrics.memoLaneHeight)
                .accessibilityElement()
                .accessibilityLabel("메모 \(day.allDayBlocks.count)개")
                .accessibilityIdentifier(
                    "scheduleCalendar.week.allDayLane.\(day.dateKey.canonicalValue)"
                )
                .accessibilityHidden(day.allDayBlocks.isEmpty)

            if hiddenMemoCount > 0 {
                Text("+ \(hiddenMemoCount)개")
                    .font(.marune(.caption2))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                    .frame(height: hiddenCountHeight)
                    .accessibilityLabel("메모 \(hiddenMemoCount)개 더 있음")
            }
        }
        .padding(.horizontal, WeekCalendarMetrics.columnInset)
        .padding(.vertical, WeekCalendarMetrics.headerInset)
        .frame(width: width, height: height, alignment: .top)
        .overlay(alignment: .trailing) {
            Divider().overlay(MaruneVisualFoundation.border.opacity(0.45))
        }
    }
}

/// The 메모 bars of the loaded days, drawn as one layer across the date header so that a bar can
/// cross days (2026-11-20). Each sits where the compact cards sat: under the date button, 26pt high,
/// 5pt apart. A tap on a bar opens the 메모's detail.
private struct WeekMemoBarLayer: View {
    let run: ScheduleMemoRun
    let calendar: Calendar
    let dayWidth: CGFloat
    let top: CGFloat
    let onSelectBlock: (ScheduleCalendarBlockPresentation) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(run.layout.drawnBars) { bar in
                if let item = run.item(for: bar) {
                    // An end where the 메모 goes on past the loaded days runs to the edge.
                    let leading = bar.startsHere ? WeekCalendarMetrics.columnInset : 0
                    let trailing = bar.endsHere ? WeekCalendarMetrics.columnInset : 0
                    ScheduleMemoBar(
                        item: item,
                        bar: bar,
                        scale: .week,
                        calendar: calendar,
                        identifier: "scheduleCalendar.week.memoBar.\(item.id.uuidString)",
                        action: { onSelectBlock(item) }
                    )
                    .frame(
                        width: CGFloat(bar.dayCount) * dayWidth - leading - trailing,
                        height: WeekCalendarMetrics.memoBarHeight
                    )
                    .offset(
                        x: CGFloat(bar.firstDay) * dayWidth + leading,
                        y: top + CGFloat(bar.row)
                            * (WeekCalendarMetrics.memoBarHeight + WeekCalendarMetrics.headerSpacing)
                    )
                }
            }
        }
    }
}

private struct WeekDayTimelineColumn: View {
    let day: ScheduleCalendarDayPresentation
    let context: ScheduleCalendarContext
    let width: CGFloat
    let hourHeight: CGFloat
    let now: @Sendable () -> Date
    let onSelectBlock: (ScheduleCalendarBlockPresentation) -> Void
    @Environment(CalendarGridEditor.self) private var editor: CalendarGridEditor?

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { _ in
                    Rectangle()
                        .fill(MaruneVisualFoundation.border.opacity(0.7))
                        .frame(height: 0.5)
                        .frame(height: hourHeight, alignment: .top)
                }
            }

            ScheduleCalendarRecurringLayer(
                day: day,
                context: context,
                contentWidth: width - 6,
                hourHeight: hourHeight
            )
            .offset(x: 3)

            ForEach(layouts) { layout in
                if let item = itemsByID[layout.id] {
                    let frame = CalendarLayoutEngine.frame(
                        for: layout,
                        contentWidth: width - 6,
                        hourHeight: hourHeight,
                        columnSpacing: 2
                    )
                    ScheduleBlockCard(
                        item: item,
                        calendar: context.calendar,
                        compact: Self.isCompact(frame),
                        fillsAvailableHeight: true
                    ) {
                        onSelectBlock(item)
                    }
                    .opacity(editor?.opacity(of: item.id) ?? 1)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX + 3, y: frame.minY)
                }
            }

            currentTimeLine
        }
        .frame(width: width, height: hourHeight * 24)
        .overlay(alignment: .trailing) {
            Divider().overlay(MaruneVisualFoundation.border.opacity(0.45))
        }
    }

    private static func isCompact(_ frame: CGRect) -> Bool {
        frame.height + 2 * CalendarLayoutEngine.verticalInset < 44
    }

    /// The Day view's marker on today's column: an amber dot and a 1pt line.
    private var currentTimeLine: some View {
        TimelineView(.everyMinute) { _ in
            let referenceNow = now()
            if context.isToday(day.date, now: referenceNow) {
                let minute = CalendarLayoutEngine.wallClockMinute(
                    referenceNow,
                    dayInterval: context.dayInterval(containing: day.date),
                    calendar: context.calendar,
                    isEnd: false
                )
                HStack(spacing: 0) {
                    Circle()
                        .fill(MaruneVisualFoundation.amber)
                        .frame(width: 7, height: 7)
                    Rectangle()
                        .fill(MaruneVisualFoundation.amber)
                        .frame(height: 1)
                }
                .offset(y: CGFloat(minute / 60) * hourHeight - 3)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private var layouts: [CalendarTimedBlockLayout] {
        CalendarLayoutEngine.layout(
            day.timedBlocks.map {
                CalendarLayoutInput(
                    id: $0.id,
                    start: $0.block.plannedStart,
                    end: $0.block.plannedEnd
                )
            },
            dayInterval: context.dayInterval(containing: day.date),
            calendar: context.calendar,
            minimumDisplayMinutes: CalendarLayoutEngine.minimumDisplayMinutes(hourHeight: hourHeight)
        )
    }

    private var itemsByID: [UUID: ScheduleCalendarBlockPresentation] {
        Dictionary(uniqueKeysWithValues: day.timedBlocks.map { ($0.id, $0) })
    }
}
