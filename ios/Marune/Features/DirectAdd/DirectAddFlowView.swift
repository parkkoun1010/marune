import SwiftData
import SwiftUI

struct DirectAddPendingScheduleReview {
    let review: DirectScheduleConflictReview
    let mutation: DirectAddScheduleMutationPayload
    let scheduleTitle: String
    let conflictingPlanTitles: [String]
    var lifeFrameTitles: [String] = []
    /// With a usual week, the question a new 일정 asks before it pushes plans out (USUAL_WEEK_PLAN §2.2).
    var usualWeek: DirectAddUsualWeekReview? = nil
}

struct DirectAddUsualWeekReview {
    let lifeFrames: DirectScheduleConflictReview?
    let overlap: UsualWeekScheduleOverlap
}

private struct DirectAddLoadedConflictContext {
    let authority: DirectScheduleConflictContext
    let titlesByBlockID: [UUID: String]
    let labelsByPatternID: [UUID: String]
}

struct DirectAddFlowView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @Query(sort: \LifeArea.sortOrder) private var queriedAreas: [LifeArea]
    @Query(sort: \Project.sortOrder) private var queriedProjects: [Project]
    @Query(sort: \Routine.sortOrder) private var queriedRoutines: [Routine]
    @Query(sort: \WorkItem.sortOrder) private var queriedWorkItems: [WorkItem]
    @Query(sort: \ActivityCategory.sortOrder) private var queriedCategories: [ActivityCategory]

    let scheduleStore: ScheduleStoreActor
    let planningDataSource: PlanningCommandDataSource
    let operationalGate: OperationalRealityGate
    let planningInteractionSession: PlanningInteractionSession?
    let calendar: Calendar
    let now: @Sendable () -> Date
    let onPlanAdjustmentRequested: () -> Void
    /// The sheet was opened at 일정 on a time or at 메모 on days, so what is left to type is its name.
    private let opensOnTime: Bool

    @State private var session = DirectAddSessionDraft()
    @State private var lifeFrameDraft = LifeFrameNewItemDraft()
    @State private var activePeriod: FirstRunActivePeriodEditorState
    @State private var showsInlineArea = false
    @State private var inlineAreaName = ""
    @State private var errorMessage: String?
    @State private var successMessage: String?
    @State private var createdPlanningTarget: PlanningInteractionTarget?
    @State private var showsPlanningRequest = false
    @State private var pendingScheduleReview: DirectAddPendingScheduleReview?
    @State private var scheduleNeedsAdjustment = false
    /// The plans the saved 일정 pushed out, and the 일정 while its 6-second 되돌리기 lasts (§1.5).
    @State private var pushedOutCount = 0
    @State private var undoableScheduleID: UUID?
    @State private var isSubmitting = false
    /// Whether the form on screen is the one the sheet was opened at, so that there is no menu of kinds
    /// behind it. `backToMenu()` clears it: a kind picked from the menu goes back to the menu.
    @State private var opensAtKind: Bool
    @FocusState private var isNameFocused: Bool

    /// `initialKind` opens the editor of that kind at once, as the 관리 list of a kind does. That form
    /// is the first screen of the sheet, so its leading button closes the sheet (닫기), where a form
    /// picked from the menu of kinds has 이전 back to the menu. `initialInterval` is the time an 일정
    /// opens on and the days a 메모 does (박건, 2026-12-03), with the keyboard in its name.
    init(
        scheduleStore: ScheduleStoreActor,
        planningDataSource: PlanningCommandDataSource,
        operationalGate: OperationalRealityGate,
        planningInteractionSession: PlanningInteractionSession? = nil,
        initialKind: DirectAddKind? = nil,
        initialInterval: DateInterval? = nil,
        calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = { Date() },
        onPlanAdjustmentRequested: @escaping () -> Void = {}
    ) {
        self.scheduleStore = scheduleStore
        self.planningDataSource = planningDataSource
        self.operationalGate = operationalGate
        self.planningInteractionSession = planningInteractionSession
        self.calendar = calendar
        self.now = now
        self.onPlanAdjustmentRequested = onPlanAdjustmentRequested
        opensOnTime = (initialKind == .schedule || initialKind == .memo) && initialInterval != nil
        _activePeriod = State(initialValue: .fresh(referenceNow: now(), calendar: calendar))
        _opensAtKind = State(initialValue: initialKind != nil)
        if let initialKind {
            var draft = DirectAddSessionDraft()
            draft.begin(
                initialKind,
                referenceDate: now(),
                interval: initialInterval,
                calendar: calendar
            )
            _session = State(initialValue: draft)
        }
    }

    private var activeAreas: [LifeArea] {
        queriedAreas.filter { $0.archivedAt == nil }
    }

    private var activeProjects: [Project] {
        queriedProjects.filter {
            $0.archivedAt == nil && $0.classification.isOpen
                && $0.lifeArea?.archivedAt == nil
        }
    }

    /// The active 카테고리 as the picker with 없음 lists them.
    private var optionalAreaOptions: [LifeAreaListEntry] {
        activeAreas.map {
            LifeAreaListEntry(
                id: $0.id,
                name: $0.name,
                isArchived: false,
                color: $0.colorHex.flatMap(LifeAreaColor.init(hex:)),
                symbolName: $0.symbolName
            )
        }
    }

    /// The active 세부 카테고리 of a 카테고리, in their order.
    private func activeCategories(in areaID: UUID?) -> [ActivityCategory] {
        guard let areaID else { return [] }
        return queriedCategories
            .filter { $0.archivedAt == nil && $0.lifeArea?.id == areaID }
            .sorted {
                ($0.sortOrder, $0.createdAt, $0.id.uuidString) < ($1.sortOrder, $1.createdAt, $1.id.uuidString)
            }
    }

    private var activeRoutines: [Routine] {
        queriedRoutines.filter { $0.archivedAt == nil && $0.lifeArea?.archivedAt == nil }
    }

    private var schedulableWorkItems: [WorkItem] {
        DirectAddExistingItems.offered(queriedWorkItems)
    }

    /// Whether the leading button closes the sheet: on the menu of kinds, and on the form the sheet
    /// was opened at. A schedule conflict review goes back to its form, so there it never closes and
    /// reads 이전, on either path.
    private var leadingButtonClosesSheet: Bool {
        pendingScheduleReview == nil && (session.selectedKind == nil || opensAtKind)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                MaruneBackground()
                Group {
                    if let pendingScheduleReview {
                        scheduleConflictReview(pendingScheduleReview)
                    } else if let successMessage {
                        successView(successMessage)
                    } else if let kind = session.selectedKind {
                        editor(for: kind)
                    } else {
                        menu
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(leadingButtonClosesSheet ? "닫기" : "이전") {
                        if leadingButtonClosesSheet {
                            dismiss()
                        } else if pendingScheduleReview != nil {
                            pendingScheduleReview = nil
                        } else {
                            backToMenu()
                        }
                    }
                    .foregroundStyle(MaruneVisualFoundation.lavender)
                    .disabled(isSubmitting)
                    .accessibilityIdentifier("directAdd.back")
                }
            }
            .navigationDestination(isPresented: $showsPlanningRequest) {
                if let planningInteractionSession {
                    PlanningInteractionRequestView(
                        session: planningInteractionSession,
                        calendar: calendar,
                        now: now,
                        onProposalReady: { dismiss() }
                    )
                }
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .tint(MaruneVisualFoundation.amber)
        .sheet(isPresented: $showsInlineArea) { inlineAreaSheet }
        .onAppear {
            if opensOnTime { isNameFocused = true }
        }
    }

    private var menu: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("무엇을 추가할까요?")
                        .font(.marune(.title2, weight: .bold))
                        .foregroundStyle(MaruneVisualFoundation.text)
                }
                .padding(.horizontal, 4)

                VStack(spacing: 8) {
                    ForEach(DirectAddKind.allCases) { kind in
                        if kind == .lifeFrame {
                            Divider()
                                .overlay(MaruneVisualFoundation.border)
                                .padding(.vertical, 4)
                        }
                        Button {
                            begin(kind)
                        } label: {
                            DirectAddMenuRow(kind: kind)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("directAdd.menu.\(kind.rawValue)")
                    }
                }
            }
            .padding(20)
        }
        .accessibilityIdentifier("directAdd.menu")
    }

    @ViewBuilder
    private func editor(for kind: DirectAddKind) -> some View {
        switch kind {
        case .schedule: scheduleEditor
        case .memo: memoEditor
        case .task: taskEditor
        case .project: projectEditor
        case .routine: routineEditor
        case .lifeFrame: lifeFrameEditor
        }
    }

    private var scheduleEditor: some View {
        DirectAddEditorScaffold(
            title: "일정 추가",
            subtitle: "날짜와 시간이 정해진 일을 적어요.",
            errorMessage: errorMessage,
            isSubmitting: isSubmitting,
            canSubmit: canSubmitSchedule,
            submitIdentifier: "directAdd.schedule.submit",
            submit: submitSchedule
        ) {
            DirectAddPillSelector(
                values: [("새 일정", false), ("기존 항목", true)],
                selection: Binding(
                    get: { session.schedule.source != .new },
                    set: {
                        session.schedule.source = $0 ? existingSourceDefault() : .new
                    }
                ),
                identifier: "directAdd.schedule.sourceMode"
            )

            if session.schedule.source == .new {
                MaruneTextInput(
                    title: "일정 이름",
                    placeholder: "예: 병원 진료",
                    text: $session.schedule.title,
                    accessibilityIdentifier: "directAdd.schedule.title",
                    focus: $isNameFocused
                )
                exactScheduleTimeFields
                DirectAddProjectPicker(
                    projects: activeProjects,
                    selection: Binding(
                        get: { session.schedule.projectID },
                        set: { session.schedule.selectProject(projectLink($0)) }
                    ),
                    allowsNone: true,
                    identifier: "directAdd.schedule.project"
                )
                areaPicker(
                    selection: $session.schedule.lifeAreaID,
                    lockedTo: selectedProject(session.schedule.projectID)?.lifeArea?.id,
                    lockedNoteIdentifier: "directAdd.area.inherited"
                )
                optionalDuration(
                    title: "전체 필요한 시간 정하기",
                    value: $session.schedule.estimatedMinutes,
                    identifier: "directAdd.schedule.effort"
                )
            } else {
                existingScheduleSourcePicker
                exactScheduleTimeFields
            }
        }
        .accessibilityIdentifier("directAdd.editor.schedule")
    }

    private var existingScheduleSourcePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("일정을 잡을 항목")
                .font(.marune(.subheadline, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.text)
            if schedulableWorkItems.isEmpty && activeRoutines.isEmpty {
                Text("아직 일정을 잡을 할 일이나 루틴이 없어요.")
                    .font(.marune(.subheadline))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                    .padding(.vertical, 10)
            }
            ForEach(schedulableWorkItems) { item in
                DirectAddSelectableRow(
                    title: item.title,
                    subtitle: item.project.map { "프로젝트 · \($0.title)" } ?? "할 일",
                    selected: session.schedule.source == .workItem(item.id),
                    identifier: "directAdd.schedule.source.work.\(item.id)"
                ) {
                    session.schedule.source = .workItem(item.id)
                }
            }
            ForEach(activeRoutines) { routine in
                DirectAddSelectableRow(
                    title: routine.title,
                    subtitle: "루틴 · \(routine.lifeArea?.name ?? "")",
                    selected: session.schedule.source == .routine(routine.id),
                    identifier: "directAdd.schedule.source.routine.\(routine.id)"
                ) {
                    session.schedule.source = .routine(routine.id)
                }
            }
            if let inherited = selectedScheduleAreaName {
                Label("카테고리 · \(inherited)", systemImage: "link")
                    .font(.marune(.caption, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.lavender)
            }
        }
    }

    private var exactScheduleTimeFields: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 12) {
                DatePicker(
                    "날짜",
                    selection: $session.schedule.date,
                    displayedComponents: .date
                )
                .foregroundStyle(MaruneVisualFoundation.text)
                .environment(\.colorScheme, .dark)
                .accessibilityIdentifier("directAdd.schedule.date")
                // Quarter hours (step 1 S12), with the identifiers First Run's clock gave them.
                HStack(spacing: 10) {
                    QuarterHourClockPicker(
                        title: "시작",
                        minute: Binding(
                            get: { session.schedule.startMinute },
                            set: { session.schedule.moveStart(to: $0) }
                        ),
                        identifier: "firstRun.clock.시작"
                    )
                    QuarterHourClockPicker(
                        title: "종료",
                        minute: $session.schedule.endMinute,
                        identifier: "firstRun.clock.종료"
                    )
                }
                Text("종료가 시작보다 이르면 다음 날로 이어져요.")
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
        }
    }

    /// A 메모 (박건, 2026-12-03): what a day, or a run of days, is. It has no time and takes none.
    private var memoEditor: some View {
        DirectAddEditorScaffold(
            title: "메모 추가",
            errorMessage: errorMessage,
            isSubmitting: isSubmitting,
            canSubmit: canSubmitMemo,
            incompleteHint: "이름을 입력해 주세요.",
            submitIdentifier: "directAdd.memo.submit",
            submit: submitMemo
        ) {
            MaruneTextInput(
                title: "이름",
                placeholder: "예: 엄마 생신",
                text: $session.memo.title,
                accessibilityIdentifier: "directAdd.memo.title",
                focus: $isNameFocused
            )
            memoDateFields
            if !activeAreas.isEmpty {
                LifeFrameCategoryPicker(
                    options: optionalAreaOptions,
                    selection: $session.memo.lifeAreaID,
                    identifier: "directAdd.memo.category"
                )
            }
        }
        .accessibilityIdentifier("directAdd.editor.memo")
    }

    private var memoDateFields: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 12) {
                DatePicker(
                    "시작 날짜",
                    selection: Binding(
                        get: { session.memo.firstDay },
                        set: { session.memo.moveFirstDay(to: $0, calendar: calendar) }
                    ),
                    displayedComponents: .date
                )
                .accessibilityLabel("시작 날짜")
                .accessibilityIdentifier("directAdd.memo.first")
                DatePicker(
                    "종료 날짜",
                    selection: Binding(
                        get: { session.memo.lastDay },
                        set: { session.memo.moveLastDay(to: $0, calendar: calendar) }
                    ),
                    in: session.memo.firstDay...,
                    displayedComponents: .date
                )
                .accessibilityLabel("종료 날짜")
                .accessibilityIdentifier("directAdd.memo.last")
            }
            .foregroundStyle(MaruneVisualFoundation.text)
            .environment(\.colorScheme, .dark)
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
        }
    }

    private var taskEditor: some View {
        DirectAddEditorScaffold(
            title: "할 일 추가",
            subtitle: "한 번 하면 끝나는 일을 적어요.",
            errorMessage: errorMessage,
            isSubmitting: isSubmitting,
            canSubmit: canSubmitTask,
            submitIdentifier: "directAdd.task.submit",
            submit: submitTask
        ) {
            MaruneTextInput(
                title: "할 일",
                placeholder: "예: 지원서 제출",
                text: $session.task.title,
                accessibilityIdentifier: "directAdd.task.title"
            )
            DirectAddProjectPicker(
                projects: activeProjects,
                selection: Binding(
                    get: { session.task.projectID },
                    set: { session.task.selectProject(projectLink($0)) }
                ),
                allowsNone: true,
                identifier: "directAdd.task.project"
            )
            let taskProject = selectedProject(session.task.projectID)
            areaPicker(
                selection: Binding(
                    get: { session.task.lifeAreaID },
                    set: { id in
                        if id != session.task.lifeAreaID { session.task.activityCategoryID = nil }
                        session.task.lifeAreaID = id
                    }
                ),
                lockedTo: taskProject?.lifeArea?.id,
                lockedNoteIdentifier: "directAdd.area.inherited"
            )
            // A 할 일 of a project takes the project's 세부 카테고리 too, so the choice is for one without.
            if taskProject == nil {
                categoryPicker(
                    in: session.task.lifeAreaID,
                    selection: $session.task.activityCategoryID,
                    identifier: "directAdd.task.category"
                )
            }
            deadlineEditor
            optionalDuration(
                title: "필요한 시간 정하기",
                value: $session.task.estimatedMinutes,
                identifier: "directAdd.task.effort"
            )
        }
        .accessibilityIdentifier("directAdd.editor.task")
    }

    private var deadlineEditor: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 12) {
                Text("마감")
                    .font(.marune(.subheadline, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.text)
                DirectAddPillSelector(
                    values: [("없음", DirectAddDeadlineMode.none),
                             ("날짜만", .dateOnly),
                             ("정확한 일시", .exactDateTime)],
                    selection: $session.task.deadlineMode,
                    identifier: "directAdd.task.deadlineMode"
                )
                if session.task.deadlineMode != .none {
                    DatePicker(
                        session.task.deadlineMode == .dateOnly ? "마감 날짜" : "마감 일시",
                        selection: $session.task.deadlineDate,
                        displayedComponents: session.task.deadlineMode == .dateOnly
                            ? [.date] : [.date, .hourAndMinute]
                    )
                    .foregroundStyle(MaruneVisualFoundation.text)
                    .environment(\.colorScheme, .dark)
                    .accessibilityIdentifier("directAdd.task.deadline")
                }
            }
        }
    }

    private var projectEditor: some View {
        DirectAddEditorScaffold(
            title: "프로젝트 추가",
            subtitle: "끝이 있는 큰 일을 적어요.",
            errorMessage: errorMessage,
            isSubmitting: isSubmitting,
            canSubmit: canSubmitProject,
            submitIdentifier: "directAdd.project.submit",
            submit: submitProject
        ) {
            MaruneTextInput(
                title: "프로젝트",
                placeholder: "예: 취업 포트폴리오 완성하기",
                text: $session.project.title,
                accessibilityIdentifier: "directAdd.project.title"
            )
            areaPicker(selection: Binding(
                get: { session.project.lifeAreaID },
                set: { id in
                    if id != session.project.lifeAreaID { session.project.activityCategoryID = nil }
                    session.project.lifeAreaID = id
                }
            ))
            categoryPicker(
                in: session.project.lifeAreaID,
                selection: $session.project.activityCategoryID,
                identifier: "directAdd.project.category"
            )
        }
        .accessibilityIdentifier("directAdd.editor.project")
    }

    private var routineEditor: some View {
        DirectAddEditorScaffold(
            title: "루틴 추가",
            subtitle: "꾸준히 하고 싶은 일을 적어요.",
            errorMessage: errorMessage,
            isSubmitting: isSubmitting,
            canSubmit: canSubmitRoutine,
            submitIdentifier: "directAdd.routine.submit",
            submit: submitRoutine
        ) {
            MaruneTextInput(
                title: "루틴",
                placeholder: "예: 운동",
                text: $session.routine.title,
                accessibilityIdentifier: "directAdd.routine.title"
            )
            // The project comes before the 카테고리, as in the routine editor (2026-11-21).
            let projectOptions = ProjectLinkEntry.options(in: ProjectLinkEntry.list(queriedProjects), current: nil)
            if !projectOptions.isEmpty {
                LifeFrameProjectPicker(
                    options: projectOptions,
                    selection: session.routine.projectID,
                    identifier: "directAdd.routine.project"
                ) { session.routine.selectProject($0) }
            }
            areaPicker(
                selection: $session.routine.lifeAreaID,
                lockedTo: ProjectLinkEntry.lockedLifeAreaID(of: session.routine.projectID, in: projectOptions),
                lockedNote: "프로젝트의 카테고리와 세부 카테고리를 따라요."
            )
            MaruneSurface {
                VStack(alignment: .leading, spacing: 12) {
                    Text("목표 횟수")
                        .font(.marune(.subheadline, weight: .semibold))
                        .foregroundStyle(MaruneVisualFoundation.text)
                    DirectAddFrequencyPicker(
                        value: $session.routine.desiredOccurrencesPerWeek,
                        identifier: "directAdd.routine.desired"
                    )
                    Toggle(
                        "최소 횟수 정하기",
                        isOn: Binding(
                            get: { session.routine.minimumOccurrencesPerWeek != nil },
                            set: { enabled in
                                session.routine.minimumOccurrencesPerWeek = enabled
                                    ? min(2, session.routine.desiredOccurrencesPerWeek) : nil
                            }
                        )
                    )
                    .tint(MaruneVisualFoundation.amber)
                    .foregroundStyle(MaruneVisualFoundation.text)
                    .accessibilityIdentifier("directAdd.routine.minimum.toggle")
                    if session.routine.minimumOccurrencesPerWeek != nil {
                        DirectAddFrequencyPicker(
                            value: Binding(
                                get: { session.routine.minimumOccurrencesPerWeek ?? 1 },
                                set: { session.routine.minimumOccurrencesPerWeek = $0 }
                            ),
                            upperBound: session.routine.desiredOccurrencesPerWeek,
                            prefix: "최소 ",
                            identifier: "directAdd.routine.minimum"
                        )
                    }
                }
            }
            optionalDuration(
                title: "한 번에 걸리는 시간 정하기",
                value: $session.routine.durationMinutes,
                identifier: "directAdd.routine.duration"
            )
        }
        .accessibilityIdentifier("directAdd.editor.routine")
    }

    /// One form for every 보호 일정 item: a name, 고정 or 유동, and days and times. An item named
    /// 수면 is sleep, whose days are nights; kind and treatment follow from the name and level.
    private var lifeFrameEditor: some View {
        DirectAddEditorScaffold(
            title: "보호 일정",
            subtitle: "계획에서 먼저 비워 두는 시간이에요.",
            errorMessage: errorMessage,
            isSubmitting: isSubmitting,
            canSubmit: canSubmitLifeFrame,
            incompleteHint: "이름을 입력하고 요일과 시간을 정해 주세요.",
            submitIdentifier: "directAdd.lifeFrame.submit",
            submit: submitLifeFrame
        ) {
            MaruneTextInput(
                title: "이름",
                placeholder: "예: 수업, 저녁, 수면",
                text: $lifeFrameDraft.label,
                accessibilityIdentifier: "directAdd.lifeFrame.title"
            )
            VStack(alignment: .leading, spacing: 8) {
                FirstRunPillSelector(
                    values: LifeFrameLevel.allCases.map { ($0.title, $0) },
                    selection: $lifeFrameDraft.level
                )
                Text(lifeFrameDraft.levelNote)
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                    .accessibilityIdentifier("directAdd.lifeFrame.levelNote")
            }
            if lifeFrameDraft.offersTimeBand {
                MaruneSurface {
                    Toggle("시간대 정하기", isOn: $lifeFrameDraft.choosesTimeBand)
                        .tint(MaruneVisualFoundation.amber)
                        .foregroundStyle(MaruneVisualFoundation.text)
                        .accessibilityIdentifier("directAdd.lifeFrame.timeBand")
                }
            }
            FirstRunDayGroupEditor(
                draft: $lifeFrameDraft.dayPattern,
                startTitle: lifeFrameDraft.isSleep ? "자는 시간" : "시작",
                endTitle: lifeFrameDraft.isSleep ? "일어나는 시간" : "종료",
                allowsTravelRows: lifeFrameDraft.level == .fixed && !lifeFrameDraft.isSleep,
                rowsAreRanges: lifeFrameDraft.level == .flexible,
                rowsHaveTimeBand: lifeFrameDraft.hasTimeBand,
                dayNote: lifeFrameDraft.isSleep ? LifeFrameKindRule.sleepNightNote : nil
            )
            let projectOptions = ProjectLinkEntry.options(in: ProjectLinkEntry.list(queriedProjects), current: nil)
            if !projectOptions.isEmpty {
                LifeFrameProjectPicker(
                    options: projectOptions,
                    selection: lifeFrameDraft.projectID,
                    identifier: "directAdd.lifeFrame.project"
                ) { lifeFrameDraft.selectProject($0) }
            }
            if !activeAreas.isEmpty {
                LifeFrameCategoryPicker(
                    options: optionalAreaOptions,
                    selection: $lifeFrameDraft.lifeAreaID,
                    identifier: "directAdd.lifeFrame.category",
                    lockedTo: ProjectLinkEntry.lockedLifeAreaID(of: lifeFrameDraft.projectID, in: projectOptions)
                )
            }
            if !lifeFrameDraft.isSleep {
                activePeriodEditor
            }
        }
        .accessibilityIdentifier("directAdd.editor.lifeFrame")
    }

    private var activePeriodEditor: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 12) {
                Toggle("기간 정하기", isOn: $activePeriod.enabled)
                    .tint(MaruneVisualFoundation.amber)
                    .foregroundStyle(MaruneVisualFoundation.text)
                if activePeriod.enabled {
                    DatePicker("시작일", selection: $activePeriod.startDate, displayedComponents: .date)
                    DatePicker("종료일", selection: $activePeriod.endDate, displayedComponents: .date)
                }
            }
            .environment(\.colorScheme, .dark)
            .foregroundStyle(MaruneVisualFoundation.text)
        }
    }

    private var inlineAreaSheet: some View {
        NavigationStack {
            ZStack {
                MaruneBackground()
                VStack(spacing: 18) {
                    MaruneTextInput(
                        title: "새 카테고리",
                        placeholder: "예: 창작, 연구, 여행",
                        text: $inlineAreaName,
                        accessibilityIdentifier: "directAdd.area.new.name"
                    )
                    Button("이 카테고리 만들기") { createInlineArea() }
                        .buttonStyle(MarunePrimaryButtonStyle())
                        .disabled(inlineAreaName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(inlineAreaName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.45 : 1)
                        .accessibilityIdentifier("directAdd.area.new.submit")
                    Spacer()
                }
                .padding(20)
            }
            .navigationTitle("새 카테고리 만들기")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("취소") { showsInlineArea = false }
                        .foregroundStyle(MaruneVisualFoundation.lavender)
                }
            }
        }
        .presentationDetents([.medium])
        .presentationBackground(MaruneVisualFoundation.deep)
        .preferredColorScheme(.dark)
    }

    private func areaPicker(
        selection: Binding<UUID?>,
        lockedTo: UUID? = nil,
        lockedNote: String = "프로젝트의 카테고리를 따라요.",
        lockedNoteIdentifier: String = "directAdd.area.followsProject"
    ) -> some View {
        DirectAddAreaPicker(
            areas: activeAreas,
            selection: selection,
            lockedTo: lockedTo,
            lockedNote: lockedNote,
            lockedNoteIdentifier: lockedNoteIdentifier,
            create: {
                inlineAreaName = ""
                showsInlineArea = true
            }
        )
    }

    /// Shown only when the 카테고리 has active 세부 카테고리.
    @ViewBuilder
    private func categoryPicker(
        in areaID: UUID?,
        selection: Binding<UUID?>,
        identifier: String
    ) -> some View {
        let categories = activeCategories(in: areaID)
        if !categories.isEmpty {
            DirectAddCategoryPicker(
                categories: categories,
                selection: selection,
                identifier: identifier
            )
        }
    }

    private func optionalDuration(
        title: String,
        value: Binding<Int?>,
        identifier: String
    ) -> some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(
                    title,
                    isOn: Binding(
                        get: { value.wrappedValue != nil },
                        set: { value.wrappedValue = $0 ? 60 : nil }
                    )
                )
                .tint(MaruneVisualFoundation.amber)
                .foregroundStyle(MaruneVisualFoundation.text)
                .accessibilityIdentifier("\(identifier).toggle")
                if value.wrappedValue != nil {
                    // Quarter hours (step 1 S12): 0시간 00분 is the least length, 15분.
                    QuarterHourDurationPicker(
                        title: "시간",
                        minutes: Binding(
                            get: { value.wrappedValue ?? 60 },
                            set: { value.wrappedValue = max(QuarterHourChoices.unitMinutes, $0) }
                        ),
                        allowsZero: false,
                        maximumHours: 12,
                        identifier: identifier
                    )
                }
            }
        }
    }

    private func successView(_ message: String) -> some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 58))
                .foregroundStyle(MaruneVisualFoundation.success)
            Text(message)
                .font(.marune(.title3, weight: .bold))
                .foregroundStyle(MaruneVisualFoundation.text)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("directAdd.success")
            if pushedOutCount > 0 {
                Text("계획 \(pushedOutCount)개가 빠졌어요")
                    .font(.marune(.headline))
                    .foregroundStyle(MaruneVisualFoundation.text)
                    .accessibilityIdentifier("directAdd.schedule.pushedOut")
                Button("이번 주 맞춰 보기") {
                    onPlanAdjustmentRequested()
                }
                .buttonStyle(MarunePrimaryButtonStyle())
                .accessibilityIdentifier("directAdd.schedule.openWeekBalance")
                if undoableScheduleID != nil {
                    Button("되돌리기") { undoSchedule() }
                        .buttonStyle(MaruneSecondaryButtonStyle())
                        .accessibilityIdentifier("directAdd.schedule.undo")
                }
                Button("완료") { dismiss() }
                    .foregroundStyle(MaruneVisualFoundation.lavender)
                    .accessibilityIdentifier("directAdd.success.done")
            } else if scheduleNeedsAdjustment {
                Text("겹치는 계획이 있어요")
                    .font(.marune(.headline))
                    .foregroundStyle(MaruneVisualFoundation.text)
                    .accessibilityIdentifier("directAdd.schedule.adjustmentNeeded")
                Button("옮길 계획 보기") {
                    onPlanAdjustmentRequested()
                }
                .buttonStyle(MarunePrimaryButtonStyle())
                .accessibilityIdentifier("directAdd.schedule.viewAdjustment")
                Button("나중에") { dismiss() }
                    .foregroundStyle(MaruneVisualFoundation.lavender)
                    .accessibilityIdentifier("directAdd.schedule.adjustmentLater")
            } else if let target = createdPlanningTarget,
               let planningInteractionSession {
                Button("시간 잡기") {
                    planningInteractionSession.begin(target: target)
                    showsPlanningRequest = true
                }
                .buttonStyle(MarunePrimaryButtonStyle())
                .accessibilityIdentifier("directAdd.success.findTime")
                Button("나중에") { dismiss() }
                    .foregroundStyle(MaruneVisualFoundation.lavender)
                    .accessibilityIdentifier("directAdd.success.later")
            } else {
                Button("하나 더 추가") { backToMenu() }
                    .buttonStyle(MarunePrimaryButtonStyle())
                    .accessibilityIdentifier("directAdd.success.another")
                Button("완료") { dismiss() }
                    .foregroundStyle(MaruneVisualFoundation.lavender)
                    .accessibilityIdentifier("directAdd.success.done")
            }
            Spacer()
        }
        .padding(24)
        .task(id: undoableScheduleID) {
            guard undoableScheduleID != nil else { return }
            try? await Task.sleep(for: .seconds(6))
            undoableScheduleID = nil
        }
    }

    private func scheduleConflictReview(
        _ pending: DirectAddPendingScheduleReview
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(pending.conflictingPlanTitles.isEmpty ? "보호 일정과 겹쳐요" : "겹치는 계획")
                    .font(.marune(.title2, weight: .bold))
                    .foregroundStyle(MaruneVisualFoundation.text)

                MaruneSurface {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("새 일정")
                            .font(.marune(.caption, weight: .semibold))
                            .foregroundStyle(MaruneVisualFoundation.amber)
                        Text(pending.scheduleTitle)
                            .font(.marune(.headline))
                            .foregroundStyle(MaruneVisualFoundation.text)
                        Text(scheduleIntervalLabel(pending.review.candidateInterval))
                            .font(.marune(.subheadline))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !pending.lifeFrameTitles.isEmpty {
                    MaruneSurface {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("겹치는 보호 일정")
                                .font(.marune(.caption, weight: .semibold))
                                .foregroundStyle(MaruneVisualFoundation.lavender)
                            ForEach(Array(pending.lifeFrameTitles.enumerated()), id: \.offset) {
                                _, title in
                                Text(title)
                                    .font(.marune(.headline))
                                    .foregroundStyle(MaruneVisualFoundation.text)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityIdentifier("directAdd.schedule.lifeFrameOverlap")
                }

                if !pending.conflictingPlanTitles.isEmpty {
                    MaruneSurface {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("겹치는 계획")
                                .font(.marune(.caption, weight: .semibold))
                                .foregroundStyle(MaruneVisualFoundation.lavender)
                            ForEach(Array(pending.conflictingPlanTitles.enumerated()), id: \.offset) {
                                _, title in
                                Text(title)
                                    .font(.marune(.headline))
                                    .foregroundStyle(MaruneVisualFoundation.text)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                if !pending.lifeFrameTitles.isEmpty {
                    Text("확정하면 이 시간에는 새 일정이 먼저예요. 보호 일정은 그대로 두고, 계획도 이 시간을 비워 둬요.")
                        .font(.marune(.subheadline))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }

                if let usualWeek = pending.usualWeek {
                    if !usualWeek.overlap.pinned.isEmpty {
                        Text("직접 옮긴 계획이에요. 빼면 이번 주 맞추기에서 다시 맞출 수 있어요.")
                            .font(.marune(.subheadline))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                    }
                    if !usualWeek.overlap.pushOut.isEmpty {
                        let count = usualWeek.overlap.pushOut.count
                        Text(usualWeek.overlap.pinned.isEmpty ? "겹치는 계획 \(count)개는 이 일정으로 빠져요."
                             : "겹치는 다른 계획 \(count)개는 이 일정으로 빠져요.")
                            .font(.marune(.subheadline))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                    }
                } else if !pending.conflictingPlanTitles.isEmpty {
                    Text("지금은 새 일정만 확정해요. 겹치는 계획은 따로 옮길 수 있어요.")
                        .font(.marune(.subheadline))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.marune(.subheadline))
                        .foregroundStyle(MaruneVisualFoundation.danger)
                }

                if pending.usualWeek?.overlap.pinned.isEmpty == false {
                    Button("빼기") {
                        confirmSchedule(pending, removesPinned: true)
                    }
                    .buttonStyle(MarunePrimaryButtonStyle())
                    .disabled(isSubmitting)
                    .accessibilityIdentifier("directAdd.schedule.removePinned")
                    Button("그대로 두기") {
                        confirmSchedule(pending, removesPinned: false)
                    }
                    .buttonStyle(MaruneSecondaryButtonStyle())
                    .frame(maxWidth: .infinity)
                    .disabled(isSubmitting)
                    .accessibilityIdentifier("directAdd.schedule.keepPinned")
                } else {
                    Button("일정 확정") {
                        confirmSchedule(pending)
                    }
                    .buttonStyle(MarunePrimaryButtonStyle())
                    .disabled(isSubmitting)
                    .accessibilityIdentifier("directAdd.schedule.confirmReality")
                }
            }
            .padding(20)
        }
        .accessibilityIdentifier("directAdd.schedule.conflictReview")
    }

    /// "12월 6일 08:00–18:00", in the 24-hour times of the 보호 일정 rows under it.
    private func scheduleIntervalLabel(_ interval: PlanningTimeInterval) -> String {
        let day = ScheduleCalendarPresentationText.shortDate(interval.start, calendar: calendar)
        let start = ScheduleCalendarPresentationText.time(interval.start, calendar: calendar)
        let end = ScheduleCalendarPresentationText.time(interval.end, calendar: calendar)
        return "\(day) \(start)–\(end)"
    }

    private func begin(_ kind: DirectAddKind) {
        session.begin(kind, referenceDate: now(), calendar: calendar)
        lifeFrameDraft = LifeFrameNewItemDraft()
        activePeriod = .fresh(referenceNow: now(), calendar: calendar)
        errorMessage = nil
        successMessage = nil
        createdPlanningTarget = nil
        showsPlanningRequest = false
        pendingScheduleReview = nil
        scheduleNeedsAdjustment = false
    }

    private func backToMenu() {
        session = DirectAddSessionDraft()
        opensAtKind = false
        errorMessage = nil
        successMessage = nil
        createdPlanningTarget = nil
        showsPlanningRequest = false
        pendingScheduleReview = nil
        scheduleNeedsAdjustment = false
        pushedOutCount = 0
        undoableScheduleID = nil
        isSubmitting = false
    }

    private func createInlineArea() {
        do {
            let area = try LifeStructureService(
                context: modelContext,
                operationalGate: operationalGate
            ).createLifeArea(name: inlineAreaName, at: now())
            session.selectInlineArea(area.id)
            showsInlineArea = false
            inlineAreaName = ""
            errorMessage = nil
        } catch {
            errorMessage = "카테고리를 만들지 못했어요. 이름을 확인해 주세요."
            showsInlineArea = false
        }
    }

    private func submitSchedule() {
        guard !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        let mutation: DirectAddScheduleMutationPayload
        let scheduleTitle: String
        do {
            mutation = try scheduleMutationPayload()
            scheduleTitle = directScheduleTitle
        } catch {
            errorMessage = userFacingError(error)
            isSubmitting = false
            return
        }
        Task { @MainActor in
            do {
                let loaded = try await conflictContext(for: mutation.schedule)
                // MVP (submission 2026-12-08): with a usual week, + 일정 pushes out the plans it covers; the other
                // ways an 일정 is saved keep today's rules until U2.
                if case .newWorkItem(let workItem, let schedule) = mutation, try await scheduleStore.hasUsualWeek() {
                    try await submitOverUsualWeek(workItem, schedule, mutation: mutation, title: scheduleTitle, loaded: loaded)
                    isSubmitting = false
                    return
                }
                let result: DirectAddScheduleSubmissionResult
                switch mutation {
                case .newWorkItem(let workItem, let schedule):
                    result = try await scheduleStore.submitDirectScheduledWorkItem(
                        workItem: workItem,
                        schedule: schedule,
                        conflictContext: loaded.authority,
                        calendar: calendar,
                        at: now()
                    )
                case .workItem(let id, let schedule):
                    result = try await scheduleStore.submitDirectWorkItemSchedule(
                        id: id,
                        schedule: schedule,
                        conflictContext: loaded.authority,
                        calendar: calendar,
                        at: now()
                    )
                case .routine(let id, let schedule):
                    result = try await scheduleStore.submitDirectRoutineSchedule(
                        id: id,
                        schedule: schedule,
                        conflictContext: loaded.authority,
                        calendar: calendar,
                        at: now()
                    )
                }
                switch result {
                case .saved:
                    finish("일정을 추가했어요")
                case .review(let review):
                    pendingScheduleReview = DirectAddPendingScheduleReview(
                        review: review,
                        mutation: mutation,
                        scheduleTitle: scheduleTitle,
                        conflictingPlanTitles: review.conflictingPlannedBlockIDs.map {
                            loaded.titlesByBlockID[$0] ?? "조정 가능한 계획"
                        },
                        lifeFrameTitles: review.overlappedLifeFrames.map {
                            lifeFrameTitle($0, labels: loaded.labelsByPatternID)
                        }
                    )
                }
            } catch {
                errorMessage = userFacingError(error)
            }
            isSubmitting = false
        }
    }

    private func confirmSchedule(_ pending: DirectAddPendingScheduleReview, removesPinned: Bool = false) {
        guard !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        let mutation = pending.mutation
        Task { @MainActor in
            do {
                let loaded = try await conflictContext(scope: pending.review.revisionScope)
                if let usualWeek = pending.usualWeek, case .newWorkItem(let workItem, let schedule) = mutation {
                    let saved = try await scheduleStore.confirmDirectScheduleOverUsualWeek(
                        workItem: workItem, schedule: schedule, lifeFrames: usualWeek.lifeFrames,
                        overlap: usualWeek.overlap, removesPinned: removesPinned,
                        conflictContext: loaded.authority, calendar: calendar, at: now()
                    )
                    pendingScheduleReview = nil
                    finishPushingOut(saved.receipt, saved.pushedOut)
                    isSubmitting = false
                    return
                }
                switch mutation {
                case .newWorkItem(let workItem, let schedule):
                    _ = try await scheduleStore.confirmDirectScheduledWorkItem(
                        workItem: workItem,
                        schedule: schedule,
                        review: pending.review,
                        conflictContext: loaded.authority,
                        calendar: calendar,
                        at: now()
                    )
                case .workItem(let id, let schedule):
                    _ = try await scheduleStore.confirmDirectWorkItemSchedule(
                        id: id,
                        schedule: schedule,
                        review: pending.review,
                        conflictContext: loaded.authority,
                        calendar: calendar,
                        at: now()
                    )
                case .routine(let id, let schedule):
                    _ = try await scheduleStore.confirmDirectRoutineSchedule(
                        id: id,
                        schedule: schedule,
                        review: pending.review,
                        conflictContext: loaded.authority,
                        calendar: calendar,
                        at: now()
                    )
                }
                pendingScheduleReview = nil
                scheduleNeedsAdjustment = pending.review.needsPlanAdjustment
                finish("일정을 추가했어요")
            } catch {
                errorMessage = userFacingError(error)
            }
            isSubmitting = false
        }
    }

    private func submitMemo() {
        performSubmission(success: "메모를 추가했어요") {
            _ = try await scheduleStore.createMaruneFixedBlock(
                ScheduleBlockDraft(
                    memoTitled: session.memo.title,
                    dates: session.memo.dates(calendar: calendar),
                    lifeAreaID: session.memo.lifeAreaID
                ),
                at: now()
            )
        }
    }

    private func submitTask() {
        guard !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        Task { @MainActor in
            do {
            let placement: WorkItemPlacement
            let targetProject: Project?
            let targetArea: LifeArea?
            if let projectID = session.task.projectID {
                placement = .project(projectID: projectID)
                targetProject = selectedProject(projectID)
                targetArea = targetProject?.lifeArea
            } else if let areaID = session.task.lifeAreaID {
                placement = .standalone(lifeAreaID: areaID)
                targetProject = nil
                targetArea = activeAreas.first { $0.id == areaID }
            } else {
                throw DomainValidationError.workItemLifeAreaRequired
            }
            let receipt = try await scheduleStore.createWorkItem(
                values: WorkItemWriteValues(
                    title: session.task.title,
                    notes: nil,
                    status: .notStarted,
                    estimatedMinutes: session.task.estimatedMinutes,
                    isCritical: false,
                    deadline: try session.task.deadline(calendar: calendar),
                    placement: placement
                ),
                standaloneActivityCategoryID: session.task.projectID == nil
                    ? session.task.activityCategoryID : nil,
                at: now()
            )
            if let targetArea {
                createdPlanningTarget = PlanningInteractionTarget(
                    workItemID: receipt.id,
                    projectID: targetProject?.id,
                    lifeAreaID: targetArea.id,
                    title: session.task.title.trimmingCharacters(in: .whitespacesAndNewlines),
                    areaName: targetArea.name
                )
            }
            successMessage = "할 일을 추가했어요"
            } catch {
                errorMessage = userFacingError(error)
            }
            isSubmitting = false
        }
    }

    private func submitProject() {
        performSubmission(success: "프로젝트를 추가했어요") {
            guard let areaID = session.project.lifeAreaID else {
                throw DomainValidationError.projectLifeAreaRequired
            }
            let stored = ProjectClassification.initialStored
            _ = try await scheduleStore.createProject(
                values: ProjectWriteValues(
                    title: session.project.title,
                    notes: nil,
                    outcome: nil,
                    completionCriteria: nil,
                    deadline: nil,
                    status: stored.status,
                    paceState: stored.pace,
                    lifeAreaID: areaID,
                    activityCategoryID: session.project.activityCategoryID
                ),
                at: now()
            )
        }
    }

    private func submitRoutine() {
        performSubmission(success: "루틴을 추가했어요") {
            guard let areaID = session.routine.lifeAreaID else {
                throw DomainValidationError.routineLifeAreaRequired
            }
            _ = try await scheduleStore.createDirectRoutine(
                values: RoutineWriteValues(
                    title: session.routine.title,
                    notes: nil,
                    paceState: .maintenance,
                    normalMinutes: session.routine.durationMinutes,
                    // Direct Add exposes one explicit per-occurrence duration.
                    // V6 requires all three duration tiers to be either present
                    // or absent, so an explicit single value means the same
                    // duration at every tier; nil remains wholly unknown.
                    reducedMinutes: session.routine.durationMinutes,
                    minimumMinutes: session.routine.durationMinutes,
                    targetOccurrencesPerWeek: session.routine.desiredOccurrencesPerWeek,
                    lifeAreaID: areaID,
                    // A routine of a project gets the project's 세부 카테고리 from the store.
                    activityCategoryID: nil,
                    projectID: session.routine.projectID
                ),
                minimumOccurrencesPerWeek: session.routine.minimumOccurrencesPerWeek,
                at: now()
            )
        }
    }

    private func submitLifeFrame() {
        performSubmission(success: "보호 일정을 추가했어요") {
            let values = try lifeFrameValues()
            // Adds next to the stored items and never replaces one, a sleep included.
            _ = try await scheduleStore.confirmFirstRunReality(values, at: now())
        }
    }

    /// The items the form adds, with the 기간 when it is on.
    private func lifeFrameValues() throws -> [RecurringTimePatternWriteValues] {
        try lifeFrameDraft.writeValues(
            activeStartDateKey: activePeriod.enabled ? activePeriod.startDateKey(calendar: calendar) : nil,
            activeEndDateKey: activePeriod.enabled ? activePeriod.endDateKey(calendar: calendar) : nil
        )
    }

    private func performSubmission(
        success: String,
        operation: @escaping @MainActor () async throws -> Void
    ) {
        guard !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        Task { @MainActor in
            do {
                try await operation()
                finish(success)
            } catch {
                errorMessage = userFacingError(error)
            }
            isSubmitting = false
        }
    }

    /// What was made from a place on the calendar shows there, so the sheet closes, unless a plan it
    /// overlaps is to be looked at first.
    /// + 일정 with a usual week (§2.2): saved at once with what it pushes out, or a question first.
    private func submitOverUsualWeek(
        _ workItem: WorkItemWriteValues,
        _ schedule: DirectScheduleWriteValues,
        mutation: DirectAddScheduleMutationPayload,
        title: String,
        loaded: DirectAddLoadedConflictContext
    ) async throws {
        switch try await scheduleStore.submitDirectScheduleOverUsualWeek(
            workItem: workItem, schedule: schedule, conflictContext: loaded.authority, calendar: calendar, at: now()
        ) {
        case .saved(let receipt, let pushedOut):
            finishPushingOut(receipt, pushedOut)
        case .review(let lifeFrames, let overlap):
            pendingScheduleReview = DirectAddPendingScheduleReview(
                review: try lifeFrames ?? DirectScheduleConflictReview(
                    candidateInterval: PlanningTimeInterval(start: schedule.plannedStart, end: schedule.plannedEnd),
                    conflictingPlannedBlockIDs: overlap.pinned,
                    basedOnRevision: loaded.authority.persistenceRevision,
                    revisionScope: loaded.authority.revisionScope
                ),
                mutation: mutation,
                scheduleTitle: title,
                conflictingPlanTitles: overlap.pinned.map { loaded.titlesByBlockID[$0] ?? "계획" },
                lifeFrameTitles: (lifeFrames?.overlappedLifeFrames ?? []).map {
                    lifeFrameTitle($0, labels: loaded.labelsByPatternID)
                },
                usualWeek: DirectAddUsualWeekReview(lifeFrames: lifeFrames, overlap: overlap)
            )
        }
    }

    /// The 일정 is saved; what it pushed out stays on screen with 되돌리기 for six seconds.
    private func finishPushingOut(_ receipt: DirectAddScheduleReceipt, _ pushedOut: [UUID]) {
        pushedOutCount = pushedOut.count
        guard !pushedOut.isEmpty else { return finish("일정을 추가했어요") }
        undoableScheduleID = receipt.scheduledBlockID
        successMessage = "일정을 추가했어요"
    }

    private func undoSchedule() {
        guard let id = undoableScheduleID else { return }
        undoableScheduleID = nil
        Task { @MainActor in
            do {
                try await scheduleStore.undoDirectSchedule(blockID: id, at: now())
                pushedOutCount = 0
                successMessage = "일정을 되돌렸어요"
            } catch {
                errorMessage = userFacingError(error)
            }
        }
    }

    private func finish(_ message: String) {
        if opensOnTime, !scheduleNeedsAdjustment {
            dismiss()
        } else {
            successMessage = message
        }
    }

    private func userFacingError(_ error: Error) -> String {
        if case DirectAddMutationError.scheduleConflict(let conflict) = error {
            switch conflict {
            case .exactReality:
                return "이미 정해진 일정과 겹쳐요. 시간을 바꿔 주세요."
            case .flexibleProtectedTime:
                return "이 시간에는 생활에 필요한 여유가 부족해져요. 다른 시간을 골라 주세요."
            }
        }
        if error as? DirectAddMutationError == .staleRealityReview {
            return "일정이 바뀌었어요. 겹침을 다시 확인해 주세요."
        }
        if error as? DirectAddMutationError == .invalidRealityReview {
            return "확정할 일정이 달라졌어요. 다시 확인해 주세요."
        }
        if case ScheduleServiceError.projectWorkBlockExceedsDeadline = error {
            return "마감 뒤로는 넣을 수 없어요."
        }
        if error as? FirstRunDayPatternError == .invalidRequiredDuration {
            return "필요한 시간은 시간대보다 길 수 없어요."
        }
        if error is FirstRunDayPatternError {
            return "이름·요일·시간을 다시 확인해 주세요."
        }
        if error is TargetValidationError {
            return "최소 횟수는 목표 횟수보다 클 수 없어요."
        }
        if let error = error as? DomainValidationError,
           error == .cannotAssignArchivedActivityCategory || error == .activityCategoryLifeAreaMismatch
            || error == .cannotAssignRecurringTimePatternToUnavailableLifeArea
            || error == .cannotLinkToUnavailableProject {
            return DomainErrorPresentation.message(for: error)
        }
        return "추가하지 못했어요. 필수 정보를 확인하고 다시 시도해 주세요."
    }

    private func exactScheduleValues() throws -> DirectScheduleWriteValues {
        let date = session.schedule.date
        let start = try clockDate(date: date, minute: session.schedule.startMinute)
        var end = try clockDate(date: date, minute: session.schedule.endMinute)
        if end <= start {
            end = calendar.date(byAdding: .day, value: 1, to: end)
                ?? end.addingTimeInterval(86_400)
        }
        return DirectScheduleWriteValues(
            plannedStart: start,
            plannedEnd: end,
            timeZoneIdentifier: calendar.timeZone.identifier
        )
    }

    private func newScheduleWorkItemValues() throws -> WorkItemWriteValues {
        let placement: WorkItemPlacement
        if let projectID = session.schedule.projectID {
            placement = .project(projectID: projectID)
        } else if let areaID = session.schedule.lifeAreaID {
            placement = .standalone(lifeAreaID: areaID)
        } else {
            throw DomainValidationError.workItemLifeAreaRequired
        }
        return WorkItemWriteValues(
            title: session.schedule.title,
            notes: nil,
            status: .notStarted,
            estimatedMinutes: session.schedule.estimatedMinutes,
            isCritical: false,
            deadline: .none,
            placement: placement
        )
    }

    private func scheduleMutationPayload() throws -> DirectAddScheduleMutationPayload {
        let schedule = try exactScheduleValues()
        switch session.schedule.source {
        case .new:
            return .newWorkItem(
                workItem: try newScheduleWorkItemValues(),
                schedule: schedule
            )
        case .workItem(let id):
            return .workItem(id: id, schedule: schedule)
        case .routine(let id):
            return .routine(id: id, schedule: schedule)
        }
    }

    private func clockDate(date: Date, minute: Int) throws -> Date {
        guard let value = calendar.date(
            bySettingHour: minute / 60,
            minute: minute % 60,
            second: 0,
            of: date
        ) else {
            throw WorkItemDomainError.invalidDeadline
        }
        return value
    }

    private func conflictContext(
        for schedule: DirectScheduleWriteValues
    ) async throws -> DirectAddLoadedConflictContext {
        let referenceNow = now()
        let loaded = try await planningDataSource.load(PlanningRequest(
            now: referenceNow,
            horizon: DirectAddConflictHorizon.interval(
                for: schedule,
                now: referenceNow,
                calendar: calendar
            )
        ))
        return loadedConflictContext(loaded)
    }

    private func conflictContext(
        scope: PlanningRevisionScope
    ) async throws -> DirectAddLoadedConflictContext {
        loadedConflictContext(try await planningDataSource.reload(scope))
    }

    private func loadedConflictContext(
        _ loaded: PlanningCommandLoadedContext
    ) -> DirectAddLoadedConflictContext {
        DirectAddLoadedConflictContext(
            authority: DirectScheduleConflictContext(
                snapshot: loaded.build.snapshot,
                revisionScope: loaded.build.scope,
                persistenceRevision: loaded.build.persistenceRevision
            ),
            titlesByBlockID: Dictionary(
                uniqueKeysWithValues: loaded.reality.scheduledBlocks.map {
                    ($0.id, $0.displayTitle)
                }
            ),
            labelsByPatternID: Dictionary(
                loaded.build.snapshot.recurringTimePatterns.map { ($0.id, $0.label) },
                uniquingKeysWith: { first, _ in first }
            )
        )
    }

    private func lifeFrameTitle(
        _ frame: RecurringPatternConstraint,
        labels: [UUID: String]
    ) -> String {
        DirectScheduleConflictText.lifeFrameTitle(frame, labels: labels)
    }

    private func existingSourceDefault() -> DirectAddScheduleSource {
        if let item = schedulableWorkItems.first { return .workItem(item.id) }
        if let routine = activeRoutines.first { return .routine(routine.id) }
        return .workItem(UUID())
    }

    /// The picked project as a draft reads it, to give the item its 카테고리 (2026-11-21).
    private func projectLink(_ id: UUID?) -> ProjectLinkEntry? {
        selectedProject(id).map(ProjectLinkEntry.init)
    }

    private func selectedProject(_ id: UUID?) -> Project? {
        activeProjects.first { $0.id == id }
    }

    private var selectedScheduleAreaName: String? {
        switch session.schedule.source {
        case .new:
            return selectedProject(session.schedule.projectID)?.lifeArea?.name
                ?? activeAreas.first { $0.id == session.schedule.lifeAreaID }?.name
        case .workItem(let id):
            return schedulableWorkItems.first { $0.id == id }?.effectiveLifeArea?.name
        case .routine(let id):
            return activeRoutines.first { $0.id == id }?.lifeArea?.name
        }
    }

    private var directScheduleTitle: String {
        switch session.schedule.source {
        case .new:
            session.schedule.title.trimmingCharacters(in: .whitespacesAndNewlines)
        case .workItem(let id):
            schedulableWorkItems.first { $0.id == id }?.title ?? "일정"
        case .routine(let id):
            activeRoutines.first { $0.id == id }?.title ?? "일정"
        }
    }

    private var canSubmitSchedule: Bool {
        switch session.schedule.source {
        case .new:
            return !session.schedule.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && (session.schedule.projectID != nil || session.schedule.lifeAreaID != nil)
        case .workItem(let id):
            return schedulableWorkItems.contains { $0.id == id }
        case .routine(let id):
            return activeRoutines.contains { $0.id == id }
        }
    }

    private var canSubmitMemo: Bool {
        !session.memo.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSubmitTask: Bool {
        !session.task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (session.task.projectID != nil || session.task.lifeAreaID != nil)
    }

    private var canSubmitProject: Bool {
        !session.project.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && session.project.lifeAreaID != nil
    }

    private var canSubmitRoutine: Bool {
        !session.routine.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && session.routine.lifeAreaID != nil
            && (session.routine.minimumOccurrencesPerWeek ?? 1)
                <= session.routine.desiredOccurrencesPerWeek
    }

    private var canSubmitLifeFrame: Bool {
        !lifeFrameDraft.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (try? lifeFrameValues()) != nil
    }
}

private struct DirectAddMenuRow: View {
    let kind: DirectAddKind

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: kind.symbolName)
                .font(.marune(.headline))
                .foregroundStyle(kind == .lifeFrame
                    ? MaruneVisualFoundation.amber : MaruneVisualFoundation.lavender)
                .frame(width: 38, height: 38)
                .background(MaruneVisualFoundation.surfaceRaised, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                    .font(.marune(.headline))
                    .foregroundStyle(MaruneVisualFoundation.text)
                Text(kind.subtitle)
                    .font(.marune(.caption))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.marune(.caption, weight: .bold))
                .foregroundStyle(MaruneVisualFoundation.secondary)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 58)
        .background(MaruneVisualFoundation.surface.opacity(0.9), in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .stroke(MaruneVisualFoundation.border.opacity(0.72))
        }
    }
}

private struct DirectAddEditorScaffold<Content: View>: View {
    let title: String
    let subtitle: String?
    let errorMessage: String?
    let isSubmitting: Bool
    let canSubmit: Bool
    /// What the line above a disabled 추가 asks for.
    var incompleteHint = "필수 내용을 입력하고 카테고리를 선택해 주세요."
    let submitIdentifier: String
    let submit: () -> Void
    @ViewBuilder let content: Content

    init(
        title: String,
        subtitle: String? = nil,
        errorMessage: String?,
        isSubmitting: Bool,
        canSubmit: Bool,
        incompleteHint: String = "필수 내용을 입력하고 카테고리를 선택해 주세요.",
        submitIdentifier: String,
        submit: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.errorMessage = errorMessage
        self.isSubmitting = isSubmitting
        self.canSubmit = canSubmit
        self.incompleteHint = incompleteHint
        self.submitIdentifier = submitIdentifier
        self.submit = submit
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.marune(.title2, weight: .bold))
                        .foregroundStyle(MaruneVisualFoundation.text)
                    if let subtitle {
                        Text(subtitle)
                            .font(.marune(.subheadline))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                    }
                }
                content
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                        .font(.marune(.caption, weight: .semibold))
                        .foregroundStyle(MaruneVisualFoundation.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("directAdd.error")
                }
                if !canSubmit {
                    Text(incompleteHint)
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
                Button(isSubmitting ? "추가하는 중…" : "추가") { submit() }
                    .buttonStyle(MarunePrimaryButtonStyle())
                    .disabled(!canSubmit || isSubmitting)
                    .opacity(!canSubmit || isSubmitting ? 0.45 : 1)
                    .accessibilityIdentifier(submitIdentifier)
            }
            .padding(20)
            .padding(.bottom, 26)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

/// The tile a 카테고리's row shows before its name (2026-11-21): its icon in its color.
struct LifeAreaRowTile {
    let symbolName: String?
    let color: LifeAreaColor?
}

private struct DirectAddSelectableRow: View {
    let title: String
    let subtitle: String
    let selected: Bool
    let identifier: String
    /// Set on a 카테고리's row, so it shows the 카테고리's tile before its name.
    var tile: LifeAreaRowTile?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected
                        ? MaruneVisualFoundation.amber : MaruneVisualFoundation.secondary)
                if let tile {
                    LifeAreaIconTile(symbolName: tile.symbolName ?? "circle", color: tile.color, size: 28)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.marune(.subheadline, weight: .semibold))
                        .foregroundStyle(MaruneVisualFoundation.text)
                    // A row with no subtitle is one line, so its name sits level with the circle and
                    // the tile instead of above an empty line.
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.marune(.caption))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                    }
                }
                Spacer()
            }
            .padding(12)
            .background(
                selected
                    ? MaruneVisualFoundation.indigo.opacity(0.34)
                    : MaruneVisualFoundation.surfaceRaised.opacity(0.72),
                in: RoundedRectangle(cornerRadius: 14)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(selected
                        ? MaruneVisualFoundation.lavender.opacity(0.65)
                        : MaruneVisualFoundation.border)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct DirectAddAreaPicker: View {
    let areas: [LifeArea]
    @Binding var selection: UUID?
    /// While the item belongs to a project (2026-11-21) its 카테고리 is the project's: the card shows
    /// that one 카테고리 as a locked row, with a note, and no other choice. 없음 brings the choices back
    /// with that 카테고리 still selected.
    var lockedTo: UUID?
    /// The note under the locked row, and its identifier.
    var lockedNote = "프로젝트의 카테고리를 따라요."
    var lockedNoteIdentifier = "directAdd.area.followsProject"
    let create: () -> Void

    var body: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 10) {
                Text("카테고리")
                    .font(.marune(.subheadline, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.text)
                if let locked = areas.first(where: { $0.id == lockedTo }) {
                    LifeAreaLockedRow(
                        name: locked.name,
                        symbolName: locked.symbolName,
                        color: locked.colorHex.flatMap(LifeAreaColor.init(hex:)),
                        identifier: "directAdd.area.locked"
                    )
                    Text(lockedNote)
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .accessibilityIdentifier(lockedNoteIdentifier)
                } else {
                    if areas.isEmpty {
                        Text("먼저 이 항목이 속할 카테고리를 만들어 주세요.")
                            .font(.marune(.caption))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                    }
                    ForEach(areas) { area in
                        DirectAddSelectableRow(
                            title: area.name,
                            subtitle: "",
                            selected: selection == area.id,
                            identifier: "directAdd.area.\(area.id)",
                            tile: LifeAreaRowTile(
                                symbolName: area.symbolName,
                                color: area.colorHex.flatMap(LifeAreaColor.init(hex:))
                            )
                        ) {
                            selection = area.id
                        }
                    }
                    Button(action: create) {
                        Label("새 카테고리 만들기", systemImage: "plus")
                            .font(.marune(.subheadline, weight: .semibold))
                            .foregroundStyle(MaruneVisualFoundation.lavender)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("directAdd.area.new")
                }
            }
        }
    }
}

private struct DirectAddCategoryPicker: View {
    let categories: [ActivityCategory]
    @Binding var selection: UUID?
    let identifier: String

    var body: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 10) {
                Text("세부 카테고리")
                    .font(.marune(.subheadline, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.text)
                DirectAddSelectableRow(
                    title: "없음",
                    subtitle: "",
                    selected: selection == nil,
                    identifier: "\(identifier).none"
                ) {
                    selection = nil
                }
                ForEach(categories) { category in
                    DirectAddSelectableRow(
                        title: category.name,
                        subtitle: "",
                        selected: selection == category.id,
                        identifier: "\(identifier).\(category.id)"
                    ) {
                        selection = category.id
                    }
                }
            }
        }
    }
}

/// The optional 카테고리 of a 보호 일정 item (2026-11-20), in the style and words of the 카테고리
/// pickers of + › 할 일 and + › 프로젝트: 없음 first, then the active 카테고리 in list order, each with
/// its tile (2026-11-21). The editor also lists an archived 카테고리 the item already has, marked
/// 보관됨. A selection that names none of the options reads as 없음. While the item belongs to a
/// project (2026-11-21) its 카테고리 is the project's: the card shows that one as a locked row with a
/// note, `\(identifier).followsProject`, and no other choice. + › 메모 uses it too.
struct LifeFrameCategoryPicker: View {
    let options: [LifeAreaListEntry]
    @Binding var selection: UUID?
    let identifier: String
    /// The project's 카테고리, when the item belongs to a project that has one.
    var lockedTo: UUID?

    var body: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 10) {
                Text("카테고리")
                    .font(.marune(.subheadline, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.text)
                if let locked = options.first(where: { $0.id == lockedTo }) {
                    LifeAreaLockedRow(
                        name: locked.name,
                        symbolName: locked.symbolName,
                        color: locked.color,
                        identifier: "\(identifier).locked"
                    )
                    Text("프로젝트의 카테고리를 따라요.")
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .accessibilityIdentifier("\(identifier).followsProject")
                } else {
                    DirectAddSelectableRow(
                        title: "없음",
                        subtitle: "",
                        selected: !options.contains { $0.id == selection },
                        identifier: "\(identifier).none"
                    ) {
                        selection = nil
                    }
                    ForEach(options) { area in
                        DirectAddSelectableRow(
                            title: area.name,
                            subtitle: area.isArchived ? "보관됨" : "",
                            selected: selection == area.id,
                            identifier: "\(identifier).\(area.id)",
                            tile: LifeAreaRowTile(symbolName: area.symbolName, color: area.color)
                        ) {
                            selection = area.id
                        }
                    }
                }
            }
        }
    }
}

/// The optional project of a 보호 일정 item (2026-11-21), in the style of its 카테고리 picker: 없음
/// first, then the 집중, 유지, and 보류 projects with their 카테고리. The editor also lists a 완료 or
/// archived project the item already has, as "이름 · 완료" or "이름 · 보관됨", so it can keep it. A
/// selection that names none of the options reads as 없음. The caller gives the item the project's
/// 카테고리. + › 루틴 uses it too.
struct LifeFrameProjectPicker: View {
    let options: [ProjectLinkEntry]
    let selection: UUID?
    let identifier: String
    let select: (ProjectLinkEntry?) -> Void

    var body: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 10) {
                Text("프로젝트")
                    .font(.marune(.subheadline, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.text)
                DirectAddSelectableRow(
                    title: "없음",
                    subtitle: "",
                    selected: !options.contains { $0.id == selection },
                    identifier: "\(identifier).none"
                ) {
                    select(nil)
                }
                ForEach(options) { project in
                    DirectAddSelectableRow(
                        title: project.pickerTitle,
                        subtitle: project.lifeAreaName.map { "카테고리 · \($0)" } ?? "",
                        selected: selection == project.id,
                        identifier: "\(identifier).\(project.id)"
                    ) {
                        select(project)
                    }
                }
            }
        }
    }
}

extension ProjectLinkEntry {
    /// The project as a 프로젝트 picker names it: its title, and "· 보관됨" or "· 완료" for one an item
    /// keeps (2026-11-21).
    var pickerTitle: String {
        if isArchived { return "\(title) · 보관됨" }
        if classification == .completed { return "\(title) · 완료" }
        return title
    }
}

private struct DirectAddProjectPicker: View {
    let projects: [Project]
    @Binding var selection: UUID?
    let allowsNone: Bool
    let identifier: String

    var body: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 10) {
                Text("관련 프로젝트")
                    .font(.marune(.subheadline, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.text)
                if allowsNone {
                    DirectAddSelectableRow(
                        title: "프로젝트 없이 추가",
                        subtitle: "카테고리를 직접 고르기",
                        selected: selection == nil,
                        identifier: "\(identifier).none"
                    ) {
                        selection = nil
                    }
                }
                ForEach(projects) { project in
                    DirectAddSelectableRow(
                        title: project.title,
                        subtitle: project.lifeArea.map { "카테고리 · \($0.name)" } ?? "",
                        selected: selection == project.id,
                        identifier: "\(identifier).\(project.id)"
                    ) {
                        selection = project.id
                    }
                }
            }
        }
    }
}

private struct DirectAddPillSelector<Value: Hashable>: View {
    let values: [(String, Value)]
    @Binding var selection: Value
    let identifier: String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(values, id: \.0) { label, value in
                let selected = selection == value
                Button(label) { selection = value }
                    .font(.marune(.caption, weight: .semibold))
                    .foregroundStyle(selected
                        ? MaruneVisualFoundation.text : MaruneVisualFoundation.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 42)
                    .background(
                        selected
                            ? MaruneVisualFoundation.indigo.opacity(0.84)
                            : MaruneVisualFoundation.surfaceRaised.opacity(0.78),
                        in: RoundedRectangle(cornerRadius: 13)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 13)
                            .stroke(selected
                                ? MaruneVisualFoundation.lavender.opacity(0.7)
                                : MaruneVisualFoundation.border)
                    }
                    .accessibilityIdentifier("\(identifier).\(String(describing: value))")
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

private struct DirectAddFrequencyPicker: View {
    @Binding var value: Int
    var upperBound = 7
    var prefix = ""
    let identifier: String

    var body: some View {
        HStack(spacing: 5) {
            ForEach(1 ... max(1, upperBound), id: \.self) { count in
                let selected = value == count
                Button("\(count)") { value = count }
                    .font(.marune(.caption, weight: .bold))
                    .foregroundStyle(selected
                        ? MaruneVisualFoundation.text : MaruneVisualFoundation.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(
                        selected
                            ? MaruneVisualFoundation.indigo
                            : MaruneVisualFoundation.surfaceRaised,
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                    .accessibilityLabel("\(prefix)주 \(count)회")
                    .accessibilityIdentifier("\(identifier).\(count)")
            }
        }
        .accessibilityValue("\(prefix)주 \(value)회")
    }
}
