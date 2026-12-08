import SwiftUI

/// 기록: how the blocks of the period ended, in the 기록 card that used to sit on the tab, and the
/// two rows that open 항목별 and 일정별 기록. The tab has one row for all three. Pushed from Reflect,
/// so it clears the bottom bar itself.
struct MaruneReflectRecordsView: View {
    let coordinator: ReviewCoordinator
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let presentation = coordinator.presentation {
                    recordsCard(presentation.records)
                    MaruneReflectNavigationRow(
                        title: "항목별로 보기", route: .items, identifier: "core.reflect.items"
                    )
                    MaruneReflectNavigationRow(
                        title: "일정별 기록",
                        detail: "\(presentation.reflectFacts.count)건",
                        route: .facts,
                        identifier: "core.reflect.facts"
                    )
                } else {
                    MaruneReflectStateView(coordinator: coordinator)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.bottom, bottomChromeHeight, for: .scrollContent)
        .background { MaruneBackground() }
        .navigationTitle("기록")
        .navigationBarTitleDisplayMode(.inline)
        .maruneOpaqueNavigationBar()
        .accessibilityIdentifier("core.reflect.records.screen")
    }

    // MARK: 기록

    private func recordsCard(_ records: ReviewRecordsViewData) -> some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 14) {
                Text("기록")
                    .font(.marune(.title3, weight: .bold))
                    .foregroundStyle(MaruneVisualFoundation.text)
                if records.segments.contains(where: { $0.weight > 0 }) {
                    ReflectRecordBar(segments: records.segments)
                }
                legend(records)
                if records.needsCheck > 0 {
                    extraLine(.conflicting, count: records.needsCheck, icon: "exclamationmark.bubble")
                }
                if records.ongoing > 0 {
                    extraLine(.ongoing, count: records.ongoing, icon: "timer")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// One line at the standard size while the counts are short, two columns for larger text or
    /// longer counts, one column for the largest text.
    @ViewBuilder
    private func legend(_ records: ReviewRecordsViewData) -> some View {
        if dynamicTypeSize <= .large, records.fitsOneLine {
            HStack(spacing: 10) {
                ForEach(records.entries) { legendEntry($0) }
            }
        } else if dynamicTypeSize < .accessibility1 {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    legendEntry(records.entries[0])
                    legendEntry(records.entries[1])
                }
                GridRow {
                    legendEntry(records.entries[2])
                    legendEntry(records.entries[3])
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(records.entries) { legendEntry($0) }
            }
        }
    }

    private func legendEntry(_ entry: ReviewRecordsViewData.Entry) -> some View {
        HStack(spacing: 4) {
            ReflectRecordSwatch(kind: entry.kind)
            Text(entry.kind.label)
                .font(.marune(.subheadline))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            Text("\(entry.count)")
                .font(.marune(.subheadline, weight: .medium))
                .foregroundStyle(MaruneVisualFoundation.text)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.text)
        .accessibilityIdentifier(entry.kind.accessibilityIdentifier)
    }

    private func extraLine(_ kind: ReviewRecordKind, count: Int, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).frame(width: 18)
            Text("\(kind.label) \(count)")
        }
        .font(.marune(.caption))
        .foregroundStyle(kind.labelColor)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.label) \(count)")
        .accessibilityIdentifier(kind.accessibilityIdentifier)
    }
}

/// 항목별: each commitment of the period with how its planned time ended, and below it the
/// 예상 시간 고치기 suggestions. Pushed from Reflect, so it clears the bottom bar itself.
struct MaruneReflectItemsView: View {
    let coordinator: ReviewCoordinator
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let presentation = coordinator.presentation {
                    itemsCard(presentation.items)
                    if !presentation.calibrations.isEmpty {
                        calibrationCard(presentation.calibrations)
                    }
                } else {
                    MaruneReflectStateView(coordinator: coordinator)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.bottom, bottomChromeHeight, for: .scrollContent)
        .background { MaruneBackground() }
        .navigationTitle("항목별")
        .navigationBarTitleDisplayMode(.inline)
        .maruneOpaqueNavigationBar()
    }

    private func itemsCard(_ items: [ReviewItemRowViewData]) -> some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 0) {
                if items.isEmpty {
                    Text("이 기간에 계획한 항목이 없어요.")
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .accessibilityIdentifier("core.reflect.empty-items")
                }
                ForEach(items) { item in
                    itemRow(item)
                    if item.id != items.last?.id {
                        Divider().overlay(MaruneVisualFoundation.border)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func itemRow(_ item: ReviewItemRowViewData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(item.title)
                    .font(.marune(.headline))
                    .foregroundStyle(MaruneVisualFoundation.text)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(item.amountText)
                    .font(.marune(.callout))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
            switch item.visual {
            case .bar(let segments):
                if !segments.isEmpty {
                    ReflectRecordBar(segments: segments, height: 6)
                }
            case .dots(let kinds):
                ReflectOccurrenceDots(kinds: kinds)
            }
            if !item.figures.isEmpty {
                Text(item.figures)
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityIdentifier("core.reflect.item.row")
    }

    private func calibrationCard(_ calibrations: [ReviewCalibrationViewData]) -> some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 12) {
                Label("예상 시간 고치기", systemImage: "timer")
                    .font(.marune(.title3, weight: .bold))
                    .foregroundStyle(MaruneVisualFoundation.text)
                ForEach(calibrations) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.title).font(.marune(.headline))
                        Text(item.current)
                        Text(item.samples).font(.marune(.callout))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                        Text(item.proposed).font(.marune(.callout, weight: .semibold))
                        if let suggestion = item.suggestion, let action = item.actionTitle {
                            Button(action) { coordinator.apply(suggestion) }
                                .buttonStyle(.borderedProminent)
                                .disabled(coordinator.isApplying)
                                .accessibilityIdentifier("core.reflect.calibration-apply")
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 일정별 기록: the blocks 영역별 시간 counts, each once, with how it ended.
struct MaruneReflectFactsView: View {
    let coordinator: ReviewCoordinator
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let presentation = coordinator.presentation {
                    factsCard(presentation)
                } else {
                    MaruneReflectStateView(coordinator: coordinator)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .contentMargins(.bottom, bottomChromeHeight, for: .scrollContent)
        .background { MaruneBackground() }
        .navigationTitle("일정별 기록")
        .navigationBarTitleDisplayMode(.inline)
        .maruneOpaqueNavigationBar()
    }

    private func factsCard(_ presentation: ReviewPresentation) -> some View {
        MaruneSurface {
            // Lazy, because a year can hold thousands of blocks and a plain stack builds every row.
            LazyVStack(alignment: .leading, spacing: 0) {
                if presentation.reflectFacts.isEmpty {
                    Text("이 기간에 일정이 없어요.")
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .accessibilityIdentifier("core.reflect.empty-execution")
                }
                ForEach(presentation.reflectFacts) { fact in
                    factRow(fact)
                    if fact.id != presentation.reflectFacts.last?.id {
                        Divider().overlay(MaruneVisualFoundation.border)
                    }
                }
                if presentation.unlinkedCount > 0 {
                    Label("항목에 안 묶인 기록 \(presentation.unlinkedCount)건", systemImage: "link.badge.plus")
                        .font(.marune(.callout))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .padding(.top, presentation.reflectFacts.isEmpty ? 0 : 12)
                        .accessibilityIdentifier("core.reflect.unlinked")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func factRow(_ fact: ReviewExecutionFactViewData) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(fact.title)
                    .font(.marune(.headline))
                    .foregroundStyle(MaruneVisualFoundation.text)
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    ReflectRecordSwatch(kind: fact.kind)
                    Text(fact.outcome)
                        .font(.marune(.caption, weight: .semibold))
                        .foregroundStyle(fact.kind.labelColor)
                }
            }
            Text(fact.interval)
                .font(.marune(.caption))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            if let actual = fact.actual {
                Text(actual)
                    .font(.marune(.callout))
                    .foregroundStyle(MaruneVisualFoundation.text)
            }
            if let deviation = fact.deviation {
                Text(deviation)
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("core.reflect.fact.row")
    }
}
