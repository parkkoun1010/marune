import SwiftUI

/// The screens Plan pushes by a link. They are on a path so that a tap on Plan in the bottom bar
/// can tell whether one is shown.
enum MarunePlanRoute: Hashable {
    case management
    case planningCommand
}

struct MarunePlanView: View {
    @Environment(\.maruneDirectAddRevision) private var directAddRevision
    @Environment(\.maruneShownTabTapRevision) private var shownTabTapRevision
    @Environment(\.maruneTabReturnRevision) private var tabReturnRevision
    @State private var showsPlanningInteractionRequest = false
    @State private var planAdjustmentCoordinator: ExecutionFeedbackCoordinator?
    @State private var path: [MarunePlanRoute] = []
    /// Changes when 닫기 of the planning screen at the root ends a plan, so the root opens again
    /// on the list as it now is, and when 옮길 계획 보기 opens the root on its review.
    @State private var planningRootID = UUID()
    /// The review of plans that overlap, which the root shows from 옮길 계획 보기 until it is
    /// applied or closed. It opened on a second planning screen pushed over the root, which is
    /// the planning screen itself since the prototype (2026-11-28).
    @State private var rootAdjustmentDestination: ExecutionFeedbackPlanAdjustmentDestination?
    @Environment(\.maruneWeekBalance) private var weekBalance
    /// This week against the usual week, for the 이번 주 card; nil with no usual week this week (USUAL_WEEK_PLAN §3.1).
    @State private var weekReport: UsualWeekBalanceReport?
    /// What 이대로 바꾸기 changed, while 되돌리기 holds.
    @State private var weekNotice: WeekBalanceAppliedNotice?
    @State private var showsWeekBalance = false
    @State private var weekReads = 0

    private let calendar: Calendar
    private let now: @Sendable () -> Date
    private let planAdjustmentReviewRouter: PlanAdjustmentReviewRequestRouter
    private let realityContent: AnyView?
    private let planningContent: @MainActor (
        @escaping @MainActor () -> Void,
        ExecutionFeedbackPlanAdjustmentDestination?
    ) -> AnyView
    private let managementContent: @MainActor (@escaping @MainActor () -> Void) -> AnyView
    private let openDirectAdd: (@MainActor () -> Void)?
    private let planningInteractionSession: PlanningInteractionSession?

    init(
        realityContent: AnyView? = nil,
        planningDataSource: PlanningCommandDataSource? = nil,
        calendar: Calendar,
        now: @escaping @Sendable () -> Date,
        planningContent: @escaping @MainActor (
            @escaping @MainActor () -> Void,
            ExecutionFeedbackPlanAdjustmentDestination?
        ) -> AnyView,
        managementContent: @escaping @MainActor (@escaping @MainActor () -> Void) -> AnyView,
        openDirectAdd: (@MainActor () -> Void)? = nil,
        planningInteractionSession: PlanningInteractionSession? = nil,
        planAdjustmentReviewRouter: PlanAdjustmentReviewRequestRouter
    ) {
        _showsPlanningInteractionRequest = State(
            initialValue: planningInteractionSession?.isEditing == true
        )
        _planAdjustmentCoordinator = State(initialValue:
            planningDataSource?.executionFeedback.map {
                ExecutionFeedbackCoordinator(
                    dataSource: $0,
                    calendar: calendar,
                    now: now
                )
            }
        )
        self.calendar = calendar
        self.now = now
        self.realityContent = realityContent
        self.planAdjustmentReviewRouter = planAdjustmentReviewRouter
        self.planningContent = planningContent
        self.managementContent = managementContent
        self.openDirectAdd = openDirectAdd
        self.planningInteractionSession = planningInteractionSession
    }

    /// Plan opens on the planning screen (prototype, 2026-11-28; Plan was the calendar of
    /// 2026-11-20, which is now Today's 주 and 월), with Iru's question and the cards of a time
    /// request and of plans that overlap above its list.
    var body: some View {
        NavigationStack(path: $path) {
            planningContent({
                rootAdjustmentDestination = nil
                planAdjustmentCoordinator?.refreshPlanAdjustmentNeed()
            }, rootAdjustmentDestination)
            .id(planningRootID)
            .environment(\.marunePlanTabRoot, MarunePlanTabRoot(
                title: "Plan",
                header: AnyView(rootCards),
                close: {
                    rootAdjustmentDestination = nil
                    planningRootID = UUID()
                }
            ))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink(value: MarunePlanRoute.management) {
                        Image(systemName: "line.3.horizontal")
                    }
                    .accessibilityLabel("관리")
                    .accessibilityIdentifier("core.plan.management")
                }
                if let openDirectAdd {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { openDirectAdd() } label: { Image(systemName: "plus") }
                            .accessibilityLabel("추가")
                            .accessibilityIdentifier("directAdd.open")
                    }
                }
            }
            .navigationDestination(for: MarunePlanRoute.self) { route in
                switch route {
                case .management:
                    managementContent {
                        returnToRoot()
                    }
                case .planningCommand:
                    planningContent({
                        planAdjustmentCoordinator?.refreshPlanAdjustmentNeed()
                    }, nil)
                }
            }
            .navigationDestination(isPresented: $showsPlanningInteractionRequest) {
                if let session = planningInteractionSession {
                    PlanningInteractionRequestView(
                        session: session,
                        onProposalReady: {
                            showsPlanningInteractionRequest = false
                        }
                    )
                }
            }
        }
        .task(id: planAdjustmentReviewRouter.pendingRequest?.id) {
            if let request = planAdjustmentReviewRouter.pendingRequest {
                // MVP (submission 2026-12-08): with a usual week, the plans an 일정 pushed out are met in 이번 주 맞추기
                // (§2.2) instead of the old review, which U2 deletes.
                if let weekBalance, (try? await weekBalance.hasUsualWeek()) == true {
                    await planAdjustmentReviewRouter.consume(request) { showsWeekBalance = true }
                } else {
                    await openFreshPlanAdjustmentReview(request: request)
                }
            } else {
                planAdjustmentCoordinator?.refreshPlanAdjustmentNeed()
            }
        }
        .task(id: "\(directAddRevision)|\(tabReturnRevision)|\(weekReads)") { await readWeek() }
        .sheet(isPresented: $showsWeekBalance, onDismiss: { weekReads += 1 }) {
            if let weekBalance {
                WeekBalanceSheet(dataSource: weekBalance, calendar: calendar, now: now) { weekNotice = $0 }
                    .presentationBackground(MaruneVisualFoundation.deep)
            }
        }
        // The add sheet of a 관리 screen leaves this screen where it is, so it reads again.
        .onChange(of: directAddRevision) { _, _ in planAdjustmentCoordinator?.refreshPlanAdjustmentNeed() }
        // Shown again after another tab, which may have changed the plan.
        .onChange(of: tabReturnRevision) { _, _ in planAdjustmentCoordinator?.refreshPlanAdjustmentNeed() }
        // A tap on Plan in the bottom bar leaves what the tab pushed. At the root it does nothing.
        .onChange(of: shownTabTapRevision) { _, _ in
            guard !path.isEmpty || showsPlanningInteractionRequest else { return }
            returnToRoot()
        }
    }

    /// Leaves every pushed screen. The root, the planning screen, stays as it is, with what its
    /// list holds unsaved; it was built again before, when the root was the calendar.
    private func returnToRoot() {
        path.removeAll()
        showsPlanningInteractionRequest = false
    }

    /// Plan's large title, then Iru's question and the cards, at the top of the planning screen.
    /// While the root shows the review of plans that overlap, the card that opens it is left out:
    /// the review below gives the same reason.
    private var rootCards: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Plan")
                .font(.marune(.largeTitle, weight: .bold))
                .foregroundStyle(MaruneVisualFoundation.text)
            if let weekReport {
                WeekBalancePlanCard(
                    report: weekReport, notice: weekNotice, calendar: calendar,
                    open: { showsWeekBalance = true }, undo: { Task { await undoWeekChanges() } }
                )
            }
            iruLine
            planAdjustmentCard
            planningInteractionCard
            if let realityContent {
                realityContent
            }
        }
    }

    @ViewBuilder
    private var planAdjustmentCard: some View {
        // MVP (submission 2026-12-08): with a usual week the 이번 주 card stands for this one; U2 deletes it.
        if rootAdjustmentDestination == nil, weekReport == nil,
           let coordinator = planAdjustmentCoordinator,
           coordinator.hasPlanAdjustmentNeed {
            MaruneSurface {
                VStack(alignment: .leading, spacing: 10) {
                    Label("겹치는 계획이 있어요", systemImage: "arrow.triangle.2.circlepath")
                        .font(.marune(.headline))
                        .foregroundStyle(MaruneVisualFoundation.text)
                        .accessibilityIdentifier("core.plan.adjustment-needed")
                    Text("새 일정이나 보호 일정과 겹쳐요.")
                        .font(.marune(.subheadline))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                    Button("옮길 계획 보기") {
                        Task { await openFreshPlanAdjustmentReview() }
                    }
                    .buttonStyle(MarunePrimaryButtonStyle())
                    .accessibilityIdentifier("core.plan.view-adjustment")
                }
            }
        }
    }

    /// Reads this week for the 이번 주 card; the card of a change drops once the week has changed since it.
    @MainActor
    private func readWeek() async {
        guard let weekBalance else { return }
        weekReport = try? await weekBalance.report(now())
        if let notice = weekNotice, (try? await weekBalance.isCurrent(notice.applied)) != true {
            weekNotice = nil
        }
    }

    @MainActor
    private func undoWeekChanges() async {
        guard let weekBalance, let notice = weekNotice else { return }
        weekNotice = await notice.undone(by: weekBalance, at: now())
        // A failure keeps the card of the change with its notice; reading the week again could drop that card.
        if weekNotice == nil { weekReads += 1 }
    }

    @MainActor
    private func openFreshPlanAdjustmentReview(
        request: PlanAdjustmentReviewRequestRouter.Request? = nil
    ) async {
        if let request {
            try? await planAdjustmentReviewRouter.consume(request) {
                try await routeFreshPlanAdjustmentReview()
            }
        } else {
            try? await routeFreshPlanAdjustmentReview()
        }
    }

    @MainActor
    private func routeFreshPlanAdjustmentReview() async throws {
        guard let coordinator = planAdjustmentCoordinator else { return }
        let destination = await coordinator.openFreshPlanAdjustmentDestination()
        try Task.checkCancellation()
        guard let destination else { return }
        returnToRoot()
        rootAdjustmentDestination = destination
        planningRootID = UUID()
    }

    @ViewBuilder
    private var planningInteractionCard: some View {
        if let session = planningInteractionSession,
           session.review != nil {
            MaruneSurface {
                VStack(alignment: .leading, spacing: 14) {
                    Label("제안 · 적용 전", systemImage: "sparkles")
                        .font(.marune(.headline))
                        .foregroundStyle(MaruneVisualFoundation.lavender)
                        .accessibilityIdentifier("planningInteraction.proposalReview")
                    Text(canonicalRequestTitle(session.generated))
                        .font(.marune(.title3, weight: .bold))
                        .foregroundStyle(MaruneVisualFoundation.text)
                        .accessibilityIdentifier("planningInteraction.proposalTarget")
                    Text(session.generated?.submission.target.areaName ?? "카테고리 없음")
                        .font(.marune(.subheadline))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                        .accessibilityIdentifier("planningInteraction.proposalArea")
                    if let generated = session.generated {
                        proposalAmountSummary(generated)
                        proposalChoiceSelector(session)
                        proposalScheduleList(generated)
                    }
                    Button {
                        session.approve()
                    } label: {
                        if session.isApplying {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Text("이대로 적용").frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(MarunePrimaryButtonStyle())
                    .disabled(session.isApplying)
                    .accessibilityIdentifier("planningInteraction.approve")
                    HStack {
                        Button("시간 바꾸기") {
                            resumePlanningInteraction(session)
                        }
                        Button("기간 바꾸기") {
                            resumePlanningInteraction(session)
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(session.isApplying)
                    Button("제안 취소", role: .cancel) {
                        endPlanningInteraction(session)
                    }
                    .disabled(session.isApplying)
                    .accessibilityIdentifier("planningInteraction.endRequest")
                }
            }
        } else if let session = planningInteractionSession,
                  case .failed(let failure) = session.phase {
            MaruneSurface {
                VStack(alignment: .leading, spacing: 12) {
                    Label("제안을 적용하지 못했어요", systemImage: "exclamationmark.triangle")
                        .font(.marune(.headline))
                        .accessibilityIdentifier("planningInteraction.applyFailure")
                    Text(planningFailureMessage(failure))
                        .font(.marune(.subheadline))
                        .foregroundStyle(MaruneVisualFoundation.secondary)
                    Button("같은 조건 다시 검토") {
                        resumePlanningInteraction(session)
                    }
                    .buttonStyle(MarunePrimaryButtonStyle())
                    .accessibilityIdentifier("planningInteraction.retry")
                    HStack {
                        Button("시간 바꾸기") {
                            resumePlanningInteraction(session)
                        }
                        Button("기간 바꾸기") {
                            resumePlanningInteraction(session)
                        }
                    }
                    .buttonStyle(.bordered)
                    Button("요청 끝내기", role: .cancel) {
                        endPlanningInteraction(session)
                    }
                    .accessibilityIdentifier("planningInteraction.endRequest")
                }
            }
        } else if let session = planningInteractionSession,
                  session.phase == .applied {
            MaruneSurface {
                VStack(alignment: .leading, spacing: 10) {
                    Label("요청한 시간을 일정에 넣었어요", systemImage: "checkmark.circle.fill")
                        .font(.marune(.headline))
                        .foregroundStyle(MaruneVisualFoundation.success)
                        .accessibilityIdentifier("planningInteraction.applied")
                    Button("요청 끝내기") {
                        endPlanningInteraction(session)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("planningInteraction.endRequest")
                }
            }
        }
    }

    @ViewBuilder
    private func proposalAmountSummary(
        _ generated: PlanningInteractionGeneratedProposal
    ) -> some View {
        let request = generated.request
        let actual = generated.requestScheduleCandidates.reduce(0) {
            $0 + $1.interval.durationMinutes
        }
        VStack(alignment: .leading, spacing: 5) {
            switch request.mode {
            case .completion:
                Label("필요 시간 · \(durationText(request.requestedDuration.minutes))", systemImage: "hourglass")
                Text("제안된 시간 · \(durationText(actual))")
            case .allocation:
                let existing = request.existingCoverage?.duration.minutes ?? 0
                Label("할당 시간 · \(durationText(request.requestedDuration.minutes))", systemImage: "hourglass")
                Text("기존 일정 \(durationText(existing)) + 새 제안 \(durationText(actual))")
            case .buffer:
                Label("최대 시간 · \(durationText(request.requestedDuration.minutes))", systemImage: "hourglass")
                Text("실제로 확보한 시간 · \(durationText(actual))")
            }
        }
        .font(.marune(.subheadline, weight: .semibold))
        .foregroundStyle(MaruneVisualFoundation.text)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("planningInteraction.proposalDuration")
    }

    @ViewBuilder
    private func proposalChoiceSelector(_ session: PlanningInteractionSession) -> some View {
        let choices = session.proposalChoices
        if choices.count > 1, let generated = session.generated {
            VStack(alignment: .leading, spacing: 8) {
                Text("가능한 구성")
                    .font(.marune(.caption, weight: .semibold))
                    .foregroundStyle(MaruneVisualFoundation.lavender)
                HStack(spacing: 8) {
                    ForEach(Array(choices.enumerated()), id: \.element.id) { index, proposal in
                        let candidates = requestCandidates(
                            proposal,
                            request: generated.request
                        )
                        let selected = proposal.id == generated.proposal.id
                        Button {
                            session.selectProposal(proposal.id)
                        } label: {
                            VStack(spacing: 3) {
                                Text("안 \(index + 1)")
                                Text("\(candidates.count)회 · \(durationText(candidates.reduce(0) { $0 + $1.interval.durationMinutes }))")
                                    .font(.marune(.caption2))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .foregroundStyle(selected
                                ? MaruneVisualFoundation.midnight
                                : MaruneVisualFoundation.secondary)
                            .background(selected
                                ? AnyShapeStyle(MaruneVisualFoundation.coreGradient)
                                : AnyShapeStyle(MaruneVisualFoundation.surfaceRaised.opacity(0.58)))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("planningInteraction.proposalOption.\(index + 1)")
                    }
                }
            }
        }
    }

    private func proposalScheduleList(
        _ generated: PlanningInteractionGeneratedProposal
    ) -> some View {
        let candidates = generated.requestScheduleCandidates
        return VStack(alignment: .leading, spacing: 8) {
            Text(candidates.count == 1 ? "제안 시간" : "나눠서 제안 · \(candidates.count)회")
                .font(.marune(.caption, weight: .semibold))
                .foregroundStyle(MaruneVisualFoundation.lavender)
            ForEach(Array(candidates.enumerated()), id: \.offset) { index, candidate in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)")
                        .font(.marune(.caption2, weight: .bold))
                        .foregroundStyle(MaruneVisualFoundation.midnight)
                        .frame(width: 24, height: 24)
                        .background(MaruneVisualFoundation.lavender, in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(proposalIntervalText(candidate.interval))
                            .font(.marune(.subheadline).monospacedDigit())
                            .foregroundStyle(MaruneVisualFoundation.text)
                        Text(durationText(candidate.interval.durationMinutes))
                            .font(.marune(.caption))
                            .foregroundStyle(MaruneVisualFoundation.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("planningInteraction.proposalInterval.\(index + 1)")
            }
        }
    }

    private func requestCandidates(
        _ proposal: PlanningProposal,
        request: WorkItemPlanningRequest
    ) -> [ScheduleCandidate] {
        let targetID = WorkItemPlanningRequestContract.targetID(request)
        return proposal.scheduleCandidates.filter { $0.workItemID == targetID }
            .sorted { $0.interval.start < $1.interval.start }
    }

    private func planningFailureMessage(_ failure: PlanningInteractionFailure) -> String {
        switch failure {
        case .stale:
            "일정이나 보호 일정이 바뀌었어요. 같은 조건으로 다시 검토해 주세요."
        case .approvalRejected:
            "현재 일정에 적용할 수 없었어요. 같은 조건으로 다시 검토해 주세요."
        case .workItemOnHold:
            WorkItemStage.onHoldFindingTimeMessage
        default:
            "같은 조건으로 다시 검토하거나 시간과 기간을 바꿔 주세요."
        }
    }

    private func resumePlanningInteraction(_ session: PlanningInteractionSession) {
        session.resumeEditing()
        showsPlanningInteractionRequest = true
    }

    private func endPlanningInteraction(_ session: PlanningInteractionSession) {
        session.cancelRequest()
    }

    private func canonicalRequestTitle(
        _ generated: PlanningInteractionGeneratedProposal?
    ) -> String {
        guard let generated else { return "할 일" }
        let target = generated.submission.target
        guard let projectID = target.projectID,
              let project = generated.loaded.reality.projects.first(where: { $0.id == projectID }),
              let step = project.steps.first(where: { $0.id == target.workItemID }) else {
            return target.title
        }
        return step.displayTitle
    }

    private func durationText(_ minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours > 0, remainder > 0 { return "\(hours)시간 \(remainder)분" }
        if hours > 0 { return "\(hours)시간" }
        return "\(remainder)분"
    }

    private func proposalIntervalText(_ interval: PlanningTimeInterval) -> String {
        let formatter = DateIntervalFormatter()
        formatter.calendar = calendar
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: interval.start, to: interval.end)
    }

    /// Iru's line, while a time request waits for the user to pick what to keep. The week's own
    /// proposal is on the planning screen below, so it needs no line here.
    @ViewBuilder
    private var iruLine: some View {
        if let iruMessage {
            HStack(spacing: 10) {
                MaruneIruAvatar(size: 34)
                Text(iruMessage)
                    .font(.marune(.subheadline))
                    .foregroundStyle(MaruneVisualFoundation.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(MaruneVisualFoundation.surface.opacity(0.68))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("core.plan.compact-planning")
        }
    }

    /// Iru speaks here only when the user has a choice to make: a priority to pick in a time
    /// request, or a week's proposal that waits to be applied. It does not describe the state of
    /// the screen. A time request's own proposal, failure, and result show in the cards above the
    /// calendar, so they need no line here.
    private var iruMessage: String? {
        guard let session = planningInteractionSession, session.target != nil,
              session.phase == .choiceRequired else { return nil }
        return "함께 지킬 수 없는 목표가 있어요. 먼저 지킬 것을 골라 주세요."
    }
}

/// What the planning screen shows when it is Plan's root (prototype, 2026-11-28): Plan's title for
/// its top bar, the large title and cards above its list, and what its 닫기 does there, with no
/// screen under it to go back to.
struct MarunePlanTabRoot {
    let title: String
    let header: AnyView
    let close: @MainActor () -> Void
}

extension EnvironmentValues {
    /// Set on the planning screen that is Plan's root, and nil where the screen is pushed.
    @Entry var marunePlanTabRoot: MarunePlanTabRoot?
}

/// The clock side of the calendar's time rails (Day and Week, and Plan's timeline before 2026-11-20).
enum MaruneTimelineClock {
    /// How close to an hour the current time must be for the hour label to make room for the
    /// current-time label.
    private static let marginMinutes = 12.0

    /// The hour whose label to leave out of the time rail while the current-time label is
    /// drawn at `minuteOfDay`: the hour within 12 minutes of it, if the rail draws that hour.
    static func hiddenHour(atMinuteOfDay minuteOfDay: Double, hours: Range<Int>) -> Int? {
        let nearest = Int((minuteOfDay / 60).rounded())
        guard hours.contains(nearest),
              abs(minuteOfDay - Double(nearest) * 60) <= marginMinutes else { return nil }
        return nearest
    }
}
