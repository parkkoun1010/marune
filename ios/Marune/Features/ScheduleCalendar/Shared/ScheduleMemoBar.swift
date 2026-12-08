import SwiftUI

/// One 메모 drawn as a bar across the days it covers (2026-11-20). The Week view draws it as the
/// compact card is drawn: the card's fill and border, its font, the kind's icon before the title, and
/// the status icon after it. The Month view draws it small, as its day cells always drew a 메모: a 9pt
/// title after the calendar icon.
///
/// An end of the bar is rounded where the 메모 itself starts or ends, and square, with no border,
/// where it goes on past the week row or the loaded days, as Apple Calendar draws it.
struct ScheduleMemoBar: View {
    enum Scale {
        case week
        case month
    }

    let item: ScheduleCalendarBlockPresentation
    let bar: MemoBarLayout.Bar
    let scale: Scale
    let calendar: Calendar
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            bubble
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint("두 번 탭하면 일정 상세가 열려요")
        .accessibilityIdentifier(identifier)
    }

    private var label: String {
        ScheduleCalendarPresentationText.memoBarAccessibilityLabel(item, calendar: calendar)
    }

    private var cornerRadius: CGFloat {
        switch scale {
        case .week: 7
        case .month: 4
        }
    }

    private var barShape: UnevenRoundedRectangle {
        let leading = bar.startsHere ? cornerRadius : 0
        let trailing = bar.endsHere ? cornerRadius : 0
        return UnevenRoundedRectangle(
            topLeadingRadius: leading,
            bottomLeadingRadius: leading,
            bottomTrailingRadius: trailing,
            topTrailingRadius: trailing
        )
    }

    private var bubble: some View {
        let shape = barShape
        // The content lies over the slot instead of sizing it, so a bar is exactly as tall as the
        // slot it is given and a title that does not fit is cut off at the edge, as in a card that
        // fills its height (`blockSized`), and never overlaps the bar under it.
        return Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .leading) {
                content
                    .foregroundStyle(ScheduleBlockStyle.of(item.category, color: item.categoryColor)
                        .foreground(item.category))
                    .padding(.horizontal, scale == .week ? 5 : 3)
            }
            .background { surface(shape) }
            .clipShape(shape)
            .opacity(item.executionStatus == .notDone ? 0.62 : 1)
            // As under a card: an opaque base, so a not-done bar dims against the canvas.
            .background { shape.fill(MaruneVisualFoundation.midnight) }
            .contentShape(shape)
    }

    @ViewBuilder
    private var content: some View {
        switch scale {
        case .week:
            HStack(spacing: 4) {
                item.category.titleText(item.block.title)
                    .font(.marune(.caption2, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if item.executionStatus != .none {
                    Image(systemName: item.executionStatus.systemImage)
                        .font(.marune(.caption2))
                        .accessibilityHidden(true)
                }
            }
            // The bar is 26pt high at every text size, so its text stops growing where it would
            // no longer fit.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        case .month:
            HStack(spacing: 2) {
                Image(systemName: "calendar")
                    .font(.system(size: 7))
                    .accessibilityHidden(true)
                Text(item.block.title)
                    .lineLimit(1)
            }
            .font(.marune(fixedSize: 9))
        }
    }

    /// The card's surface in the bar's shape. An end where the bar goes on has its border drawn one
    /// point past the edge, where the clip cuts it off, so the bar is open there.
    private func surface(_ shape: UnevenRoundedRectangle) -> some View {
        let style = ScheduleBlockStyle.of(item.category, color: item.categoryColor)
        return shape
            .fill(style.fill)
            .overlay {
                if style.hasBorder {
                    shape.strokeBorder(style.color, lineWidth: 1)
                }
            }
            .padding(.leading, bar.startsHere ? 0 : -1)
            .padding(.trailing, bar.endsHere ? 0 : -1)
    }
}
