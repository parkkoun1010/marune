import Foundation
import Observation

struct ScheduleCalendarDataSource: Sendable {
    let fetchDay: @Sendable (ScheduleQuery) async throws -> ScheduleWindowSnapshot
    let fetchWeek: @Sendable (ScheduleQuery) async throws -> ScheduleWindowSnapshot
    let fetchMonth: @Sendable (ScheduleQuery) async throws -> ScheduleWindowSnapshot
    let cancelPlan: (@Sendable (UUID, Date, Date) async throws -> ScheduleBlockSnapshot)?
    let changeTime: ScheduleBlockTimeChangeHandler?
    /// Hands a pinned plan back to Marune (step 2 S3).
    let releasePin: (@Sendable (UUID, Date, Date) async throws -> ScheduleBlockSnapshot)?
    /// Changes the 카테고리 of the task or the routine a block is for, from its detail (2026-11-27).
    let changeCategory: ScheduleBlockCategoryChangeHandler?
    /// Renames the task, 일정, or routine a block is for, from its detail (2026-11-27).
    let rename: ScheduleBlockRenameHandler?
    /// Makes an 일정 again at its time, from the menu of a block held on 일 or 주 (2026-12-03).
    let duplicate: (@Sendable (UUID, Date, Date) async throws -> ScheduleBlockSnapshot)?
    /// Moves a 메모 Marune owns to other dates, from its detail (2026-12-01).
    let changeMemoDates: (@Sendable (ScheduleBlockSnapshot, MemoDateRange, Date) async throws
        -> ScheduleBlockSnapshot)?
    let fetchRecurringItems: (@Sendable (DateInterval, Calendar) async throws
        -> [ScheduleCalendarRecurringItem])?
    /// The 카테고리 with their colors (2026-11-20, stored since 2026-11-21).
    let fetchLifeAreaList: (@Sendable () async throws -> [LifeAreaListEntry])?
    /// The name of the project each 할 일 and 루틴 is in now, by the item, for Today's search (2026-12-03).
    let fetchProjectTitles: (@Sendable () async throws -> [UUID: String])?
    /// What the 보호 일정 editor of 관리 reads and saves through, so a 보호 일정's row in 일 opens
    /// that editor (박건, 2026-12-01).
    let lifeFrameOwner: PlanningPersistenceOwner?

    init(
        fetchDay: @escaping @Sendable (ScheduleQuery) async throws -> ScheduleWindowSnapshot,
        fetchWeek: @escaping @Sendable (ScheduleQuery) async throws -> ScheduleWindowSnapshot,
        fetchMonth: (@Sendable (ScheduleQuery) async throws -> ScheduleWindowSnapshot)? = nil,
        cancelPlan: (@Sendable (UUID, Date, Date) async throws -> ScheduleBlockSnapshot)? = nil,
        changeTime: ScheduleBlockTimeChangeHandler? = nil,
        fetchRecurringItems: (@Sendable (DateInterval, Calendar) async throws
            -> [ScheduleCalendarRecurringItem])? = nil,
        fetchLifeAreaList: (@Sendable () async throws -> [LifeAreaListEntry])? = nil
    ) {
        self.fetchDay = fetchDay
        self.fetchWeek = fetchWeek
        self.fetchMonth = fetchMonth ?? fetchWeek
        self.cancelPlan = cancelPlan
        self.changeTime = changeTime
        releasePin = nil
        changeCategory = nil
        rename = nil
        duplicate = nil
        changeMemoDates = nil
        lifeFrameOwner = nil
        self.fetchRecurringItems = fetchRecurringItems
        self.fetchLifeAreaList = fetchLifeAreaList
        fetchProjectTitles = nil
    }

    /// Without the app's planning source, time changes read Marune's own store;
    /// the live app passes the Calendar-inclusive source Direct Add uses.
    init(
        scheduleStore: ScheduleStoreActor,
        planningDataSource: PlanningCommandDataSource? = nil,
        calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        changeTime = ScheduleBlockTimeChangeHandler(
            scheduleStore: scheduleStore,
            planningDataSource: planningDataSource ?? PlanningCommandDataSource(
                store: scheduleStore,
                calendar: calendar,
                currentTimeProvider: now
            ),
            calendar: calendar,
            now: now
        )
        fetchDay = { query in
            try await scheduleStore.fetchDaySchedule(query: query)
        }
        fetchWeek = { query in
            try await scheduleStore.fetchWeekSchedule(query: query)
        }
        fetchMonth = { query in
            try await scheduleStore.fetchMonthSchedule(query: query)
        }
        cancelPlan = { blockID, expectedUpdatedAt, cancellationDate in
            try await scheduleStore.cancelBlock(
                id: blockID,
                expectedUpdatedAt: expectedUpdatedAt,
                at: cancellationDate
            )
        }
        releasePin = { blockID, expectedUpdatedAt, date in
            try await scheduleStore.releasePinnedBlock(
                id: blockID,
                expectedUpdatedAt: expectedUpdatedAt,
                at: date
            )
        }
        changeCategory = ScheduleBlockCategoryChangeHandler(scheduleStore: scheduleStore, calendar: calendar)
        rename = ScheduleBlockRenameHandler(scheduleStore: scheduleStore, calendar: calendar)
        duplicate = { blockID, expectedUpdatedAt, date in
            try await scheduleStore.duplicateSchedule(
                id: blockID,
                expectedUpdatedAt: expectedUpdatedAt,
                at: date
            )
        }
        changeMemoDates = { block, dates, date in
            try await scheduleStore.updateInternalBlock(
                id: block.id,
                expectedUpdatedAt: block.updatedAt,
                draft: ScheduleBlockDraft(memo: block, dates: dates),
                at: date
            )
        }
        lifeFrameOwner = scheduleStore
        fetchRecurringItems = { interval, calendar in
            let patterns = try await scheduleStore.fetchRecurringTimePatterns()
            let byID = Dictionary(uniqueKeysWithValues: patterns.map { ($0.id, $0) })
            return try RecurringTimePatternProjector().project(
                patterns,
                within: PlanningTimeInterval(start: interval.start, end: interval.end),
                calendar: calendar
            ).compactMap { constraint in
                // A flexible protection only reserves part of its window, so
                // drawing the whole window would say more than is true.
                guard constraint.constraintKind != .flexibleProtected else { return nil }
                // The travel before and after a time is a row of its own, so it reads 이동
                // instead of repeating the time's name (박건, 2026-12-01).
                let isTravel = constraint.constraintKind == .travelBefore
                    || constraint.constraintKind == .travelAfter
                return ScheduleCalendarRecurringItem(
                    patternID: constraint.patternID,
                    title: isTravel
                        ? ScheduleCalendarPresentationText.kind(.transit)
                        : (byID[constraint.patternID]?.label ?? ""),
                    interval: DateInterval(
                        start: constraint.interval.start,
                        end: constraint.interval.end
                    ),
                    lifeAreaID: byID[constraint.patternID]?.lifeAreaID
                )
            }
        }
        fetchLifeAreaList = {
            try await scheduleStore.fetchLifeAreaList()
        }
        fetchProjectTitles = {
            try await scheduleStore.fetchProjectTitlesByItem()
        }
    }
}

extension [LifeAreaListEntry] {
    /// The colors the timeline draws by 카테고리: a 카테고리 draws its stored color only while it is
    /// active (2026-11-21).
    var activeColors: [UUID: LifeAreaColor] {
        Dictionary(
            compactMap { area in area.isArchived ? nil : area.color.map { (area.id, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Their icons on the same terms.
    var activeSymbols: [UUID: String] {
        Dictionary(
            compactMap { area in area.isArchived ? nil : area.symbolName.map { (area.id, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
    }
}

@MainActor
@Observable
final class ScheduleCalendarViewModel {
    private(set) var selectedDate: Date
    private(set) var monthAnchorDate: Date
    private(set) var mode: ScheduleCalendarMode
    private(set) var presentation: ScheduleCalendarPresentation?
    private(set) var dayPageDates: [Date] = []
    private(set) var monthPageDates: [Date] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    let context: ScheduleCalendarContext
    private let dataSource: ScheduleCalendarDataSource
    private let now: @Sendable () -> Date
    private var requestID: UUID?
    private var loadTask: Task<Void, Never>?
    private var hasStarted = false
    private var monthReturnAnchor: Date?
    private var weekWindowRange: DateInterval?

    init(
        dataSource: ScheduleCalendarDataSource,
        initialDate: Date? = nil,
        initialMode: ScheduleCalendarMode = .day,
        calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.dataSource = dataSource
        self.now = now
        context = ScheduleCalendarContext(calendar: calendar)
        let startingDate = initialDate ?? now()
        selectedDate = startingDate
        monthAnchorDate = startingDate
        mode = initialMode
    }

    var title: String {
        switch mode {
        case .day:
            ScheduleCalendarPresentationText.dayTitle(
                selectedDate,
                calendar: context.calendar
            )
        case .week:
            ScheduleCalendarPresentationText.weekTitle(
                context.weekInterval(containing: selectedDate),
                calendar: context.calendar
            )
        case .month:
            ScheduleCalendarPresentationText.monthTitle(
                monthAnchorDate,
                calendar: context.calendar
            )
        case .year:
            "\(context.calendar.component(.year, from: monthAnchorDate))년"
        }
    }

    var canReturnToMonth: Bool {
        mode == .day && monthReturnAnchor != nil
    }

    var selectedDateKey: ScheduleCalendarDateKey {
        ScheduleCalendarDateKey(date: selectedDate, calendar: context.calendar)
    }

    var selectedMonthKey: ScheduleCalendarDateKey {
        ScheduleCalendarDateKey(
            date: context.monthAnchor(containing: monthAnchorDate),
            calendar: context.calendar
        )
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        reload()
    }

    func reload() {
        loadTask?.cancel()
        if mode == .year {
            // 년 shows dates alone, as Apple Calendar's year does, so it reads nothing.
            requestID = nil
            isLoading = false
            errorMessage = nil
            return
        }
        let requestID = UUID()
        self.requestID = requestID
        isLoading = true
        errorMessage = nil

        let mode = mode
        let anchorDate = mode == .month ? monthAnchorDate : selectedDate
        let interval = range(for: mode, selectedDate: anchorDate)
        let loadedDayPageDates = mode == .day
            ? context.dayPageDates(containing: anchorDate)
            : []
        let loadedMonthPageDates = mode == .month
            ? context.monthPageDates(containing: anchorDate)
            : []
        weekWindowRange = mode == .week ? interval : nil
        let dates = context.dates(in: interval)
        let query = ScheduleQuery(start: interval.start, end: interval.end)
        let dataSource = dataSource
        let builder = ScheduleCalendarProjectionBuilder(context: context)

        loadTask = Task { [weak self] in
            do {
                let snapshot: ScheduleWindowSnapshot
                switch mode {
                case .day:
                    snapshot = try await dataSource.fetchDay(query)
                case .week:
                    snapshot = try await dataSource.fetchWeek(query)
                case .month:
                    snapshot = try await dataSource.fetchMonth(query)
                case .year:
                    return // reload returns before this for 년.
                }
                try Task.checkCancellation()
                // This layer is context only: a pattern that cannot be read
                // must not take the whole timetable down with it.
                let recurringItems = (try? await dataSource.fetchRecurringItems?(
                    interval,
                    builder.context.calendar
                )) ?? []
                // Colors are context too: without the list everything draws neutral. A 카테고리
                // draws its stored color only while it is active (2026-11-21).
                let areas = (try? await dataSource.fetchLifeAreaList?()) ?? []
                try Task.checkCancellation()
                let projection = await Task.detached(priority: .userInitiated) {
                    builder.makePresentation(
                        snapshot: snapshot,
                        dates: dates,
                        recurringItems: recurringItems,
                        categoryColors: areas.activeColors,
                        categorySymbols: areas.activeSymbols
                    )
                }.value
                try Task.checkCancellation()
                guard let self, self.requestID == requestID else { return }
                self.presentation = projection
                self.dayPageDates = loadedDayPageDates
                self.monthPageDates = loadedMonthPageDates
                self.isLoading = false
            } catch is CancellationError {
                guard let self, self.requestID == requestID else { return }
                self.isLoading = false
            } catch {
                guard let self, self.requestID == requestID else { return }
                self.presentation = nil
                self.isLoading = false
                self.errorMessage = "시간표를 불러오지 못했어요. 다시 시도해 주세요."
            }
        }
    }

    func waitForCurrentLoad() async {
        await loadTask?.value
    }

    func cancelLoading() {
        requestID = nil
        loadTask?.cancel()
        loadTask = nil
        isLoading = false
    }

    func goPrevious() {
        switch mode {
        case .day:
            moveDay(by: -1)
        case .week:
            selectedDate = context.addingWeeks(-1, to: selectedDate)
            reload()
        case .month:
            moveMonth(by: -1)
        case .year:
            moveYear(by: -1)
        }
    }

    func goNext() {
        switch mode {
        case .day:
            moveDay(by: 1)
        case .week:
            selectedDate = context.addingWeeks(1, to: selectedDate)
            reload()
        case .month:
            moveMonth(by: 1)
        case .year:
            moveYear(by: 1)
        }
    }

    func goToday() {
        selectedDate = now()
        monthAnchorDate = selectedDate
        monthReturnAnchor = nil
        reload()
    }

    func selectDate(_ date: Date) {
        selectedDate = date
        // 월 and 년 show the month and the year of their anchor, so a date picked there moves it.
        if mode == .month || mode == .year {
            monthAnchorDate = date
        }
        monthReturnAnchor = nil
        reload()
    }

    func setMode(_ mode: ScheduleCalendarMode) {
        guard self.mode != mode else { return }
        // 년 shows the year of the month in view, or of the day or week it comes from.
        if mode == .month || (mode == .year && self.mode != .month) {
            monthAnchorDate = selectedDate
        }
        self.mode = mode
        monthReturnAnchor = nil
        reload()
    }

    func selectWeekDay(_ date: Date) {
        selectedDate = date
        mode = .day
        monthReturnAnchor = nil
        reload()
    }

    func updateWeekViewport(_ dateKey: ScheduleCalendarDateKey) {
        guard mode == .week,
              let date = dateKey.date(in: context.calendar) else {
            return
        }
        selectedDate = date
        if needsWeekWindowRecenter(around: date) {
            reload()
        }
    }

    func updateDayViewport(_ dateKey: ScheduleCalendarDateKey) {
        guard mode == .day,
              dateKey != selectedDateKey,
              let date = dateKey.date(in: context.calendar) else {
            return
        }
        selectedDate = date
    }

    func updateMonthViewport(_ dateKey: ScheduleCalendarDateKey) {
        guard mode == .month,
              dateKey != selectedMonthKey,
              let date = dateKey.date(in: context.calendar) else {
            return
        }
        selectMonth(containing: date)
    }

    func settleDayViewport() {
        guard mode == .day, needsDayWindowRecenter(around: selectedDateKey) else {
            return
        }
        reload()
    }

    func settleMonthViewport() {
        guard mode == .month, needsMonthWindowRecenter(around: selectedMonthKey) else {
            return
        }
        reload()
    }

    func selectMonthDay(_ date: Date) {
        monthReturnAnchor = monthAnchorDate
        selectedDate = date
        mode = .day
        reload()
    }

    func returnToMonth() {
        guard let anchor = monthReturnAnchor else { return }
        monthAnchorDate = anchor
        monthReturnAnchor = nil
        mode = .month
        reload()
    }

    /// A month tapped in 년 opens in 월.
    func selectYearMonth(_ date: Date) {
        monthAnchorDate = context.monthAnchor(containing: date)
        // The pager has its pages from its first frame, so it can start on this month.
        monthPageDates = context.monthPageDates(containing: monthAnchorDate)
        monthReturnAnchor = nil
        mode = .month
        reload()
    }

    private func range(
        for mode: ScheduleCalendarMode,
        selectedDate: Date
    ) -> DateInterval {
        switch mode {
        case .day: context.dayPagingInterval(containing: selectedDate)
        case .week: context.rollingWeekInterval(containing: selectedDate)
        case .month: context.monthPagingInterval(containing: selectedDate)
        case .year:
            context.calendar.dateInterval(of: .year, for: selectedDate)
                ?? context.monthInterval(containing: selectedDate)
        }
    }

    private func moveDay(by value: Int) {
        let date = context.adding(.day, value: value, to: selectedDate)
        selectedDate = date
        let pageKeys = dayPageDates.map {
            ScheduleCalendarDateKey(date: $0, calendar: context.calendar)
        }
        if !pageKeys.contains(selectedDateKey) {
            reload()
        }
    }

    private func moveMonth(by value: Int) {
        selectMonth(containing: context.addingMonths(value, to: monthAnchorDate))
    }

    private func moveYear(by value: Int) {
        selectedDate = context.adding(.year, value: value, to: selectedDate)
        monthAnchorDate = context.adding(.year, value: value, to: monthAnchorDate)
    }

    private func selectMonth(containing date: Date) {
        monthAnchorDate = context.monthAnchor(containing: date)
        let pageKeys = monthPageDates.map {
            ScheduleCalendarDateKey(date: $0, calendar: context.calendar)
        }
        if !pageKeys.contains(selectedMonthKey) {
            reload()
        }
    }

    private func needsDayWindowRecenter(around dateKey: ScheduleCalendarDateKey) -> Bool {
        let keys = dayPageDates.map {
            ScheduleCalendarDateKey(date: $0, calendar: context.calendar)
        }
        guard let first = keys.first, let last = keys.last else { return true }
        return dateKey <= first || dateKey >= last
    }

    private func needsMonthWindowRecenter(
        around monthKey: ScheduleCalendarDateKey
    ) -> Bool {
        let keys = monthPageDates.map {
            ScheduleCalendarDateKey(date: $0, calendar: context.calendar)
        }
        guard let first = keys.first, let last = keys.last else { return true }
        return monthKey <= first || monthKey >= last
    }

    private func needsWeekWindowRecenter(around date: Date) -> Bool {
        guard let weekWindowRange else { return true }
        let visibleWeekStart = context.weekInterval(containing: date).start
        let firstWeekStart = context.weekInterval(containing: weekWindowRange.start).start
        let lastDate = context.adding(.day, value: -1, to: weekWindowRange.end)
        let lastWeekStart = context.weekInterval(containing: lastDate).start
        return visibleWeekStart <= firstWeekStart || visibleWeekStart >= lastWeekStart
    }
}
