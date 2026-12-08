import SwiftUI

/// A slot of the usual week as its sheet edits it. The fields of every kind stay while another kind is
/// picked, and `shape` reads only the picked kind's.
struct UsualWeekSlotDraft: Identifiable, Equatable {
    enum What: Hashable {
        case item(UsualWeekTarget)
        case free
        case buffer
    }

    let id: UUID
    let original: UsualWeekSlot?
    var what: What?
    /// Calendar weekdays, Sunday 1 to Saturday 7.
    var weekdays: Set<Int>
    var startMinute: Int
    var lengthMinutes: Int
    var shortenable = false
    var travelBeforeMinutes = 0
    var travelAfterMinutes = 0
    /// 꼭 쉬는 시간 전부, or 없음; part of a slot is not offered yet.
    var keepsFreeTime = false
    /// A routine's or project's 할 수 있는 시간 to save, and the one it has.
    var availability: UsualWeekAvailability?
    private(set) var storedAvailability: UsualWeekAvailability?

    /// A new slot on `weekday` from `startMinute`, pointing to nothing yet.
    init(weekday: Int, startMinute: Int, lengthMinutes: Int) {
        id = UUID()
        original = nil
        weekdays = [weekday]
        self.startMinute = startMinute
        self.lengthMinutes = lengthMinutes
    }

    init(_ slot: UsualWeekSlot, choices: UsualWeekChoices) {
        id = slot.id
        original = slot
        weekdays = Set((1 ... 7).filter { slot.shape.weekdays.contains(calendarWeekday: $0) })
        startMinute = slot.shape.startMinute
        lengthMinutes = slot.shape.lengthMinutes
        switch slot.shape.kind {
        case .item(let target, let shortenable, let before, let after):
            (self.shortenable, travelBeforeMinutes, travelAfterMinutes) = (shortenable, before, after)
            select(.item(target), choices: choices)
        case .free(let protectedMinutes):
            what = .free
            keepsFreeTime = protectedMinutes > 0
        case .buffer:
            what = .buffer
        }
    }

    mutating func select(_ what: What, choices: UsualWeekChoices) {
        self.what = what
        storedAvailability = if case .item(let target) = what { choices.item(target)?.availability } else { nil }
        availability = storedAvailability
    }

    var shape: UsualWeekSlotShape? {
        let mask = weekdays.reduce(0) { $0 | 1 << ($1 - 1) }
        guard let what, let days = try? RecurringWeekdaySet(bitmask: mask), lengthMinutes > 0 else { return nil }
        let kind: UsualWeekSlotShape.Kind = switch what {
        case .item(let target):
            .item(target, shortenable: shortenable, travelBeforeMinutes: travelBeforeMinutes, travelAfterMinutes: travelAfterMinutes)
        case .free: .free(protectedMinutes: keepsFreeTime ? lengthMinutes : 0)
        case .buffer: .buffer
        }
        return UsualWeekSlotShape(kind: kind, weekdays: days, startMinute: startMinute, lengthMinutes: lengthMinutes)
    }

    /// The routine or project whose 할 수 있는 시간 the sheet sets; a task uses its project's.
    var availabilityOwner: UsualWeekAvailabilityOwner? {
        switch what {
        case .item(.routine(let id)): .routine(id)
        case .item(.project(let id)): .project(id)
        default: nil
        }
    }

    var changesSlot: Bool { shape != nil && shape != original?.shape }

    var changesAvailability: Bool { availabilityOwner != nil && availability != storedAvailability }

    var endsAfterMidnight: Bool { startMinute + lengthMinutes > 1_440 }

    var canSave: Bool { shape != nil && !endsAfterMidnight && (changesSlot || changesAvailability) }
}

/// One slot's sheet: what it points to, its days, start, and length, then what its kind takes (고정 or
/// 줄여도 됨 and travel for an item, 꼭 쉬는 시간 for 자유), the item's 할 수 있는 시간, and 지우기. A
/// change of the slot asks 이번 주부터 or 다음 주부터.
struct UsualWeekSlotSheet: View {
    let model: UsualWeekEditorModel
    @State private var draft: UsualWeekSlotDraft
    @State private var showsTravel: Bool
    @State private var asksWhen = false
    @State private var asksDelete = false
    @State private var isWorking = false
    @State private var errorMessage: String?
    @Environment(\.dismiss) private var dismiss

    init(draft: UsualWeekSlotDraft, model: UsualWeekEditorModel) {
        self.model = model
        _draft = State(initialValue: draft)
        _showsTravel = State(initialValue: draft.travelBeforeMinutes > 0 || draft.travelAfterMinutes > 0)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    whatRow
                    MaruneSurface {
                        VStack(alignment: .leading, spacing: 12) {
                            FirstRunWeekdayChips(selection: $draft.weekdays)
                            HStack(spacing: 10) {
                                QuarterHourClockPicker(
                                    title: "시작", minute: $draft.startMinute, identifier: "usualWeek.sheet.start"
                                )
                                QuarterHourDurationPicker(
                                    title: "길이", minutes: $draft.lengthMinutes, allowsZero: false, maximumHours: 12,
                                    identifier: "usualWeek.sheet.length"
                                )
                            }
                        }
                    }
                    if case .item = draft.what { itemSection }
                    if draft.what == .free { freeSection }
                    if draft.availabilityOwner != nil { availabilitySection }
                    if let message = errorMessage ?? (draft.endsAfterMidnight ? "자정을 넘길 수 없어요." : nil) {
                        Label(message, systemImage: "exclamationmark.circle.fill")
                            .font(.marune(.caption, weight: .semibold))
                            .foregroundStyle(MaruneVisualFoundation.danger)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("usualWeek.sheet.error")
                    }
                    Button(isWorking ? "저장하는 중…" : "저장") { requestSave() }
                        .buttonStyle(MarunePrimaryButtonStyle())
                        .disabled(!draft.canSave || isWorking)
                        .accessibilityIdentifier("usualWeek.sheet.save")
                        .confirmationDialog("언제부터 바꿀까요?", isPresented: $asksWhen, titleVisibility: .visible) {
                            Button("이번 주부터") { perform { try await model.save(draft, from: .thisWeek) } }
                            if model.isInForceNextWeek(draft.original) {
                                Button("다음 주부터") { perform { try await model.save(draft, from: .nextWeek) } }
                            }
                            Button("취소", role: .cancel) {}
                        }
                    if let original = draft.original {
                        Button("칸 지우기", role: .destructive) { asksDelete = true }
                            .font(.marune(.subheadline, weight: .semibold))
                            .foregroundStyle(MaruneVisualFoundation.danger)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .buttonStyle(.plain)
                            .disabled(isWorking)
                            .accessibilityIdentifier("usualWeek.sheet.delete")
                            .confirmationDialog("이 칸을 지울까요?", isPresented: $asksDelete, titleVisibility: .visible) {
                                Button("이번 주부터 지우기", role: .destructive) {
                                    perform { try await model.delete(original, from: .thisWeek) }
                                }
                                if model.isInForceNextWeek(original) {
                                    Button("다음 주부터 지우기", role: .destructive) {
                                        perform { try await model.delete(original, from: .nextWeek) }
                                    }
                                }
                                Button("취소", role: .cancel) {}
                            }
                    }
                }
                .padding(20)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                        .accessibilityIdentifier("usualWeek.sheet.close")
                }
            }
        }
        .maruneAppVisualFoundation()
        // A refusal says what went wrong with the draft as it was, so a change clears it.
        .onChange(of: draft) { _, _ in errorMessage = nil }
    }

    private var choices: UsualWeekChoices? { model.choices }

    private var title: String {
        guard let original = draft.original else { return "새 칸" }
        switch original.shape.kind {
        case .item(let target, _, _, _): return choices?.item(target)?.title ?? original.label
        case .free: return "자유"
        case .buffer: return "완충"
        }
    }

    private var whatRow: some View {
        MaruneSurface {
            Menu {
                if let choices {
                    menuSection("루틴", choices.routines)
                    menuSection("프로젝트", choices.projects)
                    menuSection("할 일", choices.tasks)
                    Section {
                        menuButton("자유", .free)
                        menuButton("완충", .buffer)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text("항목")
                        .foregroundStyle(MaruneVisualFoundation.text)
                    Spacer(minLength: 8)
                    if let color = whatColor {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(color)
                            .frame(width: 10, height: 10)
                    }
                    Text(whatTitle)
                        .foregroundStyle(draft.what == nil ? MaruneVisualFoundation.amber : MaruneVisualFoundation.secondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.marune(.caption, weight: .semibold))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("항목")
            .accessibilityValue(draft.what == nil ? "" : whatTitle)
            .accessibilityIdentifier("usualWeek.sheet.what")
        }
    }

    /// The items a slot may newly point to, and the one it points to now even when it no longer may.
    @ViewBuilder
    private func menuSection(_ title: String, _ items: [UsualWeekChoices.Item]) -> some View {
        let shown = items.filter { $0.isOffered || draft.original?.target == $0.target }
        if !shown.isEmpty {
            Section(title) {
                ForEach(shown) { item in
                    Button {
                        if let choices { draft.select(.item(item.target), choices: choices) }
                    } label: {
                        if draft.what == .item(item.target) {
                            Label(item.title, systemImage: "checkmark")
                        } else {
                            Text(item.title)
                        }
                        if let project = item.projectTitle { Text(project) }
                    }
                }
            }
        }
    }

    private func menuButton(_ title: String, _ what: UsualWeekSlotDraft.What) -> some View {
        Button {
            if let choices { draft.select(what, choices: choices) }
        } label: {
            if draft.what == what { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    private var whatTitle: String {
        switch draft.what {
        case .item(let target): choices?.item(target)?.title ?? draft.original?.label ?? ""
        case .free: "자유"
        case .buffer: "완충"
        case nil: "고르기"
        }
    }

    private var whatColor: Color? {
        guard case .item(let target) = draft.what,
              let areaID = choices?.item(target)?.lifeAreaID,
              let area = choices?.lifeAreas.first(where: { $0.id == areaID }) else { return nil }
        return area.isArchived ? nil : area.color.map(MaruneCategoryPalette.color)
    }

    private var itemSection: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 12) {
                Picker("줄이기", selection: $draft.shortenable) {
                    Text("고정").tag(false)
                    Text("줄여도 됨").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("usualWeek.sheet.shortenable")
                Divider()
                    .overlay(MaruneVisualFoundation.border.opacity(0.45))
                Toggle("이동 시간 정하기", isOn: travelToggle)
                    .tint(MaruneVisualFoundation.amber)
                    .foregroundStyle(MaruneVisualFoundation.text)
                    .accessibilityIdentifier("usualWeek.sheet.travel")
                if showsTravel {
                    HStack(spacing: 10) {
                        QuarterHourDurationPicker(
                            title: "가기 전 이동", minutes: $draft.travelBeforeMinutes,
                            identifier: "usualWeek.sheet.travelBefore"
                        )
                        QuarterHourDurationPicker(
                            title: "끝난 뒤 이동", minutes: $draft.travelAfterMinutes,
                            identifier: "usualWeek.sheet.travelAfter"
                        )
                    }
                }
            }
        }
    }

    private var freeSection: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 8) {
                Text("꼭 쉬는 시간")
                    .font(.marune(.caption, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                Picker("꼭 쉬는 시간", selection: $draft.keepsFreeTime) {
                    Text("전부").tag(true)
                    Text("없음").tag(false)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("usualWeek.sheet.keepsFreeTime")
            }
        }
    }

    private enum AvailabilityChoice: Hashable {
        case usualSlots
        case anytime
        case own
    }

    private var availabilitySection: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 8) {
                Text("할 수 있는 시간")
                    .font(.marune(.caption, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                Picker("할 수 있는 시간", selection: availabilityChoice) {
                    Text("평소 칸만").tag(AvailabilityChoice.usualSlots)
                    Text("언제든").tag(AvailabilityChoice.anytime)
                    if let stored = draft.storedAvailability, !stored.isAnytime {
                        Text("직접 정한 시간").tag(AvailabilityChoice.own)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("usualWeek.sheet.availability")
                if availabilityChoice.wrappedValue == .own, let own = draft.availability {
                    Text(UsualWeekAvailabilityText.windows(own))
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var availabilityChoice: Binding<AvailabilityChoice> {
        Binding(
            get: {
                switch draft.availability {
                case nil: .usualSlots
                case .some(let value) where value.isAnytime: .anytime
                case .some: .own
                }
            },
            set: { choice in
                draft.availability = switch choice {
                case .usualSlots: nil
                case .anytime: .anytime
                case .own: draft.storedAvailability
                }
            }
        )
    }

    /// Turning travel off clears both lengths, as the 보호 일정 editor's switch does.
    private var travelToggle: Binding<Bool> {
        Binding(
            get: { showsTravel },
            set: { isOn in
                showsTravel = isOn
                if !isOn {
                    draft.travelBeforeMinutes = 0
                    draft.travelAfterMinutes = 0
                }
            }
        )
    }

    /// A change of the slot asks when it starts; a change of the 할 수 있는 시간 alone is saved at once.
    private func requestSave() {
        if draft.changesSlot {
            asksWhen = true
        } else {
            perform { try await model.save(draft, from: nil) }
        }
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        Task { @MainActor in
            do {
                try await operation()
                dismiss()
            } catch {
                errorMessage = Self.message(error)
            }
            isWorking = false
        }
    }

    private static func message(_ error: Error) -> String {
        switch error as? UsualWeekSlotError {
        case .overlapsAnotherSlot: "다른 칸과 겹쳐요."
        case .endsAfterMidnight: "자정을 넘길 수 없어요."
        case .targetUnavailable: "고를 수 없는 항목이에요."
        case .endsBeforeTheChange: "다음 주에는 없는 칸이에요."
        case .slotNotFound: "이미 지워진 칸이에요."
        case nil: "저장하지 못했어요. 다시 시도해 주세요."
        }
    }
}

/// When an item can be done, as the sheet writes it: "월–금 07:00–12:00, 22:00–24:00, 일 12:00–21:00".
enum UsualWeekAvailabilityText {
    static func windows(_ availability: UsualWeekAvailability) -> String {
        var parts: [String] = []
        var lastDays: String?
        for window in availability.windows {
            let days = Self.days(window.weekdayMask)
            let time = "\(UsualWeekText.clock(window.startMinute))–\(UsualWeekText.clock(window.endMinute))"
            parts.append(days == lastDays ? time : "\(days) \(time)")
            lastDays = days
        }
        return parts.joined(separator: ", ")
    }

    /// "매일", a run as "월–금", or the days one by one, Monday first.
    private static func days(_ mask: Int) -> String {
        let order = UsualWeekGridLayout.weekdays.filter { mask & 1 << ($0 - 1) != 0 }
        let names = order.compactMap { UsualWeekGridLayout.weekdayNames[$0] }
        if order.count == 7 { return "매일" }
        let indices = order.compactMap { UsualWeekGridLayout.weekdays.firstIndex(of: $0) }
        if names.count > 2, indices.last! - indices.first! == names.count - 1 {
            return "\(names.first!)–\(names.last!)"
        }
        return names.joined(separator: ", ")
    }
}
