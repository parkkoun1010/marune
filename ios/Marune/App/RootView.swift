import SwiftData
import SwiftUI

struct RootView: View {
    let persistenceResult: Result<PersistenceController, Error>

    @ViewBuilder
    var body: some View {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-planningInteractionSlice1QA") {
            PlanningInteractionQA.makeView(persistenceResult: persistenceResult)
        } else if ProcessInfo.processInfo.arguments.contains("-directAddUITestFixture") {
            DirectAddFixture.makeView()
        } else if ProcessInfo.processInfo.arguments.contains("-lifeAreaInvariantUITestFixture") {
            LifeAreaInvariantFixture.makeView()
        } else if ProcessInfo.processInfo.arguments.contains("-categoryItemsUITestFixture") {
            CategoryItemsFixture.makeView()
        } else if ProcessInfo.processInfo.arguments.contains("-projectListUITestFixture") {
            ProjectListFixture.makeView()
        } else if ProcessInfo.processInfo.arguments.contains("-phase8ca2FirstRunUITestFixture") {
            Phase8CA2FirstRunFixture.makeView()
        } else if ProcessInfo.processInfo.arguments.contains("-phase8ca1CoreExperienceUITestFixture") {
            Phase8CA1CoreExperienceFixture.makeView()
        } else if ProcessInfo.processInfo.arguments.contains("-phase8bBootstrapRecoveryUITestFixture") {
            Phase8BDataSafetyFixture.makeBootstrapRecoveryView()
        } else if ProcessInfo.processInfo.arguments.contains("-phase8bDataSafetyUITestFixture") {
            Phase8BDataSafetyFixture.makeView()
        } else if ProcessInfo.processInfo.arguments.contains("-phase8aTrustLedgerUITestFixture") {
            Phase8ATrustLedgerFixture.makeView()
        } else if ProcessInfo.processInfo.arguments.contains("-phase6hPlanningUITestFixture") {
            Phase6HPlanningFixture.makeView()
        } else if ProcessInfo.processInfo.arguments.contains(WeeklyPlanListJourneyFixture.argument) {
            WeeklyPlanListJourneyFixture.makeView()
        } else if ProcessInfo.processInfo.arguments.contains("-scheduleCalendarUITestFixture") {
            ScheduleCalendarFixture.makeView()
        } else if ProcessInfo.processInfo.arguments.contains(TodayShowcaseFixture.argument) {
            TodayShowcaseFixture.makeView()
        } else if ProcessInfo.processInfo.arguments.contains(WeekBalanceFixture.argument) {
            WeekBalanceFixture.makeView()
        } else {
            rootContent
        }
#else
        rootContent
#endif
    }

    @ViewBuilder
    private var rootContent: some View {
        switch persistenceResult {
        case .success(let persistence):
            let scheduleStore = persistence.planningOwner
            let calendar = Calendar.current
            let currentTimeProvider: @Sendable () -> Date = Date.init
            let dataSources = Self.liveDataSources(
                scheduleStore: scheduleStore,
                calendar: calendar,
                currentTimeProvider: currentTimeProvider
            )
            let planningDataSource = dataSources.planning
            let firstRunDataSource = dataSources.firstRun
            let coreExperience = PlanningInteractionCoreHost(
                persistence: persistence,
                planningDataSource: planningDataSource,
                calendar: calendar,
                now: currentTimeProvider
            )
                .modelContainer(persistence.container)
            FirstRunGateView(
                dataSource: firstRunDataSource,
                progress: FirstRunProgressStore(),
                calendar: calendar,
                content: AnyView(coreExperience),
                calendarCopy: { CalendarCopyImportViewModel.live(store: scheduleStore, calendarIdentifiers: $0) }
            )
        case .failure(let error):
            if let failure = error as? PersistenceBootstrapFailure {
                PersistenceBootstrapRecoveryView(report: failure.report)
            } else {
                PersistenceFailureView(message: String(describing: error))
            }
        }
    }

    @MainActor
    private static func liveDataSources(
        scheduleStore: ScheduleStoreActor,
        calendar: Calendar,
        currentTimeProvider: @escaping ScheduleStoreActor.CurrentTimeProvider = Date.init
    ) -> (planning: PlanningCommandDataSource, firstRun: FirstRunDataSource) {
        // Planning reads Marune's store only, never Apple Calendar (DECISIONS 2026-12-01).
        let planning = PlanningCommandDataSource(
            store: scheduleStore,
            calendar: calendar,
            currentTimeProvider: currentTimeProvider
        )
        return (
            planning,
            .live(
                store: scheduleStore,
                eventAccess: EventKitAccessActor(),
                calendar: calendar
            )
        )
    }
}

struct PlanningInteractionCoreHost: View {
    let persistence: PersistenceController
    let planningDataSource: PlanningCommandDataSource
    let calendar: Calendar
    let now: @Sendable () -> Date
    /// The clock of the `+` form, the host's own unless a fixture gives one.
    let directAddNow: (@Sendable () -> Date)?

    @State private var planningInteractionSession: PlanningInteractionSession
    /// The move of earlier imports (DECISIONS 2026-12-01, rule 5).
    @State private var legacyCalendarMove = LegacyCalendarMoveGate()
    /// Counts the stamps of the usual week that made blocks, so the screens read the week again.
    @State private var weekStamps = 0
    @Environment(\.scenePhase) private var scenePhase

    init(
        persistence: PersistenceController,
        planningDataSource: PlanningCommandDataSource,
        calendar: Calendar,
        now: @escaping @Sendable () -> Date,
        directAddNow: (@Sendable () -> Date)? = nil,
        planningInteractionSession: PlanningInteractionSession? = nil
    ) {
        self.persistence = persistence
        self.planningDataSource = planningDataSource
        self.calendar = calendar
        self.now = now
        self.directAddNow = directAddNow
        _planningInteractionSession = State(initialValue:
            planningInteractionSession ?? PlanningInteractionSession(
                planningDataSource: planningDataSource,
                calendar: calendar,
                now: now
            )
        )
    }

    var body: some View {
        let store = persistence.planningOwner
        let context = persistence.container.mainContext
        let legacyMove = legacyCalendarMove
        MaruneCoreExperienceView(
            executionDataSource: MaruneNowExecutionActionDataSource(
                store: store,
                planningDataSource: planningDataSource,
                calendar: calendar
            ),
            calendarDataSource: ScheduleCalendarDataSource(
                scheduleStore: store,
                planningDataSource: planningDataSource,
                calendar: calendar,
                now: now
            ),
            proposalDataSource: MarunePlanProposalOverlayDataSource(
                planningDataSource: planningDataSource
            ),
            reviewDataSource: planningDataSource.review,
            calendar: calendar,
            now: now,
            planningDataSource: planningDataSource,
            planningContent: { onApplied, planAdjustmentDestination in
                AnyView(PlanningCommandView(
                    dataSource: planningDataSource,
                    calendar: calendar,
                    now: now,
                    planAdjustmentDestination: planAdjustmentDestination,
                    onApplied: onApplied
                ))
            },
            managementContent: { onProposalReady in
                AnyView(ManagementView(
                    context: context,
                    planningOwner: store,
                    operationalGate: persistence.operationalGate,
                    generationBootstrap: persistence.generationBootstrap,
                    activeGeneration: persistence.activeGeneration,
                    restoreActivationNotice: persistence.restoreActivationNotice,
                    planningInteractionSession: planningInteractionSession,
                    onProposalReady: onProposalReady,
                    legacyCalendarMove: legacyMove
                ))
            },
            directAddContent: { initialKind, initialInterval, onPlanAdjustmentRequested in
                AnyView(DirectAddFlowView(
                    scheduleStore: store,
                    planningDataSource: planningDataSource,
                    operationalGate: persistence.operationalGate,
                    planningInteractionSession: planningInteractionSession,
                    initialKind: initialKind,
                    initialInterval: initialInterval,
                    calendar: calendar,
                    now: directAddNow ?? now,
                    onPlanAdjustmentRequested: onPlanAdjustmentRequested
                ))
            },
            planningInteractionSession: planningInteractionSession,
            planningTargetForBlock: { block in
                guard let workItemID = block.projectWorkBlock?.projectStepIDSnapshot else { return nil }
                let descriptor = FetchDescriptor<WorkItem>(predicate: #Predicate {
                    $0.id == workItemID
                })
                guard let item = try? context.fetch(descriptor).first else { return nil }
                return MaruneNowRepairOffer.planningTarget(for: item)
            }
        )
        .environment(\.maruneWeekBalance, WeekBalanceDataSource.live(store: store, calendar: calendar))
        .id("\(legacyMove.revision)|\(weekStamps)")
        .task { await stampWeek() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await stampWeek() } }
        }
        .task {
            guard !legacyMove.checked else { return }
            legacyMove.checked = true
            legacyMove.exists = await legacyCalendarCopiesExist()
            legacyMove.isPresented = legacyMove.exists
        }
        .sheet(isPresented: Bindable(legacyMove).isPresented, onDismiss: {
            if legacyMove.moved {
                legacyMove.moved = false
                legacyMove.revision += 1
            }
            Task { legacyMove.exists = await legacyCalendarCopiesExist() }
        }) {
            LegacyCalendarMoveView(store: store, timeZone: calendar.timeZone, now: now) {
                legacyMove.moved = true
            }
        }
        .scheduleAlerts(of: persistence)
    }

    /// Fills the week from the usual week at its first open, and at each return, which makes only what is missing
    /// (USUAL_WEEK_PLAN §1.4).
    private func stampWeek() async {
        let made = (try? await persistence.planningOwner.stampUsualWeek(now: now(), calendar: calendar)) ?? 0
        if made > 0 { weekStamps += 1 }
    }

    private func legacyCalendarCopiesExist() async -> Bool {
        (try? await persistence.planningOwner.fetchLegacyCalendarCopies())?.isEmpty == false
    }
}

private struct PersistenceFailureView: View {
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label("Marune을 열 수 없어요", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text("저장된 데이터를 열지 못했어요. 앱을 다시 실행해 주세요.")
        } actions: {
#if DEBUG
            Text(message)
                .font(.marune(.caption))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
#endif
        }
    }
}
