import SwiftUI

enum SchedulePlanCancellationPresentationPolicy {
    /// A 메모 has no plan to cancel: one Marune owns is deleted with 메모 지우기 (2026-12-01).
    static func canOffer(for item: ScheduleCalendarBlockPresentation) -> Bool {
        item.block.planState == .planned
            && item.origin != .apple
            && !item.isMemo
            && item.executionStatus != .inProgress
    }
}

struct ScheduleBlockDetailView: View {
    private struct PendingTimeChange {
        let request: ScheduleBlockTimeChangeRequest
        let review: ScheduleBlockTimeChangeReview
    }

    /// A 카테고리 change or a rename here replaces it with the block as stored after the change, so a
    /// later change here is made against the block's new version.
    @State private var item: ScheduleCalendarBlockPresentation
    let calendar: Calendar
    let cancelPlan: (@Sendable (UUID, Date) async throws -> Void)?
    let changeTime: ScheduleBlockTimeChangeHandler?
    /// Hands a pinned plan back to Marune (step 2 S3).
    let releasePin: (@Sendable (UUID, Date) async throws -> Void)?
    /// Changes the 카테고리 of the task or the routine the block is for (2026-11-27).
    let changeCategory: ScheduleBlockCategoryChangeHandler?
    /// Renames the task, 일정, or routine the block is for (2026-11-27).
    let rename: ScheduleBlockRenameHandler?
    /// Moves a 메모 Marune owns to other dates (2026-12-01).
    let changeMemoDates: (@Sendable (ScheduleBlockSnapshot, MemoDateRange, Date) async throws
        -> ScheduleBlockSnapshot)?
    let now: @Sendable () -> Date
    let onChanged: @MainActor () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @State private var showsCancellationConfirmation = false
    @State private var showsMemoDeletion = false
    @State private var isCancelling = false
    @State private var cancellationErrorMessage: String?
    @State private var isEditingTime = false
    @State private var draft: ScheduleBlockTimeDraft
    /// The first and the last day of a 메모 in its date editor, both covered.
    @State private var memoFirstDay: Date
    @State private var memoLastDay: Date
    @State private var isSavingTime = false
    @State private var pendingTimeChange: PendingTimeChange?
    @State private var timeChangeErrorMessage: String?
    @State private var isReleasing = false
    @State private var releaseErrorMessage: String?
    /// The 카테고리 the header's menu offers, read when the detail opens; nil while the block's 카테고리
    /// is not its owner's to change here.
    @State private var categoryChoices: [LifeAreaListEntry]?
    @State private var isChangingCategory = false
    @State private var categoryErrorMessage: String?
    /// Whether the block's task or routine is stored, so the title renames it; read when the detail opens.
    @State private var canRename = false
    /// The title is a field. One thing is edited at a time, so the rest of the detail waits.
    @State private var isRenaming = false
    /// Whether the 카테고리 or the name of the block's item was changed here, so the calendar reads it
    /// again when the detail closes.
    @State private var changedItem = false

    init(
        item: ScheduleCalendarBlockPresentation,
        calendar: Calendar,
        cancelPlan: (@Sendable (UUID, Date) async throws -> Void)? = nil,
        changeTime: ScheduleBlockTimeChangeHandler? = nil,
        releasePin: (@Sendable (UUID, Date) async throws -> Void)? = nil,
        changeCategory: ScheduleBlockCategoryChangeHandler? = nil,
        rename: ScheduleBlockRenameHandler? = nil,
        changeMemoDates: (@Sendable (ScheduleBlockSnapshot, MemoDateRange, Date) async throws
            -> ScheduleBlockSnapshot)? = nil,
        now: @escaping @Sendable () -> Date = { Date() },
        onChanged: @escaping @MainActor () -> Void = {}
    ) {
        _item = State(initialValue: item)
        self.calendar = calendar
        self.cancelPlan = cancelPlan
        self.changeTime = changeTime
        self.releasePin = releasePin
        self.changeCategory = changeCategory
        self.rename = rename
        self.changeMemoDates = changeMemoDates
        self.now = now
        self.onChanged = onChanged
        _draft = State(initialValue: ScheduleBlockTimeDraft(item.block, calendar: calendar))
        // The 메모's own days are read when its editor opens (`beginTimeEdit`).
        _memoFirstDay = State(initialValue: item.block.plannedStart)
        _memoLastDay = State(initialValue: item.block.plannedStart)
    }

    var body: some View {
        NavigationStack {
            List {
                header

                Section {
                    if isEditingTime, canChangeMemoDates {
                        memoDateEditor
                    } else if isEditingTime, let timeChangeMode {
                        timeEditor(timeChangeMode)
                    } else {
                        timeRow(
                            "날짜",
                            value: dateText,
                            identifier: "scheduleCalendar.detail.editDate"
                        )
                        // A 메모 has no time (2026-11-20).
                        if !item.isMemo {
                            timeRow(
                                "계획 시간",
                                value: ScheduleCalendarPresentationText.timeRange(
                                    item.block,
                                    calendar: calendar
                                ),
                                identifier: "scheduleCalendar.detail.editTime"
                            )
                        }
                    }
                    if let location = item.block.location, !location.isEmpty {
                        LabeledContent("장소", value: location)
                    }
                }
                .maruneListRowSurface()
                .disabled(isRenaming)

                // A Marune plan the user moved (step 2 S3, rule 8), right under its time: the button
                // alone, with no line to explain it (박건, 2026-11-27).
                if showsPinnedPlan, !isEditingTime {
                    Section {
                        Button("Marune에게 다시 맡기기") {
                            releasePinnedPlan()
                        }
                        .disabled(isReleasing || isRenaming)
                        .accessibilityIdentifier("scheduleCalendar.detail.releasePin")
                    }
                    .maruneListRowSurface()
                }

                // What was done, only when something was recorded; no "기록 없음" and no line on what
                // the screen allows (박건, 2026-11-27).
                if item.executionStatus != .none {
                    Section {
                        Label(item.executionStatus.label, systemImage: item.executionStatus.systemImage)
                        if let execution = item.execution {
                            if let duration = execution.actualDurationSeconds {
                                LabeledContent("실행 시간", value: durationText(duration))
                            }
                            if let percentage = execution.plannedPercentage {
                                LabeledContent("계획 대비", value: "\(Int((percentage * 100).rounded()))%")
                            }
                        }
                    }
                    .maruneListRowSurface()
                }

                if canCancelPlan, !isEditingTime {
                    Section {
                        Button("계획 취소", role: .destructive) {
                            showsCancellationConfirmation = true
                        }
                        .disabled(isCancelling || isRenaming)
                        .accessibilityHint("계획만 취소하고 실행 기록은 남아요")
                        .accessibilityIdentifier("scheduleCalendar.detail.cancelPlan")
                    }
                    .maruneListRowSurface()
                }

                if canDeleteMemo, !isEditingTime {
                    Section {
                        Button("메모 지우기", role: .destructive) {
                            showsMemoDeletion = true
                        }
                        .disabled(isCancelling || isRenaming)
                        .accessibilityIdentifier("scheduleCalendar.detail.deleteMemo")
                    }
                    .maruneListRowSurface()
                }
            }
            .maruneListCanvas()
            .navigationTitle("일정 상세")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isEditingTime {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("취소") { isEditingTime = false }
                            .disabled(isSavingTime)
                            .accessibilityIdentifier("scheduleCalendar.detail.timeEditor.cancel")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(isSavingTime ? "저장 중…" : "저장") { saveTime() }
                            .disabled(isSavingTime || !draftDiffers)
                            .accessibilityIdentifier("scheduleCalendar.detail.timeEditor.save")
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("닫기") { dismiss() }
                            .disabled(isRenaming)
                            .accessibilityIdentifier("scheduleCalendar.detail.close")
                    }
                }
            }
            .interactiveDismissDisabled(isEditingTime || isRenaming)
            .accessibilityIdentifier("scheduleCalendar.detail")
            .alert("이 계획을 취소할까요?", isPresented: $showsCancellationConfirmation) {
                Button("돌아가기", role: .cancel) {}
                Button("계획 취소", role: .destructive) {
                    cancel()
                }
            } message: {
                Text("실행 기록과 원래 계획은 남아요.")
            }
            .alert("이 메모를 지울까요?", isPresented: $showsMemoDeletion) {
                Button("돌아가기", role: .cancel) {}
                Button("메모 지우기", role: .destructive) {
                    cancel()
                }
            }
            .alert(
                item.isMemo ? "메모를 지우지 못했어요" : "계획을 취소하지 못했어요",
                isPresented: Binding(
                    get: { cancellationErrorMessage != nil },
                    set: { if !$0 { cancellationErrorMessage = nil } }
                )
            ) {
                Button("확인", role: .cancel) {
                    cancellationErrorMessage = nil
                }
            } message: {
                Text(cancellationErrorMessage ?? "")
            }
            .alert(
                "겹치는 시간이 있어요",
                isPresented: Binding(
                    get: { pendingTimeChange != nil },
                    set: { if !$0 { pendingTimeChange = nil } }
                )
            ) {
                Button("돌아가기", role: .cancel) {
                    pendingTimeChange = nil
                }
                Button("이대로 바꾸기") {
                    confirmTimeChange()
                }
                .accessibilityIdentifier("scheduleCalendar.detail.timeEditor.confirmOverlap")
            } message: {
                Text(pendingTimeChange.map { ScheduleBlockTimeChangeText.overlap($0.review) } ?? "")
            }
            .alert(
                item.isMemo ? "날짜를 바꾸지 못했어요" : "시간을 바꾸지 못했어요",
                isPresented: Binding(
                    get: { timeChangeErrorMessage != nil },
                    set: { if !$0 { timeChangeErrorMessage = nil } }
                )
            ) {
                Button("확인", role: .cancel) {
                    timeChangeErrorMessage = nil
                }
            } message: {
                Text(timeChangeErrorMessage ?? "")
            }
            .alert(
                "문제가 생겼어요",
                isPresented: Binding(
                    get: { releaseErrorMessage != nil },
                    set: { if !$0 { releaseErrorMessage = nil } }
                )
            ) {
                Button("확인", role: .cancel) {
                    releaseErrorMessage = nil
                }
            } message: {
                Text(releaseErrorMessage ?? "")
            }
            .alert(
                "카테고리를 바꾸지 못했어요",
                isPresented: Binding(
                    get: { categoryErrorMessage != nil },
                    set: { if !$0 { categoryErrorMessage = nil } }
                )
            ) {
                Button("확인", role: .cancel) {
                    categoryErrorMessage = nil
                }
            } message: {
                Text(categoryErrorMessage ?? "")
            }
            .task {
                if let changeCategory {
                    categoryChoices = try? await changeCategory.choices(item.block)
                }
                if let rename {
                    canRename = (try? await rename.canRename(item.block)) == true
                }
            }
            // The calendar takes the new 카테고리's color and the new name once the detail closes,
            // however it is closed.
            .onDisappear {
                if changedItem { onChanged() }
            }
        }
    }

    private var canCancelPlan: Bool {
        cancelPlan != nil
            && SchedulePlanCancellationPresentationPolicy.canOffer(for: item)
    }

    /// A 메모 Marune owns takes new dates and is deleted here. One imported earlier changes only its
    /// 카테고리 until it is moved (2026-12-01).
    private var canChangeMemoDates: Bool {
        changeMemoDates != nil && item.block.isMaruneMemo && item.block.planState == .planned
    }

    /// Deleting a 메모 cancels its block (`cancelBlock`), as 계획 취소 does a plan's.
    private var canDeleteMemo: Bool {
        cancelPlan != nil && item.block.isMaruneMemo && item.block.planState == .planned
    }

    /// Pinned and still ahead: a block that has started is out of planning's way already.
    private var showsPinnedPlan: Bool {
        releasePin != nil
            && item.block.isPinnedPlan
            && item.block.planState == .planned
            && item.block.plannedStart > now()
    }

    /// The title large, and its kind and 카테고리 in one line under it, with no row names and no
    /// section titles (박건, 2026-11-27): the block's planning values and the items it links to are
    /// not the user's to read here.
    private var header: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                headerTitle
                HStack(spacing: 16) {
                    // The icon sits as close to its word as the 카테고리 tile to its name.
                    HStack(spacing: 6) {
                        Image(systemName: kindSymbolName)
                            .accessibilityHidden(true)
                        Text(kindName)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("scheduleCalendar.detail.kind")
                    if let categoryChoices {
                        // A 메모 can be in none yet, and its menu says so until one is picked.
                        categoryMenu(item.block.lifeAreaName ?? "카테고리 없음", choices: categoryChoices)
                    } else if let lifeAreaName = item.block.lifeAreaName {
                        categoryLabel(lifeAreaName)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("scheduleCalendar.detail.category")
                    }
                }
                .font(.marune(.subheadline))
                .foregroundStyle(MaruneVisualFoundation.text)
            }
            .padding(.vertical, 4)
            .listRowBackground(Color.clear)
        }
        // The first card sits close under the title, so the two read as one screen.
        .listSectionSpacing(0)
    }

    /// The block's name. When its task or routine is stored, a tap turns the name into a field right
    /// here (박건, 2026-12-02), and the time rows' pencil follows the name in the quiet color.
    @ViewBuilder
    private var headerTitle: some View {
        let text = Text(item.block.title)
            .font(.marune(.title2, weight: .semibold))
            .foregroundStyle(MaruneVisualFoundation.text)
        if isRenaming {
            ScheduleBlockTitleEditor(
                title: item.block.title,
                save: renameItem,
                end: { isRenaming = false }
            )
        } else if canRename, !isEditingTime {
            Button {
                isRenaming = true
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    text
                    Image(systemName: "pencil")
                        .font(.marune(.body))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint("눌러서 이름을 바꿀 수 있어요")
            .accessibilityIdentifier("scheduleCalendar.detail.title")
        } else {
            text
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("scheduleCalendar.detail.title")
        }
    }

    private func categoryLabel(_ name: String) -> some View {
        HStack(spacing: 6) {
            LifeAreaIconTile(
                symbolName: item.categorySymbolName ?? "circle",
                color: item.categoryColor,
                size: 20
            )
            Text(name)
        }
    }

    /// The 카테고리 of a block whose task or routine decides it: the active 카테고리 each with its tile, the
    /// current one checked, as the task detail's menu lists them. A pick changes the owner, and the
    /// header shows the 카테고리 it moved to.
    private func categoryMenu(_ name: String, choices: [LifeAreaListEntry]) -> some View {
        Menu {
            Picker("카테고리", selection: Binding<UUID?>(
                get: { item.block.lifeAreaID },
                set: { id in if let id { pickCategory(id) } }
            )) {
                ForEach(choices) { area in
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
                categoryLabel(name)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
        }
        .buttonStyle(.plain)
        .disabled(isChangingCategory || isRenaming)
        .accessibilityLabel("카테고리")
        .accessibilityValue(name)
        .accessibilityIdentifier("scheduleCalendar.detail.category")
    }

    /// The name the card and the legend use, so one block carries one name; life blocks keep their
    /// own word (수면, 식사, …).
    private var kindName: String {
        item.category == .lifeFrame
            ? ScheduleCalendarPresentationText.kind(item.block.kind)
            : item.category.label
    }

    /// The timeline's icon for the kind, and a checklist for a 할 일, which has none there.
    private var kindSymbolName: String {
        item.category.timelineSystemImage ?? "checklist"
    }

    private var timeChangeMode: ScheduleBlockTimeChangeMode? {
        guard changeTime != nil else { return nil }
        return ScheduleBlockTimeChangePolicy.mode(for: item.block, now: now())
    }

    @ViewBuilder
    private func timeRow(_ title: String, value: String, identifier: String) -> some View {
        if timeChangeMode != nil || canChangeMemoDates {
            Button {
                beginTimeEdit()
            } label: {
                LabeledContent(title) {
                    HStack(spacing: 6) {
                        Text(value)
                        Image(systemName: "pencil")
                            .font(.marune(.caption))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(MaruneVisualFoundation.amber)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(canChangeMemoDates ? "눌러서 날짜를 바꿀 수 있어요" : "눌러서 시간을 바꿀 수 있어요")
            .accessibilityIdentifier(identifier)
        } else {
            LabeledContent(title, value: value)
        }
    }

    /// The days the 메모 covers, its last day included; the store keeps the day after it as the end
    /// (`MemoDateRange`).
    private var memoDateEditor: some View {
        Group {
            DatePicker("시작", selection: $memoFirstDay, displayedComponents: .date)
                .accessibilityIdentifier("scheduleCalendar.detail.memoEditor.first")
            DatePicker("종료", selection: $memoLastDay, in: memoFirstDay..., displayedComponents: .date)
                .accessibilityIdentifier("scheduleCalendar.detail.memoEditor.last")
        }
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        // The last day never comes before the first.
        .onChange(of: memoFirstDay) { _, first in
            if memoLastDay < first { memoLastDay = first }
        }
    }

    private var memoDateRange: MemoDateRange? {
        try? MemoDateRange(firstDay: memoFirstDay, lastDay: memoLastDay, timeZone: calendar.timeZone)
    }

    @ViewBuilder
    private func timeEditor(_ mode: ScheduleBlockTimeChangeMode) -> some View {
        Group {
            DatePicker("날짜", selection: $draft.day, displayedComponents: .date)
                .accessibilityIdentifier("scheduleCalendar.detail.timeEditor.date")
            // The times are wheels of quarter hours (step 1 S12), and a stored minute off them stays
            // one of the choices, so a block at 13:08 opens and saves as 13:08. Every block has both
            // since step 2 S3, a Marune plan and a routine too.
            HStack(spacing: 10) {
                startPicker
                QuarterHourClockPicker(
                    title: "종료",
                    minute: $draft.endMinute,
                    identifier: "scheduleCalendar.detail.timeEditor.end"
                )
            }
            // 바뀔 시간 already says 다음 날 when the end passes midnight, so no caption explains it.
            if let draft = try? draftSchedule(mode) {
                LabeledContent("바뀔 시간", value: rangeText(draft))
                    .accessibilityIdentifier("scheduleCalendar.detail.timeEditor.preview")
            }
        }
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
    }

    private var startPicker: some View {
        QuarterHourClockPicker(
            title: "시작",
            minute: Binding(
                get: { draft.startMinute },
                set: { draft.moveStart(to: $0) }
            ),
            identifier: "scheduleCalendar.detail.timeEditor.start"
        )
    }

    private func beginTimeEdit() {
        draft = ScheduleBlockTimeDraft(item.block, calendar: calendar)
        if canChangeMemoDates {
            let dates = item.memoDates(calendar: calendar)
            memoFirstDay = dates.first.date(in: calendar) ?? item.block.plannedStart
            memoLastDay = dates.last.date(in: calendar) ?? memoFirstDay
        }
        isEditingTime = true
    }

    private var draftDiffers: Bool {
        if canChangeMemoDates {
            guard let dates = memoDateRange else { return false }
            return dates.startDateKey != item.block.allDayStartDateKey
                || dates.endDateKeyExclusive != item.block.allDayEndDateKey
        }
        guard let timeChangeMode, let draft = try? draftSchedule(timeChangeMode) else {
            return false
        }
        return draft.plannedStart != item.block.plannedStart
            || draft.plannedEnd != item.block.plannedEnd
    }

    private func draftSchedule(_ mode: ScheduleBlockTimeChangeMode) throws -> DirectScheduleWriteValues {
        try draft.schedule(mode, of: item.block, calendar: calendar)
    }

    private func saveTime() {
        if canChangeMemoDates {
            saveMemoDates()
            return
        }
        guard !isSavingTime, let changeTime, let timeChangeMode else { return }
        let schedule: DirectScheduleWriteValues
        do {
            schedule = try draftSchedule(timeChangeMode)
        } catch {
            timeChangeErrorMessage = ScheduleBlockTimeChangeText.message(error)
            return
        }
        guard schedule.plannedStart >= now() else {
            timeChangeErrorMessage = ScheduleBlockTimeChangeText.message(
                ScheduleBlockTimeChangeError.startsBeforeNow
            )
            return
        }
        let request = ScheduleBlockTimeChangeRequest(
            blockID: item.block.id,
            expectedUpdatedAt: item.block.updatedAt,
            schedule: schedule
        )
        isSavingTime = true
        Task { @MainActor in
            defer { isSavingTime = false }
            do {
                switch try await changeTime.submit(request) {
                case .saved:
                    finishTimeChange()
                case .review(let review):
                    pendingTimeChange = PendingTimeChange(request: request, review: review)
                }
            } catch {
                timeChangeErrorMessage = ScheduleBlockTimeChangeText.message(error)
            }
        }
    }

    private func confirmTimeChange() {
        guard !isSavingTime, let changeTime, let pending = pendingTimeChange else { return }
        pendingTimeChange = nil
        isSavingTime = true
        Task { @MainActor in
            defer { isSavingTime = false }
            do {
                try await changeTime.confirm(pending.request, pending.review)
                finishTimeChange()
            } catch {
                timeChangeErrorMessage = ScheduleBlockTimeChangeText.message(error)
            }
        }
    }

    /// Gives the 메모 the days picked and closes the detail, as a time change does.
    private func saveMemoDates() {
        guard !isSavingTime, let changeMemoDates, let dates = memoDateRange else { return }
        isSavingTime = true
        let block = item.block
        Task { @MainActor in
            defer { isSavingTime = false }
            do {
                _ = try await changeMemoDates(block, dates, now())
                finishTimeChange()
            } catch {
                timeChangeErrorMessage = Self.memoDatesMessage(error)
            }
        }
    }

    private func finishTimeChange() {
        isEditingTime = false
        onChanged()
        dismiss()
    }

    private static func memoDatesMessage(_ error: Error) -> String {
        if case .staleScheduleBlock? = error as? ScheduleServiceError {
            return "그사이 메모가 바뀌었어요. 상세를 다시 열어 주세요."
        }
        return "날짜를 바꾸지 못했어요. 다시 시도해 주세요."
    }

    private func rangeText(_ schedule: DirectScheduleWriteValues) -> String {
        let locale = Locale(identifier: "ko_KR")
        let day = schedule.plannedStart.formatted(
            .dateTime.month().day().weekday(.abbreviated).locale(locale)
        )
        let start = schedule.plannedStart.formatted(.dateTime.hour().minute().locale(locale))
        let end = schedule.plannedEnd.formatted(.dateTime.hour().minute().locale(locale))
        let crossesDay = !calendar.isDate(schedule.plannedStart, inSameDayAs: schedule.plannedEnd)
        return "\(day) \(start)–\(crossesDay ? "다음 날 " : "")\(end)"
    }

    /// Moves the block's owner to the 카테고리 picked, and keeps the detail open on the block as it is
    /// stored after it. A failed change leaves the block as it was and says so.
    private func pickCategory(_ lifeAreaID: UUID) {
        guard !isChangingCategory, let changeCategory, lifeAreaID != item.block.lifeAreaID else { return }
        isChangingCategory = true
        let block = item.block
        Task { @MainActor in
            defer { isChangingCategory = false }
            do {
                let changed = try await changeCategory.change(block, lifeAreaID, now())
                let area = categoryChoices?.first { $0.id == changed.lifeAreaID }
                item = ScheduleCalendarBlockPresentation(
                    block: changed,
                    execution: item.execution,
                    categoryColor: area?.color,
                    categorySymbolName: area?.symbolName
                )
                changedItem = true
            } catch {
                categoryErrorMessage = (error as? DomainValidationError).map(DomainErrorPresentation.message(for:))
                    ?? DomainErrorPresentation.genericSaveFailure
            }
        }
    }

    /// Gives the block's task or routine the name typed, and keeps the detail open on the block as it
    /// is stored after it. A refused name leaves the name as it was, and the answer is why, in the words
    /// of the owner's own editor; nil is a name the block has now, or had already.
    private func renameItem(_ name: String) async -> String? {
        guard let rename, name != item.block.title else { return nil }
        do {
            let renamed = try await rename.rename(item.block, name, now())
            item = ScheduleCalendarBlockPresentation(
                block: renamed,
                execution: item.execution,
                categoryColor: item.categoryColor,
                categorySymbolName: item.categorySymbolName
            )
            changedItem = true
            return nil
        } catch let error as DomainValidationError {
            if case .routine? = ScheduleBlockOwner(item.block) {
                return RoutineErrorPresentation.message(for: error)
            }
            return DomainErrorPresentation.message(for: error)
        } catch ScheduleServiceError.scheduleTitleMustNotBeEmpty {
            // A 메모's own name, as an owner's editor says it of its name.
            return "메모 제목을 입력해 주세요."
        } catch {
            return DomainErrorPresentation.genericSaveFailure
        }
    }

    private func releasePinnedPlan() {
        guard !isReleasing, let releasePin else { return }
        isReleasing = true
        let blockID = item.block.id
        let expectedUpdatedAt = item.block.updatedAt
        Task {
            do {
                try await releasePin(blockID, expectedUpdatedAt)
                guard !Task.isCancelled else { return }
                isReleasing = false
                onChanged()
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                isReleasing = false
                releaseErrorMessage = "계획이 바뀌었을 수 있어요. 캘린더를 다시 불러온 뒤 시도해 주세요."
            }
        }
    }

    private func cancel() {
        guard !isCancelling, let cancelPlan else { return }
        isCancelling = true
        let blockID = item.block.id
        let expectedUpdatedAt = item.block.updatedAt
        Task {
            do {
                try await cancelPlan(blockID, expectedUpdatedAt)
                guard !Task.isCancelled else { return }
                isCancelling = false
                onChanged()
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                isCancelling = false
                cancellationErrorMessage = item.isMemo
                    ? "메모가 바뀌었을 수 있어요. 캘린더를 다시 불러온 뒤 시도해 주세요."
                    : "계획이 바뀌었을 수 있어요. 캘린더를 다시 불러온 뒤 시도해 주세요."
            }
        }
    }

    private var dateText: String {
        // A 메모's planned end is the next midnight, so its own dates come from its date keys.
        if item.isMemo {
            return ScheduleCalendarPresentationText.memoDates(item, calendar: calendar)
        }
        let start = ScheduleCalendarPresentationText.dateTitle(
            item.block.plannedStart,
            calendar: calendar
        )
        let end = ScheduleCalendarPresentationText.dateTitle(
            item.block.plannedEnd,
            calendar: calendar
        )
        return start == end ? start : "\(start) – \(end)"
    }

    private func durationText(_ seconds: Int) -> String {
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)분" }
        return "\(minutes / 60)시간 \(minutes % 60)분"
    }
}

/// The title of a block's detail while it is renamed: a field in the title's own place and type, with
/// the keyboard up and the cursor at the end, and 취소 and 저장 under it.
private struct ScheduleBlockTitleEditor: View {
    /// Saves the name. The answer is why it was refused, or nil once the block has it.
    let save: @MainActor (String) async -> String?
    let end: @MainActor () -> Void

    @State private var title: String
    @State private var refusal: String?
    @State private var isSaving = false
    @FocusState private var isFocused: Bool

    init(
        title: String,
        save: @escaping @MainActor (String) async -> String?,
        end: @escaping @MainActor () -> Void
    ) {
        self.save = save
        self.end = end
        _title = State(initialValue: title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("이름", text: $title)
                .font(.marune(.title2, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.text)
                .submitLabel(.done)
                .focused($isFocused)
                .onSubmit(submit)
                .onChange(of: title) { refusal = nil }
                .accessibilityIdentifier("scheduleCalendar.detail.titleEditor.field")
            if let refusal {
                Text(refusal)
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("scheduleCalendar.detail.titleEditor.error")
            }
            HStack(spacing: 8) {
                Button(action: close) {
                    controlLabel("취소", color: MaruneVisualFoundation.secondary)
                }
                .accessibilityIdentifier("scheduleCalendar.detail.titleEditor.cancel")
                Button(action: submit) {
                    controlLabel("저장", color: MaruneVisualFoundation.amber)
                }
                .accessibilityIdentifier("scheduleCalendar.detail.titleEditor.save")
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
        }
        .onAppear { isFocused = true }
    }

    private func controlLabel(_ word: String, color: Color) -> some View {
        Text(word)
            .font(.marune(.subheadline, weight: .semibold))
            .foregroundStyle(color)
            .frame(minWidth: 44, minHeight: 36, alignment: .leading)
            .contentShape(Rectangle())
    }

    private func submit() {
        guard !isSaving else { return }
        isSaving = true
        Task { @MainActor in
            let answer = await save(title)
            isSaving = false
            guard let answer else {
                close()
                return
            }
            refusal = answer
            // The keyboard's return took the keyboard away.
            isFocused = true
            UIAccessibility.post(notification: .announcement, argument: answer)
        }
    }

    private func close() {
        isFocused = false
        end()
    }
}
