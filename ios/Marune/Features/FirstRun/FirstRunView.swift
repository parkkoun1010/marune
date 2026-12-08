import SwiftUI
import UIKit

struct FirstRunPresentationSeed {
    var sleepDraft = FirstRunDayPatternDraft.sleepDefault()
    var fixedDraft = FirstRunFixedCommitmentEditorDraft.clean()
    var dailyDraft = FirstRunDailyLifeEditorDraft.clean()
    var activePeriodEnabled = false
    var selectedAreas = Set<String>()
    var customArea = ""
    var projectTitle = ""
    var projectAreaSelection = ""
    var routineTitle = ""
    var routineDesired = 3
    var routineHasMinimum = false
    var routineMinimum = 2
    var routineAreaSelection = ""
}

private enum FirstRunValidatedInput: String {
    case fixedLabel
    case dailyLabel
    case customArea
    case projectTitle
    case routineTitle

    var anchorID: String { "firstRun.input.anchor.\(rawValue)" }
    var errorIdentifier: String { "firstRun.input.error.\(rawValue)" }
}

struct FirstRunView: View {
    @Bindable var coordinator: FirstRunCoordinator
    let calendar: Calendar
    let referenceNow: Date
    /// 관리's import for the calendars First Run chose, the step after the life structure.
    let calendarCopy: @MainActor (Set<String>) -> CalendarCopyImportViewModel

    @State private var calendarCopyModel: CalendarCopyImportViewModel?
    @State private var selectedCalendars = Set<String>()
    @State private var selectedEvents = Set<String>()
    @State private var entryWeekdays = Set<Int>()
    @State private var sleepDraft = FirstRunDayPatternDraft.sleepDefault()
    @State private var fixedDraft = FirstRunFixedCommitmentEditorDraft.clean()
    @State private var dailyDraft = FirstRunDailyLifeEditorDraft.clean()
    @State private var activePeriodEnabled = false
    @State private var activeStartDate = Date()
    @State private var activeEndDate = Date().addingTimeInterval(90 * 86_400)

    @State private var selectedAreas = Set<String>()
    @State private var customAreaChoices: [String] = []
    @State private var customArea = ""
    @State private var projectTitle = ""
    @State private var projectAreaSelection = ""
    @State private var projectSequence = 0
    @State private var routineTitle = ""
    @State private var routineDesired = 3
    @State private var routineHasMinimum = false
    @State private var routineMinimum = 2
    @State private var routineAreaSelection = ""
    @State private var routineSequence = 0

    @State private var validationMessage: String?
    @State private var inputValidationField: FirstRunValidatedInput?
    @State private var activeReviewSheet: FirstRunReviewSheet?
    @FocusState private var isPrimaryTextInputFocused: Bool

    init(
        coordinator: FirstRunCoordinator,
        calendar: Calendar,
        referenceNow: Date = Date(),
        presentationSeed: FirstRunPresentationSeed = FirstRunPresentationSeed(),
        calendarCopy: @escaping @MainActor (Set<String>) -> CalendarCopyImportViewModel
    ) {
        let activePeriod = FirstRunActivePeriodEditorState.fresh(
            referenceNow: referenceNow,
            calendar: calendar
        )
        self.coordinator = coordinator
        self.calendar = calendar
        self.referenceNow = referenceNow
        self.calendarCopy = calendarCopy
        _sleepDraft = State(initialValue: presentationSeed.sleepDraft)
        _fixedDraft = State(initialValue: presentationSeed.fixedDraft)
        _dailyDraft = State(initialValue: presentationSeed.dailyDraft)
        _activePeriodEnabled = State(initialValue: presentationSeed.activePeriodEnabled)
        _activeStartDate = State(initialValue: activePeriod.startDate)
        _activeEndDate = State(initialValue: activePeriod.endDate)
        _selectedAreas = State(initialValue: presentationSeed.selectedAreas)
        let suggestionNames = Set(Self.areaSuggestions.map { $0.0 })
        _customAreaChoices = State(initialValue: presentationSeed.selectedAreas
            .filter { !suggestionNames.contains($0) }
            .sorted())
        _customArea = State(initialValue: presentationSeed.customArea)
        _projectTitle = State(initialValue: presentationSeed.projectTitle)
        _projectAreaSelection = State(initialValue: presentationSeed.projectAreaSelection)
        _routineTitle = State(initialValue: presentationSeed.routineTitle)
        _routineDesired = State(initialValue: presentationSeed.routineDesired)
        _routineHasMinimum = State(initialValue: presentationSeed.routineHasMinimum)
        _routineMinimum = State(initialValue: presentationSeed.routineMinimum)
        _routineAreaSelection = State(initialValue: presentationSeed.routineAreaSelection)
    }

    var body: some View {
        ZStack {
            MaruneBackground()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 20) {
                        progress
                        if let prompt {
                            MaruneIruMessage(message: prompt)
                        }
                        if showsWeeklyFrame {
                            FirstRunWeeklyFrame(
                                model: weeklyFrameModel,
                                expanded: coordinator.state.chapter == .realityReview
                            )
                            if !realityOverlapWarnings.isEmpty {
                                realityOverlapNotice
                            }
                        }
                        chapterContent
                        if let validationMessage, inputValidationField == nil {
                            Text(validationMessage)
                                .font(.marune(.footnote))
                                .foregroundStyle(MaruneVisualFoundation.danger)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if coordinator.state.failureCode != nil {
                            Text("진행하지 못했어요. 다시 시도해 주세요.")
                                .font(.marune(.footnote))
                                .foregroundStyle(MaruneVisualFoundation.danger)
                                .accessibilityIdentifier("firstRun.failure")
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 38)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: inputValidationField) { _, field in
                    guard let field else { return }
                    withAnimation(.easeInOut(duration: 0.22)) {
                        proxy.scrollTo(field.anchorID, anchor: .center)
                    }
                }
            }

            if coordinator.isBusy {
                MaruneVisualFoundation.midnight.opacity(0.52).ignoresSafeArea()
                ProgressView().tint(MaruneVisualFoundation.amber).scaleEffect(1.3)
            }
        }
        .foregroundStyle(MaruneVisualFoundation.text)
        .tint(MaruneVisualFoundation.amber)
        .preferredColorScheme(.dark)
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .accessibilityIdentifier("firstRun.\(coordinator.state.chapter.rawValue)")
        .onAppear(perform: synchronizeSelections)
        .task(id: coordinator.state.chapter) { prepareCalendarCopy() }
        .onChange(of: coordinator.state.draft.selectedCalendarIDs) { _, _ in
            synchronizeSelections()
        }
        .onChange(of: coordinator.state.chapter) { _, _ in
            validationMessage = nil
            inputValidationField = nil
            isPrimaryTextInputFocused = false
        }
        .onChange(of: fixedDraft.label) { _, value in
            clearInputValidation(.fixedLabel, when: value)
        }
        .onChange(of: dailyDraft.label) { _, value in
            clearInputValidation(.dailyLabel, when: value)
        }
        .onChange(of: customArea) { _, value in
            clearInputValidation(.customArea, when: value)
        }
        .onChange(of: projectTitle) { _, value in
            clearInputValidation(.projectTitle, when: value)
        }
        .onChange(of: routineTitle) { _, value in
            clearInputValidation(.routineTitle, when: value)
        }
        .sheet(item: $activeReviewSheet) { sheet in
            switch sheet {
            case .reality(let group):
                RealityDetailSheet(
                    group: group,
                    onEdit: {
                        activeReviewSheet = nil
                        editReality(group)
                    },
                    onDelete: {
                        activeReviewSheet = nil
                        coordinator.send(.removeRealityPattern(
                            label: group.title,
                            kind: group.kind
                        ))
                    }
                )
            case .lifeStructure(let target):
                LifeStructureDraftEditorSheet(
                    target: target,
                    areaChoices: lifeAreaChoices,
                    onSave: { revised in
                        activeReviewSheet = nil
                        applyLifeStructureEdit(revised)
                    },
                    onDelete: {
                        activeReviewSheet = nil
                        deleteLifeStructureDraft(target)
                    },
                    onCancel: { activeReviewSheet = nil }
                )
            }
        }
    }

    /// One segment for each part of First Run: the start, the usual week, and the life structure,
    /// which the calendar copy and Ready end (step 1 S7).
    private var progress: some View {
        HStack(spacing: 8) {
            ForEach(0 ..< 3, id: \.self) { index in
                Capsule()
                    .fill(index <= progressIndex
                          ? MaruneVisualFoundation.amber
                          : MaruneVisualFoundation.border)
                    .frame(height: 5)
            }
        }
        .accessibilityHidden(true)
    }

    private var progressIndex: Int {
        switch coordinator.state.chapter {
        case .introduction, .reflection, .promise: 0
        case .acquisitionChoice, .calendarPermission, .calendarSources,
             .representativeWeek, .representativeWeekCheck, .calendarEvents,
             .calendarEventConfirmation, .calendarEventRecurrenceEditor,
             .sleepEditor, .manualWake, .manualSleep, .weekendDifference,
             .weekendSleep, .fixedCommitmentPrompt, .fixedCommitmentEditor,
             .fixedCommitmentTravel, .fixedCommitmentTravelEditor,
             .dailyPatternPrompt, .dailyPatternShape, .dailyPatternEditor,
             .realityReview: 1
        case .lifeArea, .project, .routine, .lifeStructureReview, .calendarCopy, .ready: 2
        }
    }

    private var prompt: String? {
        switch coordinator.state.chapter {
        case .introduction:
            "안녕하세요, 이루예요. 평소 시간 관리는 어떤 편인가요?"
        case .reflection:
            reflectionPrompt
        case .promise:
            "먼저 평소 생활을 알려 주세요."
        case .acquisitionChoice:
            "평소 한 주를 어디서부터 정리할까요?"
        case .calendarPermission:
            "Apple 캘린더의 일정으로 시작할 수 있어요. 일정은 읽기만 해요."
        case .calendarSources:
            "사용할 캘린더를 골라 주세요."
        case .representativeWeek:
            "평소와 가장 비슷한 한 주를 골라 주세요."
        case .representativeWeekCheck:
            "이 주로 평소 한 주를 정리할까요?"
        case .calendarEvents:
            "평소에도 반복되는 일정을 골라 주세요. 종일 일정은 고를 수 없어요."
        case .calendarEventConfirmation:
            "이 일정은 평소 한 주에도 반복되나요?"
        case .calendarEventRecurrenceEditor:
            "반복되는 요일을 골라 주세요."
        case .sleepEditor, .manualWake, .manualSleep, .weekendDifference, .weekendSleep:
            "보통 몇 시에 자고, 몇 시에 일어나나요?"
        case .fixedCommitmentPrompt:
            "자는 시간 말고, 평소 시간이 정해져 있는 일이 있나요? 수업, 출근, 알바, 돌봄처럼 미리 알아야 하는 시간이에요."
        case .fixedCommitmentEditor, .fixedCommitmentTravel, .fixedCommitmentTravelEditor:
            "고정된 일정을 하나 추가해 주세요. 이동시간도 함께 입력할 수 있어요."
        case .dailyPatternPrompt:
            "일정은 아니지만 평소 비워 둬야 하는 시간이 있나요? 식사나 씻고 준비하는 시간 같은 거예요."
        case .dailyPatternShape, .dailyPatternEditor:
            "시간이 정해져 있으면 그대로, 움직여도 되면 범위와 필요한 시간을 알려 주세요."
        case .realityReview:
            "정리한 평소 한 주가 실제 생활과 맞나요?"
        case .lifeArea:
            "요즘 삶에서 계속 챙기고 싶은 카테고리가 있나요? 학업이나 건강처럼 큰 묶음이에요."
        case .project:
            "요즘이나 당분간 끝내고 싶은 프로젝트가 있나요? 끝이 있는 큰 일이면 돼요."
        case .routine:
            "꾸준히 이어가고 싶은 루틴이 있나요? 운동이나 독서처럼 반복하는 일이에요."
        case .lifeStructureReview:
            "이대로 저장할까요?"
        case .calendarCopy:
            calendarCopyPrompt
        case .ready:
            nil
        }
    }

    /// Iru asks while there is a choice: what to copy, then whether to copy what the summary counts.
    private var calendarCopyPrompt: String? {
        if case .finished? = calendarCopyModel?.phase { return nil }
        return calendarCopyModel?.summary == nil
            ? "고른 캘린더의 일정도 가져올까요? 캘린더마다 카테고리를 골라 주세요."
            : "이대로 가져올까요?"
    }

    private var reflectionPrompt: String {
        switch coordinator.state.draft.experience {
        case .plansButBreak:
            "계획한 일이 예상보다 오래 걸려서 뒤의 일정을 다시 맞추기 번거로웠던 적이 있나요?"
        case .actsAdHoc:
            "할 일이 겹칠 때 무엇부터 할지 계속 고민하느라 지친 적이 있나요?"
        case .managesWell:
            "계획을 잘 지켜도 갑자기 일이 생기면 다시 맞추기 번거로웠던 적이 있나요?"
        case .unsure, .none:
            "해야 할 일은 있는데 무엇부터 하면 좋을지 애매했던 적이 있나요?"
        }
    }

    @ViewBuilder
    private var chapterContent: some View {
        switch coordinator.state.chapter {
        case .introduction:
            choices([
                ("시간을 잘 관리하는 편이에요", FirstRunExperience.managesWell),
                ("계획은 하지만 자주 흐트러져요", .plansButBreak),
                ("그때그때 움직이는 편이에요", .actsAdHoc),
                ("아직 잘 모르겠어요", .unsure),
            ]) { coordinator.send(.chooseExperience($0)) }
        case .reflection:
            primary("맞아요, 그런 적 있어요") { coordinator.send(.continueFromReflection) }
        case .promise:
            primary("내 생활 알려주기") { coordinator.send(.acceptPromise) }
        case .acquisitionChoice:
            VStack(spacing: 12) {
                option("캘린더에서 시작", detail: "선택한 캘린더는 읽기만 해요") {
                    coordinator.send(.chooseAcquisition(.calendar))
                }
                .accessibilityIdentifier("firstRun.acquisition.calendar")
                option("직접 정리", detail: "수면부터 하나씩 입력해요") {
                    coordinator.send(.chooseAcquisition(.manual))
                }
                .accessibilityIdentifier("firstRun.acquisition.manual")
            }
        case .calendarPermission:
            VStack(spacing: 10) {
                primary("캘린더에서 시작") { coordinator.send(.requestCalendarPermission) }
                secondary("직접 정리") { coordinator.send(.calendarPermissionResolved(.denied)) }
            }
        case .calendarSources:
            calendarSourceSelection
        case .representativeWeek:
            VStack(spacing: 10) {
                option("이번 주", detail: weekLabel(shift: 0)) { chooseWeek(shift: 0) }
                option("다음 주", detail: weekLabel(shift: 1)) { chooseWeek(shift: 1) }
                option("다다음 주", detail: weekLabel(shift: 2)) { chooseWeek(shift: 2) }
            }
        case .representativeWeekCheck:
            VStack(spacing: 10) {
                primary("이 주로 정하기") { coordinator.send(.confirmRepresentativeWeek(true)) }
                secondary("다른 주 고르기") { coordinator.send(.confirmRepresentativeWeek(false)) }
            }
        case .calendarEvents:
            calendarEventSelection
        case .calendarEventConfirmation:
            calendarConfirmation
        case .calendarEventRecurrenceEditor:
            recurrenceEditor
        case .sleepEditor:
            sleepEditor
        case .manualWake, .manualSleep, .weekendDifference, .weekendSleep:
            legacySleepBridge
        case .fixedCommitmentPrompt:
            VStack(spacing: 10) {
                primary("추가하기") {
                    resetFixedEditor()
                    coordinator.send(.chooseAddFixedCommitment(true))
                }
                secondary("더 없어요") {
                    coordinator.send(.chooseAddFixedCommitment(false))
                }
            }
        case .fixedCommitmentEditor:
            fixedCommitmentEditor
        case .fixedCommitmentTravel, .fixedCommitmentTravelEditor:
            legacyTravelBridge
        case .dailyPatternPrompt:
            VStack(spacing: 10) {
                primary("추가하기") {
                    dailyDraft = .clean()
                    coordinator.send(.chooseAddDailyPattern(true))
                }
                secondary("더 없어요") { coordinator.send(.chooseAddDailyPattern(false)) }
            }
        case .dailyPatternShape:
            VStack(spacing: 10) {
                primary("생활시간 입력하기") {
                    coordinator.send(.chooseDailyPatternShape(.fixed))
                }
                secondary("추가 취소") {
                    coordinator.send(.cancelRealityPatternEdit)
                }
            }
        case .dailyPatternEditor:
            dailyLifeEditor
        case .realityReview:
            realityReview
        case .lifeArea:
            lifeAreaEditor
        case .project:
            projectEditor
        case .routine:
            routineEditor
        case .lifeStructureReview:
            lifeStructureReview
        case .calendarCopy:
            if let calendarCopyModel {
                FirstRunCalendarCopyStep(viewModel: calendarCopyModel) {
                    coordinator.send(.finishCalendarCopy)
                }
            }
        case .ready:
            ready
        }
    }

    private var showsWeeklyFrame: Bool {
        switch coordinator.state.chapter {
        case .representativeWeekCheck, .calendarEvents, .calendarEventConfirmation,
             .calendarEventRecurrenceEditor, .sleepEditor, .manualWake, .manualSleep,
             .weekendDifference, .weekendSleep, .fixedCommitmentPrompt,
             .fixedCommitmentEditor, .fixedCommitmentTravel,
             .fixedCommitmentTravelEditor, .dailyPatternPrompt, .dailyPatternShape,
             .dailyPatternEditor, .realityReview:
            true
        default:
            false
        }
    }

    private var weeklyFrameModel: FirstRunWeeklyFrameModel {
        FirstRunWeeklyFrameModel(
            patterns: framePatterns,
            calendarEvents: coordinator.state.draft.calendarEvents,
            calendar: calendar
        )
    }

    private var realityOverlapWarnings: [FirstRunRealityOverlapWarning] {
        FirstRunRealityOverlapAnalyzer.warnings(patterns: framePatterns)
    }

    private var realityOverlapNotice: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 8) {
                Label("겹치는 시간이 있어요", systemImage: "exclamationmark.triangle.fill")
                    .font(.marune(.subheadline, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.amber)
                ForEach(realityOverlapWarnings) { warning in
                    Text(warning.message)
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("실제 생활이 맞다면 그대로 진행해도 돼요. 실수라면 해당 항목을 수정해 주세요.")
                    .font(.marune(.caption2))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("firstRun.realityOverlapWarning")
    }

    private var framePatterns: [RecurringTimePatternWriteValues] {
        var values = coordinator.state.knownFacts.recurringPatterns.map(writeValues)
        values.append(contentsOf: coordinator.state.draft.patternWrites)
        switch coordinator.state.chapter {
        case .fixedCommitmentEditor:
            removeEditedReality(from: &values)
            if let preview = try? fixedPreview() { values.append(contentsOf: preview) }
        case .dailyPatternEditor:
            removeEditedReality(from: &values)
            if let preview = try? dailyPreview() { values.append(contentsOf: preview) }
        default:
            break
        }
        return values
    }

    private var sleepEditor: some View {
        VStack(spacing: 14) {
            FirstRunDayGroupEditor(
                draft: $sleepDraft,
                startTitle: "자는 시간",
                endTitle: "일어나는 시간",
                dayNote: LifeFrameKindRule.sleepNightNote
            )
            primary("확인") {
                do {
                    let values = try FirstRunPatternFactory.sleep(from: sleepDraft)
                    validationMessage = nil
                    coordinator.send(.confirmSleep(values))
                } catch {
                    validationMessage = dayPatternMessage(error)
                }
            }
            .accessibilityIdentifier("firstRun.sleep.confirm")
            if coordinator.state.draft.realityEdit != nil {
                secondary("수정 취소") { coordinator.send(.cancelRealityPatternEdit) }
                    .accessibilityIdentifier("firstRun.reality.edit.cancel")
            }
        }
    }

    private var fixedCommitmentEditor: some View {
        VStack(spacing: 14) {
            MaruneSurface {
                MaruneTextInput(
                    title: "일정 이름",
                    placeholder: "예: 월·수 수업, 출근, 알바",
                    text: $fixedDraft.label,
                    accessibilityIdentifier: "firstRun.fixed.label",
                    focus: $isPrimaryTextInputFocused,
                    errorMessage: inputError(for: .fixedLabel),
                    errorAccessibilityIdentifier: FirstRunValidatedInput.fixedLabel.errorIdentifier
                )
                .id(FirstRunValidatedInput.fixedLabel.anchorID)
            }
            FirstRunDayGroupEditor(
                draft: $fixedDraft.dayPattern,
                startTitle: "시작",
                endTitle: "종료",
                allowsTravelRows: true
            )
            MaruneSurface {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("기간 정하기", isOn: $activePeriodEnabled)
                        .tint(MaruneVisualFoundation.amber)
                    if activePeriodEnabled {
                        DatePicker("시작일", selection: $activeStartDate, displayedComponents: .date)
                            .datePickerStyle(.compact)
                            .colorScheme(.dark)
                            .tint(MaruneVisualFoundation.amber)
                            .accessibilityIdentifier("firstRun.fixed.activeStartDate")
                        DatePicker("종료일", selection: $activeEndDate, in: activeStartDate..., displayedComponents: .date)
                            .datePickerStyle(.compact)
                            .colorScheme(.dark)
                            .tint(MaruneVisualFoundation.amber)
                            .accessibilityIdentifier("firstRun.fixed.activeEndDate")
                    } else {
                        Text("계속 반복")
                            .font(.marune(.caption))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                    }
                }
            }
            primary(coordinator.state.draft.realityEdit == nil ? "이 일정 추가" : "수정 저장") {
                guard requireInput(
                    .fixedLabel,
                    value: fixedDraft.label,
                    message: "일정 이름을 입력해 주세요."
                ) else { return }
                do {
                    let values = try fixedPreview()
                    clearInputValidation()
                    coordinator.send(.addFixedCommitments(values))
                } catch {
                    validationMessage = dayPatternMessage(error)
                }
            }
            .accessibilityIdentifier("firstRun.fixed.confirm")
            secondary(coordinator.state.draft.realityEdit == nil ? "추가 취소" : "수정 취소") {
                coordinator.send(.cancelRealityPatternEdit)
            }
            .accessibilityIdentifier("firstRun.reality.edit.cancel")
        }
    }

    private var dailyLifeEditor: some View {
        VStack(spacing: 14) {
            MaruneSurface {
                MaruneTextInput(
                    title: "생활시간 이름",
                    placeholder: "예: 저녁 식사, 씻고 준비하기",
                    text: $dailyDraft.label,
                    accessibilityIdentifier: "firstRun.daily.label",
                    focus: $isPrimaryTextInputFocused,
                    errorMessage: inputError(for: .dailyLabel),
                    errorAccessibilityIdentifier: FirstRunValidatedInput.dailyLabel.errorIdentifier
                )
                .id(FirstRunValidatedInput.dailyLabel.anchorID)
            }
            FirstRunDayGroupEditor(
                draft: $dailyDraft.dayPattern,
                startTitle: "시작",
                endTitle: "종료",
                allowsFlexibleRows: true
            )
            primary(coordinator.state.draft.realityEdit == nil ? "이 생활시간 추가" : "수정 저장") {
                guard requireInput(
                    .dailyLabel,
                    value: dailyDraft.label,
                    message: "생활시간 이름을 입력해 주세요."
                ) else { return }
                do {
                    let values = try dailyPreview()
                    clearInputValidation()
                    coordinator.send(.addDailyPatterns(values))
                } catch {
                    validationMessage = dayPatternMessage(error)
                }
            }
            .accessibilityIdentifier("firstRun.daily.confirm")
            secondary(coordinator.state.draft.realityEdit == nil ? "추가 취소" : "수정 취소") {
                coordinator.send(.cancelRealityPatternEdit)
            }
            .accessibilityIdentifier("firstRun.reality.edit.cancel")
        }
    }

    private var realityReview: some View {
        VStack(spacing: 14) {
            ForEach(realityGroups) { group in
                Button {
                    if group.isDraft { activeReviewSheet = .reality(group) }
                } label: {
                    realityReviewRow(group)
                }
                .buttonStyle(.plain)
                .disabled(!group.isDraft)
            }
            Menu {
                Button("고정된 일정") {
                    resetFixedEditor()
                    coordinator.send(.openRealityEditor(.fixedCommitment))
                }
                Button("식사·준비 같은 생활시간") {
                    dailyDraft = .clean()
                    coordinator.send(.openRealityEditor(.lifeMaintenance))
                }
            } label: {
                Label("생활시간 추가", systemImage: "plus")
                    .font(.marune(.subheadline, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.lavender)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            Text("바꿀 항목은 눌러서 수정할 수 있어요.")
                .font(.marune(.caption))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            primary("맞아요") { coordinator.send(.confirmReality) }
                .accessibilityIdentifier("firstRun.reality.confirm")
        }
    }

    private var lifeAreaEditor: some View {
        VStack(spacing: 14) {
            FirstRunLifeStructureView(model: lifeMap)
            MaruneSurface {
                VStack(alignment: .leading, spacing: 12) {
                    Text("계속 챙기고 싶은 카테고리")
                        .font(.marune(.subheadline, weight: .semibold))
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach(areaChoiceNames, id: \.self) { name in
                            let isSelected = selectedAreas.contains(name)
                            Button {
                                if isSelected { selectedAreas.remove(name) }
                                else { selectedAreas.insert(name) }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : areaIcon(for: name))
                                    Text(name)
                                }
                                    .font(.marune(.caption, weight: .semibold))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(11)
                                    .background(
                                        isSelected
                                            ? MaruneVisualFoundation.indigo.opacity(0.72)
                                            : MaruneVisualFoundation.surfaceRaised,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("firstRun.area.choice.\(name)")
                            .accessibilityValue(isSelected ? "선택됨" : "선택 안 됨")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    HStack(alignment: .bottom, spacing: 8) {
                        MaruneTextInput(
                            title: "직접 추가",
                            placeholder: "예: 창작, 연구, 여행",
                            text: $customArea,
                            accessibilityIdentifier: "firstRun.area.custom",
                            focus: $isPrimaryTextInputFocused,
                            errorMessage: inputError(for: .customArea),
                            errorAccessibilityIdentifier: FirstRunValidatedInput.customArea.errorIdentifier
                        )
                        .id(FirstRunValidatedInput.customArea.anchorID)
                        .onSubmit(addCustomArea)
                        Button {
                            addCustomArea()
                        } label: {
                            Image(systemName: "plus")
                                .frame(width: 44, height: 44)
                                .background(MaruneVisualFoundation.surfaceRaised, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("카테고리 추가")
                        .accessibilityIdentifier("firstRun.area.addCustom")
                    }
                }
            }
            primary("선택 완료") { finishAreaSelection(skip: false) }
                .disabled(selectedAreas.isEmpty && trimmed(customArea).isEmpty)
            secondary("지금은 없어요") { finishAreaSelection(skip: true) }
        }
    }

    private var projectEditor: some View {
        VStack(spacing: 14) {
            FirstRunLifeStructureView(model: lifeMap)
            MaruneSurface {
                VStack(alignment: .leading, spacing: 12) {
                    MaruneTextInput(
                        title: "프로젝트",
                        placeholder: "예: 취업 포트폴리오 완성하기",
                        text: $projectTitle,
                        accessibilityIdentifier: "firstRun.project.title",
                        focus: $isPrimaryTextInputFocused,
                        errorMessage: inputError(for: .projectTitle),
                        errorAccessibilityIdentifier: FirstRunValidatedInput.projectTitle.errorIdentifier
                    )
                    .id(FirstRunValidatedInput.projectTitle.anchorID)
                    .onSubmit(addProject)
                    areaPicker(
                        title: "어느 카테고리의 프로젝트인가요?",
                        selection: $projectAreaSelection,
                        accessibilityIdentifier: "firstRun.project.area"
                    )
                    Text("구체적인 일은 나중에 할 일로 나눠도 돼요.")
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                    primary("프로젝트 추가") { addProject() }
                }
            }
            secondary(
                coordinator.state.draft.lifeStructure.projects.isEmpty
                    ? "지금은 없어요" : "프로젝트 입력 마치기"
            ) { finishProjects() }
        }
    }

    private var routineEditor: some View {
        VStack(spacing: 14) {
            FirstRunLifeStructureView(model: lifeMap)
            MaruneSurface {
                VStack(alignment: .leading, spacing: 12) {
                    MaruneTextInput(
                        title: "루틴",
                        placeholder: "예: 운동, 독서",
                        text: $routineTitle,
                        accessibilityIdentifier: "firstRun.routine.title",
                        focus: $isPrimaryTextInputFocused,
                        errorMessage: inputError(for: .routineTitle),
                        errorAccessibilityIdentifier: FirstRunValidatedInput.routineTitle.errorIdentifier
                    )
                    .id(FirstRunValidatedInput.routineTitle.anchorID)
                    .onSubmit(addRoutine)
                    areaPicker(
                        title: "어느 카테고리의 루틴인가요?",
                        selection: $routineAreaSelection,
                        accessibilityIdentifier: "firstRun.routine.area"
                    )
                    Text("일주일에 몇 번 하고 싶나요?")
                        .font(.marune(.subheadline, weight: .semibold))
                    HStack(spacing: 5) {
                        ForEach(1 ... 7, id: \.self) { value in
                            Button("\(value)") { routineDesired = value }
                                .buttonStyle(.plain)
                                .font(.marune(.caption, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .background(
                                    routineDesired == value
                                        ? MaruneVisualFoundation.indigo
                                        : MaruneVisualFoundation.surfaceRaised,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .accessibilityIdentifier("firstRun.routine.desired.\(value)")
                        }
                    }
                    Text(routineDesired == 7 ? "매일 목표" : "주 \(routineDesired)회 목표")
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.lavender)
                    Toggle("최소 횟수 정하기", isOn: $routineHasMinimum)
                        .tint(MaruneVisualFoundation.amber)
                    if routineHasMinimum {
                        Picker("최소 횟수", selection: $routineMinimum) {
                            ForEach(1 ... max(1, routineDesired), id: \.self) {
                                Text("최소 \($0)회").tag($0)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    Text("한 번에 얼마나 할지는 나중에 정해도 돼요.")
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                    primary("루틴 추가") { addRoutine() }
                }
            }
            secondary(
                coordinator.state.draft.lifeStructure.routines.isEmpty
                    ? "지금은 없어요" : "루틴 입력 마치기"
            ) { finishRoutines() }
        }
    }

    private var lifeStructureReview: some View {
        VStack(spacing: 14) {
            FirstRunLifeStructureView(
                model: lifeMap,
                expanded: true,
                onSelectArea: openAreaDraft,
                onSelectProject: openProjectDraft,
                onSelectRoutine: openRoutineDraft
            )
            Menu {
                Button("카테고리 추가") { openNewAreaDraft() }
                Button("프로젝트 추가") { openNewProjectDraft() }
                Button("루틴 추가") { openNewRoutineDraft() }
            } label: {
                Label("내 삶에 항목 추가", systemImage: "plus")
                    .font(.marune(.subheadline, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.lavender)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            primary("이대로 저장") { coordinator.send(.confirmLifeStructure) }
                .accessibilityIdentifier("firstRun.lifeStructure.confirm")
        }
    }

    private var ready: some View {
        VStack(spacing: 16) {
            Image(systemName: "sparkles")
                .font(.system(size: 42))
                .foregroundStyle(MaruneVisualFoundation.amber)
                .accessibilityHidden(true)
            Text("준비가 끝났어요.")
                .font(.marune(.title3, weight: .semibold))
                .multilineTextAlignment(.center)
            primary("시작하기") { coordinator.send(.complete) }
                .accessibilityIdentifier("firstRun.ready.start")
        }
        .padding(.top, 8)
    }

    private var calendarSourceSelection: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(coordinator.state.draft.calendars, id: \.calendarIdentifier) { source in
                    Toggle(isOn: Binding(
                        get: { selectedCalendars.contains(source.calendarIdentifier) },
                        set: { enabled in
                            if enabled { selectedCalendars.insert(source.calendarIdentifier) }
                            else { selectedCalendars.remove(source.calendarIdentifier) }
                        }
                    )) {
                        VStack(alignment: .leading) {
                            Text(source.title)
                            Text(source.sourceTitle)
                                .font(.marune(.caption))
                                .foregroundStyle(MaruneVisualFoundation.secondary)
                        }
                    }
                    .tint(MaruneVisualFoundation.amber)
                }
                primary("선택 완료") {
                    coordinator.send(.confirmCalendarSources(selectedCalendars))
                }
                .disabled(selectedCalendars.isEmpty)
            }
        }
    }

    private var calendarEventSelection: some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(coordinator.state.draft.calendarEvents) { event in
                    Toggle(isOn: Binding(
                        get: { selectedEvents.contains(event.id) },
                        set: { enabled in
                            if enabled { selectedEvents.insert(event.id) }
                            else { selectedEvents.remove(event.id) }
                        }
                    )) {
                        VStack(alignment: .leading) {
                            Text(event.title)
                            Text(event.isAllDay ? "종일" : event.start.formatted(date: .abbreviated, time: .shortened))
                                .font(.marune(.caption))
                                .foregroundStyle(MaruneVisualFoundation.secondary)
                        }
                    }
                    .disabled(event.isAllDay)
                    .tint(MaruneVisualFoundation.amber)
                }
                primary("선택 완료") {
                    coordinator.send(.chooseCalendarEvents(Array(selectedEvents)))
                }
            }
        }
    }

    private var calendarConfirmation: some View {
        Group {
            if let event = coordinator.state.currentCalendarEvent {
                MaruneSurface {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(event.title).font(.marune(.title3, weight: .bold))
                        Text(event.start.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                        switch event.recurrence {
                        case .weekly:
                            primary("이 반복으로 추가") {
                                coordinator.send(.confirmCurrentCalendarEvent(
                                    FirstRunCalendarPatternDraftBuilder.make(event: event, calendar: calendar)
                                ))
                            }
                            secondary("평소 반복이 아니에요") {
                                coordinator.send(.confirmCurrentCalendarEvent(nil))
                            }
                        case .none:
                            Text("캘린더에는 반복 규칙이 없어요.")
                                .font(.marune(.caption))
                                .foregroundStyle(MaruneVisualFoundation.secondary)
                            primary("평소에도 반복돼요") {
                                coordinator.send(.editCurrentCalendarEventRecurrence)
                            }
                            secondary("이번에만 있어요") {
                                coordinator.send(.confirmCurrentCalendarEvent(nil))
                            }
                        case .unsupportedExplicit:
                            Text("이 반복은 가져올 수 없어요. 직접 입력해 주세요.")
                                .font(.marune(.caption))
                            primary("직접 입력") {
                                coordinator.send(.confirmCurrentCalendarEvent(nil))
                            }
                        }
                    }
                }
            }
        }
    }

    private var recurrenceEditor: some View {
        VStack(spacing: 12) {
            MaruneSurface {
                VStack(alignment: .leading, spacing: 10) {
                    Text("반복 요일").font(.marune(.subheadline, weight: .semibold))
                    FirstRunWeekdayChips(selection: $entryWeekdays)
                }
            }
            primary("이 반복 확인") {
                guard let event = coordinator.state.currentCalendarEvent,
                      let weekdays = weekdaySet(entryWeekdays),
                      let pattern = FirstRunCalendarPatternDraftBuilder.make(
                        event: event,
                        calendar: calendar,
                        confirmedWeekdays: weekdays
                      ) else { return }
                coordinator.send(.confirmCurrentCalendarEvent(pattern))
            }
            .disabled(entryWeekdays.isEmpty)
        }
    }

    private var legacySleepBridge: some View {
        VStack(spacing: 10) {
            primary("수면시간 입력") {
                let values = try? FirstRunPatternFactory.sleep(from: sleepDraft)
                if let values { coordinator.send(.confirmSleep(values)) }
            }
        }
    }

    private var legacyTravelBridge: some View {
        VStack(spacing: 10) {
            Text("이동시간은 정해진 반복 일정에서 함께 입력해요.")
                .font(.marune(.caption))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            secondary("정해진 반복 일정으로 돌아가기") {
                coordinator.send(.setFixedCommitmentTravelRequired(false))
            }
        }
    }

    private var lifeMap: FirstRunLifeMapModel {
        FirstRunLifeMapModel(
            knownFacts: coordinator.state.knownFacts,
            draft: coordinator.state.draft.lifeStructure
        )
    }

    private func removeEditedReality(from values: inout [RecurringTimePatternWriteValues]) {
        guard let edit = coordinator.state.draft.realityEdit else { return }
        let label = edit.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        values.removeAll {
            $0.kind == edit.kind
                && $0.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == label
        }
    }

    private var lifeAreaChoices: [LifeAreaDraftChoice] {
        areaOptions.map {
            LifeAreaDraftChoice(
                id: $0.key,
                title: $0.title,
                draftID: $0.draftID,
                existingID: $0.existingID
            )
        }
    }

    private var realityGroups: [RealityGroup] {
        var groups: [String: RealityGroup] = [:]
        var order: [String] = []
        let existing = coordinator.state.knownFacts.recurringPatterns.map(writeValues)
        for (value, isDraft) in existing.map({ ($0, false) })
            + coordinator.state.draft.patternWrites.map({ ($0, true) }) {
            let key = "\(value.kind.rawValue)|\(value.label.lowercased())|\(isDraft)"
            if groups[key] == nil {
                order.append(key)
                groups[key] = RealityGroup(
                    id: key,
                    title: value.label,
                    kind: value.kind,
                    summaries: [],
                    isDraft: isDraft
                )
            }
            groups[key]?.summaries.append(FirstRunHumanFormatter.pattern(value))
        }
        return order.compactMap { groups[$0] }
    }

    private func realityReviewRow(_ group: RealityGroup) -> some View {
        MaruneSurface {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: group.icon)
                    .foregroundStyle(group.color)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 5) {
                    Text(group.title).font(.marune(.subheadline, weight: .semibold))
                    ForEach(group.summaries, id: \.self) { summary in
                        Text(summary)
                            .font(.marune(.caption))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                    }
                }
                Spacer()
                if group.isDraft {
                    Image(systemName: "chevron.right")
                        .font(.marune(.caption))
                        .foregroundStyle(MaruneVisualFoundation.lavender)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityHint(group.isDraft ? "눌러서 자세히 보거나 수정" : "이미 저장된 생활시간")
        .accessibilityIdentifier("firstRun.reality.item.\(group.kind.rawValue).\(group.title)")
    }

    private func editReality(_ group: RealityGroup) {
        let values = coordinator.state.draft.patternWrites.filter {
            $0.kind == group.kind && $0.label.caseInsensitiveCompare(group.title) == .orderedSame
        }
        switch group.kind {
        case .sleep:
            sleepDraft = Self.dayPattern(from: values, requiresCompleteWeek: true)
        case .fixedCommitment:
            fixedDraft = .clean()
            fixedDraft.label = group.title
            fixedDraft.dayPattern = Self.dayPattern(from: values, requiresCompleteWeek: false)
            fixedDraft.activeStartDateKey = values.first?.activeStartDateKey
            fixedDraft.activeEndDateKey = values.first?.activeEndDateKey
            let activePeriod = FirstRunActivePeriodEditorState.hydrated(
                startDateKey: fixedDraft.activeStartDateKey,
                endDateKey: fixedDraft.activeEndDateKey,
                referenceNow: referenceNow,
                calendar: calendar
            )
            activePeriodEnabled = activePeriod.enabled
            activeStartDate = activePeriod.startDate
            activeEndDate = activePeriod.endDate
        default:
            dailyDraft = .clean()
            dailyDraft.label = group.title
            dailyDraft.dayPattern = Self.dayPattern(from: values, requiresCompleteWeek: false)
        }
        coordinator.send(.editRealityPattern(label: group.title, kind: group.kind))
    }

    private func openAreaDraft(_ area: FirstRunLifeMapArea) {
        guard let value = area.draft else { return }
        activeReviewSheet = .lifeStructure(.area(value))
    }

    private func openProjectDraft(_ leaf: FirstRunLifeMapLeaf) {
        guard case .project(let value) = leaf.draft else { return }
        activeReviewSheet = .lifeStructure(.project(value))
    }

    private func openRoutineDraft(_ leaf: FirstRunLifeMapLeaf) {
        guard case .routine(let value) = leaf.draft else { return }
        activeReviewSheet = .lifeStructure(.routine(value))
    }

    private func openNewAreaDraft() {
        projectSequence += 1
        activeReviewSheet = .lifeStructure(.area(FirstRunAreaDraft(
            id: "review-area-\(projectSequence)",
            name: "",
            symbolName: nil
        )))
    }

    private func openNewProjectDraft() {
        projectSequence += 1
        activeReviewSheet = .lifeStructure(.project(FirstRunProjectDraft(
            id: "review-project-\(projectSequence)",
            title: "",
            areaDraftID: nil,
            existingAreaID: nil
        )))
    }

    private func openNewRoutineDraft() {
        routineSequence += 1
        activeReviewSheet = .lifeStructure(.routine(FirstRunRoutineDraft(
            id: "review-routine-\(routineSequence)",
            title: "",
            target: .desired(3),
            areaDraftID: nil,
            existingAreaID: nil
        )))
    }

    private func applyLifeStructureEdit(_ target: LifeStructureEditTarget) {
        switch target {
        case .area(let value): coordinator.send(.updateLifeAreaDraft(value))
        case .project(let value): coordinator.send(.updateProjectDraft(value))
        case .routine(let value): coordinator.send(.updateRoutineDraft(value))
        }
    }

    private func deleteLifeStructureDraft(_ target: LifeStructureEditTarget) {
        switch target {
        case .area(let value): coordinator.send(.removeLifeAreaDraft(value.id))
        case .project(let value): coordinator.send(.removeProjectDraft(value.id))
        case .routine(let value): coordinator.send(.removeRoutineDraft(value.id))
        }
    }

    /// The editor's rows for stored items. It is static so that a test can check that a sleep
    /// comes back by the days it starts and in its own 평일/주말 groups.
    nonisolated static func dayPattern(
        from values: [RecurringTimePatternWriteValues],
        requiresCompleteWeek: Bool
    ) -> FirstRunDayPatternDraft {
        let isSleep = !values.isEmpty && values.allSatisfy { $0.kind == .sleep }
        let rows = values.enumerated().map { index, value in
            let start: Int
            let duration: Int
            let requiredMinutes: Int?
            switch value.timeShape {
            case .fixed(let minute, let length):
                (start, duration, requiredMinutes) = (minute, length, nil)
            case .flexibleProtected(let minute, let window, let required):
                (start, duration, requiredMinutes) = (minute, window, required)
            }
            // A sleep's rows hold the days it starts, which `FirstRunPatternFactory.sleep` stores back.
            let shown = value.kind == .sleep
                ? RecurringTimePatternDaySemantics.sleepShownDays(
                    ofStored: value.weekdays,
                    shape: value.timeShape
                )
                : value.weekdays
            let weekdays = Set((1 ... 7).filter { shown.contains(calendarWeekday: $0) })
            return FirstRunClockRowDraft(
                id: "edit-\(index)",
                weekdays: weekdays,
                startMinute: start,
                endMinute: (start + duration) % 1_440,
                requiredMinutes: requiredMinutes,
                travelBeforeMinutes: value.travelBeforeMinutes,
                travelAfterMinutes: value.travelAfterMinutes
            )
        }
        var result: FirstRunDayPatternDraft
        let groups = FirstRunDayPatternDraft.weekdayWeekendDays(sleep: isSleep)
        if rows.count == 1, rows[0].weekdays == Set(1 ... 7) {
            result = FirstRunDayPatternDraft.everyDay(
                startMinute: rows[0].startMinute,
                endMinute: rows[0].endMinute
            )
            result.requiresCompleteWeek = requiresCompleteWeek
            result.rows[0].requiredMinutes = rows[0].requiredMinutes
            result.rows[0].travelBeforeMinutes = rows[0].travelBeforeMinutes
            result.rows[0].travelAfterMinutes = rows[0].travelAfterMinutes
        } else if rows.count == 2,
                  let weekday = rows.first(where: { $0.weekdays == groups.weekday }),
                  let weekend = rows.first(where: { $0.weekdays == groups.weekend }) {
            result = FirstRunDayPatternDraft(
                mode: .weekdayWeekend,
                rows: [weekday, weekend],
                requiresCompleteWeek: requiresCompleteWeek,
                canonicalStartMinute: weekday.startMinute,
                canonicalEndMinute: weekday.endMinute
            )
        } else {
            result = .custom(rows: rows, requiresCompleteWeek: requiresCompleteWeek)
        }
        result.holdsSleepDays = isSleep
        return result
    }

    private func fixedPreview() throws -> [RecurringTimePatternWriteValues] {
        var value = fixedDraft
        if activePeriodEnabled {
            value.activeStartDateKey = dateKey(activeStartDate)
            value.activeEndDateKey = dateKey(activeEndDate)
        } else {
            value.activeStartDateKey = nil
            value.activeEndDateKey = nil
        }
        return try FirstRunPatternFactory.fixedCommitment(from: value)
    }

    private func dailyPreview() throws -> [RecurringTimePatternWriteValues] {
        var value = dailyDraft
        value.timeMode = .fixed
        return try FirstRunPatternFactory.dailyLife(from: value)
    }

    private var areaChoiceNames: [String] {
        var result = Self.areaSuggestions.map { $0.0 }
        for name in customAreaChoices + selectedAreas.sorted() where
            !result.contains(where: { normalizedAreaName($0) == normalizedAreaName(name) }) {
            result.append(name)
        }
        return result
    }

    private func areaIcon(for name: String) -> String {
        Self.areaSuggestions.first { $0.0 == name }?.1 ?? "square.grid.2x2.fill"
    }

    private func normalizedAreaName(_ value: String) -> String {
        trimmed(value).lowercased()
    }

    private func addCustomArea() {
        let clean = trimmed(customArea)
        guard requireInput(
            .customArea,
            value: clean,
            message: "추가할 카테고리 이름을 입력해 주세요."
        ) else { return }

        let selectedName: String
        if let existing = areaChoiceNames.first(where: {
            normalizedAreaName($0) == normalizedAreaName(clean)
        }) {
            selectedName = existing
        } else {
            customAreaChoices.append(clean)
            selectedName = clean
        }
        selectedAreas.insert(selectedName)
        customArea = ""
        clearInputValidation()
        isPrimaryTextInputFocused = false
    }

    private func finishAreaSelection(skip: Bool) {
        if !trimmed(customArea).isEmpty {
            showInputError(
                .customArea,
                message: "작성 중인 카테고리는 + 버튼으로 추가하거나 입력을 지워 주세요."
            )
            return
        }
        let ordered = skip ? [] : areaChoiceNames.filter(selectedAreas.contains)
        confirmAreas(ordered)
    }

    private func confirmAreas(_ names: [String]) {
        coordinator.send(.setAreas(names.enumerated().map { index, name in
            FirstRunAreaDraft(
                id: "area-\(index)-\(name.lowercased())",
                name: name,
                symbolName: Self.areaSuggestions.first { $0.0 == name }?.1
            )
        }))
    }

    private func addProject() {
        let clean = trimmed(projectTitle)
        guard requireInput(
            .projectTitle,
            value: clean,
            message: "프로젝트 이름을 입력해 주세요."
        ) else { return }
        projectSequence += 1
        let area = areaOptions.first { $0.key == projectAreaSelection }
        coordinator.send(.addProject(FirstRunProjectDraft(
            id: "project-\(projectSequence)-\(clean.lowercased())",
            title: clean,
            areaDraftID: area?.draftID,
            existingAreaID: area?.existingID
        )))
        projectTitle = ""
        clearInputValidation()
    }

    private func addRoutine() {
        let clean = trimmed(routineTitle)
        guard requireInput(
            .routineTitle,
            value: clean,
            message: "루틴 이름을 입력해 주세요."
        ) else { return }
        routineSequence += 1
        routineMinimum = min(max(1, routineMinimum), routineDesired)
        let target: FirstRunRoutineTarget = routineHasMinimum
            ? .band(minimum: routineMinimum, desired: routineDesired)
            : .desired(routineDesired)
        let area = areaOptions.first { $0.key == routineAreaSelection }
        coordinator.send(.addRoutine(FirstRunRoutineDraft(
            id: "routine-\(routineSequence)-\(clean.lowercased())",
            title: clean,
            target: target,
            areaDraftID: area?.draftID,
            existingAreaID: area?.existingID
        )))
        routineTitle = ""
        routineHasMinimum = false
        clearInputValidation()
    }

    private func finishProjects() {
        guard trimmed(projectTitle).isEmpty else {
            showInputError(
                .projectTitle,
                message: "작성 중인 프로젝트를 먼저 추가하거나 입력을 지워 주세요."
            )
            return
        }
        coordinator.send(.finishProjects)
    }

    private func finishRoutines() {
        guard trimmed(routineTitle).isEmpty else {
            showInputError(
                .routineTitle,
                message: "작성 중인 루틴을 먼저 추가하거나 입력을 지워 주세요."
            )
            return
        }
        coordinator.send(.finishRoutines)
    }

    @discardableResult
    private func requireInput(
        _ field: FirstRunValidatedInput,
        value: String,
        message: String
    ) -> Bool {
        guard !trimmed(value).isEmpty else {
            showInputError(field, message: message)
            return false
        }
        return true
    }

    private func showInputError(_ field: FirstRunValidatedInput, message: String) {
        validationMessage = message
        inputValidationField = field
        isPrimaryTextInputFocused = false
        Task { @MainActor in
            await Task.yield()
            isPrimaryTextInputFocused = true
            UIAccessibility.post(notification: .announcement, argument: message)
        }
    }

    private func inputError(for field: FirstRunValidatedInput) -> String? {
        inputValidationField == field ? validationMessage : nil
    }

    private func clearInputValidation(
        _ field: FirstRunValidatedInput? = nil,
        when value: String? = nil
    ) {
        if let field, inputValidationField != field { return }
        if let value, trimmed(value).isEmpty { return }
        inputValidationField = nil
        validationMessage = nil
    }

    private func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var areaOptions: [(key: String, title: String, draftID: String?, existingID: UUID?)] {
        let existing = coordinator.state.knownFacts.areas.map {
            ("existing:\($0.id.uuidString)", $0.name, String?.none, Optional($0.id))
        }
        let drafts = coordinator.state.draft.lifeStructure.areas.map {
            ("draft:\($0.id)", $0.name, Optional($0.id), UUID?.none)
        }
        return (existing + drafts).sorted { $0.1 < $1.1 }
    }

    private func areaPicker(
        title: String,
        selection: Binding<String>,
        accessibilityIdentifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.marune(.caption, weight: .semibold)).foregroundStyle(MaruneVisualFoundation.secondary)
            Picker(title, selection: selection) {
                Text("연결 안 함").tag("")
                ForEach(areaOptions, id: \.key) { area in Text(area.title).tag(area.key) }
            }
            .pickerStyle(.menu)
            .tint(MaruneVisualFoundation.lavender)
            .accessibilityIdentifier(accessibilityIdentifier)
        }
    }

    private func choices<T>(_ values: [(String, T)], action: @escaping (T) -> Void) -> some View {
        VStack(spacing: 10) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                option(value.0) { action(value.1) }
            }
        }
    }

    private func option(
        _ title: String,
        detail: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            MaruneSurface {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.marune(.headline))
                        if let detail {
                            Text(detail).font(.marune(.caption)).foregroundStyle(MaruneVisualFoundation.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(MaruneVisualFoundation.lavender)
                }
            }
        }
        .buttonStyle(.plain)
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

    private func writeValues(_ value: RecurringTimePatternValue) -> RecurringTimePatternWriteValues {
        RecurringTimePatternWriteValues(
            label: value.label,
            kind: value.kind,
            weekdays: value.weekdays,
            timeShape: value.timeShape,
            treatment: value.treatment,
            activeStartDateKey: value.activeStartDateKey,
            activeEndDateKey: value.activeEndDateKey,
            travelBeforeMinutes: value.travelBeforeMinutes,
            travelAfterMinutes: value.travelAfterMinutes,
            origin: value.origin,
            provenance: value.provenance
        )
    }

    private func weekdaySet(_ values: Set<Int>) -> RecurringWeekdaySet? {
        try? RecurringWeekdaySet(bitmask: values.reduce(0) { $0 | (1 << ($1 - 1)) })
    }

    private func dayPatternMessage(_ error: Error) -> String {
        switch error {
        case FirstRunDayPatternError.duplicateWeekday:
            "같은 요일이 두 시간 패턴에 들어가 있어요. 한 곳만 선택해 주세요."
        case FirstRunDayPatternError.unassignedWeekdays(let days):
            "아직 시간을 정하지 않은 요일이 있어요: \(days.map(weekdayName).joined(separator: "·"))"
        case FirstRunDayPatternError.emptyRow:
            "각 시간 패턴에 요일을 하나 이상 선택해 주세요."
        case FirstRunDayPatternError.zeroDuration:
            "시작과 종료 시간을 다르게 선택해 주세요."
        case FirstRunDayPatternError.emptyLabel:
            "이름을 입력해 주세요."
        case FirstRunDayPatternError.invalidRequiredDuration:
            "필요한 시간은 선택한 범위보다 길 수 없어요."
        default:
            "입력한 시간과 요일을 다시 확인해 주세요."
        }
    }

    private func weekdayName(_ weekday: Int) -> String {
        [1: "일", 2: "월", 3: "화", 4: "수", 5: "목", 6: "금", 7: "토"][weekday] ?? "?"
    }

    private func dateKey(_ date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    private func resetFixedEditor() {
        fixedDraft = .clean()
        let activePeriod = FirstRunActivePeriodEditorState.fresh(
            referenceNow: referenceNow,
            calendar: calendar
        )
        activePeriodEnabled = activePeriod.enabled
        activeStartDate = activePeriod.startDate
        activeEndDate = activePeriod.endDate
    }

    private func synchronizeSelections() {
        selectedCalendars = coordinator.state.draft.selectedCalendarIDs
        selectedEvents = Set(coordinator.state.draft.selectedCalendarEventIDs)
    }

    /// The copy step's screen, made once when its chapter opens, for the calendars First Run chose.
    private func prepareCalendarCopy() {
        guard coordinator.state.chapter == .calendarCopy, calendarCopyModel == nil else { return }
        calendarCopyModel = calendarCopy(coordinator.state.draft.selectedCalendarIDs)
    }

    private func chooseWeek(shift: Int) {
        let base = MaruneWeekSemantics.interval(containing: referenceNow, calendar: calendar)
        guard let start = calendar.date(byAdding: .weekOfYear, value: shift, to: base.start),
              let end = calendar.date(byAdding: .day, value: 7, to: start) else { return }
        coordinator.send(.chooseRepresentativeWeek(DateInterval(start: start, end: end)))
    }

    private func weekLabel(shift: Int) -> String {
        let base = MaruneWeekSemantics.interval(containing: referenceNow, calendar: calendar)
        guard let start = calendar.date(byAdding: .weekOfYear, value: shift, to: base.start),
              let end = calendar.date(byAdding: .day, value: 6, to: start) else { return "" }
        return "\(start.formatted(date: .abbreviated, time: .omitted)) – \(end.formatted(date: .abbreviated, time: .omitted))"
    }

    private static let areaSuggestions = [
        ("학업", "book.closed.fill"),
        ("일·커리어", "briefcase.fill"),
        ("건강", "heart.fill"),
        ("관계", "person.2.fill"),
        ("가족·돌봄", "house.fill"),
        ("재정", "banknote.fill"),
        ("취미·여가", "sparkles"),
    ]
}

private struct LifeAreaDraftChoice: Identifiable {
    let id: String
    let title: String
    let draftID: String?
    let existingID: UUID?
}

private enum FirstRunReviewSheet: Identifiable {
    case reality(RealityGroup)
    case lifeStructure(LifeStructureEditTarget)

    var id: String {
        switch self {
        case .reality(let group): "reality:\(group.id)"
        case .lifeStructure(let target): "life:\(target.id)"
        }
    }
}

private enum LifeStructureEditTarget: Identifiable {
    case area(FirstRunAreaDraft)
    case project(FirstRunProjectDraft)
    case routine(FirstRunRoutineDraft)

    var id: String {
        switch self {
        case .area(let value): "area:\(value.id)"
        case .project(let value): "project:\(value.id)"
        case .routine(let value): "routine:\(value.id)"
        }
    }
}

private struct LifeStructureDraftEditorSheet: View {
    let target: LifeStructureEditTarget
    let areaChoices: [LifeAreaDraftChoice]
    let onSave: (LifeStructureEditTarget) -> Void
    let onDelete: () -> Void
    let onCancel: () -> Void

    @State private var title: String
    @State private var areaSelection: String
    @State private var desired: Int
    @State private var hasMinimum: Bool
    @State private var minimum: Int

    init(
        target: LifeStructureEditTarget,
        areaChoices: [LifeAreaDraftChoice],
        onSave: @escaping (LifeStructureEditTarget) -> Void,
        onDelete: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.target = target
        self.areaChoices = areaChoices
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCancel = onCancel
        switch target {
        case .area(let value):
            _title = State(initialValue: value.name)
            _areaSelection = State(initialValue: "")
            _desired = State(initialValue: 3)
            _hasMinimum = State(initialValue: false)
            _minimum = State(initialValue: 2)
        case .project(let value):
            _title = State(initialValue: value.title)
            _areaSelection = State(initialValue: Self.selection(
                draftID: value.areaDraftID,
                existingID: value.existingAreaID
            ))
            _desired = State(initialValue: 3)
            _hasMinimum = State(initialValue: false)
            _minimum = State(initialValue: 2)
        case .routine(let value):
            _title = State(initialValue: value.title)
            _areaSelection = State(initialValue: Self.selection(
                draftID: value.areaDraftID,
                existingID: value.existingAreaID
            ))
            _desired = State(initialValue: value.target.desired)
            _hasMinimum = State(initialValue: value.target.minimum != nil)
            _minimum = State(initialValue: value.target.minimum ?? min(2, value.target.desired))
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                MaruneBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        MaruneSurface {
                            VStack(alignment: .leading, spacing: 12) {
                                MaruneTextInput(
                                    title: fieldTitle,
                                    placeholder: placeholder,
                                    text: $title,
                                    accessibilityIdentifier: "firstRun.lifeStructure.edit.title"
                                )
                                if !isArea { areaPicker }
                                if isRoutine { routineTargetEditor }
                            }
                        }
                        Button("저장") { save() }
                            .buttonStyle(MarunePrimaryButtonStyle())
                            .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button(role: .destructive, action: onDelete) {
                            Label("이 항목 삭제", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        if isArea {
                            Text("카테고리를 삭제하면 이 카테고리의 프로젝트와 루틴도 함께 삭제돼요.")
                                .font(.marune(.caption))
                                .foregroundStyle(MaruneVisualFoundation.secondary)
                        }
                    }
                    .padding(20)
                }
            }
            .foregroundStyle(MaruneVisualFoundation.text)
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("취소", action: onCancel)
                }
            }
        }
    }

    private var areaPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("어느 카테고리에 둘까요?")
                .font(.marune(.caption, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            Picker("카테고리", selection: $areaSelection) {
                Text("연결 안 함").tag("")
                ForEach(areaChoices) { choice in
                    Text(choice.title).tag(choice.id)
                }
            }
            .pickerStyle(.menu)
            .tint(MaruneVisualFoundation.lavender)
        }
    }

    private var routineTargetEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("일주일에 몇 번 하고 싶나요?")
                .font(.marune(.caption, weight: .semibold))
            HStack(spacing: 5) {
                ForEach(1 ... 7, id: \.self) { value in
                    Button("\(value)") {
                        desired = value
                        minimum = min(minimum, value)
                    }
                    .buttonStyle(.plain)
                    .font(.marune(.caption, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(
                        desired == value
                            ? MaruneVisualFoundation.indigo
                            : MaruneVisualFoundation.surfaceRaised,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
            }
            Toggle("최소 횟수 정하기", isOn: $hasMinimum)
                .tint(MaruneVisualFoundation.amber)
            if hasMinimum {
                Picker("최소 횟수", selection: $minimum) {
                    ForEach(1 ... max(1, desired), id: \.self) {
                        Text("최소 \($0)회").tag($0)
                    }
                }
                .pickerStyle(.menu)
            }
        }
    }

    private func save() {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        switch target {
        case .area(let value):
            onSave(.area(FirstRunAreaDraft(
                id: value.id,
                name: clean,
                symbolName: value.symbolName
            )))
        case .project(let value):
            let association = selectedAssociation
            onSave(.project(FirstRunProjectDraft(
                id: value.id,
                title: clean,
                areaDraftID: association?.draftID,
                existingAreaID: association?.existingID
            )))
        case .routine(let value):
            let association = selectedAssociation
            let target: FirstRunRoutineTarget = hasMinimum
                ? .band(minimum: min(minimum, desired), desired: desired)
                : .desired(desired)
            onSave(.routine(FirstRunRoutineDraft(
                id: value.id,
                title: clean,
                target: target,
                areaDraftID: association?.draftID,
                existingAreaID: association?.existingID
            )))
        }
    }

    private var selectedAssociation: LifeAreaDraftChoice? {
        areaChoices.first { $0.id == areaSelection }
    }

    private var isArea: Bool {
        if case .area = target { return true }
        return false
    }

    private var isRoutine: Bool {
        if case .routine = target { return true }
        return false
    }

    private var navigationTitle: String {
        switch target {
        case .area: "카테고리"
        case .project: "프로젝트"
        case .routine: "루틴"
        }
    }

    private var fieldTitle: String { navigationTitle + " 이름" }

    private var placeholder: String {
        switch target {
        case .area: "예: 건강, 창작, 연구"
        case .project: "예: 포트폴리오 완성"
        case .routine: "예: 운동, 독서"
        }
    }

    private static func selection(draftID: String?, existingID: UUID?) -> String {
        if let draftID { return "draft:\(draftID)" }
        if let existingID { return "existing:\(existingID.uuidString)" }
        return ""
    }
}

private struct RealityDetailSheet: View {
    let group: RealityGroup
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                MaruneBackground()
                VStack(alignment: .leading, spacing: 16) {
                    Label(group.title, systemImage: group.icon)
                        .font(.marune(.title3, weight: .semibold))
                        .foregroundStyle(group.color)
                    ForEach(group.summaries, id: \.self) { summary in
                        Text(summary)
                            .font(.marune(.callout))
                            .foregroundStyle(MaruneVisualFoundation.text)
                    }
                    Spacer()
                    Button("수정") { onEdit() }
                        .buttonStyle(MarunePrimaryButtonStyle())
                    Button(role: .destructive, action: onDelete) {
                        Label("삭제", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                }
                .padding(20)
            }
            .navigationTitle("생활시간 자세히 보기")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }
}

private struct RealityGroup: Identifiable {
    let id: String
    let title: String
    let kind: RecurringTimePatternKind
    var summaries: [String]
    let isDraft: Bool

    var icon: String {
        switch kind {
        case .sleep: "moon.fill"
        case .fixedCommitment: "calendar"
        case .meal: "fork.knife"
        case .transit: "figure.walk"
        case .lifeMaintenance: "drop.fill"
        case .custom: "circle.fill"
        }
    }

    var color: Color {
        switch kind {
        case .sleep: MaruneVisualFoundation.lavender
        case .fixedCommitment: MaruneVisualFoundation.amber
        default: MaruneVisualFoundation.success
        }
    }
}
