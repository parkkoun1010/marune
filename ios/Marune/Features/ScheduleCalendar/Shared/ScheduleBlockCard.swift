import SwiftUI

extension ScheduleCalendarBlockCategory {
    /// Text and icon color on a neutral fill, and on a 카테고리 color unless the text rule asks for
    /// the dark ink (`ScheduleBlockStyle.foreground`). 보호 일정 stay quiet so planned work reads first.
    var foreground: Color {
        self == .lifeFrame ? MaruneVisualFoundation.secondary : MaruneVisualFoundation.text
    }

    /// `foreground` as values, for the text rule.
    var lightText: MaruneRGB {
        self == .lifeFrame ? MaruneCategoryPalette.quietText : MaruneCategoryPalette.lightText
    }

    /// The title with its timeline icon in front. The icon is part of the text, so it
    /// takes the title's own size and wraps with it in a narrow lane.
    func titleText(_ title: String) -> Text {
        guard let systemImage = timelineSystemImage else { return Text(title) }
        return Text("\(Image(systemName: systemImage)) \(title)")
    }
}

/// How a block or a 보호 일정 band is filled (2026-11-20). The kind picks the fill strength, the
/// border, and the icon (`ScheduleCalendarBlockCategory.timelineSystemImage`); the 카테고리's stored
/// color picks the hue (2026-11-21). Without a 카테고리 color, Marune work is indigo and fixed reality
/// is slate, as before.
struct ScheduleBlockStyle: Equatable, Sendable {
    enum Hue: Equatable, Sendable {
        case category(LifeAreaColor)
        case indigo
        case slate
    }

    let hue: Hue
    let fillOpacity: Double
    let hasBorder: Bool

    /// `color` is the color of the item's 카테고리 while that 카테고리 is active, and nil otherwise.
    static func of(_ category: ScheduleCalendarBlockCategory, color: LifeAreaColor?) -> ScheduleBlockStyle {
        let colored = color.map(Hue.category)
        switch category {
        case .projectTask:
            return ScheduleBlockStyle(
                hue: colored ?? .indigo, fillOpacity: MaruneCategoryPalette.projectTaskFill, hasBorder: false
            )
        case .routine:
            return ScheduleBlockStyle(
                hue: colored ?? .indigo, fillOpacity: MaruneCategoryPalette.routineFill, hasBorder: false
            )
        case .standaloneTask:
            return ScheduleBlockStyle(
                hue: colored ?? .indigo, fillOpacity: MaruneCategoryPalette.taskFill, hasBorder: false
            )
        case .fixedEvent:
            return ScheduleBlockStyle(
                hue: colored ?? .slate, fillOpacity: MaruneCategoryPalette.taskFill, hasBorder: true
            )
        case .external:
            return ScheduleBlockStyle(hue: .slate, fillOpacity: 0.16, hasBorder: true)
        case .memo:
            // A 메모 in a 카테고리 takes its color, as Apple Calendar draws an event in its calendar's
            // (박건, 2026-12-01). One with no 카테고리 stays slate.
            if let colored {
                return ScheduleBlockStyle(hue: colored, fillOpacity: MaruneCategoryPalette.taskFill, hasBorder: true)
            }
            return ScheduleBlockStyle(hue: .slate, fillOpacity: 0.16, hasBorder: true)
        case .lifeFrame:
            return ScheduleBlockStyle(
                hue: colored ?? .slate, fillOpacity: MaruneCategoryPalette.protectedFill, hasBorder: false
            )
        }
    }

    var color: Color {
        switch hue {
        case .category(let color): MaruneCategoryPalette.color(color)
        case .indigo: MaruneVisualFoundation.indigo
        case .slate: MaruneVisualFoundation.slate
        }
    }

    var fill: Color { color.opacity(fillOpacity) }

    /// Whether the text, icons, and shield of a `category` item take the dark ink on this fill
    /// (2026-11-21): only a 카테고리 color can ask for it, when the kind's light text reads under
    /// 4.5:1 there and the ink reads better. The neutrals keep the light text.
    func usesDarkInk(_ category: ScheduleCalendarBlockCategory) -> Bool {
        guard case .category(let color) = hue else { return false }
        return MaruneCategoryPalette.usesDarkInk(
            on: MaruneRGB(color), fillOpacity: fillOpacity, lightText: category.lightText
        )
    }

    /// The color of the text, icons, and shield of a `category` item on this fill.
    func foreground(_ category: ScheduleCalendarBlockCategory) -> Color {
        usesDarkInk(category) ? MaruneCategoryPalette.darkInk.color : category.foreground
    }
}

/// The canvas color under a block, so whatever lies behind it on the timeline, such as a 보호 일정
/// band, is hidden where they overlap (2026-11-20).
struct ScheduleBlockOpaqueBase: View {
    let cornerRadius: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .circular)
            .fill(MaruneVisualFoundation.midnight)
    }
}

/// The surface of one block or band, identical wherever it is drawn: its fill, and a 1pt border
/// in the same color for the kinds that have one. No kind draws a colored edge stripe.
struct ScheduleBlockSurface: View {
    let style: ScheduleBlockStyle
    let cornerRadius: CGFloat
    var cornerStyle: RoundedCornerStyle = .circular

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: cornerStyle)
        // The border sits inside the shape, so a clip around the block keeps all of it.
        shape
            .fill(style.fill)
            .overlay {
                if style.hasBorder {
                    shape.strokeBorder(style.color, lineWidth: 1)
                }
            }
    }
}

extension View {
    /// How a block takes its size. A block that fills its height is exactly as big as the
    /// slot it is given and never grows to hold its content, so blocks that touch in time
    /// never overlap on screen; clip it, and text that does not fit is cut off at the edge.
    /// A single line that is taller than its block can be centered, so it loses equal parts
    /// of its top and bottom. Any other block is as tall as its content.
    @ViewBuilder
    func blockSized(fillsHeight: Bool = true, centersWhenTaller: Bool = false) -> some View {
        if fillsHeight {
            BlockContentLayout(centersWhenTaller: centersWhenTaller) { self }
        } else {
            frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

/// Lays one child out in a block of exactly the size proposed to it. The child keeps its
/// own height and sits at the top; with `centersWhenTaller`, a child taller than the block
/// is centered instead.
private struct BlockContentLayout: Layout {
    let centersWhenTaller: Bool

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let content = subviews.first else { return }
        let size = content.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        let overflow = centersWhenTaller ? max(size.height - bounds.height, 0) : 0
        content.place(
            at: CGPoint(x: bounds.minX, y: bounds.minY - overflow / 2),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: size.height)
        )
    }
}

/// One recurring 보호 일정 interval: a soft fill in its 카테고리's color, or slate without one, and
/// the shield of 관리 › 보호 일정 before its name (2026-11-20). It takes no touches, so the blocks
/// that sit over it stay selectable, except where a tap on it opens its editor (`open`).
struct ScheduleCalendarRecurringBand: View {
    let title: String
    var categoryColor: LifeAreaColor? = nil
    var open: (() -> Void)? = nil

    var body: some View {
        let style = ScheduleBlockStyle.of(.lifeFrame, color: categoryColor)
        ScheduleCalendarBlockCategory.lifeFrame.titleText(title)
            .font(.marune(.caption2))
            .foregroundStyle(style.foreground(.lifeFrame))
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .blockSized()
            .background {
                ScheduleBlockSurface(
                    style: style,
                    cornerRadius: 9,
                    cornerStyle: .continuous
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .onTapGesture { open?() }
            .allowsHitTesting(open != nil)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(title), \(ScheduleCalendarBlockCategory.lifeFrame.label), 반복 일정")
            .accessibilityIdentifier("scheduleCalendar.recurring")
    }
}

/// The recurring bands of one day, in the calendar's own timeline geometry.
struct ScheduleCalendarRecurringLayer: View {
    let day: ScheduleCalendarDayPresentation
    let context: ScheduleCalendarContext
    let contentWidth: CGFloat
    let hourHeight: CGFloat
    @Environment(\.openScheduleRecurringItem) private var openRecurringItem

    var body: some View {
        ForEach(day.recurringItems) { item in
            let layout = CalendarLayoutEngine.layout(
                [CalendarLayoutInput(
                    id: item.patternID,
                    start: item.interval.start,
                    end: item.interval.end
                )],
                dayInterval: context.dayInterval(containing: day.date),
                calendar: context.calendar
            ).first
            if let layout {
                let frame = CalendarLayoutEngine.frame(
                    for: layout,
                    contentWidth: contentWidth,
                    hourHeight: hourHeight
                )
                ScheduleCalendarRecurringBand(
                    title: item.title,
                    categoryColor: item.categoryColor,
                    open: openRecurringItem.map { opener in { opener.open(item.patternID) } }
                )
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
    }
}

struct ScheduleBlockCard: View {
    let item: ScheduleCalendarBlockPresentation
    let calendar: Calendar
    var compact = false
    var fillsAvailableHeight = false
    /// False where a record control is drawn over its corner instead.
    var showsExecutionStatus = true
    let action: () -> Void

    var body: some View {
        let style = ScheduleBlockStyle.of(item.category, color: item.categoryColor)
        Button(action: action) {
            VStack(alignment: .leading, spacing: compact ? 1 : 3) {
                HStack(spacing: 4) {
                    item.category.titleText(item.block.title)
                        .font(compact
                            ? .marune(.caption2, weight: .semibold)
                            : .marune(.caption, weight: .semibold))
                        .lineLimit(compact ? 1 : 2)
                    Spacer(minLength: showsExecutionStatus ? 0 : 30)
                    if showsExecutionStatus, item.executionStatus != .none {
                        Image(systemName: item.executionStatus.systemImage)
                            .font(.marune(.caption2))
                            .accessibilityHidden(true)
                    }
                }

                // A 메모 has no time to show (2026-11-20).
                if !compact, !item.isMemo {
                    Text(
                        ScheduleCalendarPresentationText.timeRange(
                            item.block,
                            calendar: calendar
                        )
                    )
                    .font(.marune(.caption2))
                    .lineLimit(1)
                }
            }
            .foregroundStyle(style.foreground(item.category))
            .padding(.horizontal, compact ? 5 : 7)
            .padding(.vertical, compact ? 3 : 5)
            .blockSized(fillsHeight: fillsAvailableHeight, centersWhenTaller: compact)
            .background {
                ScheduleBlockSurface(
                    style: style,
                    cornerRadius: 7
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .opacity(item.executionStatus == .notDone ? 0.62 : 1)
            // An opaque base under the fill (2026-11-20): a 보호 일정 band behind the block does
            // not show through it, and a block that was not done still dims, against the canvas.
            .background { ScheduleBlockOpaqueBase(cornerRadius: 7) }
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            ScheduleCalendarPresentationText.accessibilityLabel(
                item,
                calendar: calendar
            )
        )
        .accessibilityHint("두 번 탭하면 일정 상세가 열려요")
        .accessibilityIdentifier("scheduleCalendar.block.\(item.id.uuidString)")
    }
}
