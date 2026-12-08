import SwiftUI

/// Today's search (박건, 2026-12-03): a field with the keyboard up, and under it what the words typed
/// find. A result opens the detail Today opens.
struct ScheduleSearchView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var model: ScheduleSearchModel
    @State private var selectedBlock: ScheduleCalendarBlockPresentation?
    @FocusState private var fieldIsFocused: Bool

    private let dataSource: ScheduleCalendarDataSource
    private let calendar: Calendar
    private let now: @Sendable () -> Date

    init(dataSource: ScheduleCalendarDataSource, calendar: Calendar, now: @escaping @Sendable () -> Date) {
        _model = State(initialValue: ScheduleSearchModel(dataSource: dataSource, calendar: calendar, now: now))
        self.dataSource = dataSource
        self.calendar = calendar
        self.now = now
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { MaruneBackground() }
        .task { await model.load() }
        .onAppear { fieldIsFocused = true }
        .sheet(item: $selectedBlock) { item in
            ScheduleBlockDetailView(
                item: item,
                calendar: calendar,
                cancelPlan: dataSource.cancelPlan.map { cancelPlan in
                    let currentDate = now
                    return { blockID, expectedUpdatedAt in
                        _ = try await cancelPlan(blockID, expectedUpdatedAt, currentDate())
                    }
                },
                changeTime: dataSource.changeTime,
                releasePin: dataSource.releasePin.map { releasePin in
                    let currentDate = now
                    return { blockID, expectedUpdatedAt in
                        _ = try await releasePin(blockID, expectedUpdatedAt, currentDate())
                    }
                },
                changeCategory: dataSource.changeCategory,
                rename: dataSource.rename,
                changeMemoDates: dataSource.changeMemoDates,
                now: now,
                onChanged: {
                    selectedBlock = nil
                    Task { await model.load() }
                }
            )
        }
    }

    /// The field and 닫기 beside it, or above it at accessibility text sizes.
    private var header: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            if dynamicTypeSize.isAccessibilitySize { closeButton }
            field
            if !dynamicTypeSize.isAccessibilitySize { closeButton }
        }
    }

    private var closeButton: some View {
        Button("닫기") { dismiss() }
            .font(.marune(.body, weight: .medium))
            .frame(minHeight: 44)
            .accessibilityIdentifier("scheduleSearch.close")
    }

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(MaruneVisualFoundation.secondary)
                .accessibilityHidden(true)
            TextField(
                "검색",
                text: $model.query,
                prompt: Text("일정, 할 일, 메모 찾기").foregroundStyle(MaruneVisualFoundation.secondary)
            )
            .foregroundStyle(MaruneVisualFoundation.text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .focused($fieldIsFocused)
            .accessibilityIdentifier("scheduleSearch.field")
            if !model.query.isEmpty {
                Button {
                    model.query = ""
                    fieldIsFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .frame(minWidth: 32, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("지우기")
                .accessibilityIdentifier("scheduleSearch.clear")
            }
        }
        .font(.marune(.body))
        .padding(.leading, 14)
        .padding(.trailing, model.query.isEmpty ? 14 : 6)
        .frame(minHeight: 48)
        .background(
            MaruneVisualFoundation.surfaceRaised.opacity(0.92),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }

    @ViewBuilder
    private var content: some View {
        if model.nothingIsTyped {
            Color.clear
        } else if model.readFailed {
            ContentUnavailableView {
                Label("일정을 불러오지 못했어요", systemImage: "arrow.clockwise")
            } actions: {
                Button("다시 시도") { Task { await model.load() } }
            }
        } else if model.isReading {
            ProgressView()
                .accessibilityLabel("불러오는 중")
        } else if let results = model.results {
            if results.isEmpty {
                Text("찾은 것이 없어요")
                    .font(.marune(.body))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            } else {
                list(results)
            }
        } else {
            Color.clear
        }
    }

    private func list(_ results: ScheduleSearchResults) -> some View {
        List {
            if !results.upcoming.isEmpty {
                Section {
                    ForEach(results.upcoming) { row($0) }
                } header: {
                    if !results.past.isEmpty { sectionHeader("다가오는 일정") }
                }
                .maruneListRowSurface()
            }
            if !results.past.isEmpty {
                Section {
                    ForEach(results.past) { row($0) }
                } header: {
                    sectionHeader("지난 일정")
                }
                .maruneListRowSurface()
            }
        }
        .maruneListCanvas()
        // The field's own margin is enough above the first card.
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.marune(.subheadline))
            .foregroundStyle(MaruneVisualFoundation.secondary)
            .textCase(nil)
    }

    /// The icon of 일's rows, which is the kind's in the 카테고리's color, the title, when it is, and the
    /// calendar's mark of its record.
    private func row(_ item: ScheduleCalendarBlockPresentation) -> some View {
        let entry = MaruneTodayFlowEntry(kind: .block(item))
        let when = [
            ScheduleSearchText.date(item, now: now(), calendar: calendar),
            ScheduleSearchText.time(item, calendar: calendar),
        ]
        return Button {
            fieldIsFocused = false
            selectedBlock = item
        } label: {
            HStack(spacing: 12) {
                Image(systemName: entry.symbol)
                    // The circle keeps its size at every text size, and so does what is in it.
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(entry.iconColors.glyph)
                    .frame(width: 36, height: 36)
                    .background(entry.iconColors.fill, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.marune(.headline))
                        .foregroundStyle(MaruneVisualFoundation.text)
                    Text(when.compactMap(\.self).joined(separator: " "))
                        .font(.marune(.subheadline).monospacedDigit())
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if item.executionStatus != .none {
                    Image(systemName: item.executionStatus.systemImage)
                        .font(.marune(.title3))
                        .foregroundStyle(markColor(item.executionStatus))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ScheduleSearchText.accessibilityLabel(item, now: now(), calendar: calendar))
        .accessibilityHint("두 번 탭하면 일정 상세가 열려요")
        .accessibilityIdentifier("scheduleSearch.result.\(item.id.uuidString.lowercased())")
    }

    private func markColor(_ status: ScheduleCalendarExecutionStatus) -> Color {
        switch status {
        case .completed: MaruneVisualFoundation.success
        case .partial: MaruneVisualFoundation.amber
        case .notDone: MaruneVisualFoundation.notDone
        case .inProgress: MaruneVisualFoundation.lavender
        case .none: MaruneVisualFoundation.secondary
        }
    }
}
