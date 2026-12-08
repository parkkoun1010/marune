import SwiftUI

struct ReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var coordinator: ReviewCoordinator
    private let onExecutionCorrection: @MainActor () -> Void

    init(
        dataSource: ReviewCommandDataSource,
        calendar: Calendar,
        now: @escaping @Sendable () -> Date,
        onExecutionCorrection: @escaping @MainActor () -> Void
    ) {
        _coordinator = State(initialValue: ReviewCoordinator(
            dataSource: dataSource,
            calendar: calendar,
            now: now
        ))
        self.onExecutionCorrection = onExecutionCorrection
    }

    var body: some View {
        Group {
            if let presentation = coordinator.presentation {
                content(presentation)
            } else {
                stateContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { MaruneBackground() }
        .navigationTitle("돌아보기")
        .navigationBarTitleDisplayMode(.inline)
        .task { coordinator.start() }
        .onDisappear { coordinator.cancel() }
    }

    private var stateContent: some View {
        Group {
            switch coordinator.state {
            case .loading:
                ProgressView("기록을 정리하는 중…")
            case .stale:
                ContentUnavailableView {
                    Label("기록이 바뀌었어요", systemImage: "arrow.triangle.2.circlepath")
                } actions: {
                    Button("새로 불러오기") { coordinator.refresh() }
                }
                .accessibilityIdentifier("review-calibration-stale")
            case .failed:
                ContentUnavailableView {
                    Label("돌아보기를 불러오지 못했어요", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("다시 시도") { coordinator.refresh() }
                }
            case .content, .applyingCalibration:
                EmptyView()
            }
        }
    }

    private func content(_ presentation: ReviewPresentation) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 8) {
                    periodButton(
                        "지난주",
                        selection: .lastCompletedWeek,
                        identifier: "review-period-last-week"
                    )
                    periodButton(
                        "이번 주 현재까지",
                        selection: .currentWeekToDate,
                        identifier: "review-period-current-week"
                    )
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(presentation.title).font(.marune(.title2, weight: .bold))
                    Text(presentation.period).foregroundStyle(.secondary)
                }

                section("계획과 실행", icon: "list.bullet.rectangle") {
                    if presentation.commitments.isEmpty {
                        Text("이 기간에 계획한 항목이 없어요.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(presentation.commitments) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.title).font(.marune(.headline))
                            Text(item.target).font(.marune(.callout)).foregroundStyle(.secondary)
                            ForEach(item.coverage, id: \.self) { Text($0) }
                            Text(item.status).font(.marune(.caption)).foregroundStyle(.secondary)
                            if item.hasUnknown {
                                Label(ReviewRecordKind.unknown.label, systemImage: "questionmark.circle")
                                    .accessibilityIdentifier("review-unknown-outcome")
                            }
                            if item.hasConflict {
                                Label(ReviewRecordKind.conflicting.label, systemImage: "exclamationmark.bubble")
                                    .accessibilityIdentifier("review-conflicting-evidence")
                            }
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("review-commitment-summary")
                    }
                }

                section("일정별 기록", icon: "clock.badge.checkmark") {
                    ForEach(presentation.executionFacts) { fact in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(fact.title).font(.marune(.headline))
                            Text(fact.interval).foregroundStyle(.secondary)
                            Label(fact.outcome, systemImage: outcomeIcon(fact.kind))
                            if let actual = fact.actual { Text(actual) }
                            if let deviation = fact.deviation {
                                Text(deviation).font(.marune(.caption)).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                        .accessibilityIdentifier(executionIdentifier(fact.kind))
                    }
                    if presentation.unlinkedCount > 0 {
                        Label("항목에 안 묶인 기록 \(presentation.unlinkedCount)건", systemImage: "link.badge.plus")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("review-unlinked-execution")
                    }
                    if presentation.commitments.contains(where: { $0.hasUnknown || $0.hasConflict }) {
                        Button("실행 기록 확인") {
                            onExecutionCorrection()
                            dismiss()
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("review-execution-correction")
                    }
                }

                if !presentation.calibrations.isEmpty {
                    section("예상 시간 고치기", icon: "timer") {
                        ForEach(presentation.calibrations) { calibration in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(calibration.title).font(.marune(.headline))
                                Text(calibration.current)
                                Text(calibration.samples).foregroundStyle(.secondary)
                                Text(calibration.proposed).font(.marune(.headline))
                                if let suggestion = calibration.suggestion,
                                   let actionTitle = calibration.actionTitle {
                                    Button(actionTitle) {
                                        coordinator.apply(suggestion)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(coordinator.isApplying)
                                    .accessibilityIdentifier("review-calibration-apply")
                                }
                            }
                            .padding(.vertical, 4)
                            .accessibilityElement(children: .contain)
                            .accessibilityIdentifier(
                                calibration.suggestion == nil
                                    ? "review-calibration-fact"
                                    : "review-calibration-suggestion"
                            )
                        }
                    }
                }
            }
            .padding()
            .padding(.bottom, 30)
        }
    }

    private func section<Content: View>(
        _ title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.marune(.title3, weight: .bold))
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MaruneVisualFoundation.surface.opacity(0.92), in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).stroke(MaruneVisualFoundation.border.opacity(0.75))
        }
    }

    private func periodButton(
        _ title: String,
        selection: ReviewPeriodSelection,
        identifier: String
    ) -> some View {
        Button(title) { coordinator.select(selection) }
            .buttonStyle(.borderedProminent)
            .tint(coordinator.selection == selection ? .accentColor : .secondary)
            .disabled(coordinator.isApplying)
            .accessibilityAddTraits(coordinator.selection == selection ? .isSelected : [])
            .accessibilityIdentifier(identifier)
    }

    private func outcomeIcon(_ kind: ReviewRecordKind) -> String {
        switch kind {
        case .completed: "checkmark.circle"
        case .partial: "circle.lefthalf.filled"
        case .notDone: "xmark.circle"
        case .ongoing: "timer"
        case .unknown, .conflicting: "questionmark.circle"
        }
    }

    private func executionIdentifier(_ kind: ReviewRecordKind) -> String {
        switch kind {
        case .completed: "review-execution-completed"
        case .partial: "review-execution-partial"
        case .notDone: "review-execution-not-done"
        case .ongoing: "review-execution-ongoing"
        case .conflicting: "review-execution-conflicting"
        case .unknown: "review-execution-unknown"
        }
    }
}
