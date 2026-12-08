#if DEBUG
import Foundation
import SwiftUI

enum Phase8CA1CoreExperienceFixture {
    @MainActor
    static func makeView() -> AnyView {
        if ProcessInfo.processInfo.arguments.contains("-phase8ca1RecoveryJourney") {
            return AnyView(Phase8CA1RecoveryJourneyHost())
        }
        // Four 카테고리 in list order, as 박건 has them, so blocks and one 보호 일정 band show their
        // colors (2026-11-20), the presets of their places, as the V9 step gave them (2026-11-21).
        // 음악 keeps the ID the calendar fixture gives 집중 작곡.
        let study = UUID(uuidString: "A4000000-0000-0000-0000-00000000C001")!
        let projects = UUID(uuidString: "A4000000-0000-0000-0000-00000000C002")!
        let music = ScheduleCalendarFixture.id(807)
        let exercise = UUID(uuidString: "A4000000-0000-0000-0000-00000000C004")!
        let areas = [
            LifeAreaListEntry(id: study, name: "학업", isArchived: false, color: LifeAreaColor.presets[0]),
            LifeAreaListEntry(id: projects, name: "프로젝트", isArchived: false, color: LifeAreaColor.presets[1]),
            LifeAreaListEntry(id: music, name: "음악", isArchived: false, color: LifeAreaColor.presets[2]),
            LifeAreaListEntry(id: exercise, name: "운동", isArchived: false, color: LifeAreaColor.presets[3]),
        ]
        let areaByBlock: [UUID: LifeAreaListEntry] = [
            ScheduleCalendarFixture.id(3): areas[2],
            ScheduleCalendarFixture.id(4): areas[1],
            ScheduleCalendarFixture.id(12): areas[2],
            ScheduleCalendarFixture.id(17): areas[0],
        ]
        let blocks = (ScheduleCalendarFixture.fixtureBlocks() + [
            ScheduleCalendarFixture.block(
                suffix: 17,
                title: "아침 기록 정리",
                day: 9,
                startHour: 8,
                durationMinutes: 30,
                kind: .flexibleWork
            ),
        ] + (ProcessInfo.processInfo.arguments.contains("-scheduleCalendarFixtureMemos")
            // The calendar fixture's 메모 over several days, so Today's 일, 주, and 월 can show them.
            ? ScheduleCalendarFixture.memoBlocks()
            : [])).map { block in
            areaByBlock[block.id].map {
                ScheduleCalendarFixture.withLifeArea(block, id: $0.id, name: $0.name)
            } ?? block
        }
        // 보호 일정 bands on the fixture's today: 수업 in 학업 and 저녁 식사 without a 카테고리.
        let bands = [
            ScheduleCalendarRecurringItem(
                patternID: UUID(uuidString: "A4000000-0000-0000-0000-00000000B001")!,
                title: "수업",
                interval: DateInterval(
                    start: ScheduleCalendarFixture.fixtureDate(day: 9, hour: 13, minute: 0),
                    end: ScheduleCalendarFixture.fixtureDate(day: 9, hour: 14, minute: 0)
                ),
                lifeAreaID: study
            ),
            ScheduleCalendarRecurringItem(
                patternID: UUID(uuidString: "A4000000-0000-0000-0000-00000000B002")!,
                title: "저녁 식사",
                interval: DateInterval(
                    start: ScheduleCalendarFixture.fixtureDate(day: 9, hour: 19, minute: 0),
                    end: ScheduleCalendarFixture.fixtureDate(day: 9, hour: 20, minute: 0)
                )
            ),
        ]
        let executions = ScheduleCalendarFixture.fixtureExecutions(blocks: blocks)
        let executionState = Phase8CA1ExecutionFixtureState(
            blocks: blocks,
            executions: executions,
            countsReads: ProcessInfo.processInfo.arguments.contains("-phase8ca1ReloadProbe"),
            readsAlone: ProcessInfo.processInfo.arguments.contains("-phase8ca1ReloadProbeAlone"),
            failsFirstRead: ProcessInfo.processInfo.arguments.contains("-phase8ca1FirstReadFails")
        )
        var calendar = ScheduleCalendarFixture.calendar
        calendar.locale = Locale(identifier: "ko_KR")
        let fixtureCalendar = calendar
        let now = ScheduleCalendarFixture.now
        let planning = Phase6HPlanningFixture.makeBundle()
        let arguments = ProcessInfo.processInfo.arguments
        let planningSource = Phase8CA1PlanningProbe(
            countsReads: arguments.contains("-phase8ca1ReloadProbe"),
            failsFirstRead: arguments.contains("-phase8ca1FirstReadFails")
        ).wrapping(planning.dataSource)
        let initialDestination: MarunePrimaryDestination = if arguments.contains(
            "-phase8ca1StartPlan"
        ) {
            .plan
        } else if arguments.contains("-phase8ca1StartReflect") {
            .reflect
        } else {
            .now
        }

        let calendarSource = ScheduleCalendarDataSource(
            fetchDay: { query in
                try await executionState.readWindow(query: query)
            },
            fetchWeek: { query in
                try await executionState.readWindow(query: query)
            },
            fetchRecurringItems: { interval, _ in
                bands.filter { $0.interval.start < interval.end && interval.start < $0.interval.end }
            },
            fetchLifeAreaList: { areas }
        )
        let executionSource = MaruneNowExecutionActionDataSource(
            confirm: { block, outcome, at in
                try await executionState.confirm(block: block, outcome: outcome, at: at)
            },
            correct: { record, outcome, at in
                try await executionState.correct(record: record, outcome: outcome, at: at)
            },
            clear: { record, _ in
                await executionState.clear(record)
            }
        )
        let baseProposalSource = MarunePlanProposalOverlayDataSource(
            planningDataSource: planning.dataSource
        )
        let proposalSource = MarunePlanProposalOverlayDataSource { request in
            let result = try await baseProposalSource.load(request)
            guard case .proposal(let review) = result,
                  let first = review.overlayItems.first(where: {
                      $0.kind == .draftAdded || $0.kind == .draftMovedTo
                  }) else { return result }
            let sourceDay = fixtureCalendar.startOfDay(for: first.interval.start)
            let today = fixtureCalendar.startOfDay(for: now)
            let targetDay = fixtureCalendar.date(
                byAdding: .day,
                value: 1,
                to: today
            ) ?? today
            let shift = targetDay.timeIntervalSince(sourceDay)
            let items = try review.overlayItems.map { item in
                DraftCalendarOverlayItem(
                    id: item.id,
                    title: item.title,
                    interval: try PlanningTimeInterval(
                        start: item.interval.start.addingTimeInterval(shift),
                        end: item.interval.end.addingTimeInterval(shift)
                    ),
                    kind: item.kind,
                    relatedBlockID: item.relatedBlockID,
                    blocksPlanning: item.blocksPlanning
                )
            }
            return .proposal(ProposalReviewViewData(
                proposal: review.proposal,
                title: review.title,
                summary: review.summary,
                createdCount: review.createdCount,
                movedCount: review.movedCount,
                unchangedCount: review.unchangedCount,
                reasons: review.reasons,
                tradeoffs: review.tradeoffs,
                overlayItems: items,
                leftOut: review.leftOut
            ))
        }

        // The app always has the + at the top right of its tabs, so the fixture does too; the
        // sheet is a stand-in. A test can ask for the app without it, which leaves no + on any tab.
        let directAddContent: (@MainActor (DirectAddKind?, DateInterval?, @escaping @MainActor () -> Void) -> AnyView)?
        if arguments.contains("-phase8ca1WithoutDirectAdd") {
            directAddContent = nil
        } else {
            directAddContent = { _, _, _ in AnyView(Text("추가").foregroundStyle(MaruneVisualFoundation.text)) }
        }

        return AnyView(MaruneCoreExperienceView(
            executionDataSource: executionSource,
            calendarDataSource: calendarSource,
            proposalDataSource: proposalSource,
            reviewDataSource: planning.dataSource.review,
            initialDestination: initialDestination,
            calendar: calendar,
            now: { now },
            refreshesOnForeground: false,
            planningContent: { onApplied, _ in
                AnyView(PlanningCommandView(
                    dataSource: planningSource,
                    calendar: planning.calendar,
                    now: { planning.now },
                    onApplied: onApplied
                ))
            },
            managementContent: { _ in
                AnyView(
                    List {
                        NavigationLink("카테고리") { Text("가상 카테고리") }
                            .accessibilityIdentifier("management.lifeStructure")
                        NavigationLink("Apple 캘린더 연결") { Text("가상 Apple 캘린더 연결") }
                            .accessibilityIdentifier("management.calendarConnection")
                        NavigationLink("백업") { Text("가상 백업") }
                            .accessibilityIdentifier("management.dataSafety")
                        NavigationLink("변경 기록") { Text("가상 변경 기록") }
                            .accessibilityIdentifier("management.trustLedger")
                    }
                    .navigationTitle("관리")
                )
            },
            directAddContent: directAddContent
        ))
    }
}

@MainActor
private struct Phase8CA1RecoveryJourneyHost: View {
    private struct ReadyState {
        let persistence: PersistenceController
        let dataSource: PlanningCommandDataSource
        let session: PlanningInteractionSession
        let calendar: Calendar
        let now: Date
    }

    @State private var ready: ReadyState?
    @State private var failure: String?

    var body: some View {
        if let ready {
            PlanningInteractionCoreHost(
                persistence: ready.persistence,
                planningDataSource: ready.dataSource,
                calendar: ready.calendar,
                now: { ready.now },
                planningInteractionSession: ready.session
            )
            .modelContainer(ready.persistence.container)
            .environment(\.calendar, ready.calendar)
        } else if let failure {
            ContentUnavailableView(
                "Recovery QA 준비 실패",
                systemImage: "exclamationmark.triangle",
                description: Text(failure)
            )
        } else {
            ProgressView("Recovery QA 준비 중…")
                .task { await prepare() }
        }
    }

    private func prepare() async {
        do {
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = Locale(identifier: "ko_KR")
            calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
            let now = calendar.date(from: DateComponents(
                year: 2026, month: 9, day: 5, hour: 9
            ))!
            let persistence = try PersistenceController.preview(
                currentTimeProvider: { now }
            )
            let area = try LifeStructureService(
                context: persistence.container.mainContext,
                operationalGate: persistence.operationalGate
            ).createLifeArea(
                name: "창작",
                symbolName: "paintpalette",
                at: now
            )
            let project = try await persistence.planningOwner.createProject(
                values: ProjectWriteValues(
                    title: "Recovery QA 프로젝트",
                    notes: nil,
                    outcome: nil,
                    completionCriteria: nil,
                    deadline: nil,
                    status: .active,
                    paceState: .frontline,
                    lifeAreaID: area.id,
                    activityCategoryID: nil
                ),
                at: now
            )
            let item = try await persistence.planningOwner.createWorkItem(
                values: WorkItemWriteValues(
                    title: "놓친 두 시간 다시 잡기",
                    notes: nil,
                    status: .notStarted,
                    estimatedMinutes: 120,
                    isCritical: false,
                    deadline: .none,
                    placement: .project(projectID: project.id)
                ),
                at: now
            )
            let block = try await persistence.planningOwner.createProjectWorkBlock(
                ProjectWorkBlockDraft(
                    projectStepID: item.id,
                    allocatedMinutes: 120,
                    plannedStart: now.addingTimeInterval(-3 * 60 * 60),
                    plannedEnd: now.addingTimeInterval(-60 * 60),
                    timeSemantics: .zoned,
                    timeZoneIdentifier: calendar.timeZone.identifier
                ),
                at: now.addingTimeInterval(-4 * 60 * 60)
            )
            _ = try await ExecutionLoggingService(
                store: persistence.planningOwner
            ).logManualExecution(
                draft: ManualExecutionDraft(
                    blockID: block.id,
                    durationSeconds: 45 * 60,
                    state: .partial
                ),
                expectedBlockUpdatedAt: block.updatedAt,
                at: now.addingTimeInterval(-30 * 60)
            )
            let dataSource = PlanningCommandDataSource(
                store: persistence.planningOwner,
                calendar: calendar,
                currentTimeProvider: { now }
            )
            ready = ReadyState(
                persistence: persistence,
                dataSource: dataSource,
                session: PlanningInteractionSession(
                    planningDataSource: dataSource,
                    calendar: calendar,
                    now: { now }
                ),
                calendar: calendar,
                now: now
            )
        } catch {
            failure = String(describing: error)
        }
    }
}

private struct Phase8CA1FixtureReadFailure: Error {}

/// Plan's side of the probes, since Plan is the weekly list (2026-11-28). With
/// `-phase8ca1ReloadProbe` every read of the list adds a routine named for how many reads there have
/// been, as the schedule's probe block does on Today. With `-phase8ca1FirstReadFails` the plan's
/// first read fails and the ones after it work.
private actor Phase8CA1PlanningProbe {
    private static let routineID = UUID(uuidString: "A4000000-0000-0000-0000-00000000D001")!
    private let countsReads: Bool
    private var reads = 0
    private var failsNextRead: Bool

    init(countsReads: Bool, failsFirstRead: Bool) {
        self.countsReads = countsReads
        self.failsNextRead = failsFirstRead
    }

    nonisolated func wrapping(_ base: PlanningCommandDataSource) -> PlanningCommandDataSource {
        PlanningCommandDataSource(
            load: { request in try await self.load(request, from: base) },
            reload: base.reload,
            confirm: base.confirm,
            plan: base.plan,
            apply: base.apply,
            planningCycle: base.planningCycle,
            executionFeedback: base.executionFeedback,
            review: base.review,
            lifeAreaResolutionOwner: base.lifeAreaResolutionOwner,
            weeklyPlanList: { now in try await self.weeklyPlanList(now, from: base) },
            saveEstimate: base.saveEstimate
        )
    }

    private func load(
        _ request: PlanningRequest,
        from base: PlanningCommandDataSource
    ) async throws -> PlanningCommandLoadedContext {
        if failsNextRead {
            failsNextRead = false
            throw Phase8CA1FixtureReadFailure()
        }
        return try await base.load(request)
    }

    private func weeklyPlanList(
        _ now: Date,
        from base: PlanningCommandDataSource
    ) async throws -> WeeklyPlanListSource {
        let list = try await base.weeklyPlanList(now)
        guard countsReads else { return list }
        reads += 1
        return WeeklyPlanListSource(
            now: list.now,
            week: list.week,
            routines: list.routines + [WeeklyPlanListSource.Routine(
                id: Self.routineID,
                title: "목록 읽은 횟수 \(reads)",
                pace: .frontline,
                targetOccurrencesPerWeek: 1,
                sortOrder: 99,
                createdAt: list.now,
                restsWithProject: false
            )],
            projects: list.projects,
            tasks: list.tasks,
            intents: list.intents
        )
    }
}

private actor Phase8CA1ExecutionFixtureState {
    let blocks: [ScheduleBlockSnapshot]
    var executions: [ScheduleExecutionOverlaySnapshot]
    /// With `-phase8ca1ReloadProbe`, every read of the schedule adds a block at 06:00 on the 9th
    /// that is named for how many reads there have been, so a test sees that a screen read again.
    /// With `-phase8ca1ReloadProbeAlone` it is the only block, so the day is short.
    private let countsReads: Bool
    private let readsAlone: Bool
    private var reads = 0
    /// With `-phase8ca1FirstReadFails` the first read of the schedule fails and the ones after it
    /// work, so a test sees the screen that could not be read and its retry.
    private var failsNextRead: Bool

    init(
        blocks: [ScheduleBlockSnapshot],
        executions: [ScheduleExecutionOverlaySnapshot],
        countsReads: Bool = false,
        readsAlone: Bool = false,
        failsFirstRead: Bool = false
    ) {
        self.blocks = blocks
        self.executions = executions
        self.countsReads = countsReads
        self.readsAlone = readsAlone
        self.failsNextRead = failsFirstRead
    }

    func readWindow(query: ScheduleQuery) throws -> ScheduleWindowSnapshot {
        if failsNextRead {
            failsNextRead = false
            throw Phase8CA1FixtureReadFailure()
        }
        return window(query: query)
    }

    func window(query: ScheduleQuery) -> ScheduleWindowSnapshot {
        reads += 1
        var shown = readsAlone ? [] : blocks
        if countsReads {
            shown.append(ScheduleCalendarFixture.block(
                suffix: 18,
                title: "읽은 횟수 \(reads)",
                day: 9,
                startHour: 6,
                durationMinutes: 60,
                kind: .flexibleWork
            ))
        }
        return ScheduleCalendarFixture.makeWindow(
            query: query,
            blocks: shown,
            executions: executions
        )
    }

    func confirm(
        block: ScheduleBlockSnapshot,
        outcome: MaruneNowExecutionOutcome,
        at: Date
    ) throws -> ExecutionRecordSnapshot {
        guard blocks.contains(where: { $0.id == block.id }),
              !executions.contains(where: {
                  $0.record.scheduledBlockIDSnapshot == block.id
                      && $0.record.voidedAt == nil
              }) else {
            throw ExecutionServiceError.currentExecutionRecordAlreadyExists(block.id)
        }
        let seconds: Int
        let state: ExecutionState
        let source: ExecutionSource
        switch outcome {
        case .done:
            seconds = max(1, Int(block.plannedEnd.timeIntervalSince(block.plannedStart)))
            state = .completed
            source = .plannedPercentageEstimate
        case .notDone:
            seconds = 0
            state = .notDone
            source = .manualDuration
        case .partial(let duration):
            seconds = duration.minutes * 60
            state = .partial
            source = .manualDuration
        }
        let record = ExecutionRecordSnapshot(
            id: block.id,
            executionState: state,
            source: source,
            scheduledBlockID: block.id,
            scheduledBlockIDSnapshot: block.id,
            actualStart: nil,
            actualEnd: nil,
            actualDurationSeconds: seconds,
            plannedPercentage: outcome == .done ? 1 : nil,
            titleSnapshot: block.title,
            originKind: block.kind,
            routineIDSnapshot: block.routineOccurrence?.routineIDSnapshot,
            projectStepIDSnapshot: block.projectWorkBlock?.projectStepIDSnapshot,
            lifeAreaIDSnapshot: block.lifeAreaID,
            categoryIDSnapshot: block.activityCategoryID,
            plannedStartSnapshot: block.plannedStart,
            plannedEndSnapshot: block.plannedEnd,
            durationVariant: block.routineOccurrence?.durationVariant,
            finalizedAt: at,
            voidedAt: nil,
            supersedesRecordID: nil,
            sessions: [],
            createdAt: at,
            updatedAt: at
        )
        executions.append(ScheduleExecutionOverlaySnapshot(
            blockID: block.id,
            record: record
        ))
        return record
    }

    func correct(
        record: ExecutionRecordSnapshot,
        outcome: MaruneNowExecutionOutcome,
        at: Date
    ) throws -> ExecutionRecordSnapshot {
        guard let block = blocks.first(where: { $0.id == record.scheduledBlockIDSnapshot }) else {
            throw ExecutionServiceError.replacementBlockMismatch
        }
        clear(record)
        return try confirm(block: block, outcome: outcome, at: at)
    }

    func clear(_ record: ExecutionRecordSnapshot) {
        executions.removeAll { $0.record.id == record.id }
    }
}
#endif
