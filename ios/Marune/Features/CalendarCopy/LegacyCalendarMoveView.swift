import SwiftUI

/// Where the move of earlier imports opens (DECISIONS 2026-12-01, rule 5): at launch while any exist,
/// and from 관리's row then. A class, because the core keeps the closure that builds 관리 from its
/// first render, and state read through that closure stays as it was then.
@MainActor
@Observable
final class LegacyCalendarMoveGate {
    /// Whether any earlier import exists, as last read.
    var exists = false
    var isPresented = false
    /// Whether launch has read the store yet.
    var checked = false
    /// Set when a move is saved, until its screen closes.
    var moved = false
    /// Counts the moves: every screen shows the blocks a move changes, so each is built again.
    var revision = 0
}

/// The move of earlier imports (DECISIONS 2026-12-01, rule 5): each calendar they came from with its
/// counts and a 카테고리 to pick, then one move into Marune's 일정 and 메모.
struct LegacyCalendarMoveView: View {
    let store: ScheduleStoreActor
    let timeZone: TimeZone
    let now: @Sendable () -> Date
    /// Called once the move is saved, so the screens behind it read again.
    let onMoved: @MainActor () -> Void

    private enum Phase {
        case loading
        case ready(LegacyCalendarCopies)
        case moved(LegacyCalendarCopyMoveReceipt)
        case failed
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @State private var phase: Phase = .loading
    @State private var areas: [LifeAreaListEntry] = []
    @State private var choices: [String: UUID] = [:]
    @State private var isMoving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("가져온 일정 옮기기")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("닫기") { dismiss() }
                            .disabled(isMoving)
                            .accessibilityIdentifier("legacyCalendarMove.close")
                    }
                }
        }
        .interactiveDismissDisabled(isMoving)
        .task { await load() }
        .alert(
            "문제가 생겼어요",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("확인", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { MaruneBackground() }
        case .ready(let copies) where copies.isEmpty:
            message("옮길 일정이 없어요", systemImage: "checkmark.circle")
        case .ready(let copies):
            list(copies)
        case .moved(let receipt):
            message("옮겼어요", systemImage: "checkmark.circle.fill", detail: summary(receipt))
                .accessibilityIdentifier("legacyCalendarMove.done")
        case .failed:
            VStack(spacing: 16) {
                Text("가져온 일정을 읽지 못했어요.")
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                Button("다시 시도") { Task { await load() } }
                    .buttonStyle(MaruneSecondaryButtonStyle())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { MaruneBackground() }
        }
    }

    private func list(_ copies: LegacyCalendarCopies) -> some View {
        List {
            Section {
                ForEach(Array(copies.groups.enumerated()), id: \.element.id) { index, group in
                    row(group, index: index)
                }
            } header: {
                Text("캘린더마다 카테고리를 골라 주세요.")
                    .font(.marune(.subheadline))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                    .textCase(nil)
            }
            .maruneListRowSurface()
        }
        .maruneListCanvas()
        .safeAreaInset(edge: .bottom) {
            Button(isMoving ? "옮기는 중…" : "옮기기") { move(copies) }
                .buttonStyle(MarunePrimaryButtonStyle())
                .disabled(isMoving || !copies.groups.allSatisfy { choice(for: $0) != nil })
                .padding(.horizontal)
                .padding(.bottom, 8)
                .accessibilityIdentifier("legacyCalendarMove.move")
        }
        .accessibilityIdentifier("legacyCalendarMove.screen")
    }

    private func row(_ group: LegacyCalendarCopies.Group, index: Int) -> some View {
        let name = group.calendarTitle ?? "이름 없는 캘린더"
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                    .font(.marune(.body, weight: .semibold))
                Text(counts(timed: group.timedCount, allDay: group.allDayCount))
                    .font(.marune(.subheadline))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
            Spacer(minLength: 8)
            categoryMenu(for: group, name: name, index: index)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("legacyCalendarMove.group.\(index)")
    }

    /// The active 카테고리 each with its tile, as the block detail's menu lists them.
    private func categoryMenu(for group: LegacyCalendarCopies.Group, name: String, index: Int) -> some View {
        let chosen = choice(for: group)
        return Menu {
            Picker("카테고리", selection: Binding<UUID?>(
                get: { choices[group.id] },
                set: { choices[group.id] = $0 }
            )) {
                ForEach(areas) { area in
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
        .disabled(isMoving)
        .accessibilityLabel("\(name) 카테고리")
        .accessibilityValue(chosen?.name ?? "")
        .accessibilityIdentifier("legacyCalendarMove.group.\(index).category")
    }

    private func message(_ title: String, systemImage: String, detail: String? = nil) -> some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 44))
                .foregroundStyle(MaruneVisualFoundation.success)
                .accessibilityHidden(true)
            Text(title)
                .font(.marune(.title3, weight: .semibold))
            if let detail {
                Text(detail)
                    .font(.marune(.callout))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { MaruneBackground() }
        .accessibilityElement(children: .combine)
    }

    /// A pick that is still an active 카테고리.
    private func choice(for group: LegacyCalendarCopies.Group) -> LifeAreaListEntry? {
        choices[group.id].flatMap { id in areas.first { $0.id == id } }
    }

    private func counts(timed: Int, allDay: Int) -> String {
        [timed > 0 ? "일정 \(timed)개" : nil, allDay > 0 ? "메모 \(allDay)개" : nil]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    private func summary(_ receipt: LegacyCalendarCopyMoveReceipt) -> String? {
        let text = counts(timed: receipt.scheduleEntries, allDay: receipt.memos)
        return text.isEmpty ? nil : text
    }

    private func load() async {
        do {
            let copies = try await store.fetchLegacyCalendarCopies()
            areas = try await store.fetchLifeAreaList().filter { !$0.isArchived }
            phase = .ready(copies)
        } catch {
            phase = .failed
        }
    }

    private func move(_ copies: LegacyCalendarCopies) {
        isMoving = true
        let categories = choices
        Task { @MainActor in
            defer { isMoving = false }
            do {
                let receipt = try await store.convertLegacyCalendarCopies(
                    categories: categories,
                    expected: copies,
                    timeZone: timeZone,
                    at: now()
                )
                phase = .moved(receipt)
                onMoved()
            } catch LegacyCalendarCopyMoveError.changedSinceRead {
                errorMessage = "그사이 일정이 바뀌었어요. 다시 확인해 주세요."
                await load()
            } catch LegacyCalendarCopyMoveError.timerRunning {
                errorMessage = "타이머가 켜져 있는 일정이 있어요. 타이머를 끝낸 뒤 옮겨 주세요."
            } catch {
                errorMessage = "옮기지 못했어요. 다시 시도해 주세요."
            }
        }
    }
}
