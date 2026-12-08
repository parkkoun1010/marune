import SwiftUI

/// The screens Reflect pushes. 관리 is one of them so that the tab can tell when it closes.
enum MaruneReflectRoute: Hashable {
    case items
    case facts
    case records
    case routines
    case projects
    case management
}

struct MaruneReflectView: View {
    @State private var coordinator: ReviewCoordinator?
    @State private var navigationStackID = UUID()
    @State private var path: [MaruneReflectRoute] = []
    @Environment(\.maruneBottomChromeHeight) private var bottomChromeHeight
    @Environment(\.maruneShownTabTapRevision) private var shownTabTapRevision

    private let managementContent: @MainActor (@escaping @MainActor () -> Void) -> AnyView
    private let openDirectAdd: (@MainActor () -> Void)?

    init(
        dataSource: ReviewCommandDataSource?,
        calendar: Calendar,
        now: @escaping @Sendable () -> Date,
        managementContent: @escaping @MainActor (@escaping @MainActor () -> Void) -> AnyView,
        openDirectAdd: (@MainActor () -> Void)? = nil
    ) {
        _coordinator = State(initialValue: dataSource.map {
            ReviewCoordinator(
                dataSource: $0,
                calendar: calendar,
                now: now,
                initialSelection: .currentWeekToDate,
                stepsThroughPeriods: true
            )
        })
        self.managementContent = managementContent
        self.openDirectAdd = openDirectAdd
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                // A plain VStack, and Dynamic Type switches instead of ViewThatFits: a LazyVStack
                // holding ViewThatFits froze the main thread for 30 seconds at accessibility sizes.
                VStack(alignment: .leading, spacing: 18) {
                    Text("Reflect")
                        .font(.marune(.largeTitle, weight: .bold))
                        .foregroundStyle(MaruneVisualFoundation.text)
                    // Always shown: the label follows the selection while the period loads.
                    if let coordinator {
                        VStack(spacing: 10) {
                            ReflectPeriodUnitPicker(selection: Binding(
                                get: { coordinator.selection.unit },
                                set: { coordinator.selectUnit($0) }
                            ))
                            ReflectPeriodStepper(
                                label: coordinator.periodLabel,
                                unit: coordinator.selection.unit,
                                canStepBack: coordinator.canStepToPreviousPeriod,
                                canStepForward: coordinator.canStepToNextPeriod,
                                stepBack: { coordinator.stepToPreviousPeriod() },
                                stepForward: { coordinator.stepToNextPeriod() }
                            )
                        }
                    }
                    if let coordinator, let presentation = coordinator.presentation {
                        content(presentation)
                    } else if let coordinator {
                        MaruneReflectStateView(coordinator: coordinator)
                    } else {
                        MaruneSurface {
                            Text("돌아볼 기록이 아직 없어요.")
                                .foregroundStyle(MaruneVisualFoundation.secondary)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            // The tab's ScrollView sits under the bottom bar like a pushed list does, so its last
            // row needs the bar's height to scroll clear of it.
            .contentMargins(.bottom, bottomChromeHeight, for: .scrollContent)
            // Pulling the screen down reads the period that is shown again, as the ↻ in the top bar
            // did, and waits for it, so the spinner stays until it is read.
            .refreshable {
                coordinator?.refresh()
                await coordinator?.waitForCurrentOperation()
            }
            // VoiceOver reaches the same read from the actions of the screen.
            .accessibilityAction(named: "새로고침") { coordinator?.refresh() }
            .background { MaruneBackground() }
            .maruneTopBar(title: "Reflect")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink(value: MaruneReflectRoute.management) {
                        Image(systemName: "line.3.horizontal")
                    }
                    .accessibilityLabel("관리")
                    .accessibilityIdentifier("core.reflect.management")
                }
                if let openDirectAdd {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { openDirectAdd() } label: { Image(systemName: "plus") }
                            .accessibilityLabel("추가")
                            .accessibilityIdentifier("directAdd.open")
                    }
                }
            }
            .navigationDestination(for: MaruneReflectRoute.self) { route in
                destination(route)
            }
        }
        .id(navigationStackID)
        .task { coordinator?.start() }
        // What 관리 changes, a task's status for one, is not in the numbers on screen until they are
        // read again. They are read when 관리 closes.
        .onChange(of: path) { old, new in
            if old.contains(.management), !new.contains(.management) { coordinator?.refresh() }
        }
        // A tap on Reflect in the bottom bar leaves what the tab pushed, which reads again as above
        // when 관리 was among it. At the root it does nothing.
        .onChange(of: shownTabTapRevision) { _, _ in
            guard !path.isEmpty else { return }
            path.removeAll()
        }
        .onDisappear { coordinator?.cancel() }
    }

    @ViewBuilder
    private func destination(_ route: MaruneReflectRoute) -> some View {
        switch route {
        case .management:
            managementContent {
                path.removeAll()
                navigationStackID = UUID()
            }
        case .items:
            if let coordinator { MaruneReflectItemsView(coordinator: coordinator) }
        case .facts:
            if let coordinator { MaruneReflectFactsView(coordinator: coordinator) }
        case .records:
            if let coordinator { MaruneReflectRecordsView(coordinator: coordinator) }
        case .routines:
            if let coordinator { MaruneReflectWorkListView(coordinator: coordinator, kind: .routines) }
        case .projects:
            if let coordinator { MaruneReflectWorkListView(coordinator: coordinator, kind: .projects) }
        }
    }

    private func content(_ presentation: ReviewPresentation) -> some View {
        Group {
            MaruneReflectAreaShareCard(share: presentation.areaShare)
            // 흐름 (step 3): the strip goes here, between the share of time and the cards.
            MaruneReflectRoutinesCard(card: presentation.routines)
            MaruneReflectProjectsCard(card: presentation.projects)
            MaruneReflectTasksCard(tasks: presentation.tasks)
            // One row for what the tab showed before as the 기록 card and two rows.
            MaruneReflectNavigationRow(
                title: "기록 · 항목별 · 일정별",
                route: .records,
                identifier: "core.reflect.records",
                accessibilityLabel: "기록, 항목별, 일정별"
            )
        }
    }
}
