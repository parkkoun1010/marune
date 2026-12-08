import SwiftUI

struct PlanningTrustLedgerView: View {
    @State private var viewModel: PlanningTrustLedgerViewModel

    init(store: ScheduleStoreActor) {
        _viewModel = State(initialValue: PlanningTrustLedgerViewModel(store: store))
    }

    var body: some View {
        Group {
            if viewModel.events.isEmpty, viewModel.isLoading {
                ProgressView("변경 기록 불러오는 중")
            } else if viewModel.events.isEmpty, viewModel.loadFailed {
                ContentUnavailableView {
                    Label("변경 기록을 불러오지 못했어요", systemImage: "exclamationmark.triangle")
                } actions: {
                    Button("다시 시도") { Task { await viewModel.loadMore() } }
                }
            } else if viewModel.events.isEmpty {
                ContentUnavailableView {
                    Label("아직 변경 기록이 없어요", systemImage: "clock.arrow.circlepath")
                } description: {
                    Text("적용한 계획 변경이 이 기기에 기록돼요.")
                }
                .accessibilityIdentifier("trust-ledger-empty")
            } else {
                List {
                    ForEach(viewModel.events) { event in
                        NavigationLink {
                            PlanningTrustEventDetailView(event: event)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(event.title).font(.marune(.headline))
                                Text(event.summary).font(.marune(.subheadline)).foregroundStyle(.secondary)
                                Text(event.occurredAt, format: .dateTime.year().month().day().hour().minute())
                                    .font(.marune(.caption))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                        .accessibilityLabel("\(event.title), \(event.summary)")
                        .accessibilityIdentifier(
                            event.isCorrupt
                                ? "trust-ledger-corrupt-event"
                                : "trust-ledger-event"
                        )
                    }
                    .maruneListRowSurface()
                    if viewModel.hasMore {
                        Button("이전 기록 더 보기") {
                            Task { await viewModel.loadMore() }
                        }
                        .disabled(viewModel.isLoading)
                        .accessibilityIdentifier("trust-ledger-load-more")
                        .maruneListRowSurface()
                    }
                }
                .maruneListCanvas()
                .accessibilityIdentifier("trust-ledger-list")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { MaruneBackground() }
        .navigationTitle("변경 기록")
        .navigationBarTitleDisplayMode(.inline)
        .maruneAddToolbar()
        .task { await viewModel.loadInitial() }
    }
}

private struct PlanningTrustEventDetailView: View {
    let event: PlanningTrustEventPresentation

    var body: some View {
        List {
            Section("변경") {
                LabeledContent("종류", value: event.title)
                LabeledContent("시각") {
                    Text(event.occurredAt, format: .dateTime.year().month().day().hour().minute())
                }
                Text(event.summary)
            }
            .maruneListRowSurface()
            if !event.details.isEmpty {
                Section("내용") {
                    ForEach(Array(event.details.enumerated()), id: \.offset) { _, detail in
                        Text(detail)
                    }
                }
                .maruneListRowSurface()
            }
        }
        .maruneListCanvas()
        .navigationTitle("변경 상세")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("trust-ledger-event-detail")
    }
}
