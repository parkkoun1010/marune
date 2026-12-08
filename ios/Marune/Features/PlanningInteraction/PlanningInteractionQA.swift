#if DEBUG
import SwiftData
import SwiftUI

enum PlanningInteractionQA {
    static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "ko_KR")
        value.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return value
    }()

    static let referenceNow: Date = calendar.date(from: DateComponents(
        year: 2026,
        month: 9,
        day: 5,
        hour: 9
    ))!

    static let isolationMarker = "Synthetic / Planning Interaction Slice 1 QA"

    @MainActor
    static func prepare(
        scenario: PlanningInteractionQAScenario,
        persistence: PersistenceController
    ) async throws -> PlanningInteractionQASeed {
        let context = persistence.container.mainContext
        let areaName = scenario.areaName
        let areas = try context.fetch(FetchDescriptor<LifeArea>())
            .filter { $0.name == areaName && $0.archivedAt == nil }
        let area: LifeArea
        switch areas.count {
        case 0:
            area = try LifeStructureService(
                context: context,
                operationalGate: persistence.operationalGate
            ).createLifeArea(
                name: areaName,
                symbolName: "checkmark.shield",
                at: scenario.referenceNow
            )
        case 1:
            area = areas[0]
        default:
            throw PlanningInteractionQAError.duplicateSeed
        }
        try await ensureBlockingReality(
            scenario: scenario,
            areaID: area.id,
            persistence: persistence
        )

        let nonTargetID: UUID?
        if let title = scenario.nonTargetTitle {
            let matches = try context.fetch(FetchDescriptor<WorkItem>())
                .filter { $0.title == title && $0.standaloneLifeArea?.id == area.id }
            let item: WorkItem
            switch matches.count {
            case 0:
                let receipt = try await persistence.planningOwner.createWorkItem(
                    values: WorkItemWriteValues(
                        title: title,
                        notes: isolationMarker,
                        status: .notStarted,
                        estimatedMinutes: scenario.nonTargetMinutes,
                        isCritical: false,
                        deadline: .none,
                        placement: .standalone(lifeAreaID: area.id)
                    ),
                    at: scenario.referenceNow
                )
                item = try requireWorkItem(receipt.id, in: context)
            case 1:
                item = matches[0]
            default:
                throw PlanningInteractionQAError.duplicateSeed
            }
            nonTargetID = item.id
            try await ensureIntent(
                for: item.id,
                scenario: scenario,
                persistence: persistence
            )
        } else {
            nonTargetID = nil
        }
        return PlanningInteractionQASeed(
            scenario: scenario,
            areaID: area.id,
            areaName: area.name,
            nonTargetWorkItemID: nonTargetID
        )
    }

    @MainActor
    static func createTargetForTesting(
        scenario: PlanningInteractionQAScenario,
        seed: PlanningInteractionQASeed,
        persistence: PersistenceController
    ) async throws -> PlanningInteractionTarget {
        let receipt = try await persistence.planningOwner.createWorkItem(
            values: WorkItemWriteValues(
                title: scenario.targetTitle,
                notes: isolationMarker,
                status: .notStarted,
                estimatedMinutes: nil,
                isCritical: false,
                deadline: .none,
                placement: .standalone(lifeAreaID: seed.areaID)
            ),
            // A minute before the clock that gives it its block: an item made at the instant of its
            // block reads as an 일정 that + 일정 made (`WorkItem.isScheduleEntry`, 2026-11-23).
            at: scenario.referenceNow.addingTimeInterval(-60)
        )
        return PlanningInteractionTarget(
            workItemID: receipt.id,
            projectID: nil,
            lifeAreaID: seed.areaID,
            title: scenario.targetTitle,
            areaName: seed.areaName
        )
    }

    @MainActor
    static func mutateNonTargetReality(
        seed: PlanningInteractionQASeed,
        persistence: PersistenceController
    ) async throws {
        guard let id = seed.nonTargetWorkItemID else {
            throw PlanningInteractionQAError.nonTargetUnavailable
        }
        let item = try requireWorkItem(id, in: persistence.container.mainContext)
        _ = try await persistence.planningOwner.updateWorkItem(
            id: item.id,
            expectedUpdatedAt: item.updatedAt,
            values: WorkItemWriteValues(
                title: item.title,
                notes: item.notes,
                status: item.status,
                estimatedMinutes: (item.estimatedMinutes ?? 0) + 5,
                isCritical: item.isCritical,
                deadline: item.deadline,
                placement: .standalone(lifeAreaID: seed.areaID)
            ),
            at: seed.scenario.referenceNow.addingTimeInterval(1)
        )
    }

    @MainActor
    static func inspect(
        scenario: PlanningInteractionQAScenario,
        seed: PlanningInteractionQASeed,
        targetID: UUID?,
        persistence: PersistenceController
    ) throws -> PlanningInteractionQAStatus {
        let context = ModelContext(persistence.container)
        let blocks = try context.fetch(FetchDescriptor<ScheduledBlock>())
        let items = try context.fetch(FetchDescriptor<WorkItem>())
        let intents = try context.fetch(FetchDescriptor<ConfirmedPlanningIntent>())
        let areas = try context.fetch(FetchDescriptor<LifeArea>())
        let explicitTargetID = targetID.flatMap { id in
            items.contains { $0.id == id } ? id : nil
        }
        let persistedTargetSources = blocks.compactMap(\.semanticWorkItemID).filter {
            $0 != seed.nonTargetWorkItemID
        }
        let persistedTargetID = persistedTargetSources.count == 1
            ? persistedTargetSources.first
            : nil
        let resolvedTargetID = explicitTargetID ?? persistedTargetID
        let target = resolvedTargetID.flatMap { id in items.first { $0.id == id } }
        let targetSourceLinked = resolvedTargetID.map { id in
            blocks.contains { $0.semanticWorkItemID == id }
        }
        let seededIntents = intents.filter {
            $0.sourceStableID == seed.nonTargetWorkItemID
        }
        return PlanningInteractionQAStatus(
            isolationMarker: areas.first { $0.id == seed.areaID }?.name ?? "MISSING",
            scenario: scenario,
            totalScheduledBlockCount: blocks.count,
            nonTargetScheduledBlockCount: seed.nonTargetWorkItemID.map { id in
                blocks.filter { $0.semanticWorkItemID == id }.count
            } ?? 0,
            seededPrerequisiteCount: seed.nonTargetWorkItemID.map { id in
                items.filter { $0.id == id }.count
            } ?? 0,
            seededIntentCount: seededIntents.count,
            seededIntentSummary: seededIntents.first.map {
                [$0.strengthRaw, $0.roleRaw, $0.targetModeRaw,
                 $0.desiredValue.map(String.init) ?? "nil"].joined(separator: " · ")
            } ?? "none",
            nonTargetEstimatedMinutes: seed.nonTargetWorkItemID.flatMap { id in
                items.first { $0.id == id }?.estimatedMinutes
            },
            targetIdentityFound: target != nil,
            targetSourceLinked: targetSourceLinked,
            targetEstimatedMinutes: target?.estimatedMinutes,
            targetIntentCount: resolvedTargetID.map { id in
                intents.filter { $0.sourceStableID == id }.count
            }
        )
    }

    @MainActor
    private static func ensureIntent(
        for workItemID: UUID,
        scenario: PlanningInteractionQAScenario,
        persistence: PersistenceController
    ) async throws {
        let context = persistence.container.mainContext
        let existing = try context.fetch(FetchDescriptor<ConfirmedPlanningIntent>())
            .filter { $0.sourceStableID == workItemID }
        guard existing.isEmpty else {
            guard existing.count == 1 else { throw PlanningInteractionQAError.duplicateSeed }
            return
        }
        let period = scenario.period
        let request = PlanningRequest(
            now: scenario.referenceNow,
            horizon: DateInterval(start: period.start, end: period.end),
            capacityAuthority: .userRequestedCandidateTime
        )
        let builder = PlanningContextBuilder(
            sourceReader: persistence.planningOwner,
            calendar: calendar
        )
        let built = try await builder.build(request: request)
        let policy: CommitmentPolicy
        let scope: CommitmentIntentScope
        switch scenario {
        case .a, .d:
            return
        case .b:
            policy = CommitmentPolicy(
                strength: .required,
                role: .focus,
                horizon: .until(period.end),
                allocationTarget: .none
            )
            // Picked at 반드시 for this week: a stored level alone no longer brings a task into the
            // week (step 1).
            scope = .horizonOverride(
                PlanningWeek(calendar: calendar).overridePeriod(now: scenario.referenceNow)
            )
        case .c:
            policy = CommitmentPolicy(
                strength: .intended,
                role: .maintain,
                horizon: .until(period.end),
                allocationTarget: .desired(.duration(try PlanningDuration(minutes: 120)))
            )
            scope = .persistent
        }
        let intent = try ConfirmedCommitmentIntent(
            commitmentSource: .workItem(workItemID: workItemID),
            policy: policy,
            intentSource: scope == .persistent ? .explicitPersistent : .horizonOverride,
            scope: scope
        )
        let draft = try ConfirmedIntentConfirmationDraft(
            intents: [intent],
            origin: .structuredUI,
            confirmedAt: scenario.referenceNow,
            basedOnRevision: built.context.revision,
            revisionScope: built.scope
        )
        _ = try await IntentConfirmationService(store: persistence.planningOwner)
            .confirm(draft: draft)
    }

    @MainActor
    private static func requireWorkItem(_ id: UUID, in context: ModelContext) throws -> WorkItem {
        guard let item = try context.fetch(FetchDescriptor<WorkItem>()).first(where: {
            $0.id == id
        }) else {
            throw PlanningInteractionQAError.nonTargetUnavailable
        }
        return item
    }

    @MainActor
    private static func ensureBlockingReality(
        scenario: PlanningInteractionQAScenario,
        areaID: UUID,
        persistence: PersistenceController
    ) async throws {
        let intervals = scenario.blockingIntervals
        guard !intervals.isEmpty else { return }
        let title = "QA 분할 경계 \(scenario.rawValue.uppercased())"
        let existing = try persistence.container.mainContext
            .fetch(FetchDescriptor<ScheduledBlock>())
            .filter { $0.title == title }
        guard existing.count <= 1 else {
            throw PlanningInteractionQAError.duplicateSeed
        }
        if let block = existing.first {
            guard intervals.count == 1,
                  block.plannedStart == intervals[0].start,
                  block.plannedEnd == intervals[0].end else {
                throw PlanningInteractionQAError.duplicateSeed
            }
            return
        }
        for interval in intervals {
            _ = try await persistence.planningOwner.createMaruneFixedBlock(
                ScheduleBlockDraft(
                    title: title,
                    notes: isolationMarker,
                    plannedStart: interval.start,
                    plannedEnd: interval.end,
                    estimatedMinutes: Int(interval.duration / 60),
                    timeZoneIdentifier: calendar.timeZone.identifier,
                    lifeAreaID: areaID
                ),
                at: scenario.referenceNow
            )
        }
    }

    @MainActor
    static func makeView(
        persistenceResult: Result<PersistenceController, Error>
    ) -> some View {
        PlanningInteractionQAHost(persistenceResult: persistenceResult)
    }

#if MARUNE_CONTROLLED_VALIDATION
    @MainActor
    static func makeControlledPersistentView(
        scenario: PlanningInteractionQAScenario,
        sessionID: String,
        onExit: @escaping () -> Void,
        onReset: @escaping () -> Void
    ) -> AnyView {
        AnyView(PlanningInteractionQAPersistentStoreView(
            scenario: scenario,
            sessionID: sessionID,
            onExit: onExit,
            onReset: onReset
        ))
    }

    @MainActor
    fileprivate static func openControlledPersistence(
        scenario: PlanningInteractionQAScenario,
        sessionID: String
    ) throws -> PersistenceController {
        guard Phase8CValidationEnvironment.mayExposePlanningInteractionQA(
            bundleIdentifier: Bundle.main.bundleIdentifier,
            isDebugBuild: true
        ) else {
            throw PlanningInteractionQAError.invalidValidationEnvironment
        }
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let url = try Phase8CValidationEnvironment.planningInteractionQAStoreURL(
            applicationSupportRoot: support,
            scenario: scenario,
            sessionID: sessionID
        )
        return try PersistenceController(
            store: .onDisk(url),
            currentTimeProvider: { scenario.referenceNow }
        )
    }
#endif
}

enum PlanningInteractionQAScenario: String, CaseIterable, Identifiable, Sendable {
    case a
    case b
    case c
    case d

    var id: String { rawValue }

    var referenceNow: Date {
        let hour = self == .c ? 20 : 19
        return PlanningInteractionQA.calendar.date(from: DateComponents(
            year: 2026,
            month: 9,
            day: 8,
            hour: hour,
            minute: 59
        ))!
    }

    var period: PlanningTimeInterval {
        let start = PlanningInteractionQA.calendar.startOfDay(for: referenceNow)
        let end = PlanningInteractionQA.calendar.date(byAdding: .day, value: 1, to: start)!
        return try! PlanningTimeInterval(start: start, end: end)
    }

    var title: String {
        switch self {
        case .a: "A · 단일 요청"
        case .b: "B · 혼합 필수 수요"
        case .c: "C · 희망 목표 경쟁"
        case .d: "D · 실제 분할안"
        }
    }

    var areaName: String { "Synthetic QA Slice 1 · \(rawValue.uppercased())" }
    var targetTitle: String { "QA 요청 대상 \(rawValue.uppercased())" }
    var nonTargetTitle: String? {
        switch self {
        case .a, .d: nil
        case .b: "QA 비대상 필수 업무 B"
        case .c: "QA 기존 독서 목표 C"
        }
    }
    var nonTargetMinutes: Int? {
        switch self {
        case .a, .d: nil
        case .b: 60
        case .c: 120
        }
    }

    var blockingIntervals: [DateInterval] {
        guard self == .d else { return [] }
        return [DateInterval(
            start: referenceNow.addingTimeInterval(61 * 60),
            end: referenceNow.addingTimeInterval(181 * 60)
        )]
    }
}

struct PlanningInteractionQASeed: Equatable, Sendable {
    let scenario: PlanningInteractionQAScenario
    let areaID: UUID
    let areaName: String
    let nonTargetWorkItemID: UUID?
}

struct PlanningInteractionQAStatus: Equatable, Sendable {
    let isolationMarker: String
    let scenario: PlanningInteractionQAScenario
    let totalScheduledBlockCount: Int
    let nonTargetScheduledBlockCount: Int
    let seededPrerequisiteCount: Int
    let seededIntentCount: Int
    let seededIntentSummary: String
    let nonTargetEstimatedMinutes: Int?
    let targetIdentityFound: Bool
    let targetSourceLinked: Bool?
    let targetEstimatedMinutes: Int?
    let targetIntentCount: Int?
}

enum PlanningInteractionQAError: Error, Equatable {
    case duplicateSeed
    case nonTargetUnavailable
    case invalidValidationEnvironment
}

private struct PlanningInteractionQAHost: View {
    let persistenceResult: Result<PersistenceController, Error>

    @State private var isReady = false
    @State private var failure: String?

    var body: some View {
        switch persistenceResult {
        case .success(let persistence):
            if isReady {
                let now: @Sendable () -> Date = { PlanningInteractionQA.referenceNow }
                let dataSource = PlanningCommandDataSource(
                    store: persistence.planningOwner,
                    calendar: PlanningInteractionQA.calendar,
                    currentTimeProvider: now
                )
                PlanningInteractionCoreHost(
                    persistence: persistence,
                    planningDataSource: dataSource,
                    calendar: PlanningInteractionQA.calendar,
                    now: now,
                    // The + form writes a minute before the frozen clock that applies a plan, so a
                    // 할 일 it makes and later gives a time is older than its block and is not read
                    // as an 일정 that + 일정 made (`WorkItem.isScheduleEntry`, 2026-11-23).
                    directAddNow: { PlanningInteractionQA.referenceNow.addingTimeInterval(-60) }
                )
                .modelContainer(persistence.container)
                .environment(\.calendar, PlanningInteractionQA.calendar)
            } else if let failure {
                ContentUnavailableView(
                    "QA 준비 실패",
                    systemImage: "exclamationmark.triangle",
                    description: Text(failure)
                )
            } else {
                ProgressView("실제 저장소를 준비하는 중…")
                    .task { await seed(persistence) }
            }
        case .failure(let error):
            ContentUnavailableView(
                "QA 저장소 실패",
                systemImage: "externaldrive.badge.exclamationmark",
                description: Text(String(describing: error))
            )
        }
    }

    @MainActor
    private func seed(_ persistence: PersistenceController) async {
        do {
            let context = persistence.container.mainContext
            let area = try LifeStructureService(
                context: context,
                operationalGate: persistence.operationalGate
            ).createLifeArea(
                name: "창작",
                symbolName: "paintpalette",
                at: PlanningInteractionQA.referenceNow
            )
            _ = try await persistence.planningOwner.createProject(
                values: ProjectWriteValues(
                    title: "새 앨범 데모",
                    notes: nil,
                    outcome: nil,
                    completionCriteria: nil,
                    deadline: nil,
                    status: .planned,
                    paceState: .frontline,
                    lifeAreaID: area.id,
                    activityCategoryID: nil
                ),
                at: PlanningInteractionQA.referenceNow
            )
            isReady = true
        } catch {
            failure = String(describing: error)
        }
    }
}

#if MARUNE_CONTROLLED_VALIDATION
private struct PlanningInteractionQAPersistentStoreView: View {
    let scenario: PlanningInteractionQAScenario
    let sessionID: String
    let onExit: () -> Void
    let onReset: () -> Void

    @State private var persistenceResult: Result<PersistenceController, Error>?

    var body: some View {
        if let persistenceResult {
            PlanningInteractionQAPersistentHost(
                scenario: scenario,
                sessionID: sessionID,
                persistenceResult: persistenceResult,
                onExit: onExit,
                onReset: onReset
            )
        } else {
            ProgressView("격리 저장소를 여는 중…")
                .task {
                    persistenceResult = Result {
                        try PlanningInteractionQA.openControlledPersistence(
                            scenario: scenario,
                            sessionID: sessionID
                        )
                    }
                }
        }
    }
}

private struct PlanningInteractionQAPersistentHost: View {
    let scenario: PlanningInteractionQAScenario
    let sessionID: String
    let persistenceResult: Result<PersistenceController, Error>
    let onExit: () -> Void
    let onReset: () -> Void

    @State private var seed: PlanningInteractionQASeed?
    @State private var session: PlanningInteractionSession?
    @State private var failure: String?
    @State private var showsFacts = false
    @State private var isMutatingReality = false
    @State private var statusRevision = 0

    var body: some View {
        switch persistenceResult {
        case .success(let persistence):
            if let seed, let session {
                let now: @Sendable () -> Date = { scenario.referenceNow }
                let dataSource = PlanningCommandDataSource(
                    store: persistence.planningOwner,
                    calendar: PlanningInteractionQA.calendar,
                    currentTimeProvider: now
                )
                PlanningInteractionCoreHost(
                    persistence: persistence,
                    planningDataSource: dataSource,
                    calendar: PlanningInteractionQA.calendar,
                    now: now,
                    planningInteractionSession: session
                )
                .modelContainer(persistence.container)
                .environment(\.calendar, PlanningInteractionQA.calendar)
                .overlay(alignment: .top) {
                    qaBar(seed: seed, session: session, persistence: persistence)
                        .padding(.top, 56)
                }
                .sheet(isPresented: $showsFacts) {
                    NavigationStack {
                        PlanningInteractionQALiveFactsView(
                            scenario: scenario,
                            sessionID: sessionID,
                            seed: seed,
                            targetID: session.target?.workItemID,
                            persistence: persistence,
                            refreshIdentity: session.refreshRevision + statusRevision
                        )
                        .navigationTitle("QA Live Facts")
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("닫기") { showsFacts = false }
                                    .accessibilityIdentifier("planningInteractionQA.facts.close")
                            }
                        }
                    }
                }
            } else if let failure {
                ContentUnavailableView(
                    "Planning Interaction QA 준비 실패",
                    systemImage: "exclamationmark.triangle",
                    description: Text(failure)
                )
            } else {
                ProgressView("시나리오 \(scenario.rawValue.uppercased()) 준비 중…")
                    .task { await prepare(persistence) }
            }
        case .failure(let error):
            ContentUnavailableView(
                "Planning Interaction QA 저장소 실패",
                systemImage: "externaldrive.badge.exclamationmark",
                description: Text(String(describing: error))
            )
        }
    }

    @ViewBuilder
    private func qaBar(
        seed: PlanningInteractionQASeed,
        session: PlanningInteractionSession,
        persistence: PersistenceController
    ) -> some View {
        VStack(spacing: 6) {
            Label(
                "Slice 1 QA \(scenario.rawValue.uppercased())",
                systemImage: "checkmark.shield"
            )
            .font(.marune(.caption, weight: .bold))
            HStack(spacing: 8) {
                Button("시나리오 목록", action: onExit)
                    .font(.marune(.caption, weight: .bold))
                    .accessibilityIdentifier("planningInteractionQA.exitScenario")
                Button("시나리오 초기화", action: onReset)
                    .font(.marune(.caption, weight: .bold))
                    .accessibilityIdentifier("planningInteractionQA.resetScenario")
                Spacer()
                Button("QA Live Facts") { showsFacts = true }
                    .font(.marune(.caption, weight: .bold))
                    .accessibilityIdentifier("planningInteractionQA.facts.open")
            }
            if session.phase == .proposal, seed.nonTargetWorkItemID != nil {
                Button("QA 전용: 비대상 Reality 변경 (승인 stale 확인)") {
                    mutateReality(seed: seed, persistence: persistence)
                }
                .font(.marune(.caption, weight: .bold))
                .disabled(isMutatingReality)
                .accessibilityIdentifier("planningInteractionQA.mutateNonTargetReality")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    @MainActor
    private func prepare(_ persistence: PersistenceController) async {
        do {
            let value = try await PlanningInteractionQA.prepare(
                scenario: scenario,
                persistence: persistence
            )
            let now: @Sendable () -> Date = { scenario.referenceNow }
            let dataSource = PlanningCommandDataSource(
                store: persistence.planningOwner,
                calendar: PlanningInteractionQA.calendar,
                currentTimeProvider: now
            )
            seed = value
            session = PlanningInteractionSession(
                planningDataSource: dataSource,
                calendar: PlanningInteractionQA.calendar,
                now: now
            )
        } catch {
            failure = String(describing: error)
        }
    }

    private func mutateReality(
        seed: PlanningInteractionQASeed,
        persistence: PersistenceController
    ) {
        guard !isMutatingReality else { return }
        isMutatingReality = true
        Task { @MainActor in
            defer { isMutatingReality = false }
            do {
                try await PlanningInteractionQA.mutateNonTargetReality(
                    seed: seed,
                    persistence: persistence
                )
                statusRevision += 1
                showsFacts = true
            } catch {
                failure = String(describing: error)
            }
        }
    }
}

private struct PlanningInteractionQALiveFactsView: View {
    let scenario: PlanningInteractionQAScenario
    let sessionID: String
    let seed: PlanningInteractionQASeed
    let targetID: UUID?
    let persistence: PersistenceController
    let refreshIdentity: Int

    var body: some View {
        let status = try? PlanningInteractionQA.inspect(
            scenario: scenario,
            seed: seed,
            targetID: targetID,
            persistence: persistence
        )
        List {
            Section("격리") {
                LabeledContent("Marker", value: status?.isolationMarker ?? "읽기 실패")
                LabeledContent("Scenario", value: scenario.rawValue.uppercased())
                LabeledContent("Session", value: String(sessionID.prefix(8)))
                LabeledContent("Store", value: "On-disk synthetic")
            }
            Section("Live store counts") {
                LabeledContent(
                    "ScheduledBlock total",
                    value: String(status?.totalScheduledBlockCount ?? -1)
                )
                .accessibilityIdentifier("planningInteractionQA.facts.totalBlocks")
                LabeledContent(
                    "Non-target scheduled",
                    value: String(status?.nonTargetScheduledBlockCount ?? -1)
                )
                .accessibilityIdentifier("planningInteractionQA.facts.nonTargetBlocks")
                LabeledContent(
                    "Seeded prerequisites",
                    value: String(status?.seededPrerequisiteCount ?? -1)
                )
                LabeledContent(
                    "Seeded intents",
                    value: String(status?.seededIntentCount ?? -1)
                )
                LabeledContent(
                    "Seeded intent policy",
                    value: status?.seededIntentSummary ?? "읽기 실패"
                )
            }
            Section("Target and evidence") {
                LabeledContent(
                    "Target identity",
                    value: status?.targetIdentityFound == true ? "identified" : "unknown"
                )
                LabeledContent(
                    "Target source linked",
                    value: status?.targetSourceLinked.map { $0 ? "yes" : "no" } ?? "unknown"
                )
                LabeledContent(
                    "Target effort",
                    value: targetEffortValue(status)
                )
                LabeledContent(
                    "Target intent count",
                    value: status?.targetIntentCount.map(String.init) ?? "unknown"
                )
                LabeledContent(
                    "Non-target effort",
                    value: status?.nonTargetEstimatedMinutes.map { "\($0)m" } ?? "none"
                )
            }
            Section("Walkthrough") {
                Text(scenario.walkthrough)
                Text("요청 시간 2시간, 시작·마지막 날짜 모두 2026-09-08로 설정하세요.")
            }
        }
        .id(refreshIdentity)
        .accessibilityIdentifier("planningInteractionQA.facts")
    }

    private func targetEffortValue(_ status: PlanningInteractionQAStatus?) -> String {
        guard let status, status.targetIdentityFound else { return "unknown" }
        return status.targetEstimatedMinutes.map { "\($0)m" } ?? "nil"
    }
}

private extension PlanningInteractionQAScenario {
    var walkthrough: String {
        switch self {
        case .a:
            "Direct Add에서 ‘QA 요청 대상 A’를 예상 시간·방향 없이 만든 뒤 제안하고 승인합니다."
        case .b:
            "‘QA 비대상 필수 업무 B’ 60분이 seed되어 있습니다. Direct Add로 ‘QA 요청 대상 B’를 만든 뒤 요청 대상만 제안·적용되는지 확인합니다."
        case .c:
            "‘QA 기존 독서 목표 C’ 120분이 seed되어 있습니다. Direct Add로 ‘QA 요청 대상 C’를 만든 뒤 선택, 재계산, 별도 승인을 확인합니다."
        case .d:
            "고정 일정 사이의 실제 빈 시간을 사용합니다. 2시간 연속안 실패 뒤 분할안을 열어 횟수·길이·날짜·시각을 확인합니다."
        }
    }
}
#endif
#endif
