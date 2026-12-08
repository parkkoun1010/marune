import Foundation
import Observation
import OSLog

/// What a copy writes and leaves out, counted before anything is written: the summary 가져오기
/// writes (DECISIONS 2026-12-01, rule 2).
struct CalendarCopyImportSummary: Equatable, Sendable {
    let scheduleEntries: Int
    let memos: Int
    let skipped: CalendarCopySkips
    /// Events EventKit or the mapping could not read. They are left out, and the rest still copy.
    let unreadable: Int

    var copies: Int { scheduleEntries + memos }
}

extension CalendarCopyImportSummary {
    init(plan: CalendarCopyPlan, unreadable: Int) {
        let memos = plan.entries.count(where: { entry in
            if case .memo = entry.shape { true } else { false }
        })
        self.init(
            scheduleEntries: plan.entries.count - memos,
            memos: memos,
            skipped: plan.skipped,
            unreadable: unreadable
        )
    }

    struct SkipRow: Identifiable, Equatable {
        let label: String
        let count: Int
        var id: String { label }
    }

    /// Each reason events are left out, with its count, in the order the summary lists them. A
    /// reason no event has is not listed. `calendarWithoutCategory` stays out: every calendar this
    /// screen reads has a 카테고리.
    var skipRows: [SkipRow] {
        [
            SkipRow(label: "이미 가져온 일정", count: skipped.alreadyCopied),
            SkipRow(label: "취소된 일정", count: skipped.cancelled),
            SkipRow(label: "1분보다 짧은 일정", count: skipped.zeroLength),
            SkipRow(label: "보호 일정으로 만든 일정", count: skipped.madeIntoProtectedTime),
            SkipRow(label: "다른 캘린더에도 있는 일정", count: skipped.inAnotherCalendar),
            SkipRow(label: "읽지 못한 일정", count: unreadable),
        ].filter { $0.count > 0 }
    }
}

/// What 가져오기 wrote.
enum CalendarCopyImportResult: Equatable, Sendable {
    /// Every entry of the summary.
    case copied(scheduleEntries: Int, memos: Int)
    /// Another import copied some of the entries after the summary was read, so they were left out.
    /// The receipt does not say which, so only the totals are known.
    case copiedPartly(written: Int, alreadyCopied: Int)

    var title: String {
        switch self {
        case .copied:
            "가져왔어요"
        case .copiedPartly(let written, _):
            written > 0 ? "가져왔어요" : "새로 가져올 일정이 없어요"
        }
    }

    var detail: String {
        switch self {
        case .copied(let scheduleEntries, let memos):
            [scheduleEntries > 0 ? "일정 \(scheduleEntries)개" : nil, memos > 0 ? "메모 \(memos)개" : nil]
                .compactMap { $0 }
                .joined(separator: ", ")
        case .copiedPartly(let written, let alreadyCopied):
            [written > 0 ? "새로 가져온 일정 \(written)개" : nil, "이미 가져온 일정 \(alreadyCopied)개"]
                .compactMap { $0 }
                .joined(separator: ", ")
        }
    }
}

/// 관리 › Apple 캘린더에서 가져오기 (DECISIONS 2026-12-01, rules 2 to 4, and slice 6 of
/// `docs/APPLE_COPY_ONCE_PLAN.md`): calendar access, the calendars to copy with a 카테고리 each, the
/// range, a summary of what the copy writes and leaves out, then the copy, which writes the summary's
/// entries. Nothing is kept between imports.
@MainActor
@Observable
final class CalendarCopyImportViewModel {
    enum Phase: Equatable {
        case loading
        /// Access is not full. The status says what the screen offers.
        case access(CalendarEventAuthorizationStatus)
        /// The calendars could not be read.
        case failed
        case choosing
        case finished(CalendarCopyImportResult)
    }

    /// The most a range covers: what one EventKit fetch returns.
    static let maximumYears = 4
    /// EventKit fetches by calendars and dates. A request needs a device ID, and nothing here reads it.
    static let fetchDeviceID = "calendar-copy"

    private(set) var phase: Phase = .loading
    private(set) var calendars: [CalendarDescriptor] = []
    /// The active 카테고리, in the order 관리 › 카테고리 lists them.
    private(set) var lifeAreas: [LifeAreaListEntry] = []
    private(set) var selectedCalendarIdentifiers: Set<String> = []
    /// The 카테고리 picked for each calendar, by its identifier.
    private(set) var categoryChoices: [String: UUID] = [:]
    private(set) var range: CalendarCaptureRangeDraft
    /// Set while the summary shows. 가져오기 writes the plan it was counted from.
    private(set) var summary: CalendarCopyImportSummary?
    private(set) var isReading = false
    private(set) var isImporting = false
    private(set) var alert: CalendarConnectionAlert?
    private var activeOperationID: UUID?

    @ObservationIgnored private let eventAccess: any CalendarEventAccessing
    @ObservationIgnored private let store: ScheduleStoreActor
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private var plan: CalendarCopyPlan?
    @ObservationIgnored private var hasStarted = false
    /// First Run's calendars (slice 7): only they are offered, all chosen at the start.
    @ObservationIgnored private let offeredCalendarIdentifiers: Set<String>?

    init(
        eventAccess: any CalendarEventAccessing,
        store: ScheduleStoreActor,
        calendar: Calendar,
        now: @escaping @MainActor () -> Date,
        calendarIdentifiers: Set<String>? = nil
    ) {
        self.eventAccess = eventAccess
        self.store = store
        self.calendar = calendar
        self.now = now
        offeredCalendarIdentifiers = calendarIdentifiers
        selectedCalendarIdentifiers = calendarIdentifiers ?? []
        range = Self.defaultRange(now: now(), calendar: calendar)
    }

    static func live(
        store: ScheduleStoreActor,
        calendarIdentifiers: Set<String>? = nil
    ) -> CalendarCopyImportViewModel {
        CalendarCopyImportViewModel(
            eventAccess: EventKitAccessActor(),
            store: store,
            calendar: .current,
            now: Date.init,
            calendarIdentifiers: calendarIdentifiers
        )
    }

    /// From the Monday of `now`'s week, as the app's weeks run, to the same date a year later, which
    /// the range stops before: one year of days (rule 3).
    static func defaultRange(now: Date, calendar: Calendar) -> CalendarCaptureRangeDraft {
        let monday = PlanningWeek(calendar: calendar).interval(containing: now).start
        let yearLater = calendar.date(byAdding: .year, value: 1, to: monday) ?? monday
        return CalendarCaptureRangeDraft(
            inclusiveStartDate: monday,
            inclusiveEndDate: calendar.date(byAdding: .day, value: -1, to: yearLater) ?? monday
        )
    }

    var isBusy: Bool { activeOperationID != nil }

    var selectedCalendars: [CalendarDescriptor] {
        calendars.filter { selectedCalendarIdentifiers.contains($0.calendarIdentifier) }
    }

    /// The 카테고리 picked for a calendar, while it is still an active one.
    func category(for calendarIdentifier: String) -> LifeAreaListEntry? {
        categoryChoices[calendarIdentifier].flatMap { id in lifeAreas.first { $0.id == id } }
    }

    /// Whether 다음 can read the summary: one calendar at least, each with a 카테고리 (rule 2).
    var canContinue: Bool {
        !isBusy && phase == .choosing && !selectedCalendars.isEmpty
            && selectedCalendars.allSatisfy { category(for: $0.calendarIdentifier) != nil }
    }

    /// Whether 가져오기 has something to write.
    var canImport: Bool { !isBusy && (summary?.copies ?? 0) > 0 }

    /// The last day a range may end on: four years of days from its start, what EventKit fetches.
    var latestRangeEnd: Date { latestEnd(from: range.inclusiveStartDate) }

    /// Reads access once for the screen and, with full access, the calendars and 카테고리. It never
    /// asks for access: only the access button does.
    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        await load()
    }

    func load() async {
        guard let operationID = beginOperation() else { return }
        defer { finishOperation(operationID) }
        phase = .loading
        let status = await eventAccess.authorizationStatus()
        guard canApply(operationID) else { return }
        await show(status, operationID: operationID)
    }

    func requestAccess() async {
        guard let operationID = beginOperation() else { return }
        defer { finishOperation(operationID) }
        do {
            let status = try await eventAccess.requestFullAccess()
            guard canApply(operationID) else { return }
            await show(status, operationID: operationID)
        } catch is CancellationError {
            return
        } catch {
            guard canApply(operationID) else { return }
            present(error, context: .permissionRequest)
        }
    }

    func toggleCalendar(_ calendar: CalendarDescriptor) {
        guard !isBusy else { return }
        if selectedCalendarIdentifiers.remove(calendar.calendarIdentifier) == nil {
            selectedCalendarIdentifiers.insert(calendar.calendarIdentifier)
        }
    }

    func setCategory(_ lifeAreaID: UUID?, for calendarIdentifier: String) {
        guard !isBusy else { return }
        categoryChoices[calendarIdentifier] = lifeAreaID
    }

    /// A start on or after the end takes the end with it, and the end stays within four years.
    func setRangeStart(_ date: Date) {
        guard !isBusy else { return }
        let start = calendar.startOfDay(for: date)
        range = CalendarCaptureRangeDraft(
            inclusiveStartDate: start,
            inclusiveEndDate: clampedEnd(range.inclusiveEndDate, start: start)
        )
    }

    func setRangeEnd(_ date: Date) {
        guard !isBusy else { return }
        range.inclusiveEndDate = clampedEnd(date, start: range.inclusiveStartDate)
    }

    /// Reads the events of the chosen calendars in the range and counts what the copy would write
    /// and leave out, by reason. An event EventKit or the mapping cannot read is counted and left
    /// out. Writes nothing.
    func readSummary() async {
        guard canContinue, let operationID = beginOperation() else { return }
        defer { finishOperation(operationID) }
        isReading = true
        defer { isReading = false }
        do {
            let status = await eventAccess.authorizationStatus()
            guard canApply(operationID) else { return }
            guard status == .fullAccess else {
                phase = .access(status)
                return
            }
            let chosen = selectedCalendars
            var categories: [String: UUID] = [:]
            for calendar in chosen {
                categories[calendar.calendarIdentifier] = category(for: calendar.calendarIdentifier)?.id
            }
            let fetchRange = try range.fetchRange(calendar: calendar, timeZone: calendar.timeZone)
            let request = try CalendarEventFetchRequest(
                deviceID: Self.fetchDeviceID,
                rangeStart: fetchRange.start,
                rangeEnd: fetchRange.end,
                calendarIdentifiers: chosen.map(\.calendarIdentifier),
                observedAt: now()
            )
            let fetched = try await eventAccess.fetchEvents(in: request)
            var events: [OutsideCalendarEvent] = []
            var unreadable = fetched.unreadable
            for event in fetched.events {
                do {
                    events.append(try OutsideCalendarEvent(eventKit: event, deviceTimeZone: calendar.timeZone))
                } catch {
                    unreadable += 1
                }
            }
            let plan = try CalendarCopyPlanner.plan(
                events: events,
                categories: categories,
                copiedOriginKeys: try await store.importOriginKeys(),
                protectedTimeProvenances: try await store.fetchRecurringTimePatterns().compactMap(\.provenance)
            )
            guard canApply(operationID) else { return }
            self.plan = plan
            summary = CalendarCopyImportSummary(plan: plan, unreadable: unreadable)
        } catch is CancellationError {
            return
        } catch {
            guard canApply(operationID) else { return }
            present(error, context: .capture)
        }
    }

    /// Writes the entries the summary counted, in one save, and shows what was written. A summary
    /// with nothing to copy writes nothing.
    func importSummarized() async {
        guard canImport, let plan, let summary, let operationID = beginOperation() else { return }
        defer { finishOperation(operationID) }
        isImporting = true
        defer { isImporting = false }
        do {
            let receipt = try await store.copyScheduleEntries(plan.entries, at: now())
            // Written whether or not the screen is still there, so the plan is never written twice.
            self.plan = nil
            self.summary = nil
            phase = .finished(receipt.alreadyCopied == 0
                ? .copied(scheduleEntries: summary.scheduleEntries, memos: summary.memos)
                : .copiedPartly(written: receipt.scheduledBlockIDs.count, alreadyCopied: receipt.alreadyCopied))
        } catch {
            log(error, step: "copy")
            alert = CalendarConnectionAlert(message: "가져오지 못했어요. 다시 시도해 주세요.")
        }
    }

    /// The summary closed without 가져오기, so the next 다음 reads again.
    func closeSummary() {
        guard !isImporting else { return }
        summary = nil
        plan = nil
    }

    func clearAlert() {
        alert = nil
    }

    private func show(_ status: CalendarEventAuthorizationStatus, operationID: UUID) async {
        guard status == .fullAccess else {
            phase = .access(status)
            return
        }
        phase = .loading
        do {
            let all = try CalendarDescriptor.validatedUnique(try await eventAccess.fetchCalendars())
            let calendars = offeredCalendarIdentifiers.map { offered in
                all.filter { offered.contains($0.calendarIdentifier) }
            } ?? all
            let areas = try await store.fetchLifeAreaList().filter { !$0.isArchived }
            guard canApply(operationID) else { return }
            self.calendars = calendars
            lifeAreas = areas
            selectedCalendarIdentifiers.formIntersection(calendars.map(\.calendarIdentifier))
            phase = .choosing
        } catch is CancellationError {
            return
        } catch {
            guard canApply(operationID) else { return }
            log(error, step: "calendarList")
            phase = .failed
        }
    }

    private func latestEnd(from start: Date) -> Date {
        let day = calendar.startOfDay(for: start)
        let limit = calendar.date(byAdding: .year, value: Self.maximumYears, to: day) ?? day
        return calendar.date(byAdding: .day, value: -1, to: limit) ?? day
    }

    private func clampedEnd(_ end: Date, start: Date) -> Date {
        min(max(calendar.startOfDay(for: end), start), latestEnd(from: start))
    }

    private func beginOperation() -> UUID? {
        guard activeOperationID == nil else { return nil }
        let id = UUID()
        activeOperationID = id
        return id
    }

    private func finishOperation(_ id: UUID) {
        if activeOperationID == id {
            activeOperationID = nil
        }
    }

    private func canApply(_ id: UUID) -> Bool {
        activeOperationID == id && !Task.isCancelled
    }

    private func present(_ error: Error, context: CalendarConnectionFailureContext) {
        log(error, step: String(describing: context))
        alert = CalendarConnectionAlert(
            message: CalendarConnectionErrorPresentation.message(for: error, context: context)
        )
    }

    private func log(_ error: Error, step: String) {
        AppLogger.calendarImport.error(
            "Calendar copy failed step=\(step, privacy: .public) type=\(String(reflecting: type(of: error)), privacy: .public)"
        )
    }
}
