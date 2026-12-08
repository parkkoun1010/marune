import Foundation
import Testing
@testable import Marune

/// What a press, a drag, and a drop on 일 and 주 do (박건, 2026-12-03), with a handler that only records.
@Suite("Editing on the time grid")
@MainActor
struct CalendarGridEditorTests {
    private let calendar = ScheduleCalendarTestSupport.calendar
    private let now = ScheduleCalendarTestSupport.date(day: 9, hour: 8)

    @Test("A block held and dragged saves at its new time, may overlap, and offers the way back")
    func dragSavesAndOffersUndo() async throws {
        let recorder = Recorder()
        let editor = editor(recorder)
        let item = item(hour: 14)
        editor.press(on: item, at: point(14, 20), finger: .zero, now: now, calendar: calendar)
        #expect(editor.lifted?.item.id == item.id)
        editor.move(to: point(15, 20), finger: .zero, now: now, calendar: calendar)
        #expect(editor.opacity(of: item.id) == 0.35)
        #expect(editor.markedMinute(calendar: calendar) == 15 * 60)
        editor.release(calendar: calendar)
        try await settle(editor)

        let request = try #require(await recorder.requests.first)
        #expect(request.overlapRule == .allow)
        #expect(request.schedule.plannedStart == ScheduleCalendarTestSupport.date(day: 9, hour: 15))
        #expect(request.schedule.plannedEnd == ScheduleCalendarTestSupport.date(day: 9, hour: 16))
        let notice = try #require(editor.notice)
        #expect(notice.canUndo)
        #expect(notice.text == "테스트 일정, 15:00–16:00")
        #expect(editor.opacity(of: item.id) == 0)
        #expect(recorder.reads == 1)

        editor.undoLast()
        try await settle(editor)
        let undo = try #require(await recorder.undos.first)
        #expect(undo.original == DateInterval(
            start: ScheduleCalendarTestSupport.date(day: 9, hour: 14),
            end: ScheduleCalendarTestSupport.date(day: 9, hour: 15)
        ))
        #expect(editor.lifted == nil)
        #expect(recorder.reads == 2)
    }

    @Test("A block held and let go where it is shows its menu and saves nothing")
    func heldStillShowsItsMenu() async throws {
        let recorder = Recorder()
        let editor = editor(recorder)
        editor.press(on: item(hour: 14), at: point(14, 20), finger: .zero, now: now, calendar: calendar)
        editor.release(calendar: calendar)
        try await settle(editor)
        #expect(editor.lifted?.showsMenu == true)
        #expect(await recorder.requests.isEmpty)
        editor.drop()
        #expect(editor.lifted == nil)
    }

    @Test("The handles of a lifted block change its length at once")
    func handles() async throws {
        let recorder = Recorder()
        let editor = editor(recorder)
        editor.press(on: item(hour: 14), at: point(14, 20), finger: .zero, now: now, calendar: calendar)
        editor.release(calendar: calendar)
        editor.grab(.end, at: point(15, 0), finger: .zero)
        #expect(editor.lifted?.showsMenu == false)
        editor.move(to: point(15, 40), finger: .zero, now: now, calendar: calendar)
        #expect(editor.markedMinute(calendar: calendar) == 15 * 60 + 45)
        editor.release(calendar: calendar)
        try await settle(editor)
        let request = try #require(await recorder.requests.first)
        #expect(request.schedule.plannedStart == ScheduleCalendarTestSupport.date(day: 9, hour: 14))
        #expect(request.schedule.plannedEnd == ScheduleCalendarTestSupport.date(day: 9, hour: 15, minute: 45))
    }

    @Test("A block that has begun stays where it is and says so")
    func begunBlockStays() {
        let editor = editor(Recorder())
        editor.press(on: item(hour: 7), at: point(7, 20), finger: .zero, now: now, calendar: calendar)
        #expect(editor.lifted == nil)
        #expect(editor.notice?.text == "이미 시작한 일정은 옮길 수 없어요.")
        #expect(editor.notice?.canUndo == false)
    }

    @Test("An empty place held opens the 일정 form on the hour under the finger when it lets go")
    func emptyPlaceOpensTheForm() {
        let recorder = Recorder()
        let editor = editor(recorder)
        editor.press(on: nil, at: point(18, 20), finger: .zero, now: now, calendar: calendar)
        #expect(editor.newInterval?.start == ScheduleCalendarTestSupport.date(day: 9, hour: 18, minute: 15))
        editor.move(to: point(19, 5), finger: .zero, now: now, calendar: calendar)
        editor.release(calendar: calendar)
        #expect(editor.newInterval == nil)
        #expect(recorder.created == [DateInterval(
            start: ScheduleCalendarTestSupport.date(day: 9, hour: 19), duration: 60 * 60
        )])
    }

    @Test("A refused drop springs back and says why")
    func refusedDropSpringsBack() async throws {
        let recorder = Recorder()
        await recorder.refuse(with: ScheduleServiceError.projectWorkBlockExceedsDeadline(UUID()))
        let editor = editor(recorder)
        editor.press(on: item(hour: 14), at: point(14, 20), finger: .zero, now: now, calendar: calendar)
        editor.move(to: point(16, 20), finger: .zero, now: now, calendar: calendar)
        editor.release(calendar: calendar)
        try await settle(editor)
        #expect(editor.lifted?.interval == editor.lifted?.storedInterval)
        #expect(editor.notice?.text == "마감 뒤로는 옮길 수 없어요.")
    }

    @Test("A touch the system takes away changes nothing")
    func cancelledTouch() async throws {
        let recorder = Recorder()
        let editor = editor(recorder)
        editor.press(on: item(hour: 14), at: point(14, 20), finger: .zero, now: now, calendar: calendar)
        editor.move(to: point(16, 20), finger: .zero, now: now, calendar: calendar)
        editor.cancelTouch()
        try await settle(editor)
        #expect(editor.lifted?.interval == editor.lifted?.storedInterval)
        #expect(await recorder.requests.isEmpty)
    }

    @Test("A 메모 held on 월 and dragged moves by whole days, keeps its length, and comes back")
    func memoMovesByDays() async throws {
        let recorder = Recorder()
        let editor = editor(recorder)
        let memo = memo(from: 12, toExclusive: 14)
        editor.pressMonth(memo: memo, day: day(12), finger: .zero, calendar: calendar)
        editor.moveMonth(to: day(15), finger: .zero, calendar: calendar)
        #expect(editor.memo?.covers(day(15), calendar: calendar) == true)
        #expect(editor.memo?.covers(day(16), calendar: calendar) == true)
        #expect(editor.memo?.covers(day(14), calendar: calendar) == false)
        editor.releaseMonth(completed: true, calendar: calendar)
        try await settle(editor)
        let moved = try #require(recorder.memoDates.first)
        #expect(moved.startDateKey.hasSuffix("-15"))
        #expect(moved.endDateKeyExclusive.hasSuffix("-17"))
        #expect(editor.notice?.canUndo == true)

        editor.undoLast()
        try await settle(editor)
        #expect(recorder.memoDates.last?.startDateKey.hasSuffix("-12") == true)
    }

    @Test("A day of 월 held opens the 메모 form on the day the finger is on when it lets go")
    func dayHeldOpensTheMemoForm() {
        let recorder = Recorder()
        let editor = editor(recorder)
        editor.pressMonth(memo: nil, day: day(20), finger: .zero, calendar: calendar)
        #expect(editor.newMemoDay == day(20))
        editor.moveMonth(to: day(21), finger: .zero, calendar: calendar)
        editor.releaseMonth(completed: true, calendar: calendar)
        #expect(editor.newMemoDay == nil)
        #expect(recorder.memoDays == [day(21)])
    }

    // MARK: Support

    private func day(_ value: Int) -> Date {
        calendar.startOfDay(for: ScheduleCalendarTestSupport.date(day: value))
    }

    /// Two days of a 메모 Marune owns.
    private func memo(from first: Int, toExclusive end: Int) -> ScheduleCalendarBlockPresentation {
        func key(_ value: Int) -> String {
            ScheduleCalendarDateKey(date: day(value), calendar: calendar).canonicalValue
        }
        return ScheduleCalendarBlockPresentation(
            block: ScheduleCalendarTestSupport.block(
                suffix: 9, day: first, hour: 0, duration: (end - first) * 1_440, isAllDay: true,
                allDayStart: key(first), allDayEnd: key(end)
            ),
            execution: nil
        )
    }

    private func editor(_ recorder: Recorder) -> CalendarGridEditor {
        let editor = CalendarGridEditor()
        editor.editing = CalendarGridEditing(
            changeTime: ScheduleBlockTimeChangeHandler(
                submit: { try await recorder.submit($0) },
                confirm: { _, _ in throw ScheduleServiceError.staleScheduleBlock(UUID()) },
                undo: { try await recorder.undo($0) }
            ),
            cancel: nil,
            changeMemoDates: { block, dates in
                await MainActor.run { recorder.memoDates.append(dates) }
                return block
            },
            create: { recorder.created.append($0) },
            createMemo: { recorder.memoDays.append($0) },
            didChange: { recorder.reads += 1 }
        )
        return editor
    }

    private func item(hour: Int) -> ScheduleCalendarBlockPresentation {
        ScheduleCalendarBlockPresentation(
            block: ScheduleCalendarTestSupport.block(suffix: 1, hour: hour, kind: .projectStepWork), execution: nil
        )
    }

    private func point(_ hour: Int, _ minute: Int) -> CalendarGridPoint {
        CalendarGridPoint(
            day: calendar.startOfDay(for: ScheduleCalendarTestSupport.date(day: 9)),
            minute: Double(hour * 60 + minute)
        )
    }

    private func settle(_ editor: CalendarGridEditor) async throws {
        for _ in 0..<200 {
            await Task.yield()
            if !editor.isSaving { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("The editor did not finish saving")
    }
}

/// Keeps what was asked, and answers with the block at the time asked for.
private final class Recorder: @unchecked Sendable {
    @MainActor var created: [DateInterval] = []
    @MainActor var memoDates: [MemoDateRange] = []
    @MainActor var memoDays: [Date] = []
    @MainActor var reads = 0
    private let calls = Calls()

    var requests: [ScheduleBlockTimeChangeRequest] { get async { await calls.requests } }
    var undos: [ScheduleBlockTimeChangeUndo] { get async { await calls.undos } }

    func refuse(with error: any Error & Sendable) async { await calls.refuse(with: error) }
    func submit(_ request: ScheduleBlockTimeChangeRequest) async throws -> ScheduleBlockTimeChangeOutcome {
        try await calls.submit(request)
    }
    func undo(_ undo: ScheduleBlockTimeChangeUndo) async throws -> ScheduleBlockSnapshot {
        try await calls.undo(undo)
    }

    private actor Calls {
        var requests: [ScheduleBlockTimeChangeRequest] = []
        var undos: [ScheduleBlockTimeChangeUndo] = []
        private var error: (any Error & Sendable)?

        func refuse(with error: any Error & Sendable) { self.error = error }

        func submit(_ request: ScheduleBlockTimeChangeRequest) throws -> ScheduleBlockTimeChangeOutcome {
            if let error { throw error }
            requests.append(request)
            let parts = ScheduleCalendarTestSupport.calendar.dateComponents(
                [.day, .hour, .minute], from: request.schedule.plannedStart
            )
            return .saved(ScheduleCalendarTestSupport.block(
                suffix: 2,
                day: parts.day ?? 0,
                hour: parts.hour ?? 0,
                minute: parts.minute ?? 0,
                duration: Int(request.schedule.plannedEnd.timeIntervalSince(request.schedule.plannedStart) / 60),
                kind: .projectStepWork
            ))
        }

        func undo(_ undo: ScheduleBlockTimeChangeUndo) throws -> ScheduleBlockSnapshot {
            undos.append(undo)
            return ScheduleCalendarTestSupport.block(suffix: 3, hour: 14, kind: .projectStepWork)
        }
    }
}
