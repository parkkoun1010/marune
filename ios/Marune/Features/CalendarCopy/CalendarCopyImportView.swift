import SwiftUI
import UIKit

/// 관리 › Apple 캘린더에서 가져오기 (DECISIONS 2026-12-01, rules 2 to 4): access, the calendars with
/// a 카테고리 each and the range, then 다음 to the summary and 가져오기. Drawn as the move of earlier
/// imports is (`LegacyCalendarMoveView`).
struct CalendarCopyImportView: View {
    @State private var viewModel: CalendarCopyImportViewModel
    @Environment(\.openURL) private var openURL
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight

    init(viewModel: CalendarCopyImportViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { MaruneBackground() }
            .navigationTitle("Apple 캘린더에서 가져오기")
            .navigationBarTitleDisplayMode(.inline)
            .maruneAddToolbar()
            .navigationDestination(isPresented: Binding(
                get: { viewModel.summary != nil },
                set: { if !$0 { viewModel.closeSummary() } }
            )) {
                CalendarCopySummaryView(viewModel: viewModel)
            }
            .task { await viewModel.start() }
            // While the summary shows, it shows the alert.
            .alert(
                "문제가 생겼어요",
                isPresented: Binding(
                    get: { viewModel.alert != nil && viewModel.summary == nil },
                    set: { if !$0 { viewModel.clearAlert() } }
                )
            ) {
                Button("확인", role: .cancel) { viewModel.clearAlert() }
            } message: {
                Text(viewModel.alert?.message ?? "")
            }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .loading:
            ProgressView()
        case .access(let status):
            access(status)
        case .failed:
            VStack(spacing: 16) {
                Text("캘린더를 읽지 못했어요.")
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                Button("다시 시도") { Task { await viewModel.load() } }
                    .buttonStyle(MaruneSecondaryButtonStyle())
            }
        case .choosing:
            choices
        case .finished(let result):
            VStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(MaruneVisualFoundation.success)
                    .accessibilityHidden(true)
                Text(result.title)
                    .font(.marune(.title3, weight: .semibold))
                Text(result.detail)
                    .font(.marune(.callout))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("calendarCopy.done")
        }
    }

    /// Calendar access: only the button asks.
    @ViewBuilder
    private func access(_ status: CalendarEventAuthorizationStatus) -> some View {
        switch status {
        case .notDetermined, .fullAccess:
            accessView("Apple 캘린더", systemImage: "calendar.badge.plus", status: .notDetermined, actionTitle: "접근 허용") {
                Task { await viewModel.requestAccess() }
            }
        case .denied, .writeOnly:
            accessView("전체 접근이 필요해요", systemImage: "calendar.badge.exclamationmark", status: status, actionTitle: "설정 열기") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        case .restricted:
            accessView("캘린더 접근이 제한돼 있어요", systemImage: "lock.trianglebadge.exclamationmark", status: status)
        case .unknown:
            accessView("접근 상태를 알 수 없어요", systemImage: "questionmark.circle", status: status, actionTitle: "다시 확인") {
                Task { await viewModel.load() }
            }
        }
    }

    private func accessView(
        _ title: String,
        systemImage: String,
        status: CalendarEventAuthorizationStatus,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
                .font(.marune(.title2, weight: .semibold))
        } description: {
            Text(CalendarConnectionErrorPresentation.statusMessage(for: status))
        } actions: {
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .padding(.horizontal, 24)
                }
                .buttonStyle(MarunePrimaryButtonStyle())
                .disabled(viewModel.isBusy)
                .accessibilityIdentifier("calendarCopy.permissionAction")
            }
        }
        .padding()
    }

    private var choices: some View {
        List {
            Section {
                if viewModel.calendars.isEmpty {
                    Text("캘린더가 없어요")
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
                ForEach(viewModel.calendars, id: \.calendarIdentifier) { calendar in
                    CalendarCopyCalendarRow(viewModel: viewModel, calendar: calendar)
                }
            } header: {
                header("가져올 캘린더와 카테고리를 골라 주세요.")
            }
            .maruneListRowSurface()

            Section {
                DatePicker(
                    "시작일",
                    selection: Binding(
                        get: { viewModel.range.inclusiveStartDate },
                        set: { viewModel.setRangeStart($0) }
                    ),
                    displayedComponents: .date
                )
                .accessibilityIdentifier("calendarCopy.rangeStart")
                DatePicker(
                    "종료일",
                    selection: Binding(
                        get: { viewModel.range.inclusiveEndDate },
                        set: { viewModel.setRangeEnd($0) }
                    ),
                    in: viewModel.range.inclusiveStartDate ... viewModel.latestRangeEnd,
                    displayedComponents: .date
                )
                .accessibilityIdentifier("calendarCopy.rangeEnd")
            } header: {
                header("가져올 기간")
            }
            .disabled(viewModel.isBusy)
            .maruneListRowSurface()
        }
        .maruneListCanvas()
        .safeAreaInset(edge: .bottom) {
            Button(viewModel.isReading ? "읽는 중…" : "다음") {
                Task { await viewModel.readSummary() }
            }
            .buttonStyle(MarunePrimaryButtonStyle())
            .disabled(!viewModel.canContinue)
            .padding(.horizontal)
            .padding(.bottom, 8)
            // Inside the tabs the bottom bar covers the bottom of the screen; the button sits above it.
            .padding(.bottom, bottomChromeHeight)
            .accessibilityIdentifier("calendarCopy.continue")
        }
        .accessibilityIdentifier("calendarCopy.list")
    }

    private func header(_ text: String) -> some View {
        Text(text)
            .font(.marune(.subheadline))
            .foregroundStyle(MaruneVisualFoundation.secondary)
            .textCase(nil)
    }
}

/// The calendar's row, and once it is chosen, its 카테고리 at the trailing edge: in 관리's import and in
/// First Run's copy step.
struct CalendarCopyCalendarRow: View {
    let viewModel: CalendarCopyImportViewModel
    let calendar: CalendarDescriptor
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let isSelected = viewModel.selectedCalendarIdentifiers.contains(calendar.calendarIdentifier)
        HStack(spacing: 12) {
            CalendarSelectionRow(
                calendar: calendar,
                isSelected: isSelected,
                isDisabled: viewModel.isBusy,
                onToggle: { viewModel.toggleCalendar(calendar) }
            )
            if isSelected {
                categoryMenu
            }
        }
    }

    /// The active 카테고리 each with its tile, as the move of earlier imports lists them.
    private var categoryMenu: some View {
        let id = calendar.calendarIdentifier
        let chosen = viewModel.category(for: id)
        return Menu {
            Picker("카테고리", selection: Binding<UUID?>(
                get: { viewModel.categoryChoices[id] },
                set: { viewModel.setCategory($0, for: id) }
            )) {
                ForEach(viewModel.lifeAreas) { area in
                    Label {
                        Text(area.name)
                    } icon: {
                        LifeAreaIconTile.menuImage(
                            symbolName: area.symbolName,
                            color: area.color,
                            scale: displayScale
                        )
                    }
                    .tag(Optional(area.id))
                }
            }
        } label: {
            HStack(spacing: 6) {
                if let chosen {
                    LifeAreaIconTile(symbolName: chosen.symbolName ?? "circle", color: chosen.color, size: 20)
                        .accessibilityHidden(true)
                    Text(chosen.name)
                        .foregroundStyle(MaruneVisualFoundation.text)
                        .lineLimit(1)
                } else {
                    Text("카테고리 선택")
                        .foregroundStyle(MaruneVisualFoundation.amber)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
            .font(.marune(.callout))
        }
        .disabled(viewModel.isBusy)
        .accessibilityLabel("\(calendar.title) 카테고리")
        .accessibilityValue(chosen?.name ?? "")
        .accessibilityIdentifier("calendarCopy.calendar.\(id).category")
    }
}

/// What 가져오기 writes, and what it leaves out by reason, before anything is written.
private struct CalendarCopySummaryView: View {
    let viewModel: CalendarCopyImportViewModel
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight

    var body: some View {
        List {
            if let summary = viewModel.summary {
                Section {
                    if summary.copies == 0 {
                        Text("새로 가져올 일정이 없어요")
                    }
                    if summary.scheduleEntries > 0 {
                        LabeledContent("일정", value: "\(summary.scheduleEntries)개")
                    }
                    if summary.memos > 0 {
                        LabeledContent("메모", value: "\(summary.memos)개")
                    }
                }
                .maruneListRowSurface()

                let skips = summary.skipRows
                if !skips.isEmpty {
                    Section {
                        ForEach(skips) { row in
                            LabeledContent(row.label, value: "\(row.count)개")
                        }
                    } header: {
                        Text("가져오지 않는 일정")
                            .font(.marune(.subheadline))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                            .textCase(nil)
                    }
                    .maruneListRowSurface()
                }
            }
        }
        .maruneListCanvas()
        .navigationTitle("가져올 일정")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(viewModel.isImporting)
        .safeAreaInset(edge: .bottom) {
            Button(viewModel.isImporting ? "가져오는 중…" : "가져오기") {
                Task { await viewModel.importSummarized() }
            }
            .buttonStyle(MarunePrimaryButtonStyle())
            .disabled(!viewModel.canImport)
            .padding(.horizontal)
            .padding(.bottom, 8)
            .padding(.bottom, bottomChromeHeight)
            .accessibilityIdentifier("calendarCopy.import")
        }
        .alert(
            "문제가 생겼어요",
            isPresented: Binding(
                get: { viewModel.alert != nil },
                set: { if !$0 { viewModel.clearAlert() } }
            )
        ) {
            Button("확인", role: .cancel) { viewModel.clearAlert() }
        } message: {
            Text(viewModel.alert?.message ?? "")
        }
        .accessibilityIdentifier("calendarCopy.summary")
    }
}
