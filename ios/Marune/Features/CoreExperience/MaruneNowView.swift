import SwiftUI

enum MaruneNowExecutionMeaning: Equatable {
    case scheduled
    case unconfirmed
    case inProgress
    case completed
    case partial
    case explicitlyNotDone

    static func resolve(
        status: ScheduleCalendarExecutionStatus,
        blockEnd: Date,
        referenceNow: Date
    ) -> Self {
        switch status {
        case .inProgress: .inProgress
        case .completed: .completed
        case .partial: .partial
        case .notDone: .explicitlyNotDone
        case .none: blockEnd <= referenceNow ? .unconfirmed : .scheduled
        }
    }

    var label: String {
        switch self {
        case .scheduled: "예정"
        case .unconfirmed: "기록 없음"
        case .inProgress: "진행 중"
        case .completed: "완료"
        case .partial: "일부"
        case .explicitlyNotDone: "못 함"
        }
    }

    var icon: String {
        switch self {
        case .scheduled: "circle"
        case .unconfirmed: "questionmark.circle"
        case .inProgress: "play.circle.fill"
        case .completed: "checkmark.circle.fill"
        case .partial: "circle.lefthalf.filled"
        case .explicitlyNotDone: "xmark.circle"
        }
    }
}

/// Where the "지금" marker goes in "오늘의 흐름": before the first block that has not ended,
/// so a block in progress comes after it, and after the last block when all have ended.
enum MaruneNowTimelineMarker {
    /// The position among the blocks to insert the marker at, or nil when there are none.
    /// `plannedEnds` are in the order the blocks are listed. A block that ends exactly at
    /// `referenceNow` has ended.
    static func index(plannedEnds: [Date], referenceNow: Date) -> Int? {
        guard !plannedEnds.isEmpty else { return nil }
        return plannedEnds.firstIndex { $0 > referenceNow } ?? plannedEnds.count
    }
}

private enum MaruneNowNavigationRoute: Hashable {
    case management
}

/// How Today draws 일: its hours, where a block is dragged to another time, or the list it was before
/// (박건, 2026-12-03).
enum MaruneTodayDayStyle: String {
    static let storageKey = "today.dayStyle"

    case timeline
    case list
}

enum MaruneNowRepairOffer {
    static func unusedDuration(
        plannedDuration: PlanningDuration,
        executionState: ExecutionState?,
        executionSource: ExecutionSource,
        actualDurationSeconds: Int?
    ) -> PlanningDuration? {
        let outcome: ConfirmedExecutionOutcome?
        switch executionState {
        case .partial:
            guard executionSource == .manualDuration || executionSource == .exactTimer else {
                return nil
            }
            outcome = .partial
        case .notDone: outcome = .notDone
        case .completed, .inProgress, nil: outcome = nil
        }
        let actual = actualDurationSeconds.flatMap { seconds -> PlanningDuration? in
            guard seconds > 0, seconds % 60 == 0 else { return nil }
            return try? PlanningDuration(minutes: seconds / 60)
        }
        return UnusedScheduledTimeRepair.offer(
            plannedDuration: plannedDuration,
            confirmedOutcome: outcome,
            confirmedDuration: actual
        )
    }

    /// What 다시 잡기 and 다시 계획하기 under a block plan for: the item the block was for. An 일정 that
    /// + 일정 made has neither, as a routine's block has neither (2026-11-23).
    static func planningTarget(for item: WorkItem) -> PlanningInteractionTarget? {
        item.isScheduleEntry ? nil : PlanningInteractionTarget(item: item)
    }
}

enum MaruneNowPartialDurationPickerPolicy {
    static func options(maximumMinutes: Int, retainedMinutes: Int? = nil) -> [Int] {
        guard maximumMinutes > 0 else { return [] }
        var values = Array(stride(from: 5, through: maximumMinutes, by: 5))
        if let retainedMinutes,
           retainedMinutes > 0,
           retainedMinutes <= maximumMinutes,
           !values.contains(retainedMinutes) {
            values.append(retainedMinutes)
        }
        return values.sorted()
    }

    static func initialSelection(
        maximumMinutes: Int,
        retainedMinutes: Int? = nil
    ) -> Int? {
        options(
            maximumMinutes: maximumMinutes,
            retainedMinutes: retainedMinutes
        ).first
    }
}

private struct MaruneNowPendingPartial: Identifiable {
    let item: TodayCommandBlockPresentation
    var id: UUID { item.id }
}

struct MaruneNowPlanningRecoveryActions {
    let beginRepair: @MainActor (PlanningDuration) -> Void
    let beginGeneralReplan: @MainActor () -> Void
}

/// The Today tab (prototype, 2026-11-28; it was Now): 일, 주, 월, and 년 over one calendar, opening
/// on today's 일. 일 is a flow of the day from top to bottom, as Structured and Tiimo lay a day out,
/// with Now's record controls on today's rows; 주 and 월 are Plan's calendar of 2026-11-20, and 년
/// is Apple Calendar's year (2026-11-30).
struct MaruneNowView: View {
    @Environment(\.maruneTodayOpeningRevision) private var todayOpeningRevision
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.maruneDirectAddRevision) private var directAddRevision
    @Environment(\.maruneShownTabTapRevision) private var shownTabTapRevision
    @Environment(\.maruneTabReturnRevision) private var tabReturnRevision
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight
    @State private var viewModel: ScheduleCalendarViewModel
    @State private var executionCoordinator: MaruneNowExecutionActionCoordinator?
    @State private var navigationPath = NavigationPath()
    @State private var pendingPartial: MaruneNowPendingPartial?
    @State private var selectedPartialMinutes = 5
    @State private var selectedBlock: ScheduleCalendarBlockPresentation?
    /// The 보호 일정 a row of 일 opened, in the editor of 관리 (박건, 2026-12-01).
    @State private var editingLifeFrame: LifeFrameEditDraft?
    @State private var lifeFrameModel: LifeFrameListModel?
    @State private var showsDatePicker = false
    @State private var showsSearch = false
    /// The day that was today at the last read, so a day that turns while 일 shows it moves on.
    @State private var todayKey: ScheduleCalendarDateKey
    @AppStorage(MaruneTodayDayStyle.storageKey) private var dayStyle = MaruneTodayDayStyle.timeline

    private let calendarDataSource: ScheduleCalendarDataSource
    private let now: @Sendable () -> Date
    private let refreshesOnForeground: Bool
    private let managementContent: @MainActor (@escaping @MainActor () -> Void) -> AnyView
    private let openDirectAdd: (@MainActor () -> Void)?
    /// Opens the 일정 form on a time held on the grid, and the 메모 form on a day held on 월.
    private let openSchedule: (@MainActor (DateInterval) -> Void)?
    private let openMemo: (@MainActor (Date) -> Void)?
    /// Opens Plan on the review of plans that overlap, as 옮길 계획 보기 does after Direct Add.
    private let openPlanAdjustment: (@MainActor () -> Void)?
    private let planningRecoveryActions: (
        @MainActor (TodayCommandBlockPresentation) -> MaruneNowPlanningRecoveryActions?
    )?

    init(
        calendarDataSource: ScheduleCalendarDataSource,
        executionDataSource: MaruneNowExecutionActionDataSource?,
        calendar: Calendar,
        now: @escaping @Sendable () -> Date,
        refreshesOnForeground: Bool,
        planningRecoveryActions: (
            @MainActor (TodayCommandBlockPresentation) -> MaruneNowPlanningRecoveryActions?
        )? = nil,
        managementContent: @escaping @MainActor (@escaping @MainActor () -> Void) -> AnyView,
        openDirectAdd: (@MainActor () -> Void)? = nil,
        openSchedule: (@MainActor (DateInterval) -> Void)? = nil,
        openMemo: (@MainActor (Date) -> Void)? = nil,
        openPlanAdjustment: (@MainActor () -> Void)? = nil
    ) {
        _viewModel = State(initialValue: ScheduleCalendarViewModel(
            dataSource: calendarDataSource,
            initialDate: now(),
            initialMode: .day,
            calendar: calendar,
            now: now
        ))
        _executionCoordinator = State(initialValue: executionDataSource.map {
            MaruneNowExecutionActionCoordinator(dataSource: $0)
        })
        _todayKey = State(initialValue: ScheduleCalendarDateKey(date: now(), calendar: calendar))
        _lifeFrameModel = State(initialValue: calendarDataSource.lifeFrameOwner.map {
            LifeFrameListModel(owner: $0, now: now)
        })
        self.calendarDataSource = calendarDataSource
        self.now = now
        self.refreshesOnForeground = refreshesOnForeground
        self.planningRecoveryActions = planningRecoveryActions
        self.managementContent = managementContent
        self.openDirectAdd = openDirectAdd
        self.openSchedule = openSchedule
        self.openMemo = openMemo
        self.openPlanAdjustment = openPlanAdjustment
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            Group {
                if showsDayList {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            header
                            dayContent
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                        .padding(.bottom, 28)
                    }
                    .scrollIndicators(.hidden)
                    // Under the bottom bar, so the last row needs its height to scroll clear of it.
                    .contentMargins(.bottom, bottomChromeHeight, for: .scrollContent)
                    // Pulling the screen down reads the day again.
                    .refreshable { await reload() }
                    .maruneTopBar(title: title)
                } else {
                    VStack(spacing: 0) {
                        header
                            .padding(.horizontal, 18)
                            .padding(.top, 10)
                            .padding(.bottom, 12)
                        Divider().overlay(MaruneVisualFoundation.border.opacity(0.45))
                        ScheduleCalendarContent(
                            viewModel: viewModel,
                            now: now,
                            editing: editing,
                            onSelectBlock: { selectedBlock = $0 }
                        )
                        .environment(
                            \.scheduleBlockRecordControl, ScheduleBlockRecordControl(make: gridRecordControl)
                        )
                        .environment(
                            \.openScheduleRecurringItem,
                            lifeFrameModel == nil || viewModel.mode != .day
                                ? nil : ScheduleRecurringItemOpener(open: openLifeFrame)
                        )
                        // The bottom bar covers its end otherwise, as 주's 23시.
                        .padding(.bottom, bottomChromeHeight)
                    }
                }
            }
            // VoiceOver reaches the same read from the actions of the screen.
            .accessibilityAction(named: "새로고침") { viewModel.reload() }
            .background { MaruneBackground() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink(value: MaruneNowNavigationRoute.management) {
                        Image(systemName: "line.3.horizontal")
                    }
                    .accessibilityLabel("관리")
                    .accessibilityIdentifier("core.now.management")
                }
                if viewModel.mode == .day {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            dayStyle = dayStyle == .list ? .timeline : .list
                        } label: {
                            Image(systemName: dayStyle == .list ? "calendar.day.timeline.left" : "list.bullet")
                        }
                        .accessibilityLabel(dayStyle == .list ? "시간표로 보기" : "목록으로 보기")
                        .accessibilityIdentifier("core.now.dayStyle")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showsSearch = true } label: { Image(systemName: "magnifyingglass") }
                        .accessibilityLabel("검색")
                        .accessibilityIdentifier("core.now.search")
                }
                if let openDirectAdd {
                    // Apart from the others, so + keeps the place it has on the other tabs.
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { openDirectAdd() } label: { Image(systemName: "plus") }
                            .accessibilityLabel("추가")
                            .accessibilityIdentifier("directAdd.open")
                    }
                }
            }
            .navigationDestination(for: MaruneNowNavigationRoute.self) { route in
                switch route {
                case .management:
                    managementContent {
                        navigationPath = NavigationPath()
                    }
                }
            }
        }
        .task { viewModel.start() }
        .onDisappear { viewModel.cancelLoading() }
        .onChange(of: scenePhase) { _, phase in
            if refreshesOnForeground, phase == .active { readAgain() }
        }
        // The add sheet of a 관리 screen leaves this screen where it is, so it reads again.
        .onChange(of: directAddRevision) { _, _ in viewModel.reload() }
        // Shown again after another tab, which may have changed the plan.
        .onChange(of: tabReturnRevision) { _, _ in readAgain() }
        // A tap on Today in the bottom bar leaves 관리 and what it pushed. At the root it does nothing.
        .onChange(of: shownTabTapRevision) { _, _ in
            guard !navigationPath.isEmpty else { return }
            navigationPath = NavigationPath()
        }
        // A tap on an alert shows today's 일. What Today itself opened closes, and an editor of 관리 stays.
        .onChange(of: todayOpeningRevision) { _, _ in
            guard navigationPath.isEmpty || !ScheduleAlertTaps.hasOpenSheet else { return }
            (selectedBlock, pendingPartial, showsDatePicker) = (nil, nil, false)
            navigationPath = NavigationPath()
            viewModel.setMode(.day)
            viewModel.goToday()
        }
        .sheet(item: $pendingPartial) { pending in
            MaruneNowPartialDurationSheet(
                options: partialOptions(for: pending.item),
                selectedMinutes: $selectedPartialMinutes,
                cancel: { pendingPartial = nil },
                confirm: {
                    let minutes = selectedPartialMinutes
                    pendingPartial = nil
                    confirmPartial(for: pending.item, minutes: minutes)
                }
            )
            .presentationDetents([.height(340)])
            .presentationDragIndicator(.visible)
            .presentationBackground(MaruneVisualFoundation.deep)
        }
        .sheet(item: $selectedBlock) { item in
            ScheduleBlockDetailView(
                item: item,
                calendar: viewModel.context.calendar,
                cancelPlan: calendarDataSource.cancelPlan.map { cancelPlan in
                    let currentDate = now
                    return { blockID, expectedUpdatedAt in
                        _ = try await cancelPlan(blockID, expectedUpdatedAt, currentDate())
                    }
                },
                changeTime: calendarDataSource.changeTime,
                releasePin: calendarDataSource.releasePin.map { releasePin in
                    let currentDate = now
                    return { blockID, expectedUpdatedAt in
                        _ = try await releasePin(blockID, expectedUpdatedAt, currentDate())
                    }
                },
                changeCategory: calendarDataSource.changeCategory,
                rename: calendarDataSource.rename,
                changeMemoDates: calendarDataSource.changeMemoDates,
                now: now,
                onChanged: {
                    selectedBlock = nil
                    viewModel.reload()
                }
            )
        }
        .sheet(item: $editingLifeFrame, onDismiss: { viewModel.reload() }) { draft in
            if let lifeFrameModel {
                LifeFrameEditorView(draft: draft, model: lifeFrameModel)
            }
        }
        // What was changed from a result is read again here too.
        .sheet(isPresented: $showsSearch, onDismiss: { viewModel.reload() }) {
            ScheduleSearchView(dataSource: calendarDataSource, calendar: viewModel.context.calendar, now: now)
        }
    }

    private var showsDayList: Bool { viewModel.mode == .day && dayStyle == .list }

    /// What a drag on 일 or 주 writes through, as the detail does.
    private var editing: CalendarGridEditing? {
        guard let changeTime = calendarDataSource.changeTime else { return nil }
        let currentDate = now
        var cancel: (@Sendable (UUID, Date) async throws -> Void)?
        if let cancelPlan = calendarDataSource.cancelPlan {
            cancel = { _ = try await cancelPlan($0, $1, currentDate()) }
        }
        var duplicate: (@Sendable (UUID, Date) async throws -> ScheduleBlockSnapshot)?
        if let copy = calendarDataSource.duplicate {
            duplicate = { try await copy($0, $1, currentDate()) }
        }
        var changeMemoDates: (@Sendable (ScheduleBlockSnapshot, MemoDateRange) async throws -> ScheduleBlockSnapshot)?
        if let change = calendarDataSource.changeMemoDates {
            changeMemoDates = { try await change($0, $1, currentDate()) }
        }
        return CalendarGridEditing(
            changeTime: changeTime,
            cancel: cancel,
            duplicate: duplicate,
            changeMemoDates: changeMemoDates,
            create: openSchedule,
            createMemo: openMemo,
            didChange: { viewModel.reload() }
        )
    }

    /// The record of a block in 일's time grid, as its row in the list has it, with what the row
    /// offers under it: 다시 잡기 and 다시 계획하기 for time a record left unused.
    private func gridRecordControl(_ item: ScheduleCalendarBlockPresentation, height: CGFloat) -> AnyView? {
        guard viewModel.mode == .day, item.category != .external, !item.isMemo else { return nil }
        let today = TodayCommandBlockPresentation(block: item.block, execution: item.execution)
        let meaning = MaruneNowExecutionMeaning.resolve(
            status: item.executionStatus, blockEnd: item.block.plannedEnd, referenceNow: now()
        )
        guard meaning != .scheduled else { return nil }
        var control = MaruneTodayRecordControl(
            item: item,
            meaning: meaning,
            isConfirming: executionCoordinator?.isConfirming(item.id) == true,
            confirmDone: executionAction(for: today, outcome: .done),
            confirmNotDone: executionAction(for: today, outcome: .notDone),
            confirmPartial: partialAction(for: today),
            clearRecord: clearAction(for: today),
            blockHeight: height
        )
        if viewModel.context.calendar.isDate(item.block.plannedStart, inSameDayAs: now()),
           let duration = repairDuration(for: today),
           let recovery = planningRecoveryActions?(today) {
            control.repair = { recovery.beginRepair(duration) }
            control.replan = { recovery.beginGeneralReplan() }
        }
        return AnyView(control)
    }

    /// Opens the 보호 일정 a row of 일 stands for in the editor of 관리, read again first so it
    /// shows what is stored now. An 이동 row stands for the 보호 일정 it travels to or from.
    private func openLifeFrame(_ patternID: UUID) {
        guard let lifeFrameModel else { return }
        Task {
            await lifeFrameModel.load()
            if let value = lifeFrameModel.pattern(id: patternID) {
                editingLifeFrame = LifeFrameEditDraft(value)
            }
        }
    }

    /// Reads again, and when the day turned while 일 showed it, shows the new today.
    private func readAgain() {
        let key = ScheduleCalendarDateKey(date: now(), calendar: viewModel.context.calendar)
        if key != todayKey {
            let followedToday = viewModel.mode == .day && viewModel.selectedDateKey == todayKey
            todayKey = key
            if followedToday {
                viewModel.goToday()
                return
            }
        }
        viewModel.reload()
    }

    /// Reads the day again and waits for it, so the spinner of the pull stays until it is read.
    private func reload() async {
        viewModel.reload()
        await viewModel.waitForCurrentLoad()
    }

    /// The date of 일, without its year as Now had it, and the calendar's title for 주, 월, and 년.
    private var title: String {
        viewModel.mode == .day
            ? TodayCommandPresentationText.dateTitle(viewModel.selectedDate, calendar: viewModel.context.calendar)
            : viewModel.title
    }

    /// The title, which opens the date picker, with ‹ › beside it and 오늘 before them while the
    /// calendar is away from today, and 일·주·월·년 under it. There is no way back to 월 from a day
    /// it opened: 월 is one tap on 일·주·월·년 (박건, 2026-12-01).
    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 2) {
                Button {
                    showsDatePicker = true
                } label: {
                    Text(title)
                        .font(.marune(.largeTitle, weight: .bold))
                        .foregroundStyle(MaruneVisualFoundation.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .buttonStyle(.plain)
                .accessibilityHint("두 번 탭하면 날짜 선택기가 열려요")
                .accessibilityIdentifier("scheduleCalendar.dateTitle")
                // On the title, at a calendar's width: left to size itself in a popover, the
                // graphical picker shrank to one column (2026-12-01).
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
                    .frame(width: 320)
                    .padding()
                    .presentationCompactAdaptation(.popover)
                    .accessibilityIdentifier("scheduleCalendar.datePicker")
                }
                Spacer(minLength: 8)
                // 오늘 sits before ‹ ›, so 일·주·월·년 keeps its width when it appears (박건, 2026-12-01).
                if !showsToday {
                    Button {
                        viewModel.goToday()
                    } label: {
                        // No side padding, so the longest day title keeps its size beside it.
                        Text("오늘")
                            .font(.marune(.callout, weight: .semibold))
                            .frame(height: 36)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("scheduleCalendar.today")
                }
                Button {
                    viewModel.goPrevious()
                } label: {
                    Image(systemName: "chevron.left").frame(width: 36, height: 36)
                }
                .accessibilityLabel(stepLabel(previous: true))
                .accessibilityIdentifier("scheduleCalendar.previous")
                Button {
                    viewModel.goNext()
                } label: {
                    Image(systemName: "chevron.right").frame(width: 36, height: 36)
                }
                .accessibilityLabel(stepLabel(previous: false))
                .accessibilityIdentifier("scheduleCalendar.next")
            }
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
        }
    }

    /// Whether the day, week, month, or year shown holds today.
    private var showsToday: Bool {
        let context = viewModel.context
        let today = now()
        switch viewModel.mode {
        case .day:
            return context.calendar.isDate(viewModel.selectedDate, inSameDayAs: today)
        case .week:
            return context.weekInterval(containing: viewModel.selectedDate).contains(today)
        case .month:
            return viewModel.selectedMonthKey
                == ScheduleCalendarDateKey(date: context.monthAnchor(containing: today), calendar: context.calendar)
        case .year:
            return context.calendar.isDate(viewModel.monthAnchorDate, equalTo: today, toGranularity: .year)
        }
    }

    private func stepLabel(previous: Bool) -> String {
        switch viewModel.mode {
        case .day: previous ? "이전 날" : "다음 날"
        case .week: previous ? "이전 주" : "다음 주"
        case .month: previous ? "이전 달" : "다음 달"
        case .year: previous ? "이전 해" : "다음 해"
        }
    }

    @ViewBuilder
    private var dayContent: some View {
        if let day = viewModel.presentation?.days.first(where: { $0.dateKey == viewModel.selectedDateKey }) {
            // Each minute the rows read the clock again, so 지금 and what is left follow it.
            TimelineView(.everyMinute) { _ in
                flow(day, referenceNow: now())
            }
        } else if viewModel.isLoading {
            ProgressView("불러오는 중…")
                .foregroundStyle(MaruneVisualFoundation.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 80)
        } else if viewModel.errorMessage != nil {
            ContentUnavailableView {
                Label("일정을 불러오지 못했어요", systemImage: "arrow.clockwise")
            } actions: {
                Button("다시 시도") { viewModel.reload() }
            }
        }
    }

    /// The day's memos, then its blocks and 보호 일정 by start on one line of icons, with the free
    /// time between them, those whose times overlap in one region, and, on today, 지금 before the
    /// first that has not ended.
    private func flow(_ day: ScheduleCalendarDayPresentation, referenceNow: Date) -> some View {
        let calendar = viewModel.context.calendar
        let isToday = calendar.isDate(day.date, inSameDayAs: referenceNow)
        let entries = MaruneTodayFlowEntry.entries(of: day)
        let markerIndex = isToday
            ? MaruneNowTimelineMarker.index(plannedEnds: entries.map(\.end), referenceNow: referenceNow)
            : nil
        let runs = MaruneTodayFlowEntry.overlapRuns(in: entries)
        return VStack(alignment: .leading, spacing: 12) {
            if !day.allDayBlocks.isEmpty {
                memos(day.allDayBlocks)
            }
            if entries.isEmpty {
                MaruneSurface {
                    Text(isToday ? "오늘은 일정이 없어요." : "일정이 없어요.")
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { offset, entry in
                        let run = runs.first { $0.contains(offset) }
                        // A run shows once, as one region, where it begins.
                        if run.map({ offset == $0.lowerBound }) ?? true {
                            if let gap = MaruneTodayFlowEntry.freeMinutes(before: offset, in: entries) {
                                MaruneTodayFreeTimeRow(minutes: gap)
                            }
                            if offset == markerIndex {
                                MaruneTodayNowMarkerRow(referenceNow: referenceNow, calendar: calendar)
                            }
                            if let run {
                                overlapGroup(
                                    run,
                                    entries: entries,
                                    markerIndex: markerIndex,
                                    isToday: isToday,
                                    referenceNow: referenceNow
                                )
                            } else {
                                row(entry, isToday: isToday, referenceNow: referenceNow)
                            }
                        }
                    }
                    if markerIndex == entries.count {
                        MaruneTodayNowMarkerRow(referenceNow: referenceNow, calendar: calendar)
                    }
                }
                .background(alignment: .topLeading) {
                    // The line the icons sit on, from the first icon's middle to the last one's.
                    GeometryReader { proxy in
                        Rectangle()
                            .fill(MaruneVisualFoundation.border)
                            .frame(width: 2, height: max(0, proxy.size.height - 2 * MaruneTodayFlowRow.iconCenter))
                            .offset(x: MaruneTodayFlowRow.iconSize / 2 - 1, y: MaruneTodayFlowRow.iconCenter)
                    }
                    .accessibilityHidden(true)
                }
            }
        }
    }

    /// The things whose times overlap in one region, under the time they share (박건 chose this of
    /// three drafts, 2026-11-30).
    private func overlapGroup(
        _ run: Range<Int>,
        entries: [MaruneTodayFlowEntry],
        markerIndex: Int?,
        isToday: Bool,
        referenceNow: Date
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MaruneTodayOverlapRow(
                minutes: MaruneTodayFlowEntry.sharedMinutes(in: run, of: entries),
                openPlanAdjustment: MaruneTodayFlowEntry.offersMove(run, in: entries, referenceNow: referenceNow)
                    ? openPlanAdjustment : nil
            )
            ForEach(Array(run), id: \.self) { index in
                if index != run.lowerBound, index == markerIndex {
                    MaruneTodayNowMarkerRow(referenceNow: referenceNow, calendar: viewModel.context.calendar)
                }
                row(entries[index], isToday: isToday, referenceNow: referenceNow)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(MaruneVisualFoundation.surface.opacity(0.85))
                .padding(.horizontal, -10)
        }
    }

    private func memos(_ blocks: [ScheduleCalendarBlockPresentation]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(blocks) { item in
                // A 메모 in a 카테고리 takes its color, as its bar in 주 and 월 does (2026-12-01).
                let style = item.categoryColor.map { ScheduleBlockStyle.of(item.category, color: $0) }
                Button {
                    selectedBlock = item
                } label: {
                    Label(item.block.title, systemImage: "note.text")
                        .font(.marune(.subheadline))
                        .foregroundStyle(style?.foreground(item.category) ?? MaruneVisualFoundation.text)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            style?.fill ?? MaruneVisualFoundation.surface.opacity(0.82),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay {
                            if let style {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(style.color, lineWidth: 1)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("core.today.memo.\(item.id.uuidString.lowercased())")
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: MaruneTodayFlowEntry, isToday: Bool, referenceNow: Date) -> some View {
        switch entry.kind {
        case .block(let item):
            let today = TodayCommandBlockPresentation(block: item.block, execution: item.execution)
            let recoveryActions = isToday ? planningRecoveryActions?(today) : nil
            MaruneTodayFlowRow(
                entry: entry,
                calendar: viewModel.context.calendar,
                referenceNow: referenceNow,
                isToday: isToday,
                isConfirming: executionCoordinator?.isConfirming(item.id) == true,
                confirmDone: executionAction(for: today, outcome: .done),
                confirmNotDone: executionAction(for: today, outcome: .notDone),
                confirmPartial: partialAction(for: today),
                clearRecord: clearAction(for: today),
                repairDuration: isToday ? repairDuration(for: today) : nil,
                beginRepair: recoveryActions?.beginRepair,
                beginGeneralReplan: recoveryActions?.beginGeneralReplan,
                open: { selectedBlock = item }
            )
        case .recurring(let item):
            MaruneTodayFlowRow(
                entry: entry,
                calendar: viewModel.context.calendar,
                referenceNow: referenceNow,
                isToday: isToday,
                isConfirming: false,
                confirmDone: nil,
                confirmNotDone: nil,
                confirmPartial: nil,
                clearRecord: nil,
                repairDuration: nil,
                beginRepair: nil,
                beginGeneralReplan: nil,
                open: lifeFrameModel == nil ? nil : { openLifeFrame(item.patternID) }
            )
        }
    }

    /// A block that ended with no record takes one, and a block with a record takes another in its place,
    /// on today and on any day before it (박건, 2026-12-03).
    private func executionAction(
        for item: TodayCommandBlockPresentation,
        outcome: MaruneNowExecutionOutcome
    ) -> (() -> Void)? {
        guard let executionCoordinator,
              item.block.kind != .appleFixed,
              item.block.approvalSource != .calendarImport,
              !item.block.isAllDay,
              item.block.plannedStart < item.block.plannedEnd else { return nil }
        if let record = item.execution {
            guard executionCoordinator.canCorrect, record.finalizedAt != nil else { return nil }
        } else {
            guard item.block.plannedEnd <= now() else { return nil }
        }
        return {
            Task { @MainActor in
                let didRecord = if let record = item.execution {
                    await executionCoordinator.correct(record, to: outcome, blockID: item.id, at: now())
                } else {
                    await executionCoordinator.confirm(outcome, block: item.block, at: now())
                }
                if didRecord { viewModel.reload() }
            }
        }
    }

    private func repairDuration(for item: TodayCommandBlockPresentation) -> PlanningDuration? {
        guard let planned = try? PlanningDuration(minutes: plannedMinutes(for: item.block)) else { return nil }
        return MaruneNowRepairOffer.unusedDuration(
            plannedDuration: planned,
            executionState: item.execution?.executionState,
            executionSource: item.execution?.source ?? .unknown,
            actualDurationSeconds: item.execution?.actualDurationSeconds
        )
    }

    /// Takes the record of a block back, so it has none and takes one again.
    private func clearAction(for item: TodayCommandBlockPresentation) -> (() -> Void)? {
        guard let executionCoordinator, executionCoordinator.canClear,
              let record = item.execution, record.finalizedAt != nil,
              item.block.kind != .appleFixed, item.block.approvalSource != .calendarImport else { return nil }
        return {
            Task { @MainActor in
                if await executionCoordinator.clear(record, blockID: item.id, at: now()) {
                    viewModel.reload()
                }
            }
        }
    }

    private func partialAction(for item: TodayCommandBlockPresentation) -> (() -> Void)? {
        let options = partialOptions(for: item)
        guard executionAction(for: item, outcome: .done) != nil,
              let first = options.first else { return nil }
        let recorded = recordedPartialMinutes(for: item).flatMap { options.contains($0) ? $0 : nil }
        return {
            selectedPartialMinutes = recorded ?? first
            pendingPartial = MaruneNowPendingPartial(item: item)
        }
    }

    private func partialOptions(for item: TodayCommandBlockPresentation) -> [Int] {
        MaruneNowPartialDurationPickerPolicy.options(
            maximumMinutes: plannedMinutes(for: item.block),
            retainedMinutes: recordedPartialMinutes(for: item)
        )
    }

    /// The minutes a 일부 record keeps, so changing them starts from them.
    private func recordedPartialMinutes(for item: TodayCommandBlockPresentation) -> Int? {
        guard let record = item.execution, record.executionState == .partial,
              let seconds = record.actualDurationSeconds, seconds > 0, seconds % 60 == 0 else { return nil }
        return seconds / 60
    }

    private func confirmPartial(for item: TodayCommandBlockPresentation, minutes: Int) {
        guard let duration = try? PlanningDuration(minutes: minutes),
              let action = executionAction(for: item, outcome: .partial(duration)) else { return }
        action()
    }

    private func plannedMinutes(for block: ScheduleBlockSnapshot) -> Int {
        Int(block.plannedEnd.timeIntervalSince(block.plannedStart) / 60)
    }
}

/// One thing on 일's flow: a block, or a 보호 일정 such as 수면 or 수업.
struct MaruneTodayFlowEntry: Identifiable {
    enum Kind {
        case block(ScheduleCalendarBlockPresentation)
        case recurring(ScheduleCalendarRecurringItem)
    }

    let kind: Kind

    var id: String {
        switch kind {
        case .block(let item): item.id.uuidString
        case .recurring(let item): item.id
        }
    }

    var start: Date {
        switch kind {
        case .block(let item): item.block.plannedStart
        case .recurring(let item): item.interval.start
        }
    }

    var end: Date {
        switch kind {
        case .block(let item): item.block.plannedEnd
        case .recurring(let item): item.interval.end
        }
    }

    var title: String {
        switch kind {
        case .block(let item): item.block.title
        case .recurring(let item): item.title
        }
    }

    /// The icon's circle and glyph: the 카테고리's tile when the block has a 카테고리 color, and
    /// otherwise the hue its block takes on the calendar, so it reads as it does in 주 (박건,
    /// 2026-11-28; both were the tile's gray). Fixed reality there is slate (보호 일정, 일정, Apple
    /// 일정): a slate tint with a slate glyph. Marune's own work there is indigo: an indigo tile.
    var iconColors: (fill: Color, glyph: Color) {
        let style = switch kind {
        case .block(let item): ScheduleBlockStyle.of(item.category, color: item.categoryColor)
        case .recurring(let item): ScheduleBlockStyle.of(.lifeFrame, color: item.categoryColor)
        }
        return switch style.hue {
        case .slate: (Self.slateFill, MaruneVisualFoundation.slate)
        case .category(let color): (MaruneCategoryPalette.tileFill(color), MaruneCategoryPalette.tileGlyph(color))
        case .indigo: (Self.indigoFill, MaruneCategoryPalette.lightText.color)
        }
    }

    /// Slate at 30% over the opaque base, opaque so the line of icons does not show through it.
    private static let slateFill = MaruneRGB(0.48, 0.55, 0.77)
        .drawn(at: 0.30, over: MaruneCategoryPalette.blockBase).color

    /// Indigo filled as a 카테고리 tile fills its color, at 0.80 over the opaque base. The light glyph
    /// reads about 8:1 on it.
    private static let indigoFill = MaruneRGB(0.30, 0.26, 0.76)
        .drawn(at: MaruneCategoryPalette.projectTaskFill, over: MaruneCategoryPalette.blockBase).color

    /// The timeline's icon for the kind, the checklist of a 할 일, and the shield of 보호 일정.
    var symbol: String {
        switch kind {
        case .block(let item): item.category.timelineSystemImage ?? "checklist"
        case .recurring: "shield"
        }
    }

    static func entries(of day: ScheduleCalendarDayPresentation) -> [Self] {
        (day.timedBlocks.map { Self(kind: .block($0)) } + day.recurringItems.map { Self(kind: .recurring($0)) })
            .sorted { ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id) }
    }

    /// The free time before `index`, from the latest end before it, when it is 30 minutes or more.
    static func freeMinutes(before index: Int, in entries: [Self]) -> Int? {
        guard index > 0, let latestEnd = entries[..<index].map(\.end).max() else { return nil }
        let minutes = Int(entries[index].start.timeIntervalSince(latestEnd) / 60)
        return minutes >= 30 ? minutes : nil
    }

    /// The minutes in a run when two or more of its entries happen at once.
    static func sharedMinutes(in run: Range<Int>, of entries: [Self]) -> Int {
        // The starts and ends in time order, an end before a start at the same time, so two that
        // only meet share nothing.
        let edges = run.flatMap { [(entries[$0].start, 1), (entries[$0].end, -1)] }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }
        var open = 0
        var shared: TimeInterval = 0
        var last: Date?
        for (time, step) in edges {
            if open >= 2, let last { shared += time.timeIntervalSince(last) }
            open += step
            last = time
        }
        return Int(shared / 60)
    }

    /// The runs of two or more entries whose times overlap, as ranges of `entries`, which are in
    /// start order. One that starts when all before it have ended, or later, begins a new run.
    static func overlapRuns(in entries: [Self]) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var runStart = 0
        var latestEnd: Date?
        for index in entries.indices {
            if let end = latestEnd, entries[index].start < end {
                latestEnd = max(end, entries[index].end)
                continue
            }
            if index - runStart > 1 { runs.append(runStart..<index) }
            runStart = index
            latestEnd = entries[index].end
        }
        if entries.count - runStart > 1 { runs.append(runStart..<entries.count) }
        return runs
    }

    /// Whether a plan can move it: Marune's own work (a 할 일, a 프로젝트 할 일, or a 루틴), and not an
    /// 일정, an Apple 일정, a 메모, or a 보호 일정.
    var isMarunePlan: Bool {
        guard case .block(let item) = kind else { return false }
        return switch item.category {
        case .routine, .projectTask, .standaloneTask: true
        case .lifeFrame, .fixedEvent, .external, .memo: false
        }
    }

    /// A plan of Marune's that Plan may move, on the terms ResourceModelBuilder gives a block's
    /// policy: one that has not begun, is not pinned, and is flexible.
    func isMovablePlan(referenceNow: Date) -> Bool {
        guard isMarunePlan, case .block(let item) = kind else { return false }
        return item.block.plannedStart >= referenceNow
            && !item.block.isUserLocked
            && item.block.constraint == .flexible
            && item.block.blocksPlanning
    }

    /// Whether planning places nothing over it, as Plan reads an overlap (CurrentPlanHealthEvaluator).
    var blocksPlanning: Bool {
        switch kind {
        case .block(let item): item.block.planState == .planned && item.block.blocksPlanning
        case .recurring: true
        }
    }

    /// Whether a run holds a plan that Plan can move off something it overlaps, so that the
    /// review of plans that overlap has one to show. One that has begun or is pinned stays put.
    static func offersMove(_ run: Range<Int>, in entries: [Self], referenceNow: Date) -> Bool {
        run.contains { plan in
            entries[plan].isMovablePlan(referenceNow: referenceNow) && run.contains { other in
                other != plan && entries[other].blocksPlanning
                    && entries[plan].start < entries[other].end
                    && entries[other].start < entries[plan].end
            }
        }
    }
}

/// A row of 일's flow: the kind's icon in the 카테고리's color on the line, the time and the title,
/// and at the end what is left of it while it runs and its record.
private struct MaruneTodayFlowRow: View {
    static let iconSize: CGFloat = 36
    static let verticalPadding: CGFloat = 9
    static var iconCenter: CGFloat { verticalPadding + iconSize / 2 }

    let entry: MaruneTodayFlowEntry
    let calendar: Calendar
    let referenceNow: Date
    let isToday: Bool
    let isConfirming: Bool
    let confirmDone: (() -> Void)?
    let confirmNotDone: (() -> Void)?
    let confirmPartial: (() -> Void)?
    let clearRecord: (() -> Void)?
    let repairDuration: PlanningDuration?
    let beginRepair: ((PlanningDuration) -> Void)?
    let beginGeneralReplan: (() -> Void)?
    let open: (() -> Void)?

    private var isCurrent: Bool {
        isToday && entry.start <= referenceNow && referenceNow < entry.end
    }

    private var timeText: String {
        let minutes = Int(entry.end.timeIntervalSince(entry.start) / 60)
        let range = "\(ScheduleCalendarPresentationText.time(entry.start, calendar: calendar))–\(ScheduleCalendarPresentationText.time(entry.end, calendar: calendar))"
        return "\(range) (\(WeeklyPlanListView.durationText(minutes)))"
    }

    private var remainingText: String? {
        guard isCurrent else { return nil }
        let minutes = Int(ceil(entry.end.timeIntervalSince(referenceNow) / 60))
        return "\(WeeklyPlanListView.durationText(minutes)) 남음"
    }

    /// What was done of a block recorded as 일부 (박건, 2026-12-03).
    private var partialText: String? {
        guard meaning == .partial, let seconds = item?.execution?.actualDurationSeconds,
              seconds >= 60 else { return nil }
        return "\(WeeklyPlanListView.durationText(seconds / 60)) 함"
    }

    private var item: ScheduleCalendarBlockPresentation? {
        if case .block(let item) = entry.kind { return item }
        return nil
    }

    private var meaning: MaruneNowExecutionMeaning? {
        item.map {
            .resolve(status: $0.executionStatus, blockEnd: $0.block.plannedEnd, referenceNow: referenceNow)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                // A row with nothing to open is not a button: a disabled one would draw it dimmed.
                if let open {
                    Button(action: open) { summary }
                        .buttonStyle(.plain)
                        .accessibilityLabel(accessibilityText)
                } else {
                    summary
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(accessibilityText)
                }
                if let endText = remainingText ?? partialText {
                    Text(endText)
                        .font(.marune(.footnote, weight: .semibold).monospacedDigit())
                        .foregroundStyle(MaruneVisualFoundation.amber)
                }
                recordControl
            }
            if let repairDuration, let beginRepair, let beginGeneralReplan, let item {
                HStack(spacing: 8) {
                    Button("다시 잡기") { beginRepair(repairDuration) }
                        .accessibilityIdentifier("core.now.repair.\(item.id.uuidString.lowercased())")
                    Button("다시 계획하기", action: beginGeneralReplan)
                        .accessibilityIdentifier("core.now.replan.\(item.id.uuidString.lowercased())")
                }
                .buttonStyle(.bordered)
                .padding(.leading, Self.iconSize + 12)
            }
        }
        .padding(.vertical, Self.verticalPadding)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(rowIdentifier)
    }

    private var summary: some View {
        HStack(alignment: .center, spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 2) {
                Text(timeText)
                    .font(.marune(.subheadline).monospacedDigit())
                    .foregroundStyle(isCurrent ? MaruneVisualFoundation.amber : MaruneVisualFoundation.secondary)
                Text(entry.title)
                    .font(.marune(.headline))
                    .foregroundStyle(MaruneVisualFoundation.text)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private var icon: some View {
        Image(systemName: entry.symbol)
            .font(.marune(.callout, weight: .semibold))
            .foregroundStyle(entry.iconColors.glyph)
            .frame(width: Self.iconSize, height: Self.iconSize)
            .background(entry.iconColors.fill, in: Circle())
            .overlay {
                if isCurrent {
                    Circle()
                        .stroke(MaruneVisualFoundation.amber, lineWidth: 2)
                        .padding(-3)
                }
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var recordControl: some View {
        if let item, item.category != .external, let meaning {
            MaruneTodayRecordControl(
                item: item,
                meaning: meaning,
                isConfirming: isConfirming,
                confirmDone: confirmDone,
                confirmNotDone: confirmNotDone,
                confirmPartial: confirmPartial,
                clearRecord: clearRecord
            )
        }
    }

    private var accessibilityText: String {
        var parts = [entry.title, timeText]
        if let remainingText { parts.append(remainingText) }
        if let meaning, item?.category != .external { parts.append(meaning.label) }
        if let partialText { parts.append(partialText) }
        return parts.joined(separator: ", ")
    }

    private var rowIdentifier: String {
        guard let meaning else { return "core.today.protected" }
        return switch meaning {
        case .scheduled: "core.now.block.scheduled"
        case .unconfirmed: "core.now.block.unconfirmed"
        case .inProgress: "core.now.block.in-progress"
        case .completed: "core.now.block.completed"
        case .partial: "core.now.block.partial"
        case .explicitlyNotDone: "core.now.block.not-done"
        }
    }
}

/// The record of a block: a circle to tap for 완료, held for 일부 and 못 함, on a block that ended with no
/// record; the record once there is one, whose tap offers the three again and 기록 없음, so a mistaken one
/// can be changed or taken back (박건, 2026-12-02 and 2026-12-03); a faint circle for a block still to
/// come. A 보호 일정 or an Apple 일정 takes no record. 일's list and its time grid share it.
private struct MaruneTodayRecordControl: View {
    let item: ScheduleCalendarBlockPresentation
    let meaning: MaruneNowExecutionMeaning
    let isConfirming: Bool
    let confirmDone: (() -> Void)?
    let confirmNotDone: (() -> Void)?
    let confirmPartial: (() -> Void)?
    let clearRecord: (() -> Void)?
    /// 다시 잡기 and 다시 계획하기, which the list has under its row.
    var repair: (() -> Void)? = nil
    var replan: (() -> Void)? = nil
    /// The height of the block of the time grid it is drawn on, over its color; nil in the list.
    var blockHeight: CGFloat? = nil

    private var id: String { item.id.uuidString.lowercased() }

    var body: some View {
        if isConfirming {
            ProgressView()
                .tint(MaruneVisualFoundation.lavender)
                .frame(width: 30, height: 30)
                .accessibilityLabel("실행 결과 기록 중")
        } else if meaning == .unconfirmed, let confirmDone {
            Menu {
                if let confirmPartial {
                    Button("일부", systemImage: "circle.lefthalf.filled", action: confirmPartial)
                        .accessibilityIdentifier("core.now.execution.partial.\(id)")
                }
                if let confirmNotDone {
                    Button("못 함", systemImage: "xmark.circle", action: confirmNotDone)
                }
            } label: {
                mark("circle", color: blockHeight == nil ? MaruneVisualFoundation.secondary : MaruneVisualFoundation.text)
            } primaryAction: {
                confirmDone()
            }
            .accessibilityLabel("완료로 기록")
            .accessibilityHint("길게 누르면 일부나 못 함으로 기록해요")
            .accessibilityIdentifier("core.now.execution.done.\(id)")
        } else if meaning == .scheduled || meaning == .unconfirmed {
            mark("circle", color: MaruneVisualFoundation.secondary.opacity(0.35))
                .accessibilityHidden(true)
        } else if meaning != .inProgress, let confirmDone {
            Menu {
                recordChoice(.completed) {
                    if meaning != .completed { confirmDone() }
                }
                if let confirmPartial {
                    recordChoice(.partial, choose: confirmPartial)
                }
                if let confirmNotDone {
                    recordChoice(.explicitlyNotDone) {
                        if meaning != .explicitlyNotDone { confirmNotDone() }
                    }
                }
                if let clearRecord {
                    Divider()
                    Button("기록 없음", systemImage: "circle", action: clearRecord)
                }
                if repair != nil || replan != nil {
                    Divider()
                    if let repair { Button("다시 잡기", systemImage: "arrow.counterclockwise", action: repair) }
                    if let replan { Button("다시 계획하기", systemImage: "calendar", action: replan) }
                }
            } label: {
                mark(meaning.icon, color: statusColor)
            }
            .accessibilityLabel("기록")
            .accessibilityValue(meaning.label)
            .accessibilityHint("두 번 탭하면 기록을 바꿀 수 있어요")
            .accessibilityIdentifier("core.now.execution.change.\(id)")
        } else {
            mark(meaning.icon, color: statusColor)
                .accessibilityLabel(meaning.label)
        }
    }

    @ViewBuilder
    private func mark(_ icon: String, color: Color) -> some View {
        if let blockHeight {
            // A dark disc, so the mark reads on any 카테고리 color, no taller than its block.
            let size = min(max(blockHeight - 4, 9), 20)
            Image(systemName: icon)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .foregroundStyle(color)
                .background(Circle().fill(MaruneVisualFoundation.midnight.opacity(0.75)).padding(-1))
                .frame(width: 36, height: min(blockHeight, 30))
                .contentShape(Rectangle())
        } else {
            Image(systemName: icon)
                .font(.marune(.title2))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
        }
    }

    /// One of the three outcomes in the menu of a block with a record, checked when it is the record.
    private func recordChoice(
        _ outcome: MaruneNowExecutionMeaning,
        choose: @escaping () -> Void
    ) -> some View {
        Toggle(isOn: Binding(get: { meaning == outcome }, set: { _ in choose() })) {
            Label(outcome.label, systemImage: outcome.icon)
        }
    }

    private var statusColor: Color {
        switch meaning {
        case .completed: MaruneVisualFoundation.success
        case .partial: MaruneVisualFoundation.amber
        case .explicitlyNotDone: MaruneVisualFoundation.notDone
        case .inProgress: MaruneVisualFoundation.lavender
        case .scheduled, .unconfirmed: MaruneVisualFoundation.secondary
        }
    }
}

/// The free time between two things of the day, under the line of icons.
private struct MaruneTodayFreeTimeRow: View {
    let minutes: Int

    var body: some View {
        Text("빈 시간 \(WeeklyPlanListView.durationText(minutes))")
            .font(.marune(.footnote))
            .foregroundStyle(MaruneVisualFoundation.secondary.opacity(0.8))
            .padding(.leading, MaruneTodayFlowRow.iconSize + 12)
            .padding(.vertical, 6)
            .accessibilityIdentifier("core.today.free")
    }
}

/// The time the things of a region share, at its top, as 빈 시간 gives the time between two that
/// do not meet, with 옮길 계획 보기 when Plan can move a plan of Marune's among them.
private struct MaruneTodayOverlapRow: View {
    let minutes: Int
    let openPlanAdjustment: (@MainActor () -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Label("겹친 시간 \(WeeklyPlanListView.durationText(minutes))", systemImage: "square.on.square")
                .font(.marune(.footnote, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.text)
            Spacer(minLength: 8)
            if let openPlanAdjustment {
                Button("옮길 계획 보기", action: openPlanAdjustment)
                    .font(.marune(.footnote, weight: .semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("core.today.overlap.adjust")
            }
        }
        .padding(.leading, MaruneTodayFlowRow.iconSize + 12)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("core.today.overlap")
    }
}

/// 지금 on the line of icons, between what has ended and what is still to come.
private struct MaruneTodayNowMarkerRow: View {
    let referenceNow: Date
    let calendar: Calendar

    private var time: String {
        TodayCommandPresentationText.time(referenceNow, calendar: calendar)
    }

    var body: some View {
        HStack(spacing: 0) {
            Circle()
                .fill(MaruneVisualFoundation.amber)
                .frame(width: 9, height: 9)
                .frame(width: MaruneTodayFlowRow.iconSize)
            Text("지금 \(time)")
                .font(.marune(.caption, weight: .semibold).monospacedDigit())
                .foregroundStyle(MaruneVisualFoundation.amber)
                .padding(.horizontal, 8)
            Rectangle()
                .fill(MaruneVisualFoundation.amber.opacity(0.7))
                .frame(height: 1)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("지금 \(time)")
        .accessibilityIdentifier("core.now.timeline.now")
    }
}

private struct MaruneNowPartialDurationSheet: View {
    let options: [Int]
    @Binding var selectedMinutes: Int
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("실제 진행 시간")
                .font(.marune(.title3, weight: .bold))
                .foregroundStyle(MaruneVisualFoundation.text)
            Text("실제로 얼마나 했는지 골라 주세요.")
                .font(.marune(.subheadline))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            Picker("분", selection: $selectedMinutes) {
                ForEach(options, id: \.self) { minutes in
                    Text("\(minutes)분").tag(minutes)
                }
            }
            .pickerStyle(.wheel)
            .accessibilityIdentifier("core.now.execution.partial.picker")
            HStack(spacing: 10) {
                Button("취소", action: cancel)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("core.now.execution.partial.cancel")
                Button("기록", action: confirm)
                    .buttonStyle(MarunePrimaryButtonStyle())
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("core.now.execution.partial.confirm")
            }
        }
        .padding(24)
    }
}
