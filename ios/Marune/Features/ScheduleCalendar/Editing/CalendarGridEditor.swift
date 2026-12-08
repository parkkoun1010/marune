import Foundation
import Observation

/// What editing on a time grid writes through. A screen without it, such as a fixture's, only shows.
struct CalendarGridEditing {
    let changeTime: ScheduleBlockTimeChangeHandler
    /// Cancels a plan, or deletes an 일정, as the detail does.
    let cancel: (@Sendable (UUID, Date) async throws -> Void)?
    /// Makes an 일정 again at its time.
    var duplicate: (@Sendable (UUID, Date) async throws -> ScheduleBlockSnapshot)? = nil
    /// Moves a 메모 to other dates.
    var changeMemoDates: (@Sendable (ScheduleBlockSnapshot, MemoDateRange) async throws
        -> ScheduleBlockSnapshot)? = nil
    /// Opens the 일정 form on a time.
    let create: (@MainActor (DateInterval) -> Void)?
    /// Opens the 메모 form on a day.
    var createMemo: (@MainActor (Date) -> Void)? = nil
    /// Reads the calendar again.
    let didChange: @MainActor () -> Void
}

/// The block a long press lifted on 일 or 주 and what is done with it, as in Apple Calendar (박건,
/// 2026-12-03): dragged to another time, made longer or shorter by its handles, or, held still, its
/// menu. A drop saves at once and can be undone.
@MainActor
@Observable
final class CalendarGridEditor {
    struct Lifted {
        /// As it is stored.
        var item: ScheduleCalendarBlockPresentation
        /// As it is drawn.
        var interval: DateInterval
        var showsMenu = false

        var storedInterval: DateInterval {
            DateInterval(start: item.block.plannedStart, end: item.block.plannedEnd)
        }
    }

    struct Notice: Equatable {
        let id = UUID()
        let text: String
        let canUndo: Bool
    }

    struct PendingReview: Identifiable {
        let id = UUID()
        let request: ScheduleBlockTimeChangeRequest
        let review: ScheduleBlockTimeChangeReview
        let item: ScheduleCalendarBlockPresentation
    }

    private(set) var lifted: Lifted?
    /// The hour a long press on an empty place holds for a new 일정.
    private(set) var newInterval: DateInterval?
    private(set) var dragPart: CalendarGridDragPart?
    private(set) var isSaving = false
    private(set) var notice: Notice?
    /// Counts the lifts, for the tap of the haptics.
    private(set) var liftCount = 0
    var pendingReview: PendingReview?
    /// The block whose menu asked to cancel it, until that is confirmed.
    var pendingCancel: ScheduleCalendarBlockPresentation?
    /// Where the finger is on the screen, so the grid can follow it past its edges.
    private(set) var finger: CGPoint?
    /// The stored block a saved one took the place of, until the calendar is read again.
    private(set) var replacedID: UUID?

    @ObservationIgnored var editing: CalendarGridEditing?
    private var drag: CalendarGridDrag?
    private var liftedByThisPress = false
    private var hasMoved = false
    private var undo: (() async throws -> Void)?
    private var noticeTask: Task<Void, Never>?

    /// A finger is moving a block, an end of it, or a new 일정.
    var isInteracting: Bool { drag != nil || newInterval != nil }

    /// The touch that ends now was a press of the editor's, so the block under it does not open.
    @ObservationIgnored private(set) var ownsTouch = false

    /// A finger has moved a lifted block from where it was.
    var isDragging: Bool { drag != nil && hasMoved }

    /// The wall-clock minute the rail marks while something is dragged.
    func markedMinute(calendar: Calendar) -> Int? {
        let date: Date
        if let newInterval {
            date = newInterval.start
        } else if let lifted, isDragging {
            date = dragPart == .end ? lifted.interval.end : lifted.interval.start
        } else {
            return nil
        }
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// How strongly a block of the grid is drawn under a lifted one: faint where it was while it is
    /// dragged away, and not at all where the lifted one stands.
    func opacity(of id: UUID) -> Double {
        if id == replacedID { return 0 }
        guard let lifted, lifted.item.id == id else { return 1 }
        return isDragging ? 0.35 : 0
    }

    // MARK: Gestures

    func press(
        on block: ScheduleCalendarBlockPresentation?,
        at point: CalendarGridPoint,
        finger: CGPoint,
        now: Date,
        calendar: Calendar
    ) {
        guard editing != nil, !isSaving else { return }
        ownsTouch = true
        endNotice()
        lifted = nil
        self.finger = finger
        if let block {
            guard ScheduleBlockTimeChangePolicy.mode(for: block.block, now: now) != nil else {
                self.finger = nil
                show(Notice(
                    text: block.block.plannedStart <= now
                        ? "이미 시작한 일정은 옮길 수 없어요." : "이 일정은 옮길 수 없어요.",
                    canUndo: false
                ))
                return
            }
            let interval = DateInterval(start: block.block.plannedStart, end: block.block.plannedEnd)
            lifted = Lifted(item: block, interval: interval)
            begin(.whole, of: interval, at: point)
            liftedByThisPress = true
            liftCount += 1
        } else if editing?.create != nil {
            newInterval = CalendarGridDrag.newInterval(at: point, now: now, calendar: calendar)
            if newInterval != nil { liftCount += 1 }
        }
    }

    /// A touch on the lifted block or on one of its handles, which drags at once.
    func grab(_ part: CalendarGridDragPart, at point: CalendarGridPoint, finger: CGPoint) {
        guard let lifted, !isSaving else { return }
        endNotice()
        self.lifted?.showsMenu = false
        self.finger = finger
        begin(part, of: lifted.interval, at: point)
        liftedByThisPress = false
    }

    func move(to point: CalendarGridPoint, finger: CGPoint?, now: Date, calendar: Calendar) {
        if let finger { self.finger = finger }
        if let drag {
            guard let interval = drag.interval(at: point, now: now, calendar: calendar),
                  interval != lifted?.interval else { return }
            hasMoved = true
            lifted?.interval = interval
        } else if newInterval != nil,
                  let interval = CalendarGridDrag.newInterval(at: point, now: now, calendar: calendar) {
            newInterval = interval
        }
    }

    func release(calendar: Calendar) {
        finger = nil
        endTouch()
        if let interval = newInterval {
            newInterval = nil
            editing?.create?(interval)
            return
        }
        guard drag != nil, let lifted else { return }
        let moved = lifted.interval != lifted.storedInterval
        drag = nil
        dragPart = nil
        hasMoved = false
        if moved {
            save(calendar: calendar)
        } else if liftedByThisPress {
            self.lifted?.showsMenu = true
        }
    }

    /// The system took the touch away: whatever it was doing is undone.
    func cancelTouch() { cancelTouch(keepingTouch: false) }

    private func cancelTouch(keepingTouch: Bool) {
        finger = nil
        if !keepingTouch { endTouch() }
        newInterval = nil
        guard drag != nil, let lifted else { return }
        drag = nil
        dragPart = nil
        hasMoved = false
        self.lifted?.interval = lifted.storedInterval
    }

    /// Two fingers stretch the hours; lifting one off a block does not open it.
    func beginPinch() {
        ownsTouch = true
        cancelTouch(keepingTouch: true)
    }

    func endPinch() { endTouch() }

    /// After the tap of the same touch would have been answered.
    private func endTouch() {
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            ownsTouch = false
        }
    }

    func drop() {
        guard !isInteracting else { return }
        lifted = nil
    }

    /// The calendar shows what is stored now.
    func didRead() { replacedID = nil }

    private func begin(_ part: CalendarGridDragPart, of interval: DateInterval, at point: CalendarGridPoint) {
        drag = CalendarGridDrag(part: part, original: interval, grab: point)
        dragPart = part
        hasMoved = false
    }

    // MARK: Saving

    private func save(calendar: Calendar) {
        guard let lifted, let editing else { return }
        let request = ScheduleBlockTimeChangeRequest(
            blockID: lifted.item.id,
            expectedUpdatedAt: lifted.item.block.updatedAt,
            schedule: DirectScheduleWriteValues(
                plannedStart: lifted.interval.start,
                plannedEnd: lifted.interval.end,
                timeZoneIdentifier: calendar.timeZone.identifier
            ),
            overlapRule: .allow
        )
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                switch try await editing.changeTime.submit(request) {
                case .saved(let block):
                    didSave(block, of: lifted.item, calendar: calendar)
                case .review(let review):
                    pendingReview = PendingReview(request: request, review: review, item: lifted.item)
                }
            } catch {
                springBack(ScheduleBlockTimeChangeText.message(error))
            }
        }
    }

    func confirm(_ pending: PendingReview, calendar: Calendar) {
        guard let editing else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                let block = try await editing.changeTime.confirm(pending.request, pending.review)
                didSave(block, of: pending.item, calendar: calendar)
            } catch {
                springBack(ScheduleBlockTimeChangeText.message(error))
            }
        }
    }

    func springBack(_ text: String? = nil) {
        if let lifted { self.lifted?.interval = lifted.storedInterval }
        if let text { show(Notice(text: text, canUndo: false)) }
    }

    private func didSave(
        _ block: ScheduleBlockSnapshot,
        of item: ScheduleCalendarBlockPresentation,
        calendar: Calendar
    ) {
        let before = item.block
        replacedID = before.id
        lifted = Lifted(
            item: ScheduleCalendarBlockPresentation(
                block: block,
                execution: nil,
                categoryColor: item.categoryColor,
                categorySymbolName: item.categorySymbolName
            ),
            interval: DateInterval(start: block.plannedStart, end: block.plannedEnd)
        )
        let editing = editing
        undo = {
            _ = try await editing?.changeTime.undo(ScheduleBlockTimeChangeUndo(
                blockID: block.id,
                expectedUpdatedAt: block.updatedAt,
                original: DateInterval(start: before.plannedStart, end: before.plannedEnd),
                wasPinned: before.isUserLocked
            ))
        }
        show(Notice(
            text: "\(block.title), \(Self.timeText(block, movedFrom: before, calendar: calendar))",
            canUndo: true
        ))
        editing?.didChange()
    }

    func cancel(_ item: ScheduleCalendarBlockPresentation) {
        guard let cancel = editing?.cancel, !isSaving else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await cancel(item.id, item.block.updatedAt)
                lifted = nil
                editing?.didChange()
            } catch {
                show(Notice(text: "지우지 못했어요. 다시 시도해 주세요.", canUndo: false))
            }
        }
    }

    /// Whether the menu of a lifted block offers 복제: an 일정 of the user's own.
    func canDuplicate(_ item: ScheduleCalendarBlockPresentation) -> Bool {
        editing?.duplicate != nil && item.category == .fixedEvent && item.block.kind == .projectStepWork
    }

    /// Makes the lifted 일정 again at the same time and lifts the new one, to be dragged where it goes.
    func duplicateLifted() {
        guard let lifted, let editing, let duplicate = editing.duplicate, !isSaving else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                let block = try await duplicate(lifted.item.id, lifted.item.block.updatedAt)
                self.lifted = Lifted(
                    item: ScheduleCalendarBlockPresentation(
                        block: block,
                        execution: nil,
                        categoryColor: lifted.item.categoryColor,
                        categorySymbolName: lifted.item.categorySymbolName
                    ),
                    interval: lifted.interval
                )
                undo = editing.cancel.map { cancel in { try await cancel(block.id, block.updatedAt) } }
                show(Notice(text: "\(block.title) 복제함", canUndo: undo != nil))
                editing.didChange()
            } catch {
                show(Notice(text: "복제하지 못했어요. 다시 시도해 주세요.", canUndo: false))
            }
        }
    }

    func undoLast() {
        guard let undo, !isSaving else { return }
        self.undo = nil
        endNotice()
        lifted = nil
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await undo()
            } catch {
                show(Notice(text: "되돌리지 못했어요. 그사이 일정이 바뀌었어요.", canUndo: false))
            }
            editing?.didChange()
        }
    }

    // MARK: 메모

    /// A 메모 held on 월, and how many days it has been dragged from where it was.
    struct LiftedMemo {
        let item: ScheduleCalendarBlockPresentation
        let dates: (first: Date, last: Date)
        let grabDay: Date
        var days = 0

        func covers(_ day: Date, calendar: Calendar) -> Bool {
            guard let first = calendar.date(byAdding: .day, value: days, to: dates.first),
                  let last = calendar.date(byAdding: .day, value: days, to: dates.last) else { return false }
            return calendar.startOfDay(for: first) <= day && day <= calendar.startOfDay(for: last)
        }
    }

    private(set) var memo: LiftedMemo?
    /// The empty day of 월 that is held for a new 메모.
    private(set) var newMemoDay: Date?

    /// A long press on 월: on a 메모 of Marune's own, which lifts it, or on a day, which holds it for a
    /// new one.
    func pressMonth(
        memo item: ScheduleCalendarBlockPresentation?,
        day: Date,
        finger: CGPoint,
        calendar: Calendar
    ) {
        guard editing != nil, !isSaving else { return }
        ownsTouch = true
        endNotice()
        self.finger = finger
        if let item {
            guard editing?.changeMemoDates != nil, item.block.isMaruneMemo else {
                self.finger = nil
                show(Notice(text: "이 메모는 옮길 수 없어요.", canUndo: false))
                return
            }
            let dates = item.memoDates(calendar: calendar)
            guard let first = dates.first.date(in: calendar), let last = dates.last.date(in: calendar) else { return }
            memo = LiftedMemo(
                item: item,
                dates: (calendar.startOfDay(for: first), calendar.startOfDay(for: last)),
                grabDay: day
            )
            liftCount += 1
        } else if editing?.createMemo != nil {
            newMemoDay = day
            liftCount += 1
        }
    }

    func moveMonth(to day: Date?, finger: CGPoint, calendar: Calendar) {
        self.finger = finger
        guard let day else { return }
        if let memo {
            let days = calendar.dateComponents([.day], from: memo.grabDay, to: day).day ?? 0
            if days != memo.days { self.memo?.days = days }
        } else if newMemoDay != nil, newMemoDay != day {
            newMemoDay = day
        }
    }

    func releaseMonth(completed: Bool, calendar: Calendar) {
        finger = nil
        endTouch()
        if let day = newMemoDay {
            newMemoDay = nil
            if completed { editing?.createMemo?(day) }
            return
        }
        guard let memo else { return }
        self.memo = nil
        guard completed, memo.days != 0, let editing, let change = editing.changeMemoDates,
              let range = try? Self.range(memo.dates, by: memo.days, calendar: calendar),
              let original = try? Self.range(memo.dates, by: 0, calendar: calendar) else { return }
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                let block = try await change(memo.item.block, range)
                undo = { _ = try await change(block, original) }
                let start = TodayCommandPresentationText.dateTitle(range.start, calendar: calendar)
                show(Notice(text: "\(block.title), \(start)", canUndo: true))
                editing.didChange()
            } catch {
                show(Notice(text: "날짜를 바꾸지 못했어요. 다시 시도해 주세요.", canUndo: false))
            }
        }
    }

    private static func range(
        _ dates: (first: Date, last: Date), by days: Int, calendar: Calendar
    ) throws -> MemoDateRange {
        try MemoDateRange(
            firstDay: calendar.date(byAdding: .day, value: days, to: dates.first) ?? dates.first,
            lastDay: calendar.date(byAdding: .day, value: days, to: dates.last) ?? dates.last,
            timeZone: calendar.timeZone
        )
    }

    // MARK: Notice

    private func show(_ value: Notice) {
        noticeTask?.cancel()
        notice = value
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    private func endNotice() {
        noticeTask?.cancel()
        notice = nil
    }

    private static func timeText(
        _ block: ScheduleBlockSnapshot,
        movedFrom before: ScheduleBlockSnapshot,
        calendar: Calendar
    ) -> String {
        let range = "\(ScheduleCalendarPresentationText.time(block.plannedStart, calendar: calendar))–\(ScheduleCalendarPresentationText.time(block.plannedEnd, calendar: calendar))"
        guard !calendar.isDate(block.plannedStart, inSameDayAs: before.plannedStart) else { return range }
        return "\(TodayCommandPresentationText.dateTitle(block.plannedStart, calendar: calendar)) \(range)"
    }
}
