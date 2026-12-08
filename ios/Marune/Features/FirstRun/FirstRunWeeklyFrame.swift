import SwiftUI

struct FirstRunWeeklyFrameBlockMetrics: Equatable {
    let originY: CGFloat
    let height: CGFloat

    var maxY: CGFloat { originY + height }
}

enum FirstRunWeeklyFrameLayout {
    static func blockMetrics(
        startMinute: Int,
        durationMinutes: Int,
        kind: FirstRunWeeklyFrameEntryKind,
        usableHeight: CGFloat
    ) -> FirstRunWeeklyFrameBlockMetrics {
        let usable = max(1, usableHeight)
        let originY = min(
            usable,
            max(0, CGFloat(startMinute) / 1_440 * usable)
        )
        let rawHeight = max(0, CGFloat(durationMinutes) / 1_440 * usable)
        let minimumHeight: CGFloat = kind == .sleep ? 16 : 12
        let remainingHeight = max(0, usable - originY)
        let height = min(max(minimumHeight, rawHeight), remainingHeight)

        return FirstRunWeeklyFrameBlockMetrics(originY: originY, height: height)
    }
}

struct FirstRunWeeklyFrame: View {
    let model: FirstRunWeeklyFrameModel
    var expanded = false
    var title = "내 한 주"

    private let dayOrder = [(2, "월"), (3, "화"), (4, "수"), (5, "목"),
                            (6, "금"), (7, "토"), (1, "일")]

    var body: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(title).font(.marune(.headline))
                    Spacer()
                    Text("\(model.entries.count)개 항목")
                        .font(.marune(.caption2, weight: .semibold))
                        .foregroundStyle(MaruneVisualFoundation.lavender)
                }

                GeometryReader { geometry in
                    let spacing: CGFloat = 4
                    let columnWidth = max(32, (geometry.size.width - spacing * 6) / 7)
                    HStack(alignment: .top, spacing: spacing) {
                        ForEach(dayOrder, id: \.0) { weekday, label in
                            dayColumn(
                                weekday: weekday,
                                label: label,
                                width: columnWidth,
                                height: geometry.size.height
                            )
                        }
                    }
                }
                .frame(height: expanded ? 360 : 220)
                .animation(.easeInOut(duration: 0.25), value: model.entries.count)

                legend
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("firstRun.weeklyFrame")
    }

    private func dayColumn(
        weekday: Int,
        label: String,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        VStack(spacing: 5) {
            Text(label)
                .font(.marune(.caption2, weight: .bold))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(MaruneVisualFoundation.midnight.opacity(0.54))
                    .overlay(alignment: .top) {
                        VStack(spacing: 0) {
                            ForEach(0 ..< 6, id: \.self) { _ in
                                Divider().overlay(MaruneVisualFoundation.border.opacity(0.34))
                                Spacer()
                            }
                        }
                    }
                ForEach(model.entries.filter { $0.calendarWeekday == weekday }) { entry in
                    entryView(entry, width: width, height: height - 21)
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                }
            }
        }
    }

    @ViewBuilder
    private func entryView(
        _ entry: FirstRunWeeklyFrameEntry,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        let usable = max(1, height)
        let layout = FirstRunWeeklyFrameLayout.blockMetrics(
            startMinute: entry.startMinute,
            durationMinutes: entry.durationMinutes,
            kind: entry.kind,
            usableHeight: usable
        )
        let y = layout.originY
        let blockHeight = layout.height

        ZStack(alignment: .top) {
            if entry.kind == .fixedCommitment, entry.travelBeforeMinutes > 0 {
                LinearGradient(
                    colors: [.clear, MaruneVisualFoundation.amber.opacity(0.54)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(
                    width: width - 6,
                    height: max(7, CGFloat(entry.travelBeforeMinutes) / 1_440 * usable)
                )
                .offset(y: max(0, y - CGFloat(entry.travelBeforeMinutes) / 1_440 * usable))
                .overlay(alignment: .top) {
                    Image(systemName: "figure.walk")
                        .font(.system(size: 6))
                        .foregroundStyle(MaruneVisualFoundation.amber)
                        .offset(y: max(0, y - 9))
                }
            }

            block(entry, width: width - 6, height: blockHeight)
                .offset(y: y)

            if entry.kind == .fixedCommitment, entry.travelAfterMinutes > 0 {
                LinearGradient(
                    colors: [MaruneVisualFoundation.amber.opacity(0.54), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(
                    width: width - 6,
                    height: max(7, CGFloat(entry.travelAfterMinutes) / 1_440 * usable)
                )
                .offset(y: min(usable - 5, y + blockHeight))
            }
        }
        .frame(width: width, height: usable, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(entry))
        .accessibilityIdentifier(
            "firstRun.weeklyFrame.entry.\(entry.kind.rawValue).\(entry.calendarWeekday)"
        )
    }

    @ViewBuilder
    private func block(
        _ entry: FirstRunWeeklyFrameEntry,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        switch entry.kind {
        case .sleep:
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(MaruneVisualFoundation.indigo.opacity(0.36))
                .overlay {
                    Image(systemName: "moon.fill")
                        .font(.system(size: 6))
                        .foregroundStyle(MaruneVisualFoundation.lavender.opacity(0.86))
                }
                .frame(width: width, height: height)
        case .fixedCommitment:
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(MaruneVisualFoundation.amber.opacity(0.86))
                .overlay {
                    Text(entry.label.prefix(3))
                        .font(.marune(fixedSize: 7, weight: .bold))
                        .foregroundStyle(MaruneVisualFoundation.midnight)
                        .lineLimit(1)
                }
                .frame(width: width, height: height)
        case .fixedLife:
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(MaruneVisualFoundation.success.opacity(0.42))
                .overlay {
                    Text(entry.label.prefix(2))
                        .font(.marune(fixedSize: 7, weight: .semibold))
                }
                .frame(width: width, height: height)
        case .flexibleLife:
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(MaruneVisualFoundation.lavender.opacity(0.12))
                .overlay {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(
                            MaruneVisualFoundation.lavender.opacity(0.7),
                            style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                        )
                }
                .overlay(alignment: .center) {
                    Capsule()
                        .fill(MaruneVisualFoundation.lavender.opacity(0.74))
                        .frame(
                            width: max(5, width - 8),
                            height: max(
                                3,
                                height * CGFloat(entry.requiredMinutes ?? 0)
                                    / CGFloat(max(1, entry.durationMinutes))
                            )
                        )
                }
                .frame(width: width, height: height)
        case .calendarContext:
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(MaruneVisualFoundation.secondary.opacity(0.20))
                .overlay {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(MaruneVisualFoundation.secondary.opacity(0.55), lineWidth: 1)
                }
                .frame(width: width, height: height)
        }
    }

    private var legend: some View {
        HStack(spacing: 10) {
            legendItem("수면", systemImage: "moon.fill", color: MaruneVisualFoundation.indigo)
            legendItem("고정", systemImage: "rectangle.fill", color: MaruneVisualFoundation.amber)
            legendItem("생활", systemImage: "circle.fill", color: MaruneVisualFoundation.success)
            legendItem("범위", systemImage: "square.dashed", color: MaruneVisualFoundation.lavender)
        }
        .font(.marune(fixedSize: 9, weight: .medium))
        .foregroundStyle(MaruneVisualFoundation.secondary)
    }

    private func legendItem(_ title: String, systemImage: String, color: Color) -> some View {
        Label(title, systemImage: systemImage).foregroundStyle(color)
    }

    private func accessibilityLabel(_ entry: FirstRunWeeklyFrameEntry) -> String {
        let start = FirstRunHumanFormatter.clock(entry.startMinute)
        let end = FirstRunHumanFormatter.clock((entry.startMinute + entry.durationMinutes) % 1_440)
        var label = "\(entry.label), \(start)부터 \(end)"
        if entry.travelBeforeMinutes > 0 {
            label += ", 가기 전 이동 \(FirstRunHumanFormatter.durationLabel(entry.travelBeforeMinutes))"
        }
        if entry.travelAfterMinutes > 0 {
            label += ", 끝난 뒤 이동 \(FirstRunHumanFormatter.durationLabel(entry.travelAfterMinutes))"
        }
        if let required = entry.requiredMinutes {
            label += ", 범위 안에서 \(FirstRunHumanFormatter.durationLabel(required))"
        }
        return label
    }
}
