import SwiftUI

/// The record control of a block in 일's time grid, as its row in the list has one, for the height
/// the block is drawn at.
struct ScheduleBlockRecordControl {
    let make: @MainActor (ScheduleCalendarBlockPresentation, CGFloat) -> AnyView?
}

/// Opens the 보호 일정 a band of 일's time grid stands for. Any two are the same, as with
/// `MaruneDirectAddOpener`: they all open the same editor.
struct ScheduleRecurringItemOpener: Equatable {
    let open: @MainActor (UUID) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

extension EnvironmentValues {
    @Entry var scheduleBlockRecordControl: ScheduleBlockRecordControl?
    @Entry var openScheduleRecurringItem: ScheduleRecurringItemOpener?
}

/// What the editor draws over a time grid, in the grid's own space: the new 일정 a long press holds,
/// and the lifted block with its handles and its menu.
struct CalendarGridEditingLayer: View {
    let editor: CalendarGridEditor
    let geometry: CalendarGridGeometry
    let context: ScheduleCalendarContext
    /// Where a point of the screen is in the grid.
    let gridPoint: (CGPoint) -> CalendarGridPoint?
    let now: @Sendable () -> Date

    var body: some View {
        ZStack(alignment: .topLeading) {
            if editor.lifted != nil, !editor.isInteracting {
                // A tap beside the lifted block puts it down instead of opening what it lands on.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { editor.drop() }
                    .accessibilityHidden(true)
            }
            if let interval = editor.newInterval, let frame = geometry.frame(of: interval, calendar: context.calendar) {
                newBlock(interval)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .allowsHitTesting(false)
            }
            if let lifted = editor.lifted,
               let frame = geometry.frame(of: lifted.interval, calendar: context.calendar) {
                liftedBlock(lifted)
                    .frame(width: frame.width, height: frame.height)
                    .overlay(alignment: .topTrailing) { handle(.start).offset(x: -12, y: -22) }
                    .overlay(alignment: .bottomLeading) { handle(.end).offset(x: 12, y: 22) }
                    .offset(x: frame.minX, y: frame.minY)
                if lifted.showsMenu {
                    menu(lifted)
                        .fixedSize()
                        .offset(x: frame.minX, y: max(frame.minY - 50, 4))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sensoryFeedback(.impact(weight: .medium), trigger: editor.liftCount)
        .sensoryFeedback(.selection, trigger: editor.lifted?.interval) { _, _ in editor.isDragging }
    }

    private func newBlock(_ interval: DateInterval) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("새 일정").font(.marune(.caption, weight: .semibold))
            Text(timeText(interval)).font(.marune(.caption2).monospacedDigit())
        }
        .foregroundStyle(MaruneVisualFoundation.midnight)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .blockSized()
        .background(MaruneVisualFoundation.amber, in: RoundedRectangle(cornerRadius: 7))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .accessibilityIdentifier("scheduleCalendar.edit.new")
    }

    private func liftedBlock(_ lifted: CalendarGridEditor.Lifted) -> some View {
        let style = ScheduleBlockStyle.of(lifted.item.category, color: lifted.item.categoryColor)
        return VStack(alignment: .leading, spacing: 2) {
            lifted.item.category.titleText(lifted.item.block.title)
                .font(.marune(.caption, weight: .semibold))
                .lineLimit(1)
            Text(timeText(lifted.interval))
                .font(.marune(.caption2).monospacedDigit())
                .lineLimit(1)
        }
        .foregroundStyle(style.foreground(lifted.item.category))
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .blockSized(centersWhenTaller: true)
        .background { ScheduleBlockSurface(style: style, cornerRadius: 7) }
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .background { ScheduleBlockOpaqueBase(cornerRadius: 7) }
        .overlay {
            RoundedRectangle(cornerRadius: 7).strokeBorder(MaruneVisualFoundation.amber, lineWidth: 2)
        }
        .shadow(color: .black.opacity(0.5), radius: 8, y: 3)
        .contentShape(RoundedRectangle(cornerRadius: 7))
        .gesture(dragGesture(.whole))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("scheduleCalendar.edit.lifted")
    }

    private func handle(_ part: CalendarGridDragPart) -> some View {
        Circle()
            .fill(MaruneVisualFoundation.midnight)
            .overlay { Circle().strokeBorder(MaruneVisualFoundation.amber, lineWidth: 2) }
            .frame(width: 13, height: 13)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .gesture(dragGesture(part))
            .accessibilityLabel(part == .start ? "시작 시각" : "종료 시각")
            .accessibilityIdentifier(part == .start ? "scheduleCalendar.edit.start" : "scheduleCalendar.edit.end")
    }

    private func dragGesture(_ part: CalendarGridDragPart) -> CalendarGridPressGesture {
        CalendarGridPressGesture(
            minimumDuration: 0,
            began: { touch in
                guard let point = gridPoint(touch.global) else { return }
                editor.grab(part, at: point, finger: touch.global)
            },
            changed: { touch in
                guard let point = gridPoint(touch.global) else { return }
                editor.move(to: point, finger: touch.global, now: now(), calendar: context.calendar)
            },
            ended: { completed in
                completed ? editor.release(calendar: context.calendar) : editor.cancelTouch()
            }
        )
    }

    private func menu(_ lifted: CalendarGridEditor.Lifted) -> some View {
        HStack(spacing: 0) {
            if editor.canDuplicate(lifted.item) {
                menuButton("복제", color: MaruneVisualFoundation.text, identifier: "duplicate") {
                    editor.duplicateLifted()
                }
                Rectangle().fill(MaruneVisualFoundation.border).frame(width: 1, height: 22)
            }
            menuButton(
                lifted.item.category == .fixedEvent ? "삭제" : "계획 취소",
                color: MaruneVisualFoundation.danger,
                identifier: "cancel"
            ) {
                editor.pendingCancel = lifted.item
            }
        }
        .background(MaruneVisualFoundation.surfaceRaised, in: Capsule())
        .overlay { Capsule().strokeBorder(MaruneVisualFoundation.border, lineWidth: 1) }
    }

    private func menuButton(
        _ title: String,
        color: Color,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.marune(.footnote, weight: .semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 18)
                .frame(height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("scheduleCalendar.edit.\(identifier)")
    }

    private func timeText(_ interval: DateInterval) -> String {
        let start = ScheduleCalendarPresentationText.time(interval.start, calendar: context.calendar)
        let end = ScheduleCalendarPresentationText.time(interval.end, calendar: context.calendar)
        return "\(start)–\(end)"
    }
}

/// The minute a drag is at, on the rail of hours, as Apple Calendar marks it (":45"). On the hour the
/// rail already says it.
struct CalendarGridMinuteMark: View {
    let minute: Int?
    let hourHeight: CGFloat

    var body: some View {
        if let minute, minute % 60 != 0 {
            Text(String(format: ":%02d", minute % 60))
                .font(.marune(.caption2, weight: .bold).monospacedDigit())
                .foregroundStyle(MaruneVisualFoundation.amber)
                .offset(y: CGFloat(minute) / 60 * hourHeight - 6)
                .accessibilityHidden(true)
        }
    }
}

/// What the last drag did, with the way back, at the bottom of the calendar.
struct CalendarGridNoticeBar: View {
    let notice: CalendarGridEditor.Notice
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(notice.text)
                .font(.marune(.footnote))
                .foregroundStyle(MaruneVisualFoundation.text)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if notice.canUndo {
                Button("되돌리기", action: undo)
                    .font(.marune(.footnote, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.amber)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("scheduleCalendar.edit.undo")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, notice.canUndo ? 2 : 12)
        .background(MaruneVisualFoundation.surfaceRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(MaruneVisualFoundation.border, lineWidth: 1)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scheduleCalendar.edit.notice")
    }
}
