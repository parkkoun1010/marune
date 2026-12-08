import Observation
import SwiftUI

@MainActor
@Observable
final class PlanAdjustmentReviewRequestRouter {
    struct Request: Identifiable, Equatable, Sendable {
        let id: UUID

        init(id: UUID = UUID()) {
            self.id = id
        }
    }

    private(set) var pendingRequest: Request?

    @discardableResult
    func request() -> Request {
        let request = Request()
        pendingRequest = request
        return request
    }

    func consume<Result>(
        _ request: Request,
        operation: @MainActor () async throws -> Result
    ) async rethrows -> Result {
        defer {
            if pendingRequest == request {
                pendingRequest = nil
            }
        }
        return try await operation()
    }
}

enum MarunePrimaryDestination: String, CaseIterable, Identifiable {
    case now
    case plan
    case reflect

    var id: String { rawValue }

    var title: String {
        switch self {
        case .now: "Today"
        case .plan: "Plan"
        case .reflect: "Reflect"
        }
    }

    var icon: String {
        switch self {
        case .now: "calendar"
        case .plan: "checklist"
        case .reflect: "chart.bar.doc.horizontal"
        }
    }
}

/// One opening of the add sheet: on `kind`, or on the menu of kinds when it is nil.
private struct DirectAddRequest: Identifiable {
    let id = UUID()
    let kind: DirectAddKind?
    /// The time a long press on the calendar held for a new 일정 (2026-12-03).
    var interval: DateInterval? = nil
}

struct MaruneCoreExperienceView: View {
    @State private var destination: MarunePrimaryDestination

    let executionDataSource: MaruneNowExecutionActionDataSource?
    let calendarDataSource: ScheduleCalendarDataSource
    let proposalDataSource: MarunePlanProposalOverlayDataSource?
    let reviewDataSource: ReviewCommandDataSource?
    let calendar: Calendar
    let now: @Sendable () -> Date
    let refreshesOnForeground: Bool
    let planRealityContent: AnyView?
    let planningDataSource: PlanningCommandDataSource?
    let planningContent: (@MainActor (
        @escaping @MainActor () -> Void,
        ExecutionFeedbackPlanAdjustmentDestination?
    ) -> AnyView)
    let managementContent: (@MainActor (@escaping @MainActor () -> Void) -> AnyView)
    let directAddContent: (@MainActor (
        DirectAddKind?, DateInterval?, @escaping @MainActor () -> Void
    ) -> AnyView)?
    let planningInteractionSession: PlanningInteractionSession?
    let planningTargetForBlock: (@MainActor (ScheduleBlockSnapshot) -> PlanningInteractionTarget?)?
    /// The add sheet, while it is open. It is an item and not a flag so that its content gets the
    /// kind it was opened for: a sheet shown for a flag built its content from the kind as it was
    /// before the tap.
    @State private var directAdd: DirectAddRequest?
    /// Set when the sheet was opened over a screen that stays under it: a 관리 screen, or the calendar.
    @State private var directAddKeepsScreen = false
    /// Counts the sheets that closed over such a screen, which the sheet does not rebuild.
    @State private var directAddRevision = 0
    @State private var planAdjustmentReviewRouter = PlanAdjustmentReviewRequestRouter()
    @State private var routesToPlanAdjustmentAfterDirectAddDismiss = false
    @State private var directAddRefreshID = UUID()
    @State private var bottomChromeHeight: CGFloat = 0
    /// Per tab, the taps on it while it was shown (2026-11-19). Only the tab tapped sees its count
    /// change, as Today and Plan stay built while another tab shows.
    @State private var shownTabTaps: [MarunePrimaryDestination: Int] = [:]
    /// Today and Plan once they have been shown: they stay built while another tab shows, so a
    /// switch keeps where each was and Plan's unsaved list (prototype, 2026-11-28). Reflect is
    /// built again each time it shows, as every tab was before.
    @State private var keptTabs: Set<MarunePrimaryDestination>
    /// Per kept tab, the times it was shown again, so it reads what another tab changed.
    @State private var tabReturns: [MarunePrimaryDestination: Int] = [:]
    /// The taps on alerts that opened Today (2026-12-03).
    @State private var todayOpenings = 0

    init(
        executionDataSource: MaruneNowExecutionActionDataSource? = nil,
        calendarDataSource: ScheduleCalendarDataSource,
        proposalDataSource: MarunePlanProposalOverlayDataSource? = nil,
        reviewDataSource: ReviewCommandDataSource?,
        initialDestination: MarunePrimaryDestination = .now,
        calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = { Date() },
        refreshesOnForeground: Bool = true,
        planRealityContent: AnyView? = nil,
        planningDataSource: PlanningCommandDataSource? = nil,
        planningContent: @escaping @MainActor (
            @escaping @MainActor () -> Void,
            ExecutionFeedbackPlanAdjustmentDestination?
        ) -> AnyView,
        managementContent: @escaping @MainActor (@escaping @MainActor () -> Void) -> AnyView,
        directAddContent: (@MainActor (
            DirectAddKind?, DateInterval?, @escaping @MainActor () -> Void
        ) -> AnyView)? = nil,
        planningInteractionSession: PlanningInteractionSession? = nil,
        planningTargetForBlock: (@MainActor (ScheduleBlockSnapshot) -> PlanningInteractionTarget?)? = nil
    ) {
        _destination = State(initialValue: initialDestination)
        _keptTabs = State(initialValue: [initialDestination])
        self.executionDataSource = executionDataSource
        self.calendarDataSource = calendarDataSource
        self.proposalDataSource = proposalDataSource
        self.reviewDataSource = reviewDataSource
        self.calendar = calendar
        self.now = now
        self.refreshesOnForeground = refreshesOnForeground
        self.planRealityContent = planRealityContent
        self.planningDataSource = planningDataSource
        self.planningContent = planningContent
        self.managementContent = managementContent
        self.directAddContent = directAddContent
        self.planningInteractionSession = planningInteractionSession
        self.planningTargetForBlock = planningTargetForBlock
    }

    var body: some View {
        ZStack {
            MaruneBackground()
            ZStack {
                ForEach(MarunePrimaryDestination.allCases) { tab in
                    if tab == destination || (tab != .reflect && keptTabs.contains(tab)) {
                        let isShown = tab == destination
                        tabContent(tab)
                            .environment(\.maruneShownTabTapRevision, shownTabTaps[tab, default: 0])
                            .environment(\.maruneTabReturnRevision, tabReturns[tab, default: 0])
                            .environment(\.maruneTodayOpeningRevision, todayOpenings)
                            .opacity(isShown ? 1 : 0)
                            .allowsHitTesting(isShown)
                            .accessibilityHidden(!isShown)
                            .zIndex(isShown ? 1 : 0)
                    }
                }
            }
            .id(directAddRefreshID)
            .environment(
                \.maruneBottomChromeHeight,
                planningInteractionSession?.isRequestViewActive == true ? 0 : bottomChromeHeight
            )
            .environment(\.maruneDirectAddOpener, openManagementDirectAdd)
            .environment(\.maruneDirectAddRevision, directAddRevision)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if planningInteractionSession?.isRequestViewActive != true {
                    bottomBar
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                            bottomChromeHeight = $0
                        }
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(MaruneVisualFoundation.amber)
        .onChange(of: destination) { _, tab in
            if keptTabs.contains(tab) {
                tabReturns[tab, default: 0] += 1
            } else {
                keptTabs.insert(tab)
            }
        }
        // A tap on an alert opens Today. A form or a sheet that is open stays, with what was typed in it.
        .onChange(of: ScheduleAlertTaps.shared.count) { _, _ in
            guard directAdd == nil, planningInteractionSession?.isRequestViewActive != true,
                  destination == .now || !ScheduleAlertTaps.hasOpenSheet else { return }
            destination = .now
            todayOpenings += 1
        }
        .sheet(item: $directAdd, onDismiss: {
            // A confirmed Direct Add mutation must be visible immediately in the
            // existing Now/Plan surfaces. Rebuilding their view models also keeps
            // cancel/back write-free: the same persisted snapshot simply reloads.
            if routesToPlanAdjustmentAfterDirectAddDismiss {
                destination = .plan
                routesToPlanAdjustmentAfterDirectAddDismiss = false
                directAddRefreshID = UUID()
                Task { @MainActor in
                    await Task.yield()
                    planAdjustmentReviewRouter.request()
                }
            } else if directAddKeepsScreen {
                // The screen stays where it is, so what the sheet changed is read again by the
                // screens that show it instead of by a rebuild.
                directAddRevision += 1
            } else {
                directAddRefreshID = UUID()
            }
            directAddKeepsScreen = false
        }) { request in
            if let directAddContent {
                directAddContent(request.kind, request.interval) {
                    routesToPlanAdjustmentAfterDirectAddDismiss = true
                    directAdd = nil
                }
                    .presentationDetents([.height(530), .large])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(MaruneVisualFoundation.deep)
            }
        }
        .onChange(of: planningInteractionSession?.navigationRevision) { _, _ in
            guard planningInteractionSession?.review != nil else { return }
            directAdd = nil
            destination = .plan
            directAddRefreshID = UUID()
        }
        .onChange(of: planningInteractionSession?.refreshRevision) { _, _ in
            guard planningInteractionSession?.phase == .applied else { return }
            destination = .plan
            directAddRefreshID = UUID()
        }
    }

    @ViewBuilder
    private func tabContent(_ tab: MarunePrimaryDestination) -> some View {
        switch tab {
        case .now:
            MaruneNowView(
                calendarDataSource: calendarDataSource,
                executionDataSource: executionDataSource,
                calendar: calendar,
                now: now,
                refreshesOnForeground: refreshesOnForeground,
                planningRecoveryActions: { item in
                    guard let target = planningTargetForBlock?(item.block),
                          let session = planningInteractionSession else { return nil }
                    return MaruneNowPlanningRecoveryActions(
                        beginRepair: { duration in
                            session.beginRepair(
                                target: target,
                                scheduledBlockID: item.id,
                                unusedDuration: duration
                            )
                            destination = .plan
                        },
                        beginGeneralReplan: {
                            session.begin(target: target)
                            destination = .plan
                        }
                    )
                },
                managementContent: { onProposalReady in
                    managementContent {
                        onProposalReady()
                        directAdd = nil
                        destination = .plan
                        directAddRefreshID = UUID()
                    }
                },
                openDirectAdd: openDirectAdd,
                openSchedule: openSchedule,
                openMemo: openMemo,
                openPlanAdjustment: {
                    destination = .plan
                    planAdjustmentReviewRouter.request()
                }
            )
        case .plan:
            MarunePlanView(
                realityContent: planRealityContent,
                planningDataSource: planningDataSource,
                calendar: calendar,
                now: now,
                planningContent: planningContent,
                managementContent: { onProposalReady in
                    managementContent {
                        onProposalReady()
                        directAdd = nil
                        destination = .plan
                        directAddRefreshID = UUID()
                    }
                },
                openDirectAdd: openDirectAdd,
                planningInteractionSession: planningInteractionSession,
                planAdjustmentReviewRouter: planAdjustmentReviewRouter
            )
        case .reflect:
            MaruneReflectView(
                dataSource: reviewDataSource,
                calendar: calendar,
                now: now,
                managementContent: { onProposalReady in
                    managementContent {
                        onProposalReady()
                        directAdd = nil
                        destination = .plan
                        directAddRefreshID = UUID()
                    }
                },
                openDirectAdd: openDirectAdd
            )
        }
    }

    /// The three tabs, sharing the width in equal columns. The + that adds is in the top bar of
    /// each tab, not here. Today and Plan open where they were left, and Reflect at its root; a
    /// tap on the tab that is shown takes it back to its root.
    private var bottomBar: some View {
        HStack(spacing: 8) {
            ForEach(MarunePrimaryDestination.allCases) { item in
                Button {
                    if destination == item {
                        shownTabTaps[item, default: 0] += 1
                    } else {
                        destination = item
                    }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: item.icon)
                            .font(.marune(.title3))
                        Text(item.title).font(.marune(.caption, weight: .medium))
                    }
                    .foregroundStyle(destination == item
                        ? MaruneVisualFoundation.amber
                        : MaruneVisualFoundation.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(destination == item ? .isSelected : [])
                .accessibilityIdentifier("core.tab.\(item.rawValue)")
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .background(MaruneVisualFoundation.midnight)
        .overlay(alignment: .top) {
            Rectangle().fill(MaruneVisualFoundation.border).frame(height: 1)
        }
    }

    /// What the + in the top bar of each tab does. Nil when there is nothing to add, so no tab
    /// shows the +. Today's calendar stays on its view and date, and reads again when the form closes.
    private var openDirectAdd: (@MainActor () -> Void)? {
        guard directAddContent != nil else { return nil }
        return {
            directAddKeepsScreen = destination == .now
            directAdd = DirectAddRequest(kind: nil)
        }
    }

    /// What a long press on an empty place of Today's calendar does. The calendar stays where it is
    /// and reads again when the form closes.
    private var openSchedule: (@MainActor (DateInterval) -> Void)? {
        guard directAddContent != nil else { return nil }
        return { interval in
            directAddKeepsScreen = true
            directAdd = DirectAddRequest(kind: .schedule, interval: interval)
        }
    }

    /// What a long press on an empty day of Today's 월 does.
    private var openMemo: (@MainActor (Date) -> Void)? {
        guard directAddContent != nil else { return nil }
        return { day in
            directAddKeepsScreen = true
            directAdd = DirectAddRequest(kind: .memo, interval: DateInterval(start: day, duration: 1))
        }
    }

    /// What the + at the top right of a 관리 screen does. Nil when there is nothing to add, so no
    /// 관리 screen shows the +.
    private var openManagementDirectAdd: MaruneDirectAddOpener? {
        guard directAddContent != nil else { return nil }
        return MaruneDirectAddOpener { kind in
            directAddKeepsScreen = true
            directAdd = DirectAddRequest(kind: kind)
        }
    }
}

extension EnvironmentValues {
    /// Height of the bottom bar of the three tabs. Lists pushed inside the Now, Plan, and Reflect
    /// navigation stacks do not get this bar's safe-area inset, so their last rows can end up
    /// under it; such a list adds this as a bottom content margin.
    @Entry var maruneBottomChromeHeight: CGFloat = 0
    /// What the + of a 관리 screen does: opens the add sheet, on a kind when it is given. Nil when
    /// the app has nothing to add.
    @Entry var maruneDirectAddOpener: MaruneDirectAddOpener?
    /// Changes each time the add sheet closes over a 관리 screen. The screens under it are not
    /// rebuilt, so the ones that show what the sheet can add read it again when this changes.
    @Entry var maruneDirectAddRevision = 0
    /// Changes each time the bottom bar's tab that is already shown is tapped. That tab then
    /// leaves 관리 or any screen it pushed and shows its root; at its root nothing happens.
    @Entry var maruneShownTabTapRevision = 0
    /// Changes each time a tab that stayed built is shown again: Today and Plan then read again
    /// what another tab may have changed, keeping where they were.
    @Entry var maruneTabReturnRevision = 0
    /// Changes each time a tap on an alert opens Today, which then shows its first screen on today.
    @Entry var maruneTodayOpeningRevision = 0
}

/// The way to open the add sheet from a 관리 screen. The view that makes it makes a new closure at
/// every update, and a closure cannot be compared, so the closure is held here, and any two of
/// these are the same: they all open the same sheet.
struct MaruneDirectAddOpener: Equatable {
    let open: @MainActor (DirectAddKind?) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

extension View {
    /// The + at the top right of a 관리 screen: the one the three tabs have. It opens the add sheet,
    /// on `kind` when the screen is the list of that kind, and is not there when there is nothing
    /// to add.
    func maruneAddToolbar(kind: DirectAddKind? = nil) -> some View {
        modifier(MaruneAddToolbar(kind: kind))
    }
}

private struct MaruneAddToolbar: ViewModifier {
    @Environment(\.maruneDirectAddOpener) private var opener
    let kind: DirectAddKind?

    func body(content: Content) -> some View {
        content.toolbar {
            if let opener {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { opener.open(kind) } label: { Image(systemName: "plus") }
                        .accessibilityLabel("추가")
                        .accessibilityIdentifier("directAdd.open")
                }
            }
        }
    }
}
