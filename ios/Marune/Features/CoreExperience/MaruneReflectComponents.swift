import SwiftUI

/// How each way a block can end is drawn, in the bars, the legend, the dots, and the rows
/// of the per-block list. Color is never the only sign: 일부 is striped and 기록 없음 is a
/// dashed outline.
extension ReviewRecordKind {
    /// The color of a label in text.
    var labelColor: Color {
        switch self {
        case .completed, .partial: MaruneVisualFoundation.success
        case .notDone, .unknown: MaruneVisualFoundation.secondary
        case .conflicting: MaruneVisualFoundation.amber
        case .ongoing: MaruneVisualFoundation.text
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .completed: "core.reflect.completed"
        case .partial: "core.reflect.partial"
        case .notDone: "core.reflect.not-done"
        case .unknown: "core.reflect.unknown"
        case .conflicting: "core.reflect.conflicting"
        case .ongoing: "core.reflect.ongoing"
        }
    }
}

/// The fill of one part, one swatch, or one dot.
struct ReflectRecordFill<S: InsettableShape>: View {
    let kind: ReviewRecordKind
    let shape: S

    var body: some View {
        switch kind {
        case .completed:
            shape.fill(MaruneVisualFoundation.success)
        case .partial:
            ReflectStripes()
                .stroke(MaruneVisualFoundation.success, lineWidth: ReflectStripes.stripeWidth)
                .clipShape(shape)
                .overlay { shape.strokeBorder(MaruneVisualFoundation.success, lineWidth: 1) }
        case .notDone:
            shape.fill(MaruneVisualFoundation.notDone)
        case .unknown:
            shape.strokeBorder(
                MaruneVisualFoundation.secondary,
                style: StrokeStyle(lineWidth: 1, dash: [3, 2])
            )
        case .conflicting, .ongoing:
            shape.strokeBorder(MaruneVisualFoundation.secondary, lineWidth: 1)
        }
    }
}

/// 45 degree stripes. Stroke it with `stripeWidth` and clip it to the shape it fills.
private struct ReflectStripes: Shape {
    static let stripeWidth: CGFloat = 2
    private static let gapWidth: CGFloat = 2

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard rect.width > 0, rect.height > 0 else { return path }
        let step = (Self.stripeWidth + Self.gapWidth) * CGFloat(2).squareRoot()
        let overshoot = Self.stripeWidth
        var x = rect.minX - rect.height - overshoot
        while x < rect.maxX + overshoot {
            path.move(to: CGPoint(x: x, y: rect.maxY + overshoot))
            path.addLine(to: CGPoint(x: x + rect.height + 2 * overshoot, y: rect.minY - overshoot))
            x += step
        }
        return path
    }
}

/// A thin bar of parts sized by weight, with 2pt between them. The outer ends are fully
/// rounded; a part with no weight draws nothing.
struct ReflectRecordBar: View {
    let segments: [ReviewRecordSegment]
    var height: CGFloat = 8

    private let gap: CGFloat = 2

    var body: some View {
        let drawn = segments.filter { $0.weight > 0 }
        let total = CGFloat(drawn.reduce(0) { $0 + $1.weight })
        GeometryReader { proxy in
            let available = max(0, proxy.size.width - gap * CGFloat(max(0, drawn.count - 1)))
            HStack(spacing: gap) {
                ForEach(Array(drawn.enumerated()), id: \.offset) { index, segment in
                    ReflectRecordFill(kind: segment.kind, shape: shape(
                        isFirst: index == 0,
                        isLast: index == drawn.count - 1
                    ))
                    .frame(width: available * CGFloat(segment.weight) / total)
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }

    private func shape(isFirst: Bool, isLast: Bool) -> UnevenRoundedRectangle {
        reflectBarPartShape(height: height, isFirst: isFirst, isLast: isLast)
    }
}

/// One part of a bar: only the outer ends of the first and the last part are rounded, fully.
func reflectBarPartShape(height: CGFloat, isFirst: Bool, isLast: Bool) -> UnevenRoundedRectangle {
    let radius = height / 2
    return UnevenRoundedRectangle(
        topLeadingRadius: isFirst ? radius : 0,
        bottomLeadingRadius: isFirst ? radius : 0,
        bottomTrailingRadius: isLast ? radius : 0,
        topTrailingRadius: isLast ? radius : 0,
        style: .continuous
    )
}

/// The small mark in front of a label.
struct ReflectRecordSwatch: View {
    let kind: ReviewRecordKind

    var body: some View {
        ReflectRecordFill(kind: kind, shape: RoundedRectangle(cornerRadius: 3, style: .continuous))
            .frame(width: 16, height: 10)
            .accessibilityHidden(true)
    }
}

/// One dot per occurrence of a routine.
struct ReflectOccurrenceDots: View {
    let kinds: [ReviewRecordKind]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(kinds.enumerated()), id: \.offset) { _, kind in
                ReflectRecordFill(kind: kind, shape: Circle())
                    .frame(width: 12, height: 12)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The fill of one part of an area bar or one swatch of an area row: the color Plan's timeline draws
/// the area in, or the neutral color for none. A color under 3:1 on the card adds a 1pt edge drawn
/// inside the shape (`MaruneCategoryPalette.edge(for:)`), as the presets teal, violet, and wine do.
struct ReflectAreaFill<S: InsettableShape>: View {
    let color: LifeAreaColor?
    let shape: S

    var body: some View {
        shape.fill(MaruneVisualFoundation.areaColor(color))
            .overlay {
                if let edge = color.flatMap(MaruneCategoryPalette.edge(for:)) {
                    shape.strokeBorder(MaruneCategoryPalette.color(edge), lineWidth: 1)
                }
            }
    }
}

/// A bar of the share of time: a part for each area sized by its minutes, 2pt apart, with fully
/// rounded outer ends. With no minutes it is an empty track.
struct ReflectAreaBar: View {
    let segments: [ReviewAreaShareViewData.Segment]
    var height: CGFloat = 14

    private let gap: CGFloat = 2

    var body: some View {
        GeometryReader { proxy in
            if segments.isEmpty {
                Capsule().fill(MaruneVisualFoundation.shareTrack)
            } else {
                let total = CGFloat(segments.reduce(0) { $0 + $1.minutes })
                let available = max(0, proxy.size.width - gap * CGFloat(segments.count - 1))
                HStack(spacing: gap) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                        ReflectAreaFill(
                            color: segment.color,
                            shape: reflectBarPartShape(
                                height: height,
                                isFirst: index == 0,
                                isLast: index == segments.count - 1
                            )
                        )
                        .frame(width: available * CGFloat(segment.minutes) / total)
                    }
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// 영역별 시간: the plan and the done as two bars, and under them a row for every area with its
/// share of each, in the same order as the bars.
struct MaruneReflectAreaShareCard: View {
    let share: ReviewAreaShareViewData

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var titleWidth: CGFloat = 42
    @ScaledMetric(relativeTo: .subheadline) private var totalWidth: CGFloat = 92
    @ScaledMetric(relativeTo: .body) private var planColumnWidth: CGFloat = 46
    @ScaledMetric(relativeTo: .body) private var doneColumnWidth: CGFloat = 54

    var body: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 14) {
                Text("카테고리별 시간")
                    .font(.marune(.title3, weight: .bold))
                    .foregroundStyle(MaruneVisualFoundation.text)
                if let empty = share.emptyText {
                    Text(empty)
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .accessibilityIdentifier("core.reflect.share.empty")
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        barRow(share.plan, identifier: "core.reflect.share.plan")
                        barRow(share.done, identifier: "core.reflect.share.done")
                    }
                    areaList
                }
                Text(share.footnote)
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Title, bar, and total in one line, or the bar under the title and the total once the text
    /// is too large for the bar to keep a useful length.
    @ViewBuilder
    private func barRow(_ bar: ReviewAreaShareViewData.Bar, identifier: String) -> some View {
        Group {
            if dynamicTypeSize >= .xxxLarge {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        barTitle(bar)
                        Spacer(minLength: 8)
                        barTotal(bar)
                    }
                    ReflectAreaBar(segments: bar.segments)
                }
            } else {
                HStack(spacing: 12) {
                    barTitle(bar).frame(width: titleWidth, alignment: .leading)
                    ReflectAreaBar(segments: bar.segments)
                    barTotal(bar).frame(width: totalWidth, alignment: .trailing)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bar.accessibilityLabel)
        .accessibilityIdentifier(identifier)
    }

    private func barTitle(_ bar: ReviewAreaShareViewData.Bar) -> some View {
        Text(bar.title)
            .font(.marune(.subheadline))
            .foregroundStyle(MaruneVisualFoundation.secondary)
            .lineLimit(1)
    }

    private func barTotal(_ bar: ReviewAreaShareViewData.Bar) -> some View {
        Text(bar.totalText)
            .font(.marune(.subheadline, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(MaruneVisualFoundation.text)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    // MARK: 영역별 줄

    private var areaList: some View {
        VStack(alignment: .leading, spacing: 10) {
            columnHeader
            ForEach(share.rows) { areaRow($0) }
        }
    }

    /// Which column is the plan and which the done. Each row says it again for VoiceOver.
    private var columnHeader: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Text("계획").frame(width: planColumnWidth, alignment: .trailing)
            Text("한 것").frame(width: doneColumnWidth, alignment: .trailing)
        }
        .font(.marune(.caption))
        .foregroundStyle(MaruneVisualFoundation.secondary)
        .lineLimit(1)
        .accessibilityHidden(true)
    }

    private func areaRow(_ row: ReviewAreaShareViewData.Row) -> some View {
        HStack(spacing: 8) {
            swatch(row)
            Text(row.name)
                .font(.marune(.body))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.planPercentText)
                .font(.marune(.subheadline))
                .monospacedDigit()
                .foregroundStyle(MaruneVisualFoundation.secondary)
                .lineLimit(1)
                .frame(width: planColumnWidth, alignment: .trailing)
            Text(row.donePercentText)
                .font(.marune(.body, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: doneColumnWidth, alignment: .trailing)
        }
        .foregroundStyle(row.isEmpty
            ? MaruneVisualFoundation.secondary.opacity(0.7)
            : MaruneVisualFoundation.text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityIdentifier("core.reflect.share.row")
    }

    /// A filled rounded square in the area's color, or only its outline for an area with no time. An
    /// outline takes the edge color of a color that has one, since that is the one the card can show.
    private func swatch(_ row: ReviewAreaShareViewData.Row) -> some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        let outline = row.color.flatMap(MaruneCategoryPalette.edge(for:)).map(MaruneCategoryPalette.color)
            ?? MaruneVisualFoundation.areaColor(row.color)
        return Group {
            if row.isEmpty {
                shape.strokeBorder(outline.opacity(0.7), lineWidth: 1.5)
            } else {
                ReflectAreaFill(color: row.color, shape: shape)
            }
        }
        .frame(width: 12, height: 12)
    }
}

/// 주, 월, 분기, 반기, 년: how long the period the screen shows is. The same control as the
/// calendar's 일, 주, 월.
struct ReflectPeriodUnitPicker: View {
    @Binding var selection: ReviewPeriodUnit

    var body: some View {
        Picker("기간", selection: $selection) {
            ForEach(ReviewPeriodUnit.allCases, id: \.self) { unit in
                Text(unit.title).tag(unit)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("기간")
        .accessibilityIdentifier("core.reflect.unit")
    }
}

/// The period the screen shows, between an arrow back and an arrow forward, in one capsule. An
/// arrow with nowhere to go is dimmed and cannot be tapped. The arrows say which unit they step by.
struct ReflectPeriodStepper: View {
    let label: String
    let unit: ReviewPeriodUnit
    let canStepBack: Bool
    let canStepForward: Bool
    let stepBack: () -> Void
    let stepForward: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            arrow(
                "chevron.left", label: unit.previousLabel, isEnabled: canStepBack,
                identifier: "core.reflect.period.previous", action: stepBack
            )
            Text(label)
                .font(.marune(.callout, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.text)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .accessibilityIdentifier("core.reflect.period")
            arrow(
                "chevron.right", label: unit.nextLabel, isEnabled: canStepForward,
                identifier: "core.reflect.period.next", action: stepForward
            )
        }
        .padding(4)
        .background(Capsule().fill(MaruneVisualFoundation.surface))
        .overlay(Capsule().stroke(MaruneVisualFoundation.border, lineWidth: 1))
    }

    private func arrow(
        _ systemName: String,
        label: String,
        isEnabled: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.marune(.callout, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.text)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.3)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

/// A card-sized row that pushes one of Reflect's screens. The tab's one row 기록 · 항목별 · 일정별 and
/// the two rows on the 기록 screen are this view.
struct MaruneReflectNavigationRow: View {
    let title: String
    var detail: String?
    let route: MaruneReflectRoute
    let identifier: String
    /// What VoiceOver says when it should not be the visible text.
    var accessibilityLabel: String?

    var body: some View {
        let link = NavigationLink(value: route) {
            MaruneSurface {
                HStack(spacing: 10) {
                    Text(title)
                        .font(.marune(.headline))
                        .foregroundStyle(MaruneVisualFoundation.text)
                    if let detail {
                        Text(detail)
                            .font(.marune(.callout))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.marune(.callout, weight: .semibold))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 28)
            }
        }
        .buttonStyle(.plain)
        if let accessibilityLabel {
            link.accessibilityLabel(accessibilityLabel).accessibilityIdentifier(identifier)
        } else {
            link.accessibilityIdentifier(identifier)
        }
    }
}

/// Loading, stale, and failed Reflect, for the tab and for the screens pushed from it.
struct MaruneReflectStateView: View {
    let coordinator: ReviewCoordinator

    var body: some View {
        switch coordinator.state {
        case .loading:
            ProgressView("기록을 정리하는 중…")
                .frame(maxWidth: .infinity, minHeight: 240)
        case .stale:
            MaruneSurface {
                VStack(alignment: .leading, spacing: 10) {
                    Label("기록이 바뀌었어요", systemImage: "arrow.triangle.2.circlepath")
                        .font(.marune(.headline))
                    Button("새로 불러오기") { coordinator.refresh() }
                }
            }
        case .failed:
            MaruneSurface {
                VStack(alignment: .leading, spacing: 10) {
                    Text("돌아보기를 불러오지 못했어요.")
                    Button("다시 시도") { coordinator.refresh() }
                }
            }
        case .content, .applyingCalibration:
            EmptyView()
        }
    }
}
