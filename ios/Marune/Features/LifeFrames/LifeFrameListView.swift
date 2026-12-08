import SwiftUI

/// Management's list of every stored life frame. A row opens an editor that
/// corrects that one frame in place.
struct LifeFrameListView: View {
    @Environment(\.maruneDirectAddRevision) private var directAddRevision
    @State private var model: LifeFrameListModel
    @State private var editing: LifeFrameEditDraft?

    init(planningOwner: PlanningPersistenceOwner) {
        _model = State(initialValue: LifeFrameListModel(owner: planningOwner))
    }

    var body: some View {
        List {
            if model.loadFailed {
                Text("보호 일정을 불러오지 못했어요.")
                    .font(.marune(.subheadline))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                    .maruneListRowSurface()
            } else if model.hasLoaded, model.groups.isEmpty {
                ContentUnavailableView(
                    "보호 일정이 없어요",
                    systemImage: "shield",
                    description: Text("추가 버튼에서 보호 일정을 만들 수 있어요.")
                )
                .listRowBackground(Color.clear)
            }
            ForEach(model.groups) { group in
                Section(group.level.title) {
                    ForEach(group.rows) { row in
                        Button {
                            if let pattern = model.pattern(id: row.id) {
                                editing = LifeFrameEditDraft(pattern)
                            }
                        } label: {
                            LifeFrameRow(row: row)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("lifeFrames.row")
                    }
                }
                .maruneListRowSurface()
            }
        }
        .maruneListCanvas()
        .navigationTitle("보호 일정")
        .maruneAddToolbar(kind: .lifeFrame)
        .refreshable { await model.load() }
        .task { await model.load() }
        // The add sheet leaves this list where it is, so it reads the new 보호 일정.
        .onChange(of: directAddRevision) { _, _ in Task { await model.load() } }
        .sheet(item: $editing) { draft in
            LifeFrameEditorView(draft: draft, model: model)
        }
    }
}

private struct LifeFrameRow: View {
    let row: LifeFrameListRow

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title)
                    .foregroundStyle(MaruneVisualFoundation.text)
                Text(row.detail)
                    .font(.marune(.subheadline))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                if let period = row.period {
                    Text(period)
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.marune(.caption, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.secondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Corrects one stored 보호 일정 item: its name, days, level, times and the travel around them,
/// length, 시간대, project, 카테고리, and 기간, or deletes it. A save or delete that would leave a
/// night without sleep is refused.
struct LifeFrameEditorView: View {
    let model: LifeFrameListModel
    private let calendar: Calendar
    private let storedPeriod: FirstRunActivePeriodEditorState
    @State private var draft: LifeFrameEditDraft
    @State private var period: FirstRunActivePeriodEditorState
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var confirmsDelete = false
    /// Whether the travel wheels show: on while the item has travel, and from the switch.
    @State private var showsTravel: Bool
    @Environment(\.dismiss) private var dismiss

    init(
        draft: LifeFrameEditDraft,
        model: LifeFrameListModel,
        calendar: Calendar = .autoupdatingCurrent,
        referenceNow: Date = Date()
    ) {
        self.model = model
        self.calendar = calendar
        let period = FirstRunActivePeriodEditorState.hydrated(
            startDateKey: draft.activeStartDateKey,
            endDateKey: draft.activeEndDateKey,
            referenceNow: referenceNow,
            calendar: calendar
        )
        storedPeriod = period
        _draft = State(initialValue: draft)
        _period = State(initialValue: period)
        _showsTravel = State(initialValue: draft.travelBeforeMinutes > 0 || draft.travelAfterMinutes > 0)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    MaruneTextInput(
                        title: "이름",
                        placeholder: "예: 수업, 저녁, 수면",
                        text: $draft.label,
                        accessibilityIdentifier: "lifeFrames.editor.label"
                    )
                    MaruneSurface {
                        VStack(alignment: .leading, spacing: 12) {
                            FirstRunPillSelector(
                                values: LifeFrameLevel.allCases.map { ($0.title, $0) },
                                selection: Binding(
                                    get: { draft.level },
                                    set: { draft.selectLevel($0) }
                                )
                            )
                            Text(draft.levelNote)
                                .font(.marune(.caption))
                                .foregroundStyle(MaruneVisualFoundation.secondary)
                                .accessibilityIdentifier("lifeFrames.editor.levelNote")
                            FirstRunWeekdayChips(selection: $draft.weekdays)
                            if draft.isSleep {
                                Text(LifeFrameKindRule.sleepNightNote)
                                    .font(.marune(.caption))
                                    .foregroundStyle(MaruneVisualFoundation.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("lifeFrames.editor.nightNote")
                            }
                            if draft.requiredMinutes != nil {
                                // Up to a whole day, so a sleep's length fits. A length longer than
                                // the 시간대 is refused with a message. Quarter hours (step 1 S12),
                                // with the identifier First Run's wheels gave it.
                                QuarterHourDurationPicker(
                                    title: requiredTitle,
                                    minutes: requiredMinutes,
                                    allowsZero: false,
                                    maximumHours: 23,
                                    identifier: "firstRun.duration.\(requiredTitle)"
                                )
                            }
                            if draft.offersTimeBand {
                                Toggle("시간대 정하기", isOn: $draft.choosesTimeBand)
                                    .tint(MaruneVisualFoundation.amber)
                                    .foregroundStyle(MaruneVisualFoundation.text)
                                    .accessibilityIdentifier("lifeFrames.editor.timeBand")
                            }
                            if draft.level == .fixed || draft.hasTimeBand {
                                HStack(spacing: 10) {
                                    QuarterHourClockPicker(
                                        title: startTitle,
                                        minute: $draft.startMinute,
                                        identifier: "firstRun.clock.\(startTitle)"
                                    )
                                    QuarterHourClockPicker(
                                        title: endTitle,
                                        minute: $draft.endMinute,
                                        identifier: "firstRun.clock.\(endTitle)"
                                    )
                                }
                            }
                            if draft.keepsTravel {
                                Divider()
                                    .overlay(MaruneVisualFoundation.border.opacity(0.45))
                                Toggle("이동 시간 정하기", isOn: travelToggle)
                                    .tint(MaruneVisualFoundation.amber)
                                    .foregroundStyle(MaruneVisualFoundation.text)
                                    .accessibilityIdentifier("lifeFrames.editor.travel")
                                if showsTravel {
                                    HStack(spacing: 10) {
                                        QuarterHourDurationPicker(
                                            title: "가기 전 이동",
                                            minutes: $draft.travelBeforeMinutes,
                                            identifier: "lifeFrames.editor.travelBefore"
                                        )
                                        QuarterHourDurationPicker(
                                            title: "끝난 뒤 이동",
                                            minutes: $draft.travelAfterMinutes,
                                            identifier: "lifeFrames.editor.travelAfter"
                                        )
                                    }
                                }
                            }
                        }
                    }
                    let projectOptions = model.projectOptions(for: draft)
                    if !projectOptions.isEmpty {
                        LifeFrameProjectPicker(
                            options: projectOptions,
                            selection: draft.projectID,
                            identifier: "lifeFrames.editor.project"
                        ) { draft.selectProject($0) }
                    }
                    let categoryOptions = model.categoryOptions(for: draft)
                    if !categoryOptions.isEmpty {
                        LifeFrameCategoryPicker(
                            options: categoryOptions,
                            selection: $draft.lifeAreaID,
                            identifier: "lifeFrames.editor.category",
                            lockedTo: ProjectLinkEntry.lockedLifeAreaID(of: draft.projectID, in: projectOptions)
                        )
                    }
                    if draft.editsActivePeriod {
                        MaruneSurface {
                            VStack(alignment: .leading, spacing: 12) {
                                Toggle("기간 정하기", isOn: $period.enabled)
                                    .tint(MaruneVisualFoundation.amber)
                                if period.enabled {
                                    DatePicker(
                                        "시작일",
                                        selection: $period.startDate,
                                        displayedComponents: .date
                                    )
                                    DatePicker(
                                        "종료일",
                                        selection: $period.endDate,
                                        displayedComponents: .date
                                    )
                                }
                            }
                            .environment(\.colorScheme, .dark)
                            .foregroundStyle(MaruneVisualFoundation.text)
                        }
                    }
                    if let notice = corrected.droppedNotice {
                        Text(notice)
                            .font(.marune(.caption))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                            .accessibilityIdentifier("lifeFrames.editor.dropped")
                    }
                    if let message = errorMessage ?? corrected.validationMessage
                        ?? coverageRefusal?.message {
                        Label(message, systemImage: "exclamationmark.circle.fill")
                            .font(.marune(.caption, weight: .semibold))
                            .foregroundStyle(MaruneVisualFoundation.danger)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("lifeFrames.editor.error")
                    }
                    Button(isWorking ? "저장하는 중…" : "저장") { save() }
                        .buttonStyle(MarunePrimaryButtonStyle())
                        .disabled(!corrected.canSave || coverageRefusal != nil || isWorking)
                        .accessibilityIdentifier("lifeFrames.editor.save")
                    Button("보호 일정 지우기", role: .destructive) { requestDelete() }
                        .font(.marune(.subheadline, weight: .semibold))
                        .foregroundStyle(MaruneVisualFoundation.danger)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .buttonStyle(.plain)
                        .disabled(isWorking)
                        .accessibilityIdentifier("lifeFrames.editor.delete")
                        .confirmationDialog(
                            "이 보호 일정을 지울까요?",
                            isPresented: $confirmsDelete,
                            titleVisibility: .visible
                        ) {
                            Button("지우기", role: .destructive) { delete() }
                            Button("취소", role: .cancel) {}
                        } message: {
                            Text("지난 날짜의 캘린더에서도 사라져요.")
                        }
                }
                .padding(20)
            }
            .navigationTitle(draft.original.kind == .sleep ? "수면" : draft.original.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                        .accessibilityIdentifier("lifeFrames.editor.close")
                }
            }
        }
        .maruneAppVisualFoundation()
        // A refusal or failure says what went wrong with the draft as it was, so a change clears it.
        .onChange(of: draft) { _, _ in errorMessage = nil }
    }

    /// The draft with the period editor applied, only once the user changed it,
    /// so a stored period with one open end is kept as it is.
    private var corrected: LifeFrameEditDraft {
        var value = draft
        if value.editsActivePeriod, period != storedPeriod {
            value.activeStartDateKey = period.enabled ? period.startDateKey(calendar: calendar) : nil
            value.activeEndDateKey = period.enabled ? period.endDateKey(calendar: calendar) : nil
        }
        return value
    }

    /// Saving would leave a night without sleep, judged from the items the list last read.
    private var coverageRefusal: LifeFrameEditError? {
        LifeFrameSleepCoverage.refusal(saving: corrected, in: model.patterns)
    }

    private var startTitle: String {
        if draft.hasTimeBand { return "시간대 시작" }
        return draft.isSleep ? "자는 시간" : "시작"
    }

    private var endTitle: String {
        if draft.hasTimeBand { return "시간대 끝" }
        return draft.isSleep ? "일어나는 시간" : "종료"
    }

    private var requiredTitle: String {
        draft.hasTimeBand ? "그 안에서 필요한 시간" : "필요한 시간"
    }

    private var requiredMinutes: Binding<Int> {
        Binding(
            get: { draft.requiredMinutes ?? 60 },
            set: { draft.requiredMinutes = max(QuarterHourChoices.unitMinutes, $0) }
        )
    }

    /// Turning travel off clears both lengths, as First Run's switch does.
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

    private func save() {
        let target = corrected
        perform(failure: "저장하지 못했어요. 다시 시도해 주세요.") {
            try await model.save(target)
        }
    }

    /// Deleting the last sleep of a night is refused at once, before asking to confirm.
    private func requestDelete() {
        if let refusal = LifeFrameSleepCoverage.refusal(deleting: draft, in: model.patterns) {
            errorMessage = refusal.message
        } else {
            confirmsDelete = true
        }
    }

    private func delete() {
        let target = draft
        perform(failure: "지우지 못했어요. 다시 시도해 주세요.") {
            try await model.delete(target)
        }
    }

    private func perform(
        failure: String,
        operation: @escaping @MainActor () async throws -> Void
    ) {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        Task { @MainActor in
            do {
                try await operation()
                dismiss()
            } catch let error as LifeFrameEditError {
                errorMessage = error.message
            } catch {
                errorMessage = failure
            }
            isWorking = false
        }
    }
}
