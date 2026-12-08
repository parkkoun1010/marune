import SwiftUI

struct DayTimelineView: View {
    let day: ScheduleCalendarDayPresentation
    let context: ScheduleCalendarContext
    let now: @Sendable () -> Date
    let accessibilityIdentifier: String
    let onSelectBlock: (ScheduleCalendarBlockPresentation) -> Void

    @State private var horizontalAnchor: ScheduleCalendarDateKey?
    @State private var verticalOffset: CGFloat?

    init(
        day: ScheduleCalendarDayPresentation,
        context: ScheduleCalendarContext,
        now: @escaping @Sendable () -> Date,
        accessibilityIdentifier: String = "scheduleCalendar.day.timeline",
        onSelectBlock: @escaping (ScheduleCalendarBlockPresentation) -> Void
    ) {
        self.day = day
        self.context = context
        self.now = now
        self.accessibilityIdentifier = accessibilityIdentifier
        self.onSelectBlock = onSelectBlock
    }

    var body: some View {
        DayTimelinePagerView(
            days: [day],
            selectedDateKey: day.dateKey,
            context: context,
            now: now,
            accessibilityIdentifier: accessibilityIdentifier,
            horizontalAnchor: $horizontalAnchor,
            verticalOffset: $verticalOffset,
            onVisibleDateChange: { _ in },
            onPagingSettled: {},
            onSelectBlock: onSelectBlock
        )
    }
}

struct DayTimelinePagerView: View {
    let days: [ScheduleCalendarDayPresentation]
    let selectedDateKey: ScheduleCalendarDateKey
    let context: ScheduleCalendarContext
    let now: @Sendable () -> Date
    let accessibilityIdentifier: String
    let onVisibleDateChange: (ScheduleCalendarDateKey) -> Void
    let onPagingSettled: () -> Void
    let onSelectBlock: (ScheduleCalendarBlockPresentation) -> Void

    @Binding private var horizontalAnchor: ScheduleCalendarDateKey?
    @Binding private var verticalOffset: CGFloat?
    @State private var verticalPosition = ScrollPosition(edge: .top)
    @State private var hasInitializedVerticalViewport = false
    @Environment(CalendarGridEditor.self) private var editor: CalendarGridEditor?
    @AppStorage(CalendarGridZoom.storageKey) private var zoom = 1.0
    /// Where the hours and the part of them on screen are, in the screen's space, so a finger that
    /// moves outside them, or scrolls them, still reads as a time.
    @State private var gridFrame = CGRect.zero
    @State private var viewport = CGRect.zero
    @State private var zoomAtPinchStart: Double?

    private var hourHeight: CGFloat { DayCalendarMetrics.hourHeight * CGFloat(zoom) }
    private var timelineHeight: CGFloat { hourHeight * 24 }

    init(
        days: [ScheduleCalendarDayPresentation],
        selectedDateKey: ScheduleCalendarDateKey,
        context: ScheduleCalendarContext,
        now: @escaping @Sendable () -> Date,
        accessibilityIdentifier: String = "scheduleCalendar.day.timeline",
        horizontalAnchor: Binding<ScheduleCalendarDateKey?>,
        verticalOffset: Binding<CGFloat?>,
        onVisibleDateChange: @escaping (ScheduleCalendarDateKey) -> Void,
        onPagingSettled: @escaping () -> Void,
        onSelectBlock: @escaping (ScheduleCalendarBlockPresentation) -> Void
    ) {
        self.days = days
        self.selectedDateKey = selectedDateKey
        self.context = context
        self.now = now
        self.accessibilityIdentifier = accessibilityIdentifier
        _horizontalAnchor = horizontalAnchor
        _verticalOffset = verticalOffset
        self.onVisibleDateChange = onVisibleDateChange
        self.onPagingSettled = onPagingSettled
        self.onSelectBlock = onSelectBlock
    }

    var body: some View {
        GeometryReader { geometry in
            let pageWidth = max(geometry.size.width - DayCalendarMetrics.railWidth, 1)

            ScrollView(.vertical) {
                hours(pageWidth)
            }
            .gesture(pinchGesture)
            .scrollDisabled(zoomAtPinchStart != nil)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { viewport = $0 }
            .task(id: editor?.isInteracting == true) { await followEdges() }
            .scrollPosition($verticalPosition)
            .onScrollGeometryChange(for: CGFloat.self) { scrollGeometry in
                max(
                    0,
                    scrollGeometry.contentOffset.y
                        + scrollGeometry.contentInsets.top
                )
            } action: { _, newOffset in
                guard hasInitializedVerticalViewport else { return }
                if abs((verticalOffset ?? newOffset) - newOffset) > 0.5 {
                    verticalOffset = newOffset
                }
            }
            .defaultScrollAnchor(.top)
            .accessibilityLabel("일간 시간표")
            .accessibilityHint("위아래로 쓸어서 시간대를 옮겨요")
            .accessibilityIdentifier(accessibilityIdentifier)
        }
        .task {
            guard !hasInitializedVerticalViewport else { return }
            await Task.yield()
            let targetOffset = verticalOffset ?? DayCalendarInitialScrollPolicy.initialOffset(
                for: selectedDay,
                context: context,
                referenceNow: now(),
                hourHeight: hourHeight
            )
            verticalPosition.scrollTo(y: targetOffset)
            verticalOffset = targetOffset
            hasInitializedVerticalViewport = true
        }
        .onAppear {
            synchronizeAnchor(animated: false)
        }
        .onChange(of: selectedDateKey) {
            synchronizeAnchor(animated: true)
        }
        .onChange(of: dayKeys) {
            synchronizeAnchor(animated: false)
        }
        .onChange(of: horizontalAnchor) { _, newAnchor in
            guard let newAnchor, newAnchor != selectedDateKey else { return }
            onVisibleDateChange(newAnchor)
        }
    }

    /// The rail of hours and the pages of days beside it, with what is being edited over both.
    private func hours(_ pageWidth: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            DayHourRail(
                selectedDay: selectedDay,
                context: context,
                now: now,
                hourHeight: hourHeight
            )
            pages(pageWidth)
        }
        .frame(height: timelineHeight, alignment: .top)
        .overlay { editingLayer(pageWidth) }
        .contentShape(Rectangle())
        .gesture(pressGesture(pageWidth: pageWidth))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
            gridFrame = $0
            followFinger(pageWidth: pageWidth)
        }
        .onChange(of: selectedDateKey) { followFinger(pageWidth: pageWidth) }
    }

    private func pages(_ pageWidth: CGFloat) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(days) { day in
                    DayTimelineCanvas(
                        day: day,
                        context: context,
                        now: now,
                        isSelected: day.dateKey == selectedDateKey,
                        hourHeight: hourHeight,
                        onSelectBlock: onSelectBlock
                    )
                    .frame(width: pageWidth, height: timelineHeight)
                    .id(day.dateKey)
                }
            }
            .scrollTargetLayout()
        }
        .frame(width: pageWidth, height: timelineHeight)
        .scrollIndicators(.hidden)
        .scrollPosition(id: $horizontalAnchor)
        .scrollTargetBehavior(.paging)
        .onScrollPhaseChange { _, newPhase in
            if newPhase == .idle {
                onPagingSettled()
            }
        }
        .accessibilityLabel("일간 날짜 페이지")
        .accessibilityHint("좌우로 쓸어서 날을 넘겨요")
        .accessibilityIdentifier("scheduleCalendar.day.pager")
    }

    @ViewBuilder
    private func editingLayer(_ pageWidth: CGFloat) -> some View {
        if let editor {
            CalendarGridEditingLayer(
                editor: editor,
                geometry: gridGeometry(pageWidth),
                context: context,
                gridPoint: { gridPoint($0, pageWidth: pageWidth) },
                now: now
            )
        }
    }

    private var dayKeys: [ScheduleCalendarDateKey] {
        days.map(\.dateKey)
    }

    private var selectedDay: ScheduleCalendarDayPresentation? {
        days.first { $0.dateKey == selectedDateKey }
    }

    // MARK: Editing

    /// The day on screen, beside its hours.
    private func gridGeometry(_ pageWidth: CGFloat) -> CalendarGridGeometry {
        CalendarGridGeometry(
            days: selectedDay.map { [$0] } ?? [],
            originX: DayCalendarMetrics.railWidth,
            columnWidth: pageWidth,
            leadingInset: 0,
            trailingInset: DayCalendarMetrics.trailingContentInset,
            columnSpacing: 3,
            hourHeight: hourHeight
        )
    }

    private func gridPoint(_ global: CGPoint, pageWidth: CGFloat) -> CalendarGridPoint? {
        gridGeometry(pageWidth).point(
            at: CGPoint(x: global.x - gridFrame.minX, y: global.y - gridFrame.minY),
            calendar: context.calendar
        )
    }

    private func pressGesture(pageWidth: CGFloat) -> CalendarGridPressGesture {
        CalendarGridPressGesture(
            minimumDuration: 0.35,
            isEnabled: editor != nil,
            began: { touch in
                guard let editor, touch.local.x >= DayCalendarMetrics.railWidth,
                      let point = gridPoint(touch.global, pageWidth: pageWidth) else { return }
                editor.press(
                    on: gridGeometry(pageWidth).block(at: touch.local, context: context),
                    at: point,
                    finger: touch.global,
                    now: now(),
                    calendar: context.calendar
                )
            },
            changed: { touch in
                guard let point = gridPoint(touch.global, pageWidth: pageWidth) else { return }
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
                let hours = ((verticalOffset ?? 0) + fingers) / hourHeight
                zoom = value
                verticalPosition.scrollTo(
                    y: max(hours * DayCalendarMetrics.hourHeight * CGFloat(value) - fingers, 0)
                )
            },
            ended: {
                zoomAtPinchStart = nil
                editor?.endPinch()
            }
        )
    }

    /// The grid moved under a finger that did not, or the page turned: what it holds follows.
    private func followFinger(pageWidth: CGFloat) {
        guard let editor, editor.isInteracting, let finger = editor.finger,
              let point = gridPoint(finger, pageWidth: pageWidth) else { return }
        editor.move(to: point, finger: nil, now: now(), calendar: context.calendar)
    }

    /// A finger held near an edge scrolls the hours, and near a side, after half a second, turns the
    /// day, as in Apple Calendar.
    private func followEdges() async {
        var sideSince: Date?
        while !Task.isCancelled, let editor, editor.isInteracting {
            try? await Task.sleep(for: .milliseconds(16))
            guard let finger = editor.finger else { continue }
            let step = CalendarGridAutoScroll.step(finger.y, from: viewport.minY, to: viewport.maxY)
            if step != 0 {
                let limit = max(timelineHeight - viewport.height, 0)
                verticalPosition.scrollTo(y: min(max((verticalOffset ?? 0) + step, 0), limit))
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
                turnDay(by: side)
            }
        }
    }

    private func turnDay(by offset: Int) {
        guard let index = dayKeys.firstIndex(of: selectedDateKey),
              dayKeys.indices.contains(index + offset) else { return }
        onVisibleDateChange(dayKeys[index + offset])
    }

    private func synchronizeAnchor(animated: Bool) {
        guard dayKeys.contains(selectedDateKey), horizontalAnchor != selectedDateKey else {
            return
        }
        if animated {
            withAnimation(.snappy) {
                horizontalAnchor = selectedDateKey
            }
        } else {
            horizontalAnchor = selectedDateKey
        }
    }
}

enum DayCalendarInitialScrollPolicy {
    static func initialHour(
        for day: ScheduleCalendarDayPresentation?,
        context: ScheduleCalendarContext,
        referenceNow: Date
    ) -> Int {
        guard let day else { return 8 }
        if context.isToday(day.date, now: referenceNow) {
            return max(context.calendar.component(.hour, from: referenceNow) - 2, 0)
        }
        // A block carried over from the night before is not where the day starts: its start
        // hour belongs to the previous day and would open the view at its bottom.
        let dayStart = context.dayInterval(containing: day.date).start
        if let first = day.timedBlocks.first(where: { $0.block.plannedStart >= dayStart }) {
            return max(context.calendar.component(.hour, from: first.block.plannedStart) - 1, 0)
        }
        return 8
    }

    static func initialOffset(
        for day: ScheduleCalendarDayPresentation?,
        context: ScheduleCalendarContext,
        referenceNow: Date,
        hourHeight: CGFloat = DayCalendarMetrics.hourHeight
    ) -> CGFloat {
        CGFloat(initialHour(for: day, context: context, referenceNow: referenceNow)) * hourHeight
    }
}

private struct DayHourRail: View {
    let selectedDay: ScheduleCalendarDayPresentation?
    let context: ScheduleCalendarContext
    let now: @Sendable () -> Date
    let hourHeight: CGFloat
    @Environment(CalendarGridEditor.self) private var editor: CalendarGridEditor?

    var body: some View {
        // The clock ticks on the minute boundary, with the status bar (2026-11-14).
        TimelineView(.everyMinute) { _ in
            let referenceNow = now()
            let currentMinute = currentMinute(referenceNow)
            // The hour label within 12 minutes of the current time makes room for it.
            let hiddenHour = currentMinute.flatMap {
                MaruneTimelineClock.hiddenHour(atMinuteOfDay: $0, hours: 0..<24)
            }
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 0) {
                    ForEach(0..<24, id: \.self) { hour in
                        Text(String(format: "%02d:00", hour))
                            .font(.marune(.caption2).monospacedDigit())
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                            // One line at any text size (2026-11-20): large text wrapped "09:00".
                            .lineLimit(1)
                            .minimumScaleFactor(DayCalendarMetrics.railMinimumScaleFactor)
                            .opacity(hour == hiddenHour ? 0 : 1)
                            .frame(
                                width: DayCalendarMetrics.railWidth - 8,
                                height: hourHeight,
                                alignment: .topTrailing
                            )
                            .offset(y: -6)
                            .accessibilityLabel("\(hour)시")
                            .accessibilityValue(String(format: "%02d:00", hour))
                            .accessibilityIdentifier("scheduleCalendar.day.hour.\(hour)")
                    }
                }

                if let currentMinute {
                    let time = ScheduleCalendarPresentationText.time(referenceNow, calendar: context.calendar)
                    Text(time)
                        .font(.marune(.caption2, weight: .bold).monospacedDigit())
                        .foregroundStyle(MaruneVisualFoundation.amber)
                        .lineLimit(1)
                        .minimumScaleFactor(DayCalendarMetrics.railMinimumScaleFactor)
                        .padding(.trailing, 4)
                        .offset(y: CGFloat(currentMinute / 60) * hourHeight - 6)
                        .accessibilityLabel("현재 시간 \(time)")
                        .accessibilityIdentifier("scheduleCalendar.day.currentTime")
                }

                CalendarGridMinuteMark(
                    minute: editor?.markedMinute(calendar: context.calendar),
                    hourHeight: hourHeight
                )
                .padding(.trailing, 8)
            }
        }
        .frame(
            width: DayCalendarMetrics.railWidth,
            height: hourHeight * 24,
            alignment: .topTrailing
        )
        .background(MaruneVisualFoundation.midnight.opacity(0.35))
        .zIndex(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("24시간 시간축")
        .accessibilityIdentifier("scheduleCalendar.day.hourRail")
    }

    /// The wall-clock minute of `referenceNow` when the selected day is today; nil otherwise.
    private func currentMinute(_ referenceNow: Date) -> Double? {
        guard let selectedDay, context.isToday(selectedDay.date, now: referenceNow) else { return nil }
        return CalendarLayoutEngine.wallClockMinute(
            referenceNow,
            dayInterval: context.dayInterval(containing: selectedDay.date),
            calendar: context.calendar,
            isEnd: false
        )
    }
}

private struct DayTimelineCanvas: View {
    let day: ScheduleCalendarDayPresentation
    let context: ScheduleCalendarContext
    let now: @Sendable () -> Date
    let isSelected: Bool
    let hourHeight: CGFloat
    let onSelectBlock: (ScheduleCalendarBlockPresentation) -> Void
    @Environment(CalendarGridEditor.self) private var editor: CalendarGridEditor?
    @Environment(\.scheduleBlockRecordControl) private var recordControl

    var body: some View {
        ZStack(alignment: .topLeading) {
            hourGrid
            timedBlocks
            currentTimeIndicator

            if day.showsEmptyTimelineMessage {
                Text("이 날은 일정이 없어요.")
                    .font(.marune(.callout))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                    .frame(maxWidth: .infinity)
                    .offset(y: hourHeight * 8)
                    .accessibilityIdentifier(
                        isSelected
                            ? "scheduleCalendar.day.empty"
                            : "scheduleCalendar.day.empty.\(day.dateKey.canonicalValue)"
                    )
            }
        }
        .frame(height: hourHeight * 24)
    }

    private var hourGrid: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { _ in
                Rectangle()
                    .fill(MaruneVisualFoundation.border.opacity(0.7))
                    .frame(height: 0.5)
                    .frame(height: hourHeight, alignment: .top)
                    .padding(.trailing, DayCalendarMetrics.trailingContentInset)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var timedBlocks: some View {
        GeometryReader { geometry in
            let contentWidth = max(
                geometry.size.width - DayCalendarMetrics.trailingContentInset,
                1
            )
            ScheduleCalendarRecurringLayer(
                day: day,
                context: context,
                contentWidth: contentWidth,
                hourHeight: hourHeight
            )

            calendarItems(contentWidth: contentWidth)
        }
    }

    private func calendarItems(contentWidth: CGFloat) -> some View {
        let layouts = CalendarLayoutEngine.layout(
            day.timedBlocks.map {
                CalendarLayoutInput(
                    id: $0.id,
                    start: $0.block.plannedStart,
                    end: $0.block.plannedEnd
                )
            },
            dayInterval: context.dayInterval(containing: day.date),
            calendar: context.calendar,
            minimumDisplayMinutes: CalendarLayoutEngine.minimumDisplayMinutes(
                hourHeight: hourHeight
            )
        )
        let itemsByID = Dictionary(uniqueKeysWithValues: day.timedBlocks.map { ($0.id, $0) })

        return ForEach(layouts) { layout in
            if let item = itemsByID[layout.id] {
                let frame = CalendarLayoutEngine.frame(
                    for: layout,
                    contentWidth: contentWidth,
                    hourHeight: hourHeight
                )
                let record = recordControl?.make(item, frame.height)
                ScheduleBlockCard(
                    item: item,
                    calendar: context.calendar,
                    compact: Self.isCompact(frame),
                    fillsAvailableHeight: true,
                    showsExecutionStatus: record == nil
                ) {
                    onSelectBlock(item)
                }
                .overlay(alignment: .topTrailing) { record }
                .opacity(editor?.opacity(of: item.id) ?? 1)
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
            }
        }
    }

    /// Compared before the gap inset, so a block keeps its details at the slot size.
    private static func isCompact(_ frame: CGRect) -> Bool {
        frame.height + 2 * CalendarLayoutEngine.verticalInset < 38
    }

    @ViewBuilder
    private var currentTimeIndicator: some View {
        TimelineView(.everyMinute) { _ in
            let referenceNow = now()
            if context.isToday(day.date, now: referenceNow) {
                let interval = context.dayInterval(containing: day.date)
                let minute = CalendarLayoutEngine.wallClockMinute(
                    referenceNow,
                    dayInterval: interval,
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
                // A tap on the line reaches the block under it, as in Plan's timeline before.
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}
