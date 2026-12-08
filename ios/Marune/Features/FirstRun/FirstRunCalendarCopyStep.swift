import SwiftUI

/// The copy of the calendars First Run read, after the life structure (DECISIONS 2026-12-01, rules 2
/// and 3; slice 7 of `docs/APPLE_COPY_ONCE_PLAN.md`): 관리's import for the calendars First Run chose,
/// with a 카테고리 for each, the range, the summary, then the copy, drawn as First Run's steps are. The
/// 보호 일정 First Run saved are stored by now, so the summary leaves out the events they were made
/// from. 나중에 할게요 leaves the copy to 관리 › Apple 캘린더에서 가져오기.
struct FirstRunCalendarCopyStep: View {
    let viewModel: CalendarCopyImportViewModel
    let onFinish: () -> Void

    var body: some View {
        content
            .task { await viewModel.start() }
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
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        case .access(let status):
            // First Run read these calendars a moment ago, so access was taken back since.
            if status == .notDetermined {
                unavailable(CalendarConnectionErrorPresentation.statusMessage(for: status), actionTitle: "접근 허용") {
                    Task { await viewModel.requestAccess() }
                }
            } else {
                unavailable(CalendarConnectionErrorPresentation.statusMessage(for: status), actionTitle: "다시 확인") {
                    Task { await viewModel.load() }
                }
            }
        case .failed:
            unavailable("캘린더를 읽지 못했어요.", actionTitle: "다시 시도") {
                Task { await viewModel.load() }
            }
        case .choosing:
            if let summary = viewModel.summary {
                summaryView(summary)
            } else {
                choices
            }
        case .finished(let result):
            finished(result)
        }
    }

    private var choices: some View {
        VStack(spacing: 14) {
            MaruneSurface {
                VStack(alignment: .leading, spacing: 12) {
                    if viewModel.calendars.isEmpty {
                        Text("캘린더가 없어요")
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                    }
                    ForEach(viewModel.calendars, id: \.calendarIdentifier) { calendar in
                        CalendarCopyCalendarRow(viewModel: viewModel, calendar: calendar)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            MaruneSurface {
                VStack(alignment: .leading, spacing: 10) {
                    Text("가져올 기간")
                        .font(.marune(.subheadline, weight: .semibold))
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
                }
            }
            .disabled(viewModel.isBusy)
            primary(viewModel.isReading ? "읽는 중…" : "다음") {
                Task { await viewModel.readSummary() }
            }
            .disabled(!viewModel.canContinue)
            .accessibilityIdentifier("calendarCopy.continue")
            secondary("나중에 할게요", action: onFinish)
                .disabled(viewModel.isBusy)
                .accessibilityIdentifier("firstRun.calendarCopy.skip")
        }
    }

    /// What 가져오기 writes and what it leaves out, by reason, as 관리's summary counts them.
    private func summaryView(_ summary: CalendarCopyImportSummary) -> some View {
        VStack(spacing: 14) {
            MaruneSurface {
                VStack(alignment: .leading, spacing: 10) {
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
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            let skips = summary.skipRows
            if !skips.isEmpty {
                MaruneSurface {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("가져오지 않는 일정")
                            .font(.marune(.subheadline, weight: .semibold))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                        ForEach(skips) { row in
                            LabeledContent(row.label, value: "\(row.count)개")
                        }
                    }
                }
            }
            if summary.copies == 0 {
                primary("다음", action: onFinish)
                    .accessibilityIdentifier("firstRun.calendarCopy.next")
            } else {
                primary(viewModel.isImporting ? "가져오는 중…" : "가져오기") {
                    Task { await viewModel.importSummarized() }
                }
                .disabled(!viewModel.canImport)
                .accessibilityIdentifier("calendarCopy.import")
            }
            secondary("다시 고르기") { viewModel.closeSummary() }
                .disabled(viewModel.isImporting)
                .accessibilityIdentifier("firstRun.calendarCopy.back")
        }
    }

    private func finished(_ result: CalendarCopyImportResult) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 42))
                .foregroundStyle(MaruneVisualFoundation.success)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(result.title)
                    .font(.marune(.title3, weight: .semibold))
                Text(result.detail)
                    .font(.marune(.callout))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("calendarCopy.done")
            primary("다음", action: onFinish)
                .accessibilityIdentifier("firstRun.calendarCopy.next")
        }
        .padding(.top, 8)
    }

    private func unavailable(
        _ message: String,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 14) {
            MaruneSurface {
                Text(message)
                    .font(.marune(.callout))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            primary(actionTitle, action: action)
                .disabled(viewModel.isBusy)
            secondary("나중에 할게요", action: onFinish)
                .disabled(viewModel.isBusy)
                .accessibilityIdentifier("firstRun.calendarCopy.skip")
        }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(MarunePrimaryButtonStyle())
    }

    private func secondary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.marune(.subheadline, weight: .semibold))
            .foregroundStyle(MaruneVisualFoundation.lavender)
            .padding(.vertical, 10)
    }
}
