import SwiftUI

struct ScheduleCalendarView: View {
    @Environment(\.maruneDirectAddRevision) private var directAddRevision
    @State private var viewModel: ScheduleCalendarViewModel
    @State private var selectedBlock: ScheduleCalendarBlockPresentation?
    private let dataSource: ScheduleCalendarDataSource
    private let now: @Sendable () -> Date
    private let onScheduleChanged: @MainActor () -> Void

    init(
        scheduleStore: ScheduleStoreActor,
        planningDataSource: PlanningCommandDataSource? = nil,
        initialDate: Date? = nil,
        initialMode: ScheduleCalendarMode = .day,
        calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = { Date() },
        onScheduleChanged: @escaping @MainActor () -> Void = {}
    ) {
        let dataSource = ScheduleCalendarDataSource(
            scheduleStore: scheduleStore,
            planningDataSource: planningDataSource,
            calendar: calendar,
            now: now
        )
        self.dataSource = dataSource
        self.now = now
        self.onScheduleChanged = onScheduleChanged
        _viewModel = State(
            initialValue: ScheduleCalendarViewModel(
                dataSource: dataSource,
                initialDate: initialDate,
                initialMode: initialMode,
                calendar: calendar,
                now: now
            )
        )
    }

    init(
        dataSource: ScheduleCalendarDataSource,
        initialDate: Date? = nil,
        initialMode: ScheduleCalendarMode = .day,
        calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = { Date() },
        onScheduleChanged: @escaping @MainActor () -> Void = {}
    ) {
        self.dataSource = dataSource
        self.now = now
        self.onScheduleChanged = onScheduleChanged
        _viewModel = State(
            initialValue: ScheduleCalendarViewModel(
                dataSource: dataSource,
                initialDate: initialDate,
                initialMode: initialMode,
                calendar: calendar,
                now: now
            )
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            ScheduleCalendarControls(viewModel: viewModel)
            Divider().overlay(MaruneVisualFoundation.border.opacity(0.45))
            ScheduleCalendarContent(
                viewModel: viewModel,
                now: now,
                onSelectBlock: { selectedBlock = $0 }
            )
        }
        .background { MaruneBackground() }
        .navigationTitle("캘린더")
        .navigationBarTitleDisplayMode(.inline)
        .maruneAddToolbar()
        .task {
            viewModel.start()
        }
        // The add sheet of a 관리 screen leaves this screen where it is, so it reads again.
        .onChange(of: directAddRevision) { _, _ in viewModel.reload() }
        .onDisappear {
            viewModel.cancelLoading()
        }
        .sheet(item: $selectedBlock) { item in
            ScheduleBlockDetailView(
                item: item,
                calendar: viewModel.context.calendar,
                cancelPlan: cancellationHandler,
                changeTime: dataSource.changeTime,
                releasePin: releaseHandler,
                changeCategory: dataSource.changeCategory,
                rename: dataSource.rename,
                changeMemoDates: dataSource.changeMemoDates,
                now: now,
                onChanged: {
                    selectedBlock = nil
                    viewModel.reload()
                    onScheduleChanged()
                }
            )
        }
    }

    private var cancellationHandler: (@Sendable (UUID, Date) async throws -> Void)? {
        guard let cancelPlan = dataSource.cancelPlan else { return nil }
        let currentDate = now
        return { blockID, expectedUpdatedAt in
            _ = try await cancelPlan(blockID, expectedUpdatedAt, currentDate())
        }
    }

    private var releaseHandler: (@Sendable (UUID, Date) async throws -> Void)? {
        guard let releasePin = dataSource.releasePin else { return nil }
        let currentDate = now
        return { blockID, expectedUpdatedAt in
            _ = try await releasePin(blockID, expectedUpdatedAt, currentDate())
        }
    }
}

/// The calendar's controls: `<` date `>` with the date picker, 일·주·월 with 오늘, and the way
/// back to the month. The Plan tab shows the same controls over the same view model (2026-11-20).
struct ScheduleCalendarControls: View {
    let viewModel: ScheduleCalendarViewModel
    @State private var showsDatePicker = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    viewModel.goPrevious()
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel(previousLabel)
                .accessibilityIdentifier("scheduleCalendar.previous")

                Button {
                    showsDatePicker = true
                } label: {
                    Text(viewModel.title)
                        .font(.marune(.headline))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("선택 날짜, \(viewModel.title)")
                .accessibilityHint("두 번 탭하면 날짜 선택기가 열려요")
                .accessibilityIdentifier("scheduleCalendar.dateTitle")

                Button {
                    viewModel.goNext()
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel(nextLabel)
                .accessibilityIdentifier("scheduleCalendar.next")
            }

            HStack {
                Picker(
                    "보기",
                    selection: Binding(
                        get: { viewModel.mode },
                        set: { viewModel.setMode($0) }
                    )
                ) {
                    ForEach(ScheduleCalendarMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("scheduleCalendar.mode")

                Button("오늘") {
                    viewModel.goToday()
                }
                .font(.marune(.callout, weight: .semibold))
                .accessibilityIdentifier("scheduleCalendar.today")
            }

            if viewModel.canReturnToMonth {
                Button {
                    viewModel.returnToMonth()
                } label: {
                    Label("월 보기로 돌아가기", systemImage: "arrow.uturn.backward")
                        .font(.marune(.subheadline, weight: .semibold))
                        .foregroundStyle(MaruneVisualFoundation.lavender)
                        .padding(.vertical, 6)
                }
                .accessibilityIdentifier("scheduleCalendar.returnToMonth")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .popover(isPresented: $showsDatePicker) {
            DatePicker(
                "날짜 선택",
                selection: Binding(
                    get: { viewModel.selectedDate },
                    set: { viewModel.selectDate($0) }
                ),
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .padding()
            .presentationCompactAdaptation(.popover)
            .accessibilityIdentifier("scheduleCalendar.datePicker")
        }
    }

    private var previousLabel: String {
        switch viewModel.mode {
        case .day: "이전 날"
        case .week: "이전 주"
        case .month: "이전 달"
        case .year: "이전 해"
        }
    }

    private var nextLabel: String {
        switch viewModel.mode {
        case .day: "다음 날"
        case .week: "다음 주"
        case .month: "다음 달"
        case .year: "다음 해"
        }
    }
}

/// The day, week, month, or year the view model shows, with its loading and error states. It
/// fills the height it is given; the Day, Week, Month, and Year views scroll inside it.
struct ScheduleCalendarContent: View {
    let viewModel: ScheduleCalendarViewModel
    let now: @Sendable () -> Date
    /// What 다시 시도 runs; the view model's reload when nil.
    var onRetry: (() -> Void)? = nil
    /// Lets 일 and 주 be edited in place; nil where they only show.
    var editing: CalendarGridEditing? = nil
    let onSelectBlock: (ScheduleCalendarBlockPresentation) -> Void

    @State private var editor = CalendarGridEditor()

    @State private var dayHorizontalAnchor: ScheduleCalendarDateKey?
    @State private var dayVerticalOffset: CGFloat?
    @State private var weekHorizontalAnchor: ScheduleCalendarDateKey?
    @State private var weekVerticalOffset: CGFloat = 0
    @State private var monthHorizontalAnchor: ScheduleCalendarDateKey?

    var body: some View {
        content
            .environment(editing == nil ? nil : editor)
            .onAppear { editor.editing = editing }
            .onChange(of: viewModel.presentation) { editor.didRead() }
            .onChange(of: viewModel.mode) { editor.drop() }
            .overlay(alignment: .bottom) {
                if let notice = editor.notice {
                    CalendarGridNoticeBar(notice: notice) { editor.undoLast() }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: editor.notice)
            .alert(
                "보호 일정과 겹쳐요",
                isPresented: Binding(
                    get: { editor.pendingReview != nil },
                    set: { if !$0 { editor.pendingReview = nil } }
                ),
                presenting: editor.pendingReview
            ) { pending in
                Button("바꾸기") { editor.confirm(pending, calendar: viewModel.context.calendar) }
                Button("취소", role: .cancel) { editor.springBack() }
            } message: { pending in
                Text(ScheduleBlockTimeChangeText.overlap(pending.review))
            }
            .alert(
                editor.pendingCancel.map {
                    $0.category == .fixedEvent ? "\($0.block.title) 일정을 지울까요?" : "\($0.block.title) 계획을 취소할까요?"
                } ?? "",
                isPresented: Binding(
                    get: { editor.pendingCancel != nil },
                    set: { if !$0 { editor.pendingCancel = nil } }
                ),
                presenting: editor.pendingCancel
            ) { item in
                Button(item.category == .fixedEvent ? "삭제" : "계획 취소", role: .destructive) { editor.cancel(item) }
                Button("닫기", role: .cancel) {}
            }
    }

    @ViewBuilder
    private var content: some View {
        // A press that held a block or a day does not open it when it lets go.
        let onSelectBlock = { (item: ScheduleCalendarBlockPresentation) in
            if !editor.ownsTouch { self.onSelectBlock(item) }
        }
        if viewModel.mode == .year {
            YearCalendarView(
                months: YearCalendarMonth.year(
                    of: viewModel.monthAnchorDate,
                    today: now(),
                    context: viewModel.context
                ),
                onSelectMonth: { date in
                    // The month pager starts on the tapped month. Started on none, it can take its
                    // first page for the month in view (once on device, 2026-11-30).
                    monthHorizontalAnchor = ScheduleCalendarDateKey(
                        date: viewModel.context.monthAnchor(containing: date),
                        calendar: viewModel.context.calendar
                    )
                    viewModel.selectYearMonth(date)
                }
            )
        } else if let presentation = viewModel.presentation {
            ZStack(alignment: .topTrailing) {
                switch viewModel.mode {
                case .day:
                    DayCalendarPagerView(
                        presentation: presentation,
                        pageDates: viewModel.dayPageDates,
                        selectedDateKey: viewModel.selectedDateKey,
                        context: viewModel.context,
                        now: now,
                        horizontalAnchor: $dayHorizontalAnchor,
                        verticalOffset: $dayVerticalOffset,
                        onVisibleDateChange: viewModel.updateDayViewport,
                        onPagingSettled: viewModel.settleDayViewport,
                        onSelectBlock: onSelectBlock
                    )
                case .week:
                    WeekCalendarView(
                        presentation: presentation,
                        selectedDateKey: viewModel.selectedDateKey,
                        context: viewModel.context,
                        now: now,
                        horizontalAnchor: $weekHorizontalAnchor,
                        verticalOffset: $weekVerticalOffset,
                        onVisibleDateChange: viewModel.updateWeekViewport,
                        onSelectDay: viewModel.selectWeekDay,
                        onSelectBlock: onSelectBlock
                    )
                case .month:
                    MonthCalendarPagerView(
                        presentation: presentation,
                        pageDates: viewModel.monthPageDates,
                        selectedMonthKey: viewModel.selectedMonthKey,
                        selectedDateKey: viewModel.selectedDateKey,
                        context: viewModel.context,
                        now: now,
                        horizontalAnchor: $monthHorizontalAnchor,
                        onVisibleMonthChange: viewModel.updateMonthViewport,
                        onPagingSettled: viewModel.settleMonthViewport,
                        onSelectDay: { if !editor.ownsTouch { viewModel.selectMonthDay($0) } },
                        onSelectBlock: onSelectBlock
                    )
                case .year:
                    EmptyView() // Drawn above, without the schedule.
                }

                if viewModel.isLoading {
                    ProgressView()
                        .padding(8)
                        .background(MaruneVisualFoundation.surfaceRaised, in: Circle())
                        .padding()
                        .accessibilityLabel("시간표 불러오는 중")
                        .accessibilityIdentifier("scheduleCalendar.loading")
                }
            }
        } else if viewModel.isLoading {
            ProgressView("시간표를 불러오는 중…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("scheduleCalendar.loading")
        } else if viewModel.errorMessage != nil {
            ContentUnavailableView {
                Label("시간표를 불러오지 못했어요", systemImage: "exclamationmark.triangle")
            } description: {
                Text(viewModel.errorMessage ?? "")
            } actions: {
                Button("다시 시도") {
                    if let onRetry { onRetry() } else { viewModel.reload() }
                }
                .accessibilityIdentifier("scheduleCalendar.retry")
            }
            .accessibilityIdentifier("scheduleCalendar.error")
        }
    }
}

/// 년: twelve months of dates alone, three across, as Apple Calendar draws a year (박건,
/// 2026-11-30). Today has the month view's amber circle, and a tapped month opens in 월.
struct YearCalendarView: View {
    let months: [YearCalendarMonth]
    let onSelectMonth: (Date) -> Void

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
        count: 3
    )

    var body: some View {
        ScrollView {
            // Twelve months fit one screen, as in Apple Calendar.
            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                ForEach(months) { month in
                    Button { onSelectMonth(month.start) } label: { monthGrid(month) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(month.number)월")
                        .accessibilityIdentifier("scheduleCalendar.year.month.\(month.number)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        // Three months across leave each day a small cell, so the days do not grow with the text.
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityIdentifier("scheduleCalendar.year")
    }

    private func monthGrid(_ month: YearCalendarMonth) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(month.number)월")
                .font(.marune(.subheadline, weight: .semibold))
                .foregroundStyle(
                    month.todayDay == nil ? MaruneVisualFoundation.text : MaruneVisualFoundation.amber
                )
            Grid(horizontalSpacing: 0, verticalSpacing: 1) {
                ForEach(Array(month.weeks.enumerated()), id: \.offset) { _, week in
                    GridRow {
                        // 토 and 일 close the month view's Monday-first week.
                        ForEach(Array(week.enumerated()), id: \.offset) { column, day in
                            dayNumber(day, isWeekend: column >= 5, isToday: day != nil && day == month.todayDay)
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
    }

    private func dayNumber(_ day: Int?, isWeekend: Bool, isToday: Bool) -> some View {
        Text(day.map(String.init) ?? " ")
            .font(.marune(.caption2, weight: isToday ? .bold : .medium))
            .monospacedDigit()
            .foregroundStyle(
                isToday
                    ? MaruneVisualFoundation.midnight
                    : isWeekend ? MaruneVisualFoundation.secondary : MaruneVisualFoundation.text
            )
            .frame(maxWidth: .infinity, minHeight: 15)
            .background {
                if isToday { Circle().fill(MaruneVisualFoundation.amber) }
            }
    }
}

struct MonthCalendarPagerView: View {
    let presentation: ScheduleCalendarPresentation
    let pageDates: [Date]
    let selectedMonthKey: ScheduleCalendarDateKey
    let selectedDateKey: ScheduleCalendarDateKey
    let context: ScheduleCalendarContext
    let now: @Sendable () -> Date
    let onVisibleMonthChange: (ScheduleCalendarDateKey) -> Void
    let onPagingSettled: () -> Void
    let onSelectDay: (Date) -> Void
    let onSelectBlock: (ScheduleCalendarBlockPresentation) -> Void

    @Binding private var horizontalAnchor: ScheduleCalendarDateKey?

    init(
        presentation: ScheduleCalendarPresentation,
        pageDates: [Date],
        selectedMonthKey: ScheduleCalendarDateKey,
        selectedDateKey: ScheduleCalendarDateKey,
        context: ScheduleCalendarContext,
        now: @escaping @Sendable () -> Date,
        horizontalAnchor: Binding<ScheduleCalendarDateKey?>,
        onVisibleMonthChange: @escaping (ScheduleCalendarDateKey) -> Void,
        onPagingSettled: @escaping () -> Void,
        onSelectDay: @escaping (Date) -> Void,
        onSelectBlock: @escaping (ScheduleCalendarBlockPresentation) -> Void
    ) {
        self.presentation = presentation
        self.pageDates = pageDates
        self.selectedMonthKey = selectedMonthKey
        self.selectedDateKey = selectedDateKey
        self.context = context
        self.now = now
        _horizontalAnchor = horizontalAnchor
        self.onVisibleMonthChange = onVisibleMonthChange
        self.onPagingSettled = onPagingSettled
        self.onSelectDay = onSelectDay
        self.onSelectBlock = onSelectBlock
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(pageDates, id: \.self) { pageDate in
                        let pageKey = monthKey(for: pageDate)
                        MonthCalendarView(
                            presentation: pagePresentation(for: pageDate),
                            displayedMonth: pageDate,
                            selectedDateKey: selectedDateKey,
                            context: context,
                            now: now,
                            rootAccessibilityIdentifier: pageKey == selectedMonthKey
                                ? "scheduleCalendar.month"
                                : "scheduleCalendar.month.\(pageKey.canonicalValue)",
                            gridAccessibilityIdentifier: pageKey == selectedMonthKey
                                ? "scheduleCalendar.month.grid"
                                : "scheduleCalendar.month.grid.\(pageKey.canonicalValue)",
                            onSelectDay: onSelectDay,
                            onSelectBlock: onSelectBlock
                        )
                        .frame(width: geometry.size.width)
                        .id(pageKey)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollPosition(id: $horizontalAnchor)
            .scrollTargetBehavior(.paging)
            .onScrollPhaseChange { _, newPhase in
                if newPhase == .idle {
                    onPagingSettled()
                }
            }
            .accessibilityLabel("월간 날짜 페이지")
            .accessibilityHint("좌우로 쓸어서 달을 넘겨요")
            .accessibilityIdentifier("scheduleCalendar.month.pager")
        }
        .onAppear {
            synchronizeAnchor(animated: false)
        }
        .onChange(of: selectedMonthKey) {
            synchronizeAnchor(animated: true)
        }
        .onChange(of: pageMonthKeys) {
            synchronizeAnchor(animated: false)
        }
        .onChange(of: horizontalAnchor) { _, newAnchor in
            guard let newAnchor, newAnchor != selectedMonthKey else { return }
            onVisibleMonthChange(newAnchor)
        }
    }

    private var pageMonthKeys: [ScheduleCalendarDateKey] {
        pageDates.map(monthKey(for:))
    }

    private func monthKey(for date: Date) -> ScheduleCalendarDateKey {
        ScheduleCalendarDateKey(
            date: context.monthAnchor(containing: date),
            calendar: context.calendar
        )
    }

    private func pagePresentation(for date: Date) -> ScheduleCalendarPresentation {
        let interval = context.monthGridInterval(containing: date)
        return MonthCalendarPageProjection.make(
            from: presentation,
            interval: interval
        )
    }

    private func synchronizeAnchor(animated: Bool) {
        guard pageMonthKeys.contains(selectedMonthKey),
              horizontalAnchor != selectedMonthKey else {
            return
        }
        if animated {
            withAnimation(.snappy) {
                horizontalAnchor = selectedMonthKey
            }
        } else {
            horizontalAnchor = selectedMonthKey
        }
    }
}

enum MonthCalendarPageProjection {
    static func make(
        from presentation: ScheduleCalendarPresentation,
        interval: DateInterval
    ) -> ScheduleCalendarPresentation {
        ScheduleCalendarPresentation(
            range: interval,
            days: presentation.days.filter {
                $0.date >= interval.start && $0.date < interval.end
            }
        )
    }
}

struct MonthCalendarView: View {
    let presentation: ScheduleCalendarPresentation
    let displayedMonth: Date
    let selectedDateKey: ScheduleCalendarDateKey
    let context: ScheduleCalendarContext
    let now: @Sendable () -> Date
    let rootAccessibilityIdentifier: String
    let gridAccessibilityIdentifier: String
    let onSelectDay: (Date) -> Void
    let onSelectBlock: (ScheduleCalendarBlockPresentation) -> Void

    init(
        presentation: ScheduleCalendarPresentation,
        displayedMonth: Date,
        selectedDateKey: ScheduleCalendarDateKey,
        context: ScheduleCalendarContext,
        now: @escaping @Sendable () -> Date,
        rootAccessibilityIdentifier: String = "scheduleCalendar.month",
        gridAccessibilityIdentifier: String = "scheduleCalendar.month.grid",
        onSelectDay: @escaping (Date) -> Void,
        onSelectBlock: @escaping (ScheduleCalendarBlockPresentation) -> Void
    ) {
        self.presentation = presentation
        self.displayedMonth = displayedMonth
        self.selectedDateKey = selectedDateKey
        self.context = context
        self.now = now
        self.rootAccessibilityIdentifier = rootAccessibilityIdentifier
        self.gridAccessibilityIdentifier = gridAccessibilityIdentifier
        self.onSelectDay = onSelectDay
        self.onSelectBlock = onSelectBlock
    }

    private let columns = MonthCalendarMetrics.columns
    private let weekdayLabels = ["월", "화", "수", "목", "금", "토", "일"]
    private nonisolated static let gridSpaceName = "scheduleCalendar.month.grid"

    @Environment(CalendarGridEditor.self) private var editor: CalendarGridEditor?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Where each week is in the grid, and the grid on the screen, so a finger reads as a day.
    @State private var weekFrames: [ScheduleCalendarDateKey: CGRect] = [:]
    @State private var gridFrame = CGRect.zero

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 6) {
                LazyVGrid(columns: columns, spacing: 3) {
                    ForEach(Array(weekdayLabels.enumerated()), id: \.offset) { _, label in
                        Text(label)
                            .font(.marune(.caption, weight: .semibold))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel("\(label)요일")
                    }
                }

                // One row for each week, so the 메모 bars of a week are drawn across its cells
                // (2026-11-20). The grid is an element of its own that contains the cells: an id on
                // a stack that is not one would replace the ids of the cells and the bars.
                VStack(spacing: MonthCalendarMetrics.columnSpacing) {
                    ForEach(weeks) { week in
                        MonthWeekRow(
                            days: week.days,
                            selectedDateKey: selectedDateKey,
                            context: context,
                            now: now,
                            memoBarIdentifierPrefix: rootAccessibilityIdentifier,
                            isInDisplayedMonth: isInDisplayedMonth,
                            onSelectDay: onSelectDay,
                            onSelectBlock: onSelectBlock
                        )
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.gridSpaceName)) } action: {
                            weekFrames[week.id] = $0
                        }
                    }
                }
                .coordinateSpace(.named(Self.gridSpaceName))
                .overlay(alignment: .topLeading) { liftedMemo }
                .gesture(pressGesture)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { gridFrame = $0 }
                // Each week draws the line above it, and the grid closes under its last week.
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(MaruneVisualFoundation.border)
                        .frame(height: MonthCalendarMetrics.lineWidth)
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(gridAccessibilityIdentifier)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
        }
        .accessibilityLabel("월간 시간표")
        .accessibilityIdentifier(rootAccessibilityIdentifier)
    }

    // MARK: Editing

    /// A long press on a 메모 drags it to other days, and one on a day holds it for a new 메모, as in
    /// Apple Calendar (박건, 2026-12-03).
    private var pressGesture: CalendarGridPressGesture {
        CalendarGridPressGesture(
            minimumDuration: 0.35,
            isEnabled: editor != nil,
            began: { touch in
                guard let day = day(at: touch.local) else { return }
                editor?.pressMonth(
                    memo: memo(at: touch.local), day: day, finger: touch.global, calendar: context.calendar
                )
            },
            changed: { touch in
                editor?.moveMonth(to: day(at: touch.local), finger: touch.global, calendar: context.calendar)
            },
            ended: { editor?.releaseMonth(completed: $0, calendar: context.calendar) }
        )
    }

    private func week(at location: CGPoint) -> MonthWeek? {
        weeks.first { weekFrames[$0.id]?.contains(CGPoint(x: weekFrames[$0.id]?.midX ?? 0, y: location.y)) == true }
    }

    private func day(at location: CGPoint) -> Date? {
        guard let week = week(at: location), let frame = weekFrames[week.id], frame.width > 0 else { return nil }
        let column = Int((location.x - frame.minX) / (frame.width / 7))
        guard week.days.indices.contains(column) else { return nil }
        return context.calendar.startOfDay(for: week.days[column].date)
    }

    private func memo(at location: CGPoint) -> ScheduleCalendarBlockPresentation? {
        guard MonthCalendarMetrics.drawsMemoBars(at: dynamicTypeSize),
              let week = week(at: location), let frame = weekFrames[week.id] else { return nil }
        let run = ScheduleMemoRun(days: week.days, calendar: context.calendar)
        let cellWidth = frame.width / 7
        let bar = run.layout.drawnBars.last { bar in
            let outset = MonthCalendarMetrics.memoBarTouchOutset(
                row: bar.row,
                hasCountBelow: run.layout.hiddenCounts[bar.firstDay ... bar.lastDay].contains { $0 > 0 }
            )
            return CGRect(
                x: frame.minX + CGFloat(bar.firstDay) * cellWidth,
                y: frame.minY + MonthCalendarMetrics.memoBarTop(row: bar.row) - outset.top,
                width: CGFloat(bar.dayCount) * cellWidth,
                height: MonthCalendarMetrics.memoBarHeight + outset.top + outset.bottom
            ).contains(location)
        }
        return bar.flatMap { run.item(for: $0) }
    }

    /// The 메모 a finger holds, beside the finger, while the days it would take are tinted.
    @ViewBuilder
    private var liftedMemo: some View {
        if let memo = editor?.memo, let finger = editor?.finger {
            let style = ScheduleBlockStyle.of(.memo, color: memo.item.categoryColor)
            ScheduleCalendarBlockCategory.memo.titleText(memo.item.block.title)
                .font(.marune(.caption, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(style.foreground(.memo))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background { ScheduleBlockSurface(style: style, cornerRadius: 8) }
                .background { ScheduleBlockOpaqueBase(cornerRadius: 8) }
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(MaruneVisualFoundation.amber, lineWidth: 2) }
                .fixedSize()
                .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
                .offset(x: finger.x - gridFrame.minX - 40, y: finger.y - gridFrame.minY - 56)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var weeks: [MonthWeek] {
        stride(from: 0, to: presentation.days.count, by: 7).map { start in
            MonthWeek(days: Array(presentation.days[start ..< min(start + 7, presentation.days.count)]))
        }
    }

    private func isInDisplayedMonth(_ date: Date) -> Bool {
        let displayed = context.calendar.dateComponents([.year, .month], from: displayedMonth)
        let candidate = context.calendar.dateComponents([.year, .month], from: date)
        return displayed.year == candidate.year && displayed.month == candidate.month
    }
}

/// Seven days of the month grid, for one row of its cells.
private struct MonthWeek: Identifiable {
    let days: [ScheduleCalendarDayPresentation]

    var id: ScheduleCalendarDateKey { days[0].dateKey }
}

enum MonthCalendarMetrics {
    /// The days touch, with a line between them, as Apple Calendar's month grid has it (박건,
    /// 2026-12-01).
    static let columnSpacing: CGFloat = 0
    static let lineWidth: CGFloat = 0.5
    static let columns = Array(
        repeating: GridItem(.flexible(minimum: 40), spacing: columnSpacing),
        count: 7
    )

    /// What a cell holds above its 메모 bars: its 4pt padding and the day number's 24pt circle, then
    /// 3pt before the first row of bars (2026-11-20).
    static let cellPadding: CGFloat = 4
    static let dayNumberSize: CGFloat = 24
    static let barGap: CGFloat = 3
    /// The least height of what a cell holds, the height it had before the bars.
    static let minimumContentHeight: CGFloat = 70
    static let memoBarHeight: CGFloat = 14
    static let memoBarSpacing: CGFloat = 2
    /// A bar keeps 2pt clear of the edge of the cell where the 메모 starts or ends.
    static let memoBarInset: CGFloat = 2
    /// A bar is thinner than a finger, so its taps reach past it, to this height where there is room.
    static let memoBarTouchHeight: CGFloat = 28

    /// Where a row of bars starts in its week.
    static func memoBarTop(row: Int) -> CGFloat {
        cellPadding + dayNumberSize + barGap + CGFloat(row) * (memoBarHeight + memoBarSpacing)
    }

    /// The height of `rows` rows of bars with the space between them.
    static func memoLaneHeight(rows: Int) -> CGFloat {
        rows > 0 ? CGFloat(rows) * memoBarHeight + CGFloat(rows - 1) * memoBarSpacing : 0
    }

    /// How far past a bar its taps reach. Above it they stop at the day number or the other row. Below
    /// it they take the cell's free room, but not the "+N" under the last row, which opens the day.
    static func memoBarTouchOutset(row: Int, hasCountBelow: Bool) -> (top: CGFloat, bottom: CGFloat) {
        let top = row == 0 ? barGap : memoBarSpacing / 2
        let isLastRow = row == MemoBarLayout.visibleRows - 1
        return (top, isLastRow && hasCountBelow ? barGap : memoBarTouchHeight - memoBarHeight - top)
    }

    /// At accessibility text sizes a week draws no bars, and its cells say in words how many 메모 a
    /// day has. A week row and its cells read this one rule, so they never disagree.
    static func drawsMemoBars(at size: DynamicTypeSize) -> Bool {
        !size.isAccessibilitySize
    }
}

/// One week of the month grid: its seven cells, and the 메모 bars drawn across them. A 메모 that
/// goes on into the next week continues there as a new bar. A week that has no 메모 keeps the height
/// a cell always had; a week with bars grows only where the count of the ones that do not fit needs
/// room.
private struct MonthWeekRow: View {
    let days: [ScheduleCalendarDayPresentation]
    let selectedDateKey: ScheduleCalendarDateKey
    let context: ScheduleCalendarContext
    let now: @Sendable () -> Date
    let memoBarIdentifierPrefix: String
    let isInDisplayedMonth: (Date) -> Bool
    let onSelectDay: (Date) -> Void
    let onSelectBlock: (ScheduleCalendarBlockPresentation) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption2) private var hiddenCountHeight: CGFloat = 14

    var body: some View {
        // At accessibility sizes the cells say how many 메모 a day has instead of drawing bars.
        let run = ScheduleMemoRun(days: days, calendar: context.calendar)
        let showsBars = MonthCalendarMetrics.drawsMemoBars(at: dynamicTypeSize)
        let hiddenCounts = showsBars ? run.layout.hiddenCounts : Array(repeating: 0, count: days.count)
        let cellContentHeight = contentHeight(
            barRows: showsBars ? run.layout.drawnRowCount : 0,
            showsHiddenCount: hiddenCounts.contains { $0 > 0 }
        )
        HStack(spacing: MonthCalendarMetrics.columnSpacing) {
            ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                MonthDayCell(
                    day: day,
                    isInDisplayedMonth: isInDisplayedMonth(day.date),
                    isSelected: day.dateKey == selectedDateKey,
                    isToday: context.isToday(day.date, now: now()),
                    calendar: context.calendar,
                    hiddenMemoCount: hiddenCounts[index],
                    minimumContentHeight: cellContentHeight,
                    onSelect: { onSelectDay(day.date) }
                )
            }
        }
        .background {
            MonthWeekLines()
                .stroke(MaruneVisualFoundation.border, lineWidth: MonthCalendarMetrics.lineWidth)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .topLeading) {
            if showsBars {
                MonthMemoBars(
                    run: run,
                    days: days,
                    calendar: context.calendar,
                    identifierPrefix: memoBarIdentifierPrefix,
                    onSelectBlock: onSelectBlock
                )
            }
        }
    }

    /// The same for every cell of the week, so the week stays one height.
    private func contentHeight(barRows: Int, showsHiddenCount: Bool) -> CGFloat {
        let bars = MonthCalendarMetrics.memoLaneHeight(rows: barRows)
        return max(
            MonthCalendarMetrics.minimumContentHeight,
            MonthCalendarMetrics.dayNumberSize
                + (bars > 0 ? MonthCalendarMetrics.barGap + bars : 0)
                + (showsHiddenCount ? MonthCalendarMetrics.barGap + hiddenCountHeight : 0)
        )
    }
}

/// The line above a week and the six between its days.
private struct MonthWeekLines: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        for column in 1 ..< 7 {
            let x = rect.minX + rect.width * CGFloat(column) / 7
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        return path
    }
}

/// The bars of one week row, over its cells. A tap on one opens the 메모's detail (박건, 2026-12-02),
/// and a tap anywhere else reaches the day cell under the bars and opens that day.
private struct MonthMemoBars: View {
    @Environment(CalendarGridEditor.self) private var editor: CalendarGridEditor?
    let run: ScheduleMemoRun
    let days: [ScheduleCalendarDayPresentation]
    let calendar: Calendar
    let identifierPrefix: String
    let onSelectBlock: (ScheduleCalendarBlockPresentation) -> Void

    var body: some View {
        GeometryReader { proxy in
            let gap = MonthCalendarMetrics.columnSpacing
            let cellWidth = (proxy.size.width - 6 * gap) / 7
            ForEach(run.layout.drawnBars) { bar in
                if let item = run.item(for: bar) {
                    // An end where the 메모 goes on into another week runs to the edge of the cell.
                    let leading = bar.startsHere ? MonthCalendarMetrics.memoBarInset : 0
                    let trailing = bar.endsHere ? MonthCalendarMetrics.memoBarInset : 0
                    ScheduleMemoBar(
                        item: item,
                        bar: bar,
                        scale: .month,
                        calendar: calendar,
                        identifier: "\(identifierPrefix).memoBar.\(item.id.uuidString)."
                            + days[bar.firstDay].dateKey.canonicalValue,
                        action: { onSelectBlock(item) }
                    )
                    .background { touchArea(of: bar, item: item) }
                    .frame(
                        width: CGFloat(bar.dayCount) * cellWidth + CGFloat(bar.dayCount - 1) * gap
                            - leading - trailing,
                        height: MonthCalendarMetrics.memoBarHeight
                    )
                    .offset(
                        x: CGFloat(bar.firstDay) * (cellWidth + gap) + leading,
                        y: MonthCalendarMetrics.memoBarTop(row: bar.row)
                    )
                    .opacity(editor?.memo?.item.id == item.id ? 0.35 : 1)
                    // The upper row's touch areas reach over the lower row, whose bars take their own taps.
                    .zIndex(Double(bar.row))
                }
            }
        }
    }

    /// The bar's taps right above and below it. It lies behind the bar and leaves the bar's own frame,
    /// the one VoiceOver reads, as thin as it is drawn.
    private func touchArea(of bar: MemoBarLayout.Bar, item: ScheduleCalendarBlockPresentation) -> some View {
        let outset = MonthCalendarMetrics.memoBarTouchOutset(
            row: bar.row,
            hasCountBelow: run.layout.hiddenCounts[bar.firstDay ... bar.lastDay].contains { $0 > 0 }
        )
        return Button { onSelectBlock(item) } label: { Color.clear.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .padding(.top, -outset.top)
            .padding(.bottom, -outset.bottom)
            .accessibilityHidden(true)
    }
}

struct MonthDayCell: View {
    let day: ScheduleCalendarDayPresentation
    let isInDisplayedMonth: Bool
    let isSelected: Bool
    let isToday: Bool
    let calendar: Calendar
    /// How many of the day's 메모 sit below the two rows of bars the week draws over its cells.
    var hiddenMemoCount = 0
    /// The least height of the content. The week passes one value to all its cells, so they stay one
    /// height whatever the bars take.
    var minimumContentHeight = MonthCalendarMetrics.minimumContentHeight
    let onSelect: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(CalendarGridEditor.self) private var editor: CalendarGridEditor?

    private var summary: ScheduleMonthDaySummary {
        ScheduleMonthDaySummary(day: day)
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 0) {
                Text(day.dateKey.day.formatted())
                    .font(.marune(.caption, weight: isToday || isSelected ? .bold : .medium))
                    .foregroundStyle(
                        isToday
                            ? MaruneVisualFoundation.midnight
                            : isInDisplayedMonth
                                ? numberColor
                                : MaruneVisualFoundation.secondary
                    )
                    .frame(
                        width: MonthCalendarMetrics.dayNumberSize,
                        height: MonthCalendarMetrics.dayNumberSize
                    )
                    .background(isToday ? MaruneVisualFoundation.amber : Color.clear, in: Circle())

                if summary.totalCount > 0 {
                    if !MonthCalendarMetrics.drawsMemoBars(at: dynamicTypeSize) {
                        Text("메모 \(summary.totalCount)개")
                            .font(.marune(.caption2))
                            .lineLimit(2)
                            .padding(.top, MonthCalendarMetrics.barGap)
                    } else if hiddenMemoCount > 0 {
                        // Under the two rows of bars, which the week draws over this cell.
                        Text("+\(hiddenMemoCount)")
                            .font(.marune(.caption2, weight: .semibold))
                            .padding(.top, MonthCalendarMetrics.barGap * 2
                                + MonthCalendarMetrics.memoLaneHeight(rows: MemoBarLayout.visibleRows))
                    }
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: minimumContentHeight, alignment: .topLeading)
            .padding(MonthCalendarMetrics.cellPadding)
            .foregroundStyle(MaruneVisualFoundation.text)
            // Square and unfilled, so the lines of its week divide the grid; the day 일 was on keeps
            // a tint.
            .background(isSelected ? MaruneVisualFoundation.amber.opacity(0.12) : Color.clear)
            .background(isHeld ? MaruneVisualFoundation.amber.opacity(0.32) : Color.clear)
            .opacity(isInDisplayedMonth ? 1 : 0.62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("두 번 탭하면 일간 보기가 열려요")
        .accessibilityIdentifier("scheduleCalendar.month.day.\(day.dateKey.canonicalValue)")
    }

    /// Whether the 메모 held, or a new one, would take this day.
    private var isHeld: Bool {
        guard let editor else { return false }
        let date = calendar.startOfDay(for: day.date)
        return editor.newMemoDay == date || editor.memo?.covers(date, calendar: calendar) == true
    }

    /// 토 in blue and 일 in red, which 박건 chose over Apple's darker weekend columns (2026-12-01).
    private var numberColor: Color {
        switch calendar.component(.weekday, from: day.date) {
        case 7: Self.saturday
        case 1: Self.sunday
        default: MaruneVisualFoundation.text
        }
    }

    private static let saturday = Color(red: 0.45, green: 0.66, blue: 1.00)
    private static let sunday = Color(red: 1.00, green: 0.45, blue: 0.47)

    private var accessibilityLabel: String {
        var values = [ScheduleCalendarPresentationText.dateTitle(day.date, calendar: calendar)]
        if !isInDisplayedMonth { values.append("다른 달") }
        if isToday { values.append("오늘") }
        if isSelected { values.append("선택됨") }
        if summary.dateSemanticCount > 0 {
            values.append("메모 \(summary.dateSemanticCount)개")
        }
        return values.joined(separator: ", ")
    }
}
