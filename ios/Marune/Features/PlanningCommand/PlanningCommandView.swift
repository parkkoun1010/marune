import SwiftUI

struct PlanningCommandView: View {
    @Environment(\.dismiss) private var dismiss
    /// Set when this screen is Plan's root (prototype, 2026-11-28).
    @Environment(\.marunePlanTabRoot) private var tabRoot
    @Environment(\.maruneTabReturnRevision) private var tabReturnRevision
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The icon column of a 일정 미리보기 row, so that the titles line up at every text size.
    @ScaledMetric(relativeTo: .body) private var overlayIconWidth: CGFloat = 22
    @State private var coordinator: PlanningCommandCoordinator
    @State private var executionDurationText = ""
    /// Bumped to bring the weekly list into view, as "이번 주 목표 줄이기" does (step 1 S5).
    @State private var listScrollRequest = 0
    @State private var lifeAreaResolutionViewModel: LifeAreaResolutionViewModel?

    private let onApplied: @MainActor () -> Void
    private let reviewDataSource: ReviewCommandDataSource?
    private let planningOwner: PlanningPersistenceOwner?
    private let planningDataSource: PlanningCommandDataSource
    private let now: @Sendable () -> Date

    init(
        dataSource: PlanningCommandDataSource,
        interpreter: any IruIntentInterpreting = DeterministicIruIntentInterpreter(),
        calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = { Date() },
        adaptiveReviewEntry: ExecutionFeedbackReviewEntry? = nil,
        planAdjustmentDestination: ExecutionFeedbackPlanAdjustmentDestination? = nil,
        onApplied: @escaping @MainActor () -> Void = {}
    ) {
        let coordinator = PlanningCommandCoordinator(
            dataSource: dataSource,
            interpreter: interpreter,
            calendar: calendar,
            now: now
        )
        if let planAdjustmentDestination {
            coordinator.presentPlanAdjustmentDestination(planAdjustmentDestination)
        } else if let adaptiveReviewEntry {
            coordinator.presentAdaptiveReview(adaptiveReviewEntry)
        }
        _coordinator = State(initialValue: coordinator)
        _lifeAreaResolutionViewModel = State(
            initialValue: dataSource.lifeAreaResolutionOwner.map(
                LifeAreaResolutionViewModel.init(owner:)
            )
        )
        self.onApplied = onApplied
        reviewDataSource = dataSource.review
        planningOwner = dataSource.lifeAreaResolutionOwner
        planningDataSource = dataSource
        self.now = now
    }

    var body: some View {
        @Bindable var coordinator = coordinator

        Group {
            if let command = coordinator.commandPresentation {
                commandContent(command)
            } else {
                loadingOrFailure
            }
        }
        .background { MaruneBackground() }
        // At Plan's root the large title is Plan's own, in the list's scroll view.
        .navigationTitle(tabRoot == nil ? "계획" : "")
        .navigationBarTitleDisplayMode(tabRoot == nil ? .large : .inline)
        .toolbar {
            // At Plan's root the check runs by itself each time Plan shows, so it has no button.
            if tabRoot == nil, let feedback = coordinator.executionFeedbackCoordinator {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        coordinator.refreshExecutionFeedback()
                    } label: {
                        Label("진행 상황 다시 확인", systemImage: "arrow.clockwise")
                    }
                    .disabled(feedback.isBusy)
                    .accessibilityIdentifier("phase7e.execution-feedback-refresh")
                }
            }
        }
        .task { coordinator.start() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            coordinator.handleForeground()
        }
        .onDisappear { coordinator.cancel() }
        // Plan shown again after another tab: the list reads again and keeps what it holds unsaved.
        .onChange(of: tabReturnRevision) { _, _ in coordinator.refreshListOnShow() }
        .onChange(of: appliedMarker) { _, applied in
            guard applied else { return }
            onApplied()
        }
        .accessibilityIdentifier("phase6h.command")
    }

    /// 닫기 goes back to the screen under this one, or at Plan's root, where there is none, opens
    /// the list again as it now is.
    private func close() {
        if let tabRoot {
            tabRoot.close()
        } else {
            dismiss()
        }
    }

    private var appliedMarker: Bool {
        if case .applied = coordinator.state { return true }
        return false
    }

    private var loadingOrFailure: some View {
        Group {
            switch coordinator.state {
            case .failed:
                ContentUnavailableView {
                    Label("계획을 불러오지 못했어요", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("다시 시도해 주세요.")
                } actions: {
                    Button("다시 시도") { coordinator.retry() }
                        .accessibilityIdentifier("phase6h.retry")
                }
            default:
                ProgressView("불러오는 중…")
                    .accessibilityIdentifier("phase6h.loading")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The weekly list with 계획 세우기 and the proposal right under it (step 1 S5), then 주의, 실행
    /// 확인, 지난주 돌아보기, and Iru. A plain stack, so a row of the list can be brought into view.
    private func commandContent(
        _ command: PlanningCommandScreenPresentation
    ) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let tabRoot {
                        tabRoot.header
                    }
                    if let list = coordinator.weeklyList, !list.rows.isEmpty {
                        WeeklyPlanListView(coordinator: coordinator, list: list, scroll: proxy)
                            .id(Self.listID)
                    }
                    planningStateSection
                    attentionSection(command.attention)
                    executionFeedbackSection
                    reviewEntrySection
                    iruSection(command.intentCatalog)
                }
                .padding(.horizontal)
                .padding(.top, 12)
                .padding(.bottom, 36)
                .foregroundStyle(MaruneVisualFoundation.text)
            }
            .scrollDismissesKeyboard(.immediately)
            // Under the bottom bar, so the last card needs its height to scroll clear of it.
            .contentMargins(.bottom, bottomChromeHeight, for: .scrollContent)
            // Pulling the list down reads it again, as Today's pull reads its day (2026-11-19). The
            // list keeps what it holds unsaved, and the spinner stays until the read ends.
            .refreshable {
                coordinator.refreshListOnShow()
                await coordinator.waitForCurrentOperation()
            }
            .maruneTopBar(title: tabRoot?.title ?? "", hasToolbar: true, isEnabled: tabRoot != nil)
            .accessibilityIdentifier("phase6h.scroll")
            .onChange(of: listScrollRequest) { _, _ in
                withAnimation { proxy.scrollTo(Self.listID, anchor: .top) }
            }
            .onChange(of: coordinator.listFocus) { _, focus in
                guard let focus else { return }
                withAnimation {
                    proxy.scrollTo(WeeklyPlanListView.rowID(focus.source), anchor: .center)
                }
            }
        }
    }

    private static let listID = "weeklyList"

    @ViewBuilder
    private var reviewEntrySection: some View {
        if let reviewDataSource {
            commandCard(
                title: "지난주 돌아보기",
                icon: "chart.bar.doc.horizontal",
                accessibilityIdentifier: "review-command-entry"
            ) {
                NavigationLink("자세히 보기") {
                    ReviewView(
                        dataSource: reviewDataSource,
                        calendar: coordinator.calendar,
                        now: now,
                        onExecutionCorrection: {
                            coordinator.refreshExecutionFeedback()
                        }
                    )
                }
                .buttonStyle(MaruneSecondaryButtonStyle())
                .accessibilityIdentifier("review-command-open")
            }
        }
    }

    @ViewBuilder
    private var executionFeedbackSection: some View {
        if let feedback = coordinator.executionFeedbackCoordinator {
            switch feedback.state {
            case .quiet:
                EmptyView()

            case .evaluating:
                commandCard(
                    title: "진행 상황을 확인하는 중",
                    icon: "arrow.triangle.2.circlepath",
                    accessibilityIdentifier: "phase7e.execution-feedback-card"
                ) {
                    ProgressView()
                }

            case .clarificationRequired(let clarification):
                commandCard(
                    title: clarification.kind == .outcomeRequired
                        ? "결과를 기록해 주세요"
                        : "기록을 확인해 주세요",
                    icon: "checkmark.message",
                    accessibilityIdentifier: "phase7e.execution-clarification-card"
                ) {
                    Text(clarification.title).font(.marune(.headline))
                    Text(clarification.detail).foregroundStyle(MaruneVisualFoundation.secondary)
                    if clarification.kind == .outcomeRequired {
                        VStack(alignment: .leading, spacing: 8) {
                            Button("완료") {
                                coordinator.confirmExecutionOutcome(.completed)
                            }
                            .accessibilityIdentifier("phase7e.execution-outcome-completed")
                            Button("일부") {
                                coordinator.confirmExecutionOutcome(.partial)
                            }
                            .accessibilityIdentifier("phase7e.execution-outcome-partial")
                            Button("못 함") {
                                coordinator.confirmExecutionOutcome(.notDone)
                            }
                            .accessibilityIdentifier("phase7e.execution-outcome-not-done")
                        }
                        .buttonStyle(MaruneSecondaryButtonStyle())
                    } else {
                        Button("기록 고친 뒤 다시 확인") {
                            coordinator.retryExecutionCorrection()
                        }
                        .buttonStyle(MaruneSecondaryButtonStyle())
                        .accessibilityIdentifier("phase7e.execution-record-correction")
                    }
                    Button("나중에 답하기") {
                        coordinator.deferExecutionClarification()
                    }
                    .foregroundStyle(MaruneVisualFoundation.lavender)
                    .accessibilityIdentifier("phase7e.execution-outcome-later")
                }

            case .durationRequired(let duration):
                commandCard(
                    title: "실제 진행 시간을 알려 주세요",
                    icon: "timer",
                    accessibilityIdentifier: "phase7e.execution-duration-card"
                ) {
                    Text(duration.prompt).foregroundStyle(MaruneVisualFoundation.secondary)
                    TextField("분", text: $executionDurationText)
                        .keyboardType(.numberPad)
                        .commandFieldStyle()
                        .accessibilityIdentifier("phase7e.execution-duration-input")
                    HStack {
                        Button("취소") {
                            executionDurationText = ""
                            coordinator.cancelExecutionDuration()
                        }
                        .buttonStyle(MaruneSecondaryButtonStyle())
                        Button("기록") {
                            guard let minutes = Int(executionDurationText), minutes > 0 else { return }
                            coordinator.submitExecutionDuration(minutes: minutes)
                            executionDurationText = ""
                        }
                        .buttonStyle(MarunePrimaryButtonStyle())
                        .disabled((Int(executionDurationText) ?? 0) <= 0)
                        .accessibilityIdentifier("phase7e.execution-duration-confirm")
                    }
                }

            case .planningDeferred(let deferred):
                commandCard(
                    title: deferred.title,
                    icon: "hourglass",
                    accessibilityIdentifier: "phase7e.adaptive-feedback-deferred"
                ) {
                    Text(deferred.detail).foregroundStyle(MaruneVisualFoundation.secondary)
                }

            case .suggestionAvailable(let presentation):
                adaptiveFeedbackCard(presentation, required: false)

            case .replanRequired(let presentation):
                adaptiveFeedbackCard(presentation, required: true)

            case .noMaterialChange:
                commandCard(
                    title: "현재 계획을 유지해도 괜찮아요",
                    icon: "checkmark.circle",
                    accessibilityIdentifier: "phase7e.adaptive-feedback-no-material"
                ) {}

            case .failed(let failure):
                commandCard(
                    title: failure.title,
                    icon: "exclamationmark.triangle",
                    accessibilityIdentifier: "phase7e.execution-feedback-failed"
                ) {
                    Text(failure.detail).foregroundStyle(MaruneVisualFoundation.secondary)
                    Button("다시 확인") { coordinator.refreshExecutionFeedback() }
                        .buttonStyle(MaruneSecondaryButtonStyle())
                        .accessibilityIdentifier("phase7e.execution-feedback-retry")
                }
            }
        }
    }

    private func adaptiveFeedbackCard(
        _ presentation: AdaptivePlanningPresentation,
        required: Bool
    ) -> some View {
        commandCard(
            title: presentation.title,
            icon: required ? "exclamationmark.arrow.triangle.2.circlepath" : "calendar.badge.clock",
            accessibilityIdentifier: required
                ? "phase7e.adaptive-replan-required-card"
                : "phase7e.adaptive-suggestion-card"
        ) {
            Text(presentation.detail).foregroundStyle(MaruneVisualFoundation.secondary)
            Button(presentation.actionTitle) {
                Task { await coordinator.openAdaptiveReview() }
            }
            .buttonStyle(MarunePrimaryButtonStyle())
            .accessibilityIdentifier(required
                ? "phase7e.adaptive-replan-open"
                : "phase7e.adaptive-plan-open")
        }
    }

    @ViewBuilder
    private func attentionSection(_ attention: [PlanningAttentionViewData]) -> some View {
        if !attention.isEmpty {
            commandCard(title: "주의가 필요한 것", icon: "exclamationmark.circle") {
                ForEach(attention) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).font(.marune(.headline))
                        Text(item.detail).foregroundStyle(MaruneVisualFoundation.secondary)
                    }
                    .padding(.vertical, 3)
                }
            }
            .accessibilityIdentifier("phase6h.attention")
        }
    }

    private func iruSection(_ catalog: [IruIntentCatalogItem]) -> some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    MaruneIruAvatar(size: 32)
                    Text("Iru에게 말하기")
                        .font(.marune(.headline))
                        .foregroundStyle(MaruneVisualFoundation.lavender)
                }
                TextField(
                    "예: 운동은 이번 주 3번, 취업 준비에 집중",
                    text: Binding(
                        get: { coordinator.intentText },
                        set: { coordinator.setIntentText($0) }
                    ),
                    prompt: Text("예: 운동은 이번 주 3번, 취업 준비에 집중")
                        .foregroundStyle(MaruneVisualFoundation.secondary),
                    axis: .vertical
                )
                .lineLimit(2...4)
                .commandFieldStyle()
                .disabled(coordinator.isBusy)
                .accessibilityIdentifier("phase6h.iru.input")

                Button {
                    coordinator.submitIntent()
                } label: {
                    Label("목록에 적기", systemImage: "pencil.line")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(MaruneSecondaryButtonStyle())
                .disabled(coordinator.intentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || coordinator.isBusy)
                .accessibilityIdentifier("phase6h.iru.submit")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var planningStateSection: some View {
        switch coordinator.state {
        case .loading, .interpreting, .planning:
            commandCard(title: "계획 상태", icon: "hourglass") {
                ProgressView(stateLoadingCopy)
            }
            .accessibilityIdentifier("phase6h.planning")

        case .clarificationRequired(_, let clarification):
            commandCard(title: "한 가지만 더 알려 주세요", icon: "questionmark.circle") {
                Text(clarification.question)
                Button("입력 다시 보기") { coordinator.modifyIntentFromClarification() }
                    .buttonStyle(MaruneSecondaryButtonStyle())
                    .accessibilityIdentifier("phase6h.clarification.back")
            }
            .accessibilityIdentifier("phase6h.clarification")

        case .resolutionRequired(_, let options):
            resolutionSection(options)

        case .tradeoffQuestion(_, _, let tradeoff):
            tradeoffSection(tradeoff)

        case .proposalReview(_, let set, let review):
            proposalSection(set: set, review: review)

        case .applying(_, let set, let review):
            proposalSection(set: set, review: review)

        case .applied:
            commandCard(title: "적용 완료", icon: "checkmark.circle.fill") {
                Button("닫기") { close() }
                    .buttonStyle(MarunePrimaryButtonStyle())
                    .accessibilityIdentifier("phase6h.applied.close")
            }
            .accessibilityIdentifier("phase6h.applied")

        case .stale:
            commandCard(title: "계획 상태가 바뀌었어요", icon: "arrow.triangle.2.circlepath") {
                Text(staleCaption)
                    .font(.marune(.caption))
                    .accessibilityIdentifier("phase6h.stale")
                Text(coordinator.staleReason == .newWeek
                    ? "이번 주 목록을 다시 확인해 주세요."
                    : "검토하는 동안 일정이 바뀌었어요. 계획을 다시 세워 주세요.")
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                Button("계획 다시 세우기") { coordinator.replanAfterStale() }
                    .buttonStyle(MarunePrimaryButtonStyle())
                    .accessibilityIdentifier("phase6h.stale.replan")
            }

        case .failed(_, let failure):
            commandCard(title: "계획을 계속하지 못했어요", icon: "exclamationmark.triangle") {
                Text(failureCopy(failure))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                Button("다시 시도") { coordinator.retry() }
                    .buttonStyle(MaruneSecondaryButtonStyle())
                    .accessibilityIdentifier("phase6h.failure.retry")
            }
            .accessibilityIdentifier("phase6h.failure")

        case .idle:
            Button {
                coordinator.planNow()
            } label: {
                Label("계획 세우기", systemImage: "calendar.badge.clock")
            }
            .buttonStyle(MarunePrimaryButtonStyle())
            .disabled(coordinator.isBusy)
            .accessibilityIdentifier("phase6h.plan")
        }
    }

    /// What could not happen: an approved proposal, the list's changes, or a list of last week.
    private var staleCaption: String {
        switch coordinator.staleReason {
        case .list: "바꾼 내용은 아직 저장되지 않았어요."
        case .newWeek: "새 주가 시작됐어요."
        case .proposal, nil: "이전 제안은 적용할 수 없어요."
        }
    }

    private var stateLoadingCopy: String {
        switch coordinator.state {
        case .interpreting: "입력한 내용을 읽는 중…"
        case .planning: "계획을 세우는 중…"
        default: "불러오는 중…"
        }
    }

    private func resolutionSection(_ options: [ResolutionViewData]) -> some View {
        commandCard(title: "지금은 계획을 만들지 못했어요", icon: "signpost.right") {
            adaptiveTriggerSection
            Text("할 수 있는 일")
                .font(.marune(.caption))
                .foregroundStyle(MaruneVisualFoundation.secondary)
                .accessibilityIdentifier("phase6h.resolution")
            ForEach(options) { option in
                resolutionRow(option)
                    .accessibilityIdentifier("phase6h.resolution.\(option.id)")
            }
            Button("계획 다시 세우기") { coordinator.planNow() }
                .buttonStyle(MaruneSecondaryButtonStyle())
                .accessibilityIdentifier("phase6h.resolution.retry")
        }
    }

    @ViewBuilder
    private func resolutionRow(_ option: ResolutionViewData) -> some View {
        if option.action == .weeklyDirection, coordinator.weeklyList.map({ !$0.rows.isEmpty }) == true {
            // The week is set in the list, so the row brings the list into view (step 1 S5).
            Button {
                listScrollRequest += 1
            } label: {
                resolutionLabel(option)
            }
            .buttonStyle(MaruneSecondaryButtonStyle())
        } else if let destination = resolutionDestination(option.action) {
            NavigationLink {
                destination.onDisappear { coordinator.retry() }
            } label: {
                resolutionLabel(option)
            }
            .buttonStyle(MaruneSecondaryButtonStyle())
        } else {
            resolutionLabel(option)
                .accessibilityElement(children: .combine)
        }
    }

    private func resolutionDestination(_ action: ResolutionAction) -> AnyView? {
        guard let planningOwner else { return nil }
        switch action {
        case .lifeArea:
            return lifeAreaResolutionViewModel.map { AnyView(LifeAreaResolutionView(viewModel: $0)) }
        case .routineList:
            return AnyView(RoutineListView(context: modelContext, planningOwner: planningOwner))
        case .projectList:
            return AnyView(ProjectListView(context: modelContext, planningOwner: planningOwner))
        case .calendar:
            return AnyView(ScheduleCalendarView(
                scheduleStore: planningOwner,
                planningDataSource: planningDataSource
            ))
        case .weeklyDirection, .explanationOnly:
            return nil
        }
    }

    private func resolutionLabel(_ option: ResolutionViewData) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(option.title).font(.marune(.headline))
            Text(option.detail).font(.marune(.callout)).foregroundStyle(MaruneVisualFoundation.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tradeoffSection(_ tradeoff: TradeoffQuestionViewData) -> some View {
        commandCard(title: "어느 목표를 더 지킬까요?", icon: "arrow.triangle.branch") {
            adaptiveTriggerSection
            Text("계획 비교")
                .font(.marune(.caption))
                .foregroundStyle(MaruneVisualFoundation.secondary)
                .accessibilityIdentifier("phase6h.tradeoff")
            Text(tradeoff.question)
                .foregroundStyle(MaruneVisualFoundation.secondary)
            ForEach(Array(tradeoff.options.enumerated()), id: \.element.proposal.id) { index, option in
                VStack(alignment: .leading, spacing: 7) {
                    Text(option.title).font(.marune(.headline))
                    Text(option.summary).font(.marune(.callout)).foregroundStyle(MaruneVisualFoundation.secondary)
                    Button("이 계획으로 다시 세우기") {
                        coordinator.chooseTradeoff(option.proposal.id)
                    }
                    .buttonStyle(MaruneSecondaryButtonStyle())
                    .accessibilityIdentifier("phase6h.tradeoff.choose.\(index)")
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func proposalSection(
        set: RankedProposalSet,
        review: ProposalReviewViewData
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if review.hasScheduleChanges {
                changesCard(review)
            } else {
                commandCard(title: review.title, icon: "calendar") {
                    adaptiveTriggerSection
                    Text(review.summary)
                        .accessibilityIdentifier("phase6h.proposal.unchanged")
                    Button("닫기") { close() }
                        .buttonStyle(MarunePrimaryButtonStyle())
                        .accessibilityIdentifier("phase6h.proposal.close")
                    if !review.reasons.isEmpty {
                        Divider().overlay(MaruneVisualFoundation.border.opacity(0.45))
                        Text("제안한 이유").font(.marune(.headline))
                        ForEach(review.reasons, id: \.self) { Text("• \($0)") }
                    }
                    if !review.tradeoffs.isEmpty {
                        Divider().overlay(MaruneVisualFoundation.border.opacity(0.45))
                        Text("아직 남는 점").font(.marune(.headline))
                        // Two Routines can share a title, so a line is not its own identity.
                        ForEach(Array(review.tradeoffs.enumerated()), id: \.offset) { Text("• \($0.element)") }
                    }
                }
            }

            if !set.alternatives.isEmpty {
                Menu("다른 안 보기") {
                    ForEach(Array(set.alternatives.enumerated()), id: \.element.id) { index, alternative in
                        Button(alternativeLabel(alternative, index: index)) {
                            coordinator.reviewAlternative(alternative.id)
                        }
                    }
                }
                .foregroundStyle(MaruneVisualFoundation.lavender)
                .accessibilityIdentifier("phase6h.proposal.alternatives")
            }
        }
    }

    /// 계획 제안 for a proposal that changes the schedule: its rows, what the plan leaves out, and the
    /// buttons. The rest of the week is not repeated here (박건, 2026-11-30).
    private func changesCard(_ review: ProposalReviewViewData) -> some View {
        commandCard(
            title: review.title,
            icon: "calendar.badge.plus",
            accessibilityIdentifier: "phase6h.proposal.review"
        ) {
            // Why it opened, unless the rows show it: an overlap shows as the row above what moves.
            let reasons = coordinator.adaptiveTriggerReasons.filter { !$0.isShownByRows }
            if !reasons.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(reasons, id: \.self) { Text($0.text) }
                }
                .font(.marune(.subheadline))
                .foregroundStyle(MaruneVisualFoundation.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("phase7e.adaptive-trigger-reasons")
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(ProposalRow.rows(in: review.overlayItems)) { proposalRow($0) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("phase6h.overlay.list")
            if !review.leftOut.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    // Two Routines can share a title, so a line is not its own identity.
                    ForEach(Array(review.leftOut.enumerated()), id: \.offset) { Text($0.element) }
                }
                .font(.marune(.footnote))
                .foregroundStyle(MaruneVisualFoundation.secondary)
            }
            approvalControls(isApplying: isApplyingState)
        }
    }

    @ViewBuilder
    private var adaptiveTriggerSection: some View {
        if !coordinator.adaptiveTriggerReasons.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("다시 검토하게 된 이유")
                    .font(.marune(.headline))
                ForEach(coordinator.adaptiveTriggerReasons, id: \.self) { reason in
                    Text("• \(reason.text)")
                }
            }
            .accessibilityIdentifier("phase7e.adaptive-trigger-reasons")
            Divider().overlay(MaruneVisualFoundation.border.opacity(0.45))
        }
    }

    private func alternativeLabel(_ proposal: PlanningProposal, index: Int) -> String {
        "대안 \(index + 1) · 새 일정 \(proposal.scheduleCandidates.count) · 이동 \(proposal.existingBlockChanges.count)"
    }

    /// From xxLarge up the time and the word leave too little of a line for the title: on the SE at
    /// xxxLarge a title with a word showed as one character. Those rows take two lines, as the
    /// accessibility sizes do.
    private var stacksOverlayRows: Bool { dynamicTypeSize >= .xxLarge }

    /// One line to a row (박건, 2026-11-26): the kind's icon, the title, which gives way when it is
    /// long, and the time, which never does. At large text sizes the time goes under the title.
    /// VoiceOver reads the title, the time, and the kind's own words.
    private func proposalRow(_ row: ProposalRow) -> some View {
        let item = row.item
        let accent = overlayAccent(item.kind)
        // The icon and its color say the kind; only a row left out this week needs a word.
        let word = item.kind == .draftCancelled ? "쉼" : nil
        let time: Text
        let label: String
        if let from = row.movedFrom {
            let texts = PlanningCommandPresentationMapper.moveTimeTexts(
                from: from, to: item.interval, calendar: coordinator.calendar
            )
            // An icon, because the app's font draws → as a chevron.
            let arrow = Text(Image(systemName: "arrow.right"))
                .font(.marune(.caption, weight: .semibold))
                .foregroundStyle(accent)
            time = Text("\(overlayTime(texts.from)) \(arrow) \(overlayTime(texts.to))")
            label = "\(item.title), 이동 전 \(texts.from), 이동 후 \(texts.to)"
        } else {
            let text = PlanningCommandPresentationMapper.rowTimeText(item.interval, calendar: coordinator.calendar)
            time = overlayTime(text)
            label = "\(item.title), \(text), \(item.kind.label)"
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: overlayIcon(item.kind))
                .foregroundStyle(accent)
                .frame(width: overlayIconWidth)
            if stacksOverlayRows {
                VStack(alignment: .leading, spacing: 2) {
                    overlayTitle(item.title, word: word, accent: accent)
                    time.lineLimit(1).minimumScaleFactor(0.5)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(item.title)
                    .font(.marune(.headline))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let word {
                    Text(word)
                        .font(.marune(.caption, weight: .semibold))
                        .foregroundStyle(accent)
                        .fixedSize()
                }
                time.lineLimit(1).fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            overlayBackground(item.kind),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityIdentifier("phase6h.overlay.\(item.kind.rawValue).\(item.id)")
    }

    /// The title with the row's word after it, one line of text that wraps (large text sizes).
    private func overlayTitle(_ title: String, word: String?, accent: Color) -> Text {
        let text = Text(title).font(.marune(.headline))
        guard let word else { return text }
        let tag = Text(word).font(.marune(.caption, weight: .semibold)).foregroundStyle(accent)
        return Text("\(text)  \(tag)")
    }

    private func overlayTime(_ text: String) -> Text {
        Text(text)
            .font(.marune(.callout).monospacedDigit())
            .foregroundStyle(MaruneVisualFoundation.secondary)
    }

    private var isApplyingState: Bool {
        if case .applying = coordinator.state { return true }
        return false
    }

    private func approvalControls(isApplying: Bool) -> some View {
        HStack {
            Button("수정 요청") { coordinator.requestProposalChange() }
                .buttonStyle(MaruneSecondaryButtonStyle())
                .disabled(isApplying)
                .accessibilityIdentifier("phase6h.proposal.modify")
            Button {
                coordinator.approve()
            } label: {
                if isApplying {
                    ProgressView()
                        .tint(MaruneVisualFoundation.midnight)
                        .frame(maxWidth: .infinity)
                } else {
                    Text("이대로 적용")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(MarunePrimaryButtonStyle())
            .disabled(isApplying)
            .accessibilityIdentifier("phase6h.proposal.approve")
        }
        .padding(.vertical, 4)
    }

    private func commandCard<Content: View>(
        title: String,
        icon: String,
        accessibilityIdentifier: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        MaruneSurface {
            VStack(alignment: .leading, spacing: 12) {
                Label {
                    Text(title).font(.marune(.headline))
                } icon: {
                    Image(systemName: icon)
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                }
                .accessibilityIdentifier(accessibilityIdentifier ?? "")
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func overlayIcon(_ kind: DraftCalendarOverlayKind) -> String {
        switch kind {
        case .actual: "calendar"
        case .draftAdded: "plus.circle"
        case .draftMovedFrom: "arrow.up.left.circle"
        case .draftMovedTo: "arrow.right.circle"
        case .draftCancelled: "minus.circle"
        }
    }

    // Lavender marks a Proposal; the current schedule and a block's old place stay neutral.
    private func overlayAccent(_ kind: DraftCalendarOverlayKind) -> Color {
        switch kind {
        case .actual, .draftMovedFrom, .draftCancelled: MaruneVisualFoundation.secondary
        case .draftAdded, .draftMovedTo: MaruneVisualFoundation.lavender
        }
    }

    private func overlayBackground(_ kind: DraftCalendarOverlayKind) -> Color {
        switch kind {
        case .actual: MaruneVisualFoundation.surface.opacity(0.92)
        case .draftAdded, .draftMovedTo: MaruneVisualFoundation.lavender.opacity(0.14)
        case .draftMovedFrom, .draftCancelled: MaruneVisualFoundation.surfaceRaised.opacity(0.5)
        }
    }

    private func failureCopy(_ failure: PlanningCommandFailure) -> String {
        switch failure {
        case .unavailable: "계획을 세우지 못했어요. 다시 시도해 주세요."
        case .interpretationUnavailable: "말한 내용을 읽지 못했어요. 목표를 직접 골라 주세요."
        case .approvalRejected: "제안이 현재 일정과 맞지 않아요. 계획을 다시 세워 주세요."
        case .applyFailed: "계획을 적용하지 못했어요. 다시 시도해 주세요."
        }
    }
}

private extension View {
    func commandFieldStyle() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(MaruneVisualFoundation.surfaceRaised.opacity(0.72))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(MaruneVisualFoundation.border.opacity(0.9))
                    }
            )
    }
}
